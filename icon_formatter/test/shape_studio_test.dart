import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/plate_shape_json.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/services/preset_share.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/workspace/shape_geometry.dart';
import 'package:icon_formatter/workspace/shape_studio.dart';

// plain values: the FRB default needs the native library, these tests do not
const _translucent = TranslucentSettings(
  brightness: 0,
  frost: 0.5,
  transparency: 0.5,
  tint: 0,
  contrast: 0.5,
  border: 0.5,
  reflection: 0.5,
  depth: 0.5,
  shapeRatio: 0.93,
  exponent: 4.25,
  seed: 1,
);

/// A shape that every icon fits in (the rest of the tests use it as a start).
final _hexagon = PlateShapeSettings(
  kind: PlateKind.polygon,
  exponent: 4.25,
  sides: 6,
  corner: 0.9,
  depth: 0.1,
  inner: 0.5,
  smoothing: 0,
  rotation: 0,
  sizeRatio: 0.9,
);

void _setView(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Widget _host({
  required bool dark,
  required double scale,
  PlateShapeSettings? initial,
  bool plateDark = true,
  ValueChanged<PlateShapeSettings>? onApply,
  void Function(String, PlateShapeSettings)? onSaveNamed,
}) {
  final appearance = Appearance()..light = !dark;
  return MaterialApp(
    theme: buildTheme(appearance),
    builder: (ctx, child) => MediaQuery(
      data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: ShapeStudioPage(
      initial: initial,
      presetName: 'Test look',
      plateDark: plateDark,
      onApply: onApply ?? (_) {},
      onSaveNamed: onSaveNamed ?? (_, _) {},
    ),
  );
}

/// Scrolls the page until the keyed widget is visible (the list is lazy).
Future<Finder> _reveal(WidgetTester tester, String key) async {
  final f = find.byKey(ValueKey(key));
  if (f.evaluate().isEmpty) {
    // the page list is lazy: back to the top, then down until it is built
    final list = find.byType(Scrollable).first;
    await tester.fling(list, const Offset(0, 4000), 8000);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(f, 120, scrollable: list);
  }
  await tester.ensureVisible(f);
  await tester.pump();
  return f;
}

Finder _apply() => find.descendant(
  of: find.byKey(const ValueKey('shape-apply')),
  matching: find.byType(FilledButton),
);

bool _applyEnabled(WidgetTester tester) =>
    tester.widget<FilledButton>(_apply()).onPressed != null;

Future<void> _tapTile(WidgetTester tester, String id) async {
  await tester.tap(await _reveal(tester, 'shape-tile-$id'));
  await tester.pump();
}

void main() {
  group('Nothing presets', () {
    test('two built-in two-tone looks on solid plates', () {
      final presets = builtInPresets(_translucent);
      final nothing = {
        for (final p in presets)
          if (p.lucent?.nothingTone ?? false) p.id: p.lucent!,
      };
      expect(nothing.keys, containsAll(['nothingSq', 'nothingCi']));
      expect(nothing['nothingSq']!.shape, LucentShape.squircle);
      expect(nothing['nothingCi']!.shape, LucentShape.circle);
      for (final l in nothing.values) {
        expect(l.backdropAlphaDark, 1);
        expect(l.backdropAlphaLight, 1);
        expect(l.monochrome, isFalse);
      }
    });

    test('the two-tone flag is saved with the look', () {
      final l = LucentConfig()..nothingTone = true;
      final back = LucentConfig()
        ..load(
          (jsonDecode(jsonEncode(l.toJson())) as Map).cast<String, dynamic>(),
        );
      expect(back.nothingTone, isTrue);
      expect(LucentConfig().nothingTone, isFalse);
    });
  });

  group('plate shape in the preset JSON', () {
    test('a custom shape survives a round trip through the look JSON', () {
      final spec = _hexagon;
      final l = LucentConfig()..customShape = spec;
      final text = jsonEncode(l.toJson());
      final back = LucentConfig()
        ..load((jsonDecode(text) as Map).cast<String, dynamic>());
      expect(back.customShape, spec);
    });

    test('presets saved before the Shape Studio load with the plain shape', () {
      final old = LucentConfig()
        ..load({'shape': 'circle', 'monochrome': true, 'backdropAlpha': 0.5});
      expect(old.customShape, isNull);
      expect(old.nothingTone, isFalse);
      expect(old.shape, LucentShape.circle);
      expect(old.monochrome, isTrue);
    });

    test('an unknown kind is ignored instead of breaking the preset', () {
      expect(plateShapeFromJson({'kind': 'blob', 'sizeRatio': 0.9}), isNull);
    });

    test(
      'out-of-range numbers in a file are clamped, and the shape is safe',
      () {
        final s = plateShapeFromJson({
          'kind': 'polygon',
          'sides': 40,
          'sizeRatio': 3.0,
          'corner': -1,
        })!;
        expect(s.sides, 12);
        expect(s.sizeRatio, 1.0);
        expect(s.corner, greaterThanOrEqualTo(0.0));
        expect(isSafeShape(s), isTrue);
      },
    );

    test('an unsafe shape from a file is moved to the nearest safe one', () {
      // a deep flower and a sharp 45-degree squircle would cut icons
      for (final j in [
        {'kind': 'flower', 'sides': 9, 'depth': 0.3, 'sizeRatio': 0.9},
        {'kind': 'superellipse', 'rotation': 45, 'sizeRatio': 0.9},
        {'kind': 'star', 'sides': 5, 'inner': 0.5, 'corner': 0},
      ]) {
        final s = plateShapeFromJson(j)!;
        expect(isSafeShape(s), isTrue, reason: '$j -> $s');
        expect(safeRatio(s), greaterThanOrEqualTo(kSafeRatioMin));
      }
    });
  });

  group('saved looks and sharing', () {
    test(
      'new keys are written only when used, so old baselines still match',
      () {
        final plain = LucentConfig();
        final j = plain.toJson();
        expect(j.containsKey('nothingTone'), isFalse);
        expect(j.containsKey('customShape'), isFalse);
        // an old preset map (no new keys) gives back the same JSON text
        final text = jsonEncode(j);
        final back = LucentConfig()
          ..load((jsonDecode(text) as Map).cast<String, dynamic>());
        expect(jsonEncode(back.toJson()), text);
      },
    );

    test(
      'a shared file carries the Lucent look, custom shape and two-tone flag',
      () {
        final spec = _hexagon;
        final look = LucentConfig()
          ..customShape = spec
          ..nothingTone = true;
        final src = StylePreset(id: 'u1', name: 'Fiore', params: _translucent)
          ..lucent = look;
        final out = decodePresets(encodePresets([src]), _translucent);
        expect(out, hasLength(1));
        expect(out.single.lucent, isNotNull);
        expect(out.single.lucent!.customShape, spec);
        expect(out.single.lucent!.nothingTone, isTrue);
      },
    );

    test('a file without a Lucent look still decodes (older files)', () {
      final src = StylePreset(id: 'u2', name: 'Solo', params: _translucent);
      final out = decodePresets(encodePresets([src]), _translucent);
      expect(out.single.lucent, isNull);
    });
  });

  group('safe shapes', () {
    test('the circle is the floor: 0.707 of the plate box', () {
      final c = PlateShapeSettings(
        kind: PlateKind.circle,
        exponent: 4.25,
        sides: 4,
        corner: 0,
        depth: 0.1,
        inner: 0.5,
        smoothing: 0,
        rotation: 0,
        sizeRatio: 0.93,
      );
      expect(safeRatio(c), closeTo(0.707, 0.002));
    });

    test('the squircle keeps most of the box; a 45-degree one does not', () {
      final sq = PlateShapeSettings(
        kind: PlateKind.superellipse,
        exponent: 4.25,
        sides: 4,
        corner: 0,
        depth: 0.1,
        inner: 0.5,
        smoothing: 0,
        rotation: 0,
        sizeRatio: 0.93,
      );
      expect(safeRatio(sq), greaterThan(0.84));
      final diamond = PlateShapeSettings(
        kind: PlateKind.superellipse,
        exponent: 4.25,
        sides: 4,
        corner: 0,
        depth: 0.1,
        inner: 0.5,
        smoothing: 0,
        rotation: 45,
        sizeRatio: 0.93,
      );
      expect(safeRatio(diamond), lessThan(0.6));
    });

    test('random shapes, once made safe, always fit every icon (seed 7)', () {
      final rnd = math.Random(7);
      double r(double a, double b) => a + (b - a) * rnd.nextDouble();
      for (var i = 0; i < 150; i++) {
        final raw = PlateShapeSettings(
          kind: PlateKind.values[rnd.nextInt(PlateKind.values.length)],
          exponent: r(2, 12),
          sides: 3 + rnd.nextInt(10),
          corner: r(0, 1),
          depth: r(0, 0.3),
          inner: r(0.2, 0.9),
          smoothing: r(0, 1),
          rotation: r(-720, 720),
          sizeRatio: r(0.8, 1),
        );
        final s = sanitizeShape(raw);
        expect(
          safeRatio(s),
          greaterThanOrEqualTo(kSafeRatioMin),
          reason: 'raw $raw -> $s',
        );
      }
    });

    test('a slider stops at the last safe value', () {
      final limited = limitField(_hexagon, ShapeField.rotation, 45);
      expect(isSafeShape(limited), isTrue);
      expect(limited.rotation, lessThan(45));
      expect(limited.rotation, greaterThan(0));
      // a value that is already safe is kept as asked
      final ok = limitField(_hexagon, ShapeField.rotation, 10);
      expect(ok.rotation, inInclusiveRange(5, 10));
    });
  });

  group('Shape Studio page', () {
    for (final scale in [1.0, 1.3]) {
      for (final dark in [false, true]) {
        testWidgets(
          'renders at 360x780, text ${scale}x, ${dark ? 'dark' : 'light'}',
          (tester) async {
            _setView(tester);
            await tester.pumpWidget(
              _host(dark: dark, scale: scale, initial: _hexagon),
            );
            await tester.pump(const Duration(milliseconds: 200));
            expect(tester.takeException(), isNull);
            expect(find.byKey(const ValueKey('shape-sample')), findsOneWidget);
            await tester.tap(await _reveal(tester, 'shape-view-home'));
            await tester.pump();
            expect(tester.takeException(), isNull);
            expect(find.byKey(const ValueKey('grid-4-3')), findsOneWidget);
          },
        );
      }
    }

    testWidgets('the Teardrop shape is listed once', (tester) async {
      _setView(tester);
      await tester.pumpWidget(_host(dark: false, scale: 1));
      await tester.pump();
      expect(find.text(S.shpKTeardrop), findsOneWidget);
      final ids = [
        'circle',
        'squircle',
        'rotated',
        'polygon',
        'hexagon',
        'star',
        'drop',
      ];
      for (final id in ids) {
        expect(find.byKey(ValueKey('shape-tile-$id')), findsOneWidget);
      }
    });

    testWidgets('buttons and tiles are at least 48 dp tall', (tester) async {
      _setView(tester);
      await tester.pumpWidget(_host(dark: true, scale: 1, initial: _hexagon));
      await tester.pump();
      for (final key in [
        'shape-tile-star',
        'shape-reset',
        'shape-apply',
        'shape-more',
      ]) {
        final box = await _reveal(tester, key);
        expect(
          tester.getSize(box).height,
          greaterThanOrEqualTo(48),
          reason: key,
        );
      }
    });

    testWidgets('only the sliders of the chosen shape are shown', (
      tester,
    ) async {
      _setView(tester);
      await tester.pumpWidget(_host(dark: false, scale: 1));
      await tester.pump();
      // the default squircle: rotation and size, no points or corners
      expect(await _reveal(tester, 'shape-slider-rotation'), findsOneWidget);
      expect(await _reveal(tester, 'shape-slider-sizeRatio'), findsOneWidget);
      expect(find.byKey(const ValueKey('shape-slider-sides')), findsNothing);
      expect(find.byKey(const ValueKey('shape-slider-inner')), findsNothing);

      await _tapTile(tester, 'star');
      expect(await _reveal(tester, 'shape-slider-sides'), findsOneWidget);
      expect(await _reveal(tester, 'shape-slider-inner'), findsOneWidget);
      expect(await _reveal(tester, 'shape-slider-corner'), findsOneWidget);
      expect(await _reveal(tester, 'shape-slider-rotation'), findsOneWidget);
      expect(find.byKey(const ValueKey('shape-slider-depth')), findsNothing);

      await _tapTile(tester, 'circle');
      expect(find.byKey(const ValueKey('shape-slider-rotation')), findsNothing);
      expect(await _reveal(tester, 'shape-slider-sizeRatio'), findsOneWidget);
      expect(find.byKey(const ValueKey('shape-slider-sides')), findsNothing);
    });

    testWidgets('advanced sliders sit in a Fine tuning fold', (tester) async {
      _setView(tester);
      await tester.pumpWidget(_host(dark: false, scale: 1));
      await tester.pump();
      final fold = await _reveal(tester, 'shape-fine-tuning');
      expect(fold, findsOneWidget);
      expect(
        find.byKey(const ValueKey('shape-slider-exponent')).hitTestable(),
        findsNothing,
      );
      await tester.tap(find.text(S.shpFineTuning));
      await tester.pumpAndSettle();
      await _reveal(tester, 'shape-slider-exponent');
      expect(
        find.byKey(const ValueKey('shape-slider-exponent')).hitTestable(),
        findsOneWidget,
      );
      await _reveal(tester, 'shape-slider-smoothing');
      expect(
        find.byKey(const ValueKey('shape-slider-smoothing')).hitTestable(),
        findsOneWidget,
      );
    });

    testWidgets('Apply is off until something changes, Reset restores', (
      tester,
    ) async {
      _setView(tester);
      await tester.pumpWidget(_host(dark: true, scale: 1, initial: _hexagon));
      await tester.pump();
      expect(_applyEnabled(tester), isFalse);
      await _tapTile(tester, 'star');
      expect(_applyEnabled(tester), isTrue);
      await tester.tap(await _reveal(tester, 'shape-reset'));
      await tester.pump();
      expect(_applyEnabled(tester), isFalse);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('shape-tile-hexagon')),
          matching: find.byIcon(Icons.check_rounded),
        ),
        findsOneWidget,
      );
    });

    testWidgets('apply sends the shape and sliders stop at the safe limit', (
      tester,
    ) async {
      _setView(tester);
      PlateShapeSettings? applied;
      await tester.pumpWidget(
        _host(
          dark: false,
          scale: 1,
          initial: _hexagon,
          onApply: (s) => applied = s,
        ),
      );
      await tester.pump();
      // ask for a 45-degree turn: the slider stops where icons still fit
      await _reveal(tester, 'shape-slider-rotation');
      final rot = tester.widget<Slider>(
        find.descendant(
          of: find.byKey(const ValueKey('shape-slider-rotation')),
          matching: find.byType(Slider),
        ),
      );
      rot.onChanged!(45);
      await tester.pump();
      expect(find.text(S.shpLimited), findsOneWidget);
      await tester.tap(await _reveal(tester, 'shape-apply'));
      // the confirmation toast runs a 3 s timer: let it finish
      await tester.pump(const Duration(seconds: 4));
      expect(applied, isNotNull);
      expect(isSafeShape(applied!), isTrue);
      expect(applied!.rotation, lessThan(45));
    });

    testWidgets('the status line shows the fit percentage', (tester) async {
      _setView(tester);
      await tester.pumpWidget(_host(dark: false, scale: 1));
      await tester.pump();
      final pct = (safeRatio(defaultShape()) * 100).round();
      expect(find.text('  $pct%'), findsOneWidget);
      expect(find.text(S.shpFitsEvery), findsOneWidget);
    });

    testWidgets('back with changes asks to discard, cancel keeps the page', (
      tester,
    ) async {
      _setView(tester);
      await tester.pumpWidget(_host(dark: false, scale: 1));
      await tester.pump();
      await _tapTile(tester, 'star');
      tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
      await tester.pumpAndSettle();
      expect(find.text(S.shpDiscardTitle), findsOneWidget);
      await tester.tap(find.text(S.annulla));
      await tester.pumpAndSettle();
      expect(find.text(S.shpDiscardTitle), findsNothing);
      expect(find.byKey(const ValueKey('shape-sample')), findsOneWidget);
    });

    for (final lang in ['it', 'en', 'es', 'fr', 'de', 'pt']) {
      testWidgets('no overflow in $lang at text 1.3', (tester) async {
        _setView(tester);
        final before = S.current;
        addTearDown(() => S.current = before);
        S.current = stringsFor(lang);
        await tester.pumpWidget(
          _host(dark: true, scale: 1.3, initial: _hexagon),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        await _tapTile(tester, 'star');
        expect(tester.takeException(), isNull);
      });
    }
  });
}
