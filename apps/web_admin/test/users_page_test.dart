import 'package:flutter/material.dart' as fm;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_permissions.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/core/theme/theme_cubit.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/models/login_model.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/models/org_rbac_models.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/models/user_model.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/repositories/user_repository.dart';
import 'package:bvdkkh_workspace_admin/features/users/presentation/pages/users_page.dart';
import 'package:bvdkkh_workspace_admin/features/users/presentation/widgets/user_form_dialog.dart';
import 'package:bvdkkh_workspace_admin/shared/models/paginated_records.dart';

class FakeUserRepository extends UserRepository {
  FakeUserRepository() : super(DioClient(baseUrl: ''));

  final List<Map<String, dynamic>> addedBodies = [];
  final List<Map<String, dynamic>> editedBodies = [];

  @override
  Future<bool> addUser(Map<String, dynamic> body) async {
    addedBodies.add(Map<String, dynamic>.from(body));
    return true;
  }

  @override
  Future<bool> editUser(Map<String, dynamic> body) async {
    editedBodies.add(Map<String, dynamic>.from(body));
    return true;
  }

  @override
  Future<List<DepartmentModel>> getDepartments() async => const [
        DepartmentModel(
          id: 'dept-1',
          code: 'CNTT',
          name: 'Phòng CNTT',
          unitType: 'phong',
        ),
      ];

  @override
  Future<List<PositionModel>> getPositions() async => const [
        PositionModel(
          id: 'pos-staff',
          code: 'STAFF',
          name: 'Nhân viên',
          level: 90,
          permissions: ['chat:create_group'],
        ),
      ];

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
    final mockUsers = List.generate(
      11,
      (index) => UserModel(
        id: index + 1,
        username: index == 0 ? 'root' : 'user_$index',
        name: index == 0 ? 'Root Administrator' : 'Kỹ thuật viên $index',
        email: 'user$index@hospital.vn',
        note: '',
        licensedDevices: 5,
        loginVerify: 'access_token',
        tfaSecret: '',
        status: 1,
        isAdmin: true,
        isSuperAdmin: index == 0,
        createdAt: '2026-03-01 10:00:00',
      ),
    );
    return PaginatedRecords<UserModel>(
      total: 11,
      records: mockUsers,
      current: 1,
      size: 10,
    );
  }
}

void main() {
  setUpAll(() async {
    final font = FontLoader('Inter')
      ..addFont(rootBundle.load('assets/fonts/Inter-Variable.ttf'));
    await font.load();
  });

  for (final width in [1920.0, 1024.0, 800.0, 390.0]) {
    testWidgets('UsersPage can add an account at width $width',
        (WidgetTester tester) async {
      tester.view.physicalSize = fm.Size(width, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      if (getIt.isRegistered<UserRepository>()) {
        getIt.unregister<UserRepository>();
      }
      getIt.registerSingleton<UserRepository>(FakeUserRepository());
      addTearDown(getIt.reset);

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
            BlocProvider<AuthBloc>(
              create: (_) => AuthBloc(AuthRepository(DioClient(baseUrl: '')))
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
                )),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme.copyWith(
              textTheme:
                  AppTheme.lightTheme.textTheme.apply(fontFamily: 'Inter'),
            ),
            localizationsDelegates: const [
              fm.DefaultMaterialLocalizations.delegate,
              fm.DefaultWidgetsLocalizations.delegate,
            ],
            home: const UsersPage(),
          ),
        ),
      );

      // Initial pump (triggers UserFetchRequested)
      await tester.pump();
      // Wait for Future to resolve
      await tester.pump(const Duration(milliseconds: 100));
      // Settle animations
      await tester.pumpAndSettle();

      final exception = tester.takeException();
      expect(exception, isNull);
      final addAccount = find.text('Thêm tài khoản');
      expect(addAccount.hitTestable(), findsOneWidget);
      await tester.tap(addAccount);
      await tester.pumpAndSettle();
      expect(find.byType(UserFormDialog), findsOneWidget);
      expect(find.text('Tạo tài khoản'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  test('UserModel.fromJson parses it_duty_eligible', () {
    expect(UserModel.fromJson({'id': 1, 'it_duty_eligible': true}).itDutyEligible,
        isTrue);
    expect(UserModel.fromJson({'id': 2, 'it_duty_eligible': 1}).itDutyEligible,
        isTrue);
    expect(UserModel.fromJson({'id': 3, 'it_duty_eligible': false}).itDutyEligible,
        isFalse);
    expect(UserModel.fromJson({'id': 4, 'it_duty_eligible': 0}).itDutyEligible,
        isFalse);
    expect(UserModel.fromJson({'id': 5}).itDutyEligible, isFalse);
  });

  testWidgets('UserFormDialog sends it_duty_eligible on add and edit',
      (WidgetTester tester) async {
    tester.view.physicalSize = const fm.Size(1440, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final repo = FakeUserRepository();
    if (getIt.isRegistered<UserRepository>()) {
      getIt.unregister<UserRepository>();
    }
    getIt.registerSingleton<UserRepository>(repo);
    addTearDown(getIt.reset);

    final authBloc = AuthBloc(AuthRepository(DioClient(baseUrl: '')));
    addTearDown(authBloc.close);

    Widget wrap(Widget Function(BuildContext) openDialog) => MultiBlocProvider(
          providers: [
            BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
            BlocProvider<AuthBloc>.value(value: authBloc),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            localizationsDelegates: const [
              fm.DefaultMaterialLocalizations.delegate,
              fm.DefaultWidgetsLocalizations.delegate,
            ],
            home: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => showDialog<void>(
                    context: ctx,
                    builder: (_) => openDialog(ctx),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

    await tester.pumpWidget(wrap((_) => UserFormDialog(onSuccess: () {})));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final dutySwitch = find.byKey(const ValueKey('it-duty-eligible-switch'));
    expect(tester.widget<SwitchListTile>(dutySwitch).value, isFalse);

    await tester.enterText(find.byType(TextFormField).first, 'tech_duty');
    final pwField = find.widgetWithText(TextFormField, 'Mật khẩu khởi tạo *');
    await tester.ensureVisible(pwField);
    await tester.enterText(pwField, 'Secret123!');
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: dutySwitch, matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(dutySwitch).value, isTrue);

    await tester.tap(find.text('Tạo tài khoản'));
    await tester.pumpAndSettle();
    expect(repo.addedBodies.single['it_duty_eligible'], isTrue);

    const existing = UserModel(
      id: 9,
      username: 'existing_duty',
      name: 'Nhân viên trực',
      email: '',
      note: '',
      licensedDevices: 0,
      loginVerify: 'access_token',
      tfaSecret: '',
      status: 1,
      isAdmin: false,
      itDutyEligible: true,
      createdAt: '',
    );
    await tester.pumpWidget(
        wrap((_) => UserFormDialog(user: existing, onSuccess: () {})));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(dutySwitch).value, isTrue);
    await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: dutySwitch, matching: find.byType(Switch)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lưu thay đổi'));
    await tester.pumpAndSettle();
    expect(repo.editedBodies.single['it_duty_eligible'], isFalse);
  });
}
