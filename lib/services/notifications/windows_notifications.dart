import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:win_toast/win_toast.dart';

class WindowsNotifications {
  Future<bool>? _initialization;

  Future<void> show({
    required String id,
    required String title,
    required String body,
  }) async {
    if (kIsWeb || !Platform.isWindows) return;
    if (!await (_initialization ??= _initialize())) return;

    final escapedTitle = _escapeXml(title);
    final escapedBody = _escapeXml(body);
    final xml =
        '''
<toast>
  <visual>
    <binding template="ToastGeneric">
      <text>$escapedTitle</text>
      ${escapedBody.isEmpty ? '' : '<text>$escapedBody</text>'}
    </binding>
  </visual>
</toast>
''';
    try {
      await WinToast.instance().showCustomToast(
        xml: xml,
        tag: id,
        group: 'kontaa',
      );
    } on Object catch (error, stack) {
      AppLogger.warning(
        'Could not show Windows notification: $error',
        stackTrace: stack,
      );
    }
  }

  Future<bool> _initialize() async {
    try {
      final available = await WinToast.instance().initialize(
        aumId: 'com.kontaa.app',
        displayName: 'Kontaa',
        iconPath: Platform.resolvedExecutable,
      );
      if (!available) {
        AppLogger.warning('Windows notifications are not available.');
      }
      return available;
    } on Object catch (error, stack) {
      AppLogger.warning(
        'Could not initialize Windows notifications: $error',
        stackTrace: stack,
      );
      return false;
    }
  }

  static String _escapeXml(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
