import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/extras/dock_view.dart';
import 'package:icon_formatter/app/models.dart' show builtInPresets;
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/extras/extras_entry.dart';
import 'package:icon_formatter/extras/inspector_view.dart';
import 'package:icon_formatter/extras/qr_view.dart';
import 'package:icon_formatter/extras/suggest_view.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/src/rust/api/engine.dart'
    show AppfilterItem, PackImage, PackInfo, TranslucentSettings;

// Layout checks of the Extras with fake data: text scale 1.0 and 1.3, light
// and dark, 360x780. Any overflow or exception fails the test.

const _scales = [1.0, 1.3];
const _brightness = {'light': Brightness.light, 'dark': Brightness.dark};

Widget _app(Widget body, double scale, Brightness brightness) => MaterialApp(
  theme: ThemeData(brightness: brightness, useMaterial3: true),
  builder: (ctx, child) => MediaQuery(
    data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: Scaffold(body: body),
);

/// Scrolls the page until [key] is on screen, then taps it.
Future<void> _tapKey(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  if (!tester.any(finder)) {
    // an earlier tap may have scrolled the key out of the built range: go back up
    await tester.fling(
      find.byType(Scrollable).first,
      const Offset(0, 4000),
      4000,
    );
    await tester.pumpAndSettle();
  }
  if (tester.any(finder)) {
    await tester.scrollUntilVisible(
      finder,
      80,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pump();
}

/// Scrolls the page until [key] is built and on screen (no tap).
Future<void> _showKey(WidgetTester tester, Key key) async {
  await tester.scrollUntilVisible(
    find.byKey(key),
    80,
    scrollable: find.byType(Scrollable).first,
  );
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

PbRow _row(String pkg, String label) => PbRow(
  PbIcon(id: 'app:$pkg/.Main', label: label, package: pkg, activity: '.Main'),
);

List<PbRow> _apps() => [
  _row('com.a', 'Alpha'),
  _row('com.b', 'Bravo'),
  _row('com.c', 'Charlie'),
  _row('com.d', 'Delta'),
  _row('com.e', 'Echo'),
  _row('com.f', 'Foxtrot'),
  _row('com.g', 'Golf'),
];

void main() {
  for (final scale in _scales) {
    for (final entry in _brightness.entries) {
      final suffix = '(scale $scale, ${entry.key})';

      testWidgets('Extras route opens the Extras hub $suffix', (tester) async {
        _phone(tester);
        // the Settings home row opens this page (see the settings test)
        await tester.pumpWidget(
          _app(const ExtrasRoutePage(), scale, entry.value),
        );
        await tester.pumpAndSettle();
        // the cards are taller now (illustration and text): scroll to each one
        await _showKey(tester, const ValueKey('extra-dock'));
        expect(find.byKey(const ValueKey('extra-dock')), findsOneWidget);
        await _showKey(tester, const ValueKey('extra-inspector'));
        expect(find.byKey(const ValueKey('extra-inspector')), findsOneWidget);
        await _showKey(tester, const ValueKey('extra-suggest'));
        expect(find.byKey(const ValueKey('extra-suggest')), findsOneWidget);
        await _showKey(tester, const ValueKey('extra-qr'));
        expect(find.byKey(const ValueKey('extra-qr')), findsOneWidget);
        // the wallpaper card is at the top: back up first, scrolling only goes down
        await tester.fling(find.byType(Scrollable).first, const Offset(0, 4000), 4000);
        await tester.pumpAndSettle();
        await _showKey(tester, const ValueKey('extra-wallpaper'));
        expect(find.byKey(const ValueKey('extra-wallpaper')), findsOneWidget);
        // the dead info rows (font manager, shape studio) are gone
        expect(find.byKey(const ValueKey('extra-font')), findsNothing);
        expect(find.byKey(const ValueKey('extra-shape')), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'Smart Dock shows slots, picks and applies only the picked apps $suffix',
        (tester) async {
          _phone(tester);
          final picked = <List<PbRow>>[];
          await tester.pumpWidget(
            _app(
              DockCustomizerView(
                apps: _apps(),
                generated: const [],
                onApply: (p) async => picked.add(p),
              ),
              scale,
              entry.value,
            ),
          );
          await tester.pump();
          // default 5 slots, and the dock preview is there
          expect(find.byKey(const ValueKey('dock-preview')), findsOneWidget);

          for (final pkg in ['com.a', 'com.b', 'com.c']) {
            final key = ValueKey('dock-choice-pkg:$pkg');
            await _tapKey(tester, key);
          }
          expect(
            find.byKey(const ValueKey('dock-pick-pkg:com.b')),
            findsOneWidget,
          );

          // 4 slots: the fifth app cannot be ticked any more once the dock is full
          await _tapKey(tester, const ValueKey('dock-slots-4'));
          await _tapKey(tester, const ValueKey('dock-choice-pkg:com.d'));
          expect(
            find.byKey(const ValueKey('dock-pick-pkg:com.d')),
            findsOneWidget,
          );

          await _tapKey(tester, const ValueKey('dock-apply'));
          expect(picked, hasLength(1));
          expect(picked.first.map((r) => r.original.package), [
            'com.a',
            'com.b',
            'com.c',
            'com.d',
          ]);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'Icon Pack Inspector lists counts and unmatched entries $suffix',
        (tester) async {
          _phone(tester);
          await tester.pumpWidget(
            _app(
              PackInspectorView(
                name: 'fake_pack.zip',
                info: _fakeInfo(),
                installed: const {'com.installed'},
                calendarCount: 3,
              ),
              scale,
              entry.value,
            ),
          );
          await tester.pump();
          expect(find.text('fake_pack.zip'), findsOneWidget);
          await _showKey(tester, const ValueKey('density-xxhdpi'));
          expect(find.byKey(const ValueKey('density-xxhdpi')), findsOneWidget);
          await _showKey(tester, const ValueKey('inspector-entry-0-com.missing/.Main'));
          expect(
            find.byKey(const ValueKey('inspector-entry-0-com.missing/.Main')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('inspector-entry-0-com.installed/.A')),
            findsNothing,
          );

          await tester.enterText(
            find.byKey(const ValueKey('inspector-search')),
            'nothing-matches',
          );
          await tester.pump();
          expect(
            find.byKey(const ValueKey('inspector-entry-0-com.missing/.Main')),
            findsNothing,
          );
          expect(find.text(S.xtInspNoResult), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('QR share page shows the code and the paste field $suffix', (
        tester,
      ) async {
        _phone(tester);
        const d = TranslucentSettings(
          brightness: 0.5,
          frost: 0.5,
          transparency: 0.5,
          tint: 0,
          contrast: 0.5,
          border: 0.5,
          reflection: 0.5,
          depth: 0.5,
          shapeRatio: 0.9,
          exponent: 5,
          seed: 1,
        );
        AppState.I.defaultTranslucent = d;
        AppState.I.presets = builtInPresets(d);
        await tester.pumpWidget(_app(const QrSharePage(), scale, entry.value));
        await tester.pump();
        expect(find.byKey(const ValueKey('qr-code')), findsOneWidget);
        expect(find.byKey(const ValueKey('qr-paste')), findsOneWidget);
        await _showKey(tester, const ValueKey('qr-import'));
        await tester.enterText(
          find.byKey(const ValueKey('qr-paste')),
          'not a code',
        );
        await tester.pump();
        await _tapKey(tester, const ValueKey('qr-import'));
        // the bad code is refused without an exception; the message is a toast with its own timer
        await tester.pump(const Duration(seconds: 10));
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'Icon suggester lists missing apps with one-tap choices $suffix',
        (tester) async {
          _phone(tester);
          final icon = PbIcon(id: 'g1', label: 'Alpha Notes', package: 'com.a');
          final rows = [_row('com.a', 'Alpha'), _row('com.z', 'Zulu')];
          final accepted = <PbIcon>[];
          await tester.pumpWidget(
            _app(
              IconSuggesterView(
                rows: rows,
                generated: [icon],
                onAccept: (row, i) => accepted.add(i),
              ),
              scale,
              entry.value,
            ),
          );
          await tester.pump();
          expect(find.byKey(const ValueKey('sug-pkg:com.a')), findsOneWidget);
          expect(
            find.byKey(const ValueKey('sug-accept-pkg:com.a-g1')),
            findsOneWidget,
          );
          await tester.tap(
            find.byKey(const ValueKey('sug-accept-pkg:com.a-g1')),
          );
          await tester.pump();
          expect(accepted.map((i) => i.id), ['g1']);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}

PackInfo _fakeInfo() => PackInfo(
  root: '',
  images: const [
    PackImage(rel: 'drawable-xxhdpi/a.png', abs: '', outputRel: '', width: 0, height: 0),
    PackImage(rel: 'drawable-xxhdpi/b.png', abs: '', outputRel: '', width: 0, height: 0),
    PackImage(rel: 'mipmap-mdpi/c.png', abs: '', outputRel: '', width: 0, height: 0),
  ],
  appfilter: null,
  appfilterItems: const [
    AppfilterItem(component: 'com.missing/.Main', drawable: 'missing'),
    AppfilterItem(component: 'com.installed/.A', drawable: 'ok'),
  ],
  missingDrawables: const [],
  unmappedIcons: const [],
  otherFiles: 0,
  notes: const [],
);
