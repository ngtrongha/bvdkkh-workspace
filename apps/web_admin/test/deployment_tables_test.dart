import 'dart:io';

import 'package:flutter/services.dart';
import 'package:davi/davi.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/deployment/data/models/job_model.dart';
import 'package:bvdkkh_workspace_admin/features/deployment/data/models/package_model.dart';
import 'package:bvdkkh_workspace_admin/features/deployment/data/repositories/deployment_repository.dart';
import 'package:bvdkkh_workspace_admin/features/deployment/presentation/pages/jobs_page.dart';
import 'package:bvdkkh_workspace_admin/features/deployment/presentation/pages/packages_page.dart';
import 'package:bvdkkh_workspace_admin/shared/models/paginated_records.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_dropdown.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_table.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(File('assets/fonts/Inter-Variable.ttf')
          .readAsBytesSync()
          .buffer
          .asByteData()));
    await loader.load();
  });
  Future<void> open(WidgetTester tester, Widget page, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    getIt.registerSingleton<DeploymentRepository>(_Repository());
    addTearDown(() => getIt.unregister<DeploymentRepository>());
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      localizationsDelegates: [
        ...GlobalMaterialLocalizations.delegates,
        ...fl.GlobalMaterialLocalizations.delegates,
      ],
      home: page,
    ));
    await tester.pumpAndSettle();
  }

  testWidgets(
      'Jobs use the shared table and preserve its state on polling and filtering',
      (tester) async {
    await open(tester, const JobsPage(), const Size(1600, 1000));
    expect(find.byType(AppTable), findsOneWidget);
    final table = find.byType(Davi<JobModel>);
    final model = tester.widget<Davi<JobModel>>(table).model!;
    expect(model.rowsLength, 2);
    model.columnAt(0).width = 320;
    model.sort([DaviSort.descending('name')]);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.widget<Davi<JobModel>>(table).model, same(model));
    expect(model.columnAt(0).width, 320);
    expect(model.sortList, [DaviSort.descending('name')]);

    await tester.tap(find.byType(AppDropdown<AppDropdownItem<String>>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hoàn thành (1)').last);
    await tester.pumpAndSettle();
    expect(model.rowsLength, 1);
    expect(find.text('Cài máy A'), findsOneWidget);
    expect(find.text('Cài máy B'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Jobs keep cards and the common filter on a phone',
      (tester) async {
    await open(tester, const JobsPage(), const Size(390, 844));
    expect(find.byType(Davi<JobModel>), findsNothing);
    expect(find.byType(AppDropdown<AppDropdownItem<String>>), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Packages use the shared table and platform dropdown',
      (tester) async {
    await open(tester, const PackagesPage(), const Size(1600, 1000));
    expect(find.byType(AppTable), findsOneWidget);
    final table = find.byType(Davi<PackageModel>);
    expect(tester.widget<Davi<PackageModel>>(table).model!.rowsLength, 2);
    await tester.tap(find.byType(AppDropdown<AppDropdownItem<String>>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Linux').hitTestable().last);
    await tester.pumpAndSettle();
    expect(tester.widget<Davi<PackageModel>>(table).model!.rowsLength, 1);
    expect(find.text('Gói Linux'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

class _Repository extends DeploymentRepository {
  _Repository() : super(DioClient(baseUrl: 'http://example.test'));

  @override
  Future<PaginatedRecords<JobModel>> getJobs(
          {int current = 1,
          int size = 10,
          String? status,
          String? keyword}) async =>
      PaginatedRecords(
        records: [
          JobModel.fromJson({
            'id': 1,
            'name': 'Cài máy A',
            'status': 'completed',
            'target_count': 2,
            'success_count': 2
          }),
          JobModel.fromJson({
            'id': 2,
            'name': 'Cài máy B',
            'status': 'pending',
            'target_count': 2,
            'pending_count': 2
          }),
        ],
        total: 2,
        current: 1,
        size: size,
      );

  @override
  Future<PaginatedRecords<PackageModel>> getPackages(
          {int current = 1, int size = 10, String? keyword}) async =>
      PaginatedRecords(
        records: [
          PackageModel.fromJson({
            'id': 1,
            'name': 'Gói Windows',
            'os': 'Windows',
            'file_name': 'setup.exe'
          }),
          PackageModel.fromJson({
            'id': 2,
            'name': 'Gói Linux',
            'os': 'Linux',
            'file_name': 'setup.sh'
          }),
        ],
        total: 2,
        current: 1,
        size: size,
      );
}
