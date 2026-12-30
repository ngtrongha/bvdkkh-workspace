import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../features/audit/presentation/pages/audit_page.dart';
import '../../features/auth/presentation/pages/login_page.dart';
import '../../features/dashboard/presentation/pages/dashboard_page.dart';
import '../../features/deployment/presentation/pages/jobs_page.dart';
import '../../features/deployment/presentation/pages/packages_page.dart';
import '../../features/device_groups/presentation/pages/device_groups_page.dart';
import '../../features/devices/presentation/pages/devices_page.dart';
import '../../features/sessions/presentation/pages/sessions_page.dart';
import '../../features/settings/presentation/pages/settings_page.dart';
import '../../features/users/presentation/pages/users_page.dart';
import '../../features/remote/presentation/pages/remote_desktop_page.dart';
import '../../features/support/presentation/pages/it_duty_page.dart';
import '../../features/support/presentation/pages/support_tickets_page.dart';
import '../../features/tasks/presentation/pages/tasks_page.dart';
import '../../shared/widgets/admin_scaffold.dart';

import '../di/injection.dart';
import '../../features/auth/data/models/login_model.dart';
import '../../features/auth/data/repositories/auth_repository.dart';
import '../../features/auth/presentation/bloc/auth_bloc.dart';

import '../security/app_permissions.dart';

class GoRouterRefreshStream extends ChangeNotifier {
  GoRouterRefreshStream(Stream<dynamic> stream) {
    _subscription = stream
        .asBroadcastStream()
        .listen((_) => notifyListeners());
  }

  late final StreamSubscription<dynamic> _subscription;

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}

final GlobalKey<NavigatorState> _rootNavigatorKey = GlobalKey<NavigatorState>();
final GlobalKey<NavigatorState> _shellNavigatorKey =
    GlobalKey<NavigatorState>();

final appRouter = GoRouter(
  navigatorKey: _rootNavigatorKey,
  initialLocation: '/login',
  refreshListenable: GoRouterRefreshStream(
    getIt<AuthBloc>().stream.map((state) => state is AuthAuthenticated).distinct(),
  ),
  redirect: (context, state) async {
    final authBloc = getIt<AuthBloc>();
    final authRepo = getIt<AuthRepository>();

    final bool isLoggedIn;
    UserInfo? userInfo;
    if (authBloc.state is AuthAuthenticated) {
      isLoggedIn = true;
      userInfo = (authBloc.state as AuthAuthenticated).userInfo;
    } else if (authBloc.state is AuthUnauthenticated) {
      isLoggedIn = false;
    } else {
      isLoggedIn = await authRepo.isAuthenticated();
      if (isLoggedIn) {
        userInfo = await authRepo.getUserInfo();
      }
    }

    final isGoingToLogin = state.matchedLocation == '/login';

    if (!isLoggedIn && !isGoingToLogin) {
      return '/login';
    }
    final isAdmin = userInfo?.isAdmin ?? false;
    if (isLoggedIn && isGoingToLogin) {
      if (isAdmin || (userInfo?.hasPermission(AppPermissions.dashboardView) ?? false)) {
        return '/dashboard';
      }
      return '/devices';
    }
    if (isLoggedIn && !isAdmin) {
      final loc = state.matchedLocation;
      if (loc == '/web-client') {
        if (!(userInfo?.hasPermission(AppPermissions.devicesControl) ?? false)) {
          return '/devices';
        }
        return null;
      }
      if (loc == '/devices') {
        if (userInfo?.hasPermission(AppPermissions.devicesView) ?? false) {
          return null;
        }
        if (userInfo?.hasPermission(AppPermissions.dashboardView) ?? false) {
          return '/dashboard';
        }
        if (userInfo?.canAccessTasks ?? false) {
          return '/tasks';
        }
        if (userInfo?.hasPermission(AppPermissions.jobsManage) ?? false) {
          return '/jobs';
        }
        if (userInfo?.hasPermission(AppPermissions.packagesManage) ?? false) {
          return '/packages';
        }
        return null;
      }
      if (loc == '/dashboard' && !(userInfo?.hasPermission(AppPermissions.dashboardView) ?? false)) {
        return '/devices';
      }
      if (loc == '/support' && !(userInfo?.hasPermission(AppPermissions.supportManage) ?? false)) {
        return '/devices';
      }
      if (loc == '/it-duty' && !(userInfo?.hasPermission(AppPermissions.itDutyManage) ?? false)) {
        return '/devices';
      }
      if (loc == '/tasks' && !(userInfo?.canAccessTasks ?? false)) {
        return '/devices';
      }
      if (loc == '/device-groups' && !(userInfo?.hasPermission(AppPermissions.deviceGroupsManage) ?? false)) {
        return '/devices';
      }
      if (loc == '/jobs' && !(userInfo?.hasPermission(AppPermissions.jobsManage) ?? false)) {
        return '/devices';
      }
      if (loc == '/packages' && !(userInfo?.hasPermission(AppPermissions.packagesManage) ?? false)) {
        return '/devices';
      }
      if (loc == '/sessions' && !(userInfo?.hasPermission(AppPermissions.sessionsView) ?? false)) {
        return '/devices';
      }
      if (loc == '/audit' && !(userInfo?.hasPermission(AppPermissions.auditView) ?? false)) {
        return '/devices';
      }
      if (loc == '/users' && !(userInfo?.hasPermission(AppPermissions.usersManage) ?? false)) {
        return '/devices';
      }
      if (loc == '/settings' && !(userInfo?.hasPermission(AppPermissions.settingsManage) ?? false)) {
        return '/devices';
      }
    }
    return null;
  },
  routes: [
    GoRoute(
      path: '/login',
      builder: (context, state) => const LoginPage(),
    ),
    GoRoute(
      path: '/web-client',
      builder: (context, state) {
        final peer = state.uri.queryParameters['peer'];
        return RemoteDesktopPage(peerId: peer);
      },
    ),
    ShellRoute(
      navigatorKey: _shellNavigatorKey,
      builder: (context, state, child) {
        return AdminScaffold(
          currentRoute: state.uri.toString(),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: '/dashboard',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: DashboardPage()),
        ),
        GoRoute(
          path: '/support',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: SupportTicketsPage()),
        ),
        GoRoute(
          path: '/it-duty',
          pageBuilder: (context, state) => NoTransitionPage(
            child: BlocBuilder<AuthBloc, AuthState>(
              builder: (context, auth) => ItDutyPage(
                canConfigure: auth is AuthAuthenticated && auth.userInfo.isAdmin,
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/tasks',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: TasksPage()),
        ),
        GoRoute(
          path: '/devices',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: DevicesPage()),
        ),
        GoRoute(
          path: '/device-groups',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: DeviceGroupsPage()),
        ),
        GoRoute(
          path: '/users',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: UsersPage()),
        ),
        GoRoute(
          path: '/packages',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: PackagesPage()),
        ),
        GoRoute(
          path: '/jobs',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: JobsPage()),
        ),
        GoRoute(
          path: '/sessions',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: SessionsPage()),
        ),
        GoRoute(
          path: '/audit',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: AuditPage()),
        ),
        GoRoute(
          path: '/settings',
          pageBuilder: (context, state) =>
              const NoTransitionPage(child: SettingsPage()),
        ),
      ],
    ),
  ],
);
