import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/storage.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_cards.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/services/pack2_logic.dart';
import 'package:icon_formatter/services/pack_source_filter.dart';
import 'package:icon_formatter/services/packdb_db.dart';
import 'package:icon_formatter/services/packdb_store.dart';
import 'package:icon_formatter/services/platform_service.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/widgets/toasts.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Valid 1x1 PNG (< 192 px) for real decode checks in enhanceLowResOriginals.
final Uint8List _valid1x1Png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+ip1sAAAAASUVORK5CYII=',
);

/// Minimal valid PNG bytes for file-based persistence and batch tests.
final Uint8List _fakePngA = Uint8List.fromList([
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 1,
]);
final Uint8List _fakePngB = Uint8List.fromList([
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 2,
]);
final Uint8List _fakeCustomPng = Uint8List.fromList([
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 99,
]);

ProcessSettings _stubProcessSettings() => ProcessSettings(
  size: 192,
  background: const BackgroundSettings.transparent(),
  placement: PlacementSettings(
    glyphRatio: 0.75,
    areaRatio: 0.6,
    centerX: 0.5,
    centerY: 0.5,
    areaFit: false,
    scaleMul: 1.0,
    offsetX: 0.0,
    offsetY: 0.0,
  ),
  segment: SegmentSettings(
    mode: SegMode.auto,
    tolerance: 0.10,
    removeHoles: true,
    refineEdges: true,
  ),
);

/// Helper that wires deterministic in-memory/file seams onto [c] so host tests
/// exercise real PackBuilderController logic without requiring the Rust DLL.
void _wireSeams(
  PackBuilderController c, {
  List<List<String>>? syncedCustomLog,
  List<String>? renderedIds,
  Future<(List<(InstalledApp, String?)>, int)> Function(String dir)? catalog,
}) {
  c.packSettingsOverride = _stubProcessSettings;
  c.sanitizeDrawableNameOverride = sanitizeDrawableKey;
  c.setMatchCacheFileOverride = (_) async {};
  c.matchIconsOverride = ({required originals, required generated}) async {
    return [
      for (final o in originals)
        () {
          final match = generated.where((g) => g.package == o.package).firstOrNull;
          return MatchOutput(
            original: o.id,
            generated: match?.id,
            state: match == null ? MatchState.missing : MatchState.confident,
            reason: match == null ? '' : 'package',
            score: match == null ? 0.0 : 1.0,
            text: match == null ? 0.0 : 1.0,
            visual: 0.0,
          );
        }(),
    ];
  };
  c.runBatchOverride = ({
    required items,
    required settings,
    required threads,
    required cancel,
  }) async* {
    var done = 0;
    for (final it in items) {
      renderedIds?.add(it.id);
      await File(it.output).parent.create(recursive: true);
      await File(it.output).writeAsBytes(_fakePngB, flush: true);
      done++;
      yield BatchProgress(
        result: ItemResult(
          id: it.id,
          name: it.name,
          ok: true,
          output: it.output,
          ambiguous: false,
          confidence: 1.0,
          method: 'stub',
          notes: const [],
        ),
        done: done,
        total: items.length,
      );
    }
  };
  if (syncedCustomLog != null) {
    c.syncCustomPackagesOverride = (pkgs) async => syncedCustomLog.add(List.of(pkgs));
  }
  if (catalog != null) {
    c.appCatalogOverride = catalog;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Directory tmp;
  final controllers = <PackBuilderController>[];
  PackBuilderController makeController() {
    final c = PackBuilderController();
    controllers.add(c);
    return c;
  }

  setUp(() async {
    controllers.clear();
    tmp = await Directory.systemTemp.createTemp('nstudio_bug1_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'getApplicationSupportDirectory') {
            return p.join(tmp.path, 'support');
          }
          if (call.method == 'getTemporaryDirectory') {
            return p.join(tmp.path, 'cache');
          }
          return tmp.path;
        });
    await AppPaths.init();
    AppState.I.packCorrections = {};
    AppState.I.packFingerprints = {};
    AppState.I.packLog = [];
    AppState.I.packProfiles = [];
    AppState.I.packExportSnapshot = null;
    AppState.I.export.lightDarkIcons = false;
    AppState.I.packSegment = SegmentSettings(
      mode: SegMode.auto,
      tolerance: 0.10,
      removeHoles: true,
      refineEdges: true,
    );
    PackStore.I = JsonPackStore(path: p.join(AppPaths.I.root.path, 'pack_builder.json'));
  });

  tearDown(() async {
    for (final c in controllers) {
      try {
        await c.flushPersist();
      } catch (_) {}
      c.dispose();
    }
    controllers.clear();
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    const nativeChannel = MethodChannel('icon_formatter/native');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, null);
    if (await tmp.exists()) {
      await tmp.delete(recursive: true);
    }
  });

  test('REPRO: customized row stays confident even if system icon changes', () {
    final row = PbRow(
      PbIcon(
        id: 'app:com.example.muse/Main',
        label: 'Muse',
        package: 'com.example.muse',
        activity: 'Main',
      ),
    )
      ..generatedId = 'custom:pkg:com.example.muse'
      ..custom = true
      ..changedOriginal = true;

    expect(
      row.state,
      PbState.confident,
      reason: 'A manually customized icon must never regress to review state',
    );
  });

  test('REPRO: checkChangedOriginals ignores customized icons while flagging plain apps', () async {
    final sysMuse = File(p.join(tmp.path, 'sys_muse.png'))..writeAsBytesSync(_fakePngA);
    final sysCalc = File(p.join(tmp.path, 'sys_calc.png'))..writeAsBytesSync(_fakePngA);
    final customFile = File(p.join(tmp.path, 'custom_muse.png'))..writeAsBytesSync(_fakeCustomPng);
    final c = makeController();
    _wireSeams(c);

    final origMuse = PbIcon(
      id: 'app:com.example.muse/Main',
      label: 'Muse',
      package: 'com.example.muse',
      activity: 'Main',
      path: sysMuse.path,
    );
    final origCalc = PbIcon(
      id: 'app:com.example.calc/Main',
      label: 'Calc',
      package: 'com.example.calc',
      activity: 'Main',
      path: sysCalc.path,
    );
    final rowMuse = PbRow(origMuse)
      ..generatedId = 'custom:${origMuse.key}'
      ..custom = true;
    final rowCalc = PbRow(origCalc)..generatedId = 'gen:${origCalc.id}';
    c.originals.addAll([origMuse, origCalc]);
    c.rows.addAll([rowMuse, rowCalc]);
    c.custom[origMuse.key] = {'path': customFile.path, 'prev': null};
    AppState.I.packFingerprints[origMuse.key] = pack2Fingerprint(_fakePngA);
    AppState.I.packFingerprints[origCalc.key] = pack2Fingerprint(_fakePngA);

    sysMuse.writeAsBytesSync(_fakePngB);
    sysCalc.writeAsBytesSync(_fakePngB);
    await c.checkChangedOriginals();

    expect(rowMuse.changedOriginal, isFalse);
    expect(rowMuse.state, PbState.confident);
    expect(rowCalc.changedOriginal, isTrue);
    expect(rowCalc.state, PbState.review);
  });

  test('REPRO: match keeps custom icon even if fresh flag was set on the app', () async {
    final sysFile = File(p.join(tmp.path, 'sys_muse.png'))..writeAsBytesSync(_fakePngA);
    final customFile = File(p.join(tmp.path, 'custom_muse.png'))..writeAsBytesSync(_fakeCustomPng);
    final c = makeController();
    _wireSeams(c);

    final orig = PbIcon(
      id: 'app:com.example.muse/Main',
      label: 'Muse',
      package: 'com.example.muse',
      activity: 'Main',
      path: sysFile.path,
      isFresh: true,
    );
    c.originals.add(orig);
    c.custom[orig.key] = {'path': customFile.path, 'prev': null};
    AppState.I.packCorrections[orig.key] = {'fresh': true};

    await c.match();

    expect(c.rows, hasLength(1));
    expect(c.rows.single.custom, isTrue);
    expect(c.rows.single.customLocked, isTrue);
    expect(c.rows.single.original.isFresh, isFalse);
    expect(c.rows.single.generatedId, 'custom:${orig.key}');
  });

  test('REPRO: applyEdit persists immediately, clears fresh/changed and updates fingerprint', () async {
    final sysFile = File(p.join(tmp.path, 'sys_muse.png'))..writeAsBytesSync(_fakePngA);
    final synced = <List<String>>[];
    final c = makeController();
    _wireSeams(c, syncedCustomLog: synced);

    final orig = PbIcon(
      id: 'app:com.example.muse/Main',
      label: 'Muse',
      package: 'com.example.muse',
      activity: 'Main',
      path: sysFile.path,
      isFresh: true,
    );
    final row = PbRow(orig)..changedOriginal = true;
    c.originals.add(orig);
    c.rows.add(row);

    await c.applyEdit(row, _fakeCustomPng);

    // Must already be flushed to PackStore before any 400 ms timer fires.
    final persisted = PackStore.I.readAll();
    expect(persisted.custom.containsKey(orig.key), isTrue);
    expect(row.custom, isTrue);
    expect(row.customLocked, isTrue);
    expect(row.changedOriginal, isFalse);
    expect(orig.isFresh, isFalse);
    expect(AppState.I.packCorrections[orig.key]?['customLocked'], isTrue);
    expect(AppState.I.packCorrections[orig.key]?['customOrigin'], 'edit');
    expect(AppState.I.packFingerprints[orig.key], pack2Fingerprint(_fakePngA));
    expect(synced.last, contains('com.example.muse'));
  });

  test('AutoSync & repeated cycles protect custom, manual, variant and Studio icons while updating plain apps', () async {
    final files = <String, File>{};
    for (final pkg in ['com.a.edit', 'com.b.manual', 'com.c.variant', 'com.d.studio', 'com.e.plain']) {
      files[pkg] = File(p.join(tmp.path, '$pkg.png'))..writeAsBytesSync(_fakePngA);
    }
    final pickIconFile = File(p.join(tmp.path, 'picked.png'))..writeAsBytesSync(_fakeCustomPng);
    final variantFile = File(p.join(tmp.path, 'variant.png'))..writeAsBytesSync(_fakeCustomPng);
    final studioFile = File(p.join(tmp.path, 'studio.png'))..writeAsBytesSync(_fakeCustomPng);
    final plainOldGen = File(p.join(tmp.path, 'plain_old.png'))..writeAsBytesSync(_fakePngA);

    final rendered = <String>[];
    final synced = <List<String>>[];
    final c = makeController();
    _wireSeams(
      c,
      renderedIds: rendered,
      syncedCustomLog: synced,
      catalog: (_) async => (
        [
          for (final e in files.entries)
            (
              InstalledApp(
                label: e.key,
                package: e.key,
                activity: '.Main',
                isSystem: false,
                isAdaptive: false,
                hasMonochrome: false,
              ),
              e.value.path,
            ),
        ],
        files.length,
      ),
    );

    await c.loadCatalog(force: true);
    PbRow rowOf(String pkg) => c.rows.firstWhere((r) => r.original.package == pkg);

    // 1) Custom via Edit icon
    await c.applyEdit(rowOf('com.a.edit'), _fakeCustomPng);
    final customPath = c.custom['pkg:com.a.edit']!['path']!;

    // 2) Manual assignment ("Scegli icona")
    final pickedIcon = PbIcon(id: 'pk1_0', label: 'Picked', file: 'picked.png', path: pickIconFile.path);
    c.generated.add(pickedIcon);
    c.assign(rowOf('com.b.manual'), pickedIcon);

    // 3) Variant chosen
    c.addVariant(rowOf('com.c.variant'), variantFile.path);
    c.chooseVariant(rowOf('com.c.variant'), variantFile.path);

    // 4) Studio icon sent to Pack (plated so no Rust render needed)
    final studioIcon = PbIcon(
      id: 'studio:com.d.studio',
      label: 'Studio',
      package: 'com.d.studio',
      activity: '.Main',
      file: 'studio.png',
      path: studioFile.path,
    );
    await c.addFromStudio([studioIcon], plated: {studioIcon.id});

    // 5) Plain non-customized app
    final plainGen = PbIcon(
      id: 'gen:app:com.e.plain/.Main',
      label: 'Plain',
      package: 'com.e.plain',
      activity: '.Main',
      file: 'plain_old.png',
      path: plainOldGen.path,
    );
    c.generated.add(plainGen);
    await c.match();

    expect(c.isUserCustomized(rowOf('com.a.edit')), isTrue);
    expect(c.isUserCustomized(rowOf('com.b.manual')), isTrue);
    expect(c.isUserCustomized(rowOf('com.c.variant')), isTrue);
    expect(c.isUserCustomized(rowOf('com.d.studio')), isTrue);
    expect(c.isUserCustomized(rowOf('com.e.plain')), isFalse);
    expect(
      synced.last,
      ['com.a.edit', 'com.b.manual', 'com.c.variant', 'com.d.studio'],
    );

    // Run 3 repeated AutoSync / loadCatalog / checkChangedOriginals / generateFromOriginals cycles
    for (var cycle = 0; cycle < 3; cycle++) {
      rendered.clear();
      for (final f in files.values) {
        f.writeAsBytesSync(Uint8List.fromList([..._fakePngB, cycle]));
      }
      await c.addInstalledComponents({
        for (final pkg in files.keys) '$pkg/.Main',
      });
      await c.checkChangedOriginals();
      await c.generateFromOriginals(
        only: c.rowsOfComponents({for (final pkg in files.keys) '$pkg/.Main'}),
        forceFromApp: true,
        // default overwriteCustom: false
      );

      // All 4 customized icons were skipped & preserved; only plain app was re-rendered.
      expect(c.lastSkippedCustomCount, 4);
      expect(rendered, ['app:com.e.plain/.Main']);
      expect(c.custom['pkg:com.a.edit']?['path'], customPath);
      expect(rowOf('com.a.edit').generatedId, 'custom:pkg:com.a.edit');
      expect(rowOf('com.b.manual').generatedId, pickedIcon.id);
      expect(rowOf('com.c.variant').variant, isTrue);
      expect(c.chosenVariant(rowOf('com.c.variant')), variantFile.path);
      expect(rowOf('com.d.studio').generatedId, studioIcon.id);
      expect(rowOf('com.e.plain').generatedId, 'gen:app:com.e.plain/.Main');

      // None of the customized rows dropped into review.
      for (final pkg in ['com.a.edit', 'com.b.manual', 'com.c.variant', 'com.d.studio']) {
        expect(rowOf(pkg).changedOriginal, isFalse);
        expect(rowOf(pkg).state, PbState.confident);
      }
    }
  });

  test('Simulated restart with SQLite PackStore preserves customization across AutoSync cycles', () async {
    final sysFile = File(p.join(tmp.path, 'sys_app.png'))..writeAsBytesSync(_fakePngA);
    final pk = await packStoreBoot(
      PackContent(),
      root: AppPaths.I.root.path,
      stateFile: AppPaths.I.stateFile,
      exists: (f) => File(f).existsSync(),
      factory: databaseFactoryFfi,
    );
    AppState.I.packCorrections = pk.corrections;
    AppState.I.packFingerprints = pk.fingerprints;

    final c1 = makeController();
    _wireSeams(
      c1,
      catalog: (_) async => (
        [
          (
            InstalledApp(
              label: 'Muse',
              package: 'com.example.muse',
              activity: '.Main',
              isSystem: false,
              isAdaptive: false,
              hasMonochrome: false,
            ),
            sysFile.path,
          ),
        ],
        1,
      ),
    );
    await c1.loadCatalog(force: true);
    await c1.applyEdit(c1.rows.single, _fakeCustomPng);
    final savedCustomPath = c1.custom['pkg:com.example.muse']!['path']!;

    // Close and re-open pack.db to simulate full app restart.
    final oldStore = PackStore.I as SqlitePackStore;
    await oldStore.pdb.close();
    final reloaded = await packStoreBoot(
      PackContent(),
      root: AppPaths.I.root.path,
      stateFile: AppPaths.I.stateFile,
      exists: (f) => File(f).existsSync(),
      factory: databaseFactoryFfi,
    );
    AppState.I.packCorrections = reloaded.corrections;
    AppState.I.packFingerprints = reloaded.fingerprints;
    addTearDown(() async => (PackStore.I as SqlitePackStore).pdb.close());

    final renderedAfterRestart = <String>[];
    final c2 = makeController();
    _wireSeams(
      c2,
      renderedIds: renderedAfterRestart,
      catalog: (_) async => (
        [
          (
            InstalledApp(
              label: 'Muse',
              package: 'com.example.muse',
              activity: '.Main',
              isSystem: false,
              isAdaptive: false,
              hasMonochrome: false,
            ),
            sysFile.path,
          ),
        ],
        1,
      ),
    );

    sysFile.writeAsBytesSync(_fakePngB);
    await c2.loadCatalog(force: true);
    await c2.generateFromOriginals(only: c2.rows, forceFromApp: true);

    expect(c2.lastSkippedCustomCount, 1);
    expect(renderedAfterRestart, isEmpty);
    expect(c2.custom['pkg:com.example.muse']?['path'], savedCustomPath);
    expect(c2.rows.single.custom, isTrue);
    expect(c2.rows.single.customLocked, isTrue);
    expect(c2.rows.single.state, PbState.confident);
  });

  test('Legacy migration recognizes pre-existing custom entries without losing corrections', () async {
    final legacyCustom = File(p.join(tmp.path, 'legacy_custom.png'))..writeAsBytesSync(_fakeCustomPng);
    final legacyStore = PackStore.I;
    await legacyStore.writeIcons(
      PackContent(
        custom: {
          'pkg:com.legacy.app': {'path': legacyCustom.path, 'prev': null},
        },
      ),
    );
    // Existing user corrections without `customLocked` yet.
    AppState.I.packCorrections = {
      'pkg:com.legacy.app': {'label': 'Nome Personalizzato', 'keepWhite': true},
    };

    final c = makeController();
    _wireSeams(c);

    expect(c.isKeyUserCustomized('pkg:com.legacy.app'), isTrue);
    expect(AppState.I.packCorrections['pkg:com.legacy.app']?['customLocked'], isTrue);
    expect(AppState.I.packCorrections['pkg:com.legacy.app']?['label'], 'Nome Personalizzato');
    expect(AppState.I.packCorrections['pkg:com.legacy.app']?['keepWhite'], isTrue);
  });

  test('Explicit single-app restore and overwriteCustom:true unlock customization properly', () async {
    final sysFile = File(p.join(tmp.path, 'sys_muse.png'))..writeAsBytesSync(_fakePngA);
    final rendered = <String>[];
    final synced = <List<String>>[];
    final c = makeController();
    _wireSeams(c, renderedIds: rendered, syncedCustomLog: synced);

    final orig = PbIcon(
      id: 'app:com.example.muse/.Main',
      label: 'Muse',
      package: 'com.example.muse',
      activity: '.Main',
      path: sysFile.path,
    );
    c.originals.add(orig);
    await c.match();

    // 1) Customize, then restoreEdit explicitly.
    await c.applyEdit(c.rows.single, _fakeCustomPng);
    expect(c.isUserCustomized(c.rows.single), isTrue);
    expect(synced.last, ['com.example.muse']);

    await c.restoreEdit(c.rows.single);
    expect(c.isUserCustomized(c.rows.single), isFalse);
    expect(AppState.I.packCorrections[orig.key]?['customLocked'], isNull);
    expect(synced.last, isEmpty);

    // Subsequent automatic update now works on the unlocked row.
    await c.generateFromOriginals(only: c.rows, forceFromApp: true);
    expect(rendered, ['app:com.example.muse/.Main']);
    expect(c.lastSkippedCustomCount, 0);

    // 2) Customize again, then overwrite explicitly via single-app "Crea dall'app".
    rendered.clear();
    await c.applyEdit(c.rows.single, _fakeCustomPng);
    expect(c.isUserCustomized(c.rows.single), isTrue);

    await c.generateFromOriginals(
      only: c.rows,
      forceFromApp: true,
      overwriteCustom: true,
    );
    expect(rendered, ['app:com.example.muse/.Main']);
    expect(c.isUserCustomized(c.rows.single), isFalse);
    expect(c.custom.containsKey(orig.key), isFalse);
    expect(c.rows.single.generatedId, 'gen:app:com.example.muse/.Main');
    expect(synced.last, isEmpty);
  });

  test('nstudio_pack_project.json export and import preserve customization lock', () async {
    final sysFile = File(p.join(tmp.path, 'sys_muse.png'))..writeAsBytesSync(_fakePngA);
    final c1 = makeController();
    _wireSeams(c1);

    final orig = PbIcon(
      id: 'app:com.example.muse/.Main',
      label: 'Muse',
      package: 'com.example.muse',
      activity: '.Main',
      path: sysFile.path,
    );
    c1.originals.add(orig);
    await c1.match();
    await c1.applyEdit(c1.rows.single, _fakeCustomPng);

    final exportedJson = c1.encodeProjectJson();
    expect(exportedJson, contains('customMeta'));
    expect(exportedJson, contains('com.example.muse'));

    // Import into a clean AppState + controller.
    AppState.I.packCorrections = {};
    final synced = <List<String>>[];
    final c2 = makeController();
    _wireSeams(c2, syncedCustomLog: synced);
    await c2.importProjectJson(exportedJson);

    expect(c2.isKeyUserCustomized(orig.key), isTrue);
    expect(AppState.I.packCorrections[orig.key]?['customLocked'], isTrue);
    expect(AppState.I.packCorrections[orig.key]?['customOrigin'], 'edit');
    expect(synced.last, contains('com.example.muse'));
  });

  test('Quality batch actions (enhanceLowResOriginals & autoFixLowContrast) skip customized rows', () async {
    final sysCustom = File(p.join(tmp.path, 'sys_custom.png'))..writeAsBytesSync(_valid1x1Png);
    final sysPlain = File(p.join(tmp.path, 'sys_plain.png'))..writeAsBytesSync(_valid1x1Png);
    final rendered = <String>[];
    final c = makeController();
    _wireSeams(c, renderedIds: rendered);

    final origCustom = PbIcon(
      id: 'app:com.example.custom/.Main',
      label: 'CustomApp',
      package: 'com.example.custom',
      activity: '.Main',
      path: sysCustom.path,
    );
    final origPlain = PbIcon(
      id: 'app:com.example.plain/.Main',
      label: 'PlainApp',
      package: 'com.example.plain',
      activity: '.Main',
      path: sysPlain.path,
    );
    c.originals.addAll([origCustom, origPlain]);
    await c.match();
    await c.applyEdit(c.rows[0], _fakeCustomPng);

    // 1) Low-res source enhancement (< 192 px) skips customized row and processes plain row.
    final enhanced = await c.enhanceLowResOriginals();
    expect(enhanced, 1);
    expect(c.lastSkippedCustomCount, 1);
    expect(rendered, ['app:com.example.plain/.Main']);
    expect(c.rows[0].custom, isTrue);

    // 2) Low-contrast auto-fix skips customized row and processes plain row.
    c.contrastByKey[origCustom.key] = 1.5;
    c.contrastByKey[origPlain.key] = 1.5;
    rendered.clear();
    final fixedContrast = await c.autoFixLowContrast();
    expect(fixedContrast, 1);
    expect(c.lastSkippedCustomCount, 1);
    expect(rendered, ['app:com.example.plain/.Main']);
    expect(c.rows[0].custom, isTrue);
  });

  testWidgets('AutoSyncCard labels customized pending apps and skips them on Rielabora', (tester) async {
    final sysMuse = File(p.join(tmp.path, 'sys_muse.png'))..writeAsBytesSync(_fakePngA);
    final sysPlain = File(p.join(tmp.path, 'sys_plain.png'))..writeAsBytesSync(_fakePngA);
    final rendered = <String>[];
    final c = makeController();
    _wireSeams(
      c,
      renderedIds: rendered,
      catalog: (_) async => (
        [
          (
            InstalledApp(
              label: 'Muse',
              package: 'com.example.muse',
              activity: '.Main',
              isSystem: false,
              isAdaptive: false,
              hasMonochrome: false,
            ),
            sysMuse.path,
          ),
          (
            InstalledApp(
              label: 'Plain',
              package: 'com.example.plain',
              activity: '.Main',
              isSystem: false,
              isAdaptive: false,
              hasMonochrome: false,
            ),
            sysPlain.path,
          ),
        ],
        2,
      ),
    );
    await tester.runAsync(() async {
      await c.loadCatalog(force: true);
      await c.applyEdit(
        c.rows.firstWhere((r) => r.original.package == 'com.example.muse'),
        _fakeCustomPng,
      );
    });

    var pendingList = <Map<String, Object?>>[
      {
        'component': 'com.example.muse/.Main',
        'package': 'com.example.muse',
        'label': 'Muse',
        'change': 'aggiornata',
        'protected': true,
      },
      {
        'component': 'com.example.plain/.Main',
        'package': 'com.example.plain',
        'label': 'Plain',
        'change': 'aggiornata',
        'protected': false,
      },
    ];
    Toasts.dismiss();
    final clearedComponents = <List<dynamic>>[];
    var done = false;

    const nativeChannel = MethodChannel('icon_formatter/native');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, (call) async {
          switch (call.method) {
            case 'autoSyncStatus':
              return {
                'enabled': true,
                'lastCheck': 1700000000000,
                'intervalHours': 6,
                'onlyCharging': false,
                'followTheme': false,
                'calendarDaily': false,
                'ignored': <String>[],
                'customPackages': <String>['com.example.muse'],
                'pending': pendingList,
                'calendar': {'has': false},
              };
            case 'autoSyncClear':
              final comps = (call.arguments as Map?)?['components'] as List?;
              clearedComponents.add(comps ?? const []);
              pendingList = [];
              return null;
            case 'devicePackInfo':
              done = true;
              return {'shizuku': 'missing', 'installed': false};
          }
          return null;
        });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AutoSyncCard(builder: c),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Protected label is visible and Rielabora button only counts the 1 actionable app.
    expect(find.textContaining(S.asProtettaTag), findsOneWidget);
    expect(find.textContaining('Muse'), findsOneWidget);
    expect(find.textContaining('Plain'), findsOneWidget);

    final rielaboraFinder = find.byIcon(Icons.auto_fix_high_outlined);
    expect(rielaboraFinder, findsOneWidget);
    await tester.tap(rielaboraFinder);
    for (var i = 0; i < 40 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump();

    // Only Plain was re-rendered; Muse custom icon stayed intact and Toast reports preservation.
    expect(rendered, ['app:com.example.plain/.Main']);
    expect(c.isUserCustomized(c.rows.firstWhere((r) => r.original.package == 'com.example.muse')), isTrue);
    expect(Toasts.current.value?.message, 'Preservata 1 icona personalizzata');
    expect(clearedComponents.single, containsAll(['com.example.muse/.Main', 'com.example.plain/.Main']));
    Toasts.dismiss();
    await tester.runAsync(c.flushPersist);
  });

  test('Legacy nstudio_pack_project.json without customMeta imports and migrates customizations', () async {
    final synced = <List<String>>[];
    final c = makeController();
    _wireSeams(c, syncedCustomLog: synced);
    final variantFile = File(p.join(tmp.path, 'legacy_var.png'))
      ..writeAsBytesSync(_fakeCustomPng);

    // Version 1 project JSON with no `customMeta` section at all.
    final legacyJson = jsonEncode({
      'version': 1,
      'packName': 'Legacy Pack',
      'packCorrections': {
        'pkg:com.legacy.manual': {
          'generated': 'pk1_0',
          'excluded': false,
          'label': 'My Manual App',
        },
        'pkg:com.legacy.variant': {
          'variant': variantFile.path,
          'excluded': false,
        },
        'pkg:com.legacy.plain': {
          'excluded': false,
          'fresh': false,
        },
      },
    });

    await c.importProjectJson(legacyJson);

    expect(AppState.I.export.packName, 'Legacy Pack');
    expect(c.isKeyUserCustomized('pkg:com.legacy.manual'), isTrue);
    expect(c.isKeyUserCustomized('pkg:com.legacy.variant'), isTrue);
    expect(c.isKeyUserCustomized('pkg:com.legacy.plain'), isFalse);
    expect(AppState.I.packCorrections['pkg:com.legacy.manual']?['customLocked'], isTrue);
    expect(AppState.I.packCorrections['pkg:com.legacy.manual']?['label'], 'My Manual App');
    expect(AppState.I.packCorrections['pkg:com.legacy.variant']?['customLocked'], isTrue);
    expect(AppState.I.packCorrections['pkg:com.legacy.plain']?['customLocked'], isNull);
    expect(synced.last, ['com.legacy.manual', 'com.legacy.variant']);
  });

  test('resetPack clears customLocked, custom entries and syncs empty customPackages', () async {
    final sysFile = File(p.join(tmp.path, 'sys_muse.png'))..writeAsBytesSync(_fakePngA);
    final synced = <List<String>>[];
    final c = makeController();
    _wireSeams(c, syncedCustomLog: synced);

    final orig = PbIcon(
      id: 'app:com.example.muse/.Main',
      label: 'Muse',
      package: 'com.example.muse',
      activity: '.Main',
      path: sysFile.path,
    );
    c.originals.add(orig);
    await c.match();
    await c.applyEdit(c.rows.single, _fakeCustomPng);
    expect(c.isUserCustomized(c.rows.single), isTrue);
    expect(synced.last, ['com.example.muse']);

    await c.resetPack();

    expect(c.custom, isEmpty);
    expect(AppState.I.packCorrections, isEmpty);
    expect(c.rows.single.custom, isFalse);
    expect(c.rows.single.manual, isFalse);
    expect(c.rows.single.variant, isFalse);
    expect(c.rows.single.customLocked, isFalse);
    expect(c.rows.single.generatedId, isNull);
    expect(c.rows.single.state, PbState.missing);
    expect(c.isUserCustomized(c.rows.single), isFalse);
    expect(synced.last, isEmpty);
  });

  test('Customization with missing icon file does not stay stuck in confident state', () async {
    final sysFile = File(p.join(tmp.path, 'sys_muse.png'))..writeAsBytesSync(_fakePngA);
    final rendered = <String>[];
    final synced = <List<String>>[];
    final c = makeController();
    _wireSeams(c, renderedIds: rendered, syncedCustomLog: synced);

    final orig = PbIcon(
      id: 'app:com.example.muse/.Main',
      label: 'Muse',
      package: 'com.example.muse',
      activity: '.Main',
      path: sysFile.path,
    );
    c.originals.add(orig);
    await c.match();
    await c.applyEdit(c.rows.single, _fakeCustomPng);
    final savedPath = c.custom[orig.key]!['path']!;
    expect(File(savedPath).existsSync(), isTrue);
    expect(c.rows.single.state, PbState.confident);

    // Delete the custom icon PNG on disk to simulate external deletion / corrupt cache.
    await File(savedPath).delete();
    expect(c.isUserCustomized(c.rows.single), isFalse);

    await c.match();
    expect(c.rows.single.generatedId, isNull);
    expect(c.rows.single.custom, isFalse);
    expect(c.rows.single.customLocked, isFalse);
    expect(c.rows.single.state, PbState.missing);
    expect(c.customizedPackages(), isEmpty);

    // Because no valid icon exists, regeneration can recover the missing app.
    await c.generateFromOriginals(only: c.rows, forceFromApp: true);
    expect(rendered, ['app:com.example.muse/.Main']);
    expect(c.rows.single.generatedId, 'gen:app:com.example.muse/.Main');
  });

  test('sanitizeDrawableKey matches Rust sanitize_drawable rules on real and edge inputs', () {
    final cases = <String, String>{
      'com.example.muse': 'com_example_muse',
      'Com.Example.MyApp': 'com_example_myapp',
      '123.app.test': 'ic_123_app_test',
      '___leading__and__trailing___': 'leading_and_trailing',
      'my-cool-app': 'my_cool_app',
      'café.app.über': 'caf_app_ber',
      '日本語': 'ic_',
      '': 'ic_',
      '---': 'ic_',
      'a' * 120: 'a' * 120,
    };
    for (final e in cases.entries) {
      expect(sanitizeDrawableKey(e.key), e.value, reason: 'input: "${e.key}"');
    }
    // Collisions after sanitization are intentionally identical on the base key;
    // callers append a unique hash/timestamp suffix to avoid filename collisions.
    expect(sanitizeDrawableKey('com.foo-bar'), sanitizeDrawableKey('com.foo_bar'));
    expect(sanitizeDrawableKey('com.foo.bar'), sanitizeDrawableKey('com_foo_bar'));
  });
}
