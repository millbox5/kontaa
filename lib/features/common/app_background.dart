import 'package:flutter/material.dart';
import 'package:rssms/core/theme/app_colors.dart';

/// Full-bleed backdrop image shown behind every screen.
///
/// The art (`assets/images/bg.jpg`) is a healthy-state seamless pattern
/// recoloured to the brand blue and composited over the app background, so it
/// reads as a gentle texture rather than competing with the content. Tune
/// [opacity] if you ever want it fainter; the shipped art is already subtle,
/// so the default is fully opaque.
///
/// The whole `assets/images/` folder is bundled, so no pubspec change is
/// needed for the file. If the file is missing the widget simply renders
/// nothing.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, this.opacity = 1.0});

  /// How strongly the backdrop art shows through, 0..1.
  final double opacity;

  static const String assetPath = 'assets/images/bg.jpg';

  @override
  Widget build(BuildContext context) {
    final image = Image.asset(
      assetPath,
      fit: BoxFit.cover,
      alignment: Alignment.topCenter,
      filterQuality: FilterQuality.medium,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );

    return IgnorePointer(
      child: opacity >= 1.0
          ? image
          : Opacity(opacity: opacity, child: image),
    );
  }
}

/// Convenience: the theme background colour with the [AppBackground] art on
/// top, ready to drop behind any screen that is not hosted in the [AppShell]
/// (for example the splash or fatal-error screens).
class ThemedAppBackground extends StatelessWidget {
  const ThemedAppBackground({super.key, this.opacity = 1.0});

  final double opacity;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppColors.bg,
      child: AppBackground(opacity: opacity),
    );
  }
}
