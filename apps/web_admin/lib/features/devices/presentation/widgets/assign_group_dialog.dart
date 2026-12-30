import 'package:material_ui/material_ui.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../device_groups/data/models/device_group_model.dart';
import '../../../device_groups/data/repositories/device_group_repository.dart';

class AssignGroupDialog extends StatefulWidget {
  final List<String> deviceIds;
  final DeviceGroupRepository groupRepository;
  final Function(String groupGuid) onAssign;

  const AssignGroupDialog({
    super.key,
    required this.deviceIds,
    required this.groupRepository,
    required this.onAssign,
  });

  @override
  State<AssignGroupDialog> createState() => _AssignGroupDialogState();
}

class _AssignGroupDialogState extends State<AssignGroupDialog> {
  bool _isLoading = true;
  List<DeviceGroupModel> _groups = [];
  String _selectedGroupGuid = 'null';

  @override
  void initState() {
    super.initState();
    _loadGroups();
  }

  Future<void> _loadGroups() async {
    try {
      final res = await widget.groupRepository.getGroups();
      setState(() {
        _groups = res;
        _isLoading = false;
      });
    } catch (_) {
      setState(() => _isLoading = false);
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
      title: Row(
        children: [
          Icon(Icons.folder_shared_rounded, color: colors.primary, size: 22),
          const SizedBox(width: 10),
          Text(
            'Gán nhóm thiết bị (${widget.deviceIds.length} máy)',
            style: TextStyle(
                color: colors.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.bold),
          ),
        ],
      ),
      content: SizedBox(
        width: 420,
        child: _isLoading
            ? Center(
                child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: CircularProgressIndicator(color: colors.primary)))
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Chọn nhóm khoa/phòng đích để phân quyền và quản lý:',
                    style: TextStyle(color: colors.textSecondary, fontSize: 13),
                  ),
                  const SizedBox(height: 16),
                  AppDropdown<AppDropdownItem<String>>.search(
                    items: [
                      const AppDropdownItem<String>(
                        value: 'null',
                        label: 'Chưa gán nhóm (Mặc định)',
                        icon: Icons.folder_off_outlined,
                      ),
                      ..._groups.map((g) => AppDropdownItem<String>(
                            value: g.guid,
                            label: g.name,
                            icon: Icons.folder_rounded,
                          )),
                    ],
                    initialItem: [
                      const AppDropdownItem<String>(
                        value: 'null',
                        label: 'Chưa gán nhóm (Mặc định)',
                        icon: Icons.folder_off_outlined,
                      ),
                      ..._groups.map((g) => AppDropdownItem<String>(
                            value: g.guid,
                            label: g.name,
                            icon: Icons.folder_rounded,
                          )),
                    ].firstWhere(
                      (item) => item.value == _selectedGroupGuid,
                      orElse: () => const AppDropdownItem<String>(
                        value: 'null',
                        label: 'Chưa gán nhóm (Mặc định)',
                      ),
                    ),
                    onChanged: (item) {
                      if (item != null) {
                        setState(() => _selectedGroupGuid = item.value);
                      }
                    },
                  ),
                ],
              ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: colors.primary,
            foregroundColor: colors.primaryButtonText,
          ),
          onPressed: _isLoading
              ? null
              : () {
                  Navigator.of(context).pop();
                  widget.onAssign(_selectedGroupGuid);
                },
          child: const Text('Xác nhận gán nhóm'),
        ),
      ],
    );
  }
}
