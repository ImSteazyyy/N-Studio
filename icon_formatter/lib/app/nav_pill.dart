import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'design_tokens.dart';
import 'nav_metrics.dart';

export 'nav_metrics.dart' show kNavTab;

/// Scale of the compact pill: about 56 -> 52 high, 52 -> 48 wide, 22 -> 20 icons.
/// Used once the list is scrolled down; the layout keeps the full size.
const double kNavCompactScale = 0.92;

/// Bottom navigation of the phone, in the Nothing gallery style: a slim frosted
/// pill with icons only, no outline. The active tab sits on a translucent disc
/// that slides to the next tab. Every tab keeps its label for screen readers and
/// as a tooltip. Its size follows the scale chosen in Settings > Appearance.
class NavPill extends StatelessWidget {
  const NavPill({
    super.key,
    required this.index,
    required this.icons,
    required this.labels,
    required this.onTap,
    this.animate = true,
    this.selectedIcons,
    this.compact = false,
    this.metrics,
    this.maxWidth,
  });

  final int index;

  /// Outline icons, shown while a tab is idle.
  final List<IconData> icons;
  final List<String> labels;
  final ValueChanged<int> onTap;

  /// Filled icons of the tabs, shown on the selected one (default: [icons]).
  final List<IconData>? selectedIcons;

  /// False when the user turned animations off: the disc and the scale jump.
  final bool animate;

  /// True once the list is scrolled down: the pill shrinks to [kNavCompactScale]
  /// around its bottom centre. The box it takes in the layout does not change.
  final bool compact;

  /// Size of the pill; null = the scale chosen in Settings.
  final NavMetrics? metrics;

  /// Width the pill is fitted to (its tabs shrink, keeping 16 dp per side);
  /// null = the screen width. A preview card passes its own width.
  final double? maxWidth;

  /// Width of the pill for [count] tabs. Without [screenWidth] the tabs are not clamped.
  static double widthFor(
    int count, {
    NavMetrics? metrics,
    double? screenWidth,
  }) {
    final m = metrics ?? NavMetrics.current;
    if (screenWidth == null) return m.tab * count + 2 * m.pad;
    return m.pillWidthFor(count, screenWidth);
  }

  @override
  Widget build(BuildContext context) {
    final target = (metrics ?? NavMetrics.current).scale;
    final screenW = maxWidth ?? MediaQuery.sizeOf(context).width;
    // a change of size (Settings slider) glides over AppMotion.fast, or jumps
    // with animations off; the pill is redrawn at each step of the tween
    final pill = TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: target, end: target),
      duration: animate ? AppMotion.fast : Duration.zero,
      builder: (context, s, _) => _pill(context, NavMetrics(s), screenW),
    );
    return AnimatedScale(
      key: const ValueKey('nav-scale'),
      scale: compact ? kNavCompactScale : 1,
      alignment: Alignment.bottomCenter,
      duration: animate ? AppMotion.fast : Duration.zero,
      curve: Curves.easeOutCubic,
      child: pill,
    );
  }

  Widget _pill(BuildContext context, NavMetrics m, double screenW) {
    final t = context.tokens;
    final n = icons.length;
    final tab = m.tabWidthFor(n, screenW);
    final radius = BorderRadius.circular(m.pillH / 2);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Nothing Gallery frosted glass pill (matched to Andrea's reference screenshot):
    // stronger milky frosted blur, strictly borderless, and a dark translucent
    // disc behind the active icon.
    final glass = isDark
        ? t.card.withValues(alpha: 0.44)
        : t.navPill.withValues(alpha: 0.56);
    final activeDiscColor = isDark
        ? t.page.withValues(alpha: 0.62)
        : t.shadow.withValues(alpha: 0.14);
    final activeIconColor = isDark ? t.text : t.fg;
    final idleIconColor = isDark ? t.text.withValues(alpha: 0.72) : t.text2;
    return Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: t.shadow.withValues(alpha: isDark ? 0.24 : 0.12),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: SizedBox(
        width: tab * n + 2 * m.pad,
        height: m.pillH,
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: 34, sigmaY: 34),
            child: DecoratedBox(
              // Borderless frosted fill matching Nothing Gallery.
              decoration: BoxDecoration(color: glass, borderRadius: radius),
              child: Stack(
                children: [
                  AnimatedPositioned(
                    key: const ValueKey('nav-highlight'),
                    duration: animate ? AppMotion.medium : Duration.zero,
                    curve: Curves.easeOutBack,
                    left: m.pad + index * tab + (tab - m.disc) / 2,
                    top: (m.pillH - m.disc) / 2,
                    width: m.disc,
                    height: m.disc,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: activeDiscColor,
                        borderRadius: BorderRadius.circular(m.disc / 2),
                      ),
                    ),
                  ),
                  Positioned(
                    left: m.pad,
                    top: 0,
                    bottom: 0,
                    child: Row(
                      children: [
                        for (var i = 0; i < n; i++)
                          Tooltip(
                            message: labels[i],
                            child: Semantics(
                              button: true,
                              selected: i == index,
                              label: labels[i],
                              child: InkResponse(
                                onTap: () => onTap(i),
                                radius: 28 * m.scale,
                                child: SizedBox(
                                  width: tab,
                                  height: m.pillH,
                                  child: Icon(
                                    i == index
                                        ? (selectedIcons?[i] ?? icons[i])
                                        : icons[i],
                                    size: m.icon,
                                    color: i == index
                                        ? activeIconColor
                                        : idleIconColor,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
