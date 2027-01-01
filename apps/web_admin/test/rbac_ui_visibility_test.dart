import 'dart:convert';
import 'dart:typed_data';

import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/auth_interceptor.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/router/app_router.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_permissions.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/core/theme/theme_cubit.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/models/login_model.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/remote/data/services/floating_session_manager.dart';
import 'package:bvdkkh_workspace_admin/features/settings/presentation/pages/settings_page.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/repositories/support_ticket_repository.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/support_ticket_manager.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/widgets/support_notification_panel.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/repositories/user_repository.dart';
import 'package:bvdkkh_workspace_admin/features/users/presentation/pages/users_page.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/admin_scaffold.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart' as fm;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support_notification_panel_test.dart' show PanelRepository;
import 'users_page_test.dart' show FakeUserRepository;

class _FakeAuthBloc extends AuthBloc {
  _FakeAuthBloc(UserInfo user) : super(AuthRepository(DioClient())) {
    emit(AuthAuthenticated(userInfo: user));
  }
}

class _SettingsAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode({'data': <String, dynamic>{}}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('firstAllowedAdminRoute respects granular permissions and fails closed to /login', () {
    expect(firstAllowedAdminRoute(null), '/login');
    expect(
      firstAllowedAdminRoute(const UserInfo(
        userId: 1,
        userName: 'empty',
        isAdmin: true,
        roles: [],
        buttons: [],
        permissions: [],
      )),
      '/login',
    );
    expect(
      firstAllowedAdminRoute(const UserInfo(
        userId: 2,
        userName: 'wall',
        isAdmin: false,
        roles: [],
        buttons: [],
        permissions: [AppPermissions.wallpaperManage],
      )),
      '/settings',
    );
    expect(
      firstAllowedAdminRoute(const UserInfo(
        userId: 3,
        userName: 'dept',
        isAdmin: false,
        roles: [],
        buttons: [],
        permissions: [AppPermissions.departmentsManage],
      )),
      '/users',
    );
    expect(
      firstAllowedAdminRoute(const UserInfo(
        userId: 4,
        userName: 'dash',
        isAdmin: false,
        roles: [],
        buttons: [],
        permissions: [AppPermissions.dashboardView],
      )),
      '/dashboard',
    );
  });

  testWidgets('AdminScaffold hides unpermitted nav items and SupportNotificationPanel even when isAdmin is true',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final support = PanelRepository();
    final tickets = SupportTicketManager(support);
    final sessions = FloatingSessionManager();
    final auth = _FakeAuthBloc(const UserInfo(
      userId: 9,
      userName: 'restricted_admin',
      isAdmin: true,
      roles: [],
      buttons: [],
      permissions: [AppPermissions.wallpaperManage],
    ));
    getIt.registerSingleton<SupportTicketRepository>(support);
    getIt.registerSingleton<SupportTicketManager>(tickets);
    getIt.registerSingleton<FloatingSessionManager>(sessions);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      tickets.dispose();
      sessions.dispose();
      await auth.close();
      await getIt.reset();
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<AuthBloc>.value(value: auth),
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          localizationsDelegates: const [
            fm.DefaultMaterialLocalizations.delegate,
            fm.DefaultWidgetsLocalizations.delegate,
          ],
          home: const AdminScaffold(
            currentRoute: '/settings',
            child: SizedBox.shrink(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SupportNotificationPanel), findsNothing);
    expect(find.text('Web Client'), findsNothing);
    expect(find.text('Thiết bị'), findsNothing);
    expect(find.text('Tài sản'), findsNothing);
    expect(find.text('Người dùng'), findsNothing);
    expect(find.text('Cấu hình Server'), findsOneWidget);
  });

  testWidgets('UsersPage shows only departments tab for departmentsManage-only user',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    getIt.registerSingleton<UserRepository>(FakeUserRepository());
    final auth = _FakeAuthBloc(const UserInfo(
      userId: 10,
      userName: 'dept_mgr',
      isAdmin: false,
      roles: [],
      buttons: [],
      permissions: [AppPermissions.departmentsManage],
    ));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await auth.close();
      await getIt.reset();
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<AuthBloc>.value(value: auth),
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          localizationsDelegates: const [
            fm.DefaultMaterialLocalizations.delegate,
            fm.DefaultWidgetsLocalizations.delegate,
          ],
          home: const UsersPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Khoa / Phòng'), findsOneWidget);
    expect(find.text('Tài khoản'), findsNothing);
    expect(find.text('Chức vụ RBAC'), findsNothing);
    expect(find.text('Nhập CSV'), findsNothing);
  });

  testWidgets('SettingsPage hides infra/security cards for wallpaperManage-only user',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final client = DioClient(
      baseUrl: 'https://backend.example',
      interceptor: AuthInterceptor(initialToken: 'test'),
    );
    client.dio.httpClientAdapter = _SettingsAdapter();
    getIt.registerSingleton<DioClient>(client);
    final auth = _FakeAuthBloc(const UserInfo(
      userId: 11,
      userName: 'wall_only',
      isAdmin: false,
      roles: [],
      buttons: [],
      permissions: [AppPermissions.wallpaperManage],
    ));
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      await auth.close();
      await getIt.reset();
    });

    await tester.pumpWidget(
      MultiBlocProvider(
        providers: [
          BlocProvider<AuthBloc>.value(value: auth),
          BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          localizationsDelegates: const [
            fm.DefaultMaterialLocalizations.delegate,
            fm.DefaultWidgetsLocalizations.delegate,
          ],
          home: const SettingsPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Cơ sở Dữ liệu (PostgreSQL 17)'), findsNothing);
    expect(find.text('Bộ nhớ Đệm & Trạng thái Phân tán (Valkey)'), findsNothing);
    expect(find.text('Lưu trữ Đối tượng (MinIO)'), findsNothing);
    expect(find.text('Công cụ Định vị Tọa độ Trực quan'), findsOneWidget);
  });
}
