import '../../../../core/security/app_permissions.dart';

class UserModel {
  final int id;
  final String username;
  final String name;
  final String email;
  final String department;
  final String note;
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
    required this.username,
    required this.name,
    required this.email,
    this.department = '',
    required this.note,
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
    if (status == -1) return 'Chưa xác thực';
    return 'Không rõ';
  }

  String get roleDisplay {
    if (isSuperAdmin) return 'Quản trị viên cấp cao (Super Admin)';
    if (isAdmin) return 'Quản trị viên (Admin)';
    return 'Kỹ thuật viên';
  }

  String get licensedDevicesDisplay =>
      licensedDevices <= 0 ? 'Không giới hạn' : '$licensedDevices thiết bị';

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: json['id'] as int? ?? 0,
      username: json['username']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      department: json['department']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
      licensedDevices: json['licensed_devices'] as int? ?? 0,
      loginVerify: json['login_verify']?.toString() ?? 'access_token',
      tfaSecret: json['tfa_secret']?.toString() ?? '',
      status: json['status'] as int? ?? 1,
      isAdmin: json['is_admin'] == 1 || json['is_admin'] == true,
      isSuperAdmin: json['is_super_admin'] == 1 ||
          json['is_super_admin'] == true ||
          json['isSuperAdmin'] == true ||
          (json['username']?.toString().toLowerCase().trim() == 'root') ||
          (json['username']?.toString().toLowerCase().trim() == 'admin') ||
          (json['id'] as int? ?? 0) == 1,
      itDutyEligible: json['it_duty_eligible'] == 1 ||
          json['it_duty_eligible'] == true,
      permissions: (json['permissions'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      createdAt: json['created_at']?.toString() ?? '',
    );
  }
}
