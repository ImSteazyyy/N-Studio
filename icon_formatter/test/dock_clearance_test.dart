import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/screens/pack/pb_screen.dart';
import 'package:icon_formatter/screens/settings_screen.dart';
import 'package:icon_formatter/widgets/liquid_glass.dart';

// The nav pill is 56 dp tall with a 12 dp margin (68 dp) at the bottom of a
// 360x780 phone. A scrolling page is wrapped in GlassInsets(bottom: 68), as the shell
// does, so its bottom padding (dockPadding) must keep the last item above it.

const _screen = Size(360, 780);
const _barHeight = kNavPillH + kBarGap;

void _phone(WidgetTester tester) {
  tester.view.physicalSize = _screen;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppState.I.setupDone = true;
  AppState.I.appearance.style = UiStyle.nothing;
}

/// Pumps [page] under the bar, scrolls it to the end and checks that the last
/// text on the page ends above the bar's top edge.
Future<void> _expectClearsBar(
  WidgetTester tester,
  Widget page, {
  bool requireScroll = true,
}) async {
  _phone(tester);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(AppState.I.appearance),
      home: Material(
        child: Stack(
          children: [
            Positioned.fill(
              child: GlassInsets(bottom: _barHeight, child: page),
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 300));
  // the vertical body scroller (horizontal toolbars come first in the tree)
  final scrollable = find
      .byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      )
      .first;
  for (var i = 0; i < 20; i++) {
    await tester.drag(scrollable, const Offset(0, -500));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
  if (requireScroll) {
    expect(
      tester.state<ScrollableState>(scrollable).position.maxScrollExtent,
      greaterThan(0),
      reason: 'the page does not scroll, so the bar check would prove nothing',
    );
  }
  final last = find
      .descendant(of: scrollable, matching: find.byType(Text))
      .last;
  final bottom = tester.getRect(last).bottom;
  final barTop = _screen.height - _barHeight;
  expect(
    bottom,
    lessThanOrEqualTo(barTop),
    reason: 'last text ends at $bottom, the bar starts at $barTop',
  );
  expect(tester.takeException(), isNull);
}

void main() {
  testWidgets('Icons tab: the last text clears the floating bar', (
    tester,
  ) async {
    // enough rows that the page scrolls: a short page would pass with no padding
    final c = PackBuilderController.I;
    c.rows.clear();
    for (var i = 0; i < 40; i++) {
      c.rows.add(
        PbRow(
          PbIcon(
            id: 'app:com.dock.$i',
            label: 'App $i',
            package: 'com.dock.$i',
            file: 'app$i.png',
          ),
        ),
      );
    }
    addTearDown(c.rows.clear);
    await _expectClearsBar(tester, const PackBuilderScreen());
  });

  testWidgets('Settings: the last row clears the floating bar', (tester) async {
    await _expectClearsBar(tester, SettingsScreen(), requireScroll: false);
  });

  testWidgets('Settings > Appearance: the last row clears the floating bar', (
    tester,
  ) async {
    await _expectClearsBar(
      tester,
      const SettingsScreen(initial: SettingsCat.appearance),
    );
  });
}
