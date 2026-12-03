import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_screen.dart';
import 'package:icon_formatter/widgets/common.dart';
import 'package:icon_formatter/widgets/slim_progress_card.dart';
import 'package:icon_formatter/workspace/studio_top_zone.dart';

// The shared slim progress card, the Studio search row and the Icons tab
// placement, at 360x780 with text scale 1.0 and 1.3, light and dark.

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

/// Page-width column with the same 16 dp side gutter as the phone screens.
Widget _column(List<Widget> children) => Scaffold(
  body: Padding(
    padding: const EdgeInsets.all(16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    ),
  ),
);

String _source(String path) => File(path).readAsStringSync();

void main() {
  for (final scale in const [1.0, 1.3]) {
    for (final mode in const [ThemeMode.light, ThemeMode.dark]) {
      final tag = '$scale, $mode';
      final brightness = mode == ThemeMode.dark
          ? Brightness.dark
          : Brightness.light;

      testWidgets('slim card: 56 high, line never cut, icon-only cancel ($tag)', (
        tester,
      ) async {
        _phone(tester);
        var cancelled = 0;
        await tester.pumpWidget(
          _app(
            _column([
              SlimProgressCard(
                line: 'Processing 242 / 521',
                value: 242 / 521,
                onCancel: () => cancelled++,
              ),
            ]),
            scale,
            mode,
          ),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        final card = tester.getSize(find.byType(SlimProgressCard));
        expect(card.height, kSlimProgressHeight);
        // the line shrinks to fit the card instead of cutting the count
        final line = tester.getRect(
          find.byKey(const ValueKey('slim-progress-line')),
        );
        expect(line.width, lessThanOrEqualTo(card.width));
        // icon-only Cancel with the Cancel tooltip, 40 dp
        final cancel = find.byKey(const ValueKey('slim-progress-cancel'));
        expect(tester.getSize(cancel).width, lessThanOrEqualTo(48));
        expect(
          find.descendant(of: cancel, matching: find.byType(Text)),
          findsNothing,
        );
        expect(find.byTooltip(S.annulla), findsOneWidget);
        await tester.tap(cancel);
        expect(cancelled, 1);
      });

      testWidgets('slim card leaves three seconds after done ($tag)', (
        tester,
      ) async {
        _phone(tester);
        var dismissed = 0;
        await tester.pumpWidget(
          _app(
            _column([
              SlimProgressCard(
                line: 'Done · 521',
                done: true,
                onDismiss: () => dismissed++,
              ),
            ]),
            scale,
            mode,
          ),
        );
        await tester.pump(const Duration(seconds: 2));
        expect(dismissed, 0);
        await tester.pump(const Duration(seconds: 2));
        expect(dismissed, 1);
      });

      testWidgets(
        'search row: opaque page band, grid starts below it ($tag)',
        (tester) async {
          _phone(tester);
          final controller = TextEditingController();
          addTearDown(controller.dispose);
          await tester.pumpWidget(
            _app(
              Scaffold(
                body: CustomScrollView(
                  slivers: [
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: SolidSearchHeader(
                        color: AppTokens.of(brightness).page,
                        child: StudioSearchRow(
                          controller: controller,
                          hint: 'Search',
                          filterTooltip: 'Sort',
                          filterOn: false,
                          onChanged: (_) {},
                          onClear: () {},
                          onFilter: () {},
                        ),
                      ),
                    ),
                    SliverGrid.count(
                      crossAxisCount: 3,
                      children: [
                        for (var i = 0; i < 9; i++)
                          ColoredBox(
                            key: ValueKey('tile-$i'),
                            color: Colors.red,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              scale,
              mode,
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          final row = tester.getRect(find.byType(StudioSearchRow));
          final firstTile = tester.getRect(
            find.byKey(const ValueKey('tile-0')),
          );
          // the first row of tiles starts at or below the search row's bottom
          expect(firstTile.top, greaterThanOrEqualTo(row.bottom));
          // the band behind the row is the page token, fully opaque
          final bandColors = tester
              .widgetList<DecoratedBox>(
                find.ancestor(
                  of: find.byType(StudioSearchRow),
                  matching: find.byType(DecoratedBox),
                ),
              )
              .map((d) => d.decoration)
              .whereType<BoxDecoration>()
              .map((d) => d.color)
              .whereType<Color>();
          expect(bandColors, contains(AppTokens.of(brightness).page));
          expect(AppTokens.of(brightness).page.a, 1.0);
        },
      );
    }
  }

  testWidgets('pack Icons tab: slim status card sits above the first card', (
    tester,
  ) async {
    _phone(tester);
    final c = PackBuilderController.I;
    c.status = 'Matching the icons…';
    c.progress = 0.46;
    c.busy = true;
    addTearDown(() {
      c.status = null;
      c.progress = null;
      c.busy = false;
    });
    await tester.pumpWidget(
      _app(const PackBuilderScreen(), 1.3, ThemeMode.light),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    final strip = tester.getRect(find.byType(SlimProgressCard));
    final firstCard = tester.getRect(find.byType(StepCard).first);
    expect(firstCard.top, greaterThanOrEqualTo(strip.bottom + 8));
  });

  test('Studio preview card: no technical line, 84 dp square, no tags', () {
    final src = _source('lib/workspace/studio_top_zone.dart');
    expect(src.contains('alpha+plate'), isFalse);
    expect(kStudioThumb, 84);
    // no Before/After text over the images: the tags were removed from BeforeAfter
    expect(src.contains('tags: false'), isFalse);
  });

  test('floating jump buttons are gone from the app', () {
    for (final path in const [
      'lib/widgets/common.dart',
      'lib/workspace/workspace_view.dart',
      'lib/screens/pack/pb_screen.dart',
    ]) {
      final src = _source(path);
      expect(src.contains('JumpButtons'), isFalse, reason: path);
      expect(src.contains('ScrollJumpButtons'), isFalse, reason: path);
    }
  });
}
