// The down jump button on the Pack-like layout: a CustomScrollView with a pinned
// header inside a PageView whose neighbour page is a long list kept alive off to
// the side. The shell's wiring is reproduced with the shared helpers
// (jumpOnScreen, jumpPositionOf), so the test runs the same logic as the app.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/nav_scroll_top.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';

class _Pinned extends SliverPersistentHeaderDelegate {
  @override
  double get minExtent => 56;
  @override
  double get maxExtent => 56;
  @override
  bool shouldRebuild(covariant SliverPersistentHeaderDelegate old) => false;
  @override
  Widget build(BuildContext context, double shrink, bool overlaps) =>
      const ColoredBox(color: Colors.black, child: Center(child: Text('Pack')));
}

class _Keep extends StatefulWidget {
  const _Keep({required this.child});
  final Widget child;

  @override
  State<_Keep> createState() => _KeepState();
}

class _KeepState extends State<_Keep> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _Shell extends StatefulWidget {
  const _Shell({super.key, required this.sideRows});
  final ValueNotifier<int> sideRows;

  @override
  State<_Shell> createState() => _ShellState();
}

class _ShellState extends State<_Shell> {
  final up = ValueNotifier<bool>(false);
  final down = ValueNotifier<bool>(false);
  final idle = ValueNotifier<bool>(false);
  final pager = PageController();
  BuildContext? scrollCtx;
  Timer? idleTimer;

  // the same rules as the shell's _onScroll
  bool _onScroll(Notification n) {
    final ScrollMetrics m;
    final BuildContext? ctx;
    if (n is ScrollNotification) {
      m = n.metrics;
      ctx = n.context;
    } else if (n is ScrollMetricsNotification) {
      m = n.metrics;
      ctx = n.context;
    } else {
      return false;
    }
    if (m.axis != Axis.vertical) return false;
    if (ctx == null || !jumpOnScreen(ctx)) return false;
    scrollCtx = ctx;
    final j = jumpButtonsFor(m);
    up.value = j.up;
    down.value = j.down;
    if (n is ScrollNotification) {
      idle.value = false;
      idleTimer?.cancel();
      idleTimer = Timer(kNavJumpIdle, () => idle.value = true);
    }
    return false;
  }

  void _bottom() {
    final p = jumpPositionOf(scrollCtx);
    if (p != null) p.jumpTo(p.maxScrollExtent);
  }

  @override
  void dispose() {
    idleTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: NotificationListener<Notification>(
              onNotification: _onScroll,
              child: PageView(
                controller: pager,
                // like the shell's pager: a visited page is kept alive off to the side
                children: [
                  _Keep(
                    // the side page: a long list that stays built after a visit
                    child: ValueListenableBuilder<int>(
                      valueListenable: widget.sideRows,
                      builder: (_, rows, _) => ListView.builder(
                        itemCount: rows,
                        itemExtent: 80,
                        itemBuilder: (_, i) => Text('side $i'),
                      ),
                    ),
                  ),
                  // the visible page: a Pack-like CustomScrollView, pinned header
                  _Keep(
                    child: CustomScrollView(
                      slivers: [
                        SliverPersistentHeader(
                          pinned: true,
                          delegate: _Pinned(),
                        ),
                        SliverList(
                          delegate: SliverChildBuilderDelegate(
                            (_, i) =>
                                SizedBox(height: 80, child: Text('row $i')),
                            childCount: 300,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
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
                  valueListenable: down,
                  builder: (_, v, _) => ValueListenableBuilder<bool>(
                    valueListenable: idle,
                    builder: (_, i, _) => NavScrollTop(
                      visible: v,
                      idle: i,
                      animate: false,
                      onTap: _bottom,
                      icon: Icons.arrow_downward_rounded,
                      buttonKey: const ValueKey('nav-scroll-bottom'),
                    ),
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

/// The scroll position of the Pack-like CustomScrollView.
ScrollPosition _packPosition(WidgetTester tester) => tester
    .state<ScrollableState>(
      find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ),
    )
    .position;

void main() {
  setUp(() {
    AppState.I.setupDone = true;
  });

  testWidgets(
    'the down button takes the visible Pack list to its end, not a side list',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final sideRows = ValueNotifier<int>(200);
      final shell = GlobalKey<_ShellState>();
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(AppState.I.appearance),
          home: _Shell(key: shell, sideRows: sideRows),
        ),
      );
      await tester.pumpAndSettle();
      // visit the Pack page: the side list stays built, off screen
      shell.currentState!.pager.jumpToPage(1);
      await tester.pumpAndSettle();
      // the side list reports its metrics after the visible one: it must not win
      sideRows.value = 150;
      await tester.pumpAndSettle();

      final down = find.byKey(const ValueKey('nav-scroll-bottom'));
      final list = _packPosition(tester);
      expect(list.pixels, 0);
      await tester.tap(down);
      await tester.pumpAndSettle();
      expect(list.pixels, list.maxScrollExtent);
      expect(list.maxScrollExtent, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the down button has a touch area of at least 48 dp', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final shell = GlobalKey<_ShellState>();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: _Shell(key: shell, sideRows: ValueNotifier<int>(200)),
      ),
    );
    await tester.pumpAndSettle();
    shell.currentState!.pager.jumpToPage(1);
    await tester.pumpAndSettle();
    final down = find.byKey(const ValueKey('nav-scroll-bottom'));
    final size = tester.getSize(down);
    expect(size.width, greaterThanOrEqualTo(48));
    expect(size.height, greaterThanOrEqualTo(48));
    // a tap 22 px from the centre (just outside the 40 dp disc) still counts
    await tester.tapAt(tester.getCenter(down) + const Offset(22, 0));
    await tester.pumpAndSettle();
    expect(_packPosition(tester).pixels, greaterThan(0));
  });
}
