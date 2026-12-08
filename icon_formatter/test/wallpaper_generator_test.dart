// Wallpaper Generator: pixel checks of the painters and the native channel with a fake.
// Nothing leaves the test: the channel is mocked and the rendering is on the engine.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/extras/wallpaper_painters.dart';
import 'package:icon_formatter/extras/wallpaper_view.dart';

const _w = 240;
const _h = 480;

/// RGB of the pixel at (x, y) in a raw RGBA buffer.
List<int> _px(ByteData d, int x, int y) {
  final i = (y * _w + x) * 4;
  return [
    d.getUint8(i),
    d.getUint8(i + 1),
    d.getUint8(i + 2),
    d.getUint8(i + 3),
  ];
}

void _expectNear(List<int> got, Color want, {int tol = 4}) {
  final w = [
    (want.r * 255).round(),
    (want.g * 255).round(),
    (want.b * 255).round(),
  ];
  for (var k = 0; k < 3; k++) {
    expect(
      (got[k] - w[k]).abs() <= tol,
      isTrue,
      reason: 'channel $k: got $got want $w',
    );
  }
}

Future<ByteData> _raw(WallSpec spec) => rasterWallpaper(
  spec,
  width: _w,
  height: _h,
  format: ui.ImageByteFormat.rawRgba,
);

void main() {
  const red = kNothingRed;
  const white = kNothingWhite;

  testWidgets('solid paints the primary colour everywhere', (tester) async {
    final d = (await tester.runAsync(
      () => _raw(
        const WallSpec(primary: red, secondary: white, style: WallStyle.solid),
      ),
    ))!;
    _expectNear(_px(d, 0, 0), red);
    _expectNear(_px(d, _w ~/ 2, _h ~/ 2), red);
    _expectNear(_px(d, _w - 1, _h - 1), red);
  });

  testWidgets('linear at 90 degrees runs top (primary) to bottom (secondary)', (
    tester,
  ) async {
    final d = (await tester.runAsync(
      () => _raw(
        const WallSpec(
          primary: kNothingBlack,
          secondary: white,
          style: WallStyle.linear,
          angleDeg: 90,
        ),
      ),
    ))!;
    _expectNear(_px(d, _w ~/ 2, 0), kNothingBlack, tol: 6);
    _expectNear(_px(d, _w ~/ 2, _h - 1), white, tol: 6);
    // the middle is about half way
    final mid = _px(d, _w ~/ 2, _h ~/ 2);
    expect(mid[0], inInclusiveRange(110, 145));
  });

  testWidgets(
    'radial keeps AMOLED black at the corners and the halo at the centre',
    (tester) async {
      final d = (await tester.runAsync(
        () => _raw(
          const WallSpec(
            primary: red,
            secondary: white,
            style: WallStyle.radial,
          ),
        ),
      ))!;
      _expectNear(_px(d, 0, 0), kNothingBlack, tol: 2);
      _expectNear(_px(d, _w - 1, _h - 1), kNothingBlack, tol: 2);
      _expectNear(_px(d, _w ~/ 2, _h ~/ 2), red, tol: 6);
    },
  );

  testWidgets(
    'dot-matrix: a dot centre has the secondary colour, the gap has the primary',
    (tester) async {
      final d = (await tester.runAsync(
        () => _raw(
          const WallSpec(
            primary: kNothingBlack,
            secondary: red,
            style: WallStyle.dots,
          ),
        ),
      ))!;
      // 24 columns on 240 px: cells of 10 px, dots centred at 5, 15, ...
      _expectNear(_px(d, 5, 5), red, tol: 20);
      _expectNear(_px(d, 0, 0), kNothingBlack, tol: 2);
    },
  );

  testWidgets('radial uses the accent when the background color is black', (tester) async {
    final data = (await tester.runAsync(() => _raw(const WallSpec(
      primary: kNothingBlack,
      secondary: red,
      style: WallStyle.radial,
    ))))!;
    _expectNear(_px(data, _w ~/ 2, _h ~/ 2), red, tol: 6);
  });

  test('4K keeps the screen proportions and uses 3840 px on the long edge', () {
    expect(wallpaperPixels(const Size(1080, 2400), highResolution: true), (
      1728,
      3840,
    ));
    expect(wallpaperPixels(const Size(1080, 2400), highResolution: false), (
      1080,
      2400,
    ));
    expect(wallpaperPixels(Size.zero, highResolution: false), (1080, 2400));
  });

  testWidgets('geometric looks respond to density, glow and seed', (
    tester,
  ) async {
    for (final style in [
      WallStyle.concentric,
      WallStyle.grid,
      WallStyle.dotWave,
    ]) {
      final spec = WallSpec(
        primary: kNothingBlack,
        secondary: red,
        style: style,
      );
      final samples = (await tester.runAsync(() async {
        return [
          for (final variant in [
            spec,
            spec.copyWith(scale: 1.8),
            spec.copyWith(blur: 0.9),
            spec.copyWith(seed: 9),
          ])
            (await renderWallpaperPng(variant, width: 120, height: 240)),
        ];
      }))!;
      for (final changed in samples.skip(1)) {
        expect(
          changed,
          isNot(orderedEquals(samples.first)),
          reason: style.name,
        );
      }
    }
  });

  testWidgets('the PNG export starts with the PNG signature', (tester) async {
    final png = (await tester.runAsync(
      () => renderWallpaperPng(
        const WallSpec(
          primary: kNothingBlack,
          secondary: red,
          style: WallStyle.solid,
        ),
        width: 32,
        height: 64,
      ),
    ))!;
    expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
  });

  testWidgets(
    'Set as wallpaper sends PNG bytes and the chosen target to the native channel',
    (tester) async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('icon_formatter/native'),
            (call) async {
              calls.add(call);
              return true;
            },
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('icon_formatter/native'),
              null,
            ),
      );

      tester.view.physicalSize = const Size(400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: WallpaperPage())),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('wall-target-both')));
      await tester.pump();
      await tester.runAsync(() async {
        await tester.tap(find.byKey(const ValueKey('wall-set')));
        // the full-size PNG renders off the frame: wait for the channel call itself
        // (a fixed delay was too short on a loaded machine)
        for (var i = 0; i < 400 && calls.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
        }
      });
      await tester.pump();

      final call = calls.singleWhere((c) => c.method == 'setWallpaper');
      final args = call.arguments as Map;
      expect(args['target'], 'both');
      final bytes = args['bytes'] as Uint8List;
      expect(bytes.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      final header = ByteData.sublistView(bytes);
      expect((header.getUint32(16), header.getUint32(20)), (400, 2400));
    },
  );

  testWidgets('a native failure shows the message and keeps the page usable', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('icon_formatter/native'),
          (call) async {
            throw PlatformException(
              code: 'native_error',
              message: 'no wallpaper service',
            );
          },
        );
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('icon_formatter/native'),
            null,
          ),
    );

    tester.view.physicalSize = const Size(400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: WallpaperPage())),
    );
    await tester.pump();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('wall-set')));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pump();
    expect(find.byKey(const ValueKey('wall-set')), findsOneWidget);
  });

  testWidgets(
    'every wallpaper style rasterizes and unique generator varies by seed',
    (tester) async {
      for (final style in WallStyle.values) {
        final d = (await tester.runAsync(
          () => _raw(
            WallSpec(
              primary: kNothingBlack,
              secondary: red,
              tertiary: white,
              style: style,
              grain: 0.1,
              seed: 7,
            ),
          ),
        ))!;
        expect(d.lengthInBytes, _w * _h * 4, reason: style.name);
        expect(_px(d, _w ~/ 2, _h ~/ 2)[3], 255, reason: style.name);
      }

      final a = generateUniqueWallSpec(42);
      final b = generateUniqueWallSpec(43);
      expect(a, isNot(equals(b)));
      expect(generateUniqueWallSpec(42), equals(a));

      final locked = generateUniqueWallSpec(
        99,
        current: const WallSpec(
          primary: kNothingBlack,
          secondary: red,
          tertiary: white,
          style: WallStyle.solid,
        ),
        lockColors: true,
      );
      expect(locked.primary, kNothingBlack);
      expect(locked.secondary, red);
      expect(locked.tertiary, white);
    },
  );
}
