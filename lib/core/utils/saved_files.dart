import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// The folder a user-triggered download is saved to.
///
/// The system Downloads directory when there is one; on a phone, or any
/// platform without one, the app's own support directory.
Future<Directory> savedFilesDirectory() async {
  final downloads = await getDownloadsDirectory();
  if (downloads != null) return downloads;
  return getApplicationSupportDirectory();
}

/// The folder the app itself writes downloads to.
///
/// Keeping app output in its own subfolder means the Files screen can list
/// what Kontaa saved without showing the user's unrelated downloads.
Future<Directory> appFilesDirectory() async {
  final base = await savedFilesDirectory();
  final directory = Directory('${base.path}${Platform.pathSeparator}Kontaa');
  if (!await directory.exists()) {
    await directory.create(recursive: true);
  }
  return directory;
}

/// Opens [path] in the platform's default application.
///
/// Best effort, for files the app cannot render itself (installers, archives).
Future<void> openSavedFile(String path) async {
  try {
    if (Platform.isWindows) {
      await Process.run('cmd', ['/c', 'start', '', path]);
    } else if (Platform.isMacOS) {
      await Process.run('open', [path]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [path]);
    }
  } catch (_) {
    // Nothing opened; the caller still shows the file in the Files screen.
  }
}

/// Opens the folder containing [path] with the file selected where the platform
/// can do that.
///
/// Best effort: a desktop without a file manager still has the file on disk,
/// and the caller has already told the user where it is.
Future<void> revealSavedFile(String path) async {
  try {
    if (Platform.isWindows) {
      await Process.run('explorer', ['/select,', path]);
    } else if (Platform.isMacOS) {
      await Process.run('open', ['-R', path]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [File(path).parent.path]);
    }
  } catch (_) {
    // Nothing to reveal; the saved path is already on screen.
  }
}
