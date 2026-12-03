import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/widgets/app_search.dart';
import 'package:icon_formatter/workspace/studio_top_zone.dart';

// The pinned search (Icons tab, Studio) at 360x780, text scale 1.0 and 1.3,
// light and dark: an opaque band over the list, no stroke around the field.

const _screen = Size(360, 780);

void _phone(WidgetTester tester) {
  tester.view.physicalSize = _screen;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppState.I.setupDone = true;
  AppState.I.appearance.style = UiStyle.nothing;
}

Widget _app(Widget home, double scale, ThemeMode mode) {
  // the app's own theme for the variant: light or dark tokens
  AppState.I.appearance.themeChoice = mode == ThemeMode.dark
      ? ThemeChoice.dark
      : ThemeChoice.light;
  return MaterialApp(
    theme: buildTheme(AppState.I.appearance),
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: home,
    ),
  );
}

/// A list whose first rows sit right under a pinned search band.
Widget _list(TextEditingController search, Brightness brightness) => Scaffold(
  body: CustomScrollView(
    key: const ValueKey('pinned-list'),
    slivers: [
      SliverPersistentHeader(
        pinned: true,
        delegate: SolidSearchHeader(
          color: AppTokens.of(brightness).page,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
            child: AppSearchField(
              controller: search,
              hint: 'Search apps',
              onChanged: (_) {},
              onFilter: () {},
              filterTooltip: 'Sort',
            ),
          ),
        ),
      ),
      SliverList.builder(
        itemCount: 40,
        itemBuilder: (_, i) => SizedBox(
          key: ValueKey('row-$i'),
          height: 56,
          child: ColoredBox(color: Colors.red, child: Text('row $i')),
        ),
      ),
    ],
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

      testWidgets('pinned band: opaque, full width, first row below it ($tag)', (
        tester,
      ) async {
        _phone(tester);
        final search = TextEditingController();
        addTearDown(search.dispose);
        await tester.pumpWidget(_app(_list(search, brightness), scale, mode));
        await tester.pump();
        expect(tester.takeException(), isNull);
        final band = tester.getRect(
          find.byKey(const ValueKey('pinned-search-band')),
        );
        final firstRow = tester.getRect(find.byKey(const ValueKey('row-0')));
        // not scrolled: the first row starts at or below the band's bottom
        expect(firstRow.top, greaterThanOrEqualTo(band.bottom));
        expect(band.width, _screen.width);
        final color = (tester
                .widget<Container>(
                  find.byKey(const ValueKey('pinned-search-band')),
                )
                .decoration as BoxDecoration)
            .color!;
        expect(color.a, 1.0);
        expect(color, AppTokens.of(brightness).page);
      });

      testWidgets('pinned band covers rows scrolled under it ($tag)', (
        tester,
      ) async {
        _phone(tester);
        final search = TextEditingController();
        addTearDown(search.dispose);
        await tester.pumpWidget(_app(_list(search, brightness), scale, mode));
        await tester.pump();
        await tester.drag(
          find.byKey(const ValueKey('pinned-list')),
          const Offset(0, -400),
        );
        await tester.pump();
        expect(tester.takeException(), isNull);
        final band = tester.getRect(
          find.byKey(const ValueKey('pinned-search-band')),
        );
        // a row is now under the band: it is painted beneath it (the band is opaque)
        final under = find.byWidgetPredicate(
          (w) =>
              w is SizedBox &&
              w.key is ValueKey &&
              (w.key as ValueKey).value.toString().startsWith('row-'),
        );
        var hidden = 0;
        for (final e in under.evaluate()) {
          final r = tester.getRect(find.byElementPredicate((x) => x == e));
          if (r.top < band.bottom && r.bottom > band.top) hidden++;
        }
        expect(hidden, greaterThan(0));
        // the band itself is opaque and spans the screen width
        expect(band.width, _screen.width);
        final color = (tester
                .widget<Container>(
                  find.byKey(const ValueKey('pinned-search-band')),
                )
                .decoration as BoxDecoration)
            .color!;
        expect(color.a, 1.0);
      });

      testWidgets('search field has no stroke at rest ($tag)', (tester) async {
        _phone(tester);
        final search = TextEditingController();
        addTearDown(search.dispose);
        await tester.pumpWidget(_app(_list(search, brightness), scale, mode));
        await tester.pump();
        final theme = Theme.of(tester.element(find.byType(TextField)));
        // the search pill draws no stroke at rest or focused (fill only)
        for (final b in [
          theme.inputDecorationTheme.enabledBorder,
          theme.inputDecorationTheme.border,
          theme.inputDecorationTheme.focusedBorder,
        ]) {
          expect((b! as OutlineInputBorder).borderSide, BorderSide.none);
        }
      });
    }
  }

  test('no frosted pill or pinned pill left in the search code', () {
    final src = _source('lib/widgets/app_search.dart');
    expect(src.contains('BackdropFilter'), isFalse);
    expect(src.contains('_frosted'), isFalse);
    expect(
      _source('lib/screens/pack/pb_screen.dart').contains('SliverPinnedSearch'),
      isFalse,
    );
  });
}
