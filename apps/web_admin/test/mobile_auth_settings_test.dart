import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart' as fm;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/network/auth_interceptor.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_permissions.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/core/theme/theme_cubit.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/models/login_model.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/pages/login_page.dart';
import 'package:bvdkkh_workspace_admin/features/settings/presentation/pages/settings_page.dart';

class LoginRepository extends AuthRepository {
  LoginRepository() : super(DioClient(baseUrl: 'https://172.16.3.28'));

  @override
  Future<bool> isAuthenticated() async => false;
}

class _SettingsAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? stream,
      Future<void>? cancelFuture) async {
    if (options.uri.path == '/api/wallpaper/image') {
      return ResponseBody.fromBytes(
          base64Decode(
              'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+a4WQAAAAASUVORK5CYII='),
          200);
    }
    return ResponseBody.fromString(
        jsonEncode({'data': <String, dynamic>{}}), 200,
        headers: {
          Headers.contentTypeHeader: ['application/json']
        });
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() async {
    final font = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter-Variable.ttf'));
    await font.load();
  });

  for (final (width, scale) in [(320.0, 1.0), (390.0, 1.0), (320.0, 1.3)]) {
    testWidgets('settings and wallpaper editor fit $width px at scale $scale',
        (tester) async {
      tester.view.physicalSize = Size(width, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = DioClient(
          baseUrl: 'https://backend.example',
          interceptor: AuthInterceptor(initialToken: 'test'));
      client.dio.httpClientAdapter = _SettingsAdapter();
      getIt.registerSingleton<DioClient>(client);
      addTearDown(getIt.reset);
      final authBloc = AuthBloc(LoginRepository())
        ..emit(AuthAuthenticated(
          userInfo: UserInfo(
            userId: 1,
            userName: 'admin',
            isAdmin: true,
            roles: [],
            buttons: [],
            permissions: [
              AppPermissions.settingsManage,
              AppPermissions.wallpaperManage,
            ],
          ),
        ));
      addTearDown(authBloc.close);
      await tester.pumpWidget(MultiBlocProvider(
        providers: [
          BlocProvider(create: (_) => ThemeCubit()),
          BlocProvider<AuthBloc>.value(value: authBloc),
        ],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          localizationsDelegates: const [
            fm.DefaultMaterialLocalizations.delegate,
            fm.DefaultWidgetsLocalizations.delegate,
          ],
          home: const SettingsPage(),
        ),
      ));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final positioner = find.text('Công cụ Định vị Tọa độ Trực quan');
      await tester.ensureVisible(positioner);
      await tester.tap(positioner);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(Image).last).width, greaterThan(0));
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Lưu & Áp dụng Toàn viện'));
      expect(
          find.text('Lưu & Áp dụng Toàn viện').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Đóng'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    });
  }

  testWidgets('login stays below header with a mobile keyboard',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    addTearDown(tester.view.reset);
    final bloc = AuthBloc(LoginRepository());
    addTearDown(bloc.close);
    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider<AuthBloc>.value(value: bloc),
        BlocProvider(create: (_) => ThemeCubit()),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        localizationsDelegates: const [
          fm.DefaultMaterialLocalizations.delegate,
          fm.DefaultWidgetsLocalizations.delegate,
        ],
        home: const LoginPage(),
      ),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final toggle = find.byTooltip('Chuyển sang Chế độ Tối');
    expect(toggle.hitTestable(), findsOneWidget);
    final login = find.text('Đăng nhập Hệ thống');
    await tester.ensureVisible(login);
    expect(login.hitTestable(), findsOneWidget);
  });
}
