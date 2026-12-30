import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:bvdkkh_workspace/core/services/client_log_service.dart';
import 'package:bvdkkh_workspace/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace/data/local/db/app_database.dart';
import 'package:bvdkkh_workspace/data/local/preferences/app_preferences.dart';
import 'package:bvdkkh_workspace/features/admin/presentation/audit_log_tab.dart';
import 'package:bvdkkh_workspace/features/admin/providers/admin_providers.dart';
import 'package:bvdkkh_workspace/features/auth/providers/auth_providers.dart';
import 'package:bvdkkh_workspace/features/chat/providers/chat_providers.dart';
import 'package:path/path.dart' as p;

import 'helpers/fake_live_lan_rust_core.dart';

void main() {
  test('ClientLogService redacts secrets, rotates files, and exports bundle', () async {
    final tempDir = await Directory.systemTemp.createTemp('bvdkkh_client_log_');
    try {
      final logger = ClientLogService.instance;
      await logger.init(
        overrideLogsDir: tempDir,
        maxFileBytes: 220,
        retentionDays: 14,
      );

      // Write an expired log file that should be pruned on init/next rollover
      final expired = File(p.join(tempDir.path, 'client-2020-01-01.jsonl'));
      await expired.writeAsString('{"msg":"old"}\n');
      await logger.init(
        overrideLogsDir: tempDir,
        maxFileBytes: 220,
        retentionDays: 14,
      );
      expect(await expired.exists(), isFalse);

      logger.warn(
        'auth',
        'Login failed Authorization: Bearer eyJhbGciOiJFZERTQSJ9.secret.sig {"password":"SuperSecret!","refresh_token":"rt_123"}',
        requestId: 'req-abc-123',
      );
      logger.error(
        'api',
        'POST /api/v1/auth/login activation_code=ACT999999999 failed',
      );
      await logger.flush();

      final logFiles = await tempDir
          .list()
          .where((e) => e is File && e.path.endsWith('.jsonl'))
          .cast<File>()
          .toList();
      expect(logFiles.length, greaterThanOrEqualTo(2));

      final combined = (await Future.wait(logFiles.map((f) => f.readAsString())))
          .join('\n');
      expect(combined, contains('[REDACTED]'));
      expect(combined, isNot(contains('SuperSecret!')));
      expect(combined, isNot(contains('rt_123')));
      expect(combined, isNot(contains('ACT999999999')));
      expect(combined, isNot(contains('eyJhbGciOiJFZERTQSJ9')));

      final exportPath = p.join(tempDir.path, 'diag.log');
      final exported = await logger.exportDiagnosticBundle(
        exportPath,
        metadata: {'app_version': '0.1.0'},
      );
      expect(await exported.exists(), isTrue);
      final exportContent = await exported.readAsString();
      expect(exportContent, contains('BVDKKH Workspace Client Diagnostic Log'));
      expect(exportContent, contains('req-abc-123'));
      expect(exportContent, isNot(contains('SuperSecret!')));
    } finally {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    }
  });

  testWidgets('AuditLogTab renders KPIs, verifies chain, and opens detail dialog', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final prefs = MemoryAppPreferences();
    final fakeRust = FakeLiveLanRustCoreService(
      auditItems: [
        {
          'id': 'audit-test-1',
          'seq_no': 1,
          'actor_employee_code': 'NV001',
          'actor_full_name': 'Nhân viên Kiểm thử',
          'actor_ip': '172.16.3.50',
          'user_agent': 'BVDKKH Workspace Test',
          'request_id': 'req-test-0001',
          'category': 'auth',
          'severity': 'warning',
          'outcome': 'failure',
          'action': 'auth.login_failed',
          'target_type': 'user',
          'metadata_json': '{"employee_code":"NV001","reason":"bad_password"}',
          'prev_hash':
              '0000000000000000000000000000000000000000000000000000000000000000',
          'entry_hash':
              'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        },
      ],
    );

    final container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        appPreferencesProvider.overrideWithValue(prefs),
        rustCoreServiceProvider.overrideWithValue(fakeRust),
      ],
    );

    await tester.runAsync(() async {
      await container
          .read(authControllerProvider.notifier)
          .signInWithEmployeeCode(
            employeeCode: 'ADMIN001',
            password: 'Password123',
          );
      await container.read(auditLogsProvider.notifier).refreshFromServer();
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: AuditLogTab()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Sự kiện 24h'), findsOneWidget);
    expect(find.text('Cảnh báo'), findsOneWidget);
    expect(find.text('Nghiêm trọng'), findsOneWidget);
    expect(find.text('Thất bại / Bị chặn'), findsOneWidget);
    expect(find.text('Đăng nhập thất bại'), findsOneWidget);

    await tester.tap(find.text('Kiểm tra toàn vẹn'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Chuỗi băm SHA-256 toàn vẹn'), findsWidgets);

    await tester.tap(find.text('Đăng nhập thất bại'));
    await tester.pumpAndSettle();
    expect(find.text('Chuỗi băm SHA-256 (Tamper-Evident)'), findsOneWidget);
    expect(find.text('entry_hash'), findsOneWidget);
    expect(find.text('prev_hash'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(Duration.zero);
  });
}
