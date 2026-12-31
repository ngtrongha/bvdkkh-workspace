import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart' as fm;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:bvdkkh_workspace_admin/core/network/api_endpoint_interceptor.dart';
import 'package:bvdkkh_workspace_admin/core/network/auth_interceptor.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_permissions.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/repositories/device_repository.dart';
import 'package:bvdkkh_workspace_admin/features/devices/presentation/widgets/user_device_binding_card.dart';

class _MemoryAdapter implements HttpClientAdapter {
  _MemoryAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('AuthRepository uses Ed25519 JWT login, refresh rotation, and logout',
      () async {
    final seen = <String>[];
    String? lastAuthHeader;
    var failFirstMe = true;
    final interceptor = AuthInterceptor(
      onRefreshOverride: (_) async {
        seen.add('REFRESH');
        return 'rotated-access-jwt';
      },
    );
    final client = DioClient(
      baseUrl: internalApiOrigin,
      interceptor: interceptor,
    );
    Map<String, dynamic>? loginPayload;
    client.dio.httpClientAdapter = _MemoryAdapter((options) async {
      seen.add('${options.method} ${options.path}');
      lastAuthHeader = options.headers['Authorization']?.toString();
      if (options.path == '/api/v1/auth/login') {
        loginPayload = Map<String, dynamic>.from(options.data as Map);
        return ResponseBody.fromString(
          jsonEncode({
            'access_token': 'initial-access-jwt',
            'refresh_token': 'initial-refresh-tok',
            'user_id': '11111111-1111-4111-8111-111111111111',
            'employee_code': 'ADMIN01',
            'full_name': 'Quan tri vien',
            'role': 'admin',
            'position_code': 'ADMIN_IT',
            'position_level': 10,
            'permissions': ['users:manage', 'dashboard:view'],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json']
          },
        );
      }
      if (options.path == '/api/v1/auth/me') {
        if (failFirstMe) {
          failFirstMe = false;
          return ResponseBody.fromString('{"error":"expired"}', 401);
        }
        return ResponseBody.fromString(
          jsonEncode({
            'id': '11111111-1111-4111-8111-111111111111',
            'employee_code': 'ADMIN01',
            'full_name': 'Quan tri vien',
            'role': 'admin',
            'position_code': 'ADMIN_IT',
            'position_level': 10,
            'permissions': ['users:manage', 'dashboard:view'],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json']
          },
        );
      }
      return ResponseBody.fromString('{"revoked":true}', 200);
    });

    final repo = AuthRepository(client);
    final loginRes =
        await repo.login(username: 'admin01', password: 'StrongPassword!');
    expect(loginPayload?['employee_code'], 'ADMIN01');
    final devicePayload = loginPayload?['device'] as Map<String, dynamic>;
    expect(devicePayload['machine_name'], 'BVDKKH Workspace WebAdmin');
    expect(devicePayload['os_platform'], 'web');
    expect(devicePayload['device_id'], isA<String>());
    expect((devicePayload['device_id'] as String).isNotEmpty, isTrue);
    expect(devicePayload.containsKey('device_name'), isFalse);
    expect(loginRes?.token, 'initial-access-jwt');
    expect(loginRes?.userInfo?.isAdmin, isTrue);
    expect(loginRes?.userInfo?.uuid, '11111111-1111-4111-8111-111111111111');

    // First /me triggers 401 -> single-flight refresh -> retry with rotated token
    final me = await repo.getUserInfo();
    expect(me?.effectiveUsername, 'ADMIN01');
    expect(seen, contains('REFRESH'));
    expect(lastAuthHeader, 'Bearer rotated-access-jwt');

    await repo.logout();
    expect(seen, contains('POST /api/v1/auth/logout'));
    expect(await repo.isAuthenticated(), isFalse);
  });

  test('AppPermissions includes devices:vip_override in UI categories', () {
    expect(AppPermissions.devicesVipOverride, 'devices:vip_override');
    final keys = AppPermissions.categories
        .expand((c) => c.items)
        .map((i) => i.key)
        .toList();
    expect(keys, contains('devices:vip_override'));
    expect(
      AppPermissions.hasPermission(
        ['devices:view', 'devices:control'],
        AppPermissions.devicesVipOverride,
      ),
      isFalse,
    );
    expect(
      AppPermissions.hasPermission(
        ['devices:vip_override'],
        AppPermissions.devicesVipOverride,
      ),
      isTrue,
    );
  });

  testWidgets(
      'UserDeviceBindingCard queries active-device binding and shows connect CTA',
      (tester) async {
    final client = DioClient(
      baseUrl: internalApiOrigin,
      interceptor: AuthInterceptor(initialToken: 'tok-test'),
    );
    client.dio.httpClientAdapter = _MemoryAdapter((options) async {
      expect(options.path, '/api/v1/users/u-123/active-device');
      return ResponseBody.fromString(
        jsonEncode({
          'user_id': 'u-123',
          'device_code': '900123456',
          'hostname': 'PC-KHOA-CAP-CUU',
          'is_online': true,
          'is_vip': true,
          'bound_at': '2026-12-30T01:00:00Z',
          'expires_at': '2026-12-30T13:00:00Z',
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json']
        },
      );
    });
    String? connectedCode;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          fm.DefaultMaterialLocalizations.delegate,
          fm.DefaultWidgetsLocalizations.delegate,
        ],
        home: Scaffold(
          body: UserDeviceBindingCard(
            repository: DeviceRepository(client),
            canControl: true,
            onConnectDevice: (code) => connectedCode = code,
          ),
        ),
      ),
    );

    await tester.enterText(
      find.byKey(const Key('binding_user_id_field')),
      'u-123',
    );
    await tester.tap(find.byKey(const Key('binding_lookup_button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('PC-KHOA-CAP-CUU (900123456)'), findsOneWidget);
    expect(find.text('VIP'), findsOneWidget);
    await tester.tap(find.byKey(const Key('binding_connect_button')));
    expect(connectedCode, '900123456');
  });

  test('ApiEndpointInterceptor blocks legacy public host fail-closed',
      () async {
    final client = Dio();
    addTearDown(() => client.close(force: true));
    client.interceptors.add(ApiEndpointInterceptor(client));
    await expectLater(
      client.get('https://legacy-public.example/admin/devices'),
      throwsA(isA<DioException>()),
    );
  });

  test(
      'DeviceRepository.requestSessionToken uses /api/v1 canonical schema and maps response fields',
      () async {
    final captured = <Map<String, dynamic>>[];
    final client = DioClient(
      baseUrl: internalApiOrigin,
      interceptor: AuthInterceptor(initialToken: 'tok-tech'),
    );
    client.dio.httpClientAdapter = _MemoryAdapter((options) async {
      captured.add({
        'path': options.path,
        'data': Map<String, dynamic>.from(options.data as Map),
      });
      return ResponseBody.fromString(
        jsonEncode({
          'session_id': 'sess-abc',
          'target_device_code': '123456789',
          'relay_token': 'ed25519-relay-jwt',
          'relay_ws_url': 'wss://172.16.3.28/ws/bvdkkh',
          'expires_in_seconds': 60,
          'is_vip_target': true,
          'device_password': 'pw-1',
        }),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json']
        },
      );
    });

    final repo = DeviceRepository(client);
    final resDesktop = await repo.requestSessionToken('123 456 789');
    final resFile =
        await repo.requestSessionToken('123456789', mode: 'file_transfer');

    expect(captured.length, 2);
    expect(captured[0]['path'], '/api/v1/remote/session-token');
    expect(captured[0]['data'], {
      'target': {'kind': 'device_code', 'device_code': '123456789'},
      'mode': 'desktop',
    });
    expect(captured[1]['data'], {
      'target': {'kind': 'device_code', 'device_code': '123456789'},
      'mode': 'file',
    });

    expect(resDesktop['denied'], isFalse);
    expect(resDesktop['session_id'], 'sess-abc');
    expect(resDesktop['session_token'], 'ed25519-relay-jwt');
    expect(resDesktop['relay_token'], 'ed25519-relay-jwt');
    expect(resDesktop['relay_ws_url'], 'wss://172.16.3.28/ws/bvdkkh');
    expect(resDesktop['is_vip'], isTrue);
    expect(resDesktop['auto_auth_allowed'], isTrue);
    expect(resDesktop['device_password'], 'pw-1');
    expect(resDesktop['endpoints'], {'lan_ws': 'wss://172.16.3.28/ws/bvdkkh'});
    expect(resDesktop['expires_at'], isA<int>());
    expect(resFile['denied'], isFalse);
  });

  test(
      'DeviceRepository.requestSessionToken fails closed and unwraps nested AppError JSON',
      () async {
    int nextStatus = 403;
    String nextBody = jsonEncode({
      'error': {
        'code': 'forbidden',
        'message': 'not authorized to control target device',
      },
    });
    final client = DioClient(
      baseUrl: internalApiOrigin,
      interceptor: AuthInterceptor(initialToken: 'tok-tech'),
    );
    client.dio.httpClientAdapter = _MemoryAdapter((options) async {
      return ResponseBody.fromString(
        nextBody,
        nextStatus,
        headers: {
          Headers.contentTypeHeader: ['application/json']
        },
      );
    });

    final repo = DeviceRepository(client);
    final forbidden = await repo.requestSessionToken('123456789');
    expect(forbidden['denied'], isTrue);
    expect(forbidden['status_code'], 403);
    expect(forbidden['message'], 'not authorized to control target device');
    expect(forbidden['session_token'], isNull);

    nextStatus = 404;
    nextBody = jsonEncode({});
    final notFound = await repo.requestSessionToken('999999999');
    expect(notFound['denied'], isTrue);
    expect(notFound['status_code'], 404);
    expect(notFound['message'], 'Không tìm thấy thiết bị trên máy chủ');
    expect(notFound['session_token'], isNull);

    nextStatus = 200;
    nextBody = jsonEncode({
      'session_id': 'sess-empty',
      'target_device_code': '123456789',
    });
    final missingToken = await repo.requestSessionToken('123456789');
    expect(missingToken['denied'], isTrue);
    expect(missingToken['status_code'], 500);
    expect(missingToken['message'], 'Phản hồi thiếu relay_token');
    expect(missingToken['session_token'], isNull);
  });
}
