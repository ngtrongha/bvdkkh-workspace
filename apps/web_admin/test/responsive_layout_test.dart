import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:responsive_framework/responsive_framework.dart';
import 'package:bvdkkh_workspace_admin/core/responsive/app_breakpoints.dart';
import 'package:bvdkkh_workspace_admin/core/responsive/responsive.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/adaptive_data_view.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/responsive_layouts.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/responsive_page_header.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_colors.dart';

/// Viewport widths the portal must survive: small phone, common phone, large
/// phone, tablet, and a desktop that must stay pixel-identical to before.
const Map<String, Size> _viewports = {
  'iPhone SE (320)': Size(320, 568),
  'iPhone 15 (393)': Size(393, 852),
  'Pixel 7 Pro (412)': Size(412, 892),
  'iPad mini (768)': Size(768, 1024),
  'Desktop (1280)': Size(1280, 900),
};

void main() {
  Widget wrap(Widget child, {required Breakpoint breakpoint}) {
    return MaterialApp(
      theme: ThemeData.dark(),
      builder: (context, inner) => ResponsiveBreakpoints.builder(
        breakpoints: [breakpoint],
        child: inner!,
      ),
      home: Scaffold(body: child),
    );
  }

  group('breakpoint classification', () {
    test('app breakpoints cover the widths the portal supports', () {
      expect(ResponsiveContext.nameForWidth(320), kBpPhone);
      expect(ResponsiveContext.nameForWidth(599), kBpPhone);
      expect(ResponsiveContext.nameForWidth(600), kBpTablet);
      expect(ResponsiveContext.nameForWidth(899), kBpTablet);
      expect(ResponsiveContext.nameForWidth(900), kBpDesktop);
      expect(ResponsiveContext.nameForWidth(1439), kBpDesktop);
      expect(ResponsiveContext.nameForWidth(1440), kBpWide);
    });

    test('the boundary constants match the thresholds the app already used',
        () {
      // `admin_scaffold`, `devices_page` and `sessions_page` switched layout
      // at >= 900; `ResponsiveUtils` treated < 600 as a phone.
      expect(kPhoneMaxWidth, 600);
      expect(kDesktopMinWidth, 900);
    });
  });

  for (final count in [0, 1]) {
    testWidgets('pull to refresh works with $count mobile records',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var refreshes = 0;
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: const [
          ui.DefaultMaterialLocalizations.delegate,
          ui.DefaultWidgetsLocalizations.delegate,
        ],
        home: Scaffold(
          body: AdaptiveDataView<int>(
            items: List.generate(count, (index) => index),
            cardBuilder: (_, index) => ListTile(title: Text('Device $index')),
            tableBuilder: (_) => const Text('Desktop'),
            onRefresh: () async => refreshes++,
          ),
        ),
      ));
      await tester.drag(find.byType(ListView), const Offset(0, 300));
      await tester.pumpAndSettle();
      expect(refreshes, 1);
      expect(tester.takeException(), isNull);
    });
  }

  for (final entry in _viewports.entries) {
    final label = entry.key;
    final size = entry.value;

    testWidgets('$label renders page header, stat row and filter bar',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bp = Breakpoint(
        start: 0,
        end: double.infinity,
        name: ResponsiveContext.nameForWidth(size.width),
      );

      await tester.pumpWidget(wrap(
        Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                ResponsivePageHeader(
                  title: 'Quản lý Người dùng & Tài khoản',
                  subtitle: 'Danh sách tài khoản kỹ thuật viên, phân quyền',
                  leadingIcon: Icons.manage_accounts_rounded,
                  actions: [
                    OutlinedButton.icon(
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Làm mới danh sách'),
                      onPressed: () {},
                    ),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.person_add_rounded, size: 18),
                      label: const Text('Thêm tài khoản'),
                      onPressed: () {},
                    ),
                  ],
                ),
                ResponsiveStatRow(
                  cards: List.generate(
                    4,
                    (i) => Container(
                      height: 72,
                      color: AppColors.darkSurface,
                      alignment: Alignment.center,
                      child: Text('Thẻ $i'),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ResponsiveFilterBar(
                  leading: const TextField(
                    decoration: InputDecoration(
                      hintText: 'Tìm theo username, họ tên hoặc email...',
                    ),
                  ),
                  children: const [
                    Chip(label: Text('Tất cả quyền')),
                    Chip(label: Text('Quản trị viên (Admin)')),
                    Chip(label: Text('Kỹ thuật viên (User)')),
                    Chip(label: Text('Tất cả trạng thái')),
                    Chip(label: Text('Hoạt động')),
                    Chip(label: Text('Đã khóa')),
                  ],
                ),
              ],
            ),
          ),
        ),
        breakpoint: bp,
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    testWidgets('$label renders adaptive data view', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final bp = Breakpoint(
        start: 0,
        end: double.infinity,
        name: ResponsiveContext.nameForWidth(size.width),
      );

      await tester.pumpWidget(wrap(
        AdaptiveDataView<int>(
          items: List.generate(12, (i) => i),
          cardBuilder: (context, index) => Card(
            child: ListTile(
              title: Text('Thiết bị $index'),
              subtitle: const Text('192.168.1.100'),
              trailing: const Icon(Icons.cast_connected_rounded),
            ),
          ),
          tableBuilder: (context) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: 1200,
              child: Column(
                children: List.generate(
                  12,
                  (i) => Row(
                    children: [
                      SizedBox(width: 200, child: Text('Thiết bị $i')),
                      const SizedBox(width: 220, child: Text('192.168.1.100')),
                      const SizedBox(width: 140, child: Text('Windows 11')),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        breakpoint: bp,
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  }

  group('ResponsiveStatRow columns', () {
    Future<void> pumpCards(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(
        ResponsiveStatRow(
          cards: List.generate(
            4,
            (i) => Container(height: 72, color: AppColors.darkSurface),
          ),
        ),
        breakpoint: Breakpoint(
          start: 0,
          end: double.infinity,
          name: ResponsiveContext.nameForWidth(size.width),
        ),
      ));
      await tester.pumpAndSettle();
    }

    /// A 640px phone showing four full-width cards used to eat ~360px of the
    /// viewport, pushing the list off-screen. Two columns halve that.
    testWidgets('phone uses two columns instead of one tall stack',
        (tester) async {
      await pumpCards(tester, const Size(393, 852));

      final boxes = <Rect>{};
      for (var i = 0; i < 4; i++) {
        final container = find
            .descendant(
              of: find.byType(ResponsiveStatRow),
              matching: find.byType(Container),
            )
            .at(i);
        boxes.add(tester.getRect(container));
      }

      // Cards 0 and 1 share a row; card 2 starts a new one.
      expect(boxes.elementAt(0).top, boxes.elementAt(1).top,
          reason: 'first two cards must sit side by side on a phone');
      expect(boxes.elementAt(2).top, greaterThan(boxes.elementAt(1).top),
          reason: 'the third card wraps to the next row');
      expect(tester.takeException(), isNull);
    });

    testWidgets('desktop keeps all four cards on one line', (tester) async {
      await pumpCards(tester, const Size(1280, 900));

      final boxes = <Rect>{};
      for (var i = 0; i < 4; i++) {
        final container = find
            .descendant(
              of: find.byType(ResponsiveStatRow),
              matching: find.byType(Container),
            )
            .at(i);
        boxes.add(tester.getRect(container));
      }

      expect(
        boxes.map((r) => r.top).toSet().length,
        1,
        reason: 'desktop parity: one row, unchanged from the original layout',
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('ResponsiveFilterBar desktop stays on one line', () {
    /// Three chips plus a 340px search field: wider than the 900px viewport
    /// once padding is added, which used to overflow the row and clip the
    /// controls on the right.
    Widget bar() {
      return ResponsiveFilterBar(
        leading: const SizedBox(height: 40, width: 340, child: Text('search')),
        children: [
          for (final label in ['Tất cả', 'Windows', 'Linux', 'macOS'])
            SizedBox(height: 36, width: 150, child: Text(label)),
        ],
      );
    }

    Future<void> pumpBar(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(
        bar(),
        breakpoint: Breakpoint(
          start: 0,
          end: double.infinity,
          name: ResponsiveContext.nameForWidth(size.width),
        ),
      ));
      await tester.pumpAndSettle();
    }

    testWidgets('search and chips never wrap onto a second row',
        (WidgetTester tester) async {
      await pumpBar(tester, const Size(1280, 900));

      final rects = <Rect>[];
      for (final label in ['search', 'Tất cả', 'Windows', 'Linux', 'macOS']) {
        rects.add(tester.getRect(find.text(label)));
      }

      // Heights differ, and the row centres its children, so compare the
      // vertical midpoints rather than the tops.
      final centres = rects.map((r) => r.center.dy).toSet();
      expect(
        centres.length,
        1,
        reason: 'a second row means the pinned toolbar clips it away',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('nothing spills past the right edge',
        (WidgetTester tester) async {
      await pumpBar(tester, const Size(1280, 900));

      final viewWidth =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      for (final label in ['search', 'Tất cả', 'Windows']) {
        expect(
          tester.getRect(find.text(label)).right,
          lessThanOrEqualTo(viewWidth),
          reason: '$label is clipped on the right',
        );
      }
      expect(tester.takeException(), isNull);
    });
  });
}
