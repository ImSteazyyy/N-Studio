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

          // Change and Customise: one row, equal widths, 12 dp gap
          final pick = tester.getRect(find.byKey(const ValueKey('edit-pick')));
          final style2 = tester.getRect(
            find.byKey(const ValueKey('edit-style')),
          );
          expect(
            (pick.top - style2.top).abs(),
            lessThan(0.5),
            reason: 'same row',
          );
          expect(
            (pick.width - style2.width).abs(),
            lessThan(0.5),
            reason: 'equal widths',
          );
          expect(
            style2.left - pick.right,
            closeTo(12, 0.5),
            reason: '12 dp gap',
          );

          // 2x2 cards: equal heights, rows and columns aligned
          final auto = tester.getRect(
            find.byKey(const ValueKey('treatment-auto')),
          );
          final asIs = tester.getRect(
            find.byKey(const ValueKey('treatment-asIs')),
          );
          final plate = tester.getRect(
            find.byKey(const ValueKey('treatment-plateColor')),
          );
          final full = tester.getRect(
            find.byKey(const ValueKey('treatment-fullBleed')),
          );
          for (final r in [auto, asIs, plate, full]) {
            expect(r.height, closeTo(104, 0.5), reason: 'card height is 104 dp');
          }
          expect(
            (auto.top - asIs.top).abs(),
            lessThan(0.5),
            reason: 'first row aligned',
          );
          expect(
            (plate.top - full.top).abs(),
            lessThan(0.5),
            reason: 'second row aligned',
          );
          expect(
            (auto.left - plate.left).abs(),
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

          // scroll to the end: the last card clears the pinned Cancel/Confirm bar
          await tester.drag(
            find.byType(Scrollable).first,
            const Offset(0, -160),
          );
          await tester.pump();
          await tester.ensureVisible(find.byKey(const ValueKey('edit-more')));
          await tester.tap(find.byKey(const ValueKey('edit-more')));
          await tester.pump();
          final list = tester.state<ScrollableState>(
            find.byType(Scrollable).first,
          );
          list.position.jumpTo(list.position.maxScrollExtent);
          await tester.pump();
          expect(
            tester.takeException(),
            isNull,
            reason: 'no overflow after expanding',
          );
          final last = tester.getRect(
            find.byKey(const ValueKey('treatment-raw')),
          );
          final cancel = tester.getRect(
            find.byKey(const ValueKey('edit-cancel')),
          );
          final confirm = tester.getRect(
            find.byKey(const ValueKey('edit-confirm')),
          );
          expect(
            last.bottom,
            lessThan(cancel.top),
            reason: 'last card is above the bar',
          );
          expect(
            cancel.top,
            closeTo(confirm.top, 0.5),
            reason: 'bar buttons share a row',
          );
          expect(
            cancel.height,
            closeTo(52, 0.5),
            reason: 'bar buttons are 52 dp',
          );
          expect(
            confirm.height,
            closeTo(52, 0.5),
            reason: 'bar buttons are 52 dp',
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
    expect(find.byKey(const ValueKey('treatment-placeOnly')), findsNothing);
    expect(find.byKey(const ValueKey('treatment-raw')), findsNothing);
    await tester.ensureVisible(find.byKey(const ValueKey('edit-more')));
          await tester.tap(find.byKey(const ValueKey('edit-more')));
    await tester.pump();
    expect(find.byKey(const ValueKey('treatment-placeOnly')), findsOneWidget);
    expect(find.byKey(const ValueKey('treatment-raw')), findsOneWidget);
  });
}
