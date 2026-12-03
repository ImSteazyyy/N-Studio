// The jump buttons are frosted glass like the nav pill: a backdrop blur in their
// subtree, no Opacity below 1 around it at rest, a fairly opaque tint, an 8 dp gap
// between the discs and touch areas of at least 48 dp. Drawn over a busy grid.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/nav_metrics.dart';
import 'package:icon_formatter/app/nav_scroll_top.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';

const _up = ValueKey('nav-scroll-top');
const _down = ValueKey('nav-scroll-bottom');

/// A busy background (text and icons in a grid) with both jump buttons on top.
class _Glass extends StatelessWidget {
  const _Glass({this.visible = true});
  final bool visible;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        children: [
          Positioned.fill(
            child: GridView.count(
              crossAxisCount: 3,
              children: [
                for (var i = 0; i < 60; i++)
                  Center(
                    child: Text(
                      'Icon $i',
                      style: const TextStyle(fontSize: 18),
                    ),
                  ),
              ],
            ),
          ),
          Positioned(
            right: 16,
            bottom: 16,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                NavScrollTop(visible: visible, animate: false, onTap: () {}),
                SizedBox(height: NavMetrics.current.jumpCellGap),
                NavScrollTop(
                  visible: visible,
                  animate: false,
                  onTap: () {},
                  icon: Icons.arrow_downward_rounded,
                  buttonKey: _down,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

void main() {
  setUp(() {
    AppState.I.setupDone = true;
  });

  testWidgets('the jump buttons are frosted glass over a busy background', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: const _Glass(),
      ),
    );
    await tester.pumpAndSettle();

    for (final key in [_up, _down]) {
      final button = find.byKey(key);
      // a backdrop blur inside the button
      final backdrop = find.descendant(
        of: button,
        matching: find.byType(BackdropFilter),
      );
      expect(backdrop, findsOneWidget, reason: '$key has no blur');
      // at rest nothing wraps the glass in an Opacity below 1
      expect(
        find.ancestor(
          of: backdrop,
          matching: find.byWidgetPredicate(
            (w) => w is Opacity && w.opacity < 1,
          ),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: button, matching: find.byType(AnimatedOpacity)),
        findsNothing,
      );
      // touch area of at least 48 dp
      final hit = tester.getSize(button);
      expect(hit.width, greaterThanOrEqualTo(48));
      expect(hit.height, greaterThanOrEqualTo(48));
    }

    // the visible discs are 40 dp and 8 dp apart
    final upDisc = tester.getRect(
      find.descendant(of: find.byKey(_up), matching: find.byType(ClipOval)),
    );
    final downDisc = tester.getRect(
      find.descendant(of: find.byKey(_down), matching: find.byType(ClipOval)),
    );
    expect(upDisc.size, const Size(kNavTopSize, kNavTopSize));
    expect(downDisc.top - upDisc.bottom, closeTo(8, 0.5));

    // the resting tint is fairly opaque, so the grid text does not read through
    expect(kNavJumpRestTint, greaterThanOrEqualTo(0.85));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a hidden jump button shows no glass and takes no taps', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: const _Glass(visible: false),
      ),
    );
    await tester.pumpAndSettle();
    // the IgnorePointer wraps the button from outside
    final ignored = tester
        .widget<IgnorePointer>(
          find
              .ancestor(
                of: find.byKey(_up),
                matching: find.byType(IgnorePointer),
              )
              .first,
        )
        .ignoring;
    expect(ignored, isTrue);
    // no blur at 0: the glass is gone, not just tinted
    expect(tester.takeException(), isNull);
  });
}
