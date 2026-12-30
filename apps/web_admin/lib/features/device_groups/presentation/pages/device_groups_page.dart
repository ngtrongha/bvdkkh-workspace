import 'package:davi/davi.dart';
import 'package:material_ui/material_ui.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../shared/widgets/app_table.dart';
import '../../../../core/utils/vietnamese_utils.dart';
import '../../../../shared/widgets/responsive_page_header.dart';
import '../../data/models/device_group_model.dart';
import '../../data/repositories/device_group_repository.dart';
import '../widgets/add_devices_to_group_dialog.dart';
import '../widgets/group_devices_dialog.dart';

class DeviceGroupsPage extends StatefulWidget {
  const DeviceGroupsPage({super.key});

  @override
  State<DeviceGroupsPage> createState() => _DeviceGroupsPageState();
}

class _DeviceGroupsPageState extends State<DeviceGroupsPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  List<DeviceGroupModel> _groups = [];
  List<DeviceGroupModel> _filteredGroups = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadGroups();
  }

  void _loadGroups() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final res = await getIt<DeviceGroupRepository>().getGroups();
      if (!mounted) return;
      setState(() {
        _groups = res;
        _applyFilter();
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _applyFilter() {
    final query = _searchCtrl.text.trim();
    if (query.isEmpty) {
      _filteredGroups = List.from(_groups);
    } else {
      _filteredGroups = _groups.where((g) {
        return VietnameseUtils.match(g.name, query) ||
            VietnameseUtils.match(g.note, query);
      }).toList();
    }
  }

  void _openCreateDialog() {
    final colors = AppColors.of(context);
    final nameCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: colors.border)),
        child: Container(
          width: context.isCompact ? double.infinity : 440,
          padding: context.isCompact
              ? const EdgeInsets.all(16)
              : const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Tạo Nhóm Thiết bị Mới',
                  style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w500)),
              Divider(color: colors.border, height: 24),
              TextField(
                  controller: nameCtrl,
                  style: TextStyle(color: colors.textPrimary),
                  decoration: const InputDecoration(
                      labelText: 'Tên nhóm (ví dụ: Khoa Cấp Cứu)')),
              const SizedBox(height: 12),
              TextField(
                  controller: noteCtrl,
                  style: TextStyle(color: colors.textPrimary),
                  decoration:
                      const InputDecoration(labelText: 'Ghi chú mô tả')),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Hủy')),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.primaryButtonText,
                    ),
                    onPressed: () async {
                      if (nameCtrl.text.trim().isEmpty) return;
                      Navigator.of(ctx).pop();
                      await getIt<DeviceGroupRepository>().createGroup(
                          nameCtrl.text.trim(), noteCtrl.text.trim());
                      if (mounted) _loadGroups();
                    },
                    child: const Text('Tạo nhóm'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _openEditDialog(DeviceGroupModel grp) {
    final colors = AppColors.of(context);
    final nameCtrl = TextEditingController(text: grp.name);

    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: colors.surface,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: colors.border)),
        child: Container(
          width: 440,
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Đổi tên Nhóm Thiết bị',
                  style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w500)),
              Divider(color: colors.border, height: 24),
              TextField(
                  controller: nameCtrl,
                  style: TextStyle(color: colors.textPrimary),
                  decoration: const InputDecoration(labelText: 'Tên nhóm mới')),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('Hủy')),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.primaryButtonText,
                    ),
                    onPressed: () async {
                      if (nameCtrl.text.trim().isEmpty) return;
                      Navigator.of(ctx).pop();
                      await getIt<DeviceGroupRepository>()
                          .editGroup(grp.guid, nameCtrl.text.trim());
                      if (mounted) _loadGroups();
                    },
                    child: const Text('Lưu thay đổi'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _confirmDeleteGroup(DeviceGroupModel grp) {
    final colors = AppColors.of(context);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        title: Text('Xác nhận xóa nhóm',
            style: TextStyle(color: colors.textPrimary)),
        content: Text(
          'Bạn có chắc chắn muốn xóa nhóm "${grp.name}" (${grp.deviceCount} máy)?\nCác máy trong nhóm sẽ trở về trạng thái Chưa phân nhóm.',
          style: TextStyle(color: colors.textSecondary),
        ),
        actions: [
          OutlinedButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Hủy')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () async {
              Navigator.of(ctx).pop();
              await getIt<DeviceGroupRepository>().deleteGroup(grp.guid);
              if (mounted) _loadGroups();
            },
            child: const Text('Xóa nhóm'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final totalAssignedDevices =
        _groups.fold<int>(0, (sum, g) => sum + g.deviceCount);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Padding(
        padding: context.pagePadding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Title Header
            ResponsivePageHeader(
              title: 'Quản lý Nhóm Thiết bị (Khoa Phòng)',
              subtitle:
                  'Phân cấp thiết bị theo khoa/phòng và điều chuyển giữa các nhóm',
              actions: [
                ElevatedButton.icon(
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Thêm nhóm mới'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colors.primary,
                    foregroundColor: colors.primaryButtonText,
                  ),
                  onPressed: _openCreateDialog,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                '${_groups.length} nhóm · $totalAssignedDevices máy đã gán',
                style: AppDesignTokens.mono(
                  colors.textMuted,
                  size: 12,
                  weight: FontWeight.w400,
                ),
              ),
            ),

            // Search toolbar
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _searchCtrl,
                    style: TextStyle(color: colors.textPrimary),
                    decoration: InputDecoration(
                      hintText: 'Tìm kiếm tên nhóm, khoa/phòng...',
                      prefixIcon: Icon(Icons.search_rounded,
                          size: 18, color: colors.textSecondary),
                      suffixIcon: _searchCtrl.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 16),
                              onPressed: () {
                                _searchCtrl.clear();
                                setState(_applyFilter);
                              },
                            )
                          : null,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 12),
                    ),
                    onChanged: (_) => setState(_applyFilter),
                  ),
                ),
                const SizedBox(width: 12),
                IconButton(
                  icon:
                      Icon(Icons.refresh_rounded, color: colors.textSecondary),
                  tooltip: 'Làm mới',
                  onPressed: _loadGroups,
                ),
              ],
            ),
            const SizedBox(height: 16),

            // Main Table
            Expanded(
              child: _isLoading
                  ? Center(
                      child: CircularProgressIndicator(color: colors.primary))
                  : _filteredGroups.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.folder_off_outlined,
                                  size: 48, color: colors.textMuted),
                              const SizedBox(height: 12),
                              Text('Không tìm thấy nhóm thiết bị nào',
                                  style:
                                      TextStyle(color: colors.textSecondary)),
                            ],
                          ),
                        )
                      : context.isDesktop
                          ? _buildTable(colors)
                          : ListView.separated(
                              padding: const EdgeInsets.all(12),
                              itemCount: _filteredGroups.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (ctx, i) => _buildGroupCard(
                                  ctx, _filteredGroups[i], colors),
                            ),
            ),
          ],
        ),
      ),
    );
  }

  /// Stacked group layout for phones. The desktop table needs ~630px of fixed
  /// columns, which does not fit a 320-430px viewport.
  Widget _buildGroupCard(
    BuildContext context,
    DeviceGroupModel grp,
    AppColorPalette colors,
  ) {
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
          InkWell(
            onTap: () => GroupDevicesDialog.show(context, grp, _loadGroups),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHigh,
                    borderRadius:
                        BorderRadius.circular(AppDesignTokens.radiusControl),
                    border: Border.all(color: colors.border),
                  ),
                  child: Icon(Icons.folder_shared_rounded,
                      color: colors.textSecondary, size: 18),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        grp.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w500,
                          fontSize: 14,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Nhấn để xem danh sách máy',
                        style: TextStyle(color: colors.textMuted, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Text(
                  '${grp.deviceCount} máy',
                  style: AppDesignTokens.mono(
                    grp.deviceCount > 0 ? colors.primary : colors.textMuted,
                    size: 12,
                    weight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          if (grp.note.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              grp.note,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: colors.textSecondary),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.visibility_outlined, size: 16),
                  label: const Text('Danh sách máy'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colors.textPrimary,
                    backgroundColor: colors.surfaceContainerHigh,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    textStyle: const TextStyle(
                        fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                  onPressed: () =>
                      GroupDevicesDialog.show(context, grp, _loadGroups),
                ),
              ),
              const SizedBox(width: 8),
              _IconAction(
                icon: Icons.group_add_outlined,
                tint: colors.success,
                tooltip: 'Thêm thiết bị vào nhóm',
                onPressed: () =>
                    AddDevicesToGroupDialog.show(context, grp, _loadGroups),
              ),
              const SizedBox(width: 8),
              _IconAction(
                icon: Icons.edit_outlined,
                tint: colors.warning,
                tooltip: 'Đổi tên nhóm',
                onPressed: () => _openEditDialog(grp),
              ),
              const SizedBox(width: 8),
              _IconAction(
                icon: Icons.delete_outline_rounded,
                tint: colors.danger,
                tooltip: 'Xóa nhóm',
                onPressed: () => _confirmDeleteGroup(grp),
              ),
            ],
          ),
        ],
      ),
    );
  }
  /// Desktop-only Davi table for device groups.
  Widget _buildTable(AppColorPalette colors) {
    return Builder(
      builder: (context) {
        final model = DaviModel<DeviceGroupModel>(
          rows: _filteredGroups,
          columns: [
            DaviColumn<DeviceGroupModel>(
              id: 'name',
              name: 'Tên nhóm phòng ban',
              grow: 2,
              width: 250,
              sortable: true,
              dataComparator: (va, vb, a, b) => a.name.compareTo(b.name),
              cellWidget: (params) {
                final grp = params.data;
                return InkWell(
                  onTap: () =>
                      GroupDevicesDialog.show(context, grp, _loadGroups),
                  child: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(
                              AppDesignTokens.radiusControl),
                          border: Border.all(color: colors.border),
                        ),
                        child: Icon(
                          Icons.folder_shared_rounded,
                          color: colors.textSecondary,
                          size: 16,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          grp.name,
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            DaviColumn<DeviceGroupModel>(
              id: 'note',
              name: 'Ghi chú mô tả',
              grow: 1,
              width: 180,
              sortable: true,
              dataComparator: (va, vb, a, b) => a.note.compareTo(b.note),
              cellWidget: (params) {
                final grp = params.data;
                return Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    grp.note.isNotEmpty ? grp.note : '—',
                    style: TextStyle(color: colors.textMuted, fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              },
            ),
            DaviColumn<DeviceGroupModel>(
              id: 'deviceCount',
              name: 'Số lượng máy',
              width: 130,
              sortable: true,
              dataComparator: (va, vb, a, b) =>
                  a.deviceCount.compareTo(b.deviceCount),
              cellWidget: (params) {
                final grp = params.data;
                return Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    onTap: () =>
                        GroupDevicesDialog.show(context, grp, _loadGroups),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: grp.deviceCount > 0
                            ? colors.primary.withValues(alpha: 0.12)
                            : colors.surfaceDark,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: grp.deviceCount > 0
                              ? colors.primary.withValues(alpha: 0.3)
                              : colors.border,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.devices_rounded,
                            size: 14,
                            color: grp.deviceCount > 0
                                ? colors.primary
                                : colors.textMuted,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '${grp.deviceCount} máy',
                            style: AppDesignTokens.mono(
                              grp.deviceCount > 0
                                  ? colors.primary
                                  : colors.textMuted,
                              size: 12,
                              weight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            DaviColumn<DeviceGroupModel>(
              id: 'actions',
              name: 'Thao tác',
              width: 200,
              sortable: false,
              cellWidget: (params) {
                final grp = params.data;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.visibility_outlined,
                        size: 18,
                        color: colors.primary,
                      ),
                      tooltip: 'Xem danh sách thiết bị',
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: const EdgeInsets.all(6),
                      visualDensity: VisualDensity.compact,
                      onPressed: () =>
                          GroupDevicesDialog.show(context, grp, _loadGroups),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.group_add_outlined,
                        size: 18,
                        color: AppColors.success,
                      ),
                      tooltip: 'Thêm thiết bị vào nhóm',
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: const EdgeInsets.all(6),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => AddDevicesToGroupDialog.show(
                        context,
                        grp,
                        _loadGroups,
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.edit_outlined,
                        size: 18,
                        color: colors.warning,
                      ),
                      tooltip: 'Đổi tên nhóm',
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: const EdgeInsets.all(6),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _openEditDialog(grp),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.delete_outline_rounded,
                        size: 18,
                        color: colors.danger,
                      ),
                      tooltip: 'Xóa nhóm',
                      constraints:
                          const BoxConstraints(minWidth: 32, minHeight: 32),
                      padding: const EdgeInsets.all(6),
                      visualDensity: VisualDensity.compact,
                      onPressed: () => _confirmDeleteGroup(grp),
                    ),
                  ],
                );
              },
            ),
          ],
        );

        return AppTable(
          child: Davi<DeviceGroupModel>(
            model,
            columnWidthBehavior: ColumnWidthBehavior.scrollable,
            onRowTap: (grp) =>
                GroupDevicesDialog.show(context, grp, _loadGroups),
          ),
        );
      },
    );
  }
  }

class _IconAction extends StatelessWidget {
  final IconData icon;
  final Color tint;
  final String tooltip;
  final VoidCallback onPressed;

  const _IconAction({
    required this.icon,
    required this.tint,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return SizedBox(
      width: 40,
      height: 40,
      child: IconButton(
        icon: Icon(icon, size: 18, color: tint),
        tooltip: tooltip,
        style: IconButton.styleFrom(
          padding: EdgeInsets.zero,
          side: BorderSide(color: colors.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
          ),
        ),
        onPressed: onPressed,
      ),
    );
  }

}
