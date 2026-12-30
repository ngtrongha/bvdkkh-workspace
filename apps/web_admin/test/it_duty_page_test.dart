import 'package:davi/davi.dart';
import 'package:dio/dio.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/core/di/injection.dart';
import 'package:bvdkkh_workspace_admin/core/network/dio_client.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/pages/it_duty_page.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_dropdown.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/app_table.dart';

void main() {
  for (final desktop in [false, true]) {
    testWidgets(
        'Saves and manages an overnight shift on ${desktop ? 'desktop' : 'phone'}',
        (tester) async {
      tester.view.physicalSize =
          desktop ? const Size(1440, 1000) : const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = <RequestOptions>[];
      final shifts = <Map<String, dynamic>>[];
      var conflict = true;
      final client = DioClient(baseUrl: 'http://example.test');
      client.dio.interceptors.insert(0,
          InterceptorsWrapper(onRequest: (request, handler) {
        requests.add(request);
        Object? data;
        var code = 200;
        if (request.method == 'GET') {
          data = {
            'week_start': request.queryParameters['week'] ?? '2024-12-30',
            'shifts': shifts,
            'staff': [
              {'id': 7, 'name': 'Nguyễn Thị An'},
            ],
            'shift_start': '08:30',
            'completed_limit': 5,
          };
        } else if (conflict) {
          code = 409;
        } else if (request.method == 'DELETE') {
          shifts.clear();
        } else if (request.path == '/admin/it-duty/settings') {
          // The response needs no data for a successful settings update.
        } else if (request.method == 'PUT') {
          shifts[0] = {
            'id': 1,
            'name': '',
            ...request.data as Map<String, dynamic>
          };
        } else {
          shifts.add(
              {'id': 1, 'name': '', ...request.data as Map<String, dynamic>});
        }
        handler.resolve(Response(
          requestOptions: request,
          statusCode: 200,
          data: {'code': code, 'data': data},
        ));
      }));
      getIt.registerSingleton<DioClient>(client);
      addTearDown(() => getIt.unregister<DioClient>());

      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(splashFactory: NoSplash.splashFactory),
        localizationsDelegates: [
          ...GlobalMaterialLocalizations.delegates,
          ...fl.GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: const [Locale('en'), Locale('vi')],
        home: ItDutyPage(canConfigure: desktop),
      ));
      await tester.pumpAndSettle();
      expect(find.text('30/12/2024 – 05/01/2025'), findsOneWidget);
      expect(find.text('Cấu hình ca trực và màn hình TV'),
          desktop ? findsOneWidget : findsNothing);
      expect(find.byType(AppTable), desktop ? findsOneWidget : findsNothing);
      await tester.tap(find.byTooltip('Tuần sau'));
      await tester.pumpAndSettle();
      expect(requests.last.queryParameters['week'], '2025-01-06');
      await tester.tap(find.byTooltip('Tuần trước'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Thêm ca'));
      await tester.pumpAndSettle();
      final dialog = find.byType(AlertDialog);
      await tester
          .tap(find.descendant(of: dialog, matching: find.text('30/12/2024')));
      await tester.pumpAndSettle();
      final picker = find.byType(DatePickerDialog);
      await tester.tap(find.descendant(of: picker, matching: find.text('31')));
      final ok = MaterialLocalizations.of(tester.element(picker)).okButtonLabel;
      await tester.tap(find.descendant(of: picker, matching: find.text(ok)));
      await tester.pumpAndSettle();
      expect(find.descendant(of: dialog, matching: find.text('01/01/2025')),
          findsNWidgets(2));
      expect(find.text('08:30'), findsNWidgets(2));
      await tester
          .tap(find.descendant(of: dialog, matching: find.text('Nhân viên')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nguyễn Thị An').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lưu ca'));
      await tester.pumpAndSettle();
      expect(requests.last.path, '/admin/it-duty/shifts');
      expect(requests.last.data, {
        'user_id': 7,
        'starts_at': '2024-12-31T01:30:00.000Z',
        'ends_at': '2025-01-01T01:30:00.000Z',
        'compensatory_date': '',
      });
      expect(find.text('Nhân viên đã có ca trực trùng giờ.'), findsOneWidget);

      conflict = false;
      await tester.tap(find.text('Lưu ca'));
      await tester.pumpAndSettle();
      expect(find.text('Thêm ca trực'), findsNothing);
      expect(find.text('Nguyễn Thị An'), findsOneWidget);
      if (desktop) {
        final table = find.byWidgetPredicate((widget) => widget is Davi);
        expect(tester.widget<Davi>(table).model!.rowsLength, 1);
        expect(find.text('31/12/2024 08:30'), findsOneWidget);
        expect(find.text('01/01/2025 08:30'), findsOneWidget);
        await tester.tap(find.byTooltip('Sửa ca của Nguyễn Thị An'));
        await tester.pumpAndSettle();
        expect(
            find.descendant(
                of: dialog,
                matching: find.byType(AppDropdown<AppDropdownItem<int>>)),
            findsOneWidget);
        await tester.tap(find.text('Lưu ca'));
        await tester.pumpAndSettle();
        expect(
            requests.any((request) =>
                request.method == 'PUT' &&
                request.path == '/admin/it-duty/shifts/1'),
            isTrue);
        await tester.tap(find.byTooltip('Xóa ca của Nguyễn Thị An'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Hủy'));
        await tester.pumpAndSettle();
        expect(shifts, hasLength(1));
        await tester.tap(find.byTooltip('Xóa ca của Nguyễn Thị An'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Xác nhận'));
        await tester.pumpAndSettle();
        expect(shifts, isEmpty);
        expect(find.text('Chưa phân lịch'), findsOneWidget);

        await tester.tap(find.text('Cấu hình ca trực và màn hình TV'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('5 dòng hoàn thành'));
        await tester.tap(find.text('5 dòng hoàn thành'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('6 dòng hoàn thành'));
        await tester.pumpAndSettle();
        final settings = requests
            .lastWhere((request) => request.path == '/admin/it-duty/settings');
        expect(settings.data, {'shift_start': '08:30', 'completed_limit': 6});
      } else {
        expect(
            find.text('31/12/2024 08:30 → 01/01/2025 08:30'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('Compensatory dates default, override, persist and reset',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final updates = <Map<String, dynamic>>[];
    final shifts = <Map<String, dynamic>>[
      for (var day = 6; day <= 12; day++)
        {
          'id': day,
          'user_id': day,
          'name': 'Nhân viên $day',
          'starts_at':
              '2025-01-${day.toString().padLeft(2, '0')}T07:00:00+07:00',
          'ends_at':
              '2025-01-${(day + 1).toString().padLeft(2, '0')}T07:00:00+07:00',
        },
    ];
    final client = DioClient(baseUrl: 'http://example.test');
    client.dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (request, handler) {
      if (request.method == 'PUT') {
        final body = Map<String, dynamic>.from(request.data as Map);
        updates.add(body);
        final row = shifts.firstWhere(
            (row) => row['id'] == int.parse(request.path.split('/').last));
        row.addAll(body);
        row['compensatory_date_automatic'] = body['compensatory_date'] == '';
        if (body['compensatory_date'] == '') {
          row.remove('compensatory_date');
        }
      }
      handler.resolve(Response(requestOptions: request, statusCode: 200, data: {
        'code': 200,
        'data': {
          'week_start': '2025-01-06',
          'shifts': shifts,
          'staff': [
            for (var day = 6; day <= 12; day++)
              {'id': day, 'name': 'Nhân viên $day'},
          ],
          'shift_start': '07:00',
          'completed_limit': 5,
        },
      }));
    }));
    getIt.registerSingleton<DioClient>(client);
    addTearDown(() => getIt.unregister<DioClient>());
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      localizationsDelegates: [
        ...GlobalMaterialLocalizations.delegates,
        ...fl.GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: const [Locale('en'), Locale('vi')],
      home: const ItDutyPage(canConfigure: false),
    ));
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final leaveButton = find.byKey(const ValueKey('compensatory-date'));
    for (var day = 6; day <= 12; day++) {
      await tester.tap(find.byTooltip('Sửa ca của Nhân viên $day'));
      await tester.pumpAndSettle();
      final expectedDay = day >= 10 ? 13 : day + 1;
      expect(
          find.descendant(
              of: leaveButton,
              matching: find
                  .text('${expectedDay.toString().padLeft(2, '0')}/01/2025')),
          findsOneWidget);
      await tester.tap(find.descendant(of: dialog, matching: find.text('Hủy')));
      await tester.pumpAndSettle();
    }

    await tester.tap(find.byTooltip('Sửa ca của Nhân viên 10'));
    await tester.pumpAndSettle();
    await tester.tap(leaveButton);
    await tester.pumpAndSettle();
    final picker = find.byType(DatePickerDialog);
    await tester.tap(find.descendant(of: picker, matching: find.text('15')));
    final ok = MaterialLocalizations.of(tester.element(picker)).okButtonLabel;
    await tester.tap(find.descendant(of: picker, matching: find.text(ok)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lưu ca'));
    await tester.pumpAndSettle();
    expect(updates.last['compensatory_date'], '2025-01-15');

    await tester.tap(find.byTooltip('Sửa ca của Nhân viên 10'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: leaveButton, matching: find.text('15/01/2025')),
        findsOneWidget);
    await tester
        .tap(find.descendant(of: dialog, matching: find.text('10/01/2025')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: picker, matching: find.text('9')));
    await tester.tap(find.descendant(of: picker, matching: find.text(ok)));
    await tester.pumpAndSettle();
    expect(find.descendant(of: leaveButton, matching: find.text('15/01/2025')),
        findsOneWidget);
    await tester.tap(find.text('Lưu ca'));
    await tester.pumpAndSettle();
    expect(updates.last['compensatory_date'], '2025-01-15');

    await tester.tap(find.byTooltip('Sửa ca của Nhân viên 10'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dùng ngày mặc định'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: leaveButton, matching: find.text('10/01/2025')),
        findsOneWidget);
    await tester.tap(find.text('Lưu ca'));
    await tester.pumpAndSettle();
    expect(updates.last['compensatory_date'], '');
    await tester.tap(find.byTooltip('Sửa ca của Nhân viên 10'));
    await tester.pumpAndSettle();
    await tester
        .tap(find.descendant(of: dialog, matching: find.text('09/01/2025')));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: picker, matching: find.text('8')));
    await tester.tap(find.descendant(of: picker, matching: find.text(ok)));
    await tester.pumpAndSettle();
    expect(find.descendant(of: leaveButton, matching: find.text('09/01/2025')),
        findsOneWidget);
    await tester.tap(find.text('Lưu ca'));
    await tester.pumpAndSettle();
    expect(updates.last['compensatory_date'], '');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'Manages multiple named TV tokens and displays duty eligibility empty hint',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final requests = <RequestOptions>[];
    final tvTokens = <Map<String, dynamic>>[
      {
        'id': 1,
        'name': 'TV Cũ',
        'created_at': '2025-01-01T08:00:00+07:00',
        'last_used_at': '2025-01-02T09:15:00+07:00',
      },
    ];
    final client = DioClient(baseUrl: 'http://example.test');
    client.dio.interceptors.insert(0,
        InterceptorsWrapper(onRequest: (request, handler) {
      requests.add(request);
      Object? data;
      if (request.method == 'GET') {
        data = {
          'week_start': '2025-01-06',
          'shifts': const <Map<String, dynamic>>[],
          'staff': const <Map<String, dynamic>>[],
          'tv_tokens': tvTokens,
          'shift_start': '07:00',
          'completed_limit': 5,
        };
      } else if (request.method == 'POST' &&
          request.path == '/admin/it-duty/tv-tokens') {
        final name = (request.data as Map)['name'] as String;
        final created = {
          'id': 2,
          'name': name.isEmpty ? 'TV #2' : name,
          'created_at': '2025-01-06T10:00:00+07:00',
          'last_used_at': null,
          'token': 'itv_new_token_value',
        };
        tvTokens.add({
          'id': created['id'],
          'name': created['name'],
          'created_at': created['created_at'],
          'last_used_at': null,
        });
        data = created;
      } else if (request.method == 'DELETE' &&
          request.path == '/admin/it-duty/tv-tokens/1') {
        tvTokens.removeWhere((row) => row['id'] == 1);
      } else if (request.method == 'DELETE' &&
          request.path == '/admin/it-duty/tv-token') {
        tvTokens.clear();
      }
      handler.resolve(Response(
        requestOptions: request,
        statusCode: 200,
        data: {'code': 200, 'data': data},
      ));
    }));
    getIt.registerSingleton<DioClient>(client);
    addTearDown(() => getIt.unregister<DioClient>());

    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(splashFactory: NoSplash.splashFactory),
      localizationsDelegates: [
        ...GlobalMaterialLocalizations.delegates,
        ...fl.GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: const [Locale('en'), Locale('vi')],
      home: const ItDutyPage(canConfigure: true),
    ));
    await tester.pumpAndSettle();

    expect(
      find.text(
          'Chưa có nhân viên nào được bật tùy chọn tham gia trực IT trong quản lý người dùng.'),
      findsOneWidget,
    );

    await tester.tap(find.text('Cấu hình ca trực và màn hình TV'));
    await tester.pumpAndSettle();
    expect(find.text('Màn hình TV đã cấp quyền (1)'), findsOneWidget);
    expect(find.text('TV Cũ'), findsOneWidget);

    await tester.ensureVisible(find.text('Thêm mã TV'));
    await tester.tap(find.text('Thêm mã TV'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'TV Phòng CNTT');
    await tester.tap(find.text('Cấp mã'));
    await tester.pumpAndSettle();

    expect(requests.last.path, '/admin/it-duty/tv-tokens');
    expect(requests.last.data, {'name': 'TV Phòng CNTT'});
    expect(find.text('Mã truy cập TV · TV Phòng CNTT'), findsOneWidget);
    expect(find.text('itv_new_token_value'), findsOneWidget);
    await tester.tap(find.text('Đóng'));
    await tester.pumpAndSettle();

    expect(find.text('Màn hình TV đã cấp quyền (2)'), findsOneWidget);
    expect(find.text('TV Cũ'), findsOneWidget);
    expect(find.text('TV Phòng CNTT'), findsOneWidget);

    await tester.tap(find.byTooltip('Thu hồi TV Cũ'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Xác nhận'));
    await tester.pumpAndSettle();
    expect(
        requests.any((r) =>
            r.method == 'DELETE' && r.path == '/admin/it-duty/tv-tokens/1'),
        isTrue);
    expect(find.text('TV Cũ'), findsNothing);
    expect(find.text('TV Phòng CNTT'), findsOneWidget);

    await tester.tap(find.text('Thu hồi tất cả'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Xác nhận'));
    await tester.pumpAndSettle();
    expect(
        requests.any((r) =>
            r.method == 'DELETE' && r.path == '/admin/it-duty/tv-token'),
        isTrue);
    expect(find.text('Chưa có mã TV nào đang hoạt động'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
