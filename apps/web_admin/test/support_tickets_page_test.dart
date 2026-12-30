import 'dart:io';

import 'package:davi/davi.dart';
import 'package:flutter/material.dart' as fm;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_colors.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/models/support_ticket_model.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/repositories/support_ticket_repository.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/pages/support_tickets_page.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/support_ticket_manager.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/widgets/ticket_detail_dialog.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_dropdown.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_table.dart';

class _Tickets extends SupportTicketRepository {
  _Tickets() : super(DioClient(baseUrl: ''));

  String? status;
  int? claimed;

  @override
  Future<Map<String, dynamic>> getTickets({
    int page = 1,
    int pageSize = 20,
    String? status,
    String? search,
  }) async {
    this.status = status;
    final tickets = [
      for (final entry
          in ['open', 'assigned', 'in_progress', 'resolved', 'closed'].indexed)
        if (status == null || status == entry.$2)
          SupportTicketModel(
            id: entry.$1 + 1,
            deviceId: '12345678${entry.$1}',
            hostname: 'MAY-TRAM-${entry.$1}',
            category: 'printer',
            description: 'Không in được phiếu khám bệnh',
            contactName: 'Nguyễn Thị An',
            status: entry.$2,
            createdAt: DateTime(2026, 11, 8, 7, 30),
            updatedAt: DateTime(2026, 11, 8, 7, 30),
          ),
    ];
    return {
      'list': tickets,
      'total': tickets.length,
      'open_count': 1,
      'in_progress_count': 2
    };
  }

  @override
  Future<bool> claimTicket(int id) async {
    claimed = id;
    return true;
  }
}

void main() {
  setUpAll(() async {
    final loader = FontLoader('Inter Test')
      ..addFont(Future.value(File('assets/fonts/Inter-Variable.ttf')
          .readAsBytesSync()
          .buffer
          .asByteData()));
    await loader.load();
  });

  Future<_Tickets> open(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repository = _Tickets();
    final manager = SupportTicketManager(repository);
    getIt.registerSingleton<SupportTicketManager>(manager);
    addTearDown(() async {
      manager.dispose();
      await getIt.unregister<SupportTicketManager>();
    });
    manager.start();
    final base = ThemeData(splashFactory: NoSplash.splashFactory);
    await tester.pumpWidget(MaterialApp(
      theme: base.copyWith(
          textTheme: base.textTheme.apply(fontFamily: 'Inter Test')),
      localizationsDelegates: const [fm.DefaultMaterialLocalizations.delegate],
      home: const SupportTicketsPage(),
    ));
    await tester.pumpAndSettle();
    return repository;
  }

  testWidgets(
      'Desktop support uses shared Davi table and retains actions through refresh',
      (tester) async {
    final repository = await open(tester, const Size(1800, 1100));
    expect(find.byType(AppTable), findsOneWidget);
    final tableFinder = find.byType(Davi<SupportTicketModel>);
    final table = tester.widget<Davi<SupportTicketModel>>(tableFinder);
    expect(table.model!.rowsLength, 5);
    expect(find.text('MAY-TRAM-0'), findsOneWidget);
    expect(find.byType(AppDropdown<AppDropdownItem<String>>), findsOneWidget);

    final colors = <Color>{};
    for (final label in [
      'Chờ tiếp nhận',
      'Đã nhận việc',
      'Đang điều khiển',
      'Đã hoàn thành',
      'Đã đóng'
    ]) {
      final badge = tester.widget<Container>(find.byWidgetPredicate((widget) =>
          widget is Container &&
          widget.child is Text &&
          (widget.child as Text).data == label &&
          widget.decoration is BoxDecoration));
      colors.add((badge.decoration! as BoxDecoration).color!);
    }
    expect(colors, hasLength(5));
    final model = table.model!;
    model.columnAt(2).width = 350;
    model.sort([DaviSort('device')]);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tester.widget<Davi<SupportTicketModel>>(tableFinder).model,
        same(model));
    expect(model.columnAt(2).width, 350);
    expect(model.sortList, [DaviSort('device')]);

    final app = tester.widget<MaterialApp>(find.byType(MaterialApp));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      localizationsDelegates: app.localizationsDelegates,
      home: app.home,
    ));
    await tester.pumpAndSettle();
    final connect = tester.widget<ElevatedButton>(find.ancestor(
        of: find.text('Kết nối').first, matching: find.byType(ElevatedButton)));
    expect(connect.style!.backgroundColor!.resolve({}), AppColors.darkPrimary);
    expect(tester.widget<Davi<SupportTicketModel>>(tableFinder).model,
        same(model));

    final claim = tester.widget<TextButton>(find.ancestor(
        of: find.text('Nhận việc'), matching: find.byType(TextButton)));
    claim.onPressed!();
    await tester.pumpAndSettle();
    expect(repository.claimed, 1);
    table.onRowTap!(model.rowAt(0));
    await tester.pumpAndSettle();
    expect(find.byType(TicketDetailDialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(TicketDetailDialog))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tất cả trạng thái'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Đã đóng').hitTestable().first);
    await tester.pumpAndSettle();
    expect(repository.status, 'closed');
    expect(model.rowsLength, 1);
    expect(tester.takeException(), isNull);
    getIt<SupportTicketManager>().stop();
  });

  testWidgets('Phone keeps cards and searchable status filter', (tester) async {
    final repository = await open(tester, const Size(320, 700));
    expect(find.byType(Davi<SupportTicketModel>), findsNothing);
    final filter = find.byType(AppDropdown<AppDropdownItem<String>>);
    expect(filter, findsOneWidget);
    await tester.ensureVisible(filter);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tất cả trạng thái'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(EditableText).last, 'da dong');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Đã đóng').hitTestable().first);
    await tester.pumpAndSettle();
    expect(repository.status, 'closed');
    expect(find.byType(Davi<SupportTicketModel>), findsNothing);
    expect(tester.takeException(), isNull);
    getIt<SupportTicketManager>().stop();
  });
}
