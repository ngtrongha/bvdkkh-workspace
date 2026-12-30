import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';

/// Page body that scrolls as a single unit, with a filter toolbar that
/// auto-hides when the user scrolls down and reappears when they scroll up.
///
/// Replaces the `Column` + `Expanded(ListView)` layout used across the list
/// pages, where the page header and filter bar permanently occupied the top
/// 230-260px and squeezed the list itself.
///
/// ```dart
/// SliverAdaptiveBody(
///   header: ResponsivePageHeader(...),   // scrolls away
///   toolbarExtent: 92,                   // measured height of `toolbar`
///   toolbar: _buildFilterToolbar(...),   // pinned, auto-hiding
///   slivers: [ SliverList.builder(...) ],// or ScrollableExtent for a table
/// )
/// ```
class SliverAdaptiveBody extends StatefulWidget {
  /// Page title block. Scrolls away with the content.
  final Widget header;

  /// Filter / search toolbar. Pinned to the top and auto-hiding.
  final Widget toolbar;

  /// Full height of [toolbar] when shown.
  final double toolbarExtent;

  /// Slivers rendered below the toolbar.
  final List<Widget> slivers;

  /// Background behind the toolbar so content does not show through.
  final Color? toolbarBackground;

  const SliverAdaptiveBody({
    super.key,
    required this.header,
    required this.toolbar,
    required this.toolbarExtent,
    required this.slivers,
    this.toolbarBackground,
  });

  @override
  State<SliverAdaptiveBody> createState() => _SliverAdaptiveBodyState();
}

class _SliverAdaptiveBodyState extends State<SliverAdaptiveBody>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppDesignTokens.medium,
    reverseDuration: AppDesignTokens.medium,
  );

  bool _hidden = false;
  double _lastPixels = 0;

  /// The toolbar only returns once the user has scrolled back near the header,
  /// so a small nudge does not make it flicker.
  static const double _revealSlack = 48;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool _handleScroll(ScrollNotification notification) {
    if (notification is! ScrollUpdateNotification ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }

    final pixels = notification.metrics.pixels;
    final delta = pixels - _lastPixels;
    _lastPixels = pixels;

    // Scrolling towards the end (finger swiped up) hides the toolbar;
    // scrolling back towards the beginning (finger swiped down) reveals it.
    if (delta > 0.5) {
      if (!_hidden && pixels > widget.toolbarExtent) {
        _hidden = true;
        _controller.forward();
      }
    } else if (delta < -0.5) {
      if (_hidden && pixels <= widget.toolbarExtent + _revealSlack) {
        _hidden = false;
        _controller.reverse();
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final background =
        widget.toolbarBackground ?? AppColors.of(context).background;

    return NotificationListener<ScrollNotification>(
      onNotification: _handleScroll,
      // `SliverPersistentHeader` has no `animation` parameter in this Flutter
      // version, so the sliver only re-reads `maxExtent` when its delegate is
      // replaced. Rebuilding on every animation tick creates a fresh delegate
      // and forces the relayout; the controller only ticks while the toolbar
      // is collapsing or expanding, so this costs nothing at rest.
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) => CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: widget.header),
            SliverPersistentHeader(
              pinned: true,
                delegate: _ToolbarHeaderDelegate(
                  animation: CurvedAnimation(
                    parent: _controller,
                    curve: AppDesignTokens.easeOut,
                  ),
                fullExtent: widget.toolbarExtent,
                background: background,
                child: widget.toolbar,
              ),
            ),
            ...widget.slivers,
          ],
        ),
      ),
    );
  }
}

class _ToolbarHeaderDelegate extends SliverPersistentHeaderDelegate {
  _ToolbarHeaderDelegate({
    required this.animation,
    required this.fullExtent,
    required this.background,
    required this.child,
  });

  final Animation<double> animation;
  final double fullExtent;
  final Color background;
  final Widget child;

  @override
  double get minExtent => 0;

  /// The extent itself shrinks, not just the contents. Returning a smaller
  /// box while keeping `maxExtent` fixed would leave layoutExtent (92) ahead
  /// of paintExtent (0) and throw "SliverGeometry is not valid".
  @override
  double get maxExtent => fullExtent * (1 - animation.value);

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final extent = maxExtent;
    if (extent <= 0.5) return const SizedBox.shrink();

    return SizedBox(
      height: extent,
      width: double.infinity,
      // The toolbar is authored at its full height, so clip it down to the
      // shrunken box rather than asking callers to animate their own layout.
      child: ClipRect(
        child: SizedBox(
          height: fullExtent,
          width: double.infinity,
          child: ColoredBox(color: background, child: child),
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _ToolbarHeaderDelegate oldDelegate) => true;
}

/// Gives an inner scrollable (a `davi`/`DataTable2` table, a card `ListView`)
/// the exact height left under the pinned toolbar.
///
/// Sizing it by hand was wrong: `MediaQuery.of(context).height` is the whole
/// screen and still includes the app bar and the bottom navigation, so every
/// page had to guess a `- 240`/`- 340` constant to compensate. On a 390x844
/// phone the real body area is 716px, i.e. 128px less than `MediaQuery`, and
/// the guess missed by that much. The scroll viewport already *is* the body
/// area, so [SliverLayoutBuilder] reports the number directly.
class SliverToolbarFill extends StatelessWidget {
  /// Must match the `toolbarExtent` given to [SliverAdaptiveBody].
  final double toolbarExtent;

  final Widget child;

  /// Additional vertical space to reserve at the bottom of the content area.
  /// Use this when the child has bottom padding that would otherwise cause
  /// a small overflow (e.g., `ListView` with `EdgeInsets.all(12)`).
  final double bottomPadding;

  /// Floor so a very short viewport still renders something scrollable
  /// instead of collapsing the content to nothing.
  static const double minHeight = 200;

  const SliverToolbarFill({
    super.key,
    required this.toolbarExtent,
    required this.child,
    this.bottomPadding = 0,
  });

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final height =
            constraints.viewportMainAxisExtent - toolbarExtent - bottomPadding;
        return SliverToBoxAdapter(
          child: SizedBox(
            height: height < minHeight ? minHeight : height,
            child: child,
          ),
        );
      },
    );
  }
}
