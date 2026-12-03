import 'dart:math';

import 'package:flutter/material.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/extras/extras_logic.dart';
import 'package:icon_formatter/services/pack_suggest.dart';
import 'package:icon_formatter/src/rust/api/engine.dart' show AppfilterItem, TranslucentSettings;

const _defaults = TranslucentSettings(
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

StylePreset _preset(String name, {double brightness = 0.7}) => StylePreset(
  id: 'u$name',
  name: name,
  params: TranslucentSettings(
    brightness: brightness,
    frost: 0.25,
    transparency: 0.5,
    tint: -0.5,
    contrast: 0.5,
    border: 0.5,
    reflection: 0.5,
    depth: 0.5,
    shapeRatio: 0.9,
    exponent: 5,
    seed: 42,
  ),
);

void main() {
  group('dock picks', () {
    test('adds up to the slot count, then refuses more', () {
      var picks = <String>[];
      for (final a in ['a', 'b', 'c', 'd', 'e']) {
        picks = dockToggle(picks, a, 4);
      }
      expect(picks, ['a', 'b', 'c', 'd']);
    });

    test('a tapped pick is removed, the list is not mutated', () {
      const before = ['a', 'b'];
      final after = dockToggle(before, 'a', 5);
      expect(after, ['b']);
      expect(before, ['a', 'b']);
    });

    test('move takes the final index', () {
      expect(dockMove(['a', 'b', 'c'], 0, 3), ['b', 'c', 'a']);
      expect(dockMove(['a', 'b', 'c'], 2, 0), ['c', 'a', 'b']);
      expect(dockMove(['a', 'b', 'c'], 1, 1), ['a', 'b', 'c']);
    });
  });

  group('suggestions for missing icons', () {
    const maps = CandidateIcon(id: 'g1', label: 'Maps', package: 'com.google.android.apps.maps');
    const mail = CandidateIcon(id: 'g2', label: 'Mail', package: 'com.example.mail');

    test('the best name match comes first', () {
      final out = suggestForMissing(
        missing: const [MissingApp(key: 'pkg:com.google.android.apps.maps', label: 'Maps', package: 'com.google.android.apps.maps')],
        candidates: const [mail, maps],
      );
      final picks = out['pkg:com.google.android.apps.maps']!;
      expect(picks.first.candidate.id, 'g1');
    });

    test('an icon that wins for one app is not offered to the next', () {
      final out = suggestForMissing(
        missing: const [
          MissingApp(key: 'a', label: 'Maps', package: 'com.google.android.apps.maps'),
          MissingApp(key: 'b', label: 'Maps Lite', package: 'com.google.android.apps.maps.lite'),
        ],
        candidates: const [maps, mail],
      );
      expect(out['a']!.first.candidate.id, 'g1');
      expect(out['b']!.map((s) => s.candidate.id), isNot(contains('g1')));
    });

    test('ids already used by the pack are skipped; no match gives an empty list', () {
      final out = suggestForMissing(
        missing: const [MissingApp(key: 'x', label: 'Maps', package: 'com.google.android.apps.maps')],
        candidates: const [maps],
        usedIds: const {'g1'},
      );
      expect(out['x'], isEmpty);
    });
  });

  group('pack inspector', () {
    test('density counts from drawable and mipmap folders', () {
      final counts = densityCoverage([
        'drawable-xxhdpi/a.png',
        'drawable-xxhdpi/b.png',
        'mipmap-mdpi/c.png',
        'root/d.png',
        'drawable-hdpi\\e.png',
      ]);
      expect(counts, {'mdpi': 1, 'hdpi': 1, 'xxhdpi': 2});
      expect(counts.keys.first, 'mdpi');
    });

    test('package of a component, with or without an activity', () {
      expect(packageOfComponent('com.a.b/.Main'), 'com.a.b');
      expect(packageOfComponent('com.a.b'), 'com.a.b');
    });

    test('unmatched entries and search by name', () {
      const items = [
        AppfilterItem(component: 'com.x/.Main', drawable: 'x_main'),
        AppfilterItem(component: 'com.installed/.A', drawable: 'ok'),
        AppfilterItem(component: 'com.other/.Clock', drawable: 'clock'),
      ];
      final unmatched = unmatchedEntries(items, {'com.installed'});
      expect(unmatched.map((e) => e.component), ['com.x/.Main', 'com.other/.Clock']);
      expect(searchEntries(unmatched, 'CLOCK').map((e) => e.drawable), ['clock']);
      expect(searchEntries(unmatched, '  '), hasLength(2));
      expect(searchEntries(unmatched, 'zzz'), isEmpty);
    });
  });

  group('preset code', () {
    test('round trip keeps the name and the translucent values', () {
      final code = presetCode([_preset('Notte')])!;
      expect(code, startsWith(presetCodePrefix));
      expect(code.length, lessThanOrEqualTo(presetCodeMaxChars));
      final back = presetsFromCode(code, _defaults);
      expect(back, hasLength(1));
      expect(back.first.name, 'Notte');
      expect(back.first.params.brightness, closeTo(0.7, 1e-9));
      expect(back.first.params.tint, closeTo(-0.5, 1e-9));
      expect(back.first.params.seed, 42);
    });

    test('surrounding spaces from a paste are accepted', () {
      final code = presetCode([_preset('Chiaro')])!;
      expect(presetsFromCode('  $code\n', _defaults).first.name, 'Chiaro');
    });

    test('a code over the size cap is not made', () {
      // random names do not compress, so the code gets long
      final rnd = Random(7);
      String word() => String.fromCharCodes([for (var k = 0; k < 40; k++) 97 + rnd.nextInt(26)]);
      final many = [for (var i = 0; i < 60; i++) _preset(word(), brightness: rnd.nextDouble())];
      expect(presetCode(many), isNull);
    });

    test('bad text is a FormatException', () {
      expect(() => presetsFromCode('hello', _defaults), throwsFormatException);
      expect(() => presetsFromCode('$presetCodePrefix!!!', _defaults), throwsFormatException);
      expect(() => presetsFromCode('${presetCodePrefix}AAAA', _defaults), throwsFormatException);
      expect(() => presetsFromCode(presetCodePrefix + 'A' * 2500, _defaults), throwsFormatException);
    });
  });

  test('wallpaper colours come from the tokens of the chosen mode', () {
    final dark = wallpaperColours(dark: true);
    final light = wallpaperColours(dark: false);
    expect(dark, hasLength(2));
    expect(dark.first, isNot(equals(light.first)));
    expect(light.first, isA<Color>());
  });
}
