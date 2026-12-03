import '../src/rust/api/engine.dart';
import '../workspace/shape_geometry.dart' show makeSafeShape;

/// Plate shape values of the Shape Studio: clamping, defaults and JSON (the
/// preset file). The geometry itself lives in workspace/shape_geometry.dart.

/// Parameters clamped to their ranges (as `ShapeSpec::sanitized`).
PlateShapeSettings clampShape(PlateShapeSettings s) {
  double fin(double v, double d) => v.isFinite ? v : d;
  final rot = fin(s.rotation, 0) % 360;
  return PlateShapeSettings(
    kind: s.kind,
    exponent: fin(s.exponent, 4.25).clamp(2.0, 12.0),
    sides: s.sides.clamp(3, 12),
    corner: fin(s.corner, 0).clamp(0.0, 1.0),
    depth: fin(s.depth, 0.1).clamp(0.0, 0.3),
    inner: fin(s.inner, 0.5).clamp(0.2, 0.9),
    smoothing: fin(s.smoothing, 0).clamp(0.0, 1.0),
    rotation: rot < 0 ? rot + 360 : rot,
    sizeRatio: fin(s.sizeRatio, 1.0).clamp(0.8, 1.0),
  );
}

/// Clamped and made safe (every icon fits, see [makeSafeShape]): what the
/// engine and the saved files use.
PlateShapeSettings sanitizeShape(PlateShapeSettings s) =>
    makeSafeShape(clampShape(s));

/// The reference squircle (the same plate as the default Lucent look).
PlateShapeSettings defaultShape() => PlateShapeSettings(
  kind: PlateKind.superellipse,
  exponent: 4.25,
  sides: 4,
  corner: 0,
  depth: 0.1,
  inner: 0.5,
  smoothing: 0,
  rotation: 0,
  sizeRatio: 1.0,
);

Map<String, dynamic> plateShapeToJson(PlateShapeSettings s) => {
  'kind': s.kind.name,
  'exponent': s.exponent,
  'sides': s.sides,
  'corner': s.corner,
  'depth': s.depth,
  'inner': s.inner,
  'smoothing': s.smoothing,
  'rotation': s.rotation,
  'sizeRatio': s.sizeRatio,
};

/// Reads a shape saved by [plateShapeToJson]; null when the kind is unknown.
/// Missing numbers take the defaults, out-of-range ones are clamped.
PlateShapeSettings? plateShapeFromJson(Map<String, dynamic> j) {
  PlateKind? kind;
  for (final k in PlateKind.values) {
    if (k.name == j['kind']) kind = k;
  }
  if (kind == null) return null;
  double n(String key, double d) => (j[key] as num?)?.toDouble() ?? d;
  return sanitizeShape(
    PlateShapeSettings(
      kind: kind,
      exponent: n('exponent', 4.25),
      sides: n('sides', 4).round(),
      corner: n('corner', 0),
      depth: n('depth', 0.1),
      inner: n('inner', 0.5),
      smoothing: n('smoothing', 0),
      rotation: n('rotation', 0),
      sizeRatio: n('sizeRatio', 1.0),
    ),
  );
}
