import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/storage.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_consistency_sheet.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/screens/settings_screen.dart';
import 'package:icon_formatter/services/pack_consistency.dart';
import 'package:icon_formatter/services/pack_source_filter.dart';
import 'package:icon_formatter/services/packdb_store.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/widgets/toasts.dart';
import 'package:path/path.dart' as p;

// ------------------------------------------------------------------ RGBA helpers

Uint8List _rgbaCanvas(int size) => Uint8List(size * size * 4);

void _setPx(Uint8List buf, int size, int x, int y, int r, int g, int b, int a) {
  if (x < 0 || y < 0 || x >= size || y >= size) return;
  final i = (y * size + x) * 4;
  buf[i] = r;
  buf[i + 1] = g;
  buf[i + 2] = b;
  buf[i + 3] = a;
}

/// Draws a squircle plate with a centred symbol.
Uint8List _makeSquirclePlated({
  int size = 64,
  int plateAlpha = 255,
  int symbolHalf = 17,
  int dx = 0,
  int dy = 0,
  int symR = 235,
  int symG = 235,
  int symB = 240,
}) {
  final buf = _rgbaCanvas(size);
  final c = (size - 1) / 2.0;
  final rad = size * 0.47;
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final nx = ((x - c) / rad).abs();
      final ny = ((y - c) / rad).abs();
      final d = math.pow(nx, 4.25) + math.pow(ny, 4.25);
      if (d <= 1.0) {
        _setPx(buf, size, x, y, 28, 28, 32, plateAlpha);
      }
    }
  }
  final scx = size ~/ 2 + dx;
  final scy = size ~/ 2 + dy;
  for (var y = scy - symbolHalf; y < scy + symbolHalf; y++) {
    for (var x = scx - symbolHalf; x < scx + symbolHalf; x++) {
      _setPx(buf, size, x, y, symR, symG, symB, 255);
    }
  }
  return buf;
}

/// Draws a wide 2.6:1 wordmark on a squircle plate (must NOT trigger false positive).
Uint8List _makeWordmarkOnSquircle({int size = 64}) {
  final buf = _makeSquirclePlated(size: size, symbolHalf: 0);
  for (var y = 26; y < 38; y++) {
    for (var x = 10; x < 54; x++) {
      _setPx(buf, size, x, y, 240, 240, 244, 255);
    }
  }
  return buf;
}

/// Draws a full-frame square icon (all corners opaque) with centred symbol.
Uint8List _makeFullFrameSquare({int size = 64}) {
  final buf = _rgbaCanvas(size);
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      _setPx(buf, size, x, y, 28, 28, 32, 255);
    }
  }
  for (var y = 16; y < 48; y++) {
    for (var x = 16; x < 48; x++) {
      _setPx(buf, size, x, y, 215, 25, 33, 255);
    }
  }
  return buf;
}

/// Draws a transparent-background free symbol (no plate).
Uint8List _makeTransparentSymbol({
  int size = 64,
  int halfW = 16,
  int halfH = 16,
  int r = 215,
  int g = 25,
  int b = 33,
}) {
  final buf = _rgbaCanvas(size);
  final cx = size ~/ 2;
  final cy = size ~/ 2;
  for (var y = cy - halfH; y < cy + halfH; y++) {
    for (var x = cx - halfW; x < cx + halfW; x++) {
      // Diamond/emblem shape with transparent corners and surroundings
      final nx = (x - cx).abs() / math.max(1, halfW);
      final ny = (y - cy).abs() / math.max(1, halfH);
      if (nx + ny <= 1.15) {
        _setPx(buf, size, x, y, r, g, b, 255);
      }
    }
  }
  return buf;
}

/// Minimal pure-Dart PNG encoder for RGBA buffers (used for widget previews & real files).
Uint8List _encodeRgbaPng(Uint8List rgba, int width, int height) {
  final raw = BytesBuilder(copy: false);
  for (var y = 0; y < height; y++) {
    raw.addByte(0); // filter type 0 (None)
    raw.add(rgba.sublist(y * width * 4, (y + 1) * width * 4));
  }
  final compressed = Uint8List.fromList(ZLibCodec().encode(raw.toBytes()));

  int crc32(List<int> data) {
    var c = 0xffffffff;
    for (final b in data) {
      c ^= b;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      }
    }
    return c ^ 0xffffffff;
  }

  Uint8List u32be(int v) =>
      Uint8List.fromList([(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff]);

  Uint8List chunk(String type, List<int> data) {
    final t = ascii.encode(type);
    final body = Uint8List.fromList([...t, ...data]);
    return Uint8List.fromList([...u32be(data.length), ...body, ...u32be(crc32(body))]);
  }

  final ihdr = Uint8List.fromList([
    ...u32be(width),
    ...u32be(height),
    8, // bit depth
    6, // colour type RGBA
    0, // compression
    0, // filter
    0, // interlace
  ]);
  return Uint8List.fromList([
    137, 80, 78, 71, 13, 10, 26, 10,
    ...chunk('IHDR', ihdr),
    ...chunk('IDAT', compressed),
    ...chunk('IEND', const []),
  ]);
}

/// Fast deterministic RGBA decoder for tests keyed by encoded PNG bytes.
Map<int, Uint8List> _pngToRgbaRegistry = {};

Uint8List _registerPng(Uint8List rgba, {int size = 64}) {
  final png = _encodeRgbaPng(rgba, size, size);
  _pngToRgbaRegistry[_bytesKey(png)] = rgba;
  return png;
}

int _bytesKey(Uint8List bytes) {
  var h = 0x811c9dc5;
  for (final b in bytes) {
    h = ((h ^ b) * 0x01000193) & 0xffffffff;
  }
  return (bytes.length << 32) ^ h;
}

Future<({Uint8List rgba, int width, int height})> _testDecoder(Uint8List png) async {
  final rgba = _pngToRgbaRegistry[_bytesKey(png)];
  if (rgba == null) {
    return consistencyDecodeRgba(png);
  }
  final side = math.sqrt(rgba.length / 4).round();
  return (rgba: rgba, width: side, height: side);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmp;
  final controllers = <PackBuilderController>[];

  PackBuilderController makeController() {
    final c = PackBuilderController();
    c.sanitizeDrawableNameOverride = sanitizeDrawableKey;
    c.setMatchCacheFileOverride = (_) async {};
    c.consistencyDecoderOverride = _testDecoder;
    c.matchIconsOverride = ({required originals, required generated}) async => [
      for (final o in originals)
        () {
          final m = generated.where((g) => g.package == o.package).firstOrNull;
          return MatchOutput(
            original: o.id,
            generated: m?.id,
            state: m == null ? MatchState.missing : MatchState.confident,
            reason: m == null ? '' : 'package',
            score: m == null ? 0.0 : 1.0,
            text: m == null ? 0.0 : 1.0,
            visual: 0.0,
          );
        }(),
    ];
    controllers.add(c);
    return c;
  }

  setUp(() async {
    controllers.clear();
    _pngToRgbaRegistry = {};
    tmp = await Directory.systemTemp.createTemp('nstudio_phase3_');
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
    final seg = SegmentSettings(
      mode: SegMode.auto,
      tolerance: 0.10,
      removeHoles: true,
      refineEdges: true,
    );
    AppState.I.defaultSegment = seg;
    AppState.I.segment = seg;
    AppState.I.packSegment = seg;
    AppState.I.packCorrections = {};
    AppState.I.packFingerprints = {};
    AppState.I.packConsistencyIgnored = {};
    AppState.I.consistencyManualEnabled = true;
    AppState.I.consistencyAfterImportEnabled = true;
    AppState.I.consistencyPeriodicEnabled = false;
    AppState.I.consistencyPeriodicHours = 24;
    AppState.I.consistencyLastCheckMs = 0;
    AppState.I.consistencyLastFingerprint = '';
    AppState.I.appearance.light = false;
    PackStore.I = JsonPackStore(path: p.join(AppPaths.I.root.path, 'pack_builder.json'));
  });

  tearDown(() async {
    Toasts.dismiss();
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    for (final c in controllers) {
      try {
        await c.flushPersist();
      } catch (_) {}
      c.dispose();
    }
    controllers.clear();
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (await tmp.exists()) {
      for (var attempt = 0; attempt < 4; attempt++) {
        try {
          await tmp.delete(recursive: true);
          break;
        } on PathAccessException {
          if (attempt == 3) break;
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    }
  });

  group('Relative consistency detection & thresholds', () {
    test('Consistent all-plated set (including wide wordmark) produces zero false positives', () {
      final entries = [
        for (var i = 0; i < 7; i++)
          (
            key: 'pkg:com.app.$i',
            signature: '100:$i',
            metrics: computeIconConsistencyMetrics(_makeSquirclePlated(), 64, 64),
          ),
        (
          key: 'pkg:com.app.wordmark',
          signature: '100:wm',
          metrics: computeIconConsistencyMetrics(_makeWordmarkOnSquircle(), 64, 64),
        ),
      ];
      final report = evaluateSetConsistency(entries: entries);
      expect(report.insufficientIcons, isFalse);
      expect(report.profile?.dominantHasPlate, isTrue);
      expect(report.profile?.dominantSilhouette, SilhouetteType.squircle);
      expect(report.anomalies, isEmpty);
    });

    test('Consistent all-transparent set produces zero false positives', () {
      final entries = [
        for (var i = 0; i < 8; i++)
          (
            key: 'pkg:com.trans.$i',
            signature: '100:$i',
            metrics: computeIconConsistencyMetrics(_makeTransparentSymbol(), 64, 64),
          ),
      ];
      final report = evaluateSetConsistency(entries: entries);
      expect(report.insufficientIcons, isFalse);
      expect(report.profile?.dominantHasPlate, isFalse);
      expect(report.anomalies, isEmpty);
    });

    test('Flags 1-2 transparent icons in a predominantly plated set', () {
      final entries = [
        for (var i = 0; i < 8; i++)
          (
            key: 'pkg:com.plated.$i',
            signature: '100:$i',
            metrics: computeIconConsistencyMetrics(_makeSquirclePlated(), 64, 64),
          ),
        (
          key: 'pkg:com.outlier.a',
          signature: '100:oa',
          metrics: computeIconConsistencyMetrics(_makeTransparentSymbol(), 64, 64),
        ),
        (
          key: 'pkg:com.outlier.b',
          signature: '100:ob',
          metrics: computeIconConsistencyMetrics(_makeTransparentSymbol(halfW: 14, halfH: 14), 64, 64),
        ),
      ];
      final report = evaluateSetConsistency(entries: entries);
      expect(report.anomalies, hasLength(2));
      expect(
        report.anomalies.map((a) => a.key),
        unorderedEquals(['pkg:com.outlier.a', 'pkg:com.outlier.b']),
      );
      for (final a in report.anomalies) {
        expect(a.kind, ConsistencyAnomalyKind.missingBackground);
        expect(a.suggestedFix, ConsistencyFixKind.applyPackStyle);
      }
    });

    test('Flags filled-background icon in a predominantly transparent set', () {
      final entries = [
        for (var i = 0; i < 8; i++)
          (
            key: 'pkg:com.trans.$i',
            signature: '100:$i',
            metrics: computeIconConsistencyMetrics(_makeTransparentSymbol(), 64, 64),
          ),
        (
          key: 'pkg:com.plated.one',
          signature: '100:p1',
          metrics: computeIconConsistencyMetrics(_makeSquirclePlated(), 64, 64),
        ),
      ];
      final report = evaluateSetConsistency(entries: entries);
      expect(report.anomalies, hasLength(1));
      expect(report.anomalies.single.key, 'pkg:com.plated.one');
      expect(report.anomalies.single.kind, ConsistencyAnomalyKind.unexpectedBackground);
      expect(report.anomalies.single.suggestedFix, ConsistencyFixKind.applyPackStyle);
    });

    test('Flags opacity, scale/padding and shape outliers accurately', () {
      // 1) Opacity outlier
      final opacityReport = evaluateSetConsistency(entries: [
        for (var i = 0; i < 7; i++)
          (
            key: 'pkg:com.op.$i',
            signature: '1:$i',
            metrics: computeIconConsistencyMetrics(_makeSquirclePlated(plateAlpha: 255), 64, 64),
          ),
        (
          key: 'pkg:com.op.low',
          signature: '1:low',
          metrics: computeIconConsistencyMetrics(_makeSquirclePlated(plateAlpha: 100), 64, 64),
        ),
      ]);
      expect(opacityReport.anomalies.map((a) => a.key), ['pkg:com.op.low']);
      expect(opacityReport.anomalies.single.kind, ConsistencyAnomalyKind.plateOpacityMismatch);

      // 2) Scale / padding outlier (tiny off-centre glyph)
      final scaleReport = evaluateSetConsistency(entries: [
        for (var i = 0; i < 7; i++)
          (
            key: 'pkg:com.sc.$i',
            signature: '2:$i',
            metrics: computeIconConsistencyMetrics(_makeSquirclePlated(symbolHalf: 17), 64, 64),
          ),
        (
          key: 'pkg:com.sc.tiny',
          signature: '2:tiny',
          metrics: computeIconConsistencyMetrics(_makeSquirclePlated(symbolHalf: 5, dx: 11, dy: -9), 64, 64),
        ),
      ]);
      expect(scaleReport.anomalies.map((a) => a.key), ['pkg:com.sc.tiny']);
      expect(scaleReport.anomalies.single.kind, ConsistencyAnomalyKind.scaleOrPaddingMismatch);
      expect(scaleReport.anomalies.single.suggestedFix, ConsistencyFixKind.reframeSubject);

      // 3) Shape / border outlier (full-frame square in squircle set)
      final shapeReport = evaluateSetConsistency(entries: [
        for (var i = 0; i < 7; i++)
          (
            key: 'pkg:com.sh.$i',
            signature: '3:$i',
            metrics: computeIconConsistencyMetrics(_makeSquirclePlated(), 64, 64),
          ),
        (
          key: 'pkg:com.sh.full',
          signature: '3:full',
          metrics: computeIconConsistencyMetrics(_makeFullFrameSquare(), 64, 64),
        ),
      ]);
      expect(shapeReport.anomalies.map((a) => a.key), ['pkg:com.sh.full']);
      expect(shapeReport.anomalies.single.kind, ConsistencyAnomalyKind.shapeMismatch);
      expect(shapeReport.anomalies.single.suggestedFix, ConsistencyFixKind.matchPlateShape);
    });

    test('Requires at least 5 icons before flagging anything', () {
      final entries = [
        for (var i = 0; i < 3; i++)
          (
            key: 'pkg:com.p.$i',
            signature: '1:$i',
            metrics: computeIconConsistencyMetrics(_makeSquirclePlated(), 64, 64),
          ),
        (
          key: 'pkg:com.t.0',
          signature: '1:t',
          metrics: computeIconConsistencyMetrics(_makeTransparentSymbol(), 64, 64),
        ),
      ];
      final report = evaluateSetConsistency(entries: entries);
      expect(report.insufficientIcons, isTrue);
      expect(report.anomalies, isEmpty);
    });
  });

  group('Cache, ignore persistence, protection, undo & periodic trigger', () {
    test('Incremental cache avoids re-decoding unchanged files and refreshes modified ones', () async {
      final cachePath = p.join(tmp.path, 'cache.json');
      final cache = ConsistencyMetricCache(cachePath);
      final platedPng = _registerPng(_makeSquirclePlated());
      final transPng = _registerPng(_makeTransparentSymbol());

      final files = <File>[];
      for (var i = 0; i < 6; i++) {
        final f = File(p.join(tmp.path, 'icon_$i.png'))
          ..writeAsBytesSync(i < 5 ? platedPng : transPng);
        files.add(f);
      }

      List<ConsistencyScanItem> makeItems() => [
        for (var i = 0; i < files.length; i++)
          ConsistencyScanItem(key: 'pkg:com.cache.$i', path: files[i].path),
      ];

      final r1 = await scanSetConsistency(
        items: makeItems(),
        cache: cache,
        decoderOverride: _testDecoder,
      );
      expect(r1.decodedCount, 6);
      expect(r1.cacheHits, 0);
      expect(r1.anomalies, hasLength(1));

      // Warm cache on a fresh cache instance loaded from disk: 0 decodes!
      final cache2 = ConsistencyMetricCache(cachePath);
      final r2 = await scanSetConsistency(
        items: makeItems(),
        cache: cache2,
        decoderOverride: _testDecoder,
      );
      expect(r2.decodedCount, 0);
      expect(r2.cacheHits, 6);
      expect(r2.anomalies, hasLength(1));

      // Modify 1 file (turn the outlier into plated): only 1 decode!
      files[5].writeAsBytesSync(platedPng);
      await files[5].setLastModified(DateTime.now().add(const Duration(seconds: 10)));
      final r3 = await scanSetConsistency(
        items: makeItems(),
        cache: cache2,
        decoderOverride: _testDecoder,
      );
      expect(r3.decodedCount, 1);
      expect(r3.cacheHits, 5);
      expect(r3.anomalies, isEmpty);
    });

    test('Ignore persists per key/kind/signature and re-evaluates only when file changes', () async {
      final c = makeController();
      final platedPng = _registerPng(_makeSquirclePlated());
      final transPng = _registerPng(_makeTransparentSymbol());

      for (var i = 0; i < 6; i++) {
        final f = File(p.join(tmp.path, 'ig_$i.png'))
          ..writeAsBytesSync(i < 5 ? platedPng : transPng);
        final o = PbIcon(id: 'app:com.ig.$i/.Main', label: 'App $i', package: 'com.ig.$i', activity: '.Main', path: f.path);
        final g = PbIcon(id: 'gen:${o.id}', label: 'App $i', package: 'com.ig.$i', activity: '.Main', file: 'ig_$i.png', path: f.path);
        c.originals.add(o);
        c.generated.add(g);
      }
      await c.match();
      final r1 = await c.scanConsistency();
      expect(r1.anomalies, hasLength(1));
      final outlier = r1.anomalies.single;

      await c.ignoreConsistencyAnomaly(outlier);
      expect(c.consistencyAnomalyCount, 0);

      // Re-scanning the same unchanged file keeps it ignored.
      final r2 = await c.scanConsistency();
      expect(r2.anomalies, isEmpty);
      expect(r2.ignoredCount, 1);

      // Changing the file invalidates the old signature and flags again if still outlier.
      final outFile = File(p.join(tmp.path, 'ig_5.png'));
      outFile.writeAsBytesSync(_registerPng(_makeTransparentSymbol(halfW: 14, halfH: 14)));
      await outFile.setLastModified(DateTime.now().add(const Duration(seconds: 15)));
      final r3 = await c.scanConsistency();
      expect(r3.anomalies, hasLength(1));
    });

    test('Apply requires confirmation for customized icons, protects applied fix and supports full Undo', () async {
      final synced = <List<String>>[];
      final c = makeController();
      c.syncCustomPackagesOverride = (pkgs) async => synced.add(List.of(pkgs));
      final platedPng = _registerPng(_makeSquirclePlated());
      final transPng = _registerPng(_makeTransparentSymbol());
      c.consistencyPreviewOverride = (row, fix) async => platedPng;

      for (var i = 0; i < 6; i++) {
        final f = File(p.join(tmp.path, 'fix_$i.png'))
          ..writeAsBytesSync(i < 5 ? platedPng : transPng);
        final o = PbIcon(id: 'app:com.fix.$i/.Main', label: 'App $i', package: 'com.fix.$i', activity: '.Main', path: f.path);
        final g = PbIcon(id: 'gen:${o.id}', label: 'App $i', package: 'com.fix.$i', activity: '.Main', file: 'fix_$i.png', path: f.path);
        c.originals.add(o);
        c.generated.add(g);
      }
      await c.match();

      // Make app 5 a user-customized icon with extra metadata (`label`, `keepWhite`).
      final row5 = c.rows.firstWhere((r) => r.original.package == 'com.fix.5');
      await c.applyEdit(row5, transPng);
      AppState.I.packCorrections[row5.original.key]!['label'] = 'Muse Custom';
      AppState.I.packCorrections[row5.original.key]!['keepWhite'] = true;
      final beforePath = c.custom[row5.original.key]!['path']!;

      final r1 = await c.scanConsistency();
      expect(r1.anomalies, hasLength(1));
      final anomaly = r1.anomalies.single;

      // Without explicit confirmation for customized icon -> refuses to overwrite.
      final blocked = await c.applyConsistencyFixes(
        targets: [(row5, anomaly)],
        confirmOverwriteCustomized: false,
      );
      expect(blocked, 0);
      expect(c.custom[row5.original.key]?['path'], beforePath);

      // With explicit confirmation -> applies fix, preserves customLocked & metadata!
      final applied = await c.applyConsistencyFixes(
        targets: [(row5, anomaly)],
        confirmOverwriteCustomized: true,
      );
      expect(applied, 1);
      expect(c.canUndoConsistency, isTrue);
      expect(c.consistencyAnomalyCount, 0);
      expect(c.isUserCustomized(row5), isTrue);
      expect(AppState.I.packCorrections[row5.original.key]?['customLocked'], isTrue);
      expect(AppState.I.packCorrections[row5.original.key]?['customOrigin'], 'consistency_fix');
      expect(AppState.I.packCorrections[row5.original.key]?['label'], 'Muse Custom');
      expect(AppState.I.packCorrections[row5.original.key]?['keepWhite'], isTrue);
      expect(synced.last, contains('com.fix.5'));

      // Undo rolls back file, metadata, and restores the pre-fix state cleanly.
      final undone = await c.undoLastConsistencyFix();
      expect(undone, isTrue);
      expect(c.canUndoConsistency, isFalse);
      expect(c.custom[row5.original.key]?['path'], beforePath);
      expect(AppState.I.packCorrections[row5.original.key]?['customOrigin'], 'edit');
      expect(AppState.I.packCorrections[row5.original.key]?['label'], 'Muse Custom');
      expect(c.consistencyAnomalyCount, 1);
    });

    test('Settings defaults, JSON migration and non-destructive periodic cadence', () async {
      // 1) Defaults & safe JSON migration of missing keys
      final freshState = AppState.I;
      expect(freshState.consistencyManualEnabled, isTrue);
      expect(freshState.consistencyAfterImportEnabled, isTrue);
      expect(freshState.consistencyPeriodicEnabled, isFalse);
      expect(freshState.consistencyPeriodicHours, 24);

      final json = freshState.toJson();
      expect(json['consistencyManualEnabled'], isTrue);
      expect(json['consistencyAfterImportEnabled'], isTrue);
      expect(json['consistencyPeriodicEnabled'], isFalse);
      expect(json['consistencyPeriodicHours'], 24);

      // 2) Periodic trigger respects OFF default, cadence and set-fingerprint guard
      var fakeNow = DateTime(2026, 12, 20, 12, 0);
      final c = makeController();
      c.clockOverride = () => fakeNow;
      final platedPng = _registerPng(_makeSquirclePlated());
      final transPng = _registerPng(_makeTransparentSymbol());
      for (var i = 0; i < 6; i++) {
        final f = File(p.join(tmp.path, 'per_$i.png'))
          ..writeAsBytesSync(i < 5 ? platedPng : transPng);
        final o = PbIcon(id: 'app:com.per.$i/.Main', label: 'P $i', package: 'com.per.$i', activity: '.Main', path: f.path);
        final g = PbIcon(id: 'gen:${o.id}', label: 'P $i', package: 'com.per.$i', activity: '.Main', file: 'per_$i.png', path: f.path);
        c.originals.add(o);
        c.generated.add(g);
      }
      await c.match();
      final bytesBefore = File(p.join(tmp.path, 'per_5.png')).readAsBytesSync();

      // OFF by default -> does nothing
      expect(await c.maybeRunPeriodicConsistencyCheck(), isNull);

      // Turn ON with 24h cadence -> runs once and flags outlier without modifying files
      AppState.I.consistencyPeriodicEnabled = true;
      AppState.I.consistencyPeriodicHours = 24;
      final r1 = await c.maybeRunPeriodicConsistencyCheck();
      expect(r1, isNotNull);
      expect(r1!.anomalies, hasLength(1));
      expect(File(p.join(tmp.path, 'per_5.png')).readAsBytesSync(), bytesBefore);

      // 12 hours later (< 24h) -> skipped
      fakeNow = fakeNow.add(const Duration(hours: 12));
      expect(await c.maybeRunPeriodicConsistencyCheck(), isNull);

      // 25 hours later, set unchanged -> skipped without re-decoding
      fakeNow = fakeNow.add(const Duration(hours: 13));
      expect(await c.maybeRunPeriodicConsistencyCheck(), isNull);

      // Modify a file and advance 25h -> runs again and flags non-destructively
      final f5 = File(p.join(tmp.path, 'per_5.png'));
      f5.writeAsBytesSync(_registerPng(_makeTransparentSymbol(halfW: 13, halfH: 13)));
      await f5.setLastModified(fakeNow.add(const Duration(minutes: 5)));
      fakeNow = fakeNow.add(const Duration(hours: 25));
      final r2 = await c.maybeRunPeriodicConsistencyCheck();
      expect(r2, isNotNull);
      expect(r2!.anomalies, hasLength(1));
    });
  });

  group('UI widgets & Nothing OS visual proof', () {
    Future<void> loadRealFontsIfCapturing() async {
      final dir = Platform.environment['PHASE3_UI_SHOTS'];
      if (dir == null || dir.isEmpty) return;
      Future<void> loadFile(String family, String path) async {
        final f = File(path);
        if (!f.existsSync()) return;
        final bytes = f.readAsBytesSync();
        final loader = FontLoader(family)
          ..addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
      }

      await loadFile('Inter', 'assets/fonts/Inter-Variable.ttf');
      await loadFile('Roboto', 'assets/fonts/Inter-Variable.ttf');
      await loadFile('Ahem', 'assets/fonts/Inter-Variable.ttf');
      await loadFile('FlutterTest', 'assets/fonts/Inter-Variable.ttf');
      await loadFile('InstrumentSerif', 'assets/fonts/InstrumentSerif-Regular.ttf');
      await loadFile('Doto', 'assets/fonts/Doto-Variable.ttf');
      // MaterialIcons from the active Flutter SDK cache (resolved from flutter_tester/dart binary)
      Directory cur = File(Platform.resolvedExecutable).parent;
      for (var i = 0; i < 6; i++) {
        final candidate = p.join(cur.path, 'material_fonts', 'MaterialIcons-Regular.otf');
        if (File(candidate).existsSync()) {
          await loadFile('MaterialIcons', candidate);
          break;
        }
        final candidate2 = p.join(cur.path, 'artifacts', 'material_fonts', 'MaterialIcons-Regular.otf');
        if (File(candidate2).existsSync()) {
          await loadFile('MaterialIcons', candidate2);
          break;
        }
        cur = cur.parent;
      }
    }

    Future<void> maybeSaveScreenshot(
      WidgetTester tester,
      GlobalKey repaintKey,
      String fileName,
    ) async {
      final dir = Platform.environment['PHASE3_UI_SHOTS'];
      if (dir == null || dir.isEmpty) return;
      await tester.runAsync(() async {
        final boundary =
            repaintKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
        final img = await boundary.toImage(pixelRatio: 2.0);
        try {
          final bd = await img.toByteData(format: ui.ImageByteFormat.png);
          final out = File(p.join(dir, fileName));
          await out.parent.create(recursive: true);
          await out.writeAsBytes(bd!.buffer.asUint8List(), flush: true);
        } finally {
          img.dispose();
        }
      });
    }

    ThemeData testTheme() {
      final base = buildTheme(AppState.I.appearance);
      const inter = TextStyle(fontFamily: 'Inter');
      return base.copyWith(
        textTheme: base.textTheme.apply(fontFamily: 'Inter'),
        filledButtonTheme: FilledButtonThemeData(
          style: base.filledButtonTheme.style?.copyWith(
            textStyle: WidgetStatePropertyAll(
              (base.textTheme.labelLarge ?? inter).copyWith(fontFamily: 'Inter'),
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: base.outlinedButtonTheme.style?.copyWith(
            textStyle: WidgetStatePropertyAll(
              (base.textTheme.labelLarge ?? inter).copyWith(fontFamily: 'Inter'),
            ),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: base.textButtonTheme.style?.copyWith(
            textStyle: WidgetStatePropertyAll(
              (base.textTheme.labelLarge ?? inter).copyWith(fontFamily: 'Inter'),
            ),
          ),
        ),
      );
    }

    testWidgets('PackConsistencyBanner & PackConsistencySheet render Nothing OS UI and handle apply/ignore/undo', (tester) async {
      await tester.runAsync(loadRealFontsIfCapturing);
      tester.view.physicalSize = const Size(412, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final c = makeController();
      final platedPng = _registerPng(_makeSquirclePlated());
      final transPng = _registerPng(_makeTransparentSymbol());
      final fullSqPng = _registerPng(_makeFullFrameSquare());
      c.consistencyPreviewOverride = (row, fix) async => platedPng;

      await tester.runAsync(() async {
        for (var i = 0; i < 8; i++) {
          final bytes = i < 6 ? platedPng : (i == 6 ? transPng : fullSqPng);
          final label = i == 6 ? 'Muse' : (i == 7 ? 'Notes' : 'App $i');
          final f = File(p.join(tmp.path, 'ui_$i.png'))..writeAsBytesSync(bytes);
          final o = PbIcon(id: 'app:com.ui.$i/.Main', label: label, package: 'com.ui.$i', activity: '.Main', path: f.path, bytes: bytes);
          final g = PbIcon(id: 'gen:${o.id}', label: label, package: 'com.ui.$i', activity: '.Main', file: 'ui_$i.png', path: f.path, bytes: bytes);
          c.originals.add(o);
          c.generated.add(g);
        }
        await c.match();
        // Protect app 7 as customized so the badge + confirmation path are visible.
        final row7 = c.rows.firstWhere((r) => r.original.package == 'com.ui.7');
        await c.applyEdit(row7, fullSqPng);
        c.generatedById(row7.generatedId)?.bytes = fullSqPng;
        await c.scanConsistency();
      });
      expect(c.consistencyAnomalyCount, 2);

      // 1) Capture Banner + Filter chip on AMOLED dark background
      final bannerKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: testTheme(),
          home: RepaintBoundary(
            key: bannerKey,
            child: Scaffold(
              backgroundColor: AppTokens.dark.page,
              body: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(AppSpace.lg),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        spacing: AppSpace.xs,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpace.md,
                              vertical: AppSpace.sm,
                            ),
                            decoration: BoxDecoration(
                              color: AppTokens.dark.card,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: AppTokens.dark.text3.withValues(alpha: 0.14),
                              ),
                            ),
                            child: Text(
                              'Tutte · 8',
                              style: TextStyle(
                                fontSize: AppType.label,
                                fontWeight: FontWeight.w600,
                                color: AppTokens.dark.text2,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpace.md,
                              vertical: AppSpace.sm,
                            ),
                            decoration: BoxDecoration(
                              color: AppTokens.dark.on,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              S.consChipFiltro(c.consistencyAnomalyCount),
                              style: TextStyle(
                                fontSize: AppType.label,
                                fontWeight: FontWeight.w600,
                                color: AppTokens.dark.onOn,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpace.md),
                      PackConsistencyBanner(
                        count: c.consistencyAnomalyCount,
                        canUndo: false,
                        busy: false,
                        onReview: () {},
                        onUndo: () {},
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Incoerenti · 2'), findsOneWidget);
      expect(find.text('2 icone diverse dal resto del set'), findsOneWidget);
      await maybeSaveScreenshot(tester, bannerKey, 'phase3_ui_banner.png');

      // 2) Render & capture PackConsistencySheet with previews and actions
      final sheetKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: testTheme(),
          home: RepaintBoundary(
            key: sheetKey,
            child: Scaffold(
              backgroundColor: AppTokens.dark.page,
              body: SafeArea(
                child: PackConsistencySheet(
                  controller: c,
                  onOpenEditor: (_) async {},
                  previewDark: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();

      expect(find.text('Coerenza visiva (2)'), findsOneWidget);
      expect(find.text('Muse'), findsOneWidget);
      expect(find.text('Notes'), findsOneWidget);
      expect(find.text(S.consMotivoSfondoAssente), findsOneWidget);
      expect(find.text(S.consMotivoForma), findsOneWidget);
      expect(find.text(S.consProtettaBadge), findsOneWidget);
      await maybeSaveScreenshot(tester, sheetKey, 'phase3_ui_review_sheet.png');

      // Tap Ignore on Muse -> removes Muse from list immediately
      await tester.tap(find.byKey(const ValueKey('cons-ignore-pkg:com.ui.6')));
      await tester.pumpAndSettle();
      expect(find.text('Coerenza visiva (1)'), findsOneWidget);
      expect(find.text('Muse'), findsNothing);

      // No per-card red Apply button; select protected Notes and tap bottom primary Apply
      expect(find.byKey(const ValueKey('cons-apply-pkg:com.ui.7')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('cons-check-pkg:com.ui.7')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cons-apply-selected')));
      await tester.pumpAndSettle();
      expect(find.text(S.consConfermaCustomTitolo), findsOneWidget);
      // Dismiss dialog cleanly and allow debounced persist to settle before tearDown
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(S.annulla),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    });

    testWidgets('Settings Pack page exposes all 3 consistency toggles and periodic cadence picker', (tester) async {
      await tester.runAsync(loadRealFontsIfCapturing);
      tester.view.physicalSize = const Size(412, 920);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final shotKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: testTheme(),
          home: RepaintBoundary(
            key: shotKey,
            child: Scaffold(
              backgroundColor: AppTokens.dark.page,
              body: const SafeArea(
                child: SettingsScreen(initial: SettingsCat.pack),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final scroll = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings-consistency-periodic')),
        200,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();

      expect(find.text(S.consSezione), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-consistency-manual')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-consistency-post-import')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-consistency-periodic')), findsOneWidget);
      // Periodic cadence picker hidden while periodic is OFF (default)
      expect(find.byKey(const ValueKey('settings-consistency-interval')), findsNothing);

      // Enable periodic -> cadence picker (12h / 24h / 7d) appears
      await tester.tap(find.byKey(const ValueKey('settings-consistency-periodic')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('settings-consistency-interval')),
        120,
        scrollable: scroll,
      );
      await tester.pumpAndSettle();

      expect(AppState.I.consistencyPeriodicEnabled, isTrue);
      expect(find.byKey(const ValueKey('settings-consistency-interval')), findsOneWidget);
      expect(find.text(S.consOre12), findsOneWidget);
      expect(find.text(S.consOre24), findsOneWidget);
      expect(find.text(S.consGiorni7), findsOneWidget);
      await maybeSaveScreenshot(tester, shotKey, 'phase3_ui_settings.png');
    });

    testWidgets('Phase 1 UX: Protected section, negligible proposal filter, numeric deltas, neutral borders & zoom', (tester) async {
      await tester.runAsync(loadRealFontsIfCapturing);
      tester.view.physicalSize = const Size(412, 1140);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final c = makeController();
      final standardRgba = _makeSquirclePlated(symbolHalf: 17);
      final steamBadRgba = _makeSquirclePlated(symbolHalf: 26, dx: -3);
      final shizukuBadRgba = _makeSquirclePlated(symbolHalf: 25, dx: 0);
      final fbTransRgba = _makeTransparentSymbol();

      final standardPng = _registerPng(standardRgba);
      final steamBadPng = _registerPng(steamBadRgba);
      final shizukuBadPng = _registerPng(shizukuBadRgba);
      final fbTransPng = _registerPng(fbTransRgba);

      // Steam gets a real fix (back to standard); Shizuku gets an identical
      // output (negligible delta); Facebook gets a real plated fix.
      c.consistencyPreviewOverride = (row, fix) async {
        if (row.original.package == 'moe.shizuku.privileged.api') {
          return shizukuBadPng;
        }
        return standardPng;
      };

      final items = <(String, String, Uint8List, bool)>[
        for (var i = 0; i < 6; i++)
          ('com.std.$i', 'App $i', standardPng, false),
        ('com.valvesoftware.android.steam.community', 'Steam', steamBadPng, false),
        ('moe.shizuku.privileged.api', 'Shizuku', shizukuBadPng, false),
        ('com.facebook.katana', 'Facebook', fbTransPng, true),
      ];

      await tester.runAsync(() async {
        for (var i = 0; i < items.length; i++) {
          final (pkg, label, png, _) = items[i];
          final f = File(p.join(tmp.path, 'f1_$i.png'))..writeAsBytesSync(png);
          final orig = PbIcon(
            id: 'app:$pkg/.Main',
            label: label,
            package: pkg,
            activity: '.Main',
            path: f.path,
            bytes: png,
          );
          final gen = PbIcon(
            id: 'gen:${orig.id}',
            label: label,
            package: pkg,
            activity: '.Main',
            file: 'f1_$i.png',
            path: f.path,
            bytes: png,
          );
          c.originals.add(orig);
          c.generated.add(gen);
        }
        await c.match();
        final fbRow = c.rows.firstWhere(
          (r) => r.original.package == 'com.facebook.katana',
        );
        await c.applyEdit(fbRow, fbTransPng);
        c.generatedById(fbRow.generatedId)?.bytes = fbTransPng;
        await c.scanConsistency();
      });

      expect(c.consistencyAnomalyCount, 3);

      final shotKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: testTheme(),
          home: RepaintBoundary(
            key: shotKey,
            child: Scaffold(
              backgroundColor: AppTokens.dark.page,
              body: SafeArea(
                child: PackConsistencySheet(
                  controller: c,
                  onOpenEditor: (_) async {},
                  previewDark: true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();

      // Wait for async proposal previews to resolve and move negligible items
      // into the collapsed Solo info section.
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pumpAndSettle();

      // Backdrop switcher present (Scacchiera / Sfondo scuro / Sfondo chiaro)
      expect(find.byKey(const ValueKey('cons-backdrop-seg')), findsOneWidget);

      // Separate sections rendered: Standard (Steam) vs Protected (Facebook)
      // plus collapsed Solo info (Shizuku negligible delta).
      expect(find.byKey(const ValueKey('cons-section-standard')), findsOneWidget);
      expect(find.byKey(const ValueKey('cons-section-protected')), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -240));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('cons-section-solo-info')), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, 240));
      await tester.pumpAndSettle();

      // Nothing is pre-selected by default
      expect(find.text(S.consApplica), findsWidgets);

      // Numeric deltas rendered on Steam (scale % -> % and plate opacity)
      final steamDeltaText = tester
          .widget<Text>(
            find.byKey(
              const ValueKey('cons-delta-pkg:com.valvesoftware.android.steam.community'),
            ),
          )
          .data!;
      expect(steamDeltaText, contains('% →'));

      // Shizuku has negligible delta: hidden inside collapsed Solo info by default
      expect(
        find.byKey(const ValueKey('cons-item-pkg:moe.shizuku.privileged.api')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('cons-apply-pkg:moe.shizuku.privileged.api')),
        findsNothing,
      );

      // Borderless tonal card (zero dark card borders)
      final steamCard = tester.widget<Container>(
        find.byKey(
          const ValueKey('cons-item-pkg:com.valvesoftware.android.steam.community'),
        ),
      );
      final steamDeco = steamCard.decoration! as BoxDecoration;
      expect(steamDeco.border, isNull);

      // Ignore label is short & complete ("Ignora") on the 2 actionable cards
      expect(find.text(S.consIgnoraBreve), findsNWidgets(2));

      // Expanding Solo info shows Shizuku without checkbox or Apply button
      await tester.drag(find.byType(ListView), const Offset(0, -320));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cons-toggle-solo-info')));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -240));
      await tester.pumpAndSettle();
      final shizukuDeltaText = tester
          .widget<Text>(
            find.byKey(const ValueKey('cons-delta-pkg:moe.shizuku.privileged.api')),
          )
          .data!;
      expect(shizukuDeltaText, contains(S.consDiffTrascurabile));
      expect(
        find.byKey(const ValueKey('cons-check-pkg:moe.shizuku.privileged.api')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('cons-apply-pkg:moe.shizuku.privileged.api')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('cons-ignore-pkg:moe.shizuku.privileged.api')),
        findsOneWidget,
      );

      // Collapse Solo info back before screenshot & Select All check
      await tester.tap(find.byKey(const ValueKey('cons-toggle-solo-info')));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, 480));
      await tester.pumpAndSettle();

      // "Seleziona standard" selects ONLY Steam (skips negligible Shizuku & protected Facebook)
      await tester.tap(find.byKey(const ValueKey('cons-select-all')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();
      expect(find.text(S.consApplicaN(1)), findsOneWidget);

      await maybeSaveScreenshot(tester, shotKey, 'phase5_f1_consistency_sheet.png');

      // Manually ticking protected Facebook explains protected inclusion in Apply label
      await tester.drag(find.byType(ListView), const Offset(0, -320));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(const ValueKey('cons-check-pkg:com.facebook.katana')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('cons-check-pkg:com.facebook.katana')));
      await tester.pumpAndSettle();
      expect(find.text(S.consApplicaConProtette(1, 1)), findsOneWidget);

      // Tapping preview opens zoom comparison dialog with pixel diff & guide toggle
      await tester.drag(find.byType(ListView), const Offset(0, 320));
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.byKey(
          const ValueKey('cons-zoom-pkg:com.valvesoftware.android.steam.community'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(
          const ValueKey('cons-zoom-pkg:com.valvesoftware.android.steam.community'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining(S.consZoomTitolo), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(S.chiudi),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    });
  });

  group('Disk-persisted consistency Undo (Phase 4B)', () {
    Future<PackBuilderController> seedSet(
      List<Uint8List> pngs,
      List<List<String>> syncedLog,
      Uint8List previewPng,
    ) async {
      final c = makeController();
      c.syncCustomPackagesOverride = (pkgs) async => syncedLog.add(List.of(pkgs));
      c.consistencyPreviewOverride = (row, fix) async => previewPng;
      for (var i = 0; i < pngs.length; i++) {
        final f = File(p.join(tmp.path, 'disk_${DateTime.now().microsecondsSinceEpoch}_$i.png'))
          ..writeAsBytesSync(pngs[i]);
        final o = PbIcon(
          id: 'app:com.disk.$i/.Main',
          label: 'Disk $i',
          package: 'com.disk.$i',
          activity: '.Main',
          path: f.path,
        );
        final g = PbIcon(
          id: 'gen:${o.id}',
          label: 'Disk $i',
          package: 'com.disk.$i',
          activity: '.Main',
          file: p.basename(f.path),
          path: f.path,
        );
        c.originals.add(o);
        c.generated.add(g);
      }
      await c.match();
      return c;
    }

    test('Undo survives simulated app close and reopen, restoring PNG, metadata and native customPackages', () async {
      final synced = <List<String>>[];
      final platedPng = _registerPng(_makeSquirclePlated());
      final transPng = _registerPng(_makeTransparentSymbol());

      final c1 = await seedSet(
        [platedPng, platedPng, platedPng, platedPng, platedPng, transPng],
        synced,
        platedPng,
      );
      final row5 = c1.rows.firstWhere((r) => r.original.package == 'com.disk.5');
      await c1.applyEdit(row5, transPng);
      AppState.I.packCorrections[row5.original.key]!['label'] = 'Before Restart';
      final origCustomPath = c1.custom[row5.original.key]!['path']!;

      final r1 = await c1.scanConsistency();
      expect(r1.anomalies, hasLength(1));

      final applied = await c1.applyConsistencyFixes(
        targets: [(row5, r1.anomalies.single)],
        confirmOverwriteCustomized: true,
      );
      expect(applied, 1);
      final fixedCustomPath = c1.custom[row5.original.key]!['path']!;
      expect(File(c1.consistencyUndoFilePath).existsSync(), isTrue);
      expect(Directory(c1.consistencyUndoBackupDir).existsSync(), isTrue);
      expect(File(fixedCustomPath).readAsBytesSync(), platedPng);

      // Simulate app restart: dispose c1 and boot a brand-new controller from disk
      final savedOriginals = [for (final o in c1.originals) o];
      await c1.flushPersist();
      c1.dispose();
      controllers.remove(c1);

      final c2 = makeController();
      c2.syncCustomPackagesOverride = (pkgs) async => synced.add(List.of(pkgs));
      expect(c2.canUndoConsistency, isTrue);
      expect(c2.lastConsistencyUndoCount, 1);
      c2.originals.addAll(savedOriginals);
      await c2.match();

      final undone = await c2.undoLastConsistencyFix();
      expect(undone, isTrue);
      expect(c2.canUndoConsistency, isFalse);
      expect(File(c2.consistencyUndoFilePath).existsSync(), isFalse);
      expect(Directory(c2.consistencyUndoBackupDir).existsSync(), isFalse);
      expect(File(origCustomPath).readAsBytesSync(), transPng);
      expect(c2.custom[row5.original.key]?['path'], origCustomPath);
      expect(AppState.I.packCorrections[row5.original.key]?['customLocked'], isTrue);
      expect(AppState.I.packCorrections[row5.original.key]?['customOrigin'], 'edit');
      expect(AppState.I.packCorrections[row5.original.key]?['label'], 'Before Restart');
      final restoredRow = c2.rows.firstWhere((r) => r.original.package == 'com.disk.5');
      expect(restoredRow.custom, isTrue);
      expect(restoredRow.customLocked, isTrue);
      expect(synced.last, contains('com.disk.5'));
    });

    test('Multi-icon Undo batch survives restart and restores both plain and customized icons', () async {
      final synced = <List<String>>[];
      final platedPng = _registerPng(_makeSquirclePlated());
      final transPng = _registerPng(_makeTransparentSymbol());
      final fullSqPng = _registerPng(_makeFullFrameSquare());

      final c1 = await seedSet(
        [platedPng, platedPng, platedPng, platedPng, platedPng, platedPng, transPng, fullSqPng],
        synced,
        platedPng,
      );
      final row6 = c1.rows.firstWhere((r) => r.original.package == 'com.disk.6'); // plain
      final row7 = c1.rows.firstWhere((r) => r.original.package == 'com.disk.7'); // customized
      await c1.applyEdit(row7, fullSqPng);
      final row7OrigPath = c1.custom[row7.original.key]!['path']!;

      final r1 = await c1.scanConsistency();
      expect(r1.anomalies, hasLength(2));
      final byKey = {for (final a in r1.anomalies) a.key: a};
      final applied = await c1.applyConsistencyFixes(
        targets: [
          (row6, byKey[row6.original.key]!),
          (row7, byKey[row7.original.key]!),
        ],
        confirmOverwriteCustomized: true,
      );
      expect(applied, 2);
      expect(synced.last, containsAll(['com.disk.6', 'com.disk.7']));

      final savedOriginals = [for (final o in c1.originals) o];
      await c1.flushPersist();
      c1.dispose();
      controllers.remove(c1);

      final c2 = makeController();
      c2.syncCustomPackagesOverride = (pkgs) async => synced.add(List.of(pkgs));
      expect(c2.canUndoConsistency, isTrue);
      expect(c2.lastConsistencyUndoCount, 2);
      c2.originals.addAll(savedOriginals);
      await c2.match();

      expect(await c2.undoLastConsistencyFix(), isTrue);
      expect(c2.canUndoConsistency, isFalse);
      // Plain icon 6 is no longer custom-locked; custom icon 7 is back to edit origin & original bytes
      final r6 = c2.rows.firstWhere((r) => r.original.package == 'com.disk.6');
      final r7 = c2.rows.firstWhere((r) => r.original.package == 'com.disk.7');
      expect(r6.custom, isFalse);
      expect(r6.customLocked, isFalse);
      expect(c2.custom.containsKey(row6.original.key), isFalse);
      expect(AppState.I.packCorrections.containsKey(row6.original.key), isFalse);
      expect(r7.custom, isTrue);
      expect(r7.customLocked, isTrue);
      expect(File(row7OrigPath).readAsBytesSync(), fullSqPng);
      expect(AppState.I.packCorrections[row7.original.key]?['customOrigin'], 'edit');
      expect(synced.last, contains('com.disk.7'));
      expect(synced.last, isNot(contains('com.disk.6')));
    });

    test('Corrupt JSON, unsupported version or missing backup PNG discards Undo safely without losing icons', () async {
      final synced = <List<String>>[];
      final platedPng = _registerPng(_makeSquirclePlated());
      final transPng = _registerPng(_makeTransparentSymbol());

      final c1 = await seedSet(
        [platedPng, platedPng, platedPng, platedPng, platedPng, transPng],
        synced,
        platedPng,
      );
      final row5 = c1.rows.firstWhere((r) => r.original.package == 'com.disk.5');
      await c1.applyEdit(row5, transPng);
      final r1 = await c1.scanConsistency();
      await c1.applyConsistencyFixes(
        targets: [(row5, r1.anomalies.single)],
        confirmOverwriteCustomized: true,
      );
      final undoFile = File(c1.consistencyUndoFilePath);
      final undoDir = Directory(c1.consistencyUndoBackupDir);
      final customPathAfterFix = c1.custom[row5.original.key]!['path']!;
      await c1.flushPersist();

      // 1) Corrupt JSON
      undoFile.writeAsStringSync('{not valid json');
      final cBadJson = makeController();
      expect(cBadJson.canUndoConsistency, isFalse);
      expect(undoFile.existsSync(), isFalse);
      expect(File(customPathAfterFix).existsSync(), isTrue);
      expect(cBadJson.custom[row5.original.key]?['path'], customPathAfterFix);

      // 2) Unsupported schema version
      undoFile.writeAsStringSync(jsonEncode({'version': 99, 'items': []}));
      final cBadVer = makeController();
      expect(cBadVer.canUndoConsistency, isFalse);
      expect(undoFile.existsSync(), isFalse);

      // 3) Valid JSON pointing to a deleted backup PNG
      undoFile.writeAsStringSync(jsonEncode({
        'version': 1,
        'items': [
          {
            'key': row5.original.key,
            'rowId': row5.original.id,
            'prevCustomEntry': {'path': customPathAfterFix},
            'backupFile': 'item_0.png',
            'prevCustom': true,
          },
        ],
      }));
      if (undoDir.existsSync()) undoDir.deleteSync(recursive: true);
      final cMissingPng = makeController();
      expect(cMissingPng.canUndoConsistency, isFalse);
      expect(undoFile.existsSync(), isFalse);
      expect(File(customPathAfterFix).existsSync(), isTrue);
    });

    test('resetPack clears persisted Undo JSON and backup directory', () async {
      final synced = <List<String>>[];
      final platedPng = _registerPng(_makeSquirclePlated());
      final transPng = _registerPng(_makeTransparentSymbol());

      final c = await seedSet(
        [platedPng, platedPng, platedPng, platedPng, platedPng, transPng],
        synced,
        platedPng,
      );
      final row5 = c.rows.firstWhere((r) => r.original.package == 'com.disk.5');
      final r1 = await c.scanConsistency();
      await c.applyConsistencyFixes(
        targets: [(row5, r1.anomalies.single)],
        confirmOverwriteCustomized: true,
      );
      expect(c.canUndoConsistency, isTrue);
      expect(File(c.consistencyUndoFilePath).existsSync(), isTrue);

      await c.resetPack();
      expect(c.canUndoConsistency, isFalse);
      expect(File(c.consistencyUndoFilePath).existsSync(), isFalse);
      expect(Directory(c.consistencyUndoBackupDir).existsSync(), isFalse);
    });

    test('A newer consistency fix overwrites the previous persisted Undo batch (max 1 active batch)', () async {
      final synced = <List<String>>[];
      final platedPng = _registerPng(_makeSquirclePlated());
      final transPng = _registerPng(_makeTransparentSymbol());
      final fullSqPng = _registerPng(_makeFullFrameSquare());

      final c = await seedSet(
        [platedPng, platedPng, platedPng, platedPng, platedPng, platedPng, transPng, fullSqPng],
        synced,
        platedPng,
      );
      final row6 = c.rows.firstWhere((r) => r.original.package == 'com.disk.6');
      final row7 = c.rows.firstWhere((r) => r.original.package == 'com.disk.7');
      final r1 = await c.scanConsistency();
      final byKey = {for (final a in r1.anomalies) a.key: a};

      // Batch 1: fix row 6
      await c.applyConsistencyFixes(targets: [(row6, byKey[row6.original.key]!)]);
      expect(c.lastConsistencyUndoCount, 1);

      // Batch 2: fix row 7 -> must replace batch 1 on disk
      await c.applyConsistencyFixes(targets: [(row7, byKey[row7.original.key]!)]);
      expect(c.lastConsistencyUndoCount, 1);

      final raw = jsonDecode(File(c.consistencyUndoFilePath).readAsStringSync()) as Map;
      final items = raw['items'] as List;
      expect(items, hasLength(1));
      expect((items.single as Map)['key'], row7.original.key);

      // Undoing rolls back only batch 2 (row 7), leaving batch 1 (row 6) applied
      expect(await c.undoLastConsistencyFix(), isTrue);
      expect(c.custom.containsKey(row6.original.key), isTrue);
      expect(c.custom.containsKey(row7.original.key), isFalse);
    });
  });

  group('Phase 1 — Consistency UX: delta metrics, negligible filter, protected section & zoom', () {
    test('ConsistencyProposalDelta marks identical/sub-threshold proposals as negligible and real shifts as visible', () {
      final curRgba = _makeSquirclePlated(symbolHalf: 24, dx: -1);
      final sameRgba = _makeSquirclePlated(symbolHalf: 24, dx: -1);
      final fixedRgba = _makeSquirclePlated(symbolHalf: 17, dx: 0);

      final mCur = computeIconConsistencyMetrics(curRgba, 64, 64);
      final mSame = computeIconConsistencyMetrics(sameRgba, 64, 64);
      final mFixed = computeIconConsistencyMetrics(fixedRgba, 64, 64);

      final negligibleDelta = ConsistencyProposalDelta(
        current: mCur,
        proposed: mSame,
        pixelDiffRatio: computeRgbaDiffRatio(curRgba, sameRgba),
      );
      expect(negligibleDelta.isVisuallyNegligible, isTrue);

      final visibleDelta = ConsistencyProposalDelta(
        current: mCur,
        proposed: mFixed,
        pixelDiffRatio: computeRgbaDiffRatio(curRgba, fixedRgba),
      );
      expect(visibleDelta.isVisuallyNegligible, isFalse);
      expect(visibleDelta.scaleDelta.abs(), greaterThan(0.10));
      expect(visibleDelta.pixelDiffRatio, greaterThan(0.05));
    });

    test('antialiasing noise alone (7% pixel diff, same scale/opacity) stays negligible', () {
      final base = computeIconConsistencyMetrics(
        _makeSquirclePlated(symbolHalf: 18, plateAlpha: 102),
        64,
        64,
      );
      final noisy = ConsistencyProposalDelta(
        current: base,
        proposed: base,
        pixelDiffRatio: 0.07,
      );
      expect(noisy.isVisuallyNegligible, isTrue);

      final darkerPlate = computeIconConsistencyMetrics(
        _makeSquirclePlated(symbolHalf: 18, plateAlpha: 204),
        64,
        64,
      );
      final opacityChange = ConsistencyProposalDelta(
        current: base,
        proposed: darkerPlate,
        pixelDiffRatio: 0.25,
      );
      expect(opacityChange.isVisuallyNegligible, isFalse);
    });

    test('full-image icons are excluded from outlier anomalies and counted separately', () {
      final normal = computeIconConsistencyMetrics(
        _makeSquirclePlated(symbolHalf: 16),
        64,
        64,
      );
      final fullArt = computeIconConsistencyMetrics(
        _makeSquirclePlated(symbolHalf: 29),
        64,
        64,
      );
      final report = evaluateSetConsistency(
        entries: [
          for (var i = 0; i < 6; i++)
            (key: 'app$i', signature: 's$i', metrics: normal),
          (key: 'genshin', signature: 'sg', metrics: fullArt),
        ],
        fullImageKeys: const {'genshin'},
      );
      expect(report.fullImageCount, 1);
      expect(report.anomalies.where((a) => a.key == 'genshin'), isEmpty);
    });
  });
}
