// Copyright (c) 2026 Nguyễn Trọng Hà. All rights reserved.
// Project: BVĐKKH - Remote
// Author: Nguyễn Trọng Hà
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_permissions.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/models/login_model.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/models/device_model.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/repositories/device_repository.dart';
import 'package:bvdkkh_workspace_admin/features/devices/presentation/widgets/connect_option_dialog.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/models/support_ticket_model.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/widgets/ticket_detail_dialog.dart';

class _TestAuthBloc extends AuthBloc {
  _TestAuthBloc(AuthState initial) : super(AuthRepository(DioClient())) {
    emit(initial);
  }
}

class _FakeDeviceRepository extends DeviceRepository {
  _FakeDeviceRepository({
    this.denied = false,
    this.throwError = false,
  }) : super(DioClient());

  final bool denied;
  final bool throwError;

  @override
  Future<Map<String, dynamic>> requestSessionToken(
    String deviceCode, {
    String mode = 'desktop',
  }) async {
    if (throwError) {
      throw StateError('session token unavailable');
    }
    if (denied) {
      return {
        'denied': true,
        'status_code': 403,
        'message': 'Denied',
        'session_token': null,
      };
    }
    return {
      'denied': false,
      'session_id': 'sess-1',
      'session_token': 'tok-1',
      'relay_token': 'tok-1',
      'target_device_code': deviceCode,
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/url_launcher');
  final launches = <MethodCall>[];

  setUp(() {
    launches.clear();
    if (getIt.isRegistered<DeviceRepository>()) {
      getIt.unregister<DeviceRepository>();
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'canLaunch') return false;
      launches.add(call);
      return true;
    });
  });

  tearDown(() {
    if (getIt.isRegistered<DeviceRepository>()) {
      getIt.unregister<DeviceRepository>();
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('device button launches the native scheme with a clean ID',
      (tester) async {
    getIt.registerSingleton<DeviceRepository>(_FakeDeviceRepository());
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(BlocProvider<AuthBloc>.value(
      value: _TestAuthBloc(AuthAuthenticated(
        userInfo: const UserInfo(
          userId: 2,
          userName: 'tech',
          isAdmin: false,
          roles: [],
          buttons: [],
          permissions: [AppPermissions.devicesView, AppPermissions.devicesControl],
        ),
      )),
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(0.4)),
          child: child!,
        ),
        home: Scaffold(
          body: ConnectOptionDialog(
            device: DeviceModel.fromJson({
              'device_code': '123 456 789',
              'hostname': 'PC-01',
              'is_online': true,
            }),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('Mở ứng dụng'));
    await tester.pump();
    expect(launches, hasLength(1));
    expect(launches.single.arguments['url'], 'bvdkkh://123456789');
    expect(
        Uri.parse(launches.single.arguments['url'] as String)
            .queryParameters
            .containsKey('password'),
        isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
      'view-only or unauthenticated user cannot launch native control scheme',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(BlocProvider<AuthBloc>.value(
      value: _TestAuthBloc(AuthAuthenticated(
        userInfo: const UserInfo(
          userId: 3,
          userName: 'viewer',
          isAdmin: false,
          roles: [],
          buttons: [],
          permissions: [AppPermissions.devicesView],
        ),
      )),
      child: MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(0.4)),
          child: child!,
        ),
        home: Scaffold(
          body: ConnectOptionDialog(
            device: DeviceModel.fromJson({
              'device_code': '123 456 789',
              'hostname': 'PC-01',
              'is_online': true,
            }),
          ),
        ),
      ),
    ));
    expect(find.text('Mở ứng dụng'), findsNothing);
    expect(launches, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets(
      'device button fails closed when session token is denied, throws, or repo is missing',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<void> pumpDialog() async {
      await tester.pumpWidget(BlocProvider<AuthBloc>.value(
        value: _TestAuthBloc(AuthAuthenticated(
          userInfo: const UserInfo(
            userId: 2,
            userName: 'tech',
            isAdmin: false,
            roles: [],
            buttons: [],
            permissions: [
              AppPermissions.devicesView,
              AppPermissions.devicesControl,
            ],
          ),
        )),
        child: MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(0.4)),
            child: child!,
          ),
          home: Scaffold(
            body: ConnectOptionDialog(
              device: DeviceModel.fromJson({
                'device_code': '123 456 789',
                'hostname': 'PC-01',
                'is_online': true,
              }),
            ),
          ),
        ),
      ));
    }

    // 1. Missing DeviceRepository in DI
    await pumpDialog();
    await tester.tap(find.text('Mở ứng dụng'));
    await tester.pump();
    expect(launches, isEmpty);

    // 2. Denied session token (403)
    getIt.registerSingleton<DeviceRepository>(
      _FakeDeviceRepository(denied: true),
    );
    await tester.tap(find.text('Mở ứng dụng'));
    await tester.pump();
    expect(launches, isEmpty);

    // 3. Repository throws error
    getIt.unregister<DeviceRepository>();
    getIt.registerSingleton<DeviceRepository>(
      _FakeDeviceRepository(throwError: true),
    );
    await tester.tap(find.text('Mở ứng dụng'));
    await tester.pump();
    expect(launches, isEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('ticket launches directly even when canLaunch returns false',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data:
            MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(0.4)),
        child: child!,
      ),
      home: Scaffold(
        body: TicketDetailDialog(
          ticket: SupportTicketModel.fromJson({
            'id': 1,
            'device_id': '123 456 789',
            'hostname': 'PC-01',
          }),
        ),
      ),
    ));
    await tester.tap(find.text('Mở Client App'));
    await tester.pump();
    expect(launches, hasLength(1));
    expect(launches.single.arguments['url'], 'bvdkkh://123456789');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
