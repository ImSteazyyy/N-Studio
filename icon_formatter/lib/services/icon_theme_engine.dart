import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// User-selectable icon theme mode in the Icons tab.
enum IconPackThemeMode { followSystem, dark, light }

/// Detected polarity of an icon or plate.
enum IconPolarity { dark, light, neutral }

/// Semantic icon class used to select a safe default transformation and QA rules.
enum IconSemanticClass {
  fullImageArtwork,
  neutralGlyphOnPlate,
  chromaticGlyphOnPlate,
  mascotOrIllustration,
  prePlated,
  realTransparent,
  wordmark,
  badge,
  ambiguous,
}

/// Per-icon transformation mode (either chosen automatically by semantic class
/// or explicitly overridden by the user in Preview / Icon Detail).
enum IconThemeTransformMode {
  auto,
  plateOnly,
  invertNeutralGlyph,
  keepOriginal,
  fullImageShapeOnly,
  exclude,
}

/// Real pack plate & shape specification mirrored 1:1 with `icon_core::counterpart::PackShapeDto`.
class PackShapeSpecDto {
  const PackShapeSpecDto({
    this.mode = 'squircle',
    this.sizeRatio = 1.0,
    this.exponent = 4.25,
    this.customKind,
    this.sides = 4,
    this.corner = 0.0,
    this.depth = 0.1,
    this.inner = 0.5,
    this.smoothing = 0.0,
    this.rotation = 0.0,
  });

  final String mode; // 'squircle' | 'circle' | 'original' | 'custom'
  final double sizeRatio;
  final double exponent;
  final String? customKind;
  final int sides;
  final double corner;
  final double depth;
  final double inner;
  final double smoothing;
  final double rotation;

  Map<String, dynamic> toJson() => {
    'mode': mode,
    'size_ratio': sizeRatio,
    'exponent': exponent,
    if (customKind != null) 'custom_kind': customKind,
    'sides': sides,
    'corner': corner,
    'depth': depth,
    'inner': inner,
    'smoothing': smoothing,
    'rotation': rotation,
  };

  String get cacheSignature =>
      '$mode|${sizeRatio.toStringAsFixed(3)}|${exponent.toStringAsFixed(3)}|'
      '${customKind ?? ""}|$sides|${corner.toStringAsFixed(3)}|'
      '${depth.toStringAsFixed(3)}|${inner.toStringAsFixed(3)}|'
      '${smoothing.toStringAsFixed(3)}|${rotation.toStringAsFixed(2)}';
}

/// Per-icon numeric QA computed after generating a light/dark counterpart.
class IconThemeQaMetrics {
  const IconThemeQaMetrics({
    required this.sourcePolarity,
    required this.targetDark,
    required this.hasPlate,
    required this.semanticClass,
    required this.appliedMode,
    required this.contrastRatio,
    required this.borderContrastRatio,
    this.perceptualSeparation = 0.0,
    this.dominantDeltaL = 0.0,
    this.preservedInternalGreyRatio = 0.0,
    this.blendedGreyRatio = 0.0,
    this.borderDefectRatio = 0.0,
    this.interiorRemovedRatio = 0.0,
    this.interiorPreservedRatio = 0.0,
    this.interiorUncertainRatio = 0.0,
    required this.invisiblePixelRatio,
    required this.silhouetteDelta,
    required this.chromaticHueDeltaDeg,
    required this.chromaticLightnessDelta,
    required this.chromaticChromaDelta,
    required this.internalNeutralInvertedRatio,
    required this.uncertainSemantics,
    required this.needsReview,
    required this.reviewReason,
    required this.reviewDetail,
  });

  final IconPolarity sourcePolarity;
  final bool targetDark;
  final bool hasPlate;
  final IconSemanticClass semanticClass;
  final IconThemeTransformMode appliedMode;
  final double contrastRatio;
  final double borderContrastRatio;
  final double perceptualSeparation;
  final double dominantDeltaL;
  final double preservedInternalGreyRatio;
  final double blendedGreyRatio;
  final double borderDefectRatio;
  final double interiorRemovedRatio;
  final double interiorPreservedRatio;
  final double interiorUncertainRatio;
  final double invisiblePixelRatio;
  final double silhouetteDelta;
  final double chromaticHueDeltaDeg;
  final double chromaticLightnessDelta;
  final double chromaticChromaDelta;
  final double internalNeutralInvertedRatio;
  final bool uncertainSemantics;
  final bool needsReview;
  final String reviewReason;
  final String reviewDetail;

  bool get isBorderlineReadable =>
      needsReview &&
      !uncertainSemantics &&
      reviewReason != 'full_image_source_missing' &&
      internalNeutralInvertedRatio <= kQaMaxInternalNeutralInverted &&
      (contrastRatio >= 1.50 || perceptualSeparation >= 0.22);

  Map<String, dynamic> toJson() => {
    'sourcePolarity': sourcePolarity.name,
    'targetDark': targetDark,
    'hasPlate': hasPlate,
    'semanticClass': semanticClass.name,
    'appliedMode': appliedMode.name,
    'contrastRatio': contrastRatio,
    'borderContrastRatio': borderContrastRatio,
    'perceptualSeparation': perceptualSeparation,
    'dominantDeltaL': dominantDeltaL,
    'preservedInternalGreyRatio': preservedInternalGreyRatio,
    'blendedGreyRatio': blendedGreyRatio,
    'borderDefectRatio': borderDefectRatio,
    'interiorRemovedRatio': interiorRemovedRatio,
    'interiorPreservedRatio': interiorPreservedRatio,
    'interiorUncertainRatio': interiorUncertainRatio,
    'invisiblePixelRatio': invisiblePixelRatio,
    'silhouetteDelta': silhouetteDelta,
    'chromaticHueDeltaDeg': chromaticHueDeltaDeg,
    'chromaticLightnessDelta': chromaticLightnessDelta,
    'chromaticChromaDelta': chromaticChromaDelta,
    'internalNeutralInvertedRatio': internalNeutralInvertedRatio,
    'uncertainSemantics': uncertainSemantics,
    'needsReview': needsReview,
    'reviewReason': reviewReason,
    'reviewDetail': reviewDetail,
  };

  factory IconThemeQaMetrics.fromJson(Map<String, dynamic> j) =>
      IconThemeQaMetrics(
        sourcePolarity: IconPolarity.values.firstWhere(
          (e) => e.name == j['sourcePolarity'],
          orElse: () => IconPolarity.dark,
        ),
        targetDark: j['targetDark'] == true,
        hasPlate: j['hasPlate'] != false,
        semanticClass: IconSemanticClass.values.firstWhere(
          (e) => e.name == j['semanticClass'],
          orElse: () => IconSemanticClass.chromaticGlyphOnPlate,
        ),
        appliedMode: IconThemeTransformMode.values.firstWhere(
          (e) => e.name == j['appliedMode'],
          orElse: () => IconThemeTransformMode.plateOnly,
        ),
        contrastRatio: (j['contrastRatio'] as num?)?.toDouble() ?? 4.5,
        borderContrastRatio:
            (j['borderContrastRatio'] as num?)?.toDouble() ?? 4.5,
        perceptualSeparation:
            (j['perceptualSeparation'] as num?)?.toDouble() ?? 0.35,
        dominantDeltaL: (j['dominantDeltaL'] as num?)?.toDouble() ?? 0.30,
        preservedInternalGreyRatio:
            (j['preservedInternalGreyRatio'] as num?)?.toDouble() ?? 0.0,
        blendedGreyRatio: (j['blendedGreyRatio'] as num?)?.toDouble() ?? 0.0,
        borderDefectRatio: (j['borderDefectRatio'] as num?)?.toDouble() ?? 0.0,
        interiorRemovedRatio:
            (j['interiorRemovedRatio'] as num?)?.toDouble() ?? 0.0,
        interiorPreservedRatio:
            (j['interiorPreservedRatio'] as num?)?.toDouble() ?? 0.0,
        interiorUncertainRatio:
            (j['interiorUncertainRatio'] as num?)?.toDouble() ?? 0.0,
        invisiblePixelRatio:
            (j['invisiblePixelRatio'] as num?)?.toDouble() ?? 0.0,
        silhouetteDelta: (j['silhouetteDelta'] as num?)?.toDouble() ?? 0.0,
        chromaticHueDeltaDeg:
            (j['chromaticHueDeltaDeg'] as num?)?.toDouble() ?? 0.0,
        chromaticLightnessDelta:
            (j['chromaticLightnessDelta'] as num?)?.toDouble() ?? 0.0,
        chromaticChromaDelta:
            (j['chromaticChromaDelta'] as num?)?.toDouble() ?? 0.0,
        internalNeutralInvertedRatio:
            (j['internalNeutralInvertedRatio'] as num?)?.toDouble() ?? 0.0,
        uncertainSemantics: j['uncertainSemantics'] == true,
        needsReview: j['needsReview'] == true,
        reviewReason: (j['reviewReason'] as String?) ?? '',
        reviewDetail: (j['reviewDetail'] as String?) ?? '',
      );

  factory IconThemeQaMetrics.fromNativeDto(
    Map<String, dynamic> dto, {
    required bool targetDark,
  }) {
    final pol = switch (dto['source_polarity']) {
      'light' => IconPolarity.light,
      'neutral' => IconPolarity.neutral,
      _ => IconPolarity.dark,
    };
    final sem = IconSemanticClass.values.firstWhere(
      (e) => e.name == dto['semantic_class'],
      orElse: () => IconSemanticClass.chromaticGlyphOnPlate,
    );
    final mode = IconThemeTransformMode.values.firstWhere(
      (e) => e.name == dto['applied_mode'],
      orElse: () => IconThemeTransformMode.plateOnly,
    );
    return IconThemeQaMetrics(
      sourcePolarity: pol,
      targetDark: targetDark,
      hasPlate: sem != IconSemanticClass.realTransparent,
      semanticClass: sem,
      appliedMode: mode,
      contrastRatio: (dto['contrast_ratio'] as num?)?.toDouble() ?? 4.5,
      borderContrastRatio:
          (dto['border_contrast_ratio'] as num?)?.toDouble() ?? 4.5,
      perceptualSeparation:
          (dto['perceptual_separation'] as num?)?.toDouble() ?? 0.35,
      dominantDeltaL: 0.30,
      preservedInternalGreyRatio:
          (dto['preserved_internal_grey_ratio'] as num?)?.toDouble() ?? 0.0,
      blendedGreyRatio: (dto['blended_grey_ratio'] as num?)?.toDouble() ?? 0.0,
      borderDefectRatio:
          (dto['border_defect_ratio'] as num?)?.toDouble() ?? 0.0,
      interiorRemovedRatio:
          (dto['interior_removed_ratio'] as num?)?.toDouble() ?? 0.0,
      interiorPreservedRatio:
          (dto['interior_preserved_ratio'] as num?)?.toDouble() ?? 0.0,
      interiorUncertainRatio:
          (dto['interior_uncertain_ratio'] as num?)?.toDouble() ?? 0.0,
      invisiblePixelRatio:
          (dto['invisible_pixel_ratio'] as num?)?.toDouble() ?? 0.0,
      silhouetteDelta:
          (dto['silhouette_alpha_delta'] as num?)?.toDouble() ?? 0.0,
      chromaticHueDeltaDeg:
          (dto['chromatic_hue_delta_deg'] as num?)?.toDouble() ?? 0.0,
      chromaticLightnessDelta:
          (dto['chromatic_lightness_delta'] as num?)?.toDouble() ?? 0.0,
      chromaticChromaDelta:
          (dto['chromatic_chroma_delta'] as num?)?.toDouble() ?? 0.0,
      internalNeutralInvertedRatio:
          (dto['internal_neutral_inverted_ratio'] as num?)?.toDouble() ?? 0.0,
      uncertainSemantics: sem == IconSemanticClass.ambiguous,
      needsReview: dto['needs_review'] == true,
      reviewReason: (dto['review_reason'] as String?) ?? '',
      reviewDetail: (dto['review_detail'] as String?) ?? '',
    );
  }
}

/// Result of generating one light or dark counterpart from an existing icon.
class IconCounterpartResult {
  const IconCounterpartResult({
    required this.rgba,
    required this.width,
    required this.height,
    required this.pngBytes,
    required this.qa,
  });

  final Uint8List rgba;
  final int width;
  final int height;
  final Uint8List pngBytes;
  final IconThemeQaMetrics qa;
}

/// Single-pass pair result avoiding redundant decode/encode passes.
class IconCounterpartPairResult {
  const IconCounterpartPairResult({
    required this.sourceIsDark,
    required this.darkPng,
    required this.lightPng,
    required this.qa,
    required this.width,
    required this.height,
  });

  final bool sourceIsDark;
  final Uint8List darkPng;
  final Uint8List lightPng;
  final IconThemeQaMetrics qa;
  final int width;
  final int height;
}

/// Result of extracting/rebuilding a cached foreground glyph from an existing pack icon.
class GlyphExtractionResult {
  const GlyphExtractionResult({
    required this.semanticClass,
    required this.isFullImage,
    required this.isAmbiguous,
    required this.width,
    required this.height,
    required this.glyphRgba,
    required this.glyphPng,
    required this.subjectCoverage,
    required this.note,
  });

  final IconSemanticClass semanticClass;
  final bool isFullImage;
  final bool isAmbiguous;
  final int width;
  final int height;
  final Uint8List? glyphRgba;
  final Uint8List? glyphPng;
  final double subjectCoverage;
  final String note;
}

/// Default plate alpha for both themes: 0x38 (22%).
const int kDefaultDarkPlateAlpha = 0x38;
const int kDefaultLightPlateAlpha = 0x38;

/// Approved QA thresholds calibrated for icon legibility.
const double kQaMinContrastRatio = 3.0;
const double kQaChromaticMinContrastRatio = 1.70;
const double kQaChromaticMinPerceptualDelta = 0.22;
const double kQaChromaticMinDeltaL = 0.16;
const double kQaInvisiblePixelContrast = 1.65;
const double kQaInvisiblePixelPerceptualDelta = 0.16;
const double kQaMaxInvisiblePixelRatio = 0.22;
const double kQaMaxHueDeltaDeg = 12.0;
const double kQaMaxChromaLightnessDelta = 0.08;
const double kQaMaxChromaDelta = 0.06;
const double kQaMaxInternalNeutralInverted = 0.08;
const double kGlyphNegligibleDelta = 0.015;

/// Decodes PNG bytes into raw RGBA pixels.
Future<({Uint8List rgba, int width, int height})> decodePngToRgba(
  Uint8List pngBytes,
) async {
  final codec = await ui.instantiateImageCodec(pngBytes);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  try {
    final w = image.width;
    final h = image.height;
    final bd = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (bd == null) {
      throw StateError('Failed to decode PNG bytes to RGBA');
    }
    return (
      rgba: Uint8List.fromList(bd.buffer.asUint8List()),
      width: w,
      height: h,
    );
  } finally {
    image.dispose();
  }
}

/// Probe result from inspecting the original app/import/Studio icon for full-image artwork.
class FullImageProbeResult {
  const FullImageProbeResult({
    required this.isFullImage,
    required this.ringFill,
    required this.ringUniformity,
    required this.gradDensity,
    required this.warmRatio,
    required this.activeHueBins,
    required this.opaqueRatio,
    required this.reason,
  });

  final bool isFullImage;
  final double ringFill;
  final double ringUniformity;
  final double gradDensity;
  final double warmRatio;
  final int activeHueBins;
  final double opaqueRatio;
  final String reason;
}

/// Probes an original (un-plated / full adaptive background+foreground) icon to
/// determine whether it is full-image artwork (Genshin Impact, Honkai: Star Rail,
/// Maps, portraits, photos, or edge-to-edge scenes).
FullImageProbeResult probeFullImageFromOriginalRgba({
  required Uint8List rgba,
  required int width,
  required int height,
}) {
  final n = width * height;
  if (n == 0) {
    return const FullImageProbeResult(
      isFullImage: false,
      ringFill: 0,
      ringUniformity: 1,
      gradDensity: 0,
      warmRatio: 0,
      activeHueBins: 0,
      opaqueRatio: 0,
      reason: 'empty',
    );
  }
  final cx = (width - 1) * 0.5;
  final cy = (height - 1) * 0.5;
  final half = math.min(width, height) * 0.5;
  final ringR = <int>[];
  final ringG = <int>[];
  final ringB = <int>[];
  final ringA = <int>[];
  var ringTotal = 0;
  var ringOpaque = 0;

  for (var y = 0; y < height; y++) {
    final ny = (y - cy).abs() / half;
    for (var x = 0; x < width; x++) {
      final nx = (x - cx).abs() / half;
      final r4 = math.pow(nx * nx * nx * nx + ny * ny * ny * ny, 0.25);
      if (r4 >= 0.68 && r4 <= 0.90) {
        ringTotal++;
        final o = (y * width + x) * 4;
        final a = rgba[o + 3];
        if (a >= 36) {
          ringOpaque++;
          ringR.add(rgba[o]);
          ringG.add(rgba[o + 1]);
          ringB.add(rgba[o + 2]);
          ringA.add(a);
        }
      }
    }
  }
  final ringFill = ringTotal == 0 ? 0.0 : ringOpaque / ringTotal;
  var ringUniformity = 1.0;
  if (ringA.isNotEmpty) {
    final mr = _medianInt(ringR);
    final mg = _medianInt(ringG);
    final mb = _medianInt(ringB);
    final ma = _medianInt(ringA);
    var close = 0;
    for (var i = 0; i < ringA.length; i++) {
      if ((ringR[i] - mr).abs() <= 30 &&
          (ringG[i] - mg).abs() <= 30 &&
          (ringB[i] - mb).abs() <= 30 &&
          (ringA[i] - ma).abs() <= 40) {
        close++;
      }
    }
    ringUniformity = close / ringA.length;
  }

  const grid = 32;
  var gActive = 0;
  var gGrad = 0;
  var gWarm = 0;
  var gOpaque = 0;
  final hueBins = List<int>.filled(12, 0);

  int sIdx(int gx, int gy) {
    final sx = ((gx + 0.5) * width / grid).floor().clamp(0, width - 1);
    final sy = ((gy + 0.5) * height / grid).floor().clamp(0, height - 1);
    return sy * width + sx;
  }

  for (var gy = 0; gy < grid; gy++) {
    for (var gx = 0; gx < grid; gx++) {
      final idx = sIdx(gx, gy);
      final o = idx * 4;
      final a = rgba[o + 3];
      if (a < 100) continue;
      gActive++;
      if (a >= 210) gOpaque++;
      final ok = _rgb8ToOklabFast(rgba[o], rgba[o + 1], rgba[o + 2]);
      final c = math.sqrt(ok.$2 * ok.$2 + ok.$3 * ok.$3);
      if (c >= 0.065) {
        final ang = math.atan2(ok.$3, ok.$2);
        final bin = (((ang + math.pi) / (2.0 * math.pi)) * 12.0).floor().clamp(
          0,
          11,
        );
        hueBins[bin]++;
      }
      if (ok.$1 > 0.52 &&
          ok.$2 > 0.015 &&
          ok.$3 >= -0.01 &&
          c >= 0.025 &&
          c <= 0.16) {
        gWarm++;
      }
      if (gx + 1 < grid && gy + 1 < grid) {
        final ir = sIdx(gx + 1, gy);
        final id = sIdx(gx, gy + 1);
        double diff(int j) {
          final jo = j * 4;
          if (rgba[jo + 3] < 100) return 0.0;
          final dr = (rgba[o] - rgba[jo]).toDouble();
          final dg = (rgba[o + 1] - rgba[jo + 1]).toDouble();
          final db = (rgba[o + 2] - rgba[jo + 2]).toDouble();
          return math.sqrt(dr * dr + dg * dg + db * db);
        }

        if (math.max(diff(ir), diff(id)) > 14.0) gGrad++;
      }
    }
  }
  final gradDensity = gActive == 0 ? 0.0 : gGrad / gActive;
  final warmRatio = gActive == 0 ? 0.0 : gWarm / gActive;
  final opaqueRatio = gActive == 0 ? 0.0 : gOpaque / gActive;
  final activeBins = hueBins
      .where((cnt) => gActive > 0 && cnt >= math.max(2, (gActive * 0.02).round()))
      .length;

  var isFull = false;
  var reason = 'not_full_image';
  if (ringFill >= 0.72 && opaqueRatio >= 0.75) {
    if (ringUniformity < 0.40 && gradDensity >= 0.08 && activeBins >= 3) {
      isFull = true;
      reason = 'non_uniform_full_bleed_scene';
    } else if (ringUniformity < 0.40 && warmRatio >= 0.10 && activeBins >= 2) {
      isFull = true;
      reason = 'illustrated_portrait_full_bleed';
    } else if (gradDensity >= 0.20 &&
        warmRatio >= 0.12 &&
        activeBins >= 3 &&
        ringUniformity < 0.72) {
      isFull = true;
      reason = 'rich_polychrome_full_bleed';
    }
  }

  return FullImageProbeResult(
    isFullImage: isFull,
    ringFill: ringFill,
    ringUniformity: ringUniformity,
    gradDensity: gradDensity,
    warmRatio: warmRatio,
    activeHueBins: activeBins,
    opaqueRatio: opaqueRatio,
    reason: reason,
  );
}

Future<FullImageProbeResult> probeFullImageFromOriginalPng(
  Uint8List pngBytes, {
  bool useIsolate = true,
}) async {
  final dec = await decodePngToRgba(pngBytes);
  final req = _ProbeFullReq(rgba: dec.rgba, width: dec.width, height: dec.height);
  if (useIsolate) return compute(_runProbeFullIsolate, req);
  return _runProbeFullIsolate(req);
}

class _ProbeFullReq {
  const _ProbeFullReq({
    required this.rgba,
    required this.width,
    required this.height,
  });
  final Uint8List rgba;
  final int width;
  final int height;
}

FullImageProbeResult _runProbeFullIsolate(_ProbeFullReq r) =>
    probeFullImageFromOriginalRgba(
      rgba: r.rgba,
      width: r.width,
      height: r.height,
    );

/// Exact 100% pack shape coverage mask (matches `squircle::sample` 4x4 supersampling & `Circle`).
Float32List buildPackShapeMask(
  int width,
  int height, {
  PackShapeSpecDto shape = const PackShapeSpecDto(),
}) {
  final size = math.min(width, height);
  final n = width * height;
  final mask = Float32List(n);
  if (size <= 0) return mask;
  final ox = (width - size) ~/ 2;
  final oy = (height - size) ~/ 2;
  final ratio = shape.sizeRatio.clamp(0.5, 1.0);
  final c = size * 0.5;
  final half = size * ratio * 0.5;

  if (shape.mode == 'circle') {
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        final dx = x + 0.5 - c;
        final dy = y + 0.5 - c;
        final d = math.sqrt(dx * dx + dy * dy);
        mask[(y + oy) * width + (x + ox)] = (half - d + 0.5).clamp(0.0, 1.0);
      }
    }
    return mask;
  }

  final exp = shape.exponent.clamp(3.0, 12.0);
  for (var y = 0; y < size; y++) {
    final py = y + 0.5 - c;
    for (var x = 0; x < size; x++) {
      final px = x + 0.5 - c;
      final u = (px / half).abs();
      final v = (py / half).abs();
      final f = math.pow(math.pow(u, exp) + math.pow(v, exp), 1.0 / exp).toDouble();
      // 4x4 supersampling near the edge, exact 1.0/0.0 away from edge (same as squircle.rs)
      double cov;
      if (f <= 1.0 - 2.2 / half) {
        cov = 1.0;
      } else if (f >= 1.0 + 2.2 / half) {
        cov = 0.0;
      } else {
        var acc = 0;
        for (var j = 0; j < 4; j++) {
          final sv = ((py - 0.5 + (j + 0.5) / 4.0) / half).abs();
          final svN = math.pow(sv, exp);
          for (var i = 0; i < 4; i++) {
            final su = ((px - 0.5 + (i + 0.5) / 4.0) / half).abs();
            if (math.pow(su, exp) + svN <= 1.0) acc++;
          }
        }
        cov = acc / 16.0;
      }
      mask[(y + oy) * width + (x + ox)] = cov;
    }
  }
  return mask;
}

Uint8List _resizeBilinearRgba(
  Uint8List src,
  int sw,
  int sh,
  int dw,
  int dh,
) {
  if (sw == dw && sh == dh) return Uint8List.fromList(src.sublist(0, sw * sh * 4));
  final out = Uint8List(dw * dh * 4);
  for (var y = 0; y < dh; y++) {
    final fy = ((y + 0.5) * sh / dh - 0.5).clamp(0.0, (sh - 1).toDouble());
    final y0 = fy.floor();
    final y1 = math.min(y0 + 1, sh - 1);
    final wy = fy - y0;
    for (var x = 0; x < dw; x++) {
      final fx = ((x + 0.5) * sw / dw - 0.5).clamp(0.0, (sw - 1).toDouble());
      final x0 = fx.floor();
      final x1 = math.min(x0 + 1, sw - 1);
      final wx = fx - x0;
      final o00 = (y0 * sw + x0) * 4;
      final o10 = (y0 * sw + x1) * 4;
      final o01 = (y1 * sw + x0) * 4;
      final o11 = (y1 * sw + x1) * 4;
      final doff = (y * dw + x) * 4;
      for (var ch = 0; ch < 4; ch++) {
        final v0 = src[o00 + ch] * (1.0 - wx) + src[o10 + ch] * wx;
        final v1 = src[o01 + ch] * (1.0 - wx) + src[o11 + ch] * wx;
        out[doff + ch] = (v0 * (1.0 - wy) + v1 * wy).round().clamp(0, 255);
      }
    }
  }
  return out;
}

/// Clips full-image artwork cleanly to 100% of the pack's real plate shape
/// (Squircle exp=4.25 ratio=1.0, Circle, etc.) with zero plate overlay and zero cutout.
Uint8List applyPackShapeMaskRgba({
  required Uint8List rgba,
  required int width,
  required int height,
  int? targetWidth,
  int? targetHeight,
  PackShapeSpecDto shape = const PackShapeSpecDto(),
}) {
  final tw = targetWidth ?? width;
  final th = targetHeight ?? height;
  final fitted = _resizeBilinearRgba(rgba, width, height, tw, th);
  final mask = buildPackShapeMask(tw, th, shape: shape);
  for (var i = 0; i < tw * th; i++) {
    final o = i * 4;
    final a = (fitted[o + 3] * mask[i]).round().clamp(0, 255);
    if (a == 0) {
      fitted[o] = 0;
      fitted[o + 1] = 0;
      fitted[o + 2] = 0;
      fitted[o + 3] = 0;
    } else {
      fitted[o + 3] = a;
    }
  }
  return fitted;
}

Future<Uint8List> applyPackShapeMaskPng(
  Uint8List pngBytes, {
  int? targetWidth,
  int? targetHeight,
  PackShapeSpecDto shape = const PackShapeSpecDto(),
}) async {
  final dec = await decodePngToRgba(pngBytes);
  final tw = targetWidth ?? dec.width;
  final th = targetHeight ?? dec.height;
  final masked = applyPackShapeMaskRgba(
    rgba: dec.rgba,
    width: dec.width,
    height: dec.height,
    targetWidth: tw,
    targetHeight: th,
    shape: shape,
  );
  return encodeRgbaPng(tw, th, masked);
}

// ---------------------------------------------------------------------------
// Core WYSIWYG F7 engine (Exact SrcOver plate un-compositing + 3x3/5x5 edge
// decontamination + topological exposed-neutral monotonic gradient conversion)
// ---------------------------------------------------------------------------

class _UncompositedIcon {
  const _UncompositedIcon({
    required this.width,
    required this.height,
    required this.isFullImage,
    required this.hasPlate,
    required this.plateIsNeutral,
    this.plateOkL = 0.20,
    this.plateOkA = 0.0,
    this.plateOkB = 0.0,
    this.srcPlateA = 0.0,
    this.semiTransparentPlate = false,
    required this.sourcePolarity,
    required this.isMascotIllustration,
    required this.suspectFullImageWithoutSource,
    required this.chromaRatio,
    required this.subjectCoverage,
    required this.aspect,
    required this.subjSolidCount,
    required this.fgR,
    required this.fgG,
    required this.fgB,
    required this.fgA,
    required this.plateMask,
    required this.okL,
    required this.okA,
    required this.okB,
    required this.okC,
    required this.isNeutralPx,
  });

  final int width;
  final int height;
  final bool isFullImage;
  final bool hasPlate;
  final bool plateIsNeutral;
  final double plateOkL;
  final double plateOkA;
  final double plateOkB;
  final double srcPlateA;
  final bool semiTransparentPlate;
  final IconPolarity sourcePolarity;
  final bool isMascotIllustration;
  final bool suspectFullImageWithoutSource;
  final double chromaRatio;
  final double subjectCoverage;
  final double aspect;
  final int subjSolidCount;
  final Float32List fgR;
  final Float32List fgG;
  final Float32List fgB;
  final Float32List fgA;
  final Float32List plateMask;
  final Float32List okL;
  final Float32List okA;
  final Float32List okB;
  final Float32List okC;
  final Uint8List isNeutralPx;
}

_UncompositedIcon _uncompositeAndAnalyze({
  required Uint8List rgba,
  required int width,
  required int height,
  bool hintFullBleed = false,
  bool originalSourceUnavailable = false,
  bool? packSourceIsDarkHint,
}) {
  final n = width * height;
  final fullProbe = hintFullBleed
      ? const FullImageProbeResult(
          isFullImage: true,
          ringFill: 1,
          ringUniformity: 0,
          gradDensity: 0.5,
          warmRatio: 0,
          activeHueBins: 4,
          opaqueRatio: 1,
          reason: 'hint',
        )
      : probeFullImageFromOriginalRgba(rgba: rgba, width: width, height: height);

  if (fullProbe.isFullImage) {
    final pol = packSourceIsDarkHint == null
        ? IconPolarity.neutral
        : (packSourceIsDarkHint ? IconPolarity.dark : IconPolarity.light);
    return _UncompositedIcon(
      width: width,
      height: height,
      isFullImage: true,
      hasPlate: true,
      plateIsNeutral: false,
      sourcePolarity: pol,
      isMascotIllustration: false,
      suspectFullImageWithoutSource: false,
      chromaRatio: 1.0,
      subjectCoverage: 1.0,
      aspect: 1.0,
      subjSolidCount: n,
      fgR: Float32List(0),
      fgG: Float32List(0),
      fgB: Float32List(0),
      fgA: Float32List(0),
      plateMask: Float32List(0),
      okL: Float32List(0),
      okA: Float32List(0),
      okB: Float32List(0),
      okC: Float32List(0),
      isNeutralPx: Uint8List(0),
    );
  }

  // 1) Sample outer plate ring (0.70..0.92) to measure exact source plate colour & alpha
  final cx = (width - 1) * 0.5;
  final cy = (height - 1) * 0.5;
  final half = math.min(width, height) * 0.5;
  final pRs = <int>[], pGs = <int>[], pBs = <int>[], pAs = <int>[];
  var ringTotal = 0;
  var ringOpaque = 0;

  for (var y = 0; y < height; y++) {
    final ny = (y - cy).abs() / half;
    for (var x = 0; x < width; x++) {
      final nx = (x - cx).abs() / half;
      final r4 = math.pow(nx * nx * nx * nx + ny * ny * ny * ny, 0.25);
      if (r4 >= 0.70 && r4 <= 0.92) {
        ringTotal++;
        final o = (y * width + x) * 4;
        final a = rgba[o + 3];
        if (a >= 24) {
          ringOpaque++;
          pRs.add(rgba[o]);
          pGs.add(rgba[o + 1]);
          pBs.add(rgba[o + 2]);
          pAs.add(a);
        }
      }
    }
  }

  final ringFill = ringTotal == 0 ? 0.0 : ringOpaque / ringTotal;
  var hasPlate = ringFill >= 0.55 && pAs.length >= 16;
  var plateR = 20, plateG = 20, plateB = 22, plateA8 = kDefaultDarkPlateAlpha;
  var plateOk = (0.20, 0.0, 0.0);
  var plateIsNeutral = false;

  if (hasPlate) {
    plateR = _medianInt(pRs);
    plateG = _medianInt(pGs);
    plateB = _medianInt(pBs);
    plateA8 = _medianInt(pAs).clamp(1, 255);
    var close = 0;
    for (var i = 0; i < pAs.length; i++) {
      if ((pRs[i] - plateR).abs() <= 30 &&
          (pGs[i] - plateG).abs() <= 30 &&
          (pBs[i] - plateB).abs() <= 30 &&
          (pAs[i] - plateA8).abs() <= 40) {
        close++;
      }
    }
    if (close / pAs.length < 0.56) {
      hasPlate = false;
    } else {
      plateOk = _rgb8ToOklabFast(plateR, plateG, plateB);
      final pc = math.sqrt(plateOk.$2 * plateOk.$2 + plateOk.$3 * plateOk.$3);
      plateIsNeutral = pc < 0.055;
    }
  }

  IconPolarity sourcePolarity;
  if (hasPlate && plateIsNeutral) {
    sourcePolarity = plateOk.$1 < 0.54 ? IconPolarity.dark : IconPolarity.light;
  } else {
    var sumL = 0.0, wL = 0.0;
    var subChr = 0;
    for (var i = 0; i < n; i++) {
      final o = i * 4;
      final a = rgba[o + 3];
      if (a < 40) continue;
      final ok = _rgb8ToOklabFast(rgba[o], rgba[o + 1], rgba[o + 2]);
      final c = math.sqrt(ok.$2 * ok.$2 + ok.$3 * ok.$3);
      if (c >= 0.060) {
        subChr++;
      } else {
        final wf = a / 255.0;
        sumL += ok.$1 * wf;
        wL += wf;
      }
    }
    if (!hasPlate && subChr == 0 && wL > 8.0) {
      final mL = sumL / wL;
      sourcePolarity = mL >= 0.56
          ? IconPolarity.dark
          : (mL <= 0.44 ? IconPolarity.light : IconPolarity.neutral);
    } else if (packSourceIsDarkHint != null) {
      sourcePolarity = packSourceIsDarkHint ? IconPolarity.dark : IconPolarity.light;
    } else if (wL > 8.0) {
      sourcePolarity = (sumL / wL) >= 0.50 ? IconPolarity.dark : IconPolarity.light;
    } else {
      sourcePolarity = IconPolarity.dark;
    }
  }

  // 2) Exact Porter-Duff SrcOver un-compositing -> clean glyph + locked plateMask!
  final fgR = Float32List(n);
  final fgG = Float32List(n);
  final fgB = Float32List(n);
  final fgA = Float32List(n);
  final plateMask = Float32List(n);

  if (hasPlate && plateIsNeutral) {
    final plateA = (plateA8.clamp(1, 254) / 255.0).clamp(0.01, 0.996);
    final oneMinusAp = math.max(1.0 - plateA, 0.04);
    final prF = plateR / 255.0;
    final pgF = plateG / 255.0;
    final pbF = plateB / 255.0;
    final semiTransparent = (plateA8 / 255.0) < 0.93;

    final outerPlate = Uint8List(n);
    if (!semiTransparent) {
      final q = Queue<int>();
      for (var y = 0; y < height; y++) {
        final ny = (y - cy).abs() / half;
        for (var x = 0; x < width; x++) {
          final nx = (x - cx).abs() / half;
          final r4 = math.pow(nx * nx * nx * nx + ny * ny * ny * ny, 0.25);
          if (r4 >= 0.68) {
            final i = y * width + x;
            final o = i * 4;
            if (rgba[o + 3] > 0) {
              final ok = _rgb8ToOklabFast(rgba[o], rgba[o + 1], rgba[o + 2]);
              final d = math.sqrt(
                math.pow(ok.$1 - plateOk.$1, 2) +
                    math.pow(ok.$2 - plateOk.$2, 2) +
                    math.pow(ok.$3 - plateOk.$3, 2),
              );
              if (d < 0.065) {
                outerPlate[i] = 1;
                q.add(i);
              }
            }
          }
        }
      }
      while (q.isNotEmpty) {
        final cur = q.removeFirst();
        final x = cur % width;
        final y = cur ~/ width;
        void tryNb(int j) {
          if (outerPlate[j] == 1) return;
          final o = j * 4;
          if (rgba[o + 3] == 0) return;
          final ok = _rgb8ToOklabFast(rgba[o], rgba[o + 1], rgba[o + 2]);
          final d = math.sqrt(
            math.pow(ok.$1 - plateOk.$1, 2) +
                math.pow(ok.$2 - plateOk.$2, 2) +
                math.pow(ok.$3 - plateOk.$3, 2),
          );
          if (d < 0.065) {
            outerPlate[j] = 1;
            q.add(j);
          }
        }

        if (x > 0) tryNb(cur - 1);
        if (x + 1 < width) tryNb(cur + 1);
        if (y > 0) tryNb(cur - width);
        if (y + 1 < height) tryNb(cur + width);
      }
    }

    for (var i = 0; i < n; i++) {
      final o = i * 4;
      final a8 = rgba[o + 3];
      if (a8 == 0) continue;
      final ao = a8 / 255.0;
      plateMask[i] = (ao / plateA).clamp(0.0, 1.0);

      final ro = rgba[o] / 255.0;
      final go = rgba[o + 1] / 255.0;
      final bo = rgba[o + 2] / 255.0;
      final ok = _rgb8ToOklabFast(rgba[o], rgba[o + 1], rgba[o + 2]);
      final c = math.sqrt(ok.$2 * ok.$2 + ok.$3 * ok.$3);
      final dOk = math.sqrt(
        math.pow(ok.$1 - plateOk.$1, 2) +
            math.pow(ok.$2 - plateOk.$2, 2) +
            math.pow(ok.$3 - plateOk.$3, 2),
      );

      if (semiTransparent) {
        if (ao <= plateA + 0.050 && dOk < 0.070 && c < 0.048) {
          fgA[i] = 0.0;
          continue;
        }
        final af = ((ao - plateA) / oneMinusAp).clamp(0.0, 1.0);
        if (af <= 0.015) {
          fgA[i] = 0.0;
          continue;
        }
        fgA[i] = af;
        if (af >= 0.995) {
          fgR[i] = ro;
          fgG[i] = go;
          fgB[i] = bo;
        } else {
          final invP = plateA * (1.0 - af);
          fgR[i] = ((ro * ao - prF * invP) / af).clamp(0.0, 1.0);
          fgG[i] = ((go * ao - pgF * invP) / af).clamp(0.0, 1.0);
          fgB[i] = ((bo * ao - pbF * invP) / af).clamp(0.0, 1.0);
        }
      } else {
        if (outerPlate[i] == 1) {
          fgA[i] = 0.0;
        } else {
          final soft = math.max(
            ((dOk - 0.035) / 0.085).clamp(0.0, 1.0),
            (c / 0.06).clamp(0.0, 1.0),
          );
          fgA[i] = ao * soft;
          fgR[i] = ro;
          fgG[i] = go;
          fgB[i] = bo;
        }
      }
    }
  } else {
    for (var i = 0; i < n; i++) {
      final o = i * 4;
      final a8 = rgba[o + 3];
      if (a8 == 0) continue;
      fgA[i] = a8 / 255.0;
      fgR[i] = rgba[o] / 255.0;
      fgG[i] = rgba[o + 1] / 255.0;
      fgB[i] = rgba[o + 2] / 255.0;
    }
  }

  // 3) 3x3 -> 5x5 solid neighbor colour decontamination on soft AA borders (0.015 < fgA < 0.90)
  final cleanR = Float32List.fromList(fgR);
  final cleanG = Float32List.fromList(fgG);
  final cleanB = Float32List.fromList(fgB);

  if (hasPlate && plateIsNeutral) {
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final i = y * width + x;
        final a = fgA[i];
        if (a <= 0.015 || a >= 0.90) continue;
        var sr = 0.0, sg = 0.0, sb = 0.0, sw = 0.0;
        for (final rad in const [1, 2]) {
          for (var dy = -rad; dy <= rad; dy++) {
            final ny = y + dy;
            if (ny < 0 || ny >= height) continue;
            for (var dx = -rad; dx <= rad; dx++) {
              final nx = x + dx;
              if (nx < 0 || nx >= width) continue;
              final j = ny * width + nx;
              final aj = fgA[j];
              if (aj >= 0.88) {
                sr += fgR[j] * aj;
                sg += fgG[j] * aj;
                sb += fgB[j] * aj;
                sw += aj;
              }
            }
          }
          if (sw > 0.0) break;
        }
        if (sw > 0.0) {
          final nr = sr / sw, ng = sg / sw, nb = sb / sw;
          final wPull = (1.0 - a).clamp(0.0, 1.0);
          cleanR[i] = fgR[i] * (1.0 - wPull) + nr * wPull;
          cleanG[i] = fgG[i] * (1.0 - wPull) + ng * wPull;
          cleanB[i] = fgB[i] * (1.0 - wPull) + nb * wPull;
        }
      }
    }
  }

  // 4) OKLab & subject statistics on the clean extracted glyph
  final okL = Float32List(n);
  final okA = Float32List(n);
  final okB = Float32List(n);
  final okC = Float32List(n);
  final isNeutralPx = Uint8List(n);

  var subjSolid = 0, subjChroma = 0, subjWarm = 0, subjGrad = 0;
  final hueBins = List<int>.filled(12, 0);
  var minX = width, minY = height, maxX = -1, maxY = -1;

  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final i = y * width + x;
      final a = fgA[i];
      if (a < 0.06) continue;
      final ok = _rgbFloatToOklab(cleanR[i], cleanG[i], cleanB[i]);
      final c = math.sqrt(ok.$2 * ok.$2 + ok.$3 * ok.$3);
      okL[i] = ok.$1;
      okA[i] = ok.$2;
      okB[i] = ok.$3;
      okC[i] = c;
      if (c < 0.062) isNeutralPx[i] = 1;

      if (a >= 0.35) {
        subjSolid++;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        if (c >= 0.062) {
          subjChroma++;
          final ang = math.atan2(ok.$3, ok.$2);
          final bin = (((ang + math.pi) / (2.0 * math.pi)) * 12.0)
              .floor()
              .clamp(0, 11);
          hueBins[bin]++;
        }
        if (ok.$1 > 0.52 &&
            ok.$2 > 0.015 &&
            ok.$3 >= -0.01 &&
            c >= 0.025 &&
            c <= 0.16) {
          subjWarm++;
        }
        if (x + 2 < width && y + 2 < height) {
          double dist3(int j) {
            if (fgA[j] < 0.35) return 0.0;
            return math.sqrt(
              math.pow(cleanR[i] - cleanR[j], 2) +
                  math.pow(cleanG[i] - cleanG[j], 2) +
                  math.pow(cleanB[i] - cleanB[j], 2),
            );
          }

          final d = math.max(
            math.max(dist3(i + 1), dist3(i + 2)),
            math.max(dist3(i + width), dist3(i + 2 * width)),
          );
          if (d > 0.045) subjGrad++;
        }
      }
    }
  }

  final chromaRatio = subjSolid == 0 ? 0.0 : subjChroma / subjSolid;
  final warmRatio = subjSolid == 0 ? 0.0 : subjWarm / subjSolid;
  final subjGradDensity = subjSolid == 0 ? 0.0 : subjGrad / subjSolid;
  final subjectCoverage = n == 0 ? 0.0 : subjSolid / n;
  final minHuePx = math.max(4, (subjSolid * 0.025).round());
  final distinctHues = hueBins.where((cnt) => cnt >= minHuePx).length;
  final bw = maxX >= minX ? (maxX - minX + 1) : 0;
  final bh = maxY >= minY ? (maxY - minY + 1) : 0;
  final aspect = bh == 0 ? 1.0 : bw / bh;

  final isMascotIllustration =
      subjGradDensity >= 0.18 &&
      ((distinctHues >= 3) || (distinctHues >= 2 && warmRatio >= 0.08));

  final suspectFullImageWithoutSource =
      originalSourceUnavailable &&
      hasPlate &&
      plateIsNeutral &&
      subjectCoverage >= 0.30 &&
      subjGradDensity >= 0.18 &&
      (warmRatio >= 0.14 || distinctHues >= 3);

  return _UncompositedIcon(
    width: width,
    height: height,
    isFullImage: false,
    hasPlate: hasPlate,
    plateIsNeutral: plateIsNeutral,
    plateOkL: plateOk.$1,
    plateOkA: plateOk.$2,
    plateOkB: plateOk.$3,
    srcPlateA: (plateA8.clamp(1, 254) / 255.0).clamp(0.01, 0.996),
    semiTransparentPlate: hasPlate && plateIsNeutral && (plateA8 / 255.0) < 0.93,
    sourcePolarity: sourcePolarity,
    isMascotIllustration: isMascotIllustration,
    suspectFullImageWithoutSource: suspectFullImageWithoutSource,
    chromaRatio: chromaRatio,
    subjectCoverage: subjectCoverage,
    aspect: aspect,
    subjSolidCount: subjSolid,
    fgR: cleanR,
    fgG: cleanG,
    fgB: cleanB,
    fgA: fgA,
    plateMask: plateMask,
    okL: okL,
    okA: okA,
    okB: okB,
    okC: okC,
    isNeutralPx: isNeutralPx,
  );
}

IconCounterpartResult _renderCounterpartFromUncomposited({
  required Uint8List srcRgba,
  required _UncompositedIcon u,
  required bool targetDark,
  required List<int> targetPlateRgba,
  required IconThemeTransformMode modeOverride,
}) {
  final w = u.width;
  final h = u.height;
  final n = w * h;

  if (u.isFullImage || modeOverride == IconThemeTransformMode.fullImageShapeOnly) {
    final out = Uint8List.fromList(srcRgba.sublist(0, n * 4));
    return IconCounterpartResult(
      rgba: out,
      width: w,
      height: h,
      pngBytes: encodeRgbaPng(w, h, out),
      qa: IconThemeQaMetrics(
        sourcePolarity: u.sourcePolarity,
        targetDark: targetDark,
        hasPlate: true,
        semanticClass: IconSemanticClass.fullImageArtwork,
        appliedMode: IconThemeTransformMode.fullImageShapeOnly,
        contrastRatio: 4.5,
        borderContrastRatio: 4.5,
        perceptualSeparation: 0.45,
        dominantDeltaL: 0.35,
        invisiblePixelRatio: 0.0,
        silhouetteDelta: 0.0,
        chromaticHueDeltaDeg: 0.0,
        chromaticLightnessDelta: 0.0,
        chromaticChromaDelta: 0.0,
        internalNeutralInvertedRatio: 0.0,
        uncertainSemantics: false,
        needsReview: false,
        reviewReason: '',
        reviewDetail: '',
      ),
    );
  }

  final isPrePlatedOrBareChromatic =
      modeOverride == IconThemeTransformMode.auto &&
      ((u.hasPlate && !u.plateIsNeutral) ||
          (!u.hasPlate && u.chromaRatio >= 0.14));

  if (modeOverride == IconThemeTransformMode.exclude ||
      modeOverride == IconThemeTransformMode.keepOriginal ||
      isPrePlatedOrBareChromatic) {
    final out = Uint8List.fromList(srcRgba.sublist(0, n * 4));
    final sem = (u.hasPlate && !u.plateIsNeutral)
        ? IconSemanticClass.prePlated
        : (!u.hasPlate
              ? IconSemanticClass.realTransparent
              : IconSemanticClass.chromaticGlyphOnPlate);
    final appMode = modeOverride == IconThemeTransformMode.exclude
        ? IconThemeTransformMode.exclude
        : IconThemeTransformMode.keepOriginal;
    return IconCounterpartResult(
      rgba: out,
      width: w,
      height: h,
      pngBytes: encodeRgbaPng(w, h, out),
      qa: IconThemeQaMetrics(
        sourcePolarity: u.sourcePolarity,
        targetDark: targetDark,
        hasPlate: u.hasPlate,
        semanticClass: sem,
        appliedMode: appMode,
        contrastRatio: 4.5,
        borderContrastRatio: 4.5,
        perceptualSeparation: 0.40,
        dominantDeltaL: 0.30,
        invisiblePixelRatio: 0.0,
        silhouetteDelta: 0.0,
        chromaticHueDeltaDeg: 0.0,
        chromaticLightnessDelta: 0.0,
        chromaticChromaDelta: 0.0,
        internalNeutralInvertedRatio: 0.0,
        uncertainSemantics: false,
        needsReview: false,
        reviewReason: '',
        reviewDetail: '',
      ),
    );
  }

  final alreadyTarget =
      (targetDark && u.sourcePolarity == IconPolarity.dark) ||
      (!targetDark && u.sourcePolarity == IconPolarity.light);

  final workR = Float32List.fromList(u.fgR);
  final workG = Float32List.fromList(u.fgG);
  final workB = Float32List.fromList(u.fgB);
  final workA = Float32List.fromList(u.fgA);

  // Connected-component topology on neutral pixels of the extracted glyph
  final visited = Uint8List(n);
  final invertMask = Uint8List(n);
  final enclosedNeutralPx = Uint8List(n);
  final interiorRemovedMask = Uint8List(n);
  final interiorUncertainMask = Uint8List(n);
  final q = Queue<int>();
  var anyExposedConverted = false;
  var mascotExposedClashingPx = 0;
  var totalEnclosedPx = 0;
  var interiorRemovedPx = 0;
  var interiorUncertainPx = 0;
  var trappedPlateLeftPx = 0;

  final forcePlateOnly = modeOverride == IconThemeTransformMode.plateOnly;
  final forceInvertExposed =
      modeOverride == IconThemeTransformMode.invertNeutralGlyph;
  final holeSolidThr = (u.semiTransparentPlate && u.srcPlateA <= 0.30)
      ? 0.15
      : 0.35;

  for (var i = 0; i < n; i++) {
    if (u.isNeutralPx[i] == 0 || visited[i] == 1) continue;
    final comp = <int>[];
    visited[i] = 1;
    q.add(i);
    var plateBorder = 0, chromaBorder = 0, darkInteriorBorder = 0, solidCnt = 0;
    final adjHueBins = List<bool>.filled(12, false);
    var sumL = 0.0;

    while (q.isNotEmpty) {
      final cur = q.removeFirst();
      comp.add(cur);
      if (u.fgA[cur] >= holeSolidThr) {
        sumL += u.okL[cur];
        solidCnt++;
      }
      final x = cur % w;
      final y = cur ~/ w;
      void checkNb(int j) {
        if (u.isNeutralPx[j] == 1) {
          if (visited[j] == 0) {
            visited[j] = 1;
            q.add(j);
          }
          if (u.okL[j] < 0.35 && u.fgA[j] >= 0.35 && u.okL[cur] >= 0.65) {
            darkInteriorBorder++;
          }
        } else if (u.fgA[j] < 0.08) {
          plateBorder++;
        } else if (u.okC[j] >= 0.062 && u.fgA[j] >= 0.20) {
          chromaBorder++;
          final ang = math.atan2(u.okB[j], u.okA[j]);
          final bin = (((ang + math.pi) / (2.0 * math.pi)) * 12.0)
              .floor()
              .clamp(0, 11);
          adjHueBins[bin] = true;
        }
      }

      if (x > 0) checkNb(cur - 1);
      if (x + 1 < w) checkNb(cur + 1);
      if (y > 0) checkNb(cur - w);
      if (y + 1 < h) checkNb(cur + w);
    }

    final totalBorder = plateBorder + chromaBorder;
    final exposedRatio = totalBorder == 0 ? 1.0 : plateBorder / totalBorder;

    if (exposedRatio < 0.12) {
      if (solidCnt >= 4 && u.hasPlate && u.plateIsNeutral) {
        final meanLEnc = sumL / solidCnt;
        var dSum = 0.0, aSum = 0.0;
        var unifCnt = 0;
        for (final idx in comp) {
          if (u.fgA[idx] >= holeSolidThr) {
            final dl = u.okL[idx] - u.plateOkL;
            final da = u.okA[idx] - u.plateOkA;
            final db = u.okB[idx] - u.plateOkB;
            dSum += math.sqrt(dl * dl + da * da + db * db);
            aSum += srcRgba[idx * 4 + 3] / 255.0;
            if ((u.okL[idx] - meanLEnc).abs() <= 0.045) unifCnt++;
          }
        }
        final plateColorDist = dSum / solidCnt;
        final meanSrcA = aSum / solidCnt;
        final uniformity = unifCnt / solidCnt;
        final areaRatio = solidCnt / math.max(1, u.subjSolidCount);
        final safeRemove = plateColorDist < 0.20 &&
            uniformity >= 0.62 &&
            ((!u.semiTransparentPlate &&
                    !u.isMascotIllustration &&
                    areaRatio >= 0.01 &&
                    areaRatio <= 0.35) ||
                (u.semiTransparentPlate && meanSrcA <= u.srcPlateA + 0.42));
        if (safeRemove && !forcePlateOnly) {
          for (final idx in comp) {
            workA[idx] = 0.0;
            interiorRemovedMask[idx] = 1;
          }
          interiorRemovedPx += solidCnt;
          continue;
        } else if (safeRemove && forcePlateOnly) {
          trappedPlateLeftPx += solidCnt;
        } else if (plateColorDist < 0.24 &&
            uniformity >= 0.72 &&
            areaRatio >= 0.02 &&
            (!u.semiTransparentPlate || meanSrcA <= u.srcPlateA + 0.42)) {
          for (final idx in comp) {
            interiorUncertainMask[idx] = 1;
          }
          interiorUncertainPx += solidCnt;
        }
      }
      for (final idx in comp) {
        enclosedNeutralPx[idx] = 1;
        if (u.fgA[idx] >= 0.35) totalEnclosedPx++;
      }
      continue;
    }

    if (solidCnt < 4) continue;
    final meanL = sumL / solidCnt;
    final pureNeutralIcon = u.chromaRatio < 0.14;
    var adjDistinctHues = 0;
    int? lastBin;
    for (var bIdx = 0; bIdx < 12; bIdx++) {
      if (!adjHueBins[bIdx]) continue;
      if (lastBin != null) {
        final dBin = (bIdx - lastBin).abs();
        final circ = math.min(dBin, 12 - dBin);
        if (circ >= 2) {
          adjDistinctHues++;
          lastBin = bIdx;
        }
      } else {
        adjDistinctHues++;
        lastBin = bIdx;
      }
    }
    final isTiktokLike = !targetDark &&
        meanL >= 0.78 &&
        solidCnt >= 12 &&
        adjDistinctHues >= 2 &&
        darkInteriorBorder == 0;
    final isGboardLike = !targetDark &&
        meanL >= 0.56 &&
        solidCnt >= 12 &&
        adjDistinctHues >= 2 &&
        darkInteriorBorder == 0;
    final minExpRatio = pureNeutralIcon
        ? 0.30
        : isTiktokLike
        ? 0.12
        : isGboardLike
        ? 0.16
        : (targetDark && meanL <= 0.24 && solidCnt >= 12 ? 0.16 : 0.68);
    final clashesNewPlate = pureNeutralIcon
        ? ((!targetDark && meanL >= 0.50) || (targetDark && meanL <= 0.48))
        : ((!targetDark && meanL >= 0.56) || (targetDark && meanL <= 0.40));

    if (!alreadyTarget &&
        exposedRatio >= minExpRatio &&
        clashesNewPlate &&
        !forcePlateOnly) {
      if ((u.isMascotIllustration ||
              (!pureNeutralIcon && darkInteriorBorder >= 6)) &&
          !forceInvertExposed) {
        mascotExposedClashingPx += solidCnt;
      } else {
        anyExposedConverted = true;
        for (final idx in comp) {
          invertMask[idx] = 1;
        }
      }
    } else if (!alreadyTarget && forceInvertExposed && exposedRatio >= 0.30) {
      anyExposedConverted = true;
      for (final idx in comp) {
        invertMask[idx] = 1;
      }
    }
  }

  // Monotonic gradient-reconstructing neutral conversion
  for (var i = 0; i < n; i++) {
    if (invertMask[i] == 0) continue;
    final L = u.okL[i].toDouble();
    final C = u.okC[i].toDouble();
    final chromaW = ((C - 0.025) / 0.037).clamp(0.0, 1.0);
    final double targetL;
    if (!targetDark) {
      if (L >= 0.45) {
        final t = ((1.0 - L) / 0.55).clamp(0.0, 1.0);
        targetL = 0.08 + 0.38 * math.pow(t, 1.05);
      } else {
        targetL = 0.14 + (L / 0.45) * 0.30;
      }
    } else if (L <= 0.55) {
      final t = (L / 0.55).clamp(0.0, 1.0);
      targetL = 0.94 - 0.36 * math.pow(t, 0.95);
    } else {
      targetL = 0.56 + ((L - 0.55) / 0.45) * 0.34;
    }
    final finL = (targetL * (1.0 - chromaW) + L * chromaW).clamp(0.04, 0.98);
    final rgb = _oklabToSrgbGamutSafe(
      finL,
      u.okA[i] * chromaW,
      u.okB[i] * chromaW,
    );
    workR[i] = rgb.$1;
    workG[i] = rgb.$2;
    workB[i] = rgb.$3;
  }

  // Bidirectional OKLCh lightness adaptation:
  // - On light plates (!targetDark): gently darken bright/pastel colours (L > 0.58)
  // - On dark plates (targetDark): gently lift very dark colours (L < 0.42)
  var chromaDlSum = 0.0;
  var chromaAdjCnt = 0;
  var chromaHueMaxDeg = 0.0;
  if (!forcePlateOnly) {
    for (var i = 0; i < n; i++) {
      if (workA[i] < 0.06 || invertMask[i] == 1 || enclosedNeutralPx[i] == 1) {
        continue;
      }
      if (u.okC[i] < 0.055) continue;
      double newL = u.okL[i];
      double cBoost = 1.0;
      var changed = false;
      if (!targetDark && u.okL[i] > 0.54) {
        final excess = ((u.okL[i] - 0.54) / 0.46).clamp(0.0, 1.0);
        final isYellowGreen =
            u.okB[i] > 0.04 && u.okA[i] >= -0.14 && u.okA[i] <= 0.12;
        final drop = (isYellowGreen
                ? (u.isMascotIllustration ? 0.12 : 0.25)
                : (u.isMascotIllustration ? 0.14 : 0.27)) *
            excess;
        if (drop > 0.002) {
          newL = isYellowGreen
              ? (u.okL[i] - drop).clamp(0.46, 0.90)
              : (u.okL[i] - drop).clamp(0.38, 0.90);
          cBoost = isYellowGreen
              ? (1.0 + 0.18 * excess)
              : (1.0 + 0.12 * excess);
          changed = true;
        }
      } else if (targetDark && u.okL[i] < 0.42) {
        final deficit = ((0.42 - u.okL[i]) / 0.42).clamp(0.0, 1.0);
        final lift = (u.isMascotIllustration ? 0.08 : 0.16) * deficit;
        if (lift > 0.002) {
          newL = (u.okL[i] + lift).clamp(0.22, 0.62);
          cBoost = 1.0 + 0.10 * deficit;
          changed = true;
        }
      }
      if (!changed) continue;
      final rgb = _oklabToSrgbGamutSafe(
        newL,
        u.okA[i] * cBoost,
        u.okB[i] * cBoost,
      );
      final outOk = _rgbFloatToOklab(rgb.$1, rgb.$2, rgb.$3);
      final hSrc = math.atan2(u.okB[i], u.okA[i]);
      final hOut = math.atan2(outOk.$3, outOk.$2);
      var dh = ((hOut - hSrc).abs() * 180.0 / math.pi);
      if (dh > 180.0) dh = 360.0 - dh;
      chromaDlSum += (outOk.$1 - u.okL[i]).abs();
      chromaAdjCnt++;
      if (dh > chromaHueMaxDeg) chromaHueMaxDeg = dh;
      workR[i] = rgb.$1;
      workG[i] = rgb.$2;
      workB[i] = rgb.$3;
    }
  }
  final chromaLightnessDelta =
      chromaAdjCnt == 0 ? 0.0 : chromaDlSum / chromaAdjCnt;

  final semanticClass = !u.hasPlate
      ? IconSemanticClass.realTransparent
      : u.isMascotIllustration
      ? IconSemanticClass.mascotOrIllustration
      : (u.chromaRatio < 0.14 &&
                totalEnclosedPx * 20 < math.max(1, u.subjSolidCount))
      ? ((u.aspect >= 1.85 || u.aspect <= 0.55)
            ? IconSemanticClass.wordmark
            : IconSemanticClass.neutralGlyphOnPlate)
      : (u.chromaRatio >= 0.14 &&
                u.chromaRatio < 0.55 &&
                totalEnclosedPx * 25 >= u.subjSolidCount)
      ? IconSemanticClass.badge
      : IconSemanticClass.chromaticGlyphOnPlate;

  final appliedMode = forcePlateOnly
      ? IconThemeTransformMode.plateOnly
      : (forceInvertExposed ||
                anyExposedConverted ||
                semanticClass == IconSemanticClass.neutralGlyphOnPlate ||
                semanticClass == IconSemanticClass.wordmark)
      ? IconThemeTransformMode.invertNeutralGlyph
      : IconThemeTransformMode.plateOnly;

  // Exact Porter-Duff SrcOver re-compositing onto the REAL pack plate (0.0 px geometry drift!)
  final tpR = targetPlateRgba[0] / 255.0;
  final tpG = targetPlateRgba[1] / 255.0;
  final tpB = targetPlateRgba[2] / 255.0;
  final tpA = targetPlateRgba[3] / 255.0;

  final out = Uint8List(n * 4);
  for (var i = 0; i < n; i++) {
    final o = i * 4;
    final pm = (u.hasPlate && u.plateIsNeutral) ? u.plateMask[i] : 0.0;
    final fa = workA[i];
    if (pm <= 0.0 && fa <= 0.0) continue;
    final ba = tpA * pm;
    final oa = fa + ba * (1.0 - fa);
    if (oa <= 1e-4) continue;
    final r = (workR[i] * fa + tpR * ba * (1.0 - fa)) / oa;
    final g = (workG[i] * fa + tpG * ba * (1.0 - fa)) / oa;
    final b = (workB[i] * fa + tpB * ba * (1.0 - fa)) / oa;
    out[o] = (r.clamp(0.0, 1.0) * 255.0).round();
    out[o + 1] = (g.clamp(0.0, 1.0) * 255.0).round();
    out[o + 2] = (b.clamp(0.0, 1.0) * 255.0).round();
    out[o + 3] = (oa.clamp(0.0, 1.0) * 255.0).round();
  }

  // Visual-defect QA against target plate
  final phoneBg = targetDark ? 0.0 : 240.0 / 255.0;
  final refR = (u.hasPlate && u.plateIsNeutral)
      ? tpR * tpA + phoneBg * (1.0 - tpA)
      : phoneBg;
  final refG = (u.hasPlate && u.plateIsNeutral)
      ? tpG * tpA + phoneBg * (1.0 - tpA)
      : phoneBg;
  final refB = (u.hasPlate && u.plateIsNeutral)
      ? tpB * tpA + phoneBg * (1.0 - tpA)
      : phoneBg;
  final refLum = _relativeLuminance(refR, refG, refB);
  final refOk = _rgbFloatToOklab(refR, refG, refB);

  final domContrasts = <double>[];
  final domDes = <double>[];
  final domDls = <double>[];
  final chrContrasts = <double>[];
  final chrDes = <double>[];
  final chrDls = <double>[];
  final borderContrasts = <double>[];

  var exposedSolid = 0,
      exposedInvisible = 0,
      exposedGreyTotal = 0,
      exposedGreyBlended = 0,
      preservedGreyCnt = 0,
      borderTotal = 0,
      borderDefect = 0;

  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = y * w + x;
      final fa = u.fgA[i];
      if (fa < 0.25) continue;
      if (enclosedNeutralPx[i] == 1) {
        if (u.okC[i] < 0.062 && u.okL[i] >= 0.14 && u.okL[i] <= 0.88) {
          preservedGreyCnt++;
        }
        continue;
      }

      final touchesPlate =
          x == 0 ||
          y == 0 ||
          x + 1 == w ||
          y + 1 == h ||
          u.fgA[i - 1] < 0.10 ||
          u.fgA[i + 1] < 0.10 ||
          u.fgA[i - w] < 0.10 ||
          u.fgA[i + w] < 0.10;

      final cr = workR[i] * fa + refR * (1.0 - fa);
      final cg = workG[i] * fa + refG * (1.0 - fa);
      final cb = workB[i] * fa + refB * (1.0 - fa);
      final cLum = _relativeLuminance(cr, cg, cb);
      final cRat = _contrastRatio(cLum, refLum);
      final cOk = _rgbFloatToOklab(cr, cg, cb);
      final dl = (cOk.$1 - refOk.$1).abs();
      final de = math.sqrt(
        math.pow(cOk.$1 - refOk.$1, 2) +
            math.pow(cOk.$2 - refOk.$2, 2) +
            math.pow(cOk.$3 - refOk.$3, 2),
      );

      if (touchesPlate && !targetDark) {
        borderTotal++;
        final o = i * 4;
        final outOk = _rgb8ToOklabFast(out[o], out[o + 1], out[o + 2]);
        if (u.okL[i] > 0.48 &&
            outOk.$1 < u.okL[i] - 0.18 &&
            invertMask[i] == 0) {
          borderDefect++;
        }
      }

      if (fa >= 0.75) {
        exposedSolid++;
        domContrasts.add(cRat);
        domDes.add(de);
        domDls.add(dl);
        final isGrey = u.okC[i] < 0.062;
        if (isGrey) {
          exposedGreyTotal++;
          if (invertMask[i] == 0 && u.okL[i] >= 0.14 && u.okL[i] <= 0.88) {
            preservedGreyCnt++;
          }
        } else {
          chrContrasts.add(cRat);
          chrDes.add(de);
          chrDls.add(dl);
        }
        if (touchesPlate) borderContrasts.add(cRat);
        if (cRat < kQaInvisiblePixelContrast &&
            de < kQaInvisiblePixelPerceptualDelta) {
          exposedInvisible++;
          if (isGrey) exposedGreyBlended++;
        }
      }
    }
  }

  double pct(List<double> vals, double q, double fb) {
    if (vals.isEmpty) return fb;
    final s = List<double>.of(vals)..sort();
    return s[((s.length - 1) * q).round().clamp(0, s.length - 1)];
  }

  final minorGreys =
      u.chromaRatio >= 0.30 &&
      exposedSolid > 0 &&
      (exposedGreyTotal / exposedSolid) < 0.30 &&
      (exposedGreyBlended / exposedSolid) < 0.10 &&
      chrContrasts.length >= 16;

  final domC = pct(minorGreys ? chrContrasts : domContrasts, 0.50, 4.5);
  final borC = borderContrasts.isEmpty
      ? domC
      : pct(borderContrasts, 0.50, domC);
  final pSep = pct(minorGreys ? chrDes : domDes, 0.50, 0.35);
  final dDl = pct(minorGreys ? chrDls : domDls, 0.50, 0.30);

  final blendedGreyRatio = exposedSolid == 0
      ? 0.0
      : exposedGreyBlended / exposedSolid;
  final effInv = minorGreys
      ? (exposedInvisible - exposedGreyBlended).clamp(0, exposedSolid)
      : exposedInvisible;
  final invRatio = exposedSolid == 0 ? 0.0 : effInv / exposedSolid;
  final preservedGreyRatio = u.subjSolidCount == 0
      ? 0.0
      : preservedGreyCnt / u.subjSolidCount;
  final borderDefectRatio = borderTotal == 0 ? 0.0 : borderDefect / borderTotal;

  final interiorRemovedRatio =
      interiorRemovedPx / math.max(1, u.subjSolidCount);
  final interiorPreservedRatio =
      totalEnclosedPx / math.max(1, u.subjSolidCount);
  final interiorUncertainRatio =
      interiorUncertainPx / math.max(1, u.subjSolidCount);
  final trappedPlateLeftRatio =
      trappedPlateLeftPx / math.max(1, u.subjSolidCount);

  final pureNeutral = u.chromaRatio < 0.14;
  var reviewReason = '';
  var reviewDetail = '';

  if (u.suspectFullImageWithoutSource) {
    reviewReason = 'full_image_source_missing';
    reviewDetail = '';
  } else if (trappedPlateLeftRatio >= 0.03) {
    reviewReason = u.semiTransparentPlate
        ? 'trapped_grey_hole'
        : 'trapped_plate_unremoved';
    reviewDetail = '${(trappedPlateLeftRatio * 100).round()}%';
  } else if (interiorUncertainRatio >= 0.02) {
    reviewReason = 'uncertain_interior';
    reviewDetail = '${(interiorUncertainRatio * 100).round()}%';
  } else if (mascotExposedClashingPx > 0 &&
      (mascotExposedClashingPx / math.max(1, u.subjSolidCount)) >= 0.12) {
    final pctVal =
        ((mascotExposedClashingPx / math.max(1, u.subjSolidCount)) * 100)
            .round();
    reviewReason = 'invisible_details';
    reviewDetail = '$pctVal%';
  } else if (blendedGreyRatio >= 0.10) {
    reviewReason = 'invisible_details';
    reviewDetail = '${(blendedGreyRatio * 100).round()}%';
  } else if (pureNeutral && domC < kQaMinContrastRatio) {
    reviewReason = 'low_contrast';
    reviewDetail = '${domC.toStringAsFixed(1)}:1';
  } else if (!pureNeutral && !targetDark && domC < 2.60) {
    reviewReason = 'low_contrast';
    reviewDetail = '${domC.toStringAsFixed(1)}:1';
  } else if (!pureNeutral && (domC < 1.65 && pSep < 0.23)) {
    reviewReason = 'low_contrast';
    reviewDetail = '${domC.toStringAsFixed(1)}:1';
  } else if (invRatio > kQaMaxInvisiblePixelRatio) {
    reviewReason = 'invisible_details';
    reviewDetail = '${(invRatio * 100).round()}%';
  } else if (borderDefectRatio > 0.05) {
    reviewReason = 'low_contrast';
    reviewDetail = '${(borderDefectRatio * 100).round()}%';
  }

  return IconCounterpartResult(
    rgba: out,
    width: w,
    height: h,
    pngBytes: encodeRgbaPng(w, h, out),
    qa: IconThemeQaMetrics(
      sourcePolarity: u.sourcePolarity,
      targetDark: targetDark,
      hasPlate: u.hasPlate,
      semanticClass: semanticClass,
      appliedMode: appliedMode,
      contrastRatio: domC,
      borderContrastRatio: borC,
      perceptualSeparation: pSep,
      dominantDeltaL: dDl,
      preservedInternalGreyRatio: preservedGreyRatio,
      blendedGreyRatio: blendedGreyRatio,
      borderDefectRatio: borderDefectRatio,
      interiorRemovedRatio: interiorRemovedRatio,
      interiorPreservedRatio: interiorPreservedRatio,
      interiorUncertainRatio: interiorUncertainRatio,
      invisiblePixelRatio: invRatio,
      silhouetteDelta: 0.0,
      chromaticHueDeltaDeg: chromaHueMaxDeg,
      chromaticLightnessDelta: chromaLightnessDelta,
      chromaticChromaDelta: 0.0,
      internalNeutralInvertedRatio: 0.0,
      uncertainSemantics: false,
      needsReview: reviewReason.isNotEmpty,
      reviewReason: reviewReason,
      reviewDetail: reviewDetail,
    ),
  );
}

/// Pure-Dart WYSIWYG counterpart generator operating directly on RGBA pixels.
IconCounterpartResult generateCounterpartRgba({
  required Uint8List rgba,
  required int width,
  required int height,
  required bool targetDark,
  double? plateOpacityOverride,
  List<int>? targetPlateRgbaOverride,
  IconThemeTransformMode modeOverride = IconThemeTransformMode.auto,
  bool hintFullBleed = false,
  bool originalSourceUnavailable = false,
  bool? packSourceIsDarkHint,
}) {
  final u = _uncompositeAndAnalyze(
    rgba: rgba,
    width: width,
    height: height,
    hintFullBleed: hintFullBleed,
    originalSourceUnavailable: originalSourceUnavailable,
    packSourceIsDarkHint: packSourceIsDarkHint,
  );
  final targetPlate = targetPlateRgbaOverride ??
      [
        targetDark ? 0 : 0xF6,
        targetDark ? 0 : 0xF6,
        targetDark ? 0 : 0xF8,
        plateOpacityOverride != null
            ? (plateOpacityOverride.clamp(0.0, 1.0) * 255.0).round()
            : (targetDark ? kDefaultDarkPlateAlpha : kDefaultLightPlateAlpha),
      ];
  return _renderCounterpartFromUncomposited(
    srcRgba: rgba,
    u: u,
    targetDark: targetDark,
    targetPlateRgba: targetPlate,
    modeOverride: modeOverride,
  );
}

/// Single-pass pair generator: decodes & analyzes ONCE, detects source polarity
/// automatically, and renders ONLY the missing opposite polarity!
IconCounterpartPairResult generateCounterpartPairSinglePassRgba({
  required Uint8List packPngBytes,
  required Uint8List rgba,
  required int width,
  required int height,
  required List<int> darkPlateRgba,
  required List<int> lightPlateRgba,
  IconThemeTransformMode modeOverride = IconThemeTransformMode.auto,
  bool hintFullBleed = false,
  bool originalSourceUnavailable = false,
  bool packSourceIsDarkHint = true,
}) {
  final u = _uncompositeAndAnalyze(
    rgba: rgba,
    width: width,
    height: height,
    hintFullBleed: hintFullBleed,
    originalSourceUnavailable: originalSourceUnavailable,
    packSourceIsDarkHint: packSourceIsDarkHint,
  );
  final srcIsDark = switch (u.sourcePolarity) {
    IconPolarity.dark => true,
    IconPolarity.light => false,
    IconPolarity.neutral => packSourceIsDarkHint,
  };
  final targetDark = !srcIsDark;
  final res = _renderCounterpartFromUncomposited(
    srcRgba: rgba,
    u: u,
    targetDark: targetDark,
    targetPlateRgba: targetDark ? darkPlateRgba : lightPlateRgba,
    modeOverride: modeOverride,
  );
  final isIdentical =
      res.qa.appliedMode == IconThemeTransformMode.fullImageShapeOnly ||
      res.qa.appliedMode == IconThemeTransformMode.keepOriginal;
  return IconCounterpartPairResult(
    sourceIsDark: srcIsDark,
    darkPng: isIdentical
        ? packPngBytes
        : (srcIsDark ? packPngBytes : res.pngBytes),
    lightPng: isIdentical
        ? packPngBytes
        : (srcIsDark ? res.pngBytes : packPngBytes),
    qa: res.qa,
    width: width,
    height: height,
  );
}

Future<IconCounterpartPairResult> generateCounterpartPairSinglePassFromPng(
  Uint8List pngBytes, {
  required List<int> darkPlateRgba,
  required List<int> lightPlateRgba,
  IconThemeTransformMode modeOverride = IconThemeTransformMode.auto,
  bool hintFullBleed = false,
  bool originalSourceUnavailable = false,
  bool packSourceIsDarkHint = true,
  bool useIsolate = true,
}) async {
  final dec = await decodePngToRgba(pngBytes);
  final req = _SinglePairReq(
    packPngBytes: pngBytes,
    rgba: dec.rgba,
    width: dec.width,
    height: dec.height,
    darkPlateRgba: darkPlateRgba,
    lightPlateRgba: lightPlateRgba,
    modeOverride: modeOverride,
    hintFullBleed: hintFullBleed,
    originalSourceUnavailable: originalSourceUnavailable,
    packSourceIsDarkHint: packSourceIsDarkHint,
  );
  if (useIsolate) return compute(_runSinglePairIsolate, req);
  return _runSinglePairIsolate(req);
}

class _SinglePairReq {
  const _SinglePairReq({
    required this.packPngBytes,
    required this.rgba,
    required this.width,
    required this.height,
    required this.darkPlateRgba,
    required this.lightPlateRgba,
    required this.modeOverride,
    required this.hintFullBleed,
    required this.originalSourceUnavailable,
    required this.packSourceIsDarkHint,
  });

  final Uint8List packPngBytes;
  final Uint8List rgba;
  final int width;
  final int height;
  final List<int> darkPlateRgba;
  final List<int> lightPlateRgba;
  final IconThemeTransformMode modeOverride;
  final bool hintFullBleed;
  final bool originalSourceUnavailable;
  final bool packSourceIsDarkHint;
}

IconCounterpartPairResult _runSinglePairIsolate(_SinglePairReq r) =>
    generateCounterpartPairSinglePassRgba(
      packPngBytes: r.packPngBytes,
      rgba: r.rgba,
      width: r.width,
      height: r.height,
      darkPlateRgba: r.darkPlateRgba,
      lightPlateRgba: r.lightPlateRgba,
      modeOverride: r.modeOverride,
      hintFullBleed: r.hintFullBleed,
      originalSourceUnavailable: r.originalSourceUnavailable,
      packSourceIsDarkHint: r.packSourceIsDarkHint,
    );

/// Generates a light or dark counterpart from PNG bytes, running pixel math off
/// the UI thread via [compute].
Future<IconCounterpartResult> generateCounterpartFromPng(
  Uint8List pngBytes, {
  required bool targetDark,
  double? plateOpacityOverride,
  IconThemeTransformMode modeOverride = IconThemeTransformMode.auto,
  bool hintFullBleed = false,
  bool originalSourceUnavailable = false,
  bool? packSourceIsDarkHint,
  bool useIsolate = true,
}) async {
  final dec = await decodePngToRgba(pngBytes);
  final req = _CounterpartReq(
    rgba: dec.rgba,
    width: dec.width,
    height: dec.height,
    targetDark: targetDark,
    plateOpacityOverride: plateOpacityOverride,
    modeOverride: modeOverride,
    hintFullBleed: hintFullBleed,
    originalSourceUnavailable: originalSourceUnavailable,
    packSourceIsDarkHint: packSourceIsDarkHint,
  );
  if (useIsolate) {
    return compute(_runCounterpartIsolate, req);
  }
  return _runCounterpartIsolate(req);
}

/// Extracts a clean foreground glyph PNG from an existing pack icon without
/// re-importing or cutting out full-image artwork.
Future<GlyphExtractionResult> extractGlyphFromPng(
  Uint8List pngBytes, {
  bool hintFullBleed = false,
  bool hintAlphaForeground = false,
  bool useIsolate = true,
}) async {
  final dec = await decodePngToRgba(pngBytes);
  final req = _GlyphReq(
    rgba: dec.rgba,
    width: dec.width,
    height: dec.height,
    hintFullBleed: hintFullBleed,
    hintAlphaForeground: hintAlphaForeground,
  );
  if (useIsolate) {
    return compute(_runGlyphIsolate, req);
  }
  return _runGlyphIsolate(req);
}

class _CounterpartReq {
  const _CounterpartReq({
    required this.rgba,
    required this.width,
    required this.height,
    required this.targetDark,
    required this.plateOpacityOverride,
    required this.modeOverride,
    required this.hintFullBleed,
    required this.originalSourceUnavailable,
    required this.packSourceIsDarkHint,
  });

  final Uint8List rgba;
  final int width;
  final int height;
  final bool targetDark;
  final double? plateOpacityOverride;
  final IconThemeTransformMode modeOverride;
  final bool hintFullBleed;
  final bool originalSourceUnavailable;
  final bool? packSourceIsDarkHint;
}

class _GlyphReq {
  const _GlyphReq({
    required this.rgba,
    required this.width,
    required this.height,
    required this.hintFullBleed,
    required this.hintAlphaForeground,
  });

  final Uint8List rgba;
  final int width;
  final int height;
  final bool hintFullBleed;
  final bool hintAlphaForeground;
}

IconCounterpartResult _runCounterpartIsolate(_CounterpartReq req) =>
    generateCounterpartRgba(
      rgba: req.rgba,
      width: req.width,
      height: req.height,
      targetDark: req.targetDark,
      plateOpacityOverride: req.plateOpacityOverride,
      modeOverride: req.modeOverride,
      hintFullBleed: req.hintFullBleed,
      originalSourceUnavailable: req.originalSourceUnavailable,
      packSourceIsDarkHint: req.packSourceIsDarkHint,
    );

GlyphExtractionResult _runGlyphIsolate(_GlyphReq req) => extractGlyphRgba(
  rgba: req.rgba,
  width: req.width,
  height: req.height,
  hintFullBleed: req.hintFullBleed,
  hintAlphaForeground: req.hintAlphaForeground,
);

/// Pure-Dart foreground glyph extractor for "Rigenera glyph" using exact
/// `SrcOver` plate un-compositing + 3x3 edge decontamination (zero grey holes,
/// zero black fringes!).
GlyphExtractionResult extractGlyphRgba({
  required Uint8List rgba,
  required int width,
  required int height,
  bool hintFullBleed = false,
  bool hintAlphaForeground = false,
}) {
  final n = width * height;
  if (hintAlphaForeground && !hintFullBleed) {
    final copy = Uint8List.fromList(rgba.sublist(0, n * 4));
    var cov = 0;
    for (var i = 0; i < n; i++) {
      if (copy[i * 4 + 3] >= 40) cov++;
    }
    return GlyphExtractionResult(
      semanticClass: IconSemanticClass.realTransparent,
      isFullImage: false,
      isAmbiguous: false,
      width: width,
      height: height,
      glyphRgba: copy,
      glyphPng: encodeRgbaPng(width, height, copy),
      subjectCoverage: n == 0 ? 0.0 : cov / n,
      note: 'alpha_foreground',
    );
  }

  final u = _uncompositeAndAnalyze(
    rgba: rgba,
    width: width,
    height: height,
    hintFullBleed: hintFullBleed,
  );

  if (u.isFullImage) {
    return GlyphExtractionResult(
      semanticClass: IconSemanticClass.fullImageArtwork,
      isFullImage: true,
      isAmbiguous: false,
      width: width,
      height: height,
      glyphRgba: null,
      glyphPng: null,
      subjectCoverage: 1.0,
      note: 'full_image_shape_only',
    );
  }

  if (!u.hasPlate) {
    final copy = Uint8List.fromList(rgba.sublist(0, n * 4));
    return GlyphExtractionResult(
      semanticClass: IconSemanticClass.realTransparent,
      isFullImage: false,
      isAmbiguous: false,
      width: width,
      height: height,
      glyphRgba: copy,
      glyphPng: encodeRgbaPng(width, height, copy),
      subjectCoverage: u.subjectCoverage,
      note: 'transparent_preserved',
    );
  }

  if (!u.plateIsNeutral) {
    final copy = Uint8List.fromList(rgba.sublist(0, n * 4));
    return GlyphExtractionResult(
      semanticClass: IconSemanticClass.prePlated,
      isFullImage: false,
      isAmbiguous: true,
      width: width,
      height: height,
      glyphRgba: copy,
      glyphPng: encodeRgbaPng(width, height, copy),
      subjectCoverage: u.subjectCoverage,
      note: 'non_neutral_plate',
    );
  }

  final out = Uint8List(n * 4);
  var kept = 0;
  for (var i = 0; i < n; i++) {
    final a = (u.fgA[i] * 255.0).round().clamp(0, 255);
    if (a < 8) continue;
    final o = i * 4;
    out[o] = (u.fgR[i].clamp(0.0, 1.0) * 255.0).round();
    out[o + 1] = (u.fgG[i].clamp(0.0, 1.0) * 255.0).round();
    out[o + 2] = (u.fgB[i].clamp(0.0, 1.0) * 255.0).round();
    out[o + 3] = a;
    if (a >= 40) kept++;
  }
  final cov = n == 0 ? 0.0 : kept / n;
  final ambiguous = cov < 0.015;
  final sem = u.isMascotIllustration
      ? IconSemanticClass.mascotOrIllustration
      : (u.chromaRatio < 0.14
            ? IconSemanticClass.neutralGlyphOnPlate
            : IconSemanticClass.chromaticGlyphOnPlate);

  return GlyphExtractionResult(
    semanticClass: sem,
    isFullImage: false,
    isAmbiguous: ambiguous,
    width: width,
    height: height,
    glyphRgba: out,
    glyphPng: encodeRgbaPng(width, height, out),
    subjectCoverage: cov,
    note: ambiguous ? 'ambiguous_glyph' : 'plate_stripped',
  );
}

/// Normalized visual delta in [0, 1] between two RGBA images (sampled on a 64x64 grid).
double measureRgbaDelta(
  Uint8List a,
  int wa,
  int ha,
  Uint8List b,
  int wb,
  int hb,
) {
  const g = 64;
  var diffSum = 0.0;
  var active = 0;
  for (var y = 0; y < g; y++) {
    final ya = ((y + 0.5) * ha / g).floor().clamp(0, ha - 1);
    final yb = ((y + 0.5) * hb / g).floor().clamp(0, hb - 1);
    for (var x = 0; x < g; x++) {
      final xa = ((x + 0.5) * wa / g).floor().clamp(0, wa - 1);
      final xb = ((x + 0.5) * wb / g).floor().clamp(0, wb - 1);
      final oa = (ya * wa + xa) * 4;
      final ob = (yb * wb + xb) * 4;
      final aa = a[oa + 3];
      final ab = b[ob + 3];
      if (aa < 8 && ab < 8) continue;
      active++;
      final da = (aa - ab).abs() / 255.0;
      final dr = ((a[oa] * aa - b[ob] * ab).abs()) / (255.0 * 255.0);
      final dg = ((a[oa + 1] * aa - b[ob + 1] * ab).abs()) / (255.0 * 255.0);
      final db = ((a[oa + 2] * aa - b[ob + 2] * ab).abs()) / (255.0 * 255.0);
      diffSum += (dr + dg + db + da) * 0.25;
    }
  }
  return active == 0 ? 0.0 : (diffSum / active).clamp(0.0, 1.0);
}

// ---------------------------------------------------------------------------
// Fast LUT-backed OKLab & sRGB math
// ---------------------------------------------------------------------------

final Float32List _srgbLut = () {
  final t = Float32List(256);
  for (var i = 0; i < 256; i++) {
    final c = i / 255.0;
    t[i] = c <= 0.04045
        ? c / 12.92
        : math.pow((c + 0.055) / 1.055, 2.4).toDouble();
  }
  return t;
}();

double _srgbToLinear(double c) =>
    c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _linearToSrgb(double c) => c <= 0.0031308
    ? 12.92 * c
    : (1.055 * math.pow(c.clamp(0.0, 1.0), 1.0 / 2.4) - 0.055);

double _cbrtPos(double x) => x <= 0 ? 0.0 : math.pow(x, 1.0 / 3.0).toDouble();

(double, double, double) _rgb8ToOklabFast(int r8, int g8, int b8) =>
    _linearToOklab(_srgbLut[r8], _srgbLut[g8], _srgbLut[b8]);

(double, double, double) _rgbFloatToOklab(double r, double g, double b) =>
    _linearToOklab(
      _srgbToLinear(r.clamp(0.0, 1.0)),
      _srgbToLinear(g.clamp(0.0, 1.0)),
      _srgbToLinear(b.clamp(0.0, 1.0)),
    );

(double, double, double) _linearToOklab(double lr, double lg, double lb) {
  final l = 0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb;
  final m = 0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb;
  final s = 0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb;

  final l_ = _cbrtPos(l);
  final m_ = _cbrtPos(m);
  final s_ = _cbrtPos(s);

  return (
    0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
    1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
    0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_,
  );
}

(double, double, double) _oklabToLinearSrgb(double L, double a, double b) {
  final l_ = L + 0.3963377774 * a + 0.2158037573 * b;
  final m_ = L - 0.1055613458 * a - 0.0638541728 * b;
  final s_ = L - 0.0894841775 * a - 1.2914855480 * b;

  final l = l_ * l_ * l_;
  final m = m_ * m_ * m_;
  final s = s_ * s_ * s_;

  return (
    4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
    -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
    -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
  );
}

(double, double, double) _oklabToSrgbGamutSafe(double L, double a, double b) {
  bool inGamut((double, double, double) rgb) =>
      rgb.$1 >= -1e-4 &&
      rgb.$1 <= 1.0001 &&
      rgb.$2 >= -1e-4 &&
      rgb.$2 <= 1.0001 &&
      rgb.$3 >= -1e-4 &&
      rgb.$3 <= 1.0001;

  var rgb = _oklabToLinearSrgb(L, a, b);
  if (!inGamut(rgb)) {
    var lo = 0.0;
    var hi = 1.0;
    for (var it = 0; it < 8; it++) {
      final mid = (lo + hi) * 0.5;
      final test = _oklabToLinearSrgb(L, a * mid, b * mid);
      if (inGamut(test)) {
        lo = mid;
        rgb = test;
      } else {
        hi = mid;
      }
    }
  }
  return (
    _linearToSrgb(rgb.$1.clamp(0.0, 1.0)),
    _linearToSrgb(rgb.$2.clamp(0.0, 1.0)),
    _linearToSrgb(rgb.$3.clamp(0.0, 1.0)),
  );
}

double _relativeLuminance(double r, double g, double b) =>
    0.2126 * _srgbToLinear(r) +
    0.7152 * _srgbToLinear(g) +
    0.0722 * _srgbToLinear(b);

double _contrastRatio(double l1, double l2) {
  final hi = math.max(l1, l2);
  final lo = math.min(l1, l2);
  return (hi + 0.05) / (lo + 0.05);
}

int _medianInt(List<int> list) {
  if (list.isEmpty) return 0;
  final sorted = List<int>.of(list)..sort();
  return sorted[sorted.length ~/ 2];
}

/// Fast 64-bit FNV-1a hash (returned as 16-char lowercase hex) for disk cache keys.
String fnv1a64Hex(List<int> bytes, [String salt = '']) {
  var h = 0xcbf29ce484222325;
  const prime = 0x100000001b3;
  for (final b in bytes) {
    h = ((h ^ (b & 0xff)) * prime) & 0xffffffffffffffff;
  }
  for (final c in salt.codeUnits) {
    h = ((h ^ (c & 0xff)) * prime) & 0xffffffffffffffff;
  }
  return h.toUnsigned(64).toRadixString(16).padLeft(16, '0');
}

/// Pure-Dart RGBA PNG encoder using dart:io zlib (zero external dependencies).
Uint8List encodeRgbaPng(int width, int height, Uint8List rgba) {
  final raw = BytesBuilder(copy: false);
  final stride = width * 4;
  for (var y = 0; y < height; y++) {
    raw.addByte(0);
    raw.add(Uint8List.sublistView(rgba, y * stride, (y + 1) * stride));
  }
  final compressed = zlib.encode(raw.toBytes());

  final out = BytesBuilder(copy: false);
  out.add(const [137, 80, 78, 71, 13, 10, 26, 10]);

  void writeChunk(String type, List<int> data) {
    final len = ByteData(4)..setUint32(0, data.length);
    final tb = type.codeUnits;
    final crc = _crc32(tb, data);
    final crcBytes = ByteData(4)..setUint32(0, crc);
    out
      ..add(len.buffer.asUint8List())
      ..add(tb)
      ..add(data)
      ..add(crcBytes.buffer.asUint8List());
  }

  final ihdr = ByteData(13)
    ..setUint32(0, width)
    ..setUint32(4, height)
    ..setUint8(8, 8)
    ..setUint8(9, 6)
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  writeChunk('IHDR', ihdr.buffer.asUint8List());
  writeChunk('IDAT', compressed);
  writeChunk('IEND', const []);
  return out.toBytes();
}

final List<int> _crcTable = () {
  final t = List<int>.filled(256, 0);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    t[n] = c;
  }
  return t;
}();

int _crc32(List<int> type, List<int> data) {
  var c = 0xffffffff;
  for (final b in type) {
    c = _crcTable[(c ^ b) & 0xff] ^ (c >>> 8);
  }
  for (final b in data) {
    c = _crcTable[(c ^ b) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) & 0xffffffff;
}
