import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_permissions.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/models/login_model.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/mobile_bottom_nav.dart';

class _AuthBloc extends AuthBloc {
  _AuthBloc(UserInfo user) : super(AuthRepository(DioClient())) {
    emit(AuthAuthenticated(userInfo: user));
  }
}

const _admin = UserInfo(
  userId: 1,
  userName: 'admin',
  positionCode: 'SUPER_ADMIN',
  positionLevel: 0,
  isSuperAdmin: true,
  isAdmin: true,
  roles: [],
  buttons: [],
  permissions: [
    AppPermissions.dashboardView,
    AppPermissions.tasksManage,
    AppPermissions.devicesView,
    AppPermissions.jobsManage,
    AppPermissions.usersManage,
    AppPermissions.settingsManage,
  ],
);

Future<void> _mount(
  WidgetTester tester, {
  UserInfo user = _admin,
  String route = '/devices',
  VoidCallback? onOpenDrawer,
}) async {
  tester.view.physicalSize = const Size(320, 568);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final auth = _AuthBloc(user);
  addTearDown(auth.close);
  final router = GoRouter(
    initialLocation: route,
    routes: [
      for (final path in [
        '/dashboard',
        '/devices',
        '/jobs',
        '/users',
        '/tasks',
        '/support',
      ])
        GoRoute(
          path: path,
          builder: (context, state) => Scaffold(
            body: Text(path),
            bottomNavigationBar: MobileBottomNav(
              currentRoute: state.uri.path,
              onOpenDrawer: onOpenDrawer ?? () {},
            ),
          ),
        ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(BlocProvider<AuthBloc>.value(
    value: auth,
    child: MaterialApp.router(routerConfig: router),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('admin navigation has five usable destinations at 320px',
      (tester) async {
    var opened = false;
    await _mount(tester, onOpenDrawer: () => opened = true);
    expect(find.byType(NavigationDestination), findsNWidgets(5));
    for (final element in find.byType(NavigationDestination).evaluate()) {
      expect(tester.getSize(find.byWidget(element.widget)).width,
          greaterThanOrEqualTo(48));
    }
    await tester.tap(find.text('Công việc'));
    await tester.pumpAndSettle();
    expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        1);
    await tester.tap(find.text('Thêm'));
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final route in ['/users']) {
    testWidgets('$route selects More instead of an unrelated tab',
        (tester) async {
      await _mount(tester, route: route);
      expect(
        tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
        4,
      );
    });
  }

  testWidgets('/tasks selects the combined work destination', (tester) async {
    await _mount(tester, route: '/tasks');
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
  });

  testWidgets('legacy support route selects the combined work destination',
      (tester) async {
    await _mount(tester, route: '/support');
    expect(
      tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex,
      1,
    );
  });

  testWidgets('restricted staff see only permitted primary destinations',
      (tester) async {
    await _mount(tester,
        user: const UserInfo(
          userId: 3,
          userName: 'staff',
          isAdmin: false,
          roles: [],
          buttons: [],
          permissions: [AppPermissions.supportManage],
        ));
    expect(find.text('Tổng quan'), findsNothing);
    expect(find.text('Thiết bị'), findsNothing);
    expect(find.text('Lập lịch'), findsNothing);
    expect(find.text('Người dùng'), findsNothing);
    expect(find.byType(NavigationDestination), findsNWidgets(2));
    expect(find.text('Công việc'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
