import 'package:material_ui/material_ui.dart';
import 'package:toastification/toastification.dart';
import '../theme/app_colors.dart';
import '../theme/app_theme.dart';

/// Centralized toast notification service powered by Toastification.
class AppToast {
  AppToast._();

  static ToastificationItem _show(
    BuildContext context, {
    required ToastificationType type,
    required Color accentColor,
    required String title,
    String? description,
    required Duration autoCloseDuration,
  }) {
    final colors = AppColors.of(context);
    return toastification.show(
      context: context,
      type: type,
      style: ToastificationStyle.flat,
      primaryColor: accentColor,
      backgroundColor: colors.surface,
      foregroundColor: colors.textPrimary,
      borderSide: BorderSide(color: colors.border),
      autoCloseDuration: autoCloseDuration,
      title: Text(
        title,
        style: TextStyle(
          color: colors.textPrimary,
          fontWeight: FontWeight.w500,
          fontSize: 13,
        ),
      ),
      description: description != null && description.isNotEmpty
          ? Text(
              description,
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
            )
          : null,
      alignment: Alignment.topRight,
      direction: TextDirection.ltr,
      animationDuration: const Duration(milliseconds: 300),
      borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
      boxShadow: AppDesignTokens.floatingShadow(colors.isDark),
      showProgressBar: true,
      dragToClose: true,
    );
  }

  /// Show success toast notification
  static ToastificationItem success(
    BuildContext context, {
    required String title,
    String? description,
    Duration autoCloseDuration = const Duration(seconds: 4),
  }) {
    final colors = AppColors.of(context);
    return _show(
      context,
      type: ToastificationType.success,
      accentColor: colors.success,
      title: title,
      description: description,
      autoCloseDuration: autoCloseDuration,
    );
  }

  /// Show error / failure toast notification
  static ToastificationItem error(
    BuildContext context, {
    required String title,
    String? description,
    Duration autoCloseDuration = const Duration(seconds: 5),
  }) {
    final colors = AppColors.of(context);
    return _show(
      context,
      type: ToastificationType.error,
      accentColor: colors.danger,
      title: title,
      description: description,
      autoCloseDuration: autoCloseDuration,
    );
  }

  /// Show warning toast notification
  static ToastificationItem warning(
    BuildContext context, {
    required String title,
    String? description,
    Duration autoCloseDuration = const Duration(seconds: 4),
  }) {
    final colors = AppColors.of(context);
    return _show(
      context,
      type: ToastificationType.warning,
      accentColor: colors.warning,
      title: title,
      description: description,
      autoCloseDuration: autoCloseDuration,
    );
  }

  /// Show info toast notification
  static ToastificationItem info(
    BuildContext context, {
    required String title,
    String? description,
    Duration autoCloseDuration = const Duration(seconds: 4),
  }) {
    final colors = AppColors.of(context);
    return _show(
      context,
      type: ToastificationType.info,
      accentColor: colors.primary,
      title: title,
      description: description,
      autoCloseDuration: autoCloseDuration,
    );
  }
}
