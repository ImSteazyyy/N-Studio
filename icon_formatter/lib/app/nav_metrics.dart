import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'design_tokens.dart';

/// Size of the bottom bars, chosen in Settings > Appearance ("Navigation bar size").
const double kNavScaleMin = 0.8;
const double kNavScaleMax = 1.25;
const double kNavScaleDefault = 1.0;

/// The 1.0 sizes of the bottom bars (Nothing gallery style): the nav pill is
/// [kNavPillH] tall (a slim frosted pill) and sits [kBarGap] above the system
/// inset. Every size on screen is one of these times the chosen scale, see [NavMetrics].
const double kNavPillH = 56;
const double kBarGap = 12;

/// Width of one tab of the pill (its tap area is this wide and as high as the pill).
const double kNavTab = 52;

/// Diameter of the scroll jump buttons.
const double kNavTopSize = 40;

/// Clamps a saved scale to [kNavScaleMin]..[kNavScaleMax]. A value that is not a
/// finite number (or missing) gives the default.
double clampNavScale(Object? v) {
  if (v is! num || !v.isFinite) return kNavScaleDefault;
  return math.min(kNavScaleMax, math.max(kNavScaleMin, v.toDouble()));
}

/// Every size of the bottom bars at one scale. The pill, its tabs, the disc, the
/// icons, the gap above the system inset and the jump buttons all follow [scale].
class NavMetrics {
  const NavMetrics(this.scale);

  final double scale;

  /// The scale the user chose. Appearance.navScale writes it, so the shell and
  /// every bar listening here redraw at once.
  static final ValueNotifier<double> chosen = ValueNotifier<double>(
    kNavScaleDefault,
  );

  /// The metrics at the chosen scale.
  static NavMetrics get current => NavMetrics(chosen.value);

  /// Height of the pill (and the radius is half of it).
  double get pillH => kNavPillH * scale;

  /// Gap between the pill and the system inset (or the bar above it).
  double get barGap => kBarGap * scale;

  /// Pill height plus its gap: what a scrolling page must clear.
  double get stackH => pillH + barGap;

  /// Width of one tab at full size.
  double get tab => kNavTab * scale;

  /// Inner margin of the pill on the left and on the right.
  double get pad => 4 * scale;

  /// The lit disc behind the active icon.
  double get disc => 44 * scale;

  /// Icon size of the tabs.
  double get icon => 22 * scale;

  /// Diameter of the scroll jump buttons.
  double get jumpSize => kNavTopSize * scale;

  /// Gap between the jump buttons (visible discs).
  double get jumpGap => 8 * scale;

  /// Touch area of a jump button: at least 48 dp, the disc stays [jumpSize] and is
  /// centred in it. Tapping just outside the disc still counts.
  double get jumpHit => math.max(48, jumpSize);

  /// Layout gap between the two touch areas, so the visible discs keep [jumpGap].
  double get jumpCellGap => math.max(0, jumpGap - (jumpHit - jumpSize));

  /// Height of the whole jump column (up over down, with its gap and margin).
  double get jumpColumn => 2 * jumpHit + jumpGap + AppSpace.sm;

  /// Width of one tab of a [count]-tab pill on a screen [screenWidth] wide: the
  /// full [tab], clamped so the pill keeps 16 dp (AppSpace.lg) to each edge.
  double tabWidthFor(int count, double screenWidth) {
    final room = screenWidth - 2 * AppSpace.lg - 2 * pad;
    return math.min(tab, room / count);
  }

  /// Width of a pill of [count] tabs on a screen [screenWidth] wide.
  double pillWidthFor(int count, double screenWidth) =>
      tabWidthFor(count, screenWidth) * count + 2 * pad;

  @override
  bool operator ==(Object other) => other is NavMetrics && other.scale == scale;

  @override
  int get hashCode => scale.hashCode;
}
