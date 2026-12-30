import 'package:flutter/widgets.dart';
import 'package:responsive_framework/responsive_framework.dart';

import 'app_breakpoints.dart';

/// Responsive helpers exposed on [BuildContext].
///
/// Prefers the breakpoint resolved by `ResponsiveBreakpoints`, but falls back
/// to measuring the viewport directly. The fallback matters because
/// `ResponsiveBreakpoints` only knows its size after the first post-frame
/// callback, and because widgets can legitimately be pumped in tests without
/// the app root. Both paths agree by construction — they share the width
/// constants in `app_breakpoints.dart`.
extension ResponsiveContext on BuildContext {
  ResponsiveBreakpointsData? get _breakpointsData =>
      dependOnInheritedWidgetOfExactType<InheritedResponsiveBreakpoints>()
          ?.data;

  /// Viewport width in logical pixels.
  double get viewportWidth => MediaQuery.sizeOf(this).width;

  /// Viewport height in logical pixels.
  double get viewportHeight => MediaQuery.sizeOf(this).height;

  /// Active breakpoint name: one of `kBpPhone`, `kBpTablet`, `kBpDesktop`,
  /// `kBpWide`.
  String get bpName {
    final data = _breakpointsData;
    // `screenWidth` is 0 until the first post-frame callback resolves it.
    if (data != null && data.screenWidth > 0) {
      final name = data.breakpoint.name;
      if (name != null) return name;
    }
    return nameForWidth(viewportWidth);
  }

  /// Phones: narrower than [kPhoneMaxWidth].
  bool get isPhone => bpName == kBpPhone;

  /// Tablets: [kPhoneMaxWidth] up to [kDesktopMinWidth] - 1.
  bool get isTablet => bpName == kBpTablet;

  /// Desktops and wider — the layout the portal shipped with.
  bool get isDesktop => !isPhone && !isTablet;

  /// Very wide desktops and 4K.
  bool get isWide => bpName == kBpWide;

  /// Phone or tablet.
  bool get isCompact => !isDesktop;

  /// Page gutter. Matches the `EdgeInsets.all(24)` desktop pages use today.
  EdgeInsets get pagePadding => EdgeInsets.all(switch (bpName) {
        kBpPhone => 12,
        kBpTablet => 16,
        _ => 24,
      });

  /// Resolves the breakpoint name for an arbitrary width. Exposed so widgets
  /// can classify a child constraint instead of the viewport.
  static String nameForWidth(double width) {
    if (width < kPhoneMaxWidth) return kBpPhone;
    if (width < kDesktopMinWidth) return kBpTablet;
    if (width < kWideMinWidth) return kBpDesktop;
    return kBpWide;
  }
}
