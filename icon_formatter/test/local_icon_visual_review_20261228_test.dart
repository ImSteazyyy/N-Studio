import 'dart:io';
import 'dart:ui' as ui;
import 'dart:typed_data';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/icon_profile_render.dart';
import 'package:icon_formatter/services/icon_theme_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Render local source icons for visual review', () async {
    final input = Platform.environment['ICON_REVIEW_INPUT'];
    final output = Platform.environment['ICON_REVIEW_OUTPUT'];
    if (input == null || output == null) return;
    final fontPath = Platform.environment['ICON_REVIEW_FONT'];
    if (fontPath != null) {
      final bytes = await File(fontPath).readAsBytes();
      final loader = FontLoader('ReviewSegoe')
        ..addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
    }
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final paint = ui.Paint();
    const width = 720, height = 820;
    canvas.drawColor(const ui.Color(0xff17191d), ui.BlendMode.src);
    void text(String s, double x, double y, double size) {
      final p = (ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: size, fontFamily: 'ReviewSegoe'))
        ..pushStyle(ui.TextStyle(color: const ui.Color(0xffeeeeee)))
        ..addText(s)).build()..layout(const ui.ParagraphConstraints(width: 700));
      canvas.drawParagraph(p, ui.Offset(x, y));
    }
    text('N-Studio - confronto PNG locali', 20, 12, 24);
    text('Sorgente', 215, 54, 16);
    text('Chiaro', 385, 54, 16);
    text('Scuro', 550, 54, 16);
    const names = [
      ('Maps', 'com.google.android.apps.maps', LocalIconProfile.maps),
      ('Brave', 'com.brave.browser', LocalIconProfile.coloredPlate),
      ('MyFRITZ!', 'de.avm.android.myfritz2', LocalIconProfile.coloredPlate),
      ('Reddit', 'com.reddit.frontpage', null),
      ('ATM', 'it.atm.appmobile', null),
    ];
    for (var row = 0; row < names.length; row++) {
      final (label, pkg, profile) = names[row];
      final src = await File('$input/$pkg.png').readAsBytes();
      var pair = await generateCounterpartPairSinglePassFromPng(src,
        darkPlateRgba: [0, 0, 0, 56], lightPlateRgba: [242, 244, 248, 56],
        useIsolate: false);
      if (profile != null) {
        pair = await applyLocalIconProfile(pair, src, profile,
          [0, 0, 0, 56], [242, 244, 248, 56]);
      }
      final top = 84.0 + row * 140;
      text(label, 20, top + 44, 18);
      for (var col = 0; col < 3; col++) {
        final x = 180.0 + col * 170;
        paint.color = const ui.Color(0xffafbfce);
        canvas.drawRect(ui.Rect.fromLTWH(x, top, 150, 128), paint);
        for (var yy = 0; yy < 8; yy++) {
          for (var xx = 0; xx < 10; xx++) {
            if ((xx + yy).isEven) {
              paint.color = const ui.Color(0xff8e9fb2);
              canvas.drawRect(ui.Rect.fromLTWH(x + xx * 15, top + yy * 16, 15, 16), paint);
            }
          }
        }
        final bytes = [src, pair.lightPng, pair.darkPng][col];
        final codec = await ui.instantiateImageCodec(bytes);
        final image = (await codec.getNextFrame()).image;
        canvas.drawImageRect(image,
          ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
          ui.Rect.fromLTWH(x + 24, top + 13, 102, 102), ui.Paint());
        image.dispose();
        codec.dispose();
      }
    }
    text('Profili sperimentali. Verificare piatto e dettagli.', 20, 793, 13);
    final image = await recorder.endRecording().toImage(width, height);
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    final file = File(output);
    if (await file.exists()) throw StateError('Output gia presente');
    await file.writeAsBytes(bytes.buffer.asUint8List(), flush: true);
    image.dispose();
  });
}
