import 'package:davi/davi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/online_pulse_badge.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../shared/widgets/os_icon.dart';
import '../../data/models/device_model.dart';

class DeviceDesktopTable extends StatelessWidget {
  final List<DeviceModel> devices;
  final Set<String> selectedDeviceIds;
  final Function(String id, bool selected) onToggleSelect;
  final Function(bool allSelected) onToggleSelectAll;
  final Function(DeviceModel) onConnect;
  final Function(DeviceModel) onWakeOnLan;
  final Function(DeviceModel) onPowerAction;
  final Function(DeviceModel) onDetail;
  final Function(DeviceModel) onEditNote;
  final Function(DeviceModel) onAssignGroup;
  final Function(DeviceModel) onDelete;
  final bool isAdmin;
  final bool canControl;

  const DeviceDesktopTable({
    super.key,
    required this.devices,
    required this.selectedDeviceIds,
    required this.onToggleSelect,
    required this.onToggleSelectAll,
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

    if (devices.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(40),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
          border: Border.all(color: colors.border),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.devices_other_rounded,
                  size: 40, color: colors.textMuted),
              const SizedBox(height: 12),
              Text(
                'Không tìm thấy thiết bị phù hợp với bộ lọc',
                style: TextStyle(color: colors.textSecondary, fontSize: 14),
              ),
            ],
          ),
        ),
      );
    }

    final allSelected = devices.isNotEmpty &&
        devices.every((d) => selectedDeviceIds.contains(d.deviceCode));

    final model = DaviModel<DeviceModel>(
      rows: devices,
      columns: [
        if (isAdmin)
          DaviColumn<DeviceModel>(
            id: 'select',
            width: 50,
            sortable: false,
            headerBuilder: (params) => Center(
              child: Checkbox(
                value: allSelected,
                activeColor: colors.primary,
                onChanged: (val) => onToggleSelectAll(val ?? false),
              ),
            ),
            cellWidget: (params) {
              final device = params.data;
              final isChecked = selectedDeviceIds.contains(device.deviceCode);
              return Center(
                child: Checkbox(
                  value: isChecked,
                  activeColor: colors.primary,
                  onChanged: (val) =>
                      onToggleSelect(device.deviceCode, val ?? false),
                ),
              );
            },
          ),
        DaviColumn<DeviceModel>(
          id: 'status',
          name: 'Trạng thái',
          width: 110,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              (a.isOnline ? 1 : 0).compareTo(b.isOnline ? 1 : 0),
          cellWidget: (params) {
            final device = params.data;
            return Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              runSpacing: 4,
              children: [
                OnlinePulseBadge(isOnline: device.isOnline),
                const SizedBox(width: 8),
                Text(
                  device.isOnline ? 'Online' : 'Offline',
                  style: TextStyle(
                    color: device.isOnline ? colors.success : colors.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'deviceCode',
          name: 'Mã thiết bị',
          width: 145,
          grow: 1,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.deviceCode.compareTo(b.deviceCode),
          cellWidget: (params) {
            final device = params.data;
            return Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              runSpacing: 4,
              children: [
                Tooltip(
                  message: canControl && device.isAccessible
                      ? 'Nhấn để kết nối điều khiển (App hoặc Web)'
                      : 'Tài khoản chưa được cấp quyền điều khiển thiết bị này',
                  child: InkWell(
                    onTap: (canControl && device.isAccessible)
                        ? () => onConnect(device)
                        : null,
                    borderRadius: BorderRadius.circular(4),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 2),
                      child: Text(
                        device.deviceCode,
                        style: TextStyle(
                          color: colors.primary,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w500,
                          fontSize: 13,
                          fontFeatures: AppDesignTokens.tabular,
                          decoration: TextDecoration.underline,
                          decorationColor:
                              colors.primary.withValues(alpha: 0.4),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: Icon(Icons.copy_rounded,
                      size: 13, color: colors.textSecondary),
                  tooltip: 'Sao chép ID',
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
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
              ],
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'hostname',
          name: 'Tên máy & Ghi chú',
          width: 210,
          grow: 2,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.hostname.compareTo(b.hostname),
          cellWidget: (params) {
            final device = params.data;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                InkWell(
                  onTap: () => onDetail(device),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (device.isVip)
                        Container(
                          margin: const EdgeInsets.only(right: 6),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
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
                      Flexible(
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
                              fontWeight: FontWeight.w600,
                              fontSize: 13),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
                if (device.note.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Tooltip(
                    message: 'Ghi chú: ${device.note}',
                    child: InkWell(
                      onTap: () => onEditNote(device),
                      borderRadius: BorderRadius.circular(4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.edit_note_rounded,
                              size: 14, color: colors.primary),
                          const SizedBox(width: 2),
                          Flexible(
                            child: Text(
                              device.note,
                              style: TextStyle(
                                color: colors.primary,
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ] else if (device.version.isNotEmpty) ...[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Client v${device.version}',
                          style: TextStyle(
                              color: colors.textMuted, fontSize: 11)),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: (device.isV2Cleanroom
                                  ? const Color(0xFF0D9488)
                                  : const Color(0xFFF59E0B))
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          device.isV2Cleanroom ? 'v2' : 'v1',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: device.isV2Cleanroom
                                ? const Color(0xFF0D9488)
                                : const Color(0xFFF59E0B),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'username',
          name: 'Người dùng',
          width: 120,
          grow: 1,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.username.compareTo(b.username),
          cellWidget: (params) {
            final device = params.data;
            return Align(
              alignment: Alignment.centerLeft,
              child: Text(
                device.username.isNotEmpty ? device.username : '—',
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
                overflow: TextOverflow.ellipsis,
              ),
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'ip',
          name: 'Địa chỉ IP',
          width: 145,
          grow: 1,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.displayIp.compareTo(b.displayIp),
          cellWidget: (params) {
            final device = params.data;
            final ip = device.displayIp;
            return Row(
              children: [
                if (ip.isNotEmpty) ...[
                  Icon(Icons.wifi_rounded,
                      size: 14, color: colors.primary),
                  const SizedBox(width: 6),
                  Text(
                    ip,
                    style: AppDesignTokens.mono(
                      colors.textPrimary,
                      size: 12,
                      weight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(Icons.copy_rounded,
                        size: 14, color: colors.textSecondary),
                    tooltip: 'Sao chép IP',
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
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ] else ...[
                  Text('—',
                      style: TextStyle(
                          color: colors.textMuted, fontSize: 12)),
                ],
              ],
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'group',
          name: 'Nhóm quản trị',
          width: 130,
          grow: 1,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.groupName.compareTo(b.groupName),
          cellWidget: (params) {
            final device = params.data;
            return Align(
              alignment: Alignment.centerLeft,
              child: device.groupName.isNotEmpty
                  ? Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: colors.surfaceContainerHigh,
                        borderRadius:
                            BorderRadius.circular(AppDesignTokens.radiusTag),
                        border: Border.all(color: colors.border),
                      ),
                      child: Text(
                        device.groupName,
                        style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w500),
                        overflow: TextOverflow.ellipsis,
                      ),
                    )
                  : Text('Chưa gán',
                      style:
                          TextStyle(color: colors.textMuted, fontSize: 12)),
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'os',
          name: 'Hệ điều hành & Phần cứng',
          width: 190,
          grow: 2,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.os.compareTo(b.os),
          cellWidget: (params) {
            final device = params.data;
            return Row(
              children: [
                OsIcon(os: device.os, size: 16),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        [
                          device.displayOs,
                          if (device.version.isNotEmpty) 'v${device.version}',
                        ].join(' • '),
                        style: TextStyle(
                            fontSize: 12, color: colors.textPrimary),
                        overflow: TextOverflow.ellipsis),
                      if (device.memory.isNotEmpty ||
                          device.cpu.isNotEmpty)
                        Text(
                          [
                            if (device.memory.isNotEmpty)
                              'RAM: ${device.memory}',
                            if (device.cpu.isNotEmpty) device.cpu,
                          ].join(' | '),
                          style: TextStyle(
                              fontSize: 11, color: colors.textMuted),
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'updatedAt',
          name: 'Cập nhật',
          width: 135,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.updatedAt.compareTo(b.updatedAt),
          cellWidget: (params) {
            final device = params.data;
            return Align(
              alignment: Alignment.centerLeft,
              child: Text(
                device.updatedAt.isNotEmpty
                    ? device.updatedAt
                    : device.createdAt,
                style: AppDesignTokens.mono(
                  colors.textSecondary,
                  size: 11,
                  weight: FontWeight.w400,
                ),
              ),
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'actions',
          name: 'Thao tác',
          width: isAdmin ? 256 : 140,
          sortable: false,
          cellFocusTraversalEnabled: true,
          cellWidget: (params) {
            final device = params.data;
            return Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              runSpacing: 4,
              children: [
                // Connect (Web Client)
                if (!canControl || !device.isAccessible)
                  Tooltip(
                    message: !canControl
                        ? 'Tài khoản chưa được cấp quyền điều khiển thiết bị'
                        : 'Thiết bị VIP bị hạn chế (Bạn chưa được phân quyền truy cập)',
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor:
                            Colors.grey.withValues(alpha: 0.25),
                        foregroundColor: colors.textMuted,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 6),
                        minimumSize: const Size(32, 32),
                      ),
                      onPressed: null,
                      child: const Icon(Icons.lock_rounded, size: 16),
                    ),
                  )
                else
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.primaryButtonText,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 6),
                      minimumSize: const Size(32, 32),
                    ),
                    onPressed:
                        device.isOnline ? () => onConnect(device) : null,
                    child: const Icon(Icons.play_arrow_rounded, size: 16),
                  ),

                // Action: Restart if Online, WOL if Offline
                if (device.isOnline)
                  Tooltip(
                    message: (canControl && device.isAccessible)
                        ? 'Khởi động lại từ xa (Online)'
                        : 'Không có quyền điều khiển thiết bị',
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.warning,
                        side: BorderSide(color: colors.border),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 6),
                        minimumSize: const Size(32, 32),
                      ),
                      onPressed: (canControl && device.isAccessible)
                          ? () => onPowerAction(device)
                          : null,
                      child: const Icon(Icons.restart_alt_rounded,
                          size: 16),
                    ),
                  )
                else
                  Tooltip(
                    message: (canControl && device.isAccessible)
                        ? 'Bật nguồn từ xa (Wake-on-LAN)'
                        : 'Không có quyền điều khiển thiết bị',
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.warning,
                        side: BorderSide(color: colors.border),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 6),
                        minimumSize: const Size(32, 32),
                      ),
                      onPressed: (canControl && device.isAccessible)
                          ? () => onWakeOnLan(device)
                          : null,
                      child: const Icon(Icons.bolt_rounded,
                          size: 16),
                    ),
                  ),

                // Detail Modal
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.primary,
                    side: BorderSide(color: colors.border),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 6),
                    minimumSize: const Size(32, 32),
                  ),
                  onPressed: () => onDetail(device),
                  child: const Icon(Icons.info_outline_rounded, size: 14),
                ),
                if (isAdmin) ...[

                  // Edit Note
                  Tooltip(
                    message: 'Ghi chú thiết bị',
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.primaryLight,
                        side: BorderSide(color: colors.border),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 6),
                        minimumSize: const Size(32, 32),
                      ),
                      onPressed: () => onEditNote(device),
                      child: const Icon(Icons.edit_note_rounded, size: 16),
                    ),
                  ),

                  // Assign Group
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.warning,
                      side: BorderSide(color: colors.border),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 6),
                      minimumSize: const Size(32, 32),
                    ),
                    onPressed: () => onAssignGroup(device),
                    child:
                        const Icon(Icons.folder_shared_outlined, size: 14),
                  ),

                  // Delete
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.danger,
                      side: BorderSide(color: colors.border),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 6),
                      minimumSize: const Size(32, 32),
                    ),
                    onPressed: () => onDelete(device),
                    child:
                        const Icon(Icons.delete_outline_rounded, size: 14),
                  ),
                ],
              ],
            );
          },
        ),
      ],
    );

    return AppTable(
      rowColor: (rowIndex) => rowIndex < devices.length &&
              selectedDeviceIds.contains(devices[rowIndex].deviceCode)
          ? colors.primary.withValues(alpha: 0.08)
          : null,
      child: Davi<DeviceModel>(
        model,
        columnWidthBehavior: ColumnWidthBehavior.scrollable,
      ),
    );
  }
}
