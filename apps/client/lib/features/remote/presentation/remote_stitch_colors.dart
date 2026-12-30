import 'package:flutter/material.dart';

/// Original `bvdkkh-remote` Stitch design palette preserved for Remote Desktop
/// surfaces inside BVDKKH Workspace.
class RemoteStitchColors {
  const RemoteStitchColors._();

  static const Color bgDark = Color(0xFF0B0F19);
  static const Color surfaceDark = Color(0xFF0F172A);
  static const Color cardDark = Color(0xFF1E293B);
  static const Color elevatedDark = Color(0xFF334155);

  static const Color bgLight = Color(0xFFF1F5F9);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color cardLight = Color(0xFFF8FAFC);
  static const Color idBoxLight = Color(0xFFF0FDFA);

  static const Color clinicalTeal = Color(0xFF0D9488);
  static const Color clinicalTealHover = Color(0xFF0F766E);
  static const Color idTeal = Color(0xFF14B8A6);
  static const Color emergencyRed = Color(0xFFDC2626);
  static const Color roseRed = Color(0xFFE11D48);

  static const Color statusGreen = Color(0xFF10B981);
  static const Color statusAmber = Color(0xFFF59E0B);
  static const Color statusBlue = Color(0xFF0284C7);
  static const Color statusRed = Color(0xFFEF4444);

  static const Color textPrimaryDark = Color(0xFFF8FAFC);
  static const Color textSecondaryDark = Color(0xFF94A3B8);
  static const Color textMutedDark = Color(0xFF64748B);

  static const Color textPrimaryLight = Color(0xFF0F172A);
  static const Color textSecondaryLight = Color(0xFF475569);
  static const Color textMutedLight = Color(0xFF64748B);
  static const Color borderLight = Color(0xFFE2E8F0);

  static const double controlHeight = 40;
  static const double controlRadius = 8;

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color hairlineOf(BuildContext context) => isDark(context)
      ? Colors.white.withValues(alpha: 0.08)
      : borderLight;

  static Color surfaceOf(BuildContext context) =>
      isDark(context) ? surfaceDark : surfaceLight;

  static Color cardOf(BuildContext context) =>
      isDark(context) ? cardDark : cardLight;

  static Color cardHeaderOf(BuildContext context) => isDark(context)
      ? const Color(0xFF1E293B).withValues(alpha: 0.5)
      : const Color(0xFFF1F5F9).withValues(alpha: 0.75);

  static Color idBoxOf(BuildContext context) =>
      isDark(context) ? surfaceDark : idBoxLight;

  static Color canvasOf(BuildContext context) =>
      isDark(context) ? bgDark : bgLight;

  static Color textPrimaryOf(BuildContext context) =>
      isDark(context) ? textPrimaryDark : textPrimaryLight;

  static Color textSecondaryOf(BuildContext context) =>
      isDark(context) ? textSecondaryDark : textSecondaryLight;

  static Color textMutedOf(BuildContext context) =>
      isDark(context) ? textMutedDark : textMutedLight;

  static SwitchThemeData switchTheme(BuildContext context) {
    final dark = isDark(context);
    return SwitchThemeData(
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.white
            : (dark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? clinicalTeal
            : (dark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.transparent
            : (dark
                  ? Colors.white.withValues(alpha: 0.14)
                  : const Color(0xFFCBD5E1)),
      ),
      trackOutlineWidth: const WidgetStatePropertyAll(1),
    );
  }
}
