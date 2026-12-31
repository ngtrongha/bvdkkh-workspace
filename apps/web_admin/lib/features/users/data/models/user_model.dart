import '../../../../core/security/app_permissions.dart';
import 'org_rbac_models.dart';

class UserModel {
  final int id;
  final String uuid;
  final String username;
  final String name;
  final String title;
  final String email;
  final String departmentId;
  final String department;
  final String note;
  final String role;
  final String? positionId;
  final String positionCode;
  final String positionName;
  final int positionLevel;
  final String? visibilityScopeOverride;
  final List<String> visibleDepartmentIdsOverride;
  final String effectiveVisibilityScope;
  final int storageQuotaBytes;
  final int storageUsedBytes;
  final int activeDevices;
  final int avatarVersion;
  final int licensedDevices;
  final String loginVerify;
  final String tfaSecret;
  final int status;
  final bool isAdmin;
  final bool isSuperAdmin;
  final bool itDutyEligible;
  final List<String> permissions;
  final String createdAt;

  const UserModel({
    required this.id,
    this.uuid = '',
    required this.username,
    required this.name,
    this.title = '',
    required this.email,
    this.departmentId = '',
    this.department = '',
    required this.note,
    this.role = 'staff',
    this.positionId,
    this.positionCode = '',
    this.positionName = '',
    this.positionLevel = 100,
    this.visibilityScopeOverride,
    this.visibleDepartmentIdsOverride = const [],
    this.effectiveVisibilityScope = 'same_department',
    this.storageQuotaBytes = 104857600,
    this.storageUsedBytes = 0,
    this.activeDevices = 0,
    this.avatarVersion = 0,
    required this.licensedDevices,
    required this.loginVerify,
    required this.tfaSecret,
    required this.status,
    required this.isAdmin,
    this.isSuperAdmin = false,
    this.itDutyEligible = false,
    this.permissions = const [],
    required this.createdAt,
  });

  bool hasPermission(String perm) {
    return AppPermissions.hasPermission(permissions, perm);
  }

  bool get isTfaEnabled =>
      loginVerify == 'tfa_check' ||
      loginVerify == 'tfa' ||
      (loginVerify == 'login_code' && tfaSecret.isNotEmpty) ||
      tfaSecret.isNotEmpty;

  bool get isNormalLogin =>
      loginVerify == 'access_token' || loginVerify.isEmpty;

  String get loginVerifyDisplay {
    if (isTfaEnabled) return '2FA TOTP';
    return 'Mật khẩu';
  }

  String get displayName => name.trim().isNotEmpty ? name.trim() : username;

  bool get isActive => status == 1;
  bool get isLocked => status == 0;
  bool get isUnverified => status == -1;

  String get statusDisplay {
    if (status == 1) return 'Hoạt động';
    if (status == 0) return 'Đã khóa';
    if (status == -1) return 'Chờ kích hoạt';
    return 'Không rõ';
  }

  String get roleDisplay {
    if (positionName.trim().isNotEmpty) return positionName.trim();
    if (isSuperAdmin) return 'Quản trị viên cấp cao';
    if (isAdmin) return 'Quản trị viên CNTT';
    return 'Chưa gán vai trò';
  }

  String get effectiveRoleDisplay => roleDisplay;

  String get storageDisplay =>
      '${formatStorageBytes(storageUsedBytes)} / ${formatStorageBytes(storageQuotaBytes)}';

  String get visibilityDisplay =>
      PositionModel.visibilityScopeLabels[effectiveVisibilityScope] ??
      effectiveVisibilityScope;

  String get licensedDevicesDisplay =>
      licensedDevices <= 0 ? 'Không giới hạn' : '$licensedDevices thiết bị';

  factory UserModel.fromJson(Map<String, dynamic> json) {
    final rawVisIds = json['visible_department_ids_override'];
    final posCode = json['position_code']?.toString() ?? '';
    final posLevel = (json['position_level'] as num?)?.toInt() ?? 100;
    final perms = (json['permissions'] as List<dynamic>?)
            ?.map((e) => AppPermissions.normalize(e.toString()))
            .toList() ??
        const <String>[];
    final isSuper = json['is_super_admin'] == 1 ||
        json['is_super_admin'] == true ||
        json['isSuperAdmin'] == true ||
        posCode == 'SUPER_ADMIN' ||
        perms.contains(AppPermissions.usersManageAdmin);
    final isAdmin = posLevel <= 10 || isSuper;
    return UserModel(
      id: (json['id'] as num?)?.toInt() ?? 0,
      uuid: json['uuid']?.toString() ?? '',
      username: json['username']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      departmentId: json['department_id']?.toString() ?? '',
      department: json['department']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
      role: json['role']?.toString() ?? 'staff',
      positionId: json['position_id']?.toString(),
      positionCode: posCode,
      positionName: json['position_name']?.toString() ?? '',
      positionLevel: posLevel,
      visibilityScopeOverride: json['visibility_scope_override']?.toString(),
      visibleDepartmentIdsOverride: rawVisIds is List
          ? rawVisIds.map((e) => e.toString()).toList()
          : const [],
      effectiveVisibilityScope:
          json['effective_visibility_scope']?.toString() ?? 'same_department',
      storageQuotaBytes:
          (json['storage_quota_bytes'] as num?)?.toInt() ?? 104857600,
      storageUsedBytes: (json['storage_used_bytes'] as num?)?.toInt() ?? 0,
      activeDevices: (json['active_devices'] as num?)?.toInt() ?? 0,
      avatarVersion: (json['avatar_version'] as num?)?.toInt() ?? 0,
      licensedDevices: (json['licensed_devices'] as num?)?.toInt() ?? 0,
      loginVerify: json['login_verify']?.toString() ?? 'access_token',
      tfaSecret: json['tfa_secret']?.toString() ?? '',
      status: (json['status'] as num?)?.toInt() ?? 1,
      isAdmin: isAdmin,
      isSuperAdmin: isSuper,
      itDutyEligible:
          json['it_duty_eligible'] == 1 || json['it_duty_eligible'] == true,
      permissions: perms,
      createdAt: json['created_at']?.toString() ?? '',
    );
  }
}
