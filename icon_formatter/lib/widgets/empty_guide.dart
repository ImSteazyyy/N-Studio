import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/state.dart';
import 'common.dart';
import 'liquid_glass.dart';
import 'n_components.dart';

/// Empty state of a list or a studio: a before-and-after strip, a short
/// three-step stepper, ONE large primary action and an optional text action.
/// Used by Studio and by the Icons tab, so both read the same way.
class EmptyGuide extends StatelessWidget {
  const EmptyGuide({
    super.key,
    required this.title,
    required this.body,
    required this.steps,
    required this.primaryLabel,
    required this.onPrimary,
    this.primaryIcon = Icons.add_rounded,
    this.primaryKey,
    this.secondaryLabel,
    this.onSecondary,
    this.secondaryKey,
    this.illustration,
  }) : assert(steps.length == 3, 'the stepper has three steps');

  final String title;
  final String body;

  /// Exactly three short step names, shown as a stepper.
  final List<String> steps;
  final String primaryLabel;
  final VoidCallback? onPrimary;
  final IconData primaryIcon;
  final Key? primaryKey;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final Key? secondaryKey;

  /// Replaces the before-and-after icon strip (it only makes sense for icons).
  final Widget? illustration;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final on = AppState.I.appearance.animations;
    final card = Glass(
      key: const ValueKey('empty-guide'),
      radius: AppRadius.md,
      padding: const EdgeInsets.all(AppSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: SizedBox(
              height: 56,
              width: double.infinity,
              child: illustration ?? const _BeforeAfterStrip(),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: UiText.largeTitle(
              nothing: nothingStyle,
              dotMatrix: false,
              color: t.text,
            ).copyWith(fontSize: AppType.title + 6),
          ),
          // the line under the title is optional: Studio leaves it out, the title says it
          if (body.isNotEmpty) ...[
            const SizedBox(height: AppSpace.xs),
            Text(
              body,
              textAlign: TextAlign.center,
              style: UiText.note(context).copyWith(fontSize: AppType.body),
            ),
          ],
          const SizedBox(height: AppSpace.md),
          _Stepper(steps: steps),
          const SizedBox(height: AppSpace.lg),
          SizedBox(
            height: 48,
            child: NPrimaryButton(
              key: primaryKey,
              onPressed: onPrimary,
              icon: primaryIcon,
              label: primaryLabel,
            ),
          ),
          if (secondaryLabel != null && onSecondary != null) ...[
            const SizedBox(height: AppSpace.sm),
            SizedBox(
              height: 44,
              child: NSecondaryButton(
                key: secondaryKey,
                onPressed: onSecondary,
                label: secondaryLabel!,
                expand: true,
              ),
            ),
          ],
        ],
      ),
    );
    if (!on) return card;
    // a light entrance; off with animations or power saving (no tween at all)
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.medium,
      curve: Curves.easeOutCubic,
      child: card,
      builder: (context, v, child) => Opacity(
        opacity: v,
        child: Transform.translate(
          offset: Offset(0, (1 - v) * 8),
          child: child,
        ),
      ),
    );
  }
}

/// Three numbered steps: on one line when every word fits its column, else
/// stacked (large text, or a narrow phone). Words never break in the middle.
class _Stepper extends StatelessWidget {
  const _Stepper({required this.steps});
  final List<String> steps;
  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final scaler = MediaQuery.textScalerOf(context);
    // above 115% the three columns are too narrow for the labels
    final bigText = scaler.scale(10) / 10 > 1.15;
    return LayoutBuilder(
      builder: (context, box) {
        // the connectors between the steps are as wide as the columns: 3 steps + 2 lines
        final colW = box.maxWidth / (2 * steps.length - 1);
        final vertical =
            bigText || !steps.every((s) => _wordsFit(s, colW, context));
        if (vertical) return _vertical(t);
        return _horizontal(t);
      },
    );
  }

  /// True when the longest word of [text] fits [width] at the caption size.
  bool _wordsFit(String text, double width, BuildContext context) {
    final style = TextStyle(fontSize: AppType.caption);
    for (final word in text.split(' ')) {
      final tp = TextPainter(
        text: TextSpan(text: word, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      if (tp.width > width) return false;
      tp.dispose();
    }
    return true;
  }

  Widget _badge(AppTokens t, int i) => Container(
    width: 24,
    height: 24,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: i == 0 ? t.accentRed : t.tertiary,
      shape: BoxShape.circle,
    ),
    child: Text(
      '${i + 1}',
      style: TextStyle(
        fontSize: AppType.label,
        fontWeight: FontWeight.w700,
        color: i == 0 ? t.accentPaper : t.fg,
      ),
    ),
  );
  Widget _horizontal(AppTokens t) {
    final children = <Widget>[];
    for (var i = 0; i < steps.length; i++) {
      if (i > 0) {
        children.add(
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(
                top: AppSpace.md,
                left: AppSpace.xs,
                right: AppSpace.xs,
              ),
              child: Container(height: 2, color: t.tertiary),
            ),
          ),
        );
      }
      children.add(
        Expanded(
          child: Column(
            children: [
              _badge(t, i),
              const SizedBox(height: AppSpace.xs),
              Text(
                steps[i],
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: AppType.caption, color: t.text2),
              ),
            ],
          ),
        ),
      );
    }
    return Row(
      key: const ValueKey('stepper-row'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  Widget _vertical(AppTokens t) => Column(
    key: const ValueKey('stepper-vertical'),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < steps.length; i++) ...[
        if (i > 0) const SizedBox(height: AppSpace.sm),
        Row(
          children: [
            _badge(t, i),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                steps[i],
                style: TextStyle(fontSize: AppType.body, color: t.text2),
              ),
            ),
          ],
        ),
      ],
    ],
  );
}

/// Three synthetic icons before the cleanup (bare shapes) and after it (the
/// same shapes on a rounded plate). Drawn with paths, no artwork.
class _BeforeAfterStrip extends StatelessWidget {
  const _BeforeAfterStrip();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return CustomPaint(
      painter: _BeforeAfterPainter(
        raw: t.text3,
        plate: t.raised,
        ink: t.text,
        accent: t.accentRed,
      ),
    );
  }
}

class _BeforeAfterPainter extends CustomPainter {
  _BeforeAfterPainter({
    required this.raw,
    required this.plate,
    required this.ink,
    required this.accent,
  });

  final Color raw;
  final Color plate;
  final Color ink;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final w = size.width;
    // one icon is a square of side [s]. The strip is 3 icons, a gap, an arrow
    // of 1.4 s, then 3 icons: 8.4 s in all (the 0.2 s gaps counted in).
    final fit = w / 8.4;
    final s = fit < h * 0.9 ? fit : h * 0.9;
    final gap = s * 0.2;
    final cy = h / 2;
    final shapes = [_Shape.circle, _Shape.square, _Shape.triangle];

    // before: bare outlined shapes, on the same centre line and the same visual size as the plates
    final rawPaint = Paint()
      ..color = raw
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    var x = (w - 8.4 * s) / 2;
    for (var i = 0; i < 3; i++) {
      final c = Offset(x + s / 2, cy);
      _drawShape(canvas, shapes[i], c, s * 0.32, rawPaint);
      x += s + gap;
    }

    // arrow between the two groups
    final ax = x + s * 0.2;
    final arrow = Paint()
      ..color = raw
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(ax, cy), Offset(ax + s * 0.9, cy), arrow);
    canvas.drawLine(
      Offset(ax + s * 0.6, cy - s * 0.25),
      Offset(ax + s * 0.9, cy),
      arrow,
    );
    canvas.drawLine(
      Offset(ax + s * 0.6, cy + s * 0.25),
      Offset(ax + s * 0.9, cy),
      arrow,
    );
    x += s * 1.4;

    // after: the same shapes on rounded plates, one in the accent
    final platePaint = Paint()..color = plate;
    for (var i = 0; i < 3; i++) {
      final rect = Rect.fromLTWH(x, cy - s / 2, s, s);
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(s * 0.3)),
        platePaint,
      );
      final fill = Paint()
        ..color = i == 0 ? accent : ink
        ..style = PaintingStyle.fill;
      _drawShape(canvas, shapes[i], rect.center, s * 0.32, fill);
      x += s + gap;
    }
  }

  void _drawShape(Canvas canvas, _Shape shape, Offset c, double r, Paint p) {
    switch (shape) {
      case _Shape.circle:
        canvas.drawCircle(c, r, p);
      case _Shape.square:
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: c, width: r * 2, height: r * 2),
            Radius.circular(r * 0.35),
          ),
          p,
        );
      case _Shape.triangle:
        final path = Path()
          ..moveTo(c.dx, c.dy - r)
          ..lineTo(c.dx + r, c.dy + r * 0.8)
          ..lineTo(c.dx - r, c.dy + r * 0.8)
          ..close();
        canvas.drawPath(path, p);
    }
  }

  @override
  bool shouldRepaint(covariant _BeforeAfterPainter old) =>
      old.raw != raw ||
      old.plate != plate ||
      old.ink != ink ||
      old.accent != accent;
}

enum _Shape { circle, square, triangle }
