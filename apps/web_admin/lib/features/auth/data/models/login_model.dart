import '../../../../core/security/app_permissions.dart';

class LoginResult {
  final String token;
  final String refreshToken;
  final String? type;
  final bool requireTfa;
  final String? tfaTicket;
  final String? username;
  final UserInfo? userInfo;

  const LoginResult({
    required this.token,
    this.refreshToken = '',
    this.type,
    this.requireTfa = false,
    this.tfaTicket,
    this.username,
    this.userInfo,
  });

  factory LoginResult.fromJson(Map<String, dynamic> json) {
    return LoginResult(
      token: json['access_token']?.toString() ??
          json['token']?.toString() ??
          '',
      refreshToken: json['refresh_token']?.toString() ?? '',
      type: json['type']?.toString() ?? 'Bearer',
      requireTfa: json['require_tfa'] == true ||
          json['requireTfa'] == true ||
          json['require_2fa'] == true,
      tfaTicket:
          json['tfa_ticket']?.toString() ?? json['tfaTicket']?.toString(),
      username:
          json['employee_code']?.toString() ?? json['username']?.toString(),
    );
  }

  factory LoginResult.fromWorkspaceAuthJson(Map<String, dynamic> json) {
    final accessToken = json['access_token']?.toString() ?? '';
    final refreshToken = json['refresh_token']?.toString() ?? '';
    final user = UserInfo.fromJson(json);
    return LoginResult(
      token: accessToken,
      refreshToken: refreshToken,
      type: 'Bearer',
      username: user.effectiveUsername,
      userInfo: user,
    );
  }
}

class UserInfo {
  final int userId;
  final String uuid;
  final String userName;
  final String username;
  final String department;
  final bool isSuperAdmin;
  final bool isAdmin;
  final List<String> roles;
  final List<String> buttons;
  final List<String> permissions;

  const UserInfo({
    required this.userId,
    this.uuid = '',
    required this.userName,
    this.username = '',
    this.department = '',
    this.isSuperAdmin = false,
    this.isAdmin = false,
    required this.roles,
    required this.buttons,
    this.permissions = const [],
  });

  String get effectiveUsername =>
      username.trim().isNotEmpty ? username.trim() : userName.trim();

  String get effectiveDisplayName =>
      userName.trim().isNotEmpty ? userName.trim() : effectiveUsername;

  bool hasPermission(String perm) {
    return AppPermissions.hasPermission(
      permissions,
      perm,
      isAdmin: isAdmin,
      isSuperAdmin: isSuperAdmin,
    );
  }

  bool get canAccessTasks =>
      hasPermission(AppPermissions.tasksWork) ||
      hasPermission(AppPermissions.tasksManage) ||
      hasPermission(AppPermissions.supportManage);

  factory UserInfo.fromJson(Map<String, dynamic> json) {
    final roleStr = json['role']?.toString().toLowerCase() ?? '';
    final rolesList =
        (json['roles'] as List<dynamic>?)?.map((e) => e.toString()).toList() ??
            (roleStr.isNotEmpty ? <String>[roleStr] : <String>[]);
    final isRoleAdmin = roleStr == 'admin' || roleStr == 'super_admin';
    final isSuper = json['isSuperAdmin'] == true ||
        json['is_super_admin'] == true ||
        isRoleAdmin ||
        rolesList.contains('R_SUPER');
    final isAdmin = json['isAdmin'] == true ||
        json['is_admin'] == true ||
        isRoleAdmin ||
        isSuper;

    final permsList = (json['permissions'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        [];

    final rawId = json['user_id'] ?? json['userId'] ?? json['id'];
    final int parsedIntId = rawId is int
        ? rawId
        : (rawId is String ? (int.tryParse(rawId) ?? 0) : 0);
    final String parsedUuid =
        rawId is String && rawId.contains('-') ? rawId : '';

    final resolvedDisplay = json['full_name']?.toString() ??
        json['userName']?.toString() ??
        json['name']?.toString() ??
        json['employee_code']?.toString() ??
        json['username']?.toString() ??
        '';
    final resolvedUsername = json['employee_code']?.toString() ??
        json['username']?.toString() ??
        json['userName']?.toString() ??
        '';

    return UserInfo(
      userId: parsedIntId,
      uuid: parsedUuid,
      userName: resolvedDisplay,
      username: resolvedUsername,
      department: json['position_name']?.toString() ??
          json['department']?.toString() ??
          '',
      isSuperAdmin: isSuper,
      isAdmin: isAdmin,
      roles: rolesList,
      buttons: (json['buttons'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          [],
      permissions: permsList,
    );
  }
}
