// The jump pair beside the nav pill: up once scrolled past 120 px, down while
// more than 120 px remain on a list longer than two screens. Checked on a real
// ListView with the same notification wiring as the shell.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/nav_scroll_top.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';

FixedScrollMetrics _m({
  required double pixels,
  required double max,
  double viewport = 780,
}) => FixedScrollMetrics(
  minScrollExtent: 0,
  maxScrollExtent: max,
  pixels: pixels,
  viewportDimension: viewport,
  axisDirection: AxisDirection.down,
  devicePixelRatio: 1,
);

/// A list of [rows] rows under the same shell-style wiring: the notification
/// sets the two notifiers, and the two buttons read them.
class _Harness extends StatefulWidget {
  const _Harness({required this.rows});
  final int rows;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  final up = ValueNotifier<bool>(false);
  final down = ValueNotifier<bool>(false);
  final _ctrl = ScrollController();

  bool _onScroll(Notification n) {
    final ScrollMetrics m;
    if (n is ScrollNotification) {
      m = n.metrics;
    } else if (n is ScrollMetricsNotification) {
      m = n.metrics;
    } else {
      return false;
    }
    if (m.axis != Axis.vertical) return false;
    final j = jumpButtonsFor(m);
    up.value = j.up;
    down.value = j.down;
    return false;
  }

  void _bottom() => _ctrl.jumpTo(_ctrl.position.maxScrollExtent);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: NotificationListener<Notification>(
              onNotification: _onScroll,
              child: ListView.builder(
                controller: _ctrl,
                itemCount: widget.rows,
                itemExtent: 80,
                itemBuilder: (_, i) =>
                    SizedBox(height: 80, child: Text('row $i')),
              ),
            ),
          ),
          Positioned(
            right: 16,
            bottom: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: up,
                  builder: (_, v, _) => NavScrollTop(
                    visible: v,
                    animate: false,
                    onTap: () => _ctrl.jumpTo(0),
                  ),
                ),
                const SizedBox(height: kNavJumpGap),
                ValueListenableBuilder<bool>(
                  valueListenable: down,
                  builder: (_, v, _) => NavScrollTop(
                    visible: v,
                    animate: false,
                    onTap: _bottom,
                    icon: Icons.arrow_downward_rounded,
                    tooltip: 'Go to bottom',
                    buttonKey: const ValueKey('nav-scroll-bottom'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The fade of a jump button: 0 hidden, 1 shown. It is the icon's alpha (the glass
/// fades by its blur and tint, never by an Opacity widget).
double _opacity(WidgetTester tester, ValueKey<String> key) => tester
    .widget<Icon>(find.descendant(of: find.byKey(key), matching: find.byType(Icon)))
    .color!
    .a;

void main() {
  test(
    'jumpButtonsFor: up past 120 px, down while more than 120 px remain',
    () {
      // top of a long list: only down
      var j = jumpButtonsFor(_m(pixels: 0, max: 8000));
      expect(j.up, isFalse);
      expect(j.down, isTrue);
      // 100 px down: still no up
      expect(jumpButtonsFor(_m(pixels: 100, max: 8000)).up, isFalse);
      // mid list: both
      j = jumpButtonsFor(_m(pixels: 4000, max: 8000));
      expect(j.up, isTrue);
      expect(j.down, isTrue);
      // within 120 px of the end: no down
      expect(jumpButtonsFor(_m(pixels: 7900, max: 8000)).down, isFalse);
    },
  );

  test(
    'jumpButtonsFor: a list shorter than two screens has no down button',
    () {
      expect(jumpButtonsFor(_m(pixels: 0, max: 1200)).down, isFalse);
      expect(jumpButtonsFor(_m(pixels: 0, max: 1700)).down, isTrue);
    },
  );

  testWidgets('the buttons follow the scroll offset of a long list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppState.I.setupDone = true;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: const _Harness(rows: 200),
      ),
    );
    await tester.pumpAndSettle();
    const up = ValueKey('nav-scroll-top');
    const down = ValueKey('nav-scroll-bottom');
    // at the top: down visible, up hidden
    expect(_opacity(tester, up), 0);
    expect(_opacity(tester, down), 1);

    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pumpAndSettle();
    // mid list: both visible
    expect(_opacity(tester, up), 1);
    expect(_opacity(tester, down), 1);

    // the bottom button goes to the end and then hides
    await tester.tap(find.byKey(down));
    await tester.pumpAndSettle();
    expect(_opacity(tester, down), 0);
    expect(_opacity(tester, up), 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a short list shows no bottom button', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppState.I.setupDone = true;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: const _Harness(rows: 4),
      ),
    );
    await tester.pumpAndSettle();
    expect(_opacity(tester, const ValueKey('nav-scroll-bottom')), 0);
    expect(_opacity(tester, const ValueKey('nav-scroll-top')), 0);
  });
}
