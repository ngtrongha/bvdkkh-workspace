import 'package:material_ui/material_ui.dart';

/// Single source of truth for all 25 canonical RBAC permissions in BVDKKH Workspace.
/// Uses strictly `domain:action` keys with zero wildcard (`*`) or role-flag bypasses.
class AppPermissions {
  AppPermissions._();

  // Administration & Organization
  static const String usersManage = 'users:manage';
  static const String usersManageAdmin = 'users:manage_admin';
  static const String departmentsManage = 'departments:manage';
  static const String positionsManage = 'positions:manage';
  static const String auditView = 'audit:view';
  static const String settingsManage = 'settings:manage';

  // Directory & Messaging
  static const String directoryViewAll = 'directory:view_all';
  static const String chatBroadcastAll = 'chat:broadcast_all';
  static const String chatCreateDeptRoom = 'chat:create_dept_room';
  static const String chatCreateGroup = 'chat:create_group';
  static const String chatSendUrgent = 'chat:send_urgent';

  // Devices & Remote Control
  static const String devicesView = 'devices:view';
  static const String devicesControl = 'devices:control';
  static const String devicesVipOverride = 'devices:vip_override';
  static const String devicesVipManage = 'devices:vip_manage';
  static const String deviceGroupsManage = 'device_groups:manage';
  static const String sessionsView = 'sessions:view';

  // IT Operations
  static const String dashboardView = 'dashboard:view';
  static const String jobsManage = 'jobs:manage';
  static const String packagesManage = 'packages:manage';
  static const String supportManage = 'support:manage';
  static const String itDutyManage = 'it_duty:manage';
  static const String tasksWork = 'tasks:work';
  static const String tasksManage = 'tasks:manage';
  static const String wallpaperManage = 'wallpaper:manage';

  static const Map<String, String> _legacyAliases = {
    'manage_users': usersManage,
    'manage_departments': departmentsManage,
    'manage_positions': positionsManage,
    'view_audit_logs': auditView,
    'view_all_users': directoryViewAll,
    'broadcast_all_hospital': chatBroadcastAll,
    'create_department_room': chatCreateDeptRoom,
    'create_group_chat': chatCreateGroup,
    'send_urgent_alert': chatSendUrgent,
  };

  /// Normalizes a legacy snake_case permission key to its canonical `domain:action` key.
  static String normalize(String raw) {
    final trimmed = raw.trim();
    return _legacyAliases[trimmed] ?? trimmed;
  }

  /// Strict role-only permission check (fail-closed, zero bypasses).
  static bool hasPermission(
    List<String> permissions,
    String requiredPerm, {
    bool isAdmin = false,
    bool isSuperAdmin = false,
    bool treatEmptyAsDefault = false,
  }) {
    final target = normalize(requiredPerm);
    for (final perm in permissions) {
      if (normalize(perm) == target) return true;
    }
    return false;
  }

  /// Categorized definitions for rendering permissions in the Positions RBAC tab.
  static const List<PermissionCategory> categories = [
    PermissionCategory(
      title: 'Quản trị & Tổ chức',
      items: [
        PermissionItem(
          key: usersManage,
          title: 'Quản lý tài khoản nhân viên',
          description: 'Tạo, sửa, khóa và thu hồi phiên các tài khoản cấp thấp hơn',
          icon: Icons.people_alt_rounded,
        ),
        PermissionItem(
          key: usersManageAdmin,
          title: 'Quản lý tài khoản Quản trị (Admin / Super Admin)',
          description: 'Quyền đặc biệt gán, sửa, xóa vai trò quản trị và tài khoản cấp cao',
          icon: Icons.admin_panel_settings_rounded,
        ),
        PermissionItem(
          key: departmentsManage,
          title: 'Quản lý khoa / phòng',
          description: 'Thêm, sửa, sắp xếp cơ cấu tổ chức bệnh viện',
          icon: Icons.apartment_rounded,
        ),
        PermissionItem(
          key: positionsManage,
          title: 'Quản lý vai trò RBAC',
          description: 'Thiết lập bộ quyền cho từng chức vụ/vai trò',
          icon: Icons.badge_rounded,
        ),
        PermissionItem(
          key: auditView,
          title: 'Nhật ký & Kiểm toán (Audit)',
          description: 'Tra cứu lịch sử kết nối, điều khiển và kiểm tra hash-chain',
          icon: Icons.shield_outlined,
        ),
        PermissionItem(
          key: settingsManage,
          title: 'Cấu hình hệ thống',
          description: 'Cấu hình tham số vận hành máy chủ nội bộ',
          icon: Icons.settings_rounded,
        ),
      ],
    ),
    PermissionCategory(
      title: 'Danh bạ & Giao tiếp',
      items: [
        PermissionItem(
          key: directoryViewAll,
          title: 'Xem toàn bộ danh bạ',
          description: 'Hiển thị nhân viên của toàn bệnh viện',
          icon: Icons.contacts_rounded,
        ),
        PermissionItem(
          key: chatBroadcastAll,
          title: 'Gửi thông báo toàn viện',
          description: 'Phát tin trong kênh Thông báo toàn viện',
          icon: Icons.campaign_rounded,
        ),
        PermissionItem(
          key: chatCreateDeptRoom,
          title: 'Tạo phòng chat khoa / phòng',
          description: 'Tạo phòng trao đổi chính thức cho đơn vị',
          icon: Icons.meeting_room_rounded,
        ),
        PermissionItem(
          key: chatCreateGroup,
          title: 'Tạo nhóm chat',
          description: 'Tạo nhóm trao đổi / hội chẩn nội bộ',
          icon: Icons.group_add_rounded,
        ),
        PermissionItem(
          key: chatSendUrgent,
          title: 'Gửi cảnh báo khẩn',
          description: 'Đánh dấu tin nhắn cảnh báo khẩn cấp',
          icon: Icons.priority_high_rounded,
        ),
      ],
    ),
    PermissionCategory(
      title: 'Remote & Máy trạm',
      items: [
        PermissionItem(
          key: devicesView,
          title: 'Xem Danh sách Thiết bị',
          description: 'Xem danh sách máy trạm bệnh viện và trạng thái online/offline',
          icon: Icons.devices_rounded,
        ),
        PermissionItem(
          key: devicesControl,
          title: 'Điều khiển Máy trạm',
          description: 'Điều khiển từ xa qua BVDKKH Workspace (Ed25519 JWT + E2EE)',
          icon: Icons.cast_connected_rounded,
        ),
        PermissionItem(
          key: devicesVipOverride,
          title: 'Vào máy VIP (VIP Override)',
          description: 'Kết nối tới máy trạm VIP mà không cần nằm trong allowlist riêng',
          icon: Icons.verified_user_rounded,
        ),
        PermissionItem(
          key: devicesVipManage,
          title: 'Quản lý cờ & allowlist máy VIP',
          description: 'Bật/tắt chế độ VIP và cấp danh sách kỹ thuật viên được phép truy cập',
          icon: Icons.security_rounded,
        ),
        PermissionItem(
          key: deviceGroupsManage,
          title: 'Quản lý Nhóm Thiết bị',
          description: 'Tạo nhóm, phân loại máy trạm theo khoa phòng',
          icon: Icons.folder_shared_rounded,
        ),
        PermissionItem(
          key: sessionsView,
          title: 'Giám sát Phiên hoạt động',
          description: 'Theo dõi các kết nối remote đang diễn ra',
          icon: Icons.laptop_chromebook_rounded,
        ),
      ],
    ),
    PermissionCategory(
      title: 'Vận hành CNTT',
      items: [
        PermissionItem(
          key: dashboardView,
          title: 'Báo cáo Tổng quan Dashboard',
          description: 'Xem thống kê số lượng máy, sự cố và biểu đồ tổng hợp',
          icon: Icons.dashboard_rounded,
        ),
        PermissionItem(
          key: jobsManage,
          title: 'Quản lý Lập lịch Job',
          description: 'Tạo job cài đặt, gửi lệnh script và theo dõi tiến độ thực thi',
          icon: Icons.schedule_send_rounded,
        ),
        PermissionItem(
          key: packagesManage,
          title: 'Quản lý Kho Phần mềm',
          description: 'Tải lên bộ cài đặt .exe, .msi vào kho phần mềm',
          icon: Icons.inventory_2_rounded,
        ),
        PermissionItem(
          key: supportManage,
          title: 'Tiếp nhận Hỗ trợ IT (Tickets)',
          description: 'Xử lý yêu cầu trợ giúp kỹ thuật từ các khoa phòng',
          icon: Icons.headset_mic_rounded,
        ),
        PermissionItem(
          key: itDutyManage,
          title: 'Phân lịch trực IT',
          description: 'Xem, thêm, sửa và xóa ca trực IT',
          icon: Icons.calendar_month_rounded,
        ),
        PermissionItem(
          key: tasksWork,
          title: 'Thực hiện công việc',
          description: 'Xem việc được giao và nhận việc từ hàng chờ',
          icon: Icons.task_alt_rounded,
        ),
        PermissionItem(
          key: tasksManage,
          title: 'Quản lý công việc',
          description: 'Tạo, giao và xem toàn bộ công việc thủ công',
          icon: Icons.assignment_rounded,
        ),
        PermissionItem(
          key: wallpaperManage,
          title: 'Quản lý hình nền máy trạm',
          description: 'Cập nhật hình nền thông tin đồng bộ trên các máy trạm',
          icon: Icons.wallpaper_rounded,
        ),
      ],
    ),
  ];
}

class PermissionItem {
  final String key;
  final String title;
  final String description;
  final IconData icon;

  const PermissionItem({
    required this.key,
    required this.title,
    required this.description,
    required this.icon,
  });
}

class PermissionCategory {
  final String title;
  final List<PermissionItem> items;

  const PermissionCategory({
    required this.title,
    required this.items,
  });
}
