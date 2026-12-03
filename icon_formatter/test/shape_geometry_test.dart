import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/plate_shape_json.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/workspace/shape_geometry.dart';

PlateShapeSettings _spec(
  PlateKind kind, {
  double exponent = 4.25,
  int sides = 4,
  double corner = 0,
  double depth = 0.1,
  double inner = 0.5,
  double smoothing = 0,
  double rotation = 0,
  double sizeRatio = 1.0,
}) => PlateShapeSettings(
  kind: kind,
  exponent: exponent,
  sides: sides,
  corner: corner,
  depth: depth,
  inner: inner,
  smoothing: smoothing,
  rotation: rotation,
  sizeRatio: sizeRatio,
);

void main() {
  // The same specs and sample pixels as the golden test in
  // native/icon_core/src/plate_shape.rs (the Rust mask is the reference).
  final golden = <(String, PlateShapeSettings, List<double>)>[
    (
      'reference squircle',
      _spec(PlateKind.superellipse),
      [1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0],
    ),
    (
      'rotated pentagon',
      _spec(
        PlateKind.polygon,
        sides: 5,
        corner: 0.3,
        rotation: 20,
        sizeRatio: 0.9,
      ),
      [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0],
    ),
    (
      'star 6',
      _spec(PlateKind.star, sides: 6, inner: 0.5, corner: 0.3),
      [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0],
    ),
    (
      'flower 8',
      _spec(PlateKind.flower, sides: 8, depth: 0.15, smoothing: 0.2),
      [1.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 0.0],
    ),
    (
      'teardrop',
      _spec(PlateKind.teardrop, sizeRatio: 0.95),
      [1.0, 0.1673, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0],
    ),
  ];
  const points = [
    (2, 32),
    (3, 20),
    (8, 8),
    (5, 50),
    (60, 32),
    (32, 61),
    (50, 50),
    (40, 4),
  ];

  group('plate shape mirror of the Rust mask', () {
    for (final (name, spec, want) in golden) {
      test('golden samples: $name', () {
        final table = shapeRadiusTable(spec);
        for (var j = 0; j < points.length; j++) {
          final (x, y) = points[j];
          final got = shapeCoverage(table, spec, 64, x, y);
          expect(got, closeTo(want[j], 1e-3), reason: 'point $j ($x,$y)');
        }
      });
    }

    test('a circle at full size covers the disc of the canvas', () {
      final spec = _spec(PlateKind.circle, sizeRatio: 1.0);
      final table = shapeRadiusTable(spec);
      const size = 101;
      const c = size / 2;
      for (var y = 0; y < size; y += 7) {
        for (var x = 0; x < size; x += 7) {
          final dist = math.sqrt(
            (x + 0.5 - c) * (x + 0.5 - c) + (y + 0.5 - c) * (y + 0.5 - c),
          );
          final want = (c - 0.5 - dist + 0.5).clamp(0.0, 1.0);
          expect(shapeCoverage(table, spec, size, x, y), closeTo(want, 1e-6));
        }
      }
    });

    test('sanitize clamps the ranges and rejects NaN', () {
      final s = clampShape(
        _spec(PlateKind.star, sides: 40, sizeRatio: 2, inner: 0.01),
      );
      expect(s.sides, 12);
      expect(s.sizeRatio, 1.0);
      expect(s.inner, 0.2);
      final n = clampShape(
        _spec(PlateKind.superellipse, exponent: double.nan),
      );
      expect(n.exponent, 4.25);
    });

    test('default shape is the reference squircle', () {
      final d = defaultShape();
      expect(d.kind, PlateKind.superellipse);
      expect(d.sizeRatio, 1.0);
    });
  });
}
