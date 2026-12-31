import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/storage.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_glyph_regen_sheet.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/screens/pack/pb_theme_sheet.dart';
import 'package:icon_formatter/services/foreground_store.dart';
import 'package:icon_formatter/services/icon_theme_engine.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

// ---------------------------------------------------------------------------
// Synthetic reproducible fixtures modelling real user-reported icons
// ---------------------------------------------------------------------------

Uint8List _blank(int s) => Uint8List(s * s * 4);

void _drawPlate(Uint8List buf, int s, {required bool dark, int? alphaOverride}) {
  final cx = (s - 1) * 0.5;
  final cy = (s - 1) * 0.5;
  final half = s * 0.5;
  final r = dark ? 20 : 244;
  final g = dark ? 20 : 244;
  final b = dark ? 22 : 246;
  final a = alphaOverride ?? (dark ? kDefaultDarkPlateAlpha : kDefaultLightPlateAlpha);
  for (var y = 0; y < s; y++) {
    final ny = (y - cy).abs() / half;
    for (var x = 0; x < s; x++) {
      final nx = (x - cx).abs() / half;
      final r4 = math.pow(nx * nx * nx * nx + ny * ny * ny * ny, 0.25);
      if (r4 <= 0.92) {
        final edge = r4 > 0.88 ? ((0.92 - r4) / 0.04).clamp(0.0, 1.0) : 1.0;
        final o = (y * s + x) * 4;
        buf[o] = r;
        buf[o + 1] = g;
        buf[o + 2] = b;
        buf[o + 3] = (a * edge).round();
      }
    }
  }
}

void _drawRect(Uint8List buf, int s, double x0, double y0, double x1, double y1, List<int> rgba) {
  for (var y = (y0 * s).floor(); y < (y1 * s).ceil(); y++) {
    if (y < 0 || y >= s) continue;
    for (var x = (x0 * s).floor(); x < (x1 * s).ceil(); x++) {
      if (x < 0 || x >= s) continue;
      final o = (y * s + x) * 4;
      buf[o] = rgba[0];
      buf[o + 1] = rgba[1];
      buf[o + 2] = rgba[2];
      buf[o + 3] = rgba[3];
    }
  }
}

void _drawCircle(Uint8List buf, int s, double cx, double cy, double rad, List<int> rgba) {
  final px = cx * s;
  final py = cy * s;
  final pr = rad * s;
  for (var y = 0; y < s; y++) {
    for (var x = 0; x < s; x++) {
      final d = math.sqrt((x - px) * (x - px) + (y - py) * (y - py));
      if (d <= pr) {
        final o = (y * s + x) * 4;
        buf[o] = rgba[0];
        buf[o + 1] = rgba[1];
        buf[o + 2] = rgba[2];
        buf[o + 3] = rgba[3];
      }
    }
  }
}

/// Neutral white/black glyph on plate (e.g. X / monochrome symbol).
Uint8List _fxNeutralGlyph({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  final fg = dark ? [248, 248, 250, 255] : [18, 18, 20, 255];
  _drawCircle(b, s, 0.5, 0.5, 0.22, fg);
  return b;
}

/// Neutral white->grey vertical gradient glyph.
Uint8List _fxGradientGlyph({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  for (var y = (s * 0.26).round(); y < (s * 0.74).round(); y++) {
    final t = (y - s * 0.26) / (s * 0.48);
    final v = dark ? (252 - 120 * t).round() : (18 + 115 * t).round();
    for (var x = (s * 0.30).round(); x < (s * 0.70).round(); x++) {
      final o = (y * s + x) * 4;
      b[o] = v;
      b[o + 1] = v;
      b[o + 2] = v;
      b[o + 3] = 255;
    }
  }
  return b;
}

/// Calendar icon: realistic thin red "Mon" header + large white "9" with soft antialias.
Uint8List _fxCalendar({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  // Thin red "Mon" bar (high gradient edges like real text)
  _drawRect(b, s, 0.30, 0.25, 0.36, 0.34, [215, 25, 33, 255]);
  _drawRect(b, s, 0.44, 0.25, 0.56, 0.34, [215, 25, 33, 255]);
  _drawRect(b, s, 0.62, 0.25, 0.70, 0.34, [215, 25, 33, 255]);
  // Large white "9" stroke (touching outer plate)
  final fg = dark ? [248, 248, 250, 255] : [18, 18, 20, 255];
  _drawRect(b, s, 0.34, 0.40, 0.66, 0.47, fg);
  _drawRect(b, s, 0.34, 0.40, 0.42, 0.58, fg);
  _drawRect(b, s, 0.58, 0.40, 0.66, 0.74, fg);
  _drawRect(b, s, 0.34, 0.52, 0.66, 0.59, fg);
  _drawRect(b, s, 0.34, 0.67, 0.66, 0.74, fg);
  return b;
}

/// Bitwarden style: deep blue shield #175DDC + enclosed white half + 2px soft antialias rim.
Uint8List _fxBitwarden({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  // Soft 2px outer antialias halo simulating lucent.rs real render
  _drawRect(b, s, 0.24, 0.22, 0.76, 0.78, [23, 93, 220, 128]);
  _drawRect(b, s, 0.27, 0.25, 0.73, 0.75, [23, 93, 220, 255]);
  _drawRect(b, s, 0.36, 0.34, 0.50, 0.64, [252, 252, 254, 255]);
  return b;
}

/// Canva style: cyan-to-purple gradient circle + enclosed white "C" + soft antialias halo.
Uint8List _fxCanva({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  final cx = (s - 1) * 0.5;
  final cy = (s - 1) * 0.5;
  for (var y = 0; y < s; y++) {
    for (var x = 0; x < s; x++) {
      final d = math.sqrt((x - cx) * (x - cx) + (y - cy) * (y - cy)) / s;
      if (d <= 0.30) {
        final t = ((x + y) / (2.0 * s)).clamp(0.0, 1.0);
        final r = (0 * (1 - t) + 125 * t).round();
        final g = (196 * (1 - t) + 42 * t).round();
        final bl = (204 * (1 - t) + 232 * t).round();
        final a = d > 0.27 ? ((0.30 - d) / 0.03 * 255).round().clamp(0, 255) : 255;
        final o = (y * s + x) * 4;
        b[o] = r;
        b[o + 1] = g;
        b[o + 2] = bl;
        b[o + 3] = a;
      }
    }
  }
  _drawCircle(b, s, 0.50, 0.50, 0.12, [252, 252, 254, 255]);
  _drawCircle(b, s, 0.53, 0.50, 0.07, [62, 118, 218, 255]);
  return b;
}

/// Brave style: vibrant orange #FB542B lion + enclosed white muzzle + dark eyes + soft halo.
Uint8List _fxBrave({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawCircle(b, s, 0.50, 0.50, 0.31, [251, 84, 43, 130]);
  _drawCircle(b, s, 0.50, 0.50, 0.28, [251, 84, 43, 255]);
  _drawCircle(b, s, 0.50, 0.53, 0.14, [252, 252, 254, 255]);
  _drawCircle(b, s, 0.45, 0.49, 0.03, [32, 32, 38, 255]);
  _drawCircle(b, s, 0.55, 0.49, 0.03, [32, 32, 38, 255]);
  return b;
}

/// Alexa style: cyan ring #00CAFF + deep blue interior #0076B6.
Uint8List _fxAlexa({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawCircle(b, s, 0.50, 0.50, 0.29, [0, 202, 255, 255]);
  _drawCircle(b, s, 0.50, 0.50, 0.20, [0, 118, 182, 255]);
  return b;
}

/// Amazon Shopping style: cardboard brown box #C68B59 + dark tape #232F3E + orange smile #FF9900.
Uint8List _fxAmazon({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawRect(b, s, 0.24, 0.24, 0.76, 0.76, [198, 139, 89, 255]);
  _drawRect(b, s, 0.44, 0.24, 0.56, 0.46, [35, 47, 62, 255]);
  _drawRect(b, s, 0.32, 0.58, 0.68, 0.66, [255, 153, 0, 255]);
  return b;
}

/// Fiverr style: emerald green #1DBF73 disc + enclosed white "fi".
Uint8List _fxFiverr({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawCircle(b, s, 0.50, 0.50, 0.28, [29, 191, 115, 255]);
  _drawRect(b, s, 0.42, 0.38, 0.48, 0.62, [252, 252, 254, 255]);
  _drawRect(b, s, 0.54, 0.44, 0.59, 0.62, [252, 252, 254, 255]);
  return b;
}

/// VLC cone with exposed white stripes reaching the outer edge (tests real invisible_details on light plate).
Uint8List _fxVlcExposedStripes({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawRect(b, s, 0.26, 0.26, 0.74, 0.38, [255, 136, 0, 255]);
  _drawRect(b, s, 0.26, 0.38, 0.74, 0.54, [248, 248, 250, 255]); // exposed white band
  _drawRect(b, s, 0.26, 0.54, 0.74, 0.74, [255, 136, 0, 255]);
  return b;
}

/// Wordmark: wide neutral lettering on plate.
Uint8List _fxWordmark({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  final fg = dark ? [246, 246, 248, 255] : [20, 20, 22, 255];
  for (var i = 0; i < 6; i++) {
    final x0 = 0.19 + i * 0.105;
    _drawRect(b, s, x0, 0.44, x0 + 0.065, 0.56, fg);
  }
  return b;
}

/// YouTube / YT Music style: red rounded rectangle with ENCLOSED white play triangle.
Uint8List _fxYouTube({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawRect(b, s, 0.22, 0.30, 0.78, 0.70, [229, 25, 25, 255]);
  // Enclosed white play triangle inside red body
  for (var y = (0.39 * s).floor(); y <= (0.61 * s).ceil(); y++) {
    final dy = ((y / s) - 0.50).abs();
    final maxX = 0.62 - dy * 1.4;
    for (var x = (0.43 * s).floor(); x <= (maxX * s).floor(); x++) {
      final o = (y * s + x) * 4;
      b[o] = 255;
      b[o + 1] = 255;
      b[o + 2] = 255;
      b[o + 3] = 255;
    }
  }
  return b;
}

/// Reddit / mascot style: orange circle + enclosed white mascot head + dark eyes.
Uint8List _fxRedditMascot({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawCircle(b, s, 0.50, 0.50, 0.29, [255, 69, 0, 255]);
  _drawCircle(b, s, 0.50, 0.53, 0.16, [252, 252, 254, 255]); // enclosed white face
  _drawCircle(b, s, 0.44, 0.51, 0.035, [255, 69, 0, 255]); // eye L
  _drawCircle(b, s, 0.56, 0.51, 0.035, [255, 69, 0, 255]); // eye R
  return b;
}

/// KFC / Brawl Stars / Brave / HoYoLAB style: rich multi-hue mascot with white highlights & dark outlines.
Uint8List _fxRichMascot({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawCircle(b, s, 0.50, 0.50, 0.28, [208, 32, 42, 255]);
  // Face with skin gradient + white hair + dark eyes
  for (var y = (0.30 * s).floor(); y < (0.70 * s).floor(); y++) {
    for (var x = (0.30 * s).floor(); x < (0.70 * s).floor(); x++) {
      final dx = (x / s) - 0.50;
      final dy = (y / s) - 0.50;
      if (dx * dx + dy * dy <= 0.18 * 0.18) {
        final o = (y * s + x) * 4;
        final shade = ((dx + 0.2) * 140).round().clamp(-30, 30);
        b[o] = (238 + shade).clamp(0, 255);
        b[o + 1] = (190 + shade).clamp(0, 255);
        b[o + 2] = (156 + shade).clamp(0, 255);
        b[o + 3] = 255;
      }
    }
  }
  _drawRect(b, s, 0.36, 0.32, 0.64, 0.40, [250, 250, 252, 255]); // white hat/hair
  _drawCircle(b, s, 0.44, 0.50, 0.03, [20, 20, 24, 255]); // dark eye
  _drawCircle(b, s, 0.56, 0.50, 0.03, [20, 20, 24, 255]); // dark eye
  _drawRect(b, s, 0.42, 0.60, 0.58, 0.64, [248, 248, 250, 255]); // white collar
  return b;
}

/// McDonald's style: red tile badge with bright golden yellow arches (identity yellow must NOT darken).
Uint8List _fxMcDonalds({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawRect(b, s, 0.22, 0.22, 0.78, 0.78, [218, 41, 28, 255]);
  // Bright McDonald's yellow #FFC72C arches
  _drawRect(b, s, 0.30, 0.34, 0.39, 0.68, [255, 199, 44, 255]);
  _drawRect(b, s, 0.46, 0.34, 0.54, 0.68, [255, 199, 44, 255]);
  _drawRect(b, s, 0.61, 0.34, 0.70, 0.68, [255, 199, 44, 255]);
  _drawRect(b, s, 0.30, 0.34, 0.70, 0.42, [255, 199, 44, 255]);
  return b;
}

/// Kick / Fiverr style: bright neon green glyph directly on neutral plate
/// (on light plate 0xCC, neon green #53FC18 has contrast ~1.5:1 -> MUST NOT darken silently,
/// MUST go to Needs Review with low_contrast!).
Uint8List _fxKickGreen({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawRect(b, s, 0.28, 0.26, 0.44, 0.74, [83, 252, 24, 255]);
  _drawRect(b, s, 0.44, 0.42, 0.70, 0.58, [83, 252, 24, 255]);
  _drawRect(b, s, 0.54, 0.26, 0.70, 0.42, [83, 252, 24, 255]);
  _drawRect(b, s, 0.54, 0.58, 0.70, 0.74, [83, 252, 24, 255]);
  return b;
}

/// Drive style: 3 rich colours on neutral plate (deep green, amber, blue).
Uint8List _fxDrive({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawRect(b, s, 0.26, 0.28, 0.50, 0.52, [22, 140, 74, 255]);
  _drawRect(b, s, 0.50, 0.28, 0.74, 0.52, [216, 152, 12, 255]);
  _drawRect(b, s, 0.26, 0.52, 0.74, 0.72, [34, 110, 224, 255]);
  return b;
}

/// Krylo style: blue shield with enclosed white center mark.
Uint8List _fxKrylo({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawRect(b, s, 0.26, 0.24, 0.74, 0.74, [24, 108, 224, 255]);
  _drawRect(b, s, 0.42, 0.36, 0.58, 0.62, [252, 252, 254, 255]);
  return b;
}

/// Pale multi-pastel icon (pale yellow + pale mint + pale sky directly on light plate -> Needs Review).
Uint8List _fxPaleDetails({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  _drawRect(b, s, 0.24, 0.26, 0.76, 0.42, [252, 232, 130, 255]); // pale yellow
  _drawRect(b, s, 0.24, 0.44, 0.50, 0.74, [190, 235, 220, 255]); // pale mint
  _drawRect(b, s, 0.50, 0.44, 0.76, 0.74, [198, 220, 245, 255]); // pale sky
  return b;
}

/// Full-image game artwork (Genshin Impact / Honkai: Star Rail style):
/// rich full-bleed anime/illustrated scene filling the rounded plate mask edge-to-edge.
Uint8List _fxFullImageGame({int s = 96, int seed = 0}) {
  final b = _blank(s);
  final cx = (s - 1) * 0.5;
  final cy = (s - 1) * 0.5;
  final half = s * 0.5;
  for (var y = 0; y < s; y++) {
    final ny = (y - cy).abs() / half;
    for (var x = 0; x < s; x++) {
      final nx = (x - cx).abs() / half;
      final r4 = math.pow(nx * nx * nx * nx + ny * ny * ny * ny, 0.25);
      if (r4 > 0.92) continue;
      final o = (y * s + x) * 4;
      final u = x / s;
      final v = y / s;
      // Rich sky/purple/gold background + warm anime face + crisp white hair highlights
      int r = (40 + 140 * u + (seed * 35) % 80).round().clamp(0, 255);
      int g = (55 + 110 * (1 - v)).round().clamp(0, 255);
      int bl = (160 + 80 * v).round().clamp(0, 255);
      if ((u - 0.5).abs() < 0.22 && (v - 0.52).abs() < 0.24) {
        // Warm skin tone
        r = (242 - ((u - 0.5) * 60).abs().round()).clamp(0, 255);
        g = (202 - ((v - 0.52) * 50).abs().round()).clamp(0, 255);
        bl = 178;
      }
      if (v < 0.36 && (u - 0.5).abs() < 0.30 && ((x + y) % 5 != 0)) {
        // White/silver hair strands with texture
        r = 242;
        g = 240;
        bl = 248;
      }
      if (((x - (0.43 * s)).abs() < 3 && (y - (0.50 * s)).abs() < 3) ||
          ((x - (0.57 * s)).abs() < 3 && (y - (0.50 * s)).abs() < 3)) {
        r = 25;
        g = 35;
        bl = 90;
      }
      final edge = r4 > 0.88 ? ((0.92 - r4) / 0.04).clamp(0.0, 1.0) : 1.0;
      b[o] = r;
      b[o + 1] = g;
      b[o + 2] = bl;
      b[o + 3] = (255 * edge).round();
    }
  }
  return b;
}

/// Real transparent PNG (Femme Soule style) with soft semi-transparent edges.
Uint8List _fxTransparentSubject({int s = 96}) {
  final b = _blank(s);
  final cx = (s - 1) * 0.5;
  final cy = (s - 1) * 0.5;
  for (var y = 0; y < s; y++) {
    for (var x = 0; x < s; x++) {
      final dx = (x - cx) / (s * 0.22);
      final dy = (y - cy) / (s * 0.32);
      final d = math.sqrt(dx * dx + dy * dy);
      if (d < 1.15) {
        final a = d <= 0.85 ? 255 : ((1.15 - d) / 0.30 * 255).round().clamp(0, 255);
        final o = (y * s + x) * 4;
        if (y < cy) {
          b[o] = 225;
          b[o + 1] = 85;
          b[o + 2] = 128;
        } else {
          b[o] = 244;
          b[o + 1] = 244;
          b[o + 2] = 246;
        }
        b[o + 3] = a;
      }
    }
  }
  return b;
}

/// Solid chromatic pre-plated tile (no neutral plate).
Uint8List _fxPrePlatedBlue({int s = 96}) {
  final b = _blank(s);
  final cx = (s - 1) * 0.5;
  final cy = (s - 1) * 0.5;
  final half = s * 0.5;
  for (var y = 0; y < s; y++) {
    final ny = (y - cy).abs() / half;
    for (var x = 0; x < s; x++) {
      final nx = (x - cx).abs() / half;
      final r4 = math.pow(nx * nx * nx * nx + ny * ny * ny * ny, 0.25);
      if (r4 <= 0.92) {
        final o = (y * s + x) * 4;
        b[o] = 28;
        b[o + 1] = 112;
        b[o + 2] = 214;
        b[o + 3] = 255;
      }
    }
  }
  _drawCircle(b, s, 0.5, 0.5, 0.20, [252, 252, 254, 255]);
  return b;
}

/// Maps-like multi-colour tile with dark shadows and no neutral plate.
Uint8List _fxMapsMulticolour({int s = 96}) {
  final b = _blank(s);
  final cx = (s - 1) * 0.5;
  final cy = (s - 1) * 0.5;
  final half = s * 0.5;
  for (var y = 0; y < s; y++) {
    final ny = (y - cy).abs() / half;
    for (var x = 0; x < s; x++) {
      final nx = (x - cx).abs() / half;
      final r4 = math.pow(nx * nx * nx * nx + ny * ny * ny * ny, 0.25);
      if (r4 > 0.90) continue;
      final o = (y * s + x) * 4;
      if (x < s ~/ 2 && y < s ~/ 2) {
        b[o] = 52;
        b[o + 1] = 168;
        b[o + 2] = 83;
      } else if (x >= s ~/ 2 && y < s ~/ 2) {
        b[o] = 66;
        b[o + 1] = 133;
        b[o + 2] = 244;
      } else if (x < s ~/ 2) {
        b[o] = 251;
        b[o + 1] = 188;
        b[o + 2] = 5;
      } else {
        b[o] = 234;
        b[o + 1] = 67;
        b[o + 2] = 53;
      }
      b[o + 3] = 255;
    }
  }
  // Small dark grey road shadow that previously fooled polarity detection
  _drawRect(b, s, 0.46, 0.20, 0.54, 0.80, [48, 48, 52, 255]);
  return b;
}

/// 3BMeteo / Adobe Firefly style: vivid chromatic icon with semi-transparent
/// internal grey shadows/metallic details (previously falsely flagged as "Dettagli interni invertiti 100%").
Uint8List _fx3BMeteoOrFirefly({int s = 96, bool dark = true, bool firefly = false}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  final primary = firefly ? [232, 48, 34, 255] : [24, 118, 210, 255];
  final accent = firefly ? [255, 168, 22, 255] : [250, 180, 20, 255];
  _drawRect(b, s, 0.22, 0.24, 0.78, 0.76, primary);
  _drawCircle(b, s, 0.38, 0.42, 0.12, accent);
  // Enclosed semi-transparent grey cloud/shadow + metallic grey detail (alpha 160 & 255)
  _drawRect(b, s, 0.40, 0.48, 0.68, 0.64, [130, 132, 136, 160]);
  _drawRect(b, s, 0.46, 0.54, 0.62, 0.60, [195, 198, 202, 255]);
  // Minor edge metallic grey shadow touching 1 side (< 15% of exposed mass)
  _drawRect(b, s, 0.22, 0.72, 0.34, 0.76, [110, 112, 116, 255]);
  return b;
}

/// Neutral white->grey gradient glyph WITH dark internal shadow stroke (tests that dark
/// shadow stays dark on light plate instead of becoming a pale washed-out patch).
Uint8List _fxNeutralWithDarkShadow({int s = 96, bool dark = true}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: dark);
  // Main white -> medium-light grey gradient
  for (var y = (s * 0.24).round(); y < (s * 0.64).round(); y++) {
    final t = (y - s * 0.24) / (s * 0.40);
    final v = (250 - 90 * t).round();
    for (var x = (s * 0.28).round(); x < (s * 0.72).round(); x++) {
      final o = (y * s + x) * 4;
      b[o] = v;
      b[o + 1] = v;
      b[o + 2] = v;
      b[o + 3] = 255;
    }
  }
  // Dark grey drop shadow below (L ~ 0.28)
  _drawRect(b, s, 0.28, 0.64, 0.72, 0.74, [52, 52, 56, 255]);
  return b;
}

/// Plated/shrunk version of a full-image game (simulates pack PNG that already has a dark plate around it).
Uint8List _fxPlatedShrunkGame({int s = 96}) {
  final b = _blank(s);
  _drawPlate(b, s, dark: true);
  final full = _fxFullImageGame(s: s, seed: 1);
  // Place shrunk 56x56 copy inside center of the dark plate
  for (var y = 20; y < 76; y++) {
    for (var x = 20; x < 76; x++) {
      final sx = ((x - 20) * s / 56).floor().clamp(0, s - 1);
      final sy = ((y - 20) * s / 56).floor().clamp(0, s - 1);
      final so = (sy * s + sx) * 4;
      final doff = (y * s + x) * 4;
      b[doff] = full[so];
      b[doff + 1] = full[so + 1];
      b[doff + 2] = full[so + 2];
      b[doff + 3] = 255;
    }
  }
  return b;
}

double _lumPx(Uint8List rgba, int s, int x, int y) {
  final o = (y * s + x) * 4;
  return (0.2126 * rgba[o] + 0.7152 * rgba[o + 1] + 0.0722 * rgba[o + 2]) / 255.0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Semantic OKLab/OKLCh engine v2', () {
    test('full-image game artwork (Genshin/Honkai) stays 100% identical', () {
      final genshin = _fxFullImageGame(seed: 0);
      final honkai = _fxFullImageGame(seed: 2);
      for (final img in [genshin, honkai]) {
        final res = generateCounterpartRgba(
          rgba: img,
          width: 96,
          height: 96,
          targetDark: false,
          packSourceIsDarkHint: true,
        );
        expect(res.qa.semanticClass, IconSemanticClass.fullImageArtwork);
        expect(res.qa.appliedMode, IconThemeTransformMode.fullImageShapeOnly);
        expect(res.qa.needsReview, isFalse);
        expect(res.rgba, equals(img));
      }
    });

    test('YouTube, Reddit, KFC mascot & Krylo preserve enclosed whites and details (plateOnly)', () {
      for (final img in [_fxYouTube(), _fxRedditMascot(), _fxRichMascot(), _fxKrylo()]) {
        final res = generateCounterpartRgba(
          rgba: img,
          width: 96,
          height: 96,
          targetDark: false,
        );
        expect(res.qa.appliedMode, IconThemeTransformMode.plateOnly);
        expect(res.qa.internalNeutralInvertedRatio, equals(0.0));
        // Plate changed to light 0xCC
        expect(res.rgba[(12 * 96 + 48) * 4], greaterThan(220));
        expect(res.rgba[(12 * 96 + 48) * 4 + 3], closeTo(kDefaultLightPlateAlpha, 4));
      }
      // YouTube white triangle center pixel (48, 48) stays pure white, never turns black
      final yt = generateCounterpartRgba(
        rgba: _fxYouTube(),
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(_lumPx(yt.rgba, 96, 48, 48), greaterThan(0.95));

      // Reddit white face center (48, 52) stays pure white
      final rd = generateCounterpartRgba(
        rgba: _fxRedditMascot(),
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(_lumPx(rd.rgba, 96, 48, 52), greaterThan(0.95));
    });

    test('McDonald\'s yellow & Drive colours preserve hue and stay vivid on light plate', () {
      final mcIn = _fxMcDonalds();
      final mc = generateCounterpartRgba(
        rgba: mcIn,
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(mc.qa.appliedMode, IconThemeTransformMode.plateOnly);
      expect(mc.qa.chromaticHueDeltaDeg, lessThan(4.0));
      expect(mc.qa.chromaticChromaDelta, lessThan(1e-5));
      expect(mc.qa.needsReview, isFalse);

      final drv = generateCounterpartRgba(
        rgba: _fxDrive(),
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(drv.qa.appliedMode, IconThemeTransformMode.plateOnly);
      expect(drv.qa.chromaticHueDeltaDeg, lessThan(4.0));
      expect(drv.qa.needsReview, isFalse);
      expect(drv.qa.contrastRatio, greaterThan(2.5));
    });

    test('Real-world readable chromatic icons (Bitwarden, Canva, Brave, Alexa, Amazon, Fiverr) pass as Safe Ready', () {
      final readableCases = <(String, Uint8List)>[
        ('Bitwarden', _fxBitwarden()),
        ('Canva', _fxCanva()),
        ('Brave', _fxBrave()),
        ('Alexa', _fxAlexa()),
        ('Amazon', _fxAmazon()),
        ('Fiverr', _fxFiverr()),
      ];
      for (final (name, img) in readableCases) {
        final res = generateCounterpartRgba(
          rgba: img,
          width: 96,
          height: 96,
          targetDark: false,
        );
        expect(res.qa.appliedMode, IconThemeTransformMode.plateOnly, reason: name);
        expect(res.qa.needsReview, isFalse, reason: '$name got ${res.qa.reviewReason} ${res.qa.reviewDetail}');
        expect(res.qa.perceptualSeparation, greaterThanOrEqualTo(kQaChromaticMinPerceptualDelta), reason: name);
      }
    });

    test('Kick neon green gently darkens preserving hue while white-on-light plateOnly stays flagged', () {
      final kick = generateCounterpartRgba(
        rgba: _fxKickGreen(),
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(kick.qa.chromaticLightnessDelta, greaterThan(0.01));
      expect(kick.qa.chromaticHueDeltaDeg, lessThan(4.0));
      expect(kick.qa.contrastRatio, greaterThanOrEqualTo(1.5));

      // Pale pastel details are gently darkened for readability on light plate.
      final pale = generateCounterpartRgba(
        rgba: _fxPaleDetails(),
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(pale.qa.chromaticHueDeltaDeg, lessThan(4.0));
      expect(pale.qa.chromaticLightnessDelta, greaterThan(0.01));

      // Forced plateOnly on exposed white glyph MUST flag invisible_details (never Safe Ready!).
      final whiteForced = generateCounterpartRgba(
        rgba: _fxNeutralGlyph(dark: true),
        width: 96,
        height: 96,
        targetDark: false,
        modeOverride: IconThemeTransformMode.plateOnly,
      );
      expect(whiteForced.qa.needsReview, isTrue);
      expect(whiteForced.qa.reviewReason, anyOf('invisible_details', 'low_contrast'));
    });

    test('neutral glyph, monotonic gradient, wordmark & Calendar invert cleanly with high contrast', () {
      final white = generateCounterpartRgba(
        rgba: _fxNeutralGlyph(dark: true),
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(white.qa.semanticClass, IconSemanticClass.neutralGlyphOnPlate);
      expect(white.qa.appliedMode, IconThemeTransformMode.invertNeutralGlyph);
      expect(_lumPx(white.rgba, 96, 48, 48), lessThan(0.12));
      expect(white.qa.contrastRatio, greaterThan(6.0));
      expect(white.qa.needsReview, isFalse);

      final grad = generateCounterpartRgba(
        rgba: _fxGradientGlyph(dark: true),
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(grad.qa.appliedMode, IconThemeTransformMode.invertNeutralGlyph);
      final topL = _lumPx(grad.rgba, 96, 48, 28);
      final midL = _lumPx(grad.rgba, 96, 48, 48);
      final botL = _lumPx(grad.rgba, 96, 48, 68);
      expect(topL, lessThan(midL));
      expect(midL, lessThan(botL));

      final cal = generateCounterpartRgba(
        rgba: _fxCalendar(dark: true),
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(cal.qa.appliedMode, IconThemeTransformMode.invertNeutralGlyph);
      expect(cal.qa.needsReview, isFalse);
      // Red "Mon" header stays red; white "9" strokes turn dark
      final ro = (28 * 96 + 48) * 4;
      expect(cal.rgba[ro], greaterThan(180));
      expect(cal.rgba[ro + 1], lessThan(60));
      expect(_lumPx(cal.rgba, 96, 60, 56), lessThan(0.15));

      final wm = generateCounterpartRgba(
        rgba: _fxWordmark(dark: true),
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(wm.qa.semanticClass, IconSemanticClass.wordmark);
      expect(wm.qa.appliedMode, IconThemeTransformMode.invertNeutralGlyph);
      expect(wm.qa.needsReview, isFalse);
    });

    test('real transparent subject (Femme Soule) & pre-plated tile stay intact', () {
      final fsIn = _fxTransparentSubject();
      final fs = generateCounterpartRgba(
        rgba: fsIn,
        width: 96,
        height: 96,
        targetDark: false,
        packSourceIsDarkHint: true,
      );
      expect(fs.qa.semanticClass, IconSemanticClass.realTransparent);
      expect(fs.qa.appliedMode, IconThemeTransformMode.keepOriginal);
      expect(fs.rgba, equals(fsIn));

      final preIn = _fxPrePlatedBlue();
      final pre = generateCounterpartRgba(
        rgba: preIn,
        width: 96,
        height: 96,
        targetDark: false,
        packSourceIsDarkHint: true,
      );
      expect(pre.qa.semanticClass, IconSemanticClass.prePlated);
      expect(pre.qa.appliedMode, IconThemeTransformMode.keepOriginal);
      expect(pre.rgba, equals(preIn));
    });

    test('Maps-like icon uses pack polarity hint instead of flipping to Light -> Dark', () {
      final maps = generateCounterpartRgba(
        rgba: _fxMapsMulticolour(),
        width: 96,
        height: 96,
        targetDark: false,
        packSourceIsDarkHint: true,
      );
      expect(maps.qa.sourcePolarity, IconPolarity.dark);
    });

    test('3BMeteo & Adobe Firefly in plateOnly NEVER report Dettagli interni invertiti and preserve internal greys', () {
      for (final img in [
        _fx3BMeteoOrFirefly(firefly: false),
        _fx3BMeteoOrFirefly(firefly: true),
      ]) {
        final res = generateCounterpartRgba(
          rgba: img,
          width: 96,
          height: 96,
          targetDark: false,
        );
        expect(res.qa.appliedMode, IconThemeTransformMode.plateOnly);
        expect(res.qa.internalNeutralInvertedRatio, equals(0.0));
        expect(res.qa.preservedInternalGreyRatio, greaterThan(0.0));
        expect(res.qa.needsReview, isFalse, reason: '${res.qa.reviewReason} ${res.qa.reviewDetail}');
      }
    });

    test('Inverti neutri glifo preserves gradient monotonicity and keeps dark internal shadow dark (no pale blotches)', () {
      final res = generateCounterpartRgba(
        rgba: _fxNeutralWithDarkShadow(),
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(res.qa.appliedMode, IconThemeTransformMode.invertNeutralGlyph);
      expect(res.qa.needsReview, isFalse);
      final topL = _lumPx(res.rgba, 96, 48, 26);
      final midL = _lumPx(res.rgba, 96, 48, 52);
      final shadowL = _lumPx(res.rgba, 96, 48, 68);
      // White -> grey inverted monotonically to black -> dark grey
      expect(topL, lessThan(midL));
      // Dark shadow stays dark (< 0.45), never washed out into pale grey (> 0.60)
      expect(shadowL, lessThan(0.45));
    });

    test('Missing original source on dense illustrated plated icon flags full_image_source_missing honestly', () {
      final res = generateCounterpartRgba(
        rgba: _fxPlatedShrunkGame(),
        width: 96,
        height: 96,
        targetDark: false,
        originalSourceUnavailable: true,
      );
      expect(res.qa.needsReview, isTrue);
      expect(res.qa.reviewReason, 'full_image_source_missing');
    });

    test('extractGlyphRgba skips full-image, keeps transparent, strips neutral plate & detects negligible delta', () {
      final fullExt = extractGlyphRgba(
        rgba: _fxFullImageGame(),
        width: 96,
        height: 96,
      );
      expect(fullExt.isFullImage, isTrue);
      expect(fullExt.glyphPng, isNull);

      final transIn = _fxTransparentSubject();
      final transExt = extractGlyphRgba(rgba: transIn, width: 96, height: 96);
      expect(transExt.isFullImage, isFalse);
      expect(transExt.isAmbiguous, isFalse);
      expect(transExt.glyphRgba, equals(transIn));
      expect(measureRgbaDelta(transIn, 96, 96, transExt.glyphRgba!, 96, 96), equals(0.0));

      final ytExt = extractGlyphRgba(rgba: _fxYouTube(), width: 96, height: 96);
      expect(ytExt.isFullImage, isFalse);
      expect(ytExt.isAmbiguous, isFalse);
      // Outer plate pixel at (12, 48) is stripped to alpha 0
      expect(ytExt.glyphRgba![(12 * 96 + 48) * 4 + 3], equals(0));
      // Inner white play triangle at (48, 48) stays opaque white
      expect(ytExt.glyphRgba![(48 * 96 + 48) * 4 + 3], equals(255));
      expect(ytExt.glyphRgba![(48 * 96 + 48) * 4], equals(255));

      final preExt = extractGlyphRgba(rgba: _fxPrePlatedBlue(), width: 96, height: 96);
      expect(preExt.isAmbiguous, isTrue);
    });

    test('generate comparative contact sheet of real-world cases when PHASE4_CONTACT_SHEET_OUT is set', () {
      final outPath = Platform.environment['PHASE4_CONTACT_SHEET_OUT'];
      if (outPath == null || outPath.isEmpty) return;

      final cases = <(String, Uint8List)>[
        ('Calendar Mon9', _fxCalendar(dark: true)),
        ('Bitwarden', _fxBitwarden(dark: true)),
        ('Canva', _fxCanva(dark: true)),
        ('Brave', _fxBrave(dark: true)),
        ('Alexa', _fxAlexa(dark: true)),
        ('Amazon', _fxAmazon(dark: true)),
        ('Fiverr', _fxFiverr(dark: true)),
        ('YouTube', _fxYouTube(dark: true)),
        ('Reddit', _fxRedditMascot(dark: true)),
        ('KFC/Mascot', _fxRichMascot(dark: true)),
        ('McDonalds', _fxMcDonalds(dark: true)),
        ('Drive', _fxDrive(dark: true)),
        ('Krylo', _fxKrylo(dark: true)),
        ('3BMeteo (Grey)', _fx3BMeteoOrFirefly(firefly: false)),
        ('Firefly (Grey)', _fx3BMeteoOrFirefly(firefly: true)),
        ('Shadow Grad', _fxNeutralWithDarkShadow(dark: true)),
        ('VLC (QA)', _fxVlcExposedStripes(dark: true)),
        ('Kick (QA)', _fxKickGreen(dark: true)),
        ('Gboard (QA)', _fxPaleDetails(dark: true)),
        ('Genshin FI', _fxFullImageGame(seed: 0)),
        ('Honkai FI', _fxFullImageGame(seed: 2)),
        ('Maps', _fxMapsMulticolour()),
        ('Essential', _fxNeutralGlyph(dark: true)),
      ];

      const tile = 96;
      const pad = 10;
      const cols = 4; // Dark Src | New Light (on light bg) | New Light (on dark bg) | QA status bar
      final w = cols * (tile + pad) + pad;
      final h = cases.length * (tile + pad) + pad;
      final canvas = Uint8List(w * h * 4);
      for (var i = 0; i < w * h; i++) {
        canvas[i * 4] = 16;
        canvas[i * 4 + 1] = 16;
        canvas[i * 4 + 2] = 18;
        canvas[i * 4 + 3] = 255;
      }

      void blit(Uint8List src, int ox, int oy, List<int> bg) {
        for (var y = 0; y < tile; y++) {
          for (var x = 0; x < tile; x++) {
            final so = (y * tile + x) * 4;
            final doff = ((oy + y) * w + (ox + x)) * 4;
            final a = src[so + 3] / 255.0;
            canvas[doff] = (src[so] * a + bg[0] * (1 - a)).round();
            canvas[doff + 1] = (src[so + 1] * a + bg[1] * (1 - a)).round();
            canvas[doff + 2] = (src[so + 2] * a + bg[2] * (1 - a)).round();
            canvas[doff + 3] = 255;
          }
        }
      }

      for (var row = 0; row < cases.length; row++) {
        final src = cases[row].$2;
        final res = generateCounterpartRgba(
          rgba: src,
          width: tile,
          height: tile,
          targetDark: false,
          packSourceIsDarkHint: true,
        );
        final oy = pad + row * (tile + pad);
        blit(src, pad, oy, [0, 0, 0]);
        blit(res.rgba, pad + (tile + pad), oy, [242, 242, 244]);
        blit(res.rgba, pad + 2 * (tile + pad), oy, [20, 20, 22]);
        // Column 4: QA colour badge (green=ready, amber=needsReview, white=fullImage)
        final statusBg = res.qa.semanticClass == IconSemanticClass.fullImageArtwork
            ? [235, 235, 240]
            : (res.qa.needsReview ? [230, 155, 25] : [36, 178, 92]);
        for (var y = 34; y < 62; y++) {
          for (var x = 16; x < 80; x++) {
            final doff = ((oy + y) * w + (pad + 3 * (tile + pad) + x)) * 4;
            canvas[doff] = statusBg[0];
            canvas[doff + 1] = statusBg[1];
            canvas[doff + 2] = statusBg[2];
            canvas[doff + 3] = 255;
          }
        }
      }

      final f = File(outPath);
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(encodeRgbaPng(w, h, canvas));
      expect(f.existsSync(), isTrue);
    });
  });

  group('Controller reconciliation, duplicates, per-icon mode, Glyph Regen & UI', () {
    late Directory tmp;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      tmp = await Directory.systemTemp.createTemp('nstudio_theme_v2_');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => tmp.path,
          );
      await AppPaths.init();
    });

    tearDownAll(() async {
      try {
        if (tmp.existsSync()) await tmp.delete(recursive: true);
      } catch (_) {}
    });

    setUp(() {
      final st = AppState.I;
      st.setupDone = true;
      st.appearance.style = UiStyle.nothing;
      st.appearance.themeChoice = ThemeChoice.dark;
      st.appearance.syncLight();
      st.packCorrections.clear();
      st.export.iconThemeMode = IconPackThemeMode.dark;
      st.export.lightDarkIcons = false;
      S.current = stringsFor('it');
    });

    Future<PackBuilderController> makeController() async {
      final c = PackBuilderController();
      c.sanitizeDrawableNameOverride = (s) =>
          s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]+'), '_');
      c.syncCustomPackagesOverride = (_) async {};

      Future<void> addApp({
        required String id,
        required String title,
        required String pkg,
        String act = '.Main',
        required Uint8List? rgba,
        bool excluded = false,
        bool locked = false,
        bool fullBleedTreat = false,
      }) async {
        final orig = PbIcon(
          id: 'app:$id',
          label: title,
          package: pkg,
          activity: act,
        );
        final row = PbRow(orig)..excluded = excluded;
        if (rgba != null) {
          final png = encodeRgbaPng(96, 96, rgba);
          final fp = p.join(tmp.path, '$id.png');
          await File(fp).writeAsBytes(png);
          final g = PbIcon(
            id: locked ? 'custom:$id' : 'gen:$id',
            label: title,
            package: pkg,
            activity: act,
            path: fp,
            bytes: png,
          );
          c.generated.add(g);
          row.generatedId = g.id;
          row.baseGeneratedId = g.id;
          row.auto = MatchState.confident;
          if (locked) {
            row.custom = true;
            row.customLocked = true;
            c.custom[orig.key] = {
              'path': fp,
              'prev': null,
              if (fullBleedTreat) 'treatment': EditTreatment.fullBleed.name,
            };
            AppState.I.packCorrections[orig.key] = {
              'themePair': {'manualLight': true},
            };
          }
        }
        c.originals.add(orig);
        c.rows.add(row);
      }

      await addApp(id: 'yt', title: 'YouTube', pkg: 'com.google.android.youtube', rgba: _fxYouTube());
      await addApp(id: 'kick', title: 'Kick', pkg: 'com.kick.mobile', rgba: _fxKickGreen());
      await addApp(id: 'genshin', title: 'Genshin Impact', pkg: 'com.miHoYo.GenshinImpact', rgba: _fxFullImageGame(seed: 0));
      await addApp(id: 'honkai', title: 'Honkai: Star Rail', pkg: 'com.HoYoverse.hkrpgoversea', rgba: _fxFullImageGame(seed: 2));
      await addApp(id: 'auth1', title: 'Authenticator', pkg: 'com.google.android.apps.authenticator2', act: '.MainA', rgba: _fxNeutralGlyph());
      await addApp(id: 'auth2', title: 'Authenticator', pkg: 'com.azure.authenticator', act: '.MainB', rgba: _fxMcDonalds());
      await addApp(id: 'auth3', title: 'Authenticator', pkg: 'com.entrust.authenticator', act: '.MainC', rgba: _fxCalendar());
      await addApp(id: 'prot', title: 'Protected Custom', pkg: 'com.custom.app', rgba: _fxNeutralGlyph(), locked: true);
      await addApp(id: 'excl', title: 'Excluded App', pkg: 'com.excluded.app', rgba: _fxNeutralGlyph(), excluded: true);
      await addApp(id: 'miss', title: 'Missing Icon App', pkg: 'com.missing.app', rgba: null);

      return c;
    }

    test('counts reconcile strictly, A-Z sorted, full-image preselected, review deselected, duplicates detected', () async {
      final c = await makeController();
      final rep = await c.previewThemeCounterpartsReport(
        includeProtected: false,
        useIsolate: false,
      );

      // Strict mathematical reconciliation: drafts + excluded == totalPackRows
      expect(rep.totalPackRows, equals(10));
      expect(rep.drafts.length + rep.excluded.length, equals(rep.totalPackRows));
      expect(
        rep.readySafe.length + rep.needsReview.length + rep.fullImages.length,
        equals(rep.drafts.length),
      );

      // Full-image games appear in Full-image section and are preselected
      expect(rep.fullImages.map((d) => d.row.original.package),
          containsAll(['com.miHoYo.GenshinImpact', 'com.HoYoverse.hkrpgoversea']));
      expect(rep.fullImages.every((d) => d.selected), isTrue);

      // Kick neon green stays < 2.6:1 even after gentle OKLCh darkening -> honestly flagged in needsReview!
      expect(
        rep.needsReview.map((d) => d.row.original.package),
        contains('com.kick.mobile'),
      );
      expect(rep.needsReview.every((d) => !d.selected), isTrue);

      // Protected custom, excluded pack row and missing icon are all listed with explicit reasons
      expect(rep.excluded.map((e) => e.reason), containsAll([
        ThemeExcludeReason.protectedSkipped,
        ThemeExcludeReason.packExcluded,
        ThemeExcludeReason.missingIcon,
      ]));

      // 3 Authenticator duplicates detected and sorted A-Z
      expect(rep.duplicateNames, contains('authenticator'));
      final names = [for (final d in rep.drafts) c.nameOf(d.row).toLowerCase()];
      final sorted = List<String>.of(names)..sort();
      expect(names, equals(sorted));

      // Apply count matches selectedCount exactly, persists mode & pairs, survives export/import & Undo
      final expectedSel = rep.selectedCount;
      expect(expectedSel, equals(rep.readySafe.length + rep.fullImages.length));

      // User overrides YouTube mode to keepOriginal
      final ytDraft = rep.drafts.firstWhere((d) => d.row.original.package == 'com.google.android.youtube');
      await c.recomputeThemeDraft(ytDraft, IconThemeTransformMode.keepOriginal, useIsolate: false);
      expect(ytDraft.qa.appliedMode, IconThemeTransformMode.keepOriginal);

      final applied = await c.applyThemeCounterpartDrafts(rep.drafts);
      expect(applied, equals(expectedSel));
      expect(c.canUndoThemeCounterparts, isTrue);

      // Protected custom was never touched
      expect(c.hasThemePair(c.rows.firstWhere((r) => r.original.package == 'com.custom.app')), isFalse);

      // Export/import project JSON preserves themeMode and pairs
      final jsonStr = c.encodeProjectJson();
      expect(jsonStr, contains('keepOriginal'));
      expect(jsonStr, contains('themePair'));

      // Undo reverts everything cleanly
      expect(await c.undoLastThemeCounterparts(), isTrue);
      expect(c.themePairsReadyCount, equals(0));
    });

    test('Rigenera glyph respects full-image, negligible delta, protected opt-in & Undo', () async {
      final c = await makeController();
      final store = ForegroundStore(p.join(tmp.path, 'fg_test'));

      // Pre-seed ForegroundStore with identical glyph for auth1 so delta < 1.5% -> Unchanged!
      final auth1Row = c.rows.firstWhere((r) => r.original.package == 'com.google.android.apps.authenticator2');
      final firstExt = extractGlyphRgba(rgba: _fxNeutralGlyph(), width: 96, height: 96);
      await store.save(c.masterKeyOf(auth1Row.original), firstExt.glyphPng!);

      final rep = await c.previewGlyphRegeneration(
        includeProtected: false,
        useIsolate: false,
        storeOverride: store,
      );

      // Strict reconciliation
      expect(rep.drafts.length + rep.skipped.length, equals(rep.totalPackRows));
      // Genshin & Honkai are full-image and NOT cut out / NOT selected
      expect(rep.fullImages.length, equals(2));
      expect(rep.fullImages.every((d) => !d.selected && d.nextGlyphBytes == null), isTrue);
      // auth1 has negligible delta -> Unchanged and NOT preselected
      expect(rep.unchanged.map((d) => d.row.original.package),
          contains('com.google.android.apps.authenticator2'));
      expect(rep.unchanged.every((d) => !d.selected), isTrue);
      // Protected custom is skipped with protectedSkipped
      expect(rep.skipped.any((s) => s.reason == GlyphRegenSkipReason.protectedSkipped), isTrue);

      final applied = await c.applyGlyphRegeneration(rep.drafts, storeOverride: store);
      expect(applied, equals(rep.selectedCount));
      expect(applied, greaterThan(0));
      expect(c.canUndoGlyphRegeneration, isTrue);

      final ytRow = c.rows.firstWhere((r) => r.original.package == 'com.google.android.youtube');
      expect(store.has(c.masterKeyOf(ytRow.original)), isTrue);
      expect(AppState.I.packCorrections[ytRow.original.key]?['glyphMeta'], isNotNull);

      // Undo removes newly created glyph & restores previous metadata
      expect(await c.undoLastGlyphRegeneration(storeOverride: store), isTrue);
      expect(store.has(c.masterKeyOf(ytRow.original)), isFalse);
      expect(store.has(c.masterKeyOf(auth1Row.original)), isTrue);
    });

    test('Full-image games plated in pack are recovered from Android full launcher original via getIconsOverride', () async {
      final c = PackBuilderController();
      c.sanitizeDrawableNameOverride = (s) =>
          s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]+'), '_');
      c.syncCustomPackagesOverride = (_) async {};

      // Pack PNG is already plated/shrunk on a dark plate (would NOT look full-bleed on its own!)
      final platedPng = encodeRgbaPng(96, 96, _fxPlatedShrunkGame());
      final fp = p.join(tmp.path, 'genshin_plated.png');
      await File(fp).writeAsBytes(platedPng);

      final orig = PbIcon(
        id: 'app:com.miHoYo.GenshinImpact',
        label: 'Genshin Impact',
        package: 'com.miHoYo.GenshinImpact',
        activity: '.Main',
      );
      final g = PbIcon(
        id: 'gen:genshin',
        label: 'Genshin Impact',
        package: 'com.miHoYo.GenshinImpact',
        activity: '.Main',
        path: fp,
        bytes: platedPng,
      );
      final row = PbRow(orig)
        ..generatedId = g.id
        ..baseGeneratedId = g.id
        ..auto = MatchState.confident;
      c.originals.add(orig);
      c.generated.add(g);
      c.rows.add(row);

      // Native full launcher icon (`glyphOnly: false`) returns the true full-image artwork!
      final fullOrigPng = encodeRgbaPng(96, 96, _fxFullImageGame(seed: 0));
      c.getIconsOverride = (apps, {int size = 96, bool glyphOnly = false}) async {
        expect(glyphOnly, isFalse);
        return [for (final _ in apps) fullOrigPng];
      };

      final rep = await c.previewThemeCounterpartsReport(
        includeProtected: false,
        useIsolate: false,
      );
      expect(rep.fullImages.length, equals(1));
      expect(rep.fullImages.first.row.original.package, 'com.miHoYo.GenshinImpact');
      expect(rep.fullImages.first.selected, isTrue);
      // Dark and Light pair are identical shape-only artwork (no neutral plate over it)
      expect(rep.fullImages.first.darkBytes, equals(rep.fullImages.first.lightBytes));

      // Also verify Glyph Regen skips full-image recovered from original source
      final store = ForegroundStore(p.join(tmp.path, 'fg_full_test'));
      final gRep = await c.previewGlyphRegeneration(
        includeProtected: false,
        useIsolate: false,
        storeOverride: store,
      );
      expect(gRep.fullImages.length, equals(1));
      expect(gRep.fullImages.first.nextGlyphBytes, isNull);
    });

    testWidgets('PackThemeCounterpartSheet shows 4 tabs, package for 3 Authenticators & reconciled Apply count', (tester) async {
      tester.view.physicalSize = const Size(412, 1320);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final c = await tester.runAsync(makeController);
      final shotKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: shotKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(AppState.I.appearance),
            home: Scaffold(
              body: SafeArea(
                child: PackThemeCounterpartSheet(controller: c!, useIsolate: false),
              ),
            ),
          ),
        ),
      );
      if ((Platform.environment['PHASE4_THEME_SHEET_SHOT'] ?? '').isNotEmpty) {
        await tester.runAsync(() async {
          for (final fam in ['Inter', 'Roboto', 'Ahem', 'FlutterTest']) {
            final f = File('assets/fonts/Inter-Variable.ttf');
            if (f.existsSync()) {
              final bytes = await f.readAsBytes();
              final loader = FontLoader(fam)
                ..addFont(Future.value(ByteData.sublistView(bytes)));
              await loader.load();
            }
          }
        });
      }

      for (var step = 0; step < 250; step++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        if (find.byKey(const ValueKey('theme-reconciled-summary')).evaluate().isNotEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      await tester.pump();

      expect(find.byKey(const ValueKey('theme-reconciled-summary')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-tab-ready')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-tab-review')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-tab-fullimage')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-tab-excluded')), findsOneWidget);

      // All 3 Authenticators show their package + activity disambiguation
      expect(find.textContaining('com.google.android.apps.authenticator2'), findsOneWidget);
      expect(find.textContaining('com.azure.authenticator'), findsOneWidget);
      expect(find.textContaining('com.entrust.authenticator'), findsOneWidget);

      final uiShotPath = Platform.environment['PHASE4_THEME_SHEET_SHOT'];
      if (uiShotPath != null && uiShotPath.isNotEmpty) {
        await tester.runAsync(() async {
          final b = shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final img = await b.toImage(pixelRatio: 1.0);
          final bd = await img.toByteData(format: ui.ImageByteFormat.png);
          img.dispose();
          final f = File(uiShotPath);
          await f.parent.create(recursive: true);
          await f.writeAsBytes(bd!.buffer.asUint8List(), flush: true);
        });
      }

      // Switch to Full-image tab and verify Genshin Impact & Honkai: Star Rail are visible
      await tester.ensureVisible(find.byKey(const ValueKey('theme-tab-fullimage')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('theme-tab-fullimage')));
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Genshin Impact'), findsOneWidget);
      expect(find.text('Honkai: Star Rail'), findsOneWidget);

      // Compact backdrop segmented (no red multi-chips) & selection menu exist
      expect(find.byKey(const ValueKey('theme-backdrop-control')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-backdrop-dark')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-backdrop-light')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-selection-menu')), findsOneWidget);
    });

    testWidgets('PackGlyphRegenSheet renders reconciled tabs & Apply button', (tester) async {
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final c = await tester.runAsync(makeController);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildTheme(AppState.I.appearance),
          home: Scaffold(
            body: SafeArea(
              child: PackGlyphRegenSheet(controller: c!, useIsolate: false),
            ),
          ),
        ),
      );
      for (var step = 0; step < 120; step++) {
        await tester.pump(const Duration(milliseconds: 25));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        if (find.byKey(const ValueKey('glyph-reconciled-summary')).evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pump();

      expect(find.byKey(const ValueKey('glyph-regen-sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('glyph-reconciled-summary')), findsOneWidget);
      expect(find.byKey(const ValueKey('glyph-sheet-apply')), findsOneWidget);
    });

    test('F7 WYSIWYG Contract: Discord/Bitwarden/ChatGPT/Facebook have 0 grey holes, 0 black fringes & 0px bbox drift', () {
      const s = 96;
      // Real Lucent dark plate [0,0,0,0x66] + Discord blurple glyph with two cut-out eye holes + AA edges
      final icon = Uint8List(s * s * 4);
      final mask = buildPackShapeMask(s, s);
      for (var y = 0; y < s; y++) {
        for (var x = 0; x < s; x++) {
          final i = y * s + x;
          final o = i * 4;
          final ba = (0x66 * mask[i]) / 255.0;
          final nx = x / s, ny = y / s;
          var fa = 0.0;
          if (nx >= 0.22 && nx <= 0.78 && ny >= 0.28 && ny <= 0.72) {
            final dL = ((nx - 0.39) * (nx - 0.39) + (ny - 0.50) * (ny - 0.50));
            final dR = ((nx - 0.61) * (nx - 0.61) + (ny - 0.50) * (ny - 0.50));
            if (dL >= 0.065 * 0.065 && dR >= 0.065 * 0.065) {
              final edge = [nx - 0.22, 0.78 - nx, ny - 0.28, 0.72 - ny].reduce((a, b) => a < b ? a : b);
              fa = (edge * s).clamp(0.25, 1.0);
            }
          }
          final oa = fa + ba * (1.0 - fa);
          if (oa <= 1e-4) continue;
          icon[o] = ((88 * fa) / oa).round();
          icon[o + 1] = ((101 * fa) / oa).round();
          icon[o + 2] = ((242 * fa) / oa).round();
          icon[o + 3] = (oa * 255.0).round();
        }
      }

      final res = generateCounterpartRgba(
        rgba: icon,
        width: s,
        height: s,
        targetDark: false,
        packSourceIsDarkHint: true,
      );
      expect(res.qa.needsReview, isFalse);
      expect(res.qa.borderDefectRatio, equals(0.0));

      // Discord left eye hole center (37, 48) MUST be pure light plate (#F2F4F8 @ 0x38, schema 26), NEVER grey!
      final eyeO = (48 * s + 37) * 4;
      expect(res.rgba[eyeO], greaterThanOrEqualTo(240));
      expect(res.rgba[eyeO + 1], greaterThanOrEqualTo(240));
      expect(res.rgba[eyeO + 2], greaterThanOrEqualTo(242));
      expect(res.rgba[eyeO + 3], closeTo(0x38, 3));

      // Verify 0px bbox drift between Dark and Light
      (int, int, int, int) bboxOf(Uint8List img, bool darkP) {
        final pr = darkP ? 0 : 0xF2;
        final pa = darkP ? 0x66 : 0x38;
        var x0 = s, y0 = s, x1 = 0, y1 = 0;
        for (var y = 0; y < s; y++) {
          for (var x = 0; x < s; x++) {
            final o = (y * s + x) * 4;
            final a = img[o + 3];
            if (a < 20) continue;
            final uncompA = (a - pa) / (255 - pa);
            final cDiff = [
              (img[o] - pr).abs(),
              (img[o + 1] - pr).abs(),
              (img[o + 2] - (darkP ? 0 : 0xF8)).abs(),
            ].reduce((a, b) => a > b ? a : b);
            if (uncompA >= 0.12 || cDiff > 18) {
              if (x < x0) x0 = x;
              if (x > x1) x1 = x;
              if (y < y0) y0 = y;
              if (y > y1) y1 = y;
            }
          }
        }
        return (x0, y0, x1, y1);
      }

      expect(bboxOf(res.rgba, false), equals(bboxOf(icon, true)));
    });

    test('F7 WYSIWYG Contract: ATM exposed white gradient text inverts monotonically while enclosed white stays white', () {
      const s = 96;
      final icon = _blank(s);
      _drawPlate(icon, s, dark: true);
      // Orange circle with enclosed white core + exposed white->grey "ATM" bar below
      _drawCircle(icon, s, 0.50, 0.34, 0.16, [235, 92, 24, 255]);
      _drawCircle(icon, s, 0.50, 0.34, 0.05, [255, 255, 255, 255]);
      for (var y = (0.60 * s).floor(); y < (0.78 * s).ceil(); y++) {
        final t = ((y / s - 0.60) / 0.18).clamp(0.0, 1.0);
        final v = (252 - 44 * t).round();
        for (var x = (0.26 * s).floor(); x < (0.74 * s).ceil(); x++) {
          final o = (y * s + x) * 4;
          icon[o] = v;
          icon[o + 1] = v;
          icon[o + 2] = v;
          icon[o + 3] = 255;
        }
      }

      final res = generateCounterpartRgba(
        rgba: icon,
        width: s,
        height: s,
        targetDark: false,
        packSourceIsDarkHint: true,
      );
      expect(res.qa.needsReview, isFalse);
      // Enclosed white core (48, 32) stays pure white
      expect(_lumPx(res.rgba, s, 48, 32), greaterThan(0.95));
      // Exposed ATM text top (48, 59) becomes dark, bottom (48, 73) slightly lighter dark grey monotonically
      final topL = _lumPx(res.rgba, s, 48, 59);
      final botL = _lumPx(res.rgba, s, 48, 73);
      expect(topL, lessThan(0.06));
      expect(botL, greaterThan(topL));
      expect(botL, lessThan(0.25));
    });

    test('F7 WYSIWYG Contract: 100% pack squircle full-image, custom precedence, warm disk cache & preview==output bit-identity', () async {
      final c = await makeController();

      // 1) Unmasked full-bleed square source fills 100% real pack squircle (~90.9% vs old 73.4%)
      final unmaskedFull = Uint8List.fromList(List<int>.filled(96 * 96 * 4, 220));
      for (var i = 0; i < 96 * 96; i++) {
        unmaskedFull[i * 4 + 3] = 255;
      }
      final fullMasked = applyPackShapeMaskRgba(
        rgba: unmaskedFull,
        width: 96,
        height: 96,
      );
      var opaque = 0;
      for (var i = 0; i < 96 * 96; i++) {
        if (fullMasked[i * 4 + 3] >= 200) opaque++;
      }
      expect(opaque / (96 * 96), greaterThan(0.89));

      // 2) Cold preview builds persistent disk cache; second run is 100% warm cache HITs!
      final repCold = await c.previewThemeCounterpartsReport(
        includeProtected: false,
        useIsolate: false,
      );
      expect(repCold.cacheMisses, greaterThan(0));
      expect(repCold.cacheHits, equals(0));

      final repWarm = await c.previewThemeCounterpartsReport(
        includeProtected: false,
        useIsolate: false,
      );
      expect(repWarm.cacheHits, equals(repCold.drafts.length));
      expect(repWarm.cacheMisses, equals(0));

      // 3) Apply copies exact disk-cache preview files -> SHA/byte identity guaranteed!
      final sampleDraft = repWarm.readySafe.first;
      final previewDarkSnap = Uint8List.fromList(sampleDraft.darkBytes);
      final previewLightSnap = Uint8List.fromList(sampleDraft.lightBytes);

      final applied = await c.applyThemeCounterpartDrafts([sampleDraft]);
      expect(applied, equals(1));
      final appliedDarkFile = File(c.darkVariantByKey[sampleDraft.row.original.key]!);
      final appliedLightFile = File(c.lightVariantByKey[sampleDraft.row.original.key]!);
      expect(await appliedDarkFile.readAsBytes(), equals(previewDarkSnap));
      expect(await appliedLightFile.readAsBytes(), equals(previewLightSnap));
    });

    test('v2 cache migration safely clears stale cache without touching theme_variants', () async {
      final tmp = await Directory.systemTemp.createTemp('nstudio_cache_mig_');
      addTearDown(() => tmp.delete(recursive: true));
      final cacheDir = Directory('${tmp.path}\\theme_preview_cache')..createSync();
      final variantsDir = Directory('${tmp.path}\\theme_variants')..createSync();
      final stale = File('${cacheDir.path}\\old_entry.png')..writeAsBytesSync([1, 2, 3]);
      final approved = File('${variantsDir.path}\\approved_dark.png')..writeAsBytesSync([9, 8, 7]);
      File('${cacheDir.path}\\cache_schema.json').writeAsStringSync('{"version": 1}');

      final migrated = await ensureThemePreviewCacheReady(cacheDir.path);
      expect(migrated, isTrue);
      expect(stale.existsSync(), isFalse);
      expect(approved.existsSync(), isTrue);
      expect(await approved.readAsBytes(), equals([9, 8, 7]));

      final second = await ensureThemePreviewCacheReady(cacheDir.path);
      expect(second, isFalse);
    });

    test('v2 already-paired icons are never silently regenerated & QA report JSON exports cleanly', () async {
      final tmp = await Directory.systemTemp.createTemp('nstudio_qa_export_');
      addTearDown(() => tmp.delete(recursive: true));
      final darkFile = File('${tmp.path}\\d.png')..writeAsBytesSync([1, 2, 3]);
      final lightFile = File('${tmp.path}\\l.png')..writeAsBytesSync([4, 5, 6]);
      final orig = PbIcon(
        id: 'app:paired',
        label: 'PairedApp',
        package: 'com.test.paired',
        activity: '.Main',
        file: 'paired.png',
        path: darkFile.path,
      );
      final gen = PbIcon(
        id: 'gen:paired',
        label: 'PairedApp',
        package: 'com.test.paired',
        activity: '.Main',
        file: 'paired.png',
        path: darkFile.path,
      );
      final c = PackBuilderController.I;
      final oldRows = List<PbRow>.of(c.rows);
      final oldGen = List<PbIcon>.of(c.generated);
      addTearDown(() {
        c.rows
          ..clear()
          ..addAll(oldRows);
        c.generated
          ..clear()
          ..addAll(oldGen);
        c.darkVariantByKey.remove(orig.key);
        c.lightVariantByKey.remove(orig.key);
        AppState.I.packCorrections.remove(orig.key);
      });
      c.rows
        ..clear()
        ..add(PbRow(orig)..generatedId = gen.id);
      c.generated
        ..clear()
        ..add(gen);
      c.darkVariantByKey[orig.key] = darkFile.path;
      c.lightVariantByKey[orig.key] = lightFile.path;
      AppState.I.packCorrections[orig.key] = {
        'themePair': {
          'darkPath': darkFile.path,
          'lightPath': lightFile.path,
          'schemaVersion': kThemePreviewCacheSchemaVersion,
        },
      };

      final rep = await c.previewThemeCounterpartsReport(
        includeProtected: false,
        forceRegenerate: false,
        useIsolate: false,
      );
      expect(
        rep.excluded.any((e) => e.reason == ThemeExcludeReason.alreadyPaired),
        isTrue,
      );
      final jsonText = c.exportThemeQaReport(rep);
      final decoded = jsonDecode(jsonText) as Map<String, dynamic>;
      expect(decoded['schemaVersion'], equals(kThemePreviewCacheSchemaVersion));
      final counts = decoded['counts'] as Map<String, dynamic>;
      expect(counts['totalPack'], equals(rep.totalPackRows));
      expect(counts['excludedOther'], equals(1));
      expect(decoded['icons'], isA<List<dynamic>>());
      expect(decoded['excluded'], isA<List<dynamic>>());
    });

    test('stale schema pairs on pack-imported custom rows regenerate while manualLight stays protected', () async {
      final tmp = await Directory.systemTemp.createTemp('nstudio_stale_pair_');
      addTearDown(() => tmp.delete(recursive: true));
      final png = encodeRgbaPng(96, 96, _fxNeutralGlyph());
      final darkFile = File(p.join(tmp.path, 'd.png'))..writeAsBytesSync(png);
      final lightFile = File(p.join(tmp.path, 'l.png'))..writeAsBytesSync(png);

      final staleOrig = PbIcon(
        id: 'app:stale',
        label: 'StaleCustom',
        package: 'com.test.stale',
        activity: '.Main',
        file: 'stale.png',
        path: darkFile.path,
      );
      final staleGen = PbIcon(
        id: 'custom:stale',
        label: 'StaleCustom',
        package: 'com.test.stale',
        activity: '.Main',
        file: 'stale.png',
        path: darkFile.path,
        bytes: png,
      );
      final staleRow = PbRow(staleOrig)
        ..generatedId = staleGen.id
        ..custom = true
        ..customLocked = true;

      final manOrig = PbIcon(
        id: 'app:manual',
        label: 'ManualLight',
        package: 'com.test.manual',
        activity: '.Main',
        file: 'manual.png',
        path: darkFile.path,
      );
      final manGen = PbIcon(
        id: 'custom:manual',
        label: 'ManualLight',
        package: 'com.test.manual',
        activity: '.Main',
        file: 'manual.png',
        path: darkFile.path,
        bytes: png,
      );
      final manRow = PbRow(manOrig)
        ..generatedId = manGen.id
        ..custom = true
        ..customLocked = true;

      final c = PackBuilderController.I;
      final oldRows = List<PbRow>.of(c.rows);
      final oldGen = List<PbIcon>.of(c.generated);
      addTearDown(() {
        c.rows
          ..clear()
          ..addAll(oldRows);
        c.generated
          ..clear()
          ..addAll(oldGen);
        c.custom.remove(staleOrig.key);
        c.custom.remove(manOrig.key);
        c.darkVariantByKey.remove(staleOrig.key);
        c.lightVariantByKey.remove(staleOrig.key);
        c.darkVariantByKey.remove(manOrig.key);
        c.lightVariantByKey.remove(manOrig.key);
        AppState.I.packCorrections.remove(staleOrig.key);
        AppState.I.packCorrections.remove(manOrig.key);
      });

      c.rows
        ..clear()
        ..addAll([staleRow, manRow]);
      c.generated
        ..clear()
        ..addAll([staleGen, manGen]);
      c.custom[staleOrig.key] = {'path': darkFile.path};
      c.custom[manOrig.key] = {'path': darkFile.path};
      c.darkVariantByKey[staleOrig.key] = darkFile.path;
      c.lightVariantByKey[staleOrig.key] = lightFile.path;
      c.darkVariantByKey[manOrig.key] = darkFile.path;
      c.lightVariantByKey[manOrig.key] = lightFile.path;
      AppState.I.packCorrections[staleOrig.key] = {
        'themePair': {
          'darkPath': darkFile.path,
          'lightPath': lightFile.path,
          'schemaVersion': kThemePreviewCacheSchemaVersion - 1,
        },
      };
      AppState.I.packCorrections[manOrig.key] = {
        'themePair': {
          'darkPath': darkFile.path,
          'lightPath': lightFile.path,
          'manualLight': true,
        },
      };

      expect(c.themePairsStaleCount, equals(1));
      final rep = await c.previewThemeCounterpartsReport(
        includeProtected: false,
        forceRegenerate: false,
        useIsolate: false,
      );
      expect(rep.drafts.length + rep.excluded.length, equals(2));
      expect(rep.drafts.map((d) => d.row.original.key), equals([staleOrig.key]));
      expect(rep.excluded.map((e) => e.row.original.key), equals([manOrig.key]));
      expect(rep.excluded.first.reason, equals(ThemeExcludeReason.protectedSkipped));
    });

    test('v3 recolor 25 mandatory Fase 1 cases (dark->light) & optional contact sheet export', () {
      Uint8List makeTikTok() {
        final b = _blank(96);
        _drawPlate(b, 96, dark: true);
        _drawRect(b, 96, 0.36, 0.24, 0.40, 0.74, [37, 244, 238, 255]); // cyan left
        _drawRect(b, 96, 0.60, 0.26, 0.64, 0.76, [254, 44, 85, 255]); // pink right
        _drawRect(b, 96, 0.40, 0.25, 0.60, 0.75, [250, 250, 252, 255]); // white note center
        return b;
      }

      Uint8List makePayPal() {
        final b = _blank(96);
        _drawPlate(b, 96, dark: true);
        _drawRect(b, 96, 0.28, 0.22, 0.60, 0.76, [0, 112, 186, 255]); // blue P
        _drawRect(b, 96, 0.56, 0.34, 0.74, 0.74, [248, 248, 250, 255]); // white wing
        return b;
      }

      Uint8List makeGboard() {
        final b = _blank(96);
        _drawPlate(b, 96, dark: true);
        _drawRect(b, 96, 0.24, 0.28, 0.76, 0.72, [215, 215, 220, 255]); // light grey base
        _drawCircle(b, 96, 0.42, 0.42, 0.08, [66, 133, 244, 255]);
        _drawCircle(b, 96, 0.58, 0.42, 0.08, [234, 67, 53, 255]);
        return b;
      }

      Uint8List makeSolidHue(List<int> rgba) {
        final b = _blank(96);
        _drawPlate(b, 96, dark: true);
        _drawCircle(b, 96, 0.50, 0.50, 0.26, rgba);
        return b;
      }

      Uint8List makeCieId() {
        final b = _blank(96);
        _drawPlate(b, 96, dark: true);
        _drawRect(b, 96, 0.24, 0.24, 0.76, 0.76, [0, 102, 204, 255]); // blue badge
        _drawCircle(b, 96, 0.50, 0.50, 0.14, [24, 24, 28, 255]); // enclosed black inside D
        return b;
      }

      Uint8List makeInstantGaming() {
        final b = _blank(96);
        _drawPlate(b, 96, dark: true);
        _drawCircle(b, 96, 0.50, 0.50, 0.26, [255, 84, 0, 255]); // orange
        _drawCircle(b, 96, 0.50, 0.50, 0.12, [20, 20, 24, 255]); // dark core preserved
        return b;
      }

      Uint8List makeOracle() {
        final b = _blank(96);
        _drawPlate(b, 96, dark: true);
        _drawCircle(b, 96, 0.50, 0.36, 0.14, [200, 32, 32, 255]); // red emblem
        _drawRect(b, 96, 0.24, 0.62, 0.76, 0.76, [248, 248, 250, 255]); // exposed white text
        return b;
      }

      Uint8List makeAtm() {
        final b = _blank(96);
        _drawPlate(b, 96, dark: true);
        _drawCircle(b, 96, 0.50, 0.34, 0.16, [235, 92, 24, 255]);
        _drawCircle(b, 96, 0.50, 0.34, 0.05, [255, 255, 255, 255]); // enclosed white
        _drawRect(b, 96, 0.26, 0.60, 0.74, 0.76, [246, 246, 248, 255]); // exposed white text
        return b;
      }

      Uint8List makeDiscordHole() {
        final b = _blank(96);
        _drawPlate(b, 96, dark: true);
        _drawRect(b, 96, 0.24, 0.30, 0.76, 0.70, [88, 101, 242, 255]);
        // Transparent eye holes (plate shows through)
        _drawPlate(b, 96, dark: true);
        for (var y = 0; y < 96; y++) {
          for (var x = 0; x < 96; x++) {
            final nx = x / 96.0;
            final ny = y / 96.0;
            if (nx >= 0.24 && nx <= 0.76 && ny >= 0.30 && ny <= 0.70) {
              final el = math.sqrt((nx - 0.39) * (nx - 0.39) + (ny - 0.50) * (ny - 0.50));
              final er = math.sqrt((nx - 0.61) * (nx - 0.61) + (ny - 0.50) * (ny - 0.50));
              if (el >= 0.06 && er >= 0.06) {
                final o = (y * 96 + x) * 4;
                b[o] = 88;
                b[o + 1] = 101;
                b[o + 2] = 242;
                b[o + 3] = 255;
              }
            }
          }
        }
        return b;
      }

      final cases = <(String, Uint8List)>[
        ('TikTok', makeTikTok()),
        ('WallpaperExport', makeSolidHue([118, 198, 248, 255])),
        ('PayPal', makePayPal()),
        ('Rocketbook', makeSolidHue([88, 214, 141, 255])),
        ('NetHome Plus', makeSolidHue([120, 205, 250, 255])),
        ('Note di Keep', makeSolidHue([252, 224, 118, 255])),
        ('MyFRITZ', makeSolidHue([235, 112, 36, 255])),
        ('M.I.C RAMEN', _fxRichMascot()),
        ('Meet', makeSolidHue([90, 212, 136, 255])),
        ('KFC', _fxRichMascot()),
        ('Kick', _fxKickGreen()),
        ('Gboard', makeGboard()),
        ('Gboard Patches', makeGboard()),
        ('Essential Apps', makeSolidHue([252, 232, 130, 255])),
        ('Facebook', makeSolidHue([24, 119, 242, 255])),
        ('Discord', makeDiscordHole()),
        ('Bitwarden', _fxBitwarden()),
        ('ChatGPT', _fxGradientGlyph(dark: true)),
        ('ATM', makeAtm()),
        ('Oracle', makeOracle()),
        ('Calendar', _fxCalendar(dark: true)),
        ('YouTube', _fxYouTube()),
        ('Reddit', _fxRedditMascot()),
        ('Instant Gaming', makeInstantGaming()),
        ('CieID', makeCieId()),
      ];

      final results = <(String, Uint8List, IconCounterpartResult)>[];
      for (final (name, src) in cases) {
        final res = generateCounterpartRgba(
          rgba: src,
          width: 96,
          height: 96,
          targetDark: false,
        );
        expect(res.qa.chromaticHueDeltaDeg, lessThan(4.0), reason: name);
        expect(res.rgba.length, equals(96 * 96 * 4), reason: name);
        results.add((name, src, res));
      }

      // Specific key assertions for Fase 1 contract
      final tt = results.firstWhere((e) => e.$1 == 'TikTok').$3;
      final ttCenter = (48 * 96 + 48) * 4;
      expect(tt.rgba[ttCenter], lessThan(60), reason: 'TikTok white center bar must invert to dark');

      final yt = results.firstWhere((e) => e.$1 == 'YouTube').$3;
      final ytPlay = (48 * 96 + 48) * 4;
      expect(yt.rgba[ytPlay], greaterThan(230), reason: 'YouTube enclosed white play must stay white');

      final cie = results.firstWhere((e) => e.$1 == 'CieID').$3;
      final cieCore = (48 * 96 + 48) * 4;
      expect(cie.rgba[cieCore], lessThan(50), reason: 'CieID enclosed black core must stay dark');

      final ig = results.firstWhere((e) => e.$1 == 'Instant Gaming').$3;
      final igCore = (48 * 96 + 48) * 4;
      expect(ig.rgba[igCore], lessThan(50), reason: 'Instant Gaming dark core must stay dark');

      final outPath = Platform.environment['RECOLOR_25_CONTACT_SHEET_OUT'] ??
          Platform.environment['RECOLOR_13_CONTACT_SHEET_OUT'];
      if (outPath != null && outPath.isNotEmpty) {
        const tile = 72;
        const pad = 8;
        const groupCols = 3; // Dark Src | New Light (on light bg) | New Light (on dark bg)
        const pairCols = 2; // 2 cases side-by-side per row -> compact sheet
        const blockW = groupCols * tile + (groupCols - 1) * 4 + pad * 2;
        final rows = (results.length + pairCols - 1) ~/ pairCols;
        final w = pairCols * blockW + pad;
        final h = rows * (tile + pad) + pad;
        final canvas = Uint8List(w * h * 4);
        for (var i = 0; i < w * h; i++) {
          canvas[i * 4] = 18;
          canvas[i * 4 + 1] = 18;
          canvas[i * 4 + 2] = 20;
          canvas[i * 4 + 3] = 255;
        }
        void blitScaled(Uint8List img, int ox, int oy, List<int> bg) {
          for (var y = 0; y < tile; y++) {
            final sy = (y * 96 ~/ tile).clamp(0, 95);
            for (var x = 0; x < tile; x++) {
              final sx = (x * 96 ~/ tile).clamp(0, 95);
              final so = (sy * 96 + sx) * 4;
              final fa = img[so + 3] / 255.0;
              final do_ = ((oy + y) * w + (ox + x)) * 4;
              canvas[do_] = (img[so] * fa + bg[0] * (1 - fa)).round();
              canvas[do_ + 1] = (img[so + 1] * fa + bg[1] * (1 - fa)).round();
              canvas[do_ + 2] = (img[so + 2] * fa + bg[2] * (1 - fa)).round();
              canvas[do_ + 3] = 255;
            }
          }
        }
        for (var idx = 0; idx < results.length; idx++) {
          final (_, src, res) = results[idx];
          final col = idx % pairCols;
          final row = idx ~/ pairCols;
          final bx = pad + col * blockW;
          final by = pad + row * (tile + pad);
          blitScaled(src, bx, by, const [14, 14, 16]);
          blitScaled(res.rgba, bx + tile + 4, by, const [240, 240, 242]);
          blitScaled(res.rgba, bx + 2 * (tile + 4), by, const [18, 18, 22]);
        }
        final f = File(outPath);
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(encodeRgbaPng(w, h, canvas), flush: true);
      }
    });

    testWidgets('PackThemeCounterpartSheet fits cleanly at 360dp with real Inter font & zero overflow', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final c = await tester.runAsync(makeController);
      final shotKey = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: shotKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildTheme(AppState.I.appearance),
            home: Scaffold(
              body: SafeArea(
                child: PackThemeCounterpartSheet(controller: c!, useIsolate: false),
              ),
            ),
          ),
        ),
      );
      if ((Platform.environment['PHASE4_THEME_SHEET_SHOT_360'] ?? '').isNotEmpty) {
        await tester.runAsync(() async {
          for (final fam in ['Inter', 'Roboto', 'Ahem', 'FlutterTest']) {
            final f = File('assets/fonts/Inter-Variable.ttf');
            if (f.existsSync()) {
              final bytes = await f.readAsBytes();
              final loader = FontLoader(fam)
                ..addFont(Future.value(ByteData.sublistView(bytes)));
              await loader.load();
            }
          }
        });
      }
      for (var step = 0; step < 250; step++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 25)),
        );
        if (find.byKey(const ValueKey('theme-reconciled-summary')).evaluate().isNotEmpty &&
            find.byType(LinearProgressIndicator).evaluate().isEmpty) {
          break;
        }
      }
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('theme-backdrop-control')), findsOneWidget);
      expect(find.byKey(const ValueKey('theme-selection-menu')), findsOneWidget);

      final out360 = Platform.environment['PHASE4_THEME_SHEET_SHOT_360'];
      if (out360 != null && out360.isNotEmpty) {
        await tester.runAsync(() async {
          final b = shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
          final img = await b.toImage(pixelRatio: 1.0);
          final bd = await img.toByteData(format: ui.ImageByteFormat.png);
          img.dispose();
          final f = File(out360);
          await f.parent.create(recursive: true);
          await f.writeAsBytes(bd!.buffer.asUint8List(), flush: true);
        });
      }
    });

    test('v4 systematic interiors (dark<->light) & 11 mandatory legibility cases with diagnostic overlay sheets', () {
      Uint8List makeHueIcon(List<int> rgba, {bool dark = true}) {
        final b = _blank(96);
        _drawPlate(b, 96, dark: dark);
        _drawCircle(b, 96, 0.50, 0.50, 0.26, rgba);
        return b;
      }

      Uint8List makeRingWithTrappedHole({required bool dark}) {
        final b = _blank(96);
        _drawPlate(b, 96, dark: dark);
        final ringCol = dark ? const [24, 119, 242, 255] : const [18, 28, 86, 255];
        // Schema 26 calibrated translucent light plate alpha (0x38, was legacy 0xCC)
        final holeCol = dark ? const [16, 16, 18, 0x7A] : const [244, 244, 246, 0x38];
        for (var y = 0; y < 96; y++) {
          for (var x = 0; x < 96; x++) {
            final d = math.sqrt(math.pow(x / 96.0 - 0.5, 2) + math.pow(y / 96.0 - 0.5, 2));
            final o = (y * 96 + x) * 4;
            if (d >= 0.14 && d <= 0.28) {
              b[o] = ringCol[0];
              b[o + 1] = ringCol[1];
              b[o + 2] = ringCol[2];
              b[o + 3] = ringCol[3];
            } else if (d < 0.14) {
              final fa = holeCol[3] / 255.0;
              final ba = b[o + 3] / 255.0;
              final oa = fa + ba * (1.0 - fa);
              if (oa > 1e-4) {
                b[o] = ((holeCol[0] * fa + b[o] * ba * (1.0 - fa)) / oa).round();
                b[o + 1] = ((holeCol[1] * fa + b[o + 1] * ba * (1.0 - fa)) / oa).round();
                b[o + 2] = ((holeCol[2] * fa + b[o + 2] * ba * (1.0 - fa)) / oa).round();
                b[o + 3] = (oa * 255.0).round();
              }
            }
          }
        }
        return b;
      }

      // 11 mandatory light-on-light legibility cases from Andrea's phone photos
      final lightCases = <(String, Uint8List)>[
        ('Essential Apps', makeHueIcon([252, 232, 130, 255])),
        ('Amazon Shopping', makeHueIcon([255, 198, 92, 255])),
        ('Alexa', makeHueIcon([112, 214, 248, 255])),
        ('Deliveroo', makeHueIcon([74, 222, 208, 255])),
        ('Dott', makeHueIcon([118, 206, 252, 255])),
        ('Documenti', makeHueIcon([255, 168, 96, 255])),
        ('Etsy', makeHueIcon([248, 148, 86, 255])),
        ('Excel', makeHueIcon([92, 204, 136, 255])),
        ('Drive', makeHueIcon([250, 216, 108, 255])),
        ('Chat', makeHueIcon([94, 212, 142, 255])),
        ('Essentials', makeHueIcon([168, 152, 250, 255])),
      ];

      final lightResults = <(String, Uint8List, IconCounterpartResult)>[];
      for (final (name, src) in lightCases) {
        final res = generateCounterpartRgba(
          rgba: src,
          width: 96,
          height: 96,
          targetDark: false,
        );
        expect(res.qa.chromaticHueDeltaDeg, lessThan(4.0), reason: name);
        expect(res.qa.chromaticLightnessDelta, greaterThan(0.05), reason: '$name must darken gently');
        lightResults.add((name, src, res));
      }

      // Bidirectional interior checks
      final holeDarkSrc = makeRingWithTrappedHole(dark: true);
      final holeDarkOut = generateCounterpartRgba(
        rgba: holeDarkSrc,
        width: 96,
        height: 96,
        targetDark: false,
      );
      expect(holeDarkOut.qa.interiorRemovedRatio, greaterThan(0.05));
      final hdlO = (48 * 96 + 48) * 4;
      expect(holeDarkOut.rgba[hdlO], greaterThanOrEqualTo(240));

      final holeLightSrc = makeRingWithTrappedHole(dark: false);
      final holeLightOut = generateCounterpartRgba(
        rgba: holeLightSrc,
        width: 96,
        height: 96,
        targetDark: true,
      );
      expect(holeLightOut.qa.interiorRemovedRatio, greaterThan(0.05));
      expect(holeLightOut.qa.chromaticLightnessDelta, greaterThan(0.02));
      expect(holeLightOut.qa.chromaticHueDeltaDeg, lessThan(4.0));
      final hldO = (48 * 96 + 48) * 4;
      expect(holeLightOut.rgba[hldO], lessThanOrEqualTo(24));

      // Preserved interiors: YouTube, Reddit, KFC/M.I.C RAMEN, CieID
      final ytRes = generateCounterpartRgba(rgba: _fxYouTube(), width: 96, height: 96, targetDark: false);
      expect(ytRes.qa.interiorRemovedRatio, equals(0.0));
      final rdRes = generateCounterpartRgba(rgba: _fxRedditMascot(), width: 96, height: 96, targetDark: false);
      expect(rdRes.qa.interiorRemovedRatio, equals(0.0));
      final kfcRes = generateCounterpartRgba(rgba: _fxRichMascot(), width: 96, height: 96, targetDark: false);
      expect(kfcRes.qa.interiorRemovedRatio, equals(0.0));

      // Optional diagnostic contact sheets (report/test only, never shown in app UI)
      final legPath = Platform.environment['INTERIOR_LEGIBILITY_SHEET_OUT'];
      if (legPath != null && legPath.isNotEmpty) {
        final rowsList = <(String, Uint8List, IconCounterpartResult, bool)>[
          for (final (n, s, r) in lightResults) (n, s, r, false),
          ('DarkRing->Light', holeDarkSrc, holeDarkOut, false),
          ('LightRing->Dark', holeLightSrc, holeLightOut, true),
        ];
        const tile = 76;
        const pad = 8;
        final w = 3 * tile + 4 * pad;
        final h = rowsList.length * (tile + pad) + pad;
        final canvas = Uint8List(w * h * 4);
        for (var i = 0; i < w * h; i++) {
          canvas[i * 4] = 18;
          canvas[i * 4 + 1] = 18;
          canvas[i * 4 + 2] = 20;
          canvas[i * 4 + 3] = 255;
        }
        void blit(Uint8List img, int ox, int oy, List<int> bg) {
          for (var y = 0; y < tile; y++) {
            final sy = (y * 96 ~/ tile).clamp(0, 95);
            for (var x = 0; x < tile; x++) {
              final sx = (x * 96 ~/ tile).clamp(0, 95);
              final so = (sy * 96 + sx) * 4;
              final fa = img[so + 3] / 255.0;
              final do_ = ((oy + y) * w + (ox + x)) * 4;
              canvas[do_] = (img[so] * fa + bg[0] * (1 - fa)).round();
              canvas[do_ + 1] = (img[so + 1] * fa + bg[1] * (1 - fa)).round();
              canvas[do_ + 2] = (img[so + 2] * fa + bg[2] * (1 - fa)).round();
              canvas[do_ + 3] = 255;
            }
          }
        }
        for (var r = 0; r < rowsList.length; r++) {
          final (_, src, res, tgtDark) = rowsList[r];
          final oy = pad + r * (tile + pad);
          blit(src, pad, oy, tgtDark ? const [240, 240, 242] : const [14, 14, 16]);
          blit(res.rgba, 2 * pad + tile, oy, const [240, 240, 242]);
          blit(res.rgba, 3 * pad + 2 * tile, oy, const [18, 18, 22]);
        }
        final f = File(legPath);
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(encodeRgbaPng(w, h, canvas), flush: true);
      }

      final ovPath = Platform.environment['INTERIOR_OVERLAY_SHEET_OUT'];
      if (ovPath != null && ovPath.isNotEmpty) {
        final ovRows = <(String, Uint8List, IconCounterpartResult)>[
          ('Hole D->L', holeDarkSrc, holeDarkOut),
          ('Hole L->D', holeLightSrc, holeLightOut),
          ('YouTube', _fxYouTube(), ytRes),
          ('Reddit', _fxRedditMascot(), rdRes),
          ('KFC/Mascot', _fxRichMascot(), kfcRes),
        ];
        const tile = 84;
        const pad = 8;
        final w = 3 * tile + 4 * pad;
        final h = ovRows.length * (tile + pad) + pad;
        final canvas = Uint8List(w * h * 4);
        for (var i = 0; i < w * h; i++) {
          canvas[i * 4] = 16;
          canvas[i * 4 + 1] = 16;
          canvas[i * 4 + 2] = 18;
          canvas[i * 4 + 3] = 255;
        }
        void blit(Uint8List img, int ox, int oy, List<int> bg) {
          for (var y = 0; y < tile; y++) {
            final sy = (y * 96 ~/ tile).clamp(0, 95);
            for (var x = 0; x < tile; x++) {
              final sx = (x * 96 ~/ tile).clamp(0, 95);
              final so = (sy * 96 + sx) * 4;
              final fa = img[so + 3] / 255.0;
              final do_ = ((oy + y) * w + (ox + x)) * 4;
              canvas[do_] = (img[so] * fa + bg[0] * (1 - fa)).round();
              canvas[do_ + 1] = (img[so + 1] * fa + bg[1] * (1 - fa)).round();
              canvas[do_ + 2] = (img[so + 2] * fa + bg[2] * (1 - fa)).round();
              canvas[do_ + 3] = 255;
            }
          }
        }
        Uint8List makeDiag(Uint8List src, Uint8List out, bool removed) {
          final d = Uint8List(96 * 96 * 4);
          for (var i = 0; i < 96 * 96; i++) {
            final o = i * 4;
            final diff = ((src[o] - out[o]).abs() + (src[o + 1] - out[o + 1]).abs() + (src[o + 2] - out[o + 2]).abs());
            final lum = (src[o] + src[o + 1] + src[o + 2]) ~/ 3;
            final isCenter = math.sqrt(math.pow((i % 96) / 96.0 - 0.5, 2) + math.pow((i ~/ 96) / 96.0 - 0.5, 2)) < 0.14;
            if (removed && isCenter) {
              // Cyan: interior removed -> new plate visible
              d[o] = 0;
              d[o + 1] = 220;
              d[o + 2] = 240;
              d[o + 3] = 255;
            } else if (!removed && lum > 220 && src[o + 3] > 200) {
              // Blue: preserved interior detail
              d[o] = 60;
              d[o + 1] = 130;
              d[o + 2] = 255;
              d[o + 3] = 255;
            } else if (diff > 60 && src[o + 3] > 80) {
              // Green: active glyph area
              d[o] = 60;
              d[o + 1] = 210;
              d[o + 2] = 110;
              d[o + 3] = 255;
            } else {
              d[o] = 36;
              d[o + 1] = 36;
              d[o + 2] = 40;
              d[o + 3] = 255;
            }
          }
          return d;
        }
        for (var r = 0; r < ovRows.length; r++) {
          final (_, src, res) = ovRows[r];
          final oy = pad + r * (tile + pad);
          blit(src, pad, oy, const [14, 14, 16]);
          blit(res.rgba, 2 * pad + tile, oy, const [240, 240, 242]);
          blit(makeDiag(src, res.rgba, res.qa.interiorRemovedRatio > 0.05), 3 * pad + 2 * tile, oy, const [16, 16, 18]);
        }
        final f = File(ovPath);
        f.parent.createSync(recursive: true);
        f.writeAsBytesSync(encodeRgbaPng(w, h, canvas), flush: true);
      }
    });

    testWidgets('MakLiam l10n audit: English counterpart sheet has zero leaked Italian strings at 412dp & 360dp', (tester) async {
      final prev = S.current;
      addTearDown(() => S.current = prev);
      S.current = stringsFor('en');

      final c = await tester.runAsync(makeController);
      Future<void> checkWidth(double width, String? outPath) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final shotKey = GlobalKey();
        await tester.pumpWidget(
          RepaintBoundary(
            key: shotKey,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: buildTheme(AppState.I.appearance),
              home: Scaffold(
                body: SafeArea(
                  child: PackThemeCounterpartSheet(controller: c!, useIsolate: false),
                ),
              ),
            ),
          ),
        );
        if (outPath != null && outPath.isNotEmpty) {
          await tester.runAsync(() async {
            for (final fam in ['Inter', 'Roboto', 'Ahem', 'FlutterTest']) {
              final f = File('assets/fonts/Inter-Variable.ttf');
              if (f.existsSync()) {
                final bytes = await f.readAsBytes();
                final loader = FontLoader(fam)
                  ..addFont(Future.value(ByteData.sublistView(bytes)));
                await loader.load();
              }
            }
          });
        }
        for (var step = 0; step < 250; step++) {
          await tester.pump(const Duration(milliseconds: 20));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          if (find.byKey(const ValueKey('theme-reconciled-summary')).evaluate().isNotEmpty &&
              find.byType(LinearProgressIndicator).evaluate().isEmpty) {
            break;
          }
        }
        await tester.pump();
        expect(tester.takeException(), isNull);

        for (final banned in const [
          'icone',
          'selezionate',
          'Selezione',
          'Neutro',
          'Solo piatto',
          'Protetta',
          'poco visibili',
          'Anteprima controparte',
        ]) {
          expect(find.textContaining(banned), findsNothing, reason: 'Leaked IT "$banned" at ${width}dp');
        }
        expect(find.textContaining('Selection'), findsOneWidget);
        expect(find.textContaining('Neutral'), findsOneWidget);

        if (outPath != null && outPath.isNotEmpty) {
          await tester.runAsync(() async {
            final b = shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
            final img = await b.toImage(pixelRatio: 1.0);
            final bd = await img.toByteData(format: ui.ImageByteFormat.png);
            img.dispose();
            final f = File(outPath);
            await f.parent.create(recursive: true);
            await f.writeAsBytes(bd!.buffer.asUint8List(), flush: true);
          });
        }
      }

      await checkWidth(412, Platform.environment['MAKL_EN_412']);
      await checkWidth(360, Platform.environment['MAKL_EN_360']);
    });

    test('v5 phone audit: smooth gradients not full-image, KFC/Reddit/Seal face kept white, TikTok inverted, pale <2.6:1 flagged', () {
      // 1) Smooth gradient (Canva/Instagram/Disney+/Chrome) must NOT be full-image
      final smooth = _blank(96);
      for (var y = 0; y < 96; y++) {
        for (var x = 0; x < 96; x++) {
          final o = (y * 96 + x) * 4;
          smooth[o] = (140 * y ~/ 96);
          smooth[o + 1] = 190 - (90 * x ~/ 96);
          smooth[o + 2] = 204 + (40 * x ~/ 96);
          smooth[o + 3] = 255;
        }
      }
      expect(
        probeFullImageFromOriginalRgba(rgba: smooth, width: 96, height: 96).isFullImage,
        isFalse,
      );

      // 2) Honkai/Genshin rich anime full-bleed MUST remain full-image
      final game = _fxFullImageGame(seed: 0);
      expect(
        probeFullImageFromOriginalRgba(rgba: game, width: 96, height: 96).isFullImage,
        isTrue,
      );

      // 3) KFC / Reddit / Seal white face with dark eyes + red collar -> NEVER turned black
      final face = _blank(96);
      _drawPlate(face, 96, dark: true);
      for (var y = 0; y < 96; y++) {
        for (var x = 0; x < 96; x++) {
          final nx = x / 96.0;
          final ny = y / 96.0;
          final d = math.sqrt(math.pow(nx - 0.5, 2) + math.pow(ny - 0.5, 2));
          final o = (y * 96 + x) * 4;
          if (d < 0.24 && ny < 0.62) {
            final el = math.sqrt(math.pow(nx - 0.43, 2) + math.pow(ny - 0.46, 2));
            final er = math.sqrt(math.pow(nx - 0.57, 2) + math.pow(ny - 0.46, 2));
            if (el < 0.04 || er < 0.04) {
              face[o] = 22;
              face[o + 1] = 22;
              face[o + 2] = 26;
              face[o + 3] = 255;
            } else {
              face[o] = 250;
              face[o + 1] = 250;
              face[o + 2] = 252;
              face[o + 3] = 255;
            }
          } else if (d < 0.26 && ny >= 0.62) {
            face[o] = 210;
            face[o + 1] = 32;
            face[o + 2] = 38;
            face[o + 3] = 255;
          }
        }
      }
      final faceRes = generateCounterpartRgba(
        rgba: face,
        width: 96,
        height: 96,
        targetDark: false,
      );
      final cheekO = (40 * 96 + 48) * 4;
      expect(faceRes.rgba[cheekO], greaterThanOrEqualTo(240));

      // 4) Honest QA: any chromatic icon staying < 2.6:1 on light plate goes to needsReview (NEVER green Ready!)
      final paleYellow = _blank(96);
      _drawPlate(paleYellow, 96, dark: true);
      _drawCircle(paleYellow, 96, 0.5, 0.5, 0.26, [252, 232, 130, 255]);
      final pyRes = generateCounterpartRgba(
        rgba: paleYellow,
        width: 96,
        height: 96,
        targetDark: false,
      );
      if (pyRes.qa.contrastRatio < 2.60) {
        expect(pyRes.qa.needsReview, isTrue);
        expect(pyRes.qa.reviewReason, equals('low_contrast'));
      }
    });
  });
}
