import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

import '../app/models.dart';
import '../app/state.dart';
import '../src/rust/api/engine.dart';

/// Live thumbnail of a preset: the same engine call as the Studio preview
/// (previewBytes, which runs off the UI isolate), on a sample icon drawn in
/// Dart, so no third-party artwork is shipped. One render per distinct look
/// (preset id + values), cached; a tile only asks when it is built, so the
/// strip renders lazily.
final Map<String, Future<Uint8List?>> _thumbCache = {};
Future<Uint8List>? _sample;

/// Sample icon: the app's own logo (assets/branding/preset_sample.png, made by
/// tool/make_preset_sample.py) on a transparent background, so every preset shows
/// what it does to a real, recognisable icon. Falls back to a drawn plate and
/// disc when the asset is missing (host tests without a bundle).
Future<Uint8List> _sampleIcon() => _sample ??= _loadSample();

Future<Uint8List> _loadSample() async {
  try {
    final data = await rootBundle.load('assets/branding/preset_sample.png');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } catch (_) {
    return _drawSample();
  }
}

Future<Uint8List> _drawSample() async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec, const Rect.fromLTWH(0, 0, 256, 256));
  canvas.drawRRect(
    RRect.fromRectAndRadius(const Rect.fromLTWH(36, 36, 184, 184), const Radius.circular(48)),
    Paint()..color = const Color(0xFFE03C31),
  );
  canvas.drawCircle(const Offset(128, 128), 56, Paint()..color = const Color(0xFFFFFFFF));
  final img = await rec.endRecording().toImage(256, 256);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  return data!.buffer.asUint8List();
}

/// PNG of [pr] rendered on the sample icon at 96 px, or null when the engine
/// cannot render it (the tile then shows a neutral placeholder).
Future<Uint8List?> presetThumb(StylePreset pr) {
  // the Lucent look and the procedural params both count: the four built-ins share params
  final key = '${pr.id}|${jsonEncode(pr.values)}';
  return _thumbCache.putIfAbsent(key, () async {
    try {
      final base = AppState.I.settingsFor(StudioMode.preset, presetId: pr.id);
      final s = ProcessSettings(
        size: 96,
        background: base.background,
        placement: base.placement,
        segment: base.segment,
        ai: base.ai,
        effects: base.effects,
        cutCacheDir: base.cutCacheDir,
      );
      final r = await previewBytes(bytes: await _sampleIcon(), settings: s);
      return r.png;
    } catch (_) {
      return null;
    }
  });
}

/// Outline of a look's plate over [box]: the squircle (superellipse exponent
/// 4.25) or the circle (exponent 2), reaching the box edges as the engine draws
/// them. Null for the original shape, which has no plate.
Path? presetPlatePath(Rect box, LucentShape shape) {
  final double n;
  switch (shape) {
    case LucentShape.squircle:
      n = 4.25;
    case LucentShape.circle:
      n = 2;
    default:
      return null;
  }
  final a = box.width / 2, b = box.height / 2, c0 = box.center;
  final path = Path();
  const steps = 240;
  for (var i = 0; i <= steps; i++) {
    final t = 2 * math.pi * i / steps;
    final cs = math.cos(t), sn = math.sin(t);
    // |x|^n + |y|^n = 1 with x = sgn(cos) |cos|^(2/n), y = sgn(sin) |sin|^(2/n)
    final x = cs.sign * math.pow(cs.abs(), 2 / n).toDouble();
    final y = sn.sign * math.pow(sn.abs(), 2 / n).toDouble();
    final pt = Offset(c0.dx + a * x, c0.dy + b * y);
    if (i == 0) {
      path.moveTo(pt.dx, pt.dy);
    } else {
      path.lineTo(pt.dx, pt.dy);
    }
  }
  return path..close();
}

/// Clips a thumbnail to its plate, so every look has the same outline whatever
/// the engine drew around it (the Nothing looks come back as full rectangles).
class _PlateClipper extends CustomClipper<Path> {
  _PlateClipper(this.shape);

  final LucentShape shape;

  @override
  Path getClip(Size size) =>
      presetPlatePath(Offset.zero & size, shape) ??
      (Path()..addRect(Offset.zero & size));

  @override
  bool shouldReclip(covariant _PlateClipper old) => old.shape != shape;
}

/// The thumbnail of a preset; shows a plate while it renders.
class PresetThumb extends StatelessWidget {
  const PresetThumb({super.key, required this.preset});
  final StylePreset preset;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: presetThumb(preset),
      builder: (context, snap) {
        final png = snap.data;
        if (png == null) {
          return const Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)));
        }
        final image = Image.memory(png, fit: BoxFit.contain, gaplessPlayback: true, filterQuality: FilterQuality.medium);
        // a custom plate (Shape Studio) has its own geometry: no clip there
        final shape = preset.lucent?.customShape == null ? preset.lucent?.shape : null;
        if (shape == null) return image;
        return ClipPath(clipper: _PlateClipper(shape), child: image);
      },
    );
  }
}
