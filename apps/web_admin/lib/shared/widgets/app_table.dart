import 'package:davi/davi.dart';
import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';

/// Shared table appearance used by devices and the other desktop lists.
class AppTable extends StatelessWidget {
  const AppTable({super.key, required this.child, this.rowColor});

  final Widget child;
  final ThemeRowColor? rowColor;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        border: Border.all(color: colors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppDesignTokens.radiusCard),
        child: DaviTheme(
          data: DaviThemeData(
            header: HeaderThemeData(
              color: colors.surfaceDark,
              bottomBorderColor: colors.border,
              columnDividerColor: Colors.transparent,
            ),
            headerCell: HeaderCellThemeData(
              height: 40,
              alignment: Alignment.centerLeft,
              textStyle: TextStyle(
                color: colors.textMuted,
                fontWeight: FontWeight.w500,
                fontSize: 12,
              ),
              resizeAreaHoverColor: colors.borderLight,
            ),
            row: RowThemeData(
              color: (index) => rowColor?.call(index) ?? colors.surface,
              hoverBackground: (_) => colors.surfaceContainerHigh,
              dividerColor: colors.border,
              estimatedHeight: 60,
            ),
            cell: CellThemeData(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              textStyle: TextStyle(
                color: colors.textPrimary,
                fontSize: 13,
                fontFeatures: AppDesignTokens.tabular,
              ),
            ),
            columnDividerThickness: 0,
          ),
          child: child,
        ),
      ),
    );
  }
}
