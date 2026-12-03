import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import 'design_tokens.dart';
import 'nav_metrics.dart';

export 'nav_metrics.dart' show kNavTopSize;

/// Gap between the two jump buttons' visible discs at full size (up above down).
/// The touch areas are 48 dp, so the layout gap is [NavMetrics.jumpCellGap].
const double kNavJumpGap = 8;

/// Which jump buttons a list at [m] shows: up once it is past 120 px; down while
/// more than 120 px remain and the list is longer than two screens.
({bool up, bool down}) jumpButtonsFor(ScrollMetrics m) => (
  up: m.pixels > 120,
  down:
      m.maxScrollExtent - m.pixels > 120 &&
      m.maxScrollExtent > 2 * m.viewportDimension,
);

/// True when the scrollable that reported [ctx] is on screen. The pager keeps the
/// other sections alive off to the side, and their lists report too: their
/// metrics must not drive the buttons, or a tap scrolls a list nobody sees.
bool jumpOnScreen(BuildContext ctx) {
  final box = ctx.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return true;
  final rect = box.localToGlobal(Offset.zero) & box.size;
  return rect.overlaps(Offset.zero & MediaQuery.sizeOf(ctx));
}

/// The position the jump buttons drive: the scrollable that owns [ctx].
ScrollPosition? jumpPositionOf(BuildContext? ctx) {
  if (ctx == null || !ctx.mounted) return null;
  return ctx.findAncestorStateOfType<ScrollableState>()?.position;
}

/// Tint of the resting button: the pill's glass, fairly opaque (the blur must
/// read through it, not the grid text).
const double kNavJumpRestTint = 0.92;

/// How long the jump buttons stay after the last scroll before they fade out.
const Duration kNavJumpIdle = Duration(seconds: 2);

/// Round frosted button beside the nav pill, the same glass recipe as the pill:
/// a backdrop blur (sigma 32), a tinted navPill fill, a soft shadow and no border.
/// It fades in or out by animating the blur strength, the tint and the icon alpha
/// (never an Opacity widget, which would flatten the blur). Hidden means [visible]
/// false or [idle] true: then it takes no taps. The touch area is 48 dp.
class NavScrollTop extends StatefulWidget {
  const NavScrollTop({
    super.key,
    required this.visible,
    required this.onTap,
    this.animate = true,
    this.idle = false,
    this.icon = Icons.arrow_upward_rounded,
    this.tooltip,
    this.buttonKey,
  });

  final bool visible;
  final VoidCallback onTap;

  /// False when animations are off: the button appears at once.
  final bool animate;

  /// True after a idle spell: the button fades out until the next scroll.
  final bool idle;

  /// Up by default; the bottom button passes arrow_downward.
  final IconData icon;

  /// Defaults to "scroll to the top".
  final String? tooltip;
  final Key? buttonKey;

  @override
  State<NavScrollTop> createState() => _NavScrollTopState();
}

class _NavScrollTopState extends State<NavScrollTop> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final m = NavMetrics.current;
    final shown = widget.visible && !widget.idle;
    final circle = BoxShape.circle;
    final glass = t.navPill;
    return IgnorePointer(
      ignoring: !shown,
      child: SizedBox(
        width: m.jumpHit,
        height: m.jumpHit,
        // the touch area (48 dp) is the InkWell; the disc is drawn centred in it
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: widget.buttonKey ?? const ValueKey('nav-scroll-top'),
            customBorder: const CircleBorder(),
            onHighlightChanged: (v) => setState(() => _pressed = v),
            onTap: widget.onTap,
            child: Center(
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: shown ? 1 : 0),
                duration: widget.animate ? AppMotion.fast : Duration.zero,
                builder: (context, fade, _) => DecoratedBox(
                  decoration: BoxDecoration(
                    shape: circle,
                    boxShadow: [
                      BoxShadow(
                        color: t.shadow.withValues(alpha: 0.08 * fade),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: SizedBox(
                    width: m.jumpSize,
                    height: m.jumpSize,
                    child: ClipOval(
                      child: BackdropFilter(
                        // the blur fades with the button: at 0 it is no blur at all
                        filter: ui.ImageFilter.blur(
                          sigmaX: 32 * fade,
                          sigmaY: 32 * fade,
                        ),
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: circle,
                            color: glass.withValues(
                              alpha:
                                  glass.a *
                                  (_pressed ? 1.0 : kNavJumpRestTint) *
                                  fade,
                            ),
                          ),
                          child: Center(
                            child: Tooltip(
                              message: widget.tooltip ?? S.vaiInCima,
                              child: Icon(
                                widget.icon,
                                size: 22 * m.scale,
                                color: t.fg.withValues(alpha: t.fg.a * fade),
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
          ),
        ),
      ),
    );
  }
}
