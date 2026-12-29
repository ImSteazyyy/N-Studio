import 'dart:io';
import 'dart:typed_data';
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
import 'package:icon_formatter/screens/pack/pb_edit_page.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/screens/pack/pb_screen.dart';
import 'package:icon_formatter/screens/settings_screen.dart';
import 'package:icon_formatter/screens/setup_screen.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/widgets/liquid_glass.dart';

Uint8List _encodeRgbaPng(int w, int h, Uint8List rgba) {
  final raw = BytesBuilder(copy: false);
  for (var y = 0; y < h; y++) {
    raw.addByte(0);
    raw.add(rgba.sublist(y * w * 4, (y + 1) * w * 4));
  }
  final compressed = zlib.encode(raw.toBytes());
  int crc32(List<int> data) {
    var c = 0xffffffff;
    for (final b in data) {
      c ^= b;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      }
    }
    return (c ^ 0xffffffff) & 0xffffffff;
  }

  void chunk(BytesBuilder out, String type, List<int> data) {
    final len = ByteData(4)..setUint32(0, data.length);
    final tb = type.codeUnits;
    final body = [...tb, ...data];
    final crc = ByteData(4)..setUint32(0, crc32(body));
    out
      ..add(len.buffer.asUint8List())
      ..add(tb)
      ..add(data)
      ..add(crc.buffer.asUint8List());
  }

  final out = BytesBuilder();
  out.add([137, 80, 78, 71, 13, 10, 26, 10]);
  final ihdr = ByteData(13)
    ..setUint32(0, w)
    ..setUint32(4, h)
    ..setUint8(8, 8)
    ..setUint8(9, 6)
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  chunk(out, 'IHDR', ihdr.buffer.asUint8List());
  chunk(out, 'IDAT', compressed);
  chunk(out, 'IEND', const []);
  return out.toBytes();
}

Uint8List _makeSampleIcon({
  required bool plated,
  required List<int> fg,
  bool opaqueBg = false,
  List<int> plateRgb = const [28, 28, 32],
}) {
  const s = 96;
  final rgba = Uint8List(s * s * 4);
  for (var y = 0; y < s; y++) {
    for (var x = 0; x < s; x++) {
      final dx = (x - 47.5).abs();
      final dy = (y - 47.5).abs();
      final o = (y * s + x) * 4;
      if (opaqueBg) {
        rgba[o] = 240;
        rgba[o + 1] = 240;
        rgba[o + 2] = 242;
        rgba[o + 3] = 255;
      } else if (plated) {
        final inPlate =
            (dx * dx * dx * dx + dy * dy * dy * dy) <= 44 * 44 * 44 * 44;
        if (inPlate) {
          rgba[o] = plateRgb[0];
          rgba[o + 1] = plateRgb[1];
          rgba[o + 2] = plateRgb[2];
          rgba[o + 3] = 235;
        }
      }
      if (dx * dx + dy * dy <= 22 * 22) {
        rgba[o] = fg[0];
        rgba[o + 1] = fg[1];
        rgba[o + 2] = fg[2];
        rgba[o + 3] = 255;
      }
    }
  }
  return _encodeRgbaPng(s, s, rgba);
}

Future<void> _loadRealFontsIfCapturing() async {
  if ((Platform.environment['PHASE2B_SHOT_DIR'] ?? '').isEmpty) return;
  Future<void> loadFile(String family, String filePath) async {
    final f = File(filePath);
    if (!f.existsSync()) return;
    final bytes = await f.readAsBytes();
    final loader = FontLoader(family);
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }

  await loadFile('Inter', 'assets/fonts/Inter-Variable.ttf');
  await loadFile('Roboto', 'assets/fonts/Inter-Variable.ttf');
  await loadFile('Ahem', 'assets/fonts/Inter-Variable.ttf');
  await loadFile('FlutterTest', 'assets/fonts/Inter-Variable.ttf');
  await loadFile('InstrumentSerif', 'assets/fonts/InstrumentSerif-Regular.ttf');
  await loadFile('Doto', 'assets/fonts/Doto-Variable.ttf');

  Directory cur = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 6; i++) {
    final c1 = p.join(cur.path, 'material_fonts', 'MaterialIcons-Regular.otf');
    if (File(c1).existsSync()) {
      await loadFile('MaterialIcons', c1);
      break;
    }
    final c2 = p.join(
      cur.path,
      'artifacts',
      'material_fonts',
      'MaterialIcons-Regular.otf',
    );
    if (File(c2).existsSync()) {
      await loadFile('MaterialIcons', c2);
      break;
    }
    cur = cur.parent;
  }
}

Future<void> _maybeCapture(
  WidgetTester tester,
  GlobalKey key,
  String name,
) async {
  final dir = Platform.environment['PHASE2B_SHOT_DIR'];
  if (dir == null || dir.isEmpty) return;
  final prefix = Platform.environment['PHASE2B_PREFIX'] ?? '';
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 90)),
  );
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject() as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    try {
      final bd = await image.toByteData(format: ui.ImageByteFormat.png);
      final out = File(p.join(dir, '$prefix$name.png'));
      await out.parent.create(recursive: true);
      await out.writeAsBytes(bd!.buffer.asUint8List(), flush: true);
    } finally {
      image.dispose();
    }
  });
}

ThemeData _testTheme() {
  final base = buildTheme(AppState.I.appearance);
  const inter = TextStyle(fontFamily: 'Inter');
  return base.copyWith(
    textTheme: base.textTheme.apply(fontFamily: 'Inter'),
    primaryTextTheme: base.primaryTextTheme.apply(fontFamily: 'Inter'),
    listTileTheme: base.listTileTheme.copyWith(
      titleTextStyle: (base.textTheme.bodyLarge ?? inter).copyWith(
        fontFamily: 'Inter',
        color: AppState.I.appearance.light
            ? const Color(0xFF0A0A0A)
            : const Color(0xFFFFFFFF),
      ),
      subtitleTextStyle: (base.textTheme.bodySmall ?? inter).copyWith(
        fontFamily: 'Inter',
        color: AppState.I.appearance.light
            ? const Color(0xFF525252)
            : const Color(0xFFB3B3B3),
      ),
    ),
    chipTheme: base.chipTheme.copyWith(
      labelStyle: (base.textTheme.labelMedium ?? inter).copyWith(
        fontFamily: 'Inter',
      ),
    ),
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

void main() {
  late Directory tmp;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    tmp = await Directory.systemTemp.createTemp('phase5_f2_proof_');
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
    S.current = stringsFor('it');
    pbDeepLinkRequest.value = null;
  });

  testWidgets('Phase 2B: Pack Builder compact + flat Icon Detail sheet + deep link', (
    tester,
  ) async {
    await tester.runAsync(_loadRealFontsIfCapturing);
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final c = PackBuilderController.I;
    c.rows.clear();
    c.originals.clear();
    c.generated.clear();
    c.custom.clear();
    addTearDown(() {
      c.rows.clear();
      c.originals.clear();
      c.generated.clear();
      c.custom.clear();
    });

    final origBytes = _makeSampleIcon(plated: false, fg: [215, 25, 33]);
    final genBytes = _makeSampleIcon(plated: true, fg: [238, 238, 240]);
    final customFile = File(p.join(tmp.path, 'shizuwall_custom.png'))
      ..writeAsBytesSync(genBytes);
    final apps = ['Drive', 'ShizuWall', 'Krylo Manager', 'Muse', 'Calendar', 'Notes'];
    for (var i = 0; i < apps.length; i++) {
      final o = PbIcon(
        id: 'app:com.sample.$i',
        label: apps[i],
        package: 'com.sample.$i',
        bytes: origBytes,
      );
      final g = PbIcon(
        id: 'gen:${o.id}',
        label: apps[i],
        package: 'com.sample.$i',
        file: 'app_$i.png',
        path: i == 1 ? customFile.path : null,
        bytes: genBytes,
      );
      c.originals.add(o);
      c.generated.add(g);
      if (i == 1) {
        c.custom[o.key] = {'path': customFile.path};
      }
      final row = PbRow(o)
        ..generatedId = g.id
        ..baseGeneratedId = g.id
        ..auto = i == 0 ? MatchState.review : MatchState.confident
        ..custom = i == 1
        ..customLocked = i == 1
        ..reason = i == 1 ? S.pbProtettaBadge : S.pbRielaborata;
      c.rows.add(row);
    }

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _testTheme(),
          home: const Scaffold(body: SafeArea(child: PackBuilderScreen())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Compact Pack Builder assertions
    expect(find.text(S.ux3iImportBtn), findsOneWidget);
    expect(find.byKey(const ValueKey('pb-clean-light-dark')), findsNothing);
    final headerRect = tester.getRect(find.byKey(const ValueKey('pb-header-import')));
    expect(headerRect.width, greaterThanOrEqualTo(44));
    expect(headerRect.height, greaterThanOrEqualTo(44));

    await _maybeCapture(tester, key, 'pack_builder');

    // Tap custom row (ShizuWall) to open reorganized flat Icon Detail sheet
    await tester.ensureVisible(find.byKey(const ValueKey('pb-card-app:com.sample.1')));
    await tester.tap(find.byKey(const ValueKey('pb-card-app:com.sample.1')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pb-detail-sheet')), findsOneWidget);
    expect(find.byType(LiquidGlass), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byKey(const ValueKey('pb-detail-protected-badge')), findsOneWidget);
    expect(find.text(S.pbDettaglioPrincipali.toUpperCase()), findsOneWidget);
    expect(find.text(S.pbDettaglioSostituzione.toUpperCase()), findsOneWidget);
    expect(find.text(S.pbDettaglioManutenzione.toUpperCase()), findsOneWidget);
    expect(find.text(S.pbDettaglioRipristinoEscludi.toUpperCase()), findsOneWidget);

    await _maybeCapture(tester, key, 'detail');

    // Close detail and test builder:review deep link
    Navigator.of(tester.element(find.byKey(const ValueKey('pb-detail-sheet')))).pop();
    await tester.pumpAndSettle();
    pbDeepLinkRequest.value = 'review';
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pb-card-app:com.sample.0')), findsOneWidget);
    expect(find.byKey(const ValueKey('pb-card-app:com.sample.2')), findsNothing);
  });

  testWidgets('Phase 2B: Editor transparent PNG chip, safe area, plate toggle & Solo posizione promotion', (
    tester,
  ) async {
    await tester.runAsync(_loadRealFontsIfCapturing);
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final transPng = _makeSampleIcon(plated: false, fg: [215, 25, 33]);
    final opaquePng = _makeSampleIcon(plated: false, opaqueBg: true, fg: [20, 20, 20]);
    final platedDarkPng = _makeSampleIcon(plated: true, fg: [240, 240, 242]);
    final platedLightPng = _makeSampleIcon(
      plated: true,
      fg: [24, 24, 28],
      plateRgb: [236, 236, 240],
    );

    // Pure-Dart transparency detector checks
    late bool detTrans;
    late bool detOpaque;
    late bool detPlated;
    await tester.runAsync(() async {
      detTrans = await detectTransparentPngBytes(transPng);
      detOpaque = await detectTransparentPngBytes(opaquePng);
      detPlated = await detectTransparentPngBytes(platedDarkPng);
    });
    expect(detTrans, isTrue);
    expect(detOpaque, isFalse);
    expect(detPlated, isFalse);

    final srcFile = File(p.join(tmp.path, 'muse_transparent.png'))
      ..writeAsBytesSync(transPng);
    final darkCalls = <bool?>[];
    final row = PbRow(
      PbIcon(
        id: 'app:com.sample.muse',
        label: 'Muse',
        package: 'com.sample.muse',
        bytes: transPng,
      ),
    );
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _testTheme(),
          home: IconEditPage(
            controller: PackBuilderController.I,
            row: row,
            initialSource: srcFile.path,
            detectTransparentOverride: (_) async => detTrans,
            renderOverride: (source, t, {toleranceOverride, dark}) async {
              darkCalls.add(dark);
              return (dark ?? true) ? platedDarkPng : platedLightPng;
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edit-transparent-chip')), findsOneWidget);
    expect(find.byKey(const ValueKey('edit-plate-polarity')), findsOneWidget);
    expect(find.byKey(const ValueKey('edit-safe-area-toggle')), findsOneWidget);
    expect(find.byKey(const ValueKey('edit-safe-area-overlay')), findsOneWidget);
    // Solo posizione promoted into main 2x2 grid without opening "Altre opzioni"
    expect(find.byKey(const ValueKey('treatment-placeOnly')), findsOneWidget);
    expect(find.text(S.editStileDelPack), findsOneWidget);

    await _maybeCapture(tester, key, 'editor');

    // Toggle plate polarity to light and verify renderOverride receives dark=false
    await tester.tap(find.byKey(const ValueKey('edit-plate-polarity')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
    expect(darkCalls, contains(false));

    // Toggle safe-area overlay off
    await tester.tap(find.byKey(const ValueKey('edit-safe-area-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edit-safe-area-overlay')), findsNothing);
  });

  testWidgets('Phase 2B: Settings goal-based groups, flat cards & AI Enhancer in Scontorno e AI', (
    tester,
  ) async {
    await tester.runAsync(_loadRealFontsIfCapturing);
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _testTheme(),
          home: const Scaffold(body: SafeArea(child: SettingsScreen())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(S.settingsGruppoIconePack), findsOneWidget);
    expect(find.text(S.settingsGruppoAppSistema), findsOneWidget);
    expect(find.text(S.settingsScontornoAi), findsOneWidget);
    expect(find.text(S.system), findsOneWidget);
    // AI Enhancer moved out of home into Scontorno e AI
    expect(find.byKey(const ValueKey('settings-ai-enhancer')), findsNothing);
    // No residual LiquidGlass on Settings cards
    expect(find.byType(LiquidGlass), findsNothing);

    await _maybeCapture(tester, key, 'settings');

    // Open Scontorno e AI -> AI Enhancer is integrated there
    await tester.tap(find.byKey(const ValueKey('cat-processing')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-ai-enhancer')), findsOneWidget);
  });

  testWidgets('Phase 2B: Onboarding localized in IT and EN', (tester) async {
    await tester.runAsync(_loadRealFontsIfCapturing);
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: _testTheme(),
          home: const OnboardingScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(S.tourSlide1Titolo), findsOneWidget);
    await _maybeCapture(tester, key, 'onboarding');

    // Verify English localization works on onboarding without hardcoded Italian
    S.current = stringsFor('en');
    await tester.pumpWidget(
      MaterialApp(
        theme: _testTheme(),
        home: const OnboardingScreen(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(stringsFor('en').tourSlide1Titolo), findsOneWidget);
    S.current = stringsFor('it');
  });
}
