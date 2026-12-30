import 'package:flutter/widgets.dart';

import '../responsive/responsive.dart';

/// Quick viewport breakpoint checks for responsive layouts.
///
/// Thin static facade over `ResponsiveContext`; kept because the remote
/// desktop feature already calls these from a dozen widgets.
class ResponsiveUtils {
  ResponsiveUtils._();

  /// Phone: viewport width < 600px
  static bool isMobile(BuildContext context) => context.isPhone;

  /// Tablet: 600px <= viewport width < 900px
  static bool isTablet(BuildContext context) => context.isTablet;

  /// Phone or Tablet: viewport width < 900px
  static bool isCompact(BuildContext context) => context.isCompact;

  /// Desktop and wider: viewport width >= 900px
  static bool isDesktop(BuildContext context) => context.isDesktop;

  /// Very wide desktop: viewport width >= 1440px
  static bool isWide(BuildContext context) => context.isWide;

  /// Active breakpoint name — `kBpPhone`, `kBpTablet`, `kBpDesktop` or `kBpWide`.
  static String breakpointName(BuildContext context) => context.bpName;
}
