import 'package:material_ui/material_ui.dart';

/// Design System Tokens for BVĐK Khánh Hòa Admin Portal.
/// - Light Theme: Clinical Day (neutral daylight paper & hairline chrome)
/// - Dark Theme: Night Shift Graphite (calm cool-graphite & Clinical Teal)
class AppColors {
  AppColors._();

  // ==========================================
  // STATIC DARK TOKENS (Night Shift Graphite)
  // ==========================================
  static const Color darkBackground = Color(0xFF141517);
  static const Color darkSurface = Color(0xFF191B1E);
  static const Color darkSurfaceContainerHigh = Color(0xFF22252A);
  static const Color darkSurfaceDark = Color(0xFF101113);
  static const Color darkSurfaceHighlight = Color(0xFF2A2E35);
  static const Color darkBorder = Color(0x14EDEEF0);
  static const Color darkBorderLight = Color(0x1FEDEEF0);

  static const Color darkPrimary = Color(0xFF2AB5A3);
  static const Color darkPrimaryLight = Color(0xFF47C7B6);
  static const Color darkPrimaryDark = Color(0xFF0F766E);
  static const Color darkPrimaryButtonText = Color(0xFF0A1A18);

  static const Color darkTextPrimary = Color(0xFFEDEEF0);
  static const Color darkTextSecondary = Color(0xFFA5ABB4);
  static const Color darkTextMuted = Color(0xFF9399A2);

  // ==========================================
  // STATIC LIGHT TOKENS (Clinical Day)
  // ==========================================
  static const Color lightBackground = Color(0xFFF8F9FA);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurfaceContainerHigh = Color(0xFFF0F2F4);
  static const Color lightSurfaceDark = Color(0xFFF0F2F4);
  static const Color lightSurfaceHighlight = Color(0xFFE6E8EB);
  static const Color lightBorder = Color(0x1416181B);
  static const Color lightBorderLight = Color(0x2416181B);

  static const Color lightPrimary = Color(0xFF0F766E);
  static const Color lightPrimaryLight = Color(0xFF0F766E);
  static const Color lightPrimaryDark = Color(0xFF115E59);
  static const Color lightPrimaryButtonText = Color(0xFFFFFFFF);

  static const Color lightTextPrimary = Color(0xFF16181B);
  static const Color lightTextSecondary = Color(0xFF4B515A);
  static const Color lightTextMuted = Color(0xFF5E646D);

  // ==========================================
  // SEMANTIC STATUS COLORS (Toned for Palette)
  // ==========================================
  static const Color success = Color(0xFF4CC38A);
  static const Color successLight = Color(0xFF4CC38A);
  static const Color warning = Color(0xFFD99B26);
  static const Color danger = Color(0xFFE5484D);
  static const Color info = Color(0xFF5B9BD5);

  static const Color lightSuccess = Color(0xFF15803D);
  static const Color lightWarning = Color(0xFFB45309);
  static const Color lightDanger = Color(0xFFDC2626);
  static const Color lightInfo = Color(0xFF0369A1);

  // Backward compatibility static getters (defaults to dark)
  static const Color background = darkBackground;
  static const Color surface = darkSurface;
  static const Color surfaceContainerHigh = darkSurfaceContainerHigh;
  static const Color surfaceDark = darkSurfaceDark;
  static const Color surfaceHighlight = darkSurfaceHighlight;
  static const Color border = darkBorder;
  static const Color borderLight = darkBorderLight;
  static const Color primary = darkPrimary;
  static const Color primaryLight = darkPrimaryLight;
  static const Color primaryDark = darkPrimaryDark;
  static const Color primaryButtonText = darkPrimaryButtonText;
  static const Color textPrimary = darkTextPrimary;
  static const Color textSecondary = darkTextSecondary;
  static const Color textMuted = darkTextMuted;

  /// Dynamic Theme Token Resolution
  static AppColorPalette of(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return isDark ? darkPalette : lightPalette;
  }

  static const AppColorPalette darkPalette = AppColorPalette(
    isDark: true,
    background: darkBackground,
    surface: darkSurface,
    surfaceContainerHigh: darkSurfaceContainerHigh,
    surfaceDark: darkSurfaceDark,
    surfaceHighlight: darkSurfaceHighlight,
    border: darkBorder,
    borderLight: darkBorderLight,
    primary: darkPrimary,
    primaryLight: darkPrimaryLight,
    primaryDark: darkPrimaryDark,
    primaryButtonText: darkPrimaryButtonText,
    textPrimary: darkTextPrimary,
    textSecondary: darkTextSecondary,
    textMuted: darkTextMuted,
    success: success,
    warning: warning,
    danger: danger,
    info: info,
  );

  static const AppColorPalette lightPalette = AppColorPalette(
    isDark: false,
    background: lightBackground,
    surface: lightSurface,
    surfaceContainerHigh: lightSurfaceContainerHigh,
    surfaceDark: lightSurfaceDark,
    surfaceHighlight: lightSurfaceHighlight,
    border: lightBorder,
    borderLight: lightBorderLight,
    primary: lightPrimary,
    primaryLight: lightPrimaryLight,
    primaryDark: lightPrimaryDark,
    primaryButtonText: lightPrimaryButtonText,
    textPrimary: lightTextPrimary,
    textSecondary: lightTextSecondary,
    textMuted: lightTextMuted,
    success: lightSuccess,
    warning: lightWarning,
    danger: lightDanger,
    info: lightInfo,
  );
}

/// Dynamic Theme Color Palette Object
class AppColorPalette {
  final bool isDark;
  final Color background;
  final Color surface;
  final Color surfaceContainerHigh;
  final Color surfaceDark;
  final Color surfaceHighlight;
  final Color border;
  final Color borderLight;
  final Color primary;
  final Color primaryLight;
  final Color primaryDark;
  final Color primaryButtonText;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color success;
  final Color warning;
  final Color danger;
  final Color info;

  const AppColorPalette({
    required this.isDark,
    required this.background,
    required this.surface,
    required this.surfaceContainerHigh,
    required this.surfaceDark,
    required this.surfaceHighlight,
    required this.border,
    required this.borderLight,
    required this.primary,
    required this.primaryLight,
    required this.primaryDark,
    required this.primaryButtonText,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.success,
    required this.warning,
    required this.danger,
    required this.info,
  });
}
