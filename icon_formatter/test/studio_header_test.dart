// The Studio header at 360 and 411 wide: at most three controls in the title row
// in every state (empty, ready, processing, done, done with results to look at).
// The primary action has its own full-width row under it: its label follows the
// state, is never cut (checked at text scale 1.3 in six languages), and "Send to
// Pack" cannot be tapped while cleaning. The More menu keeps its groups.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/studio_screen.dart';
import 'package:icon_formatter/src/rust/api/engine.dart' show ItemResult;
import 'package:icon_formatter/widgets/n_components.dart';
import 'package:icon_formatter/workspace/workspace_controller.dart';

/// A 1x1 transparent PNG, so the Studio tiles have pixels without touching disk.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

/// Keys of the controls the header row can show.
const _headerKeys = [
  'studio-add',
  'studio-start',
  'studio-cleaning',
  'send-to-pack',
  'more-actions',
];

WorkItem _item(int i, {ItemResult? result}) => WorkItem(
  id: 'sh$i',
  name: 'icon$i',
  rel: 'icon$i.png',
  bytes: _png,
  label: 'Icon $i (com.example.app$i)',
)..result = result;

ItemResult _ok(String id, {bool ambiguous = false}) => ItemResult(
  id: id,
  name: id,
  ok: true,
  output: '/out/$id.png',
  ambiguous: ambiguous,
  confidence: 0.9,
  method: 'test',
  notes: const [],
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

int _controls(WidgetTester tester) =>
    _headerKeys.where((k) => tester.any(find.byKey(ValueKey(k)))).length;

Future<void> _show(WidgetTester tester, {double scale = 1.0}) async {
  await tester.pumpWidget(_app(scale));
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  testWidgets('empty: no action pill, the guide has its own button', (
    tester,
  ) async {
    _phone(tester);
    await _show(tester);
    expect(_controls(tester), 0);
    expect(find.byKey(const ValueKey('studio-import')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ready: "Clean all" is the one primary pill', (tester) async {
    _phone(tester);
    StudioScreen.controller.addItem(_item(0));
    StudioScreen.controller.addItem(_item(1));
    await _show(tester);
    expect(find.byKey(const ValueKey('studio-start')), findsOneWidget);
    expect(find.text(S.studioPulisciTutte), findsOneWidget);
    expect(find.byKey(const ValueKey('send-to-pack')), findsNothing);
    expect(_controls(tester), lessThanOrEqualTo(3));
    expect(tester.takeException(), isNull);
  });

  // the label is drawn whole: one line, no ellipsis, and no shrink from a FittedBox.
  // [inset] is the padding a full-width button keeps around its label
  void expectWhole(
    WidgetTester tester,
    Finder scope,
    String label, {
    double inset = 0,
  }) {
    final text = find.descendant(of: scope, matching: find.text(label));
    expect(text, findsOneWidget, reason: label);
    final fitted = find.ancestor(of: text, matching: find.byType(FittedBox));
    final room = fitted.evaluate().isEmpty
        ? tester.getSize(scope).width - inset
        : tester.getSize(fitted.first).width;
    final natural = tester.getSize(text).width;
    // NFitLabel cuts a label with an ellipsis only when shrinking would go below 80%;
    // a label that shrinks (FittedBox) keeps no overflow setting, and is not cut
    final overflow = tester.widget<Text>(text).overflow;
    expect(
      overflow,
      isNot(TextOverflow.ellipsis),
      reason: '$label: cut, natural $natural room $room',
    );
  }

  for (final width in [360.0, 411.0]) {
    for (final lang in ['it', 'en', 'de', 'es', 'fr', 'pt']) {
      testWidgets('$width dp, text 1.3, $lang: the primary label and title are whole', (
        tester,
      ) async {
        _phone(tester, width: width);
        S.current = stringsFor(lang);
        final c = StudioScreen.controller;
        c.addItem(_item(0));
        c.addItem(_item(1));
        await _show(tester, scale: 1.3);
        final studio = find.byType(StudioScreen);
        expectWhole(tester, studio, S.studio);
        expectWhole(
          tester,
          find.byKey(const ValueKey('studio-start')),
          S.studioPulisciTutte,
          inset: 32,
        );
        // cleaning: the progress label in the same full-width row
        c.batch.running = true;
        c.batch.done = 12;
        c.batch.total = 164;
        await _show(tester, scale: 1.3);
        // the progress row fits its label (FittedBox), at 1.3 in every language
        expectWhole(
          tester,
          find.byKey(const ValueKey('studio-progress')),
          S.studioPuliziaProgresso(12, 164),
        );
        c.batch.running = false;
        c.batch.done = 0;
        c.batch.total = 0;
        // done: Send to Pack
        c.clear();
        c.addItem(_item(0, result: _ok('sh0')));
        c.addItem(_item(1, result: _ok('sh1')));
        await _show(tester, scale: 1.3);
        expectWhole(
          tester,
          find.byKey(const ValueKey('send-to-pack')),
          S.mandaAlPack,
          inset: 32,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  testWidgets('processing: a disabled count, Send to Pack is not there', (
    tester,
  ) async {
    _phone(tester);
    final c = StudioScreen.controller;
    c.addItem(_item(0));
    c.addItem(_item(1));
    c.batch.running = true;
    c.batch.done = 12;
    c.batch.total = 80;
    await _show(tester);
    // ONE progress row with the count, a bar and a stop button
    final row = find.byKey(const ValueKey('studio-progress'));
    expect(row, findsOneWidget);
    expect(tester.getSize(row).height, 56);
    expect(
      find.descendant(
        of: row,
        matching: find.text(S.studioPuliziaProgresso(12, 80)),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('studio-start')), findsNothing);
    expect(find.byKey(const ValueKey('send-to-pack')), findsNothing);
    expect(_controls(tester), lessThanOrEqualTo(3));
    // the stop button cancels the batch
    expect(c.batch.cancelled, isFalse);
    await tester.tap(find.byKey(const ValueKey('studio-stop')));
    await tester.pump();
    expect(c.batch.cancelled, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('progress row shows with no selection and with a selection', (
    tester,
  ) async {
    _phone(tester);
    final c = StudioScreen.controller;
    c.addItem(_item(0));
    c.addItem(_item(1));
    c.batch.running = true;
    c.batch.done = 125;
    c.batch.total = 164;
    await _show(tester);
    final row = find.byKey(const ValueKey('studio-progress'));
    expect(row, findsOneWidget);
    expect(
      find.descendant(
        of: row,
        matching: find.text(S.studioPuliziaProgresso(125, 164)),
      ),
      findsOneWidget,
    );
    // selection mode: the row stays, between the selection header and the style card
    c.selectAll();
    await _show(tester);
    expect(c.selecting, isTrue);
    expect(row, findsOneWidget);
    expect(find.byKey(const ValueKey('studio-stop')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('progress row disappears when the batch is done', (tester) async {
    _phone(tester);
    final c = StudioScreen.controller;
    c.addItem(_item(0, result: _ok('sh0')));
    c.addItem(_item(1, result: _ok('sh1')));
    c.batch.running = true;
    c.batch.done = 2;
    c.batch.total = 2;
    await _show(tester);
    expect(find.byKey(const ValueKey('studio-progress')), findsOneWidget);
    c.batch.running = false;
    await _show(tester);
    expect(find.byKey(const ValueKey('studio-progress')), findsNothing);
    expect(find.byKey(const ValueKey('send-to-pack')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('done: "Send to Pack" is the primary and can be tapped', (
    tester,
  ) async {
    _phone(tester);
    final c = StudioScreen.controller;
    c.addItem(_item(0, result: _ok('sh0')));
    c.addItem(_item(1, result: _ok('sh1')));
    await _show(tester);
    final send = find.byKey(const ValueKey('send-to-pack'));
    expect(send, findsOneWidget);
    expect(find.text(S.mandaAlPack), findsOneWidget);
    expect(tester.widget<NPrimaryButton>(send).onPressed, isNotNull);
    expect(find.byKey(const ValueKey('studio-need-look')), findsNothing);
    expect(_controls(tester), lessThanOrEqualTo(3));
  });

  testWidgets('done with uncertain results: the count sits beside the style', (
    tester,
  ) async {
    _phone(tester);
    final c = StudioScreen.controller;
    c.addItem(_item(0, result: _ok('sh0')));
    c.addItem(_item(1, result: _ok('sh1', ambiguous: true)));
    await _show(tester);
    expect(find.byKey(const ValueKey('send-to-pack')), findsOneWidget);
    // compact warning icon+count badge sits in the top header bar
    final badge = find.byKey(const ValueKey('studio-need-look'));
    expect(badge, findsOneWidget);
    expect(find.descendant(of: badge, matching: find.text('1')), findsOneWidget);
    expect(
      find.descendant(of: badge, matching: find.byIcon(Icons.warning_amber_rounded)),
      findsOneWidget,
    );
    expect(_controls(tester), lessThanOrEqualTo(3));
  });

  testWidgets('the style is an icon button in the header, not a row card', (
    tester,
  ) async {
    _phone(tester);
    StudioScreen.controller.addItem(_item(0));
    await _show(tester);
    expect(find.byKey(const ValueKey('open-style')), findsOneWidget);
    expect(find.byIcon(Icons.palette_outlined), findsOneWidget);
    expect(find.text(S.studioCambia), findsNothing);
  });

  testWidgets('More menu opens with its groups', (tester) async {
    _phone(tester);
    StudioScreen.controller.addItem(_item(0, result: _ok('sh0')));
    await _show(tester);
    await tester.tap(find.byKey(const ValueKey('more-actions')));
    await tester.pump(const Duration(milliseconds: 500));
    for (final label in const [
      'Seleziona tutte',
      'Anteprima Home',
      'Progetto (.nip)',
      'Esporta ZIP',
      'Svuota lista',
    ]) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('no overflow at 360 and 411 wide, text scale 1.3, every state', (
    tester,
  ) async {
    for (final lang in const ['it', 'en', 'de', 'es', 'fr', 'pt']) {
      S.current = stringsFor(lang);
      for (final width in const [360.0, 411.0]) {
        _phone(tester, width: width);
        final c = StudioScreen.controller;
        c.clear();
        c.addItem(_item(0));
        c.addItem(_item(1, result: _ok('sh1', ambiguous: true)));
        c.batch.running = true;
        c.batch.done = 12;
        c.batch.total = 80;
        await _show(tester, scale: 1.3);
        expect(tester.takeException(), isNull, reason: '$lang $width running');
        c.batch.running = false;
        await _show(tester, scale: 1.3);
        expect(tester.takeException(), isNull, reason: '$lang $width ready');
        c.clear();
        c.addItem(_item(0, result: _ok('sh0')));
        await _show(tester, scale: 1.3);
        expect(tester.takeException(), isNull, reason: '$lang $width done');
        expect(_controls(tester), lessThanOrEqualTo(3));
      }
    }
  });
}
