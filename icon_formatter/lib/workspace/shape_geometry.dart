import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../app/plate_shape_json.dart';
import '../src/rust/api/engine.dart';

/// Dart mirror of native/icon_core/src/plate_shape.rs. The same formulas,
/// the same table size and the same clamps, so the Shape Studio preview is
/// the plate the engine draws (the test in test/shape_geometry_test.dart checks
/// sample points against values printed by the Rust tests).
const int kShapeTable = 1024;

const double _pi = math.pi;
const double _tau = 2 * math.pi;

/// Radius at each of [kShapeTable] angles, normalised so the box half-width
/// of the (rotated) shape is 1.
List<double> shapeRadiusTable(PlateShapeSettings spec) {
  final s = clampShape(spec);
  final n = kShapeTable;
  var r = s.kind == PlateKind.star
      ? _starTable(s)
      : [for (var i = 0; i < n; i++) _rawRadius(s, _tau * i / n)];
  final h = (s.smoothing * n / 32).round();
  if (h > 0) r = _boxBlur(r, h);
  final rot = s.rotation * _pi / 180;
  var extent = double.negativeInfinity;
  for (var i = 0; i < n; i++) {
    final t = _tau * i / n + rot;
    final e = r[i] * math.max(math.cos(t).abs(), math.sin(t).abs());
    if (e > extent) extent = e;
  }
  extent = math.max(extent, 1e-6);
  return [for (final v in r) v / extent];
}

/// Radius (normalised) at angle [theta] in radians, linear between samples.
double shapeRadiusAt(List<double> table, double theta) {
  final n = table.length;
  final u = (theta % _tau) / _tau * n;
  final i0 = u.floor() % n;
  final f = u - u.floor();
  return table[i0] * (1 - f) + table[(i0 + 1) % n] * f;
}

/// Alpha coverage 0..1 of the plate at pixel (x, y) of a square canvas of
/// [size] pixels, the same value as `plate_shape::mask`.
double shapeCoverage(
  List<double> table,
  PlateShapeSettings spec,
  int size,
  int x,
  int y,
) {
  final s = clampShape(spec);
  // same half-pixel antialias margin as squircle::plate_half in the Rust core
  final half = math.min(size * s.sizeRatio / 2, size / 2 - 0.5);
  final c = size / 2;
  final px = x + 0.5 - c;
  final py = y + 0.5 - c;
  final r = math.sqrt(px * px + py * py);
  final rot = s.rotation * _pi / 180;
  final rad = shapeRadiusAt(table, math.atan2(py, px) - rot) * half;
  return (rad - r + 0.5).clamp(0.0, 1.0);
}

/// Tables of the last shapes painted (the grid paints twenty plates per frame).
final Map<String, List<double>> _tableMemo = {};

List<double> _memoTable(PlateShapeSettings s) {
  final key =
      '${s.kind.name}|${s.exponent}|${s.sides}|${s.corner}|${s.depth}|'
      '${s.inner}|${s.smoothing}|${s.rotation}|${s.sizeRatio}';
  if (_tableMemo.length > 16) _tableMemo.clear();
  return _tableMemo.putIfAbsent(key, () => shapeRadiusTable(s));
}

/// Outline of the plate centred at [centre] with largest half-width [half].
Path shapeOutline(PlateShapeSettings spec, Offset centre, double half) {
  final s = clampShape(spec);
  final table = _memoTable(s);
  final rot = s.rotation * _pi / 180;
  final path = Path();
  for (var i = 0; i < table.length; i++) {
    final t = _tau * i / table.length + rot;
    final rr = table[i] * half;
    final p = Offset(
      centre.dx + rr * math.cos(t),
      centre.dy + rr * math.sin(t),
    );
    if (i == 0) {
      path.moveTo(p.dx, p.dy);
    } else {
      path.lineTo(p.dx, p.dy);
    }
  }
  return path..close();
}

/// Paints the plate of [spec] filling [rect] (the box width is `sizeRatio`
/// of the shorter side of [rect]).
class PlateShapePainter extends CustomPainter {
  PlateShapePainter({required this.spec, required this.color, this.glyph});

  final PlateShapeSettings spec;
  final Color color;

  /// Optional glyph painted on top, in the plate's own box coordinates (0..1).
  final Color? glyph;

  @override
  void paint(Canvas canvas, Size size) {
    final s = clampShape(spec);
    final side = size.shortestSide;
    final centre = Offset(size.width / 2, size.height / 2);
    final half = math.min(side * s.sizeRatio / 2, side / 2 - 0.5);
    canvas.drawPath(shapeOutline(s, centre, half), Paint()..color = color);
    if (glyph != null) {
      canvas.drawCircle(centre, half * 0.42, Paint()..color = glyph!);
    }
  }

  @override
  bool shouldRepaint(covariant PlateShapePainter old) =>
      old.spec != spec || old.color != color || old.glyph != glyph;
}

// ---------------------------------------------------------------- internals

double _rawRadius(PlateShapeSettings s, double t) {
  switch (s.kind) {
    case PlateKind.circle:
      return 1;
    case PlateKind.superellipse:
      final c = math.cos(t).abs();
      final sn = math.sin(t).abs();
      return math
          .pow(
            math.pow(c, s.exponent) + math.pow(sn, s.exponent),
            -1.0 / s.exponent,
          )
          .toDouble();
    case PlateKind.teardrop:
      final tt = t % _tau;
      if (tt > 0 && tt < _pi / 2) {
        return 1 / math.max(math.cos(t).abs(), math.sin(t).abs());
      }
      return 1;
    case PlateKind.flower:
      final lobes = s.sides.clamp(4, 12).toDouble();
      return 1 - s.depth * (1 - math.cos(lobes * t)) / 2;
    case PlateKind.polygon:
      return _polygonRadius(s.sides.clamp(3, 8), s.corner, t);
    case PlateKind.star:
      return 1;
  }
}

/// Rounded regular polygon: the inner polygon grown by a disc of radius
/// `corner * apothem`; the boundary is found by bisection along the ray.
double _polygonRadius(int k, double corner, double t) {
  final kf = k.toDouble();
  final a = math.cos(_pi / kf);
  final r = corner * a;
  final ai = a - r;
  final rv = ai / math.cos(_pi / kf);
  final vx = [
    for (var i = 0; i < k; i++) rv * math.cos((2 * i + 1) * _pi / kf),
  ];
  final vy = [
    for (var i = 0; i < k; i++) rv * math.sin((2 * i + 1) * _pi / kf),
  ];
  final dx = math.cos(t);
  final dy = math.sin(t);
  bool inside(double tt) =>
      _distToConvex(tt * dx, tt * dy, vx, vy, ai, k) <= r + 1e-6;
  var lo = 0.0;
  var hi = 2.0;
  for (var i = 0; i < 50; i++) {
    final mid = 0.5 * (lo + hi);
    if (inside(mid)) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return lo;
}

double _distToConvex(
  double px,
  double py,
  List<double> vx,
  List<double> vy,
  double ai,
  int k,
) {
  var inside = true;
  for (var i = 0; i < k; i++) {
    final phi = 2 * i * _pi / k;
    if (px * math.cos(phi) + py * math.sin(phi) > ai) {
      inside = false;
      break;
    }
  }
  if (inside) return 0;
  var best = double.maxFinite;
  final n = vx.length;
  for (var i = 0; i < n; i++) {
    final ax = vx[i];
    final ay = vy[i];
    final ex = vx[(i + 1) % n] - ax;
    final ey = vy[(i + 1) % n] - ay;
    final l2 = math.max(ex * ex + ey * ey, 1e-12);
    final st = (((px - ax) * ex + (py - ay) * ey) / l2).clamp(0.0, 1.0);
    final qx = ax + st * ex - px;
    final qy = ay + st * ey - py;
    best = math.min(best, math.sqrt(qx * qx + qy * qy));
  }
  return best;
}

/// Star outline: 2P vertices alternating radius 1 and `inner`; each sample
/// meets the edge between two neighbouring vertices. Corner rounding is an
/// opening then a closing of the table.
List<double> _starTable(PlateShapeSettings s) {
  final p = s.sides.clamp(4, 12);
  final n = kShapeTable;
  final verts = [
    for (var k = 0; k < 2 * p; k++)
      () {
        final rho = k.isEven ? 1.0 : s.inner;
        final a = _pi * k / p;
        return (rho * math.cos(a), rho * math.sin(a));
      }(),
  ];
  var r = [
    for (var i = 0; i < n; i++)
      () {
        final t = _tau * i / n;
        final seg = (t / (_pi / p)).floor() % (2 * p);
        final a = verts[seg];
        final b = verts[(seg + 1) % (2 * p)];
        final ex = b.$1 - a.$1;
        final ey = b.$2 - a.$2;
        final dx = math.cos(t);
        final dy = math.sin(t);
        final den = dx * ey - dy * ex;
        return (a.$1 * ey - a.$2 * ex) / den;
      }(),
  ];
  final h = (s.corner * n / (4 * p)).round();
  if (h > 0) {
    r = _circularMinMax(r, h, math.min);
    r = _circularMinMax(r, h, math.max);
    r = _circularMinMax(r, h, math.max);
    r = _circularMinMax(r, h, math.min);
  }
  return r;
}

List<double> _circularMinMax(
  List<double> r,
  int h,
  double Function(double, double) op,
) {
  final n = r.length;
  return [
    for (var i = 0; i < n; i++)
      () {
        var v = r[i];
        for (var d = 1; d <= h; d++) {
          v = op(v, r[(i + d) % n]);
          v = op(v, r[(i + n - d % n) % n]);
        }
        return v;
      }(),
  ];
}

List<double> _boxBlur(List<double> r, int h) {
  final n = r.length;
  final w = (2 * h + 1).toDouble();
  return [
    for (var i = 0; i < n; i++)
      () {
        var sum = 0.0;
        for (var j = 0; j <= 2 * h; j++) {
          sum += r[(i + n + j - h) % n];
        }
        return sum / w;
      }(),
  ];
}

// ------------------------------------------------------------------ safety

/// A plate is SAFE when the largest centred square that fits inside it is at
/// least this fraction of the plate box, so the square artwork of an icon is
/// never cut. The circle's own value (1/sqrt 2) is the floor.
const double kSafeRatioMin = 0.70;

/// Half-side of the largest centred axis-aligned square inside the plate, as a
/// fraction of the plate's half-width (1.0 = the whole box, circle 0.707).
/// Checked on the square's corners, edge midpoints and quarter points.
double safeRatio(PlateShapeSettings spec) {
  final s = clampShape(spec);
  final table = _memoTable(s);
  final rot = s.rotation * _pi / 180;
  bool inside(double x, double y) {
    final r = math.sqrt(x * x + y * y);
    return r <= shapeRadiusAt(table, math.atan2(y, x) - rot) + 1e-9;
  }

  bool fits(double h) {
    for (final t in const [-1.0, -0.5, 0.0, 0.5, 1.0]) {
      if (!inside(t * h, h) ||
          !inside(t * h, -h) ||
          !inside(h, t * h) ||
          !inside(-h, t * h)) {
        return false;
      }
    }
    return true;
  }

  if (fits(1)) return 1;
  var lo = 0.0;
  var hi = 1.0;
  for (var i = 0; i < 30; i++) {
    final mid = 0.5 * (lo + hi);
    if (fits(mid)) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return lo;
}

/// True when every icon fits on the plate ([safeRatio] at least [kSafeRatioMin]).
bool isSafeShape(PlateShapeSettings spec) => safeRatio(spec) >= kSafeRatioMin;

/// The parameters the Shape Studio sliders edit.
enum ShapeField { rotation, corner, depth, inner, smoothing, exponent, sides, sizeRatio }

double shapeFieldValue(PlateShapeSettings s, ShapeField f) => switch (f) {
  ShapeField.rotation => s.rotation,
  ShapeField.corner => s.corner,
  ShapeField.depth => s.depth,
  ShapeField.inner => s.inner,
  ShapeField.smoothing => s.smoothing,
  ShapeField.exponent => s.exponent,
  ShapeField.sides => s.sides.toDouble(),
  ShapeField.sizeRatio => s.sizeRatio,
};

/// [s] with one field replaced (not clamped: callers clamp).
PlateShapeSettings shapeWithField(
  PlateShapeSettings s,
  ShapeField f,
  double v,
) => PlateShapeSettings(
  kind: s.kind,
  exponent: f == ShapeField.exponent ? v : s.exponent,
  sides: f == ShapeField.sides ? v.round() : s.sides,
  corner: f == ShapeField.corner ? v : s.corner,
  depth: f == ShapeField.depth ? v : s.depth,
  inner: f == ShapeField.inner ? v : s.inner,
  smoothing: f == ShapeField.smoothing ? v : s.smoothing,
  rotation: f == ShapeField.rotation ? v : s.rotation,
  sizeRatio: f == ShapeField.sizeRatio ? v : s.sizeRatio,
);

/// The value of [f] closest to [to] that keeps [from] safe, moving from
/// [from] (which must be safe) toward [to]. This is where a slider stops.
PlateShapeSettings limitField(
  PlateShapeSettings from,
  ShapeField f,
  double to,
) {
  final base = clampShape(from);
  final first = clampShape(shapeWithField(base, f, to));
  if (isSafeShape(first)) return first;
  final v0 = shapeFieldValue(base, f);
  if (f == ShapeField.sides) {
    final dir = to > v0 ? 1 : -1;
    var last = base;
    for (var v = v0.round() + dir; (v - to.round()) * dir <= 0; v += dir) {
      final cand = clampShape(shapeWithField(base, f, v.toDouble()));
      if (!isSafeShape(cand)) break;
      last = cand;
    }
    return last;
  }
  var lo = v0;
  var hi = to;
  for (var i = 0; i < 20; i++) {
    final mid = 0.5 * (lo + hi);
    if (isSafeShape(clampShape(shapeWithField(base, f, mid)))) {
      lo = mid;
    } else {
      hi = mid;
    }
  }
  return clampShape(shapeWithField(base, f, lo));
}

/// The nearest safe spec to [spec]: rotation, depth, smoothing, inner and
/// corner are first moved toward their rounder values until the plate fits,
/// then the one that was moved is stepped back as far as it can go. A last
/// resort (the squircle, unrotated) is always safe.
PlateShapeSettings makeSafeShape(PlateShapeSettings spec) {
  final cur = clampShape(spec);
  if (isSafeShape(cur)) return cur;
  const anchors = [
    (ShapeField.rotation, 0.0),
    (ShapeField.depth, 0.0),
    (ShapeField.smoothing, 0.0),
    (ShapeField.inner, 0.9),
    (ShapeField.corner, 1.0),
  ];
  for (final (f, anchor) in anchors) {
    final anchored = clampShape(shapeWithField(cur, f, anchor));
    if (!isSafeShape(anchored)) continue;
    return limitField(anchored, f, shapeFieldValue(cur, f));
  }
  return clampShape(
    PlateShapeSettings(
      kind: PlateKind.superellipse,
      exponent: 4.25,
      sides: 4,
      corner: 0,
      depth: 0.1,
      inner: 0.5,
      smoothing: 0,
      rotation: 0,
      sizeRatio: cur.sizeRatio,
    ),
  );
}
