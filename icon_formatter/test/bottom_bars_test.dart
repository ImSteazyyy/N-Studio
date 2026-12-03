import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/nav_pill.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/widgets/common.dart';
import 'package:icon_formatter/widgets/liquid_glass.dart';
import 'package:icon_formatter/workspace/workspace_view.dart';

// Bottom bars (Nothing gallery style): the nav pill is a slim centred pill
// (56 dp high, 12 dp above the bottom edge). A selection bar hugs its content
// and takes the pill's slot. Checked on two phones, two text scales and both themes.

const _labels = ['Studio', 'Icons', 'Settings'];
const _icons = [
  Icons.auto_awesome_mosaic_outlined,
  Icons.apps_rounded,
  Icons.settings_outlined,
];

const _phones = [Size(360, 780), Size(411, 900)];

/// The bottom of the screen as the shell builds it: the nav pill 12 dp above
/// the bottom edge, and [bars] (floating above it) under the same GlassInsets.
Widget _host({
  required double scale,
  required int index,
  required ValueChanged<int> onTap,
  List<Widget> bars = const [],
}) {
  return MaterialApp(
    theme: buildTheme(AppState.I.appearance),
    builder: (ctx, c) => MediaQuery(
      data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
      child: c!,
    ),
    home: Material(
      child: GlassInsets(
        bottom: kNavPillH + kBarGap,
        child: Stack(
          children: [
            ...bars,
            Positioned(
              left: 0,
              right: 0,
              bottom: kBarGap,
              child: Center(
                child: NavPill(
                  index: index,
                  icons: _icons,
                  labels: _labels,
                  onTap: onTap,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

void _setPhone(WidgetTester tester, Size size, bool light) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppState.I.setupDone = true;
  AppState.I.appearance.style = UiStyle.nothing;
  AppState.I.appearance.light = light;
}

/// The tap target of the tab with [label] (its semantics node).
Finder _tab(String label) => find.byWidgetPredicate(
  (w) => w is Semantics && w.properties.label == label,
);

void main() {
  for (final size in _phones) {
    for (final scale in [1.0, 1.3]) {
      for (final light in [true, false]) {
        final name =
            '${size.width.toInt()}x${size.height.toInt()} '
            'text $scale ${light ? 'light' : 'dark'}';

        testWidgets(
          'nav pill is centred, narrow and has three labelled tabs ($name)',
          (tester) async {
            _setPhone(tester, size, light);
            await tester.pumpWidget(
              _host(scale: scale, index: 0, onTap: (_) {}),
            );
            await tester.pump(const Duration(milliseconds: 300));

            final pill = tester.getRect(find.byType(NavPill));
            expect(
              (pill.center.dx - size.width / 2).abs(),
              lessThanOrEqualTo(2),
              reason: 'the pill is not centred',
            );
            expect(pill.width, lessThan(size.width * 0.7));
            expect(pill.height, closeTo(kNavPillH, 0.5));
            expect(pill.bottom, closeTo(size.height - kBarGap, 0.5));

            for (final label in _labels) {
              final tab = _tab(label);
              expect(tab, findsOneWidget, reason: 'no semantics for $label');
              final box = tester.getSize(tab);
              expect(box.width, greaterThanOrEqualTo(48));
              expect(box.height, greaterThanOrEqualTo(48));
            }
            expect(tester.takeException(), isNull);
          },
        );

        testWidgets(
          'active highlight follows the selected tab and taps report the index ($name)',
          (tester) async {
            _setPhone(tester, size, light);
            final taps = <int>[];
            var current = 0;
            await tester.pumpWidget(
              StatefulBuilder(
                builder: (context, setState) => _host(
                  scale: scale,
                  index: current,
                  onTap: (i) {
                    taps.add(i);
                    setState(() => current = i);
                  },
                ),
              ),
            );
            await tester.pump(const Duration(milliseconds: 300));

            final pill = tester.getRect(find.byType(NavPill));
            double tabCentre(int i) =>
                pill.left + 4 + i * kNavTab + kNavTab / 2;

            expect(
              tester.getCenter(find.byKey(const ValueKey('nav-highlight'))).dx,
              closeTo(tabCentre(0), 1),
            );

            await tester.tap(_tab('Settings'));
            await tester.pumpAndSettle();
            expect(taps, [2]);
            expect(
              tester.getCenter(find.byKey(const ValueKey('nav-highlight'))).dx,
              closeTo(tabCentre(2), 1),
            );
            expect(tester.takeException(), isNull);
          },
        );

        testWidgets(
          'fallback: a bar outside the pill slot hugs its content and clears the pill ($name)',
          (tester) async {
            _setPhone(tester, size, light);
            await tester.pumpWidget(
              _host(
                scale: scale,
                index: 0,
                onTap: (_) {},
                bars: [
                  FloatingBarSlot(
                    child: ActionBar(
                      more: [
                        MoreAction(
                          Icons.tune_rounded,
                          'Customise',
                          'sub',
                          () {},
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
            await tester.pump(const Duration(milliseconds: 300));

            final bar = tester.getRect(
              find.byKey(const ValueKey('action-bar')),
            );
            final pill = tester.getRect(find.byType(NavPill));
            expect(bar.height, closeTo(kActionBarH, 1));
            expect(
              bar.width,
              lessThan(size.width - 32),
              reason: 'the bar fills the width instead of hugging its content',
            );
            expect(
              (bar.center.dx - size.width / 2).abs(),
              lessThanOrEqualTo(2),
              reason: 'the bar is not centred',
            );
            expect(
              bar.bottom,
              lessThanOrEqualTo(pill.top - 8),
              reason: 'the action bar touches the nav pill',
            );
            final more = find.byKey(const ValueKey('more-actions'));
            expect(tester.getSize(more).height, greaterThanOrEqualTo(48));
            expect(tester.takeException(), isNull);
          },
        );
      }
    }
  }

  testWidgets('dock padding keeps the last item above the nav pill', (
    tester,
  ) async {
    _setPhone(tester, _phones.first, true);
    late EdgeInsets nav;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: Builder(
          builder: (context) {
            nav = dockPadding(context);
            return const SizedBox();
          },
        ),
      ),
    );
    // the pill, then the jump-button column that floats over the list, then air
    final clear = kBarGap + kNavPillH + NavMetrics.current.jumpColumn + 20;
    expect(nav.bottom, greaterThanOrEqualTo(clear));
    // a selection bar takes the pill's slot, so no extra room is added
    expect(nav.bottom, lessThan(clear + kActionBarH));
  });

  testWidgets('a 4-tab pill at 360 dp is 216 dp wide and 56 dp high', (
    tester,
  ) async {
    _setPhone(tester, _phones.first, true);
    const icons = [
      Icons.auto_awesome_mosaic_outlined,
      Icons.apps_rounded,
      Icons.extension_outlined,
      Icons.settings_outlined,
    ];
    const labels = ['Studio', 'Icons', 'Widget', 'Settings'];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: Material(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: kBarGap),
              child: NavPill(
                index: 1,
                icons: icons,
                labels: labels,
                onTap: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final pill = tester.getRect(find.byType(NavPill));
    expect(pill.width, closeTo(216, 0.5));
    expect(NavPill.widthFor(4), closeTo(216, 0.5));
    expect(pill.height, closeTo(56, 0.5));
    expect(kNavTab, 52);
    // the disc is 44 dp, centred on the second tab
    final disc = tester.getRect(find.byKey(const ValueKey('nav-highlight')));
    expect(disc.width, closeTo(44, 0.5));
    expect(disc.height, closeTo(44, 0.5));
    expect(disc.center.dx, closeTo(pill.left + 4 + kNavTab * 1.5, 0.5));
    // icons are 22 dp
    final icon = tester.widget<Icon>(
      find
          .descendant(of: find.byType(NavPill), matching: find.byType(Icon))
          .first,
    );
    expect(icon.size, 22);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'scrolled down the pill shrinks visually, its layout box stays full',
    (tester) async {
      _setPhone(tester, _phones.first, true);
      Widget pill(bool compact) => MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: Material(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: NavPill(
              index: 0,
              icons: _icons,
              labels: _labels,
              onTap: (_) {},
              animate: false,
              compact: compact,
            ),
          ),
        ),
      );
      await tester.pumpWidget(pill(false));
      await tester.pump();
      final fullRect = tester.getRect(find.byType(BackdropFilter).first);
      expect(
        tester
            .widget<AnimatedScale>(find.byKey(const ValueKey('nav-scale')))
            .scale,
        1,
      );

      await tester.pumpWidget(pill(true));
      await tester.pump();
      final scale = tester.widget<AnimatedScale>(
        find.byKey(const ValueKey('nav-scale')),
      );
      expect(scale.scale, closeTo(kNavCompactScale, 1e-9));
      // the visual pill is smaller and sits on the same bottom edge
      final small = tester.getRect(find.byType(BackdropFilter).first);
      expect(small.width, closeTo(fullRect.width * kNavCompactScale, 0.5));
      expect(small.bottom, closeTo(fullRect.bottom, 0.5));
      // the layout box (what dockPadding and the lists rely on) did not change
      expect(tester.getSize(find.byType(NavPill)), fullRect.size);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('the pill has no border or outline, only the fill and a shadow', (
    tester,
  ) async {
    _setPhone(tester, _phones.first, true);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: Material(
          child: NavPill(
            index: 0,
            icons: _icons,
            labels: _labels,
            onTap: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    for (final b in tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byType(NavPill),
        matching: find.byType(DecoratedBox),
      ),
    )) {
      final d = b.decoration;
      if (d is BoxDecoration) expect(d.border, isNull);
    }
    for (final c in tester.widgetList<Container>(
      find.descendant(
        of: find.byType(NavPill),
        matching: find.byType(Container),
      ),
    )) {
      final d = c.decoration;
      if (d is BoxDecoration) expect(d.border, isNull);
    }
  });

  test('five tabs (Studio, Icons, Widget, Extras, Settings) fit 360 dp', () {
    expect(NavPill.widthFor(5), 268);
    // the jump column sits above the trailing end and never leaves the screen
    expect(
      NavPill.widthFor(5),
      lessThan(_phones.first.width - 2 * kNavTopSize),
    );
  });
}
