import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/theme/theme_cubit.dart';
import '../../../../shared/widgets/responsive_page_header.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../widgets/privacy_screen_settings_card.dart';
import '../widgets/session_security_settings_card.dart';
import '../widgets/wallpaper_settings_card.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final authState = context.watch<AuthBloc>().state;
    final userInfo = authState is AuthAuthenticated ? authState.userInfo : null;
    final canManageSettings =
        userInfo?.hasPermission(AppPermissions.settingsManage) ?? false;
    final canManageWallpaper =
        userInfo?.hasPermission(AppPermissions.wallpaperManage) ?? false;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SingleChildScrollView(
        padding: context.pagePadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const ResponsivePageHeader(
              title: 'Cấu hình Hệ thống & Giao diện',
              subtitle:
                  'Tùy chỉnh chế độ hiển thị và thông số kết nối cơ sở hạ tầng bệnh viện',
            ),
            const SizedBox(height: 20),

            // Theme & Display Mode Section
            _buildSection(
              colors: colors,
              title: 'Giao diện & Chế độ Hiển thị (Theme & Display)',
              icon: Icons.palette_rounded,
              children: [
                BlocBuilder<ThemeCubit, ThemeMode>(
                  builder: (context, currentMode) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Chọn chế độ hiển thị phù hợp với môi trường làm việc:',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 13),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 16,
                          runSpacing: 12,
                          children: [
                            _buildThemeOptionCard(
                              context: context,
                              colors: colors,
                              title: 'Chế độ Tối (Dark)',
                              subtitle: 'Nền tối ca đêm • Giảm chói phòng trực',
                              icon: Icons.dark_mode_rounded,
                              isSelected: currentMode == ThemeMode.dark,
                              onTap: () => context
                                  .read<ThemeCubit>()
                                  .setThemeMode(ThemeMode.dark),
                            ),
                            _buildThemeOptionCard(
                              context: context,
                              colors: colors,
                              title: 'Chế độ Sáng (Light)',
                              subtitle:
                                  'Nền sáng ban ngày • Độ tương phản cao',
                              icon: Icons.light_mode_rounded,
                              isSelected: currentMode == ThemeMode.light,
                              onTap: () => context
                                  .read<ThemeCubit>()
                                  .setThemeMode(ThemeMode.light),
                            ),
                            _buildThemeOptionCard(
                              context: context,
                              colors: colors,
                              title: 'Theo Hệ thống (Auto)',
                              subtitle: 'Tự động đồng bộ với HĐH thiết bị',
                              icon: Icons.brightness_auto_rounded,
                              isSelected: currentMode == ThemeMode.system,
                              onTap: () => context
                                  .read<ThemeCubit>()
                                  .setThemeMode(ThemeMode.system),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),

            if (canManageSettings) ...[
              // Session Duration & Security Section
              const SessionSecuritySettingsCard(),
              const SizedBox(height: 20),

              // Privacy Screen Curtain Configuration Section
              const PrivacyScreenSettingsCard(),
              const SizedBox(height: 20),
            ],

            if (canManageWallpaper) ...[
              // Hospital Wallpaper & Coordinate Positioning Section
              const WallpaperSettingsCard(),
              const SizedBox(height: 20),
            ],

            if (canManageSettings) ...[
            // Database Section
            _buildSection(
              colors: colors,
              title: 'Cơ sở Dữ liệu (PostgreSQL 17)',
              icon: Icons.storage_rounded,
              children: [
                _buildSettingRow(context, colors, 'Database Engine',
                    'PostgreSQL 17 (SQLx / Rust Axum)'),
                _buildSettingRow(context, colors, 'Host / Connection',
                    'postgresql://***@postgres:5432/bvdkkh_workspace'),
                _buildSettingRow(
                    context,
                    colors, 'Trạng thái', 'Đang hoạt động (Air-Gapped LAN)',
                    isSuccess: true),
              ],
            ),
            const SizedBox(height: 16),

            // Valkey Cache Section
            _buildSection(
              colors: colors,
              title: 'Bộ nhớ Đệm & Trạng thái Phân tán (Valkey)',
              icon: Icons.bolt_rounded,
              children: [
                _buildSettingRow(
                    context,
                    colors, 'Valkey Endpoint', 'valkey:6379'),
                _buildSettingRow(
                    context,
                    colors, 'Xác thực & Phiên', 'Ed25519 JWT (Rust IdP)'),
                _buildSettingRow(
                    context,
                    colors, 'Trạng thái', 'Đang hoạt động (Connected)',
                    isSuccess: true),
              ],
            ),
            const SizedBox(height: 16),

            // MinIO Object Storage
            _buildSection(
              colors: colors,
              title: 'Lưu trữ Đối tượng (MinIO)',
              icon: Icons.cloud_done_rounded,
              children: [
                _buildSettingRow(context, colors, 'MinIO Endpoint', 'minio:9000'),
                _buildSettingRow(
                    context,
                    colors, 'Bucket Gói Cài đặt', 'bvdkkh-workspace-packages'),
                _buildSettingRow(
                    context,
                    colors, 'Bucket Tệp & Bản ghi', 'bvdkkh-workspace-media'),
                _buildSettingRow(
                    context,
                    colors, 'Trạng thái', 'Đang hoạt động (Connected)',
                    isSuccess: true),
              ],
            ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildThemeOptionCard({
    required BuildContext context,
    required AppColorPalette colors,
    required String title,
    required String subtitle,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
      child: AnimatedContainer(
        duration: AppDesignTokens.fast,
        curve: AppDesignTokens.easeOut,
        // Stretches to the viewport on phones instead of the fixed 240px.
        width: context.isPhone ? double.infinity : 240,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected
              ? colors.primary.withValues(alpha: 0.08)
              : colors.surfaceDark,
          borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
          border: Border.all(
            color: isSelected ? colors.primary : colors.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(
                  icon,
                  color: isSelected ? colors.primary : colors.textSecondary,
                  size: 18,
                ),
                if (isSelected)
                  Icon(Icons.check_circle_rounded,
                      color: colors.primary, size: 18),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSection({
    required AppColorPalette colors,
    required String title,
    required IconData icon,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: colors.textSecondary, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          Divider(color: colors.border, height: 24),
          ...children,
        ],
      ),
    );
  }

  Widget _buildSettingRow(
    BuildContext context,
    AppColorPalette colors,
    String label,
    String value, {
    bool isSuccess = false,
  }) {
    final valueStyle = isSuccess
        ? TextStyle(
            color: colors.success,
            fontWeight: FontWeight.w500,
            fontSize: 13,
          )
        : AppDesignTokens.mono(
            colors.textPrimary,
            size: 12.5,
            weight: FontWeight.w500,
          );

    // Long values (connection strings) cannot share a line with their label
    // on a phone, so stack them.
    if (context.isCompact) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style:
                    TextStyle(color: colors.textSecondary, fontSize: 13)),
            const SizedBox(height: 2),
            SelectableText(value, style: valueStyle),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: TextStyle(color: colors.textSecondary, fontSize: 13)),
          Flexible(child: Text(value, style: valueStyle, textAlign: TextAlign.right)),
        ],
      ),
    );
  }
}
