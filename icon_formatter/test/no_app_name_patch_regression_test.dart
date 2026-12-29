import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/icon_theme_engine.dart';

void main() {
  test('Production pack theme controller has no per-app name patches or native batch bypass', () {
    final controller = File('lib/screens/pack/pb_controller.dart').readAsStringSync();
    final theme = File('lib/screens/pack/pb_controller_theme.dart').readAsStringSync();

    expect(controller.contains('icon_profile_render.dart'), isFalse);
    expect(theme.contains('icon_profile_render.dart'), isFalse);
    expect(theme.contains('localIconProfile'), isFalse);
    expect(theme.contains('applyLocalIconProfile'), isFalse);
    expect(theme.contains('com.google.android.apps.maps'), isFalse);
    expect(theme.contains('com.brave.browser'), isFalse);
    expect(theme.contains('myfritz'), isFalse);
  });

  test('Default Lucent plates use matching 22% alpha (0x38)', () {
    expect(kDefaultDarkPlateAlpha, 0x38);
    expect(kDefaultLightPlateAlpha, 0x38);
  });
}
