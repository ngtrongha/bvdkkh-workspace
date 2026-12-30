import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../device_groups/data/models/device_group_model.dart';
import '../../../device_groups/data/repositories/device_group_repository.dart';
import '../../../devices/data/repositories/device_repository.dart';
import '../../data/models/package_model.dart';
import '../../data/repositories/deployment_repository.dart';
import 'select_devices_dialog.dart';

class CreateJobDialog extends StatefulWidget {
  final PackageModel? initialPackage;
  final String? initialTargetType;
  final List<String>? initialDeviceIds;
  final String? initialGroupGuid;

  const CreateJobDialog({
    super.key,
    this.initialPackage,
    this.initialTargetType,
    this.initialDeviceIds,
    this.initialGroupGuid,
  });

  @override
  State<CreateJobDialog> createState() => _CreateJobDialogState();
}

class _CreateJobDialogState extends State<CreateJobDialog> {
  final _nameController = TextEditingController();
  final _timeoutController = TextEditingController(text: '3600');
  final _retryCountController = TextEditingController(text: '3');
  final _deviceIdsController = TextEditingController();

  List<PackageModel> _packages = [];
  List<DeviceGroupModel> _groups = [];
  int? _selectedPackageId;
  String _targetType = 'all'; // 'all', 'group', 'device'
  String? _selectedGroupGuid;
  String _rebootPolicy = 'none'; // 'none', 'need_reboot', 'reboot'

  int _totalSystemDevices = 0;
  final Set<String> _selectedDeviceIds = {};
  final Map<String, String> _selectedDeviceHostnames = {};

  bool _showAdvancedSettings = false;
  bool _isLoadingData = true;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialPackage != null) {
      _selectedPackageId = widget.initialPackage!.id;
      _nameController.text = 'Triển khai ${widget.initialPackage!.name}';
    }
    if (widget.initialTargetType != null) {
      _targetType = widget.initialTargetType!;
    }
    if (widget.initialDeviceIds != null &&
        widget.initialDeviceIds!.isNotEmpty) {
      _selectedDeviceIds.addAll(widget.initialDeviceIds!);
    }
    if (widget.initialGroupGuid != null) {
      _selectedGroupGuid = widget.initialGroupGuid;
    }
    _loadInitialData();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _timeoutController.dispose();
    _retryCountController.dispose();
    _deviceIdsController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    try {
      final pkgRes = await getIt<DeploymentRepository>().getPackages(size: 100);
      final groupRes = await getIt<DeviceGroupRepository>().getGroups();
      int totalDevs = 0;
      try {
        final devRes = await getIt<DeviceRepository>().getDevices(size: 1);
        totalDevs = devRes.total;
      } catch (_) {}

      if (mounted) {
        setState(() {
          _packages = pkgRes.records;
          _groups = groupRes;
          _totalSystemDevices = totalDevs;
          if (_selectedPackageId == null && _packages.isNotEmpty) {
            _selectedPackageId = _packages.first.id;
            if (_nameController.text.isEmpty) {
              _nameController.text = 'Triển khai ${_packages.first.name}';
            }
          }
          if (_selectedGroupGuid == null && _groups.isNotEmpty) {
            _selectedGroupGuid = _groups.first.guid;
          }
          _isLoadingData = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingData = false);
    }
  }

  Future<void> _handleSubmit() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      AppToast.error(context, title: 'Vui lòng nhập tên tác vụ');
      return;
    }
    if (_selectedPackageId == null) {
      AppToast.error(context, title: 'Vui lòng chọn gói cài đặt');
      return;
    }

    var timeoutSec = int.tryParse(_timeoutController.text.trim()) ?? 3600;
    if (timeoutSec < 180) {
      timeoutSec = 300;
      _timeoutController.text = '300';
      AppToast.warning(
        context,
        title: 'Thời gian chờ quá ngắn',
        description:
            'Đã tự động đặt thời gian chờ 300 giây (5 phút) để máy trạm kịp nhận và thực thi tác vụ.',
      );
    }
    final retryCnt = int.tryParse(_retryCountController.text.trim()) ?? 3;

    final payload = <String, dynamic>{
      'name': name,
      'package_id': _selectedPackageId,
      'target_type': _targetType,
      'timeout_seconds': timeoutSec,
      'retry_count': retryCnt,
      'reboot_policy': _rebootPolicy,
    };

    if (_targetType == 'group') {
      if (_selectedGroupGuid == null || _selectedGroupGuid!.isEmpty) {
        AppToast.error(context, title: 'Vui lòng chọn nhóm thiết bị');
        return;
      }
      payload['group_guid'] = _selectedGroupGuid;
    } else if (_targetType == 'device') {
      final combined = Set<String>.from(_selectedDeviceIds);
      final manualIds = _deviceIdsController.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty);
      combined.addAll(manualIds);

      if (combined.isEmpty) {
        AppToast.error(context,
            title: 'Vui lòng chọn hoặc nhập ít nhất một thiết bị mục tiêu');
        return;
      }
      payload['device_ids'] = combined.toList();
    }

    setState(() => _isSubmitting = true);
    try {
      final success = await getIt<DeploymentRepository>().createJob(payload);
      if (!mounted) return;
      if (success) {
        AppToast.success(
          context,
          title: 'Tạo tác vụ thành công',
          description: 'Lệnh triển khai đã được gửi tới các thiết bị mục tiêu.',
        );
        Navigator.of(context).pop(true);
      } else {
        AppToast.error(context, title: 'Không thể tạo tác vụ');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(
          context,
          title: 'Lỗi tạo tác vụ',
          description: e.toString(),
        );
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return AlertDialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.border),
      ),
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      actionsPadding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: colors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(Icons.rocket_launch_rounded,
                color: colors.primary, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Lập lịch Tác vụ Cài đặt (Job)',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 520,
        child: _isLoadingData
            ? SizedBox(
                height: 200,
                child: Center(
                  child: CircularProgressIndicator(color: colors.primary),
                ),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Divider(color: colors.border, height: 16),
                    const SizedBox(height: 8),

                    // Tóm tắt kế hoạch triển khai
                    _buildSummaryCard(colors),

                    // Tên tác vụ
                    TextField(
                      controller: _nameController,
                      style: TextStyle(color: colors.textPrimary, fontSize: 13),
                      decoration: const InputDecoration(
                        labelText: 'Tên tác vụ triển khai *',
                        hintText: 'Ví dụ: Cài đặt Google Chrome toàn viện',
                        prefixIcon: Icon(Icons.edit_note_rounded, size: 18),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Chọn gói cài đặt
                    if (_packages.isEmpty)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colors.warning.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: colors.warning.withValues(alpha: 0.3)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.warning_amber_rounded,
                                color: colors.warning, size: 20),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Chưa có gói cài đặt nào. Vui lòng tải gói lên trước tại mục "Gói Cài Đặt".',
                                style: TextStyle(
                                    color: colors.warning, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      AppDropdown<AppDropdownItem<int>>(
                        labelText: 'Gói cài đặt / Script *',
                        items: _packages
                            .map((pkg) => AppDropdownItem<int>(
                                  value: pkg.id,
                                  label: '${pkg.name} (${pkg.version})',
                                  subtitle:
                                      '${pkg.os} • ${pkg.fileName} • ${pkg.formattedSize}',
                                  icon: Icons.inventory_2_rounded,
                                ))
                            .toList(),
                        initialItem: _packages
                            .map((pkg) => AppDropdownItem<int>(
                                  value: pkg.id,
                                  label: '${pkg.name} (${pkg.version})',
                                  subtitle:
                                      '${pkg.os} • ${pkg.fileName} • ${pkg.formattedSize}',
                                  icon: Icons.inventory_2_rounded,
                                ))
                            .firstWhere(
                              (it) => it.value == _selectedPackageId,
                              orElse: () => AppDropdownItem<int>(
                                value: _packages.first.id,
                                label:
                                    '${_packages.first.name} (${_packages.first.version})',
                                subtitle: _packages.first.fileName,
                              ),
                            ),
                        onChanged: (item) {
                          if (item != null) {
                            setState(() {
                              _selectedPackageId = item.value;
                              final pkg = _packages
                                  .firstWhere((p) => p.id == item.value);
                              if (_nameController.text.isEmpty ||
                                  _nameController.text
                                      .startsWith('Triển khai ')) {
                                _nameController.text = 'Triển khai ${pkg.name}';
                              }
                            });
                          }
                        },
                      ),
                    const SizedBox(height: 14),

                    // Phạm vi mục tiêu
                    AppDropdown<AppDropdownItem<String>>(
                      labelText: 'Mục tiêu triển khai *',
                      items: const [
                        AppDropdownItem<String>(
                          value: 'all',
                          label: 'Toàn bộ thiết bị (All devices)',
                          subtitle:
                              'Phát lệnh đến tất cả máy trạm trong hệ thống',
                          icon: Icons.devices_rounded,
                        ),
                        AppDropdownItem<String>(
                          value: 'group',
                          label: 'Theo nhóm thiết bị',
                          subtitle:
                              'Chỉ áp dụng cho các máy thuộc nhóm chỉ định',
                          icon: Icons.folder_shared_rounded,
                        ),
                        AppDropdownItem<String>(
                          value: 'device',
                          label: 'Chỉ định thiết bị cụ thể',
                          subtitle: 'Nhập ID hoặc chọn từ danh sách máy cần cài',
                          icon: Icons.computer_rounded,
                        ),
                      ],
                      initialItem: [
                        const AppDropdownItem<String>(
                          value: 'all',
                          label: 'Toàn bộ thiết bị (All devices)',
                          subtitle:
                              'Phát lệnh đến tất cả máy trạm trong hệ thống',
                          icon: Icons.devices_rounded,
                        ),
                        const AppDropdownItem<String>(
                          value: 'group',
                          label: 'Theo nhóm thiết bị',
                          subtitle:
                              'Chỉ áp dụng cho các máy thuộc nhóm chỉ định',
                          icon: Icons.folder_shared_rounded,
                        ),
                        const AppDropdownItem<String>(
                          value: 'device',
                          label: 'Chỉ định thiết bị cụ thể',
                          subtitle: 'Nhập ID hoặc chọn từ danh sách máy cần cài',
                          icon: Icons.computer_rounded,
                        ),
                      ].firstWhere((it) => it.value == _targetType),
                      onChanged: (item) {
                        if (item != null) {
                          setState(() => _targetType = item.value);
                        }
                      },
                    ),
                    const SizedBox(height: 14),

                    // Nếu chọn toàn bộ
                    if (_targetType == 'all') ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                              color: colors.primary.withValues(alpha: 0.2)),
                        ),
                        child: Row(
                          children: [
                            Icon(Icons.info_outline_rounded,
                                color: colors.primary, size: 18),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _totalSystemDevices > 0
                                    ? 'Tác vụ sẽ được gửi tự động đến toàn bộ $_totalSystemDevices máy trạm đã đăng ký.'
                                    : 'Tác vụ sẽ được gửi tự động đến toàn bộ máy trạm trong hệ thống.',
                                style: TextStyle(
                                    color: colors.textPrimary, fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // Nếu chọn nhóm
                    if (_targetType == 'group') ...[
                      if (_groups.isEmpty)
                        Text(
                          'Chưa có nhóm thiết bị nào được tạo.',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 12),
                        )
                      else
                        AppDropdown<AppDropdownItem<String>>(
                          labelText: 'Chọn nhóm thiết bị *',
                          items: _groups
                              .map((g) => AppDropdownItem<String>(
                                    value: g.guid,
                                    label: g.name,
                                    subtitle: 'Nhóm: ${g.guid}',
                                    icon: Icons.group_work_rounded,
                                  ))
                              .toList(),
                          initialItem: _groups
                              .map((g) => AppDropdownItem<String>(
                                    value: g.guid,
                                    label: g.name,
                                    subtitle: 'Nhóm: ${g.guid}',
                                    icon: Icons.group_work_rounded,
                                  ))
                              .firstWhere(
                                (it) => it.value == _selectedGroupGuid,
                                orElse: () => AppDropdownItem<String>(
                                  value: _groups.first.guid,
                                  label: _groups.first.name,
                                ),
                              ),
                          onChanged: (item) {
                            if (item != null) {
                              setState(() => _selectedGroupGuid = item.value);
                            }
                          },
                        ),
                      const SizedBox(height: 14),
                    ],

                    // Nếu chọn thiết bị cụ thể
                    if (_targetType == 'device') ...[
                      Row(
                        children: [
                          ElevatedButton.icon(
                            icon: const Icon(Icons.devices_rounded, size: 16),
                            label: Text(_selectedDeviceIds.isEmpty
                                ? 'Chọn máy trạm mục tiêu...'
                                : 'Thay đổi danh sách (${_selectedDeviceIds.length} máy đã chọn)'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: colors.surfaceDark,
                              foregroundColor: colors.primary,
                              side: BorderSide(
                                  color: colors.primary.withValues(alpha: 0.4)),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () async {
                              final picked = await SelectDevicesDialog.show(
                                context,
                                initialSelectedIds: _selectedDeviceIds,
                              );
                              if (picked != null && mounted) {
                                setState(() {
                                  _selectedDeviceIds.clear();
                                  _selectedDeviceHostnames.clear();
                                  for (final d in picked) {
                                    _selectedDeviceIds.add(d.deviceCode);
                                    _selectedDeviceHostnames[d.deviceCode] =
                                        d.hostname.isNotEmpty
                                            ? d.hostname
                                            : d.deviceCode;
                                  }
                                });
                              }
                            },
                          ),
                          if (_selectedDeviceIds.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            TextButton(
                              onPressed: () {
                                setState(() {
                                  _selectedDeviceIds.clear();
                                  _selectedDeviceHostnames.clear();
                                });
                              },
                              child: const Text('Bỏ chọn tất cả',
                                  style: TextStyle(fontSize: 12)),
                            ),
                          ],
                        ],
                      ),
                      if (_selectedDeviceIds.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Container(
                          constraints: const BoxConstraints(maxHeight: 110),
                          width: double.infinity,
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: colors.surfaceDark,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: colors.border),
                          ),
                          child: SingleChildScrollView(
                            child: Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: _selectedDeviceIds.map((id) {
                                final name =
                                    _selectedDeviceHostnames[id] ?? id;
                                return Chip(
                                  backgroundColor: colors.surface,
                                  side: BorderSide(color: colors.border),
                                  label: Text(
                                    name == id ? id : '$name ($id)',
                                    style: TextStyle(
                                        color: colors.textPrimary,
                                        fontSize: 11),
                                  ),
                                  deleteIcon:
                                      const Icon(Icons.close_rounded, size: 14),
                                  onDeleted: () {
                                    setState(() {
                                      _selectedDeviceIds.remove(id);
                                      _selectedDeviceHostnames.remove(id);
                                    });
                                  },
                                );
                              }).toList(),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      TextField(
                        controller: _deviceIdsController,
                        style: TextStyle(
                            color: colors.textPrimary, fontSize: 12),
                        decoration: const InputDecoration(
                          labelText:
                              'Hoặc nhập thêm ID thủ công (phân cách bằng dấu phẩy)',
                          hintText: 'Ví dụ: 123456789, 987654321',
                          prefixIcon: Icon(Icons.edit_note_rounded, size: 16),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],

                    // Khởi động lại máy (Reboot policy) thân thiện với người dùng
                    AppDropdown<AppDropdownItem<String>>(
                      labelText: 'Khởi động lại máy sau khi cài đặt',
                      items: const [
                        AppDropdownItem<String>(
                          value: 'none',
                          label: 'Không khởi động lại (Khuyên dùng)',
                          subtitle: 'Không làm gián đoạn công việc của nhân viên/bác sĩ',
                          icon: Icons.check_circle_outline_rounded,
                        ),
                        AppDropdownItem<String>(
                          value: 'need_reboot',
                          label: 'Khởi động nếu phần mềm yêu cầu',
                          subtitle: 'Chỉ khởi động lại khi bộ cài yêu cầu (mã 3010)',
                          icon: Icons.restart_alt_rounded,
                        ),
                        AppDropdownItem<String>(
                          value: 'reboot',
                          label: 'Bắt buộc khởi động lại ngay',
                          subtitle: 'Tự động hẹn giờ khởi động máy trạm sau khi cài xong',
                          icon: Icons.power_settings_new_rounded,
                        ),
                      ],
                      initialItem: [
                        const AppDropdownItem<String>(
                          value: 'none',
                          label: 'Không khởi động lại (Khuyên dùng)',
                          subtitle: 'Không làm gián đoạn công việc của nhân viên/bác sĩ',
                          icon: Icons.check_circle_outline_rounded,
                        ),
                        const AppDropdownItem<String>(
                          value: 'need_reboot',
                          label: 'Khởi động nếu phần mềm yêu cầu',
                          subtitle: 'Chỉ khởi động lại khi bộ cài yêu cầu (mã 3010)',
                          icon: Icons.restart_alt_rounded,
                        ),
                        const AppDropdownItem<String>(
                          value: 'reboot',
                          label: 'Bắt buộc khởi động lại ngay',
                          subtitle: 'Tự động hẹn giờ khởi động máy trạm sau khi cài xong',
                          icon: Icons.power_settings_new_rounded,
                        ),
                      ].firstWhere((it) => it.value == _rebootPolicy),
                      onChanged: (item) {
                        if (item != null) {
                          setState(() => _rebootPolicy = item.value);
                        }
                      },
                    ),
                    const SizedBox(height: 14),

                    // Tùy chọn nâng cao (Collapsible)
                    InkWell(
                      onTap: () => setState(
                          () => _showAdvancedSettings = !_showAdvancedSettings),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: BoxDecoration(
                          color: colors.surfaceDark,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: colors.border),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.tune_rounded,
                              size: 16,
                              color: colors.textSecondary,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              _showAdvancedSettings
                                  ? 'Ẩn tùy chọn nâng cao'
                                  : 'Tùy chọn nâng cao (thời gian chờ, thử lại)',
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const Spacer(),
                            if (!_showAdvancedSettings)
                              Text(
                                'Mặc định: 60 phút • 3 lần thử',
                                style: TextStyle(
                                    color: colors.textMuted, fontSize: 11),
                              ),
                          ],
                        ),
                      ),
                    ),

                    if (_showAdvancedSettings) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _timeoutController,
                              keyboardType: TextInputType.number,
                              style: TextStyle(
                                  color: colors.textPrimary, fontSize: 13),
                              decoration: const InputDecoration(
                                labelText: 'Timeout (giây)',
                                hintText: '3600',
                                helperText: 'Mặc định 3600s = 1 giờ',
                                prefixIcon:
                                    Icon(Icons.timer_outlined, size: 18),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _retryCountController,
                              keyboardType: TextInputType.number,
                              style: TextStyle(
                                  color: colors.textPrimary, fontSize: 13),
                              decoration: const InputDecoration(
                                labelText: 'Số lần thử lại khi lỗi',
                                hintText: '3',
                                helperText: 'Tự thử lại nếu mất mạng',
                                prefixIcon: Icon(Icons.replay_rounded, size: 18),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: _isSubmitting ? null : () => Navigator.of(context).pop(),
          child: Text('Hủy', style: TextStyle(color: colors.textSecondary)),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: colors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
          onPressed:
              (_isSubmitting || _packages.isEmpty) ? null : _handleSubmit,
          icon: _isSubmitting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white),
                )
              : const Icon(Icons.send_rounded, size: 16),
          label:
              Text(_isSubmitting ? 'Đang gửi lệnh...' : 'Phát lệnh Triển khai'),
        ),
      ],
    );
  }

  Widget _buildSummaryCard(AppColorPalette colors) {
    PackageModel? selectedPkg;
    for (final p in _packages) {
      if (p.id == _selectedPackageId) {
        selectedPkg = p;
        break;
      }
    }
    final pkgName = selectedPkg != null
        ? '${selectedPkg.name} (v${selectedPkg.version})'
        : 'Chưa chọn';

    String targetDesc = '';
    if (_targetType == 'all') {
      targetDesc = _totalSystemDevices > 0
          ? 'Toàn bộ $_totalSystemDevices máy trạm'
          : 'Toàn bộ máy trạm trong hệ thống';
    } else if (_targetType == 'group') {
      DeviceGroupModel? grp;
      for (final g in _groups) {
        if (g.guid == _selectedGroupGuid) {
          grp = g;
          break;
        }
      }
      targetDesc = grp != null ? 'Nhóm "${grp.name}"' : 'Nhóm chỉ định';
    } else {
      final count = _selectedDeviceIds.length;
      targetDesc = count > 0 ? '$count máy trạm đã chọn' : 'Chưa chọn máy nào';
    }

    return Container(
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.primary.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, color: colors.primary, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Tóm tắt kế hoạch:',
                  style: TextStyle(
                    color: colors.primary,
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 2),
                RichText(
                  text: TextSpan(
                    style: TextStyle(color: colors.textPrimary, fontSize: 12),
                    children: [
                      const TextSpan(text: 'Sẽ cài đặt: '),
                      TextSpan(
                        text: pkgName,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const TextSpan(text: '\nĐến: '),
                      TextSpan(
                        text: targetDesc,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const TextSpan(text: ' • '),
                      TextSpan(
                        text: 'Tự động chạy ngầm trong nền',
                        style: TextStyle(
                            color: colors.success,
                            fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
