import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:crypto/crypto.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/config/constants.dart';
import '../../core/logging/app_logger.dart';
import '../../data/remote/update_api.dart';

/// What the updater remembers between runs, in `updates/state.json`.
///
/// Kept in a plain file rather than the database so the "apply the staged
/// update" step can run at launch before anything else is opened.
class UpdateState {
  const UpdateState({
    this.autoUpdate = true,
    this.stagedVersion,
    this.stagedPath,
    this.attempts = 0,
    this.appliedVersion,
  });

  /// Whether updates download and install without being asked.
  final bool autoUpdate;

  /// A downloaded, verified update waiting to be installed.
  final String? stagedVersion;

  /// Desktop: the unpacked app folder. Android: the APK file.
  final String? stagedPath;

  /// How many times installing [stagedVersion] has been tried. Stops a broken
  /// update from restarting the app forever.
  final int attempts;

  /// Set after an install, so the next launch can say "Updated to …".
  final String? appliedVersion;

  bool get hasStaged =>
      stagedVersion != null && (stagedPath?.isNotEmpty ?? false);

  UpdateState copyWith({
    bool? autoUpdate,
    String? stagedVersion,
    String? stagedPath,
    int? attempts,
    String? appliedVersion,
    bool clearStaged = false,
    bool clearApplied = false,
  }) => UpdateState(
    autoUpdate: autoUpdate ?? this.autoUpdate,
    stagedVersion: clearStaged ? null : stagedVersion ?? this.stagedVersion,
    stagedPath: clearStaged ? null : stagedPath ?? this.stagedPath,
    attempts: clearStaged ? 0 : attempts ?? this.attempts,
    appliedVersion: clearApplied ? null : appliedVersion ?? this.appliedVersion,
  );

  Map<String, Object?> toJson() => {
    'autoUpdate': autoUpdate,
    'stagedVersion': stagedVersion,
    'stagedPath': stagedPath,
    'attempts': attempts,
    'appliedVersion': appliedVersion,
  };

  factory UpdateState.fromJson(Map<String, Object?> json) => UpdateState(
    autoUpdate: json['autoUpdate'] != false,
    stagedVersion: json['stagedVersion'] as String?,
    stagedPath: json['stagedPath'] as String?,
    attempts: (json['attempts'] as num?)?.toInt() ?? 0,
    appliedVersion: json['appliedVersion'] as String?,
  );
}

/// The result of looking for an update.
sealed class UpdateCheck {
  const UpdateCheck();
}

class UpToDate extends UpdateCheck {
  const UpToDate();
}

/// Downloaded, verified and ready to install.
class UpdateReady extends UpdateCheck {
  const UpdateReady(this.version, {this.notes});
  final String version;
  final String? notes;
}

/// This install cannot replace itself (for example it lives in a folder the
/// user cannot write to). The file was saved for a manual install.
class UpdateManual extends UpdateCheck {
  const UpdateManual(this.version, this.path, this.reason);
  final String version;
  final String path;
  final String reason;
}

/// Raised when a download or install step fails, with a message to show.
class UpdateFailure implements Exception {
  const UpdateFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Checks for, downloads, verifies and installs app updates.
///
/// * Windows and Linux ship as a zip / tar.gz of the app folder. The update is
///   unpacked next to the app and copied over it by a small helper script
///   that waits for the app to close, then starts it again.
/// * Android ships as an APK, handed to the system installer, which always
///   asks the user to confirm.
class AutoUpdater {
  AutoUpdater({
    required this.service,
    Directory? root,
    String? currentVersion,
    String? executable,
  }) : _rootOverride = root,
       currentVersion = currentVersion ?? AppConstants.appVersion,
       _executable = executable ?? Platform.resolvedExecutable;

  final AppUpdateService service;
  final String currentVersion;
  final String _executable;
  final Directory? _rootOverride;
  Directory? _root;

  /// Installs that fail this many times stop being retried automatically.
  static const int maxAttempts = 2;

  static bool get isDesktop => Platform.isWindows || Platform.isLinux;
  static bool get isSupported => isDesktop || Platform.isAndroid;

  Future<Directory> get root async {
    final existing = _root ?? _rootOverride;
    if (existing != null) return _root = existing;
    final support = await getApplicationSupportDirectory();
    final dir = Directory(p.join(support.path, 'updates'));
    await dir.create(recursive: true);
    return _root = dir;
  }

  // ------------------------------------------------------------------ state

  Future<File> _stateFile() async =>
      File(p.join((await root).path, 'state.json'));

  Future<UpdateState> readState() async {
    try {
      final file = await _stateFile();
      if (!await file.exists()) return const UpdateState();
      final json = jsonDecode(await file.readAsString());
      if (json is Map<String, Object?>) return UpdateState.fromJson(json);
    } on Object catch (error) {
      AppLogger.warning('Update state unreadable, starting fresh: $error');
    }
    return const UpdateState();
  }

  Future<void> writeState(UpdateState state) async {
    final file = await _stateFile();
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(state.toJson()), flush: true);
    await temp.rename(file.path);
  }

  Future<void> setAutoUpdate(bool enabled) async =>
      writeState((await readState()).copyWith(autoUpdate: enabled));

  // ------------------------------------------------------------------ launch

  /// Runs before the UI starts. Installs a staged desktop update and returns
  /// true when the caller should exit so the helper can replace the app.
  ///
  /// Also tidies up after a finished install and remembers its version so the
  /// UI can announce it.
  Future<bool> applyOnLaunch() async {
    if (!isDesktop) return false;
    final state = await readState();
    if (!state.hasStaged) return false;

    final staged = state.stagedVersion!;
    if (!isNewer(staged, currentVersion)) {
      // Installed already (or superseded): clean up.
      final applied = sameVersion(staged, currentVersion) ? staged : null;
      await _deleteStaged(state);
      await writeState(
        state.copyWith(clearStaged: true, appliedVersion: applied),
      );
      return false;
    }
    if (!state.autoUpdate || state.attempts >= maxAttempts) return false;
    return installStaged();
  }

  // ------------------------------------------------------------------- check

  /// Looks for an update and, when there is one, downloads and verifies it.
  Future<UpdateCheck> checkAndStage({
    void Function(int received, int total)? onProgress,
  }) async {
    if (!isSupported) return const UpToDate();
    final info = await service.check(currentVersion: currentVersion);
    final latest = info.latestVersion;
    if (info.upToDate || latest == null) return const UpToDate();

    final state = await readState();
    if (state.hasStaged &&
        sameVersion(state.stagedVersion!, latest) &&
        await _exists(state.stagedPath!)) {
      return _readyOrManual(latest, state.stagedPath!, info.notes);
    }

    final downloads = Directory(p.join((await root).path, 'downloads'));
    await downloads.create(recursive: true);
    final file = await service.download(
      info,
      directory: downloads.path,
      onProgress: onProgress,
    );
    await _verify(file, info.sha256);

    final String stagedPath;
    if (Platform.isAndroid) {
      stagedPath = file;
    } else {
      stagedPath = await _unpack(file, latest);
      await _deleteQuietly(File(file));
    }
    await _deleteStaged(state);
    await writeState(
      state.copyWith(
        stagedVersion: latest,
        stagedPath: stagedPath,
        attempts: 0,
      ),
    );
    return _readyOrManual(latest, stagedPath, info.notes);
  }

  Future<UpdateCheck> _readyOrManual(
    String version,
    String path,
    String? notes,
  ) async {
    if (isDesktop && !await _installFolderWritable()) {
      return UpdateManual(
        version,
        path,
        'Kontaa is installed in a folder this account cannot change. Copy '
        'the new files from $path over the app folder, or ask an '
        'administrator to.',
      );
    }
    return UpdateReady(version, notes: notes);
  }

  /// Turns an update error into a friendly UI message. Only 404s are shown
  /// as "file not found"; everything else falls back to a generic retryable
  /// message so the user is never shown a stack trace or raw HTTP detail.
  static String friendlyMessage(Object error) {
    if (error is UpdateFileNotFound) {
      return 'The update file was not found on the server.\n'
          'Check that version ${error.filename} has been released by the '
          'administrator, or try again later.';
    }
    if (error is UpdateFailure) {
      return error.message;
    }
    return 'The update could not be downloaded. Check your internet connection '
        'and try again, or contact support.';
  }

  // ----------------------------------------------------------------- install

  /// Installs the staged update. On desktop this starts the helper and returns
  /// true: the caller must then exit the app. On Android it opens the system
  /// installer and returns false.
  Future<bool> installStaged() async {
    final state = await readState();
    if (!state.hasStaged) return false;
    final path = state.stagedPath!;
    if (!await _exists(path)) {
      await writeState(state.copyWith(clearStaged: true));
      return false;
    }

    if (Platform.isAndroid) {
      final result = await OpenFilex.open(
        path,
        type: 'application/vnd.android.package-archive',
      );
      if (result.type != ResultType.done) {
        throw UpdateFailure(
          'The installer could not be opened: ${result.message}. Allow '
          'Kontaa to install apps in Android settings, then try again.',
        );
      }
      return false;
    }

    if (!await _installFolderWritable()) return false;
    await writeState(state.copyWith(attempts: state.attempts + 1));
    final installDir = File(_executable).parent.path;
    final exeName = p.basename(_executable);
    final log = p.join((await root).path, 'update.log');
    try {
      if (Platform.isWindows) {
        final script = File(p.join((await root).path, 'apply_update.ps1'));
        await script.writeAsString(
          _windowsScript(src: path, dst: installDir, exe: exeName, log: log),
        );
        await Process.start('powershell.exe', [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-WindowStyle',
          'Hidden',
          '-File',
          script.path,
          '-ProcId',
          '$pid',
        ], mode: ProcessStartMode.detached);
      } else {
        final script = File(p.join((await root).path, 'apply_update.sh'));
        await script.writeAsString(
          _linuxScript(src: path, dst: installDir, exe: exeName, log: log),
        );
        await Process.start('/bin/sh', [
          script.path,
          '$pid',
        ], mode: ProcessStartMode.detached);
      }
    } on Object catch (error) {
      throw UpdateFailure('The update could not be started: $error');
    }
    AppLogger.info('Installing update ${state.stagedVersion}; restarting');
    return true;
  }

  // ----------------------------------------------------------------- helpers

  Future<void> _verify(String path, String? expected) async {
    final want = (expected ?? '').trim().toLowerCase();
    if (want.isEmpty) {
      await _deleteQuietly(File(path));
      throw const UpdateFailure(
        'The server did not say what the update should contain, so it was '
        'not installed.',
      );
    }
    final digest = await sha256.bind(File(path).openRead()).first;
    if (digest.toString() != want) {
      await _deleteQuietly(File(path));
      throw const UpdateFailure(
        'The downloaded update was damaged or changed on the way, so it was '
        'not installed. It will be tried again later.',
      );
    }
  }

  /// Unpacks a zip or tar.gz into `updates/staged/<version>` and returns the
  /// folder that holds the app's executable.
  Future<String> _unpack(String archivePath, String version) async {
    final target = Directory(
      p.join((await root).path, 'staged', _safeName(version)),
    );
    if (await target.exists()) await target.delete(recursive: true);
    await target.create(recursive: true);

    final bytes = await File(archivePath).readAsBytes();
    final lower = archivePath.toLowerCase();
    final Archive archive;
    try {
      if (lower.endsWith('.zip')) {
        archive = ZipDecoder().decodeBytes(bytes);
      } else if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
        archive = TarDecoder().decodeBytes(GZipDecoder().decodeBytes(bytes));
      } else {
        throw UpdateFailure(
          'Unknown update package: ${p.basename(archivePath)}',
        );
      }
    } on UpdateFailure {
      rethrow;
    } on Object catch (error) {
      throw UpdateFailure('The update package could not be opened: $error');
    }

    final base = p.normalize(target.absolute.path);
    for (final entry in archive) {
      if (entry.isSymbolicLink) continue;
      final out = p.normalize(p.join(base, entry.name));
      // Refuse entries that would land outside the folder ("zip slip").
      if (!p.isWithin(base, out)) {
        throw const UpdateFailure('The update package is not safe to unpack.');
      }
      if (entry.isDirectory) {
        await Directory(out).create(recursive: true);
        continue;
      }
      final file = File(out);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(entry.content, flush: false);
      if (!Platform.isWindows && (entry.mode & 0x49) != 0) {
        await Process.run('chmod', ['+x', out]);
      }
    }

    final exeName = p.basename(_executable);
    final appDir = await _findDirWith(target, exeName);
    if (appDir == null) {
      throw UpdateFailure(
        'The update package does not contain $exeName, so it was not installed.',
      );
    }
    return appDir;
  }

  Future<String?> _findDirWith(Directory dir, String fileName) async {
    if (await File(p.join(dir.path, fileName)).exists()) return dir.path;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File && p.basename(entity.path) == fileName) {
        return entity.parent.path;
      }
    }
    return null;
  }

  Future<bool> _installFolderWritable() async {
    final probe = File(
      p.join(File(_executable).parent.path, '.kontaa-update-probe'),
    );
    try {
      await probe.writeAsString('ok');
      await probe.delete();
      return true;
    } on Object {
      return false;
    }
  }

  Future<void> _deleteStaged(UpdateState state) async {
    final path = state.stagedPath;
    if (path == null || path.isEmpty) return;
    final staged = Directory(p.join((await root).path, 'staged'));
    // Only ever delete inside our own folder.
    if (Platform.isAndroid) {
      await _deleteQuietly(File(path));
    } else if (await staged.exists()) {
      try {
        await staged.delete(recursive: true);
      } on Object catch (error) {
        AppLogger.debug('Could not remove old update files: $error');
      }
    }
  }

  static Future<bool> _exists(String path) async =>
      await File(path).exists() || await Directory(path).exists();

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on Object {
      // Leftover files are harmless.
    }
  }

  static String _safeName(String value) =>
      value.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  /// Single-quoted shell literal.
  static String _sh(String value) => "'${value.replaceAll("'", r"'\''")}'";

  /// Single-quoted PowerShell literal.
  static String _ps(String value) => "'${value.replaceAll("'", "''")}'";

  /// The Linux helper script, exposed so a test can run it for real.
  @visibleForTesting
  static String linuxScriptForTest({
    required String src,
    required String dst,
    required String exe,
    required String log,
  }) => _linuxScript(src: src, dst: dst, exe: exe, log: log);

  static String _linuxScript({
    required String src,
    required String dst,
    required String exe,
    required String log,
  }) =>
      '''
#!/bin/sh
# Written by Kontaa to install an update. Waits for the app to close, copies
# the new files over it and starts it again.
PID="\$1"
i=0
while kill -0 "\$PID" 2>/dev/null && [ "\$i" -lt 120 ]; do
  sleep 1
  i=\$((i + 1))
done
if cp -a ${_sh('$src/.')} ${_sh('$dst/')} >> ${_sh(log)} 2>&1; then
  chmod +x ${_sh(p.join(dst, exe))}
  echo "updated \$(date)" >> ${_sh(log)}
else
  echo "update copy failed \$(date)" >> ${_sh(log)}
fi
nohup ${_sh(p.join(dst, exe))} >/dev/null 2>&1 &
''';

  static String _windowsScript({
    required String src,
    required String dst,
    required String exe,
    required String log,
  }) =>
      '''
# Written by Kontaa to install an update. Waits for the app to close, copies
# the new files over it and starts it again.
param([int]\$ProcId)
\$src = ${_ps(src)}
\$dst = ${_ps(dst)}
\$log = ${_ps(log)}
try { Wait-Process -Id \$ProcId -Timeout 120 -ErrorAction SilentlyContinue } catch {}
Start-Sleep -Milliseconds 500
robocopy \$src \$dst /E /R:10 /W:1 /NFL /NDL /NJH /NJS /NP | Out-File -Append -FilePath \$log
if (\$LASTEXITCODE -lt 8) {
  Add-Content -Path \$log -Value "updated \$(Get-Date)"
} else {
  Add-Content -Path \$log -Value "update copy failed (\$LASTEXITCODE) \$(Get-Date)"
}
Start-Process -FilePath (Join-Path \$dst ${_ps(exe)})
''';
}

/// Version parts as numbers: `1.4.3+1403` → [1, 4, 3, 1403].
List<int> _parts(String version) {
  final match = RegExp(
    r'^(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?',
  ).firstMatch(version.trim().replaceFirst(RegExp('^v'), ''));
  if (match == null) return const [0, 0, 0, 0];
  return [
    for (var i = 1; i <= 4; i++) int.tryParse(match.group(i) ?? '0') ?? 0,
  ];
}

/// Whether [candidate] is a later version than [current]. The build number
/// only breaks ties when both carry one.
bool isNewer(String candidate, String current) {
  final a = _parts(candidate);
  final b = _parts(current);
  for (var i = 0; i < 3; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  if (a[3] != 0 && b[3] != 0) return a[3] > b[3];
  return false;
}

/// Same major.minor.patch (and build, when both have one).
bool sameVersion(String a, String b) => !isNewer(a, b) && !isNewer(b, a);
