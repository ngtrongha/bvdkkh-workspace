import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/online_pulse_badge.dart';
import '../../../../shared/widgets/os_icon.dart';
import '../../data/models/device_model.dart';

class DeviceMobileCard extends StatelessWidget {
  final DeviceModel device;
  final VoidCallback onConnect;
  final VoidCallback onWakeOnLan;
  final VoidCallback onPowerAction;
  final VoidCallback onDetail;
  final VoidCallback onEditNote;
  final VoidCallback onAssignGroup;
  final VoidCallback onDelete;
  final bool isAdmin;
  final bool canControl;

  const DeviceMobileCard({
    super.key,
    required this.device,
    required this.onConnect,
    required this.onWakeOnLan,
    required this.onPowerAction,
    required this.onDetail,
    required this.onEditNote,
    required this.onAssignGroup,
    required this.onDelete,
    this.isAdmin = false,
    this.canControl = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isOnline = device.isOnline;
    final ip = device.displayIp;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border, width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header: OS + Hostname + Online Status
            Row(
              children: [
                OsIcon(os: device.os, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          if (device.isVip) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: (device.isAccessible
                                        ? colors.warning
                                        : colors.danger)
                                    .withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: (device.isAccessible
                                          ? colors.warning
                                          : colors.danger)
                                      .withValues(alpha: 0.35),
                                  width: 1,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    device.isAccessible
                                        ? Icons.lock_open_rounded
                                        : Icons.lock_rounded,
                                    size: 11,
                                    color: device.isAccessible
                                        ? colors.warning
                                        : colors.danger,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    'VIP',
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                      color: device.isAccessible
                                          ? colors.warning
                                          : colors.danger,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          Expanded(
                            child: Text(
                              device.hasValidHostname
                                  ? device.hostname
                                  : (device.username.isNotEmpty
                                      ? device.username
                                      : (device.note.isNotEmpty
                                          ? device.note
                                          : 'Chưa đặt tên')),
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (device.groupName.isNotEmpty) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: colors.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: colors.border),
                              ),
                              child: Text(
                                device.groupName,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.textSecondary,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                          Text(
                            device.version.isNotEmpty
                                ? 'v${device.version} (${device.isV2Cleanroom ? "v2" : "v1"})'
                                : device.displayOs,
                            style: AppDesignTokens.mono(
                              colors.textMuted,
                              size: 11,
                              weight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                OnlinePulseBadge(isOnline: isOnline),
                const SizedBox(width: 6),
                Text(
                  isOnline ? 'Online' : 'Offline',
                  style: TextStyle(
                    color: isOnline ? colors.success : colors.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
            Divider(color: colors.border, height: 20),

            // Body: Mã thiết bị + IP Address
            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Mã thiết bị',
                        style:
                            TextStyle(color: colors.textMuted, fontSize: 11)),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        InkWell(
                          onTap: (canControl && device.isAccessible)
                              ? onConnect
                              : null,
                          child: Text(
                            device.deviceCode,
                            style: TextStyle(
                              color: colors.primary,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              fontFamily: 'monospace',
                              fontFeatures: AppDesignTokens.tabular,
                              decoration: TextDecoration.underline,
                              decorationColor:
                                  colors.primary.withValues(alpha: 0.4),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.copy_rounded,
                              size: 14, color: colors.textSecondary),
                          onPressed: () {
                            Clipboard.setData(
                                ClipboardData(text: device.deviceCode));
                            AppToast.info(
                              context,
                              title: 'Đã sao chép',
                              description: 'Đã sao chép Mã thiết bị',
                              autoCloseDuration: const Duration(seconds: 2),
                            );
                          },
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.all(4),
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                  ],
                ),
                if (ip.isNotEmpty)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Địa chỉ IP',
                          style:
                              TextStyle(color: colors.textMuted, fontSize: 11)),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            ip,
                            style: AppDesignTokens.mono(
                              colors.textPrimary,
                              size: 12,
                              weight: FontWeight.w500,
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.copy_rounded,
                                size: 14, color: colors.textSecondary),
                            onPressed: () {
                              Clipboard.setData(ClipboardData(text: ip));
                              AppToast.info(
                                context,
                                title: 'Đã sao chép',
                                description: 'Đã sao chép địa chỉ IP',
                                autoCloseDuration: const Duration(seconds: 2),
                              );
                            },
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.all(4),
                            constraints: const BoxConstraints(),
                          ),
                        ],
                      ),
                    ],
                  ),
              ],
            ),
            if (device.note.isNotEmpty) ...[
              const SizedBox(height: 12),
              InkWell(
                onTap: onEditNote,
                borderRadius:
                    BorderRadius.circular(AppDesignTokens.radiusControl),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: colors.surfaceDark,
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusControl),
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.edit_note_rounded,
                          size: 16, color: colors.textSecondary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          device.note,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Icon(Icons.edit_outlined,
                          size: 14, color: colors.textMuted),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),

            // Footer Actions
            Row(
              children: [
                Expanded(
                  child: (!canControl || !device.isAccessible)
                      ? ElevatedButton.icon(
                          icon: const Icon(Icons.lock_rounded, size: 16),
                          label: Text(
                              !canControl ? 'Không có quyền' : 'VIP khóa',
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w500)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: colors.surfaceContainerHigh,
                            foregroundColor: colors.textMuted,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            minimumSize: const Size(0, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                  AppDesignTokens.radiusControl),
                            ),
                          ),
                          onPressed: null,
                        )
                      : ElevatedButton.icon(
                          icon: const Icon(Icons.play_arrow_rounded, size: 16),
                          label: const Text('Điều khiển',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w500)),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: colors.primary,
                            foregroundColor: colors.primaryButtonText,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            minimumSize: const Size(0, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(
                                  AppDesignTokens.radiusControl),
                            ),
                          ),
                          onPressed: isOnline ? onConnect : null,
                        ),
                ),
                const SizedBox(width: 8),
                if (isOnline)
                  Tooltip(
                    message: 'Khởi động lại',
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.warning,
                        side: BorderSide(color: colors.border),
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(48, 48),
                        fixedSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                              AppDesignTokens.radiusControl),
                        ),
                      ),
                      onPressed: (canControl && device.isAccessible)
                          ? onPowerAction
                          : null,
                      child: const Icon(Icons.restart_alt_rounded, size: 18),
                    ),
                  )
                else
                  Tooltip(
                    message: 'Bật nguồn (WOL)',
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.warning,
                        side: BorderSide(color: colors.border),
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(48, 48),
                        fixedSize: const Size(48, 48),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                              AppDesignTokens.radiusControl),
                        ),
                      ),
                      onPressed: (canControl && device.isAccessible)
                          ? onWakeOnLan
                          : null,
                      child: const Icon(Icons.bolt_rounded, size: 18),
                    ),
                  ),
                const SizedBox(width: 8),
                Tooltip(
                  message: 'Chi tiết thiết bị',
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.textSecondary,
                      side: BorderSide(color: colors.border),
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(48, 48),
                      fixedSize: const Size(48, 48),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(
                            AppDesignTokens.radiusControl),
                      ),
                    ),
                    onPressed: onDetail,
                    child: const Icon(Icons.info_outline_rounded, size: 18),
                  ),
                ),
                if (isAdmin) ...[
                  const SizedBox(width: 8),
                  PopupMenuButton<String>(
                    tooltip: 'Tùy chọn khác',
                    color: colors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppDesignTokens.radiusCard),
                      side: BorderSide(color: colors.border),
                    ),
                    onSelected: (val) {
                      switch (val) {
                        case 'edit_note':
                          onEditNote();
                          break;
                        case 'assign_group':
                          onAssignGroup();
                          break;
                        case 'delete':
                          onDelete();
                          break;
                      }
                    },
                    itemBuilder: (ctx) => [
                      PopupMenuItem(
                        value: 'edit_note',
                        child: Row(
                          children: [
                            Icon(Icons.edit_note_rounded,
                                size: 18, color: colors.textSecondary),
                            const SizedBox(width: 8),
                            Text('Sửa ghi chú',
                                style: TextStyle(
                                    color: colors.textPrimary, fontSize: 13)),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: 'assign_group',
                        child: Row(
                          children: [
                            Icon(Icons.folder_shared_outlined,
                                size: 18, color: colors.textSecondary),
                            const SizedBox(width: 8),
                            Text('Gán phòng ban / nhóm',
                                style: TextStyle(
                                    color: colors.textPrimary, fontSize: 13)),
                          ],
                        ),
                      ),
                      const PopupMenuDivider(),
                      PopupMenuItem(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(Icons.delete_outline_rounded,
                                size: 18, color: colors.danger),
                            const SizedBox(width: 8),
                            Text('Xóa thiết bị',
                                style: TextStyle(
                                    color: colors.danger,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500)),
                          ],
                        ),
                      ),
                    ],
                    child: Container(
                      height: 48,
                      width: 48,
                      decoration: BoxDecoration(
                        color: colors.surfaceDark,
                        borderRadius: BorderRadius.circular(
                            AppDesignTokens.radiusControl),
                        border: Border.all(color: colors.border),
                      ),
                      child: Icon(Icons.more_vert_rounded,
                          size: 18, color: colors.textSecondary),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
