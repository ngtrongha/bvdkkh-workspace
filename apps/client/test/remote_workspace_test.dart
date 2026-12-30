import 'dart:convert';

import 'package:bvdkkh_workspace/data/local/db/app_database.dart';
import 'package:bvdkkh_workspace/data/local/preferences/app_preferences.dart';
import 'package:bvdkkh_workspace/data/remote/hospital_api_client.dart';
import 'package:bvdkkh_workspace/data/remote/rust_core_service.dart';
import 'package:bvdkkh_workspace/domain/models/staff_user.dart';
import 'package:bvdkkh_workspace/features/auth/providers/auth_providers.dart';
import 'package:bvdkkh_workspace/features/chat/presentation/chat_shell_screen.dart';
import 'package:bvdkkh_workspace/features/chat/providers/chat_providers.dart';
import 'package:bvdkkh_workspace/features/remote/presentation/remote_dialogs.dart';
import 'package:bvdkkh_workspace/features/remote/presentation/support_ticket_dialog.dart';
import 'package:bvdkkh_workspace/features/remote/providers/remote_directory_provider.dart';
import 'package:bvdkkh_workspace/features/remote/providers/remote_file_transfer_provider.dart';
import 'package:bvdkkh_workspace/features/remote/providers/remote_session_provider.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

final class _FakeRustCore extends DartFallbackRustCoreService {
  _FakeRustCore({this.httpHandler});

  final Future<LanHttpResult> Function(
    String method,
    String url,
    String? bearerToken,
    String? bodyJson,
  )? httpHandler;

  final List<String> connectedTargets = [];
  final List<String> disconnectedTargets = [];
  final List<String> ipcCommands = [];
  final List<({String? signalWsUrl, String? relayWsUrl})> connectUrls = [];
  String? lastSessionToken;
  Map<String, dynamic> hostSettings = {
    'ui_locked': false,
    'allow_keyboard': true,
    'allow_clipboard': true,
    'allow_file_transfer': true,
    'allow_audio': true,
    'allow_remote_printer': true,
  };

  @override
  Future<LanHttpResult> lanHttpRequest({
    required String method,
    required String url,
    String? bearerToken,
    String? bodyJson,
    Uint8List? pinnedCaPem,
  }) async {
    if (httpHandler != null) {
      return httpHandler!(method, url, bearerToken, bodyJson);
    }
    return const LanHttpResult(statusCode: 200, body: '{}');
  }

  @override
  void remoteConnect({
    required String target,
    String? sessionToken,
    String? sessionId,
    String? viewerName,
    String? signalWsUrl,
    String? relayWsUrl,
    String? mode,
    bool stopOthers = false,
  }) {
    connectedTargets.add(target);
    connectUrls.add((signalWsUrl: signalWsUrl, relayWsUrl: relayWsUrl));
    lastSessionToken = sessionToken;
  }

  @override
  void remoteDisconnect({String? target}) {
    if (target != null) disconnectedTargets.add(target);
  }

  @override
  String remoteScanLanPeersJson({int timeoutMs = 800}) => jsonEncode([
    {
      'device_code': '102938475',
      'hostname': 'H321912-KHT-HA',
      'ip_address': '172.28.96.1',
      'os_version': 'Win11',
    },
    {
      'device_code': '145647907',
      'hostname': 'NGAN-CNTT',
      'ip_address': '10.0.2.250',
      'os_version': '',
    },
  ]);

  @override
  String hostIpcCommand({String? dataDir, required String reqJson}) {
    ipcCommands.add(reqJson);
    final req = jsonDecode(reqJson) as Map<String, dynamic>;
    final cmd = req['cmd'] as String? ?? '';
    if (cmd == 'update_settings') {
      final patch = req['payload'] as Map<String, dynamic>? ?? {};
      hostSettings = {...hostSettings, ...patch};
    }
    return jsonEncode({
      'ok': true,
      'device_code': '102938475',
      'host_ready': true,
      'privacy_curtain_active': false,
      'status': {
        'device_code': '102938475',
        'hostname': 'PC-TEST-LAN',
        'host_ready': true,
        'api_route': 'internal',
        'service_installed': true,
        'service_running': true,
        'is_portable': false,
        'temp_password': '839 204',
        'has_custom_password': false,
        'password_mode': 'both',
        'access_mode': 'both',
        'privacy_curtain_active': false,
        'vip_locked': false,
        'has_unlock_pin': false,
        'incoming_sessions': const [],
        'settings': hostSettings,
        'version': '1.0.0',
      },
    });
  }
}

StaffUser _makeUser({
  required UserRole role,
  List<AppPermission> perms = const [],
  String code = 'NV001',
  String name = 'Nhan vien Test',
}) => StaffUser(
  id: '00000000-0000-4000-8000-000000000099',
  employeeCode: code,
  fullName: name,
  title: 'Test',
  departmentId: '00000000-0000-4000-8000-000000000010',
  role: role,
  permissions: perms,
);

void main() {
  test('AppPermission wire round-trip and RBAC matrix for Remote', () {
    for (final perm in AppPermission.values) {
      expect(AppPermissionX.fromWire(perm.wireValue), perm);
    }
    expect(AppPermission.values.length, 22);

    final doctor = _makeUser(
      role: UserRole.doctor,
      perms: const [AppPermission.createGroupChat, AppPermission.sendUrgentAlert],
    );
    expect(doctor.canControlRemoteDevices, isFalse);
    expect(doctor.canViewDevices, isFalse);

    final tech = _makeUser(
      role: UserRole.staff,
      perms: const [AppPermission.devicesView, AppPermission.devicesControl],
    );
    expect(tech.canControlRemoteDevices, isTrue);
    expect(tech.canViewDevices, isTrue);

    final admin = _makeUser(role: UserRole.admin);
    expect(admin.canControlRemoteDevices, isTrue);
  });

  test('RemoteDirectoryController loads and filters managed devices', () async {
    final fakeRust = _FakeRustCore(
      httpHandler: (method, url, _, _) async {
        expect(url, contains('/admin/devices/list'));
        return LanHttpResult(
          statusCode: 200,
          body: jsonEncode({
            'code': 200,
            'data': {
              'list': [
                {
                  'device_code': '100001',
                  'hostname': 'PC-KHOA-NOI',
                  'ip_address': '172.16.3.10',
                  'is_online': true,
                  'is_vip': false,
                },
                {
                  'device_code': '100099',
                  'hostname': 'PC-GIAM-DOC',
                  'ip_address': '172.16.3.99',
                  'is_online': false,
                  'is_vip': true,
                },
              ],
            },
          }),
        );
      },
    );
    final prefs = MemoryAppPreferences();
    final container = ProviderContainer(
      overrides: [
        rustCoreServiceProvider.overrideWithValue(fakeRust),
        appPreferencesProvider.overrideWithValue(prefs),
        initialAuthSessionProvider.overrideWithValue(
          AuthSession(
            user: _makeUser(
              role: UserRole.staff,
              perms: const [AppPermission.devicesView],
            ),
            accessToken: 'tok-tech',
            isLiveServerMode: false,
            isLocked: false,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    await container.read(remoteDirectoryProvider.notifier).refreshDevices();
    expect(container.read(remoteDirectoryProvider).devices.length, 2);

    container.read(remoteDirectoryProvider.notifier).setQuery('giam-doc');
    expect(container.read(remoteDirectoryProvider).filtered.length, 1);
    expect(
      container.read(remoteDirectoryProvider).filtered.first.deviceCode,
      '100099',
    );

    container.read(remoteDirectoryProvider.notifier).setOnlineOnly(true);
    expect(container.read(remoteDirectoryProvider).filtered, isEmpty);
  });

  test('RemoteSessionController connects by device_code and by user_id', () async {
    final calls = <String>[];
    final fakeRust = _FakeRustCore(
      httpHandler: (method, url, bearer, body) async {
        calls.add('$method $url $body');
        return LanHttpResult(
          statusCode: 200,
          body: jsonEncode({
            'session_id': 'sess-1',
            'relay_token': 'jwt-relay-1',
            'relay_ws_url': 'wss://172.16.3.28/ws/bvdkkh/signal',
            'target_device_code': '200001',
            'is_vip_target': false,
          }),
        );
      },
    );
    final container = ProviderContainer(
      overrides: [
        rustCoreServiceProvider.overrideWithValue(fakeRust),
        appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
        initialAuthSessionProvider.overrideWithValue(
          AuthSession(
            user: _makeUser(
              role: UserRole.staff,
              perms: const [AppPermission.devicesControl],
            ),
            accessToken: 'tok-tech',
            isLiveServerMode: false,
            isLocked: false,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final okUser = await container
        .read(remoteSessionProvider.notifier)
        .connectToUser('u-bs-1', displayName: 'BS. An');
    expect(okUser, isTrue);
    expect(calls.first, contains('"kind":"user_id"'));
    expect(calls.first, contains('"user_id":"u-bs-1"'));
    expect(fakeRust.connectedTargets, ['200001']);
    expect(container.read(remoteSessionProvider).activeTarget, '200001');

    final okCode = await container
        .read(remoteSessionProvider.notifier)
        .connectByDeviceCode('190313878', displayName: 'PC IT');
    expect(okCode, isTrue);
    expect(calls.last, contains('"kind":"device_code"'));
    expect(calls.last, contains('"device_code":"190313878"'));

    container.read(remoteSessionProvider.notifier).disconnectSession('200001');
    expect(fakeRust.disconnectedTargets, ['200001']);
    container.read(remoteSessionProvider.notifier).disconnectSession('190313878');
    expect(container.read(remoteSessionProvider).sessions, isEmpty);
  });

  test('deriveRelayWsUrls normalizes base /ws/bvdkkh URLs accurately', () {
    final base = deriveRelayWsUrls('wss://10.0.2.251:8443/ws/bvdkkh');
    expect(base.signalUrl, 'wss://10.0.2.251:8443/ws/bvdkkh/signal');
    expect(base.relayUrl, 'wss://10.0.2.251:8443/ws/bvdkkh/relay');

    final sig = deriveRelayWsUrls('wss://10.0.2.251:8443/ws/bvdkkh/signal/');
    expect(sig.signalUrl, 'wss://10.0.2.251:8443/ws/bvdkkh/signal');
    expect(sig.relayUrl, 'wss://10.0.2.251:8443/ws/bvdkkh/relay');

    final rel = deriveRelayWsUrls('wss://10.0.2.251:8443/ws/bvdkkh/relay');
    expect(rel.signalUrl, 'wss://10.0.2.251:8443/ws/bvdkkh/signal');
    expect(rel.relayUrl, 'wss://10.0.2.251:8443/ws/bvdkkh/relay');
  });

  test('Direct LAN IP target bypasses session-token API and enforces RBAC', () async {
    expect(isDirectLanIpTarget('10.0.1.160'), isTrue);
    expect(isDirectLanIpTarget('10.0.1.160:21129'), isTrue);
    expect(isDirectLanIpTarget('190313878'), isFalse);
    expect(isDirectLanIpTarget('999.0.1.1'), isFalse);

    var apiCalled = false;
    final fakeRust = _FakeRustCore(
      httpHandler: (method, url, bearer, body) async {
        apiCalled = true;
        return const LanHttpResult(statusCode: 500, body: 'should not be called');
      },
    );

    final techContainer = ProviderContainer(
      overrides: [
        rustCoreServiceProvider.overrideWithValue(fakeRust),
        appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
        initialAuthSessionProvider.overrideWithValue(
          AuthSession(
            user: _makeUser(
              role: UserRole.staff,
              perms: const [AppPermission.devicesControl],
            ),
            accessToken: 'tok-tech',
            isLiveServerMode: false,
            isLocked: false,
          ),
        ),
      ],
    );
    addTearDown(techContainer.dispose);

    final ok = await techContainer
        .read(remoteSessionProvider.notifier)
        .connectByDeviceCode('10.0.1.160', password: '839 204');
    expect(ok, isTrue);
    expect(apiCalled, isFalse);
    expect(fakeRust.connectedTargets, ['10.0.1.160']);
    expect(fakeRust.lastSessionToken, '839 204');

    final docContainer = ProviderContainer(
      overrides: [
        rustCoreServiceProvider.overrideWithValue(fakeRust),
        appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
        initialAuthSessionProvider.overrideWithValue(
          AuthSession(
            user: _makeUser(
              role: UserRole.doctor,
              perms: const [AppPermission.createGroupChat],
            ),
            accessToken: 'tok-doc',
            isLiveServerMode: false,
            isLocked: false,
          ),
        ),
      ],
    );
    addTearDown(docContainer.dispose);

    final denied = await docContainer
        .read(remoteSessionProvider.notifier)
        .connectByDeviceCode('10.0.1.160');
    expect(denied, isFalse);
    expect(
      docContainer.read(remoteSessionProvider).lastError,
      contains('devices:control'),
    );
  });

  test('HospitalApiClient wraps non-JSON HTTP 422 body in HospitalApiException',
      () async {
    final fakeRust = _FakeRustCore(
      httpHandler: (_, _, _, _) async => const LanHttpResult(
        statusCode: 422,
        body: 'Failed to deserialize the JSON body into the target type: target: missing field `kind`',
      ),
    );
    final api = HospitalApiClient(rustCore: fakeRust);
    await expectLater(
      () => api.requestRemoteSessionToken(
        baseUrl: 'https://10.0.2.251:8443',
        accessToken: 'tok',
        deviceCode: '190313878',
      ),
      throwsA(
        isA<HospitalApiException>()
            .having((e) => e.statusCode, 'statusCode', 422)
            .having((e) => e.message, 'message', contains('missing field')),
      ),
    );
  });

  testWidgets(
      'DirectLanPasswordDialog returns typed password or empty string for click-accept',
      (tester) async {
    String? dialogResult = 'UNSET';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                dialogResult = await showDialog<String>(
                  context: ctx,
                  builder: (_) => const DirectLanPasswordDialog(
                    target: '10.0.1.160',
                    displayName: 'PC-TEST',
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('direct_lan_password_field')),
      '123456',
    );
    await tester.tap(find.text('Kết nối'));
    await tester.pumpAndSettle();
    expect(dialogResult, '123456');

    dialogResult = 'UNSET';
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yêu cầu chấp nhận'));
    await tester.pumpAndSettle();
    expect(dialogResult, '');
  });

  test('RemoteFileTransferController handles dir_list, progress, done and error', () {
    final container = ProviderContainer(
      overrides: [
        rustCoreServiceProvider.overrideWithValue(_FakeRustCore()),
      ],
    );
    addTearDown(container.dispose);
    final ctrl = container.read(remoteFileTransferProvider.notifier);

    ctrl.handleBridgeEvent(
      'file_dir_list',
      jsonEncode({
        'path': 'C:\\',
        'entries': [
          {'name': 'report.pdf', 'entry_type': 'file', 'size': 4096, 'modified_time': 0},
        ],
      }),
    );
    expect(container.read(remoteFileTransferProvider).entries.length, 1);

    ctrl.handleBridgeEvent(
      'file_progress',
      jsonEncode({'transfer_id': 7, 'direction': 'upload', 'transferred': 50, 'total': 100}),
    );
    expect(container.read(remoteFileTransferProvider).transfers[7]?.progress, 0.5);

    ctrl.handleBridgeEvent(
      'file_done',
      jsonEncode({'transfer_id': 7, 'total_bytes': 100}),
    );
    expect(container.read(remoteFileTransferProvider).transfers[7]?.done, isTrue);

    ctrl.handleBridgeEvent(
      'file_error',
      jsonEncode({'transfer_id': 7, 'message': 'disk full'}),
    );
    expect(container.read(remoteFileTransferProvider).error, 'disk full');
  });

  testWidgets('SupportTicketDialog auto-fills staff & device_code and submits', (tester) async {
    String? postedBody;
    final fakeRust = _FakeRustCore(
      httpHandler: (method, url, _, body) async {
        if (url.contains('/api/support/ticket')) postedBody = body;
        return const LanHttpResult(statusCode: 200, body: '{"code":200,"data":{"id":1}}');
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rustCoreServiceProvider.overrideWithValue(fakeRust),
          appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
          initialAuthSessionProvider.overrideWithValue(
            AuthSession(
              user: _makeUser(
                role: UserRole.doctor,
                code: 'BS007',
                name: 'BS. Minh',
              ),
              accessToken: 'tok-doc',
              isLiveServerMode: false,
              isLocked: false,
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(body: SupportTicketDialog()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('BÁO SỰ CỐ KỸ THUẬT IT'), findsOneWidget);
    expect(find.textContaining('BS. Minh (BS007)'), findsWidgets);
    final devField = tester.widget<TextField>(find.byKey(const Key('f8_device_code')));
    expect(devField.controller?.text, '102938475');

    await tester.enterText(find.byKey(const Key('f8_description')), 'Khong in duoc');
    await tester.ensureVisible(find.byKey(const Key('f8_submit')));
    await tester.tap(find.byKey(const Key('f8_submit')));
    await tester.pumpAndSettle();

    expect(postedBody, contains('102938475'));
    expect(postedBody, contains('Khong in duoc'));
  });

  testWidgets('ChatShellScreen shows local Remote host card for Doctor without outbound control', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rustCoreServiceProvider.overrideWithValue(_FakeRustCore()),
          appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
          appDatabaseProvider.overrideWithValue(db),
          initialAuthSessionProvider.overrideWithValue(
            AuthSession(
              user: _makeUser(role: UserRole.doctor, code: 'BS001'),
              accessToken: 'tok',
              isLiveServerMode: false,
              isLocked: false,
            ),
          ),
        ],
        child: const MaterialApp(home: ChatShellScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Điều khiển từ xa'), findsOneWidget);
    expect(find.byKey(const Key('local_remote_device_code')), findsOneWidget);
    expect(find.text('102 938 475'), findsOneWidget);
    expect(find.text('Nhập mã máy (device_code)'), findsNothing);
    expect(
      find.text(
        'Tài khoản của bạn chưa được cấp quyền điều khiển máy trạm từ xa (devices:control).',
      ),
      findsOneWidget,
    );
    expect(find.byTooltip('Báo sự cố CNTT (F8)'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('ChatShellScreen opens Remote by default with local card and outbound control for IT Tech', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rustCoreServiceProvider.overrideWithValue(_FakeRustCore()),
          appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
          appDatabaseProvider.overrideWithValue(db),
          initialAuthSessionProvider.overrideWithValue(
            AuthSession(
              user: _makeUser(
                role: UserRole.staff,
                code: 'IT001',
                perms: const [AppPermission.devicesControl],
              ),
              accessToken: 'tok',
              isLiveServerMode: false,
              isLocked: false,
            ),
          ),
        ],
        child: const MaterialApp(home: ChatShellScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byTooltip('Điều khiển từ xa'), findsOneWidget);
    expect(find.byKey(const Key('local_remote_device_code')), findsOneWidget);
    expect(find.text('102 938 475'), findsOneWidget);
    expect(find.text('Nhập mã máy (device_code)'), findsOneWidget);
    expect(find.byTooltip('Báo sự cố CNTT (F8)'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('Merged Settings shows all 3 Remote tabs and dispatches update_settings IPC', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final fakeRust = _FakeRustCore();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rustCoreServiceProvider.overrideWithValue(fakeRust),
          appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: const MaterialApp(home: ChatShellScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Cài đặt (Ctrl+,)'));
    await tester.pumpAndSettle();

    expect(find.text('Remote — Chung & Dịch vụ'), findsOneWidget);
    expect(find.text('Remote — Bảo mật & Quyền'), findsOneWidget);
    expect(find.text('Remote — Hiển thị, Mạng & Máy in'), findsOneWidget);

    await tester.tap(find.text('Remote — Bảo mật & Quyền'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('host_perm_allow_keyboard')));
    await tester.pumpAndSettle();

    expect(
      fakeRust.ipcCommands.any(
        (c) =>
            c.contains('"cmd":"update_settings"') &&
            c.contains('"allow_keyboard":false'),
      ),
      isTrue,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('LAN scan renders Stitch peer cards with formatted ID, IP pill, self badge, favorite & grid/list toggle', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rustCoreServiceProvider.overrideWithValue(_FakeRustCore()),
          appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
          appDatabaseProvider.overrideWithValue(db),
          initialAuthSessionProvider.overrideWithValue(
            AuthSession(
              user: _makeUser(role: UserRole.doctor, code: 'BS001'),
              accessToken: 'tok',
              isLiveServerMode: false,
              isLocked: false,
            ),
          ),
        ],
        child: const MaterialApp(home: ChatShellScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Quét LAN'));
    await tester.pumpAndSettle();

    expect(find.text('H321912-KHT-HA'), findsOneWidget);
    expect(find.text('NGAN-CNTT'), findsOneWidget);
    expect(find.text('172.28.96.1'), findsOneWidget);
    expect(find.text('10.0.2.250'), findsOneWidget);
    expect(find.text('Máy này'), findsOneWidget);
    expect(find.text('Mạng LAN'), findsOneWidget);

    // Toggle favorite on first card
    await tester.tap(find.byTooltip('Thêm vào yêu thích').first);
    await tester.pumpAndSettle();
    expect(find.text('Yêu thích (1)'), findsOneWidget);

    // Switch grid -> list view
    await tester.tap(find.byTooltip('Chuyển sang dạng danh sách'));
    await tester.pumpAndSettle();
    expect(find.text('H321912-KHT-HA'), findsOneWidget);
    expect(find.text('172.28.96.1'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('Pressing F8 opens SupportTicketDialog once without stacking duplicates', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          rustCoreServiceProvider.overrideWithValue(_FakeRustCore()),
          appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: const MaterialApp(home: ChatShellScreen()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.f8);
    await tester.pumpAndSettle();
    expect(find.text('BÁO SỰ CỐ KỸ THUẬT IT'), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.f8);
    await tester.pumpAndSettle();
    expect(find.text('BÁO SỰ CỐ KỸ THUẬT IT'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });
}
