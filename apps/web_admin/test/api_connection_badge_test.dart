// Copyright (c) 2026 BVDKKH Workspace. All rights reserved.

import 'package:flutter/material.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/api_connection_badge.dart';
import 'package:bvdkkh_workspace_admin/core/network/api_connection_status.dart';
import 'package:bvdkkh_workspace_admin/core/network/api_endpoint_interceptor.dart';

void main() {
  tearDown(() {
    apiConnectionStatus.value = (origin: null, failed: false);
  });

  testWidgets('shows LAN API route, failure and recovery without overflow',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 120));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: const Scaffold(body: Center(child: ApiConnectionBadge())),
      ),
    ));
    expect(find.text('API: Chưa xác định'), findsOneWidget);
    reportApiConnection(Uri.parse('$internalApiOrigin/api/test?token=private'));
    await tester.pump();
    expect(find.text('API: Nội bộ (LAN)'), findsOneWidget);
    final tip = tester.widget<ui.Tooltip>(find.byType(ui.Tooltip));
    expect(tip.message, contains(internalApiOrigin));
    expect(tip.message, isNot(contains('private')));
    expect(tip.message, isNot(contains('/api/test')));
    reportApiConnection(Uri.parse('https://other.local'), failed: true);
    await tester.pump();
    expect(find.text('API: Tùy chỉnh · Lỗi'), findsOneWidget);
    reportApiConnection(Uri.parse(internalApiOrigin));
    await tester.pump();
    expect(find.text('API: Nội bộ (LAN)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
