import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:rssms/core/config/constants.dart';
import 'package:rssms/core/config/env.dart';
import 'package:rssms/core/theme/app_theme.dart';
import 'package:rssms/core/theme/app_typography.dart';
import 'package:rssms/features/shell/app_shell.dart';
import 'package:rssms/features/shell/providers/shell_providers.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // The UI is English-only and the bundled font is Latin-only, so pin intl to
  // `en_US`. Without this, `DateFormat`/`NumberFormat` follow the machine's
  // system locale and a Chinese locale would emit glyphs the font can't draw,
  // leaving the platform to substitute a CJK fallback font.
  Intl.defaultLocale = 'en_US';

  // Debug builds talk to a locally running backend (`uvicorn` on port 8000);
  // release builds use the environment baked in with --dart-define=RSSMS_ENV.
  final appConfig = AppConfig.fromEnvironment(
    defaultEnvironment:
        kDebugMode ? Environment.development : Environment.production,
  );

  runApp(RssmsApp(config: appConfig));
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
      overrides: [
        appConfigProvider.overrideWithValue(config),
        ...overrides,
      ],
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
