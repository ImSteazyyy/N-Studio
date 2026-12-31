import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart' show getTemporaryDirectory;

import '../../app/design_tokens.dart';
import '../../app/models.dart'
    show Appearance, LucentConfig, copySegment, migratePresetId;
import '../../app/models.dart' show kDefaultPresetId;
import '../../app/state.dart';
import '../../app/storage.dart';
import '../../l10n/strings.dart';
import '../../services/clock_apps.dart';
import '../../services/counterpart_ffi.dart';
import '../../services/export_service.dart';
import '../../services/extra_contact_sheet.dart';
import '../../services/foreground_store.dart';
import '../../services/icon_theme_engine.dart';
import '../../services/import_service.dart';
import '../../services/light_dark_logic.dart';
import '../../services/light_tuning_ffi.dart';
import '../../services/pack2_logic.dart';
import '../../services/pack3_logic.dart';
import '../../services/pack_conflicts.dart';
import '../../services/pack_consistency.dart';
import '../../services/pack_mapping_import.dart';
import '../../services/pack_naming.dart';
import '../../services/pack_nip_export.dart';
import '../../services/pack_quality.dart';
import '../../services/pack_source_filter.dart';
import '../../services/nip_project.dart' show createProjectDocument;
import '../../services/packdb_db.dart';
import '../../services/packdb_store.dart';
import '../../services/platform_service.dart';
import '../../src/rust/api/engine.dart';
import '../../widgets/common.dart';
import '../../widgets/import_sheet.dart';
import '../settings_screen.dart' show appVersion;
import 'pb_model.dart';

part 'pb_controller_sources.dart';
part 'pb_controller_generate.dart';
part 'pb_controller_export.dart';
part 'pb_controller_corrections.dart';
part 'pb_controller_extras.dart';
part 'pb_controller_theme.dart';

/// Icon Pack Builder: originals ↔ generated association, corrections, export.
/// In-memory snapshot captured before editing/replacing an icon so Undo works
/// reliably even when replacing an existing custom icon.
class PbEditUndoSnapshot {
  const PbEditUndoSnapshot({
    required this.generatedId,
    required this.baseGeneratedId,
    required this.manual,
    required this.customLocked,
    required this.reason,
    this.customEntry,
    this.customBytes,
    this.customSrcBytes,
  });

  final String? generatedId;
  final String? baseGeneratedId;
  final bool manual;
  final bool customLocked;
  final String reason;
  final Map<String, String?>? customEntry;
  final Uint8List? customBytes;
  final Uint8List? customSrcBytes;
}

class PackBuilderController extends ChangeNotifier {
  PackBuilderController() {
    _restore();
    PackStore.onFallback.add(notifyListeners);
    AppState.I.packForegroundKeys = () => [for (final o in originals) masterKeyOf(o)];
  }

  /// One builder for the app: the Studio sends its results here.
  static final I = PackBuilderController();

  final List<PbIcon> originals = [];
  final List<PbIcon> generated = [];

  /// Dynamic calendar icons from the Studio: every day of each app.
  final List<PbIcon> calendars = [];

  /// Pack entries for the calendar days (the launcher picks today's).
  List<IconPackApp> get _calendarApps {
    final dual = lightDarkOn && lightDarkSupported;
    return [
      for (final g in calendars)
        if (g.path != null &&
            !(rows.any((r) => r.excluded && r.original.package == g.package)))
          () {
            final k = '${g.package}:${g.calendarDay}';
            final lPath = dual ? calendarLightVariantByKey[k] : null;
            final dPath = dual ? calendarDarkVariantByKey[k] : null;
            final hasDual =
                lPath != null &&
                dPath != null &&
                File(lPath).existsSync() &&
                File(dPath).existsSync();
            return IconPackApp(
              label: g.label,
              package: g.package,
              activity: g.activity,
              png: hasDual ? lPath : g.path!,
              nightPng: hasDual ? dPath : '',
              calendarDay: g.calendarDay,
            );
          }(),
    ];
  }
  /// Measured contrast ratio (1..21) per original key; values < 2.2 are flagged.
  final Map<String, double> contrastByKey = {};
  int get lowContrastCount =>
      contrastByKey.values.where((v) => v < 2.2).length;

  /// Latest visual set-consistency report and active anomalies indexed by key.
  ConsistencyReport consistencyReport = ConsistencyReport.empty;
  final Map<String, ConsistencyAnomaly> consistencyByKey = {};
  bool consistencyScanning = false;
  int get consistencyAnomalyCount => consistencyByKey.length;

  /// Pre-apply snapshot for the latest confirmed consistency fix batch (Undo).
  ConsistencyUndoSnapshot? _lastConsistencyUndo;
  bool get canUndoConsistency => _lastConsistencyUndo != null;
  int get lastConsistencyUndoCount => _lastConsistencyUndo?.items.length ?? 0;

  bool _clockOn = false;

  /// The last pack built with light and dark icons: its dark PNGs go to the phone.
  bool _nightPack = false;

  /// Clock icon of the pack: a dynamic clock for each clock app on this phone.
  /// Turned on by the import review or the export card.
  bool get clockOn => _clockOn;
  set clockOn(bool v) {
    if (_clockOn == v) return;
    _clockOn = v;
    notifyListeners();
  }

  /// Pack entries of the clock apps installed here, in the colours of the
  /// current look (card plate, text glyph). Empty while the clock is off.
  Future<List<IconPackApp>> _clockApps() async {
    if (!_clockOn || !Platform.isAndroid) return const [];
    try {
      final installed = await PlatformService.listApps();
      final own = {
        for (final r in rows)
          if (!r.excluded && r.generatedId != null) r.original.package,
      };
      final t = AppState.I.appearance.light ? AppTokens.light : AppTokens.dark;
      return clockPackApps(
        installed: installed,
        ownPackages: own,
        plate: t.card.toARGB32() & 0xFFFFFF,
        glyph: t.text.toARGB32() & 0xFFFFFF,
      );
    } catch (_) {
      return const [];
    }
  }

  final List<PbRow> rows = [];
  final Map<String, PbIcon> _genById = {};
  final Map<String, String> lightVariantByKey = {};
  final Map<String, String> darkVariantByKey = {};
  final Map<String, String> calendarLightVariantByKey = {};
  final Map<String, String> calendarDarkVariantByKey = {};
  List<_ThemePairUndoEntry>? _lastThemePairUndo;
  List<_GlyphRegenUndoEntry>? _lastGlyphRegenUndo;
  bool busy = false;
  String? status;
  double? progress;

  /// Android catalogue: number of launcher activities Android lets the app
  /// see, and whether the catalogue has been read in this session.
  int? catalogVisible;
  bool catalogLoaded = false;

  /// Launcher icon path of the opened/imported icon pack, if any.
  String? packIconPath;

  /// Apps added by the last catalogue action and generated from their launcher icon (one-time notice).
  int freshNotice = 0;

  /// Plate change of the whole pack, applied on the next generation (null: the preset).
  PlateOverride? plate;

  /// Token of the generation in progress; [cancelGeneration] stops it between icons.
  CancelToken? _runCancel;

  /// Stops the running generation: icons already done are kept.
  void cancelGeneration() => _runCancel?.cancel();

  /// Hand-made icons: original key -> {path, prev (generated key before)}.
  final Map<String, Map<String, String?>> custom = {};

  /// Number of user-customized icons preserved (skipped) by the last batch/sync run.
  int lastSkippedCustomCount = 0;

  /// Diagnostics from the last `previewThemeCounterpartsReport` run (ms & disk cache stats).
  int lastThemePreviewElapsedMs = 0;
  int lastThemePreviewCacheHits = 0;
  int lastThemePreviewCacheMisses = 0;
  String lastThemePreviewEngine = 'none';

  // Optional seams for host unit tests (null in production).
  Stream<BatchProgress> Function({
    required List<BatchItem> items,
    required ProcessSettings settings,
    required int threads,
    required CancelToken cancel,
  })?
  runBatchOverride;
  Future<List<MatchOutput>> Function({
    required List<MatchInput> originals,
    required List<MatchInput> generated,
  })?
  matchIconsOverride;
  Future<void> Function(String path)? setMatchCacheFileOverride;
  Future<(List<(InstalledApp, String?)>, int)> Function(String dir)?
  appCatalogOverride;
  Future<List<Uint8List?>> Function(
    List<InstalledApp> apps, {
    int size,
    bool glyphOnly,
  })?
  getIconsOverride;
  Future<void> Function(List<String> packages)? syncCustomPackagesOverride;
  ProcessSettings Function()? packSettingsOverride;
  String Function(String name)? sanitizeDrawableNameOverride;
  Future<({Uint8List rgba, int width, int height})> Function(Uint8List png)?
  consistencyDecoderOverride;
  Future<Uint8List> Function(PbRow row, ConsistencyFixKind fix)?
  consistencyPreviewOverride;
  DateTime Function()? clockOverride;

  /// Production always uses Rust FFI [sanitizeDrawableName]; host unit tests
  /// without the Rust DLL can inject a pure-Dart override.
  String _sanitizeDrawable(String name) =>
      sanitizeDrawableNameOverride != null
      ? sanitizeDrawableNameOverride!(name)
      : sanitizeDrawableName(name: name);

  bool _iconFilePresent(PbIcon? icon) {
    if (icon == null) return false;
    if (icon.bytes != null) return true;
    final path = icon.path;
    return path != null && path.isNotEmpty && File(path).existsSync();
  }

  /// Single source of truth: true when [key] (or its [generatedId]) carries
  /// any user customization (Edit icon, manual pick, variant, Studio icon, or
  /// persisted `customLocked` flag) backed by a valid icon.
  bool isKeyUserCustomized(String key, {String? generatedId}) {
    final cEntry = custom[key];
    if (cEntry != null) {
      final cp = cEntry['path'];
      if (cp != null && cp.isNotEmpty && File(cp).existsSync()) return true;
    }
    final corr = AppState.I.packCorrections[key];
    if (corr != null) {
      if (corr['customLocked'] == true) {
        // If custom entry exists for this key but its file vanished and no other
        // manual/variant/studio target exists, do not keep a broken lock active.
        final brokenCustomOnly =
            cEntry != null &&
            (cEntry['path'] == null || !File(cEntry['path']!).existsSync()) &&
            (corr['generated'] == null) &&
            (corr['variant'] == null) &&
            (generatedId == null || generatedId.startsWith('custom:'));
        if (!brokenCustomOnly) return true;
      }
      final gk = corr['generated'];
      if (gk is String && gk.isNotEmpty) return true;
      final v = corr['variant'];
      if (v is String && v.isNotEmpty && File(v).existsSync()) return true;
    }
    if (generatedId != null &&
        (generatedId.startsWith('custom:') ||
            generatedId.startsWith('studio:') ||
            generatedId.startsWith('var:'))) {
      final g = generatedById(generatedId);
      if (g == null || _iconFilePresent(g)) return true;
    }
    return false;
  }

  /// Single source of truth for whether [row] is protected as a manual user choice.
  bool isUserCustomized(PbRow row) {
    if (row.generatedId == null) return false;
    final g = generatedById(row.generatedId);
    if (g != null && !_iconFilePresent(g)) return false;
    if (row.custom) {
      final cp = custom[row.original.key]?['path'];
      if (cp == null || cp.isEmpty || !File(cp).existsSync()) return false;
    }
    if (row.custom || row.manual || row.variant || row.customLocked) {
      return true;
    }
    return isKeyUserCustomized(row.original.key, generatedId: row.generatedId);
  }

  /// True when any customized icon belongs to Android package [package].
  bool isPackageUserCustomized(String package) {
    if (package.isEmpty) return false;
    final pkgKey = 'pkg:$package';
    if (isKeyUserCustomized(pkgKey)) return true;
    for (final r in rows) {
      if (r.original.package == package && isUserCustomized(r)) return true;
    }
    for (final g in generated) {
      if (g.id.startsWith('studio:') &&
          g.package == package &&
          _iconFilePresent(g)) {
        return true;
      }
    }
    return false;
  }

  /// Sorted Android package names currently protected by a manual user choice.
  List<String> customizedPackages() {
    final pkgs = <String>{};
    void addKey(String k) {
      if (k.startsWith('pkg:') && k.length > 4) pkgs.add(k.substring(4));
    }

    for (final e in custom.entries) {
      final cp = e.value['path'];
      if (cp != null && cp.isNotEmpty && File(cp).existsSync()) {
        addKey(e.key);
      }
    }
    AppState.I.packCorrections.forEach((k, v) {
      if (isKeyUserCustomized(k)) addKey(k);
    });
    for (final r in rows) {
      if (r.original.package.isNotEmpty && isUserCustomized(r)) {
        pkgs.add(r.original.package);
      }
    }
    for (final g in generated) {
      if (g.id.startsWith('studio:') &&
          g.package.isNotEmpty &&
          _iconFilePresent(g)) {
        pkgs.add(g.package);
      }
    }
    final list = pkgs.toList()..sort();
    return list;
  }

  /// Syncs the protected customized packages to Android native AutoSync
  /// (separate from ignored apps). Safe no-op off Android unless overridden.
  Future<void> syncCustomPackages() async {
    final pkgs = customizedPackages();
    if (syncCustomPackagesOverride != null) {
      await syncCustomPackagesOverride!(pkgs);
      return;
    }
    if (!Platform.isAndroid) return;
    try {
      await PlatformService.autoSyncCustomSet(pkgs);
    } catch (_) {
      // best-effort native sync; Flutter protection still holds
    }
  }

  /// Non-destructive migration: promotes legacy custom/manual/variant/Studio
  /// entries into persistent `customLocked: true` metadata without losing any
  /// existing fields.
  void _migrateCustomLocks() {
    final corr = AppState.I.packCorrections;
    var changed = false;
    void ensureLock(String key, String origin) {
      final cur = corr[key];
      if (cur != null && cur['customLocked'] == true) return;
      corr[key] = {
        ...?cur,
        'customLocked': true,
        'customOrigin': (cur?['customOrigin'] as String?) ?? origin,
      };
      changed = true;
    }

    for (final k in custom.keys) {
      ensureLock(k, 'edit');
    }
    for (final e in corr.entries.toList()) {
      final m = e.value;
      if (m['customLocked'] == true) continue;
      if (m['generated'] is String && (m['generated'] as String).isNotEmpty) {
        ensureLock(e.key, 'manual');
      } else if (m['variant'] is String && (m['variant'] as String).isNotEmpty) {
        ensureLock(e.key, 'variant');
      }
    }
    for (final g in generated) {
      if (g.id.startsWith('studio:') && g.key.isNotEmpty) {
        ensureLock(g.key, 'studio');
      }
    }
    if (changed) {
      if (_deferAppSaves) {
        _appSavePending = true;
      } else {
        AppState.I.update(() {});
      }
    }
  }

  /// Saved hand edit per hand-made icon (see [PbControllerGenerate.handEditSaved]).
  final Map<String, Future<bool>> _handEdit = {};

  /// Original keys whose system icon changed since the last generation.
  final Set<String> _changedKeys = {};
  bool _checkingOriginals = false;

  /// Coverage of the installed apps (Android catalogue), counted once per
  /// change of the rows: icons made, apps counted, percentage.
  int coverDone = 0, coverTotal = 0, coverPercent = 0;

  PbIcon? generatedById(String? id) => id == null ? null : _genById[id];

  /// Preview path for [r] in the requested [dark] theme when dual light/dark
  /// variants have been generated; null falls back to [PbRow.generatedId].
  String? previewVariantPath(PbRow r, {required bool dark}) {
    if (!lightDarkOn || r.custom || chosenVariant(r) != null) return null;
    final path = dark
        ? darkVariantByKey[r.original.key]
        : lightVariantByKey[r.original.key];
    if (path != null && path.isNotEmpty) return path;
    final days = calendarDaysOf(r);
    if (days.isNotEmpty) {
      final today = DateTime.now().day;
      final match = days.where((d) => d.calendarDay == today).firstOrNull ?? days.first;
      final ck = '${match.package}:${match.calendarDay}';
      final cPath = dark
          ? calendarDarkVariantByKey[ck]
          : calendarLightVariantByKey[ck];
      if (cPath != null && cPath.isNotEmpty) return cPath;
    }
    return null;
  }

  /// Installed app (catalogue row) rather than a file original.
  bool isInstalled(PbRow r) => r.original.id.startsWith('app:');

  /// Name shown in the pack: the "Name in the pack" label, else the title.
  String nameOf(PbRow r) {
    final l = AppState.I.packCorrections[r.original.key]?['label'];
    return l is String && l.isNotEmpty ? l : r.original.title;
  }

  void _recount() {
    final cov = pack2Coverage([
      for (final r in rows)
        if (isInstalled(r) && !r.excluded) r.generatedId != null,
    ]);
    coverDone = cov.done;
    coverTotal = cov.total;
    coverPercent = cov.percent;
  }

  /// Hides the status card (swipe); the next status shows it again.
  void hideStatus() {
    status = null;
    super.notifyListeners();
  }

  void _reindex() {
    _genById
      ..clear()
      ..addEntries(generated.map((g) => MapEntry(g.id, g)));
  }

  DateTime _lastNotify = DateTime(0);

  void _set(String? s, {double? prog, bool? running, bool throttle = false}) {
    status = s;
    progress = prog;
    if (running != null) busy = running;
    // progress events arrive per icon: at most ~8 rebuilds per second
    final now = DateTime.now();
    if (throttle &&
        now.difference(_lastNotify).inMilliseconds <
            (Platform.isAndroid ? 250 : 120))
      return;
    _lastNotify = now;
    notifyListeners();
  }

  // ------------------------------------------------------------ persistence
  // The lists live in PackStore (pack.db, or pack_builder.json as fallback):
  // see services/packdb_store.dart.

  String get _customDir => p.join(AppPaths.I.root.path, 'pack_custom');
  String get _catalogDir => p.join(AppPaths.I.root.path, 'catalog');

  bool _sigCacheSet = false;

  bool _restored = false;

  /// The saved sources were cleaned by the one-time pass (see [parsePackJson]).
  bool _cleaned = false;

  void _restore() {
    try {
      final c = PackStore.I.readAll();
      generated.addAll(c.generated.map(_iconOf));
      calendars.addAll(c.calendars.map(_iconOf));
      // file-based originals (Windows / imported packs); the Android
      // catalogue is read again from the system
      originals.addAll(c.originals.map(_iconOf));
      _cleaned = c.cleaned;
      custom.addAll(c.custom);
      _reindex();
      _migrateCustomLocks();
      _restoreConsistencyUndoSync();
      restorePersistedThemePairs();
    } catch (_) {
      // a damaged state only loses the builder lists
    } finally {
      _restored = true;
      if (_cleaned) _persist();
      unawaited(syncCustomPackages());
    }
  }

  static PbIcon _iconOf(PackRecord r) => PbIcon(
    id: r.id,
    label: r.label,
    package: r.package,
    activity: r.activity,
    file: r.file,
    path: r.path,
    isSystem: r.isSystem,
    calendarDay: r.calendarDay,
    isFresh: r.isFresh,
  );

  static PackRecord _recordOf(String kind, PbIcon i) => PackRecord(
    kind: kind,
    id: i.id,
    path: i.path!,
    label: i.label,
    package: i.package,
    activity: i.activity,
    file: i.file,
    calendarDay: i.calendarDay,
    isSystem: i.isSystem,
    isFresh: i.isFresh,
  );

  Timer? _saveTimer;

  /// Debounced: one write per burst of changes, and only the changed rows
  /// reach pack.db (the JSON store rewrites its file).
  void _persist() {
    if (!_restored) return;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 400), () {
      unawaited(
        PackStore.I
            .writeIcons(_iconsSnapshot())
            .catchError((Object e) => debugPrint('pack save: $e')),
      );
    });
  }

  /// Immediately writes icon lists, custom entries and pack maps to disk,
  /// bypassing the 400 ms debounce so manual user choices survive instant exit.
  Future<void> flushPersist() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    await PackStore.I.writeIcons(_iconsSnapshot());
    if (PackStore.I.ownsMaps) {
      await PackStore.I.writeMaps(
        PackContent.maps(
          corrections: AppState.I.packCorrections,
          log: AppState.I.packLog,
          profiles: AppState.I.packProfiles,
          exportSnapshot: AppState.I.packExportSnapshot,
          fingerprints: AppState.I.packFingerprints,
        ),
      );
    }
    try {
      if (AppPaths.ready) {
        await AppState.I.save();
      }
    } catch (_) {
      // host unit tests may not have initialized AppState.load() late fields
    }
  }

  PackContent _iconsSnapshot() => PackContent(
    generated: [
      for (final g in generated)
        if (g.path != null) _recordOf('generated', g),
    ],
    originals: [
      for (final o in originals)
        if (!o.id.startsWith('app:') && o.path != null)
          _recordOf('original', o),
    ],
    calendars: [
      for (final g in calendars)
        if (g.path != null) _recordOf('calendar', g),
    ],
    custom: custom,
  );

  @override
  void notifyListeners() {
    _persist();
    super.notifyListeners();
  }

  // ------------------------------------------------------------ sources

  Future<String?> Function() pickKindImpl = () async => null;

  /// The review of a source read by the Icons tab (set by the screen).
  Future<ImportChoice?> Function({
    required int icons,
    required int calendarDays,
    required int calendarApps,
    required int clockApps,
  })
  pickModeImpl = ({
    required icons,
    required calendarDays,
    required calendarApps,
    required clockApps,
  }) async => const ImportChoice();
  Future<String?> _pickKind() => pickKindImpl();

  // ------------------------------------------------------------ matching

  static String _norm(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '_');

  /// One Studio icon per app component (package + activity when known).
  static String _studioKey(PbIcon g) =>
      g.activity.isNotEmpty ? '${g.package}/${g.activity}' : g.package;

  bool _deferAppSaves = false;
  bool _appSavePending = false;

  // ------------------------------------------------------------ manual edit

  /// Renders a picked image for [row] (nothing is assigned yet). Returns PNG.
  /// Source image and treatment of the last "Edit icon" render: kept
  /// with the hand-made icon so it follows later changes of the pack style.
  (String, EditTreatment)? _lastEdit;

  // ------------------------------------------------------------ export

  static String _compKey(PbIcon o) =>
      o.package.isEmpty ? o.key : '${o.package}/${o.activity}';

  // ------------------------------------------------------------ quality

  // ------------------------------------------------------------ aliases, labels, variants

  // ------------------------------------------------------------ contact sheet

  // ------------------------------------------------------------ changed originals

  // ------------------------------------------------------------ log and profiles

  /// Toggle to preview original app icons directly inside the pack grid.
  bool showOriginalsInGrid = false;

  void toggleShowOriginalsInGrid() {
    showOriginalsInGrid = !showOriginalsInGrid;
    notifyListeners();
  }

  static Map<String, Map<String, dynamic>> _copyCorrections(Map m) =>
      (jsonDecode(jsonEncode(m)) as Map).map(
        (k, v) => MapEntry(k as String, (v as Map).cast<String, dynamic>()),
      );
}
