import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_permissions.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/models/login_model.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/models/org_rbac_models.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/models/user_model.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/repositories/user_repository.dart';
import 'package:bvdkkh_workspace_admin/features/users/presentation/pages/users_page.dart';
import 'package:bvdkkh_workspace_admin/shared/models/paginated_records.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeUserRepository extends UserRepository {
  _FakeUserRepository() : super(DioClient());

  @override
  Future<PaginatedRecords<UserModel>> getUsers({
    int current = 1,
    int size = 10,
    String? keyword,
    String? username,
    String? name,
    String? email,
    String? status,
    String? adminStatus,
  }) async {
    return PaginatedRecords<UserModel>(
      total: 1,
      current: current,
      size: size,
      records: [
        UserModel.fromJson(const {
          'id': 2,
          'uuid': 'u-uuid-2',
          'username': 'BS001',
          'name': 'Nguyễn Văn A',
          'title': 'Bác sĩ điều trị',
          'email': 'bs001@bvdkkh.local',
          'department_id': 'dept-1',
          'department': 'Khoa Cấp cứu',
          'role': 'doctor',
          'position_id': 'pos-1',
          'position_name': 'Bác sĩ',
          'effective_visibility_scope': 'all_hospital',
          'storage_quota_bytes': 524288000,
          'storage_used_bytes': 10485760,
          'active_devices': 2,
          'status': 1,
          'is_admin': false,
          'is_super_admin': false,
          'it_duty_eligible': false,
          'login_verify': 'access_token',
          'tfa_secret': '',
          'permissions': ['create_group_chat'],
          'created_at': '2026-12-31 08:00:00',
        }),
      ],
    );
  }

  @override
  Future<List<DepartmentModel>> getDepartments() async => const [
        DepartmentModel(
          id: 'dept-1',
          code: 'CAP_CUU',
          name: 'Khoa Cấp cứu',
          unitType: 'khoa',
          staffCount: 15,
        ),
      ];

  @override
  Future<List<PositionModel>> getPositions() async => const [
        PositionModel(
          id: 'pos-1',
          code: 'DOCTOR',
          name: 'Bác sĩ',
          permissions: ['create_group_chat', 'send_urgent_alert'],
          defaultVisibilityScope: 'same_department',
          userCount: 12,
        ),
      ];
}

void main() {
  test('UserModel, DepartmentModel and PositionModel parse unified contract', () {
    final user = UserModel.fromJson(const {
      'id': 7,
      'uuid': 'abc-123',
      'username': 'UNI001',
      'name': 'BS. Thống Nhất',
      'title': 'Bác sĩ CKII',
      'department_id': 'd-1',
      'department': 'Khoa Nội',
      'position_id': 'p-1',
      'position_name': 'Trưởng khoa',
      'visibility_scope_override': 'all_hospital',
      'effective_visibility_scope': 'all_hospital',
      'storage_quota_bytes': 1073741824,
      'storage_used_bytes': 52428800,
      'active_devices': 3,
      'status': -1,
      'is_admin': false,
    });

    expect(user.uuid, 'abc-123');
    expect(user.title, 'Bác sĩ CKII');
    expect(user.positionName, 'Trưởng khoa');
    expect(user.statusDisplay, 'Chờ kích hoạt');
    expect(user.storageDisplay, '50 MB / 1 GB');
    expect(user.roleDisplay, 'Trưởng khoa');
    expect(user.activeDevices, 3);
  });

  testWidgets('UsersPage renders unified 3-tab hub (Tài khoản, Khoa / Phòng, Chức vụ RBAC)',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    if (getIt.isRegistered<UserRepository>()) {
      getIt.unregister<UserRepository>();
    }
    getIt.registerSingleton<UserRepository>(_FakeUserRepository());
    addTearDown(() {
      if (getIt.isRegistered<UserRepository>()) {
        getIt.unregister<UserRepository>();
      }
    });

    final authBloc = AuthBloc(AuthRepository(DioClient()))
      ..emit(AuthAuthenticated(
        userInfo: UserInfo(
          userId: 1,
          userName: 'admin',
          isAdmin: true,
          roles: [],
          buttons: [],
          permissions: [
            AppPermissions.usersManage,
            AppPermissions.departmentsManage,
            AppPermissions.positionsManage,
          ],
        ),
      ));
    addTearDown(authBloc.close);

    await tester.pumpWidget(
      BlocProvider<AuthBloc>.value(
        value: authBloc,
        child: const MaterialApp(
          localizationsDelegates: [
            ...GlobalMaterialLocalizations.delegates,
            fl.GlobalMaterialLocalizations.delegate,
            fl.GlobalWidgetsLocalizations.delegate,
            fl.GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: [Locale('vi'), Locale('en')],
          home: UsersPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tài khoản'), findsOneWidget);
    expect(find.text('Khoa / Phòng'), findsOneWidget);
    expect(find.text('Chức vụ RBAC'), findsOneWidget);
    expect(find.text('Nhập CSV'), findsOneWidget);
    expect(find.textContaining('Nguyễn Văn A · Bác sĩ điều trị'), findsOneWidget);
    expect(find.text('10 MB / 500 MB'), findsOneWidget);

    await tester.tap(find.text('Khoa / Phòng'));
    await tester.pumpAndSettle();
    expect(find.text('Khoa Cấp cứu'), findsOneWidget);
    expect(find.text('15 nhân sự'), findsOneWidget);

    await tester.tap(find.text('Chức vụ RBAC'));
    await tester.pumpAndSettle();
    expect(find.text('Bác sĩ'), findsOneWidget);
    expect(find.text('Gửi cảnh báo khẩn'), findsOneWidget);
  });
}
