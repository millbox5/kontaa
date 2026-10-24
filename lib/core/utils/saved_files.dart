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
