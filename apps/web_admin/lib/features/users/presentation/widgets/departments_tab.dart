import 'package:material_ui/material_ui.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../data/models/org_rbac_models.dart';
import '../../data/repositories/user_repository.dart';

class _DeptNode {
  final DepartmentModel dept;
  final int depth;

  const _DeptNode(this.dept, this.depth);
}

List<_DeptNode> _buildDepartmentTree(List<DepartmentModel> items) {
  final ids = items.map((d) => d.id).toSet();
  final byParent = <String?, List<DepartmentModel>>{};
  for (final d in items) {
    final parent =
        d.parentId != null && ids.contains(d.parentId) ? d.parentId : null;
    byParent.putIfAbsent(parent, () => []).add(d);
  }
  for (final list in byParent.values) {
    list.sort((a, b) {
      final order = a.sortOrder.compareTo(b.sortOrder);
      return order != 0 ? order : a.name.compareTo(b.name);
    });
  }
  final out = <_DeptNode>[];
  final visited = <String>{};
  void visit(String? parentId, int depth) {
    final children = byParent[parentId];
    if (children == null) return;
    for (final c in children) {
      if (!visited.add(c.id)) continue;
      out.add(_DeptNode(c, depth));
      visit(c.id, depth + 1);
    }
  }

  visit(null, 0);
  return out;
}

class DepartmentsTab extends StatefulWidget {
  final UserRepository? repository;

  const DepartmentsTab({super.key, this.repository});

  @override
  State<DepartmentsTab> createState() => _DepartmentsTabState();
}

class _DepartmentsTabState extends State<DepartmentsTab> {
  List<DepartmentModel> _departments = const [];
  bool _loading = true;
  String? _error;
  String _unitFilter = '';

  UserRepository get _repo => widget.repository ?? getIt<UserRepository>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await _repo.getDepartments();
      if (!mounted) return;
      setState(() {
        _departments = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceAll('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _openEditor([DepartmentModel? existing]) async {
    final colors = AppColors.of(context);
    final codeCtrl = TextEditingController(text: existing?.code ?? '');
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final orderCtrl =
        TextEditingController(text: '${existing?.sortOrder ?? 0}');
    var unitType = existing?.unitType ?? 'khoa';
    var parentId = existing?.parentId ?? '';
    var autoCreateRoom = true;
    var saving = false;
    String? err;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final parentOptions = [
            const AppDropdownItem<String>(value: '', label: 'Không (cấp gốc)'),
            ..._departments
                .where((d) => d.id != existing?.id)
                .map((d) => AppDropdownItem<String>(
                      value: d.id,
                      label: '${d.name} (${d.code})',
                    )),
          ];
          final selectedParent = parentOptions.firstWhere(
            (i) => i.value == parentId,
            orElse: () => parentOptions.first,
          );
          final unitItems = DepartmentModel.unitTypeLabels.entries
              .map((e) => AppDropdownItem<String>(value: e.key, label: e.value))
              .toList();

          return AlertDialog(
            backgroundColor: colors.surface,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text(
              existing == null ? 'Thêm Khoa / Phòng' : 'Chỉnh sửa Khoa / Phòng',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: SizedBox(
              width: 480,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: codeCtrl,
                            style: TextStyle(color: colors.textPrimary),
                            decoration: const InputDecoration(
                              labelText: 'Mã đơn vị *',
                              hintText: 'VD: ICU, CNTT',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: AppDropdown<AppDropdownItem<String>>(
                            labelText: 'Loại đơn vị',
                            items: unitItems,
                            initialItem: unitItems.firstWhere(
                              (i) => i.value == unitType,
                              orElse: () => unitItems.first,
                            ),
                            onChanged: (v) {
                              if (v != null) {
                                setState(() => unitType = v.value);
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameCtrl,
                      style: TextStyle(color: colors.textPrimary),
                      decoration: const InputDecoration(
                        labelText: 'Tên Khoa / Phòng / Trung tâm *',
                      ),
                    ),
                    const SizedBox(height: 12),
                    AppDropdown<AppDropdownItem<String>>.search(
                      labelText: 'Đơn vị cấp trên',
                      items: parentOptions,
                      initialItem: selectedParent,
                      onChanged: (v) => setState(() => parentId = v?.value ?? ''),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: TextField(
                            controller: descCtrl,
                            style: TextStyle(color: colors.textPrimary),
                            decoration: const InputDecoration(
                              labelText: 'Mô tả',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: orderCtrl,
                            keyboardType: TextInputType.number,
                            style: TextStyle(color: colors.textPrimary),
                            decoration: const InputDecoration(
                              labelText: 'Thứ tự',
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (existing == null) ...[
                      const SizedBox(height: 8),
                      CheckboxListTile(
                        value: autoCreateRoom,
                        onChanged: (v) =>
                            setState(() => autoCreateRoom = v ?? true),
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          'Tự động tạo phòng chat nội bộ cho đơn vị',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                    if (err != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        err!,
                        style: const TextStyle(
                            color: AppColors.danger, fontSize: 12),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: [
              OutlinedButton(
                onPressed: saving ? null : () => Navigator.of(ctx).pop(),
                child: const Text('Hủy'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.primary,
                  foregroundColor: colors.primaryButtonText,
                ),
                onPressed: saving
                    ? null
                    : () async {
                        final code = codeCtrl.text.trim().toUpperCase();
                        final name = nameCtrl.text.trim();
                        if (code.isEmpty || name.isEmpty) {
                          setState(() =>
                              err = 'Mã đơn vị và tên không được để trống.');
                          return;
                        }
                        setState(() {
                          saving = true;
                          err = null;
                        });
                        try {
                          final payload = <String, dynamic>{
                            'code': code,
                            'name': name,
                            'unit_type': unitType,
                            'parent_id': parentId.isEmpty ? null : parentId,
                            'description': descCtrl.text.trim(),
                            'sort_order':
                                int.tryParse(orderCtrl.text.trim()) ?? 0,
                            'is_active': true,
                            if (existing == null)
                              'auto_create_room': autoCreateRoom,
                          };
                          if (existing == null) {
                            await _repo.createDepartment(payload);
                          } else {
                            await _repo.updateDepartment(existing.id, payload);
                          }
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop();
                          if (!mounted) return;
                          AppToast.success(
                            context,
                            title: 'Thành công',
                            description: existing == null
                                ? 'Đã tạo đơn vị $name'
                                : 'Đã cập nhật đơn vị $name',
                          );
                          await _load();
                        } catch (e) {
                          if (ctx.mounted) {
                            setState(() {
                              saving = false;
                              err = e.toString().replaceAll('Exception: ', '');
                            });
                          }
                        }
                      },
                child: Text(saving ? 'Đang lưu...' : 'Lưu'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _confirmDelete(DepartmentModel dept) async {
    final colors = AppColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        title: Text(
          'Xóa đơn vị "${dept.name}"?',
          style: TextStyle(color: colors.textPrimary, fontSize: 16),
        ),
        content: Text(
          'Chỉ xóa được đơn vị chưa có nhân viên và chưa có đơn vị con.',
          style: TextStyle(color: colors.textSecondary, fontSize: 13),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _repo.deleteDepartment(dept.id);
      if (!mounted) return;
      AppToast.success(
        context,
        title: 'Đã xóa',
        description: 'Đã xóa đơn vị ${dept.name}',
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      AppToast.error(
        context,
        title: 'Không thể xóa',
        description: e.toString().replaceAll('Exception: ', ''),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: colors.primary));
    }
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded,
                color: AppColors.danger, size: 40),
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: colors.textSecondary)),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _load, child: const Text('Thử lại')),
          ],
        ),
      );
    }

    final nodes = _buildDepartmentTree(_departments)
        .where((n) => _unitFilter.isEmpty || n.dept.unitType == _unitFilter)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ChoiceChip(
              label: Text('Tất cả (${_departments.length})'),
              selected: _unitFilter.isEmpty,
              onSelected: (_) => setState(() => _unitFilter = ''),
            ),
            for (final entry in DepartmentModel.unitTypeLabels.entries)
              ChoiceChip(
                label: Text(entry.value),
                selected: _unitFilter == entry.key,
                onSelected: (_) => setState(() => _unitFilter = entry.key),
              ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: 'Tải lại',
              onPressed: _load,
              icon: Icon(Icons.refresh_rounded, color: colors.textSecondary),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: colors.primary,
                foregroundColor: colors.primaryButtonText,
              ),
              onPressed: () => _openEditor(),
              icon: const Icon(Icons.add_business_rounded, size: 16),
              label: const Text('Thêm đơn vị'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: nodes.isEmpty
              ? Center(
                  child: Text(
                    'Chưa có đơn vị phù hợp.',
                    style: TextStyle(color: colors.textSecondary),
                  ),
                )
              : ListView.separated(
                  itemCount: nodes.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, idx) {
                    final node = nodes[idx];
                    final d = node.dept;
                    return Container(
                      margin: EdgeInsets.only(left: (node.depth * 24).toDouble()),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius:
                            BorderRadius.circular(AppDesignTokens.radiusCard),
                        border: Border.all(color: colors.border),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            node.depth == 0
                                ? Icons.apartment_rounded
                                : Icons.subdirectory_arrow_right_rounded,
                            size: 18,
                            color: colors.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Wrap(
                                  spacing: 8,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      d.name,
                                      style: TextStyle(
                                        color: colors.textPrimary,
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                      ),
                                    ),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: colors.primary
                                            .withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        d.unitTypeLabel,
                                        style: TextStyle(
                                          color: colors.primary,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      d.code,
                                      style: TextStyle(
                                        color: colors.textMuted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                                if (d.description.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    d.description,
                                    style: TextStyle(
                                      color: colors.textSecondary,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: colors.surfaceDark,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '${d.staffCount} nhân sự',
                              style: TextStyle(
                                color: colors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: 'Chỉnh sửa',
                            onPressed: () => _openEditor(d),
                            icon: Icon(Icons.edit_outlined,
                                size: 18, color: colors.primary),
                          ),
                          IconButton(
                            tooltip: 'Xóa',
                            onPressed: () => _confirmDelete(d),
                            icon: const Icon(Icons.delete_outline_rounded,
                                size: 18, color: AppColors.danger),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
