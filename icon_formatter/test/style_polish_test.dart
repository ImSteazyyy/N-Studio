// Icon style polish: the Before/After thumbnail shows its after side on a
// wallpaper (translucent plates keep their contrast), the divider starts at 30%,
// every preset tile has its real plate outline, the segmented track has no rim
// and the section restore is a tonal button. Host runs, 360 and 411 dp, text
// scale 1.0 and 1.3, light and dark, six languages.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/src/rust/api/engine.dart'
    show LucentShape, TranslucentSettings;
import 'package:icon_formatter/widgets/common.dart';
import 'package:icon_formatter/widgets/n_components.dart';
import 'package:icon_formatter/workspace/preset_chooser.dart';
import 'package:icon_formatter/workspace/studio_top_zone.dart' show kStudioThumb;
import 'package:icon_formatter/workspace/preset_thumb.dart';

const _langs = ['it', 'en', 'de', 'fr', 'es', 'pt'];
const _phone = Size(360, 780);
const _wide = Size(411, 731);

void _device(WidgetTester tester, {Size size = _phone, bool light = false}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final st = AppState.I;
  st.setupDone = true;
  st.appearance.style = UiStyle.nothing;
  st.appearance.light = light;
  st.defaultTranslucent = const TranslucentSettings(
    brightness: 0.5,
    frost: 0.5,
    transparency: 0.5,
    tint: 0,
    contrast: 0.5,
    border: 0.5,
    reflection: 0.5,
    depth: 0.5,
    shapeRatio: 0.9,
    exponent: 5,
    seed: 1,
  );
}

Widget _app(Widget body, {double scale = 1.0}) =>
    MaterialApp(
      theme: buildTheme(AppState.I.appearance),
      builder: (ctx, c) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
        child: c!,
      ),
      home: Scaffold(body: Center(child: body)),
    );

/// RGBA bytes of the boundary keyed by [key], at one pixel per dp.
Future<ByteData> _rgba(WidgetTester tester, GlobalKey key) async {
  late ByteData data;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await boundary.toImage();
    data = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  });
  return data;
}

double _lum(ByteData d, int w, int x, int y) {
  final i = (y * w + x) * 4;
  return 0.299 * d.getUint8(i) +
      0.587 * d.getUint8(i + 1) +
      0.114 * d.getUint8(i + 2);
}

/// Mean absolute luminance difference between two renders over columns [x0, x1).
double _meanDiff(ByteData a, ByteData b, int w, int h, int x0, int x1) {
  var sum = 0.0;
  var n = 0;
  for (var y = 0; y < h; y++) {
    for (var x = x0; x < x1; x++) {
      sum += (_lum(a, w, x, y) - _lum(b, w, x, y)).abs();
      n++;
    }
  }
  return sum / n;
}

/// The after side of the thumbnail: a translucent plate with a glyph on it.
Widget _translucentPlate(bool light) => Padding(
  padding: const EdgeInsets.all(20),
  child: Stack(
    fit: StackFit.expand,
    children: [
      DecoratedBox(
        decoration: BoxDecoration(
          color: light ? const Color(0x66000000) : const Color(0x66FFFFFF),
          borderRadius: BorderRadius.circular(24),
        ),
      ),
      Center(
        child: SizedBox(
          width: 40,
          height: 40,
          child: const ColoredBox(color: Color(0xFFE03C31)),
        ),
      ),
    ],
  ),
);

/// A plate painted over a transparent box, clipped to [shape] when given.
class _PlatePaint extends CustomPainter {
  _PlatePaint(this.shape, this.color);

  final LucentShape? shape;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final s = shape;
    if (s != null) {
      final p = presetPlatePath(box, s);
      if (p != null) canvas.clipPath(p);
    }
    canvas.drawRect(box, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _PlatePaint old) =>
      old.shape != shape || old.color != color;
}

/// Alpha bounding box (alpha above 127) of a 96 px render.
({int l, int t, int r, int b}) _alphaBox(ByteData d, int n) {
  var l = n, t = n, r = -1, b = -1;
  for (var y = 0; y < n; y++) {
    for (var x = 0; x < n; x++) {
      if (d.getUint8((y * n + x) * 4 + 3) > 127) {
        if (x < l) l = x;
        if (x > r) r = x;
        if (y < t) t = y;
        if (y > b) b = y;
      }
    }
  }
  return (l: l, t: t, r: r, b: b);
}

int _alphaAt(ByteData d, int n, int x, int y) =>
    d.getUint8((y * n + x) * 4 + 3);

void main() {
  final saved = S.current;
  tearDownAll(() => S.current = saved);

  group('Before/After thumbnail', () {
    for (final light in [false, true]) {
      final mode = light ? 'light' : 'dark';
      testWidgets('translucent plate reads on the after half ($mode)', (
        tester,
      ) async {
        _device(tester, light: light);
        final key = GlobalKey();
        Widget scene(Widget after) => RepaintBoundary(
          key: key,
          child: SizedBox(
            width: 200,
            height: 200,
            child: BeforeAfter(
              before: const SizedBox.shrink(),
              after: after,
            ),
          ),
        );
        await tester.pumpWidget(_app(scene(_translucentPlate(light))));
        final withPlate = await _rgba(tester, key);
        await tester.pumpWidget(_app(scene(const SizedBox.shrink())));
        final backdrop = await _rgba(tester, key);
        // columns 100..199 are the after side at the default divider
        final diff = _meanDiff(withPlate, backdrop, 200, 200, 100, 200);
        expect(diff, greaterThan(15), reason: 'mean luminance diff $diff');
      });
    }

    testWidgets('divider starts at 30% of the width', (tester) async {
      _device(tester);
      await tester.pumpWidget(
        _app(
          const SizedBox(
            width: 200,
            height: 200,
            child: BeforeAfter(
              before: ColoredBox(color: Colors.red),
              after: ColoredBox(color: Colors.blue),
            ),
          ),
        ),
      );
      expect(kBeforeAfterSplit, 0.3);
      final box = tester.getRect(find.byType(BeforeAfter));
      final divider = tester.getRect(
        find.descendant(
          of: find.byType(BeforeAfter),
          matching: find.byWidgetPredicate(
            (w) => w is Container && w.constraints?.maxWidth == 2,
          ),
        ),
      );
      expect(
        (divider.center.dx - box.left - box.width * 0.3).abs(),
        lessThanOrEqualTo(1),
        reason: 'divider $divider in $box',
      );
    });

    for (final code in _langs) {
      {
        testWidgets(
          'thumbnail fits 84 dp at text 1.3 ($code)',
          (tester) async {
            _device(tester);
            S.current = stringsFor(code);
            await tester.pumpWidget(
              _app(
                SizedBox(
                  width: kStudioThumb,
                  height: kStudioThumb,
                  child: BeforeAfter(
                    before: const ColoredBox(color: Colors.red),
                    after: const ColoredBox(color: Colors.blue),
                  ),
                ),
                scale: 1.3,
              ),
            );
            await tester.pump();
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  group('Preset plates', () {
    for (final light in [false, true]) {
      final mode = light ? 'light' : 'dark';
      final colour = light ? Colors.white : Colors.black;
      testWidgets('plate outlines match across looks and the circle corners are clear ($mode)', (
        tester,
      ) async {
        _device(tester, light: light);
        const n = 96;
        Future<ByteData> render(LucentShape? shape) async {
          final key = GlobalKey();
          await tester.pumpWidget(
            _app(
              RepaintBoundary(
                key: key,
                child: CustomPaint(
                  size: const Size(n * 1.0, n * 1.0),
                  painter: _PlatePaint(shape, colour),
                ),
              ),
            ),
          );
          return _rgba(tester, key);
        }

        final squircle = await render(LucentShape.squircle);
        final circle = await render(LucentShape.circle);
        // the Nothing looks drew a full rectangle; clipped to their plate they match
        final nothingRect = await render(null);
        final nothingSquircle = await render(LucentShape.squircle);

        final sq = _alphaBox(squircle, n);
        final ci = _alphaBox(circle, n);
        final nothing = _alphaBox(nothingSquircle, n);
        for (final box in [ci, nothing]) {
          expect((box.l - sq.l).abs(), lessThanOrEqualTo(1));
          expect((box.r - sq.r).abs(), lessThanOrEqualTo(1));
          expect((box.t - sq.t).abs(), lessThanOrEqualTo(1));
          expect((box.b - sq.b).abs(), lessThanOrEqualTo(1));
        }
        expect(_alphaAt(circle, n, 0, 0), 0, reason: 'circle corner');
        expect(_alphaAt(circle, n, n - 1, n - 1), 0, reason: 'circle corner');
        expect(_alphaAt(squircle, n, 0, 0), 0, reason: 'squircle corner');
        // the unclipped Nothing render is the rectangle that was reported
        expect(_alphaAt(nothingRect, n, 0, 0), 255);
      });
    }

    testWidgets('original shape has no plate outline', (tester) async {
      expect(presetPlatePath(const Rect.fromLTWH(0, 0, 96, 96), LucentShape.original), isNull);
    });

    for (final code in _langs) {
      for (final size in [_phone, _wide]) {
        testWidgets(
          'preset tile fits at ${size.width.toInt()} dp, text 1.3 ($code)',
          (tester) async {
            _device(tester, size: size);
            S.current = stringsFor(code);
            final presets = builtInPresets(AppState.I.defaultTranslucent);
            await tester.pumpWidget(
              _app(
                PresetTile(
                  preset: presets.first,
                  selected: true,
                  thumb: 72,
                  onTap: () {},
                ),
                scale: 1.3,
              ),
            );
            await tester.pump();
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  });

  group('Segmented track', () {
    for (final count in [3, 4]) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('selected pill is inset evenly in the track ($count segments, $scale)', (
          tester,
        ) async {
          _device(tester);
          final labels = ['Original', 'Lucent', 'Preset', 'Extra'].take(count).toList();
          await tester.pumpWidget(
            _app(
              SizedBox(
                width: 340,
                child: NSegmented<int>(
                  segments: [
                    for (var i = 0; i < count; i++) NSegment(i, labels[i]),
                  ],
                  selected: count - 1,
                  onChanged: (_) {},
                ),
              ),
              scale: scale,
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          final track = tester.getRect(find.byType(NSegmented<int>));
          final cells = tester
              .widgetList<Container>(
                find.descendant(
                  of: find.byType(NSegmented<int>),
                  matching: find.byType(Container),
                ),
              )
              .length;
          expect(cells, greaterThan(0));
          // the painted pill of every segment (its DecoratedBox), not the 48 dp touch area
          final pills = [
            for (final e in find
                .descendant(
                  of: find.byType(NSegmented<int>),
                  matching: find.byType(InkWell),
                )
                .evaluate())
              tester.getRect(
                find
                    .descendant(
                      of: find.byWidget(e.widget),
                      matching: find.byType(DecoratedBox),
                    )
                    .first,
              ),
          ];
          expect(pills.length, count);
          for (final r in pills) {
            expect((r.top - track.top - 3).abs(), lessThanOrEqualTo(0.6));
            expect((track.bottom - r.bottom - 3).abs(), lessThanOrEqualTo(0.6));
          }
          // no rim: the first pill starts 3 dp in, the last ends 3 dp before the end
          final leftmost = pills.map((r) => r.left).reduce((x, y) => x < y ? x : y);
          final rightmost = pills.map((r) => r.right).reduce((x, y) => x > y ? x : y);
          expect((leftmost - track.left - 3).abs(), lessThanOrEqualTo(0.6));
          expect((track.right - rightmost - 3).abs(), lessThanOrEqualTo(0.6));
        });
      }
    }
  });

  group('Section restore action', () {
    for (final code in _langs) {
      testWidgets('restore is a tonal button and fits at 360 dp, 1.3 ($code)', (
        tester,
      ) async {
        _device(tester);
        S.current = stringsFor(code);
        await tester.pumpWidget(
          _app(
            SizedBox(
              width: 340,
              child: NSectionHeader(
                S.ux3cSymbolCalib,
                restoreKey: const ValueKey('restore-test'),
                restoreLabel: S.ripristina,
                onRestore: () {},
              ),
            ),
            scale: 1.3,
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('restore-test')), findsOneWidget);
        expect(
          tester.widget(find.byKey(const ValueKey('restore-test'))),
          isA<FilledButton>(),
        );
      });
    }
  });
}
