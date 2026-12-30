import 'package:material_ui/material_ui.dart';

import '../../core/responsive/responsive.dart';
import '../../core/theme/app_colors.dart';

/// Chooses between a desktop data table and a mobile card list for the same
/// collection.
///
/// Replaces the `if (isDesktop) return table; else return cards;` branching
/// that was duplicated across pages — `devices_page` already did this inline,
/// and the rest of the portal had no mobile branch at all.
///
/// [tableBuilder] and [cardBuilder] are handed the item count and an item
/// builder; only the one matching the current breakpoint is ever invoked.
/// On mobile the result is wrapped in a `RefreshIndicator` so pull-to-refresh
/// works like a native list, matching what `devices_page` already did.
class AdaptiveDataView<T> extends StatelessWidget {
  final List<T> items;
  final IndexedWidgetBuilder cardBuilder;
  final Widget Function(BuildContext context) tableBuilder;
  final Future<void> Function()? onRefresh;
  final EdgeInsets? cardPadding;
  final Widget? emptyState;

  const AdaptiveDataView({
    super.key,
    required this.items,
    required this.cardBuilder,
    required this.tableBuilder,
    this.onRefresh,
    this.cardPadding,
    this.emptyState,
  });

  @override
  Widget build(BuildContext context) {
    final isDesktop = context.isDesktop;

    if (isDesktop) return tableBuilder(context);

    if (items.isEmpty && emptyState != null) return emptyState!;

    final list = ListView.separated(
      physics: onRefresh == null ? null : const AlwaysScrollableScrollPhysics(),
      padding: cardPadding ??
          EdgeInsets.symmetric(vertical: context.isPhone ? 4 : 8),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox.shrink(),
      itemBuilder: (context, index) => cardBuilder(context, index),
    );

    if (onRefresh == null) return list;

    return RefreshIndicator(
      onRefresh: onRefresh!,
      color: AppColors.of(context).primary,
      child: list,
    );
  }
}

/// Centred empty / error placeholder shared by the list pages.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Color? iconColor;

  const EmptyState({
    super.key,
    required this.icon,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.iconColor,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final tint = iconColor ?? colors.textSecondary;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: tint.withValues(alpha: 0.7)),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.textSecondary, fontSize: 13),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 16),
              ElevatedButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
