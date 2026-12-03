// Wallpaper styles: JSON round trip, hex parsing, deterministic rendering and
// the saved-styles file (save, rename, delete, recent colours, a bad file).
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/extras/wallpaper_painters.dart';
import 'package:icon_formatter/extras/wallpaper_store.dart';
import 'package:icon_formatter/widgets/hex_color.dart';

const _w = 120;
const _h = 260;

WallSpec _aurora({int seed = 3}) => WallSpec(
  primary: kNothingBlack,
  secondary: kNothingRed,
  tertiary: kNothingGreyDark,
  style: WallStyle.aurora,
  blur: 0.6,
  opacity: 0.9,
  scale: 1.2,
  seed: seed,
);

void main() {
  group('hex colours', () {
    test('accepts the long and the short form, with or without #', () {
      expect(parseHexColor('#12AB34'), const Color(0xFF12AB34));
      expect(parseHexColor('12ab34'), const Color(0xFF12AB34));
      expect(parseHexColor('  #12ab34 '), const Color(0xFF12AB34));
      expect(parseHexColor('#F80'), const Color(0xFFFF8800));
      expect(parseHexColor('f80'), const Color(0xFFFF8800));
    });

    test('refuses anything that is not 3 or 6 hex digits', () {
      for (final bad in [
        '',
        '#',
        '#12',
        '#1234',
        '#1234567',
        'GG0000',
        '#12 34 56',
        '#0x1234',
      ]) {
        expect(parseHexColor(bad), isNull, reason: bad);
      }
    });

    test('writes #RRGGBB in upper case and reads it back', () {
      expect(hexOfColor(const Color(0xFF0A0B0C)), '#0A0B0C');
      expect(parseHexColor(hexOfColor(kNothingRed)), kNothingRed);
    });
  });

  group('style JSON', () {
    test('every style survives a round trip', () {
      for (final s in WallStyle.values) {
        final spec = _aurora().copyWith(style: s, grain: 0.25, angleDeg: 45);
        final back = WallSpec.fromJson(spec.toJson());
        expect(back, spec, reason: s.name);
      }
    });

    test('a spec without a third colour keeps it empty', () {
      final spec = _aurora().copyWith(clearTertiary: true);
      expect(spec.toJson().containsKey('tertiary'), isFalse);
      expect(WallSpec.fromJson(spec.toJson()).tertiary, isNull);
    });

    test('missing or wrong fields take the defaults, numbers are clamped', () {
      final spec = WallSpec.fromJson({
        'style': 'no-such-style',
        'primary': 'not a colour',
        'blur': 9,
        'grain': -2,
        'scale': 'big',
        'seed': 'x',
      });
      expect(spec.style, WallStyle.solid);
      expect(spec.primary, kNothingBlack);
      expect(spec.secondary, kNothingRed);
      expect(spec.blur, 1);
      expect(spec.grain, 0);
      expect(spec.scale, 1);
      expect(spec.seed, 1);
    });
  });

  group('deterministic rendering', () {
    Future<ByteData> raw(WallSpec spec) => rasterWallpaper(
      spec,
      width: _w,
      height: _h,
      format: ui.ImageByteFormat.rawRgba,
    );

    testWidgets('the same spec gives identical bytes, a new seed does not', (
      tester,
    ) async {
      final bytes = await tester.runAsync(() async {
        final a = (await raw(_aurora())).buffer.asUint8List();
        final b = (await raw(_aurora())).buffer.asUint8List();
        final c = (await raw(_aurora(seed: 9))).buffer.asUint8List();
        return (a, b, c);
      });
      final (a, b, c) = bytes!;
      expect(a, b);
      expect(a, isNot(c));
    });

    testWidgets('grain and glass repeat too', (tester) async {
      const glass = WallSpec(
        primary: kNothingCharcoal,
        secondary: kNothingRed,
        tertiary: kNothingWhite,
        style: WallStyle.glass,
        grain: 0.4,
        seed: 5,
      );
      final pair = await tester.runAsync(() async {
        final a = (await raw(glass)).buffer.asUint8List();
        final b = (await raw(glass)).buffer.asUint8List();
        return (a, b);
      });
      expect(pair!.$1.length, _w * _h * 4);
      expect(pair.$1, pair.$2);
    });

    testWidgets('a PNG export of every style starts with the PNG signature', (
      tester,
    ) async {
      for (final s in WallStyle.values) {
        final png = (await tester.runAsync(
          () => renderWallpaperPng(
            _aurora().copyWith(style: s, grain: 0.2),
            width: 48,
            height: 96,
          ),
        ))!;
        expect(png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47], reason: s.name);
      }
    });
  });

  group('saved styles file', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('wall_store_'));
    tearDown(() => dir.deleteSync(recursive: true));

    File file() => File('${dir.path}/wallpaper_styles.json');

    test('save, reopen, rename and delete keep the file in step', () async {
      final store = WallStyleStore(file: file());
      await store.load();
      final (saved, ok) = await store.saveAs('  Frost night  ', _aurora());
      expect(ok, isTrue);
      expect(saved.name, 'Frost night');
      expect(file().existsSync(), isTrue);

      final again = WallStyleStore(file: file());
      await again.load();
      expect(again.styles.map((s) => s.name), ['Frost night']);
      expect(again.styles.single.spec, _aurora());

      await again.rename(saved.id, 'Renamed');
      final third = WallStyleStore(file: file());
      await third.load();
      expect(third.styles.single.name, 'Renamed');

      await third.remove(saved.id);
      final fourth = WallStyleStore(file: file());
      await fourth.load();
      expect(fourth.styles, isEmpty);
    });

    test('recent colours: newest first, no duplicates, at most ten', () async {
      final store = WallStyleStore(file: file());
      await store.load();
      await store.addRecent(kNothingRed);
      await store.addRecent(kNothingWhite);
      await store.addRecent(kNothingRed);
      expect(store.recent, [kNothingRed, kNothingWhite]);
      for (var i = 0; i < 20; i++) {
        await store.addRecent(Color(0xFF000000 | i));
      }
      expect(store.recent.length, 10);
      expect(store.recent.first, Color(0xFF000000 | 19));
    });

    test(
      'an unreadable file is kept as a copy and is not silently lost',
      () async {
        file().writeAsStringSync('{ broken');
        final store = WallStyleStore(file: file());
        await store.load();
        expect(store.styles, isEmpty);
        expect(
          File('${file().path}.unreadable').readAsStringSync(),
          '{ broken',
        );
      },
    );

    test('the built-in starting styles have unique ids', () {
      final ids = kWallBuiltins.map((b) => b.id).toSet();
      expect(ids.length, kWallBuiltins.length);
      expect(kWallBuiltins.length, inInclusiveRange(4, 12));
    });
  });
}
