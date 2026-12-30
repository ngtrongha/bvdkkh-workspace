import 'package:material_ui/material_ui.dart';

/// Single source of truth for all role-based feature permissions in the BVĐKKH - Remote Admin Portal.
class AppPermissions {
  AppPermissions._();

  // Wildcard permission (Admin / SuperAdmin has all permissions)
  static const String all = '*';

  // Devices & Groups module
  static const String devicesView = 'devices:view';
  static const String devicesControl = 'devices:control';
  static const String devicesVipOverride = 'devices:vip_override';
  static const String deviceGroupsManage = 'device_groups:manage';

  // Software & Job Deployment module
  static const String jobsManage = 'jobs:manage';
  static const String packagesManage = 'packages:manage';

  // IT Support module
  static const String supportManage = 'support:manage';
  static const String itDutyManage = 'it_duty:manage';
  static const String tasksWork = 'tasks:work';
  static const String tasksManage = 'tasks:manage';

  // Monitoring & Audit module
  static const String sessionsView = 'sessions:view';
  static const String auditView = 'audit:view';
  static const String dashboardView = 'dashboard:view';

  // Administration module
  static const String usersManage = 'users:manage';
  static const String settingsManage = 'settings:manage';

  /// Default permissions granted to standard technicians upon creation.
  static const List<String> defaultPermissions = [
    devicesView,
    devicesControl,
  ];

  /// Checks whether a given permission list satisfies [requiredPerm].
  static bool hasPermission(
    List<String> permissions,
    String requiredPerm, {
    bool isAdmin = false,
    bool isSuperAdmin = false,
    bool treatEmptyAsDefault = false,
  }) {
    if (isAdmin || isSuperAdmin) return true;
    if (permissions.contains(all)) return true;
    if (permissions.isEmpty) {
      return treatEmptyAsDefault && defaultPermissions.contains(requiredPerm);
    }
    if (permissions.contains(requiredPerm)) return true;
    final prefix = requiredPerm.split(':').first;
    return permissions.contains('$prefix:*');
  }

  /// Categorized definitions for rendering permission checkboxes in Admin forms.
  static const List<PermissionCategory> categories = [
    PermissionCategory(
      title: 'Quản lý Thiết bị & Máy trạm',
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
          description:
              'Điều khiển từ xa qua BVDKKH Workspace (Ed25519 JWT + E2EE)',
          icon: Icons.cast_connected_rounded,
        ),
        PermissionItem(
          key: devicesVipOverride,
          title: 'Vượt khóa Máy VIP (VIP Override)',
          description:
              'Cho phép kết nối tới máy trạm VIP được bảo vệ ngoài allowlist mặc định',
          icon: Icons.verified_user_rounded,
        ),
        PermissionItem(
          key: deviceGroupsManage,
          title: 'Quản lý Nhóm Thiết bị',
          description: 'Tạo nhóm, phân loại máy theo khoa phòng',
          icon: Icons.folder_shared_rounded,
        ),
      ],
    ),
    PermissionCategory(
      title: 'Triển khai Phần mềm & Lập lịch Job',
      items: [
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
      ],
    ),
    PermissionCategory(
      title: 'Hỗ trợ IT & Giám sát Hệ thống',
      items: [
        PermissionItem(
          key: supportManage,
          title: 'Tiếp nhận Hỗ trợ IT (Tickets)',
          description: 'Xử lý yêu cầu trợ giúp kỹ thuật máy tính từ các khoa phòng',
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
          key: sessionsView,
          title: 'Giám sát Phiên hoạt động',
          description: 'Theo dõi các kết nối remote đang diễn ra trong bệnh viện',
          icon: Icons.laptop_chromebook_rounded,
        ),
        PermissionItem(
          key: auditView,
          title: 'Nhật ký & Kiểm toán (Audit)',
          description: 'Tra cứu lịch sử kết nối, log điều khiển và gửi lệnh WOL',
          icon: Icons.shield_outlined,
        ),
        PermissionItem(
          key: dashboardView,
          title: 'Báo cáo Tổng quan Dashboard',
          description: 'Xem thống kê số lượng máy, sự cố và biểu đồ tổng hợp',
          icon: Icons.dashboard_rounded,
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
