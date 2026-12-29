import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/icon_profile_render.dart';
import 'package:icon_formatter/services/icon_theme_engine.dart';

void main() {
  test('Default plates have matching alpha', () {
    expect(kDefaultDarkPlateAlpha, 0x38);
    expect(kDefaultLightPlateAlpha, 0x38);
  });
  test('Profiles match only known apps', () {
    expect(localIconProfile('com.google.android.apps.maps', ''), LocalIconProfile.maps);
    expect(localIconProfile('com.brave.browser', ''), LocalIconProfile.coloredPlate);
    expect(localIconProfile('unknown', 'Other'), isNull);
  });
  test('Map rendering preserves alpha and black outlines', () {
    final src = Uint8List(16 * 16 * 4);
    for (var i = 0; i < 16 * 16; i++) {
      src[i * 4 + 3] = 255;
    }
    src[4] = 230; src[5] = 190; src[6] = 40;
    final result = renderLocalProfile(src, 16, 16, LocalIconProfile.maps,
        false, [0, 0, 0, 56])!;
    expect(result[3], 255);
    expect(result[4], lessThan(src[4]));
    expect(result[8], 0);
    expect(result[7], 255);
  });
  test('Ambiguous plate is left for review', () {
    final src = Uint8List(16 * 16 * 4)..fillRange(0, 16 * 16 * 4, 255);
    expect(renderLocalProfile(src, 16, 16, LocalIconProfile.coloredPlate,
        false, [246, 246, 248, 56]), isNull);
  });
  test('Connected coloured plate becomes translucent', () {
    final src = Uint8List(16 * 16 * 4);
    for (var i = 0; i < 16 * 16; i++) {
      src[i * 4] = 240; src[i * 4 + 1] = 90;
      src[i * 4 + 2] = 20; src[i * 4 + 3] = 255;
    }
    final center = (8 * 16 + 8) * 4;
    src[center] = 0; src[center + 1] = 0; src[center + 2] = 0;
    final result = renderLocalProfile(src, 16, 16,
        LocalIconProfile.coloredPlate, false, [246, 246, 248, 56])!;
    expect(result[3], 56);
    expect(result[center], 0);
    expect(result[center + 3], 255);
  });
}
