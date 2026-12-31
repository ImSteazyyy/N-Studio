import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'cw_format.dart';
import 'cw_model.dart';

/// Where a layer sits inside a widget box of [size] (top-left origin, before
/// rotation). The rotation is applied around the centre of this rectangle.
Rect cwLayerRect(CwLayer l, Size size) => Rect.fromLTWH(
  l.x * size.width,
  l.y * size.height,
  l.w * size.width,
  l.h * size.height,
);

/// Font family names: Doto is bundled, the others are the platform families
/// that the Kotlin renderer uses too (Typeface.SANS_SERIF, SERIF, MONOSPACE).
String? cwFamily(CwFont f) => switch (f) {
  CwFont.doto => 'Inter',
  CwFont.sans => null,
  CwFont.serif => 'serif',
  CwFont.mono => 'monospace',
};

/// Draws a custom widget at the size it is given, at the same geometry as the
/// Kotlin renderer. [assetFile] maps an asset name to its file, or null.
/// [selectedId] outlines one layer (the editor draws the handles itself).
class CwPreview extends StatelessWidget {
  const CwPreview({
    super.key,
    required this.widget,
    required this.assetFile,
    this.battery = 80,
    this.selectedId,
    this.selectionColor,
    this.now,
  });

  final CwWidget widget;
  final File? Function(String name) assetFile;
  final int battery;
  final String? selectedId;
  final Color? selectionColor;

  /// Fixed time for tests; the live preview uses the clock.
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final time = now ?? DateTime.now();
    return LayoutBuilder(
      builder: (context, box) {
        final size = Size(box.maxWidth, box.maxHeight);
        final side = math.min(size.width, size.height);
        return ClipRRect(
          borderRadius: BorderRadius.circular(widget.radius * side),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: Color(widget.background),
              borderRadius: BorderRadius.circular(widget.radius * side),
            ),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (final l in widget.layers)
                  _positioned(l, size, time),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _positioned(CwLayer l, Size size, DateTime time) {
    final r = cwLayerRect(l, size);
    final body = _body(l, r.size, size.height, time);
    return Positioned(
      left: r.left,
      top: r.top,
      width: r.width,
      height: r.height,
      child: Transform.rotate(
        angle: l.rot * math.pi / 180,
        child: Opacity(
          opacity: l.op,
          child: SizedBox.expand(
            child: selectedId == l.id
                ? DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border.all(
                        color: selectionColor ?? Colors.transparent,
                        width: 1,
                      ),
                    ),
                    child: body,
                  )
                : body,
          ),
        ),
      ),
    );
  }

  Widget _body(CwLayer l, Size box, double height, DateTime time) {
    final side = math.min(box.width, box.height);
    switch (l.kind) {
      case CwLayerKind.text:
        final fontSize = l.size * height;
        final text = cwFormat(l.text, time, battery: battery);
        return Align(
          alignment: switch (l.align) {
            CwAlign.start => Alignment.centerLeft,
            CwAlign.center => Alignment.center,
            CwAlign.end => Alignment.centerRight,
          },
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              text,
              maxLines: 1,
              style: TextStyle(
                color: Color(l.color),
                fontSize: fontSize,
                fontFamily: cwFamily(l.font),
                height: 1,
              ),
            ),
          ),
        );
      case CwLayerKind.shape:
        return DecoratedBox(
          decoration: BoxDecoration(
            color: l.fill == 0 ? null : Color(l.fill),
            shape: l.shape == CwShape.circle ? BoxShape.circle : BoxShape.rectangle,
            borderRadius: l.shape == CwShape.rounded
                ? BorderRadius.circular(l.corner * side)
                : null,
            border: l.stroke == 0 || l.sw <= 0
                ? null
                : Border.all(color: Color(l.stroke), width: l.sw * height),
          ),
        );
      case CwLayerKind.image:
      case CwLayerKind.icon:
        final f = assetFile(l.asset);
        if (f == null || !f.existsSync()) return const SizedBox.shrink();
        return Image.file(f, fit: BoxFit.contain, gaplessPlayback: true);
      case CwLayerKind.progress:
        return CustomPaint(
          painter: _ProgressPainter(
            style: l.prog,
            value: battery.clamp(0, 100) / 100,
            track: Color(l.fill),
            color: Color(l.color),
            stroke: l.sw * height,
          ),
        );
    }
  }
}

class _ProgressPainter extends CustomPainter {
  _ProgressPainter({
    required this.style,
    required this.value,
    required this.track,
    required this.color,
    required this.stroke,
  });

  final CwProgressStyle style;
  final double value;
  final Color track;
  final Color color;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final trackPaint = Paint()..color = track;
    final paint = Paint()..color = color;
    if (style == CwProgressStyle.arc) {
      final s = math.max(stroke, 1.0);
      final rect = Rect.fromCenter(
        center: size.center(Offset.zero),
        width: math.min(size.width, size.height) - s,
        height: math.min(size.width, size.height) - s,
      );
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = s
        ..strokeCap = StrokeCap.round;
      p.color = track;
      canvas.drawArc(rect, 0, 2 * math.pi, false, p);
      p.color = color;
      canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * value, false, p);
    } else {
      final h = math.max(stroke, 2.0);
      final y = (size.height - h) / 2;
      final r = Radius.circular(h / 2);
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, y, size.width, h), r),
        trackPaint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(0, y, size.width * value, h), r),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_ProgressPainter old) =>
      old.style != style ||
      old.value != value ||
      old.track != track ||
      old.color != color ||
      old.stroke != stroke;
}
