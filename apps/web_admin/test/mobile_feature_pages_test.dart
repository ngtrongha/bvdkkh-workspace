import 'dart:io';
import 'package:flutter/material.dart' as fm;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/features/auth/data/repositories/auth_repository.dart';
import 'package:bvdkkh_workspace_admin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:bvdkkh_workspace_admin/features/dashboard/data/models/dashboard_stat.dart';
import 'package:bvdkkh_workspace_admin/features/dashboard/presentation/widgets/dashboard_charts.dart';
import 'package:bvdkkh_workspace_admin/features/dashboard/presentation/widgets/stat_card.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/models/device_model.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/repositories/device_repository.dart';
import 'package:bvdkkh_workspace_admin/features/devices/presentation/pages/devices_page.dart';
import 'package:bvdkkh_workspace_admin/features/devices/presentation/widgets/device_mobile_card.dart';
import 'package:bvdkkh_workspace_admin/shared/models/paginated_records.dart';

class _Devices extends DeviceRepository {
  _Devices() : super(DioClient(baseUrl: ''));

  @override
  Future<List<String>> getVersions() async => [];

  @override
  Future<PaginatedRecords<DeviceModel>> getDevices({
    int current = 1,
    int size = 10,
    String? hostname,
    String? deviceCode,
    String? keyword,
    String? groupGuid,
    String? status,
    String? vip,
    String? version,
    String? protocolVersion,
    String? sortBy,
    String? sortOrder,
  }) async =>
      const PaginatedRecords(total: 0, current: 1, size: 10, records: []);
}

void main() {
  setUpAll(() async {
    for (final family in ['Inter TV', 'monospace']) {
      final loader = FontLoader(family)
        ..addFont(Future.value(File('assets/fonts/Inter-Variable.ttf')
            .readAsBytesSync()
            .buffer
            .asByteData()));
      await loader.load();
    }
  });
  void expectTextInside(WidgetTester tester, double width) {
    for (final text in find.byType(Text).evaluate()) {
      final rect = tester.getRect(find.byWidget(text.widget));
      expect(rect.left, greaterThanOrEqualTo(0),
          reason: text.widget.toString());
      expect(rect.right, lessThanOrEqualTo(width),
          reason: text.widget.toString());
    }
  }

  for (final width in [320.0, 390.0]) {
    for (final scale in [1.0, 1.3]) {
      Future<void> pump(WidgetTester tester, Widget child) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.lightTheme.copyWith(
            textTheme:
                AppTheme.lightTheme.textTheme.apply(fontFamily: 'Inter TV'),
            primaryTextTheme: AppTheme.lightTheme.primaryTextTheme
                .apply(fontFamily: 'Inter TV'),
          ),
          localizationsDelegates: const [
            fm.DefaultMaterialLocalizations.delegate,
            fm.DefaultWidgetsLocalizations.delegate,
          ],
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale),
            ),
            child: child!,
          ),
          home: Scaffold(body: child),
        ));
        await tester.pump(const Duration(seconds: 1));
      }

      testWidgets('device card at $width, text scale $scale', (tester) async {
        var connected = false;
        await pump(
            tester,
            SingleChildScrollView(
              child: DeviceMobileCard(
                device: const DeviceModel(
                  id: 1,
                  deviceCode: '1234567890',
                  hostname: 'MAY-TRAM-KHOA-CAP-CUU',
                  username: 'operator',
                  os: 'Windows 11',
                  memory: '',
                  cpu: '',
                  version: '1.4.6',
                  status: 1,
                  disabled: false,
                  isOnline: true,
                  conns: 0,
                  ip: '172.168.100.200',
                  groupName: 'Khoa Cấp cứu và Hồi sức tích cực',
                  groupGuid: '',
                  hardwareInfo: '',
                  networkInfo: '',
                  createdAt: '',
                  updatedAt: '',
                ),
                onConnect: () => connected = true,
                onWakeOnLan: () {},
                onPowerAction: () {},
                onDetail: () {},
                onEditNote: () {},
                onAssignGroup: () {},
                onDelete: () {},
                isAdmin: true,
                canControl: true,
              ),
            ));
        expect(tester.takeException(), isNull);
        expectTextInside(tester, width);
        await tester.tap(find.text('Điều khiển'));
        expect(connected, isTrue);
        expect(tester.getSize(find.byTooltip('Chi tiết thiết bị')).height,
            greaterThanOrEqualTo(48));
      });

      testWidgets('dashboard charts at $width, text scale $scale',
          (tester) async {
        await pump(
            tester,
            SingleChildScrollView(
              child: Column(children: [
                const SizedBox(
                  height: 400,
                  child: SessionAnalyticsCard(
                      data: LineChartData(
                    xAxis: [],
                    sessions: [],
                    fileTransfers: [],
                  )),
                ),
                SizedBox(
                  height: 400,
                  child:
                      WolDashboardCard(wolStats: WolDashboardStat.fromJson({})),
                ),
              ]),
            ));
        expect(tester.takeException(), isNull);
        expectTextInside(tester, width);
        await tester.tap(find.text('Phiên gần đây'));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });

      testWidgets('dashboard stat grows at $width, text scale $scale',
          (tester) async {
        await pump(
            tester,
            const SingleChildScrollView(
              child: StatCard(
                title: 'Phiên kết nối hôm nay',
                value: '12345',
                subtitle: 'Bản ghi bảo mật',
                icon: Icons.history,
                color: Colors.teal,
                index: 0,
              ),
            ));
        expect(tester.takeException(), isNull);
        expectTextInside(tester, width);
        expect(tester.getBottomLeft(find.text('Bản ghi bảo mật')).dy,
            lessThanOrEqualTo(tester.getBottomLeft(find.byType(StatCard)).dy));
      });

      testWidgets('device search with keyboard at $width, text scale $scale',
          (tester) async {
        getIt.registerSingleton<DeviceRepository>(_Devices());
        addTearDown(() => getIt.unregister<DeviceRepository>());
        final auth = AuthBloc(AuthRepository(DioClient(baseUrl: '')));
        addTearDown(auth.close);
        await pump(tester,
            BlocProvider.value(value: auth, child: const DevicesPage()));
        await tester.pump(const Duration(milliseconds: 500));
        tester.view.viewInsets = const FakeViewPadding(bottom: 550);
        await tester.pump();
        expect(tester.takeException(), isNull);
        await tester.scrollUntilVisible(
          find.text('Trang 1 / 1'),
          120,
          scrollable: find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await tester.pump();
        final footer = tester
            .getRect(find.text('Hiển thị 0 - 0 trong tổng số 0 thiết bị'));
        expect(footer.bottom, lessThanOrEqualTo(350));
      });
    }
  }
}
