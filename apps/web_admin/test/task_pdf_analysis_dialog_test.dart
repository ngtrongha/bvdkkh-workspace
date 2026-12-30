import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/features/tasks/presentation/widgets/task_pdf_analysis_dialog.dart';

void main() {
  testWidgets('shows analysis progress and returns only the approved draft',
      (tester) async {
    final response = Completer<Map<String, dynamic>>();
    TaskPdfDraft? approved;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async {
            approved = await showDialog<TaskPdfDraft>(
              context: context,
              builder: (_) => TaskPdfAnalysisDialog(
                analyze: (_, updateStage) {
                  updateStage('Đang tạo đề xuất công việc…');
                  return response.future;
                },
              ),
            );
          },
          child: const Text('Nhập công văn PDF'),
        ),
      ),
    ));
    await tester.tap(find.text('Nhập công văn PDF'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(find.text('Đang tạo đề xuất công việc…'), findsOneWidget);
    expect(approved, isNull);

    response.complete({
      'title': 'V/v phổ biến Kế hoạch',
      'description': 'Phổ biến kế hoạch cho các đơn vị.',
      'evidence': [
        {'text': 'Nguyên văn công văn', 'page': 1},
      ],
      'deadline_candidates': [
        {
          'date': '2026-12-31',
          'relation': 'before',
          'text': 'Nguyên văn đoạn có hạn',
        },
      ],
    });
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('V/v phổ biến Kế hoạch'), findsOneWidget);
    expect(find.text('Trước 31/12/2026'), findsOneWidget);
    expect(find.text('Áp dụng hạn 23:59 30/12/2026'), findsOneWidget);
    expect(find.text('Nguyên văn công văn'), findsNothing);
    expect(find.text('Nguyên văn đoạn có hạn'), findsNothing);
    expect(approved, isNull);

    await tester.tap(find.text('Áp dụng'));
    await tester.pumpAndSettle();
    expect(approved, (
      title: 'V/v phổ biến Kế hoạch',
      description: 'Phổ biến kế hoạch cho các đơn vị.',
      dueAt: DateTime.utc(2026, 12, 30, 16, 59),
    ));
  });
}
