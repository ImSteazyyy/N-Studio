import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/app/preset_names.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/storage.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/settings_screen.dart';
import 'package:icon_formatter/screens/setup_screen.dart';
import 'package:icon_formatter/widgets/tour2_visibility.dart';

// Settings > Processing, the first-run hints and the tour's last page.
// Runs on the host: no Android channels, so the permissions page is skipped.
const t0 = TranslucentSettings(
  brightness: 0.5,
  frost: 0.5,
  transparency: 0,
  tint: 0,
  contrast: 0.5,
  border: 0.6,
  reflection: 0.45,
  depth: 0.5,
  shapeRatio: 0.93,
  exponent: 4.25,
  seed: 7,
);

void setView(WidgetTester tester, {Size size = const Size(390, 844)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(() => S.current = stringsFor('it'));
  addTearDown(() => requestedTab.value = null);
  final a = AppState.I.appearance;
  AppState.I.setupDone = false;
  a.themeChoice = ThemeChoice.dark;
  a.syncLight();
}

Widget wrap(Widget home, {double scale = 1}) => MaterialApp(
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: home,
  ),
);

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tmp = await Directory.systemTemp.createTemp('ux1a2_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tmp.path,
        );
    await AppPaths.init();
  });

  group('Settings > Processing', () {
    for (final scale in const [1.0, 1.3]) {
      for (final style in UiStyle.values) {
        testWidgets(
          'no duplicated cut-out controls, advanced collapsed at $scale in $style',
          (tester) async {
            setView(tester);
            AppState.I.appearance.style = style;
            await tester.pumpWidget(
              wrap(
                SettingsScreen(initial: SettingsCat.processing),
                scale: scale,
              ),
            );
            await tester.pump(const Duration(milliseconds: 400));
            expect(tester.takeException(), isNull);
            // Automatic / Sensitivity / enclosed background live only in Icon style
            expect(find.text(S.sensibilita), findsNothing);
            expect(find.text(S.rimuoviSfondoRacchiusoBuchi), findsNothing);
            expect(find.text(S.presetStile), findsNothing);
            expect(
              find.byKey(const ValueKey('processing-fine-tune')),
              findsOneWidget,
            );
            // the engine details are developer-only: not shown in normal mode
            expect(
              find.byKey(const ValueKey('processing-advanced')),
              findsNothing,
            );
            expect(find.textContaining('remove.bg'), findsNothing);
            expect(
              find.byKey(const ValueKey('processors-choice')),
              findsNothing,
            );
            expect(tester.takeException(), isNull);
          },
        );
      }
    }

    testWidgets('processing has no processor, cut-out or size controls', (
      tester,
    ) async {
      setView(tester);
      final st = AppState.I;
      await tester.pumpWidget(
        wrap(SettingsScreen(initial: SettingsCat.processing)),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('processors-choice')), findsNothing);
      // the worker count is automatic whatever was saved
      expect(st.threads, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('developer mode shows the advanced engine details', (
      tester,
    ) async {
      setView(tester);
      AppState.I.developerMode = true;
      addTearDown(() => AppState.I.developerMode = false);
      await tester.pumpWidget(
        wrap(SettingsScreen(initial: SettingsCat.processing)),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('processing-advanced')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Extras is a bottom tab now, not a Settings row', (
      tester,
    ) async {
      setView(tester);
      await tester.pumpWidget(wrap(const SettingsScreen()));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const ValueKey('cat-extras')), findsNothing);
      // the other rows stay where they were
      expect(find.byKey(const ValueKey('cat-export')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('built-in preset names are localised, user names are kept', () {
      S.current = stringsFor('en');
      final sq = StylePreset(
        id: 'sqColour',
        name: 'Quadrato',
        builtIn: true,
        params: t0,
      );
      expect(presetDisplayName(sq), 'Squircle · Colour');
      final mine = StylePreset(id: 'p1', name: 'Mio', params: t0);
      expect(presetDisplayName(mine), 'Mio');
      S.current = stringsFor('it');
    });
  });

  group('tour', () {
    testWidgets('four slides; the last one finishes the tour', (tester) async {
      setView(tester, size: const Size(360, 640));
      await tester.pumpWidget(wrap(const OnboardingScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Scontornamento Intelligente & 1:1'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tour-next')));
      await tester.pumpAndSettle();
      expect(find.text('AI Icon Enhancer'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tour-next')));
      await tester.pumpAndSettle();
      expect(find.text('For Nothing Launcher & Lucent'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tour-next')));
      await tester.pumpAndSettle();
      expect(find.text('Revisione Rapida & Pack Parziali'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('tour-next')));
      await tester.pumpAndSettle();
      expect(AppState.I.setupDone, isTrue);
      AppState.I.setupDone = false;
    });
  });
}
