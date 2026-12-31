import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../device_groups/data/repositories/device_group_repository.dart';
import '../../data/models/org_rbac_models.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/user_repository.dart';
import 'user_action_dialogs.dart';

/// Unified 4-section user provisioning & editing dialog (100% Role-Based / Position RBAC).
class UserFormDialog extends StatefulWidget {
  final UserModel? user;
  final VoidCallback onSuccess;
  final DeviceGroupRepository? deviceGroupRepository;
  final UserRepository? userRepository;

  const UserFormDialog({
    super.key,
    this.user,
    required this.onSuccess,
    this.deviceGroupRepository,
    this.userRepository,
  });

  @override
  State<UserFormDialog> createState() => _UserFormDialogState();
}

class _UserFormDialogState extends State<UserFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _usernameController;
  late TextEditingController _nameController;
  late TextEditingController _titleController;
  late TextEditingController _emailController;
  late TextEditingController _passwordController;
  late TextEditingController _noteController;
  late TextEditingController _storageQuotaMbController;
  late TextEditingController _tfaConfirmCodeController;

  String _selectedDepartmentId = '';
  String _selectedPositionId = '';
  String _visibilityOverride = '';
  bool _useActivationCode = false;
  bool _isLoadingRefs = false;

  List<DepartmentModel> _departments = const [];
  List<PositionModel> _positions = const [];

  bool _itDutyEligible = false;
  int _status = 1;
  String _loginVerify = 'access_token';
  bool _isLoading = false;

  // 2FA TOTP state
  String? _tfaUrl;
  String? _tfaSecret;
  bool _isLoadingTotp = false;
  String? _totpError;
  bool _isReconfiguringTfa = false;

  UserRepository? get _userRepo =>
      widget.userRepository ??
      (getIt.isRegistered<UserRepository>() ? getIt<UserRepository>() : null);

  bool get _callerCanManageAdmin {
    final authState = context.read<AuthBloc>().state;
    return authState is AuthAuthenticated &&
        authState.userInfo.hasPermission(AppPermissions.usersManageAdmin);
  }

  List<PositionModel> get _assignablePositions {
    if (_callerCanManageAdmin) return _positions;
    return _positions.where((p) {
      final isPrivileged = p.code == 'SUPER_ADMIN' ||
          p.level <= 10 ||
          p.permissions.contains(AppPermissions.usersManageAdmin) ||
          p.permissions.contains(AppPermissions.devicesVipManage) ||
          p.permissions.contains(AppPermissions.devicesVipOverride);
      return !isPrivileged || p.id == _selectedPositionId;
    }).toList();
  }

  PositionModel? get _selectedPosition {
    if (_selectedPositionId.isEmpty) return null;
    for (final p in _positions) {
      if (p.id == _selectedPositionId) return p;
    }
    return null;
  }

  bool get _requiresMandatory2fa {
    final pos = _selectedPosition;
    if (pos == null) return false;
    return pos.code == 'SUPER_ADMIN' ||
        pos.code == 'ADMIN_IT' ||
        pos.level <= 10 ||
        pos.permissions.contains(AppPermissions.usersManageAdmin) ||
        pos.permissions.contains(AppPermissions.devicesVipManage);
  }

  @override
  void initState() {
    super.initState();
    final u = widget.user;
    _usernameController = TextEditingController(text: u?.username ?? '');
    _nameController = TextEditingController(text: u?.name ?? '');
    _titleController = TextEditingController(text: u?.title ?? '');
    _emailController = TextEditingController(text: u?.email ?? '');
    _selectedDepartmentId = u?.departmentId ?? '';
    _selectedPositionId = u?.positionId ?? '';
    final rawVis = u?.visibilityScopeOverride ?? '';
    _visibilityOverride =
        rawVis == 'department_subtree' ? 'department_tree' : rawVis;
    _passwordController = TextEditingController();
    _noteController = TextEditingController(text: u?.note ?? '');
    final quotaMb =
        u == null ? 100 : (u.storageQuotaBytes / (1024 * 1024)).round();
    _storageQuotaMbController = TextEditingController(text: '$quotaMb');
    _tfaConfirmCodeController = TextEditingController();
    _itDutyEligible = u?.itDutyEligible ?? false;
    _status = u?.status ?? 1;
    _loginVerify = u?.loginVerify ?? 'access_token';

    if (_loginVerify == 'tfa_check' && (u == null || !u.isTfaEnabled)) {
      _fetchTotpSecret();
    }
    _loadReferenceData();
  }

  Future<void> _loadReferenceData() async {
    final userRepo = _userRepo;
    if (userRepo == null) return;
    setState(() => _isLoadingRefs = true);
    try {
      final results = await Future.wait([
        userRepo.getDepartments().catchError((_) => <DepartmentModel>[]),
        userRepo.getPositions().catchError((_) => <PositionModel>[]),
      ]);
      if (!mounted) return;
      final depts = results[0] as List<DepartmentModel>;
      final positions = results[1] as List<PositionModel>;
      setState(() {
        _departments = depts;
        _positions = positions;
        if (_selectedDepartmentId.isEmpty && widget.user != null) {
          final targetName = widget.user!.department.trim().toLowerCase();
          final matched = depts
              .where((d) => d.name.trim().toLowerCase() == targetName)
              .firstOrNull;
          if (matched != null) _selectedDepartmentId = matched.id;
        }
        if (_selectedDepartmentId.isEmpty && depts.isNotEmpty) {
          _selectedDepartmentId = depts.first.id;
        }
        if (_selectedPositionId.isEmpty && positions.isNotEmpty) {
          final staff = positions
              .where((p) => p.code == 'STAFF')
              .firstOrNull;
          _selectedPositionId = (staff ?? positions.last).id;
        }
        if (_requiresMandatory2fa) {
          _loginVerify = 'tfa_check';
        }
        _isLoadingRefs = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoadingRefs = false);
    }
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _nameController.dispose();
    _titleController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    _noteController.dispose();
    _storageQuotaMbController.dispose();
    _tfaConfirmCodeController.dispose();
    super.dispose();
  }

  Future<void> _fetchTotpSecret() async {
    final username = _usernameController.text.trim();
    if (username.isEmpty) {
      setState(() {
        _totpError = 'Vui lòng nhập tên đăng nhập trước để tạo mã QR 2FA.';
      });
      return;
    }

    setState(() {
      _isLoadingTotp = true;
      _totpError = null;
    });

    try {
      final repo = _userRepo ?? getIt<UserRepository>();
      final res = await repo.generateTotp(username);
      if (mounted) {
        setState(() {
          _tfaUrl = res['url']?.toString();
          _tfaSecret = res['key']?.toString();
          _isLoadingTotp = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _totpError = e.toString().replaceAll('Exception: ', '');
          _isLoadingTotp = false;
        });
      }
    }
  }

  void _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedPositionId.isEmpty) {
      AppToast.error(
        context,
        title: 'Thiếu vai trò RBAC',
        description: 'Vui lòng chọn một vai trò hệ thống cho tài khoản.',
      );
      return;
    }
    if (_selectedDepartmentId.isEmpty) {
      AppToast.error(
        context,
        title: 'Thiếu đơn vị',
        description: 'Vui lòng chọn Khoa / Phòng / Đơn vị.',
      );
      return;
    }

    setState(() => _isLoading = true);
    try {
      final repo = _userRepo ?? getIt<UserRepository>();
      final quotaMb = int.tryParse(_storageQuotaMbController.text.trim()) ?? 100;
      if (quotaMb < 0 || quotaMb > 102400) {
        throw Exception('Hạn mức lưu trữ phải nằm trong khoảng 0 - 102400 MB.');
      }

      final Map<String, dynamic> body = {
        'username': _usernameController.text.trim(),
        'name': _nameController.text.trim().isNotEmpty
            ? _nameController.text.trim()
            : _usernameController.text.trim(),
        'title': _titleController.text.trim(),
        'email': _emailController.text.trim(),
        'department_id': _selectedDepartmentId,
        'position_id': _selectedPositionId,
        'note': _noteController.text.trim(),
        'storage_quota_bytes': quotaMb * 1024 * 1024,
        'it_duty_eligible': _itDutyEligible,
        'status': _status,
        'login_verify': _requiresMandatory2fa ? 'tfa_check' : _loginVerify,
      };
      if (_visibilityOverride.isNotEmpty) {
        body['visibility_scope_override'] = _visibilityOverride;
      } else if (widget.user != null) {
        body['clear_visibility_override'] = true;
      }

      if (!_useActivationCode && _passwordController.text.isNotEmpty) {
        body['password'] = _passwordController.text;
      }

      // Attach 2FA binding only when a secret has been generated and confirmed.
      if (body['login_verify'] == 'tfa_check') {
        final hasExistingTfa = widget.user != null && widget.user!.isTfaEnabled;
        final isNewOrReconfig = !hasExistingTfa || _isReconfiguringTfa;
        final confirmCode = _tfaConfirmCodeController.text.trim();
        if (isNewOrReconfig && _tfaSecret != null && _tfaSecret!.isNotEmpty) {
          if (confirmCode.length == 6) {
            body['tfa_secret'] = _tfaSecret;
            body['tfa_code'] = confirmCode;
          } else if (!_requiresMandatory2fa) {
            throw Exception(
              'Vui lòng nhập đủ 6 chữ số OTP từ ứng dụng Authenticator để xác nhận liên kết 2FA.',
            );
          }
          // For mandatory privileged roles without inline OTP, server enforces self-enrollment on next login.
        }
      }

      String? activationCode;
      String? activationExpiresAt;
      final empCode = _usernameController.text.trim().toUpperCase();
      if (widget.user != null) {
        body['id'] = widget.user!.id;
        await repo.editUser(body);
      } else {
        if (_useActivationCode) {
          body['use_activation_code'] = true;
          final created = await repo.addUserWithResult(body);
          activationCode = created['activation_code']?.toString();
          activationExpiresAt = created['expires_at']?.toString();
        } else {
          if (_passwordController.text.isEmpty) {
            throw Exception(
              'Mật khẩu không được để trống khi tạo mới (hoặc chọn cấp mã kích hoạt 24h)',
            );
          }
          await repo.addUser(body);
        }
      }

      if (mounted) {
        final navState = Navigator.of(context);
        final hostContext = navState.context;
        navState.pop();
        widget.onSuccess();
        if (!hostContext.mounted) return;
        if (activationCode != null && activationCode.isNotEmpty) {
          await showActivationCodeResultDialog(
            hostContext,
            employeeCode: empCode,
            activationCode: activationCode,
            expiresAt: activationExpiresAt ?? '',
          );
        } else {
          AppToast.success(
            hostContext,
            title: 'Thành công',
            description: widget.user != null
                ? 'Đã cập nhật thông tin tài khoản'
                : 'Đã tạo tài khoản mới',
          );
        }
      }
    } catch (e) {
      if (mounted) {
        final errText = e.toString().replaceAll('Exception: ', '');
        final displayErr = errText.contains('TFA_Validate_Err')
            ? 'Mã OTP xác nhận 2FA không chính xác hoặc đã hết hạn. Vui lòng kiểm tra lại giờ hệ thống và mã 6 số trên điện thoại.'
            : errText;
        AppToast.error(
          context,
          title: 'Lỗi',
          description: displayErr,
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Widget _sectionHeader(AppColorPalette colors, IconData icon, String title) {
    return Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 10),
      child: Row(
        children: [
          Icon(icon, size: 16, color: colors.primary),
          const SizedBox(width: 8),
          Text(
            title,
            style: TextStyle(
              color: colors.primary,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isEdit = widget.user != null;
    final selectedPos = _selectedPosition;

    return Dialog(
      backgroundColor: colors.surface,
      insetPadding:
          context.isCompact ? const EdgeInsets.all(8) : const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: context.isCompact ? double.infinity : 600,
        constraints: BoxConstraints(
          maxHeight: context.isCompact
              ? MediaQuery.sizeOf(context).height * 0.94
              : 780,
        ),
        padding:
            context.isCompact ? const EdgeInsets.all(16) : const EdgeInsets.all(24),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: colors.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            isEdit
                                ? Icons.manage_accounts_rounded
                                : Icons.person_add_rounded,
                            color: colors.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Flexible(
                          child: Text(
                            isEdit
                                ? 'Chỉnh sửa Tài khoản'
                                : 'Thêm Tài khoản mới',
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded,
                        color: colors.textSecondary, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              Divider(color: colors.border, height: 20),

              // 4-Section Scrollable Body
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Section 1: Thông tin nhân sự & Tổ chức
                      _sectionHeader(
                        colors,
                        Icons.badge_outlined,
                        '1. Thông tin nhân sự & Tổ chức',
                      ),
                      TextFormField(
                        controller: _usernameController,
                        enabled: !isEdit,
                        style: TextStyle(color: colors.textPrimary),
                        decoration: InputDecoration(
                          labelText: 'Mã nhân viên / Tên đăng nhập *',
                          hintText: 'ví dụ: BS001, KTV_CNTT',
                          prefixIcon: const Icon(Icons.account_circle_outlined,
                              size: 18),
                          filled: true,
                          fillColor:
                              isEdit ? colors.surfaceDark : Colors.transparent,
                        ),
                        validator: (val) => val == null || val.trim().isEmpty
                            ? 'Vui lòng nhập mã nhân viên'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _nameController,
                              style: TextStyle(color: colors.textPrimary),
                              decoration: const InputDecoration(
                                labelText: 'Họ và tên',
                                hintText: 'ví dụ: Nguyễn Văn A',
                                prefixIcon:
                                    Icon(Icons.person_outline_rounded, size: 18),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: _emailController,
                              style: TextStyle(color: colors.textPrimary),
                              decoration: const InputDecoration(
                                labelText: 'Email',
                                hintText: 'email@benhvien.vn',
                                prefixIcon:
                                    Icon(Icons.email_outlined, size: 18),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Builder(builder: (context) {
                        final sortedDepts = [..._departments]..sort((a, b) =>
                            a.name.toLowerCase().compareTo(b.name.toLowerCase()));
                        final deptItems = <AppDropdownItem<String>>[
                          if (sortedDepts.isEmpty)
                            const AppDropdownItem<String>(
                              value: '',
                              label: 'Đang tải danh sách đơn vị...',
                            ),
                          ...sortedDepts.map(
                            (d) => AppDropdownItem<String>(
                              value: d.id,
                              label: d.name,
                              subtitle: d.code,
                              icon: Icons.apartment_outlined,
                            ),
                          ),
                        ];
                        final selectedDept = deptItems.firstWhere(
                          (item) => item.value == _selectedDepartmentId,
                          orElse: () => deptItems.first,
                        );
                        return AppDropdown<AppDropdownItem<String>>.search(
                          key: ValueKey(
                            'dept_${_selectedDepartmentId}_${_departments.length}_$_isLoadingRefs',
                          ),
                          labelText: 'Khoa / Phòng / Đơn vị *',
                          hintText: _isLoadingRefs
                              ? 'Đang tải cơ cấu tổ chức...'
                              : 'Chọn khoa / phòng / trung tâm',
                          prefixIcon: Icon(
                            Icons.apartment_outlined,
                            size: 18,
                            color: colors.primary,
                          ),
                          items: deptItems,
                          initialItem: selectedDept,
                          onChanged: (val) => setState(
                            () => _selectedDepartmentId = val?.value ?? '',
                          ),
                        );
                      }),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _titleController,
                        style: TextStyle(color: colors.textPrimary),
                        decoration: const InputDecoration(
                          labelText: 'Chức danh chuyên môn',
                          helperText:
                              'Chỉ dùng hiển thị trên hồ sơ & danh bạ (VD: BS CKII, KTV CNTT)',
                          prefixIcon:
                              Icon(Icons.work_outline_rounded, size: 18),
                        ),
                      ),

                      // Section 2: Vai trò & Phạm vi truy cập (RBAC)
                      _sectionHeader(
                        colors,
                        Icons.shield_outlined,
                        '2. Vai trò & Phạm vi truy cập (RBAC)',
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Builder(builder: (context) {
                              final assignable = _assignablePositions;
                              final posItems = <AppDropdownItem<String>>[
                                if (assignable.isEmpty)
                                  const AppDropdownItem<String>(
                                    value: '',
                                    label: 'Đang tải vai trò RBAC...',
                                  ),
                                ...assignable.map(
                                  (p) => AppDropdownItem<String>(
                                    value: p.id,
                                    label: p.name,
                                    subtitle: '${p.code} · cấp ${p.level}',
                                  ),
                                ),
                              ];
                              final selectedItem = posItems.firstWhere(
                                (i) => i.value == _selectedPositionId,
                                orElse: () => posItems.first,
                              );
                              return AppDropdown<AppDropdownItem<String>>(
                                key: ValueKey(
                                  'pos_${_selectedPositionId}_${assignable.length}',
                                ),
                                labelText: 'Vai trò hệ thống (RBAC) *',
                                items: posItems,
                                initialItem: selectedItem,
                                onChanged: (item) {
                                  if (item == null || item.value.isEmpty) return;
                                  setState(() {
                                    _selectedPositionId = item.value;
                                    if (_requiresMandatory2fa) {
                                      _loginVerify = 'tfa_check';
                                    }
                                  });
                                },
                              );
                            }),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Builder(builder: (context) {
                              final visItems = <AppDropdownItem<String>>[
                                const AppDropdownItem<String>(
                                  value: '',
                                  label: 'Mặc định theo vai trò',
                                ),
                                ...PositionModel.visibilityScopeLabels.entries
                                    .where((e) => e.key != 'selected_departments')
                                    .map((e) => AppDropdownItem<String>(
                                          value: e.key,
                                          label: e.value,
                                        )),
                              ];
                              final selectedVis = visItems.firstWhere(
                                (i) => i.value == _visibilityOverride,
                                orElse: () => visItems.first,
                              );
                              return AppDropdown<AppDropdownItem<String>>(
                                key: ValueKey('vis_$_visibilityOverride'),
                                labelText: 'Phạm vi hiển thị danh bạ',
                                items: visItems,
                                initialItem: selectedVis,
                                onChanged: (item) => setState(
                                  () => _visibilityOverride = item?.value ?? '',
                                ),
                              );
                            }),
                          ),
                        ],
                      ),
                      if (selectedPos != null) ...[
                        const SizedBox(height: 10),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: colors.surfaceDark,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: colors.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Quyền hiệu lực của "${selectedPos.name}" (${selectedPos.permissions.length} quyền — chỉ đọc)',
                                style: TextStyle(
                                  color: colors.textPrimary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 6),
                              if (selectedPos.permissions.isEmpty)
                                Text(
                                  'Không có quyền đặc biệt.',
                                  style: TextStyle(
                                    color: colors.textMuted,
                                    fontSize: 11,
                                  ),
                                )
                              else
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 4,
                                  children: [
                                    for (final perm
                                        in selectedPos.permissions.take(12))
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: colors.primary
                                              .withValues(alpha: 0.1),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          PositionModel.permissionLabel(perm),
                                          style: TextStyle(
                                            color: colors.primary,
                                            fontSize: 10,
                                          ),
                                        ),
                                      ),
                                    if (selectedPos.permissions.length > 12)
                                      Text(
                                        '+${selectedPos.permissions.length - 12} quyền khác',
                                        style: TextStyle(
                                          color: colors.textMuted,
                                          fontSize: 10,
                                        ),
                                      ),
                                  ],
                                ),
                              const SizedBox(height: 6),
                              Text(
                                'Để thay đổi bộ quyền chi tiết, vui lòng chỉnh sửa tại tab "Chức vụ RBAC".',
                                style: TextStyle(
                                  color: colors.textMuted,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Section 3: Bảo mật & Trạng thái
                      _sectionHeader(
                        colors,
                        Icons.lock_outline_rounded,
                        '3. Bảo mật & Trạng thái',
                      ),
                      if (!isEdit)
                        CheckboxListTile(
                          value: _useActivationCode,
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          onChanged: (v) =>
                              setState(() => _useActivationCode = v ?? false),
                          title: Text(
                            'Cấp mã kích hoạt lần đầu (hạn 24 giờ, dùng 1 lần)',
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      if (isEdit || !_useActivationCode) ...[
                        TextFormField(
                          controller: _passwordController,
                          obscureText: true,
                          style: TextStyle(color: colors.textPrimary),
                          decoration: InputDecoration(
                            labelText: isEdit
                                ? 'Mật khẩu mới (Để trống nếu giữ nguyên)'
                                : 'Mật khẩu khởi tạo *',
                            prefixIcon:
                                const Icon(Icons.lock_outline_rounded, size: 18),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: colors.surfaceDark,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: colors.border),
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: Column(
                            children: [
                              SwitchListTile(
                                title: Text(
                                  'Trạng thái hoạt động',
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                subtitle: Text(
                                  _status == 1
                                      ? 'Tài khoản đang hoạt động bình thường'
                                      : 'Tài khoản đã bị khóa / ngưng kích hoạt',
                                  style: TextStyle(
                                    color: _status == 1
                                        ? colors.success
                                        : colors.danger,
                                    fontSize: 11,
                                  ),
                                ),
                                value: _status == 1,
                                activeThumbColor: colors.success,
                                contentPadding: EdgeInsets.zero,
                                onChanged: (val) =>
                                    setState(() => _status = val ? 1 : 0),
                              ),
                              Divider(color: colors.border, height: 12),
                              SwitchListTile(
                                title: Text(
                                  'Xác thực 2 bước (2FA TOTP)',
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                subtitle: Text(
                                  _requiresMandatory2fa
                                      ? 'Bắt buộc bật 2FA đối với Quản trị viên (Admin / Super Admin). Có thể quét QR ngay hoặc người dùng sẽ bắt buộc thiết lập ở lần đăng nhập đầu tiên.'
                                      : (_loginVerify == 'tfa_check'
                                          ? 'Yêu cầu mã OTP 6 số khi đăng nhập'
                                          : 'Đăng nhập bằng mật khẩu thường'),
                                  style: TextStyle(
                                    color: _requiresMandatory2fa
                                        ? colors.warning
                                        : colors.textSecondary,
                                    fontSize: 11,
                                  ),
                                ),
                                value: _requiresMandatory2fa ||
                                    _loginVerify == 'tfa_check',
                                activeThumbColor: colors.primary,
                                contentPadding: EdgeInsets.zero,
                                onChanged: _requiresMandatory2fa
                                    ? null
                                    : (val) {
                                        setState(() {
                                          _loginVerify = val
                                              ? 'tfa_check'
                                              : 'access_token';
                                          if (val) {
                                            final hasExisting =
                                                widget.user?.isTfaEnabled ??
                                                    false;
                                            if (!hasExisting &&
                                                _tfaSecret == null) {
                                              _fetchTotpSecret();
                                            }
                                          }
                                        });
                                      },
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_requiresMandatory2fa || _loginVerify == 'tfa_check')
                        _buildTfaSection(colors),

                      // Section 4: Hạn mức & Vận hành
                      _sectionHeader(
                        colors,
                        Icons.tune_rounded,
                        '4. Hạn mức & Vận hành',
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _storageQuotaMbController,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              style: TextStyle(color: colors.textPrimary),
                              decoration: const InputDecoration(
                                labelText: 'My Document (MB)',
                                hintText: '100',
                                prefixIcon:
                                    Icon(Icons.cloud_outlined, size: 18),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Container(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              decoration: BoxDecoration(
                                color: colors.surfaceDark,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: colors.border),
                              ),
                              child: Material(
                                type: MaterialType.transparency,
                                child: SwitchListTile(
                                  key: const ValueKey('it-duty-eligible-switch'),
                                  title: Text(
                                    'Tham gia trực IT',
                                    style: TextStyle(
                                      color: colors.textPrimary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  value: _itDutyEligible,
                                  activeThumbColor: colors.primary,
                                  contentPadding: EdgeInsets.zero,
                                  onChanged: (val) =>
                                      setState(() => _itDutyEligible = val),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _noteController,
                        maxLines: 2,
                        style: TextStyle(color: colors.textPrimary),
                        decoration: const InputDecoration(
                          labelText: 'Ghi chú',
                          prefixIcon: Icon(Icons.notes_rounded, size: 18),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 20),

              // Footer Buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.textSecondary,
                      side: BorderSide(color: colors.border),
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Hủy'),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: colors.primary,
                      foregroundColor: colors.primaryButtonText,
                    ),
                    onPressed: _isLoading ? null : _submit,
                    child: _isLoading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : Text(isEdit ? 'Lưu thay đổi' : 'Tạo tài khoản'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTfaSection(AppColorPalette colors) {
    final hasExistingTfa = widget.user != null && widget.user!.isTfaEnabled;
    final showExistingBadge = hasExistingTfa && !_isReconfiguringTfa;

    if (showExistingBadge) {
      return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colors.success.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.success.withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            Icon(Icons.verified_user_rounded, color: colors.success, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '2FA Google Authenticator đang hoạt động.',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 12,
                ),
              ),
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.sync_rounded, size: 14),
              label:
                  const Text('Cấp lại mã mới', style: TextStyle(fontSize: 12)),
              onPressed: () {
                setState(() => _isReconfiguringTfa = true);
                _fetchTotpSecret();
              },
            ),
          ],
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.qr_code_scanner_rounded,
                  size: 16, color: colors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _requiresMandatory2fa
                      ? 'Thiết lập 2FA ngay (tùy chọn) hoặc tự thiết lập khi đăng nhập'
                      : 'Thiết lập ứng dụng Authenticator (2FA)',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 12,
                  ),
                ),
              ),
              if (_isLoadingTotp)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: colors.primary),
                )
              else
                IconButton(
                  tooltip: 'Tạo mã QR mới',
                  icon: Icon(Icons.refresh_rounded,
                      size: 18, color: colors.textMuted),
                  onPressed: _fetchTotpSecret,
                ),
            ],
          ),
          if (_totpError != null) ...[
            const SizedBox(height: 6),
            Text(_totpError!,
                style: TextStyle(color: colors.danger, fontSize: 11)),
          ],
          if (_tfaUrl != null && _tfaSecret != null) ...[
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: colors.border),
                  ),
                  padding: const EdgeInsets.all(6),
                  child: QrImageView(
                    data: _tfaUrl!,
                    version: QrVersions.auto,
                    size: 112,
                    padding: EdgeInsets.zero,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        _tfaSecret!,
                        style: TextStyle(
                          color: colors.primary,
                          fontFamily: 'monospace',
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextButton.icon(
                        icon: const Icon(Icons.copy_rounded, size: 14),
                        label: const Text('Sao chép khóa bí mật',
                            style: TextStyle(fontSize: 11)),
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: _tfaSecret!));
                          AppToast.success(
                            context,
                            title: 'Đã sao chép',
                            description: 'Đã sao chép khóa 2FA vào bộ nhớ tạm',
                          );
                        },
                      ),
                      TextFormField(
                        controller: _tfaConfirmCodeController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(6),
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Mã OTP 6 số xác nhận',
                          hintText: '000000',
                          isDense: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
