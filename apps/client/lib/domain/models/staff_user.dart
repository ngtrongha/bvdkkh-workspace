import 'package:freezed_annotation/freezed_annotation.dart';

part 'staff_user.freezed.dart';
part 'staff_user.g.dart';

enum UserRole { admin, departmentHead, doctor, nurse, staff }

enum PresenceStatus { online, onDuty, busy, offline }

enum AppPermission {
  usersManage,
  usersManageAdmin,
  departmentsManage,
  positionsManage,
  auditView,
  directoryViewAll,
  chatBroadcastAll,
  chatCreateDeptRoom,
  chatCreateGroup,
  chatSendUrgent,
  dashboardView,
  devicesView,
  devicesControl,
  devicesVipOverride,
  devicesVipManage,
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
    AppPermission.usersManage => 'users:manage',
    AppPermission.usersManageAdmin => 'users:manage_admin',
    AppPermission.departmentsManage => 'departments:manage',
    AppPermission.positionsManage => 'positions:manage',
    AppPermission.auditView => 'audit:view',
    AppPermission.directoryViewAll => 'directory:view_all',
    AppPermission.chatBroadcastAll => 'chat:broadcast_all',
    AppPermission.chatCreateDeptRoom => 'chat:create_dept_room',
    AppPermission.chatCreateGroup => 'chat:create_group',
    AppPermission.chatSendUrgent => 'chat:send_urgent',
    AppPermission.dashboardView => 'dashboard:view',
    AppPermission.devicesView => 'devices:view',
    AppPermission.devicesControl => 'devices:control',
    AppPermission.devicesVipOverride => 'devices:vip_override',
    AppPermission.devicesVipManage => 'devices:vip_manage',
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
    AppPermission.usersManage => 'Quản lý tài khoản nhân viên',
    AppPermission.usersManageAdmin => 'Quản lý tài khoản Quản trị (Admin / Super Admin)',
    AppPermission.departmentsManage => 'Quản lý Khoa / Phòng / Trung tâm',
    AppPermission.positionsManage => 'Quản lý vai trò RBAC',
    AppPermission.auditView => 'Xem nhật ký kiểm toán (Audit Log)',
    AppPermission.directoryViewAll => 'Xem toàn bộ nhân viên bệnh viện',
    AppPermission.chatBroadcastAll => 'Gửi thông báo toàn bệnh viện',
    AppPermission.chatCreateDeptRoom => 'Tạo phòng chat Khoa / Phòng',
    AppPermission.chatCreateGroup => 'Tạo nhóm hội chẩn / trao đổi',
    AppPermission.chatSendUrgent => 'Gửi tin nhắn cảnh báo khẩn cấp',
    AppPermission.dashboardView => 'Xem tổng quan Dashboard CNTT',
    AppPermission.devicesView => 'Xem danh sách máy trạm',
    AppPermission.devicesControl => 'Điều khiển máy trạm từ xa',
    AppPermission.devicesVipOverride => 'Điều khiển máy trạm VIP',
    AppPermission.devicesVipManage => 'Quản lý cờ & allowlist máy VIP',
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
    AppPermission.usersManage => 'Quản lý NV',
    AppPermission.usersManageAdmin => 'QL Admin',
    AppPermission.departmentsManage => 'Quản lý đơn vị',
    AppPermission.positionsManage => 'Quản lý vai trò',
    AppPermission.auditView => 'Audit Log',
    AppPermission.directoryViewAll => 'Xem toàn viện',
    AppPermission.chatBroadcastAll => 'TB toàn viện',
    AppPermission.chatCreateDeptRoom => 'Tạo phòng đơn vị',
    AppPermission.chatCreateGroup => 'Tạo nhóm',
    AppPermission.chatSendUrgent => 'Gửi khẩn',
    AppPermission.dashboardView => 'Dashboard',
    AppPermission.devicesView => 'Xem máy',
    AppPermission.devicesControl => 'Điều khiển',
    AppPermission.devicesVipOverride => 'Vào VIP',
    AppPermission.devicesVipManage => 'QL VIP',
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

  static AppPermission? fromWire(String raw) => switch (raw.trim()) {
    'users:manage' || 'manage_users' => AppPermission.usersManage,
    'users:manage_admin' => AppPermission.usersManageAdmin,
    'departments:manage' || 'manage_departments' => AppPermission.departmentsManage,
    'positions:manage' || 'manage_positions' => AppPermission.positionsManage,
    'audit:view' || 'view_audit_logs' => AppPermission.auditView,
    'directory:view_all' || 'view_all_users' => AppPermission.directoryViewAll,
    'chat:broadcast_all' || 'broadcast_all_hospital' => AppPermission.chatBroadcastAll,
    'chat:create_dept_room' || 'create_department_room' => AppPermission.chatCreateDeptRoom,
    'chat:create_group' || 'create_group_chat' => AppPermission.chatCreateGroup,
    'chat:send_urgent' || 'send_urgent_alert' => AppPermission.chatSendUrgent,
    'dashboard:view' => AppPermission.dashboardView,
    'devices:view' => AppPermission.devicesView,
    'devices:control' => AppPermission.devicesControl,
    'devices:vip_override' => AppPermission.devicesVipOverride,
    'devices:vip_manage' => AppPermission.devicesVipManage,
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

  static VisibilityScope fromWire(String raw) => switch (raw.trim()) {
    'all_hospital' => VisibilityScope.allHospital,
    'department_tree' || 'department_subtree' => VisibilityScope.departmentTree,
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
    @Default('') String positionCode,
    @Default('') String positionName,
    @Default(100) int positionLevel,
    @Default(false) bool isSuperAdmin,
    @Default(false) bool totpEnabled,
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
  /// Strict role-only RBAC check (zero bypass via legacy `role`).
  bool hasPermission(AppPermission perm) => permissions.contains(perm);

  bool get canControlRemoteDevices => hasPermission(AppPermission.devicesControl);

  bool get canViewDevices =>
      canControlRemoteDevices || hasPermission(AppPermission.devicesView);

  bool get canCreateGroupChat => hasPermission(AppPermission.chatCreateGroup);

  bool get canCreateDepartmentRoom =>
      hasPermission(AppPermission.chatCreateDeptRoom);

  bool get canCreateAnyRoom => canCreateGroupChat || canCreateDepartmentRoom;

  bool get canSendUrgent => hasPermission(AppPermission.chatSendUrgent);

  bool get canManageRemoteSettings =>
      canControlRemoteDevices || hasPermission(AppPermission.settingsManage);

  bool get canOpenAdminPortal =>
      hasPermission(AppPermission.usersManage) ||
      hasPermission(AppPermission.departmentsManage) ||
      hasPermission(AppPermission.positionsManage) ||
      hasPermission(AppPermission.auditView) ||
      hasPermission(AppPermission.settingsManage) ||
      hasPermission(AppPermission.wallpaperManage) ||
      hasPermission(AppPermission.dashboardView) ||
      hasPermission(AppPermission.devicesView) ||
      hasPermission(AppPermission.devicesControl) ||
      hasPermission(AppPermission.deviceGroupsManage) ||
      hasPermission(AppPermission.sessionsView) ||
      hasPermission(AppPermission.supportManage) ||
      hasPermission(AppPermission.jobsManage) ||
      hasPermission(AppPermission.packagesManage) ||
      hasPermission(AppPermission.itDutyManage) ||
      hasPermission(AppPermission.tasksManage) ||
      hasPermission(AppPermission.tasksWork);
}
