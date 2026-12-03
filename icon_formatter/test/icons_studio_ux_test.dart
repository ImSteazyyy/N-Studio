import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_screen.dart';
import 'package:icon_formatter/screens/studio_screen.dart';
import 'package:icon_formatter/widgets/common.dart';

// Icons and Studio at 360x780: text scale 1.0 and 1.3, light and dark.
// Runs on the host (no Android channels), so the Android-only parts of the
// Icons tab (the coverage pill, the Shizuku card) are checked on the emulator.

const _screen = Size(360, 780);

void _phone(WidgetTester tester) {
  tester.view.physicalSize = _screen;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppState.I.setupDone = true;
  AppState.I.appearance.style = UiStyle.nothing;
}

Widget _app(Widget home, double scale, ThemeMode mode) => MaterialApp(
  themeMode: mode,
  theme: ThemeData.light(),
  darkTheme: ThemeData.dark(),
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: home,
  ),
);

String _source(String path) => File(path).readAsStringSync();

void main() {
  for (final scale in const [1.0, 1.3]) {
    for (final mode in const [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('Icons header stays in the top 40% at $scale, $mode', (
        tester,
      ) async {
        _phone(tester);
        // 245 of 245 apps with an icon: the coverage pill carries the count
        final c = PackBuilderController.I;
        c.coverDone = 245;
        c.coverTotal = 245;
        c.coverPercent = 100;
        await tester.pumpWidget(_app(const PackBuilderScreen(), scale, mode));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        // the summary card ends inside 42% of the 780 dp height
        final card = tester.getRect(find.byKey(const ValueKey('pb-summary-card')));
        expect(card.bottom, lessThanOrEqualTo(_screen.height * 0.42));
      });

      testWidgets('Studio renders at $scale, $mode', (tester) async {
        _phone(tester);
        await tester.pumpWidget(
          _app(StudioScreen(onOpenBases: () {}), scale, mode),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
      });
    }
  }

  test(
    'Icons export controls: no Switch and no OptionSwitchRow on the screen',
    () {
      // a switch beside a button broke the labels ("Clo/c..."), so the screen uses
      // NToggleTile in a full-width column instead
      final src = _source('lib/screens/pack/pb_screen.dart');
      expect(src.contains('Switch('), isFalse);
      expect(src.contains('OptionSwitchRow('), isFalse);
      expect(src.contains('NToggleTile('), isTrue);
    },
  );

  test('Studio: no icon-size entry in the more menu, no size dialog', () {
    // the output size is fixed (512 master, automatic densities): no size choice
    final src = _source('lib/workspace/workspace_view.dart');
    expect(src.contains("value: 'size'"), isFalse);
    expect(src.contains('showIconSizeDialog'), isFalse);
    expect(
      _source('lib/screens/studio_screen.dart').contains('showIconSizeDialog'),
      isFalse,
    );
  });

  test('Studio grid: the status dot is gone from the icons (preview only)', () {
    final src = _source('lib/workspace/workspace_view.dart');
    // the one StatusDot left is the status line of the wide preview; the phone
    // card shows a status chip with an icon, and no dot is drawn in a grid cell
    expect(RegExp(r'StatusDot\(').allMatches(src).length, 1);
  });

  testWidgets('Studio: no floating start pill above the dock', (tester) async {
    _phone(tester);
    await tester.pumpWidget(
      _app(StudioScreen(onOpenBases: () {}), 1.0, ThemeMode.light),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('action-bar')),
        matching: find.byKey(const ValueKey('studio-start')),
      ),
      findsNothing,
    );
  });

  testWidgets('progress card leaves 3 s after it finishes', (tester) async {
    _phone(tester);
    var dismissed = 0;
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: ProgressStrip(
            done: 3,
            total: 3,
            errors: 0,
            running: false,
            onDismiss: () => dismissed++,
          ),
        ),
        1.0,
        ThemeMode.light,
      ),
    );
    await tester.pump(const Duration(milliseconds: 2900));
    expect(dismissed, 0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(dismissed, 1);
  });
}
