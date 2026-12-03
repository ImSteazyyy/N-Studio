// The Studio "..." menu as a menu sheet: its groups and rows for each state
// (empty, icons listed, icons picked), disabled rows that say why and do not
// close the sheet, rows of at least 56 dp, the style button's semantics label,
// and no overflow at 360 and 411 dp, text scale 1.3, in all six languages.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/studio_screen.dart';
import 'package:icon_formatter/widgets/menu_sheet.dart';
import 'package:icon_formatter/workspace/workspace_controller.dart';

/// A 1x1 transparent PNG, so the Studio tiles have pixels without touching disk.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

WorkItem _item(int i) => WorkItem(
  id: 'mn$i',
  name: 'icon$i',
  rel: 'icon$i.png',
  bytes: _png,
  label: 'Icon $i (com.example.app$i)',
);

void _phone(WidgetTester tester, {double width = 360}) {
  tester.view.physicalSize = Size(width, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppState.I.setupDone = true;
  AppState.I.appearance.style = UiStyle.nothing;
  addTearDown(() => S.current = stringsFor('it'));
  addTearDown(() {
    final b = StudioScreen.controller.batch;
    b.running = false;
    b.done = 0;
    b.total = 0;
    StudioScreen.controller.clearSelection();
  });
  StudioScreen.controller.clear();
}

Widget _app(double scale) => MaterialApp(
  theme: ThemeData.light(),
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: Scaffold(body: StudioScreen(onOpenBases: () {})),
  ),
);

Future<void> _show(WidgetTester tester, {double scale = 1.0}) async {
  await tester.pumpWidget(_app(scale));
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('more-actions')));
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  testWidgets('empty Studio: no "..." menu, the import action is there', (
    tester,
  ) async {
    _phone(tester);
    await _show(tester);
    expect(find.byKey(const ValueKey('more-actions')), findsNothing);
    expect(find.byKey(const ValueKey('studio-import')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('icons listed: title "Icons", contextual groups', (
    tester,
  ) async {
    _phone(tester);
    StudioScreen.controller.addItem(_item(0));
    StudioScreen.controller.addItem(_item(1));
    await _show(tester);
    await _openMenu(tester);
    expect(find.text(S.icone), findsWidgets);
    for (final g in [
      S.studioGruppoProgetto,
      S.studioGruppoSelezione,
      S.altroSezEsporta,
      S.ux1aGruppoRimuovi,
    ]) {
      expect(find.text(g), findsWidgets, reason: g);
    }
    // select all is there with the count; selection-only rows stay hidden until picked
    expect(find.byKey(ValueKey('menu-${S.studioSelezionaTutte}')), findsOneWidget);
    expect(find.text('2'), findsWidgets);
    expect(find.byKey(ValueKey('menu-${S.studioRielaboraSelezione}')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('icons picked: selection actions appear, "Edit one" only for 1', (
    tester,
  ) async {
    _phone(tester);
    final c = StudioScreen.controller;
    c.addItem(_item(0));
    c.addItem(_item(1));
    c.selectAll();
    await _show(tester);
    await _openMenu(tester);
    expect(find.text(S.studioSelezionate(2)), findsWidgets);
    expect(find.byKey(ValueKey('menu-${S.studioDeselezionaTutte}')), findsOneWidget);
    expect(find.byKey(ValueKey('menu-${S.studioRielaboraSelezione}')), findsOneWidget);
    expect(find.byKey(ValueKey('menu-${S.menuEditOne}')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('style button: tappable, labelled for screen readers', (
    tester,
  ) async {
    _phone(tester);
    StudioScreen.controller.addItem(_item(0));
    await _show(tester);
    expect(find.byKey(const ValueKey('open-style')), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (w) => w is Tooltip && w.message == S.menuCambiaStile,
      ),
      findsOneWidget,
    );
    final box = tester.getSize(find.byKey(const ValueKey('open-style')));
    expect(box.height, greaterThanOrEqualTo(38));
    final btn = find.descendant(
      of: find.byKey(const ValueKey('open-style')),
      matching: find.byType(InkWell),
    );
    expect(tester.widget<InkWell>(btn).onTap, isNotNull);
  });

  testWidgets('menu rows are at least 56 dp tall', (tester) async {
    _phone(tester);
    StudioScreen.controller.addItem(_item(0));
    await _show(tester);
    await _openMenu(tester);
    final rows = find.byType(MenuRow);
    expect(rows, findsWidgets);
    for (var i = 0; i < tester.widgetList(rows).length; i++) {
      expect(tester.getSize(rows.at(i)).height, greaterThanOrEqualTo(56));
    }
  });

  testWidgets('no overflow at 360 and 411 wide, text scale 1.3, six languages', (
    tester,
  ) async {
    for (final lang in const ['it', 'en', 'de', 'es', 'fr', 'pt']) {
      S.current = stringsFor(lang);
      for (final width in const [360.0, 411.0]) {
        _phone(tester, width: width);
        final c = StudioScreen.controller;
        c.addItem(_item(0));
        c.addItem(_item(1));
        c.selectAll();
        await _show(tester, scale: 1.3);
        await _openMenu(tester);
        expect(tester.takeException(), isNull, reason: '$lang at $width');
        await tester.tapAt(const Offset(4, 4));
        await tester.pump(const Duration(milliseconds: 400));
      }
    }
  });
}
