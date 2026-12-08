import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../widgets/hex_color.dart';

/// Looks the Wallpaper Generator can paint. All are drawn on the canvas, with no
/// image asset and no network. Grain can be added to any of them.
enum WallStyle {
  solid,
  linear,
  radial,
  dots,
  aurora,
  glass,
  fluid,
  smoke,
  slime,
  mesh,
  topo,
  fluted,
  matrix,
  bauhaus,
  orbital,
  concentric,
  grid,
  dotWave,
}

/// What to paint. Every length is a fraction of the picture (its shortest side
/// or its width), so the preview and the full-size file look the same.
/// [primary] is the base colour, [secondary] the second one, [tertiary] an
/// optional third (gradient middle, one more blob). Every random choice comes
/// from [seed], so the same spec always paints the same pixels.
@immutable
class WallSpec {
  const WallSpec({
    required this.primary,
    required this.secondary,
    required this.style,
    this.angleDeg = 90,
    this.tertiary,
    this.quaternary,
    this.blur = 0.5,
    this.grain = 0,
    this.opacity = 1,
    this.scale = 1,
    this.seed = 1,
  });

  final Color primary;
  final Color secondary;
  final WallStyle style;

  /// Gradient direction in degrees (linear only).
  final double angleDeg;
  final Color? tertiary;
  final Color? quaternary;

  /// Active colours in order (2 to 4).
  List<Color> get activeColors => [primary, secondary, ?tertiary, ?quaternary];

  /// 0 to 1: how soft the blobs of aurora and glass are.
  final double blur;

  /// 0 to 1: film grain over the whole picture.
  final double grain;

  /// 0 to 1: strength of the blobs (aurora, glass) and of the frosted panels.
  final double opacity;

  /// 0.5 to 2: size of the blobs and panels, or the dot grid (24 columns at 1).
  final double scale;
  final int seed;

  WallSpec copyWith({
    Color? primary,
    Color? secondary,
    WallStyle? style,
    double? angleDeg,
    Color? tertiary,
    bool clearTertiary = false,
    Color? quaternary,
    bool clearQuaternary = false,
    double? blur,
    double? grain,
    double? opacity,
    double? scale,
    int? seed,
  }) => WallSpec(
    primary: primary ?? this.primary,
    secondary: secondary ?? this.secondary,
    style: style ?? this.style,
    angleDeg: angleDeg ?? this.angleDeg,
    tertiary: clearTertiary ? null : (tertiary ?? this.tertiary),
    quaternary: clearQuaternary ? null : (quaternary ?? this.quaternary),
    blur: blur ?? this.blur,
    grain: grain ?? this.grain,
    opacity: opacity ?? this.opacity,
    scale: scale ?? this.scale,
    seed: seed ?? this.seed,
  );

  /// Colours as `#RRGGBB`, numbers as numbers. Read back by [WallSpec.fromJson].
  Map<String, Object?> toJson() => {
    'style': style.name,
    'primary': hexOfColor(primary),
    'secondary': hexOfColor(secondary),
    if (tertiary != null) 'tertiary': hexOfColor(tertiary!),
    if (quaternary != null) 'quaternary': hexOfColor(quaternary!),
    'angle': angleDeg,
    'blur': blur,
    'grain': grain,
    'opacity': opacity,
    'scale': scale,
    'seed': seed,
  };

  /// Reads a style. A missing or wrong field takes its default and numbers are
  /// clamped to their range, so an older or hand-edited file still opens.
  factory WallSpec.fromJson(Map<String, Object?> j) {
    double numIn(String key, double def, double lo, double hi) {
      final v = j[key];
      return v is num && v.isFinite
          ? v.toDouble().clamp(lo, hi).toDouble()
          : def;
    }

    Color? colour(String key) {
      final v = j[key];
      return v is String ? parseHexColor(v) : null;
    }

    final seed = j['seed'];
    return WallSpec(
      primary: colour('primary') ?? kNothingBlack,
      secondary: colour('secondary') ?? kNothingRed,
      tertiary: colour('tertiary'),
      quaternary: colour('quaternary'),
      style: WallStyle.values.asNameMap()[j['style']] ?? WallStyle.solid,
      angleDeg: numIn('angle', 90, 0, 360),
      blur: numIn('blur', 0.5, 0, 1),
      grain: numIn('grain', 0, 0, 1),
      opacity: numIn('opacity', 1, 0, 1),
      scale: numIn('scale', 1, 0.5, 2),
      seed: seed is int ? seed : 1,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is WallSpec &&
      other.primary == primary &&
      other.secondary == secondary &&
      other.style == style &&
      other.angleDeg == angleDeg &&
      other.tertiary == tertiary &&
      other.quaternary == quaternary &&
      other.blur == blur &&
      other.grain == grain &&
      other.opacity == opacity &&
      other.scale == scale &&
      other.seed == seed;

  @override
  int get hashCode => Object.hash(
    primary,
    secondary,
    style,
    angleDeg,
    tertiary,
    quaternary,
    blur,
    grain,
    opacity,
    scale,
    seed,
  );
}

/// Paints [spec] into the whole of [size]. Pure: no I/O and no theme, so the
/// same code draws the live preview and the saved file.
void paintWallpaper(ui.Canvas canvas, Size size, WallSpec spec) {
  final rect = Offset.zero & size;
  final t = spec.tertiary;
  final q = spec.quaternary;
  final palette = spec.activeColors;
  switch (spec.style) {
    case WallStyle.solid:
      canvas.drawRect(rect, ui.Paint()..color = spec.primary);
    case WallStyle.linear:
      canvas.drawRect(rect, ui.Paint()..color = spec.primary);
      _linearFill(canvas, size, spec.angleDeg, [
        spec.primary,
        ?t,
        ?q,
        spec.secondary,
      ]);
    case WallStyle.radial:
      // AMOLED black with a soft halo of the primary colour at the centre
      canvas.drawRect(rect, ui.Paint()..color = kNothingBlack);
      final halo = spec.primary == kNothingBlack ? spec.secondary : spec.primary;
      final radius = size.shortestSide * 0.62;
      canvas.drawRect(
        rect,
        ui.Paint()
          ..shader = ui.Gradient.radial(
            size.center(Offset.zero),
            radius,
            [
              halo,
              halo.withValues(alpha: 0.35),
              halo.withValues(alpha: 0),
            ],
            const [0, 0.45, 1],
          ),
      );
    case WallStyle.dots:
      canvas.drawRect(rect, ui.Paint()..color = spec.primary);
      // a micro-dot grid: 24 columns at scale 1, square cells, dots at the cell centres
      final columns = (24 / spec.scale).round().clamp(8, 60);
      final cell = size.width / columns;
      final dot = cell * 0.14;
      final paint = ui.Paint()..color = spec.secondary;
      for (var y = cell / 2; y < size.height; y += cell) {
        for (var x = cell / 2; x < size.width; x += cell) {
          canvas.drawCircle(Offset(x, y), dot, paint);
        }
      }
    case WallStyle.concentric:
    case WallStyle.grid:
    case WallStyle.dotWave:
      _paintGeometry(canvas, size, spec);
    case WallStyle.aurora:
      canvas.drawRect(rect, ui.Paint()..color = spec.primary);
      _blobs(canvas, size, spec, [
        spec.secondary,
        t ?? Color.lerp(spec.primary, spec.secondary, 0.5)!,
        if (q != null) q,
      ], count: q != null ? 5 : (t == null ? 3 : 4));
    case WallStyle.glass:
      // a base field, soft colour orbs behind frosted panels with a light rim
      _linearFill(canvas, size, spec.angleDeg, [
        spec.primary,
        ?t,
        ?q,
        spec.secondary,
      ]);
      _blobs(canvas, size, spec, [
        spec.secondary,
        t ?? Color.lerp(spec.primary, spec.secondary, 0.5)!,
        if (q != null) q,
      ], count: q != null ? 4 : 3);
      _panels(canvas, size, spec);
    case WallStyle.fluid:
      _paintFluid(canvas, size, spec, palette);
    case WallStyle.smoke:
      _paintSmoke(canvas, size, spec, palette);
    case WallStyle.slime:
      _paintSlime(canvas, size, spec, palette);
    case WallStyle.mesh:
      _paintMesh(canvas, size, spec);
    case WallStyle.topo:
      _paintTopo(canvas, size, spec);
    case WallStyle.fluted:
      _paintFluted(canvas, size, spec);
    case WallStyle.matrix:
      _paintMatrix(canvas, size, spec);
    case WallStyle.bauhaus:
      _paintBauhaus(canvas, size, spec);
    case WallStyle.orbital:
      _paintOrbital(canvas, size, spec);
  }
  if (spec.grain > 0) _grain(canvas, size, spec);
}

/// Generates a unique, harmonious [WallSpec] from [seed]. When [lockColors]
/// is true, [current]'s colours are preserved and only style/seed/geometry vary.
WallSpec generateUniqueWallSpec(
  int seed, {
  WallSpec? current,
  bool lockColors = false,
}) {
  final r = math.Random(seed);
  const generativeStyles = <WallStyle>[
    WallStyle.fluid,
    WallStyle.smoke,
    WallStyle.slime,
    WallStyle.mesh,
    WallStyle.topo,
    WallStyle.fluted,
    WallStyle.matrix,
    WallStyle.bauhaus,
    WallStyle.orbital,
    WallStyle.aurora,
    WallStyle.glass,
  ];
  final style = generativeStyles[r.nextInt(generativeStyles.length)];
  final Color primary;
  final Color secondary;
  final Color? tertiary;
  final Color? quaternary;
  if (lockColors && current != null) {
    primary = current.primary;
    secondary = current.secondary;
    tertiary = current.tertiary;
    quaternary = current.quaternary;
  } else {
    final darkBase = r.nextDouble() < 0.72;
    final baseHue = r.nextDouble() * 360.0;
    final accentHue = (baseHue + 28.0 + r.nextDouble() * 145.0) % 360.0;
    final thirdHue = (accentHue + 35.0 + r.nextDouble() * 90.0) % 360.0;
    final fourthHue = (thirdHue + 40.0 + r.nextDouble() * 80.0) % 360.0;
    primary = darkBase
        ? HSLColor.fromAHSL(
            1,
            baseHue,
            0.08 + r.nextDouble() * 0.28,
            0.03 + r.nextDouble() * 0.11,
          ).toColor()
        : HSLColor.fromAHSL(
            1,
            baseHue,
            0.18 + r.nextDouble() * 0.25,
            0.84 + r.nextDouble() * 0.10,
          ).toColor();
    secondary = HSLColor.fromAHSL(
      1,
      accentHue,
      0.55 + r.nextDouble() * 0.40,
      darkBase ? 0.44 + r.nextDouble() * 0.22 : 0.28 + r.nextDouble() * 0.25,
    ).toColor();
    tertiary = r.nextDouble() < 0.8
        ? HSLColor.fromAHSL(
            1,
            thirdHue,
            0.35 + r.nextDouble() * 0.45,
            darkBase
                ? 0.30 + r.nextDouble() * 0.32
                : 0.40 + r.nextDouble() * 0.28,
          ).toColor()
        : null;
    quaternary = (tertiary != null && r.nextDouble() < 0.55)
        ? HSLColor.fromAHSL(
            1,
            fourthHue,
            0.40 + r.nextDouble() * 0.40,
            darkBase
                ? 0.36 + r.nextDouble() * 0.28
                : 0.32 + r.nextDouble() * 0.28,
          ).toColor()
        : null;
  }
  return WallSpec(
    primary: primary,
    secondary: secondary,
    tertiary: tertiary,
    quaternary: quaternary,
    style: style,
    angleDeg: (r.nextInt(24) * 15).toDouble(),
    blur: 0.35 + r.nextDouble() * 0.55,
    grain: (r.nextDouble() * 0.28 * 100).round() / 100,
    opacity: 0.65 + r.nextDouble() * 0.35,
    scale: 0.75 + r.nextDouble() * 0.75,
    seed: seed,
  );
}

void _paintFluid(
  ui.Canvas canvas,
  Size size,
  WallSpec spec,
  List<Color> palette,
) {
  _linearFill(canvas, size, spec.angleDeg, palette);
  final r = math.Random(spec.seed ^ 0xF101);
  final unit = size.shortestSide;
  final sigma = unit * (0.04 + 0.14 * spec.blur);
  final layers = 6;
  for (var i = 0; i < layers; i++) {
    final cA = palette[(i + 1) % palette.length];
    final cB = palette[(i + 2) % palette.length];
    final yBase = size.height * (0.14 + 0.14 * i);
    final amp = unit * (0.12 + 0.12 * r.nextDouble()) * spec.scale;
    final path = ui.Path()..moveTo(-size.width * 0.1, size.height * 1.1);
    path.lineTo(-size.width * 0.1, yBase);
    path.cubicTo(
      size.width * 0.25,
      yBase - amp * (i.isEven ? 1 : -1),
      size.width * 0.7,
      yBase + amp * (i.isEven ? 1.2 : -0.9),
      size.width * 1.1,
      yBase - amp * 0.3 * (r.nextDouble() - 0.5),
    );
    path.lineTo(size.width * 1.1, size.height * 1.1);
    path.close();

    final paint = ui.Paint()
      ..shader = ui.Gradient.linear(
        Offset(0, yBase - amp),
        Offset(size.width, yBase + amp * 1.6),
        [
          cA.withValues(alpha: (0.42 + 0.38 * spec.opacity).clamp(0, 1)),
          cB.withValues(alpha: (0.18 + 0.32 * spec.opacity).clamp(0, 1)),
        ],
      );
    if (sigma > 0.5) {
      paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, sigma);
    }
    canvas.drawPath(path, paint);
  }
}

void _paintSmoke(
  ui.Canvas canvas,
  Size size,
  WallSpec spec,
  List<Color> palette,
) {
  canvas.drawRect(Offset.zero & size, ui.Paint()..color = spec.primary);
  final r = math.Random(spec.seed ^ 0x5A0C);
  final unit = size.shortestSide;
  final accents = palette.length > 1 ? palette.sublist(1) : palette;
  final darkBg = spec.primary.computeLuminance() < 0.35;
  final sigma = unit * (0.08 + 0.18 * spec.blur);
  final count = 10;
  for (var i = 0; i < count; i++) {
    final c = accents[i % accents.length];
    final cx = size.width * (0.1 + 0.8 * r.nextDouble());
    final cy = size.height * (0.12 + 0.76 * r.nextDouble());
    final rx = unit * (0.28 + 0.36 * r.nextDouble()) * spec.scale;
    final ry = unit * (0.12 + 0.22 * r.nextDouble()) * spec.scale;
    final rot =
        (r.nextDouble() - 0.5) * math.pi + spec.angleDeg * math.pi / 180;
    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(rot);
    final wisp = ui.Path()
      ..moveTo(-rx, 0)
      ..cubicTo(-rx * 0.4, -ry * 1.3, rx * 0.3, ry * 1.2, rx, -ry * 0.2)
      ..cubicTo(rx * 0.6, ry * 0.9, -rx * 0.2, -ry * 0.6, -rx, 0)
      ..close();
    final paint = ui.Paint()
      ..color = c.withValues(alpha: (0.18 + 0.30 * spec.opacity).clamp(0, 1))
      ..blendMode = darkBg ? ui.BlendMode.screen : ui.BlendMode.srcOver;
    if (sigma > 0.5) {
      paint.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, sigma);
    }
    canvas.drawPath(wisp, paint);
    canvas.restore();
  }
}

void _paintSlime(
  ui.Canvas canvas,
  Size size,
  WallSpec spec,
  List<Color> palette,
) {
  canvas.drawRect(Offset.zero & size, ui.Paint()..color = spec.primary);
  final r = math.Random(spec.seed ^ 0x511E);
  final unit = size.shortestSide;
  final accents = palette.length > 1 ? palette.sublist(1) : palette;

  // Top organic drips
  final dripCount = (5 * spec.scale).round().clamp(3, 9);
  final dripPath = ui.Path()..moveTo(0, 0);
  final step = size.width / dripCount;
  for (var i = 0; i < dripCount; i++) {
    final x0 = i * step;
    final x1 = x0 + step;
    final drop = size.height * (0.18 + 0.28 * r.nextDouble()) * spec.scale;
    final neck = size.height * (0.08 + 0.10 * r.nextDouble());
    dripPath.cubicTo(
      x0 + step * 0.25,
      neck,
      x0 + step * 0.3,
      drop,
      (x0 + x1) / 2,
      drop,
    );
    dripPath.cubicTo(
      x1 - step * 0.3,
      drop,
      x1 - step * 0.25,
      neck,
      x1,
      neck * 0.7,
    );
  }
  dripPath.lineTo(size.width, 0);
  dripPath.close();

  final dripPaint = ui.Paint()
    ..shader = ui.Gradient.linear(
      Offset.zero,
      Offset(size.width, size.height * 0.45),
      [
        accents.first.withValues(alpha: spec.opacity),
        accents[accents.length > 1 ? 1 : 0].withValues(alpha: spec.opacity),
      ],
    );
  canvas.drawPath(dripPath, dripPaint);

  // Floating gooey blobs with subtle specular highlight
  for (var i = 0; i < 6; i++) {
    final c = accents[i % accents.length];
    final cx = size.width * (0.12 + 0.76 * r.nextDouble());
    final cy = size.height * (0.28 + 0.62 * r.nextDouble());
    final rad = unit * (0.11 + 0.16 * r.nextDouble()) * spec.scale;
    final blob = ui.Path();
    const lobes = 8;
    final pts = <Offset>[];
    for (var k = 0; k < lobes; k++) {
      final a = (k / lobes) * math.pi * 2;
      final wobble = rad * (0.76 + 0.42 * r.nextDouble());
      pts.add(Offset(cx + math.cos(a) * wobble, cy + math.sin(a) * wobble));
    }
    final mid0 = Offset(
      (pts.last.dx + pts.first.dx) / 2,
      (pts.last.dy + pts.first.dy) / 2,
    );
    blob.moveTo(mid0.dx, mid0.dy);
    for (var k = 0; k < lobes; k++) {
      final p0 = pts[k];
      final p1 = pts[(k + 1) % lobes];
      final mid = Offset((p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);
      blob.quadraticBezierTo(p0.dx, p0.dy, mid.dx, mid.dy);
    }
    blob.close();

    final sigma = unit * 0.02 * spec.blur;
    final fill = ui.Paint()
      ..shader = ui.Gradient.radial(
        Offset(cx - rad * 0.3, cy - rad * 0.3),
        rad * 1.4,
        [
          Color.lerp(c, kNothingWhite, 0.22)!.withValues(alpha: spec.opacity),
          c.withValues(alpha: spec.opacity),
        ],
      );
    if (sigma > 0.5) {
      fill.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, sigma);
    }
    canvas.drawPath(blob, fill);

    canvas.drawArc(
      Rect.fromCircle(
        center: Offset(cx - rad * 0.18, cy - rad * 0.18),
        radius: rad * 0.55,
      ),
      math.pi * 1.05,
      math.pi * 0.55,
      false,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = math.max(1.5, rad * 0.09)
        ..strokeCap = ui.StrokeCap.round
        ..color = kNothingWhite.withValues(alpha: 0.32 * spec.opacity),
    );
  }
}

void _paintMesh(ui.Canvas canvas, Size size, WallSpec spec) {
  final rect = Offset.zero & size;
  final t = spec.tertiary ?? Color.lerp(spec.primary, spec.secondary, 0.5)!;
  _linearFill(canvas, size, spec.angleDeg, [
    spec.primary,
    Color.lerp(spec.primary, t, 0.35)!,
    Color.lerp(spec.primary, spec.secondary, 0.25)!,
  ]);
  final r = math.Random(spec.seed ^ 0x2F6E);
  final unit = size.shortestSide;
  final sigma = unit * (0.08 + 0.34 * spec.blur);
  final palette = [spec.secondary, t, Color.lerp(spec.secondary, t, 0.5)!];
  for (var i = 0; i < 6; i++) {
    final cx = size.width * (0.08 + 0.84 * r.nextDouble());
    final cy = size.height * (0.08 + 0.84 * r.nextDouble());
    final rx = unit * (0.32 + 0.36 * r.nextDouble()) * spec.scale;
    final ry = rx * (0.55 + 0.75 * r.nextDouble());
    final angle = r.nextDouble() * math.pi;
    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(angle);
    canvas.drawOval(
      Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2),
      ui.Paint()
        ..color = palette[i % palette.length].withValues(
          alpha: (0.45 + 0.45 * spec.opacity).clamp(0.0, 1.0),
        )
        ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, sigma),
    );
    canvas.restore();
  }
  canvas.drawRect(
    rect,
    ui.Paint()..color = spec.primary.withValues(alpha: 0.08),
  );
}

void _paintTopo(ui.Canvas canvas, Size size, WallSpec spec) {
  canvas.drawRect(Offset.zero & size, ui.Paint()..color = spec.primary);
  final r = math.Random(spec.seed ^ 0x517C);
  final unit = size.shortestSide;
  final rings = (16 * spec.scale).round().clamp(8, 32);
  final origin = Offset(
    size.width * (0.25 + 0.5 * r.nextDouble()),
    size.height * (0.25 + 0.5 * r.nextDouble()),
  );
  final rot = spec.angleDeg * math.pi / 180.0;
  final p1 = r.nextDouble() * math.pi * 2;
  final p2 = r.nextDouble() * math.pi * 2;
  final maxR = size.longestSide * 0.92;
  final strokeBase = math.max(1.0, unit / 260);
  final third = spec.tertiary;

  for (var ring = 1; ring <= rings; ring++) {
    final baseR = maxR * (ring / rings);
    final path = ui.Path();
    const steps = 96;
    for (var s = 0; s <= steps; s++) {
      final theta = (s / steps) * math.pi * 2;
      final wave =
          0.14 * math.sin(3 * theta + rot + p1 + ring * 0.22) +
          0.08 * math.cos(5 * theta - rot + p2 - ring * 0.14);
      final rad = baseR * (1.0 + wave);
      final pt = Offset(
        origin.dx + math.cos(theta) * rad,
        origin.dy + math.sin(theta) * rad,
      );
      if (s == 0) {
        path.moveTo(pt.dx, pt.dy);
      } else {
        path.lineTo(pt.dx, pt.dy);
      }
    }
    path.close();
    final col = third != null && ring.isEven ? third : spec.secondary;
    final fade = (1.0 - (ring / (rings + 2)) * 0.45) * spec.opacity;
    canvas.drawPath(
      path,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = strokeBase * (ring % 4 == 0 ? 1.9 : 1.0)
        ..color = col.withValues(alpha: fade.clamp(0.08, 1.0)),
    );
  }
}

void _paintFluted(ui.Canvas canvas, Size size, WallSpec spec) {
  final t = spec.tertiary;
  _linearFill(canvas, size, spec.angleDeg + 35, [
    spec.primary,
    ?t,
    spec.secondary,
  ]);
  _blobs(canvas, size, spec, [
    spec.secondary,
    t ?? Color.lerp(spec.primary, spec.secondary, 0.5)!,
  ], count: 3);

  final count = (22 / spec.scale).round().clamp(10, 48);
  final rad = spec.angleDeg * math.pi / 180.0;
  final diag = math.sqrt(size.width * size.width + size.height * size.height);
  final ribW = diag / count;
  canvas.save();
  canvas.translate(size.width / 2, size.height / 2);
  canvas.rotate(rad - math.pi / 2);
  final half = diag * 0.65;
  for (var x = -half; x < half; x += ribW) {
    final rect = Rect.fromLTWH(x, -half, ribW, diag * 1.3);
    canvas.drawRect(
      rect,
      ui.Paint()
        ..shader = ui.Gradient.linear(
          Offset(x, 0),
          Offset(x + ribW, 0),
          [
            kNothingWhite.withValues(alpha: 0.16 * spec.opacity),
            kNothingWhite.withValues(alpha: 0.01 * spec.opacity),
            kNothingBlack.withValues(alpha: 0.22 * spec.opacity),
          ],
          const [0.0, 0.48, 1.0],
        ),
    );
  }
  canvas.restore();
}

void _paintMatrix(ui.Canvas canvas, Size size, WallSpec spec) {
  canvas.drawRect(Offset.zero & size, ui.Paint()..color = spec.primary);
  final r = math.Random(spec.seed ^ 0xA409);
  final columns = (22 / spec.scale).round().clamp(10, 48);
  final cell = size.width / columns;
  final cx1 = size.width * (0.2 + 0.6 * r.nextDouble());
  final cy1 = size.height * (0.2 + 0.6 * r.nextDouble());
  final cx2 = size.width * (0.2 + 0.6 * r.nextDouble());
  final cy2 = size.height * (0.2 + 0.6 * r.nextDouble());
  final freq = (2 * math.pi) / (size.shortestSide * (0.28 + 0.22 * spec.scale));
  final third = spec.tertiary;
  final paint = ui.Paint();

  for (var y = cell / 2; y < size.height; y += cell) {
    for (var x = cell / 2; x < size.width; x += cell) {
      final d1 = Offset(x - cx1, y - cy1).distance;
      final d2 = Offset(x - cx2, y - cy2).distance;
      final w = 0.5 + 0.25 * math.sin(d1 * freq) + 0.25 * math.cos(d2 * freq);
      final radius = cell * (0.07 + 0.33 * w);
      final col = third != null
          ? Color.lerp(spec.secondary, third, w)!
          : spec.secondary;
      paint.color = col.withValues(alpha: (0.22 + 0.78 * w) * spec.opacity);
      canvas.drawCircle(Offset(x, y), radius, paint);
    }
  }
}

void _paintBauhaus(ui.Canvas canvas, Size size, WallSpec spec) {
  canvas.drawRect(Offset.zero & size, ui.Paint()..color = spec.primary);
  final r = math.Random(spec.seed ^ 0x6C07);
  final unit = size.shortestSide;
  final t = spec.tertiary ?? Color.lerp(spec.secondary, kNothingWhite, 0.35)!;
  final rot = spec.angleDeg * math.pi / 180.0;

  // Large geometric circle + quarter arc + pill + accent ring
  final c1 = Offset(
    size.width * (0.25 + 0.5 * r.nextDouble()),
    size.height * (0.22 + 0.4 * r.nextDouble()),
  );
  final r1 = unit * (0.30 + 0.16 * r.nextDouble()) * spec.scale;
  canvas.drawCircle(
    c1,
    r1,
    ui.Paint()..color = spec.secondary.withValues(alpha: 0.90 * spec.opacity),
  );

  final arcRect = Rect.fromCenter(
    center: Offset(
      size.width * (0.2 + 0.6 * r.nextDouble()),
      size.height * (0.45 + 0.35 * r.nextDouble()),
    ),
    width: unit * 0.78 * spec.scale,
    height: unit * 0.78 * spec.scale,
  );
  canvas.drawArc(
    arcRect,
    rot,
    math.pi * (0.65 + 0.55 * r.nextDouble()),
    true,
    ui.Paint()..color = t.withValues(alpha: 0.78 * spec.opacity),
  );

  canvas.save();
  canvas.translate(
    size.width * (0.3 + 0.4 * r.nextDouble()),
    size.height * (0.3 + 0.4 * r.nextDouble()),
  );
  canvas.rotate(rot);
  final pillW = unit * 0.68 * spec.scale;
  final pillH = unit * 0.16 * spec.scale;
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: pillW, height: pillH),
      Radius.circular(pillH / 2),
    ),
    ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = math.max(2.0, unit / 140)
      ..color = kNothingWhite.withValues(alpha: 0.72 * spec.opacity),
  );
  canvas.restore();
}

void _paintOrbital(ui.Canvas canvas, Size size, WallSpec spec) {
  canvas.drawRect(Offset.zero & size, ui.Paint()..color = kNothingBlack);
  final r = math.Random(spec.seed ^ 0x3B9A);
  final unit = size.shortestSide;
  final centre = Offset(
    size.width * (0.32 + 0.36 * r.nextDouble()),
    size.height * (0.30 + 0.36 * r.nextDouble()),
  );
  final glowRadius = unit * (0.55 + 0.25 * spec.scale);
  canvas.drawRect(
    Offset.zero & size,
    ui.Paint()
      ..shader = ui.Gradient.radial(
        centre,
        glowRadius,
        [
          spec.primary.withValues(alpha: 0.85 * spec.opacity),
          spec.secondary.withValues(
            alpha: (0.28 + 0.30 * spec.blur) * spec.opacity,
          ),
          spec.primary.withValues(alpha: 0),
        ],
        const [0.0, 0.55, 1.0],
      ),
  );
  final rings = (9 * spec.scale).round().clamp(5, 18);
  final t = spec.tertiary;
  for (var i = 1; i <= rings; i++) {
    final rad = unit * (0.14 + 0.08 * i) * spec.scale;
    final drift = Offset(
      (r.nextDouble() - 0.5) * unit * 0.05,
      (r.nextDouble() - 0.5) * unit * 0.05,
    );
    final col = (t != null && i == (rings ~/ 2)) ? t : spec.secondary;
    canvas.drawCircle(
      centre + drift,
      rad,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, unit / (i % 3 == 0 ? 150 : 320))
        ..color = col.withValues(
          alpha: ((0.18 + 0.55 * (1.0 - i / (rings + 1))) * spec.opacity).clamp(
            0.05,
            1.0,
          ),
        ),
    );
  }
}

/// A linear gradient through the centre, along [angleDeg], edge to edge.
void _linearFill(
  ui.Canvas canvas,
  Size size,
  double angleDeg,
  List<Color> colours,
) {
  final rad = angleDeg * math.pi / 180;
  final dir = Offset(math.cos(rad), math.sin(rad));
  final len = size.width * dir.dx.abs() + size.height * dir.dy.abs();
  final centre = size.center(Offset.zero);
  final begin = centre - dir * (len / 2);
  final end = centre + dir * (len / 2);
  canvas.drawRect(
    Offset.zero & size,
    ui.Paint()
      ..shader = ui.Gradient.linear(
        begin,
        end,
        colours,
        colours.length == 3 ? const [0, 0.5, 1] : null,
      ),
  );
}

/// Soft blurred circles at seeded positions, colours taken in turn from [palette].
void _blobs(
  ui.Canvas canvas,
  Size size,
  WallSpec spec,
  List<Color> palette, {
  required int count,
}) {
  final r = math.Random(spec.seed);
  final unit = size.shortestSide;
  final sigma = unit * (0.02 + 0.32 * spec.blur);
  final radius = unit * 0.42 * spec.scale;
  for (var i = 0; i < count; i++) {
    final centre = Offset(
      size.width * (0.15 + 0.7 * r.nextDouble()),
      size.height * (0.1 + 0.8 * r.nextDouble()),
    );
    final rr = radius * (0.7 + 0.6 * r.nextDouble());
    canvas.drawCircle(
      centre,
      rr,
      ui.Paint()
        ..color = palette[i % palette.length].withValues(alpha: spec.opacity)
        ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, sigma),
    );
  }
}

/// Frosted panels: pale translucent pills with a thin light rim. dart:ui cannot
/// blur what is behind a shape, so the frost is the tint, the rim and the grain.
void _panels(ui.Canvas canvas, Size size, WallSpec spec) {
  final r = math.Random(spec.seed + 7);
  final unit = size.shortestSide;
  for (var i = 0; i < 3; i++) {
    final w =
        size.width * (0.5 + 0.3 * r.nextDouble()) * spec.scale.clamp(0.6, 1.4);
    final h =
        size.height *
        (0.05 + 0.05 * r.nextDouble()) *
        spec.scale.clamp(0.6, 1.4);
    final left = (size.width - w) * r.nextDouble();
    final top = (size.height - h) * (0.1 + 0.8 * r.nextDouble());
    final pill = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, w, h),
      Radius.circular(h / 2),
    );
    canvas.drawRRect(
      pill,
      ui.Paint()
        ..color = kNothingWhite.withValues(alpha: 0.10 + 0.16 * spec.opacity),
    );
    canvas.drawRRect(
      pill,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = math.max(1, unit / 300)
        ..color = kNothingWhite.withValues(alpha: 0.35 * spec.opacity),
    );
  }
}

/// Grain: random points with a density per area, so the preview and the full
/// file look alike. Ink is black on light bases and white on dark ones.
void _grain(ui.Canvas canvas, Size size, WallSpec spec) {
  final r = math.Random(spec.seed ^ 0x9E37);
  final count = (size.width * size.height * spec.grain * 0.035).round().clamp(
    0,
    150000,
  );
  final points = Float32List(count * 2);
  for (var i = 0; i < count * 2; i += 2) {
    points[i] = r.nextDouble() * size.width;
    points[i + 1] = r.nextDouble() * size.height;
  }
  final ink = spec.primary.computeLuminance() > 0.4
      ? kNothingBlack
      : kNothingWhite;
  canvas.drawRawPoints(
    ui.PointMode.points,
    points,
    ui.Paint()
      ..color = ink.withValues(alpha: 0.08 + 0.16 * spec.grain)
      ..strokeWidth = math.max(1, size.shortestSide / 400),
  );
}

/// Geometric looks share density, accent strength and a repeatable seed.
void _paintGeometry(Canvas canvas, Size size, WallSpec spec) {
  final rect = Offset.zero & size;
  canvas.drawRect(rect, Paint()..color = spec.primary);
  if (size.isEmpty) return;
  final random = math.Random(spec.seed);
  final center = Offset(
    size.width * (0.25 + 0.5 * random.nextDouble()),
    size.height * (0.32 + 0.38 * random.nextDouble()),
  );
  final step = size.shortestSide / (8 + 16 * (spec.scale - 0.5) / 1.5);
  final glowRadius = size.shortestSide * 0.9;
  canvas.drawRect(
    rect,
    Paint()
      ..shader = ui.Gradient.radial(center, glowRadius, [
        spec.secondary.withValues(alpha: spec.blur * spec.opacity * 0.48),
        spec.secondary.withValues(alpha: 0),
      ]),
  );
  final palette = [spec.secondary, ?spec.tertiary, ?spec.quaternary];
  final paint = Paint()..strokeWidth = (step * 0.10).clamp(0.65, 16);
  switch (spec.style) {
    case WallStyle.concentric:
      paint.style = PaintingStyle.stroke;
      final reach = math.sqrt(
        size.width * size.width + size.height * size.height,
      );
      for (var index = 1; index * step < reach; index++) {
        paint.color = palette[(index - 1) % palette.length].withValues(
          alpha: spec.opacity * (index % 4 == 0 ? 0.72 : 0.35),
        );
        canvas.drawCircle(center, index * step, paint);
      }
    case WallStyle.grid:
      final xStart = center.dx % step;
      final yStart = center.dy % step;
      for (var index = 0; xStart + index * step < size.width; index++) {
        final x = xStart + index * step;
        paint.color = palette[index % palette.length].withValues(
          alpha: spec.opacity * (index % 4 == 0 ? 0.60 : 0.24),
        );
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
      }
      for (var index = 0; yStart + index * step < size.height; index++) {
        final y = yStart + index * step;
        paint.color = palette[index % palette.length].withValues(
          alpha: spec.opacity * (index % 4 == 0 ? 0.60 : 0.24),
        );
        canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      }
    case WallStyle.dotWave:
      final phase = random.nextDouble() * math.pi * 2;
      for (var y = step / 2; y < size.height; y += step) {
        for (var x = step / 2; x < size.width; x += step) {
          final wave =
              (math.sin(
                    x / size.width * math.pi * 3 +
                        y / size.height * math.pi * 5 +
                        phase,
                  ) +
                  1) /
              2;
          paint.color =
              palette[(wave * palette.length).floor().clamp(
                    0,
                    palette.length - 1,
                  )]
                  .withValues(alpha: spec.opacity * (0.14 + wave * 0.74));
          canvas.drawCircle(Offset(x, y), step * (0.08 + wave * 0.18), paint);
        }
      }
    default:
      break;
  }
}

/// Output geometry uses the same proportions for the preview and both exports.
(int, int) wallpaperPixels(Size screen, {required bool highResolution}) {
  final valid =
      screen.width.isFinite &&
      screen.height.isFinite &&
      screen.width > 0 &&
      screen.height > 0;
  final size = valid ? screen : const Size(1080, 2400);
  final longest = size.longestSide;
  final factor = (highResolution ? 3840.0 : math.min(longest, 3840)) / longest;
  return (
    math.max(1, (size.width * factor).round()),
    math.max(1, (size.height * factor).round()),
  );
}

/// Renders [spec] to PNG bytes at [width] x [height] physical pixels. The
/// rasterising runs on the engine, not on the widget build.
Future<Uint8List> renderWallpaperPng(
  WallSpec spec, {
  required int width,
  required int height,
}) async {
  final data = await rasterWallpaper(spec, width: width, height: height);
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

/// Pixels of [spec]: PNG by default for the export, raw RGBA for the pixel tests.
Future<ByteData> rasterWallpaper(
  WallSpec spec, {
  required int width,
  required int height,
  ui.ImageByteFormat format = ui.ImageByteFormat.png,
}) async {
  final rec = ui.PictureRecorder();
  paintWallpaper(
    ui.Canvas(rec),
    Size(width.toDouble(), height.toDouble()),
    spec,
  );
  final picture = rec.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: format);
  picture.dispose();
  image.dispose();
  return data!;
}

/// Paints a [WallSpec] in the preview box.
class WallpaperPainter extends CustomPainter {
  const WallpaperPainter(this.spec);

  final WallSpec spec;

  @override
  void paint(Canvas canvas, Size size) => paintWallpaper(canvas, size, spec);

  @override
  bool shouldRepaint(WallpaperPainter old) => old.spec != spec;
}
