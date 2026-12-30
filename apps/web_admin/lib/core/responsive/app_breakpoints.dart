import 'package:responsive_framework/responsive_framework.dart';

/// Breakpoint names used across the admin portal.
const String kBpPhone = 'PHONE';
const String kBpTablet = 'TABLET';
const String kBpDesktop = 'DESKTOP';
const String kBpWide = 'WIDE';

/// Width boundaries, in logical pixels.
///
/// These mirror the thresholds the portal already used by hand so that
/// desktop rendering stays identical: `admin_scaffold`, `devices_page` and
/// `sessions_page` all switched layout at `>= 900`, and `ResponsiveUtils`
/// treated `< 600` as a phone.
const double kPhoneMaxWidth = 600;
const double kDesktopMinWidth = 900;
const double kWideMinWidth = 1440;

/// The single source of truth for portal breakpoints, consumed by
/// `ResponsiveBreakpoints.builder` in `main.dart`.
const List<Breakpoint> kAppBreakpoints = <Breakpoint>[
  Breakpoint(start: 0, end: kPhoneMaxWidth - 1, name: kBpPhone),
  Breakpoint(start: kPhoneMaxWidth, end: kDesktopMinWidth - 1, name: kBpTablet),
  Breakpoint(start: kDesktopMinWidth, end: kWideMinWidth - 1, name: kBpDesktop),
  Breakpoint(start: kWideMinWidth, end: double.infinity, name: kBpWide),
];
