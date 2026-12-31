import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_theme.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../data/models/org_rbac_models.dart';
import '../../data/repositories/user_repository.dart';

class PositionsTab extends StatefulWidget {
  final UserRepository? repository;

  const PositionsTab({super.key, this.repository});

  @override
  State<PositionsTab> createState() => _PositionsTabState();
}

class _PositionsTabState extends State<PositionsTab> {
  List<PositionModel> _positions = const [];
  bool _loading = true;
  String? _error;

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
      final list = await _repo.getPositions();
      if (!mounted) return;
      setState(() {
        _positions = list;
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

  Future<void> _openEditor([PositionModel? existing]) async {
    final colors = AppColors.of(context);
    final authState = context.read<AuthBloc>().state;
    final caller = authState is AuthAuthenticated ? authState.userInfo : null;
    final callerCanManageAdmin =
        caller?.hasPermission(AppPermissions.usersManageAdmin) ?? false;
    final isLockedSuperRole = existing?.code == 'SUPER_ADMIN';
    final isPrivilegedRole = existing != null && existing.level <= 10;
    if (isPrivilegedRole && !callerCanManageAdmin) {
      AppToast.warning(
        context,
        title: 'Không đủ quyền',
        description:
            'Chỉ Quản trị viên cấp cao (Super Admin) mới có quyền chỉnh sửa vai trò cấp quản trị.',
      );
      return;
    }

    final codeCtrl = TextEditingController(text: existing?.code ?? '');
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final descCtrl = TextEditingController(text: existing?.description ?? '');
    final levelCtrl = TextEditingController(text: '${existing?.level ?? 50}');
    var scope = existing?.defaultVisibilityScope ?? 'same_department';
    if (scope == 'department_subtree') scope = 'department_tree';
    final selectedPerms = Set<String>.from(
      (existing?.permissions ?? const [])
          .map(AppPermissions.normalize),
    );
    const superCorePerms = <String>{
      AppPermissions.usersManage,
      AppPermissions.usersManageAdmin,
      AppPermissions.departmentsManage,
      AppPermissions.positionsManage,
      AppPermissions.auditView,
      AppPermissions.devicesVipManage,
      AppPermissions.devicesVipOverride,
    };
    var saving = false;
    String? err;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final scopeItems = PositionModel.visibilityScopeLabels.entries
              .map((e) => AppDropdownItem<String>(value: e.key, label: e.value))
              .toList();

          Widget permSection(String title, Map<String, String> labels) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final entry in labels.entries)
                      FilterChip(
                        label: Text(entry.value,
                            style: const TextStyle(fontSize: 12)),
                        selected: selectedPerms.contains(entry.key),
                        onSelected: (isLockedSuperRole &&
                                    superCorePerms.contains(entry.key)) ||
                                !(caller?.hasPermission(entry.key) ?? false)
                            ? null
                            : (checked) {
                                setState(() {
                                  if (checked) {
                                    selectedPerms.add(entry.key);
                                  } else {
                                    selectedPerms.remove(entry.key);
                                  }
                                });
                              },
                      ),
                  ],
                ),
              ],
            );
          }

          return AlertDialog(
            backgroundColor: colors.surface,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text(
              existing == null ? 'Thêm chức vụ RBAC' : 'Sửa chức vụ RBAC',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 17,
                fontWeight: FontWeight.bold,
              ),
            ),
            content: SizedBox(
              width: 620,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: codeCtrl,
                            enabled: !(existing?.isSystem ?? false),
                            style: TextStyle(color: colors.textPrimary),
                            decoration: const InputDecoration(
                              labelText: 'Mã chức vụ *',
                              hintText: 'VD: TRUONG_KHOA',
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextField(
                            controller: levelCtrl,
                            enabled: !isLockedSuperRole,
                            keyboardType: TextInputType.number,
                            style: TextStyle(color: colors.textPrimary),
                            decoration: const InputDecoration(
                              labelText: 'Cấp bậc (số nhỏ = cao)',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: nameCtrl,
                      style: TextStyle(color: colors.textPrimary),
                      decoration: const InputDecoration(
                        labelText: 'Tên chức vụ *',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      style: TextStyle(color: colors.textPrimary),
                      decoration: const InputDecoration(
                        labelText: 'Mô tả',
                      ),
                    ),
                    const SizedBox(height: 12),
                    AppDropdown<AppDropdownItem<String>>(
                      labelText: 'Phạm vi hiển thị danh bạ mặc định',
                      items: scopeItems,
                      initialItem: scopeItems.firstWhere(
                        (i) => i.value == scope,
                        orElse: () => scopeItems.first,
                      ),
                      onChanged: (v) {
                        if (v != null) setState(() => scope = v.value);
                      },
                    ),
                    const SizedBox(height: 16),
                    permSection(
                      '1. Quản trị & Tổ chức',
                      PositionModel.adminPermissionLabels,
                    ),
                    const SizedBox(height: 14),
                    permSection(
                      '2. Danh bạ & Giao tiếp',
                      PositionModel.chatPermissionLabels,
                    ),
                    const SizedBox(height: 14),
                    permSection(
                      '3. Remote & Máy trạm',
                      PositionModel.remotePermissionLabels,
                    ),
                    const SizedBox(height: 14),
                    permSection(
                      '4. Vận hành CNTT',
                      PositionModel.itOpsPermissionLabels,
                    ),
                    if (err != null) ...[
                      const SizedBox(height: 10),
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
                              err = 'Mã chức vụ và tên không được để trống.');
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
                            'description': descCtrl.text.trim(),
                            'level': int.tryParse(levelCtrl.text.trim()) ?? 50,
                            'permissions': selectedPerms.toList(),
                            'default_visibility_scope': scope,
                            'default_visible_department_ids':
                                existing?.defaultVisibleDepartmentIds ??
                                    const <String>[],
                          };
                          if (existing == null) {
                            await _repo.createPosition(payload);
                          } else {
                            await _repo.updatePosition(existing.id, payload);
                          }
                          if (!ctx.mounted) return;
                          Navigator.of(ctx).pop();
                          if (!mounted) return;
                          AppToast.success(
                            context,
                            title: 'Thành công',
                            description: existing == null
                                ? 'Đã tạo chức vụ $name'
                                : 'Đã cập nhật chức vụ $name',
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

  Future<void> _confirmDelete(PositionModel pos) async {
    if (pos.isSystem) return;
    final colors = AppColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        title: Text(
          'Xóa chức vụ "${pos.name}"?',
          style: TextStyle(color: colors.textPrimary, fontSize: 16),
        ),
        content: Text(
          'Chỉ xóa được chức vụ tùy chỉnh chưa gán cho nhân viên nào.',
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
      await _repo.deletePosition(pos.id);
      if (!mounted) return;
      AppToast.success(
        context,
        title: 'Đã xóa',
        description: 'Đã xóa chức vụ ${pos.name}',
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              'Tổng cộng ${_positions.length} chức vụ (áp dụng chung cho Message & Remote)',
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
            const Spacer(),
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
              icon: const Icon(Icons.add_moderator_rounded, size: 16),
              label: const Text('Thêm chức vụ'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.separated(
            itemCount: _positions.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, idx) {
              final p = _positions[idx];
              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius:
                      BorderRadius.circular(AppDesignTokens.radiusCard),
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.badge_rounded,
                            size: 18, color: colors.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                p.name,
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 14,
                                ),
                              ),
                              Text(
                                p.code,
                                style: TextStyle(
                                  color: colors.textMuted,
                                  fontSize: 12,
                                ),
                              ),
                              if (p.isSystem)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color:
                                        colors.warning.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    'Hệ thống',
                                    style: TextStyle(
                                      color: colors.warning,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: colors.surfaceDark,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  p.visibilityLabel,
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: 11,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '${p.userCount} người',
                          style: TextStyle(
                              color: colors.textSecondary, fontSize: 12),
                        ),
                        const SizedBox(width: 8),
                        IconButton(
                          tooltip: 'Chỉnh sửa',
                          onPressed: () => _openEditor(p),
                          icon: Icon(Icons.edit_outlined,
                              size: 18, color: colors.primary),
                        ),
                        if (!p.isSystem)
                          IconButton(
                            tooltip: 'Xóa',
                            onPressed: () => _confirmDelete(p),
                            icon: const Icon(Icons.delete_outline_rounded,
                                size: 18, color: AppColors.danger),
                          ),
                      ],
                    ),
                    if (p.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        p.description,
                        style: TextStyle(
                            color: colors.textSecondary, fontSize: 12),
                      ),
                    ],
                    if (p.permissions.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final perm in p.permissions)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: colors.primary.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                PositionModel.permissionLabel(perm),
                                style: TextStyle(
                                  color: colors.primary,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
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
