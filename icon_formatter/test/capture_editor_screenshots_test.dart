import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_edit_page.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/widgets/n_components.dart';
import 'package:icon_formatter/widgets/toasts.dart';
import 'package:path/path.dart' as p;

const String _kOutDir = r'D:\dev\FemmeSoule\screenshot\n-studio';
const String _kPrefix = '2026-12-30_1140_editor-unico';

Future<Uint8List> _drawIcon({
  required Color bg,
  required Color fg,
  required bool roundedPlate,
  double glyphRatio = 0.52,
}) async {
  const s = 256.0;
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  if (roundedPlate) {
    final rr = RRect.fromRectAndRadius(
      const Rect.fromLTWH(16, 16, s - 32, s - 32),
      const Radius.circular(64),
    );
    c.drawRRect(rr, Paint()..color = bg);
    c.drawRRect(
      rr,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.14)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
  } else {
    c.drawRect(const Rect.fromLTWH(0, 0, s, s), Paint()..color = bg);
  }
  final r = s * glyphRatio * 0.5;
  final center = const Offset(s / 2, s / 2);
  c.drawCircle(center, r, Paint()..color = fg);
  c.drawCircle(
    center,
    r * 0.52,
    Paint()..color = bg,
  );
  c.drawCircle(
    center + Offset(r * 0.42, -r * 0.42),
    r * 0.18,
    Paint()..color = const Color(0xFFD71921),
  );
  final img = await rec.endRecording().toImage(s.toInt(), s.toInt());
  final bd = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return bd!.buffer.asUint8List();
}

Future<void> _loadRealFonts() async {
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

  var cur = File(Platform.resolvedExecutable).parent;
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

Future<void> _saveBoundary(WidgetTester tester, GlobalKey key, String name) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final bd = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final out = File(p.join(_kOutDir, '${_kPrefix}_$name.png'));
    await out.parent.create(recursive: true);
    await out.writeAsBytes(bd!.buffer.asUint8List(), flush: true);
  });
}

void main() {
  testWidgets('capture unified icon editor screenshots', (tester) async {
    await tester.runAsync(_loadRealFonts);
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    AppState.I.setupDone = true;
    AppState.I.appearance.style = UiStyle.nothing;
    AppState.I.appearance.themeChoice = ThemeChoice.dark;

    late Uint8List userIcon;
    late Uint8List renderedDark;
    late Uint8List renderedLight;
    late Uint8List renderedScaled;
    late Directory tmp;

    await tester.runAsync(() async {
      tmp = Directory.systemTemp.createTempSync('nstudio_shot_');
      userIcon = await _drawIcon(
        bg: const Color(0xFF1E293B),
        fg: const Color(0xFFF8FAFC),
        roundedPlate: false,
        glyphRatio: 0.56,
      );
      renderedDark = await _drawIcon(
        bg: const Color(0xFF141414),
        fg: const Color(0xFFF5F5F5),
        roundedPlate: true,
        glyphRatio: 0.52,
      );
      renderedLight = await _drawIcon(
        bg: const Color(0xFFF2F4F8),
        fg: const Color(0xFF141414),
        roundedPlate: true,
        glyphRatio: 0.52,
      );
      renderedScaled = await _drawIcon(
        bg: const Color(0xFF141414),
        fg: const Color(0xFFF5F5F5),
        roundedPlate: true,
        glyphRatio: 0.68,
      );
    });
    addTearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    final userFile = File(p.join(tmp.path, 'user_camera.png'))
      ..writeAsBytesSync(userIcon);
    final packBaseFile = File(p.join(tmp.path, 'pack_base.png'))
      ..writeAsBytesSync(renderedDark);

    final c = PackBuilderController.I;
    final row = PbRow(
      PbIcon(
        id: 'app:com.sample.camera',
        label: 'Camera',
        package: 'com.sample.camera',
        path: userFile.path,
        bytes: userIcon,
      ),
    )
      ..reason = 'package · somiglianza 96%'
      ..generatedId = 'gen:camera'
      ..baseGeneratedId = 'gen:camera'
      ..manual = true
      ..customLocked = true;

    c.generated.removeWhere((g) => g.id == 'gen:camera');
    c.generated.add(
      PbIcon(
        id: 'gen:camera',
        label: 'Camera',
        package: 'com.sample.camera',
        path: packBaseFile.path,
        bytes: renderedDark,
      ),
    );

    final boundaryKey = GlobalKey();
    final theme = buildTheme(AppState.I.appearance);

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundaryKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme,
          home: ToastHost(
            child: IconEditPage(
              controller: c,
              row: row,
              detectTransparentOverride: (_) async => false,
              renderOverride: (
                source,
                t, {
                toleranceOverride,
                glyphScaleOverride,
                dark,
              }) async {
                if ((glyphScaleOverride ?? 0.72) > 0.80) return renderedScaled;
                return (dark ?? true) ? renderedDark : renderedLight;
              },
              onChoosePackIcon: () async {},
              onReuseForOthers: () async {},
              onRename: () async {},
              onToggleExclude: () async {},
              onRestoreCustom: () async {},
              onPickVariant: () async {},
              onGenerateFromApp: (_) async {},
              onAutoCounterparts: (_) async {},
            ),
          ),
        ),
      ),
    );

    // 01: Preview starts from user icon + Matched via + Manual protected
    await _saveBoundary(tester, boundaryKey, '01_preview-utente');

    // 02: Per-icon scale slider moved (independent from other icons)
    final pillSlider = tester.widget<Slider>(
      find.byKey(const ValueKey('edit-glyph-scale')),
    );
    pillSlider.onChanged?.call(0.86);
    pillSlider.onChangeEnd?.call(0.86);
    await _saveBoundary(tester, boundaryKey, '02_scala-singola');

    // 03: Expanded unified tools (cutout, replace, reuse, single PNG, variants)
    await tester.tap(find.byKey(const ValueKey('edit-tools-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(S.pbEditAltre).last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('edit-replace-group')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('edit-replace-group')));
    await tester.pumpAndSettle();
    await _saveBoundary(tester, boundaryKey, '03_strumenti-espansi');

    // 04: Auto counterparts (click-only explanation) + reset/exclude/rename
    await tester.ensureVisible(find.byKey(const ValueKey('edit-reset-group')));
    await tester.pumpAndSettle();
    await _saveBoundary(tester, boundaryKey, '04_auto-controparti');

    // 05: Undo snackbar only (elevated clear of the bottom confirm bar)
    Toasts.bottomInset.value = 84;
    addTearDown(() => Toasts.bottomInset.value = 0);
    Toasts.show(
      S.pbIconaAggiornata('Camera'),
      actionLabel: S.annulla,
      onAction: () {},
    );
    await tester.pump(const Duration(milliseconds: 250));
    await _saveBoundary(tester, boundaryKey, '05_snackbar-undo');
    Toasts.dismiss();
  });
}
