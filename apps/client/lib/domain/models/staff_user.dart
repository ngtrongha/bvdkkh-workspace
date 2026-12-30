import 'package:freezed_annotation/freezed_annotation.dart';

part 'staff_user.freezed.dart';
part 'staff_user.g.dart';

enum UserRole { admin, departmentHead, doctor, nurse, staff }

enum PresenceStatus { online, onDuty, busy, offline }

enum AppPermission {
  manageUsers,
  manageDepartments,
  managePositions,
  viewAuditLogs,
  broadcastAllHospital,
  createDepartmentRoom,
  createGroupChat,
  sendUrgentAlert,
  viewAllUsers,
  devicesView,
  devicesControl,
  devicesVipOverride,
  deviceGroupsManage,
  sessionsView,
  jobsManage,
  packagesManage,
  supportManage,
  itDutyManage,
  tasksManage,
  tasksWork,
  wallpaperManage,
  settingsManage,
}

extension AppPermissionX on AppPermission {
  String get wireValue => switch (this) {
    AppPermission.manageUsers => 'manage_users',
    AppPermission.manageDepartments => 'manage_departments',
    AppPermission.managePositions => 'manage_positions',
    AppPermission.viewAuditLogs => 'view_audit_logs',
    AppPermission.broadcastAllHospital => 'broadcast_all_hospital',
    AppPermission.createDepartmentRoom => 'create_department_room',
    AppPermission.createGroupChat => 'create_group_chat',
    AppPermission.sendUrgentAlert => 'send_urgent_alert',
    AppPermission.viewAllUsers => 'view_all_users',
    AppPermission.devicesView => 'devices:view',
    AppPermission.devicesControl => 'devices:control',
    AppPermission.devicesVipOverride => 'devices:vip_override',
    AppPermission.deviceGroupsManage => 'device_groups:manage',
    AppPermission.sessionsView => 'sessions:view',
    AppPermission.jobsManage => 'jobs:manage',
    AppPermission.packagesManage => 'packages:manage',
    AppPermission.supportManage => 'support:manage',
    AppPermission.itDutyManage => 'it_duty:manage',
    AppPermission.tasksManage => 'tasks:manage',
    AppPermission.tasksWork => 'tasks:work',
    AppPermission.wallpaperManage => 'wallpaper:manage',
    AppPermission.settingsManage => 'settings:manage',
  };

  String get label => switch (this) {
    AppPermission.manageUsers => 'Quản lý tài khoản nhân viên',
    AppPermission.manageDepartments => 'Quản lý Khoa / Phòng / Trung tâm',
    AppPermission.managePositions => 'Quản lý chức vụ & phân quyền',
    AppPermission.viewAuditLogs => 'Xem nhật ký kiểm toán (Audit Log)',
    AppPermission.broadcastAllHospital => 'Gửi thông báo toàn bệnh viện',
    AppPermission.createDepartmentRoom => 'Tạo phòng chat Khoa / Phòng',
    AppPermission.createGroupChat => 'Tạo nhóm hội chẩn / trao đổi',
    AppPermission.sendUrgentAlert => 'Gửi tin nhắn cảnh báo khẩn cấp',
    AppPermission.viewAllUsers => 'Xem toàn bộ nhân viên bệnh viện',
    AppPermission.devicesView => 'Xem danh sách máy trạm',
    AppPermission.devicesControl => 'Điều khiển máy trạm từ xa',
    AppPermission.devicesVipOverride => 'Điều khiển máy trạm VIP',
    AppPermission.deviceGroupsManage => 'Quản lý nhóm máy trạm',
    AppPermission.sessionsView => 'Xem phiên điều khiển đang hoạt động',
    AppPermission.jobsManage => 'Quản lý triển khai phần mềm',
    AppPermission.packagesManage => 'Quản lý gói cài đặt phần mềm',
    AppPermission.supportManage => 'Tiếp nhận & xử lý phiếu hỗ trợ CNTT',
    AppPermission.itDutyManage => 'Quản lý lịch trực CNTT & màn hình TV',
    AppPermission.tasksManage => 'Quản lý giao việc CNTT',
    AppPermission.tasksWork => 'Thực hiện nhiệm vụ CNTT',
    AppPermission.wallpaperManage => 'Quản lý hình nền máy trạm',
    AppPermission.settingsManage => 'Quản lý cấu hình hệ thống CNTT',
  };

  String get shortLabel => switch (this) {
    AppPermission.manageUsers => 'Quản lý NV',
    AppPermission.manageDepartments => 'Quản lý đơn vị',
    AppPermission.managePositions => 'Quản lý chức vụ',
    AppPermission.viewAuditLogs => 'Audit Log',
    AppPermission.broadcastAllHospital => 'TB toàn viện',
    AppPermission.createDepartmentRoom => 'Tạo phòng đơn vị',
    AppPermission.createGroupChat => 'Tạo nhóm',
    AppPermission.sendUrgentAlert => 'Gửi khẩn',
    AppPermission.viewAllUsers => 'Xem toàn viện',
    AppPermission.devicesView => 'Xem máy',
    AppPermission.devicesControl => 'Điều khiển',
    AppPermission.devicesVipOverride => 'Máy VIP',
    AppPermission.deviceGroupsManage => 'Nhóm máy',
    AppPermission.sessionsView => 'Phiên RC',
    AppPermission.jobsManage => 'Triển khai',
    AppPermission.packagesManage => 'Gói cài',
    AppPermission.supportManage => 'Hỗ trợ CNTT',
    AppPermission.itDutyManage => 'Lịch trực',
    AppPermission.tasksManage => 'Giao việc',
    AppPermission.tasksWork => 'Nhiệm vụ',
    AppPermission.wallpaperManage => 'Hình nền',
    AppPermission.settingsManage => 'Cấu hình IT',
  };

  static AppPermission? fromWire(String raw) => switch (raw) {
    'manage_users' => AppPermission.manageUsers,
    'manage_departments' => AppPermission.manageDepartments,
    'manage_positions' => AppPermission.managePositions,
    'view_audit_logs' => AppPermission.viewAuditLogs,
    'broadcast_all_hospital' => AppPermission.broadcastAllHospital,
    'create_department_room' => AppPermission.createDepartmentRoom,
    'create_group_chat' => AppPermission.createGroupChat,
    'send_urgent_alert' => AppPermission.sendUrgentAlert,
    'view_all_users' => AppPermission.viewAllUsers,
    'devices:view' => AppPermission.devicesView,
    'devices:control' => AppPermission.devicesControl,
    'devices:vip_override' => AppPermission.devicesVipOverride,
    'device_groups:manage' => AppPermission.deviceGroupsManage,
    'sessions:view' => AppPermission.sessionsView,
    'jobs:manage' => AppPermission.jobsManage,
    'packages:manage' => AppPermission.packagesManage,
    'support:manage' => AppPermission.supportManage,
    'it_duty:manage' => AppPermission.itDutyManage,
    'tasks:manage' => AppPermission.tasksManage,
    'tasks:work' => AppPermission.tasksWork,
    'wallpaper:manage' => AppPermission.wallpaperManage,
    'settings:manage' => AppPermission.settingsManage,
    _ => null,
  };
}

enum VisibilityScope {
  allHospital,
  departmentTree,
  sameDepartment,
  selectedDepartments,
}

extension VisibilityScopeX on VisibilityScope {
  String get wireValue => switch (this) {
    VisibilityScope.allHospital => 'all_hospital',
    VisibilityScope.departmentTree => 'department_tree',
    VisibilityScope.sameDepartment => 'same_department',
    VisibilityScope.selectedDepartments => 'selected_departments',
  };

  String get label => switch (this) {
    VisibilityScope.allHospital => 'Toàn bệnh viện',
    VisibilityScope.departmentTree => 'Đơn vị & cấp trực thuộc',
    VisibilityScope.sameDepartment => 'Chỉ cùng Khoa / Phòng / TT',
    VisibilityScope.selectedDepartments => 'Danh sách đơn vị được chọn',
  };

  static VisibilityScope fromWire(String raw) => switch (raw) {
    'all_hospital' => VisibilityScope.allHospital,
    'department_tree' => VisibilityScope.departmentTree,
    'selected_departments' => VisibilityScope.selectedDepartments,
    _ => VisibilityScope.sameDepartment,
  };
}

@freezed
abstract class StaffUser with _$StaffUser {
  const factory StaffUser({
    required String id,
    required String employeeCode,
    required String fullName,
    required String title,
    required String departmentId,
    required UserRole role,
    @Default(PresenceStatus.offline) PresenceStatus presence,
    String? positionId,
    @Default('') String positionName,
    @Default(0) int avatarVersion,
    @Default(<AppPermission>[]) List<AppPermission> permissions,
    @Default(VisibilityScope.sameDepartment)
    VisibilityScope effectiveVisibilityScope,
    @Default(<String>[]) List<String> visibleDepartmentIds,
  }) = _StaffUser;

  factory StaffUser.fromJson(Map<String, dynamic> json) =>
      _$StaffUserFromJson(json);
}

extension StaffUserAccessX on StaffUser {
  bool hasPermission(AppPermission perm) =>
      role == UserRole.admin || permissions.contains(perm);

  bool get canControlRemoteDevices =>
      role == UserRole.admin || hasPermission(AppPermission.devicesControl);

  bool get canViewDevices =>
      canControlRemoteDevices || hasPermission(AppPermission.devicesView);

  bool get canOpenAdminPortal =>
      role == UserRole.admin ||
      hasPermission(AppPermission.manageUsers) ||
      hasPermission(AppPermission.manageDepartments) ||
      hasPermission(AppPermission.managePositions) ||
      hasPermission(AppPermission.viewAuditLogs);
}
