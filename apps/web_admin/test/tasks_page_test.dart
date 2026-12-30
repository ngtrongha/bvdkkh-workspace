import 'package:davi/davi.dart';
import 'package:dio/dio.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/widgets/ticket_detail_dialog.dart';
import 'package:bvdkkh_workspace_admin/features/tasks/presentation/pages/tasks_page.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_dropdown.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_table.dart';

void main() {
  Future<void> open(WidgetTester tester, _TasksApi api,
      {Size size = const Size(420, 820),
      Brightness brightness = Brightness.light,
      double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = DioClient(baseUrl: 'http://example.test');
    client.dio.interceptors
        .insert(0, InterceptorsWrapper(onRequest: api.handle));
    getIt.registerSingleton<DioClient>(client);
    addTearDown(() async {
      await getIt.unregister<DioClient>();
      client.dio.close();
    });
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
          brightness: brightness, splashFactory: NoSplash.splashFactory),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      localizationsDelegates: [
        ...GlobalMaterialLocalizations.delegates,
        ...fl.GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: const [Locale('en'), Locale('vi')],
      home: const Scaffold(body: TasksPage()),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final matches = find.text(label);
    if (matches.evaluate().isEmpty) {
      await tester.scrollUntilVisible(matches, -300,
          scrollable: find.byType(Scrollable).first);
    }
    final button = matches.last;
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets('Shared searchable filters send kind, scope and status to API',
      (tester) async {
    final api = _TasksApi(canManage: false);
    await open(tester, api);
    expect(find.byType(AppDropdown<AppDropdownItem<String>>), findsNWidgets(3));
    await tap(tester, 'Tất cả trạng thái');
    await tester.enterText(find.byType(EditableText).last, 'dang xu ly');
    await tester.pumpAndSettle();
    expect(find.text('Đã đóng'), findsNothing);
    await tap(tester, 'Đang xử lý');
    expect(api.requests.last.queryParameters,
        containsPair('status', 'in_progress'));
    await tap(tester, 'Tất cả công việc');
    await tap(tester, 'Việc của tôi');
    expect(api.requests.last.queryParameters, containsPair('scope', 'mine'));
    await tap(tester, 'Tất cả loại');
    await tap(tester, 'Hỗ trợ IT');
    expect(api.requests.last.queryParameters, containsPair('kind', 'support'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Saves web links with the task and shows them in its details',
      (tester) async {
    final api = _TasksApi(canManage: true);
    await open(tester, api, size: const Size(1200, 1000));
    await tap(tester, 'Tạo công việc');
    await tester.enterText(
        find.byType(TextFormField).first, 'Cập nhật danh bạ');
    await tap(tester, 'Địa chỉ web');
    await tester.enterText(
        find.byType(TextFormField).last, 'https://example.test/huong-dan');
    await tap(tester, 'Thêm');
    await tap(tester, 'Lưu công việc');
    expect(api.mutations.last.data['attachments'], [
      {'kind': 'url', 'value': 'https://example.test/huong-dan'},
    ]);
    await tap(tester, 'Cập nhật danh bạ');
    expect(find.text('CV #1161126'), findsWidgets);
    expect(find.text('https://example.test/huong-dan'), findsOneWidget);
    expect(find.byTooltip('Mở địa chỉ web'), findsOneWidget);
  });

  testWidgets('Desktop table retains actions and switches to cards below 900px',
      (tester) async {
    final api = _TasksApi(canManage: true)
      ..manualTitle = 'Kiểm tra máy trạm'
      ..description = List.filled(30, 'Mô tả công việc dài.').join(' ')
      ..support = true;
    await open(tester, api, size: const Size(1440, 1000));
    expect(find.byWidgetPredicate((widget) => widget is Davi), findsOneWidget);
    expect(
        tester
            .widget<Davi>(find.byWidgetPredicate((widget) => widget is Davi))
            .model!
            .rowsLength,
        2);
    expect(find.byType(Card), findsNothing);
    expect(find.byType(AppTable), findsOneWidget);
    final model = tester
        .widget<Davi>(find.byWidgetPredicate((widget) => widget is Davi))
        .model!;
    model.columnAt(1).width = 310;
    await tester.pumpAndSettle();
    model.sort([DaviSort('title')]);
    await tester.pumpAndSettle();
    final sortList = model.sortList;
    expect(sortList, isNotEmpty);
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<Davi>(find.byWidgetPredicate((widget) => widget is Davi))
            .model,
        same(model));
    expect(model.columnAt(1).width, 310);
    expect(model.sortList, sortList);

    await tap(tester, 'Giao việc');
    await tap(tester, 'Nguyễn An');
    await tap(tester, 'Lưu công việc');
    expect(api.mutations.last.path, '/admin/tasks/1/assignee');
    await tap(tester, 'Bắt đầu');
    await tap(tester, 'Hoàn thành');
    expect(api.status, 'resolved');
    await tap(tester, 'Mở yêu cầu hỗ trợ');
    expect(find.byType(TicketDetailDialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(TicketDetailDialog))).pop();
    await tester.pumpAndSettle();

    tester.view.physicalSize = const Size(900, 1000);
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is Davi), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(899, 1000);
    await tester.pumpAndSettle();
    expect(find.byWidgetPredicate((widget) => widget is Davi), findsNothing);
    expect(find.byType(Card), findsNWidgets(2));
    expect(find.text('Kiểm tra máy trạm'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Clearing filters resets every API condition and dropdown',
      (tester) async {
    final api = _TasksApi(canManage: false);
    await open(tester, api);
    await tap(tester, 'Tất cả loại');
    await tap(tester, 'Nội bộ');
    await tap(tester, 'Tất cả công việc');
    await tap(tester, 'Việc của tôi');
    await tap(tester, 'Tất cả trạng thái');
    await tap(tester, 'Đang xử lý');
    await tap(tester, 'Chỉ việc quá hạn');
    expect(find.text('4 điều kiện đang áp dụng'), findsOneWidget);
    await tap(tester, 'Xóa bộ lọc');
    expect(api.requests.last.queryParameters,
        {'page': 1, 'kind': 'all', 'scope': 'all'});
    expect(find.text('Tất cả loại'), findsOneWidget);
    expect(find.text('Tất cả công việc'), findsOneWidget);
    expect(find.text('Tất cả trạng thái'), findsOneWidget);
    expect(find.text('Xóa bộ lọc'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Compact desktop description opens the full task details',
      (tester) async {
    final api = _TasksApi(canManage: false)
      ..manualTitle = 'Kiểm tra kết nối mạng'
      ..description =
          List.filled(40, 'Nội dung chi tiết cần được đọc đầy đủ.').join(' ');
    await open(tester, api, size: const Size(1440, 1000));
    final description = tester.widget<Text>(find.text(api.description));
    expect(description.maxLines, 2);
    await tap(tester, api.manualTitle!);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
        find.widgetWithText(SelectableText, api.description), findsOneWidget);
    await tap(tester, 'Đóng');
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Dark phone editor remains usable with large text and keyboard',
      (tester) async {
    final api = _TasksApi(canManage: true);
    await open(tester, api,
        size: const Size(320, 640),
        brightness: Brightness.dark,
        textScale: 1.3);
    await tap(tester, 'Tạo công việc');
    tester.view.viewInsets = const FakeViewPadding(bottom: 240);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byType(TextFormField).first, 'Kiểm tra sao lưu');
    await tap(tester, 'Lưu công việc');
    expect(api.mutations.single.data['title'], 'Kiểm tra sao lưu');
    expect(tester.takeException(), isNull);
  });

  testWidgets('Every task status has a distinct badge on phone and desktop',
      (tester) async {
    final api = _TasksApi(canManage: false)..support = true;
    await open(tester, api);
    const labels = {
      'open': 'Chờ tiếp nhận',
      'assigned': 'Đã tiếp nhận',
      'in_progress': 'Đang xử lý',
      'resolved': 'Hoàn thành',
      'closed': 'Đã đóng',
    };
    for (final size in [const Size(420, 820), const Size(1440, 1000)]) {
      tester.view.physicalSize = size;
      final colors = <Color>{};
      for (final entry in labels.entries) {
        api.supportStatus = entry.key;
        await tester.pump(const Duration(seconds: 8));
        await tester.pumpAndSettle();
        final badge = tester.widget<Container>(find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                widget.child is Text &&
                (widget.child as Text).data == entry.value));
        colors.add((badge.decoration! as BoxDecoration).color!);
      }
      expect(colors, hasLength(5));
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('Task editor fits a 320px phone', (tester) async {
    final api = _TasksApi(canManage: true);
    await open(tester, api);
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    await tap(tester, 'Tạo công việc');
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byType(TextFormField).first, 'Kiểm tra máy in');
    await tap(tester, 'Lưu công việc');
    expect(api.mutations.single.data['title'], 'Kiểm tra máy in');
    expect(tester.takeException(), isNull);
  });

  testWidgets('PDF picker appears in the create dialog header when enabled',
      (tester) async {
    final api = _TasksApi(canManage: true);
    await open(tester, api);
    await tap(tester, 'Tạo công việc');
    expect(find.text('Chọn file PDF'), findsNothing);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await tester.pumpAndSettle();
    api.documentAnalysisEnabled = true;
    await tester.tap(find.byTooltip('Tải lại công việc'));
    await tester.pumpAndSettle();
    await tap(tester, 'Tạo công việc');
    final picker = find.text('Chọn file PDF');
    expect(picker, findsOneWidget);
    expect(tester.getBottomLeft(picker).dy,
        lessThan(tester.getTopLeft(find.text('Nội dung công việc')).dy));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Manager saves tasks with or without an assignee',
      (tester) async {
    final api = _TasksApi(canManage: true);
    await open(tester, api);
    await tap(tester, 'Tạo công việc');
    await tap(tester, 'Lưu công việc');
    expect(find.text('Nhập tên công việc.'), findsOneWidget);
    await tester.enterText(
        find.byType(TextFormField).first, '  Cài máy trạm  ');
    await tap(tester, 'Lưu công việc');
    expect(api.mutations.single.data, {
      'title': 'Cài máy trạm',
      'description': '',
      'priority': 'normal',
      'due_at': null,
      'assignee_ids': <int>[],
      'assignee_id': 0,
    });
    expect(find.text('Cài máy trạm'), findsOneWidget);
    expect(find.text('Chưa giao'), findsOneWidget);

    await tap(tester, 'Giao việc');
    await tap(tester, 'Nguyễn An');
    await tap(tester, 'Lưu công việc');
    expect(api.mutations.last.path, '/admin/tasks/1/assignee');
    expect(api.mutations.last.data, {
      'assignee_ids': [7],
      'assignee_id': 7,
    });
    expect(find.text('Phụ trách Nguyễn An'), findsOneWidget);

    await tap(tester, 'Tạo công việc');
    await tester.enterText(
        find.byType(TextFormField).first, 'Kiểm tra thiết bị');
    await tap(tester, 'Nguyễn An');
    await tap(tester, 'Lưu công việc');
    expect(api.mutations.last.path, '/admin/tasks');
    expect(api.mutations.last.data['assignee_id'], 7);
    expect(api.mutations.last.data['assignee_ids'], [7]);
    expect(find.text('Kiểm tra thiết bị'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Manager filters overdue work and can edit its details',
      (tester) async {
    final api = _TasksApi(canManage: true)
      ..manualTitle = 'Kiểm tra máy trạm'
      ..dueAt = '2025-02-04T03:15:00Z';
    await open(tester, api);
    expect(find.text('Quá hạn'), findsOneWidget);
    expect(find.text('Hạn xử lý 10:15 04/02/2025'), findsOneWidget);

    await tap(tester, 'Tất cả trạng thái');
    await tap(tester, 'Chưa tiếp nhận');
    await tap(tester, 'Chỉ việc quá hạn');
    expect(api.requests.last.queryParameters, containsPair('status', 'open'));
    expect(api.requests.last.queryParameters, containsPair('overdue', true));

    await tap(tester, 'Sửa công việc');
    expect(find.text('10:15 04/02/2025'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Kiểm tra mạng');
    await tap(tester, 'Bình thường');
    await tap(tester, 'Khẩn');
    await tap(tester, 'Bỏ hạn');
    await tap(tester, 'Lưu công việc');
    expect(api.mutations.single.path, '/admin/tasks/1');
    expect(api.mutations.single.method, 'PUT');
    expect(api.mutations.single.data, {
      'title': 'Kiểm tra mạng',
      'description': '',
      'priority': 'urgent',
      'due_at': null,
    });
    expect(find.text('Không có công việc phù hợp.'), findsOneWidget);
    await tap(tester, 'Chỉ việc quá hạn');
    expect(find.text('Kiểm tra mạng'), findsOneWidget);
    expect(find.text('Khẩn'), findsOneWidget);
    expect(find.text('Quá hạn'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Worker claims and completes a task while support rows refresh',
      (tester) async {
    final api = _TasksApi(canManage: false)..manualTitle = 'Chuẩn bị máy in';
    await open(tester, api);
    expect(find.text('Tạo công việc'), findsNothing);
    expect(find.text('Giao việc'), findsNothing);
    await tap(tester, 'Nhận việc');
    await tap(tester, 'Bắt đầu');
    await tap(tester, 'Hoàn thành');
    expect(api.mutations.map((r) => r.path), [
      '/admin/tasks/1/claim',
      '/admin/tasks/1/start',
      '/admin/tasks/1/complete',
    ]);
    expect(find.text('Hoàn thành'), findsOneWidget);

    api.support = true;
    api.failList = true;
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    expect(find.text('Chuẩn bị máy in'), findsOneWidget);
    expect(find.text('Thử lại'), findsNothing);
    expect(find.text('Lỗi máy in'), findsNothing);

    api.failList = false;
    await tester.pump(const Duration(seconds: 8));
    await tester.pumpAndSettle();
    await tap(tester, 'Mở yêu cầu hỗ trợ');
    expect(api.requests.last.path, '/admin/support/tickets/12');
    expect(find.byType(TicketDetailDialog), findsOneWidget);
    expect(find.text('Nội dung yêu cầu từ khoa'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Saves the picked hospital date and time as UTC', (tester) async {
    final api = _TasksApi(canManage: true)
      ..manualTitle = 'Kiểm tra máy trạm'
      ..dueAt = '2025-02-04T03:15:00Z';
    await open(tester, api);
    await tap(tester, 'Sửa công việc');
    await tap(tester, '10:15 04/02/2025');
    final datePicker = find.byType(DatePickerDialog);
    await tester.tap(find.descendant(of: datePicker, matching: find.text('5')));
    await tap(tester,
        MaterialLocalizations.of(tester.element(datePicker)).okButtonLabel);
    final timePicker = find.byType(TimePickerDialog);
    await tap(tester,
        MaterialLocalizations.of(tester.element(timePicker)).okButtonLabel);
    await tap(tester, 'Lưu công việc');
    expect(api.mutations.single.data['due_at'], '2025-02-05T03:15:00.000Z');
    expect(find.text('Hạn xử lý 10:15 05/02/2025'), findsOneWidget);
  });

  testWidgets(
      'Manager assigns multiple staff, edits in-progress assignees, and shows per-assignee completion',
      (tester) async {
    final api = _TasksApi(canManage: true);
    await open(tester, api, size: const Size(1440, 1000));

    await tap(tester, 'Tạo công việc');
    await tester.enterText(
        find.byType(TextFormField).first, 'Kéo cáp mạng tầng 2');
    await tap(tester, 'Nguyễn An');
    await tap(tester, 'Trần Bình');
    await tap(tester, 'Lưu công việc');

    expect(api.mutations.last.data['assignee_ids'], [7, 8]);
    expect(find.text('Phụ trách Nguyễn An, Trần Bình'), findsOneWidget);

    await tap(tester, 'Bắt đầu');
    expect(find.text('Chỉnh người phụ trách'), findsOneWidget);
    expect(find.text('Hoàn thành phần việc'), findsOneWidget);

    // During in_progress, clearing all assignees disables save and shows error.
    await tap(tester, 'Chỉnh người phụ trách');
    expect(find.text('Bỏ chọn tất cả'), findsNothing);
    await tester.tap(find.descendant(
        of: find.byType(CheckboxListTile).at(0),
        matching: find.byType(Checkbox)));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(
        of: find.byType(CheckboxListTile).at(1),
        matching: find.byType(Checkbox)));
    await tester.pumpAndSettle();
    expect(
        find.text('Công việc đang xử lý cần chọn ít nhất 1 người phụ trách'),
        findsOneWidget);
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Lưu công việc'))
            .onPressed,
        isNull);
    await tap(tester, 'Hủy');

    // Current user completes their part -> remains in_progress at 1/2.
    await tap(tester, 'Hoàn thành phần việc');
    expect(find.text('Đã xác nhận (1/2)'), findsOneWidget);
    expect(find.text('Đã xác nhận 1/2'), findsOneWidget);

    // Details dialog shows individual completion status.
    await tap(tester, 'Kéo cáp mạng tầng 2');
    expect(find.text('Người phụ trách (2)'), findsOneWidget);
    expect(find.text('1/2 hoàn thành'), findsOneWidget);
    expect(find.text('Đang làm'), findsOneWidget);
    await tap(tester, 'Đóng');
    expect(tester.takeException(), isNull);
  });
}

class _TasksApi {
  _TasksApi({required this.canManage});

  final bool canManage;
  final requests = <RequestOptions>[];
  final mutations = <RequestOptions>[];
  String? manualTitle;
  String? dueAt;
  String description = '';
  String supportStatus = 'open';
  var priority = 'normal';
  var status = 'open';
  var assignee = 0;
  List<int> assignees = [];
  Set<int> completedAssignees = {};
  var support = false;
  var failList = false;
  var documentAnalysisEnabled = false;
  List<Map<String, dynamic>> attachments = [];

  void handle(RequestOptions request, RequestInterceptorHandler handler) {
    requests.add(request);
    Object? data;
    var code = 200;
    if (request.method != 'GET') {
      mutations.add(request);
      switch (request.path) {
        case '/admin/tasks':
          manualTitle = request.data['title'] as String;
          priority = request.data['priority'] as String;
          dueAt = request.data['due_at'] as String?;
          final rawIds = (request.data['assignee_ids'] as List?)?.cast<int>();
          assignee = request.data['assignee_id'] as int? ?? 0;
          assignees = rawIds ?? (assignee > 0 ? [assignee] : <int>[]);
          assignee = assignees.isEmpty ? 0 : assignees.first;
          completedAssignees.clear();
          status = assignees.isEmpty ? 'open' : 'assigned';
          if (request.data['attachments'] case final List items) {
            attachments = [
              for (var i = 0; i < items.length; i++)
                {'id': i + 1, ...items[i] as Map<String, dynamic>},
            ];
          }
        case '/admin/tasks/1':
          manualTitle = request.data['title'] as String;
          priority = request.data['priority'] as String;
          dueAt = request.data['due_at'] as String?;
        case '/admin/tasks/1/assignee':
          final rawIds = (request.data['assignee_ids'] as List?)?.cast<int>();
          assignee = request.data['assignee_id'] as int? ?? 0;
          assignees = rawIds ?? (assignee > 0 ? [assignee] : <int>[]);
          assignee = assignees.isEmpty ? 0 : assignees.first;
          completedAssignees.removeWhere((id) => !assignees.contains(id));
          if (status != 'in_progress') {
            status = assignees.isEmpty ? 'open' : 'assigned';
          }
        case '/admin/tasks/1/claim':
          assignee = 7;
          assignees = [7];
          status = 'assigned';
        case '/admin/tasks/1/start':
          status = 'in_progress';
        case '/admin/tasks/1/complete':
          completedAssignees.add(7);
          if (assignees.length <= 1 ||
              assignees.every(completedAssignees.contains)) {
            status = 'resolved';
          } else {
            status = 'in_progress';
          }
          data = {
            'id': 1,
            'status': status,
            'completed_count': completedAssignees.length,
            'assignee_count': assignees.length,
          };
        default:
          throw StateError('Unexpected request ${request.path}');
      }
    } else {
      switch (request.path) {
        case '/admin/tasks':
          final query = request.queryParameters;
          final overdue = dueAt != null && status != 'resolved';
          final rows = [
            if (manualTitle != null &&
                (query['status'] == null || query['status'] == status) &&
                (query['overdue'] != true || overdue))
              {
                'id': 1,
                'kind': 'manual',
                'task_number': '1161126',
                'title': manualTitle,
                'description': description,
                'status': status,
                'priority': priority,
                'due_at': dueAt,
                'overdue': overdue,
                'assignee_id': assignee,
                'assignee_ids': assignees,
                'assignee_name': assignees
                    .map((id) => switch (id) {
                          7 => 'Nguyễn An',
                          8 => 'Trần Bình',
                          _ => 'Nhân viên #$id',
                        })
                    .join(', '),
                'assignees': [
                  for (final id in assignees)
                    {
                      'id': id,
                      'name': id == 7
                          ? 'Nguyễn An'
                          : (id == 8 ? 'Trần Bình' : 'Nhân viên #$id'),
                      'completed': completedAssignees.contains(id) ||
                          status == 'resolved',
                      if (completedAssignees.contains(id) ||
                          status == 'resolved')
                        'completed_at': '2025-02-04T03:20:00Z',
                    },
                ],
                'assignee_count': assignees.length,
                'completed_count': status == 'resolved'
                    ? assignees.length
                    : completedAssignees.length,
                'user_completed': status == 'in_progress' &&
                    completedAssignees.contains(7),
                'can_claim': status == 'open',
                'can_start': status == 'assigned',
                'can_complete': status == 'in_progress' &&
                    !completedAssignees.contains(7),
              },
            if (support)
              {
                'id': 12,
                'kind': 'support',
                'title': 'Lỗi máy in',
                'status': supportStatus,
              },
          ];
          code = failList ? 503 : 200;
          data = {
            'list': rows,
            'total': rows.length,
            'page': 1,
            'page_size': 25,
            'can_manage': canManage,
            'document_analysis_enabled': documentAnalysisEnabled,
          };
        case '/admin/tasks/staff':
          data = [
            {'id': 7, 'name': 'Nguyễn An'},
            {'id': 8, 'name': 'Trần Bình'},
          ];
        case '/admin/tasks/1/attachments':
          data = attachments;
        case '/admin/support/tickets/12':
          data = {'id': 12, 'description': 'Nội dung yêu cầu từ khoa'};
        default:
          throw StateError('Unexpected request ${request.path}');
      }
    }
    handler.resolve(Response(
      requestOptions: request,
      statusCode: 200,
      data: {'code': code, 'data': data},
    ));
  }
}
