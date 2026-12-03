part of '../state.dart';

/// Settings per Studio mode, cut-out cache and AI model paths.
extension AppStateStudio on AppState {
  PlacementSettings placementFor(StudioMode mode) {
    var base = defaultPlacement;
    final b = selectedBase;
    if (mode == StudioMode.original || useBaseCalibrationForTranslucent) {
      if (b?.calibration != null) base = b!.calibration!;
    }
    return copyPlacement(
      base,
      scaleMul: scaleMul,
      offsetX: offsetX,
      offsetY: offsetY,
      opticalCentre: look.opticalCentre,
    );
  }

  int sizeFor(StudioMode mode) {
    if (mode == StudioMode.original && selectedBase != null)
      return selectedBase!.size;
    return translucentSize;
  }

  BackgroundSettings backgroundFor(StudioMode mode, {String? presetId}) {
    switch (mode) {
      case StudioMode.original:
        final b = selectedBase;
        return b == null
            ? const BackgroundSettings.transparent()
            : BackgroundSettings.baseImage(path: b.path);
      case StudioMode.translucent:
        return BackgroundSettings.lucent(params: lucent.toSettings());
      case StudioMode.preset:
        final pr = presetById(presetId ?? activePresetId);
        // a Lucent look renders through the plate pipeline, the rest procedurally
        final lk = pr.lucent;
        return lk != null
            ? BackgroundSettings.lucent(params: lk.toSettings())
            : BackgroundSettings.translucent(params: pr.params);
    }
  }

  /// Folder of the saved cutouts, or null before AppPaths.init() (host tests).
  String? get cutCacheDir {
    try {
      return AppPaths.I.cutouts;
    } on Error {
      return null; // LateInitializationError
    }
  }

  /// Keeps the saved cutouts under the size limit. Rust does the work on its
  /// own threads; a failure only leaves the folder larger.
  Future<void> pruneCutouts() async {
    try {
      await cutoutCachePrune(
        dir: AppPaths.I.cutouts,
        maxBytes: BigInt.from(cutoutLimitMb) * BigInt.from(1024 * 1024),
      );
    } catch (e) {
      debugPrint('cutout prune failed: $e');
    }
    // the masters of the Studio and the Pack items in use are never removed
    try {
      final store = ForegroundStore.shared;
      final protected = {
        for (final it in projectItems?.call() ?? const <WorkItem>[])
          p.basename(store.pathFor(it.package ?? it.name)),
        for (final k in packForegroundKeys?.call() ?? const <String>[])
          p.basename(store.pathFor(k)),
      };
      await pruneForegrounds(
        AppPaths.I.foregrounds,
        protectedFiles: protected,
      );
    } catch (e) {
      debugPrint('foreground prune failed: $e');
    }
  }

  /// Size of the saved cutouts in bytes (0 before the folder exists).
  Future<int> cutCacheBytes() async {
    final dir = cutCacheDir;
    if (dir == null) return 0;
    var total = 0;
    try {
      final d = Directory(dir);
      if (!await d.exists()) return 0;
      await for (final e in d.list(recursive: true)) {
        if (e is File) total += await e.length();
      }
    } catch (e) {
      debugPrint('cutout size failed: $e');
    }
    return total;
  }

  /// Removes every saved cutout (developer options). The icons are cut again when needed.
  Future<void> clearCutCache() async {
    final dir = cutCacheDir;
    if (dir == null) return;
    try {
      final d = Directory(dir);
      if (await d.exists()) {
        await for (final e in d.list()) {
          await e.delete(recursive: true);
        }
      }
    } catch (e) {
      debugPrint('cutout clear failed: $e');
    }
  }

  ProcessSettings settingsFor(
    StudioMode mode, {
    String? presetId,
    SegmentSettings? seg,
  }) => ProcessSettings(
    size: sizeFor(mode),
    background: backgroundFor(mode, presetId: presetId),
    placement: placementFor(mode),
    segment: seg ?? segment,
    ai: aiSettings,
    effects: look.effects,
    cutCacheDir: cutCacheDir,
  );

  /// Path of a downloaded local model.
  String modelPath(AiModelInfo m) {
    // AppPaths is set at start-up; before that (host tests) the model simply is not there
    final dir = AppPaths.ready ? AppPaths.I.models : '';
    return '$dir${Platform.pathSeparator}${m.id}.onnx';
  }

  bool modelReady(AiModelInfo m) => File(modelPath(m)).existsSync();

  /// AI settings for the cut-out. "Local AI" uses the model on every icon that
  /// needs it (only when it is on disk). Automatic (the standard option) sends
  /// the settings even without a model: Rust then keeps the classic cut with a note.
  AiSettings? get aiSettings {
    final m = localAi.model;
    if (bgProvider == BgProvider.local) {
      return AiSettings(
        modelPath: modelPath(m),
        model: m.kind,
        low: localAi.low,
        high: localAi.high,
        auto: true,
      );
    }
    if (bgProvider != BgProvider.localAi || !modelReady(m)) return null;
    return AiSettings(
      modelPath: modelPath(m),
      model: m.kind,
      low: localAi.low,
      high: localAi.high,
      auto: false,
    );
  }
}
