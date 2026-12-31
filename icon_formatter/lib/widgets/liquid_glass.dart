import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/nav_metrics.dart';
import '../app/state.dart';
import 'toasts.dart' show NoticeLift;

export '../app/nav_metrics.dart'
    show kBarGap, kNavPillH, kNavTab, kNavTopSize, NavMetrics;

/// The app has one look: the "Nothing style" (solid black and grey surfaces,
/// frosted floating bars). Kept as a constant so the call sites that read it
/// keep their Nothing branch.
const bool nothingStyle = true;

/// Nothing style surfaces (from the darkest to the lightest). Thin accessors
/// of [AppTokens] for code without a BuildContext; widgets use `context.tokens`.
class NothingColors {
  static AppTokens get _t =>
      AppState.I.appearance.light ? AppTokens.light : AppTokens.dark;
  static Color get bg => _t.page;
  static Color get card => _t.card;
  static Color get raised => _t.raised;
  static Color get control => _t.control;
  static Color get tertiary => _t.tertiary;

  /// The "on" pill (active filter, done step, switch track): white on
  /// black, near black on light.
  static Color get on => _t.on;

  /// Text and icons on [on].
  static Color get onOn => _t.onOn;

  /// Blurred pill of the bottom bar and of the notices.
  static Color get navPill => _t.navPill;
}

/// Space at the bottom covered by floating bars (Android phone layout).
/// Scrollable pages add it as bottom padding so content scrolls under the
/// bars instead of being cut off.
class GlassInsets extends InheritedWidget {
  const GlassInsets({super.key, required this.bottom, required super.child});

  final double bottom;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassInsets>()?.bottom ?? 0;

  @override
  bool updateShouldNotify(GlassInsets old) => old.bottom != bottom;
}

/// A selection bar never stacks above the pill: it takes the pill's slot
/// (see [navSwapped]) and is [kActionBarH] tall, the same slim height.
/// The pill and gap sizes (kNavPillH, kBarGap) and [NavMetrics] live in nav_metrics.dart.
const double kActionBarH = 56;

/// True while a selection bar takes the nav pill's slot: the pill fades out
/// and [FloatingBarSlot] drops to the pill's place.
final ValueNotifier<bool> navSwapped = ValueNotifier<bool>(false);

/// Where a floating action bar sits: centred, in the nav pill's slot (or
/// [kBarGap] above the pill when the pill is shown), hugging its content and
/// never wider than the screen minus [side] per edge.
class FloatingBarSlot extends StatelessWidget {
  const FloatingBarSlot({super.key, required this.child, this.side = 16});

  final Widget child;

  /// Gap to the screen edges.
  final double side;

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewPaddingOf(context).bottom;
    return ValueListenableBuilder<bool>(
      valueListenable: navSwapped,
      builder: (context, swapped, _) {
        final under = swapped ? 0.0 : GlassInsets.of(context);
        return Positioned(
          left: side,
          right: side,
          bottom: under + (swapped ? inset : 0) + NavMetrics.current.barGap,
          child: Center(child: NoticeLift(child: child)),
        );
      },
    );
  }
}

/// A solid card, or a frosted pill when [live] (floating chrome such as the
/// action bar and the menus: the content moving behind it shows through blurred).
class LiquidGlass extends StatelessWidget {
  const LiquidGlass({
    super.key,
    required this.child,
    this.radius = AppRadius.card,
    this.padding = EdgeInsets.zero,
    this.dark = false,
    this.live = false,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  /// Darker "control" surface instead of the card colour.
  final bool dark;

  /// Floating over content that moves: blurs what is behind it.
  final bool live;

  @override
  Widget build(BuildContext context) {
    // context.tokens: this widget is often const, so it must depend on the theme itself
    final t = context.tokens;
    if (live) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 32, sigmaY: 32),
          child: Container(padding: padding, color: t.navPill, child: child),
        ),
      );
    }
    return Container(
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: dark ? t.control : t.card,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// Status bar height for sheets that start at the top edge; the system can report 0 there, so a 28 dp floor applies.
double _statusBarInset(BuildContext context) {
  final top = MediaQuery.viewPaddingOf(context).top;
  return top > 28 ? top : 28;
}

/// Bottom sheet that floats like the bars: away from the screen edges,
/// every corner rounded, a solid body and its own grab handle.
Future<T?> showAppSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
  bool showDragHandle = true,

  /// Kept for callers; every sheet now starts below the status bar.
  bool belowStatusBar = false,
  /// Caps the sheet at this share of the screen height (a tall sheet scrolls).
  double maxFraction = 1,
}) {
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: isScrollControlled,
    backgroundColor: Colors.transparent,
    elevation: 0,
    showDragHandle: false,
    builder: (ctx) {
      final theme = Theme.of(ctx).bottomSheetTheme;
      final r = AppRadius.lg;
      final bottom = MediaQuery.of(ctx).viewPadding.bottom;
      // every sheet keeps its top edge under the status bar (the top gap is
      // transparent, so a short sheet is unchanged); a tall one is capped to
      // the room left below it, so its grabber and title never reach the clock
      final top = _statusBarInset(context);
      final screenH = MediaQuery.sizeOf(ctx).height;
      final isDark = Theme.of(ctx).brightness == Brightness.dark;
      final sheetBg = isDark ? ctx.tokens.card : theme.backgroundColor;
      // Cap every bottom sheet at 78% of screen height (75–80% sweet spot)
      // regardless of what individual callers pass.
      final cappedFraction = maxFraction.clamp(0.0, 0.78);
      final maxH = [
        screenH - top,
        screenH * cappedFraction,
      ].reduce((a, b) => a < b ? a : b);
      // Bottom-connected sheet: rises flush from the bottom edge (zero floating gap),
      // rounded 30 dp top corners only, flat bottom anchored to the screen edge.
      return Padding(
        padding: EdgeInsets.only(top: top),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH),
          child: Material(
            color: sheetBg,
            shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(AppRadius.xl),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: EdgeInsets.only(bottom: bottom),
              child: MediaQuery.removePadding(
                context: ctx,
                removeBottom: true,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showDragHandle)
                      Center(
                        child: Container(
                          margin: const EdgeInsets.symmetric(
                            vertical: AppSpace.md,
                          ),
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: ctx.tokens.handle,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    Flexible(child: builder(ctx)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

/// Dialogs and sheets: the screen behind is dimmed and blurred.
Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: context.tokens.scrimDialog,
    builder: (ctx) => BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
      child: builder(ctx),
    ),
  );
}
