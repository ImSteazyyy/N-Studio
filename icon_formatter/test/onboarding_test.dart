import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/setup_screen.dart';

// Runs on the host (no Android channels): the permissions block is not shown.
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

void main() {
  for (final scale in [1.0, 1.3]) {
    for (final dark in [false, true]) {
      final tag = 'scale $scale, ${dark ? 'dark' : 'light'}';

      testWidgets('tour has four slides and finishes ($tag)', (
        tester,
      ) async {
        _phone(tester, scale: scale, dark: dark);
        final st = AppState.I;
        st.setupDone = false;

        await tester.pumpWidget(const MaterialApp(home: OnboardingScreen()));
        expect(find.text('Scontornamento Intelligente & 1:1'), findsOneWidget);
        expect(find.text(S.tourIndietro), findsNothing);
        expect(find.text(S.tourSalta), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('tour-next')));
        await tester.pumpAndSettle();
        expect(find.text('AI Icon Enhancer'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('tour-next')));
        await tester.pumpAndSettle();
        expect(find.text('For Nothing Launcher & Lucent'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('tour-next')));
        await tester.pumpAndSettle();
        expect(find.text('Revisione Rapida & Pack Parziali'), findsOneWidget);
        // Skip stays on the last slide too
        expect(find.text(S.tourSalta), findsOneWidget);
        expect(find.text(S.tourInizia), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('tour-next')));
        await tester.pump();
        expect(st.setupDone, isTrue);
        st.setupDone = false;
      });

      testWidgets('skip is offered on every slide ($tag)', (tester) async {
        _phone(tester, scale: scale, dark: dark);
        final st = AppState.I;
        st.setupDone = false;
        await tester.pumpWidget(const MaterialApp(home: OnboardingScreen()));
        await tester.tap(find.byKey(const ValueKey('tour-next')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('tour-skip')));
        await tester.pump();
        expect(st.setupDone, isTrue);
        st.setupDone = false;
      });
    }
  }
}
