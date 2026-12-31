import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/nav_metrics.dart';
import 'liquid_glass.dart' show GlassInsets, showAppSheet;

/// Global slot rendered by `shell.dart` right *behind* the primary bottom dock.
/// Keeps the secondary dock physically anchored to the primary dock instead of
/// sliding sideways with the `PageView` page.
class SecondaryDockSlot {
  static bool hosted = false;
  static final ValueNotifier<Widget?> content = ValueNotifier<Widget?>(null);
}

/// Marks a subtree rendered inside a bottom-connected sheet (`showAppSheet`),
/// so [secondaryDockBottom] aligns to the sheet's bottom edge instead of adding
/// the primary floating dock height.
class SecondaryDockScope extends InheritedWidget {
  const SecondaryDockScope({
    super.key,
    required this.inSheet,
    required super.child,
  });

  final bool inSheet;

  static bool isInSheet(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SecondaryDockScope>()?.inSheet ??
      false;

  @override
  bool updateShouldNotify(SecondaryDockScope oldWidget) =>
      oldWidget.inSheet != inSheet;
}

/// Opens a Create tool page inside the bottom-connected `More 2` sheet style
/// (capped at 78% of screen height) with [SecondaryDockScope] enabled so its
/// action dock aligns cleanly to the sheet bottom instead of the primary dock.
Future<T?> showCreateToolSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showAppSheet<T>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    maxFraction: 0.78,
    builder: (ctx) => SecondaryDockScope(
      inSheet: true,
      child: GlassInsets(
        bottom: 0,
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.74,
          child: MediaQuery.removePadding(
            context: ctx,
            removeTop: true,
            child: builder(ctx),
          ),
        ),
      ),
    ),
  );
}

/// Bottom offset so a [SecondaryDock] sits cleanly above the floating primary dock
/// (or at the bottom edge when hosted inside a modal sheet).
double secondaryDockBottom(BuildContext context) {
  final kb = MediaQuery.viewInsetsOf(context).bottom;
  if (kb > 0) return kb + AppSpace.sm;
  if (SecondaryDockScope.isInSheet(context)) {
    return MediaQuery.paddingOf(context).bottom + AppSpace.sm;
  }
  return MediaQuery.paddingOf(context).bottom +
      NavMetrics.current.stackH +
      AppSpace.sm;
}

/// Extra scroll padding needed at the bottom of a list when a [SecondaryDock]
/// is overlaid above the primary dock.
double secondaryDockScrollBottom(BuildContext context) {
  return secondaryDockBottom(context) + SecondaryDock.height + AppSpace.lg;
}

/// Shared 3-pill secondary dock (`A+C · Simmetrica 3 Pillole`) used across
/// Icons and Create tool pages so every screen shares the exact same bottom
/// action chrome without losing page-specific functionality.
class SecondaryDock extends StatelessWidget {
  const SecondaryDock({
    super.key,
    required this.centerLabel,
    this.centerIcon,
    this.centerKey,
    this.onCenterTap,
    this.centerActive = false,
    this.centerBusy = false,
    this.leadingIcon,
    this.leadingTooltip,
    this.leadingKey,
    this.onLeadingTap,
    this.moreKey,
    this.moreTooltip,
    this.onMoreTap,
    this.caption,
  });

  static const double height = 48.0;

  final String centerLabel;
  final IconData? centerIcon;
  final Key? centerKey;
  final VoidCallback? onCenterTap;
  final bool centerActive;
  final bool centerBusy;

  final IconData? leadingIcon;
  final String? leadingTooltip;
  final Key? leadingKey;
  final VoidCallback? onLeadingTap;

  final Key? moreKey;
  final String? moreTooltip;
  final VoidCallback? onMoreTap;

  /// Optional short status line displayed directly above the 3 pills.
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasLeading = leadingIcon != null;
    final hasMore = onMoreTap != null;
    final centerEnabled = onCenterTap != null && !centerBusy;
    final frostedBg = isDark
        ? const Color.fromRGBO(92, 92, 98, 0.38)
        : t.toast.withValues(alpha: 0.56);
    final centerBg = centerActive
        ? (centerEnabled
              ? t.accentRed.withValues(alpha: 0.88)
              : t.accentRed.withValues(alpha: 0.40))
        : frostedBg;
    final centerFg = centerActive
        ? t.onScrim
        : (centerEnabled
              ? t.text
              : t.text3);
    final circleFg = t.text;
    final circleDisabledFg = t.text3;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (caption != null && caption!.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.xs),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: frostedBg,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.md,
                      vertical: AppSpace.xs,
                    ),
                    child: Text(
                      caption!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: AppType.caption,
                        color: t.text.withValues(alpha: 0.78),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasLeading) ...[
              _CirclePill(
                pillKey: leadingKey,
                icon: leadingIcon!,
                iconSize: 20,
                tooltip: leadingTooltip,
                color: frostedBg,
                iconColor: onLeadingTap != null ? circleFg : circleDisabledFg,
                onTap: onLeadingTap,
              ),
              const SizedBox(width: 8),
            ],
            Flexible(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  boxShadow: [
                    BoxShadow(
                      color: t.shadow.withValues(alpha: isDark ? 0.22 : 0.10),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: BackdropFilter(
                    filter: ui.ImageFilter.blur(sigmaX: 34, sigmaY: 34),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: centerBg,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Material(
                        key: centerKey,
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: centerEnabled ? onCenterTap : null,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(
                              minHeight: height,
                              maxHeight: height,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (centerBusy) ...[
                                    SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: centerFg,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ] else if (centerIcon != null) ...[
                                    Icon(centerIcon, size: 18, color: centerFg),
                                    const SizedBox(width: 6),
                                  ],
                                  Flexible(
                                    child: Text(
                                      centerLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: AppType.body,
                                        fontWeight: FontWeight.w600,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                        color: centerFg,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (hasMore) ...[
              const SizedBox(width: 8),
              _CirclePill(
                pillKey: moreKey,
                icon: Icons.more_vert_rounded,
                iconSize: 22,
                tooltip: moreTooltip,
                color: frostedBg,
                iconColor: circleFg,
                onTap: onMoreTap,
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _CirclePill extends StatelessWidget {
  const _CirclePill({
    this.pillKey,
    required this.icon,
    required this.iconSize,
    this.tooltip,
    required this.color,
    required this.iconColor,
    this.onTap,
  });

  final Key? pillKey;
  final IconData icon;
  final double iconSize;
  final String? tooltip;
  final Color color;
  final Color iconColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final pill = DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: context.tokens.shadow.withValues(alpha: 0.22),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipOval(
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            child: Material(
              key: pillKey,
              color: Colors.transparent,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(
                  width: SecondaryDock.height,
                  height: SecondaryDock.height,
                  child: Icon(icon, size: iconSize, color: iconColor),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (tooltip == null || tooltip!.isEmpty) return pill;
    return Tooltip(message: tooltip!, child: pill);
  }
}

/// Centered uppercase section label matching the approved `More 2` and `Create 1–8` mockups.
class SheetSectionLabel extends StatelessWidget {
  const SheetSectionLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Text(
        text.toUpperCase(),
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: AppType.caption,
          fontWeight: FontWeight.w500,
          letterSpacing: 1.4,
          color: isDark
              ? context.tokens.text.withValues(alpha: 0.45)
              : context.tokens.text3,
        ),
      ),
    );
  }
}

/// Surface card (`#19191D` with `1 px white 6%` border) matching the approved mockups.
class SheetCard extends StatelessWidget {
  const SheetCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpace.md),
    this.radius = AppRadius.lg,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: isDark ? context.tokens.raised : context.tokens.card,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: context.tokens.text.withValues(alpha: 0.06),
        ),
      ),
      child: child,
    );
  }
}

/// Grouped list card (`#19191D`, `1 px white 6%` outer border and inner hairlines).
class SheetGroupedList extends StatelessWidget {
  const SheetGroupedList({
    super.key,
    required this.children,
    this.radius = AppRadius.lg,
  });

  final List<Widget> children;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hairline = context.tokens.text.withValues(alpha: 0.06);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: isDark ? context.tokens.raised : context.tokens.card,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: hairline),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: hairline),
            children[i],
          ],
        ],
      ),
    );
  }
}
