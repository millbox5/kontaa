import 'package:flutter/material.dart';

/// Centralized typography configuration.
///
/// Space Grotesk is bundled as an asset (see pubspec.yaml) and used everywhere.
/// Never hardcode a font family in a widget — always reference AppTypography.
class AppTypography {
  AppTypography._();

  static const String fontFamily = 'Gilroy';

  static const TextStyle displayLarge = TextStyle(
    fontFamily: fontFamily,
    fontSize: 57.0,
    fontWeight: FontWeight.w400,
    height: 1.12,
  );

  static const TextStyle headlineMedium = TextStyle(
    fontFamily: fontFamily,
    fontSize: 32.0,
    fontWeight: FontWeight.w700,
    height: 1.2,
  );

  static const TextStyle titleLarge = TextStyle(
    fontFamily: fontFamily,
    fontSize: 22.0,
    fontWeight: FontWeight.w500,
    height: 1.27,
  );

  static const TextStyle bodyMedium = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15.0,
    fontWeight: FontWeight.w400,
    height: 1.4,
  );

  static const TextStyle labelSmall = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12.0,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.4,
  );

  /// Tabular figures so stock quantities align in tables.
  static const TextStyle monoNumber = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15.0,
    fontWeight: FontWeight.w500,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Builds the Material [TextTheme] wired to Space Grotesk.
  static TextTheme textTheme(Color primary, Color secondary) {
    return const TextTheme().copyWith(
      displayLarge: displayLarge.copyWith(color: primary),
      displayMedium: displayLarge.copyWith(fontSize: 45, color: primary),
      displaySmall: displayLarge.copyWith(fontSize: 36, color: primary),
      headlineMedium: headlineMedium.copyWith(color: primary),
      headlineSmall: headlineMedium.copyWith(fontSize: 24, color: primary),
      titleLarge: titleLarge.copyWith(color: primary),
      titleMedium: titleLarge.copyWith(fontSize: 16, color: primary),
      titleSmall: titleLarge.copyWith(fontSize: 14, color: primary),
      bodyLarge: bodyMedium.copyWith(fontSize: 16, color: primary),
      bodyMedium: bodyMedium.copyWith(color: primary),
      bodySmall: bodyMedium.copyWith(fontSize: 13, color: secondary),
      labelLarge: labelSmall.copyWith(fontSize: 14, color: primary),
      labelMedium: labelSmall.copyWith(color: secondary),
      labelSmall: labelSmall.copyWith(color: secondary),
    );
  }
}
