import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/services/light_dark_logic.dart';
import 'package:icon_formatter/src/rust/api/engine.dart' show IconPackApp;
import 'package:icon_formatter/widgets/n_components.dart';
import 'package:icon_formatter/widgets/option_switch_row.dart';

Widget _host(
  Widget body, {
  required double scale,
  required Brightness brightness,
}) => MaterialApp(
  theme: ThemeData(brightness: brightness, useMaterial3: true),
  builder: (ctx, child) => MediaQuery(
    data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(body: Center(child: body)),
);

void main() {
  group('light and dark icons: settings', () {
    test(
      'on by default, also for an export settings file without the key',
      () {
        expect(ExportSettings().lightDarkIcons, isTrue);
        final old = ExportSettings()..load({'size': 512});
        expect(old.lightDarkIcons, isTrue);
      },
    );

    test('the choice survives toJson and load', () {
      final saved = ExportSettings()..lightDarkIcons = false;
      final json =
          jsonDecode(jsonEncode(saved.toJson())) as Map<String, dynamic>;
      final back = ExportSettings()..load(json);
      expect(back.lightDarkIcons, isFalse);
      expect(json['lightDarkIcons'], isFalse);
    });
  });

  group('light and dark icons: which looks support it', () {
    test('every Lucent look supports light and dark plates', () {
      expect(supportsLightDark(null), isFalse);
      expect(supportsLightDark(LucentConfig()), isTrue);
      expect(supportsLightDark(LucentConfig()..nothingTone = true), isTrue);
      expect(supportsLightDark(LucentConfig()..monochrome = true), isTrue);
    });

    test('lookInMode flips the plate and keeps the rest of the look', () {
      final look = LucentConfig()
        ..nothingTone = true
        ..dark = true
        ..backdropAlphaLight = 0.5
        ..rim = 0.25;
      final light = lookInMode(look, dark: false);
      expect(light.dark, isFalse);
      expect(light.nothingTone, isTrue);
      expect(light.rim, 0.25);
      expect(light.backdropAlphaLight, closeTo(0.35, 1e-9));
      expect(light.backdropAlphaDark, look.backdropAlphaDark);
      // the source look is not changed
      expect(look.dark, isTrue);
    });

    test('an icon has no night version unless the export gives one', () {
      const app = IconPackApp(
        label: 'A',
        package: 'com.a',
        activity: '',
        png: 'a.png',
      );
      expect(app.nightPng, '');
    });
  });

  for (final light in [true, false]) {
    for (final scale in [1.0, 1.3]) {
      for (final supported in [true, false]) {
        testWidgets(
          'light and dark row, ${light ? 'light' : 'dark'} theme, text scale $scale, '
          '${supported ? 'two-tone look' : 'one-tone look'}, 360x780',
          (t) async {
            await t.binding.setSurfaceSize(const Size(360, 780));
            addTearDown(() => t.binding.setSurfaceSize(null));
            final changes = <bool>[];
            const key = ValueKey('test-lightdark-switch');
            await t.pumpWidget(
              _host(
                SizedBox(
                  width: 360 - 32,
                  child: OptionSwitchRow(
                    icon: Icons.brightness_6_rounded,
                    title: S.ldTitle,
                    subtitle: supported ? S.ldOff : S.ldUnsupported,
                    value: false,
                    enabled: supported,
                    onChanged: changes.add,
                    switchKey: key,
                  ),
                ),
                scale: scale,
                brightness: light ? Brightness.light : Brightness.dark,
              ),
            );
            await t.pumpAndSettle();
            expect(t.takeException(), isNull);
            expect(find.text(S.ldTitle), findsOneWidget);
            expect(
              find.text(supported ? S.ldOff : S.ldUnsupported),
              findsOneWidget,
            );
            // the row is an NToggleTile now: its onChanged is the switch's
            final sw = t.widget<NToggleTile>(find.byKey(key));
            if (supported) {
              expect(sw.onChanged, isNotNull);
              await t.tap(find.byKey(key));
              await t.pump();
              expect(changes, [true]);
            } else {
              // the reason stays on screen, the switch cannot be changed
              expect(sw.onChanged, isNull);
              expect(changes, isEmpty);
            }
          },
        );
      }
    }
  }
}
