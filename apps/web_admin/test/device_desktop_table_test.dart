import 'dart:io';

import 'package:davi/davi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/models/device_model.dart';
import 'package:bvdkkh_workspace_admin/features/devices/presentation/widgets/device_desktop_table.dart';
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
  testWidgets('Device table keeps selection and actions with the shared style',
      (tester) async {
    tester.view.physicalSize = const Size(1800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final device = DeviceModel.fromJson({
      'id': 1,
      'device_code': '123456789',
      'hostname': 'May tram',
      'is_online': false,
    });
    var selected = false;
    DeviceModel? connected;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        platform: TargetPlatform.windows,
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      home: Scaffold(
        body: DeviceDesktopTable(
          devices: [device],
          selectedDeviceIds: const {},
          onToggleSelect: (_, value) => selected = value,
          onToggleSelectAll: (value) => selected = value,
          onConnect: (value) => connected = value,
          onWakeOnLan: (_) {},
          onPowerAction: (_) {},
          onDetail: (_) {},
          onEditNote: (_) {},
          onAssignGroup: (_) {},
          onDelete: (_) {},
          isAdmin: true,
          canControl: true,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(AppTable), findsOneWidget);
    expect(find.byType(Davi<DeviceModel>), findsOneWidget);
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    expect(selected, isTrue);
    await tester.tap(find.text('123456789'));
    await tester.pumpAndSettle();
    expect(connected, same(device));
    expect(tester.takeException(), isNull);
  });
}
