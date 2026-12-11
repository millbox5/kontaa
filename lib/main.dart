import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:kontaa/core/config/constants.dart';
import 'package:kontaa/core/config/env.dart';
import 'package:kontaa/core/logging/app_logger.dart';
import 'package:kontaa/core/theme/app_theme.dart';
import 'package:kontaa/core/theme/app_typography.dart';
import 'package:kontaa/core/network/dio_client.dart';
import 'package:kontaa/data/remote/update_api.dart';
import 'package:kontaa/services/update/auto_updater.dart';
import 'package:kontaa/features/shell/app_shell.dart';
import 'package:kontaa/features/shell/providers/shell_providers.dart';

void main() {
  // Everything below runs inside a guarded zone: a crash that escapes the
  // widget tree is still written to the on-device log file instead of
  // silently killing the app.
  runZonedGuarded<Future<void>>(
    () async {
      final binding = WidgetsFlutterBinding.ensureInitialized();

      FlutterError.onError = (details) {
        FlutterError.presentError(details);
        AppLogger.error(
          'Flutter error',
          error: details.exception,
          stackTrace: details.stack,
        );
      };

      // The UI is English-only and the bundled font is Latin-only, so pin intl to
      // `en_US`. Without this, `DateFormat`/`NumberFormat` follow the machine's
      // system locale and a Chinese locale would emit glyphs the font can't
      // draw, leaving the platform to substitute a CJK fallback font.
      Intl.defaultLocale = 'en_US';

      // Production is the default for every build, debug included. A local
      // backend is opt-in with --dart-define=RSSMS_ENV=development.
      final appConfig = AppConfig.fromEnvironment();

      unawaited(AppLogger.initFileSink());

      // A verified update downloaded last time is installed before the window
      // opens: the helper replaces the files once this process has exited.
      if (kReleaseMode && await _installStagedUpdate(appConfig)) {
        exit(0);
      }

      binding.platformDispatcher.onError = (error, stack) {
        AppLogger.error(
          'Uncaught platform error',
          error: error,
          stackTrace: stack,
        );
        return true;
      };

      runApp(RssmsApp(config: appConfig));
    },
    (error, stack) {
      AppLogger.error('Uncaught zone error', error: error, stackTrace: stack);
    },
  );
}

/// Never stops the app from starting: any problem just skips the install.
Future<bool> _installStagedUpdate(AppConfig config) async {
  try {
    final updater = AutoUpdater(
      service: AppUpdateService(
        client: DioClient(config: config.updateServerConfig),
        config: config,
      ),
    );
    return await updater.applyOnLaunch();
  } on Object catch (error, stack) {
    AppLogger.warning('Staged update skipped: $error', stackTrace: stack);
    return false;
  }
}

class RssmsApp extends StatelessWidget {
  const RssmsApp({
    super.key,
    required this.config,
    this.bootstrap,
    this.overrides = const [],
  });

  final AppConfig config;

  /// Extra provider overrides, used by tests to swap in an in-memory database.
  final List<Override> overrides;

  /// Overrides the startup backend probe. Tests pass a stub so the boot
  /// sequence is deterministic; a real run leaves this null and the shell
  /// probes the API itself.
  final Future<String?> Function()? bootstrap;

  @override
  Widget build(BuildContext context) {
    final themeMode = ThemeMode.light;

    return ProviderScope(
      overrides: [appConfigProvider.overrideWithValue(config), ...overrides],
      child: MaterialApp(
        title: AppConstants.appNameLong,
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        themeMode: themeMode,
        builder: (context, child) {
          return DefaultTextStyle.merge(
            style: const TextStyle(fontFamily: AppTypography.fontFamily),
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: AppShell(bootstrap: bootstrap),
      ),
    );
  }
}
