import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Minimum number of active non-excluded icons required before relative
/// set-consistency comparison activates.
const int kConsistencyMinIcons = 5;

/// Share (70%) needed to declare a dominant style across the active set.
const double kConsistencyDominantShare = 0.70;

/// Downscaled analysis side (64x64) for fast, low-memory pixel statistics.
const int kConsistencySampleSize = 64;

/// Allowed periodic check intervals in hours (default 24h).
const List<int> kConsistencyPeriodicHoursOptions = [12, 24, 168];

/// Detected outer silhouette family of an icon.
enum SilhouetteType {
  transparentFree,
  circle,
  squircle,
  fullFrame,
  irregular,
}

/// Visual inconsistency category detected relative to the rest of the set.
enum ConsistencyAnomalyKind {
  missingBackground,
  unexpectedBackground,
  plateOpacityMismatch,
  scaleOrPaddingMismatch,
  shapeMismatch,
}

/// Non-destructive fix suggestion offered for user confirmation.
enum ConsistencyFixKind {
  applyPackStyle,
  reframeSubject,
  matchPlateShape,
  openEditor,
}

/// Compact per-icon visual metrics computed from a 64x64 RGBA sample.
class IconConsistencyMetrics {
  const IconConsistencyMetrics({
    required this.transparentRatio,
    required this.cornerAlphaMean,
    required this.plateCoverage,
    required this.plateAlphaMedian,
    required this.subjectScale,
    required this.subjectAspect,
    required this.paddingRatio,
    required this.centerOffset,
    required this.edgeClipRatio,
    required this.silhouetteType,
    this.centerDx = 0.0,
    this.centerDy = 0.0,
    this.subjectLeft = 0.0,
    this.subjectTop = 0.0,
    this.subjectRight = 1.0,
    this.subjectBottom = 1.0,
  });

  final double transparentRatio;
  final double cornerAlphaMean;
  final double plateCoverage;
  final double plateAlphaMedian;
  final double subjectScale;
  final double subjectAspect;
  final double paddingRatio;
  final double centerOffset;
  final double edgeClipRatio;
  final SilhouetteType silhouetteType;

  /// Signed horizontal/vertical centre offset relative to 0.5 (-left/+right, -up/+down).
  final double centerDx;
  final double centerDy;

  /// Normalized subject bounding box in `[0..1]` for UI guide overlays.
  final double subjectLeft;
  final double subjectTop;
  final double subjectRight;
  final double subjectBottom;

  bool get hasPlate => silhouetteType != SilhouetteType.transparentFree;

  /// Wordmarks or naturally narrow/tall emblems (aspect >= 2.0 or <= 0.5)
  /// get relaxed padding/scale checks to avoid false positives.
  bool get isWordmarkOrThin => subjectAspect >= 2.0 || subjectAspect <= 0.5;

  Map<String, Object?> toJson() => {
    'transparentRatio': transparentRatio,
    'cornerAlphaMean': cornerAlphaMean,
    'plateCoverage': plateCoverage,
    'plateAlphaMedian': plateAlphaMedian,
    'subjectScale': subjectScale,
    'subjectAspect': subjectAspect,
    'paddingRatio': paddingRatio,
    'centerOffset': centerOffset,
    'edgeClipRatio': edgeClipRatio,
    'silhouetteType': silhouetteType.name,
    'centerDx': centerDx,
    'centerDy': centerDy,
    'subjectLeft': subjectLeft,
    'subjectTop': subjectTop,
    'subjectRight': subjectRight,
    'subjectBottom': subjectBottom,
  };

  static IconConsistencyMetrics? fromJson(Map<String, dynamic> j) {
    try {
      final silName = j['silhouetteType'] as String?;
      final sil = SilhouetteType.values.firstWhere(
        (e) => e.name == silName,
        orElse: () => SilhouetteType.irregular,
      );
      return IconConsistencyMetrics(
        transparentRatio: (j['transparentRatio'] as num).toDouble(),
        cornerAlphaMean: (j['cornerAlphaMean'] as num).toDouble(),
        plateCoverage: (j['plateCoverage'] as num).toDouble(),
        plateAlphaMedian: (j['plateAlphaMedian'] as num).toDouble(),
        subjectScale: (j['subjectScale'] as num).toDouble(),
        subjectAspect: (j['subjectAspect'] as num?)?.toDouble() ?? 1.0,
        paddingRatio: (j['paddingRatio'] as num).toDouble(),
        centerOffset: (j['centerOffset'] as num).toDouble(),
        edgeClipRatio: (j['edgeClipRatio'] as num).toDouble(),
        silhouetteType: sil,
        centerDx: (j['centerDx'] as num?)?.toDouble() ?? 0.0,
        centerDy: (j['centerDy'] as num?)?.toDouble() ?? 0.0,
        subjectLeft: (j['subjectLeft'] as num?)?.toDouble() ?? 0.0,
        subjectTop: (j['subjectTop'] as num?)?.toDouble() ?? 0.0,
        subjectRight: (j['subjectRight'] as num?)?.toDouble() ?? 1.0,
        subjectBottom: (j['subjectBottom'] as num?)?.toDouble() ?? 1.0,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Measured difference between the current icon and a generated fix proposal.
class ConsistencyProposalDelta {
  const ConsistencyProposalDelta({
    required this.current,
    required this.proposed,
    required this.pixelDiffRatio,
  });

  final IconConsistencyMetrics current;
  final IconConsistencyMetrics proposed;

  /// Fraction (`0..1`) of sample pixels whose max RGBA channel changed > 12/255.
  final double pixelDiffRatio;

  double get scaleDelta => proposed.subjectScale - current.subjectScale;
  double get paddingDelta => proposed.paddingRatio - current.paddingRatio;
  double get plateAlphaDelta =>
      proposed.plateAlphaMedian - current.plateAlphaMedian;
  double get centerOffsetDelta =>
      proposed.centerOffset - current.centerOffset;
  bool get backgroundChanged => current.hasPlate != proposed.hasPlate;
  bool get silhouetteChanged =>
      current.silhouetteType != proposed.silhouetteType;

  /// Horizontal/vertical centre shift expressed on a standard 192px icon canvas.
  int get currentDxPx => (current.centerDx * 192).round();
  int get currentDyPx => (current.centerDy * 192).round();
  int get proposedDxPx => (proposed.centerDx * 192).round();
  int get proposedDyPx => (proposed.centerDy * 192).round();
  int get shiftPx =>
      (math.sqrt(
                math.pow(proposed.centerDx - current.centerDx, 2) +
                    math.pow(proposed.centerDy - current.centerDy, 2),
              ) *
              192)
          .round();

  /// True when applying the proposal produces no clearly visible change over
  /// the current icon: never pre-select or suggest Apply in this case.
  bool get isVisuallyNegligible {
    if (backgroundChanged || silhouetteChanged) return false;
    if (plateAlphaDelta.abs() >= 0.08) return false;
    if (scaleDelta.abs() >= 0.04) return false;
    if (paddingDelta.abs() >= 0.035) return false;
    if ((current.centerOffset - proposed.centerOffset).abs() >= 0.025) {
      return false;
    }
    // Compression/antialiasing noise can affect 4-10% of edge pixels even when
    // scale, padding, centre and plate opacity are identical.
    if (pixelDiffRatio >= 0.14) return false;
    return true;
  }
}

/// Preview payload for one consistency card: proposed PNG bytes plus real
/// current-vs-proposed metrics and delta so the UI can explain the change
/// with numbers and skip negligible proposals.
class ConsistencyProposalPreview {
  const ConsistencyProposalPreview({
    required this.currentMetrics,
    this.proposedBytes,
    this.proposedMetrics,
    this.delta,
  });

  final IconConsistencyMetrics currentMetrics;
  final Uint8List? proposedBytes;
  final IconConsistencyMetrics? proposedMetrics;
  final ConsistencyProposalDelta? delta;

  bool get isNegligible => delta?.isVisuallyNegligible ?? false;

  bool get hasVisibleChange =>
      proposedBytes != null && proposedBytes!.isNotEmpty && !isNegligible;
}

/// Fraction of pixels in two same-size straight-RGBA buffers that differ by
/// more than [channelThreshold] (out of 255) on any channel.
double computeRgbaDiffRatio(
  Uint8List a,
  Uint8List b, {
  int channelThreshold = 12,
}) {
  final len = math.min(a.length, b.length);
  final pixels = len ~/ 4;
  if (pixels <= 0) return 0.0;
  var changed = 0;
  for (var i = 0; i < pixels * 4; i += 4) {
    final dr = (a[i] - b[i]).abs();
    final dg = (a[i + 1] - b[i + 1]).abs();
    final db = (a[i + 2] - b[i + 2]).abs();
    final da = (a[i + 3] - b[i + 3]).abs();
    final maxD = math.max(math.max(dr, dg), math.max(db, da));
    if (maxD > channelThreshold) changed++;
  }
  return changed / pixels;
}

/// Dominant visual statistics derived across all active icons in the set.
class SetConsistencyProfile {
  const SetConsistencyProfile({
    required this.totalIcons,
    required this.platedShare,
    required this.dominantHasPlate,
    required this.dominantSilhouette,
    required this.medianPlateAlpha,
    required this.madPlateAlpha,
    required this.medianPlateCoverage,
    required this.medianCornerAlpha,
    required this.medianScale,
    required this.madScale,
    required this.medianPadding,
    required this.madPadding,
    required this.medianCenterOffset,
  });

  final int totalIcons;
  final double platedShare;

  /// `true` when >= 70% of icons have a plate, `false` when >= 70% are
  /// transparent-free, `null` when the set is intentionally mixed.
  final bool? dominantHasPlate;

  /// Most common plated silhouette when >= 70% of plated icons share it.
  final SilhouetteType? dominantSilhouette;

  final double medianPlateAlpha;
  final double madPlateAlpha;
  final double medianPlateCoverage;
  final double medianCornerAlpha;
  final double medianScale;
  final double madScale;
  final double medianPadding;
  final double madPadding;
  final double medianCenterOffset;
}

/// One detected visual outlier with its explanation and suggested fix.
class ConsistencyAnomaly {
  const ConsistencyAnomaly({
    required this.key,
    required this.kind,
    required this.suggestedFix,
    required this.metrics,
    required this.fileSignature,
    required this.severity,
    required this.detailValue,
  });

  final String key;
  final ConsistencyAnomalyKind kind;
  final ConsistencyFixKind suggestedFix;
  final IconConsistencyMetrics metrics;
  final String fileSignature;

  /// Normalized score (higher = stronger deviation) for sorting the review list.
  final double severity;

  /// Compact diagnostic number (e.g. delta vs set median) for detail display.
  final double detailValue;
}

/// Full result of one consistency scan.
class ConsistencyReport {
  const ConsistencyReport({
    required this.profile,
    required this.anomalies,
    required this.ignoredCount,
    required this.cacheHits,
    required this.decodedCount,
    required this.elapsedMs,
    required this.setFingerprint,
    this.insufficientIcons = false,
    this.fullImageCount = 0,
  });

  final SetConsistencyProfile? profile;
  final List<ConsistencyAnomaly> anomalies;
  final int ignoredCount;
  final int cacheHits;
  final int decodedCount;
  final int elapsedMs;
  final String setFingerprint;
  final bool insufficientIcons;
  final int fullImageCount;

  static const empty = ConsistencyReport(
    profile: null,
    anomalies: [],
    ignoredCount: 0,
    cacheHits: 0,
    decodedCount: 0,
    elapsedMs: 0,
    setFingerprint: '',
    insufficientIcons: true,
    fullImageCount: 0,
  );
}

/// Persisted "ignore this difference" entry scoped to icon key, anomaly kind
/// and file signature so it automatically invalidates if the icon changes.
class ConsistencyIgnoreEntry {
  const ConsistencyIgnoreEntry({
    required this.key,
    required this.kind,
    required this.fileSignature,
  });

  final String key;
  final ConsistencyAnomalyKind kind;
  final String fileSignature;

  String get mapKey => '$key|${kind.name}';

  Map<String, String> toJson() => {
    'key': key,
    'kind': kind.name,
    'sig': fileSignature,
  };

  static ConsistencyIgnoreEntry? fromJson(Map<String, dynamic> j) {
    final k = j['key'];
    final kindName = j['kind'];
    final sig = j['sig'];
    if (k is! String || kindName is! String || sig is! String) return null;
    final kind = ConsistencyAnomalyKind.values
        .where((e) => e.name == kindName)
        .firstOrNull;
    if (kind == null) return null;
    return ConsistencyIgnoreEntry(key: k, kind: kind, fileSignature: sig);
  }
}

/// Input descriptor for one active icon in a consistency scan.
class ConsistencyScanItem {
  const ConsistencyScanItem({
    required this.key,
    required this.path,
    this.bytes,
    this.fileSize,
    this.mtimeMs,
    this.isFullImage = false,
  });

  final String key;
  final String? path;
  final Uint8List? bytes;
  final int? fileSize;
  final int? mtimeMs;
  final bool isFullImage;
}

/// Computes compact visual consistency metrics from straight-alpha RGBA bytes.
IconConsistencyMetrics computeIconConsistencyMetrics(
  Uint8List rgba,
  int width,
  int height,
) {
  final n = width * height;
  if (n == 0 || rgba.length < n * 4) {
    return const IconConsistencyMetrics(
      transparentRatio: 1.0,
      cornerAlphaMean: 0.0,
      plateCoverage: 0.0,
      plateAlphaMedian: 0.0,
      subjectScale: 0.0,
      subjectAspect: 1.0,
      paddingRatio: 0.5,
      centerOffset: 0.0,
      edgeClipRatio: 0.0,
      silhouetteType: SilhouetteType.transparentFree,
    );
  }

  var clearPx = 0;
  var visiblePx = 0;
  var visX0 = width, visY0 = height, visX1 = 0, visY1 = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final a = rgba[(y * width + x) * 4 + 3];
      if (a < 16) clearPx++;
      if (a >= 24) {
        visiblePx++;
        if (x < visX0) visX0 = x;
        if (y < visY0) visY0 = y;
        if (x + 1 > visX1) visX1 = x + 1;
        if (y + 1 > visY1) visY1 = y + 1;
      }
    }
  }
  final transparentRatio = clearPx / n;
  final plateCoverage = visiblePx / n;

  // Mean alpha in the 4 outer corner blocks (10% x 10%).
  final cw = math.max(1, (width * 0.10).round());
  final ch = math.max(1, (height * 0.10).round());
  var cornerAlphaSum = 0.0;
  var cornerCount = 0;
  for (final oy in [0, height - ch]) {
    for (final ox in [0, width - cw]) {
      for (var y = oy; y < oy + ch; y++) {
        for (var x = ox; x < ox + cw; x++) {
          cornerAlphaSum += rgba[(y * width + x) * 4 + 3] / 255.0;
          cornerCount++;
        }
      }
    }
  }
  final cornerAlphaMean = cornerCount == 0 ? 0.0 : cornerAlphaSum / cornerCount;

  // Check cardinal edge midpoints of the visible bounding box and border fill
  // to classify closed plate silhouettes vs free transparent subjects.
  final bwVis = math.max(0, visX1 - visX0);
  final bhVis = math.max(0, visY1 - visY0);
  final visSpan = math.min(bwVis / width, bhVis / height);
  final visAspect = bhVis == 0 ? 1.0 : bwVis / bhVis;
  var cardinalHits = 0;
  if (bwVis >= 6 && bhVis >= 6) {
    final cx = (visX0 + visX1) ~/ 2;
    final cy = (visY0 + visY1) ~/ 2;
    final inset = math.max(1, math.min(bwVis, bhVis) ~/ 12);
    final probes = [
      (cx, math.min(visY0 + inset, visY1 - 1)),
      (cx, math.max(visY1 - 1 - inset, visY0)),
      (math.min(visX0 + inset, visX1 - 1), cy),
      (math.max(visX1 - 1 - inset, visX0), cy),
    ];
    for (final (px, py) in probes) {
      if (rgba[(py * width + px) * 4 + 3] >= 36) cardinalHits++;
    }
  }

  // Fill density inside visible bbox and quadrant balance (detects closed
  // circle/squircle/full-frame plates vs sparse or asymmetrical free subjects).
  var boxVisible = 0;
  final quadHits = [0, 0, 0, 0];
  final quadTot = [0, 0, 0, 0];
  if (bwVis > 0 && bhVis > 0) {
    final cx = (visX0 + visX1) ~/ 2;
    final cy = (visY0 + visY1) ~/ 2;
    for (var y = visY0; y < visY1; y++) {
      for (var x = visX0; x < visX1; x++) {
        final qi = (x >= cx ? 1 : 0) + (y >= cy ? 2 : 0);
        quadTot[qi]++;
        if (rgba[(y * width + x) * 4 + 3] >= 36) {
          boxVisible++;
          quadHits[qi]++;
        }
      }
    }
  }
  final boxFill = (bwVis * bhVis) == 0 ? 0.0 : boxVisible / (bwVis * bhVis);
  var qMin = 1.0, qMax = 0.0;
  for (var i = 0; i < 4; i++) {
    final f = quadTot[i] == 0 ? 0.0 : quadHits[i] / quadTot[i];
    if (f < qMin) qMin = f;
    if (f > qMax) qMax = f;
  }
  final quadBalance = qMax <= 0 ? 0.0 : qMin / qMax;

  // Estimate plate colour & alpha on the outer perimeter band inside visBox.
  final rimR = <int>[];
  final rimG = <int>[];
  final rimB = <int>[];
  final rimA = <double>[];
  if (bwVis >= 8 && bhVis >= 8) {
    final dLo = math.max(1, (math.min(bwVis, bhVis) * 0.04).round());
    final dHi = math.max(dLo + 1, (math.min(bwVis, bhVis) * 0.11).round());
    for (var y = visY0; y < visY1; y++) {
      for (var x = visX0; x < visX1; x++) {
        final a = rgba[(y * width + x) * 4 + 3];
        if (a < 28) continue;
        // Check if near outer silhouette edge (adjacent to transparent or box edge).
        final db = math.min(
          math.min(x - visX0, visX1 - 1 - x),
          math.min(y - visY0, visY1 - 1 - y),
        );
        var nearClear = false;
        if (db < dHi) {
          nearClear = true;
        } else {
          // Probe 4 directions at dHi for curved corners (circles/squircles).
          for (final (ox, oy) in [(-dHi, 0), (dHi, 0), (0, -dHi), (0, dHi)]) {
            final nx = x + ox, ny = y + oy;
            if (nx < 0 ||
                ny < 0 ||
                nx >= width ||
                ny >= height ||
                rgba[(ny * width + nx) * 4 + 3] < 24) {
              nearClear = true;
              break;
            }
          }
        }
        if (nearClear && db >= dLo) {
          final idx = (y * width + x) * 4;
          rimR.add(rgba[idx]);
          rimG.add(rgba[idx + 1]);
          rimB.add(rgba[idx + 2]);
          rimA.add(a / 255.0);
        }
      }
    }
  }

  final hasRim = rimA.length >= 12;
  final plateR = hasRim ? _medianInt(rimR) : 0;
  final plateG = hasRim ? _medianInt(rimG) : 0;
  final plateB = hasRim ? _medianInt(rimB) : 0;
  final plateAlphaMed = hasRim ? _medianDouble(rimA) : 0.0;

  // Measure colour uniformity of the outer rim to distinguish real uniform
  // plates from colourful free subjects occupying the box.
  var rimUniform = 0.0;
  if (hasRim) {
    var matching = 0;
    for (var i = 0; i < rimA.length; i++) {
      final dc =
          (rimR[i] - plateR).abs() +
          (rimG[i] - plateG).abs() +
          (rimB[i] - plateB).abs();
      final da = (rimA[i] - plateAlphaMed).abs();
      if (dc <= 42 && da <= 0.14) matching++;
    }
    rimUniform = matching / rimA.length;
  }

  // Classify silhouette type.
  final bool looksLikeClosedPlate =
      plateCoverage >= 0.62 &&
      visSpan >= 0.72 &&
      visAspect >= 0.82 &&
      visAspect <= 1.22 &&
      cardinalHits == 4 &&
      boxFill >= 0.72 &&
      quadBalance >= 0.78 &&
      (rimUniform >= 0.52 || plateCoverage >= 0.90);

  final SilhouetteType silhouetteType;
  if (!looksLikeClosedPlate) {
    silhouetteType = SilhouetteType.transparentFree;
  } else if (cornerAlphaMean >= 0.65 && plateCoverage >= 0.93) {
    silhouetteType = SilhouetteType.fullFrame;
  } else if (cornerAlphaMean < 0.12 && boxFill <= 0.835) {
    silhouetteType = SilhouetteType.circle;
  } else if (boxFill > 0.835 && cornerAlphaMean < 0.65) {
    silhouetteType = SilhouetteType.squircle;
  } else {
    silhouetteType = SilhouetteType.irregular;
  }

  // Locate subject bounding box: on a plated icon, pixels differing from the
  // plate colour/alpha; on a transparent-free icon, all pixels with alpha >= 16.
  var sx0 = width, sy0 = height, sx1 = 0, sy1 = 0;
  var edgeTouch = 0;
  var borderTotal = 0;
  final hasPlate = silhouetteType != SilhouetteType.transparentFree;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final idx = (y * width + x) * 4;
      final a = rgba[idx + 3];
      final isEdge = x <= 1 || y <= 1 || x >= width - 2 || y >= height - 2;
      if (isEdge) borderTotal++;
      bool isSubject;
      if (!hasPlate) {
        isSubject = a >= 16;
      } else {
        if (a < 28) {
          isSubject = false;
        } else {
          final dc =
              (rgba[idx] - plateR).abs() +
              (rgba[idx + 1] - plateG).abs() +
              (rgba[idx + 2] - plateB).abs();
          final da = (a / 255.0 - plateAlphaMed).abs();
          // Ignore 1px specular rimlight along the outer perimeter of plated icons
          // so rimmed squircles/circles are not mistaken for edge-clipped subjects.
          final nearOuterBorder =
              x <= visX0 + 1 ||
              y <= visY0 + 1 ||
              x >= visX1 - 2 ||
              y >= visY1 - 2;
          if (nearOuterBorder) {
            isSubject = a >= 160 && dc > 62;
          } else {
            isSubject = dc > 34 || (plateAlphaMed < 0.82 && da > 0.18);
          }
        }
      }
      if (isSubject) {
        if (x < sx0) sx0 = x;
        if (y < sy0) sy0 = y;
        if (x + 1 > sx1) sx1 = x + 1;
        if (y + 1 > sy1) sy1 = y + 1;
        if (isEdge) edgeTouch++;
      }
    }
  }

  final side = math.max(width, height).toDouble();
  double subjectScale = 0.0;
  double subjectAspect = 1.0;
  double paddingRatio = 0.5;
  double centerOffset = 0.0;
  double centerDx = 0.0;
  double centerDy = 0.0;
  double subLeft = 0.0;
  double subTop = 0.0;
  double subRight = 1.0;
  double subBottom = 1.0;
  if (sx1 > sx0 && sy1 > sy0) {
    final sw = (sx1 - sx0).toDouble();
    final sh = (sy1 - sy0).toDouble();
    subjectScale = math.max(sw, sh) / side;
    subjectAspect = sw / math.max(1.0, sh);
    final minPad = math.min(
      math.min(sx0, sy0),
      math.min(width - sx1, height - sy1),
    );
    paddingRatio = (minPad / side).clamp(0.0, 0.5);
    final cx = (sx0 + sx1) / (2.0 * width);
    final cy = (sy0 + sy1) / (2.0 * height);
    centerDx = cx - 0.5;
    centerDy = cy - 0.5;
    centerOffset = math.sqrt(centerDx * centerDx + centerDy * centerDy);
    subLeft = (sx0 / width).clamp(0.0, 1.0);
    subTop = (sy0 / height).clamp(0.0, 1.0);
    subRight = (sx1 / width).clamp(0.0, 1.0);
    subBottom = (sy1 / height).clamp(0.0, 1.0);
  }
  final edgeClipRatio = borderTotal == 0 ? 0.0 : edgeTouch / borderTotal;

  return IconConsistencyMetrics(
    transparentRatio: transparentRatio,
    cornerAlphaMean: cornerAlphaMean,
    plateCoverage: plateCoverage,
    plateAlphaMedian: hasPlate ? plateAlphaMed : 0.0,
    subjectScale: subjectScale,
    subjectAspect: subjectAspect,
    paddingRatio: paddingRatio,
    centerOffset: centerOffset,
    edgeClipRatio: edgeClipRatio,
    silhouetteType: silhouetteType,
    centerDx: centerDx,
    centerDy: centerDy,
    subjectLeft: subLeft,
    subjectTop: subTop,
    subjectRight: subRight,
    subjectBottom: subBottom,
  );
}

/// Evaluates all icons relative to the dominant profile of the set.
/// Returns a [ConsistencyReport] with zero anomalies when fewer than
/// [kConsistencyMinIcons] icons are present or when the set is consistent.
ConsistencyReport evaluateSetConsistency({
  required List<({String key, String signature, IconConsistencyMetrics metrics})>
      entries,
  Set<String> fullImageKeys = const {},
  Map<String, ConsistencyIgnoreEntry> ignored = const {},
  int cacheHits = 0,
  int decodedCount = 0,
  int elapsedMs = 0,
  String setFingerprint = '',
}) {
  final fullImageCount = entries
      .where((e) => fullImageKeys.contains(e.key))
      .length;
  final comparable = fullImageKeys.isEmpty
      ? entries
      : [
          for (final e in entries)
            if (!fullImageKeys.contains(e.key)) e,
        ];
  if (comparable.length < kConsistencyMinIcons) {
    return ConsistencyReport(
      profile: null,
      anomalies: const [],
      ignoredCount: 0,
      cacheHits: cacheHits,
      decodedCount: decodedCount,
      elapsedMs: elapsedMs,
      setFingerprint: setFingerprint,
      insufficientIcons: true,
      fullImageCount: fullImageCount,
    );
  }

  final total = comparable.length;
  final plated = [for (final e in comparable) if (e.metrics.hasPlate) e];
  final platedShare = plated.length / total;
  final transparentShare = 1.0 - platedShare;
  final bool? dominantHasPlate = platedShare >= kConsistencyDominantShare
      ? true
      : (transparentShare >= kConsistencyDominantShare ? false : null);

  // Dominant silhouette among plated icons (requires >= 70% agreement).
  SilhouetteType? dominantSilhouette;
  if (dominantHasPlate == true && plated.isNotEmpty) {
    final counts = <SilhouetteType, int>{};
    for (final e in plated) {
      counts[e.metrics.silhouetteType] =
          (counts[e.metrics.silhouetteType] ?? 0) + 1;
    }
    var bestType = SilhouetteType.squircle;
    var bestCount = 0;
    counts.forEach((k, v) {
      if (v > bestCount) {
        bestType = k;
        bestCount = v;
      }
    });
    if (bestCount / plated.length >= kConsistencyDominantShare) {
      dominantSilhouette = bestType;
    }
  }

  // Reference pool for scale/padding/offset statistics: icons matching the
  // dominant background mode (or all icons if mixed), excluding extreme wordmarks
  // when computing padding stats.
  final refPool = [
    for (final e in comparable)
      if (dominantHasPlate == null || e.metrics.hasPlate == dominantHasPlate) e,
  ];
  final pool = refPool.isEmpty ? comparable : refPool;

  final plateAlphas = [for (final e in plated) e.metrics.plateAlphaMedian];
  final plateCovs = [for (final e in plated) e.metrics.plateCoverage];
  final cornerAlphas = [for (final e in plated) e.metrics.cornerAlphaMean];
  final scales = [
    for (final e in pool)
      if (e.metrics.subjectScale > 0.02) e.metrics.subjectScale,
  ];
  final paddings = [
    for (final e in pool)
      if (!e.metrics.isWordmarkOrThin && e.metrics.subjectScale > 0.02)
        e.metrics.paddingRatio,
  ];
  final offsets = [for (final e in pool) e.metrics.centerOffset];

  final (medAlpha, madAlpha) = _medianAndMad(plateAlphas);
  final (medScale, madScale) = _medianAndMad(scales);
  final (medPad, madPad) = _medianAndMad(paddings);
  final medPlateCov = _medianDouble(plateCovs);
  final medCornerAlpha = _medianDouble(cornerAlphas);
  final medOffset = _medianDouble(offsets);

  final profile = SetConsistencyProfile(
    totalIcons: total,
    platedShare: platedShare,
    dominantHasPlate: dominantHasPlate,
    dominantSilhouette: dominantSilhouette,
    medianPlateAlpha: medAlpha,
    madPlateAlpha: madAlpha,
    medianPlateCoverage: medPlateCov,
    medianCornerAlpha: medCornerAlpha,
    medianScale: medScale,
    madScale: madScale,
    medianPadding: medPad,
    madPadding: madPad,
    medianCenterOffset: medOffset,
  );

  final anomalies = <ConsistencyAnomaly>[];
  var ignoredCount = 0;

  void maybeAdd({
    required String key,
    required String sig,
    required IconConsistencyMetrics m,
    required ConsistencyAnomalyKind kind,
    required ConsistencyFixKind fix,
    required double severity,
    required double detail,
  }) {
    final ig = ignored['$key|${kind.name}'];
    if (ig != null && ig.fileSignature == sig) {
      ignoredCount++;
      return;
    }
    anomalies.add(
      ConsistencyAnomaly(
        key: key,
        kind: kind,
        suggestedFix: fix,
        metrics: m,
        fileSignature: sig,
        severity: severity,
        detailValue: detail,
      ),
    );
  }

  for (final e in comparable) {
    final m = e.metrics;

    // 1) Missing background in a predominantly plated set.
    if (dominantHasPlate == true &&
        !m.hasPlate &&
        m.transparentRatio >= 0.38 &&
        m.plateCoverage < 0.62) {
      maybeAdd(
        key: e.key,
        sig: e.signature,
        m: m,
        kind: ConsistencyAnomalyKind.missingBackground,
        fix: ConsistencyFixKind.applyPackStyle,
        severity: 1.0 + m.transparentRatio,
        detail: m.transparentRatio,
      );
      continue;
    }

    // 2) Full opaque/plated background in a predominantly transparent set.
    if (dominantHasPlate == false &&
        m.hasPlate &&
        m.plateCoverage >= 0.74 &&
        m.transparentRatio <= 0.26) {
      maybeAdd(
        key: e.key,
        sig: e.signature,
        m: m,
        kind: ConsistencyAnomalyKind.unexpectedBackground,
        fix: ConsistencyFixKind.applyPackStyle,
        severity: 1.0 + m.plateCoverage,
        detail: m.plateCoverage,
      );
      continue;
    }

    // 3) Plate opacity outlier in a predominantly plated set.
    if (dominantHasPlate == true && m.hasPlate && plateAlphas.length >= 4) {
      final alphaDelta = (m.plateAlphaMedian - medAlpha).abs();
      final alphaThr = math.max(0.22, 3.0 * madAlpha);
      if (alphaDelta >= alphaThr) {
        maybeAdd(
          key: e.key,
          sig: e.signature,
          m: m,
          kind: ConsistencyAnomalyKind.plateOpacityMismatch,
          fix: ConsistencyFixKind.applyPackStyle,
          severity: 0.8 + alphaDelta,
          detail: alphaDelta,
        );
        continue;
      }
    }

    // 4) Plate shape/border mismatch in a predominantly plated set.
    if (dominantHasPlate == true &&
        dominantSilhouette != null &&
        m.hasPlate &&
        m.silhouetteType != dominantSilhouette) {
      final fullVsRounded =
          (dominantSilhouette == SilhouetteType.fullFrame) !=
          (m.silhouetteType == SilhouetteType.fullFrame);
      final covDiff = (m.plateCoverage - medPlateCov).abs();
      final cornerDiff = (m.cornerAlphaMean - medCornerAlpha).abs();
      if (fullVsRounded || covDiff >= 0.08 || cornerDiff >= 0.18) {
        maybeAdd(
          key: e.key,
          sig: e.signature,
          m: m,
          kind: ConsistencyAnomalyKind.shapeMismatch,
          fix: ConsistencyFixKind.matchPlateShape,
          severity: 0.7 + math.max(covDiff, cornerDiff),
          detail: math.max(covDiff, cornerDiff),
        );
        continue;
      }
    }

    // 5) Scale, padding, centring or edge-clipping outlier.
    // Guard against false positives on wordmarks and naturally narrow/tall icons.
    if (scales.length >= 4 && m.subjectScale > 0.02) {
      final scaleDelta = (m.subjectScale - medScale).abs();
      final scaleThr = m.isWordmarkOrThin
          ? math.max(0.28, 3.5 * madScale)
          : math.max(0.20, 3.0 * madScale);
      final padDelta = m.isWordmarkOrThin
          ? 0.0
          : (m.paddingRatio - medPad).abs();
      final padThr = math.max(0.11, 3.0 * madPad);
      final offCentre = m.centerOffset >= 0.14 && medOffset < 0.07;
      final clippedEdge = m.edgeClipRatio >= 0.12 && medPad >= 0.05;
      final scaleOutlier = scaleDelta >= scaleThr &&
          (!m.isWordmarkOrThin || m.subjectScale < medScale - scaleThr);
      final padOutlier = paddings.length >= 4 && padDelta >= padThr;

      if (scaleOutlier || padOutlier || offCentre || clippedEdge) {
        final mag = math.max(
          math.max(scaleDelta, padDelta),
          math.max(m.centerOffset, m.edgeClipRatio),
        );
        maybeAdd(
          key: e.key,
          sig: e.signature,
          m: m,
          kind: ConsistencyAnomalyKind.scaleOrPaddingMismatch,
          fix: ConsistencyFixKind.reframeSubject,
          severity: 0.5 + mag,
          detail: mag,
        );
      }
    }
  }

  anomalies.sort((a, b) => b.severity.compareTo(a.severity));
  return ConsistencyReport(
    profile: profile,
    anomalies: anomalies,
    ignoredCount: ignoredCount,
    cacheHits: cacheHits,
    decodedCount: decodedCount,
    elapsedMs: elapsedMs,
    setFingerprint: setFingerprint,
    fullImageCount: fullImageCount,
  );
}

/// Persistent incremental metric cache keyed by icon key + file path, size, mtime.
class ConsistencyMetricCache {
  ConsistencyMetricCache(this.filePath);

  final String filePath;
  final Map<String, _CacheRow> _rows = {};
  bool _loaded = false;
  bool _dirty = false;

  void loadSync() {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = File(filePath);
      if (!f.existsSync()) return;
      final raw = jsonDecode(f.readAsStringSync());
      if (raw is! Map) return;
      raw.forEach((k, v) {
        if (k is! String || v is! Map) return;
        final m = IconConsistencyMetrics.fromJson(
          (v['metrics'] as Map?)?.cast<String, dynamic>() ?? const {},
        );
        final path = v['path'] as String?;
        final size = (v['size'] as num?)?.toInt();
        final mtime = (v['mtime'] as num?)?.toInt();
        if (m != null && path != null && size != null && mtime != null) {
          _rows[k] = _CacheRow(
            path: path,
            size: size,
            mtimeMs: mtime,
            metrics: m,
          );
        }
      });
    } catch (_) {
      _rows.clear();
    }
  }

  IconConsistencyMetrics? lookup(
    String key, {
    required String path,
    required int size,
    required int mtimeMs,
  }) {
    final row = _rows[key];
    if (row == null) return null;
    if (row.path == path && row.size == size && row.mtimeMs == mtimeMs) {
      return row.metrics;
    }
    return null;
  }

  void put(
    String key, {
    required String path,
    required int size,
    required int mtimeMs,
    required IconConsistencyMetrics metrics,
  }) {
    _rows[key] = _CacheRow(
      path: path,
      size: size,
      mtimeMs: mtimeMs,
      metrics: metrics,
    );
    _dirty = true;
  }

  void pruneToKeys(Set<String> activeKeys) {
    final before = _rows.length;
    _rows.removeWhere((k, _) => !activeKeys.contains(k));
    if (_rows.length != before) _dirty = true;
  }

  Future<void> saveIfDirty() async {
    if (!_dirty) return;
    _dirty = false;
    try {
      final f = File(filePath);
      await f.parent.create(recursive: true);
      final encoded = jsonEncode({
        for (final e in _rows.entries)
          e.key: {
            'path': e.value.path,
            'size': e.value.size,
            'mtime': e.value.mtimeMs,
            'metrics': e.value.metrics.toJson(),
          },
      });
      final tmp = File('$filePath.tmp');
      await tmp.writeAsString(encoded, flush: true);
      await tmp.rename(filePath);
    } catch (_) {
      // Cache persistence is best-effort; never fail a scan on disk error.
    }
  }
}

class _CacheRow {
  const _CacheRow({
    required this.path,
    required this.size,
    required this.mtimeMs,
    required this.metrics,
  });

  final String path;
  final int size;
  final int mtimeMs;
  final IconConsistencyMetrics metrics;
}

/// Computes a lightweight set fingerprint from file metadata (no PNG decode)
/// so periodic checks skip immediately when nothing in the set has changed.
String computeSetMetadataFingerprint(List<ConsistencyScanItem> items) {
  final parts = <String>[];
  for (final it in items) {
    String sig;
    if (it.fileSize != null && it.mtimeMs != null) {
      sig = '${it.path ?? ''}|${it.fileSize}|${it.mtimeMs}';
    } else if (it.path != null && it.path!.isNotEmpty) {
      try {
        final st = File(it.path!).statSync();
        sig = '${it.path}|${st.size}|${st.modified.millisecondsSinceEpoch}';
      } catch (_) {
        sig = '${it.path}|missing';
      }
    } else if (it.bytes != null) {
      sig = 'mem:${it.bytes!.length}';
    } else {
      sig = 'empty';
    }
    parts.add('${it.key}=$sig');
  }
  parts.sort();
  var h = 0x811c9dc5;
  for (final s in parts) {
    for (final u in s.codeUnits) {
      h = ((h ^ u) * 0x01000193) & 0xffffffff;
    }
    h = ((h ^ 0x7c) * 0x01000193) & 0xffffffff;
  }
  return '${parts.length}:${h.toRadixString(16)}';
}

/// Decodes a PNG into a downscaled straight-alpha RGBA buffer (64x64 max)
/// for low-memory consistency inspection.
Future<({Uint8List rgba, int width, int height})> consistencyDecodeRgba(
  Uint8List png, {
  int maxSide = kConsistencySampleSize,
}) async {
  final codec = await ui.instantiateImageCodec(
    png,
    targetWidth: maxSide,
    targetHeight: maxSide,
  );
  final frame = await codec.getNextFrame();
  final img = frame.image;
  try {
    final data = await img.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    return (
      rgba: data!.buffer.asUint8List(),
      width: img.width,
      height: img.height,
    );
  } finally {
    img.dispose();
    codec.dispose();
  }
}

/// Runs an asynchronous, incremental visual consistency scan over [items].
/// Yields to the event loop in small batches so UI scrolling stays smooth.
Future<ConsistencyReport> scanSetConsistency({
  required List<ConsistencyScanItem> items,
  ConsistencyMetricCache? cache,
  Map<String, ConsistencyIgnoreEntry> ignored = const {},
  Future<({Uint8List rgba, int width, int height})> Function(Uint8List png)?
      decoderOverride,
  void Function(int done, int total)? onProgress,
  int yieldBatchSize = 4,
}) async {
  final sw = Stopwatch()..start();
  cache?.loadSync();
  final fp = computeSetMetadataFingerprint(items);

  final evaluated =
      <({String key, String signature, IconConsistencyMetrics metrics})>[];
  final fullImageKeys = <String>{};
  var cacheHits = 0;
  var decodedCount = 0;
  final activeKeys = <String>{};

  for (var i = 0; i < items.length; i++) {
    final it = items[i];
    activeKeys.add(it.key);
    if (it.isFullImage) fullImageKeys.add(it.key);
    try {
      IconConsistencyMetrics? metrics;
      String sig;
      if (it.path != null && it.path!.isNotEmpty) {
        final f = File(it.path!);
        final int size;
        final int mtimeMs;
        if (it.fileSize != null && it.mtimeMs != null) {
          size = it.fileSize!;
          mtimeMs = it.mtimeMs!;
        } else {
          final st = await f.stat();
          if (st.type == FileSystemEntityType.notFound) continue;
          size = st.size;
          mtimeMs = st.modified.millisecondsSinceEpoch;
        }
        sig = '$size:$mtimeMs';
        metrics = cache?.lookup(
          it.key,
          path: it.path!,
          size: size,
          mtimeMs: mtimeMs,
        );
        if (metrics != null) {
          cacheHits++;
        } else {
          final bytes = it.bytes ?? await f.readAsBytes();
          final decoded = decoderOverride != null
              ? await decoderOverride(bytes)
              : await consistencyDecodeRgba(bytes);
          metrics = computeIconConsistencyMetrics(
            decoded.rgba,
            decoded.width,
            decoded.height,
          );
          cache?.put(
            it.key,
            path: it.path!,
            size: size,
            mtimeMs: mtimeMs,
            metrics: metrics,
          );
          decodedCount++;
        }
      } else if (it.bytes != null) {
        sig = 'mem:${it.bytes!.length}';
        final decoded = decoderOverride != null
            ? await decoderOverride(it.bytes!)
            : await consistencyDecodeRgba(it.bytes!);
        metrics = computeIconConsistencyMetrics(
          decoded.rgba,
          decoded.width,
          decoded.height,
        );
        decodedCount++;
      } else {
        continue;
      }

      evaluated.add((key: it.key, signature: sig, metrics: metrics));
    } catch (_) {
      // Skip unreadable icons gracefully without failing the whole set scan.
    }
    onProgress?.call(i + 1, items.length);
    if ((i + 1) % yieldBatchSize == 0) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  cache?.pruneToKeys(activeKeys);
  await cache?.saveIfDirty();
  sw.stop();

  return evaluateSetConsistency(
    entries: evaluated,
    fullImageKeys: fullImageKeys,
    ignored: ignored,
    cacheHits: cacheHits,
    decodedCount: decodedCount,
    elapsedMs: sw.elapsedMilliseconds,
    setFingerprint: fp,
  );
}

int _medianInt(List<int> values) {
  if (values.isEmpty) return 0;
  final s = List<int>.of(values)..sort();
  return s[s.length ~/ 2];
}

double _medianDouble(List<double> values) {
  if (values.isEmpty) return 0.0;
  final s = List<double>.of(values)..sort();
  final mid = s.length ~/ 2;
  return s.length.isOdd ? s[mid] : (s[mid - 1] + s[mid]) * 0.5;
}

(double, double) _medianAndMad(List<double> values) {
  if (values.isEmpty) return (0.0, 0.0);
  final med = _medianDouble(values);
  final devs = [for (final v in values) (v - med).abs()];
  final mad = 1.4826 * _medianDouble(devs);
  return (med, mad);
}
