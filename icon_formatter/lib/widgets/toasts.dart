import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/state.dart';
import '../app/theme.dart';
import '../l10n/strings.dart';
import 'common.dart' show AppDialog;
import 'liquid_glass.dart'
    show NavMetrics, kActionBarH, navSwapped, showAppDialog;

/// How a notice reads: a neutral line, a confirmation, a warning or an error.
/// Neutral has no glyph; success is a check; warning and error an exclamation.
/// Pill radius: the notice is a capsule (half its 44 dp minimum height).
const double _kToastRadius = 22;

enum ToastKind { neutral, success, warning, error }

/// One notice: a short line, at most one action, and optionally a longer
/// detail (errors only, behind a "Details" action).
class Toast {
  Toast(
    this.message, {
    this.kind = ToastKind.success,
    this.actionLabel,
    this.onAction,
    this.detail,
  });

  static int _next = 0;
  final int id = _next++;
  final String message;
  final ToastKind kind;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// Longer explanation of an error; shown in a small dialog, never inline.
  final String? detail;

  /// 2.2 s for a plain notice, 4 s with a button, 5 s for an error.
  Duration get lifetime => kind == ToastKind.error
      ? const Duration(seconds: 5)
      : actionLabel != null
      ? const Duration(seconds: 4)
      : const Duration(milliseconds: 2200);
}

/// The notices of the app: ONE slot, floating just above the bottom bars. A
/// new notice replaces the one on screen; the same notice again only restarts
/// its timer. Nothing here changes the work that produced a notice.
class Toasts {
  Toasts._();

  /// Lets the notice open its "Details" dialog (the host sits above the
  /// Navigator, so it has no Navigator of its own).
  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  /// The notice on screen, or null.
  static final ValueNotifier<Toast?> current = ValueNotifier(null);

  /// Height of the nav pill and its gap from the bottom (set by the shell):
  /// the notice floats above it.
  static final ValueNotifier<double> bottomInset = ValueNotifier(0);

  /// Continuous presence (0.0..1.0) of the Icons secondary 3-pill dock, driven
  /// at 120 Hz by the Shell PageController so toasts glide smoothly into the
  /// secondary bar's exact slot as the user changes tabs.
  static final ValueNotifier<double> secondaryDockPresence = ValueNotifier(1.0);

  /// Floating bars that sit above the nav pill (the action bar). While one is
  /// mounted the notice floats above it as well.
  static final ValueNotifier<int> lifted = ValueNotifier(0);

  static Timer? _timer;

  static void show(
    String message, {
    ToastKind kind = ToastKind.success,
    String? actionLabel,
    VoidCallback? onAction,
    String? detail,
  }) {
    final now = current.value;
    if (now != null &&
        now.message == message &&
        now.kind == kind &&
        now.actionLabel == actionLabel &&
        now.detail == detail) {
      _arm(now);
      return;
    }
    final t = Toast(
      message,
      kind: kind,
      actionLabel: actionLabel,
      onAction: onAction,
      detail: detail,
    );
    current.value = t;
    _arm(t);
  }

  static void _arm(Toast t) {
    _timer?.cancel();
    _timer = Timer(t.lifetime, dismiss);
  }

  /// Removes the notice: after its time, on a section change, or when a sheet,
  /// dialog or page opens.
  static void dismiss() {
    _timer?.cancel();
    _timer = null;
    if (current.value != null) current.value = null;
  }
}

/// Clears the notice and closes the keyboard whenever a sheet, dialog, menu
/// or page opens over the current screen (a search field must not keep the
/// keyboard open under it).
class NoticeRouteObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) return; // the first route: nothing to clear
    Toasts.dismiss();
    FocusManager.instance.primaryFocus?.unfocus();
  }
}

/// Marks a floating bar that sits above the nav pill: the notices float above
/// it while it is on screen. Counted, so two bars at once stay correct.
class NoticeLift extends StatefulWidget {
  const NoticeLift({super.key, required this.child});
  final Widget child;

  @override
  State<NoticeLift> createState() => _NoticeLiftState();
}

class _NoticeLiftState extends State<NoticeLift> {
  @override
  void initState() {
    super.initState();
    _count(1);
  }

  @override
  void dispose() {
    _count(-1);
    super.dispose();
  }

  // after the frame: the host must not be marked dirty while a tree builds
  void _count(int d) => WidgetsBinding.instance.addPostFrameCallback(
    (_) => Toasts.lifted.value += d,
  );

  @override
  Widget build(BuildContext context) => widget.child;
}

/// Puts the notice above the app's pages, dialogs included: a compact pill,
/// centred, 12 dp above the bottom bars (and above the keyboard when it is
/// open).
class ToastHost extends StatelessWidget {
  const ToastHost({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final width = MediaQuery.sizeOf(context).width;
    final motion = AppState.I.appearance.animations
        ? AppMotion.fast
        : Duration.zero;
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          child,
          // transparent where there is no notice: taps reach the page under it
          Positioned.fill(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: ListenableBuilder(
                listenable: Listenable.merge([
                  Toasts.bottomInset,
                  Toasts.lifted,
                  Toasts.secondaryDockPresence,
                  navSwapped,
                  NavMetrics.chosen,
                ]),
                builder: (context, _) {
                  final gap = NavMetrics.current.barGap;
                  final secLift = navSwapped.value
                      ? 0.0
                      : Toasts.secondaryDockPresence.value.clamp(0.0, 1.0) *
                            (gap + 48.0);
                  final actionLift =
                      Toasts.lifted.value > 0 && !navSwapped.value
                      ? gap + kActionBarH
                      : 0.0;
                  final bars =
                      Toasts.bottomInset.value +
                      (secLift > actionLift ? secLift : actionLift);
                  return Padding(
                    padding: EdgeInsets.only(
                      bottom: math.max(bars, keyboard) + gap,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: width * 0.85),
                      child: ValueListenableBuilder<Toast?>(
                        valueListenable: Toasts.current,
                        builder: (context, t, _) => AnimatedSwitcher(
                          duration: motion,
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: AnimatedBuilder(
                              animation: anim,
                              builder: (context, child) => Transform.translate(
                                offset: Offset(0, (1 - anim.value) * 8),
                                child: child,
                              ),
                              child: child,
                            ),
                          ),
                          child: t == null
                              ? const SizedBox.shrink(key: ValueKey('no-toast'))
                              : _ToastView(key: ValueKey(t.id), toast: t),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ToastView extends StatefulWidget {
  const _ToastView({super.key, required this.toast});
  final Toast toast;

  @override
  State<_ToastView> createState() => _ToastViewState();
}

class _ToastViewState extends State<_ToastView> {
  // how far the notice has been dragged sideways
  double _dx = 0;

  void _leave() => Toasts.dismiss();

  void _details(String detail) {
    _leave();
    final ctx = Toasts.navigatorKey.currentContext;
    if (ctx == null) return;
    showAppDialog<void>(
      context: ctx,
      builder: (dctx) => AppDialog(
        title: S.dettagli,
        content: Text(detail),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dctx),
            child: Text(S.chiudi),
          ),
        ],
      ),
    );
  }

  /// Up to two lines: shrinks to 85% at most when needed so text and Undo stay fully legible.
  Widget _line(BuildContext context, String text, TextStyle style) => Text(
    text,
    maxLines: 2,
    softWrap: true,
    overflow: TextOverflow.ellipsis,
    style: style,
  );

  @override
  Widget build(BuildContext context) {
    final t = widget.toast;
    // neutral has no glyph; success is a check in the accent; a warning or
    // an error is an exclamation (red for an error)
    final (IconData? icon, Color? color) = switch (t.kind) {
      ToastKind.neutral => (null, null),
      ToastKind.success => (Icons.check_rounded, Palette.selection),
      ToastKind.warning => (Icons.priority_high_rounded, Palette.warn),
      ToastKind.error => (Icons.priority_high_rounded, Palette.danger),
    };
    final style = UiText.toast(context).copyWith(fontSize: 14);
    final hasDetails =
        t.kind == ToastKind.error && t.actionLabel == null && t.detail != null;
    final card = ClipRRect(
      borderRadius: BorderRadius.circular(_kToastRadius),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          decoration: BoxDecoration(
            color: context.tokens.toast,
            borderRadius: BorderRadius.circular(_kToastRadius),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18, color: color),
                const SizedBox(width: AppSpace.sm),
              ],
              Flexible(child: _line(context, t.message, style)),
              if (t.actionLabel != null) ...[
                const SizedBox(width: AppSpace.sm),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.md,
                      vertical: AppSpace.xs,
                    ),
                  ),
                  onPressed: () {
                    _leave();
                    t.onAction?.call();
                  },
                  child: Text(
                    t.actionLabel!,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      color: Palette.text,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ] else if (hasDetails) ...[
                const SizedBox(width: AppSpace.sm),
                TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.md,
                      vertical: AppSpace.xs,
                    ),
                  ),
                  onPressed: () => _details(t.detail!),
                  child: Text(
                    S.dettagli,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      color: Palette.text,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return Semantics(
      liveRegion: true,
      label: t.message,
      hint: S.scorriPerChiudereAvviso,
      child: GestureDetector(
        // a sideways drag past the middle, or a quick flick, removes it; a quick
        // downward flick too
        onHorizontalDragUpdate: (d) => setState(() => _dx += d.delta.dx),
        onHorizontalDragEnd: (d) {
          if (_dx.abs() > 80 || (d.primaryVelocity ?? 0).abs() > 600) {
            _leave();
          } else {
            setState(() => _dx = 0);
          }
        },
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 200) _leave();
        },
        child: Transform.translate(offset: Offset(_dx, 0), child: card),
      ),
    );
  }
}
