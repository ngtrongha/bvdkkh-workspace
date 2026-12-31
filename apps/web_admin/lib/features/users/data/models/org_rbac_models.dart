import '../../../../core/security/app_permissions.dart';

// Unified Organization & RBAC models shared by WebAdmin Users, Departments, and Positions tabs.

class DepartmentModel {
  final String id;
  final String? parentId;
  final String code;
  final String name;
  final int sortOrder;
  final String unitType;
  final String description;
  final bool isActive;
  final int staffCount;

  const DepartmentModel({
    required this.id,
    this.parentId,
    required this.code,
    required this.name,
    this.sortOrder = 0,
    this.unitType = 'khoa',
    this.description = '',
    this.isActive = true,
    this.staffCount = 0,
  });

  String get unitTypeLabel => unitTypeLabels[unitType] ?? unitType;

  static const Map<String, String> unitTypeLabels = {
    'board': 'Ban Giám đốc',
    'khoa': 'Khoa',
    'phong': 'Phòng',
    'trung_tam': 'Trung tâm',
    'to_truc': 'Tổ trực',
  };

  factory DepartmentModel.fromJson(Map<String, dynamic> json) {
    return DepartmentModel(
      id: json['id']?.toString() ?? '',
      parentId: json['parent_id']?.toString(),
      code: json['code']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      sortOrder: (json['sort_order'] as num?)?.toInt() ?? 0,
      unitType: json['unit_type']?.toString() ?? 'khoa',
      description: json['description']?.toString() ?? '',
      isActive: json['is_active'] as bool? ?? true,
      staffCount: (json['staff_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class PositionModel {
  final String id;
  final String code;
  final String name;
  final String description;
  final int level;
  final bool isSystem;
  final List<String> permissions;
  final String defaultVisibilityScope;
  final List<String> defaultVisibleDepartmentIds;
  final int userCount;

  const PositionModel({
    required this.id,
    required this.code,
    required this.name,
    this.description = '',
    this.level = 100,
    this.isSystem = false,
    this.permissions = const [],
    this.defaultVisibilityScope = 'same_department',
    this.defaultVisibleDepartmentIds = const [],
    this.userCount = 0,
  });

  String get visibilityLabel =>
      visibilityScopeLabels[defaultVisibilityScope] ?? defaultVisibilityScope;

  static const Map<String, String> visibilityScopeLabels = {
    'same_department': 'Cùng khoa / phòng',
    'selected_departments': 'Theo danh sách chọn',
    'department_tree': 'Cả nhánh khoa / phòng',
    'all_hospital': 'Toàn bệnh viện',
  };

  static const Map<String, String> adminPermissionLabels = {
    'users:manage': 'Quản lý người dùng',
    'users:manage_admin': 'Quản lý tài khoản Admin / Super Admin',
    'departments:manage': 'Quản lý khoa / phòng',
    'positions:manage': 'Quản lý vai trò RBAC',
    'audit:view': 'Xem nhật ký kiểm toán',
    'settings:manage': 'Cấu hình hệ thống',
  };

  static const Map<String, String> chatPermissionLabels = {
    'directory:view_all': 'Xem toàn bộ danh bạ',
    'chat:broadcast_all': 'Gửi thông báo toàn viện',
    'chat:create_dept_room': 'Tạo phòng chat khoa',
    'chat:create_group': 'Tạo nhóm chat',
    'chat:send_urgent': 'Gửi cảnh báo khẩn',
  };

  static const Map<String, String> remotePermissionLabels = {
    'devices:view': 'Xem thiết bị',
    'devices:control': 'Điều khiển từ xa',
    'devices:vip_override': 'Vào máy VIP',
    'devices:vip_manage': 'Quản lý cờ & allowlist máy VIP',
    'device_groups:manage': 'Quản lý nhóm thiết bị',
    'sessions:view': 'Xem phiên điều khiển',
  };

  static const Map<String, String> itOpsPermissionLabels = {
    'dashboard:view': 'Xem tổng quan',
    'jobs:manage': 'Quản lý Job triển khai',
    'packages:manage': 'Quản lý kho phần mềm',
    'support:manage': 'Xử lý yêu cầu hỗ trợ',
    'it_duty:manage': 'Quản lý lịch trực IT',
    'tasks:manage': 'Giao việc IT',
    'tasks:work': 'Nhận & xử lý việc IT',
    'wallpaper:manage': 'Quản lý hình nền',
  };

  static String permissionLabel(String key) {
    final norm = AppPermissions.normalize(key);
    return adminPermissionLabels[norm] ??
        chatPermissionLabels[norm] ??
        remotePermissionLabels[norm] ??
        itOpsPermissionLabels[norm] ??
        norm;
  }

  factory PositionModel.fromJson(Map<String, dynamic> json) {
    return PositionModel(
      id: json['id']?.toString() ?? '',
      code: json['code']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      level: (json['level'] as num?)?.toInt() ?? 100,
      isSystem: json['is_system'] as bool? ?? false,
      permissions: (json['permissions'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      defaultVisibilityScope:
          json['default_visibility_scope']?.toString() ?? 'same_department',
      defaultVisibleDepartmentIds:
          (json['default_visible_department_ids'] as List<dynamic>?)
                  ?.map((e) => e.toString())
                  .toList() ??
              const [],
      userCount: (json['user_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class ActivationCodeResult {
  final String userId;
  final String employeeCode;
  final String activationCode;
  final String expiresAt;

  const ActivationCodeResult({
    required this.userId,
    required this.employeeCode,
    required this.activationCode,
    required this.expiresAt,
  });

  factory ActivationCodeResult.fromJson(Map<String, dynamic> json) {
    return ActivationCodeResult(
      userId: (json['user_id'] ?? json['uuid'] ?? '').toString(),
      employeeCode: (json['employee_code'] ?? json['username'] ?? '').toString(),
      activationCode: json['activation_code']?.toString() ?? '',
      expiresAt: json['expires_at']?.toString() ?? '',
    );
  }
}

class BulkImportResult {
  final List<ActivationCodeResult> provisioned;
  final List<Map<String, String>> errors;

  const BulkImportResult({
    this.provisioned = const [],
    this.errors = const [],
  });

  factory BulkImportResult.fromJson(Map<String, dynamic> json) {
    final provList = (json['provisioned'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map(ActivationCodeResult.fromJson)
            .toList() ??
        const [];
    final errList = (json['errors'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .map((e) => {
                  'employee_code': e['employee_code']?.toString() ?? '',
                  'reason': e['reason']?.toString() ?? '',
                })
            .toList() ??
        const [];
    return BulkImportResult(provisioned: provList, errors: errList);
  }
}

String formatStorageBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    final gb = bytes / (1024 * 1024 * 1024);
    return '${gb == gb.roundToDouble() ? gb.toInt() : gb.toStringAsFixed(1)} GB';
  }
  final mb = bytes / (1024 * 1024);
  if (mb >= 1) {
    return '${mb == mb.roundToDouble() ? mb.toInt() : mb.toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
  return '$bytes B';
}
