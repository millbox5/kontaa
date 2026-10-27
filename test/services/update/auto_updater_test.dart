import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/data/remote/update_api.dart';
import 'package:kontaa/services/update/auto_updater.dart';
import 'package:path/path.dart' as p;

/// Serves one prepared package instead of talking to a server.
class _FakeService extends AppUpdateService {
  _FakeService(this.package, {this.sha})
    : super(client: DioClient(config: const AppConfig()));

  static const version = '1.5.0+1500';

  final File package;

  /// Overrides the real checksum, to simulate a damaged download.
  final String? sha;
  int downloads = 0;

  @override
  Future<AppUpdateInfo> check({
    String? platform,
    String currentVersion = '',
  }) async => AppUpdateInfo(
    upToDate: false,
    currentVersion: currentVersion,
    platform: 'linux',
    latestVersion: version,
    filename: p.basename(package.path),
    sha256: sha ?? sha256.convert(await package.readAsBytes()).toString(),
  );

  @override
  Future<String> download(
    AppUpdateInfo info, {
    required String directory,
    void Function(int received, int total)? onProgress,
  }) async {
    downloads++;
    final target = p.join(directory, info.filename!);
    await package.copy(target);
    return target;
  }
}

/// Answers update checks with a newer release, but 404s the download.
class _MissingFileAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (options.uri.path.endsWith('/download')) {
      return ResponseBody.fromString('', HttpStatus.notFound);
    }
    return ResponseBody.fromString(
      jsonEncode({
        'upToDate': false,
        'currentVersion': '1.4.3+1403',
        'platform': 'linux',
        'latestVersion': '1.5.0+1500',
        'filename': 'app.tar.gz',
        'sha256': 'deadbeef',
      }),
      HttpStatus.ok,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

File _tarGz(
  Directory dir,
  Map<String, String> files, {
  String name = 'app.tar.gz',
}) {
  final archive = Archive();
  for (final entry in files.entries) {
    final bytes = entry.value.codeUnits;
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes)..mode = 0x1ed);
  }
  final tar = TarEncoder().encode(archive);
  final file = File(p.join(dir.path, name))
    ..writeAsBytesSync(GZipEncoder().encode(tar));
  return file;
}

void main() {
  late Directory temp;
  late Directory install;
  late String exe;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('kontaa_update_test');
    install = Directory(p.join(temp.path, 'install'))..createSync();
    exe = p.join(install.path, 'rssms');
    File(exe).writeAsStringSync('old');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  AutoUpdater updater(
    AppUpdateService service, {
    String current = '1.4.3+1403',
  }) => AutoUpdater(
    service: service,
    root: Directory(p.join(temp.path, 'updates'))..createSync(),
    currentVersion: current,
    executable: exe,
  );

  group('versions', () {
    test('compares major, minor, patch and build', () {
      expect(isNewer('1.5.0', '1.4.9'), isTrue);
      expect(isNewer('1.4.3+1404', '1.4.3+1403'), isTrue);
      expect(isNewer('1.4.3', '1.4.3+1403'), isFalse);
      expect(isNewer('v2.0.0', '1.9.9+99'), isTrue);
      expect(isNewer('1.4.2+9999', '1.4.3+1'), isFalse);
      expect(sameVersion('1.4.3', '1.4.3+1403'), isTrue);
    });
  });

  test('downloads, verifies and unpacks a Linux update', () async {
    if (!Platform.isLinux) return;
    final package = _tarGz(temp, {
      'bundle/rssms': 'new',
      'bundle/lib/libapp.so': 'lib',
    });
    final u = updater(_FakeService(package));

    final result = await u.checkAndStage();

    expect(result, isA<UpdateReady>());
    final state = await u.readState();
    expect(state.stagedVersion, '1.5.0+1500');
    expect(File(p.join(state.stagedPath!, 'rssms')).readAsStringSync(), 'new');
    expect(
      File(p.join(state.stagedPath!, 'lib', 'libapp.so')).existsSync(),
      isTrue,
    );

    // A second check reuses the staged copy instead of downloading again.
    final service = _FakeService(package);
    await updater(service).checkAndStage();
    expect(service.downloads, 0);
  });

  test('a download that does not match its checksum is thrown away', () async {
    final package = _tarGz(temp, {'bundle/rssms': 'new'});
    final u = updater(_FakeService(package, sha: 'deadbeef'));

    await expectLater(u.checkAndStage(), throwsA(isA<UpdateFailure>()));
    expect((await u.readState()).hasStaged, isFalse);
  });

  test('a package that writes outside its folder is refused', () async {
    final package = _tarGz(temp, {'../../evil': 'x', 'bundle/rssms': 'new'});
    final u = updater(_FakeService(package));

    await expectLater(u.checkAndStage(), throwsA(isA<UpdateFailure>()));
    expect(File(p.join(temp.path, 'evil')).existsSync(), isFalse);
  });

  test('a package without the app is refused', () async {
    final package = _tarGz(temp, {'bundle/readme.txt': 'hi'});
    await expectLater(
      updater(_FakeService(package)).checkAndStage(),
      throwsA(isA<UpdateFailure>()),
    );
  });

  test(
    'after the install, launch cleans up and remembers the version',
    () async {
      if (!Platform.isLinux) return;
      final package = _tarGz(temp, {'bundle/rssms': 'new'});
      await updater(_FakeService(package)).checkAndStage();

      // The app now runs as the new version.
      final relaunched = updater(_FakeService(package), current: '1.5.0+1500');
      expect(await relaunched.applyOnLaunch(), isFalse);
      final state = await relaunched.readState();
      expect(state.hasStaged, isFalse);
      expect(state.appliedVersion, '1.5.0+1500');
    },
  );

  test(
    'automatic updates switched off leave the staged update alone',
    () async {
      if (!Platform.isLinux) return;
      final package = _tarGz(temp, {'bundle/rssms': 'new'});
      final u = updater(_FakeService(package));
      await u.checkAndStage();
      await u.setAutoUpdate(false);

      expect(await u.applyOnLaunch(), isFalse);
      expect((await u.readState()).hasStaged, isTrue);
    },
  );

  test(
    'a download the server cannot find surfaces as a not-found error',
    () async {
      final client = DioClient(
        config: const AppConfig(),
        dio: Dio()..httpClientAdapter = _MissingFileAdapter(),
      );
      final u = updater(AppUpdateService(client: client));

      await expectLater(
        u.checkAndStage(),
        throwsA(
          isA<UpdateFileNotFound>().having(
            (error) => error.filename,
            'filename',
            'app.tar.gz',
          ),
        ),
      );
      expect((await u.readState()).hasStaged, isFalse);
    },
  );

  test('a 404 from the update server is a not-found error', () async {
    final client = DioClient(
      config: const AppConfig(),
      dio: Dio()..httpClientAdapter = _MissingFileAdapter(),
    );

    await expectLater(
      client.download(
        '/api/v1/app/download?file=x.zip',
        p.join(temp.path, 'x.zip'),
      ),
      throwsA(
        isA<UpdateFileNotFound>().having(
          (error) => error.filename,
          'filename',
          contains('x.zip'),
        ),
      ),
    );
  });

  test('the Linux helper copies the new files over and relaunches', () async {
    if (!Platform.isLinux) return;
    final staged = Directory(p.join(temp.path, 'staged'))..createSync();
    final marker = p.join(temp.path, 'relaunched');
    // The "new app" proves it was started by writing a marker file.
    File(
      p.join(staged.path, 'rssms'),
    ).writeAsStringSync('#!/bin/sh\necho started > "$marker"\n');
    File(p.join(staged.path, 'data.txt')).writeAsStringSync('v2');
    final log = p.join(temp.path, 'update.log');
    final script = File(p.join(temp.path, 'apply.sh'))
      ..writeAsStringSync(
        AutoUpdater.linuxScriptForTest(
          src: staged.path,
          dst: install.path,
          exe: 'rssms',
          log: log,
        ),
      );

    // A process id that is not running, so the helper does not wait.
    final result = await Process.run('/bin/sh', [script.path, '999999']);
    expect(result.exitCode, 0);

    expect(File(p.join(install.path, 'data.txt')).readAsStringSync(), 'v2');
    expect(File(exe).readAsStringSync(), contains('echo started'));
    for (var i = 0; i < 50 && !File(marker).existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(
      File(marker).existsSync(),
      isTrue,
      reason: 'the app was not relaunched',
    );
    expect(File(log).readAsStringSync(), contains('updated'));
  });
}
