import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/preset_names.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/l10n/strings_it.dart';
import 'package:icon_formatter/services/light_dark_logic.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

// toSettings() calls the Rust bridge, which host tests do not start, so the
// Icons-tab look is checked on the LucentConfig the pack renders from.
const _dummy = TranslucentSettings(
  brightness: 0,
  frost: 0,
  transparency: 0,
  tint: 0,
  contrast: 0,
  border: 0,
  reflection: 0,
  depth: 0,
  shapeRatio: 0,
  exponent: 0,
  seed: 0,
);

void main() {
  final st = AppState.I;
  late Strings savedS;
  late List<StylePreset> savedPresets;
  late String savedPack;
  late StudioMode savedMode;

  setUp(() {
    savedS = S.current;
    savedPresets = st.presets;
    savedPack = st.packPresetId;
    savedMode = st.packMode;
    st.presets = builtInPresets(_dummy);
  });

  tearDown(() {
    S.current = savedS;
    st.presets = savedPresets;
    st.packPresetId = savedPack;
    st.packMode = savedMode;
  });

  group('Icons tab builds the Nothing preset', () {
    test(
      'the pack renders the Nothing preset with its two-tone glyph and shape',
      () {
        st.packMode = StudioMode.preset;
        st.packPresetId = 'nothingSq';
        // the look the pack renders with (see _packLook in pb_controller_generate.dart)
        final look = st.presetById(st.packPresetId).lucent!;
        expect(look.nothingTone, isTrue);
        expect(look.shape, LucentShape.squircle);
        expect(look.monochrome, isFalse);
      },
    );

    test(
      'the round Nothing preset keeps the circle and the two-tone glyph',
      () {
        final look = st.presetById('nothingCi').lucent!;
        expect(look.nothingTone, isTrue);
        expect(look.shape, LucentShape.circle);
      },
    );

    test(
      'light variant of the Nothing preset stays two-tone with a light plate',
      () {
        final look = st.presetById('nothingSq').lucent!;
        final light = lookInMode(look, dark: false);
        expect(light.nothingTone, isTrue);
        expect(light.shape, LucentShape.squircle);
        expect(light.dark, isFalse);
        // the Nothing looks use solid plates in both modes
        expect(light.backdropAlphaLight, closeTo(1, 1e-9));
        expect(
          lookInMode(look, dark: true).backdropAlphaDark,
          closeTo(1, 1e-9),
        );
      },
    );

    test('a plain colour preset does not turn the Nothing tone on', () {
      expect(st.presetById('sqColour').lucent!.nothingTone, isFalse);
    });
  });

  group('built-in preset names follow the current language', () {
    test('Nothing presets are named in English when the UI is English', () {
      S.current = stringsFor('en');
      expect(presetDisplayName(st.presetById('nothingCi')), 'Nothing round');
      expect(presetDisplayName(st.presetById('nothingSq')), 'Nothing');
    });

    test('the same presets read in Italian after switching back', () {
      S.current = stringsFor('en');
      expect(presetDisplayName(st.presetById('nothingCi')), 'Nothing round');
      S.current = stringsFor('it');
      expect(presetDisplayName(st.presetById('nothingCi')), 'Nothing rotondo');
    });
  });

  group('Nothing plate helper', () {
    test(
      'the line under the Dark/Light switch is written in every language',
      () {
        for (final code in ['it', 'en', 'es', 'fr', 'de', 'pt']) {
          expect(stringsFor(code).ldNothingHint, isNotEmpty, reason: code);
        }
        S.current = stringsFor('en');
        expect(
          S.ldNothingHint,
          'Dark plate for dark home screens, light plate for light ones. '
          'Use Light and dark icons in Export to ship both.',
        );
      },
    );
  });
}
