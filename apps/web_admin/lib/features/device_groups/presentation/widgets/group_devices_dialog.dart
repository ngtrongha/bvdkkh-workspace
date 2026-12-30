import 'package:davi/davi.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../core/utils/vietnamese_utils.dart';
import '../../../../shared/widgets/online_pulse_badge.dart';
import '../../../../shared/widgets/os_icon.dart';
import '../../../devices/data/models/device_model.dart';
import '../../../devices/data/repositories/device_repository.dart';
import '../../../devices/presentation/widgets/assign_group_dialog.dart';
import '../../../devices/presentation/widgets/connect_option_dialog.dart';
import '../../data/models/device_group_model.dart';
import '../../data/repositories/device_group_repository.dart';
import 'add_devices_to_group_dialog.dart';

class GroupDevicesDialog extends StatefulWidget {
  final DeviceGroupModel group;
  final VoidCallback onGroupUpdated;

  const GroupDevicesDialog({
    super.key,
    required this.group,
    required this.onGroupUpdated,
  });

  static Future<void> show(BuildContext context, DeviceGroupModel group,
      VoidCallback onGroupUpdated) {
    return showDialog(
      context: context,
      builder: (ctx) =>
          GroupDevicesDialog(group: group, onGroupUpdated: onGroupUpdated),
    );
  }

  @override
  State<GroupDevicesDialog> createState() => _GroupDevicesDialogState();
}

class _GroupDevicesDialogState extends State<GroupDevicesDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _selectedIds = {};
  List<DeviceModel> _allDevices = [];
  List<DeviceModel> _filteredDevices = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadGroupDevices();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadGroupDevices() async {
    setState(() => _isLoading = true);
    try {
      final res = await getIt<DeviceRepository>().getDevices(
        current: 1,
        size: 500,
        groupGuid: widget.group.guid,
      );
      setState(() {
        _allDevices = res.records;
        _applyFilter();
        _isLoading = false;
      });
    } catch (_) {
      setState(() => _isLoading = false);
    }
  }

  void _applyFilter() {
    final query = _searchCtrl.text.trim();
    if (query.isEmpty) {
      _filteredDevices = List.from(_allDevices);
    } else {
      _filteredDevices = _allDevices.where((d) {
        return VietnameseUtils.matchesAny([
          d.hostname,
          d.deviceCode,
          d.username,
          d.displayIp,
          d.displayOs,
          d.os,
          d.note,
        ], query);
      }).toList();
    }
  }

  Future<void> _removeFromGroup(List<String> deviceIds) async {
    final colors = AppColors.of(context);
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.border),
        ),
        title: Text(
          'Xác nhận xóa khỏi nhóm',
          style:
              TextStyle(color: colors.textPrimary, fontWeight: FontWeight.bold),
        ),
        content: Text(
          'Bạn có chắc chắn muốn bỏ gán ${deviceIds.length} thiết bị khỏi nhóm "${widget.group.name}"?\n(Thiết bị sẽ trở về trạng thái Chưa phân nhóm)',
          style: TextStyle(color: colors.textSecondary),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: colors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Xóa khỏi nhóm',
                style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final ok =
          await getIt<DeviceRepository>().assignGroup(deviceIds, 'unassigned');
      if (ok) {
        if (mounted) {
          AppToast.success(
            context,
            title: 'Thành công',
            description: 'Đã xóa ${deviceIds.length} thiết bị khỏi nhóm',
          );
        }
        _selectedIds.removeAll(deviceIds);
        _loadGroupDevices();
        widget.onGroupUpdated();
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Lỗi xóa thiết bị khỏi nhóm',
          description: e.toString(),
        );
      }
    }
  }

  void _openMoveGroupDialog(List<String> deviceIds) {
    showDialog(
      context: context,
      builder: (ctx) => AssignGroupDialog(
        deviceIds: deviceIds,
        groupRepository: getIt<DeviceGroupRepository>(),
        onAssign: (targetGuid) async {
          try {
            final ok = await getIt<DeviceRepository>()
                .assignGroup(deviceIds, targetGuid);
            if (ok) {
              if (mounted) {
                AppToast.success(
                  context,
                  title: 'Thành công',
                  description:
                      'Đã chuyển ${deviceIds.length} thiết bị sang nhóm mới',
                );
              }
              _selectedIds.removeAll(deviceIds);
              _loadGroupDevices();
              widget.onGroupUpdated();
            }
          } catch (e) {
            if (mounted) {
              AppToast.error(
                context,
                title: 'Lỗi chuyển nhóm',
                description: e.toString(),
              );
            }
          }
        },
      ),
    );
  }

  void _openAddDevicesDialog() {
    AddDevicesToGroupDialog.show(context, widget.group, () {
      _loadGroupDevices();
      widget.onGroupUpdated();
    });
  }

  DaviModel<DeviceModel> _buildDaviModel(
      AppColorPalette colors, bool allSelected) {
    return DaviModel<DeviceModel>(
      rows: _filteredDevices,
      columns: [
        DaviColumn<DeviceModel>(
          id: 'select',
          width: 48,
          sortable: false,
          headerBuilder: (params) => Center(
            child: Checkbox(
              value: allSelected,
              activeColor: colors.primary,
              onChanged: (val) {
                setState(() {
                  if (val ?? false) {
                    _selectedIds
                        .addAll(_filteredDevices.map((d) => d.deviceCode));
                  } else {
                    _selectedIds.clear();
                  }
                });
              },
            ),
          ),
          cellWidget: (params) {
            final dev = params.data;
            final isChecked = _selectedIds.contains(dev.deviceCode);
            return Center(
              child: Checkbox(
                value: isChecked,
                activeColor: colors.primary,
                onChanged: (val) {
                  setState(() {
                    if (val ?? false) {
                      _selectedIds.add(dev.deviceCode);
                    } else {
                      _selectedIds.remove(dev.deviceCode);
                    }
                  });
                },
              ),
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'status',
          name: 'Trạng thái',
          width: 96,
          sortable: true,
          dataComparator: (va, vb, a, b) {
            if (a.isOnline == b.isOnline) return 0;
            return a.isOnline ? 1 : -1;
          },
          cellWidget: (params) {
            final dev = params.data;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OnlinePulseBadge(isOnline: dev.isOnline),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    dev.isOnline ? 'Online' : 'Offline',
                    style: TextStyle(
                      color: dev.isOnline ? colors.success : colors.textMuted,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'deviceCode',
          name: 'Mã thiết bị',
          width: 120,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.deviceCode.compareTo(b.deviceCode),
          cellWidget: (params) {
            final dev = params.data;
            return Tooltip(
              message: 'Nhấn để mở điều khiển (App hoặc Web)',
              child: InkWell(
                onTap: () => ConnectOptionDialog.show(context, dev),
                borderRadius: BorderRadius.circular(4),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Text(
                    dev.deviceCode,
                    style: TextStyle(
                      color: colors.primary,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      decoration: TextDecoration.underline,
                      decorationColor: colors.primary.withValues(alpha: 0.4),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'hostname',
          name: 'Tên máy (Hostname)',
          grow: 2,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.hostname.compareTo(b.hostname),
          cellWidget: (params) {
            final dev = params.data;
            return Text(
              dev.hostname.isNotEmpty ? dev.hostname : 'Chưa đặt tên',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'username',
          name: 'Người dùng',
          grow: 1,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.username.compareTo(b.username),
          cellWidget: (params) {
            final dev = params.data;
            return Text(
              dev.username.isNotEmpty ? dev.username : '—',
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
              overflow: TextOverflow.ellipsis,
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'displayIp',
          name: 'Địa chỉ IP',
          width: 130,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.displayIp.compareTo(b.displayIp),
          cellWidget: (params) {
            final dev = params.data;
            return Text(
              dev.displayIp.isNotEmpty ? dev.displayIp : '—',
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
              overflow: TextOverflow.ellipsis,
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'os',
          name: 'Hệ điều hành',
          grow: 1,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.displayOs.compareTo(b.displayOs),
          cellWidget: (params) {
            final dev = params.data;
            return Row(
              children: [
                OsIcon(os: dev.os, size: 16),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    dev.displayOs,
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 12,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            );
          },
        ),
        DaviColumn<DeviceModel>(
          id: 'actions',
          name: 'Thao tác',
          width: 130,
          sortable: false,
          cellWidget: (params) {
            final dev = params.data;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: Icon(Icons.play_circle_fill_rounded,
                      color: colors.success, size: 20),
                  tooltip: 'Điều khiển máy',
                  onPressed: () => ConnectOptionDialog.show(context, dev),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: Icon(Icons.drive_file_move_outlined,
                      color: colors.warning, size: 18),
                  tooltip: 'Chuyển sang nhóm khác',
                  onPressed: () => _openMoveGroupDialog([dev.deviceCode]),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: Icon(Icons.link_off_rounded,
                      color: colors.danger, size: 18),
                  tooltip: 'Xóa khỏi nhóm này',
                  onPressed: () => _removeFromGroup([dev.deviceCode]),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final onlineCount = _allDevices.where((d) => d.isOnline).length;
    final allSelected = _filteredDevices.isNotEmpty &&
        _filteredDevices.every((d) => _selectedIds.contains(d.deviceCode));

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusPanel),
        side: BorderSide(color: colors.border),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1060, maxHeight: 720),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHigh,
                      borderRadius:
                          BorderRadius.circular(AppDesignTokens.radiusControl),
                      border: Border.all(color: colors.border),
                    ),
                    child: Icon(Icons.folder_shared_rounded,
                        color: colors.textSecondary, size: 20),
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
                                widget.group.name,
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w500,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 12),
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
                                '${_allDevices.length} máy trạm',
                                style: AppDesignTokens.mono(
                                  colors.primary,
                                  size: 12,
                                  weight: FontWeight.w500,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: colors.success.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(
                                    AppDesignTokens.radiusTag),
                                border: Border.all(
                                    color:
                                        colors.success.withValues(alpha: 0.25)),
                              ),
                              child: Text(
                                '$onlineCount Online',
                                style: AppDesignTokens.mono(
                                  colors.success,
                                  size: 12,
                                  weight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          widget.group.note.isNotEmpty
                              ? widget.group.note
                              : 'Quản lý danh sách máy trạm thuộc nhóm ${widget.group.name}',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  // Top right actions
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.primaryButtonText,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                              AppDesignTokens.radiusControl)),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Thêm máy vào nhóm',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w500)),
                    onPressed: _openAddDevicesDialog,
                  ),
                  const SizedBox(width: 10),
                  IconButton(
                    icon:
                        Icon(Icons.close_rounded, color: colors.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 14),

              // Filter and Batch Action Bar
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      style: TextStyle(color: colors.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText:
                            'Tìm kiếm trong nhóm (Hostname, ID, IP, User, OS)...',
                        hintStyle:
                            TextStyle(color: colors.textMuted, fontSize: 13),
                        filled: true,
                        fillColor: colors.surfaceDark,
                        prefixIcon: Icon(Icons.search_rounded,
                            size: 18, color: colors.textSecondary),
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                icon: Icon(Icons.clear_rounded,
                                    size: 16, color: colors.textSecondary),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(_applyFilter);
                                },
                              )
                            : null,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: colors.border),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: colors.border),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: colors.primary),
                        ),
                      ),
                      onChanged: (_) => setState(_applyFilter),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: Icon(Icons.refresh_rounded,
                        color: colors.textSecondary),
                    tooltip: 'Làm mới danh sách',
                    onPressed: _loadGroupDevices,
                  ),
                ],
              ),

              // Batch Action Toolbar when items selected
              if (_selectedIds.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: colors.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: colors.primary.withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.check_circle_outline_rounded,
                          color: colors.primary, size: 18),
                      const SizedBox(width: 8),
                      Text(
                        'Đã chọn ${_selectedIds.length} thiết bị:',
                        style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.bold,
                            fontSize: 13),
                      ),
                      const Spacer(),
                      // Batch Move Group
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.warning,
                          side: BorderSide(color: colors.warning),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.drive_file_move_outlined,
                            size: 16),
                        label: const Text('Chuyển sang nhóm khác',
                            style: TextStyle(fontSize: 12)),
                        onPressed: () =>
                            _openMoveGroupDialog(_selectedIds.toList()),
                      ),
                      const SizedBox(width: 8),
                      // Batch Remove from group
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.danger,
                          side: BorderSide(color: colors.danger),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.link_off_rounded, size: 16),
                        label: const Text('Xóa khỏi nhóm',
                            style: TextStyle(fontSize: 12)),
                        onPressed: () =>
                            _removeFromGroup(_selectedIds.toList()),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 12),

              // Device Table
              Expanded(
                child: _isLoading
                    ? Center(
                        child: CircularProgressIndicator(color: colors.primary))
                    : _filteredDevices.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.devices_other_rounded,
                                    size: 52, color: colors.textMuted),
                                const SizedBox(height: 12),
                                Text(
                                  _allDevices.isEmpty
                                      ? 'Chưa có thiết bị nào trong nhóm "${widget.group.name}"'
                                      : 'Không tìm thấy thiết bị phù hợp bộ lọc',
                                  style: TextStyle(
                                      color: colors.textSecondary,
                                      fontSize: 14),
                                ),
                                const SizedBox(height: 14),
                                if (_allDevices.isEmpty)
                                  ElevatedButton.icon(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: colors.primary,
                                      foregroundColor: colors.primaryButtonText,
                                    ),
                                    icon:
                                        const Icon(Icons.add_rounded, size: 18),
                                    label: const Text(
                                        'Thêm thiết bị vào nhóm ngay'),
                                    onPressed: _openAddDevicesDialog,
                                  ),
                              ],
                            ),
                          )
                        : AppTable(
                            rowColor: (index) =>
                                index < _filteredDevices.length &&
                                    _selectedIds.contains(_filteredDevices[index].deviceCode)
                                ? colors.primary.withValues(alpha: 0.08)
                                : null,
                            child: Davi<DeviceModel>(
                              _buildDaviModel(colors, allSelected),
                              onRowTap: (dev) {
                                setState(() {
                                  if (_selectedIds.contains(dev.deviceCode)) {
                                    _selectedIds.remove(dev.deviceCode);
                                  } else {
                                    _selectedIds.add(dev.deviceCode);
                                  }
                                });
                              },
                            ),
                          ),
              ),

              const SizedBox(height: 16),

              // Footer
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
}
