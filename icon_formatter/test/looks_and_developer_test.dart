import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/settings_screen.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/widgets/common.dart';
import 'package:icon_formatter/widgets/display_fx.dart';

void _phone(WidgetTester tester, {double scale = 1.0, bool dark = false}) {
  tester.view.physicalSize = const Size(360, 780) * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  tester.platformDispatcher.platformBrightnessTestValue = dark
      ? Brightness.dark
      : Brightness.light;
  addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
}

/// Restores the global state the tests touch.
void _reset() {
  final st = AppState.I;
  st.appearance.dotMatrix = false;
  st.appearance.glyphGlow = false;
  st.appearance.animations = true;
  st.developerMode = false;
  st.devCutoutNotes = false;
  st.showFps = false;
}

/// The defaults AppState.load() sets (no storage in tests), as the screen tests do.
void _loadDefaults() {
  final st = AppState.I;
  st.defaultTranslucent = const TranslucentSettings(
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
  st.defaultPlacement = const PlacementSettings(
    glyphRatio: 0.7,
    areaRatio: 0.7,
    centerX: 0.5,
    centerY: 0.5,
    areaFit: false,
    scaleMul: 1,
    offsetX: 0,
    offsetY: 0,
  );
  st.defaultSegment = SegmentSettings(
    mode: SegMode.values.first,
    tolerance: 0.1,
    removeHoles: false,
    refineEdges: false,
  );
  st.segment = st.defaultSegment;
  st.packSegment = st.defaultSegment;
  st.presets = builtInPresets(st.defaultTranslucent);
}

/// Scrolls the settings list until [f] is on screen.
Future<void> _scrollTo(WidgetTester tester, Finder f) async {
  await tester.scrollUntilVisible(
    f,
    120,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(_loadDefaults);
  setUp(_reset);

  group('defaults and persistence', () {
    test('dot-matrix and glyph glow are off by default', () {
      final a = Appearance();
      expect(a.dotMatrix, isFalse);
      expect(a.glyphGlow, isFalse);
    });

    test('legacy dotMatrix stays false on load while glyphGlow persists', () {
      final a = Appearance()
        ..dotMatrix = true
        ..glyphGlow = true;
      final b = Appearance()..load(a.toJson());
      expect(b.dotMatrix, isFalse);
      expect(b.glyphGlow, isTrue);
    });

    test(
      'developer mode is off by default and stays out of the backup file',
      () {
        final st = AppState.I;
        expect(st.developerMode, isFalse);
        st.developerMode = true;
        expect(st.toJson()['developerMode'], isTrue);
        expect(st.backupJson().contains('developerMode'), isFalse);
      },
    );
  });

  group('developer mode', () {
    test('seven taps on the version unlock it; the sixth tap leaves one', () {
      final st = AppState.I;
      expect(st.devTapsLeft, 7);
      for (var i = 0; i < 6; i++) {
        expect(st.tapVersionForDeveloper(), isFalse);
      }
      expect(st.devTapsLeft, 1);
      expect(st.developerMode, isFalse);
      expect(st.tapVersionForDeveloper(), isTrue);
      expect(st.developerMode, isTrue);
      expect(st.devTapsLeft, 0);
    });

    test('hiding turns the group off and the taps start over', () {
      final st = AppState.I;
      st.developerMode = true;
      st.devCutoutNotes = true;
      st.hideDeveloperOptions();
      expect(st.developerMode, isFalse);
      expect(st.devCutoutNotes, isFalse);
      expect(st.devTapsLeft, 7);
    });
  });

  group('glyph glow and dot matrix', () {
    testWidgets('glow is not drawn by default, and is drawn once switched on', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: GlyphGlow(child: SizedBox(width: 60, height: 60)),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byType(GlyphGlow),
          matching: find.byType(DecoratedBox),
        ),
        findsNothing,
      );

      AppState.I.update(() => AppState.I.appearance.glyphGlow = true);
      await tester.pump();
      final box = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(GlyphGlow),
          matching: find.byType(DecoratedBox),
        ),
      );
      final shadow = (box.decoration as BoxDecoration).boxShadow!.single;
      expect(shadow.blurRadius, AppGlow.blur);
    });

    testWidgets('power saving (animations off) stops the glow', (tester) async {
      _phone(tester);
      AppState.I.update(() => AppState.I.appearance.glyphGlow = true);
      AppState.I.update(() => AppState.I.appearance.animations = false);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: GlyphGlow(child: SizedBox(width: 60, height: 60)),
          ),
        ),
      );
      expect(
        find.descendant(
          of: find.byType(GlyphGlow),
          matching: find.byType(DecoratedBox),
        ),
        findsNothing,
      );
    });

    testWidgets('large titles always use Inter even with legacy dotMatrix flag', (
      tester,
    ) async {
      _phone(tester);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: LargeHeader('Icons'))),
      );
      TextStyle? style() => tester.widget<Text>(find.text('Icons')).style;
      expect(style()?.fontFamily, isNot('Doto'));
      AppState.I.update(() => AppState.I.appearance.dotMatrix = true);
      await tester.pump();
      expect(style()?.fontFamily, 'InstrumentSerif');
      expect(tester.takeException(), isNull);
    });
    test('the large title token uses InstrumentSerif and never Doto', () {
      const c = Color(0xFF000000);
      expect(
        UiText.largeTitle(nothing: true, dotMatrix: true, color: c).fontFamily,
        'InstrumentSerif',
      );
      expect(
        UiText.largeTitle(nothing: true, dotMatrix: false, color: c).fontFamily,
        'InstrumentSerif',
      );
      expect(
        UiText.dotNumber(fontSize: 16, color: c).fontFamily,
        'Inter',
      );
      expect(
        UiText.largeTitle(
          nothing: false,
          dotMatrix: false,
          color: c,
        ).fontWeight,
        FontWeight.w800,
      );
    });
  });

  for (final scale in [1.0, 1.3]) {
    for (final dark in [false, true]) {
      final tag = 'scale $scale, ${dark ? 'dark' : 'light'}';

      testWidgets('settings: looks are off by default and toggle ($tag)', (
        tester,
      ) async {
        _phone(tester, scale: scale, dark: dark);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SettingsScreen(initial: SettingsCat.appearance),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(AppState.I.appearance.dotMatrix, isFalse);
        expect(AppState.I.appearance.glyphGlow, isFalse);
        expect(find.text(S.dotMatrixTitle), findsNothing);

        await _scrollTo(tester, find.text(S.glyphGlowTitle));
        await tester.tap(find.text(S.glyphGlowTitle));
        await tester.pumpAndSettle();
        expect(AppState.I.appearance.glyphGlow, isTrue);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'settings: seven taps on the version unlock developer options and hide them again ($tag)',
        (tester) async {
          _phone(tester, scale: scale, dark: dark);
          await tester.pumpWidget(
            MaterialApp(home: Scaffold(body: SettingsScreen())),
          );
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('dev-hide')), findsNothing);

          await _scrollTo(
            tester,
            find.byKey(const ValueKey('settings-version')),
          );
          for (var i = 0; i < 7; i++) {
            await tester.tap(find.byKey(const ValueKey('settings-version')));
            await tester.pump();
          }
          await tester.pumpAndSettle();
          expect(AppState.I.developerMode, isTrue);
          await _scrollTo(tester, find.byKey(const ValueKey('dev-hide')));
          expect(find.byKey(const ValueKey('dev-clear-cache')), findsOneWidget);

          await tester.tap(find.byKey(const ValueKey('dev-hide')));
          await tester.pumpAndSettle();
          expect(AppState.I.developerMode, isFalse);
          expect(find.byKey(const ValueKey('dev-hide')), findsNothing);
          // let the toasts of the taps finish their timers
          await tester.pump(const Duration(seconds: 6));
        },
      );
    }
  }
}
