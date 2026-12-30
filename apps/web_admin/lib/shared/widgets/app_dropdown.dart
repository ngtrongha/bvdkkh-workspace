import 'package:animated_custom_dropdown/custom_dropdown.dart';
import 'package:flutter/material.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_colors.dart';
import 'package:bvdkkh_workspace_admin/core/theme/app_theme.dart';
import 'package:bvdkkh_workspace_admin/core/utils/vietnamese_utils.dart';

/// Representation of an item in [AppDropdown] with optional icon and search support.
class AppDropdownItem<T> with CustomDropdownListFilter {
  final T value;
  final String label;
  final IconData? icon;
  final Color? iconColor;
  final String? subtitle;

  const AppDropdownItem({
    required this.value,
    required this.label,
    this.icon,
    this.iconColor,
    this.subtitle,
  });

  @override
  String toString() => label;

  @override
  bool filter(String query) {
    return VietnameseUtils.match(label, query) ||
        (subtitle != null && VietnameseUtils.match(subtitle, query));
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppDropdownItem<T> &&
          runtimeType == other.runtimeType &&
          value == other.value;

  @override
  int get hashCode => value.hashCode;
}

/// Unified, animated dropdown component for BVĐKKH - Remote Admin Web.
/// Powered by [CustomDropdown] from nimated_custom_dropdown.
class AppDropdown<T> extends StatelessWidget {
  final List<T> items;
  final T? initialItem;
  final SingleSelectController<T>? controller;
  final String? hintText;
  final String? labelText;
  final Widget? prefixIcon;
  final ValueChanged<T?>? onChanged;
  final String? Function(T?)? validator;
  final bool isSearchable;
  final bool isCompact;
  final double? height;
  final double? width;
  final Widget Function(BuildContext context, T item, bool isSelected)?
      headerBuilder;
  final Widget Function(BuildContext context, T item, bool isSelected,
      VoidCallback onItemSelect)? listItemBuilder;

  const AppDropdown({
    super.key,
    required this.items,
    this.initialItem,
    this.controller,
    this.hintText,
    this.labelText,
    this.prefixIcon,
    this.onChanged,
    this.validator,
    this.isSearchable = false,
    this.isCompact = false,
    this.height,
    this.width,
    this.headerBuilder,
    this.listItemBuilder,
  });

  /// Factory for searchable dropdowns (e.g. searching across many device groups).
  const AppDropdown.search({
    super.key,
    required this.items,
    this.initialItem,
    this.controller,
    this.hintText,
    this.labelText,
    this.prefixIcon,
    this.onChanged,
    this.validator,
    this.isCompact = false,
    this.height,
    this.width,
    this.headerBuilder,
    this.listItemBuilder,
  }) : isSearchable = true;

  /// Factory for compact dropdowns (e.g. table pagination page sizes).
  const AppDropdown.compact({
    super.key,
    required this.items,
    this.initialItem,
    this.controller,
    this.hintText,
    this.labelText,
    this.prefixIcon,
    this.onChanged,
    this.validator,
    this.isSearchable = false,
    this.height = 32,
    this.width,
    this.headerBuilder,
    this.listItemBuilder,
  }) : isCompact = true;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final effectiveHeight = height ?? (isCompact ? 32.0 : 40.0);
    final fontSize = isCompact ? 12.0 : 13.0;

    final effectiveClosedHeaderPadding = isCompact
        ? const EdgeInsets.symmetric(horizontal: 12, vertical: 4)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    final effectiveExpandedHeaderPadding = isCompact
        ? const EdgeInsets.symmetric(horizontal: 12, vertical: 4)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    final effectiveListItemPadding = isCompact
        ? const EdgeInsets.symmetric(horizontal: 12, vertical: 8)
        : const EdgeInsets.symmetric(horizontal: 12, vertical: 8);
    const effectiveItemsListPadding = EdgeInsets.symmetric(vertical: 4);

    final decoration = CustomDropdownDecoration(
      closedFillColor: colors.surfaceDark,
      expandedFillColor: colors.surface,
      closedBorder: Border.all(color: colors.border, width: 1),
      expandedBorder: Border.all(color: colors.borderLight, width: 1),
      closedBorderRadius: BorderRadius.circular(
          isCompact ? AppDesignTokens.radiusTag : AppDesignTokens.radiusControl),
      expandedBorderRadius: BorderRadius.circular(
          isCompact ? AppDesignTokens.radiusTag : AppDesignTokens.radiusControl),
      closedHeaderHeight: effectiveHeight,
      closedShadow: const [],
      expandedShadow: AppDesignTokens.floatingShadow(colors.isDark),
      headerStyle: TextStyle(
        color: colors.textPrimary,
        fontSize: fontSize,
        fontWeight: isCompact ? FontWeight.w500 : FontWeight.w400,
        height: 1.2,
      ),
      hintStyle: TextStyle(
        color: colors.textMuted,
        fontSize: fontSize,
        height: 1.2,
      ),
      listItemStyle: TextStyle(
        color: colors.textPrimary,
        fontSize: fontSize,
        fontWeight: FontWeight.w400,
        height: 1.2,
      ),
      closedSuffixIcon: Icon(
        Icons.keyboard_arrow_down_rounded,
        size: 16,
        color: colors.textMuted,
      ),
      expandedSuffixIcon: Icon(
        Icons.keyboard_arrow_up_rounded,
        size: 16,
        color: colors.primary,
      ),
      prefixIcon: prefixIcon,
      labelStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: colors.textSecondary,
          ),
      floatingLabelStyle: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: colors.textSecondary,
          ),
      listItemDecoration: ListItemDecoration(
        selectedColor: colors.surfaceContainerHigh,
        highlightColor: colors.surfaceHighlight,
        splashColor: colors.surfaceContainerHigh,
      ),
      searchFieldDecoration: SearchFieldDecoration(
        fillColor: colors.surfaceDark,
        textStyle: TextStyle(color: colors.textPrimary, fontSize: 13),
        hintStyle: TextStyle(color: colors.textMuted, fontSize: 13),
        prefixIcon:
            Icon(Icons.search_rounded, size: 16, color: colors.textMuted),
      ),
    );

    const animation = CustomDropdownAnimation(
      type: DropdownAnimationType.scaleFade,
      duration: AppDesignTokens.medium,
      curve: AppDesignTokens.easeOut,
      staggerItems: false,
    );

    Widget effectiveHeaderBuilder(
        BuildContext context, T item, bool isSelected) {
      if (headerBuilder != null) {
        return headerBuilder!(context, item, isSelected);
      }
      if (item is AppDropdownItem) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (item.icon != null) ...[
              Icon(
                item.icon,
                size: 16,
                color: item.iconColor ?? colors.textMuted,
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: Text(
                item.label,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: fontSize,
                  fontWeight: FontWeight.w500,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      }
      return Text(
        item.toString(),
        style: TextStyle(
          color: colors.textPrimary,
          fontSize: fontSize,
          fontWeight: isCompact ? FontWeight.w600 : FontWeight.w500,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    Widget effectiveListItemBuilder(BuildContext context, T item,
        bool isSelected, VoidCallback onItemSelect) {
      if (listItemBuilder != null) {
        return listItemBuilder!(context, item, isSelected, onItemSelect);
      }
      if (item is AppDropdownItem) {
        return Row(
          children: [
            if (item.icon != null) ...[
              Icon(
                item.icon,
                size: 16,
                color: item.iconColor ?? colors.textMuted,
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.label,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: fontSize,
                      fontWeight:
                          isSelected ? FontWeight.w500 : FontWeight.w400,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (item.subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      item.subtitle!,
                      style: TextStyle(
                        color: colors.textMuted,
                        fontSize: fontSize - 2,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            if (isSelected)
              Icon(Icons.check_rounded,
                  size: isCompact ? 14 : 16, color: colors.primary),
          ],
        );
      }
      return Text(
        item.toString(),
        style: TextStyle(
          color: colors.textPrimary,
          fontSize: fontSize,
          fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    Widget dropdownWidget;
    if (isSearchable) {
      dropdownWidget = CustomDropdown<T>.search(
        items: items,
        initialItem: initialItem,
        controller: controller,
        hintText: hintText,
        labelText: labelText,
        closedHeaderPadding: effectiveClosedHeaderPadding,
        expandedHeaderPadding: effectiveExpandedHeaderPadding,
        listItemPadding: effectiveListItemPadding,
        itemsListPadding: effectiveItemsListPadding,
        decoration: decoration,
        animation: animation,
        validator: validator,
        onChanged: onChanged,
        headerBuilder: effectiveHeaderBuilder,
        listItemBuilder: effectiveListItemBuilder,
        searchHintText: 'Tìm kiếm',
      );
    } else {
      dropdownWidget = CustomDropdown<T>(
        items: items,
        initialItem: initialItem,
        controller: controller,
        hintText: hintText,
        labelText: labelText,
        closedHeaderPadding: effectiveClosedHeaderPadding,
        expandedHeaderPadding: effectiveExpandedHeaderPadding,
        listItemPadding: effectiveListItemPadding,
        itemsListPadding: effectiveItemsListPadding,
        decoration: decoration,
        animation: animation,
        validator: validator,
        onChanged: onChanged,
        headerBuilder: effectiveHeaderBuilder,
        listItemBuilder: effectiveListItemBuilder,
      );
    }

    if (width != null) {
      return SizedBox(width: width, child: dropdownWidget);
    }

    return dropdownWidget;
  }
}
