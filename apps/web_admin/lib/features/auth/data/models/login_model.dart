import '../../../../core/security/app_permissions.dart';

class LoginResult {
  final String token;
  final String refreshToken;
  final String? type;
  final bool requireTfa;
  final String? tfaTicket;
  final bool requireTfaSetup;
  final String? tfaSetupTicket;
  final String? tfaSecret;
  final String? tfaUrl;
  final String? username;
  final UserInfo? userInfo;

  const LoginResult({
    required this.token,
    this.refreshToken = '',
    this.type,
    this.requireTfa = false,
    this.tfaTicket,
    this.requireTfaSetup = false,
    this.tfaSetupTicket,
    this.tfaSecret,
    this.tfaUrl,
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
      requireTfaSetup: json['require_tfa_setup'] == true,
      tfaSetupTicket: json['tfa_setup_ticket']?.toString(),
      tfaSecret: json['tfa_secret']?.toString(),
      tfaUrl: json['tfa_url']?.toString(),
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
  final String positionCode;
  final int positionLevel;
  final bool totpEnabled;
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
    this.positionCode = '',
    this.positionLevel = 100,
    this.totpEnabled = false,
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
    return AppPermissions.hasPermission(permissions, perm);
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
    final positionCode = json['position_code']?.toString() ?? '';
    final positionLevel = (json['position_level'] as num?)?.toInt() ?? 100;
    final totpEnabled = json['totp_enabled'] == true;
    final permsList = (json['permissions'] as List<dynamic>?)
            ?.map((e) => AppPermissions.normalize(e.toString()))
            .toList() ??
        const <String>[];
    final isSuper = json['is_super_admin'] == true ||
        json['isSuperAdmin'] == true ||
        positionCode == 'SUPER_ADMIN' ||
        permsList.contains(AppPermissions.usersManageAdmin);
    final isAdmin = positionLevel <= 10 || isSuper;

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
      positionCode: positionCode,
      positionLevel: positionLevel,
      totpEnabled: totpEnabled,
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
