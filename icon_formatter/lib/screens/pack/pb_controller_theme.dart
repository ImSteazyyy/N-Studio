part of 'pb_controller.dart';

/// Why a pack row was not included in the active counterpart drafts list.
enum ThemeExcludeReason {
  packExcluded,
  missingIcon,
  protectedSkipped,
  alreadyPaired,
  missingFile,
  userExcluded,
}

/// One row excluded from counterpart generation, with an explicit reason so the
/// preview counts always reconcile to the total pack count.
class ThemeExcludedEntry {
  const ThemeExcludedEntry({required this.row, required this.reason});

  final PbRow row;
  final ThemeExcludeReason reason;
}

/// Preview draft for one icon's light/dark counterpart before the user confirms Apply.
/// Holds disk-cache paths (`darkCachePath`, `lightCachePath`) so preview and
/// applied launcher files are bit-for-bit identical without holding 214 full-res
/// PNG buffers in Dart heap simultaneously.
class ThemeCounterpartDraft {
  ThemeCounterpartDraft({
    required this.row,
    Uint8List? sourceBytes,
    this.sourceFilePath,
    Uint8List? darkBytes,
    Uint8List? lightBytes,
    this.darkCachePath,
    this.lightCachePath,
    required this.qa,
    required this.isProtected,
    required this.sourceIsDark,
    required this.modeOverride,
    this.selected = true,
  }) {
    _sourceBytes = sourceBytes;
    _darkBytes = darkBytes;
    _lightBytes = lightBytes;
  }

  final PbRow row;
  Uint8List? _sourceBytes;
  final String? sourceFilePath;
  Uint8List? _darkBytes;
  Uint8List? _lightBytes;
  String? darkCachePath;
  String? lightCachePath;
  IconThemeQaMetrics qa;
  final bool isProtected;
  final bool sourceIsDark;
  IconThemeTransformMode modeOverride;
  bool selected;

  Uint8List get sourceBytes {
    if (_sourceBytes != null) return _sourceBytes!;
    if (sourceFilePath != null && File(sourceFilePath!).existsSync()) {
      return _sourceBytes = File(sourceFilePath!).readAsBytesSync();
    }
    return sourceIsDark ? darkBytes : lightBytes;
  }

  Uint8List get darkBytes {
    if (_darkBytes != null) return _darkBytes!;
    if (darkCachePath != null && File(darkCachePath!).existsSync()) {
      return _darkBytes = File(darkCachePath!).readAsBytesSync();
    }
    return Uint8List(0);
  }

  set darkBytes(Uint8List v) {
    _darkBytes = v;
    darkCachePath = null;
  }

  Uint8List get lightBytes {
    if (_lightBytes != null) return _lightBytes!;
    if (lightCachePath != null && File(lightCachePath!).existsSync()) {
      return _lightBytes = File(lightCachePath!).readAsBytesSync();
    }
    return Uint8List(0);
  }

  set lightBytes(Uint8List v) {
    _lightBytes = v;
    lightCachePath = null;
  }

  bool get hasDiskCacheFiles =>
      darkCachePath != null &&
      lightCachePath != null &&
      File(darkCachePath!).existsSync() &&
      File(lightCachePath!).existsSync();

  bool get isFullImage =>
      qa.semanticClass == IconSemanticClass.fullImageArtwork ||
      qa.appliedMode == IconThemeTransformMode.fullImageShapeOnly;

  bool get isExcludedByMode =>
      qa.appliedMode == IconThemeTransformMode.exclude ||
      modeOverride == IconThemeTransformMode.exclude;

  bool get isReadySafe => !isFullImage && !isExcludedByMode && !qa.needsReview;
  bool get isNeedsReview => !isFullImage && !isExcludedByMode && qa.needsReview;
}

/// Fully reconciled preview report for "Anteprima controparte".
/// Invariant: drafts.length + excluded.length == totalPackRows (once complete).
class ThemeCounterpartPreviewReport {
  const ThemeCounterpartPreviewReport({
    required this.totalPackRows,
    required this.drafts,
    required this.excluded,
    required this.duplicateNames,
    required this.packSourceIsDark,
    this.elapsedMs = 0,
    this.cacheHits = 0,
    this.cacheMisses = 0,
    this.engineName = 'dart_lut',
  });

  final int totalPackRows;
  final List<ThemeCounterpartDraft> drafts;
  final List<ThemeExcludedEntry> excluded;
  final Set<String> duplicateNames;
  final bool packSourceIsDark;
  final int elapsedMs;
  final int cacheHits;
  final int cacheMisses;
  final String engineName;

  List<ThemeCounterpartDraft> get readySafe => [
    for (final d in drafts)
      if (d.isReadySafe) d,
  ];
  List<ThemeCounterpartDraft> get needsReview => [
    for (final d in drafts)
      if (d.isNeedsReview) d,
  ];
  List<ThemeCounterpartDraft> get fullImages => [
    for (final d in drafts)
      if (d.isFullImage && !d.isExcludedByMode) d,
  ];
  List<ThemeCounterpartDraft> get excludedByMode => [
    for (final d in drafts)
      if (d.isExcludedByMode) d,
  ];

  int get selectedCount =>
      drafts.where((d) => d.selected && !d.isExcludedByMode).length;

  Map<String, int> get reviewReasonCounts {
    final m = <String, int>{};
    for (final d in needsReview) {
      final code = d.qa.reviewReason.isEmpty ? 'other' : d.qa.reviewReason;
      m[code] = (m[code] ?? 0) + 1;
    }
    return m;
  }
}

class _ThemePairUndoEntry {
  const _ThemePairUndoEntry({
    required this.key,
    required this.prevDarkPath,
    required this.prevLightPath,
    required this.prevCorr,
  });

  final String key;
  final String? prevDarkPath;
  final String? prevLightPath;
  final Map<String, dynamic>? prevCorr;
}

/// Classification of one row during "Rigenera glyph" preview.
enum GlyphRegenStatus { regenerated, unchanged, ambiguous, fullImage }

/// Why a row was skipped during "Rigenera glyph".
enum GlyphRegenSkipReason { packExcluded, missingSource, protectedSkipped }

class GlyphRegenSkipped {
  const GlyphRegenSkipped({required this.row, required this.reason});

  final PbRow row;
  final GlyphRegenSkipReason reason;
}

class GlyphRegenDraft {
  GlyphRegenDraft({
    required this.row,
    required this.status,
    required this.semanticClass,
    required this.sourceKind,
    required this.sourceBytes,
    required this.prevGlyphBytes,
    required this.nextGlyphBytes,
    required this.deltaRatio,
    required this.isProtected,
    required this.note,
    required this.selected,
  });

  final PbRow row;
  final GlyphRegenStatus status;
  final IconSemanticClass semanticClass;
  final String sourceKind;
  final Uint8List sourceBytes;
  final Uint8List? prevGlyphBytes;
  final Uint8List? nextGlyphBytes;
  final double deltaRatio;
  final bool isProtected;
  final String note;
  bool selected;
}

/// Fully reconciled report for "Rigenera glyph".
/// Invariant: drafts.length + skipped.length == totalPackRows.
class GlyphRegenReport {
  const GlyphRegenReport({
    required this.totalPackRows,
    required this.drafts,
    required this.skipped,
    required this.duplicateNames,
  });

  final int totalPackRows;
  final List<GlyphRegenDraft> drafts;
  final List<GlyphRegenSkipped> skipped;
  final Set<String> duplicateNames;

  List<GlyphRegenDraft> get regenerated => [
    for (final d in drafts)
      if (d.status == GlyphRegenStatus.regenerated) d,
  ];
  List<GlyphRegenDraft> get unchanged => [
    for (final d in drafts)
      if (d.status == GlyphRegenStatus.unchanged) d,
  ];
  List<GlyphRegenDraft> get ambiguous => [
    for (final d in drafts)
      if (d.status == GlyphRegenStatus.ambiguous) d,
  ];
  List<GlyphRegenDraft> get fullImages => [
    for (final d in drafts)
      if (d.status == GlyphRegenStatus.fullImage) d,
  ];
  int get selectedCount =>
      drafts.where((d) => d.selected && d.nextGlyphBytes != null).length;
}

class _GlyphRegenUndoEntry {
  const _GlyphRegenUndoEntry({
    required this.rowKey,
    required this.masterKey,
    required this.prevBytes,
    required this.prevCorr,
  });

  final String rowKey;
  final String masterKey;
  final Uint8List? prevBytes;
  final Map<String, dynamic>? prevCorr;
}

class _CandidateWorkItem {
  _CandidateWorkItem({
    required this.index,
    required this.row,
    required this.packPath,
    required this.packBytes,
    required this.origPath,
    required this.origBytes,
    required this.origUnavailable,
    required this.savedMode,
    required this.fullBleedHint,
    required this.isProtected,
    required this.cacheKey,
    required this.metaPath,
    required this.darkCachePath,
    required this.lightCachePath,
  });

  final int index;
  final PbRow row;
  final String? packPath;
  final Uint8List? packBytes;
  final String? origPath;
  final Uint8List? origBytes;
  final bool origUnavailable;
  final IconThemeTransformMode savedMode;
  final bool fullBleedHint;
  final bool isProtected;
  final String cacheKey;
  final String? metaPath;
  final String? darkCachePath;
  final String? lightCachePath;
}

/// Schema version for `theme_preview_cache/`. Bumping clears only derived
/// preview cache files without ever touching approved `theme_variants/` or pack data.
const int kThemePreviewCacheSchemaVersion = 28;

/// Ensures `theme_preview_cache/` matches [kThemePreviewCacheSchemaVersion].
/// Missing, corrupt, or older schema metadata triggers a safe cleanup of only
/// cache files inside [cacheDirStr].
Future<bool> ensureThemePreviewCacheReady(String cacheDirStr) async {
  final dir = Directory(cacheDirStr);
  await dir.create(recursive: true);
  final schemaFile = File(p.join(cacheDirStr, 'cache_schema.json'));
  var valid = false;
  if (await schemaFile.exists()) {
    try {
      final raw = jsonDecode(await schemaFile.readAsString());
      if (raw is Map && raw['version'] == kThemePreviewCacheSchemaVersion) {
        valid = true;
      }
    } catch (_) {
      valid = false;
    }
  }
  if (!valid) {
    try {
      await for (final ent in dir.list()) {
        if (ent is File && ent.path != schemaFile.path) {
          await ent.delete();
        }
      }
    } catch (_) {}
    await schemaFile.writeAsString(
      jsonEncode({
        'version': kThemePreviewCacheSchemaVersion,
        'migratedAt': DateTime.now().toIso8601String(),
      }),
      flush: true,
    );
    return true;
  }
  return false;
}

/// Builds a pretty-printed JSON report of counterpart QA outcomes and
/// reconciled counts (clipboard-ready, zero extra permissions).
String buildThemeQaReportJson(ThemeCounterpartPreviewReport report) {
  final payload = <String, Object?>{
    'schemaVersion': kThemePreviewCacheSchemaVersion,
    'generatedAt': DateTime.now().toIso8601String(),
    'engine': report.engineName,
    'elapsedMs': report.elapsedMs,
    'cacheHits': report.cacheHits,
    'cacheMisses': report.cacheMisses,
    'packSourceIsDark': report.packSourceIsDark,
    'counts': {
      'totalPack': report.totalPackRows,
      'readySafe': report.readySafe.length,
      'needsReview': report.needsReview.length,
      'fullImages': report.fullImages.length,
      'excludedByMode': report.excludedByMode.length,
      'excludedOther': report.excluded.length,
      'selected': report.selectedCount,
    },
    'reviewReasonCounts': report.reviewReasonCounts,
    'icons': [
      for (final d in report.drafts)
        {
          'name': d.row.original.label,
          'package': d.row.original.package,
          'semanticClass': d.qa.semanticClass.name,
          'mode': d.qa.appliedMode.name,
          'isFullImage': d.isFullImage,
          'isProtected': d.isProtected,
          'isExcludedByMode': d.isExcludedByMode,
          'needsReview': d.qa.needsReview,
          'reviewReason': d.qa.reviewReason,
          'contrastRatio': double.parse(d.qa.contrastRatio.toStringAsFixed(2)),
          'borderContrastRatio':
              double.parse(d.qa.borderContrastRatio.toStringAsFixed(2)),
          'selected': d.selected,
        },
    ],
    'excluded': [
      for (final e in report.excluded)
        {
          'name': e.row.original.label,
          'package': e.row.original.package,
          'reason': e.reason.name,
        },
    ],
  };
  return const JsonEncoder.withIndent('  ').convert(payload);
}

/// Automatic Light/Dark icon theme mode, WYSIWYG counterpart generation from
/// existing icons (Rust Rayon + incremental disk cache + bit-identical Apply),
/// glyph regeneration, protected custom handling and Undo.
extension PbControllerTheme on PackBuilderController {
  /// Exposes the JSON QA report exporter on [PackBuilderController].
  String exportThemeQaReport(ThemeCounterpartPreviewReport report) =>
      buildThemeQaReportJson(report);

  String get _themeVariantsDir => p.join(AppPaths.I.root.path, 'theme_variants');

  String? get _themePreviewCacheDir =>
      AppPaths.ready ? p.join(AppPaths.I.root.path, 'theme_preview_cache') : null;

  IconPackThemeMode get iconThemeMode => AppState.I.export.iconThemeMode;

  bool get canUndoThemeCounterparts =>
      _lastThemePairUndo != null && _lastThemePairUndo!.isNotEmpty;

  bool get canUndoGlyphRegeneration =>
      _lastGlyphRegenUndo != null && _lastGlyphRegenUndo!.isNotEmpty;

  bool get _packDominantSourceIsDark {
    if (plate?.mode == 'light') return false;
    if (plate?.mode == 'dark') return true;
    if (iconThemeMode == IconPackThemeMode.light) return false;
    if (iconThemeMode == IconPackThemeMode.dark) return true;
    return !AppState.I.appearance.light;
  }

  /// Real pack plate shape specification (matches `LucentConfig` & Shape Studio 1:1).
  PackShapeSpecDto get currentPackShapeSpec {
    final look = _packLook;
    if (look == null) return const PackShapeSpecDto();
    final cs = look.customShape;
    if (cs != null) {
      return PackShapeSpecDto(
        mode: 'custom',
        customKind: cs.kind.name,
        exponent: cs.exponent,
        sides: cs.sides,
        corner: cs.corner,
        depth: cs.depth,
        inner: cs.inner,
        smoothing: cs.smoothing,
        rotation: cs.rotation,
        sizeRatio: cs.sizeRatio,
      );
    }
    return switch (look.shape) {
      LucentShape.circle => const PackShapeSpecDto(mode: 'circle', sizeRatio: 1.0),
      LucentShape.original => const PackShapeSpecDto(mode: 'original', sizeRatio: 1.0),
      _ => const PackShapeSpecDto(
        mode: 'squircle',
        sizeRatio: 1.0,
        exponent: 4.25,
      ),
    };
  }

  /// Real dark plate RGBA (`[R, G, B, A]`) configured in the current pack.
  /// `0` produces no plate; non-zero stays in the Lucent Nothing range (12–35%, default 0x38 = 22%).
  List<int> get currentDarkPlateRgba {
    final look = _packLook;
    final op = plate?.opacity ?? look?.backdropAlphaDark;
    if (op != null && op <= 0.001) return const [0, 0, 0, 0];
    final a = op != null
        ? (op.clamp(0.12, 0.35) * 255.0).round().clamp(1, 255)
        : kDefaultDarkPlateAlpha;
    return [0, 0, 0, a];
  }

  /// Real light plate RGBA (`[R, G, B, A]`) configured in the current pack.
  /// `0` produces no plate; non-zero stays in the Lucent Nothing range (12–35%, default 0x38 = 22%).
  List<int> get currentLightPlateRgba {
    final look = _packLook;
    final op = plate?.opacity ?? look?.backdropAlphaLight;
    if (op != null && op <= 0.001) return const [0xF2, 0xF4, 0xF8, 0];
    final a = op != null
        ? (op.clamp(0.12, 0.35) * 255.0).round().clamp(1, 255)
        : kDefaultLightPlateAlpha;
    return [0xF2, 0xF4, 0xF8, a];
  }

  int get _targetPackIconSize {
    try {
      final s = AppState.I
          .settingsFor(
            AppState.I.packMode,
            presetId: AppState.I.packPresetId,
            seg: AppState.I.packSegment,
          )
          .size;
      return s.clamp(192, 512);
    } catch (_) {
      return 512;
    }
  }

  int get themePairsReadyCount {
    var n = 0;
    for (final r in rows) {
      if (r.excluded || r.generatedId == null) continue;
      if (hasThemePair(r)) n++;
    }
    return n;
  }

  int get themeEligibleCount {
    var n = 0;
    for (final r in rows) {
      if (!r.excluded && r.generatedId != null) n++;
    }
    return n;
  }

  /// True ONLY when the user explicitly edited the light or dark counterpart
  /// variant (via `saveRowThemeVariantEdit`), so a pack-imported dark icon is
  /// never blocked from generating/regenerating its separate light copy.
  bool hasManualThemeVariant(PbRow r) {
    final tp = AppState.I.packCorrections[r.original.key]?['themePair'];
    if (tp is Map && (tp['manualDark'] == true || tp['manualLight'] == true)) {
      return true;
    }
    return false;
  }

  bool isManualThemePair(PbRow r) => hasManualThemeVariant(r);

  bool hasCurrentSchemaThemePair(PbRow r) {
    if (!hasThemePair(r)) return false;
    if (hasManualThemeVariant(r)) return true;
    final tp = AppState.I.packCorrections[r.original.key]?['themePair'];
    if (tp is Map && tp['schemaVersion'] == kThemePreviewCacheSchemaVersion) {
      return true;
    }
    return false;
  }

  int get themePairsCurrentCount {
    var n = 0;
    for (final r in rows) {
      if (r.excluded || r.generatedId == null) continue;
      if (hasCurrentSchemaThemePair(r)) n++;
    }
    return n;
  }

  int get themePairsStaleCount {
    var n = 0;
    for (final r in rows) {
      if (r.excluded || r.generatedId == null) continue;
      if (hasManualThemeVariant(r)) continue;
      if (hasThemePair(r) && !hasCurrentSchemaThemePair(r)) n++;
    }
    return n;
  }

  bool hasThemePair(PbRow r) {
    final k = r.original.key;
    final d = darkVariantByKey[k];
    final l = lightVariantByKey[k];
    return d != null &&
        l != null &&
        d.isNotEmpty &&
        l.isNotEmpty &&
        File(d).existsSync() &&
        File(l).existsSync();
  }

  IconThemeTransformMode themeTransformModeOf(PbRow r) {
    final raw = AppState.I.packCorrections[r.original.key]?['themeMode'];
    if (raw is String && raw.isNotEmpty) {
      for (final m in IconThemeTransformMode.values) {
        if (m.name == raw) return m;
      }
    }
    return IconThemeTransformMode.auto;
  }

  bool isRowFullBleedHint(PbRow r) {
    final key = r.original.key;
    final cTreat = custom[key]?['treatment'];
    if (cTreat == EditTreatment.fullBleed.name) return true;
    final corr = AppState.I.packCorrections[key];
    if (corr?['customTreatment'] == EditTreatment.fullBleed.name) return true;
    if (corr?['themeMode'] == IconThemeTransformMode.fullImageShapeOnly.name) {
      return true;
    }
    return false;
  }

  bool isRowFullImage(PbRow r) {
    if (isRowFullBleedHint(r)) return true;
    final corr = AppState.I.packCorrections[r.original.key];
    final tpClass = (corr?['themePair'] as Map?)?['semanticClass'] as String?;
    if (tpClass == IconSemanticClass.fullImageArtwork.name) return true;
    final gmClass = (corr?['glyphMeta'] as Map?)?['semanticClass'] as String?;
    if (gmClass == IconSemanticClass.fullImageArtwork.name) return true;
    return false;
  }

  /// Batch-fetches full unmasked Adaptive/launcher icons (`glyphOnly: false`,
  /// `unmasked: true`, at real pack resolution) and caches them on disk so
  /// subsequent previews never re-query `PackageManager`.
  Future<Map<String, ({String? path, Uint8List? bytes})>>
  _fetchFullLauncherOriginals(List<PbRow> targetRows) async {
    if (!Platform.isAndroid && getIconsOverride == null) return const {};
    final cacheBase = _themePreviewCacheDir;
    final origDir = cacheBase != null
        ? Directory(p.join(cacheBase, 'orig_unmasked'))
        : null;
    if (origDir != null && !await origDir.exists()) {
      try {
        await origDir.create(recursive: true);
      } catch (_) {}
    }

    final fetchSize = getIconsOverride != null ? 96 : _targetPackIconSize;
    final out = <String, ({String? path, Uint8List? bytes})>{};
    final missingRows = <PbRow>[];
    final reqApps = <InstalledApp>[];

    for (final r in targetRows) {
      if (r.original.package.isEmpty) continue;
      if (!r.original.id.startsWith('app:') && getIconsOverride == null) {
        continue;
      }
      final key = r.original.key;
      if (origDir != null && getIconsOverride == null) {
        // Check if we already cached this app's unmasked full icon on disk
        final origMtime =
            (r.original.path != null && await File(r.original.path!).exists())
            ? (await File(r.original.path!).lastModified()).millisecondsSinceEpoch
            : 0;
        final cFile = File(
          p.join(
            origDir.path,
            '${_sanitizeDrawable(r.original.package)}_${key.hashCode.toUnsigned(32).toRadixString(16)}_${origMtime}_${fetchSize}_v7.png',
          ),
        );
        if (await cFile.exists() && await cFile.length() > 0) {
          out[key] = (path: cFile.path, bytes: null);
          continue;
        }
      }
      missingRows.add(r);
      reqApps.add(
        InstalledApp(
          label: r.original.label,
          package: r.original.package,
          activity: r.original.activity,
          isSystem: r.original.isSystem,
          isAdaptive: false,
          hasMonochrome: false,
        ),
      );
    }

    if (reqApps.isEmpty) return out;
    try {
      final fetched = getIconsOverride != null
          ? await getIconsOverride!(reqApps, size: fetchSize, glyphOnly: false)
          : await PlatformService.getIcons(
              reqApps,
              size: fetchSize,
              glyphOnly: false,
              unmasked: true,
            );
      final count = fetched.length < missingRows.length
          ? fetched.length
          : missingRows.length;
      for (var i = 0; i < count; i++) {
        final b = fetched[i];
        if (b == null || b.isEmpty) continue;
        final r = missingRows[i];
        final key = r.original.key;
        if (origDir != null && getIconsOverride == null) {
          final origMtime =
              (r.original.path != null && await File(r.original.path!).exists())
              ? (await File(r.original.path!).lastModified()).millisecondsSinceEpoch
              : 0;
          final cFile = File(
            p.join(
              origDir.path,
              '${_sanitizeDrawable(r.original.package)}_${key.hashCode.toUnsigned(32).toRadixString(16)}_${origMtime}_${fetchSize}_v7.png',
            ),
          );
          try {
            await cFile.writeAsBytes(b, flush: true);
            out[key] = (path: cFile.path, bytes: null);
            continue;
          } catch (_) {}
        }
        out[key] = (path: null, bytes: b);
      }
    } catch (_) {}
    return out;
  }

  /// Resolves the best un-plated original source image available for full-image detection.
  Future<({String? path, Uint8List? bytes, String source})>
  _resolveOriginalForFullImage(
    PbRow row,
    Map<String, ({String? path, Uint8List? bytes})> fullLauncherByKey,
  ) async {
    final key = row.original.key;
    final cSrc = custom[key]?['src'];
    if (cSrc != null && cSrc.isNotEmpty && await File(cSrc).exists()) {
      return (path: cSrc, bytes: null, source: 'custom_src');
    }
    final g =
        generatedById(row.generatedId) ??
        generated.where((e) => e.id == row.generatedId).firstOrNull;
    if (g != null &&
        g.sourcePath != null &&
        g.sourcePath!.isNotEmpty &&
        await File(g.sourcePath!).exists()) {
      return (path: g.sourcePath, bytes: null, source: 'studio_src');
    }
    final fullLauncher = fullLauncherByKey[key];
    if (fullLauncher != null) {
      if (fullLauncher.path != null && await File(fullLauncher.path!).exists()) {
        return (path: fullLauncher.path, bytes: null, source: 'android_launcher_full');
      }
      if (fullLauncher.bytes != null && fullLauncher.bytes!.isNotEmpty) {
        return (path: null, bytes: fullLauncher.bytes, source: 'android_launcher_full');
      }
    }
    if (row.original.path != null &&
        row.original.path!.isNotEmpty &&
        await File(row.original.path!).exists()) {
      return (path: row.original.path, bytes: null, source: 'row_original');
    }
    if (row.original.bytes != null && row.original.bytes!.isNotEmpty) {
      return (path: null, bytes: row.original.bytes, source: 'row_original');
    }
    return (path: null, bytes: null, source: 'missing');
  }

  Set<String> duplicateRowNames() {
    final counts = <String, int>{};
    for (final r in rows) {
      final nm = nameOf(r).trim().toLowerCase();
      counts[nm] = (counts[nm] ?? 0) + 1;
    }
    return {
      for (final e in counts.entries)
        if (e.value > 1) e.key,
    };
  }

  int _compareRowsAZ(PbRow a, PbRow b) {
    final na = nameOf(a).trim().toLowerCase();
    final nb = nameOf(b).trim().toLowerCase();
    final c1 = na.compareTo(nb);
    if (c1 != 0) return c1;
    final c2 = a.original.package.toLowerCase().compareTo(
      b.original.package.toLowerCase(),
    );
    if (c2 != 0) return c2;
    return a.original.activity.toLowerCase().compareTo(
      b.original.activity.toLowerCase(),
    );
  }

  Future<void> setIconThemeMode(
    IconPackThemeMode mode, {
    required bool phoneIsDark,
  }) async {
    final prev = AppState.I.export.iconThemeMode;
    AppState.I.update(() {
      AppState.I.export.iconThemeMode = mode;
      if (mode == IconPackThemeMode.followSystem) {
        AppState.I.export.lightDarkIcons = true;
      }
    });
    notifyListeners();
    if (Platform.isAndroid) {
      try {
        await PlatformService.followThemeSet(
          mode == IconPackThemeMode.followSystem,
        );
      } catch (_) {}
      if (prev != mode && themePairsReadyCount > 0) {
        final targetDark = switch (mode) {
          IconPackThemeMode.dark => true,
          IconPackThemeMode.light => false,
          IconPackThemeMode.followSystem => phoneIsDark,
        };
        try {
          await PlatformService.devicePackRefreshTheme(targetDark);
        } catch (_) {}
      }
    }
  }

  void restorePersistedThemePairs() {
    final corrs = AppState.I.packCorrections;
    for (final entry in corrs.entries) {
      final tp = entry.value['themePair'];
      if (tp is! Map) continue;
      final dPath = tp['darkPath'] as String?;
      final lPath = tp['lightPath'] as String?;
      if (dPath != null && dPath.isNotEmpty && File(dPath).existsSync()) {
        darkVariantByKey[entry.key] = dPath;
      }
      if (lPath != null && lPath.isNotEmpty && File(lPath).existsSync()) {
        lightVariantByKey[entry.key] = lPath;
      }
    }
  }

  /// Resolves the TRUE active pack icon for [row] with strict custom precedence:
  /// custom[key]['path'] ALWAYS wins over stale in-memory `generated.bytes` when
  /// the row is customized, eliminating preview vs launcher scale/icon divergence.
  ({String? path, Uint8List? bytes})? _existingIconSource(PbRow row) {
    final cp = custom[row.original.key]?['path'];
    if ((row.custom || row.generatedId?.startsWith('custom:') == true) &&
        cp != null &&
        cp.isNotEmpty &&
        File(cp).existsSync()) {
      return (path: cp, bytes: null);
    }
    final g =
        generatedById(row.generatedId) ??
        generated.where((e) => e.id == row.generatedId).firstOrNull;
    if (g != null) {
      if (g.path != null && g.path!.isNotEmpty && File(g.path!).existsSync()) {
        return (path: g.path, bytes: null);
      }
      if (g.bytes != null && g.bytes!.isNotEmpty) {
        return (path: null, bytes: g.bytes);
      }
    }
    if (cp != null && cp.isNotEmpty && File(cp).existsSync()) {
      return (path: cp, bytes: null);
    }
    return null;
  }

  Future<Uint8List?> _existingIconBytes(PbRow row) async {
    final src = _existingIconSource(row);
    if (src == null) return null;
    if (src.bytes != null) return src.bytes;
    if (src.path != null) return File(src.path!).readAsBytes();
    return null;
  }

  String _fileOrBytesSignature(String? path, Uint8List? bytes) {
    if (path != null && path.isNotEmpty) {
      try {
        final st = File(path).statSync();
        return '$path|${st.size}|${st.modified.millisecondsSinceEpoch}';
      } catch (_) {}
    }
    if (bytes != null) {
      return 'mem:${bytes.length}:${fnv1a64Hex(bytes)}';
    }
    return 'none';
  }

  Future<({Uint8List bytes, String kind, bool alphaFg})?>
  _existingGlyphSourceBytes(PbRow row) async {
    final key = row.original.key;
    final cSrc = custom[key]?['src'];
    if (cSrc != null && cSrc.isNotEmpty && await File(cSrc).exists()) {
      return (
        bytes: await File(cSrc).readAsBytes(),
        kind: 'custom_src',
        alphaFg: false,
      );
    }
    final cPath = custom[key]?['path'];
    if (cPath != null && cPath.isNotEmpty && await File(cPath).exists()) {
      return (
        bytes: await File(cPath).readAsBytes(),
        kind: 'custom_icon',
        alphaFg: false,
      );
    }
    final g =
        generatedById(row.generatedId) ??
        generated.where((e) => e.id == row.generatedId).firstOrNull;
    if (g != null) {
      if (g.sourcePath != null &&
          g.sourcePath!.isNotEmpty &&
          await File(g.sourcePath!).exists()) {
        return (
          bytes: await File(g.sourcePath!).readAsBytes(),
          kind: 'studio_src',
          alphaFg: g.alphaForeground,
        );
      }
      if (g.path != null && await File(g.path!).exists()) {
        return (
          bytes: await File(g.path!).readAsBytes(),
          kind: 'generated',
          alphaFg: g.alphaForeground,
        );
      }
      if (g.bytes != null && g.bytes!.isNotEmpty) {
        return (
          bytes: g.bytes!,
          kind: 'generated',
          alphaFg: g.alphaForeground,
        );
      }
    }
    if (row.original.path != null &&
        row.original.path!.isNotEmpty &&
        await File(row.original.path!).exists()) {
      return (
        bytes: await File(row.original.path!).readAsBytes(),
        kind: 'original',
        alphaFg: row.original.alphaForeground,
      );
    }
    if (row.original.bytes != null && row.original.bytes!.isNotEmpty) {
      return (
        bytes: row.original.bytes!,
        kind: 'original',
        alphaFg: row.original.alphaForeground,
      );
    }
    return null;
  }

  /// Generates a reconciled, A-Z sorted WYSIWYG preview report using:
  /// - Incremental persistent disk cache (`theme_preview_cache/`) keyed by
  ///   `(packFileSig, origSig, mode, fullBleedHint, darkPlate, lightPlate, shapeSpec)`
  /// - Parallel Rust `icon_core` Rayon batch on cache misses (with single-pass
  ///   Dart LUT mirror fallback in headless host tests)
  /// - Progressive chunked streaming via [onPartialReport] so warm items open immediately.
  Future<ThemeCounterpartPreviewReport> previewThemeCounterpartsReport({
    required bool includeProtected,
    bool forceRegenerate = false,
    bool useIsolate = true,
    void Function(int done, int total)? onProgress,
    void Function(ThemeCounterpartPreviewReport partial)? onPartialReport,
    bool Function()? isCancelled,
  }) async {
    final sw = Stopwatch()..start();
    final sortedRows = List<PbRow>.of(rows)..sort(_compareRowsAZ);
    final dups = duplicateRowNames();
    final packIsDark = _packDominantSourceIsDark;
    final darkPlate = currentDarkPlateRgba;
    final lightPlate = currentLightPlateRgba;
    final shapeSpec = currentPackShapeSpec;
    final cacheDirStr = _themePreviewCacheDir;
    if (cacheDirStr != null) {
      try {
        await ensureThemePreviewCacheReady(cacheDirStr);
      } catch (_) {}
    }

    final candidates = <PbRow>[];
    final excluded = <ThemeExcludedEntry>[];

    for (final r in sortedRows) {
      if (r.excluded) {
        excluded.add(
          ThemeExcludedEntry(row: r, reason: ThemeExcludeReason.packExcluded),
        );
        continue;
      }
      if (r.generatedId == null) {
        excluded.add(
          ThemeExcludedEntry(row: r, reason: ThemeExcludeReason.missingIcon),
        );
        continue;
      }
      final savedMode = themeTransformModeOf(r);
      if (savedMode == IconThemeTransformMode.exclude) {
        excluded.add(
          ThemeExcludedEntry(row: r, reason: ThemeExcludeReason.userExcluded),
        );
        continue;
      }
      if (!includeProtected && hasManualThemeVariant(r)) {
        excluded.add(
          ThemeExcludedEntry(
            row: r,
            reason: ThemeExcludeReason.protectedSkipped,
          ),
        );
        continue;
      }
      if (!forceRegenerate && hasCurrentSchemaThemePair(r)) {
        excluded.add(
          ThemeExcludedEntry(row: r, reason: ThemeExcludeReason.alreadyPaired),
        );
        continue;
      }
      candidates.add(r);
    }

    final fullLauncherByKey = await _fetchFullLauncherOriginals(candidates);
    final slots = List<ThemeCounterpartDraft?>.filled(candidates.length, null);
    final misses = <_CandidateWorkItem>[];
    var cacheHits = 0;

    final globalSalt =
        'f7v2|d:${darkPlate.join(",")}|l:${lightPlate.join(",")}|'
        's:${shapeSpec.cacheSignature}|pDark:$packIsDark';

    for (var i = 0; i < candidates.length; i++) {
      if (isCancelled?.call() == true) break;
      final r = candidates[i];
      final packSrc = _existingIconSource(r);
      if (packSrc == null) {
        excluded.add(
          ThemeExcludedEntry(row: r, reason: ThemeExcludeReason.missingFile),
        );
        continue;
      }
      final isProt = isUserCustomized(r);
      final savedMode = themeTransformModeOf(r);
      final fullBleedHint = isRowFullBleedHint(r);
      final orig = (!fullBleedHint && savedMode == IconThemeTransformMode.auto)
          ? await _resolveOriginalForFullImage(r, fullLauncherByKey)
          : (path: null, bytes: null, source: 'skipped');
      final origUnavailable =
          !fullBleedHint &&
          savedMode == IconThemeTransformMode.auto &&
          orig.path == null &&
          (orig.bytes == null || orig.bytes!.isEmpty);

      final packSig = _fileOrBytesSignature(packSrc.path, packSrc.bytes);
      final origSig = _fileOrBytesSignature(orig.path, orig.bytes);
      final cacheKey = fnv1a64Hex(
        utf8.encode(
          '${r.original.key}|$packSig|$origSig|${savedMode.name}|'
          '$fullBleedHint|$origUnavailable',
        ),
        globalSalt,
      );

      final metaPath = cacheDirStr != null
          ? p.join(cacheDirStr, '$cacheKey.json')
          : null;
      final darkCachePath = cacheDirStr != null
          ? p.join(cacheDirStr, '${cacheKey}_dark.png')
          : null;
      final lightCachePath = cacheDirStr != null
          ? p.join(cacheDirStr, '${cacheKey}_light.png')
          : null;

      if (!forceRegenerate &&
          metaPath != null &&
          darkCachePath != null &&
          lightCachePath != null &&
          await File(metaPath).exists() &&
          await File(darkCachePath).exists() &&
          await File(lightCachePath).exists()) {
        try {
          final meta =
              (jsonDecode(await File(metaPath).readAsString()) as Map)
                  .cast<String, dynamic>();
          final qa = IconThemeQaMetrics.fromJson(
            (meta['qa'] as Map).cast<String, dynamic>(),
          );
          final srcIsDark = meta['sourceIsDark'] != false;
          final isFull =
              qa.semanticClass == IconSemanticClass.fullImageArtwork ||
              qa.appliedMode == IconThemeTransformMode.fullImageShapeOnly;
          final isExcl =
              qa.appliedMode == IconThemeTransformMode.exclude ||
              savedMode == IconThemeTransformMode.exclude;
          slots[i] = ThemeCounterpartDraft(
            row: r,
            sourceFilePath: packSrc.path,
            sourceBytes: packSrc.bytes,
            darkCachePath: darkCachePath,
            lightCachePath: lightCachePath,
            qa: qa,
            isProtected: isProt,
            sourceIsDark: srcIsDark,
            modeOverride: savedMode,
            selected: !isExcl && (isFull || !qa.needsReview),
          );
          cacheHits++;
          continue;
        } catch (_) {
          // Corrupted cache entry -> fall through and regenerate cleanly
        }
      }

      misses.add(
        _CandidateWorkItem(
          index: i,
          row: r,
          packPath: packSrc.path,
          packBytes: packSrc.bytes,
          origPath: orig.path,
          origBytes: orig.bytes,
          origUnavailable: origUnavailable,
          savedMode: savedMode,
          fullBleedHint: fullBleedHint,
          isProtected: isProt,
          cacheKey: cacheKey,
          metaPath: metaPath,
          darkCachePath: darkCachePath,
          lightCachePath: lightCachePath,
        ),
      );
    }

    var doneCount = cacheHits;
    final totalActive = cacheHits + misses.length;
    onProgress?.call(doneCount, totalActive);

    ThemeCounterpartPreviewReport snapshotReport(String eng) {
      final currentDrafts = <ThemeCounterpartDraft>[
        for (final d in slots) ?d,
      ];
      final sortedExcl = List<ThemeExcludedEntry>.of(excluded)
        ..sort((a, b) => _compareRowsAZ(a.row, b.row));
      return ThemeCounterpartPreviewReport(
        totalPackRows: sortedRows.length,
        drafts: currentDrafts,
        excluded: sortedExcl,
        duplicateNames: dups,
        packSourceIsDark: packIsDark,
        elapsedMs: sw.elapsedMilliseconds,
        cacheHits: cacheHits,
        cacheMisses: misses.length,
        engineName: eng,
      );
    }

    if (cacheHits > 0 && misses.isNotEmpty) {
      onPartialReport?.call(snapshotReport('disk_cache_partial'));
      if (useIsolate) await Future<void>.delayed(Duration.zero);
    }

    var usedEngine = misses.isEmpty ? 'disk_cache' : 'dart_lut';
    const chunkSize = 24;

    for (var start = 0; start < misses.length; start += chunkSize) {
      if (isCancelled?.call() == true) break;
      final end = (start + chunkSize < misses.length)
          ? start + chunkSize
          : misses.length;
      final chunk = misses.sublist(start, end);

      var handledByNative = false;
      if (useIsolate && cacheDirStr != null && isNativeCounterpartAvailable) {
        final nativeItems = <Map<String, dynamic>>[];
        final tempFiles = <File>[];
        for (final w in chunk) {
          var pPath = w.packPath;
          if (pPath == null && w.packBytes != null) {
            final tf = File(p.join(cacheDirStr, '${w.cacheKey}_in.tmp.png'));
            await tf.writeAsBytes(w.packBytes!, flush: true);
            pPath = tf.path;
            tempFiles.add(tf);
          }
          var oPath = w.origPath;
          if (oPath == null && w.origBytes != null && w.origBytes!.isNotEmpty) {
            final tf = File(p.join(cacheDirStr, '${w.cacheKey}_orig.tmp.png'));
            await tf.writeAsBytes(w.origBytes!, flush: true);
            oPath = tf.path;
            tempFiles.add(tf);
          }
          if (pPath == null) continue;
          final fgPath = AppPaths.ready
              ? ForegroundStore.shared.pathFor(masterKeyOf(w.row.original))
              : null;
          nativeItems.add({
            'key': w.cacheKey,
            'pack_png_path': pPath,
            'orig_png_path': ?oPath,
            if (fgPath != null && await File(fgPath).exists())
              'foreground_png_path': fgPath,
            'orig_unavailable': w.origUnavailable,
            'mode_override': w.savedMode.name,
            'hint_full_bleed': w.fullBleedHint,
            'out_dark_path': w.darkCachePath!,
            'out_light_path': w.lightCachePath!,
          });
        }

        final resp = await runNativeCounterpartBatch({
          'dark_plate': darkPlate,
          'light_plate': lightPlate,
          'shape': shapeSpec.toJson(),
          'pack_source_is_dark_hint': packIsDark,
          'threads': AppState.I.threads.clamp(2, 6),
          'items': nativeItems,
        });

        for (final tf in tempFiles) {
          try {
            if (await tf.exists()) await tf.delete();
          } catch (_) {}
        }

        if (resp != null && resp['ok'] == true && resp['items'] is List) {
          usedEngine = 'rust_rayon';
          handledByNative = true;
          final byKey = <String, Map<String, dynamic>>{
            for (final raw in (resp['items'] as List))
              if (raw is Map && raw['key'] is String)
                raw['key'] as String: raw.cast<String, dynamic>(),
          };
          for (final w in chunk) {
            final itemResp = byKey[w.cacheKey];
            if (itemResp == null ||
                itemResp['ok'] != true ||
                itemResp['qa'] is! Map) {
              continue;
            }
            final srcIsDark = itemResp['source_is_dark'] != false;
            final qa = IconThemeQaMetrics.fromNativeDto(
              (itemResp['qa'] as Map).cast<String, dynamic>(),
              targetDark: !srcIsDark,
            );
            if (w.metaPath != null) {
              try {
                await File(w.metaPath!).writeAsString(
                  jsonEncode({
                    'sourceIsDark': srcIsDark,
                    'qa': qa.toJson(),
                  }),
                  flush: true,
                );
              } catch (_) {}
            }
            final isFull =
                qa.semanticClass == IconSemanticClass.fullImageArtwork ||
                qa.appliedMode == IconThemeTransformMode.fullImageShapeOnly;
            final isExcl =
                qa.appliedMode == IconThemeTransformMode.exclude ||
                w.savedMode == IconThemeTransformMode.exclude;
            slots[w.index] = ThemeCounterpartDraft(
              row: w.row,
              sourceFilePath: w.packPath,
              sourceBytes: w.packBytes,
              darkCachePath: w.darkCachePath,
              lightCachePath: w.lightCachePath,
              qa: qa,
              isProtected: w.isProtected,
              sourceIsDark: srcIsDark,
              modeOverride: w.savedMode,
              selected: !isExcl && (isFull || !qa.needsReview),
            );
          }
        }
      }

      if (!handledByNative) {
        // Host / headless fallback using synchronized 1-pass Dart LUT engine
        for (final w in chunk) {
          if (isCancelled?.call() == true) break;
          final rawPack =
              w.packBytes ??
              (w.packPath != null && await File(w.packPath!).exists()
                  ? await File(w.packPath!).readAsBytes()
                  : null);
          if (rawPack == null || rawPack.isEmpty) continue;

          var fullBleed = w.fullBleedHint;
          var effectiveBytes = rawPack;

          if (!fullBleed && w.savedMode == IconThemeTransformMode.auto) {
            final rawOrig =
                w.origBytes ??
                (w.origPath != null && await File(w.origPath!).exists()
                    ? await File(w.origPath!).readAsBytes()
                    : null);
            if (rawOrig != null && rawOrig.isNotEmpty) {
              final probe = await probeFullImageFromOriginalPng(
                rawOrig,
                useIsolate: useIsolate,
              );
              if (probe.isFullImage) {
                fullBleed = true;
                final packProbe = await probeFullImageFromOriginalPng(
                  rawPack,
                  useIsolate: useIsolate,
                );
                if (!packProbe.isFullImage) {
                  final packDec = await decodePngToRgba(rawPack);
                  effectiveBytes = await applyPackShapeMaskPng(
                    rawOrig,
                    targetWidth: packDec.width,
                    targetHeight: packDec.height,
                    shape: shapeSpec,
                  );
                }
              }
            }
          }

          final pair = await generateCounterpartPairSinglePassFromPng(
            effectiveBytes,
            darkPlateRgba: darkPlate,
            lightPlateRgba: lightPlate,
            modeOverride: w.savedMode,
            hintFullBleed: fullBleed,
            originalSourceUnavailable: w.origUnavailable,
            packSourceIsDarkHint: packIsDark,
            useIsolate: useIsolate,
          );

          String? dCache;
          String? lCache;
          if (w.darkCachePath != null &&
              w.lightCachePath != null &&
              w.metaPath != null) {
            try {
              await File(w.darkCachePath!).writeAsBytes(pair.darkPng, flush: true);
              await File(w.lightCachePath!).writeAsBytes(
                pair.lightPng,
                flush: true,
              );
              await File(w.metaPath!).writeAsString(
                jsonEncode({
                  'sourceIsDark': pair.sourceIsDark,
                  'qa': pair.qa.toJson(),
                }),
                flush: true,
              );
              dCache = w.darkCachePath;
              lCache = w.lightCachePath;
            } catch (_) {}
          }

          final isFull =
              pair.qa.semanticClass == IconSemanticClass.fullImageArtwork ||
              pair.qa.appliedMode == IconThemeTransformMode.fullImageShapeOnly;
          final isExcl =
              pair.qa.appliedMode == IconThemeTransformMode.exclude ||
              w.savedMode == IconThemeTransformMode.exclude;

          slots[w.index] = ThemeCounterpartDraft(
            row: w.row,
            sourceFilePath: w.packPath,
            sourceBytes: effectiveBytes,
            darkBytes: dCache == null ? pair.darkPng : null,
            lightBytes: lCache == null ? pair.lightPng : null,
            darkCachePath: dCache,
            lightCachePath: lCache,
            qa: pair.qa,
            isProtected: w.isProtected,
            sourceIsDark: pair.sourceIsDark,
            modeOverride: w.savedMode,
            selected: !isExcl && (isFull || !pair.qa.needsReview),
          );
        }
      }

      doneCount += chunk.length;
      onProgress?.call(doneCount, totalActive);
      onPartialReport?.call(snapshotReport(usedEngine));
      if (useIsolate) await Future<void>.delayed(Duration.zero);
    }

    sw.stop();
    lastThemePreviewElapsedMs = sw.elapsedMilliseconds;
    lastThemePreviewCacheHits = cacheHits;
    lastThemePreviewCacheMisses = misses.length;
    lastThemePreviewEngine = usedEngine;
    debugPrint(
      '[IconFormatter] ThemePreview total=${sortedRows.length} '
      'hits=$cacheHits misses=${misses.length} '
      'engine=$usedEngine elapsed=${sw.elapsedMilliseconds}ms',
    );
    return snapshotReport(usedEngine);
  }

  /// Recomputes one preview draft in place when the user changes its per-icon
  /// mode (`Solo piatto`, `Inverti neutri glifo`, `Mantieni originale`, `Escludi`),
  /// updating its disk cache files so Apply remains bit-for-bit identical.
  Future<void> recomputeThemeDraft(
    ThemeCounterpartDraft draft,
    IconThemeTransformMode newMode, {
    bool useIsolate = true,
  }) async {
    final targetDark = !draft.sourceIsDark;
    final targetPlate = targetDark ? currentDarkPlateRgba : currentLightPlateRgba;
    final srcBytes = draft.sourceBytes;
    final res = await generateCounterpartRgbaOnIsolate(
      srcBytes,
      targetDark: targetDark,
      targetPlateRgba: targetPlate,
      modeOverride: newMode,
      hintFullBleed:
          newMode == IconThemeTransformMode.fullImageShapeOnly ||
          (newMode == IconThemeTransformMode.auto &&
              isRowFullBleedHint(draft.row)),
      packSourceIsDarkHint: draft.sourceIsDark,
      useIsolate: useIsolate,
    );
    draft.modeOverride = newMode;
    draft.qa = res.qa;
    final isIdentical =
        res.qa.appliedMode == IconThemeTransformMode.fullImageShapeOnly ||
        res.qa.appliedMode == IconThemeTransformMode.keepOriginal;
    final nextDark = isIdentical
        ? srcBytes
        : (draft.sourceIsDark ? srcBytes : res.pngBytes);
    final nextLight = isIdentical
        ? srcBytes
        : (draft.sourceIsDark ? res.pngBytes : srcBytes);

    final cacheDirStr = _themePreviewCacheDir;
    if (cacheDirStr != null) {
      try {
        final key = fnv1a64Hex(
          srcBytes,
          'manual|${draft.row.original.key}|${newMode.name}|${targetPlate.join(",")}',
        );
        final dFile = File(p.join(cacheDirStr, '${key}_dark.png'));
        final lFile = File(p.join(cacheDirStr, '${key}_light.png'));
        await dFile.writeAsBytes(nextDark, flush: true);
        await lFile.writeAsBytes(nextLight, flush: true);
        draft._darkBytes = null;
        draft._lightBytes = null;
        draft.darkCachePath = dFile.path;
        draft.lightCachePath = lFile.path;
      } catch (_) {
        draft.darkBytes = nextDark;
        draft.lightBytes = nextLight;
      }
    } else {
      draft.darkBytes = nextDark;
      draft.lightBytes = nextLight;
    }

    if (newMode == IconThemeTransformMode.exclude) {
      draft.selected = false;
    } else {
      draft.selected = !res.qa.needsReview || draft.isFullImage;
    }
  }

  Future<IconCounterpartResult> generateCounterpartRgbaOnIsolate(
    Uint8List pngBytes, {
    required bool targetDark,
    required List<int> targetPlateRgba,
    required IconThemeTransformMode modeOverride,
    required bool hintFullBleed,
    required bool packSourceIsDarkHint,
    required bool useIsolate,
  }) async {
    final dec = await decodePngToRgba(pngBytes);
    return generateCounterpartRgba(
      rgba: dec.rgba,
      width: dec.width,
      height: dec.height,
      targetDark: targetDark,
      targetPlateRgbaOverride: targetPlateRgba,
      modeOverride: modeOverride,
      hintFullBleed: hintFullBleed,
      packSourceIsDarkHint: packSourceIsDarkHint,
    );
  }

  Future<List<ThemeCounterpartDraft>> previewThemeCounterparts({
    required bool includeProtected,
    bool forceRegenerate = false,
    bool useIsolate = true,
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final report = await previewThemeCounterpartsReport(
      includeProtected: includeProtected,
      forceRegenerate: forceRegenerate,
      useIsolate: useIsolate,
      onProgress: onProgress,
      isCancelled: isCancelled,
    );
    return report.drafts;
  }

  /// Applies only user-confirmed [drafts], copying the exact preview cache files
  /// bit-for-bit to `theme_variants/dark` & `theme_variants/light` so
  /// `SHA-256(preview) == SHA-256(applied launcher icon)` is strictly guaranteed.
  Future<int> applyThemeCounterpartDrafts(
    List<ThemeCounterpartDraft> drafts,
  ) async {
    final toApply = [
      for (final d in drafts)
        if (d.selected && !d.isExcludedByMode) d,
    ];
    final toExclude = [
      for (final d in drafts)
        if (d.isExcludedByMode) d,
    ];
    if (toApply.isEmpty && toExclude.isEmpty) return 0;

    final darkDir = Directory(p.join(_themeVariantsDir, 'dark'));
    final lightDir = Directory(p.join(_themeVariantsDir, 'light'));
    if (toApply.isNotEmpty) {
      await darkDir.create(recursive: true);
      await lightDir.create(recursive: true);
    }

    final undo = <_ThemePairUndoEntry>[];
    var applied = 0;

    for (final d in toExclude) {
      final key = d.row.original.key;
      final existingCorr = AppState.I.packCorrections[key];
      undo.add(
        _ThemePairUndoEntry(
          key: key,
          prevDarkPath: darkVariantByKey[key],
          prevLightPath: lightVariantByKey[key],
          prevCorr: existingCorr == null
              ? null
              : Map<String, dynamic>.from(existingCorr),
        ),
      );
      final nextCorr = Map<String, dynamic>.from(existingCorr ?? {});
      nextCorr['themeMode'] = IconThemeTransformMode.exclude.name;
      AppState.I.packCorrections[key] = nextCorr;
    }

    for (final d in toApply) {
      final r = d.row;
      final key = r.original.key;
      final existingCorr = AppState.I.packCorrections[key];
      undo.add(
        _ThemePairUndoEntry(
          key: key,
          prevDarkPath: darkVariantByKey[key],
          prevLightPath: lightVariantByKey[key],
          prevCorr: existingCorr == null
              ? null
              : Map<String, dynamic>.from(existingCorr),
        ),
      );
      final safeName =
          '${_sanitizeDrawable(r.original.package.isNotEmpty ? r.original.package : r.original.title)}_${key.hashCode.toUnsigned(32).toRadixString(16)}.png';
      final dPath = p.join(darkDir.path, safeName);
      final lPath = p.join(lightDir.path, safeName);

      final existingTp = existingCorr?['themePair'] is Map
          ? Map<String, dynamic>.from(existingCorr!['themePair'] as Map)
          : null;
      final keepManualDark = existingTp?['manualDark'] == true;
      final keepManualLight = existingTp?['manualLight'] == true;
      if (keepManualDark && keepManualLight) {
        continue;
      }

      // Bit-for-bit file copy from disk preview cache when present!
      // Preserve any side explicitly edited by hand (`manualDark`/`manualLight`).
      if (!keepManualDark) {
        if (d.hasDiskCacheFiles) {
          await File(d.darkCachePath!).copy(dPath);
        } else {
          await File(dPath).writeAsBytes(d.darkBytes, flush: true);
        }
        _evictImage(dPath);
        darkVariantByKey[key] = dPath;
      }
      if (!keepManualLight) {
        if (d.hasDiskCacheFiles) {
          await File(d.lightCachePath!).copy(lPath);
        } else {
          await File(lPath).writeAsBytes(d.lightBytes, flush: true);
        }
        _evictImage(lPath);
        lightVariantByKey[key] = lPath;
      }
      final nextCorr = Map<String, dynamic>.from(existingCorr ?? {});
      if (d.modeOverride != IconThemeTransformMode.auto) {
        nextCorr['themeMode'] = d.modeOverride.name;
      }
      nextCorr['themePair'] = {
        'darkPath': keepManualDark
            ? (darkVariantByKey[key] ?? existingTp?['darkPath'] ?? dPath)
            : dPath,
        'lightPath': keepManualLight
            ? (lightVariantByKey[key] ?? existingTp?['lightPath'] ?? lPath)
            : lPath,
        if (keepManualDark) 'manualDark': true,
        if (keepManualLight) 'manualLight': true,
        'schemaVersion': kThemePreviewCacheSchemaVersion,
        'sourcePolarity': d.sourceIsDark ? 'dark' : 'light',
        'semanticClass': d.qa.semanticClass.name,
        'mode': d.qa.appliedMode.name,
        'needsReview': d.qa.needsReview,
        'reviewReason': d.qa.reviewReason,
        'reviewDetail': d.qa.reviewDetail,
        'contrast': double.parse(d.qa.contrastRatio.toStringAsFixed(2)),
        'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
      };
      AppState.I.packCorrections[key] = nextCorr;
      applied++;
    }
    _lastThemePairUndo = undo;
    AppState.I.update(() {
      if (applied > 0) AppState.I.export.lightDarkIcons = true;
    });
    notifyListeners();
    await flushPersist();
    return applied;
  }

  Future<bool> undoLastThemeCounterparts() async {
    final undo = _lastThemePairUndo;
    if (undo == null || undo.isEmpty) return false;
    for (final e in undo) {
      if (e.prevDarkPath != null) {
        darkVariantByKey[e.key] = e.prevDarkPath!;
      } else {
        darkVariantByKey.remove(e.key);
      }
      if (e.prevLightPath != null) {
        lightVariantByKey[e.key] = e.prevLightPath!;
      } else {
        lightVariantByKey.remove(e.key);
      }
      if (e.prevCorr != null) {
        AppState.I.packCorrections[e.key] = e.prevCorr!;
      } else {
        AppState.I.packCorrections.remove(e.key);
      }
    }
    _lastThemePairUndo = null;
    AppState.I.update(() {});
    notifyListeners();
    await flushPersist();
    return true;
  }

  Future<IconThemeQaMetrics?> setRowThemeTransformMode(
    PbRow row,
    IconThemeTransformMode mode, {
    bool useIsolate = true,
  }) async {
    final key = row.original.key;
    final corr = Map<String, dynamic>.from(
      AppState.I.packCorrections[key] ?? {},
    );
    if (mode == IconThemeTransformMode.auto) {
      corr.remove('themeMode');
    } else {
      corr['themeMode'] = mode.name;
    }
    AppState.I.update(() => AppState.I.packCorrections[key] = corr);
    if (mode == IconThemeTransformMode.exclude) {
      await removeRowCounterpart(row, keepThemeMode: true);
      return null;
    }
    return regenerateRowCounterpart(
      row,
      modeOverride: mode,
      useIsolate: useIsolate,
    );
  }

  Future<IconThemeQaMetrics?> regenerateRowCounterpart(
    PbRow row, {
    IconThemeTransformMode? modeOverride,
    bool useIsolate = true,
  }) async {
    final bytes = await _existingIconBytes(row);
    if (bytes == null || bytes.isEmpty) return null;
    final mode = modeOverride ?? themeTransformModeOf(row);
    final pair = await generateCounterpartPairSinglePassFromPng(
      bytes,
      darkPlateRgba: currentDarkPlateRgba,
      lightPlateRgba: currentLightPlateRgba,
      modeOverride: mode,
      hintFullBleed: isRowFullBleedHint(row),
      packSourceIsDarkHint: _packDominantSourceIsDark,
      useIsolate: useIsolate,
    );
    final draft = ThemeCounterpartDraft(
      row: row,
      sourceBytes: bytes,
      darkBytes: pair.darkPng,
      lightBytes: pair.lightPng,
      qa: pair.qa,
      isProtected: isUserCustomized(row),
      sourceIsDark: pair.sourceIsDark,
      modeOverride: mode,
      selected: true,
    );
    await applyThemeCounterpartDrafts([draft]);
    return draft.qa;
  }

  Future<void> saveRowThemeVariantEdit(
    PbRow row,
    Uint8List png, {
    required bool dark,
  }) async {
    final dir = Directory(p.join(_themeVariantsDir, dark ? 'dark' : 'light'));
    await dir.create(recursive: true);
    final key = row.original.key;
    final safeName =
        '${_sanitizeDrawable(row.original.package.isNotEmpty ? row.original.package : row.original.title)}_${key.hashCode.toUnsigned(32).toRadixString(16)}.png';
    final path = p.join(dir.path, safeName);
    await File(path).writeAsBytes(png, flush: true);
    _evictImage(path);
    if (dark) {
      darkVariantByKey[key] = path;
    } else {
      lightVariantByKey[key] = path;
    }
    final corr = Map<String, dynamic>.from(
      AppState.I.packCorrections[key] ?? {},
    );
    final tp = Map<String, dynamic>.from((corr['themePair'] as Map?) ?? {});
    tp[dark ? 'darkPath' : 'lightPath'] = path;
    tp[dark ? 'manualDark' : 'manualLight'] = true;
    tp['needsReview'] = false;
    tp['reviewReason'] = '';
    corr['themePair'] = tp;
    corr['customLocked'] = true;
    corr['customOrigin'] = (corr['customOrigin'] as String?) ?? 'edit';
    corr['customAtMs'] = DateTime.now().millisecondsSinceEpoch;
    row.customLocked = true;
    AppState.I.update(() => AppState.I.packCorrections[key] = corr);
    notifyListeners();
    await flushPersist();
    await syncCustomPackages();
  }

  Future<void> removeRowCounterpart(
    PbRow row, {
    bool keepThemeMode = false,
  }) async {
    final key = row.original.key;
    final d = darkVariantByKey.remove(key);
    final l = lightVariantByKey.remove(key);
    final corr = Map<String, dynamic>.from(
      AppState.I.packCorrections[key] ?? {},
    );
    corr.remove('themePair');
    if (!keepThemeMode) corr.remove('themeMode');
    AppState.I.update(() {
      if (corr.isEmpty) {
        AppState.I.packCorrections.remove(key);
      } else {
        AppState.I.packCorrections[key] = corr;
      }
    });
    for (final path in [d, l]) {
      if (path != null && path.startsWith(_themeVariantsDir)) {
        try {
          final f = File(path);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
    notifyListeners();
    await flushPersist();
  }

  // ---------------------------------------------------------------------------
  // Rigenera glyph (rebuild ForegroundStore cache from existing pack icons)
  // ---------------------------------------------------------------------------

  Future<GlyphRegenReport> previewGlyphRegeneration({
    required bool includeProtected,
    bool useIsolate = true,
    ForegroundStore? storeOverride,
    void Function(int done, int total)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final store = storeOverride ?? ForegroundStore.shared;
    final sortedRows = List<PbRow>.of(rows)..sort(_compareRowsAZ);
    final dups = duplicateRowNames();
    final skipped = <GlyphRegenSkipped>[];
    final todo = <PbRow>[];

    for (final r in sortedRows) {
      if (r.excluded) {
        skipped.add(
          GlyphRegenSkipped(row: r, reason: GlyphRegenSkipReason.packExcluded),
        );
        continue;
      }
      if (!includeProtected && isUserCustomized(r)) {
        skipped.add(
          GlyphRegenSkipped(
            row: r,
            reason: GlyphRegenSkipReason.protectedSkipped,
          ),
        );
        continue;
      }
      todo.add(r);
    }

    final drafts = <GlyphRegenDraft>[];
    final fullLauncherByKey = await _fetchFullLauncherOriginals(todo);
    for (var i = 0; i < todo.length; i++) {
      if (isCancelled?.call() == true) break;
      final r = todo[i];
      final src = await _existingGlyphSourceBytes(r);
      if (src == null || src.bytes.isEmpty) {
        skipped.add(
          GlyphRegenSkipped(row: r, reason: GlyphRegenSkipReason.missingSource),
        );
        onProgress?.call(i + 1, todo.length);
        continue;
      }

      final mKey = masterKeyOf(r.original);
      Uint8List? prevBytes;
      if (store.has(mKey)) {
        try {
          prevBytes = await File(store.pathFor(mKey)).readAsBytes();
        } catch (_) {}
      }

      var fullHint = isRowFullBleedHint(r);
      if (!fullHint) {
        final orig = await _resolveOriginalForFullImage(r, fullLauncherByKey);
        final origBytes =
            orig.bytes ??
            (orig.path != null && File(orig.path!).existsSync()
                ? await File(orig.path!).readAsBytes()
                : null);
        if (origBytes != null && origBytes.isNotEmpty) {
          final pFull = await probeFullImageFromOriginalPng(
            origBytes,
            useIsolate: useIsolate,
          );
          if (pFull.isFullImage) fullHint = true;
        }
      }

      final ext = await extractGlyphFromPng(
        src.bytes,
        hintFullBleed: fullHint,
        hintAlphaForeground: src.alphaFg,
        useIsolate: useIsolate,
      );

      if (ext.isFullImage) {
        drafts.add(
          GlyphRegenDraft(
            row: r,
            status: GlyphRegenStatus.fullImage,
            semanticClass: ext.semanticClass,
            sourceKind: src.kind,
            sourceBytes: src.bytes,
            prevGlyphBytes: prevBytes,
            nextGlyphBytes: null,
            deltaRatio: 0.0,
            isProtected: isUserCustomized(r),
            note: ext.note,
            selected: false,
          ),
        );
      } else if (ext.isAmbiguous) {
        var delta = 1.0;
        if (prevBytes != null && ext.glyphRgba != null) {
          try {
            final decPrev = await decodePngToRgba(prevBytes);
            delta = measureRgbaDelta(
              decPrev.rgba,
              decPrev.width,
              decPrev.height,
              ext.glyphRgba!,
              ext.width,
              ext.height,
            );
          } catch (_) {}
        }
        drafts.add(
          GlyphRegenDraft(
            row: r,
            status: GlyphRegenStatus.ambiguous,
            semanticClass: ext.semanticClass,
            sourceKind: src.kind,
            sourceBytes: src.bytes,
            prevGlyphBytes: prevBytes,
            nextGlyphBytes: ext.glyphPng,
            deltaRatio: delta,
            isProtected: isUserCustomized(r),
            note: ext.note,
            selected: false,
          ),
        );
      } else {
        var delta = 1.0;
        if (prevBytes != null && ext.glyphRgba != null) {
          try {
            final decPrev = await decodePngToRgba(prevBytes);
            delta = measureRgbaDelta(
              decPrev.rgba,
              decPrev.width,
              decPrev.height,
              ext.glyphRgba!,
              ext.width,
              ext.height,
            );
          } catch (_) {}
        }
        final unchanged = prevBytes != null && delta < kGlyphNegligibleDelta;
        drafts.add(
          GlyphRegenDraft(
            row: r,
            status: unchanged
                ? GlyphRegenStatus.unchanged
                : GlyphRegenStatus.regenerated,
            semanticClass: ext.semanticClass,
            sourceKind: src.kind,
            sourceBytes: src.bytes,
            prevGlyphBytes: prevBytes,
            nextGlyphBytes: ext.glyphPng,
            deltaRatio: delta,
            isProtected: isUserCustomized(r),
            note: ext.note,
            selected: !unchanged,
          ),
        );
      }

      onProgress?.call(i + 1, todo.length);
      if (useIsolate) await Future<void>.delayed(Duration.zero);
    }

    skipped.sort((a, b) => _compareRowsAZ(a.row, b.row));
    return GlyphRegenReport(
      totalPackRows: sortedRows.length,
      drafts: drafts,
      skipped: skipped,
      duplicateNames: dups,
    );
  }

  Future<int> applyGlyphRegeneration(
    List<GlyphRegenDraft> drafts, {
    ForegroundStore? storeOverride,
  }) async {
    final chosen = [
      for (final d in drafts)
        if (d.selected && d.nextGlyphBytes != null) d,
    ];
    if (chosen.isEmpty) return 0;

    final store = storeOverride ?? ForegroundStore.shared;
    final undo = <_GlyphRegenUndoEntry>[];
    var applied = 0;

    for (final d in chosen) {
      final r = d.row;
      final rowKey = r.original.key;
      final mKey = masterKeyOf(r.original);
      Uint8List? prevBytes;
      if (store.has(mKey)) {
        try {
          prevBytes = await File(store.pathFor(mKey)).readAsBytes();
        } catch (_) {}
      }
      final existingCorr = AppState.I.packCorrections[rowKey];
      undo.add(
        _GlyphRegenUndoEntry(
          rowKey: rowKey,
          masterKey: mKey,
          prevBytes: prevBytes,
          prevCorr: existingCorr == null
              ? null
              : Map<String, dynamic>.from(existingCorr),
        ),
      );
      await store.save(mKey, d.nextGlyphBytes!);
      _evictImage(store.pathFor(mKey));
      final nextCorr = Map<String, dynamic>.from(existingCorr ?? {});
      nextCorr['glyphMeta'] = {
        'semanticClass': d.semanticClass.name,
        'sourceKind': d.sourceKind,
        'delta': double.parse(d.deltaRatio.toStringAsFixed(4)),
        'note': d.note,
        'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
      };
      AppState.I.packCorrections[rowKey] = nextCorr;
      applied++;
    }

    _lastGlyphRegenUndo = undo;
    AppState.I.update(() {});
    notifyListeners();
    await flushPersist();
    return applied;
  }

  Future<bool> undoLastGlyphRegeneration({
    ForegroundStore? storeOverride,
  }) async {
    final undo = _lastGlyphRegenUndo;
    if (undo == null || undo.isEmpty) return false;
    final store = storeOverride ?? ForegroundStore.shared;
    for (final e in undo) {
      final dest = store.pathFor(e.masterKey);
      if (e.prevBytes != null) {
        await store.save(e.masterKey, e.prevBytes!);
      } else {
        try {
          final f = File(dest);
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
      _evictImage(dest);
      if (e.prevCorr != null) {
        AppState.I.packCorrections[e.rowKey] = e.prevCorr!;
      } else {
        AppState.I.packCorrections.remove(e.rowKey);
      }
    }
    _lastGlyphRegenUndo = null;
    AppState.I.update(() {});
    notifyListeners();
    await flushPersist();
    return true;
  }

  /// Number of rows with a generated (non-manual) light/dark counterpart pair.
  int get generatedThemePairsCount {
    var n = 0;
    for (final r in rows) {
      if (hasThemePair(r) && !hasManualThemeVariant(r)) n++;
    }
    return n;
  }

  /// Number of rows with an explicit manual light/dark counterpart variant.
  int get manualThemePairsCount {
    var n = 0;
    for (final r in rows) {
      if (hasThemePair(r) && hasManualThemeVariant(r)) n++;
    }
    return n;
  }

  /// Removes all generated (non-manual) light/dark counterpart pairs, preserving
  /// original and explicitly edited manual icons. Stores an undo snapshot so
  /// [undoLastThemeCounterparts] can restore every removed pair cleanly.
  Future<({int removed, int remaining})> removeAllGeneratedThemeCounterparts() async {
    final undo = <_ThemePairUndoEntry>[];
    for (final r in rows) {
      if (!hasThemePair(r) || hasManualThemeVariant(r)) continue;
      final key = r.original.key;
      final prevCorr = AppState.I.packCorrections[key] == null
          ? null
          : Map<String, dynamic>.from(AppState.I.packCorrections[key]!);
      undo.add(
        _ThemePairUndoEntry(
          key: key,
          prevDarkPath: darkVariantByKey[key],
          prevLightPath: lightVariantByKey[key],
          prevCorr: prevCorr,
        ),
      );
      darkVariantByKey.remove(key);
      lightVariantByKey.remove(key);
      final nextCorr = prevCorr == null
          ? null
          : (Map<String, dynamic>.from(prevCorr)..remove('themePair'));
      if (nextCorr == null || nextCorr.isEmpty) {
        AppState.I.packCorrections.remove(key);
      } else {
        AppState.I.packCorrections[key] = nextCorr;
      }
    }
    if (undo.isEmpty) {
      return (removed: 0, remaining: themePairsReadyCount);
    }
    _lastThemePairUndo = undo;
    final cacheDir = _themePreviewCacheDir;
    if (cacheDir != null && AppPaths.ready) {
      final dir = Directory(cacheDir);
      if (await dir.exists()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
    AppState.I.update(() {});
    notifyListeners();
    await flushPersist();
    return (removed: undo.length, remaining: themePairsReadyCount);
  }

  Future<void> _clearAllThemePairs() async {
    _lastThemePairUndo = null;
    _lastGlyphRegenUndo = null;
    if (!AppPaths.ready) return;
    for (final dirPath in [_themeVariantsDir, _themePreviewCacheDir]) {
      if (dirPath == null) continue;
      final dir = Directory(dirPath);
      if (await dir.exists()) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }
}
