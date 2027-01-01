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

String firstAllowedAdminRoute(UserInfo? userInfo) {
  if (userInfo == null) return '/login';
  bool hasPerm(String p) => userInfo.hasPermission(p);
  if (hasPerm(AppPermissions.dashboardView)) return '/dashboard';
  if (hasPerm(AppPermissions.devicesView) ||
      hasPerm(AppPermissions.devicesControl)) {
    return '/devices';
  }
  if (userInfo.canAccessTasks) return '/tasks';
  if (hasPerm(AppPermissions.itDutyManage)) return '/it-duty';
  if (hasPerm(AppPermissions.deviceGroupsManage)) return '/device-groups';
  if (hasPerm(AppPermissions.usersManage) ||
      hasPerm(AppPermissions.departmentsManage) ||
      hasPerm(AppPermissions.positionsManage)) {
    return '/users';
  }
  if (hasPerm(AppPermissions.packagesManage)) return '/packages';
  if (hasPerm(AppPermissions.jobsManage)) return '/jobs';
  if (hasPerm(AppPermissions.sessionsView)) return '/sessions';
  if (hasPerm(AppPermissions.auditView)) return '/audit';
  if (hasPerm(AppPermissions.settingsManage) ||
      hasPerm(AppPermissions.wallpaperManage)) {
    return '/settings';
  }
  return '/login';
}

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
    if (isLoggedIn && isGoingToLogin) {
      final target = firstAllowedAdminRoute(userInfo);
      return target == '/login' ? null : target;
    }
    if (isLoggedIn) {
      final loc = state.matchedLocation;
      bool hasPerm(String p) => userInfo?.hasPermission(p) ?? false;
      String? redirectIfDenied(bool allowed) {
        if (allowed) return null;
        final fallback = firstAllowedAdminRoute(userInfo);
        return fallback == loc ? '/login' : fallback;
      }

      if (loc == '/web-client') {
        return redirectIfDenied(hasPerm(AppPermissions.devicesControl));
      }
      if (loc == '/devices') {
        return redirectIfDenied(
          hasPerm(AppPermissions.devicesView) ||
              hasPerm(AppPermissions.devicesControl),
        );
      }
      if (loc == '/dashboard') {
        return redirectIfDenied(hasPerm(AppPermissions.dashboardView));
      }
      if (loc == '/support') {
        return redirectIfDenied(hasPerm(AppPermissions.supportManage));
      }
      if (loc == '/it-duty') {
        return redirectIfDenied(hasPerm(AppPermissions.itDutyManage));
      }
      if (loc == '/tasks') {
        return redirectIfDenied(userInfo?.canAccessTasks ?? false);
      }
      if (loc == '/device-groups') {
        return redirectIfDenied(hasPerm(AppPermissions.deviceGroupsManage));
      }
      if (loc == '/jobs') {
        return redirectIfDenied(hasPerm(AppPermissions.jobsManage));
      }
      if (loc == '/packages') {
        return redirectIfDenied(hasPerm(AppPermissions.packagesManage));
      }
      if (loc == '/sessions') {
        return redirectIfDenied(hasPerm(AppPermissions.sessionsView));
      }
      if (loc == '/audit') {
        return redirectIfDenied(hasPerm(AppPermissions.auditView));
      }
      if (loc == '/users') {
        return redirectIfDenied(
          hasPerm(AppPermissions.usersManage) ||
              hasPerm(AppPermissions.departmentsManage) ||
              hasPerm(AppPermissions.positionsManage),
        );
      }
      if (loc == '/settings') {
        return redirectIfDenied(
          hasPerm(AppPermissions.settingsManage) ||
              hasPerm(AppPermissions.wallpaperManage),
        );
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
                canConfigure: auth is AuthAuthenticated &&
                    auth.userInfo.hasPermission(AppPermissions.itDutyManage),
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
