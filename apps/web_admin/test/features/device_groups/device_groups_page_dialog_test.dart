import 'dart:io';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/features/device_groups/data/models/device_group_model.dart';
import 'package:bvdkkh_workspace_admin/features/device_groups/data/repositories/device_group_repository.dart';
import 'package:bvdkkh_workspace_admin/features/device_groups/presentation/pages/device_groups_page.dart';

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
    )
      ..addFont(Future.value(file.readAsBytesSync().buffer.asByteData()));
    await loader.load();
  }
}

ThemeData _readableTheme() {
  final base = AppTheme.lightTheme;
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: 'Segoe UI'),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'Segoe UI'),
  );
}

class MockDeviceGroupRepository extends DeviceGroupRepository {
  List<DeviceGroupModel> groups;
  int getGroupsCallCount = 0;
  final List<Map<String, String>> createCalls = [];
  final List<Map<String, String>> editCalls = [];
  final List<String> deleteCalls = [];

  MockDeviceGroupRepository({List<DeviceGroupModel>? initialGroups})
      : groups = initialGroups ??
            [
              const DeviceGroupModel(
                guid: 'guid-1',
                name: 'Khoa Cấp Cứu',
                note: 'Tầng 1 - Khu A',
                deviceCount: 5,
                createdAt: '2026-01-01',
              ),
              const DeviceGroupModel(
                guid: 'guid-2',
                name: 'Khoa Khám Bệnh',
                note: 'Tầng 2 - Khu B',
                deviceCount: 12,
                createdAt: '2026-01-02',
              ),
            ],
        super(DioClient(baseUrl: ''));

  @override
  Future<List<DeviceGroupModel>> getGroups() async {
    getGroupsCallCount++;
    return List.from(groups);
  }

  @override
  Future<bool> createGroup(String name, String note) async {
    createCalls.add({'name': name, 'note': note});
    final newGroup = DeviceGroupModel(
      guid: 'guid-${groups.length + 1}',
      name: name,
      note: note,
      deviceCount: 0,
      createdAt: '2026-10-22',
    );
    groups.add(newGroup);
    return true;
  }

  @override
  Future<bool> editGroup(String guid, String name) async {
    editCalls.add({'guid': guid, 'name': name});
    final index = groups.indexWhere((g) => g.guid == guid);
    if (index != -1) {
      final old = groups[index];
      groups[index] = DeviceGroupModel(
        guid: old.guid,
        name: name,
        note: old.note,
        deviceCount: old.deviceCount,
        createdAt: old.createdAt,
      );
    }
    return true;
  }

  @override
  Future<bool> deleteGroup(String guid) async {
    deleteCalls.add(guid);
    groups.removeWhere((g) => g.guid == guid);
    return true;
  }
}

void registerSingleton<T extends Object>(T instance) {
  if (getIt.isRegistered<T>()) {
    getIt.unregister<T>();
  }
  getIt.registerSingleton<T>(instance);
}

void ignoreOverflowErrors() {
  final oldOnError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    final str = details.exceptionAsString();
    if (str.contains('overflowed') || str.contains('RenderFlex')) {
      return;
    }
    oldOnError?.call(details);
  };
}

Widget buildTestableApp({
  required Widget child,
  GlobalKey<NavigatorState>? rootNavigatorKey,
  Size size = const Size(1280, 800),
}) {
  return MediaQuery(
    data: MediaQueryData(size: size),
    child: MaterialApp(
      navigatorKey: rootNavigatorKey,
      theme: _readableTheme(),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  setUpAll(_loadFonts);

  late MockDeviceGroupRepository mockRepo;

  setUp(() {
    mockRepo = MockDeviceGroupRepository();
    registerSingleton<DeviceGroupRepository>(mockRepo);
  });

  tearDown(() {
    FlutterError.onError = null;
    if (getIt.isRegistered<DeviceGroupRepository>()) {
      getIt.unregister<DeviceGroupRepository>();
    }
  });

  group('DeviceGroupsPage Dialog & Stack Tests', () {
    testWidgets('Renders initial device groups table on desktop',
        (tester) async {
      ignoreOverflowErrors();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(buildTestableApp(child: const DeviceGroupsPage()));
      await tester.pumpAndSettle();

      expect(find.text('Quản lý Nhóm Thiết bị (Khoa Phòng)'), findsOneWidget);
      expect(find.text('Thêm nhóm mới'), findsOneWidget);
      expect(find.text('Khoa Cấp Cứu'), findsWidgets);
      expect(find.text('Khoa Khám Bệnh'), findsWidgets);
    });

    testWidgets(
        'Create Dialog: cancel pops dialog without unmounting DeviceGroupsPage',
        (tester) async {
      ignoreOverflowErrors();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(buildTestableApp(child: const DeviceGroupsPage()));
      await tester.pumpAndSettle();

      // Tap "Thêm nhóm mới"
      await tester.tap(find.text('Thêm nhóm mới'));
      await tester.pumpAndSettle();

      // Dialog is visible
      expect(find.text('Tạo Nhóm Thiết bị Mới'), findsOneWidget);
      expect(find.text('Hủy'), findsOneWidget);

      // Tap "Hủy"
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();

      // Dialog is dismissed, page is still intact
      expect(find.text('Tạo Nhóm Thiết bị Mới'), findsNothing);
      expect(find.text('Quản lý Nhóm Thiết bị (Khoa Phòng)'), findsOneWidget);
      expect(find.byType(DeviceGroupsPage), findsOneWidget);
    });

    testWidgets('Create Dialog: submitting creates group and reloads list safely',
        (tester) async {
      ignoreOverflowErrors();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(buildTestableApp(child: const DeviceGroupsPage()));
      await tester.pumpAndSettle();

      // Tap "Thêm nhóm mới"
      await tester.tap(find.text('Thêm nhóm mới'));
      await tester.pumpAndSettle();

      // Enter name and note using specific label finders
      final nameField = find.widgetWithText(
          TextField, 'Tên nhóm (ví dụ: Khoa Cấp Cứu)');
      final noteField = find.widgetWithText(TextField, 'Ghi chú mô tả');
      expect(nameField, findsOneWidget);
      expect(noteField, findsOneWidget);

      await tester.enterText(nameField, 'Khoa Chẩn Đoán Hình Ảnh');
      await tester.enterText(noteField, 'Tầng 3');
      await tester.pumpAndSettle();

      // Tap "Tạo nhóm"
      await tester.tap(find.text('Tạo nhóm'));
      await tester.pumpAndSettle();

      // Verify repository call
      expect(mockRepo.createCalls.length, 1);
      expect(mockRepo.createCalls.first['name'], 'Khoa Chẩn Đoán Hình Ảnh');
      expect(mockRepo.createCalls.first['note'], 'Tầng 3');

      // Verify dialog is gone and page displays new group
      expect(find.text('Tạo Nhóm Thiết bị Mới'), findsNothing);
      expect(find.byType(DeviceGroupsPage), findsOneWidget);
      expect(find.text('Khoa Chẩn Đoán Hình Ảnh'), findsWidgets);
    });

    testWidgets('Mobile card view: Edit Dialog cancel and submit',
        (tester) async {
      ignoreOverflowErrors();
      tester.view.physicalSize = const Size(500, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(buildTestableApp(
        child: const DeviceGroupsPage(),
        size: const Size(500, 900),
      ));
      await tester.pumpAndSettle();

      // Find edit icon button
      final editButtons = find.byTooltip('Đổi tên nhóm');
      expect(editButtons, findsWidgets);

      // Tap edit on first group
      await tester.tap(editButtons.first);
      await tester.pumpAndSettle();

      expect(find.text('Đổi tên Nhóm Thiết bị'), findsOneWidget);
      expect(find.text('Lưu thay đổi'), findsOneWidget);

      // Cancel first
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(find.text('Đổi tên Nhóm Thiết bị'), findsNothing);
      expect(find.byType(DeviceGroupsPage), findsOneWidget);

      // Tap edit again
      await tester.tap(editButtons.first);
      await tester.pumpAndSettle();

      // Enter new name
      final nameField = find.widgetWithText(TextField, 'Tên nhóm mới');
      expect(nameField, findsOneWidget);
      await tester.enterText(nameField, 'Khoa Cấp Cứu 115');
      await tester.pumpAndSettle();

      // Submit
      await tester.tap(find.text('Lưu thay đổi'));
      await tester.pumpAndSettle();

      expect(mockRepo.editCalls.length, 1);
      expect(mockRepo.editCalls.first['name'], 'Khoa Cấp Cứu 115');
      expect(find.text('Đổi tên Nhóm Thiết bị'), findsNothing);
      expect(find.text('Khoa Cấp Cứu 115'), findsWidgets);
      expect(find.byType(DeviceGroupsPage), findsOneWidget);
    });

    testWidgets('Delete confirmation Dialog cancel and confirm',
        (tester) async {
      ignoreOverflowErrors();
      tester.view.physicalSize = const Size(500, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(buildTestableApp(
        child: const DeviceGroupsPage(),
        size: const Size(500, 900),
      ));
      await tester.pumpAndSettle();

      final deleteButtons = find.byTooltip('Xóa nhóm');
      expect(deleteButtons, findsWidgets);

      // Tap delete on first group
      await tester.tap(deleteButtons.first);
      await tester.pumpAndSettle();

      expect(find.text('Xác nhận xóa nhóm'), findsOneWidget);

      // Cancel delete
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();
      expect(find.text('Xác nhận xóa nhóm'), findsNothing);
      expect(mockRepo.deleteCalls, isEmpty);
      expect(find.byType(DeviceGroupsPage), findsOneWidget);

      // Tap delete again and confirm
      await tester.tap(deleteButtons.first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Xóa nhóm'));
      await tester.pumpAndSettle();

      expect(mockRepo.deleteCalls.length, 1);
      expect(mockRepo.deleteCalls.first, 'guid-1');
      expect(find.text('Xác nhận xóa nhóm'), findsNothing);
      expect(find.byType(DeviceGroupsPage), findsOneWidget);
    });

    testWidgets('Vietnamese search filter matches accents and unaccented input',
        (tester) async {
      ignoreOverflowErrors();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(buildTestableApp(child: const DeviceGroupsPage()));
      await tester.pumpAndSettle();

      final searchField = find.widgetWithText(
          TextField, 'Tìm kiếm tên nhóm, khoa/phòng...');
      expect(searchField, findsOneWidget);

      // Search unaccented "cap cuu"
      await tester.enterText(searchField, 'cap cuu');
      await tester.pumpAndSettle();
      expect(find.text('Khoa Cấp Cứu'), findsWidgets);
      expect(find.text('Khoa Khám Bệnh'), findsNothing);

      // Search accented "Khám"
      await tester.enterText(searchField, 'Khám');
      await tester.pumpAndSettle();
      expect(find.text('Khoa Khám Bệnh'), findsWidgets);
      expect(find.text('Khoa Cấp Cứu'), findsNothing);

      // Clear search
      await tester.enterText(searchField, '');
      await tester.pumpAndSettle();
      expect(find.text('Khoa Cấp Cứu'), findsWidgets);
      expect(find.text('Khoa Khám Bệnh'), findsWidgets);
    });

    testWidgets(
        'Simulate GoRouter ShellRoute: Dialog pops root navigator while ShellRoute remains intact',
        (tester) async {
      ignoreOverflowErrors();
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final rootNavKey = GlobalKey<NavigatorState>();
      final shellNavKey = GlobalKey<NavigatorState>();

      // Emulate GoRouter ShellRoute architecture:
      // Root MaterialApp -> rootNavKey
      //   -> Scaffold with child nested Navigator (shellNavKey)
      //     -> DeviceGroupsPage
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: rootNavKey,
          theme: _readableTheme(),
          home: Scaffold(
            body: Navigator(
              key: shellNavKey,
              onGenerateRoute: (settings) => MaterialPageRoute(
                settings: const RouteSettings(name: '/device-groups'),
                builder: (shellCtx) => const DeviceGroupsPage(),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(DeviceGroupsPage), findsOneWidget);
      expect(shellNavKey.currentState?.canPop(), false);

      // Open create dialog (pushed to rootNavKey by showDialog)
      await tester.tap(find.text('Thêm nhóm mới'));
      await tester.pumpAndSettle();

      expect(find.text('Tạo Nhóm Thiết bị Mới'), findsOneWidget);
      expect(rootNavKey.currentState?.canPop(), true);

      // Tap "Hủy" -> pops ctx (the DialogRoute on rootNavKey)
      await tester.tap(find.text('Hủy'));
      await tester.pumpAndSettle();

      // Root navigator popped the dialog
      expect(find.text('Tạo Nhóm Thiết bị Mới'), findsNothing);
      // Nested shell navigator STILL has DeviceGroupsPage mounted
      expect(find.byType(DeviceGroupsPage), findsOneWidget);
      expect(shellNavKey.currentState, isNotNull);
    });
  });
}
