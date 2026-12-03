import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../app/design_tokens.dart';
import '../app/theme.dart';
import '../l10n/strings.dart';
import 'common.dart' show ProgressStrip;

/// Height of the slim progress card: one row (line, a 4 dp bar, icon-only cancel).
const double kSlimProgressHeight = 56;

/// In-flow progress card shared by Studio and the pack Icons tab: it sits in the
/// column above the cards (never over them), one line that never cuts, a thin
/// bar and an icon-only Cancel while the work runs.
///
/// When [done] it shows the final line with a full bar and leaves after three
/// seconds (unless [autoLeave] is false, e.g. when there are errors to read).
/// [action] (a text button such as "Details") replaces Cancel once done.
class SlimProgressCard extends StatefulWidget {
  const SlimProgressCard({
    super.key,
    required this.line,
    this.value,
    this.done = false,
    this.autoLeave = true,
    this.onCancel,
    this.onDismiss,
    this.action,
  });

  /// The one line, e.g. "Processing 242 / 521".
  final String line;

  /// Progress from 0 to 1; null is indeterminate (no count known).
  final double? value;
  final bool done;

  /// When done: leave by itself after three seconds.
  final bool autoLeave;

  /// Running: shows the icon-only Cancel when set.
  final VoidCallback? onCancel;

  /// Called when the done card leaves (timer).
  final VoidCallback? onDismiss;

  /// Done only: a text action (e.g. "Details") in place of Cancel.
  final Widget? action;

  @override
  State<SlimProgressCard> createState() => _SlimProgressCardState();
}

class _SlimProgressCardState extends State<SlimProgressCard> {
  Timer? _leave;
  Timer? _fadeOut;
  bool _fading = false;

  @override
  void initState() {
    super.initState();
    // counted like the strip: the coach hint waits while progress shows
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => ProgressStrip.live.value += 1,
    );
    _arm();
  }

  @override
  void didUpdateWidget(covariant SlimProgressCard old) {
    super.didUpdateWidget(old);
    if (old.done != widget.done || old.autoLeave != widget.autoLeave) _arm();
  }

  @override
  void dispose() {
    _leave?.cancel();
    _fadeOut?.cancel();
    SchedulerBinding.instance.addPostFrameCallback(
      (_) => ProgressStrip.live.value -= 1,
    );
    super.dispose();
  }

  void _arm() {
    _leave?.cancel();
    _fadeOut?.cancel();
    _leave = null;
    _fadeOut = null;
    if (_fading && mounted) setState(() => _fading = false);
    final w = widget;
    if (w.done && w.autoLeave && w.onDismiss != null) {
      // Scompare automaticamente dopo 1.5s totali (1250ms attesa + 250ms dissolvenza fluida)
      _fadeOut = Timer(const Duration(milliseconds: 1250), () {
        if (mounted) setState(() => _fading = true);
      });
      _leave = Timer(const Duration(milliseconds: 1500), () {
        if (mounted) w.onDismiss!();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final value = w.done ? 1.0 : w.value;
    final Widget? end = w.done
        ? w.action
        : (w.onCancel == null
              ? null
              : IconButton(
                  key: const ValueKey('slim-progress-cancel'),
                  tooltip: S.annulla,
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
                  ),
                  padding: EdgeInsets.zero,
                  icon: const Icon(Icons.stop_rounded, size: 22),
                  onPressed: w.onCancel,
                ));
    // one row: the line (it shrinks rather than cut), a thin bar that takes the
    // room, and the end control; the card is kSlimProgressHeight tall
    return AnimatedOpacity(
      opacity: _fading ? 0.0 : 1.0,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
      child: Container(
        height: kSlimProgressHeight,
      padding: const EdgeInsets.fromLTRB(
        AppSpace.lg,
        AppSpace.xs,
        AppSpace.sm,
        AppSpace.xs,
      ),
      decoration: BoxDecoration(
        color: Palette.card,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Palette.fg.withValues(alpha: 0.10)),
      ),
      child: Row(
        children: [
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                w.line,
                key: const ValueKey('slim-progress-line'),
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: AppType.body,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: Palette.text,
                ),
              ),
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: value,
                minHeight: 4,
                color: Palette.text,
                backgroundColor: Palette.fg.withValues(alpha: 0.10),
              ),
            ),
          ),
          if (end != null) ...[const SizedBox(width: AppSpace.xs), end],
        ],
      ),
    ),
    );
  }
}
