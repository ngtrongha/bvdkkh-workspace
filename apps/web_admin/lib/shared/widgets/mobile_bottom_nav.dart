import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../core/responsive/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';

import '../../core/security/app_permissions.dart';
import '../../features/auth/presentation/bloc/auth_bloc.dart';

/// Bottom navigation for phones and tablets.
///
/// Desktop uses the persistent sidebar instead. Destinations are filtered
/// according to the user's granular permissions; everything else stays reachable
/// through the "More" item, which opens the full drawer.
class MobileBottomNav extends StatelessWidget {
  final String currentRoute;
  final VoidCallback onOpenDrawer;

  const MobileBottomNav({
    super.key,
    required this.currentRoute,
    required this.onOpenDrawer,
  });

  List<_NavDestination> _getDestinations(BuildContext context) {
    final authState = context.watch<AuthBloc>().state;
    final userInfo = authState is AuthAuthenticated ? authState.userInfo : null;
    bool hasPerm(String p) => userInfo?.hasPermission(p) ?? false;

    final hasDevices = hasPerm(AppPermissions.devicesView) ||
        hasPerm(AppPermissions.devicesControl);
    final hasUsersSection = hasPerm(AppPermissions.usersManage) ||
        hasPerm(AppPermissions.departmentsManage) ||
        hasPerm(AppPermissions.positionsManage);
    final hasSettingsSection = hasPerm(AppPermissions.settingsManage) ||
        hasPerm(AppPermissions.wallpaperManage);

    return [
      if (hasPerm(AppPermissions.dashboardView))
        const _NavDestination(
            '/dashboard', Icons.dashboard_rounded, 'Tổng quan'),
      if (userInfo?.canAccessTasks ?? false)
        const _NavDestination('/tasks', Icons.assignment_rounded, 'Công việc'),
      if (hasDevices)
        const _NavDestination('/devices', Icons.devices_rounded, 'Thiết bị'),
      if (hasPerm(AppPermissions.jobsManage))
        const _NavDestination('/jobs', Icons.schedule_send_rounded, 'Lập lịch'),
      if (hasPerm(AppPermissions.packagesManage) &&
          !hasPerm(AppPermissions.jobsManage))
        const _NavDestination(
            '/packages', Icons.inventory_2_rounded, 'Phần mềm'),
      if (hasUsersSection)
        const _NavDestination('/users', Icons.people_alt_rounded, 'Người dùng'),
      if (hasSettingsSection)
        const _NavDestination('/settings', Icons.settings_rounded, 'Cấu hình'),
    ];
  }

  int _getSelectedIndex(List<_NavDestination> destinations) {
    var index = -1;
    for (var i = 0; i < destinations.length; i++) {
      final path = destinations[i].path;
      if (currentRoute == path ||
          currentRoute.startsWith('$path/') ||
          (path == '/tasks' && currentRoute == '/support')) {
        index = i;
      }
    }
    return index;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final destinations = _getDestinations(context).take(4).toList();
    final selected = _getSelectedIndex(destinations);

    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: NavigationBarTheme(
        data: NavigationBarThemeData(
          backgroundColor: colors.surfaceDark,
          indicatorColor: colors.surfaceContainerHigh,
          indicatorShape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
          ),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          height: 64,
          labelTextStyle: WidgetStateProperty.resolveWith((states) {
            final isSelected = states.contains(WidgetState.selected);
            return TextStyle(
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w500 : FontWeight.w400,
              color: isSelected ? colors.textPrimary : colors.textSecondary,
            );
          }),
          iconTheme: WidgetStateProperty.resolveWith((states) {
            final isSelected = states.contains(WidgetState.selected);
            return IconThemeData(
              size: 20,
              color: isSelected ? colors.primary : colors.textMuted,
            );
          }),
        ),
        child: NavigationBar(
          selectedIndex: selected < 0 ? destinations.length : selected,
          onDestinationSelected: (index) {
            if (index == destinations.length) {
              onOpenDrawer();
              return;
            }
            final path = destinations[index].path;
            if (path != currentRoute) context.go(path);
          },
          destinations: [
            for (final d in destinations)
              NavigationDestination(
                icon: Icon(d.icon),
                selectedIcon: Icon(d.icon),
                label: d.label,
              ),
            const NavigationDestination(
              icon: Icon(Icons.more_horiz_rounded),
              label: 'Thêm',
            ),
          ],
        ),
      ),
    );
  }
}

class _NavDestination {
  final String path;
  final IconData icon;
  final String label;

  const _NavDestination(this.path, this.icon, this.label);
}

/// True when the viewport should use the mobile shell (drawer + bottom nav).
bool useMobileShell(BuildContext context) => context.isCompact;
