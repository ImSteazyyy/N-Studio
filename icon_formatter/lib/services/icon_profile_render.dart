import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

import 'icon_theme_engine.dart';

enum LocalIconProfile { maps, coloredPlate }

LocalIconProfile? localIconProfile(String package, String title) {
  final p = package.toLowerCase();
  final t = title.trim().toLowerCase();
  if (p == 'com.google.android.apps.maps') return LocalIconProfile.maps;
  if (p.startsWith('com.brave.browser') ||
      t == 'brave' || t == 'myfritz' || t == 'myfritz!') {
    return LocalIconProfile.coloredPlate;
  }
  return null;
}

// Operates on straight RGBA. Ambiguous coloured backgrounds are left intact.
Uint8List? renderLocalProfile(
  Uint8List source, int width, int height, LocalIconProfile profile,
  bool dark, List<int> plate,
) {
  final n = width * height;
  if (width < 8 || height < 8 || source.length != n * 4) return null;
  final out = Uint8List.fromList(source);
  if (profile == LocalIconProfile.maps) {
    for (var i = 0; i < n; i++) {
      final o = i * 4;
      final r = source[o], g = source[o + 1], b = source[o + 2];
      final hi = math.max(r, math.max(g, b));
      final lo = math.min(r, math.min(g, b));
      if (source[o + 3] == 0 || hi < 45) continue;
      // Separate red pin, yellow roads and blue/green ribbon by colour.
      final redPin = r > g * 1.25 && r > b * 1.25;
      final road = r > b * 1.22 && g > b * 1.16;
      final ribbon = b > r * 1.12 || g > r * 1.12;
      final neutralRoad = hi - lo < 22 && lo > 110;
      if (!(redPin || road || ribbon || neutralRoad)) continue;
      final amount = redPin ? 0.06 : (neutralRoad ? 0.16 : 0.10);
      for (var c = 0; c < 3; c++) {
        final v = source[o + c];
        out[o + c] = (dark
            ? v + (255 - v) * amount
            : v * (1 - amount)).round().clamp(0, 255);
      }
    }
    return out;
  }

  // Estimate the background separately on each row to support gradients.
  // Only pixels connected to the outside edge can be replaced.
  final left = List<int>.filled(height, -1);
  final right = List<int>.filled(height, -1);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (source[(y * width + x) * 4 + 3] >= 240) {
        left[y] = (y * width + x) * 4;
        break;
      }
    }
    for (var x = width - 1; x >= 0; x--) {
      if (source[(y * width + x) * 4 + 3] >= 240) {
        right[y] = (y * width + x) * 4;
        break;
      }
    }
  }
  // Sample inside the rim to avoid its lighter antialias and bevel.
  for (var y = 0; y < height; y++) {
    if (left[y] < 0 || right[y] < 0) continue;
    final l = left[y], r = right[y];
    final inset = ((r - l) ~/ 4 * .075).round() * 4;
    if (l + inset < r - inset &&
        source[l + inset + 3] >= 240 && source[r - inset + 3] >= 240) {
      left[y] = l + inset;
      right[y] = r - inset;
    }
  }
  var chromaticRows = 0;
  for (var y = 0; y < height; y++) {
    final o = left[y];
    if (o < 0 || right[y] < 0 || right[y] - o < width * 2) continue;
    final hi = math.max(source[o], math.max(source[o + 1], source[o + 2]));
    final lo = math.min(source[o], math.min(source[o + 1], source[o + 2]));
    if (hi - lo > 45) chromaticRows++;
  }
  if (chromaticRows < height * .35) return null;
  bool matches(int i) {
    final o = i * 4, y = i ~/ width, x = i % width;
    if (source[o + 3] < 240 || left[y] < 0 || right[y] < 0) return false;
    final l = left[y], r = right[y];
    final span = ((r - l) ~/ 4);
    if (span < width * .35) return false;
    final t = (((o - l) ~/ 4) / span).clamp(0.0, 1.0);
    var distance = 0.0;
    for (var c = 0; c < 3; c++) {
      final expected = source[l + c] * (1 - t) + source[r + c] * t;
      final delta = source[o + c] - expected;
      distance += delta * delta;
    }
    return distance < 100 * 100;
  }
  final seen = Uint8List(n);
  final q = Queue<int>();
  for (var y = 0; y < height; y++) {
    for (final o in [left[y], right[y]]) {
      if (o < 0) continue;
      final i = o ~/ 4;
      if (matches(i) && seen[i] == 0) {
        seen[i] = 1;
        q.add(i);
      }
    }
  }
  if (q.isEmpty) return null;
  while (q.isNotEmpty) {
    final i = q.removeFirst(), o = i * 4;
    out[o] = plate[0];
    out[o + 1] = plate[1];
    out[o + 2] = plate[2];
    out[o + 3] = plate[3];
    final x = i % width, y = i ~/ width;
    void add(int j) {
      if (seen[j] == 0 && matches(j)) {
        seen[j] = 1;
        q.add(j);
      }
    }
    if (x > 0) add(i - 1);
    if (x + 1 < width) add(i + 1);
    if (y > 0) add(i - width);
    if (y + 1 < height) add(i + width);
  }
  // Recolour exposed light glyphs on the light plate. Keep dark outlines.
  if (!dark) {
    for (var i = 0; i < n; i++) {
      if (seen[i] != 0) continue;
      final o = i * 4;
      final r = source[o], g = source[o + 1], b = source[o + 2];
      final hi = math.max(r, math.max(g, b));
      final lo = math.min(r, math.min(g, b));
      if (lo > 195 && hi - lo < 35 && source[o + 3] > 128) {
        out[o] = (r * .24).round();
        out[o + 1] = (g * .24).round();
        out[o + 2] = (b * .24).round();
      }
    }
  }
  return out;
}

Future<IconCounterpartPairResult> applyLocalIconProfile(
  IconCounterpartPairResult pair, Uint8List sourcePng,
  LocalIconProfile profile, List<int> darkPlate, List<int> lightPlate,
) async {
  final dec = await decodePngToRgba(sourcePng);
  final dark = renderLocalProfile(dec.rgba, dec.width, dec.height, profile, true, darkPlate);
  final light = renderLocalProfile(dec.rgba, dec.width, dec.height, profile, false, lightPlate);
  // Require visual review for all profile results, including ambiguous plates.
  final qa = IconThemeQaMetrics.fromJson({
    ...pair.qa.toJson(),
    'needsReview': true,
    'uncertainSemantics': true,
    'reviewReason': 'local_profile_visual_review',
    'reviewDetail': 'Verificare il profilo su sfondi chiari e scuri.',
  });
  return IconCounterpartPairResult(
    sourceIsDark: pair.sourceIsDark,
    width: dec.width, height: dec.height, qa: qa,
    darkPng: dark == null ? pair.darkPng : encodeRgbaPng(dec.width, dec.height, dark),
    lightPng: light == null ? pair.lightPng : encodeRgbaPng(dec.width, dec.height, light),
  );
}
