import 'package:material_ui/material_ui.dart';

import '../../core/responsive/app_breakpoints.dart';
import '../../core/responsive/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';

/// A row of stat cards that reflows into a grid on narrow viewports.
///
/// Desktop lays the cards out in one line, exactly as the pages built by hand.
/// Tablet and phone both use a two-column grid: a single phone column made
/// four cards eat ~360px of a 640px viewport and pushed the list off-screen.
class ResponsiveStatRow extends StatelessWidget {
  final List<Widget> cards;

  const ResponsiveStatRow({super.key, required this.cards});

  @override
  Widget build(BuildContext context) {
    final bp = context.bpName;

    if (bp == kBpDesktop || bp == kBpWide) {
      // `IntrinsicHeight` lets the cards match in height without requiring a
      // bounded parent — these rows are often inside a scroll view.
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < cards.length; i++) ...[
              if (i > 0) const SizedBox(width: 16),
              Expanded(child: cards[i]),
            ],
          ],
        ),
      );
    }

    // Two columns everywhere below desktop.
    return Column(
      children: [
        for (var row = 0; row < _rowsFor(2); row++) ...[
          if (row > 0) const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var col = 0; col < 2; col++) ...[
                  if (col > 0) const SizedBox(width: 12),
                  Expanded(child: _at(cards, row * 2 + col)),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  int _rowsFor(int columns) =>
      (cards.length / columns).ceil().clamp(0, cards.length);

  Widget _at(List<Widget> source, int index) =>
      index < source.length ? source[index] : const SizedBox.shrink();
}

/// Horizontal filter/search toolbar that survives narrow viewports.
///
/// Desktop: [children] in a single line, as before.
/// Compact: [leading] (usually a search field) goes full width on top, and the
/// remaining chips scroll horizontally instead of overflowing.
class ResponsiveFilterBar extends StatelessWidget {
  final List<Widget> children;
  final Widget? leading;
  final double spacing;
  final EdgeInsets padding;

  const ResponsiveFilterBar({
    super.key,
    required this.children,
    this.leading,
    this.spacing = 12,
    this.padding = const EdgeInsets.all(12),
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isCompact = context.isCompact;

    Widget content;
    if (!isCompact) {
      // One line, always. A `Wrap` here silently moved the chips onto a
      // second row, which the pinned toolbar then clipped away, and a plain
      // `Row` overflowed whenever the controls were wider than the viewport.
      //
      // Keep room for search, then let the controls use their natural width.
      content = LayoutBuilder(
          builder: (context, constraints) => Row(
                children: [
                  if (leading != null) ...[
                    Expanded(child: leading!),
                    SizedBox(width: spacing),
                  ],
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: (constraints.maxWidth -
                              (leading == null ? 0 : 180 + spacing))
                          .clamp(0.0, constraints.maxWidth),
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: _withSpacing(children, spacing),
                      ),
                    ),
                  ),
                ],
              ));
    } else {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (leading != null) ...[
            SizedBox(width: double.infinity, child: leading),
            const SizedBox(height: 10),
          ],
          if (children.length == 1)
            SizedBox(width: double.infinity, child: children.first)
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _withSpacing(children, spacing),
              ),
            ),
        ],
      );
    }

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: content,
    );
  }

  List<Widget> _withSpacing(List<Widget> source, double gap) {
    final out = <Widget>[];
    for (var i = 0; i < source.length; i++) {
      if (i > 0) out.add(SizedBox(width: gap));
      out.add(source[i]);
    }
    return out;
  }
}

/// Page-number strip that collapses to ‹ / page x of y / › on phones.
class ResponsivePagination extends StatelessWidget {
  final int currentPage;
  final int totalPages;
  final ValueChanged<int> onPageChanged;

  const ResponsivePagination({
    super.key,
    required this.currentPage,
    required this.totalPages,
    required this.onPageChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final canPrev = currentPage > 1;
    final canNext = currentPage < totalPages;

    if (context.isPhone) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          _NavButton(
            icon: Icons.chevron_left_rounded,
            label: 'Trước',
            enabled: canPrev,
            onTap: () => onPageChanged(currentPage - 1),
          ),
          Text(
            'Trang $currentPage / $totalPages',
            style: TextStyle(color: colors.textSecondary, fontSize: 13),
          ),
          _NavButton(
            icon: Icons.chevron_right_rounded,
            label: 'Sau',
            enabled: canNext,
            onTap: () => onPageChanged(currentPage + 1),
          ),
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _NavButton(
          icon: Icons.chevron_left_rounded,
          label: 'Trước',
          enabled: canPrev,
          onTap: () => onPageChanged(currentPage - 1),
        ),
        const SizedBox(width: 8),
        for (var page = 1; page <= totalPages; page++) ...[
          if (page > 1) const SizedBox(width: 4),
          _PageChip(
            page: page,
            selected: page == currentPage,
            onTap: () => onPageChanged(page),
          ),
        ],
        const SizedBox(width: 8),
        _NavButton(
          icon: Icons.chevron_right_rounded,
          label: 'Sau',
          enabled: canNext,
          onTap: () => onPageChanged(currentPage + 1),
        ),
      ],
    );
  }
}

class _NavButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  const _NavButton({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final tint = enabled ? colors.primary : colors.textMuted.withValues(alpha: 0.5);

    return TextButton.icon(
      onPressed: enabled ? onTap : null,
      icon: Icon(icon, size: 18),
      label: Text(label, style: const TextStyle(fontSize: 13)),
      style: TextButton.styleFrom(
        foregroundColor: tint,
        disabledForegroundColor: tint,
      ),
    );
  }
}

class _PageChip extends StatelessWidget {
  final int page;
  final bool selected;
  final VoidCallback onTap;

  const _PageChip({
    required this.page,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
      child: Container(
        constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? colors.surfaceContainerHigh : Colors.transparent,
          borderRadius: BorderRadius.circular(AppDesignTokens.radiusControl),
          border: Border.all(
            color: selected ? colors.borderLight : colors.border,
          ),
        ),
        child: Text(
          '$page',
          style: TextStyle(
            color: selected ? colors.primary : colors.textSecondary,
            fontSize: 13,
            fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
            fontFeatures: AppDesignTokens.tabular,
          ),
        ),
      ),
    );
  }
}
