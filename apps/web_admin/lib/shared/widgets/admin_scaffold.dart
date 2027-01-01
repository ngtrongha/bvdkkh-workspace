// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà

import '../../features/support/presentation/widgets/support_notification_panel.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../core/di/injection.dart';
import '../../core/responsive/responsive.dart';
import '../../core/security/app_permissions.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/theme_cubit.dart';
import '../../features/auth/data/models/login_model.dart';
import '../../features/auth/presentation/bloc/auth_bloc.dart';
import '../../features/remote/data/models/floating_session_model.dart';
import '../../features/remote/data/services/floating_session_manager.dart';
import '../../features/remote/presentation/widgets/floating_remote_window.dart';
import '../../features/remote/presentation/widgets/floating_session_dock.dart';
import '../../features/remote/presentation/widgets/quick_connect_dialog.dart';
import '../../features/support/presentation/support_ticket_manager.dart';
import 'mobile_bottom_nav.dart';
import 'api_connection_badge.dart';

class AdminScaffold extends StatefulWidget {
  final Widget child;
  final String currentRoute;

  const AdminScaffold({
    super.key,
    required this.child,
    required this.currentRoute,
  });

  @override
  State<AdminScaffold> createState() => _AdminScaffoldState();
}

class _AdminScaffoldState extends State<AdminScaffold> {
  bool _isSidebarCollapsed = false;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  void _openWebClient() {
    QuickConnectDialog.show(context);
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isDesktop = context.isDesktop;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final authState = context.watch<AuthBloc>().state;
    final userInfo = authState is AuthAuthenticated ? authState.userInfo : null;

    return BlocListener<AuthBloc, AuthState>(
      listener: (context, state) {
        if (state is AuthUnauthenticated) {
          context.go('/login');
        }
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: colors.background,
        drawer: !isDesktop ? _buildDrawer(colors, userInfo) : null,
        bottomNavigationBar: isDesktop
            ? null
            : MobileBottomNav(
                currentRoute: widget.currentRoute,
                onOpenDrawer: () => _scaffoldKey.currentState?.openDrawer(),
              ),
        appBar: isDesktop
            ? _buildDesktopAppBar(colors, isDark, userInfo)
            : _buildMobileAppBar(colors, userInfo),
        body: ListenableBuilder(
          listenable: getIt<FloatingSessionManager>(),
          builder: (context, _) {
            final manager = getIt<FloatingSessionManager>();
            final sessions = List<FloatingSessionModel>.from(manager.sessions)
              ..sort((a, b) => a.zIndex.compareTo(b.zIndex));

            return Stack(
              children: [
                Row(
                  children: [
                    if (isDesktop) _buildSidebar(colors, userInfo),
                    Expanded(
                      child: Container(
                        color: colors.background,
                        child: isDesktop
                            ? Center(
                                child: ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 1560),
                                  child: widget.child,
                                ),
                              )
                            : widget.child,
                      ),
                    ),
                  ],
                ),
                // Floating Remote Desktop Windows
                for (final session in sessions)
                  FloatingRemoteWindow(
                    key: ValueKey(session.sessionId),
                    session: session,
                  ),
                // Bottom-right Dock showing all active & minimized sessions.
                // Lifted above the mobile bottom navigation bar.
                if (manager.activeSessionCount > 0)
                  Positioned(
                    bottom: isDesktop ? 12 : 76,
                    right: 12,
                    child: const FloatingSessionDock(),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Desktop app bar. Unchanged from the pre-responsive build.
  PreferredSizeWidget _buildDesktopAppBar(
      AppColorPalette colors, bool isDark, UserInfo? userInfo) {
    final isAdmin = userInfo?.isAdmin ?? false;
    final hasControlPerm =
        userInfo?.hasPermission(AppPermissions.devicesControl) ?? false;
    final hasSupportPerm =
        userInfo?.hasPermission(AppPermissions.supportManage) ?? false;
    final hasSettingsPerm =
        (userInfo?.hasPermission(AppPermissions.settingsManage) ?? false) ||
        (userInfo?.hasPermission(AppPermissions.wallpaperManage) ?? false);
    return AppBar(
      toolbarHeight: 56,
      backgroundColor: colors.surfaceDark,
      elevation: 0,
      scrolledUnderElevation: 0,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(color: colors.border, height: 1),
      ),
      leading: IconButton(
        tooltip: _isSidebarCollapsed ? 'Mở rộng menu' : 'Thu gọn menu',
        icon: Icon(
          _isSidebarCollapsed ? Icons.menu_rounded : Icons.menu_open_rounded,
          color: colors.textSecondary,
          size: 18,
        ),
        onPressed: () =>
            setState(() => _isSidebarCollapsed = !_isSidebarCollapsed),
      ),
      title: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              border: Border.all(
                color: colors.border,
                width: 1,
              ),
            ),
            child: ClipOval(
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Image.asset(
                  'assets/images/logo.jpg',
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => Icon(
                    Icons.local_hospital_rounded,
                    color: colors.primary,
                    size: 18,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'BVDKKH Workspace Admin',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                ),
              ),
              Text(
                'Điều phối CNTT nội viện (LAN)',
                style: TextStyle(
                  color: colors.textMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
          const SizedBox(width: 16),
          const ApiConnectionBadge(),
        ],
      ),
      actions: [
        if (hasSupportPerm) const SupportNotificationPanel(),
        // Support Ticket Notification Bell
        if (hasSupportPerm)
          ListenableBuilder(
            listenable: getIt<SupportTicketManager>(),
            builder: (context, _) {
              final openCount = getIt<SupportTicketManager>().openCount;
              return Stack(
                alignment: Alignment.center,
                children: [
                  IconButton(
                    tooltip: openCount > 0
                        ? 'Có $openCount yêu cầu hỗ trợ mới'
                        : 'Yêu cầu hỗ trợ',
                    icon: Icon(
                      openCount > 0
                          ? Icons.notifications_active_rounded
                          : Icons.notifications_none_rounded,
                      color: openCount > 0
                          ? colors.danger
                          : colors.textSecondary,
                      size: 18,
                    ),
                    onPressed: () => context.go('/tasks'),
                  ),
                  if (openCount > 0)
                    Positioned(
                      top: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 1),
                        decoration: BoxDecoration(
                          color: colors.danger,
                          borderRadius:
                              BorderRadius.circular(AppDesignTokens.radiusTag),
                          border:
                              Border.all(color: colors.surfaceDark, width: 1),
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 16,
                          minHeight: 16,
                        ),
                        child: Text(
                          openCount > 99 ? '99+' : '$openCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w500,
                            fontFeatures: AppDesignTokens.tabular,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        const SizedBox(width: 4),

        // Theme Toggle Button (Light / Dark)
        IconButton(
          tooltip: isDark ? 'Chế độ Sáng' : 'Chế độ Tối',
          icon: AnimatedSwitcher(
            duration: AppDesignTokens.fast,
            child: isDark
                ? Icon(
                    Icons.light_mode_rounded,
                    key: const ValueKey('light'),
                    color: colors.textSecondary,
                    size: 18,
                  )
                : Icon(
                    Icons.dark_mode_rounded,
                    key: const ValueKey('dark'),
                    color: colors.textSecondary,
                    size: 18,
                  ),
          ),
          onPressed: () => context.read<ThemeCubit>().toggleTheme(),
        ),
        const SizedBox(width: 8),

        // Open Web Client Button
        if (hasControlPerm)
          OutlinedButton.icon(
            icon: Icon(Icons.cast_connected_rounded,
                size: 16, color: colors.textSecondary),
            label: const Text('Web Client'),
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.textPrimary,
              side: BorderSide(color: colors.border),
              backgroundColor: colors.surfaceContainerHigh,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius:
                    BorderRadius.circular(AppDesignTokens.radiusControl),
              ),
              textStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            onPressed: _openWebClient,
          ),
        if (hasControlPerm) const SizedBox(width: 12),

        // User Profile & Menu
        BlocBuilder<AuthBloc, AuthState>(
          builder: (context, state) {
            final username =
                state is AuthAuthenticated ? state.userInfo.userName : 'Admin';
            final isSuperAdmin =
                state is AuthAuthenticated && state.userInfo.isSuperAdmin;
            return PopupMenuButton<String>(
              color: colors.surface,
              offset: const Offset(0, 44),
              shape: RoundedRectangleBorder(
                borderRadius:
                    BorderRadius.circular(AppDesignTokens.radiusCard),
                side: BorderSide(color: colors.border),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 14,
                      backgroundColor: colors.surfaceContainerHigh,
                      child: Text(
                        username.isNotEmpty ? username[0].toUpperCase() : 'A',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w500,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      username,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: colors.textMuted,
                      size: 16,
                    ),
                  ],
                ),
              ),
              onSelected: (val) {
                if (val == 'settings') {
                  context.go('/settings');
                } else if (val == 'logout') {
                  context.read<AuthBloc>().add(AuthLogoutRequested());
                }
              },
              itemBuilder: (ctx) => [
                PopupMenuItem(
                  value: 'profile',
                  enabled: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        username,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        userInfo?.department.trim().isNotEmpty == true
                            ? userInfo!.department.trim()
                            : (isSuperAdmin
                                ? 'Quản trị viên cấp cao'
                                : (isAdmin
                                    ? 'Quản trị viên CNTT'
                                    : 'Tài khoản người dùng')),
                        style: TextStyle(
                          color:
                              isSuperAdmin ? colors.danger : colors.textMuted,
                          fontWeight: isSuperAdmin
                              ? FontWeight.w600
                              : FontWeight.normal,
                          fontSize: 11,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Divider(color: colors.border, height: 1),
                    ],
                  ),
                ),
                if (hasSettingsPerm)
                  PopupMenuItem(
                    value: 'settings',
                    child: Row(
                      children: [
                        Icon(Icons.tune_rounded,
                            size: 18, color: colors.textSecondary),
                        const SizedBox(width: 10),
                        Text('Cài đặt hệ thống',
                            style: TextStyle(
                                color: colors.textPrimary, fontSize: 13)),
                      ],
                    ),
                  ),
                const PopupMenuItem(
                  value: 'logout',
                  child: Row(
                    children: [
                      Icon(Icons.logout_rounded,
                          size: 18, color: AppColors.danger),
                      SizedBox(width: 10),
                      Text('Đăng xuất',
                          style:
                              TextStyle(color: AppColors.danger, fontSize: 13)),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(width: 16),
      ],
    );
  }

  /// Mobile app bar. Collapses the desktop actions into icons plus an
  /// overflow menu so the title never overflows on a 320-430px viewport.
  PreferredSizeWidget _buildMobileAppBar(
      AppColorPalette colors, UserInfo? userInfo) {
    final isAdmin = userInfo?.isAdmin ?? false;
    final hasControlPerm =
        userInfo?.hasPermission(AppPermissions.devicesControl) ?? false;
    final hasSupportPerm =
        userInfo?.hasPermission(AppPermissions.supportManage) ?? false;
    final hasSettingsPerm =
        (userInfo?.hasPermission(AppPermissions.settingsManage) ?? false) ||
        (userInfo?.hasPermission(AppPermissions.wallpaperManage) ?? false);
    return AppBar(
      backgroundColor: colors.surfaceDark,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 0,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(28),
        child: Container(
          height: 28,
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: colors.border))),
          child: const ApiConnectionBadge(),
        ),
      ),
      title: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: colors.surface,
              border: Border.all(
                color: colors.border,
                width: 1,
              ),
            ),
            child: ClipOval(
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Image.asset(
                  'assets/images/logo.jpg',
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => Icon(
                    Icons.local_hospital_rounded,
                    color: colors.primary,
                    size: 16,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'BVDKKH Workspace Admin',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w600,
                letterSpacing: 0,
              ),
            ),
          ),
        ],
      ),
      actions: [
        if (hasSupportPerm) const SupportNotificationPanel(),
        // Support ticket bell
        if (hasSupportPerm)
          ListenableBuilder(
            listenable: getIt<SupportTicketManager>(),
            builder: (context, _) {
              final openCount = getIt<SupportTicketManager>().openCount;
              return Stack(
                alignment: Alignment.center,
                children: [
                  IconButton(
                    tooltip: 'Yêu cầu hỗ trợ',
                    icon: Icon(
                      openCount > 0
                          ? Icons.notifications_active_rounded
                          : Icons.notifications_none_rounded,
                      color: openCount > 0
                          ? AppColors.danger
                          : colors.textSecondary,
                      size: 20,
                    ),
                    onPressed: () => context.go('/tasks'),
                  ),
                  if (openCount > 0)
                    Positioned(
                      top: 8,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        decoration: BoxDecoration(
                          color: colors.danger,
                          borderRadius:
                              BorderRadius.circular(AppDesignTokens.radiusTag),
                          border:
                              Border.all(color: colors.surfaceDark, width: 1),
                        ),
                        constraints:
                            const BoxConstraints(minWidth: 16, minHeight: 16),
                        child: Text(
                          openCount > 99 ? '99+' : '$openCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w500,
                            fontFeatures: AppDesignTokens.tabular,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),

        // Overflow menu: theme, web client, account
        BlocBuilder<AuthBloc, AuthState>(
          builder: (context, state) {
            final username =
                state is AuthAuthenticated ? state.userInfo.userName : 'Admin';
            final isSuperAdmin =
                state is AuthAuthenticated && state.userInfo.isSuperAdmin;

            return PopupMenuButton<String>(
              tooltip: 'Menu',
              color: colors.surface,
              shape: RoundedRectangleBorder(
                borderRadius:
                    BorderRadius.circular(AppDesignTokens.radiusCard),
                side: BorderSide(color: colors.border),
              ),
              icon: Icon(
                Icons.more_vert_rounded,
                color: colors.textSecondary,
                size: 20,
              ),
              onSelected: (val) {
                switch (val) {
                  case 'theme':
                    context.read<ThemeCubit>().toggleTheme();
                  case 'webclient':
                    _openWebClient();
                  case 'settings':
                    context.go('/settings');
                  case 'logout':
                    context.read<AuthBloc>().add(AuthLogoutRequested());
                }
              },
              itemBuilder: (ctx) => [
                PopupMenuItem(
                  value: 'profile',
                  enabled: false,
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 14,
                        backgroundColor: colors.surfaceContainerHigh,
                        child: Text(
                          username.isNotEmpty ? username[0].toUpperCase() : 'A',
                          style: TextStyle(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w500,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              username,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.textPrimary,
                                fontWeight: FontWeight.w500,
                                fontSize: 13,
                              ),
                            ),
                            Text(
                              isSuperAdmin
                                  ? 'Super Admin'
                                  : (isAdmin ? 'Quản trị viên' : 'Người dùng'),
                              style: TextStyle(
                                color: isSuperAdmin
                                    ? colors.danger
                                    : colors.textMuted,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  value: 'theme',
                  child: Row(
                    children: [
                      Icon(
                        Theme.of(context).brightness == Brightness.dark
                            ? Icons.light_mode_rounded
                            : Icons.dark_mode_rounded,
                        size: 18,
                        color: colors.textSecondary,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        Theme.of(context).brightness == Brightness.dark
                            ? 'Chế độ Sáng'
                            : 'Chế độ Tối',
                        style:
                            TextStyle(color: colors.textPrimary, fontSize: 13),
                      ),
                    ],
                  ),
                ),
                if (hasControlPerm)
                  PopupMenuItem(
                    value: 'webclient',
                    child: Row(
                      children: [
                        Icon(Icons.cast_connected_rounded,
                            size: 18, color: colors.primary),
                        const SizedBox(width: 10),
                        Text('Web Client',
                            style:
                                TextStyle(color: colors.primary, fontSize: 13)),
                      ],
                    ),
                  ),
                if (hasSettingsPerm)
                  PopupMenuItem(
                    value: 'settings',
                    child: Row(
                      children: [
                        Icon(Icons.tune_rounded,
                            size: 18, color: colors.textSecondary),
                        const SizedBox(width: 10),
                        Text('Cài đặt hệ thống',
                            style: TextStyle(
                                color: colors.textPrimary, fontSize: 13)),
                      ],
                    ),
                  ),
                const PopupMenuDivider(),
                const PopupMenuItem(
                  value: 'logout',
                  child: Row(
                    children: [
                      Icon(Icons.logout_rounded,
                          size: 18, color: AppColors.danger),
                      SizedBox(width: 10),
                      Text('Đăng xuất',
                          style:
                              TextStyle(color: AppColors.danger, fontSize: 13)),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(width: 4),
      ],
    );
  }

  Widget _buildSidebar(AppColorPalette colors, UserInfo? userInfo) {
    final width = _isSidebarCollapsed ? 64.0 : 240.0;
    bool hasPerm(String p) => userInfo?.hasPermission(p) ?? false;

    final hasOperations = hasPerm(AppPermissions.dashboardView) ||
        hasPerm(AppPermissions.itDutyManage) ||
        (userInfo?.canAccessTasks ?? false);
    final hasDevices = hasPerm(AppPermissions.devicesView) ||
        hasPerm(AppPermissions.devicesControl);
    final hasUsersSection = hasPerm(AppPermissions.usersManage) ||
        hasPerm(AppPermissions.departmentsManage) ||
        hasPerm(AppPermissions.positionsManage);
    final hasManagement =
        hasPerm(AppPermissions.deviceGroupsManage) || hasUsersSection;
    final hasAssets = hasDevices || hasManagement;
    final hasDeployment = hasPerm(AppPermissions.packagesManage) ||
        hasPerm(AppPermissions.jobsManage);
    final hasSettingsSection = hasPerm(AppPermissions.settingsManage) ||
        hasPerm(AppPermissions.wallpaperManage);
    final hasMonitoring = hasPerm(AppPermissions.sessionsView) ||
        hasPerm(AppPermissions.auditView) ||
        hasSettingsSection;

    return AnimatedContainer(
      duration: AppDesignTokens.medium,
      curve: AppDesignTokens.easeOut,
      width: width,
      decoration: BoxDecoration(
        color: colors.surfaceDark,
        border: Border(right: BorderSide(color: colors.border, width: 1)),
      ),
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 12),
        children: [
          if (hasOperations) _buildSectionLabel(colors, 'Điều phối', first: true),
          if (hasPerm(AppPermissions.dashboardView))
            _buildNavItem(
                colors, Icons.dashboard_rounded, 'Tổng quan', '/dashboard'),
          if (hasPerm(AppPermissions.itDutyManage))
            _buildNavItem(colors, Icons.calendar_month_rounded, 'Lịch trực IT',
                '/it-duty'),
          if (userInfo?.canAccessTasks ?? false)
            hasPerm(AppPermissions.supportManage)
                ? ListenableBuilder(
                    listenable: getIt<SupportTicketManager>(),
                    builder: (context, _) => _buildNavItem(
                      colors,
                      Icons.assignment_rounded,
                      'Công việc',
                      '/tasks',
                      badgeCount: getIt<SupportTicketManager>().openCount,
                    ),
                  )
                : _buildNavItem(
                    colors, Icons.assignment_rounded, 'Công việc', '/tasks'),
          if (hasAssets) ...[
            _buildSectionLabel(colors, 'Tài sản', first: !hasOperations),
            if (hasDevices)
              _buildNavItem(
                  colors, Icons.devices_rounded, 'Thiết bị', '/devices'),
            if (hasPerm(AppPermissions.deviceGroupsManage))
              _buildNavItem(colors, Icons.folder_shared_rounded,
                  'Nhóm thiết bị', '/device-groups'),
            if (hasUsersSection)
              _buildNavItem(
                  colors, Icons.people_alt_rounded, 'Người dùng', '/users'),
          ],
          if (hasDeployment) ...[
            _buildSectionLabel(colors, 'Triển khai'),
            if (hasPerm(AppPermissions.packagesManage))
              _buildNavItem(
                  colors, Icons.inventory_2_rounded, 'Kho phần mềm', '/packages'),
            if (hasPerm(AppPermissions.jobsManage))
              _buildNavItem(
                  colors, Icons.schedule_send_rounded, 'Lập lịch Job', '/jobs'),
          ],
          if (hasMonitoring) ...[
            _buildSectionLabel(colors, 'Hệ thống'),
            if (hasPerm(AppPermissions.sessionsView))
              _buildNavItem(colors, Icons.laptop_chromebook_rounded,
                  'Phiên đang chạy', '/sessions'),
            if (hasPerm(AppPermissions.auditView))
              _buildNavItem(
                  colors, Icons.shield_rounded, 'Nhật ký & Kiểm toán', '/audit'),
            if (hasSettingsSection)
              _buildNavItem(
                  colors, Icons.settings_rounded, 'Cấu hình Server', '/settings'),
          ],
        ],
      ),
    );
  }

  Widget _buildSectionLabel(
    AppColorPalette colors,
    String label, {
    bool first = false,
  }) {
    if (_isSidebarCollapsed) {
      return first
          ? const SizedBox.shrink()
          : Divider(
              color: colors.border,
              height: 16,
              indent: 12,
              endIndent: 12,
            );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(20, first ? 4 : 20, 12, 8),
      child: Text(
        label,
        style: TextStyle(
          color: colors.textMuted,
          fontSize: 12,
          fontWeight: FontWeight.w400,
        ),
      ),
    );
  }

  Widget _buildDrawer(AppColorPalette colors, UserInfo? userInfo) {
    final isAdmin = userInfo?.isAdmin ?? false;
    bool hasPerm(String p) => userInfo?.hasPermission(p) ?? false;

    return Drawer(
      backgroundColor: colors.surfaceDark,
      child: ListView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    border: Border.all(
                      color: colors.border,
                      width: 1,
                    ),
                  ),
                  child: ClipOval(
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Image.asset(
                        'assets/images/logo.jpg',
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) => Icon(
                          Icons.local_hospital_rounded,
                          color: colors.primary,
                          size: 18,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'BVDKKH Workspace Admin',
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        userInfo?.department.trim().isNotEmpty == true
                            ? userInfo!.department.trim()
                            : (isAdmin ? 'Quản trị hệ thống' : 'Nhân viên'),
                        style: TextStyle(
                          color: colors.textMuted,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(color: colors.border),
          if (hasPerm(AppPermissions.dashboardView))
            _buildNavItem(
                colors, Icons.dashboard_rounded, 'Tổng quan', '/dashboard',
                isDrawer: true),
          if (hasPerm(AppPermissions.itDutyManage))
            _buildNavItem(colors, Icons.calendar_month_rounded, 'Lịch trực IT',
                '/it-duty',
                isDrawer: true),
          if (userInfo?.canAccessTasks ?? false)
            hasPerm(AppPermissions.supportManage)
                ? ListenableBuilder(
                    listenable: getIt<SupportTicketManager>(),
                    builder: (context, _) => _buildNavItem(
                      colors,
                      Icons.assignment_rounded,
                      'Công việc',
                      '/tasks',
                      isDrawer: true,
                      badgeCount: getIt<SupportTicketManager>().openCount,
                    ),
                  )
                : _buildNavItem(
                    colors, Icons.assignment_rounded, 'Công việc', '/tasks',
                    isDrawer: true),
          if (hasPerm(AppPermissions.devicesView) ||
              hasPerm(AppPermissions.devicesControl))
            _buildNavItem(colors, Icons.devices_rounded, 'Thiết bị', '/devices',
                isDrawer: true),
          if (hasPerm(AppPermissions.deviceGroupsManage))
            _buildNavItem(colors, Icons.folder_shared_rounded, 'Nhóm thiết bị',
                '/device-groups',
                isDrawer: true),
          if (hasPerm(AppPermissions.usersManage) ||
              hasPerm(AppPermissions.departmentsManage) ||
              hasPerm(AppPermissions.positionsManage))
            _buildNavItem(
                colors, Icons.people_alt_rounded, 'Người dùng', '/users',
                isDrawer: true),
          if (hasPerm(AppPermissions.packagesManage))
            _buildNavItem(
                colors, Icons.inventory_2_rounded, 'Kho phần mềm', '/packages',
                isDrawer: true),
          if (hasPerm(AppPermissions.jobsManage))
            _buildNavItem(
                colors, Icons.schedule_send_rounded, 'Lập lịch Job', '/jobs',
                isDrawer: true),
          if (hasPerm(AppPermissions.sessionsView))
            _buildNavItem(colors, Icons.laptop_chromebook_rounded,
                'Phiên đang chạy', '/sessions',
                isDrawer: true),
          if (hasPerm(AppPermissions.auditView))
            _buildNavItem(
                colors, Icons.shield_rounded, 'Nhật ký & Kiểm toán', '/audit',
                isDrawer: true),
          if (hasPerm(AppPermissions.settingsManage) ||
              hasPerm(AppPermissions.wallpaperManage))
            _buildNavItem(
                colors, Icons.settings_rounded, 'Cấu hình Server', '/settings',
                isDrawer: true),
        ],
      ),
    );
  }

  Widget _buildNavItem(
    AppColorPalette colors,
    IconData icon,
    String title,
    String route, {
    bool isDrawer = false,
    int badgeCount = 0,
  }) {
    final isSelected = widget.currentRoute == route ||
        (route == '/tasks' && widget.currentRoute == '/support');

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
          hoverColor: colors.surfaceContainerHigh,
          onTap: () {
            if (isDrawer) Navigator.of(context).pop();
            context.go(route);
          },
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: isSelected
                  ? colors.surfaceContainerHigh
                  : Colors.transparent,
              borderRadius:
                  BorderRadius.circular(AppDesignTokens.radiusControl),
              border: isSelected ? Border.all(color: colors.border) : null,
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 20,
                  child: Center(
                    child: Icon(
                      icon,
                      size: 18,
                      color: isSelected ? colors.primary : colors.textMuted,
                    ),
                  ),
                ),
                if (!_isSidebarCollapsed || isDrawer) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: TextStyle(
                        color: isSelected
                            ? colors.textPrimary
                            : colors.textSecondary,
                        fontWeight:
                            isSelected ? FontWeight.w500 : FontWeight.w400,
                        fontSize: 14,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (badgeCount > 0)
                    Text(
                      badgeCount > 99 ? '99+' : '$badgeCount',
                      style: AppDesignTokens.mono(
                        colors.danger,
                        size: 12,
                        weight: FontWeight.w500,
                      ),
                    ),
                ] else if (badgeCount > 0) ...[
                  const SizedBox(width: 4),
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: colors.danger,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
