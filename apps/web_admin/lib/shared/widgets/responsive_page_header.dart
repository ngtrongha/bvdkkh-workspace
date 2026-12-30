import 'package:material_ui/material_ui.dart';

import '../../core/responsive/responsive.dart';
import '../../core/theme/app_colors.dart';

/// Page title block that reflows on narrow viewports.
class ResponsivePageHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData? leadingIcon;
  final List<Widget> actions;
  final double titleFontSize;
  final double subtitleFontSize;
  final EdgeInsetsGeometry padding;

  const ResponsivePageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.leadingIcon,
    this.actions = const [],
    this.titleFontSize = 24,
    this.subtitleFontSize = 13,
    this.padding = const EdgeInsets.only(bottom: 16),
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isCompact = context.isCompact;

    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          style: TextStyle(
            color: colors.textPrimary,
            fontSize: isCompact ? titleFontSize - 4 : titleFontSize,
            fontWeight: FontWeight.w500,
            letterSpacing: 0,
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle!,
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: isCompact ? subtitleFontSize : subtitleFontSize,
              fontWeight: FontWeight.w400,
            ),
          ),
        ],
      ],
    );

    if (actions.isEmpty) {
      return Padding(padding: padding, child: heading);
    }

    if (!isCompact) {
      return Padding(
        padding: padding,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(child: heading),
            const SizedBox(width: 16),
            Row(mainAxisSize: MainAxisSize.min, children: actions),
          ],
        ),
      );
    }

    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          heading,
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: actions),
        ],
      ),
    );
  }
}
