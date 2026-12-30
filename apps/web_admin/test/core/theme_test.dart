import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_colors.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/core/theme/theme_cubit.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ThemeCubit Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('Initial theme defaults to dark mode', () {
      final cubit = ThemeCubit();
      expect(cubit.state, equals(ThemeMode.dark));
      expect(cubit.isDarkMode, isTrue);
    });

    test('Toggle theme switches between dark and light', () async {
      final cubit = ThemeCubit();
      expect(cubit.state, equals(ThemeMode.dark));

      cubit.toggleTheme();
      expect(cubit.state, equals(ThemeMode.light));
      expect(cubit.isDarkMode, isFalse);

      cubit.toggleTheme();
      expect(cubit.state, equals(ThemeMode.dark));
      expect(cubit.isDarkMode, isTrue);
    });

    test('Set theme mode explicitly', () async {
      final cubit = ThemeCubit();

      await cubit.setThemeMode(ThemeMode.light);
      expect(cubit.state, equals(ThemeMode.light));

      await cubit.setThemeMode(ThemeMode.system);
      expect(cubit.state, equals(ThemeMode.system));
    });
  });

  group('AppColors Palette Tests', () {
    test('Dark theme palette has expected Night Shift Graphite background', () {
      final palette = AppColors.darkPalette;
      expect(palette.background, equals(const Color(0xFF141517)));
      expect(palette.surface, equals(const Color(0xFF191B1E)));
      expect(palette.textPrimary, equals(const Color(0xFFEDEEF0)));
      expect(palette.primary, equals(const Color(0xFF2AB5A3)));
    });

    test('Light theme palette has expected Clinical Day background', () {
      final palette = AppColors.lightPalette;
      expect(palette.background, equals(const Color(0xFFF8F9FA)));
      expect(palette.surface, equals(const Color(0xFFFFFFFF)));
      expect(palette.textPrimary, equals(const Color(0xFF16181B)));
      expect(palette.primary, equals(const Color(0xFF0F766E)));
    });
  });

  group('AppTheme Configuration Tests', () {
    test('Dark theme ThemeData builds with correct brightness and surface', () {
      final theme = AppTheme.darkTheme;
      expect(theme.brightness, equals(Brightness.dark));
      expect(theme.scaffoldBackgroundColor, equals(const Color(0xFF141517)));
    });

    test('Light theme ThemeData builds with correct brightness and surface',
        () {
      final theme = AppTheme.lightTheme;
      expect(theme.brightness, equals(Brightness.light));
      expect(theme.scaffoldBackgroundColor, equals(const Color(0xFFF8F9FA)));
    });

    test('Interface font is bundled Inter in both themes', () {
      for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        expect(theme.textTheme.bodyMedium?.fontFamily, 'Inter TV');
        expect(theme.primaryTextTheme.labelLarge?.fontFamily, 'Inter TV');
      }
    });

    test('Small text and accent button labels retain readable contrast', () {
      double contrast(Color first, Color second) {
        final a = first.computeLuminance();
        final b = second.computeLuminance();
        return a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
      }

      final light = AppColors.lightPalette;
      for (final surface in [
        light.background,
        light.surface,
        light.surfaceDark,
        light.surfaceHighlight,
      ]) {
        expect(contrast(light.textMuted, surface), greaterThanOrEqualTo(4.5));
      }
      final dark = AppColors.darkPalette;
      for (final surface in [
        dark.background,
        dark.surface,
        dark.surfaceDark,
        dark.surfaceHighlight,
      ]) {
        expect(contrast(dark.textMuted, surface), greaterThanOrEqualTo(4.5));
      }
      for (final theme in [AppTheme.lightTheme, AppTheme.darkTheme]) {
        final scheme = theme.colorScheme;
        expect(contrast(scheme.primary, scheme.onPrimary),
            greaterThanOrEqualTo(4.5));
        expect(contrast(scheme.secondary, scheme.onSecondary),
            greaterThanOrEqualTo(4.5));
      }
    });
  });
}
