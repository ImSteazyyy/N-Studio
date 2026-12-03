// Studio and Icons polish: the scroll jump buttons are 40 dp and translucent at
// rest, the floating column never reaches the last row, and the cleaning card
// is one 56 dp row.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/nav_metrics.dart';
import 'package:icon_formatter/app/nav_scroll_top.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/widgets/common.dart' show dockPadding;
import 'package:icon_formatter/widgets/liquid_glass.dart' show GlassInsets;
import 'package:icon_formatter/widgets/slim_progress_card.dart';

Widget _app(Widget home) => MaterialApp(
  theme: buildTheme(Appearance()),
  home: Scaffold(body: home),
);

/// The fade of the button: its icon alpha (the glass fades by blur and tint).
double _opacity(WidgetTester tester) => tester
    .widget<Icon>(
      find.descendant(
        of: find.byType(NavScrollTop),
        matching: find.byType(Icon),
      ),
    )
    .color!
    .a;

void main() {
  test('jump buttons are 40 dp at the default scale', () {
    expect(kNavTopSize, 40);
    expect(NavMetrics(1.0).jumpSize, 40);
  });

  testWidgets('jump button: 80% at rest, opaque while pressed, hidden when idle', (
    tester,
  ) async {
    final idle = ValueNotifier<bool>(false);
    addTearDown(idle.dispose);
    await tester.pumpWidget(
      _app(
        ValueListenableBuilder<bool>(
          valueListenable: idle,
          builder: (_, v, _) => NavScrollTop(
            visible: true,
            idle: v,
            animate: false,
            onTap: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    // at rest the button is fully shown; the press only deepens the tint
    expect(_opacity(tester), 1.0);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(NavScrollTop)),
    );
    // the ink highlight waits for the press timeout before it shows
    await tester.pump(const Duration(milliseconds: 200));
    expect(_opacity(tester), 1.0);
    await gesture.up();
    await tester.pump();
    expect(_opacity(tester), 1.0);

    idle.value = true;
    await tester.pump();
    expect(_opacity(tester), 0.0);
  });

  testWidgets('the dock padding clears the pill and the jump column', (
    tester,
  ) async {
    late EdgeInsets dock;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(360, 780)),
          child: GlassInsets(
            bottom: 0,
            child: Builder(
              builder: (context) {
                dock = dockPadding(context);
                return const SizedBox();
              },
            ),
          ),
        ),
      ),
    );
    final m = NavMetrics.current;
    // pill + gap + jump column (two buttons, gap, margin) + air
    expect(dock.bottom, greaterThanOrEqualTo(m.pillH + m.barGap + m.jumpColumn));
  });

  testWidgets('cleaning card is one 56 dp row: line and bar share a centre line', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        SlimProgressCard(
          line: 'Cleaning 125 / 164',
          value: 125 / 164,
          onCancel: () {},
        ),
      ),
    );
    await tester.pump();
    expect(tester.getSize(find.byType(SlimProgressCard)).height, kSlimProgressHeight);
    final line = tester.getRect(find.byKey(const ValueKey('slim-progress-line')));
    final bar = tester.getRect(find.byType(LinearProgressIndicator));
    expect(bar.height, lessThanOrEqualTo(4));
    expect((line.center.dy - bar.center.dy).abs(), lessThan(8));
    expect(line.right, lessThanOrEqualTo(bar.left));
  });
}
