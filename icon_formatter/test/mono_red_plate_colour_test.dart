import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';

/// Mirror of `argb_bytes` in rust/src/api/engine.rs: a 0xAARRGGBB value becomes
/// the [r, g, b, a] bytes the engine reads for a backdrop or a recolour.
List<int> argbToRgba(int v) => [
  (v >> 16) & 255,
  (v >> 8) & 255,
  v & 255,
  (v >> 24) & 255,
];

void main() {
  // Mono & Red: the preview and the export use the same red, #D71921. The
  // engine takes ARGB and returns RGBA bytes, so a swapped byte order would
  // show as a different colour in the export than in the preview.
  test('Mono & Red accent is one value in the tokens and in Appearance', () {
    expect(AppTokens.light.accentRed, Color(Appearance.nothingRed));
    expect(AppTokens.dark.accentRed, Color(Appearance.nothingRed));
    expect(Appearance().accentColor, Color(Appearance.nothingRed));
  });

  test('the red reaches the engine as the same RGB, opaque', () {
    expect(Appearance.nothingRed, 0xFFD71921);
    expect(argbToRgba(Appearance.nothingRed), [0xD7, 0x19, 0x21, 0xFF]);
    final c = AppTokens.light.accentRed;
    expect(
      [
        (c.r * 255).round(),
        (c.g * 255).round(),
        (c.b * 255).round(),
        (c.a * 255).round(),
      ],
      [0xD7, 0x19, 0x21, 0xFF],
    );
  });

  // The pack colour is no longer a setting. An old saved colour is ignored
  // on load and is not written back.
  test('an old saved pack colour is ignored and not written again', () {
    final ex = ExportSettings()
      ..load({'packName': 'Mine', 'packAccent': 0xFF112233});
    expect(ex.packName, 'Mine');
    expect(ex.toJson().containsKey('packAccent'), isFalse);
  });
}
