import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/device_groups/data/models/device_group_model.dart';
import 'package:bvdkkh_workspace_admin/features/device_groups/data/repositories/device_group_repository.dart';
import 'package:bvdkkh_workspace_admin/features/users/data/models/user_model.dart';
import 'package:bvdkkh_workspace_admin/features/users/presentation/widgets/user_form_dialog.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _StubDeviceGroupRepository extends DeviceGroupRepository {
  final List<DeviceGroupModel> groups;

  _StubDeviceGroupRepository(this.groups) : super(DioClient());

  @override
  Future<List<DeviceGroupModel>> getGroups() async => groups;
}

void main() {
  testWidgets(
      'UserFormDialog loads device groups into department dropdown and preserves existing value',
      (tester) async {
    final repo = _StubDeviceGroupRepository(const [
      DeviceGroupModel(
        guid: 'g-1',
        name: 'Phòng Công nghệ Thông tin',
        note: '',
        deviceCount: 12,
        createdAt: '',
      ),
      DeviceGroupModel(
        guid: 'g-2',
        name: 'Khoa Cấp cứu',
        note: '',
        deviceCount: 8,
        createdAt: '',
      ),
    ]);

    final user = const UserModel(
      id: 2,
      username: 'HA032',
      name: 'Nguyễn Trọng Hà',
      email: '',
      department: 'Ban Giám đốc',
      note: '',
      licensedDevices: 0,
      loginVerify: 'access_token',
      tfaSecret: '',
      status: 1,
      isAdmin: true,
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
              deviceGroupRepository: repo,
              onSuccess: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Khoa / Phòng / Đơn vị (Nhóm thiết bị)'), findsOneWidget);
    expect(find.text('Ban Giám đốc'), findsOneWidget);

    await tester.tap(find.text('Ban Giám đốc'));
    await tester.pumpAndSettle();

    expect(find.text('Phòng Công nghệ Thông tin'), findsOneWidget);
    expect(find.text('Khoa Cấp cứu'), findsOneWidget);
    await tester.tap(find.text('Khoa Cấp cứu'));
    await tester.pumpAndSettle();
    expect(find.text('Khoa Cấp cứu'), findsOneWidget);
  });
}
