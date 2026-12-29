part of 'pb_controller.dart';

/// Corrections, variants, profiles and quality checks.
extension PbControllerCorrections on PackBuilderController {
  Map<String, dynamic> _corrOf(PbRow r) => Map<String, dynamic>.from(AppState.I.packCorrections[r.original.key] ?? {});

  /// Stores the corrections of [r]; an empty map removes the entry.
  void _putCorr(PbRow r, Map<String, dynamic> m) {
    final key = r.original.key;
    AppState.I.update(() {
      if (m.isEmpty) {
        AppState.I.packCorrections.remove(key);
      } else {
        AppState.I.packCorrections[key] = m;
      }
    });
  }

  /// Keys of the apps that also get this icon ("Use for other apps").
  List<String> aliasesOf(PbRow r) => ((AppState.I.packCorrections[r.original.key]?['alias'] as List?) ?? const []).cast<String>();

  void setAliases(PbRow r, List<String> keys) {
    final m = _corrOf(r);
    if (keys.isEmpty) {
      m.remove('alias');
    } else {
      m['alias'] = keys;
    }
    _putCorr(r, m);
    notifyListeners();
  }

  /// "Name in the pack": empty or the original title removes the label.
  void setLabel(PbRow r, String label) {
    final m = _corrOf(r);
    final t = label.trim();
    if (t.isEmpty || t == r.original.title) {
      m.remove('label');
    } else {
      m['label'] = t;
    }
    _putCorr(r, m);
    notifyListeners();
  }

  /// Extra icon files of an app, besides its generated one (at most two).
  List<String> variantPaths(PbRow r) => ((AppState.I.packCorrections[r.original.key]?['variants'] as List?) ?? const []).cast<String>();

  /// The variant file in use, or null for the generated icon.
  String? chosenVariant(PbRow r) => AppState.I.packCorrections[r.original.key]?['variant'] as String?;

  /// False when the app already has two extra icons or this one is listed.
  bool addVariant(PbRow r, String path) {
    final list = variantPaths(r);
    if (list.length >= 2 || list.contains(path)) return false;
    final m = _corrOf(r)..['variants'] = [...list, path];
    _putCorr(r, m);
    notifyListeners();
    return true;
  }

  /// Removes an extra icon; if it was the one in use, the generated icon returns.
  void removeVariant(PbRow r, String path) {
    final m = _corrOf(r);
    final list = [...variantPaths(r)]..remove(path);
    if (list.isEmpty) {
      m.remove('variants');
    } else {
      m['variants'] = list;
    }
    if (m['variant'] == path) m.remove('variant');
    _putCorr(r, m);
    _linkVariant(r);
    _recount();
    notifyListeners();
  }

  /// Uses the variant file [path] for [r]; null goes back to the generated icon.
  void chooseVariant(PbRow r, String? path) {
    final m = _corrOf(r);
    if (path == null) {
      m.remove('variant');
      if (m['customOrigin'] == 'variant' && !r.custom && !r.manual) {
        m.remove('customLocked');
        m.remove('customOrigin');
        m.remove('customAtMs');
        r.customLocked = false;
      }
    } else {
      m['variant'] = path;
      m['customLocked'] = true;
      m['customOrigin'] = 'variant';
      m['customAtMs'] = DateTime.now().millisecondsSinceEpoch;
      m['fresh'] = false;
      r.customLocked = true;
      r.changedOriginal = false;
      r.original.isFresh = false;
      _changedKeys.remove(r.original.key);
      if (r.original.path != null) unawaited(_rememberFingerprint(r.original));
    }
    _putCorr(r, m);
    _linkVariant(r);
    _recount();
    notifyListeners();
    unawaited(flushPersist());
    unawaited(syncCustomPackages());
  }

  /// A new icon replaced the variant in use: the choice is forgotten.
  void _forgetChoice(PbRow row) {
    row.variant = false;
    final m = _corrOf(row);
    if (m.remove('variant') != null) _putCorr(row, m);
  }

  /// Points [row] at its chosen variant file, else back at its base icon.
  void _linkVariant(PbRow row) {
    final v = chosenVariant(row);
    row.variant = false;
    row.generatedId = row.baseGeneratedId;
    if (v == null || row.custom || row.excluded || !File(v).existsSync()) return;
    final o = row.original;
    final id = 'var:${o.key}|$v';
    var g = _genById[id];
    if (g == null) {
      g = PbIcon(id: id, label: o.label, package: o.package, activity: o.activity, file: p.basename(v), path: v);
      generated.add(g);
      _genById[id] = g;
    }
    row.generatedId = id;
    row.variant = true;
    row.reason = S.pack2VarianteScelta;
  }

  /// Contact sheets of the generated icons (96 per sheet, 400 at most), written
  /// to one folder. Each icon is read only when its sheet is drawn.
  Future<List<String>> contactSheetFiles() async {
    final todo = [for (final r in rows) if (!r.excluded && generatedById(r.generatedId)?.path != null) r];
    final n = todo.length < contactSheetMaxIcons ? todo.length : contactSheetMaxIcons;
    if (n == 0 || busy) return const [];
    final out = await AppPaths.I.workDir('sheetout');
    final files = <String>[];
    _set(S.pack2AnteprimaProgresso(0, n), prog: 0, running: true);
    try {
      // the folder only holds the sheets of this run
      await for (final e in Directory(out).list()) {
        if (e is File) await e.delete();
      }
      var start = 0;
      for (final count in contactSheetPages(n)) {
        final icons = <({String name, Uint8List png})>[];
        for (final r in todo.sublist(start, start + count)) {
          try {
            icons.add((name: nameOf(r), png: await File(generatedById(r.generatedId)!.path!).readAsBytes()));
          } catch (_) {
            // a missing icon file is left off the sheet
          }
        }
        start += count;
        // the export draws one sheet into its cache folder; copy it out
        final tmp = await ExportService.exportContactSheet(icons);
        if (tmp != null) {
          final dest = p.join(out, 'IconFormatter-anteprima_${files.length + 1}.png');
          await File(tmp).copy(dest);
          files.add(dest);
        }
        _set(S.pack2AnteprimaProgresso(start, n), prog: start / n, running: true, throttle: true);
      }
    } finally {
      _set(null, running: false);
    }
    return files;
  }

  /// Keeps the fingerprint of an installed app's icon as the reference.
  Future<void> _rememberFingerprint(PbIcon o) async {
    final path = o.path;
    if (path == null) return;
    try {
      // hashing every byte in Dart: done off the UI isolate
      final fp = await Isolate.run(() => pack2Fingerprint(File(path).readAsBytesSync()));
      if (_deferAppSaves) {
        AppState.I.packFingerprints[o.key] = fp;
        _appSavePending = true;
      } else {
        AppState.I.update(() => AppState.I.packFingerprints[o.key] = fp);
      }
    } catch (_) {
      // an unreadable icon keeps its old reference
    }
  }

  /// Compares each installed app's icon with the reference kept at its last
  /// generation; changed rows become "review". User-customized rows are never
  /// flagged as changed originals. One icon per step, with a yield in between,
  /// so the first frame is never held up.
  Future<void> checkChangedOriginals() async {
    if (_checkingOriginals) return;
    final fps = AppState.I.packFingerprints;
    final todo = <PbIcon>[];
    for (final r in rows) {
      if (isUserCustomized(r)) {
        r.changedOriginal = false;
        _changedKeys.remove(r.original.key);
        continue;
      }
      if (isInstalled(r) &&
          r.original.path != null &&
          fps.containsKey(r.original.key)) {
        todo.add(r.original);
      }
    }
    if (todo.isEmpty) return;
    _checkingOriginals = true;
    final before = Set<String>.of(_changedKeys);
    try {
      for (final o in todo) {
        try {
          final now = pack2Fingerprint(await File(o.path!).readAsBytes());
          if (pack2FingerprintChanged(fps[o.key], now)) {
            _changedKeys.add(o.key);
          } else {
            _changedKeys.remove(o.key);
          }
        } catch (_) {
          // unreadable: no verdict for this app
        }
        await Future<void>.delayed(Duration.zero);
      }
    } finally {
      _checkingOriginals = false;
    }
    for (final r in rows) {
      r.changedOriginal =
          !isUserCustomized(r) && _changedKeys.contains(r.original.key);
    }
    if (before.length != _changedKeys.length || !before.every(_changedKeys.contains)) notifyListeners();
  }

  bool hasSource(PbRow r) => r.original.path != null || r.original.bytes != null;

  /// Missing rows that have an original to render from.
  List<PbRow> get _missingWithSource => [for (final r in rows) if (r.state == PbState.missing && hasSource(r)) r];

  int get missingCount => _missingWithSource.length;

  /// Generates only the rows without an icon, from their originals.
  Future<void> generateMissing() async {
    final todo = _missingWithSource;
    if (todo.isEmpty) return;
    await generateFromOriginals(only: todo);
  }

  /// Pixel checks on every generated icon; only the icons with problems.
  Future<List<(PbRow, List<PbProblem>)>> scanQuality() async {
    final todo = [for (final r in rows) if (!r.excluded && generatedById(r.generatedId)?.path != null) r];
    final out = <(PbRow, List<PbProblem>)>[];
    if (todo.isEmpty) return out;
    contrastByKey.clear();
    _set(S.packQualitaScan(0, todo.length), prog: 0, running: true);
    try {
      for (var i = 0; i < todo.length; i++) {
        try {
          final png = await File(generatedById(todo[i].generatedId)!.path!).readAsBytes();
          final img = await packDecodeRgba(png);
          final probs = packCheckPixels(img.rgba, img.width, img.height);
          final ratio = packMeasuredContrast(
            img.rgba,
            img.width,
            img.height,
            lightPlate: plate?.mode == 'light',
          );
          if (ratio != null) {
            contrastByKey[todo[i].original.key] = ratio;
          }
          if (probs.isNotEmpty) out.add((todo[i], probs));
        } catch (_) {
          // an unreadable icon is skipped
        }
        _set(S.packQualitaScan(i + 1, todo.length), prog: (i + 1) / todo.length, running: true, throttle: true);
      }
    } finally {
      _set(null, running: false);
    }
    return out;
  }

  /// Auto-fixes icons flagged with low contrast by boosting light protection
  /// and contact shadow, then re-rendering only those non-customized rows.
  Future<int> autoFixLowContrast() async {
    final lowRows = <PbRow>[];
    var skippedCustom = 0;
    for (final r in rows) {
      if (r.excluded) continue;
      if ((contrastByKey[r.original.key] ?? 99.0) >= 3.0) continue;
      if (r.original.path == null && r.original.bytes == null) continue;
      if (isUserCustomized(r)) {
        skippedCustom++;
        continue;
      }
      lowRows.add(r);
    }
    lastSkippedCustomCount = skippedCustom;
    if (lowRows.isEmpty) return 0;
    AppState.I.update(() {
      if (AppState.I.lightProtectionStrength < 1.3) {
        AppState.I.lightProtectionStrength = 1.3;
      }
      AppState.I.lightContactShadow = true;
    });
    await generateFromOriginals(
      only: lowRows,
      dark: plate?.mode == 'dark'
          ? true
          : (plate?.mode == 'light' ? false : null),
      overwriteCustom: false,
    );
    lastSkippedCustomCount += skippedCustom;
    await scanQuality();
    return lowRows.length;
  }

  /// Runs AI sharpening selectively only on non-customized rows whose source
  /// icon is smaller than 192 px on either side.
  Future<int> enhanceLowResOriginals() async {
    final smallRows = <PbRow>[];
    var skippedCustom = 0;
    for (final r in rows) {
      if (r.excluded) continue;
      try {
        final bytes = r.original.bytes ??
            (r.original.path != null
                ? await File(r.original.path!).readAsBytes()
                : null);
        if (bytes == null) continue;
        final img = await packDecodeRgba(bytes);
        if (img.width < 192 || img.height < 192) {
          if (isUserCustomized(r)) {
            skippedCustom++;
          } else {
            smallRows.add(r);
          }
        }
      } catch (_) {}
    }
    lastSkippedCustomCount = skippedCustom;
    if (smallRows.isEmpty) return 0;
    final st = AppState.I;
    final prev = st.look.sharpen;
    if (prev < 0.05) {
      st.update(() => st.look.sharpen = 0.30);
    }
    try {
      await generateFromOriginals(
        only: smallRows,
        forceFromApp: true,
        overwriteCustom: false,
      );
      lastSkippedCustomCount += skippedCustom;
    } finally {
      if (prev < 0.05) {
        st.update(() => st.look.sharpen = prev);
      }
    }
    return smallRows.length;
  }

  /// Suggests likely duplicate/companion apps for [target] (similar label or
  /// package root, e.g. `.pro` / `.lite` / `.beta` / work clone).
  List<PbRow> suggestAliasesFor(PbRow target) {
    final baseLabel = target.original.label
        .toLowerCase()
        .replaceAll(RegExp(r'\b(pro|lite|plus|beta|dev|hd|free)\b'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), '');
    final parts = target.original.package.split('.');
    final pkgRoot = parts.length >= 3
        ? parts.take(3).join('.')
        : target.original.package;
    final out = <PbRow>[];
    for (final r in rows) {
      if (r.original.key == target.original.key || r.excluded) continue;
      final rLabel = r.original.label
          .toLowerCase()
          .replaceAll(RegExp(r'\b(pro|lite|plus|beta|dev|hd|free)\b'), '')
          .replaceAll(RegExp(r'[^a-z0-9]+'), '');
      final sameLabel = baseLabel.length >= 3 && rLabel == baseLabel;
      final samePkgRoot =
          pkgRoot.length >= 8 &&
          (r.original.package == pkgRoot ||
              r.original.package.startsWith('$pkgRoot.'));
      if (sameLabel || samePkgRoot) {
        out.add(r);
      }
    }
    return out;
  }

  /// Newest first, the last 30 lines (release notes).
  void _log(String text) {
    final st = AppState.I;
    st.update(() {
      st.packLog.insert(0, {'date': DateTime.now().toIso8601String(), 'text': text});
      if (st.packLog.length > 30) st.packLog.removeRange(30, st.packLog.length);
    });
  }

  /// Changes when the icon is rendered again or hand-edited.
  String _sig(PbRow r) => generatedById(r.generatedId)?.path ?? '';

  /// Changed since the last export; with no export yet, the hand-made ones.
  bool _changedSince(PbRow r) {
    final snap = AppState.I.packExportSnapshot;
    if (snap == null) return r.custom || r.manual;
    return snap[r.original.key] != _sig(r);
  }

  /// False until the first export: "Changed only" then means hand edits.
  bool get hasExportBaseline => AppState.I.packExportSnapshot != null;

  /// Saves the current corrections under [name] (same name replaces it).
  void saveProfile(String name) {
    final st = AppState.I;
    final copy = PackBuilderController._copyCorrections(st.packCorrections);
    st.update(() {
      st.packProfiles.removeWhere((e) => e['name'] == name);
      st.packProfiles.insert(0, {'name': name, 'date': DateTime.now().toIso8601String(), 'corrections': copy});
    });
  }

  /// Replaces the current corrections with a saved set, then matches again.
  Future<void> loadProfile(Map<String, dynamic> profile) async {
    final st = AppState.I;
    final corr = PackBuilderController._copyCorrections((profile['corrections'] as Map?) ?? {});
    st.update(() => st.packCorrections = corr);
    _log(S.packLogProfilo(profile['name'] as String));
    await match();
  }

  void deleteProfile(String name) => AppState.I.update(() => AppState.I.packProfiles.removeWhere((e) => e['name'] == name));

  Future<String> _materialize(PbIcon g) async {
    final f = File(p.join(await AppPaths.I.workDir('pbmem'), '${g.id.replaceAll(':', '_')}.png'));
    await f.writeAsBytes(g.bytes!);
    g.path = f.path;
    return f.path;
  }

  // ------------------------------------------------------------ set consistency

  String get _consistencyCachePath =>
      p.join(AppPaths.I.root.path, 'pack_consistency_cache.json');

  List<ConsistencyScanItem> _consistencyScanItems() {
    final items = <ConsistencyScanItem>[];
    for (final r in rows) {
      if (r.excluded) continue;
      final g = generatedById(r.generatedId);
      if (g == null) continue;
      final fullImage = isRowFullBleedHint(r);
      if (g.path != null && g.path!.isNotEmpty) {
        items.add(
          ConsistencyScanItem(
            key: r.original.key,
            path: g.path,
            bytes: g.bytes,
            isFullImage: fullImage,
          ),
        );
      } else if (g.bytes != null) {
        items.add(
          ConsistencyScanItem(
            key: r.original.key,
            path: null,
            bytes: g.bytes,
            isFullImage: fullImage,
          ),
        );
      }
    }
    return items;
  }

  Map<String, ConsistencyIgnoreEntry> _consistencyIgnoredMap() {
    final out = <String, ConsistencyIgnoreEntry>{};
    AppState.I.packConsistencyIgnored.forEach((k, v) {
      final e = ConsistencyIgnoreEntry.fromJson(v);
      if (e != null) out[e.mapKey] = e;
    });
    return out;
  }

  /// Runs an incremental, non-destructive visual consistency scan over all
  /// active non-excluded icons in the set. Never modifies any icon on its own.
  Future<ConsistencyReport> scanConsistency({bool silent = false}) async {
    if (consistencyScanning) return consistencyReport;
    consistencyScanning = true;
    if (!silent) notifyListeners();
    try {
      final items = _consistencyScanItems();
      final cache = AppPaths.ready
          ? ConsistencyMetricCache(_consistencyCachePath)
          : null;
      final report = await scanSetConsistency(
        items: items,
        cache: cache,
        ignored: _consistencyIgnoredMap(),
        decoderOverride: consistencyDecoderOverride,
      );
      consistencyReport = report;
      consistencyByKey
        ..clear()
        ..addEntries([
          for (final a in report.anomalies) MapEntry(a.key, a),
        ]);
      final nowMs =
          (clockOverride?.call() ?? DateTime.now()).millisecondsSinceEpoch;
      AppState.I.update(() {
        AppState.I.consistencyLastCheckMs = nowMs;
        AppState.I.consistencyLastFingerprint = report.setFingerprint;
      });
      if (!silent && Platform.isAndroid && consistencyDecoderOverride == null) {
        unawaited(PlatformService.notifyConsistency(report.anomalies.length));
      }
      notifyListeners();
      return report;
    } finally {
      consistencyScanning = false;
      notifyListeners();
    }
  }

  /// Post-import / post-generation trigger: runs only when enabled in settings
  /// and strictly reports findings without ever modifying icons.
  Future<ConsistencyReport?> maybeRunPostImportConsistencyCheck() async {
    if (!AppState.I.consistencyAfterImportEnabled) return null;
    if (runBatchOverride != null && consistencyDecoderOverride == null) {
      return null;
    }
    if (rows.length < kConsistencyMinIcons) return null;
    return scanConsistency(silent: true);
  }

  /// Lightweight periodic trigger: runs only when enabled, after the configured
  /// interval (12h / 24h / 7d), and only if the set metadata fingerprint changed.
  /// Strictly non-destructive (signals only, never alters icons).
  Future<ConsistencyReport?> maybeRunPeriodicConsistencyCheck() async {
    final st = AppState.I;
    if (!st.consistencyPeriodicEnabled) return null;
    final nowMs =
        (clockOverride?.call() ?? DateTime.now()).millisecondsSinceEpoch;
    final intervalMs = st.consistencyPeriodicHours * 3600 * 1000;
    if (st.consistencyLastCheckMs > 0 &&
        nowMs - st.consistencyLastCheckMs < intervalMs) {
      return null;
    }
    final items = _consistencyScanItems();
    if (items.length < kConsistencyMinIcons) return null;
    final fp = computeSetMetadataFingerprint(items);
    if (fp.isNotEmpty && fp == st.consistencyLastFingerprint) {
      AppState.I.update(() => AppState.I.consistencyLastCheckMs = nowMs);
      return null;
    }
    return scanConsistency(silent: true);
  }

  /// Persistently ignores [anomaly] for the current file signature so it is
  /// not flagged again unless the icon file actually changes.
  Future<void> ignoreConsistencyAnomaly(ConsistencyAnomaly anomaly) async {
    final entry = ConsistencyIgnoreEntry(
      key: anomaly.key,
      kind: anomaly.kind,
      fileSignature: anomaly.fileSignature,
    );
    AppState.I.update(() {
      AppState.I.packConsistencyIgnored[entry.mapKey] = entry.toJson();
    });
    consistencyByKey.remove(anomaly.key);
    consistencyReport = ConsistencyReport(
      profile: consistencyReport.profile,
      anomalies: [
        for (final a in consistencyReport.anomalies)
          if (!(a.key == anomaly.key && a.kind == anomaly.kind)) a,
      ],
      ignoredCount: consistencyReport.ignoredCount + 1,
      cacheHits: consistencyReport.cacheHits,
      decodedCount: consistencyReport.decodedCount,
      elapsedMs: consistencyReport.elapsedMs,
      setFingerprint: consistencyReport.setFingerprint,
      insufficientIcons: consistencyReport.insufficientIcons,
    );
    notifyListeners();
  }

  /// Renders a non-destructive preview PNG of the proposed fix for [row].
  /// Returns null when the fix is to open the manual editor or no source exists.
  Future<Uint8List?> previewConsistencyFix(
    PbRow row,
    ConsistencyAnomaly anomaly,
  ) async {
    if (anomaly.suggestedFix == ConsistencyFixKind.openEditor) return null;
    if (consistencyPreviewOverride != null) {
      return consistencyPreviewOverride!(row, anomaly.suggestedFix);
    }
    final customSrc = custom[row.original.key]?['src'];
    final origPath = row.original.path;
    final genPath = generatedById(row.generatedId)?.path;
    // Prefer the clean source (custom source or original app icon) over the
    // already-plated generated PNG so reframing/plate fixes actually recompute
    // scale, centring and margins instead of re-plating the same output.
    String? pickExisting(List<String?> candidates) {
      for (final p in candidates) {
        if (p != null && p.isNotEmpty && File(p).existsSync()) return p;
      }
      return null;
    }

    final srcPath = switch (anomaly.suggestedFix) {
      ConsistencyFixKind.reframeSubject => pickExisting([
        customSrc,
        origPath,
        genPath,
      ]),
      _ => pickExisting([customSrc, genPath, origPath]),
    };
    if (srcPath == null) return null;
    final isFullImage = isRowFullBleedHint(row);
    final usingCleanAppOrig = srcPath == origPath && !row.original.alphaForeground;
    final treatment = isFullImage
        ? EditTreatment.fullBleed
        : switch (anomaly.suggestedFix) {
            ConsistencyFixKind.applyPackStyle => EditTreatment.auto,
            ConsistencyFixKind.matchPlateShape => EditTreatment.auto,
            ConsistencyFixKind.reframeSubject =>
              usingCleanAppOrig ? EditTreatment.auto : EditTreatment.placeOnly,
            ConsistencyFixKind.openEditor => EditTreatment.auto,
          };
    double? targetScale;
    if (!isFullImage &&
        anomaly.suggestedFix == ConsistencyFixKind.reframeSubject) {
      final profile = consistencyReport.profile;
      final curScale = anomaly.metrics.subjectScale;
      final baseScale =
          AppState.I.activePreset.lucent?.glyphScale ??
          AppState.I.lucent.glyphScale;
      if (profile != null && curScale > 0.05 && profile.medianScale > 0.05) {
        final ratio = (profile.medianScale / curScale).clamp(0.55, 1.45);
        targetScale = (baseScale * ratio).clamp(0.42, 0.92);
      }
    }
    return renderEdit(srcPath, treatment, glyphScaleOverride: targetScale);
  }

  /// Generates the proposed preview PNG and computes real current-vs-proposed
  /// metrics and pixel delta so the review sheet shows exact numbers and skips
  /// proposals with negligible visible difference.
  Future<ConsistencyProposalPreview> previewConsistencyProposal(
    PbRow row,
    ConsistencyAnomaly anomaly,
  ) async {
    final proposedBytes = await previewConsistencyFix(row, anomaly);
    if (proposedBytes == null || proposedBytes.isEmpty) {
      return ConsistencyProposalPreview(currentMetrics: anomaly.metrics);
    }
    try {
      final decode = consistencyDecoderOverride ?? consistencyDecodeRgba;
      final propDecoded = await decode(proposedBytes);
      final proposedMetrics = computeIconConsistencyMetrics(
        propDecoded.rgba,
        propDecoded.width,
        propDecoded.height,
      );
      var pixelDiff = 0.0;
      final gen = generatedById(row.generatedId);
      Uint8List? curBytes = gen?.bytes;
      if (curBytes == null && gen?.path != null && File(gen!.path!).existsSync()) {
        try {
          curBytes = await File(gen.path!).readAsBytes();
        } catch (_) {}
      }
      if (curBytes != null && curBytes.isNotEmpty) {
        final curDecoded = await decode(curBytes);
        if (curDecoded.width == propDecoded.width &&
            curDecoded.height == propDecoded.height) {
          pixelDiff = computeRgbaDiffRatio(curDecoded.rgba, propDecoded.rgba);
        }
      } else {
        // Fallback when current bytes cannot be decoded: estimate from metrics.
        pixelDiff =
            ((proposedMetrics.subjectScale - anomaly.metrics.subjectScale)
                        .abs() +
                    (proposedMetrics.paddingRatio - anomaly.metrics.paddingRatio)
                        .abs() +
                    (proposedMetrics.plateAlphaMedian -
                            anomaly.metrics.plateAlphaMedian)
                        .abs())
                .clamp(0.0, 1.0);
      }
      final delta = ConsistencyProposalDelta(
        current: anomaly.metrics,
        proposed: proposedMetrics,
        pixelDiffRatio: pixelDiff,
      );
      return ConsistencyProposalPreview(
        currentMetrics: anomaly.metrics,
        proposedBytes: proposedBytes,
        proposedMetrics: proposedMetrics,
        delta: delta,
      );
    } catch (_) {
      return ConsistencyProposalPreview(
        currentMetrics: anomaly.metrics,
        proposedBytes: proposedBytes,
      );
    }
  }

  /// Applies user-confirmed consistency fixes for [targets] (single or batch).
  /// Never overwrites user-customized icons unless [confirmOverwriteCustomized]
  /// is explicitly true. Stores a full pre-apply snapshot for [undoLastConsistencyFix].
  Future<int> applyConsistencyFixes({
    required List<(PbRow, ConsistencyAnomaly)> targets,
    bool confirmOverwriteCustomized = false,
  }) async {
    if (targets.isEmpty) return 0;
    final hasCustomized = targets.any((t) => isUserCustomized(t.$1));
    if (hasCustomized && !confirmOverwriteCustomized) {
      return 0;
    }

    final undoItems = <ConsistencyUndoItem>[];
    var applied = 0;

    for (final (row, anomaly) in targets) {
      final png = await previewConsistencyFix(row, anomaly);
      if (png == null) continue;

      final key = row.original.key;
      final prevCustomRaw = custom[key];
      final prevCustomEntry = prevCustomRaw == null
          ? null
          : Map<String, String?>.from(prevCustomRaw);
      Uint8List? prevCustomBytes;
      final prevPath = prevCustomEntry?['path'];
      if (prevPath != null && File(prevPath).existsSync()) {
        try {
          prevCustomBytes = await File(prevPath).readAsBytes();
        } catch (_) {}
      }
      final prevCorrRaw = AppState.I.packCorrections[key];
      final prevCorr = prevCorrRaw == null
          ? null
          : Map<String, dynamic>.from(jsonDecode(jsonEncode(prevCorrRaw)) as Map);
      final prevGenIcon = generatedById(row.generatedId);
      final prevGeneratedId = row.generatedId;
      final prevBaseGeneratedId = row.baseGeneratedId;
      final prevCustomFlag = row.custom;
      final prevManualFlag = row.manual;
      final prevVariantFlag = row.variant;
      final prevCustomLockedFlag = row.customLocked;
      final prevReason = row.reason;

      await applyEdit(row, png);
      // Tag the confirmed fix as a protected user choice (origin: consistency_fix)
      // while keeping customLocked and all existing metadata intact.
      final curCorr = AppState.I.packCorrections[key] ?? {};
      AppState.I.update(() {
        AppState.I.packCorrections[key] = {
          ...curCorr,
          'customLocked': true,
          'customOrigin': 'consistency_fix',
        };
      });

      final newPath = custom[key]?['path'];
      undoItems.add(
        ConsistencyUndoItem(
          key: key,
          rowId: row.original.id,
          prevCustomEntry: prevCustomEntry,
          prevCustomBytes: prevCustomBytes,
          newCustomPath: newPath,
          prevCorrection: prevCorr,
          prevGeneratedId: prevGeneratedId,
          prevBaseGeneratedId: prevBaseGeneratedId,
          prevCustom: prevCustomFlag,
          prevManual: prevManualFlag,
          prevVariant: prevVariantFlag,
          prevCustomLocked: prevCustomLockedFlag,
          prevReason: prevReason,
          prevGeneratedIcon: prevGenIcon,
        ),
      );
      applied++;
    }

    if (undoItems.isNotEmpty) {
      final snap = ConsistencyUndoSnapshot(items: undoItems);
      _lastConsistencyUndo = snap;
      await _persistConsistencyUndo(snap);
      await flushPersist();
      await syncCustomPackages();
      await scanConsistency(silent: true);
    }
    return applied;
  }

  /// Rolls back the last confirmed consistency fix batch (files, state,
  /// custom lock metadata and native AutoSync package list).
  Future<bool> undoLastConsistencyFix() async {
    final snap = _lastConsistencyUndo;
    if (snap == null || snap.items.isEmpty) return false;
    _lastConsistencyUndo = null;

    for (final it in snap.items) {
      final row =
          rows.where((r) => r.original.id == it.rowId).firstOrNull ??
          rows.where((r) => r.original.key == it.key).firstOrNull;
      final id = 'custom:${it.key}';
      if (it.newCustomPath != null &&
          it.newCustomPath != it.prevCustomEntry?['path'] &&
          File(it.newCustomPath!).existsSync()) {
        try {
          await File(it.newCustomPath!).delete();
        } catch (_) {}
      }
      generated.removeWhere((g) => g.id == id);
      _genById.remove(id);

      if (it.prevCustomEntry != null) {
        final restorePath = it.prevCustomEntry!['path'];
        if (restorePath != null && it.prevCustomBytes != null) {
          await File(restorePath).parent.create(recursive: true);
          await File(restorePath).writeAsBytes(it.prevCustomBytes!, flush: true);
          _evictImage(restorePath);
        }
        custom[it.key] = Map<String, String?>.from(it.prevCustomEntry!);
      } else {
        custom.remove(it.key);
      }

      if (it.prevGeneratedIcon != null) {
        generated.removeWhere((g) => g.id == it.prevGeneratedIcon!.id);
        generated.add(it.prevGeneratedIcon!);
        _genById[it.prevGeneratedIcon!.id] = it.prevGeneratedIcon!;
      }

      AppState.I.update(() {
        if (it.prevCorrection == null) {
          AppState.I.packCorrections.remove(it.key);
        } else {
          AppState.I.packCorrections[it.key] = Map<String, dynamic>.from(
            it.prevCorrection!,
          );
        }
      });

      if (row != null) {
        row.generatedId = it.prevGeneratedId;
        row.baseGeneratedId = it.prevBaseGeneratedId;
        row.custom = it.prevCustom;
        row.manual = it.prevManual;
        row.variant = it.prevVariant;
        row.customLocked = it.prevCustomLocked;
        row.reason = it.prevReason;
      }
    }

    await _clearPersistedConsistencyUndo();
    _recount();
    notifyListeners();
    await flushPersist();
    await syncCustomPackages();
    await scanConsistency(silent: true);
    return true;
  }

  // --------------------------------------------------- persistent Undo snapshot

  static const int _consistencyUndoVersion = 1;

  String get consistencyUndoFilePath =>
      p.join(AppPaths.I.root.path, 'consistency_last_undo.json');

  String get consistencyUndoBackupDir =>
      p.join(AppPaths.I.root.path, 'consistency_undo_backup');

  Future<void> _persistConsistencyUndo(ConsistencyUndoSnapshot snap) async {
    if (!AppPaths.ready) return;
    try {
      final backupDir = Directory(consistencyUndoBackupDir);
      if (await backupDir.exists()) {
        await backupDir.delete(recursive: true);
      }
      await backupDir.create(recursive: true);

      final itemsJson = <Map<String, dynamic>>[];
      for (var i = 0; i < snap.items.length; i++) {
        final it = snap.items[i];
        String? backupName;
        if (it.prevCustomBytes != null) {
          backupName = 'item_$i.png';
          final f = File(p.join(backupDir.path, backupName));
          await f.writeAsBytes(it.prevCustomBytes!, flush: true);
        }
        itemsJson.add(it.toJson(backupFile: backupName));
      }

      final payload = {
        'version': _consistencyUndoVersion,
        'savedAtMs': (clockOverride?.call() ?? DateTime.now())
            .millisecondsSinceEpoch,
        'items': itemsJson,
      };
      final target = File(consistencyUndoFilePath);
      final tmp = File('${target.path}.tmp');
      await target.parent.create(recursive: true);
      await tmp.writeAsString(jsonEncode(payload), flush: true);
      await tmp.rename(target.path);
    } catch (e) {
      debugPrint('consistency undo persist failed: $e');
    }
  }

  Future<void> _clearPersistedConsistencyUndo() async {
    if (!AppPaths.ready) return;
    try {
      final f = File(consistencyUndoFilePath);
      if (await f.exists()) await f.delete();
    } catch (e) {
      debugPrint('consistency undo file cleanup: $e');
    }
    try {
      final d = Directory(consistencyUndoBackupDir);
      if (await d.exists()) await d.delete(recursive: true);
    } catch (e) {
      debugPrint('consistency undo dir cleanup: $e');
    }
  }

  void _clearPersistedConsistencyUndoSync() {
    if (!AppPaths.ready) return;
    try {
      final f = File(consistencyUndoFilePath);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
    try {
      final d = Directory(consistencyUndoBackupDir);
      if (d.existsSync()) d.deleteSync(recursive: true);
    } catch (_) {}
  }

  /// Safely reloads the last persisted consistency Undo batch on boot.
  /// Any missing file, corrupt JSON, incompatible version or missing backup PNG
  /// discards only the Undo snapshot without ever throwing or losing icons.
  void _restoreConsistencyUndoSync() {
    _lastConsistencyUndo = null;
    if (!AppPaths.ready) return;
    final f = File(consistencyUndoFilePath);
    if (!f.existsSync()) return;
    try {
      final raw = jsonDecode(f.readAsStringSync());
      if (raw is! Map) {
        throw const FormatException('root is not a map');
      }
      if (raw['version'] != _consistencyUndoVersion) {
        throw FormatException('unsupported version ${raw['version']}');
      }
      final list = raw['items'];
      if (list is! List || list.isEmpty) {
        throw const FormatException('empty or invalid items list');
      }
      final backupDir = consistencyUndoBackupDir;
      final parsed = <ConsistencyUndoItem>[];
      for (final entry in list) {
        if (entry is! Map) {
          throw const FormatException('invalid item entry');
        }
        final map = Map<String, dynamic>.from(entry);
        Uint8List? prevBytes;
        final backupFile = map['backupFile'] as String?;
        if (backupFile != null && backupFile.isNotEmpty) {
          if (p.basename(backupFile) != backupFile) {
            throw FormatException('invalid backup file name: $backupFile');
          }
          final bf = File(p.join(backupDir, backupFile));
          if (!bf.existsSync()) {
            throw FileSystemException('missing backup png', bf.path);
          }
          prevBytes = bf.readAsBytesSync();
        }
        final item = ConsistencyUndoItem.fromJson(map, prevCustomBytes: prevBytes);
        if (item == null) {
          throw const FormatException('malformed undo item');
        }
        if (item.prevCustomEntry != null &&
            item.prevCustomEntry!['path'] != null &&
            item.prevCustomBytes == null) {
          throw const FormatException('missing previous custom bytes');
        }
        parsed.add(item);
      }
      _lastConsistencyUndo = ConsistencyUndoSnapshot(items: parsed);
    } catch (e) {
      debugPrint('consistency undo discarded: $e');
      _lastConsistencyUndo = null;
      _clearPersistedConsistencyUndoSync();
    }
  }

  /// Test/boot helper to reload persisted Undo state explicitly.
  void reloadPersistedConsistencyUndo() => _restoreConsistencyUndoSync();
}

class ConsistencyUndoSnapshot {
  const ConsistencyUndoSnapshot({required this.items});
  final List<ConsistencyUndoItem> items;
}

class ConsistencyUndoItem {
  const ConsistencyUndoItem({
    required this.key,
    required this.rowId,
    required this.prevCustomEntry,
    required this.prevCustomBytes,
    required this.newCustomPath,
    required this.prevCorrection,
    required this.prevGeneratedId,
    required this.prevBaseGeneratedId,
    required this.prevCustom,
    required this.prevManual,
    required this.prevVariant,
    required this.prevCustomLocked,
    required this.prevReason,
    required this.prevGeneratedIcon,
  });

  final String key;
  final String rowId;
  final Map<String, String?>? prevCustomEntry;
  final Uint8List? prevCustomBytes;
  final String? newCustomPath;
  final Map<String, dynamic>? prevCorrection;
  final String? prevGeneratedId;
  final String? prevBaseGeneratedId;
  final bool prevCustom;
  final bool prevManual;
  final bool prevVariant;
  final bool prevCustomLocked;
  final String prevReason;
  final PbIcon? prevGeneratedIcon;

  Map<String, dynamic> toJson({String? backupFile}) => {
    'key': key,
    'rowId': rowId,
    'prevCustomEntry': prevCustomEntry,
    'backupFile': backupFile,
    'newCustomPath': newCustomPath,
    'prevCorrection': prevCorrection,
    'prevGeneratedId': prevGeneratedId,
    'prevBaseGeneratedId': prevBaseGeneratedId,
    'prevCustom': prevCustom,
    'prevManual': prevManual,
    'prevVariant': prevVariant,
    'prevCustomLocked': prevCustomLocked,
    'prevReason': prevReason,
    'prevGeneratedIcon': prevGeneratedIcon == null
        ? null
        : {
            'id': prevGeneratedIcon!.id,
            'label': prevGeneratedIcon!.label,
            'package': prevGeneratedIcon!.package,
            'activity': prevGeneratedIcon!.activity,
            'file': prevGeneratedIcon!.file,
            'path': prevGeneratedIcon!.path,
            'isSystem': prevGeneratedIcon!.isSystem,
            'calendarDay': prevGeneratedIcon!.calendarDay,
            'isFresh': prevGeneratedIcon!.isFresh,
          },
  };

  static ConsistencyUndoItem? fromJson(
    Map<String, dynamic> j, {
    Uint8List? prevCustomBytes,
  }) {
    final key = j['key'];
    final rowId = j['rowId'];
    if (key is! String || key.isEmpty || rowId is! String || rowId.isEmpty) {
      return null;
    }
    Map<String, String?>? prevCustomEntry;
    final rawCustom = j['prevCustomEntry'];
    if (rawCustom is Map) {
      prevCustomEntry = {
        for (final e in rawCustom.entries)
          e.key.toString(): e.value?.toString(),
      };
    }
    Map<String, dynamic>? prevCorrection;
    final rawCorr = j['prevCorrection'];
    if (rawCorr is Map) {
      prevCorrection = Map<String, dynamic>.from(rawCorr);
    }
    PbIcon? prevIcon;
    final rawIcon = j['prevGeneratedIcon'];
    if (rawIcon is Map) {
      final id = rawIcon['id'];
      if (id is String && id.isNotEmpty) {
        prevIcon = PbIcon(
          id: id,
          label: (rawIcon['label'] as String?) ?? '',
          package: (rawIcon['package'] as String?) ?? '',
          activity: (rawIcon['activity'] as String?) ?? '',
          file: (rawIcon['file'] as String?) ?? '',
          path: rawIcon['path'] as String?,
          isSystem: rawIcon['isSystem'] == true,
          calendarDay: (rawIcon['calendarDay'] as num?)?.toInt() ?? 0,
          isFresh: rawIcon['isFresh'] == true,
        );
      }
    }
    return ConsistencyUndoItem(
      key: key,
      rowId: rowId,
      prevCustomEntry: prevCustomEntry,
      prevCustomBytes: prevCustomBytes,
      newCustomPath: j['newCustomPath'] as String?,
      prevCorrection: prevCorrection,
      prevGeneratedId: j['prevGeneratedId'] as String?,
      prevBaseGeneratedId: j['prevBaseGeneratedId'] as String?,
      prevCustom: j['prevCustom'] == true,
      prevManual: j['prevManual'] == true,
      prevVariant: j['prevVariant'] == true,
      prevCustomLocked: j['prevCustomLocked'] == true,
      prevReason: (j['prevReason'] as String?) ?? '',
      prevGeneratedIcon: prevIcon,
    );
  }
}
