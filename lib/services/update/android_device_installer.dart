import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/remote/update_api.dart';

class AndroidInstallException implements Exception {
  const AndroidInstallException(this.message);

  final String message;

  @override
  String toString() => message;
}

class AndroidUsbDevice {
  const AndroidUsbDevice({
    required this.serial,
    required this.state,
    required this.isUsb,
  });

  final String serial;
  final String state;
  final bool isUsb;

  bool get isAuthorized => isUsb && state == 'device';

  static List<AndroidUsbDevice> parseList(String output) {
    final devices = <AndroidUsbDevice>[];
    for (final line in const LineSplitter().convert(output)) {
      final parts = line.trim().split(RegExp(r'\s+'));
      if (parts.length < 2 ||
          !parts.any((part) => part.startsWith('usb:')) ||
          !const {
            'device',
            'unauthorized',
            'offline',
            'recovery',
            'bootloader',
            'sideload',
            'rescue',
          }.contains(parts[1])) {
        continue;
      }
      devices.add(
        AndroidUsbDevice(serial: parts.first, state: parts[1], isUsb: true),
      );
    }
    return devices;
  }
}

/// Desktop ADB workflow for installing the public Android release on an
/// operator-authorized USB device.
class AndroidDeviceInstaller {
  AndroidDeviceInstaller({required this.updates, Directory? supportDirectory})
    : _supportOverride = supportDirectory;

  static const String platformToolsUrl =
      'https://dl.google.com/android/repository/platform-tools-latest-windows.zip';
  static const int _maxPlatformToolsBytes = 100 * 1024 * 1024;
  static const String packageName = 'com.kontaa.app';

  final AppUpdateService updates;
  final Directory? _supportOverride;
  Directory? _support;

  Future<Directory> get _supportDirectory async {
    final existing = _support ?? _supportOverride;
    if (existing != null) return _support = existing;
    return _support = await getApplicationSupportDirectory();
  }

  Future<String> provisionAdb({
    void Function(int received, int total)? onProgress,
  }) async {
    if (Platform.isLinux) {
      try {
        await _runAdb('adb', ['version']);
        return 'adb';
      } on AndroidInstallException catch (error) {
        throw AndroidInstallException(
          'Could not run ADB. Install Android Platform-Tools (adb) using '
          'your Linux distribution and ensure adb is available on PATH. '
          'On Debian or Ubuntu, install the adb package.\n${error.message}',
        );
      }
    }
    if (!Platform.isWindows) {
      throw const AndroidInstallException(
        'USB installation is available from the Kontaa Windows or Linux app.',
      );
    }
    final support = await _supportDirectory;
    final tools = Directory(p.join(support.path, 'android-platform-tools'));
    final executable = File(p.join(tools.path, 'adb.exe'));
    final requiredFiles = [
      executable,
      File(p.join(tools.path, 'AdbWinApi.dll')),
      File(p.join(tools.path, 'AdbWinUsbApi.dll')),
    ];
    if (requiredFiles.every((file) => file.existsSync())) {
      await _runAdb(executable.path, ['version']);
      return executable.path;
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30);
    final temporary = Directory(
      p.join(support.path, 'android-platform-tools-installing'),
    );
    try {
      if (await temporary.exists()) await temporary.delete(recursive: true);
      await temporary.create(recursive: true);
      final request = await client
          .getUrl(Uri.parse(platformToolsUrl))
          .timeout(const Duration(seconds: 45));
      final response = await request.close().timeout(
        const Duration(minutes: 2),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw AndroidInstallException(
          'Google Platform-Tools download failed (HTTP ${response.statusCode}).',
        );
      }

      final builder = BytesBuilder(copy: false);
      var received = 0;
      final total = response.contentLength;
      await for (final chunk in response.timeout(const Duration(minutes: 2))) {
        received += chunk.length;
        if (received > _maxPlatformToolsBytes) {
          throw const AndroidInstallException(
            'The Platform-Tools download exceeded the size limit.',
          );
        }
        builder.add(chunk);
        onProgress?.call(received, total);
      }

      final archive = ZipDecoder().decodeBytes(builder.takeBytes());
      var expandedBytes = 0;
      var extractedFiles = 0;
      for (final entry in archive) {
        if (!entry.isFile) continue;
        final archivePath = entry.name.replaceAll('\\', '/');
        if (!archivePath.startsWith('platform-tools/')) continue;
        final relative = archivePath.substring('platform-tools/'.length);
        final segments = p.posix.split(relative);
        if (relative.isEmpty ||
            p.posix.isAbsolute(relative) ||
            segments.any((segment) => segment == '..' || segment.isEmpty)) {
          throw const AndroidInstallException(
            'The Platform-Tools archive contains an unsafe path.',
          );
        }
        final outputPath = p.normalize(
          p.joinAll([temporary.path, ...segments]),
        );
        if (!p.isWithin(temporary.path, outputPath)) {
          throw const AndroidInstallException(
            'The Platform-Tools archive contains an unsafe path.',
          );
        }
        expandedBytes += entry.size;
        extractedFiles++;
        if (expandedBytes > 200 * 1024 * 1024 || extractedFiles > 500) {
          throw const AndroidInstallException(
            'The Platform-Tools archive exceeded extraction limits.',
          );
        }
        final output = File(outputPath);
        await output.parent.create(recursive: true);
        await output.writeAsBytes(entry.content as List<int>, flush: true);
      }
      if (!requiredFiles.every(
        (file) =>
            File(p.join(temporary.path, p.basename(file.path))).existsSync(),
      )) {
        throw const AndroidInstallException(
          'Google’s Platform-Tools archive is missing required ADB files.',
        );
      }

      if (await tools.exists()) await tools.delete(recursive: true);
      await temporary.rename(tools.path);
      await _runAdb(executable.path, ['version']);
      return executable.path;
    } on AndroidInstallException {
      rethrow;
    } on Object catch (error) {
      throw AndroidInstallException(
        'Could not prepare Google Platform-Tools: $error',
      );
    } finally {
      client.close(force: true);
      if (await temporary.exists()) {
        await temporary.delete(recursive: true);
      }
    }
  }

  Future<List<AndroidUsbDevice>> devices() async {
    final adb = await provisionAdb();
    final result = await _runAdb(adb, ['devices', '-l']);
    return AndroidUsbDevice.parseList(result.stdout as String);
  }

  Future<String?> latestAndroidVersion() async {
    final info = await updates.check(
      platform: 'android',
      currentVersion: '0.0.0',
    );
    return info.latestVersion;
  }

  Future<String?> prepareLatestApk({
    void Function(String message)? onStatus,
    void Function(int received, int total)? onProgress,
  }) async {
    onStatus?.call('Checking for the latest Android release…');
    final info = await updates.check(
      platform: 'android',
      currentVersion: '0.0.0',
    );
    final version = info.latestVersion;
    if (version == null) return null;
    await _cachedReleaseApk(
      info,
      expectedVersion: version,
      onStatus: onStatus,
      onProgress: onProgress,
    );
    return version;
  }

  Future<String> installLatest({
    required String serial,
    required String expectedVersion,
    void Function(String message)? onStatus,
    void Function(int received, int total)? onProgress,
  }) async {
    onStatus?.call('Checking phone authorization…');
    final connected = await devices();
    final matchingDevices = connected.where((item) => item.serial == serial);
    final device = matchingDevices.isEmpty ? null : matchingDevices.first;
    if (device == null || !device.isAuthorized) {
      throw const AndroidInstallException(
        'The selected phone is not authorized. Unlock it and allow USB debugging.',
      );
    }

    final info = await updates.check(
      platform: 'android',
      currentVersion: '0.0.0',
    );
    final version = info.latestVersion;
    if (version == null || info.filename == null || info.filename!.isEmpty) {
      throw const AndroidInstallException(
        'There is no Android release available to install yet.',
      );
    }
    if (version != expectedVersion) {
      throw const AndroidInstallException(
        'The latest release changed. Check the version and confirm the install again.',
      );
    }
    final apk = await _cachedReleaseApk(
      info,
      expectedVersion: expectedVersion,
      onStatus: onStatus,
      onProgress: onProgress,
    );

    final adb = await provisionAdb();
    final result = await _runAdb(adb, [
      '-s',
      serial,
      'install',
      '-r',
      apk.path,
    ], timeout: const Duration(minutes: 3));
    final output = '${result.stdout}\n${result.stderr}'.trim();
    if (!output.contains('Success')) {
      throw AndroidInstallException(
        'ADB did not confirm the install. Existing phone data was not '
        'intentionally removed.\n${_usefulOutput(output)}',
      );
    }
    return version;
  }

  Future<File> _cachedReleaseApk(
    AppUpdateInfo info, {
    required String expectedVersion,
    void Function(String message)? onStatus,
    void Function(int received, int total)? onProgress,
  }) async {
    final version = info.latestVersion;
    final filename = info.filename;
    if (version == null || filename == null || filename.isEmpty) {
      throw const AndroidInstallException(
        'There is no Android release available to install yet.',
      );
    }
    if (version != expectedVersion) {
      throw const AndroidInstallException(
        'The latest release changed. Check the version and confirm the install again.',
      );
    }
    if (!RegExp(
      r'^[A-Za-z0-9._-]+\.apk$',
      caseSensitive: false,
    ).hasMatch(filename)) {
      throw const AndroidInstallException(
        'The latest Android release has an invalid filename.',
      );
    }
    final expectedHash = info.sha256;
    if (expectedHash == null ||
        !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(expectedHash)) {
      throw const AndroidInstallException(
        'The latest Android release has no valid SHA-256 checksum.',
      );
    }

    final support = await _supportDirectory;
    final cacheRoot = Directory(
      p.join(support.path, 'android-installer', 'apk-cache'),
    );
    final hash = expectedHash.toLowerCase();
    final releaseDirectory = Directory(p.join(cacheRoot.path, hash));
    final cachedApk = File(p.join(releaseDirectory.path, filename));
    if (await cachedApk.exists()) {
      final cachedHash = await sha256.bind(cachedApk.openRead()).first;
      if (cachedHash.toString().toLowerCase() == hash) {
        onStatus?.call(
          'Verified Kontaa v$version is ready from this computer’s cache.',
        );
        await _removeOldApkCache(cacheRoot, hash);
        return cachedApk;
      }
      await cachedApk.delete();
    }

    await releaseDirectory.create(recursive: true);
    onStatus?.call('Downloading Kontaa v$version…');
    final apkPath = await updates.download(
      info,
      directory: releaseDirectory.path,
      onProgress: onProgress,
    );
    final downloadedApk = File(apkPath);
    onStatus?.call('Verifying the APK checksum…');
    final actualHash = await sha256.bind(downloadedApk.openRead()).first;
    if (actualHash.toString().toLowerCase() != hash) {
      if (await downloadedApk.exists()) await downloadedApk.delete();
      throw const AndroidInstallException(
        'The downloaded APK checksum did not match. The phone was not changed.',
      );
    }
    await _removeOldApkCache(cacheRoot, hash);
    return downloadedApk;
  }

  Future<void> _removeOldApkCache(Directory root, String keepHash) async {
    if (!await root.exists()) return;
    await for (final entity in root.list(followLinks: false)) {
      if (entity is Directory && p.basename(entity.path) != keepHash) {
        await entity.delete(recursive: true);
      }
    }
  }

  Future<void> openDeveloperOptions(String serial) async {
    final adb = await provisionAdb();
    await _runAdb(adb, [
      '-s',
      serial,
      'shell',
      'am',
      'start',
      '-a',
      'android.settings.APPLICATION_DEVELOPMENT_SETTINGS',
    ]);
  }

  Future<ProcessResult> _runAdb(
    String executable,
    List<String> arguments, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    try {
      final result = await Process.run(
        executable,
        arguments,
        runInShell: false,
        workingDirectory: File(executable).parent.path,
      ).timeout(timeout);
      if (result.exitCode != 0) {
        final output = '${result.stderr}\n${result.stdout}'.trim();
        throw AndroidInstallException(
          _usefulOutput(output).isEmpty
              ? 'ADB failed with exit code ${result.exitCode}.'
              : _usefulOutput(output),
        );
      }
      return result;
    } on AndroidInstallException {
      rethrow;
    } on Object catch (error) {
      throw AndroidInstallException('Could not run ADB: $error');
    }
  }

  static String _usefulOutput(String output) {
    final lines = output
        .split(RegExp(r'[\r\n]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    return lines.take(8).join('\n');
  }
}
