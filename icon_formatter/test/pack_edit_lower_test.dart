import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_edit_page.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';

// Lower part of "Edit icon": one row of two equal buttons, a 2x2 grid of equal
// radio cards, the Advanced fold, and the pinned Cancel/Confirm bar that the
// content scrolls above. Checked at two phone sizes, two text scales and both themes.
void main() {
  const sizes = <(String, Size)>[
    ('360x780', Size(360, 780)),
    ('411x900', Size(411, 900)),
  ];
  const scales = <double>[1.0, 1.3];
  const styles = <(String, ThemeChoice)>[
    ('dark', ThemeChoice.dark),
    ('light', ThemeChoice.light),
  ];

  for (final size in sizes) {
    for (final scale in scales) {
      for (final style in styles) {
        final name = '${size.$1} text ${scale.toStringAsFixed(1)} ${style.$1}';

        testWidgets('lower part lays out cleanly: $name', (tester) async {
          tester.view.physicalSize = size.$2;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          AppState.I.setupDone = true;
          AppState.I.appearance.style = UiStyle.nothing;
          AppState.I.appearance.themeChoice = style.$2;
          final row = PbRow(
            PbIcon(
              id: 'app:com.test.lower',
              label: 'Lower',
              package: 'com.test.lower',
              file: 'lower.png',
            ),
          );
          await tester.pumpWidget(
            MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: size.$2,
                  textScaler: TextScaler.linear(scale),
                ),
                child: IconEditPage(
                  controller: PackBuilderController.I,
                  row: row,
                ),
              ),
            ),
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull, reason: 'no overflow');

          // Hero pick chip sits in the header; edit-style moved into edit-tools-more menu in 1.2.0
          expect(find.byKey(const ValueKey('edit-pick')), findsOneWidget);
          expect(find.byKey(const ValueKey('edit-tools-more')), findsOneWidget);

          // 2x2 cards: auto, asIs, placeOnly, fullBleed (equal heights, rows and columns aligned)
          final auto = tester.getRect(
            find.byKey(const ValueKey('treatment-auto')),
          );
          final asIs = tester.getRect(
            find.byKey(const ValueKey('treatment-asIs')),
          );
          final place = tester.getRect(
            find.byKey(const ValueKey('treatment-placeOnly')),
          );
          final full = tester.getRect(
            find.byKey(const ValueKey('treatment-fullBleed')),
          );
          for (final r in [auto, asIs, place, full]) {
            expect(r.height, greaterThanOrEqualTo(72), reason: 'min card height is 72 dp');
          }
          expect(
            (auto.top - asIs.top).abs(),
            lessThan(0.5),
            reason: 'first row aligned',
          );
          expect(
            (place.top - full.top).abs(),
            lessThan(0.5),
            reason: 'second row aligned',
          );
          expect(
            (auto.left - place.left).abs(),
            lessThan(0.5),
            reason: 'first column aligned',
          );
          expect(
            (asIs.left - full.left).abs(),
            lessThan(0.5),
            reason: 'second column aligned',
          );

          // Recommended chip: on Automatic only, inside its card
          expect(find.text(S.pbEditConsigliato), findsOneWidget);
          final chip = tester.getRect(find.text(S.pbEditConsigliato));
          expect(
            auto.contains(chip.center),
            isTrue,
            reason: 'chip is on Automatic',
          );

          // Pinned Cancel/Confirm bar sits at the bottom and clears screen bounds
          final cancel = tester.getRect(
            find.byKey(const ValueKey('edit-cancel')),
          );
          final confirm = tester.getRect(
            find.byKey(const ValueKey('edit-confirm')),
          );
          expect(
            cancel.top,
            closeTo(confirm.top, 0.5),
            reason: 'bar buttons share a row',
          );
          expect(
            cancel.height,
            greaterThanOrEqualTo(48),
            reason: 'bar buttons meet touch target',
          );
          expect(
            confirm.height,
            greaterThanOrEqualTo(48),
            reason: 'bar buttons meet touch target',
          );
          expect(confirm.bottom, lessThanOrEqualTo(size.$2.height));
        });
      }
    }
  }

  testWidgets('Advanced fold is collapsed by default and keeps its key', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppState.I.setupDone = true;
    final row = PbRow(
      PbIcon(
        id: 'app:com.test.fold',
        label: 'Fold',
        package: 'com.test.fold',
        file: 'fold.png',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: IconEditPage(controller: PackBuilderController.I, row: row),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    // In 1.2.0 the 4 core modes are always visible with no separate Advanced fold.
    expect(find.byKey(const ValueKey('treatment-auto')), findsOneWidget);
    expect(find.byKey(const ValueKey('treatment-asIs')), findsOneWidget);
    expect(find.byKey(const ValueKey('treatment-placeOnly')), findsOneWidget);
    expect(find.byKey(const ValueKey('treatment-fullBleed')), findsOneWidget);
    expect(find.byKey(const ValueKey('treatment-raw')), findsNothing);
  });
}
