import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/custom_widget/cw_format.dart';
import 'package:icon_formatter/custom_widget/cw_model.dart';

// Model of the custom widget: JSON round trip against the shared fixture,
// clamping of damaged numbers, unknown kinds, and the token formatter.

Map<String, Object?> _fixture() => jsonDecode(
  File('test/fixtures/custom_widget_v1.json').readAsStringSync(),
) as Map<String, Object?>;

void main() {
  group('CwWidget JSON', () {
    test('the fixture reads and writes back unchanged', () {
      final json = _fixture();
      final w = CwWidget.fromJson(json);
      expect(w.toJson(), json);
      expect(CwWidget.fromJson(w.toJson()), w);
    });

    test('the fixture holds every layer kind', () {
      final kinds = CwWidget.fromJson(
        _fixture(),
      ).layers.map((l) => l.kind).toSet();
      expect(kinds, {CwLayerKind.shape, CwLayerKind.text, CwLayerKind.progress});
    });

    test('a layer with missing keys takes the defaults', () {
      final l = CwLayer.fromJson({'id': 'x', 'kind': 'image'});
      expect(l.kind, CwLayerKind.image);
      expect(l.w, 0.8);
      expect(l.op, 1);
      expect(l.font, CwFont.doto);
    });

    test('numbers outside their range are clamped', () {
      final l = CwLayer.fromJson({
        'id': 'x',
        'kind': 'shape',
        'x': 4,
        'y': -2,
        'op': 9,
        'rot': 720,
        'size': -1,
      });
      expect(l.x, 1);
      expect(l.y, 0);
      expect(l.op, 1);
      expect(l.rot, 360);
      expect(l.size, 0);
    });

    test('an unknown kind or enum name falls back, it does not throw', () {
      final l = CwLayer.fromJson({
        'id': 'x',
        'kind': 'hologram',
        'font': 'comic',
        'align': 'justify',
      });
      expect(l.kind, CwLayerKind.text);
      expect(l.font, CwFont.doto);
      expect(l.align, CwAlign.center);
    });

    test('the grid size is clamped to 1..4 cells', () {
      final w = CwWidget.fromJson({'id': 'a', 'cols': 9, 'rows': 0});
      expect(w.cols, 4);
      expect(w.rows, 1);
    });

    test('layers beyond the limit are dropped', () {
      final layers = [
        for (var i = 0; i < kCwMaxLayers + 5; i++) {'id': '$i', 'kind': 'shape'},
      ];
      final w = CwWidget.fromJson({'id': 'a', 'layers': layers});
      expect(w.layers.length, kCwMaxLayers);
    });

    test('copyWith changes one field and keeps the rest', () {
      final w = CwWidget.fromJson(_fixture());
      final renamed = w.copyWith(name: 'Other');
      expect(renamed.name, 'Other');
      expect(renamed.layers, w.layers);
      expect(renamed == w, isFalse);
    });

    test('a layer edit makes the widgets differ, an identical copy equals', () {
      final w = CwWidget.fromJson(_fixture());
      final moved = w.copyWith(
        layers: [w.layers.first.copyWith(x: 0.2), ...w.layers.skip(1)],
      );
      expect(moved == w, isFalse);
      expect(CwWidget.fromJson(w.toJson()) == w, isTrue);
    });
  });

  group('cwFormat', () {
    // Tuesday 3 March 2026, 19:08:09
    final now = DateTime(2026, 3, 3, 19, 8, 9);

    test('the clock tokens use the template, not the device setting', () {
      expect(cwFormat('{HH}:{mm}', now), '19:08');
      expect(cwFormat('{hh}:{mm} {a}', now), '07:08 PM');
      expect(cwFormat('{h}:{mm}', now), '7:08');
      expect(cwFormat('{H}', now), '19');
      expect(cwFormat('{ss}', now), '09');
    });

    test('midnight and noon are 12 in the 12-hour clock', () {
      expect(cwFormat('{h} {a}', DateTime(2026, 1, 1, 0)), '12 AM');
      expect(cwFormat('{h} {a}', DateTime(2026, 1, 1, 12)), '12 PM');
    });

    test('date and weekday tokens', () {
      expect(cwFormat('{ddd} {d}', now), 'Tue 3');
      expect(cwFormat('{dddd} {dd}', now), 'Tuesday 03');
      expect(cwFormat('{MMM} {MM} {M}', now), 'Mar 03 3');
      expect(cwFormat('{MMMM}', now), 'March');
      expect(cwFormat('{yyyy} {yy}', now), '2026 26');
    });

    test('Sunday is the seventh day', () {
      expect(cwFormat('{ddd}', DateTime(2026, 3, 8)), 'Sun');
    });

    test('battery is the percent, clamped to 0..100', () {
      expect(cwFormat('{bat}%', now, battery: 64), '64%');
      expect(cwFormat('{bat}', now, battery: 150), '100');
      expect(cwFormat('{bat}', now, battery: -3), '0');
    });

    test('unknown tokens and plain text are kept as written', () {
      expect(cwFormat('{foo} {HH}h', now), '{foo} 19h');
      expect(cwFormat('no tokens', now), 'no tokens');
      expect(cwFormat('{}', now), '{}');
    });

    test('the refresh checks find the clock and the battery', () {
      expect(cwHasTimeTokens('{HH}:{mm}'), isTrue);
      expect(cwHasTimeTokens('{ddd} {d}'), isFalse);
      expect(cwHasBatteryToken('{bat}%'), isTrue);
      expect(cwHasBatteryToken('{HH}'), isFalse);
    });
  });
}
