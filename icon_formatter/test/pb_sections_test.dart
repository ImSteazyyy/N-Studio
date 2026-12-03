import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/screens/pack/pb_screen.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/widgets/n_components.dart';

/// The Pack list: two sections (Matched, Missing) with their counts, and no
/// "Verified" state anywhere.
void main() {
  final c = PackBuilderController.I;

  PbRow matched(
    String id, {
    MatchState auto = MatchState.confident,
    bool manual = false,
  }) => PbRow(PbIcon(id: 'app:$id', label: id, package: 'pkg.$id'))
    ..generatedId = 'g$id'
    ..auto = auto
    ..manual = manual;

  PbRow missing(String id) =>
      PbRow(PbIcon(id: 'app:$id', label: id, package: 'pkg.$id'));

  PbRow excluded(String id) => matched(id)..excluded = true;

  // a tall page: every section and card is laid out without scrolling
  void setUpView(WidgetTester tester) {
    tester.view.physicalSize = const Size(360, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppState.I.setupDone = true;
  }

  Future<void> pumpPack(WidgetTester tester, List<PbRow> rows) async {
    c.rows
      ..clear()
      ..addAll(rows);
    addTearDown(c.rows.clear);
    // the app shell provides the Material ancestor the cards need
    // a new key: the screen is built again, so it shows the rows set above
    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        home: const Material(child: PackBuilderScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// The heading of a section, or null when that section is not shown.
  String? titleOf(String key) {
    final f = find.byKey(ValueKey(key));
    return f.evaluate().isEmpty
        ? null
        : (f.evaluate().single.widget as NSectionHeader).title;
  }

  test(
    'the pack states are matched, review, doubtful, missing and excluded only',
    () {
      expect(PbState.values.map((s) => s.name).toList(), [
        'confident',
        'review',
        'doubtful',
        'missing',
        'excluded',
      ]);
    },
  );

  test('hand-picked, edited and variant icons count as matched', () {
    expect(
      matched('a', auto: MatchState.doubtful, manual: true).state,
      PbState.confident,
    );
    expect(
      (matched('b', auto: MatchState.doubtful)..custom = true).state,
      PbState.confident,
    );
    expect(
      (matched('c', auto: MatchState.missing)..variant = true).state,
      PbState.confident,
    );
    expect(matched('d', auto: MatchState.review).state, PbState.review);
  });

  testWidgets(
    'Filter chips show counts and filter the 2-column grid',
    (tester) async {
      setUpView(tester);
      await pumpPack(tester, [
        matched('a'),
        matched('b', auto: MatchState.review),
        matched('c', auto: MatchState.doubtful),
        missing('m1'),
        missing('m2'),
        excluded('x'),
      ]);

      expect(find.byKey(const ValueKey('pb-filter-all')), findsOneWidget);
      expect(find.byKey(const ValueKey('pb-filter-review')), findsOneWidget);
      expect(find.byKey(const ValueKey('pb-filter-missing')), findsOneWidget);
      expect(find.byKey(const ValueKey('pb-filter-matched')), findsOneWidget);
      expect(find.byKey(const ValueKey('pb-filter-excluded')), findsOneWidget);
      expect(find.byKey(const ValueKey('pb-card-app:a')), findsOneWidget);
      expect(find.byKey(const ValueKey('pb-card-app:m1')), findsOneWidget);
      expect(find.byKey(const ValueKey('pb-card-app:x')), findsNothing);

      await tester.ensureVisible(find.byKey(const ValueKey('pb-filter-missing')));
      await tester.tap(find.byKey(const ValueKey('pb-filter-missing')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('pb-card-app:a')), findsNothing);
      expect(find.byKey(const ValueKey('pb-card-app:m1')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'excluded filter chip only appears when excluded icons exist',
    (tester) async {
      setUpView(tester);
      await pumpPack(tester, [matched('a'), matched('b')]);
      expect(find.byKey(const ValueKey('pb-card-app:b')), findsOneWidget);
      expect(find.byKey(const ValueKey('pb-filter-excluded')), findsNothing);

      final rows = [
        matched('a'),
        matched('b', auto: MatchState.review),
        missing('m'),
        excluded('x'),
      ];
      await pumpPack(tester, rows);
      expect(find.byKey(const ValueKey('pb-card-app:b')), findsOneWidget);
      expect(find.byKey(const ValueKey('pb-filter-excluded')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('no "Verify" action in the card menu', (tester) async {
    setUpView(tester);
    final row = matched('a');
    await pumpPack(tester, [row]);
    await tester.longPress(find.byKey(ValueKey('pb-card-${row.original.id}')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.textContaining(RegExp('erific', caseSensitive: false)),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });
}
