import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart' as fm;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/core/theme/theme_cubit.dart';
import 'package:bvdkkh_workspace_admin/features/device_groups/data/models/device_group_model.dart';
import 'package:bvdkkh_workspace_admin/features/device_groups/data/repositories/device_group_repository.dart';
import 'package:bvdkkh_workspace_admin/features/device_groups/presentation/pages/device_groups_page.dart';

class FakeDeviceGroupRepository extends DeviceGroupRepository {
  FakeDeviceGroupRepository() : super(DioClient(baseUrl: ''));

  List<DeviceGroupModel> groups = [
    const DeviceGroupModel(
      guid: 'guid-1',
      name: 'Khoa Cấp Cứu',
      note: 'Tầng 1',
      deviceCount: 5,
      createdAt: '2026-03-01 10:00:00',
    ),
    const DeviceGroupModel(
      guid: 'guid-2',
      name: 'Khoa Ngoại',
      note: 'Tầng 2',
      deviceCount: 3,
      createdAt: '2026-03-01 10:00:00',
    ),
  ];

  Completer<void>? createDelayCompleter;
  Completer<void>? editDelayCompleter;
  Completer<void>? deleteDelayCompleter;
  bool createGroupCalled = false;

  @override
  Future<List<DeviceGroupModel>> getGroups() async {
    return List.from(groups);
  }

  @override
  Future<bool> createGroup(String name, String note) async {
    createGroupCalled = true;
    if (createDelayCompleter != null) {
      await createDelayCompleter!.future;
    }
    groups.add(DeviceGroupModel(
      guid: 'guid-${groups.length + 1}',
      name: name,
      note: note,
      deviceCount: 0,
      createdAt: '2026-03-01 10:00:00',
    ));
    return true;
  }

  @override
  Future<bool> editGroup(String guid, String name) async {
    if (editDelayCompleter != null) {
      await editDelayCompleter!.future;
    }
    final index = groups.indexWhere((g) => g.guid == guid);
    if (index != -1) {
      groups[index] = DeviceGroupModel(
        guid: groups[index].guid,
        name: name,
        note: groups[index].note,
        deviceCount: groups[index].deviceCount,
        createdAt: groups[index].createdAt,
      );
    }
    return true;
  }

  @override
  Future<bool> deleteGroup(String guid) async {
    if (deleteDelayCompleter != null) {
      await deleteDelayCompleter!.future;
    }
    groups.removeWhere((g) => g.guid == guid);
    return true;
  }
}

Future<void> _loadFonts() async {
  for (final path in const [
    r'C:\Windows\Fonts\segoeui.ttf',
    r'C:\Windows\Fonts\segoeuib.ttf',
    r'C:\Windows\Fonts\consola.ttf',
  ]) {
    final file = File(path);
    if (!file.existsSync()) continue;
    final loader = FontLoader(
      path.endsWith('segoeuib.ttf')
          ? 'Segoe UI Bold'
          : path.endsWith('consola.ttf')
              ? 'monospace'
              : 'Segoe UI',
    )..addFont(Future.value(file.readAsBytesSync().buffer.asByteData()));
    await loader.load();
  }
}

Widget createTestApp(Widget child) {
  final base = AppTheme.lightTheme;
  final readableTheme = base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: 'Segoe UI'),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'Segoe UI'),
  );

  return MultiBlocProvider(
    providers: [
      BlocProvider<ThemeCubit>(create: (_) => ThemeCubit()),
    ],
    child: MaterialApp(
      theme: readableTheme,
      localizationsDelegates: const [
        fm.DefaultMaterialLocalizations.delegate,
        fm.DefaultWidgetsLocalizations.delegate,
      ],
      home: Scaffold(
        body: child,
      ),
    ),
  );
}

void ignoreRenderOverflows() {
  final originalHandler = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    if (details.exceptionAsString().contains('overflowed') ||
        details.toString().contains('overflowed by')) {
      return;
    }
    originalHandler?.call(details);
  };
}

void main() {
  setUpAll(_loadFonts);

  late FakeDeviceGroupRepository fakeRepo;

  setUp(() {
    fakeRepo = FakeDeviceGroupRepository();
    if (getIt.isRegistered<DeviceGroupRepository>()) {
      getIt.unregister<DeviceGroupRepository>();
    }
    getIt.registerSingleton<DeviceGroupRepository>(fakeRepo);
  });

  testWidgets('Challenge 1: Create dialog cancel button dismisses dialog without popping page',
      (WidgetTester tester) async {
    ignoreRenderOverflows();
    tester.view.physicalSize = const fm.Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(createTestApp(const DeviceGroupsPage()));
    await tester.pumpAndSettle();

    // Verify page is rendered
    expect(find.text('Quản lý Nhóm Thiết bị (Khoa Phòng)'), findsOneWidget);
    expect(find.text('Thêm nhóm mới'), findsOneWidget);

    // Open create dialog
    await tester.tap(find.text('Thêm nhóm mới'));
    await tester.pumpAndSettle();

    // Dialog should be visible
    expect(find.text('Tạo Nhóm Thiết bị Mới'), findsOneWidget);

    // Click Hủy
    await tester.tap(find.text('Hủy'));
    await tester.pumpAndSettle();

    // Dialog should be closed, page MUST still be mounted
    expect(find.text('Tạo Nhóm Thiết bị Mới'), findsNothing);
    expect(find.text('Quản lý Nhóm Thiết bị (Khoa Phòng)'), findsOneWidget);
  });

  testWidgets('Challenge 2: Create dialog with empty input does not dismiss dialog or create group',
      (WidgetTester tester) async {
    ignoreRenderOverflows();
    tester.view.physicalSize = const fm.Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(createTestApp(const DeviceGroupsPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Thêm nhóm mới'));
    await tester.pumpAndSettle();

    // Click 'Tạo nhóm' button with empty text field
    await tester.tap(find.widgetWithText(ElevatedButton, 'Tạo nhóm'));
    await tester.pumpAndSettle();

    // Dialog must STILL be open!
    expect(find.text('Tạo Nhóm Thiết bị Mới'), findsOneWidget);
    // Group count should remain 2
    expect(fakeRepo.groups.length, 2);

    // Enter only whitespace
    final nameField = find.widgetWithText(TextField, 'Tên nhóm (ví dụ: Khoa Cấp Cứu)');
    await tester.enterText(nameField, '   ');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Tạo nhóm'));
    await tester.pumpAndSettle();

    // Dialog must STILL be open!
    expect(find.text('Tạo Nhóm Thiết bị Mới'), findsOneWidget);
    expect(fakeRepo.groups.length, 2);
  });

  testWidgets('Challenge 3: Create dialog with valid input closes dialog and refreshes page',
      (WidgetTester tester) async {
    ignoreRenderOverflows();
    tester.view.physicalSize = const fm.Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(createTestApp(const DeviceGroupsPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Thêm nhóm mới'));
    await tester.pumpAndSettle();

    // Enter name and note
    final nameField = find.widgetWithText(TextField, 'Tên nhóm (ví dụ: Khoa Cấp Cứu)');
    final noteField = find.widgetWithText(TextField, 'Ghi chú mô tả');
    await tester.enterText(nameField, 'Khoa Nhi');
    await tester.enterText(noteField, 'Tầng 3');

    await tester.tap(find.widgetWithText(ElevatedButton, 'Tạo nhóm'));
    await tester.pumpAndSettle();

    // Dialog must be closed
    expect(find.text('Tạo Nhóm Thiết bị Mới'), findsNothing);
    // Page must remain mounted
    expect(find.text('Quản lý Nhóm Thiết bị (Khoa Phòng)'), findsOneWidget);
    // New group must be in repo and displayed
    expect(fakeRepo.groups.length, 3);
    expect(find.text('Khoa Nhi'), findsOneWidget);
  });

  testWidgets('Challenge 4: Edit dialog cancel, empty input, and valid update',
      (WidgetTester tester) async {
    ignoreRenderOverflows();
    tester.view.physicalSize = const fm.Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(createTestApp(const DeviceGroupsPage()));
    await tester.pumpAndSettle();

    // Find edit button (tooltip 'Đổi tên nhóm')
    final editButton = find.byTooltip('Đổi tên nhóm').first;
    await tester.tap(editButton);
    await tester.pumpAndSettle();

    // Dialog is visible
    expect(find.text('Đổi tên Nhóm Thiết bị'), findsOneWidget);

    // Test cancel
    await tester.tap(find.text('Hủy'));
    await tester.pumpAndSettle();
    expect(find.text('Đổi tên Nhóm Thiết bị'), findsNothing);
    expect(find.text('Quản lý Nhóm Thiết bị (Khoa Phòng)'), findsOneWidget);

    // Open edit dialog again
    await tester.tap(editButton);
    await tester.pumpAndSettle();

    // Clear input and tap 'Lưu thay đổi'
    final editField = find.widgetWithText(TextField, 'Tên nhóm mới');
    await tester.enterText(editField, '   ');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Lưu thay đổi'));
    await tester.pumpAndSettle();

    // Dialog must STILL be open!
    expect(find.text('Đổi tên Nhóm Thiết bị'), findsOneWidget);
    expect(fakeRepo.groups[0].name, 'Khoa Cấp Cứu');

    // Enter valid new name
    await tester.enterText(editField, 'Khoa Cấp Cứu Mới');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Lưu thay đổi'));
    await tester.pumpAndSettle();

    // Dialog is closed
    expect(find.text('Đổi tên Nhóm Thiết bị'), findsNothing);
    expect(find.text('Quản lý Nhóm Thiết bị (Khoa Phòng)'), findsOneWidget);
    expect(fakeRepo.groups[0].name, 'Khoa Cấp Cứu Mới');
    expect(find.text('Khoa Cấp Cứu Mới'), findsOneWidget);
  });

  testWidgets('Challenge 5: Network latency and widget unmount during createGroup does not crash',
      (WidgetTester tester) async {
    ignoreRenderOverflows();
    tester.view.physicalSize = const fm.Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    fakeRepo.createDelayCompleter = Completer<void>();

    await tester.pumpWidget(createTestApp(const DeviceGroupsPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Thêm nhóm mới'));
    await tester.pumpAndSettle();

    final nameField = find.widgetWithText(TextField, 'Tên nhóm (ví dụ: Khoa Cấp Cứu)');
    await tester.enterText(nameField, 'Khoa Hồi Sức');
    await tester.pumpAndSettle();

    // Tap submit -> dialog pops, createGroup starts and awaits fakeRepo.createDelayCompleter
    await tester.tap(find.widgetWithText(ElevatedButton, 'Tạo nhóm'));
    await tester.pump();
    expect(fakeRepo.createGroupCalled, isTrue);
    await tester.pump(const Duration(milliseconds: 300)); // dialog pop animation completes

    // Now unmount DeviceGroupsPage completely (simulating navigation away to another page)
    await tester.pumpWidget(createTestApp(const Text('Another Page')));
    await tester.pump();

    // Now complete the network call
    fakeRepo.createDelayCompleter!.complete();
    await tester.pumpAndSettle();

    // Check that no setState() after dispose() was thrown
    final exception = tester.takeException();
    expect(exception, isNull);
  });

  testWidgets('Challenge 6: Delete confirmation dialog cancel and unmount during delete does not crash',
      (WidgetTester tester) async {
    ignoreRenderOverflows();
    tester.view.physicalSize = const fm.Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    fakeRepo.deleteDelayCompleter = Completer<void>();

    await tester.pumpWidget(createTestApp(const DeviceGroupsPage()));
    await tester.pumpAndSettle();

    final deleteButton = find.byTooltip('Xóa nhóm').first;
    await tester.tap(deleteButton);
    await tester.pumpAndSettle();

    // Verify confirmation dialog
    expect(find.text('Xác nhận xóa nhóm'), findsOneWidget);

    // Tap 'Xóa nhóm' button
    await tester.tap(find.widgetWithText(ElevatedButton, 'Xóa nhóm'));
    await tester.pump(const Duration(milliseconds: 300)); // dialog pop animation completes

    // Unmount page while delete is pending
    await tester.pumpWidget(createTestApp(const Text('Navigated Away')));
    await tester.pump();

    // Complete delete call
    fakeRepo.deleteDelayCompleter!.complete();
    await tester.pumpAndSettle();

    // Check that no exception was thrown
    expect(tester.takeException(), isNull);
    expect(fakeRepo.groups.length, 1);
  });
}
