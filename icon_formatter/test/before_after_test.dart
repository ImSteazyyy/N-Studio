// Before/After isolates its two layers: the left half of the divider holds only
// the Before image, the right half only the After image, each on its own
// backdrop. Pixel check with a translucent red Before and a translucent blue
// After, and no "Before"/"After" text tags over the images.
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/widgets/common.dart';

const _w = 200.0;
const _h = 100.0;

Future<ui.Image> _capture(WidgetTester tester, GlobalKey key) async {
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() => boundary.toImage(pixelRatio: 1)))!;
}

void main() {
  testWidgets('each half shows only its own image, no labels over the images', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(_w, _h);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppState.I.appearance.light = false;
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Appearance()..light = false),
        home: Scaffold(
          body: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: _w,
              height: _h,
              child: BeforeAfter(
                checker: false,
                // translucent plates: any bleed from the other half would show
                before: Container(color: const Color(0x80FF0000)),
                after: Container(color: const Color(0x800000FF)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final image = await _capture(tester, key);
    final bytes = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    ))!;
    final split = (_w * kBeforeAfterSplit).round();

    // rgba bytes, row-major; sample every pixel of each half, away from the divider
    bool blueIn(int x0, int x1) {
      for (var y = 0; y < _h.toInt(); y++) {
        for (var x = x0; x < x1; x++) {
          final i = (y * _w.toInt() + x) * 4;
          final r = bytes.getUint8(i);
          final b = bytes.getUint8(i + 2);
          if (b - r > 40) return true;
        }
      }
      return false;
    }

    bool redIn(int x0, int x1) {
      for (var y = 0; y < _h.toInt(); y++) {
        for (var x = x0; x < x1; x++) {
          final i = (y * _w.toInt() + x) * 4;
          final r = bytes.getUint8(i);
          final b = bytes.getUint8(i + 2);
          if (r - b > 40) return true;
        }
      }
      return false;
    }

    expect(blueIn(0, split - 3), isFalse, reason: 'Before half shows no After');
    expect(redIn(split + 3, _w.toInt()), isFalse, reason: 'After half shows no Before');
    expect(redIn(0, split - 3), isTrue, reason: 'Before half shows Before');
    expect(blueIn(split + 3, _w.toInt()), isTrue, reason: 'After half shows After');

    expect(find.text(S.prima), findsNothing);
    expect(find.text(S.dopo), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
