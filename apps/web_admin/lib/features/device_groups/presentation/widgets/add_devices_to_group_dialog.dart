import 'package:davi/davi.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/online_pulse_badge.dart';
import '../../../../shared/widgets/os_icon.dart';
import '../../../devices/data/models/device_model.dart';
import '../../../devices/data/repositories/device_repository.dart';
import '../../data/models/device_group_model.dart';

class AddDevicesToGroupDialog extends StatefulWidget {
  final DeviceGroupModel group;
  final VoidCallback onAdded;

  const AddDevicesToGroupDialog({
    super.key,
    required this.group,
    required this.onAdded,
  });

  static Future<void> show(
      BuildContext context, DeviceGroupModel group, VoidCallback onAdded) {
    return showDialog(
      context: context,
      builder: (ctx) => AddDevicesToGroupDialog(group: group, onAdded: onAdded),
    );
  }

  @override
  State<AddDevicesToGroupDialog> createState() =>
      _AddDevicesToGroupDialogState();
}

class _AddDevicesToGroupDialogState extends State<AddDevicesToGroupDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _selectedIds = {};
  List<DeviceModel> _devices = [];
  bool _isLoading = true;
  bool _isSubmitting = false;
  bool _onlyUnassigned = true;

  @override
  void initState() {
    super.initState();
    _loadDevices();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadDevices() async {
    setState(() => _isLoading = true);
    try {
      final res = await getIt<DeviceRepository>().getDevices(
        current: 1,
        size: 200,
        keyword:
            _searchCtrl.text.trim().isNotEmpty ? _searchCtrl.text.trim() : null,
        groupGuid: _onlyUnassigned ? 'unassigned' : null,
      );
      setState(() {
        // Exclude devices already in this group
        _devices =
            res.records.where((d) => d.groupGuid != widget.group.guid).toList();
        _isLoading = false;
      });
    } catch (_) {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _submit() async {
    if (_selectedIds.isEmpty) return;
    setState(() => _isSubmitting = true);
    try {
      final ok = await getIt<DeviceRepository>()
          .assignGroup(_selectedIds.toList(), widget.group.guid);
      if (ok) {
        if (mounted) {
          Navigator.of(context).pop();
          widget.onAdded();
          AppToast.success(
            context,
            title: 'Thành công',
            description:
                'Đã thêm ${_selectedIds.length} thiết bị vào nhóm "${widget.group.name}"',
          );
        }
      } else {
        if (mounted) {
          AppToast.error(
            context,
            title: 'Thất bại',
            description: 'Thêm thiết bị vào nhóm thất bại',
          );
        }
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Lỗi',
          description: e.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  DaviModel<DeviceModel> _buildDaviModel(
      AppColorPalette colors, bool allSelected) {
    return DaviModel<DeviceModel>(
      rows: _devices,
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
                    _selectedIds.addAll(_devices.map((d) => d.deviceCode));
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
            return Text(
              dev.deviceCode,
              style: AppDesignTokens.mono(
                colors.primary,
                size: 12,
                weight: FontWeight.w500,
              ),
              overflow: TextOverflow.ellipsis,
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
          id: 'displayIp',
          name: 'IP',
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
          id: 'groupName',
          name: 'Nhóm hiện tại',
          grow: 1,
          sortable: true,
          dataComparator: (va, vb, a, b) =>
              a.groupName.compareTo(b.groupName),
          cellWidget: (params) {
            final dev = params.data;
            return Text(
              dev.groupName.isNotEmpty ? dev.groupName : 'Chưa có nhóm',
              style: TextStyle(
                color: dev.groupName.isNotEmpty
                    ? colors.primary
                    : colors.textMuted,
                fontSize: 12,
              ),
              overflow: TextOverflow.ellipsis,
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final allSelected = _devices.isNotEmpty &&
        _devices.every((d) => _selectedIds.contains(d.deviceCode));

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusPanel),
        side: BorderSide(color: colors.border),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 880, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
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
                    child: Icon(Icons.group_add_rounded,
                        color: colors.textSecondary, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Thêm thiết bị vào nhóm "${widget.group.name}"',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Chọn các máy trạm cần gán quyền quản lý và chính sách vào nhóm này',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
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

              // Filter toolbar
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      style: TextStyle(color: colors.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Tìm theo tên máy, Mã thiết bị, IP',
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
                                  _loadDevices();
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
                      onSubmitted: (_) => _loadDevices(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  // Toggle: Only unassigned vs all
                  FilterChip(
                    label: const Text('Chưa có nhóm',
                        style: TextStyle(fontSize: 12)),
                    selected: _onlyUnassigned,
                    selectedColor: colors.primary.withValues(alpha: 0.15),
                    checkmarkColor: colors.primary,
                    labelStyle: TextStyle(
                      color: _onlyUnassigned
                          ? colors.primary
                          : colors.textSecondary,
                      fontWeight:
                          _onlyUnassigned ? FontWeight.w600 : FontWeight.normal,
                    ),
                    onSelected: (val) {
                      setState(() => _onlyUnassigned = val);
                      _loadDevices();
                    },
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    icon: Icon(Icons.refresh_rounded,
                        color: colors.textSecondary),
                    tooltip: 'Làm mới',
                    onPressed: _loadDevices,
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Table list of available devices
              Expanded(
                child: _isLoading
                    ? Center(
                        child: CircularProgressIndicator(color: colors.primary))
                    : _devices.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.devices_other_rounded,
                                    size: 48, color: colors.textMuted),
                                const SizedBox(height: 10),
                                Text(
                                  _onlyUnassigned
                                      ? 'Không có thiết bị nào chưa phân nhóm'
                                      : 'Không tìm thấy thiết bị phù hợp',
                                  style: TextStyle(color: colors.textSecondary),
                                ),
                                if (_onlyUnassigned) ...[
                                  const SizedBox(height: 8),
                                  TextButton(
                                    onPressed: () {
                                      setState(() => _onlyUnassigned = false);
                                      _loadDevices();
                                    },
                                    child: const Text(
                                        'Xem tất cả thiết bị (bao gồm nhóm khác)'),
                                  ),
                                ],
                              ],
                            ),
                          )
                        : AppTable(
                            rowColor: (index) =>
                                index < _devices.length &&
                                    _selectedIds.contains(_devices[index].deviceCode)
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Đã chọn: ${_selectedIds.length} thiết bị',
                    style: TextStyle(
                      color: _selectedIds.isNotEmpty
                          ? colors.primary
                          : colors.textSecondary,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                  Row(
                    children: [
                      OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Hủy'),
                      ),
                      const SizedBox(width: 12),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: colors.primary,
                          foregroundColor: colors.primaryButtonText,
                        ),
                        icon: _isSubmitting
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.add_rounded, size: 18),
                        label: Text(_selectedIds.isEmpty
                            ? 'Chọn thiết bị'
                            : 'Thêm ${_selectedIds.length} máy vào nhóm'),
                        onPressed: (_selectedIds.isEmpty || _isSubmitting)
                            ? null
                            : _submit,
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
