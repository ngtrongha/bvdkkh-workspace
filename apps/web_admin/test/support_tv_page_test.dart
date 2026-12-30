import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:bvdkkh_workspace_admin/features/support/presentation/pages/support_tv_page.dart';

void main() {
  setUpAll(() async {
    await (FontLoader('Inter TV')
          ..addFont(rootBundle.load('assets/fonts/Inter-Variable.ttf')))
        .load();
    await (FontLoader('MaterialIcons')
          ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
        .load();
  });

  Future<void> open(
    WidgetTester tester,
    DateTime Function() now,
    Future<Map<String, dynamic>> Function(String, CancelToken) fetch, {
    Size size = const Size(1280, 720),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        brightness: Brightness.light,
        splashFactory: NoSplash.splashFactory,
      ),
      home: SupportTvPage(now: now, fetch: fetch),
    ));
    await tester.enterText(find.byType(TextField), 'tv-only-token');
    final connect = find.text('Kết nối TV');
    await tester.ensureVisible(connect);
    await tester.tap(connect);
    await tester.pump();
  }

  testWidgets('offers a retry before the first successful snapshot',
      (tester) async {
    final clock = DateTime.parse('2026-05-11T08:00:00+07:00');
    var offline = true;
    await open(tester, () => clock, (_, __) async {
      if (offline) throw StateError('offline');
      return _snapshot(clock, day: '2026-05-11', week: '2026-05-11');
    });
    expect(find.text('Mất kết nối'), findsOneWidget);
    offline = false;
    await tester.tap(find.text('Kết nối lại'));
    await tester.pump();
    expect(find.textContaining('#7'), findsWidgets);
  });

  testWidgets('moves work through the four states on polling', (tester) async {
    final clock = DateTime.parse('2026-05-11T08:00:00+07:00');
    var status = 'open';
    await open(tester, () => clock, (token, _) async {
      expect(token, 'tv-only-token');
      return _snapshot(clock,
          day: '2026-05-11', week: '2026-05-11', status: status);
    });
    expect(find.text('Chờ nhận'), findsOneWidget);
    expect(find.textContaining('#7'), findsWidgets);
    for (final next in ['assigned', 'in_progress', 'resolved']) {
      status = next;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.textContaining('#7'), findsWidgets);
      if (next == 'assigned') {
        expect(find.text('Đã nhận'), findsOneWidget);
        expect(
            find.textContaining('Tiếp nhận 07:30, 11/05/2026'), findsOneWidget);
      } else if (next == 'in_progress') {
        expect(
            find.textContaining('Bắt đầu 07:55, 11/05/2026'), findsOneWidget);
      }
    }
    expect(find.text('Vừa hoàn thành'), findsOneWidget);
    expect(find.textContaining('07:59, 11/05/2026'), findsWidgets);
    expect(find.textContaining('KCC-PC-01'), findsNothing);
    expect(find.textContaining('0905000000'), findsNothing);
  });

  testWidgets('moves two long completed tasks even with reduced motion enabled',
      (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final clock = DateTime.parse('2026-05-11T08:00:00+07:00');
    await open(tester, () => clock, (_, __) async {
      return _snapshot(clock, day: '2026-05-11', week: '2026-05-11')
        ..['completed'] = [
          _ticket('resolved', id: 9)
            ..['title'] =
                List.filled(12, 'Kiểm tra kết nối khoa Nội').join(' '),
          _ticket('resolved', id: 10)
            ..['title'] =
                List.filled(12, 'Cập nhật máy in khoa Dược').join(' '),
        ];
    });
    await tester.pump();
    final waitingLabel = find.text('Chờ nhận');
    final completedLabel = find.text('Vừa hoàn thành');
    final waiting = find.textContaining('IT #7').first;
    final completed = find.textContaining('IT #9').first;
    final waitingX = tester.getTopLeft(waiting).dx;
    final completedX = tester.getTopLeft(completed).dx;
    final waitingLabelX = tester.getTopLeft(waitingLabel).dx;
    final completedLabelX = tester.getTopLeft(completedLabel).dx;

    await tester.pump(const Duration(milliseconds: 400));

    expect(tester.getTopLeft(waiting).dx, waitingX);
    expect(tester.getTopLeft(completed).dx, closeTo(completedX - 20.8, 1));
    expect(tester.getTopLeft(waitingLabel).dx, waitingLabelX);
    expect(tester.getTopLeft(completedLabel).dx, completedLabelX);

    await tester.tap(find.byTooltip('Tùy chọn TV'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Tắt chữ chạy'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final pausedX = tester.getTopLeft(completed).dx;
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getTopLeft(completed).dx, pausedX);
  });

  testWidgets('shows today leave across midnight even offline', (tester) async {
    var clock = DateTime.parse('2026-05-12T23:59:59+07:00');
    var connected = true;
    await open(tester, () => clock, (_, __) async {
      if (!connected) throw StateError('offline');
      return _snapshot(clock, day: '2026-05-12', week: '2026-05-11')
        ..['compensatory_leaves'] = [
          {'name': 'An', 'date': '2026-05-12'},
          {'name': 'Bình', 'date': '2026-05-13'},
        ];
    });
    expect(find.textContaining('An'), findsWidgets);
    connected = false;
    clock = clock.add(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Bình'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('retains the overnight duty until handover while offline',
      (tester) async {
    final handover = DateTime.parse('2026-05-11T07:00:00+07:00');
    var clock = handover.subtract(const Duration(seconds: 1));
    var connected = true;
    await open(tester, () => clock, (_, __) async {
      if (!connected) throw StateError('offline');
      return _snapshot(clock, day: '2026-05-11', week: '2026-05-04')
        ..['shifts'] = [
          {
            'name': 'Trực đêm',
            'starts_at': '2026-05-10T07:00:00+07:00',
            'ends_at': handover.toIso8601String(),
          }
        ];
    });
    expect(find.textContaining('Trực đêm'), findsWidgets);
    connected = false;
    clock = handover;
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('Trực đêm'), findsNothing);
    expect(find.textContaining('#7'), findsWidgets);
  });

  testWidgets('shows active cards ordered by status on a TV', (tester) async {
    final clock = DateTime.parse('2026-05-11T08:00:00+07:00');
    await open(tester, () => clock, (_, __) async {
      return _snapshot(clock, day: '2026-05-11', week: '2026-05-11')
        ..['active'] = [
          for (var i = 0; i < 5; i++) _ticket('assigned', id: 100 + i),
          for (var i = 0; i < 5; i++) _ticket('in_progress', id: 200 + i),
        ];
    });
    for (var i = 0; i < 5; i++) {
      expect(find.textContaining('#${100 + i}'), findsWidgets);
      expect(find.textContaining('#${200 + i}'), findsWidgets);
    }
    expect(tester.getTopLeft(find.textContaining('#200').first).dx,
        lessThan(tester.getTopLeft(find.textContaining('#100').first).dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets('slides both columns when work exceeds the visible rows',
      (tester) async {
    final clock = DateTime.parse('2026-05-11T08:00:00+07:00');
    await open(tester, () => clock, (_, __) async {
      return _snapshot(clock, day: '2026-05-11', week: '2026-05-11')
        ..['active'] = [
          for (var i = 0; i < 15; i++) _ticket('in_progress', id: 200 + i),
        ];
    });
    final leftX = tester.getTopLeft(find.textContaining('#200').first).dx;
    final oldRightX = tester.getTopLeft(find.textContaining('#205').first).dx;
    expect(oldRightX, greaterThan(leftX));
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.getTopLeft(find.textContaining('#205').first).dx,
        closeTo(leftX, 2));
    expect(tester.getTopLeft(find.textContaining('#210').first).dx,
        closeTo(oldRightX, 2));
    expect(tester.takeException(), isNull);
  });

  for (final size in [const Size(1280, 720), const Size(1920, 1080)]) {
    testWidgets('keeps five cards per column and deadlines visible at $size',
        (tester) async {
      final clock = DateTime.parse('2026-05-11T08:00:00+07:00');
      await open(tester, () => clock, (_, __) async {
        return _snapshot(clock, day: '2026-05-11', week: '2026-05-11')
          ..['active'] = [
            for (var i = 0; i < 10; i++)
              _ticket('in_progress', id: 80 + i)
                ..['title'] =
                    'Kiểm tra kết nối mạng và máy in tại khu khám bệnh theo yêu cầu'
                ..['name'] = 'Nguyễn Thị Minh Châu Phương Anh'
                ..['due_at'] = '2026-05-12T08:00:00+07:00',
          ];
      }, size: size);
      final title = find.textContaining('IT #80').first;
      final firstX = tester.getTopLeft(title).dx;
      final secondX = tester.getTopLeft(find.textContaining('IT #85').first).dx;
      expect(secondX, greaterThan(firstX));
      for (var i = 0; i < 10; i++) {
        final label = find.textContaining('IT #${80 + i}').first;
        expect(
            tester.getTopLeft(label).dx, closeTo(i < 5 ? firstX : secondX, 1));
        expect(tester.getRect(label).bottom, lessThan(size.height));
      }
      final metadata =
          find.textContaining('Nguyễn Thị Minh Châu Phương Anh').first;
      expect(tester.widget<Text>(metadata).style!.fontSize,
          greaterThanOrEqualTo(14));
      final deadline = find.text('Sắp hết hạn · 08:00, 12/05/2026');
      expect(deadline, findsNWidgets(10));
      final card = find
          .ancestor(
            of: title,
            matching: find.byWidgetPredicate((widget) =>
                widget is Container && widget.clipBehavior == Clip.antiAlias),
          )
          .first;
      expect(
          tester.getRect(card).contains(tester.getBottomRight(deadline.first)),
          isTrue);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('short ticker stays still while overflowing ticker moves',
      (tester) async {
    final clock = DateTime.parse('2026-05-11T08:00:00+07:00');
    await open(tester, () => clock, (_, __) async {
      return _snapshot(clock, day: '2026-05-11', week: '2026-05-11')
        ..['waiting'] = [_ticket('open', id: 7)..['title'] = 'Ngắn']
        ..['completed'] = [
          _ticket('resolved', id: 9)
            ..['title'] =
                List.filled(12, 'Kiểm tra kết nối khoa Nội').join(' '),
        ];
    });
    await tester.pump();
    final short = find.textContaining('IT #7').first;
    final long = find.textContaining('IT #9').first;
    final shortX = tester.getTopLeft(short).dx;
    final longX = tester.getTopLeft(long).dx;
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.getTopLeft(short).dx, shortX);
    expect(tester.getTopLeft(long).dx, lessThan(longX));
    expect(tester.takeException(), isNull);
  });

  testWidgets('updates deadline warnings at their boundaries', (tester) async {
    var clock = DateTime.parse('2026-05-11T08:00:00+07:00');
    await open(tester, () => clock, (_, __) async {
      return _snapshot(clock, day: '2026-05-11', week: '2026-05-11')
        ..['active'] = [
          _ticket('in_progress', id: 80)
            ..['due_at'] = '2026-05-12T08:01:00+07:00'
            ..['priority'] = 'urgent',
          _ticket('in_progress', id: 81)
            ..['due_at'] = '2026-05-12T08:00:00+07:00',
          _ticket('in_progress', id: 82)
            ..['due_at'] = '2026-05-11T08:00:00+07:00',
        ];
    });
    expect(find.text('Hạn 08:01, 12/05/2026'), findsOneWidget);
    expect(find.text('Sắp hết hạn · 08:00, 12/05/2026'), findsOneWidget);
    expect(find.textContaining('Quá hạn · 08:00, 11/05/2026'), findsWidgets);
    final stripes = tester.widgetList<ColoredBox>(find.byType(ColoredBox));
    expect(stripes.any((stripe) => stripe.color == const Color(0xFFD97706)),
        isTrue);
    expect(stripes.any((stripe) => stripe.color == const Color(0xFFDC2626)),
        isTrue);
    final urgentCard = find
        .ancestor(
          of: find.textContaining('IT #80'),
          matching: find.byWidgetPredicate((widget) =>
              widget is Container && widget.clipBehavior == Clip.antiAlias),
        )
        .first;
    final urgentFill = const Color(0xFFDC2626).withValues(alpha: .08);
    Color? cardFill() =>
        (tester.widget<Container>(urgentCard).decoration as BoxDecoration)
            .color;
    expect(cardFill(), urgentFill);
    clock = clock.add(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Sắp hết hạn · 08:01, 12/05/2026'), findsOneWidget);
    expect(cardFill(), urgentFill);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps old records and narrow screens usable', (tester) async {
    final clock = DateTime.parse('2026-05-11T08:00:00+07:00');
    await open(tester, () => clock, (_, __) async {
      final snapshot = _snapshot(clock, day: '2026-05-11', week: '2026-05-11');
      final ticket = (snapshot['waiting'] as List).single as Map;
      for (final field in [
        'hostname',
        'ip_address',
        'contact_name',
        'contact_phone'
      ]) {
        ticket.remove(field);
      }
      return snapshot;
    }, size: const Size(320, 568));
    expect(find.textContaining('#7'), findsWidgets);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}

Map<String, dynamic> _snapshot(
  DateTime clock, {
  required String day,
  required String week,
  String status = 'open',
}) =>
    {
      'server_time': clock.toIso8601String(),
      'day': day,
      'week_start': week,
      'waiting': [if (status == 'open') _ticket(status)],
      'active': [
        if (status == 'assigned' || status == 'in_progress') _ticket(status)
      ],
      'completed': [if (status == 'resolved') _ticket(status)],
      'shifts': [
        if (week == '2026-05-04')
          {
            'name': 'Phạm Tuần Trước',
            'starts_at': '2026-05-10T07:00:00+07:00',
            'ends_at': '2026-05-11T00:00:00+07:00',
          },
        {
          'name': 'Lê Minh Châu',
          'starts_at': week == '2026-05-04'
              ? '2026-05-10T23:00:00+07:00'
              : '2026-05-11T07:00:00+07:00',
          'ends_at': '2026-05-12T09:00:00+07:00',
        },
      ],
    };

Map<String, dynamic> _ticket(String status, {int id = 7}) => {
      'id': id,
      'status': status,
      'category': 'printer',
      'created_at': '2026-05-11T07:00:00+07:00',
      'hostname': 'KCC-PC-01',
      'ip_address': '192.0.2.3',
      'contact_name': 'Trần Thị Bình',
      'contact_phone': '0905000000',
      if (status == 'open') ...{
        'priority': 'urgent',
      } else ...{
        'name': 'Nguyễn Văn An',
        if (status == 'assigned') 'assigned_at': '2026-05-11T07:30:00+07:00',
        if (status != 'assigned') 'started_at': '2026-05-11T07:55:00+07:00',
        if (status == 'resolved') 'ended_at': '2026-05-11T07:59:00+07:00',
      },
    };
