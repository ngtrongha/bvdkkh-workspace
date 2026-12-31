import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/core/security/app_permissions.dart';
import 'package:bvdkkh_workspace_admin/features/devices/data/models/device_model.dart';
import 'package:bvdkkh_workspace_admin/features/devices/presentation/widgets/device_desktop_table.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(File('assets/fonts/Inter-Variable.ttf')
          .readAsBytesSync()
          .buffer
          .asByteData()));
    await loader.load();
  });

  test('AppPermissions treats explicit empty list as no permissions', () {
    expect(
      AppPermissions.hasPermission(const [], AppPermissions.devicesControl),
      isFalse,
    );
    expect(
      AppPermissions.hasPermission(
          const [AppPermissions.devicesControl], AppPermissions.devicesControl),
      isTrue,
    );
    expect(
      AppPermissions.hasPermission(
          const [], AppPermissions.devicesControl, isAdmin: true),
      isFalse,
    );
  });

  testWidgets('DeviceDesktopTable locks connect when canControl is false',
      (tester) async {
    tester.view.physicalSize = const Size(1800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final device = DeviceModel.fromJson({
      'id': 1,
      'device_code': '123456789',
      'hostname': 'PC-KHOA-NOI',
      'is_online': true,
      'is_accessible': true,
    });

    var connectCalls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DeviceDesktopTable(
          devices: [device],
          isAdmin: false,
          canControl: false,
          selectedDeviceIds: const {},
          onToggleSelect: (_, __) {},
          onToggleSelectAll: (_) {},
          onConnect: (_) => connectCalls++,
          onWakeOnLan: (_) {},
          onPowerAction: (_) {},
          onDetail: (_) {},
          onEditNote: (_) {},
          onAssignGroup: (_) {},
          onDelete: (_) {},
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.lock_rounded), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
    await tester.tap(find.text('123456789'));
    await tester.pumpAndSettle();
    expect(connectCalls, 0);
  });
}
