// Extras hub and Wallpaper Generator: no overflow or exception in the six
// languages at text scale 1.3, light and dark, 360x780. Also a saved style is
// saved under a name, applied and deleted.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/extras/extras_hub.dart';
import 'package:icon_formatter/extras/wallpaper_store.dart';
import 'package:icon_formatter/extras/wallpaper_view.dart';
import 'package:icon_formatter/l10n/strings.dart';

Widget _app(Widget body, {required double scale, required bool dark}) =>
    MaterialApp(
      theme: buildTheme(Appearance()..light = !dark),
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(body: body),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Scrolls the outer list until [key] is on screen.
Future<void> _show(WidgetTester tester, Key key) async {
  await tester.scrollUntilVisible(
    find.byKey(key),
    80,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final lang in ['it', 'en', 'es', 'fr', 'de', 'pt']) {
    for (final dark in [false, true]) {
      final suffix = '($lang, ${dark ? 'dark' : 'light'})';

      testWidgets('hub cards do not overflow at text 1.3 $suffix', (
        tester,
      ) async {
        _phone(tester);
        final before = S.current;
        addTearDown(() => S.current = before);
        S.current = stringsFor(lang);
        await tester.pumpWidget(
          _app(const ExtrasHubScreen(embedded: true), scale: 1.3, dark: dark),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('extra-wallpaper')), findsOneWidget);
        await _show(tester, const ValueKey('extra-qr'));
        expect(tester.takeException(), isNull);
      });

      testWidgets('wallpaper page does not overflow at text 1.3 $suffix', (
        tester,
      ) async {
        _phone(tester);
        final before = S.current;
        addTearDown(() => S.current = before);
        S.current = stringsFor(lang);
        await tester.pumpWidget(
          _app(WallpaperPage(store: WallStyleStore()), scale: 1.3, dark: dark),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final style in ['concentric', 'grid', 'dotWave', 'aurora', 'glass', 'dots']) {
          final styleKey = ValueKey('wall-style-$style');
          if (['aurora', 'glass', 'dots'].contains(style)) {
            await _show(tester, const ValueKey('wall-other-styles'));
          }
          await _show(tester, styleKey);
          await tester.tap(find.byKey(styleKey));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: style);
        }
      });
    }
  }

  testWidgets('a style is saved under a name, applied and deleted', (
    tester,
  ) async {
    _phone(tester);
    final store = WallStyleStore();
    await tester.pumpWidget(
      _app(WallpaperPage(store: store), scale: 1, dark: true),
    );
    await tester.pumpAndSettle();

    await _show(tester, const ValueKey('wall-save-style'));
    await tester.tap(find.byKey(const ValueKey('wall-save-style')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('wall-name-field')),
      'Night',
    );
    await tester.tap(find.byKey(const ValueKey('wall-name-ok')));
    await tester.pumpAndSettle();

    expect(store.styles.map((s) => s.name), ['Night']);
    final id = store.styles.single.id;

    await _show(tester, ValueKey('wall-saved-$id'));
    await tester.tap(find.byKey(ValueKey('wall-saved-$id')));
    await tester.pumpAndSettle();

    await _show(tester, ValueKey('wall-saved-delete-$id'));
    await tester.tap(find.byKey(ValueKey('wall-saved-delete-$id')));
    await tester.pumpAndSettle();
    expect(store.styles, isEmpty);
    expect(tester.takeException(), isNull);
    // the confirmation toasts hide on a timer: let it run out before the test ends
    await tester.pump(const Duration(seconds: 10));
  });
}
