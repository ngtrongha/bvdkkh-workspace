import 'dart:convert';

import 'package:bvdkkh_workspace/data/local/db/app_database.dart';
import 'package:bvdkkh_workspace/data/local/preferences/app_preferences.dart';
import 'package:bvdkkh_workspace/data/remote/hospital_api_client.dart';
import 'package:bvdkkh_workspace/data/remote/rust_core_service.dart';
import 'package:bvdkkh_workspace/domain/models/staff_user.dart';
import 'package:bvdkkh_workspace/features/auth/providers/auth_providers.dart';
import 'package:bvdkkh_workspace/features/chat/presentation/chat_shell_screen.dart';
import 'package:bvdkkh_workspace/features/chat/providers/chat_providers.dart';
import 'package:bvdkkh_workspace/features/remote/domain/remote_models.dart';
import 'package:bvdkkh_workspace/features/remote/presentation/remote_dialogs.dart';
import 'package:bvdkkh_workspace/features/remote/presentation/remote_input_codec.dart';
import 'package:bvdkkh_workspace/features/remote/presentation/support_ticket_dialog.dart';
import 'package:flutter/gestures.dart';
import 'package:bvdkkh_workspace/features/remote/providers/remote_client_prefs_provider.dart';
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
  final List<Map<String, dynamic>> controlPayloads = [];
  final List<RemoteEventSnapshot> pendingEvents = [];
  final List<({String? signalWsUrl, String? relayWsUrl})> connectUrls = [];
  String? lastSessionToken;
  String? lastPassword;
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
    String? password,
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
    lastPassword = password;
  }

  @override
  void remoteDisconnect({String? target}) {
    if (target != null) disconnectedTargets.add(target);
  }

  @override
  List<RemoteEventSnapshot> remotePollEvents() {
    final copy = List<RemoteEventSnapshot>.from(pendingEvents);
    pendingEvents.clear();
    return copy;
  }

  @override
  void remoteSendControlJson({String? target, required String controlJson}) {
    controlPayloads.add(jsonDecode(controlJson) as Map<String, dynamic>);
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
    expect(AppPermission.values.length, 25);

    final doctor = _makeUser(
      role: UserRole.doctor,
      perms: const [AppPermission.chatCreateGroup, AppPermission.chatSendUrgent],
    );
    expect(doctor.canControlRemoteDevices, isFalse);
    expect(doctor.canViewDevices, isFalse);

    final tech = _makeUser(
      role: UserRole.staff,
      perms: const [AppPermission.devicesView, AppPermission.devicesControl],
    );
    expect(tech.canControlRemoteDevices, isTrue);
    expect(tech.canViewDevices, isTrue);

    final admin = _makeUser(
      role: UserRole.admin,
      perms: const [AppPermission.devicesControl],
    );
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
    expect(fakeRust.lastSessionToken, isNull);
    expect(fakeRust.lastPassword, '839 204');

    final docContainer = ProviderContainer(
      overrides: [
        rustCoreServiceProvider.overrideWithValue(fakeRust),
        appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
        initialAuthSessionProvider.overrideWithValue(
          AuthSession(
            user: _makeUser(
              role: UserRole.doctor,
              perms: const [AppPermission.chatCreateGroup],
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
      'DirectLanPasswordDialog returns typed password, save flag, or empty string for click-accept',
      (tester) async {
    DirectLanPasswordResult? dialogResult;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                dialogResult = await showDialog<DirectLanPasswordResult>(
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
    await tester.tap(find.byKey(const Key('direct_lan_save_password_checkbox')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kết nối'));
    await tester.pumpAndSettle();
    expect(dialogResult?.password, '123456');
    expect(dialogResult?.savePassword, isTrue);

    dialogResult = null;
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Yêu cầu chấp nhận'));
    await tester.pumpAndSettle();
    expect(dialogResult?.password, '');
    expect(dialogResult?.savePassword, isFalse);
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

  testWidgets('ChatShellScreen hides unpermitted Remote/Admin/Chat actions for Doctor', (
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

    expect(find.byTooltip('Điều khiển từ xa'), findsNothing);
    expect(find.byTooltip('Tạo nhóm / phòng mới'), findsNothing);
    expect(
      find.byTooltip('Đánh dấu Tin nhắn Khẩn / Hội chẩn'),
      findsNothing,
    );
    expect(find.byTooltip('Mở WebAdmin (Trình duyệt)'), findsNothing);
    expect(find.byKey(const Key('local_remote_device_code')), findsNothing);
    expect(find.text('Nhập mã máy (device_code)'), findsNothing);
    expect(find.byTooltip('Báo sự cố CNTT (F8)'), findsOneWidget);

    await tester.tap(find.byTooltip('Cài đặt (Ctrl+,)'));
    await tester.pumpAndSettle();
    expect(find.text('Remote — Chung & Dịch vụ'), findsNothing);
    expect(find.text('Remote — Bảo mật & Quyền'), findsNothing);
    expect(find.text('Remote — Hiển thị, Mạng & Máy in'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
  });

  testWidgets('ChatShellScreen shows read-only workstation directory for devicesView without devicesControl', (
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
                code: 'VIEW001',
                perms: const [AppPermission.devicesView],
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
    expect(
      find.text('KẾT NỐI ĐẾN MÁY TRẠM KHÁC / REMOTE CONNECTION'),
      findsNothing,
    );
    expect(find.text('Nhập mã máy (device_code)'), findsNothing);
    expect(find.text('Quét LAN'), findsNothing);
    expect(find.textContaining('Đã quét LAN'), findsNothing);
    expect(find.textContaining('Máy trạm ('), findsOneWidget);

    await tester.tap(find.byTooltip('Cài đặt (Ctrl+,)'));
    await tester.pumpAndSettle();
    expect(find.text('Remote — Chung & Dịch vụ'), findsNothing);
    expect(find.text('Remote — Bảo mật & Quyền'), findsNothing);
    expect(find.text('Remote — Hiển thị, Mạng & Máy in'), findsNothing);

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

  test('RemoteClientPrefs normalizes legacy presets and round-trips JSON', () {
    expect(RemoteClientPrefs.normalizeQualityPreset('high'), 'best');
    expect(RemoteClientPrefs.normalizeQualityPreset('fast'), 'low');
    expect(RemoteClientPrefs.normalizeQualityPreset('saver'), 'saver');
    expect(RemoteClientPrefs.normalizeQualityPreset('unknown'), 'balanced');
    expect(RemoteClientPrefs.normalizeCodec('hevc'), 'h265');

    final fromLegacy = RemoteClientPrefs.fromJson({
      'quality_preset': 'high',
      'preferred_codec': 'hevc',
      'custom_quality': 90,
      'custom_fps': 120,
      'adaptive_bitrate': false,
      'max_width': 1280,
      'trackpad_speed': 150,
    });
    expect(fromLegacy.qualityPreset, 'best');
    expect(fromLegacy.preferredCodec, 'h265');
    expect(fromLegacy.customQuality, 90);
    expect(fromLegacy.customFps, 120);
    expect(fromLegacy.adaptiveBitrate, isFalse);
    expect(fromLegacy.maxWidth, 1280);
    expect(fromLegacy.trackpadSpeed, 150);

    final roundTrip = RemoteClientPrefs.fromJson(fromLegacy.toJson());
    expect(roundTrip.toJson(), fromLegacy.toJson());
  });

  test('RemoteSessionController sends ControlMsg JSON with type tags and parses peer_info/displays_updated', () async {
    final fakeRust = _FakeRustCore();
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

    final ctrl = container.read(remoteSessionProvider.notifier);
    final ok = await ctrl.connectByDeviceCode('10.0.1.160');
    expect(ok, isTrue);

    // Emit peer_info event with displays & resolutions
    fakeRust.pendingEvents.add(
      RemoteEventSnapshot(
        target: '10.0.1.160',
        kind: 'peer_info',
        dataJson: jsonEncode({
          'device_code': '10.0.1.160',
          'username': 'admin',
          'hostname': 'PC-160',
          'platform': 'windows',
          'version': '1.0.0',
          'current_display': 0,
          'displays': [
            {
              'index': 0,
              'x': 0,
              'y': 0,
              'width': 1920,
              'height': 1080,
              'name': 'Display 1',
              'scale': 100,
              'resolutions': [
                {'width': 1920, 'height': 1080},
                {'width': 1280, 'height': 720},
              ],
            },
          ],
          'capabilities': {
            'supported_codecs': ['h264', 'vp9'],
          },
          'active_codec': 'h264',
        }),
      ),
    );

    // Allow the 33ms poll timer to drain pending events.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final tabAfterPeer = container.read(remoteSessionProvider).sessions['10.0.1.160']!;
    expect(tabAfterPeer.displays.length, 1);
    expect(tabAfterPeer.activeDisplayResolutions.length, 2);
    expect(tabAfterPeer.peerCodecs, ['h264', 'vp9']);

    // Emit displays_updated
    fakeRust.pendingEvents.add(
      RemoteEventSnapshot(
        target: '10.0.1.160',
        kind: 'displays_updated',
        dataJson: jsonEncode({
          'current_display': 1,
          'displays': [
            {
              'index': 0,
              'width': 1920,
              'height': 1080,
              'name': 'D1',
              'resolutions': [
                {'width': 1920, 'height': 1080},
              ],
            },
            {
              'index': 1,
              'width': 1600,
              'height': 900,
              'name': 'D2',
              'resolutions': [
                {'width': 1600, 'height': 900},
              ],
            },
          ],
        }),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final tabAfterDisp = container.read(remoteSessionProvider).sessions['10.0.1.160']!;
    expect(tabAfterDisp.currentDisplay, 1);
    expect(tabAfterDisp.displays.length, 2);
    expect(tabAfterDisp.activeDisplayResolutions.single.label, '1600x900');

    // Clear the automatic initial set_quality dispatched on peer_info before testing explicit calls.
    fakeRust.controlPayloads.clear();

    // ControlMsg payloads must use snake_case `type` tags matching control.rs
    ctrl.setQuality(
      '10.0.1.160',
      quality: 'high',
      customQuality: 85,
      fps: 60,
      adaptiveBitrate: false,
      maxWidth: 1280,
      codec: 'h265',
    );
    ctrl.changeResolution('10.0.1.160', width: 1280, height: 720, displayIndex: 0);
    ctrl.switchDisplay('10.0.1.160', 0);
    ctrl.toggleOption('10.0.1.160', name: 'privacy_mode', value: true);
    ctrl.sendSystemAction('10.0.1.160', 'restart');

    expect(fakeRust.controlPayloads[0], {
      'type': 'set_quality',
      'quality': 'best',
      'custom_quality': 85,
      'fps': 60,
      'adaptive_bitrate': false,
      'max_width': 1280,
      'codec': 'h265',
    });
    expect(fakeRust.controlPayloads[1], {
      'type': 'change_resolution',
      'width': 1280,
      'height': 720,
      'display_index': 0,
    });
    expect(fakeRust.controlPayloads[2], {
      'type': 'switch_display',
      'display_index': 0,
    });
    expect(fakeRust.controlPayloads[3], {
      'type': 'toggle_option',
      'name': 'privacy_mode',
      'value': true,
    });
    expect(fakeRust.controlPayloads[4], {
      'type': 'system_action',
      'action': 'restart_device',
    });

    ctrl.disconnectSession('10.0.1.160');
  });

  testWidgets('RemoteQualityDialog renders full quality parity controls and applies selections', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    RemoteQualitySelection? applied;
    RemoteDisplayMode? appliedRes;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (_) => RemoteQualityDialog(
                      initialQuality: 'balanced',
                      initialCustomQuality: 75,
                      initialFps: 30,
                      initialAdaptiveBitrate: true,
                      initialMaxWidth: 0,
                      initialCodec: 'auto',
                      supportedCodecs: const ['h264', 'h265', 'vp9'],
                      peerCodecs: const ['h264', 'vp9'],
                      activeCodec: 'h264',
                      codecHw: true,
                      currentWidth: 1920,
                      currentHeight: 1080,
                      availableResolutions: const [
                        RemoteDisplayMode(width: 1920, height: 1080),
                        RemoteDisplayMode(width: 1280, height: 720),
                      ],
                      onApplyQuality: (s) => applied = s,
                      onChangeResolution: (m) => appliedRes = m,
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // All 5 presets
    for (final label in [
      'Sắc nét',
      'Cân bằng',
      'Tốc độ cao',
      'Tiết kiệm mạng ngoài',
      'Tùy chỉnh',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    // All 5 codecs + active status line
    for (final label in ['Tự động', 'H.264', 'H.265', 'VP9', 'AV1']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.text('Đang dùng: H264 (Phần cứng (HW))'), findsOneWidget);

    // Unsupported codecs disabled (H.265 not in peerCodecs, AV1 not in either)
    final h265Chip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'H.265'),
    );
    expect(h265Chip.onSelected, isNull);
    final av1Chip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'AV1'),
    );
    expect(av1Chip.onSelected, isNull);

    // Sharpness, FPS, ABR, Resolutions, Max Width
    expect(find.text('Độ nét hình ảnh'), findsOneWidget);
    expect(find.text('Giới hạn khung hình'), findsOneWidget);
    expect(find.text('Tự động thích ứng mạng ngoài (ABR)'), findsOneWidget);
    expect(find.text('1920x1080'), findsOneWidget);
    expect(find.text('1280x720'), findsOneWidget);
    expect(find.text('Gốc'), findsOneWidget);
    expect(find.text('720p (1280px)'), findsOneWidget);

    // 1920px maxWidth should be disabled when native width is 1920
    final w1920Chip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, '1080p (1920px)'),
    );
    expect(w1920Chip.onSelected, isNull);

    // Select Saver preset, VP9 codec, 1280x720 resolution, and apply
    await tester.tap(find.text('Tiết kiệm mạng ngoài'));
    await tester.tap(find.text('VP9'));
    await tester.ensureVisible(find.text('1280x720'));
    await tester.tap(find.text('1280x720'));
    await tester.tap(find.text('Áp dụng'));
    await tester.pumpAndSettle();

    expect(applied, isNotNull);
    expect(applied!.quality, 'saver');
    expect(applied!.fps, 15);
    expect(applied!.maxWidth, 960);
    expect(applied!.adaptiveBitrate, isTrue);
    expect(applied!.codec, 'vp9');
    expect(appliedRes, const RemoteDisplayMode(width: 1280, height: 720));
  });

  test('RemoteSessionController forwards device_password and auto-fetches Direct LAN credential', () async {
    final fakeRust = _FakeRustCore(
      httpHandler: (method, url, bearer, body) async {
        if (url.endsWith('/api/v1/remote/session-token')) {
          return LanHttpResult(
            statusCode: 200,
            body: jsonEncode({
              'session_id': 'sess-pw-1',
              'relay_token': 'jwt-relay-pw',
              'relay_ws_url': 'wss://10.0.2.251:8443/ws/bvdkkh',
              'target_device_code': '200002',
              'is_vip_target': false,
              'device_password': 'ServerFormulaPassword1',
            }),
          );
        }
        if (url.endsWith('/api/v1/remote/device-credential')) {
          final parsed = jsonDecode(body ?? '{}') as Map<String, dynamic>;
          if (parsed['ip_address'] == '10.0.1.180') {
            return LanHttpResult(
              statusCode: 200,
              body: jsonEncode({
                'device_code': '200002',
                'hostname': 'PC-180',
                'ip_address': '10.0.1.180',
                'password': 'AutoFetchedPassword9',
                'is_vip': false,
              }),
            );
          }
          return const LanHttpResult(statusCode: 404, body: '{"error":"not found"}');
        }
        return const LanHttpResult(statusCode: 404, body: '{}');
      },
    );
    final container = ProviderContainer(
      overrides: [
        rustCoreServiceProvider.overrideWithValue(fakeRust),
        appPreferencesProvider.overrideWithValue(MemoryAppPreferences()),
        initialAuthSessionProvider.overrideWithValue(
          AuthSession(
            user: _makeUser(
              role: UserRole.admin,
              perms: const [AppPermission.devicesControl],
            ),
            accessToken: 'tok-admin',
            isLiveServerMode: false,
            isLocked: false,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);

    final ctrl = container.read(remoteSessionProvider.notifier);

    // Relay path forwards device_password separately from relay_token
    final okRelay = await ctrl.connectByDeviceCode('200002');
    expect(okRelay, isTrue);
    expect(fakeRust.lastSessionToken, 'jwt-relay-pw');
    expect(fakeRust.lastPassword, 'ServerFormulaPassword1');

    // Direct LAN lookup finds password automatically, returns null on 404
    final found = await ctrl.lookupServerDevicePassword(ipAddress: '10.0.1.180');
    expect(found, 'AutoFetchedPassword9');
    final missing = await ctrl.lookupServerDevicePassword(ipAddress: '10.0.1.199');
    expect(missing, isNull);
  });

  test('remote_input_codec maps letterboxed coordinates, mouse masks, and InputMsg::Key JSON accurately', () {
    // 1920x1080 frame inside 1920x1200 viewport -> 60px top & bottom letterbox bars
    expect(
      mapContainOffsetToRemote(
        localPosition: const Offset(100, 30),
        viewportSize: const Size(1920, 1200),
        frameWidth: 1920,
        frameHeight: 1080,
      ),
      isNull,
    );
    expect(
      mapContainOffsetToRemote(
        localPosition: const Offset(0, 60),
        viewportSize: const Size(1920, 1200),
        frameWidth: 1920,
        frameHeight: 1080,
      ),
      (0, 0),
    );
    expect(
      mapContainOffsetToRemote(
        localPosition: const Offset(960, 600),
        viewportSize: const Size(1920, 1200),
        frameWidth: 1920,
        frameHeight: 1080,
      ),
      (960, 540),
    );
    expect(
      mapContainOffsetToRemote(
        localPosition: const Offset(1919.9, 1139.9),
        viewportSize: const Size(1920, 1200),
        frameWidth: 1920,
        frameHeight: 1080,
      ),
      (1919, 1079),
    );

    // Wire mouse button bitmasks: (wireBtn << 3) | evtType (0=move, 1=down, 2=up, 3=wheel)
    expect((flutterMouseButtonToWire(kPrimaryMouseButton) << 3) | 1, 9);
    expect((flutterMouseButtonToWire(kPrimaryMouseButton) << 3) | 2, 10);
    expect((flutterMouseButtonToWire(kSecondaryMouseButton) << 3) | 1, 17);
    expect((flutterMouseButtonToWire(kSecondaryMouseButton) << 3) | 2, 18);
    expect((flutterMouseButtonToWire(kMiddleMouseButton) << 3) | 1, 33);

    final mouseJson = jsonDecode(
      encodeMouseInputJson(mask: 9, x: 500, y: 300, modifiers: const ['control']),
    ) as Map<String, dynamic>;
    expect(mouseJson, {
      'kind': 'mouse',
      'mask': 9,
      'x': 500,
      'y': 300,
      'modifiers': ['control'],
    });

    final wheelJson = jsonDecode(
      encodeMouseInputJson(mask: 3, x: 0, y: -3),
    ) as Map<String, dynamic>;
    expect(wheelJson['mask'], 3);
    expect(wheelJson['y'], -3);

    // KeyEvent wire format matching workspace_proto::InputMsg::Key
    final enterJson = jsonDecode(
      encodeKeyInputJson(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.enter,
          logicalKey: LogicalKeyboardKey.enter,
          timeStamp: Duration.zero,
        ),
      )!,
    ) as Map<String, dynamic>;
    expect(enterJson, {
      'kind': 'key',
      'down': true,
      'press': false,
      'control_key': 'return',
      'chr': null,
      'unicode': null,
      'modifiers': <String>[],
    });

    final charJson = jsonDecode(
      encodeKeyInputJson(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyA,
          logicalKey: LogicalKeyboardKey.keyA,
          character: 'a',
          timeStamp: Duration.zero,
        ),
      )!,
    ) as Map<String, dynamic>;
    expect(charJson, {
      'kind': 'key',
      'down': true,
      'press': false,
      'control_key': null,
      'chr': 97,
      'unicode': 'a',
      'modifiers': <String>[],
    });
  });

  test('RemoteClientPrefsController persists settings & saved passwords across restart and auto-applies on peer_info', () async {
    final sharedPrefs = MemoryAppPreferences();

    // First app session: change quality/display/favorites/recents and save a Direct LAN password.
    final c1 = ProviderContainer(
      overrides: [
        appPreferencesProvider.overrideWithValue(sharedPrefs),
        rustCoreServiceProvider.overrideWithValue(_FakeRustCore()),
      ],
    );
    final p1 = c1.read(remoteClientPrefsProvider.notifier);
    p1.update(
      qualityPreset: 'saver',
      customQuality: 60,
      customFps: 15,
      adaptiveBitrate: false,
      maxWidth: 960,
      preferredCodec: 'vp9',
      viewMode: 'original',
      showRemoteCursor: false,
      showQualityHud: false,
      muteAudioOnConnect: true,
      blockInputOnConnect: true,
      privacyCurtainOnConnect: true,
      trackpadSpeed: 140,
    );
    p1.toggleFavorite('190313878');
    p1.recordRecent('10.0.1.160', hostname: 'PC-160', ipAddress: '10.0.1.160');
    await p1.saveDevicePassword('10.0.1.160', 'SavedLanPw#1');
    c1.dispose();

    // Simulated restart: fresh ProviderContainer reading from the same AppPreferences store.
    final fakeRust = _FakeRustCore();
    final c2 = ProviderContainer(
      overrides: [
        appPreferencesProvider.overrideWithValue(sharedPrefs),
        rustCoreServiceProvider.overrideWithValue(fakeRust),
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
    addTearDown(c2.dispose);

    final restored = c2.read(remoteClientPrefsProvider);
    expect(restored.qualityPreset, 'saver');
    expect(restored.customQuality, 60);
    expect(restored.customFps, 15);
    expect(restored.adaptiveBitrate, isFalse);
    expect(restored.maxWidth, 960);
    expect(restored.preferredCodec, 'vp9');
    expect(restored.viewMode, 'original');
    expect(restored.showRemoteCursor, isFalse);
    expect(restored.showQualityHud, isFalse);
    expect(restored.muteAudioOnConnect, isTrue);
    expect(restored.blockInputOnConnect, isTrue);
    expect(restored.privacyCurtainOnConnect, isTrue);
    expect(restored.trackpadSpeed, 140);
    expect(restored.favoriteCodes, {'190313878'});
    expect(restored.recentPeers.single.deviceCode, '10.0.1.160');
    expect(restored.savedPasswordTargets, {'10.0.1.160'});
    expect(
      c2.read(remoteClientPrefsProvider.notifier).getSavedPassword('10.0.1.160'),
      'SavedLanPw#1',
    );

    // Connect and emit peer_info -> controller must auto-apply saved quality + options.
    final sessionCtrl = c2.read(remoteSessionProvider.notifier);
    await sessionCtrl.connectByDeviceCode('10.0.1.160', password: 'SavedLanPw#1');
    fakeRust.pendingEvents.add(
      RemoteEventSnapshot(
        target: '10.0.1.160',
        kind: 'peer_info',
        dataJson: jsonEncode({
          'device_code': '10.0.1.160',
          'displays': [
            {
              'index': 0,
              'width': 1920,
              'height': 1080,
              'name': 'D1',
              'resolutions': [],
            },
          ],
        }),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));

    expect(
      fakeRust.controlPayloads.any(
        (p) =>
            p['type'] == 'set_quality' &&
            p['quality'] == 'saver' &&
            p['custom_quality'] == 60 &&
            p['fps'] == 15 &&
            p['adaptive_bitrate'] == false &&
            p['max_width'] == 960 &&
            p['codec'] == 'vp9',
      ),
      isTrue,
    );
    expect(
      fakeRust.controlPayloads.any(
        (p) => p['type'] == 'toggle_option' && p['name'] == 'block_input' && p['value'] == true,
      ),
      isTrue,
    );
    expect(
      fakeRust.controlPayloads.any(
        (p) => p['type'] == 'toggle_option' && p['name'] == 'privacy_mode' && p['value'] == true,
      ),
      isTrue,
    );
    sessionCtrl.disconnectSession('10.0.1.160');

    // Remove saved password cleans it out immediately.
    await c2.read(remoteClientPrefsProvider.notifier).removeDevicePassword('10.0.1.160');
    expect(c2.read(remoteClientPrefsProvider).savedPasswordTargets, isEmpty);
    expect(
      c2.read(remoteClientPrefsProvider.notifier).getSavedPassword('10.0.1.160'),
      isNull,
    );
  });
}
