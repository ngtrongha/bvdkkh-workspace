import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../data/models/user_model.dart';

/// Phone / tablet layout for a user account.
class UserMobileCard extends StatelessWidget {
  final UserModel user;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const UserMobileCard({
    super.key,
    required this.user,
    required this.onEdit,
    required this.onDelete,
  });

  /// Root accounts cannot be deleted — mirrors the disabled desktop icon.
  bool get _isRootAdmin {
    final name = user.username.toLowerCase().trim();
    return user.id == 1 || name == 'root' || name == 'admin';
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final statusColor = user.isActive
        ? colors.success
        : (user.isLocked ? colors.danger : colors.warning);
    final roleTint = user.positionLevel == 0
        ? colors.danger
        : (user.positionLevel <= 10
            ? colors.warning
            : (user.positionLevel <= 20 ? colors.primary : colors.textSecondary));

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: colors.surfaceContainerHigh,
                child: Text(
                  user.username.isNotEmpty
                      ? user.username[0].toUpperCase()
                      : 'U',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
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
                            user.username,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '#${user.id}',
                          style: AppDesignTokens.mono(
                            colors.textMuted,
                            size: 12,
                            weight: FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                    if (user.name.trim().isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        user.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12, color: colors.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusTag),
                ),
                child: Text(
                  user.statusDisplay,
                  style: TextStyle(
                    color: statusColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(user.roleDisplay, roleTint, colors),
              if (user.itDutyEligible)
                _chip('Trực IT', colors.primary, colors),
              if (user.department.isNotEmpty)
                _chip(user.department, colors.primary, colors),
              _chip(user.loginVerifyDisplay, colors.textSecondary, colors),
              if (user.isTfaEnabled) _chip('2FA', colors.warning, colors),
            ],
          ),
          if (user.email.isNotEmpty) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Icon(Icons.mail_outline_rounded,
                    size: 14, color: colors.textMuted),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    user.email,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(fontSize: 12, color: colors.textSecondary),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Chỉnh sửa'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.textPrimary,
                    side: BorderSide(color: colors.border),
                    backgroundColor: colors.surfaceContainerHigh,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    textStyle: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                  onPressed: onEdit,
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 44,
                height: 40,
                child: IconButton(
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 18,
                    color: _isRootAdmin ? colors.textMuted : colors.danger,
                  ),
                  tooltip: _isRootAdmin
                      ? 'Không thể xóa tài khoản quản trị gốc'
                      : 'Xóa tài khoản',
                  style: IconButton.styleFrom(
                    side: BorderSide(color: colors.border),
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppDesignTokens.radiusControl),
                    ),
                  ),
                  onPressed: _isRootAdmin ? null : onDelete,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, Color tint, AppColorPalette colors) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusTag),
        border: Border.all(color: colors.border),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
          color: tint,
        ),
      ),
    );
  }
}
