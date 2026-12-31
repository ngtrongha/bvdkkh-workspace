import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/responsive/responsive.dart';
import '../../../../core/security/app_permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/app_toast.dart';
import '../../../../shared/widgets/app_dropdown.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../device_groups/data/models/device_group_model.dart';
import '../../../device_groups/data/repositories/device_group_repository.dart';
import '../../data/models/org_rbac_models.dart';
import '../../data/models/user_model.dart';
import '../../data/repositories/user_repository.dart';
import 'user_action_dialogs.dart';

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
  late TextEditingController _licensedDevicesController;
  late TextEditingController _storageQuotaMbController;
  late TextEditingController _tfaConfirmCodeController;

  String _selectedDepartment = '';
  List<DeviceGroupModel> _deviceGroups = const [];
  List<DepartmentModel> _departments = const [];
  List<PositionModel> _positions = const [];
  String _selectedPositionId = '';
  String _visibilityOverride = '';
  bool _useActivationCode = false;
  bool _isLoadingGroups = false;

  bool _isAdmin = false;
  bool _isSuperAdmin = false;
  bool _itDutyEligible = false;
  late Set<String> _selectedPermissions;
  int _status = 1;
  String _loginVerify = 'access_token';
  bool _isLoading = false;

  // 2FA TOTP state
  String? _tfaUrl;
  String? _tfaSecret;
  bool _isLoadingTotp = false;
  String? _totpError;
  bool _isReconfiguringTfa = false;

  @override
  void initState() {
    super.initState();
    final u = widget.user;
    _usernameController = TextEditingController(text: u?.username ?? '');
    _nameController = TextEditingController(text: u?.name ?? '');
    _titleController = TextEditingController(text: u?.title ?? '');
    _emailController = TextEditingController(text: u?.email ?? '');
    _selectedDepartment = u?.department.trim() ?? '';
    _selectedPositionId = u?.positionId ?? '';
    _visibilityOverride = u?.visibilityScopeOverride ?? '';
    _passwordController = TextEditingController();
    _noteController = TextEditingController(text: u?.note ?? '');
    _licensedDevicesController =
        TextEditingController(text: '${u?.licensedDevices ?? 0}');
    final quotaMb = u == null ? 100 : (u.storageQuotaBytes / (1024 * 1024)).round();
    _storageQuotaMbController = TextEditingController(text: '$quotaMb');
    _tfaConfirmCodeController = TextEditingController();
    _isAdmin = u?.isAdmin ?? false;
    _isSuperAdmin = u?.isSuperAdmin ?? false;
    _itDutyEligible = u?.itDutyEligible ?? false;
    if (u != null && u.permissions.isNotEmpty) {
      _selectedPermissions = Set<String>.from(u.permissions);
    } else {
      _selectedPermissions = Set<String>.from(AppPermissions.defaultPermissions);
    }
    _status = u?.status ?? 1;
    _loginVerify = u?.loginVerify ?? 'access_token';

    if (_loginVerify == 'tfa_check' && (u == null || !u.isTfaEnabled)) {
      _fetchTotpSecret();
    }
    _loadReferenceData();
  }

  UserRepository? get _userRepo =>
      widget.userRepository ??
      (getIt.isRegistered<UserRepository>() ? getIt<UserRepository>() : null);

  Future<void> _loadReferenceData() async {
    final groupRepo = widget.deviceGroupRepository ??
        (getIt.isRegistered<DeviceGroupRepository>()
            ? getIt<DeviceGroupRepository>()
            : null);
    final userRepo = _userRepo;
    if (groupRepo == null && userRepo == null) return;
    setState(() => _isLoadingGroups = true);
    try {
      final results = await Future.wait([
        if (groupRepo != null)
          groupRepo.getGroups().catchError((_) => <DeviceGroupModel>[])
        else
          Future.value(<DeviceGroupModel>[]),
        if (userRepo != null)
          userRepo.getDepartments().catchError((_) => <DepartmentModel>[])
        else
          Future.value(<DepartmentModel>[]),
        if (userRepo != null)
          userRepo.getPositions().catchError((_) => <PositionModel>[])
        else
          Future.value(<PositionModel>[]),
      ]);
      if (!mounted) return;
      setState(() {
        _deviceGroups = results[0] as List<DeviceGroupModel>;
        _departments = results[1] as List<DepartmentModel>;
        _positions = results[2] as List<PositionModel>;
        _isLoadingGroups = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoadingGroups = false);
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
    _licensedDevicesController.dispose();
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
      final repo = getIt<UserRepository>();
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

    setState(() => _isLoading = true);
    try {
      final repo = _userRepo ?? getIt<UserRepository>();
      final matchedDept = _departments
          .where((d) =>
              d.name.trim().toLowerCase() == _selectedDepartment.toLowerCase())
          .firstOrNull;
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
        'department': _selectedDepartment,
        if (matchedDept != null) 'department_id': matchedDept.id,
        'note': _noteController.text.trim(),
        'licensed_devices':
            int.tryParse(_licensedDevicesController.text.trim()) ?? 0,
        'storage_quota_bytes': quotaMb * 1024 * 1024,
        'is_admin': _isAdmin,
        'is_super_admin': _isAdmin && _isSuperAdmin,
        'it_duty_eligible': _itDutyEligible,
        'permissions': _isAdmin ? ['*'] : _selectedPermissions.toList(),
        'status': _status,
        'login_verify': _loginVerify,
      };
      if (!_isAdmin && _selectedPositionId.isNotEmpty) {
        body['position_id'] = _selectedPositionId;
      }
      if (_visibilityOverride.isNotEmpty) {
        body['visibility_scope_override'] = _visibilityOverride;
      } else if (widget.user != null) {
        body['clear_visibility_override'] = true;
      }

      if (!_useActivationCode && _passwordController.text.isNotEmpty) {
        body['password'] = _passwordController.text;
      }

      // Handle 2FA binding parameters
      if (_loginVerify == 'tfa_check') {
        final hasExistingTfa = widget.user != null && widget.user!.isTfaEnabled;
        final isNewOrReconfig = !hasExistingTfa || _isReconfiguringTfa;
        if (isNewOrReconfig) {
          if (_tfaSecret == null || _tfaSecret!.isEmpty) {
            throw Exception('Chưa khởi tạo khóa bảo mật 2FA. Vui lòng bấm tạo mã mới.');
          }
          final confirmCode = _tfaConfirmCodeController.text.trim();
          if (confirmCode.length != 6) {
            throw Exception(
                'Vui lòng nhập đủ 6 chữ số OTP từ ứng dụng Authenticator để xác nhận liên kết 2FA.');
          }
          body['tfa_secret'] = _tfaSecret;
          body['tfa_code'] = confirmCode;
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
                'Mật khẩu không được để trống khi tạo mới (hoặc chọn cấp mã kích hoạt 24h)');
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

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isEdit = widget.user != null;

    return Dialog(
      backgroundColor: colors.surface,
      insetPadding:
          context.isCompact ? const EdgeInsets.all(8) : const EdgeInsets.all(24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        // Below 900px the fixed 580px width would clip; stretch to the
        // viewport instead. Desktop keeps its original size exactly.
        width: context.isCompact ? double.infinity : 580,
        constraints: BoxConstraints(
          maxHeight: context.isCompact
              ? MediaQuery.sizeOf(context).height * 0.94
              : 760,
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
              Divider(color: colors.border, height: 24),

              // Scrollable form body
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Username
                      TextFormField(
                        controller: _usernameController,
                        enabled: !isEdit,
                        style: TextStyle(color: colors.textPrimary),
                        decoration: InputDecoration(
                          labelText: 'Tên đăng nhập (Username) *',
                          hintText: 'ví dụ: ktv_khoanoi, admin_system',
                          prefixIcon: const Icon(Icons.account_circle_outlined,
                              size: 18),
                          filled: true,
                          fillColor:
                              isEdit ? colors.surfaceDark : Colors.transparent,
                        ),
                        validator: (val) => val == null || val.trim().isEmpty
                            ? 'Vui lòng nhập tên đăng nhập'
                            : null,
                      ),
                      const SizedBox(height: 12),

                      // Name & Email (2 columns)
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
                                    Icon(Icons.badge_outlined, size: 18),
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

                      // Department (populated from Device Groups + Org Departments)
                      Builder(builder: (context) {
                        final seen = <String>{};
                        final groupNames = <String>[];
                        for (final g in _deviceGroups) {
                          final name = g.name.trim();
                          if (name.isNotEmpty && seen.add(name.toLowerCase())) {
                            groupNames.add(name);
                          }
                        }
                        for (final d in _departments) {
                          final name = d.name.trim();
                          if (name.isNotEmpty && seen.add(name.toLowerCase())) {
                            groupNames.add(name);
                          }
                        }
                        groupNames.sort(
                          (a, b) => a.toLowerCase().compareTo(b.toLowerCase()),
                        );
                        final deptItems = <AppDropdownItem<String>>[
                          const AppDropdownItem<String>(
                            value: '',
                            label: 'Chưa chọn đơn vị',
                          ),
                          if (_selectedDepartment.isNotEmpty &&
                              !seen.contains(_selectedDepartment.toLowerCase()))
                            AppDropdownItem<String>(
                              value: _selectedDepartment,
                              label: _selectedDepartment,
                              icon: Icons.apartment_outlined,
                              subtitle: 'Đơn vị hiện tại',
                            ),
                          ...groupNames.map(
                            (name) => AppDropdownItem<String>(
                              value: name,
                              label: name,
                              icon: Icons.folder_rounded,
                            ),
                          ),
                        ];
                        final selectedItem = deptItems.firstWhere(
                          (item) =>
                              item.value.toLowerCase() ==
                              _selectedDepartment.toLowerCase(),
                          orElse: () => deptItems.first,
                        );
                        return AppDropdown<AppDropdownItem<String>>.search(
                          key: ValueKey(
                            'dept_${_selectedDepartment}_${_deviceGroups.length}_${_departments.length}_$_isLoadingGroups',
                          ),
                          labelText: 'Khoa / Phòng / Đơn vị (Nhóm thiết bị)',
                          hintText: _isLoadingGroups
                              ? 'Đang tải danh sách nhóm thiết bị...'
                              : 'Chọn khoa / phòng / trung tâm',
                          prefixIcon: Icon(
                            Icons.apartment_outlined,
                            size: 18,
                            color: colors.primary,
                          ),
                          items: deptItems,
                          initialItem: selectedItem,
                          onChanged: (val) {
                            setState(
                              () => _selectedDepartment = val?.value ?? '',
                            );
                          },
                        );
                      }),
                      const SizedBox(height: 12),

                      // Title & My Document Storage Quota
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: TextFormField(
                              controller: _titleController,
                              style: TextStyle(color: colors.textPrimary),
                              decoration: const InputDecoration(
                                labelText: 'Chức danh',
                                hintText: 'VD: Bác sĩ điều trị, Kỹ thuật viên IT',
                                prefixIcon:
                                    Icon(Icons.work_outline_rounded, size: 18),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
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
                        ],
                      ),
                      const SizedBox(height: 12),

                      // Unified RBAC Position & Directory Visibility Scope
                      Row(
                        children: [
                          Expanded(
                            child: Builder(builder: (context) {
                              final posItems = <AppDropdownItem<String>>[
                                const AppDropdownItem<String>(
                                  value: '',
                                  label: 'Theo quyền tùy chỉnh',
                                ),
                                ..._positions.map(
                                  (p) => AppDropdownItem<String>(
                                    value: p.id,
                                    label: p.name,
                                    subtitle: p.code,
                                  ),
                                ),
                              ];
                              final selectedPos = posItems.firstWhere(
                                (i) => i.value == _selectedPositionId,
                                orElse: () => posItems.first,
                              );
                              return AppDropdown<AppDropdownItem<String>>(
                                key: ValueKey(
                                    'pos_${_selectedPositionId}_${_positions.length}'),
                                labelText: 'Chức vụ RBAC (Message & Remote)',
                                items: posItems,
                                initialItem: selectedPos,
                                onChanged: (item) {
                                  if (item == null) return;
                                  setState(() {
                                    _selectedPositionId = item.value;
                                    final pos = _positions
                                        .where((p) => p.id == item.value)
                                        .firstOrNull;
                                    if (pos != null && !_isAdmin) {
                                      _selectedPermissions =
                                          Set<String>.from(pos.permissions);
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
                                  label: 'Mặc định theo chức vụ',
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
                      const SizedBox(height: 12),

                      // Activation code mode toggle (create only) & Password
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
                      if (isEdit || !_useActivationCode)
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

                      // Licensed Devices & Login Verify
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: _licensedDevicesController,
                              keyboardType: TextInputType.number,
                              style: TextStyle(color: colors.textPrimary),
                              decoration: const InputDecoration(
                                labelText: 'Số thiết bị cho phép',
                                hintText: '0 = Không giới hạn',
                                prefixIcon:
                                    Icon(Icons.devices_outlined, size: 18),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: AppDropdown<AppDropdownItem<String>>(
                              labelText: 'Phương thức xác thực',
                              prefixIcon: Icon(Icons.security_rounded,
                                  size: 18, color: colors.primary),
                              items: const [
                                AppDropdownItem<String>(
                                  value: 'access_token',
                                  label: 'Mật khẩu thường',
                                  icon: Icons.password_rounded,
                                ),
                                AppDropdownItem<String>(
                                  value: 'tfa_check',
                                  label: 'Ứng dụng 2FA OTP',
                                  icon: Icons.phonelink_lock_rounded,
                                ),
                              ],
                              initialItem: const [
                                AppDropdownItem<String>(
                                  value: 'access_token',
                                  label: 'Mật khẩu thường',
                                  icon: Icons.password_rounded,
                                ),
                                AppDropdownItem<String>(
                                  value: 'tfa_check',
                                  label: 'Ứng dụng 2FA OTP',
                                  icon: Icons.phonelink_lock_rounded,
                                ),
                              ].firstWhere(
                                (item) => item.value == _loginVerify,
                                orElse: () => const AppDropdownItem<String>(
                                  value: 'access_token',
                                  label: 'Mật khẩu thường',
                                ),
                              ),
                              onChanged: (item) {
                                if (item != null) {
                                  setState(() {
                                    _loginVerify = item.value;
                                    if (_loginVerify == 'tfa_check') {
                                      final hasExistingTfa =
                                          widget.user != null &&
                                              widget.user!.isTfaEnabled;
                                      if (!hasExistingTfa &&
                                          _tfaSecret == null) {
                                        _fetchTotpSecret();
                                      }
                                    }
                                  });
                                }
                              },
                            ),
                          ),
                        ],
                      ),
                      if (_loginVerify == 'tfa_check') ...[
                        _buildTfaSection(colors),
                      ],
                      const SizedBox(height: 12),

                      // Status & Role Settings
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
                              // Role Checkbox & Super Admin Switch
                              Builder(
                                builder: (context) {
                                  final authState =
                                      context.read<AuthBloc>().state;
                                  final isCurrentSuper =
                                      authState is AuthAuthenticated &&
                                          authState.userInfo.isSuperAdmin;
                                  final targetName = widget.user?.username
                                          .toLowerCase()
                                          .trim() ??
                                      '';
                                  final isRootTarget = widget.user != null &&
                                      (widget.user!.id == 1 ||
                                          targetName == 'root' ||
                                          targetName == 'admin');

                                  return Column(
                                    children: [
                                      SwitchListTile(
                                        title: Text(
                                          'Quyền Quản trị viên (Admin)',
                                          style: TextStyle(
                                            color: colors.textPrimary,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13,
                                          ),
                                        ),
                                        subtitle: Text(
                                          isRootTarget
                                              ? 'Tài khoản gốc hệ thống - luôn giữ quyền Admin'
                                              : (_isAdmin
                                                  ? 'Được toàn quyền quản trị hệ thống'
                                                  : 'Chỉ có quyền điều khiển máy trạm kỹ thuật viên'),
                                          style: TextStyle(
                                              color: colors.textSecondary,
                                              fontSize: 11),
                                        ),
                                        value: isRootTarget ? true : _isAdmin,
                                        activeThumbColor: colors.warning,
                                        contentPadding: EdgeInsets.zero,
                                        onChanged: isRootTarget
                                            ? null
                                            : (val) {
                                                setState(() {
                                                  _isAdmin = val;
                                                  if (!val) {
                                                    _isSuperAdmin = false;
                                                  }
                                                });
                                              },
                                      ),
                                      if (_isAdmin || isRootTarget) ...[
                                        Divider(
                                            color: colors.border, height: 16),
                                        SwitchListTile(
                                          title: Row(
                                            children: [
                                              Icon(
                                                Icons.verified_user_rounded,
                                                size: 15,
                                                color: colors.danger,
                                              ),
                                              const SizedBox(width: 6),
                                              Flexible(
                                                child: Text(
                                                  'Quản trị viên cấp cao (Super Admin)',
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color: colors.textPrimary,
                                                    fontWeight: FontWeight.w600,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          subtitle: Text(
                                            isRootTarget
                                                ? 'Tài khoản gốc hệ thống - luôn giữ quyền Super Admin cao nhất'
                                                : (_isSuperAdmin
                                                    ? 'Toàn quyền cấu hình máy VIP, phân quyền Admin và bảo mật cấp cao'
                                                    : 'Chỉ là Admin thường (không quản lý máy VIP / không phân quyền Super Admin)'),
                                            style: TextStyle(
                                                color: colors.textSecondary,
                                                fontSize: 11),
                                          ),
                                          value: isRootTarget
                                              ? true
                                              : _isSuperAdmin,
                                          activeThumbColor: colors.danger,
                                          contentPadding: EdgeInsets.zero,
                                          onChanged: (isRootTarget ||
                                                  !isCurrentSuper)
                                              ? null
                                              : (val) => setState(
                                                  () => _isSuperAdmin = val),
                                        ),
                                      ],
                                    ],
                                  );
                                },
                              ),
                              Divider(color: colors.border, height: 16),

                              // Status Switch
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
                              Divider(color: colors.border, height: 16),

                              // IT Duty Eligibility Switch
                              SwitchListTile(
                                key: const ValueKey('it-duty-eligible-switch'),
                                title: Text(
                                  'Tham gia trực IT',
                                  style: TextStyle(
                                    color: colors.textPrimary,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 13,
                                  ),
                                ),
                                subtitle: Text(
                                  _itDutyEligible
                                      ? 'Hiển thị trong danh sách khi thêm nhân viên trực'
                                      : 'Không hiển thị trong danh sách phân lịch trực',
                                  style: TextStyle(
                                    color: colors.textSecondary,
                                    fontSize: 11,
                                  ),
                                ),
                                value: _itDutyEligible,
                                activeThumbColor: colors.primary,
                                contentPadding: EdgeInsets.zero,
                                onChanged: (val) =>
                                    setState(() => _itDutyEligible = val),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (!_isAdmin) ...[
                        _buildPermissionsSection(colors),
                      ],
                      const SizedBox(height: 12),

                      // Note
                      TextFormField(
                        controller: _noteController,
                        maxLines: 2,
                        style: TextStyle(color: colors.textPrimary),
                        decoration: const InputDecoration(
                          labelText: 'Ghi chú / Bộ phận',
                          hintText: 'ví dụ: Khoa Khám bệnh, Phòng CNTT',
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

  Widget _buildPermissionsSection(AppColorPalette colors) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.primary.withValues(alpha: 0.25)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.tune_rounded, size: 16, color: colors.primary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Phân quyền Tính năng (Feature Permissions)',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Chọn các trang và tính năng tài khoản kỹ thuật viên này được phép truy cập:',
              style: TextStyle(color: colors.textSecondary, fontSize: 11),
            ),
            const SizedBox(height: 12),
            for (final cat in AppPermissions.categories) ...[
              Padding(
                padding: const EdgeInsets.only(top: 4, bottom: 2),
                child: Text(
                  cat.title,
                  style: TextStyle(
                    color: colors.primary,
                    fontWeight: FontWeight.w500,
                    fontSize: 12,
                  ),
                ),
              ),
              for (final item in cat.items)
                CheckboxListTile(
                  value: _selectedPermissions.contains(item.key),
                  activeColor: colors.primary,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  secondary:
                      Icon(item.icon, size: 18, color: colors.textSecondary),
                  title: Text(
                    item.title,
                    style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 12,
                        fontWeight: FontWeight.w500),
                  ),
                  subtitle: Text(
                    item.description,
                    style: TextStyle(color: colors.textMuted, fontSize: 10),
                  ),
                  onChanged: (val) {
                    setState(() {
                      if (val == true) {
                        _selectedPermissions.add(item.key);
                      } else {
                        _selectedPermissions.remove(item.key);
                      }
                    });
                  },
                ),
              Divider(color: colors.border.withValues(alpha: 0.3), height: 12),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTfaSection(AppColorPalette colors) {
    final hasExistingTfa = widget.user != null && widget.user!.isTfaEnabled;
    final showExistingBadge = hasExistingTfa && !_isReconfiguringTfa;

    if (showExistingBadge) {
      return Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: colors.success.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colors.success.withValues(alpha: 0.3)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: colors.success.withValues(alpha: 0.15),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.verified_user_rounded,
                  color: colors.success, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '2FA Google Authenticator đang hoạt động',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Tài khoản đã được bảo vệ bằng mã OTP ứng dụng. Giữ nguyên nếu không cần đổi thiết bị.',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.sync_rounded, size: 14),
              label:
                  const Text('Cấp lại mã mới', style: TextStyle(fontSize: 12)),
              style: OutlinedButton.styleFrom(
                foregroundColor: colors.primary,
                side: BorderSide(color: colors.primary.withValues(alpha: 0.4)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              ),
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
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.qr_code_scanner_rounded,
                      size: 18, color: colors.primary),
                  const SizedBox(width: 8),
                  Text(
                    'Thiết lập ứng dụng Authenticator (2FA)',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
              if (_isLoadingTotp)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.primary,
                  ),
                )
              else
                IconButton(
                  tooltip: 'Tạo mã mới',
                  icon: Icon(Icons.refresh_rounded,
                      size: 18, color: colors.textMuted),
                  onPressed: _fetchTotpSecret,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
            ],
          ),
          const SizedBox(height: 10),
          if (_totpError != null) ...[
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.danger.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: colors.danger.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Icon(Icons.error_outline_rounded,
                      size: 16, color: colors.danger),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _totpError!,
                      style: TextStyle(color: colors.danger, fontSize: 11),
                    ),
                  ),
                  TextButton(
                    onPressed: _fetchTotpSecret,
                    child:
                        const Text('Thử lại', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (_tfaUrl != null && _tfaSecret != null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // QR Code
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
                    size: 128,
                    padding: EdgeInsets.zero,
                  ),
                ),
                const SizedBox(width: 14),
                // Instructions and Secret Key
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '1. Dùng app Google/Microsoft Authenticator quét mã QR bên cạnh.',
                        style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 11,
                            height: 1.3),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '2. Hoặc nhập khóa thiết lập thủ công:',
                        style: TextStyle(
                            color: colors.textSecondary,
                            fontSize: 11,
                            height: 1.3),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: colors.border),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: SelectableText(
                                _tfaSecret!,
                                style: TextStyle(
                                  color: colors.primary,
                                  fontFamily: 'monospace',
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Sao chép khóa bí mật',
                              icon: Icon(Icons.copy_rounded,
                                  size: 14, color: colors.textSecondary),
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              onPressed: () {
                                Clipboard.setData(
                                    ClipboardData(text: _tfaSecret!));
                                AppToast.success(
                                  context,
                                  title: 'Đã sao chép',
                                  description:
                                      'Đã sao chép khóa bí mật 2FA vào bộ nhớ tạm',
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '3. Nhập mã OTP 6 số vào ô dưới để xác nhận liên kết.',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w600,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),

            // OTP Confirmation Input
            TextFormField(
              controller: _tfaConfirmCodeController,
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.bold,
                letterSpacing: 6,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              decoration: InputDecoration(
                labelText: 'Mã xác nhận 6 số từ app Authenticator *',
                hintText: '000000',
                hintStyle: TextStyle(
                  color: colors.textMuted.withValues(alpha: 0.35),
                  letterSpacing: 6,
                ),
                prefixIcon:
                    Icon(Icons.pin_outlined, size: 18, color: colors.primary),
                helperText:
                    'Nhập đúng mã 6 số hiện tại để hoàn tất lưu tài khoản',
                helperStyle: TextStyle(color: colors.textMuted, fontSize: 11),
                filled: true,
                fillColor: colors.surface,
              ),
              validator: (val) {
                if (_loginVerify == 'tfa_check' &&
                    (_isReconfiguringTfa || !hasExistingTfa)) {
                  if (val == null || val.trim().length != 6) {
                    return 'Vui lòng nhập đủ 6 số OTP từ ứng dụng Authenticator';
                  }
                }
                return null;
              },
            ),
          ],
        ],
      ),
    );
  }
}
