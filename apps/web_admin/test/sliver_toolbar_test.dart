import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/responsive_layouts.dart';
import 'package:bvdkkh_workspace_admin/shared/widgets/sliver_adaptive_body.dart';

const double _toolbarExtent = 92.0;

Widget _buildPage({required int itemCount}) {
  return MaterialApp(
    home: Scaffold(
      body: SliverAdaptiveBody(
        toolbarExtent: _toolbarExtent,
        header: const SizedBox(height: 120, child: Text('PAGE HEADER')),
        toolbar: const SizedBox(
          height: _toolbarExtent,
          child: ColoredBox(
            color: Color(0xFF00BFA5),
            child: Text('TOOLBAR', textDirection: TextDirection.ltr),
          ),
        ),
        slivers: [
          SliverList.builder(
            itemCount: itemCount,
            itemBuilder: (context, i) => SizedBox(
              height: 80,
              child: Text('ROW $i', textDirection: TextDirection.ltr),
            ),
          ),
        ],
      ),
    ),
  );
}

Future<void> _scroll(WidgetTester tester, double dy) async {
  await tester.drag(find.byType(CustomScrollView), Offset(0, dy));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {});

  testWidgets('horizontal filters do not collapse the page toolbar',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SliverAdaptiveBody(
          toolbarExtent: 64,
          header: const SizedBox(height: 80),
          toolbar: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < 10; i++)
                  SizedBox(width: 100, child: Text('Filter $i')),
              ],
            ),
          ),
          slivers: const [SliverToBoxAdapter(child: SizedBox(height: 2000))],
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.drag(
        find.byType(SingleChildScrollView), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(find.text('Filter 4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('toolbar is visible at full height before any scroll',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_buildPage(itemCount: 40));
    await tester.pumpAndSettle();

    expect(find.text('TOOLBAR'), findsOneWidget);
    expect(tester.getSize(find.text('TOOLBAR')).height,
        closeTo(_toolbarExtent, 1));
  });

  testWidgets('scrolling down collapses the toolbar, scrolling up restores it',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_buildPage(itemCount: 60));
    await tester.pumpAndSettle();

    // --- scroll down: toolbar must hide ---
    await _scroll(tester, -400);
    expect(
      find.text('TOOLBAR'),
      findsNothing,
      reason: 'toolbar subtree is dropped once fully collapsed',
    );

    // --- scroll back up: toolbar must come back ---
    await _scroll(tester, 400);
    await _scroll(tester, 400);
    expect(find.text('TOOLBAR'), findsOneWidget,
        reason: 'toolbar should return after scrolling up');
    expect(tester.getSize(find.text('TOOLBAR')).height,
        closeTo(_toolbarExtent, 1));
  });

  testWidgets('no RenderFlex overflow at a 320px viewport', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(_buildPage(itemCount: 40));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });

  testWidgets('SliverToolbarFill gives an inner table a bounded height',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SliverAdaptiveBody(
            toolbarExtent: _toolbarExtent,
            header: const SizedBox(height: 120, child: Text('HEADER')),
            toolbar:
                const SizedBox(height: _toolbarExtent, child: Text('TOOLBAR')),
            slivers: const [
              SliverToolbarFill(
                toolbarExtent: _toolbarExtent,
                child: ColoredBox(
                  color: Color(0xFF102030),
                  child: Text('TABLE', textDirection: TextDirection.ltr),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('TABLE'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SliverToolbarFill sizes from the viewport, not the screen',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    late Size filled;
    late Size screen;
    late double bodyHeight;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: const PreferredSize(
            preferredSize: Size.fromHeight(57),
            child: Text('APPBAR'),
          ),
          bottomNavigationBar: const SizedBox(height: 64),
          // Measured rather than assumed: how much chrome Scaffold strips is
          // its own business, the fill must simply follow what is left.
          body: LayoutBuilder(
            builder: (context, constraints) {
              bodyHeight = constraints.maxHeight;
              return SliverAdaptiveBody(
                toolbarExtent: _toolbarExtent,
                header: const SizedBox.shrink(),
                toolbar: const SizedBox(height: _toolbarExtent),
                slivers: [
                  SliverToolbarFill(
                    toolbarExtent: _toolbarExtent,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        filled = constraints.biggest;
                        screen = MediaQuery.sizeOf(context);
                        return const SizedBox.shrink();
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Exactly the scroll viewport minus the pinned toolbar — the old code
    // guessed `- 240`/`- 340` from the 844px screen and overshot the nav bar.
    expect(filled.height, bodyHeight - _toolbarExtent);
    expect(bodyHeight, lessThan(screen.height));
    expect(filled.height, lessThan(screen.height));
    expect(tester.takeException(), isNull);
  });

  group('toolbar extent covers the whole toolbar', () {
    const extent = 64.0;
    const content = 40.0;
    const vpad = 12.0;

    Widget page(Widget toolbar) {
      return MaterialApp(
        home: Scaffold(
          body: SliverAdaptiveBody(
            toolbarExtent: extent,
            header: const SizedBox(height: 100, child: Text('HEADER')),
            toolbar: toolbar,
            slivers: const [
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 200,
                  child: Text('CONTENT', textDirection: TextDirection.ltr),
                ),
              ),
            ],
          ),
        ),
      );
    }

    testWidgets('padding left outside the sized box is clipped away',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final barKey = GlobalKey();
      await tester.pumpWidget(page(
        // The shape every page used to have: padding wrapped around the
        // sized box, so the toolbar was 64px taller than what was reserved.
        Padding(
          padding: const EdgeInsets.symmetric(vertical: vpad),
          child: SizedBox(
            key: barKey,
            height: extent,
            child: const Text('TOOLBAR', textDirection: TextDirection.ltr),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(
        tester.getSize(find.byKey(barKey)).height,
        lessThanOrEqualTo(extent),
        reason: 'the pinned header only paints maxExtent, so the lower '
            '${2 * vpad}px of padding are simply invisible',
      );
    });

    testWidgets('padding inside the sized box leaves no dead strip',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(page(
        SizedBox(
          height: extent,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: vpad),
            child: const SizedBox(
              height: content,
              child: Text('TOOLBAR', textDirection: TextDirection.ltr),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // Header (100) then the toolbar (64) — content starts immediately after.
      expect(tester.getTopLeft(find.text('CONTENT')).dy, 100 + extent);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a real filter bar fits the height the pages reserve',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      // Same shape the six list pages use: the bar gets `content + padding`,
      // and the page padding is folded into `extent`. If a chip or the search
      // field grows, this is what notices — a `SliverPersistentHeader` just
      // clips the difference with no error anywhere.
      await tester.pumpWidget(page(
        SizedBox(
          height: extent,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: vpad),
            child: const ResponsiveFilterBar(
              leading: TextField(),
              children: [
                Chip(label: Text('Tất cả (11)')),
                Chip(label: Text('Quản trị viên')),
                Chip(label: Text('Người dùng')),
                Chip(label: Text('Đã xác thực 2FA')),
                Chip(label: Text('Chưa xác thực')),
                Chip(label: Text('Không giới hạn')),
              ],
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });
  });
}
