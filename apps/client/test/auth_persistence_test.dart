import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:bvdkkh_workspace/data/local/db/app_database.dart';
import 'package:bvdkkh_workspace/data/local/preferences/app_preferences.dart';
import 'package:bvdkkh_workspace/data/remote/rust_core_service.dart';
import 'package:bvdkkh_workspace/data/repositories/chat_repository.dart';
import 'package:bvdkkh_workspace/domain/models/staff_user.dart';
import 'package:bvdkkh_workspace/features/auth/providers/auth_providers.dart';
import 'package:bvdkkh_workspace/features/bootstrap/presentation/splash_loading_screen.dart';
import 'package:bvdkkh_workspace/features/chat/providers/chat_providers.dart';
import 'package:bvdkkh_workspace/main.dart';

import 'helpers/fake_live_lan_rust_core.dart';

void main() {
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.record/messages'),
          (call) async => null,
        );
  });

  tearDownAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('com.llfbandit.record/messages'),
          null,
        );
  });

  testWidgets(
    'login saves session & credentials, logout keeps prefill until cleared',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = MemoryAppPreferences();

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appPreferencesProvider.overrideWithValue(prefs),
          rustCoreServiceProvider.overrideWithValue(
            FakeLiveLanRustCoreService(),
          ),
        ],
      );

      await tester.runAsync(() async {
        await ChatRepository(
          database: db,
          preferences: prefs,
          rustCore: const DartFallbackRustCoreService(),
        ).seedDemoHospitalDataIfEmpty();
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const HospitalChatApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Tin nhắn'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('employee_code_field')),
        'BS0012',
      );
      await tester.enterText(
        find.byKey(const Key('password_field')),
        'Secret#2026',
      );
      // keep_signed_in_checkbox defaults to true; check remember_credentials_checkbox
      await tester.tap(find.byKey(const Key('remember_credentials_checkbox')));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Đăng nhập'));
      await tester.pumpAndSettle(const Duration(milliseconds: 500));

      expect(prefs.hasSavedSession, isTrue);
      expect(prefs.savedEmployeeCode, 'BS0012');
      // Passwords are never persisted to disk for healthcare security Level 1.
      expect(prefs.savedPassword, isEmpty);
      expect(find.text('THIẾT BỊ NÀY / YOUR DESK'), findsOneWidget);
      await tester.tap(find.byTooltip('Tin nhắn'));
      await tester.pumpAndSettle();
      expect(find.text('Khoa Cấp cứu — Trực 24/7'), findsWidgets);

      // Sign out for shift change -> session cleared, employee code remains pre-filled
      await tester.runAsync(() async {
        await container
            .read(authControllerProvider.notifier)
            .signOutForShiftChange();
      });
      await tester.pumpAndSettle();

      expect(prefs.hasSavedSession, isFalse);
      expect(prefs.hasSavedCredentials, isTrue);

      await tester.tap(find.byTooltip('Tin nhắn'));
      await tester.pumpAndSettle();

      final codeField = tester.widget<TextField>(
        find.byKey(const Key('employee_code_field')),
      );
      final passField = tester.widget<TextField>(
        find.byKey(const Key('password_field')),
      );
      expect(codeField.controller?.text, 'BS0012');
      expect(passField.controller?.text, isEmpty);

      // Clear saved credentials button removes them completely
      await tester.tap(find.byKey(const Key('clear_saved_credentials_btn')));
      await tester.pumpAndSettle();

      expect(prefs.hasSavedCredentials, isFalse);
      expect(prefs.savedEmployeeCode, isEmpty);
      expect(prefs.savedPassword, isEmpty);
      expect(codeField.controller?.text, isEmpty);
      expect(passField.controller?.text, isEmpty);

      // Quick-lock PIN is stored hashed with SHA-256 and device salt.
      await prefs.setQuickLockPin('2468');
      expect(prefs.quickLockPin, startsWith('sha256:'));
      expect(prefs.quickLockPin.contains('2468'), isFalse);
      expect(prefs.verifyQuickLockPin('2468'), isTrue);
      expect(prefs.verifyQuickLockPin('1111'), isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(Duration.zero);
    },
  );

  testWidgets(
    'bootstrap automatically restores saved session straight into workspace',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = MemoryAppPreferences();
      const savedUser = StaffUser(
        id: 'local-BS0099',
        employeeCode: 'BS0099',
        fullName: 'BS. Lê Tự Động',
        title: 'Bác sĩ Cấp cứu',
        departmentId: 'dept-cc',
        role: UserRole.doctor,
        presence: PresenceStatus.onDuty,
      );
      await prefs.saveAuthSession(
        user: savedUser,
        isLiveServerMode: true,
        accessToken: 'test-access-BS0099',
        refreshToken: 'test-refresh-BS0099',
      );
      await tester.runAsync(() async {
        await ChatRepository(
          database: db,
          preferences: prefs,
          rustCore: const DartFallbackRustCoreService(),
        ).seedDemoHospitalDataIfEmpty();
      });

      await tester.pumpWidget(
        HospitalBootstrapApp(
          openPreferences: () async => prefs,
          initRustCore: () async => FakeLiveLanRustCoreService(),
          openDatabase: () => db,
          checkServerHealth: (_, _) async => false,
          stepDelay: Duration.zero,
          completionDelay: Duration.zero,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Đăng nhập nhân viên'), findsNothing);
      expect(find.text('THIẾT BỊ NÀY / YOUR DESK'), findsOneWidget);
      await tester.tap(find.byTooltip('Tin nhắn'));
      await tester.pumpAndSettle();
      expect(find.text('Khoa Cấp cứu — Trực 24/7'), findsWidgets);

      // Flush Drift stream-close timers before test invariants check.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    },
  );

  testWidgets(
    'unchecking keepSignedIn skips session persistence and unchecking remember clears saved creds',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = MemoryAppPreferences();
      await prefs.saveCredentials(
        employeeCode: 'NV0077',
        password: 'OldPassword#1',
      );

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appPreferencesProvider.overrideWithValue(prefs),
          rustCoreServiceProvider.overrideWithValue(
            FakeLiveLanRustCoreService(),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const HospitalChatApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Tin nhắn'));
      await tester.pumpAndSettle();

      // Uncheck both options
      await tester.tap(find.byKey(const Key('keep_signed_in_checkbox')));
      await tester.tap(find.byKey(const Key('remember_credentials_checkbox')));
      await tester.pumpAndSettle();

      expect(prefs.hasSavedCredentials, isFalse);

      await tester.enterText(
        find.byKey(const Key('employee_code_field')),
        'NV0077',
      );
      await tester.enterText(
        find.byKey(const Key('password_field')),
        'NewPassword#2',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Đăng nhập'));
      await tester.pumpAndSettle(const Duration(milliseconds: 500));

      expect(prefs.keepSignedIn, isFalse);
      expect(prefs.hasSavedSession, isFalse);
      expect(prefs.hasSavedCredentials, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      await tester.pump(Duration.zero);
    },
  );

  testWidgets(
    'toggling keepSignedIn off in Settings clears the saved session',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = MemoryAppPreferences();

      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appPreferencesProvider.overrideWithValue(prefs),
          rustCoreServiceProvider.overrideWithValue(
            FakeLiveLanRustCoreService(),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.runAsync(() async {
        await ChatRepository(
          database: db,
          preferences: prefs,
          rustCore: const DartFallbackRustCoreService(),
        ).seedDemoHospitalDataIfEmpty();
        await container
            .read(authControllerProvider.notifier)
            .signInWithEmployeeCode(
              employeeCode: 'NV001',
              password: 'Password123',
              keepSignedIn: true,
              rememberCredentials: true,
            );
      });
      expect(prefs.hasSavedSession, isTrue);
      expect(prefs.hasSavedCredentials, isTrue);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const HospitalChatApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Cài đặt (Ctrl+,)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bảo mật & Khóa nhanh'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('keep_signed_in_settings_switch')));
      await tester.pumpAndSettle();

      expect(prefs.keepSignedIn, isFalse);
      expect(prefs.hasSavedSession, isFalse);

      await tester.ensureVisible(
        find.byKey(const Key('settings_clear_saved_creds_btn')),
      );
      await tester.tap(find.byKey(const Key('settings_clear_saved_creds_btn')));
      await tester.pumpAndSettle();

      expect(prefs.hasSavedCredentials, isFalse);
    },
  );

  testWidgets(
    'bootstrap forwards pinned CA PEM to default health check client',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final caBytes = Uint8List.fromList('---TEST CA---'.codeUnits);
      final prefs = MemoryAppPreferences(pinnedCaPem: caBytes);
      final RustCoreService rustCore = _RecordingHealthRustCoreService();

      await tester.pumpWidget(
        HospitalBootstrapApp(
          openPreferences: () async => prefs,
          initRustCore: () async => rustCore,
          openDatabase: () => db,
          stepDelay: Duration.zero,
          completionDelay: Duration.zero,
        ),
      );
      await tester.pumpAndSettle();

      final recorder = rustCore as _RecordingHealthRustCoreService;
      expect(recorder.lastPinnedCaPem, equals(caBytes));
      expect(recorder.lastUrl, 'https://workspace.bvdkkh.local/api/v1/health');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    },
  );

  test(
    'signInWithEmployeeCode fails closed when LAN server is unreachable',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = MemoryAppPreferences();
      final container = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          appPreferencesProvider.overrideWithValue(prefs),
          rustCoreServiceProvider.overrideWithValue(
            FakeLiveLanRustCoreService(serverReachable: false),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ok = await container
          .read(authControllerProvider.notifier)
          .signInWithEmployeeCode(
            employeeCode: 'ADMIN001',
            password: 'Password123',
          );
      final session = container.read(authControllerProvider);
      expect(ok, isFalse);
      expect(session.isAuthenticated, isFalse);
      expect(session.errorMessage, contains('Không thể kết nối máy chủ LAN'));
      expect(prefs.hasSavedSession, isFalse);
    },
  );

  testWidgets(
    'bootstrap purges stale non-live offline preview session automatically',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = MemoryAppPreferences();
      const staleUser = StaffUser(
        id: 'local-ADMIN001',
        employeeCode: 'ADMIN001',
        fullName: 'Quản trị viên CNTT',
        title: 'Trưởng phòng CNTT',
        departmentId: 'dept-cntt',
        role: UserRole.admin,
        presence: PresenceStatus.onDuty,
      );
      await prefs.saveAuthSession(user: staleUser, isLiveServerMode: false);
      expect(prefs.hasSavedSession, isTrue);

      await tester.pumpWidget(
        HospitalBootstrapApp(
          openPreferences: () async => prefs,
          initRustCore: () async =>
              FakeLiveLanRustCoreService(serverReachable: false),
          openDatabase: () => db,
          checkServerHealth: (_, _) async => false,
          stepDelay: Duration.zero,
          completionDelay: Duration.zero,
        ),
      );
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 200)),
      );
      await tester.pumpAndSettle();

      expect(prefs.hasSavedSession, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    },
  );
}

final class _RecordingHealthRustCoreService
    extends DartFallbackRustCoreService {
  Uint8List? lastPinnedCaPem;
  String? lastUrl;

  @override
  Future<LanHttpResult> lanHttpRequest({
    required String method,
    required String url,
    String? bearerToken,
    String? bodyJson,
    Uint8List? pinnedCaPem,
  }) async {
    lastUrl = url;
    lastPinnedCaPem = pinnedCaPem;
    return const LanHttpResult(
      statusCode: 200,
      body: '{"status":"ok","version":"0.4.0"}',
    );
  }
}
