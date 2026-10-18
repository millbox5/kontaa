import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// Decorative chevron-pattern strip shown at the top of every screen.
///
/// Purely ornamental: the pattern asset is a wide horizontal band, scaled
/// with [BoxFit.cover] so it fills any width without distortion.
class PatternTopBar extends StatelessWidget {
  const PatternTopBar({super.key, this.height = 14});

  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: SvgPicture.asset(
        'assets/images/top_pattern.svg',
        fit: BoxFit.cover,
        alignment: Alignment.centerLeft,
        excludeFromSemantics: true,
      ),
    );
  }
}
