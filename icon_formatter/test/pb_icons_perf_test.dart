import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/screens/pack/pb_screen.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

/// The Icons tab with thousands of apps: the grids are lazy, so only the
/// cards on screen are built, and scrolling builds only the new ones.
void main() {
  final c = PackBuilderController.I;

  PbRow row(int i) => PbRow(PbIcon(id: 'app:pkg$i', label: 'App $i', package: 'pkg.$i'))
    ..generatedId = 'g$i'
    ..auto = MatchState.confident;

  int builtCards(WidgetTester tester) => tester
      .widgetList(find.byWidgetPredicate((w) => w.key is ValueKey && '${(w.key as ValueKey).value}'.startsWith('pb-card-')))
      .length;

  testWidgets('3000 rows: only the visible cards are built, and scrolling keeps it bounded', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppState.I.setupDone = true;
    c.rows
      ..clear()
      ..addAll([for (var i = 0; i < 3000; i++) row(i)]);
    addTearDown(c.rows.clear);

    await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: const Material(child: PackBuilderScreen())));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    final first = builtCards(tester);
    expect(first, greaterThan(0));
    expect(first, lessThan(120), reason: 'a screen shows far fewer than 120 cards');

    // scroll the whole list down a long way: still only a screenful is built
    final scrollable = find.byType(Scrollable).first;
    for (var k = 0; k < 10; k++) {
      await tester.drag(scrollable, const Offset(0, -900));
      await tester.pump();
    }
    expect(builtCards(tester), lessThan(120));
    expect(tester.takeException(), isNull);
  });
}
