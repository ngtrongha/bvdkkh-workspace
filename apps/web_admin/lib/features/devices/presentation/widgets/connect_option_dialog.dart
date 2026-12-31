// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/online_pulse_badge.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../remote/data/services/floating_session_manager.dart';
import '../../../remote/presentation/widgets/web_input_helper.dart';
import '../../data/models/device_model.dart';
import '../../data/repositories/device_repository.dart';

class ConnectOptionDialog extends StatelessWidget {
  final DeviceModel device;

  const ConnectOptionDialog({super.key, required this.device});

  static Future<void> show(BuildContext context, DeviceModel device) {
    return showDialog(
      context: context,
      builder: (ctx) => ConnectOptionDialog(device: device),
    );
  }

  bool _canControl(BuildContext context) {
    try {
      final authState = context.read<AuthBloc>().state;
      if (authState is AuthAuthenticated) {
        return authState.userInfo.hasPermission(AppPermissions.devicesControl);
      }
    } catch (_) {}
    return false;
  }

  String _sessionErrorTitle(Object? statusCode) {
    if (statusCode == 403) return 'Không có quyền điều khiển';
    if (statusCode == 401) return 'Phiên đăng nhập hết hạn';
    return 'Không thể khởi tạo phiên';
  }

  void _openDesktopApp(BuildContext context, String cleanId) async {
    if (!_canControl(context)) {
      AppToast.error(context,
          title: 'Không có quyền',
          description: 'Tài khoản của bạn chưa được cấp quyền điều khiển thiết bị');
      return;
    }
    final String uriStr = 'bvdkkh://$cleanId';
    try {
      final repo = getIt<DeviceRepository>();
      final res = await repo.requestSessionToken(cleanId);
      if (res['denied'] == true) {
        if (context.mounted) {
          AppToast.error(
            context,
            title: _sessionErrorTitle(res['status_code']),
            description: res['message']?.toString() ??
                'Không thể khởi tạo phiên kết nối từ máy chủ',
          );
        }
        return;
      }
    } catch (_) {
      if (context.mounted) {
        AppToast.error(
          context,
          title: 'Không thể khởi tạo phiên',
          description: 'Không thể khởi tạo phiên kết nối từ máy chủ',
        );
      }
      return;
    }

    final uri = Uri.parse(uriStr);
    try {
      final launched = await launchUrl(uri,
          mode: LaunchMode.externalApplication, webOnlyWindowName: '_self');
      if (!launched && context.mounted) {
        AppToast.warning(
          context,
          title: 'Chưa cài ứng dụng',
          description:
              'Không thể mở bvdkkh://$cleanId. Hãy đảm bảo bạn đã cài đặt BVĐKKH - Remote trên máy tính.',
        );
      }
    } catch (_) {
      if (context.mounted) {
        AppToast.warning(
          context,
          title: 'Chưa cài ứng dụng',
          description:
              'Không thể mở bvdkkh://$cleanId. Hãy đảm bảo bạn đã cài đặt BVĐKKH - Remote trên máy tính.',
        );
      }
    }
  }

  void _openWebClient(BuildContext context, String cleanId) async {
    if (!_canControl(context)) {
      AppToast.error(context,
          title: 'Không có quyền',
          description: 'Tài khoản của bạn chưa được cấp quyền điều khiển thiết bị');
      return;
    }
    if (cleanId.isEmpty) {
      Navigator.of(context).pop();
      AppToast.error(context,
          title: 'Lỗi', description: 'ID thiết bị không hợp lệ');
    } else {
      final Map<String, dynamic> res;
      try {
        final repo = getIt<DeviceRepository>();
        res = await repo.requestSessionToken(cleanId);
        if (res['denied'] == true) {
          if (context.mounted) {
            AppToast.error(
              context,
              title: _sessionErrorTitle(res['status_code']),
              description: res['message']?.toString() ??
                  'Không thể khởi tạo phiên kết nối từ máy chủ',
            );
          }
          return;
        }
      } catch (_) {
        if (context.mounted) {
          AppToast.error(
            context,
            title: 'Không thể khởi tạo phiên',
            description: 'Không thể khởi tạo phiên kết nối từ máy chủ',
          );
        }
        return;
      }

      if (context.mounted) {
        Navigator.of(context).pop();
      }
      final manager = getIt<FloatingSessionManager>();
      manager.openSession(
        peerId: cleanId,
        hostname: device.hostname,
        preIssuedToken: res,
      );
    }
  }

  void _openStandalonePopout(BuildContext context, String cleanId) async {
    if (!_canControl(context)) {
      AppToast.error(context,
          title: 'Không có quyền',
          description: 'Tài khoản của bạn chưa được cấp quyền điều khiển thiết bị');
      return;
    }
    if (cleanId.isEmpty) {
      Navigator.of(context).pop();
      AppToast.error(context,
          title: 'Lỗi', description: 'ID thiết bị không hợp lệ');
    } else {
      try {
        final repo = getIt<DeviceRepository>();
        final res = await repo.requestSessionToken(cleanId);
        if (res['denied'] == true) {
          if (context.mounted) {
            AppToast.error(
              context,
              title: _sessionErrorTitle(res['status_code']),
              description: res['message']?.toString() ??
                  'Không thể khởi tạo phiên kết nối từ máy chủ',
            );
          }
          return;
        }
      } catch (_) {
        if (context.mounted) {
          AppToast.error(
            context,
            title: 'Không thể khởi tạo phiên',
            description: 'Không thể khởi tạo phiên kết nối từ máy chủ',
          );
        }
        return;
      }
      if (context.mounted) {
        Navigator.of(context).pop();
      }
      openStandaloneWindow(
        '/web-client?peer=$cleanId',
        name: 'bvdkkh_popout_$cleanId',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final cleanId = device.deviceCode.replaceAll(' ', '');
    final displayName =
        device.hostname.isNotEmpty ? device.hostname : 'Chưa đặt tên';

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusPanel),
        side: BorderSide(color: colors.border, width: 1),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540),
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header with device info
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(
                          AppDesignTokens.radiusControl),
                      border: Border.all(color: colors.border),
                    ),
                    child: Icon(Icons.settings_remote_rounded,
                        color: colors.textSecondary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                displayName,
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            OnlinePulseBadge(isOnline: device.isOnline),
                            const SizedBox(width: 4),
                            Text(
                              device.isOnline ? 'Online' : 'Offline',
                              style: TextStyle(
                                color: device.isOnline
                                    ? colors.success
                                    : colors.textMuted,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: colors.surfaceDark,
                                borderRadius: BorderRadius.circular(
                                    AppDesignTokens.radiusTag),
                                border: Border.all(color: colors.border),
                              ),
                              child: Text(
                                'ID: $cleanId',
                                style: AppDesignTokens.mono(
                                  colors.primary,
                                  size: 12,
                                  weight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            InkWell(
                              onTap: () {
                                Clipboard.setData(ClipboardData(text: cleanId));
                                AppToast.info(
                                  context,
                                  title: 'Đã sao chép',
                                  description: 'Đã sao chép ID: $cleanId',
                                  autoCloseDuration: const Duration(seconds: 2),
                                );
                              },
                              borderRadius: BorderRadius.circular(4),
                              child: Padding(
                                padding: const EdgeInsets.all(4.0),
                                child: Icon(Icons.copy_rounded,
                                    size: 14, color: colors.textSecondary),
                              ),
                            ),
                            if (device.displayIp.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text(
                                '·  ${device.displayIp}',
                                style: AppDesignTokens.mono(
                                  colors.textSecondary,
                                  size: 12,
                                  weight: FontWeight.w400,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded,
                        color: colors.textSecondary, size: 18),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 16),

              if (!_canControl(context)) ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: colors.danger.withValues(alpha: 0.08),
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusCard),
                    border:
                        Border.all(color: colors.danger.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.lock_rounded, color: colors.danger, size: 28),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Chưa được cấp quyền điều khiển',
                              style: TextStyle(
                                color: colors.danger,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Tài khoản của bạn chưa có quyền điều khiển máy trạm (devices:control).',
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ] else if (device.isVip && !device.isAccessible) ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: colors.danger.withValues(alpha: 0.08),
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusCard),
                    border:
                        Border.all(color: colors.danger.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.lock_rounded, color: colors.danger, size: 28),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Thiết bị bảo mật cao (VIP) bị hạn chế',
                              style: TextStyle(
                                color: colors.danger,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'Tài khoản của bạn chưa được cấp quyền truy cập thiết bị này. Vui lòng liên hệ quản trị viên cấp cao để được phân quyền.',
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                Text(
                  'Chọn phương thức kết nối',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 12),

                // Option 1: Native Desktop App (Primary action)
                _buildOptionCard(
                  colors: colors,
                  icon: Icons.desktop_windows_rounded,
                  title: 'Mở bằng BVĐKKH - Remote',
                  badgeText: 'Khuyên dùng',
                  subtitle: 'Khởi chạy ứng dụng đã cài trên máy tính',
                  buttonText: 'Mở ứng dụng',
                  isPrimary: true,
                  onPressed: () => _openDesktopApp(context, cleanId),
                ),

                const SizedBox(height: 12),

                // Option 2: Floating In-Page Window (Secondary)
                _buildOptionCard(
                  colors: colors,
                  icon: Icons.picture_in_picture_rounded,
                  title: 'Mở cửa sổ nổi trong trang',
                  subtitle:
                      'Cửa sổ điều khiển nổi ngay trên trang quản trị',
                  buttonText: 'Mở cửa sổ nổi',
                  onPressed: () => _openWebClient(context, cleanId),
                ),

                const SizedBox(height: 12),

                // Option 3: Standalone Pop-out Window (Secondary)
                _buildOptionCard(
                  colors: colors,
                  icon: Icons.open_in_new_rounded,
                  title: 'Mở cửa sổ riêng biệt',
                  subtitle: 'Cửa sổ trình duyệt độc lập ngoài màn hình',
                  buttonText: 'Mở cửa sổ riêng',
                  onPressed: () => _openStandalonePopout(context, cleanId),
                ),
              ],

              const SizedBox(height: 16),

              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('Đóng',
                      style: TextStyle(color: colors.textSecondary)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildOptionCard({
    required AppColorPalette colors,
    required IconData icon,
    required String title,
    required String subtitle,
    String? badgeText,
    String? buttonText,
    bool isPrimary = false,
    VoidCallback? onPressed,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusControl),
                  border: Border.all(color: colors.border),
                ),
                child: Icon(
                  icon,
                  color: isPrimary ? colors.primary : colors.textSecondary,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        if (badgeText != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            badgeText,
                            style: TextStyle(
                              color: colors.primary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 12,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (buttonText != null && onPressed != null)
                isPrimary
                    ? ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: colors.primary,
                          foregroundColor: colors.primaryButtonText,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                                AppDesignTokens.radiusControl),
                          ),
                        ),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: Text(buttonText),
                        onPressed: onPressed,
                      )
                    : OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.textPrimary,
                          side: BorderSide(color: colors.border),
                          backgroundColor: colors.surfaceContainerHigh,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                                AppDesignTokens.radiusControl),
                          ),
                        ),
                        icon: const Icon(Icons.open_in_new_rounded, size: 16),
                        label: Text(buttonText),
                        onPressed: onPressed,
                      ),
            ],
          ),
        ],
      ),
    );
  }
}
