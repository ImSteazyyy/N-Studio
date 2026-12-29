import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/design_tokens.dart';

/// The illustration of one Extras card. Drawn with shapes and the theme tokens
/// only: no artwork, no image asset.
enum HubArt { studio, widget, wallpaper, ai, dock, inspector, suggest, shapes, qr }

/// Paints [kind] into the card's header strip. [t] supplies every colour.
class HubArtPainter extends CustomPainter {
  const HubArtPainter(this.kind, this.t);

  final HubArt kind;
  final AppTokens t;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final fill = Paint()..color = t.raised;
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = t.handle;
    final ink = Paint()..color = t.fg;
    final soft = Paint()..color = t.text2;
    final accent = Paint()..color = t.accentRed;

    RRect box(double l, double tp, double bw, double bh, double r) =>
        RRect.fromRectAndRadius(
          Rect.fromLTWH(l * w, tp * h, bw * w, bh * h),
          Radius.circular(r * h),
        );

    switch (kind) {
      case HubArt.studio:
        // Three source shapes transforming into themed filled icons
        canvas.drawCircle(Offset(w * 0.22, h * 0.34), h * 0.14, edge);
        canvas.drawRRect(box(0.08, 0.56, 0.28, 0.28, 0.08), edge);
        canvas.drawLine(
          Offset(w * 0.42, h * 0.5),
          Offset(w * 0.56, h * 0.5),
          edge,
        );
        canvas.drawLine(
          Offset(w * 0.51, h * 0.41),
          Offset(w * 0.58, h * 0.5),
          edge,
        );
        canvas.drawLine(
          Offset(w * 0.51, h * 0.59),
          Offset(w * 0.58, h * 0.5),
          edge,
        );
        canvas.drawCircle(Offset(w * 0.78, h * 0.34), h * 0.14, accent);
        canvas.drawRRect(box(0.64, 0.56, 0.28, 0.28, 0.08), ink);
      case HubArt.widget:
        // Mini Nothing-style widget tiles: wide clock + red pill + dot
        canvas.drawRRect(box(0.08, 0.14, 0.84, 0.34, 0.10), fill);
        canvas.drawRRect(box(0.18, 0.25, 0.40, 0.12, 0.04), ink);
        canvas.drawCircle(Offset(w * 0.76, h * 0.31), h * 0.07, accent);
        canvas.drawRRect(box(0.08, 0.56, 0.40, 0.30, 0.10), fill);
        canvas.drawRRect(box(0.16, 0.67, 0.24, 0.08, 0.04), accent);
        canvas.drawRRect(box(0.54, 0.56, 0.38, 0.30, 0.10), fill);
        canvas.drawCircle(Offset(w * 0.73, h * 0.71), h * 0.07, soft);
      case HubArt.wallpaper:
        // a phone, its screen a gradient from the accent to the control colour
        final phone = box(0.5 - 0.15, 0.08, 0.30, 0.84, 0.10);
        canvas.drawRRect(phone, fill);
        canvas.drawRRect(phone, edge);
        final screen = phone.outerRect.deflate(h * 0.04);
        canvas.drawRRect(
          RRect.fromRectAndRadius(screen, Radius.circular(h * 0.07)),
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [t.accentRed, t.control],
            ).createShader(screen),
        );
        canvas.drawCircle(Offset(w * 0.5, h * 0.34), h * 0.05, ink);
        // two more phones behind, in the tokens' muted tones
        canvas.drawRRect(box(0.18, 0.2, 0.22, 0.6, 0.08), edge);
        canvas.drawRRect(box(0.6, 0.2, 0.22, 0.6, 0.08), edge);
      case HubArt.ai:
        _sparkle(canvas, Offset(w * 0.42, h * 0.5), h * 0.34, ink);
        _sparkle(canvas, Offset(w * 0.66, h * 0.32), h * 0.16, soft);
        _sparkle(canvas, Offset(w * 0.74, h * 0.7), h * 0.1, accent);
      case HubArt.dock:
        // an app grid, and the dock pill at the bottom with one slot picked
        for (var r = 0; r < 2; r++) {
          for (var c = 0; c < 4; c++) {
            canvas.drawRRect(
              box(0.22 + c * 0.14, 0.1 + r * 0.25, 0.1, 0.17, 0.05),
              fill,
            );
          }
        }
        canvas.drawRRect(
          box(0.14, 0.66, 0.72, 0.22, 0.5),
          Paint()..color = t.control,
        );
        for (var c = 0; c < 5; c++) {
          canvas.drawRRect(
            box(0.2 + c * 0.13, 0.72, 0.09, 0.1, 0.03),
            c == 2 ? accent : soft,
          );
        }
      case HubArt.inspector:
        // list rows with a density bar each, and a lens over them
        for (var r = 0; r < 4; r++) {
          final top = 0.1 + r * 0.2;
          canvas.drawRRect(box(0.1, top, 0.55, 0.12, 0.04), fill);
          canvas.drawRRect(
            box(0.1, top + 0.13, 0.35 - r * 0.05, 0.02, 0.01),
            soft,
          );
        }
        final lens = Offset(w * 0.7, h * 0.52);
        canvas.drawCircle(
          lens,
          h * 0.2,
          Paint()..color = t.page.withValues(alpha: 0.5),
        );
        canvas.drawCircle(
          lens,
          h * 0.2,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4
            ..color = t.fg,
        );
        canvas.drawLine(
          lens + Offset(h * 0.14, h * 0.14),
          lens + Offset(h * 0.27, h * 0.27),
          Paint()
            ..strokeWidth = 6
            ..strokeCap = StrokeCap.round
            ..color = t.fg,
        );
      case HubArt.suggest:
        // a grid of icons, one empty slot with a suggestion chip and a check
        for (var r = 0; r < 2; r++) {
          for (var c = 0; c < 3; c++) {
            final l = 0.14 + c * 0.2;
            final tp = 0.14 + r * 0.42;
            if (r == 1 && c == 1) {
              canvas.drawRRect(box(l, tp, 0.14, 0.32, 0.04), edge);
            } else {
              canvas.drawRRect(box(l, tp, 0.14, 0.32, 0.04), fill);
            }
          }
        }
        final chip = Offset(w * 0.5, h * 0.3);
        canvas.drawCircle(chip, h * 0.1, accent);
        final tick = Path()
          ..moveTo(chip.dx - h * 0.05, chip.dy)
          ..lineTo(chip.dx - h * 0.01, chip.dy + h * 0.04)
          ..lineTo(chip.dx + h * 0.06, chip.dy - h * 0.04);
        canvas.drawPath(
          tick,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..strokeCap = StrokeCap.round
            ..color = t.onFg,
        );
      case HubArt.shapes:
        // a superellipse (the plate) with its curvature handle
        final path = Path();
        const n = 4.0;
        final cx = w * 0.5;
        final cy = h * 0.5;
        final rx = h * 0.4;
        final ry = h * 0.4;
        for (var i = 0; i <= 120; i++) {
          final a = i / 120 * 2 * math.pi;
          final c = math.cos(a);
          final s = math.sin(a);
          final x = cx + rx * _sgnPow(c, 2 / n);
          final y = cy + ry * _sgnPow(s, 2 / n);
          i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
        }
        path.close();
        canvas.drawPath(path, fill);
        canvas.drawPath(path, edge);
        canvas.drawCircle(Offset(cx + rx, cy), h * 0.045, accent);
      case HubArt.qr:
        // a 9 by 9 code: three finder squares and a fixed pattern
        const grid = 9;
        final side = math.min(w, h * 0.92) * 0.78;
        final left = (w - side) / 2;
        final top = (h - side) / 2;
        final cell = side / grid;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(left - 6, top - 6, side + 12, side + 12),
            const Radius.circular(10),
          ),
          fill,
        );
        for (var i = 0; i < grid; i++) {
          for (var j = 0; j < grid; j++) {
            final finder =
                (i < 3 && j < 3) ||
                (i < 3 && j >= grid - 3) ||
                (i >= grid - 3 && j < 3);
            final on = finder || (i * 7 + j * 13) % 5 < 2;
            if (!on) continue;
            canvas.drawRect(
              Rect.fromLTWH(
                left + j * cell,
                top + i * cell,
                cell * 0.9,
                cell * 0.9,
              ),
              ink,
            );
          }
        }
    }
  }

  static double _sgnPow(double v, double e) =>
      v.sign * math.pow(v.abs(), e).toDouble();

  static void _sparkle(Canvas canvas, Offset c, double r, Paint paint) {
    final p = Path()
      ..moveTo(c.dx, c.dy - r)
      ..quadraticBezierTo(c.dx, c.dy, c.dx + r, c.dy)
      ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + r)
      ..quadraticBezierTo(c.dx, c.dy, c.dx - r, c.dy)
      ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - r)
      ..close();
    canvas.drawPath(p, paint);
  }

  @override
  bool shouldRepaint(HubArtPainter old) => old.kind != kind || old.t != t;
}
