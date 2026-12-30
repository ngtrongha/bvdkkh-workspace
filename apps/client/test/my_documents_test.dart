import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:bvdkkh_workspace/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace/data/local/db/app_database.dart';
import 'package:bvdkkh_workspace/data/local/preferences/app_preferences.dart';
import 'package:bvdkkh_workspace/domain/models/admin_models.dart';
import 'package:bvdkkh_workspace/domain/models/document_models.dart';
import 'package:bvdkkh_workspace/domain/models/message_media_codec.dart';
import 'package:bvdkkh_workspace/domain/models/staff_user.dart';
import 'package:bvdkkh_workspace/features/admin/presentation/admin_provisioning_screen.dart';
import 'package:bvdkkh_workspace/features/auth/providers/auth_providers.dart';
import 'package:bvdkkh_workspace/features/chat/providers/chat_providers.dart';
import 'package:bvdkkh_workspace/features/documents/presentation/my_documents_screen.dart';
import 'package:bvdkkh_workspace/features/documents/providers/documents_providers.dart';

import 'helpers/fake_live_lan_rust_core.dart';

void main() {
  test('MessageMediaCodec formats bytes (B/KB/MB/GB) and maps legacy/archive MIMEs', () {
    expect(MessageMediaCodec.formatBytes(512), '512 B');
    expect(MessageMediaCodec.formatBytes(2048), '2.0 KB');
    expect(MessageMediaCodec.formatBytes(100 * 1024 * 1024), '100.0 MB');
    expect(MessageMediaCodec.formatBytes(1024 * 1024 * 1024), '1 GB');
    expect(MessageMediaCodec.formatBytes((1.5 * 1024 * 1024 * 1024).round()), '1.50 GB');

    expect(MessageMediaCodec.mimeFromExtension('phac_do.doc'), 'application/msword');
    expect(MessageMediaCodec.mimeFromExtension('bang.xls'), 'application/vnd.ms-excel');
    expect(MessageMediaCodec.mimeFromExtension('slide.ppt'), 'application/vnd.ms-powerpoint');
    expect(MessageMediaCodec.mimeFromExtension('ho_so.rar'), 'application/vnd.rar');
    expect(MessageMediaCodec.mimeFromExtension('backup.7z'), 'application/x-7z-compressed');
  });

  test('StorageQuotaInfo thresholds and remainingBytes calculations', () {
    const qOk = StorageQuotaInfo(usedBytes: 50 * 1024 * 1024);
    expect(qOk.quotaBytes, kDefaultStorageQuotaBytes);
    expect(qOk.isNearQuota, isFalse);
    expect(qOk.isOverQuota, isFalse);
    expect(qOk.remainingBytes, 50 * 1024 * 1024);

    const qNear = StorageQuotaInfo(usedBytes: 85 * 1024 * 1024);
    expect(qNear.isNearQuota, isTrue);
    expect(qNear.isCriticalQuota, isFalse);

    const qOver = StorageQuotaInfo(usedBytes: 120 * 1024 * 1024);
    expect(qOver.isOverQuota, isTrue);
    expect(qOver.remainingBytes, 0);
  });

  test('documentsProvider stays empty offline and fails closed on mutations',
      () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    expect(container.read(documentsProvider).folders, isEmpty);
    expect(container.read(documentsProvider).documents, isEmpty);
    final res = await container
        .read(documentsProvider.notifier)
        .createFolder(name: 'Test');
    expect(res.folder, isNull);
    expect(res.error, isNotNull);
  });

  testWidgets('MyDocumentsScreen renders folder tree, quota card, create folder, and search',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final now = DateTime.now().toUtc().toIso8601String();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final prefs = MemoryAppPreferences();
    final fakeRust = FakeLiveLanRustCoreService(
      docFolders: [
        {
          'id': 'doc-folder-clinical',
          'parent_id': null,
          'name': 'Hồ sơ chuyên môn',
          'created_at': now,
          'updated_at': now,
        },
        {
          'id': 'doc-folder-2026-12',
          'parent_id': 'doc-folder-clinical',
          'name': 'Tháng 12-2026',
          'created_at': now,
          'updated_at': now,
        },
      ],
      docFiles: [
        {
          'id': 'doc-file-1',
          'folder_id': 'doc-folder-2026-12',
          'name': 'Bao_cao_giao_ban_cap_cuu.pdf',
          'mime_type': 'application/pdf',
          'size_bytes': 2450 * 1024,
          'sha256': 'test-sha',
          'scan_status': 'clean',
          'created_at': now,
          'updated_at': now,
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
            employeeCode: 'NV001',
            password: 'Password123',
          );
    });

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: MyDocumentsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Header, server folders & quota card rendered
    expect(find.text('Tài liệu của tôi'), findsWidgets);
    expect(find.text('Hồ sơ chuyên môn'), findsWidgets);
    // Expand parent folder to inspect child
    container
        .read(documentsProvider.notifier)
        .expandFolder('doc-folder-clinical');
    await tester.pumpAndSettle();
    expect(find.text('Tháng 12-2026'), findsWidgets);
    expect(find.text('Dung lượng lưu trữ'), findsOneWidget);
    expect(find.textContaining('/ 100.0 MB'), findsOneWidget);

    // Create a new root folder
    await tester.tap(find.text('Thư mục mới'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Bệnh án mẫu');
    await tester.tap(find.text('Tạo thư mục'));
    await tester.pumpAndSettle();
    expect(find.text('Bệnh án mẫu'), findsWidgets);

    // Search filters across all folders
    await tester.enterText(find.byType(TextField).first, 'giao_ban');
    await tester.pumpAndSettle();
    expect(find.text('Bao_cao_giao_ban_cap_cuu.pdf'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump(Duration.zero);
  });

  testWidgets('Admin storage quota dialog supports preset selection and warns below usage',
      (tester) async {
    final entry = AdminStaffEntry(
      id: 'u-1',
      employeeCode: 'BS010',
      fullName: 'BS. Trần Minh',
      title: 'Bác sĩ',
      departmentId: 'dept-cc',
      departmentName: 'Khoa Cấp cứu',
      role: UserRole.doctor,
      status: AccountStatus.active,
      updatedAt: DateTime(2026, 12, 24),
      storageQuotaBytes: 100 * 1024 * 1024,
      storageUsedBytes: 60 * 1024 * 1024,
    );

    int? savedBytes;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                savedBytes = await showAdminStorageQuotaDialog(
                  context: ctx,
                  user: entry,
                );
              },
              child: const Text('Mở cấu hình'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Mở cấu hình'));
    await tester.pumpAndSettle();

    // Entering 50 MB (< 60 MB used) shows warning
    await tester.enterText(find.byType(TextField), '50');
    await tester.pumpAndSettle();
    expect(find.textContaining('Hạn mức mới thấp hơn mức đang dùng'), findsOneWidget);

    // Picking 500 MB preset clears warning and saves 500 MiB
    await tester.tap(find.text('500 MB'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hạn mức mới thấp hơn mức đang dùng'), findsNothing);

    await tester.tap(find.text('Lưu hạn mức'));
    await tester.pumpAndSettle();
    expect(savedBytes, 500 * 1024 * 1024);
  });
}
