import 'package:flutter/material.dart';

/// Single source of truth for every color in the app.
///
/// Change a value here and the entire application reflects it. Never hardcode
/// a color anywhere else in the codebase.
class AppColors {
  AppColors._();

  // Brand
  static const Color primary = Color(0xFF0D00FF); // electric blue
  static const Color primaryDark = Color(0xFF0500A6);
  static const Color logoGreen = Color(0xFF72BA1D); // matches the brand mark
  static const Color accent = Color(0xFFF9A825); // yellow
  static const Color danger = Color(0xFFC62828);
  static const Color warning = Color(0xFFEF6C00);
  static const Color success = Color(0xFF2E7D32);
  static const Color info = Color(0xFF1565C0);

  // Neutrals
  static const Color bg = Color(0xFFF5F5F5);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceAlt = Color(0xFFEEEEEE);
  static const Color border = Color(0xFFBDBDBD);
  static const Color textPrimary = Color(0xFF111111);
  static const Color textSecondary = Color(0xFF555555);
  static const Color textDisabled = Color(0xFF9E9E9E);

  // Dark mode equivalents
  static const Color bgDark = Color(0xFF121212);
  static const Color surfaceDark = Color(0xFF1E1E1E);
  static const Color surfaceAltDark = Color(0xFF2A2A2A);
  static const Color borderDark = Color(0xFF3D3D3D);
}
