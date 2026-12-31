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
  final String positionName;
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
    this.positionName = '',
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
    return AppPermissions.hasPermission(
      permissions,
      perm,
      isAdmin: isAdmin,
      isSuperAdmin: isSuperAdmin,
    );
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
    if (isSuperAdmin) return 'Quản trị viên cấp cao (Super Admin)';
    if (isAdmin) return 'Quản trị viên (Admin)';
    if (positionName.trim().isNotEmpty) return positionName.trim();
    return 'Kỹ thuật viên';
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
      positionName: json['position_name']?.toString() ?? '',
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
      isAdmin: json['is_admin'] == 1 || json['is_admin'] == true,
      isSuperAdmin: json['is_super_admin'] == 1 ||
          json['is_super_admin'] == true ||
          json['isSuperAdmin'] == true ||
          (json['username']?.toString().toLowerCase().trim() == 'root') ||
          (json['username']?.toString().toLowerCase().trim() == 'admin') ||
          ((json['id'] as num?)?.toInt() ?? 0) == 1,
      itDutyEligible:
          json['it_duty_eligible'] == 1 || json['it_duty_eligible'] == true,
      permissions: (json['permissions'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      createdAt: json['created_at']?.toString() ?? '',
    );
  }
}
