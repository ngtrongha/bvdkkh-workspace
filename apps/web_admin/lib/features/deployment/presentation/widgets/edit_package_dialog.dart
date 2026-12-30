import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../data/models/package_model.dart';
import '../../data/repositories/deployment_repository.dart';

class EditPackageDialog extends StatefulWidget {
  final PackageModel package;

  const EditPackageDialog({super.key, required this.package});

  static Future<bool?> show(
    BuildContext context, {
    required PackageModel package,
    VoidCallback? onUpdated,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => EditPackageDialog(package: package),
    );
    if (result == true && onUpdated != null) {
      onUpdated();
    }
    return result;
  }

  @override
  State<EditPackageDialog> createState() => _EditPackageDialogState();
}

class _EditPackageDialogState extends State<EditPackageDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _versionController;
  late final TextEditingController _installCmdController;
  late final TextEditingController _uninstallCmdController;
  late final TextEditingController _descriptionController;
  late final TextEditingController _samplePathController;

  late String _os;
  late String _arch;
  late bool _isActive;
  bool _showAdvanced = false;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.package.name);
    _versionController = TextEditingController(text: widget.package.version);
    _installCmdController =
        TextEditingController(text: widget.package.installCommand);
    _uninstallCmdController =
        TextEditingController(text: widget.package.uninstallCommand);
    _descriptionController =
        TextEditingController(text: widget.package.description);
    _samplePathController =
        TextEditingController(text: widget.package.samplePath);

    _os = widget.package.os.isNotEmpty ? widget.package.os : 'Windows';
    _arch = widget.package.architecture.isNotEmpty
        ? widget.package.architecture
        : 'x64';
    _isActive = widget.package.isActive;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _versionController.dispose();
    _installCmdController.dispose();
    _uninstallCmdController.dispose();
    _descriptionController.dispose();
    _samplePathController.dispose();
    super.dispose();
  }

  Future<void> _handleSave() async {
    final name = _nameController.text.trim();
    final version = _versionController.text.trim();
    if (name.isEmpty || version.isEmpty) {
      AppToast.error(context, title: 'Vui lòng nhập tên và phiên bản gói');
      return;
    }

    setState(() => _isSaving = true);
    try {
      final payload = <String, dynamic>{
        'name': name,
        'version': version,
        'os': _os,
        'architecture': _arch,
        'install_command': _installCmdController.text.trim(),
        'uninstall_command': _uninstallCmdController.text.trim(),
        'description': _descriptionController.text.trim(),
        'sample_path': _samplePathController.text.trim(),
        'is_active': _isActive ? 'true' : 'false',
      };

      final ok = await getIt<DeploymentRepository>()
          .updatePackage(widget.package.id, payload);
      if (!mounted) return;

      if (ok) {
        AppToast.success(context,
            title: 'Cập nhật thành công',
            description: 'Thông tin gói phần mềm đã được lưu.');
        Navigator.of(context).pop(true);
      } else {
        AppToast.error(context, title: 'Không thể cập nhật gói');
      }
    } catch (e) {
      if (mounted) {
        AppToast.error(context,
            title: 'Lỗi cập nhật', description: e.toString());
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Dialog(
      backgroundColor: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: colors.border),
      ),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 680),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.edit_note_rounded,
                        color: colors.primary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Chỉnh sửa Gói phần mềm',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        Text(
                          widget.package.fileName,
                          style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 12,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: colors.textSecondary),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 14),

              // Form fields
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            flex: 3,
                            child: TextField(
                              controller: _nameController,
                              style: TextStyle(
                                  color: colors.textPrimary, fontSize: 13),
                              decoration: const InputDecoration(
                                labelText: 'Tên gói phần mềm *',
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 2,
                            child: TextField(
                              controller: _versionController,
                              style: TextStyle(
                                  color: colors.textPrimary, fontSize: 13),
                              decoration: const InputDecoration(
                                labelText: 'Phiên bản *',
                                isDense: true,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      if (widget.package.isZip) ...[
                        TextField(
                          controller: _samplePathController,
                          style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 12,
                              fontFamily: 'monospace'),
                          decoration: const InputDecoration(
                            labelText: 'Đường dẫn thư mục phần mềm đích (.zip patch)',
                            hintText: r'VD: C:\Medibox\Medibox.exe hoặc C:\HIS\HIS.exe',
                            helperText:
                                'Hệ thống tự động dò tìm ổ D:, E:... nếu máy trạm cài khác ổ C:.',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],

                      TextField(
                        controller: _descriptionController,
                        maxLines: 3,
                        style: TextStyle(
                            color: colors.textPrimary, fontSize: 13),
                        decoration: const InputDecoration(
                          labelText: 'Mô tả / Ghi chú phát hành',
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Tùy chọn kỹ thuật viên (Collapsible)
                      InkWell(
                        onTap: () => setState(() => _showAdvanced = !_showAdvanced),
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
                                _showAdvanced
                                    ? 'Ẩn tùy chọn kỹ thuật'
                                    : 'Tùy chọn kỹ thuật viên (lệnh cài đặt, kiến trúc, HĐH)',
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      if (_showAdvanced) ...[
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: AppDropdown<AppDropdownItem<String>>(
                                labelText: 'Hệ điều hành',
                                items: const [
                                  AppDropdownItem<String>(
                                      value: 'Windows', label: 'Windows'),
                                  AppDropdownItem<String>(
                                      value: 'Linux', label: 'Linux'),
                                  AppDropdownItem<String>(
                                      value: 'macOS', label: 'macOS'),
                                ],
                                initialItem: [
                                  const AppDropdownItem<String>(
                                      value: 'Windows', label: 'Windows'),
                                  const AppDropdownItem<String>(
                                      value: 'Linux', label: 'Linux'),
                                  const AppDropdownItem<String>(
                                      value: 'macOS', label: 'macOS'),
                                ].firstWhere(
                                  (item) => item.value == _os,
                                  orElse: () => const AppDropdownItem<String>(
                                      value: 'Windows', label: 'Windows'),
                                ),
                                onChanged: (item) {
                                  if (item != null) {
                                    setState(() => _os = item.value);
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppDropdown<AppDropdownItem<String>>(
                                labelText: 'Kiến trúc',
                                items: const [
                                  AppDropdownItem<String>(
                                      value: 'x64', label: 'x64 (64-bit)'),
                                  AppDropdownItem<String>(
                                      value: 'x86', label: 'x86 (32-bit)'),
                                  AppDropdownItem<String>(
                                      value: 'arm64', label: 'ARM64'),
                                ],
                                initialItem: [
                                  const AppDropdownItem<String>(
                                      value: 'x64', label: 'x64 (64-bit)'),
                                  const AppDropdownItem<String>(
                                      value: 'x86', label: 'x86 (32-bit)'),
                                  const AppDropdownItem<String>(
                                      value: 'arm64', label: 'ARM64'),
                                ].firstWhere(
                                  (item) => item.value == _arch,
                                  orElse: () => const AppDropdownItem<String>(
                                      value: 'x64', label: 'x64 (64-bit)'),
                                ),
                                onChanged: (item) {
                                  if (item != null) {
                                    setState(() => _arch = item.value);
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),

                        TextField(
                          controller: _installCmdController,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 12,
                            fontFamily: 'monospace',
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Lệnh Cài đặt (Silent Install Command)',
                            hintText: 'VD: setup.exe /S hoặc msiexec /i package.msi /qn',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 14),

                        TextField(
                          controller: _uninstallCmdController,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 12,
                            fontFamily: 'monospace',
                          ),
                          decoration: const InputDecoration(
                            labelText: 'Lệnh Gỡ cài đặt (Tùy chọn)',
                            isDense: true,
                          ),
                        ),
                      ],

                      const SizedBox(height: 14),

                      // Active Switch
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('Kích hoạt gói này',
                            style: TextStyle(
                                color: colors.textPrimary, fontSize: 13)),
                        subtitle: Text(
                            'Cho phép quản trị viên chọn gói này để triển khai',
                            style: TextStyle(
                                color: colors.textSecondary, fontSize: 11)),
                        value: _isActive,
                        activeThumbColor: colors.primary,
                        onChanged: (val) => setState(() => _isActive = val),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),
              Divider(color: colors.border, height: 1),
              const SizedBox(height: 16),

              // Footer
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: _isSaving
                        ? null
                        : () => Navigator.of(context).pop(false),
                    child: const Text('Hủy'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.primaryButtonText,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 12),
                    ),
                    icon: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(Icons.save_rounded, size: 16),
                    label: Text(_isSaving ? 'Đang lưu...' : 'Lưu Thay Đổi'),
                    onPressed: _isSaving ? null : _handleSave,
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
