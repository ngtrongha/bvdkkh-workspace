import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/features/support/data/models/support_ticket_model.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/widgets/ticket_detail_dialog.dart';

void main() {
  for (final size in [const Size(320, 568), const Size(390, 844)]) {
    for (final keyboard in [false, true]) {
      testWidgets('ticket details usable at $size, keyboard: $keyboard',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(splashFactory: NoSplash.splashFactory),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(1.3),
              viewInsets: EdgeInsets.only(bottom: keyboard ? 280 : 0),
            ),
            child: child!,
          ),
          home: Scaffold(body: Builder(builder: (context) {
            return TextButton(
              onPressed: () => TicketDetailDialog.show(
                context,
                SupportTicketModel(
                  id: 12345,
                  deviceId: '123456789',
                  hostname: 'MAY-KHOA-KHAM-BENH-001',
                  ipAddress: '172.16.123.234',
                  contactName: 'Nguyễn Thị Nhân Viên',
                  contactPhone: '0258 123 4567',
                  category: 'printer',
                  description: 'Không in được phiếu khám bệnh',
                  priority: 'urgent',
                  createdAt: DateTime.utc(2026, 11, 7),
                  updatedAt: DateTime.utc(2026, 11, 7),
                ),
              ),
              child: const Text('Mở'),
            );
          })),
        ));
        await tester.tap(find.text('Mở'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(tester.getSize(find.text('MAY-KHOA-KHAM-BENH-001')).width,
            greaterThan(100));
        await tester.ensureVisible(find.text('Đổi trạng thái'));
        await tester.tap(find.text('Đổi trạng thái'));
        await tester.pumpAndSettle();
        expect(find.text('Đóng yêu cầu'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  }
}
