import 'package:davi/davi.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../shared/widgets/online_pulse_badge.dart';
import '../../../../shared/widgets/os_icon.dart';
import '../../../devices/data/models/device_model.dart';
import '../../../devices/data/repositories/device_repository.dart';

class SelectDevicesDialog extends StatefulWidget {
  final Set<String> initialSelectedIds;

  const SelectDevicesDialog({
    super.key,
    required this.initialSelectedIds,
  });

  static Future<List<DeviceModel>?> show(
    BuildContext context, {
    required Set<String> initialSelectedIds,
  }) {
    return showDialog<List<DeviceModel>>(
      context: context,
      builder: (ctx) =>
          SelectDevicesDialog(initialSelectedIds: initialSelectedIds),
    );
  }

  @override
  State<SelectDevicesDialog> createState() => _SelectDevicesDialogState();
}

class _SelectDevicesDialogState extends State<SelectDevicesDialog> {
  final TextEditingController _searchCtrl = TextEditingController();
  final Set<String> _selectedIds = {};
  List<DeviceModel> _allDevices = [];
  bool _isLoading = true;
  bool _onlyOnline = false;

  @override
  void initState() {
    super.initState();
    _selectedIds.addAll(widget.initialSelectedIds);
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
        size: 500,
        keyword:
            _searchCtrl.text.trim().isNotEmpty ? _searchCtrl.text.trim() : null,
      );
      if (mounted) {
        setState(() {
          _allDevices = res.records;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  List<DeviceModel> get _displayedDevices {
    if (!_onlyOnline) return _allDevices;
    return _allDevices.where((d) => d.isOnline).toList();
  }

  DaviModel<DeviceModel> _buildDaviModel(
    AppColorPalette colors,
    bool allSelected,
    List<DeviceModel> displayed,
  ) {
    return DaviModel<DeviceModel>(
      rows: displayed,
      columns: [
        DaviColumn<DeviceModel>(
          id: 'select',
          width: 50,
          headerBuilder: (params) {
            return Center(
              child: Checkbox(
                value: allSelected,
                activeColor: colors.primary,
                onChanged: (val) {
                  setState(() {
                    if (val ?? false) {
                      _selectedIds.addAll(displayed.map((d) => d.deviceCode));
                    } else {
                      for (final d in displayed) {
                        _selectedIds.remove(d.deviceCode);
                      }
                    }
                  });
                },
              ),
            );
          },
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
              style: TextStyle(
                color: colors.primary,
                fontFamily: 'monospace',
                fontWeight: FontWeight.bold,
                fontSize: 12,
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
          dataComparator: (va, vb, a, b) => a.hostname.compareTo(b.hostname),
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
          dataComparator: (va, vb, a, b) => a.displayOs.compareTo(b.displayOs),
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
          dataComparator: (va, vb, a, b) => a.displayIp.compareTo(b.displayIp),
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
          name: 'Nhóm',
          grow: 1,
          sortable: true,
          dataComparator: (va, vb, a, b) => a.groupName.compareTo(b.groupName),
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
    final displayed = _displayedDevices;
    final allSelected = displayed.isNotEmpty &&
        displayed.every((d) => _selectedIds.contains(d.deviceCode));

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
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
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.devices_rounded,
                        color: colors.primary, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Chọn Máy Trạm Mục Tiêu',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Chọn các máy trạm sẽ nhận gói cài đặt / script triển khai',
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
              const SizedBox(height: 14),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 12),

              // Filter toolbar
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      style: TextStyle(color: colors.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Tìm theo Hostname, Mã thiết bị, IP...',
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
                      ),
                      onSubmitted: (_) => _loadDevices(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilterChip(
                    label: const Text('Chỉ máy Online',
                        style: TextStyle(fontSize: 12)),
                    selected: _onlyOnline,
                    selectedColor: colors.primary.withValues(alpha: 0.15),
                    checkmarkColor: colors.primary,
                    labelStyle: TextStyle(
                      color:
                          _onlyOnline ? colors.primary : colors.textSecondary,
                      fontWeight:
                          _onlyOnline ? FontWeight.w600 : FontWeight.normal,
                    ),
                    onSelected: (val) => setState(() => _onlyOnline = val),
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
              const SizedBox(height: 10),

              // Quick select buttons
              Row(
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.select_all_rounded, size: 16),
                    label: const Text('Chọn tất cả máy Online',
                        style: TextStyle(fontSize: 12)),
                    onPressed: () {
                      setState(() {
                        for (final d in _allDevices) {
                          if (d.isOnline) _selectedIds.add(d.deviceCode);
                        }
                      });
                    },
                  ),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    icon: const Icon(Icons.done_all_rounded, size: 16),
                    label: const Text('Chọn tất cả hiển thị',
                        style: TextStyle(fontSize: 12)),
                    onPressed: () {
                      setState(() {
                        _selectedIds.addAll(displayed.map((d) => d.deviceCode));
                      });
                    },
                  ),
                  const SizedBox(width: 8),
                  if (_selectedIds.isNotEmpty)
                    TextButton.icon(
                      icon: const Icon(Icons.clear_all_rounded, size: 16),
                      label: const Text('Bỏ chọn tất cả',
                          style: TextStyle(fontSize: 12)),
                      onPressed: () => setState(() => _selectedIds.clear()),
                    ),
                ],
              ),
              const SizedBox(height: 8),

              // Table list
              Expanded(
                child: _isLoading
                    ? Center(
                        child: CircularProgressIndicator(color: colors.primary))
                    : displayed.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.devices_other_rounded,
                                    size: 44, color: colors.textMuted),
                                const SizedBox(height: 8),
                                Text(
                                  'Không tìm thấy máy trạm phù hợp',
                                  style: TextStyle(color: colors.textSecondary),
                                ),
                              ],
                            ),
                          )
                        : AppTable(
                            rowColor: (rowIndex) =>
                                rowIndex < displayed.length &&
                                        _selectedIds.contains(
                                            displayed[rowIndex].deviceCode)
                                    ? colors.primary.withValues(alpha: 0.08)
                                    : null,
                            child: Davi<DeviceModel>(
                              _buildDaviModel(
                                colors,
                                allSelected,
                                displayed,
                              ),
                            )),
              ),

              const SizedBox(height: 16),

              // Footer
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Đã chọn: ${_selectedIds.length} máy trạm',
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
                        icon: const Icon(Icons.check_rounded, size: 18),
                        label: Text(_selectedIds.isEmpty
                            ? 'Xác nhận (0 máy)'
                            : 'Xác nhận (${_selectedIds.length} máy)'),
                        onPressed: () {
                          final selected = _allDevices
                              .where((d) => _selectedIds.contains(d.deviceCode))
                              .toList();
                          Navigator.of(context).pop(selected);
                        },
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
