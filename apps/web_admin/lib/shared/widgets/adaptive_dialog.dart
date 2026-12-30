import 'package:material_ui/material_ui.dart';

import '../../core/responsive/responsive.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_theme.dart';

/// Opens dialogs that behave sensibly on a phone.
///
/// Contract: [builder] returns the dialog **content** (title / body / actions
/// as a single scrollable column), not a `Dialog` or `AlertDialog`. The
/// surface, padding, scroll behaviour and presentation are supplied here so
/// the same content works on every breakpoint.
///
/// Desktop (>= 900px): a centred dialog capped at [desktopWidth] — visually
/// identical to the hand-rolled dialogs this replaced.
/// Mobile (< 900px): a near full-height bottom sheet with a drag handle.
/// A 740px-wide form dialog becomes a scrollable sheet instead of clipping.
///
/// For plain confirmations and alerts, prefer `package:adaptive_dialog`, which
/// adapts them without touching the call sites.
class AdaptiveDialog {
  AdaptiveDialog._();

  /// Height of the mobile sheet as a fraction of the available height.
  static const double sheetHeightFactor = 0.94;

  /// Height left for content inside a mobile sheet, after the grabber.
  /// Exposed so scroll views can size themselves against it.
  static double availableContentHeight(BuildContext context) {
    return MediaQuery.sizeOf(context).height * sheetHeightFactor -
        _kGrabberHeight;
  }

  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    double desktopWidth = 560,
    bool barrierDismissible = true,
    String? barrierLabel,
    Widget? trailingActions,
  }) {
    if (context.isCompact) {
      return showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        isDismissible: barrierDismissible,
        barrierLabel: barrierLabel,
        backgroundColor: Colors.transparent,
        builder: (_) => _MobileSheet(
          builder: builder,
          trailingActions: trailingActions,
        ),
      );
    }

    return showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (_) => _DesktopDialog(
        desktopWidth: desktopWidth,
        builder: builder,
        trailingActions: trailingActions,
      ),
    );
  }
}

const double _kGrabberHeight = 28;

/// Padding between the dialog surface edge and its content.
const EdgeInsets _contentPadding = EdgeInsets.all(24);

class _DesktopDialog extends StatelessWidget {
  final double desktopWidth;
  final WidgetBuilder builder;
  final Widget? trailingActions;

  const _DesktopDialog({
    required this.desktopWidth,
    required this.builder,
    required this.trailingActions,
  });

  @override
  Widget build(BuildContext context) {
    final viewportWidth = context.viewportWidth;
    final cap = desktopWidth > viewportWidth ? viewportWidth : desktopWidth;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: cap,
          maxHeight: context.viewportHeight - 48,
        ),
        child: _Surface(builder: builder, trailingActions: trailingActions),
      ),
    );
  }
}

class _MobileSheet extends StatelessWidget {
  final WidgetBuilder builder;
  final Widget? trailingActions;

  const _MobileSheet({required this.builder, required this.trailingActions});

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      heightFactor: AdaptiveDialog.sheetHeightFactor,
      widthFactor: 1,
      child: _Surface(
        builder: builder,
        trailingActions: trailingActions,
        isSheet: true,
      ),
    );
  }
}

/// Shared surface. On desktop it is a floating rounded card; on mobile a
/// sheet anchored to the bottom edge. Content is always scrollable so tall
/// forms never overflow, and [trailingActions] stays pinned outside the
/// scroll area.
class _Surface extends StatelessWidget {
  final WidgetBuilder builder;
  final Widget? trailingActions;
  final bool isSheet;

  const _Surface({
    required this.builder,
    required this.trailingActions,
    this.isSheet = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final media = MediaQuery.of(context);

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: isSheet
            ? const BorderRadius.vertical(
                top: Radius.circular(AppDesignTokens.radiusPanel))
            : BorderRadius.circular(AppDesignTokens.radiusPanel),
        border: isSheet ? null : Border.all(color: colors.border),
        boxShadow: AppDesignTokens.floatingShadow(colors.isDark),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (isSheet) const _Grabber(),
          Flexible(
            child: SingleChildScrollView(
              // Leaves room for the on-screen keyboard.
              padding: EdgeInsets.only(
                bottom: media.viewInsets.bottom,
              ),
              child: Padding(
                padding: isSheet ? const EdgeInsets.all(16) : _contentPadding,
                child: builder(context),
              ),
            ),
          ),
          if (trailingActions != null)
            Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(
                isSheet ? 16 : 24,
                12,
                isSheet ? 16 : 24,
                12 + media.padding.bottom,
              ),
              decoration: BoxDecoration(
                color: colors.surfaceDark,
                border: Border(top: BorderSide(color: colors.border)),
              ),
              child: trailingActions,
            ),
        ],
      ),
    );
  }
}

class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _kGrabberHeight,
      child: Center(
        child: Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: AppColors.of(context).border,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }
}
