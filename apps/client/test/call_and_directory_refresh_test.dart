import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:bvdkkh_workspace/core/services/desktop_system_service.dart';
import 'package:bvdkkh_workspace/core/services/sound_alert_service.dart';
import 'package:bvdkkh_workspace/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace/data/local/db/app_database.dart';
import 'package:bvdkkh_workspace/data/local/preferences/app_preferences.dart';
import 'package:bvdkkh_workspace/data/remote/realtime_sync_service.dart';
import 'package:bvdkkh_workspace/data/remote/rust_core_service.dart';
import 'package:bvdkkh_workspace/data/repositories/chat_repository.dart';
import 'package:bvdkkh_workspace/domain/models/call_models.dart';
import 'package:bvdkkh_workspace/domain/models/staff_user.dart';
import 'package:bvdkkh_workspace/features/auth/providers/auth_providers.dart';
import 'package:bvdkkh_workspace/features/call/providers/call_providers.dart';
import 'package:bvdkkh_workspace/features/chat/presentation/chat_shell_screen.dart';
import 'package:bvdkkh_workspace/features/chat/providers/chat_providers.dart';
import 'package:bvdkkh_workspace/features/org/presentation/org_directory_screen.dart';
import 'package:bvdkkh_workspace/features/settings/providers/settings_providers.dart';

final class _FakeSoundAlertService extends SoundAlertService {
  int startRingtoneCalls = 0;
  int stopRingtoneCalls = 0;

  @override
  Future<void> startCallRingtone(AppSettings settings) async {
    startRingtoneCalls++;
  }

  @override
  Future<void> stopCallRingtone() async {
    stopRingtoneCalls++;
  }

  @override
  Future<void> resetPlayers() async {}

  @override
  Future<void> dispose() async {}
}

final class _FakeDesktopAdapter implements DesktopSystemPlatformAdapter {
  int showWindowCalls = 0;
  bool? lastShowWindowUrgent;
  final List<bool> flashCalls = <bool>[];
  final List<bool> fullscreenCalls = <bool>[];
  int nativeRingtoneStarted = 0;
  int nativeRingtoneStopped = 0;

  @override
  Future<bool> setRunInBackground(bool enabled) async => true;

  @override
  Future<bool> setLaunchAtStartup({
    required bool enabled,
    required bool minimized,
  }) async => true;

  @override
  Future<bool> getLaunchAtStartup() async => false;

  @override
  Future<void> showWindow({bool urgent = false}) async {
    showWindowCalls++;
    lastShowWindowUrgent = urgent;
  }

  @override
  Future<void> flashWindow(bool start) async {
    flashCalls.add(start);
  }

  @override
  Future<void> setFullscreen(bool enabled) async {
    fullscreenCalls.add(enabled);
  }

  @override
  Future<void> showTrayBalloon({
    required String title,
    required String message,
    bool playSound = false,
  }) async {}

  @override
  Future<bool> startNativeRingtone() async {
    nativeRingtoneStarted++;
    return true;
  }

  @override
  Future<void> stopNativeRingtone() async {
    nativeRingtoneStopped++;
  }

  @override
  Future<void> hideToTray() async {}

  @override
  Future<void> quitApplication() async {}

  @override
  Future<void> setTrayTooltip(String text) async {}

  @override
  Future<bool> getStartedMinimized() async => false;

  @override
  void setOnTrayCheckUpdate(void Function()? callback) {}

  @override
  void setOnOpenSupportDialog(void Function()? callback) {}

  @override
  void clearOnOpenSupportDialog(void Function() callback) {}

  @override
  void setOnTogglePrivacyCurtain(void Function()? callback) {}
}

final class _RecordingRustCore extends DartFallbackRustCoreService {
  _RecordingRustCore({required this.peerId, required this.deptId});

  final String peerId;
  final String deptId;
  final List<({String method, String url, String? body})> requests = [];
  final List<String> wsSent = [];
  final _wsController = StreamController<String>.broadcast();

  static const String createdConvUuid = '01950000-0000-7000-8000-00000000abcd';

  @override
  Future<LanHttpResult> lanHttpRequest({
    required String method,
    required String url,
    String? bearerToken,
    String? bodyJson,
    Uint8List? pinnedCaPem,
  }) async {
    requests.add((method: method, url: url, body: bodyJson));
    final uri = Uri.parse(url);
    if (uri.path == '/api/v1/conversations' && method == 'POST') {
      return LanHttpResult(
        statusCode: 200,
        body: jsonEncode({
          'id': createdConvUuid,
          'conv_type': 'direct',
          'title': 'BS. Phạm Đăng Lộc',
          'department_id': deptId,
          'peer_user_id': peerId,
          'is_e2ee': false,
          'last_seq_id': 0,
          'unread_count': 0,
          'member_count': 2,
        }),
      );
    }
    if (uri.path == '/api/v1/calls/token' && method == 'POST') {
      final decoded = jsonDecode(bodyJson ?? '{}') as Map<String, dynamic>;
      final convId = decoded['conversation_id'] as String? ?? '';
      if (convId.startsWith('direct-')) {
        return const LanHttpResult(
          statusCode: 422,
          body: '{"error":{"message":"Failed to deserialize conversation_id"}}',
        );
      }
      return const LanHttpResult(
        statusCode: 503,
        body: '{"error":{"message":"LiveKit offline in widget test"}}',
      );
    }
    if (uri.path == '/api/v1/org/departments') {
      return LanHttpResult(
        statusCode: 200,
        body: jsonEncode([
          {
            'id': deptId,
            'code': 'CC',
            'name': 'Khoa Cấp cứu',
            'sort_order': 1,
            'unit_type': 'khoa',
            'description': '',
            'is_active': true,
          },
        ]),
      );
    }
    if (uri.path == '/api/v1/org/staff') {
      return LanHttpResult(
        statusCode: 200,
        body: jsonEncode([
          {
            'id': peerId,
            'employee_code': 'BS0099',
            'full_name': 'BS. Phạm Đăng Lộc',
            'title': 'Bác sĩ điều trị',
            'department_id': deptId,
            'role': 'doctor',
            'presence': 'online',
            'position_name': 'Bác sĩ',
            'avatar_version': 0,
          },
        ]),
      );
    }
    if (uri.path == '/api/v1/calls/history') {
      return const LanHttpResult(statusCode: 200, body: '[]');
    }
    if (uri.path == '/api/v1/conversations' && method == 'GET') {
      return const LanHttpResult(statusCode: 200, body: '[]');
    }
    if (uri.path.endsWith('/messages') && method == 'GET') {
      return const LanHttpResult(statusCode: 200, body: '[]');
    }
    return const LanHttpResult(statusCode: 200, body: '{}');
  }

  @override
  Stream<String> connectWsStream({
    required String wsUrl,
    required String bearerToken,
    Uint8List? pinnedCaPem,
  }) => _wsController.stream;

  @override
  Future<void> wsSendEvent(String eventJson) async {
    wsSent.add(eventJson);
  }

  @override
  Future<void> wsDisconnect() async {}

  Future<void> dispose() => _wsController.close();
}

void main() {
  test(
    'RealtimeSyncService triggers directory refresh on directory_updated and unknown presence users',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = ChatRepository(
        database: db,
        preferences: MemoryAppPreferences(),
        rustCore: const DartFallbackRustCoreService(),
      );
      await repo.seedDemoHospitalDataIfEmpty();

      final sync = RealtimeSyncService(
        database: db,
        rustCore: const DartFallbackRustCoreService(),
      );
      final reasons = <String>[];
      sync.onDirectoryRefreshRequested = (reason) async {
        reasons.add(reason);
      };

      await sync.handleIncomingJsonForTesting(
        '{"event":"directory_updated","payload":{"reason":"user_activated"}}',
      );
      await Future<void>.delayed(Duration.zero);
      expect(reasons, contains('user_activated'));

      await sync.handleIncomingJsonForTesting(
        '{"event":"presence_update","payload":{"user_id":"new-user-999","presence":"online"}}',
      );
      await Future<void>.delayed(Duration.zero);
      expect(reasons, contains('unknown_presence_user'));

      await sync.handleIncomingJsonForTesting(
        '{"event":"presence_snapshot","payload":{"statuses":[{"user_id":"u-bs-1","presence":"online"},{"user_id":"new-snap-user","presence":"busy"}]}}',
      );
      await Future<void>.delayed(Duration.zero);
      expect(reasons, contains('unknown_snapshot_user'));

      await db.close();
    },
  );

  testWidgets(
    'OrgDirectoryScreen direct call creates real UUID conversation instead of direct-<id>',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const meId = '01950000-0000-7000-8000-000000000001';
      const peerId = '01950000-0000-7000-8000-000000000002';
      const deptId = '01950000-0000-7000-8000-000000000010';

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final prefs = MemoryAppPreferences();
      final core = _RecordingRustCore(peerId: peerId, deptId: deptId);
      final fakeDesktop = _FakeDesktopAdapter();
      final fakeSound = _FakeSoundAlertService();
      addTearDown(() async {
        await core.dispose();
        await db.close();
      });

      await db.replaceDepartments([
        LocalDepartmentsCompanion.insert(
          id: deptId,
          code: 'CC',
          name: 'Khoa Cấp cứu',
        ),
      ]);
      await db.replaceUsers([
        LocalUsersCompanion.insert(
          id: peerId,
          employeeCode: 'BS0099',
          fullName: 'BS. Phạm Đăng Lộc',
          fullNameNormalized: 'bs. pham dang loc',
          departmentId: deptId,
          role: 'doctor',
        ),
      ]);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appPreferencesProvider.overrideWithValue(prefs),
          rustCoreServiceProvider.overrideWithValue(core),
          desktopSystemServiceProvider.overrideWithValue(
            DesktopSystemService(adapter: fakeDesktop),
          ),
          soundAlertServiceProvider.overrideWithValue(fakeSound),
          initialAuthSessionProvider.overrideWithValue(
            const AuthSession(
              user: StaffUser(
                id: meId,
                employeeCode: 'BS0001',
                fullName: 'BS. Test',
                title: 'Bác sĩ',
                departmentId: deptId,
                role: UserRole.doctor,
              ),
              accessToken: 'tok-test',
              isLiveServerMode: true,
              isLocked: false,
            ),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(body: OrgDirectoryScreen(onOpenChat: () {})),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Gọi nội bộ (LiveKit LAN)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final callTokenReq = core.requests.where(
        (r) => r.url.endsWith('/api/v1/calls/token'),
      );
      expect(callTokenReq, isNotEmpty);
      final reqBody =
          jsonDecode(callTokenReq.first.body!) as Map<String, dynamic>;
      expect(reqBody['conversation_id'], _RecordingRustCore.createdConvUuid);
      expect(
        (reqBody['conversation_id'] as String).startsWith('direct-'),
        isFalse,
      );
      expect(container.read(callControllerProvider), isA<CallIdle>());
      expect(find.textContaining('Lỗi khởi tạo cuộc gọi'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(const Duration(milliseconds: 10));
    },
  );

  testWidgets(
    'incoming offer_ring wakes window, flashes taskbar, and renders overlay even when quick-locked',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const meId = '01950000-0000-7000-8000-000000000001';
      const deptId = '01950000-0000-7000-8000-000000000010';
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final prefs = MemoryAppPreferences();
      final fakeDesktop = _FakeDesktopAdapter();
      final fakeSound = _FakeSoundAlertService();
      addTearDown(db.close);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appPreferencesProvider.overrideWithValue(prefs),
          rustCoreServiceProvider.overrideWithValue(
            const DartFallbackRustCoreService(),
          ),
          desktopSystemServiceProvider.overrideWithValue(
            DesktopSystemService(adapter: fakeDesktop),
          ),
          soundAlertServiceProvider.overrideWithValue(fakeSound),
          initialAuthSessionProvider.overrideWithValue(
            const AuthSession(
              user: StaffUser(
                id: meId,
                employeeCode: 'BS0001',
                fullName: 'BS. Test',
                title: 'Bác sĩ',
                departmentId: deptId,
                role: UserRole.doctor,
              ),
              isLiveServerMode: false,
              isLocked: true,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const ChatShellScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Ứng dụng đang khóa nhanh'), findsOneWidget);

      await container.read(callControllerProvider.notifier).handleRemoteCallSignal({
        'signal': 'offer_ring',
        'call_id': 'call-in-1',
        'conversation_id': 'conv-1',
        'from_name': 'BS. Nguyễn Lan Anh',
        'media_type': 'audio',
      });
      await tester.pump();

      expect(fakeDesktop.showWindowCalls, greaterThanOrEqualTo(1));
      expect(fakeDesktop.lastShowWindowUrgent, isTrue);
      expect(fakeDesktop.flashCalls, contains(true));
      expect(fakeSound.startRingtoneCalls, 1);
      expect(container.read(callControllerProvider), isA<CallRinging>());
      expect(find.text('Cuộc gọi nội bộ đến'), findsOneWidget);
      expect(find.text('BS. Nguyễn Lan Anh'), findsOneWidget);
      expect(find.text('Nghe máy'), findsOneWidget);

      await container.read(callControllerProvider.notifier).declineIncoming();
      await tester.pump();
      expect(fakeDesktop.flashCalls.last, isFalse);
      expect(fakeSound.stopRingtoneCalls, greaterThanOrEqualTo(1));
      expect(container.read(callControllerProvider), isA<CallIdle>());
    },
  );

  testWidgets(
    'video call toggles fullscreen via button and exits cleanly on endCall',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const meId = '01950000-0000-7000-8000-000000000001';
      const deptId = '01950000-0000-7000-8000-000000000010';
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final prefs = MemoryAppPreferences();
      final fakeDesktop = _FakeDesktopAdapter();
      final fakeSound = _FakeSoundAlertService();
      addTearDown(db.close);

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appPreferencesProvider.overrideWithValue(prefs),
          rustCoreServiceProvider.overrideWithValue(
            const DartFallbackRustCoreService(),
          ),
          desktopSystemServiceProvider.overrideWithValue(
            DesktopSystemService(adapter: fakeDesktop),
          ),
          soundAlertServiceProvider.overrideWithValue(fakeSound),
          initialAuthSessionProvider.overrideWithValue(
            const AuthSession(
              user: StaffUser(
                id: meId,
                employeeCode: 'BS0001',
                fullName: 'BS. Test',
                title: 'Bác sĩ',
                departmentId: deptId,
                role: UserRole.doctor,
              ),
              isLiveServerMode: false,
              isLocked: false,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const ChatShellScreen(),
          ),
        ),
      );
      await tester.pump();

      await container.read(callControllerProvider.notifier).startCall(
            conversationId: 'conv-video-fs',
            peerName: 'BS. Hội chẩn',
            mediaType: CallMediaType.video,
          );
      await tester.pump();

      final fsBtn = find.byKey(const Key('call_fullscreen_btn'));
      expect(fsBtn, findsOneWidget);
      expect(find.byIcon(Icons.fullscreen_outlined), findsOneWidget);

      await tester.tap(fsBtn);
      await tester.pump();
      expect(fakeDesktop.fullscreenCalls.last, isTrue);
      expect(find.byIcon(Icons.fullscreen_exit_outlined), findsNWidgets(2));

      await tester.tap(fsBtn);
      await tester.pump();
      expect(fakeDesktop.fullscreenCalls.last, isFalse);
      expect(find.byIcon(Icons.fullscreen_outlined), findsOneWidget);

      await tester.tap(fsBtn);
      await tester.pump();
      expect(fakeDesktop.fullscreenCalls.last, isTrue);
      await container.read(callControllerProvider.notifier).endCall();
      await tester.pump();
      expect(fakeDesktop.fullscreenCalls.last, isFalse);
      expect(container.read(callControllerProvider), isA<CallIdle>());
    },
  );
}
