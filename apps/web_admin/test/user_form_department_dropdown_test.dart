import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/models/org_rbac_models.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/models/user_model.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/repositories/user_repository.dart';
import 'package:bvdkkh_workspace_admin/features/users/presentation/widgets/user_form_dialog.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StubUserRepository extends UserRepository {
  _StubUserRepository() : super(DioClient());

  @override
  Future<List<DepartmentModel>> getDepartments() async => const [
        DepartmentModel(
          id: 'dept-cntt',
          code: 'CNTT',
          name: 'Phòng Công nghệ Thông tin',
          unitType: 'phong',
        ),
        DepartmentModel(
          id: 'dept-cc',
          code: 'CC',
          name: 'Khoa Cấp cứu',
          unitType: 'khoa',
        ),
        DepartmentModel(
          id: 'dept-bgd',
          code: 'BGD',
          name: 'Ban Giám đốc',
          unitType: 'board',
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
}

void main() {
  testWidgets(
      'UserFormDialog loads strictly org departments (no device groups) and preserves existing value',
      (tester) async {
    final userRepo = _StubUserRepository();
    const user = UserModel(
      id: 2,
      username: 'HA032',
      name: 'Nguyễn Trọng Hà',
      email: '',
      departmentId: 'dept-bgd',
      department: 'Ban Giám đốc',
      positionId: 'pos-staff',
      positionName: 'Nhân viên',
      note: '',
      licensedDevices: 0,
      loginVerify: 'access_token',
      tfaSecret: '',
      status: 1,
      isAdmin: false,
      createdAt: '',
    );

    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final authBloc = AuthBloc(AuthRepository(DioClient()));
    addTearDown(authBloc.close);

    await tester.pumpWidget(
      BlocProvider<AuthBloc>.value(
        value: authBloc,
        child: MaterialApp(
          localizationsDelegates: const [
            ...GlobalMaterialLocalizations.delegates,
            fl.GlobalMaterialLocalizations.delegate,
            fl.GlobalWidgetsLocalizations.delegate,
            fl.GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('vi'), Locale('en')],
          home: Scaffold(
            body: UserFormDialog(
              user: user,
              userRepository: userRepo,
              onSuccess: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Khoa / Phòng / Đơn vị *'), findsOneWidget);
    expect(find.text('Ban Giám đốc'), findsOneWidget);
    expect(find.text('Quyền Quản trị viên (Admin)'), findsNothing);
    expect(find.text('Quản trị viên cấp cao (Super Admin)'), findsNothing);
    expect(find.text('Số thiết bị cho phép'), findsNothing);

    await tester.tap(find.text('Ban Giám đốc'));
    await tester.pumpAndSettle();

    expect(find.text('Phòng Công nghệ Thông tin'), findsOneWidget);
    expect(find.text('Khoa Cấp cứu'), findsOneWidget);
    await tester.tap(find.text('Khoa Cấp cứu'));
    await tester.pumpAndSettle();
    expect(find.text('Khoa Cấp cứu'), findsOneWidget);
  });
}
