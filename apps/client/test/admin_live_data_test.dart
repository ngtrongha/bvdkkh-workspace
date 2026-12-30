import 'package:bvdkkh_workspace/data/local/db/app_database.dart';
import 'package:bvdkkh_workspace/data/local/preferences/app_preferences.dart';
import 'package:bvdkkh_workspace/data/remote/hospital_api_client.dart';
import 'package:bvdkkh_workspace/domain/models/department.dart';
import 'package:bvdkkh_workspace/domain/models/staff_user.dart';
import 'package:bvdkkh_workspace/features/admin/presentation/admin_provisioning_screen.dart';
import 'package:bvdkkh_workspace/features/admin/providers/admin_providers.dart';
import 'package:bvdkkh_workspace/features/auth/providers/auth_providers.dart';
import 'package:bvdkkh_workspace/features/chat/providers/chat_providers.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'helpers/fake_live_lan_rust_core.dart';

void main() {
  test(
    'admin providers stay empty offline and fail closed on mutations',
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

      expect(container.read(adminUsersProvider), isEmpty);
      expect(container.read(adminDepartmentsProvider), isEmpty);
      expect(container.read(adminPositionsProvider), isEmpty);
      expect(container.read(auditLogsProvider).entries, isEmpty);

      await expectLater(
        () => container
            .read(adminUsersProvider.notifier)
            .provisionUser(
              employeeCode: 'TEST01',
              fullName: 'Test User',
              title: 'Bác sĩ',
              departmentId: 'd-1',
              departmentName: 'Khoa Test',
              role: UserRole.doctor,
            ),
        throwsA(isA<HospitalApiException>()),
      );
      await expectLater(
        () => container
            .read(adminDepartmentsProvider.notifier)
            .createDepartment(
              code: 'KTEST',
              name: 'Khoa Test',
              unitType: DepartmentUnitType.khoa,
            ),
        throwsA(isA<HospitalApiException>()),
      );
      await expectLater(
        () => container
            .read(adminPositionsProvider.notifier)
            .createPosition(
              code: 'PTEST',
              name: 'Chức vụ Test',
              permissions: const <AppPermission>[],
              defaultVisibilityScope: VisibilityScope.sameDepartment,
            ),
        throwsA(isA<HospitalApiException>()),
      );
      await expectLater(
        () => container.read(auditLogsProvider.notifier).verifyIntegrity(),
        throwsA(isA<HospitalApiException>()),
      );

      expect(container.read(adminUsersProvider), isEmpty);
      expect(container.read(adminDepartmentsProvider), isEmpty);
      expect(container.read(adminPositionsProvider), isEmpty);
      expect(container.read(auditLogsProvider).entries, isEmpty);
    },
  );

  testWidgets(
    'AdminProvisioningScreen shows offline warning with zero mock accounts',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = MemoryAppPreferences();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            appDatabaseProvider.overrideWithValue(db),
            appPreferencesProvider.overrideWithValue(prefs),
            rustCoreServiceProvider.overrideWithValue(
              FakeLiveLanRustCoreService(serverReachable: false),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: AdminProvisioningScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Chưa kết nối máy chủ LAN'),
        findsOneWidget,
      );
      expect(find.textContaining('BS0012'), findsNothing);
      expect(find.textContaining('DD0108'), findsNothing);
      expect(find.textContaining('BS. Nguyễn Lan Anh'), findsNothing);
      expect(find.textContaining('ĐD. Lê Hoàng Nam'), findsNothing);
    },
  );

  testWidgets(
    'AdminProvisioningScreen renders real accounts loaded from live server',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final prefs = MemoryAppPreferences();
      final fakeRust = FakeLiveLanRustCoreService(
        adminDepartments: const [
          {
            'id': 'dept-real-1',
            'code': 'ICU',
            'name': 'Khoa Hồi sức Tích cực',
            'sort_order': 1,
            'unit_type': 'khoa',
            'description': 'Đơn vị thực từ server',
            'is_active': true,
            'staff_count': 1,
          },
        ],
        adminPositions: const [
          {
            'id': 'pos-real-1',
            'code': 'ADMIN_REAL',
            'name': 'Quản trị hệ thống thực',
            'description': 'Cấu hình thực',
            'level': 1,
            'is_system': true,
            'permissions': ['manage_users', 'manage_departments'],
            'default_visibility_scope': 'all_hospital',
            'default_visible_department_ids': [],
            'user_count': 1,
          },
        ],
        adminUsers: const [
          {
            'id': 'u-real-1',
            'employee_code': 'REAL009',
            'full_name': 'BS. Phạm Thị Thực',
            'title': 'Bác sĩ ICU',
            'department_id': 'dept-real-1',
            'department_name': 'Khoa Hồi sức Tích cực',
            'role': 'doctor',
            'status': 'active',
            'active_devices': 1,
            'updated_at': '2026-12-30T00:00:00Z',
            'position_id': 'pos-real-1',
            'position_name': 'Quản trị hệ thống thực',
            'effective_visibility_scope': 'all_hospital',
            'presence': 'online',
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
      addTearDown(container.dispose);

      await tester.runAsync(() async {
        await container
            .read(authControllerProvider.notifier)
            .signInWithEmployeeCode(
              employeeCode: 'ADMIN001',
              password: 'Password123',
            );
      });

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: AdminProvisioningScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('BS. Phạm Thị Thực (REAL009)'), findsOneWidget);
      expect(find.textContaining('Khoa Hồi sức Tích cực'), findsOneWidget);
      expect(find.textContaining('BS0012'), findsNothing);
      expect(find.textContaining('DD0108'), findsNothing);
      expect(find.textContaining('BS. Nguyễn Lan Anh'), findsNothing);
    },
  );
}
