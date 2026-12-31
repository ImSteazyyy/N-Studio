import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/widgets/liquid_glass.dart'
    show kActionBarH, kBarGap, kNavPillH;
import 'package:icon_formatter/widgets/toasts.dart';

// Notifications: a compact pill, centred, 12 dp above the bottom bars (nav
// pill, and the action bar when it is on screen). Checked on two phones, two
// text scales and both themes.

const _phones = [Size(360, 780), Size(411, 900)];
const _scales = [1.0, 1.3];

// the nav pill's top edge, as the shell reports it (its height plus the gap)
const _navTop = kNavPillH + kBarGap;

// strings a notice shows: each one checked by the source scan below
const _toastKeys = [
  'nipSaved',
  'nipImported',
  'gemKeySavedMsg',
  'gemKeyFailed',
  'gemReferenceBad',
  'gemReferenceTooBig',
  'gemErrUnknown',
  'gemNeedPrompt',
  'gemNeedKey',
  'gemSentStudio',
  'gemSentPack',
  'gemPickRowEmpty',
  'xtQrImported',
  'xtQrBad',
  'xtQrCopied',
  'wallSetDone',
  'wallSetFailed',
  'packQualitaOk',
  'packRegistroCopiato',
  'impossibileAprirePack',
  'esportazioneNonRiuscita',
  'importazioneNonRiuscita',
  'erroreBreve',
  'extra2BkAutoFallito',
  'extra2BkAutoNonScrivibile',
  'wireCartellaNonLeggibile',
  'devCacheCleared',
  'devOnboardingReset',
  'devUnlocked',
  'devTapsLeft',
  'bkSalvato',
  'bkRipristinato',
  'bkNonValido',
  'studioAppuntiVuoti',
  'ux3iUnsupportedFile',
  'ux3iNothingFound',
  'presetCondividiSalvato',
  'presetCondividiImportati',
  'presetCondividiNonValido',
  'lucentInfo',
  'shpSaved',
  'applicaATutteFatto',
  'dpFatto',
  'sfondoUniformato',
  'pack3ConflittiOk',
  'pack3NessunSuggerimento',
  'pack3ImportaNessuno',
  'pack3AbbinamentiApplicati',
  'pack2VariantiMax',
  'pack2AnteprimaVuota',
  'ux1bNoReview',
  'ux3uPickFirst',
  'nessunaIconaElaborataEsportare',
  'studioDuplicatiEsclusi',
  'xtSugDone',
];

// texts dropped with their calls: the screen already shows the result
const _removedKeys = [
  'gemKeyRemoved',
  'gemConsentRevoked',
  'gemModelSaved',
  'iconeImportate',
  'shpApplied',
  'pbPackAperto',
  'baseImportatoCalibraloCirca20',
  'pbIconaRipristinata',
];

Future<void> frames(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Widget _app({required double scale, bool actionBar = false}) => MaterialApp(
  navigatorKey: Toasts.navigatorKey,
  navigatorObservers: [NoticeRouteObserver()],
  theme: buildTheme(AppState.I.appearance),
  builder: (c, child) => MediaQuery(
    data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
    child: ToastHost(
      child: Stack(
        children: [
          Positioned.fill(child: child!),
          if (actionBar)
            Positioned(
              left: 0,
              right: 0,
              bottom: kNavPillH + kBarGap + kBarGap,
              child: const NoticeLift(child: SizedBox(height: kActionBarH)),
            ),
        ],
      ),
    ),
  ),
  home: const Scaffold(body: SizedBox.expand()),
);

Future<void> _size(WidgetTester t, Size s) async {
  t.view.physicalSize = s;
  t.view.devicePixelRatio = 1.0;
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
}

Rect _pill(WidgetTester t) => t.getRect(find.byType(BackdropFilter));

/// The body text of the notice (the message, not the glyph or the button).
Finder _body(String msg) => find.text(msg);

/// A widget test that always clears its notice first: a pending 2.2 s timer
/// would otherwise fail the test.
void _test(String name, Future<void> Function(WidgetTester t) body) =>
    testWidgets(name, (t) async {
      try {
        await body(t);
      } finally {
        Toasts.dismiss();
        await t.pump();
      }
    });

void main() {
  setUp(() {
    Toasts.bottomInset.value = _navTop;
    Toasts.lifted.value = 0;
    Toasts.secondaryDockPresence.value = 0;
  });
  tearDown(() {
    Toasts.dismiss();
    Toasts.bottomInset.value = 0;
    Toasts.lifted.value = 0;
    Toasts.secondaryDockPresence.value = 0;
  });

  for (final phone in _phones) {
    for (final scale in _scales) {
      for (final dark in [false, true]) {
        final label =
            '${phone.width.toInt()}x${phone.height.toInt()} '
            'text $scale ${dark ? 'dark' : 'light'}';

        _test('$label: compact, centred, no border, above the nav', (t) async {
          await _size(t, phone);
          AppState.I.appearance.light = !dark;
          await t.pumpWidget(_app(scale: scale));
          Toasts.show('Pack applicato · 245 icone');
          await frames(t);

          final pill = _pill(t);
          final screen = t.view.physicalSize / t.view.devicePixelRatio;
          expect(pill.width, lessThan(screen.width * 0.85 + 0.5));
          expect((pill.center.dx - screen.width / 2).abs(), lessThan(1));
          // nav top sits _navTop from the bottom: the notice ends 12 dp above it
          expect(pill.bottom, lessThanOrEqualTo(screen.height - _navTop - 8));
          expect(pill.bottom, closeTo(screen.height - _navTop - kBarGap, 1));
          expect(pill.height, greaterThanOrEqualTo(44));

          final box = t.widget<Container>(
            find
                .descendant(
                  of: find.byType(BackdropFilter),
                  matching: find.byType(Container),
                )
                .first,
          );
          final deco = box.decoration! as BoxDecoration;
          expect(deco.border, isNull);
          final ctx = t.element(find.byType(ToastHost));
          expect(deco.color, ctx.tokens.toast);
        });

        _test('$label: sits above the action bar too', (t) async {
          await _size(t, phone);
          AppState.I.appearance.light = !dark;
          await t.pumpWidget(_app(scale: scale, actionBar: true));
          Toasts.show('Salvato');
          await frames(t);

          final screen = t.view.physicalSize / t.view.devicePixelRatio;
          final barTop = screen.height - (_navTop + kBarGap + kActionBarH);
          expect(_pill(t).bottom, lessThanOrEqualTo(barTop - 8));
        });
      }
    }
  }

  _test('a long line stays at most two lines, ends with an ellipsis at most', (t) async {
    await _size(t, _phones.first);
    await t.pumpWidget(_app(scale: 1.3));
    const long =
        'Un messaggio molto più lungo di una riga intera per la prova del testo';
    Toasts.show(long);
    await frames(t);
    final text = t.widget<Text>(find.text(long));
    expect(text.maxLines, 2);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(_pill(t).width, lessThanOrEqualTo(_phones.first.width * 0.85 + 0.5));
  });

  _test('a new notice replaces the one on screen', (t) async {
    await _size(t, _phones.first);
    await t.pumpWidget(_app(scale: 1.0));
    Toasts.show('Primo');
    await frames(t);
    Toasts.show('Secondo');
    await frames(t);
    expect(_body('Primo'), findsNothing);
    expect(_body('Secondo'), findsOneWidget);
  });

  _test('auto-dismisses after 2.2 s', (t) async {
    await _size(t, _phones.first);
    await t.pumpWidget(_app(scale: 1.0));
    Toasts.show('Fugace');
    await frames(t);
    await t.pump(const Duration(milliseconds: 2300));
    await frames(t);
    expect(_body('Fugace'), findsNothing);
    expect(Toasts.current.value, isNull);
  });

  _test('animations off: the notice appears at once', (t) async {
    await _size(t, _phones.first);
    final was = AppState.I.appearance.animations;
    AppState.I.appearance.animations = false;
    addTearDown(() => AppState.I.appearance.animations = was);
    await t.pumpWidget(_app(scale: 1.0));
    Toasts.show('Subito');
    await t.pump();
    expect(_body('Subito'), findsOneWidget);
  });

  _test('semantics: the notice is a live region with its text', (t) async {
    await _size(t, _phones.first);
    await t.pumpWidget(_app(scale: 1.0));
    Toasts.show('Annunciato');
    await frames(t);
    final live = find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.liveRegion == true,
    );
    expect(live, findsOneWidget);
    expect(
      find.descendant(of: live, matching: find.text('Annunciato')),
      findsOneWidget,
    );
  });

  _test('a source scan: notice strings are short and carry no version', (
    t,
  ) async {
    final src = File('lib/l10n/source_it.dart').readAsStringSync();
    final literal = RegExp("'([^']*)'");
    final problems = <String>[];
    for (final key in _toastKeys) {
      final decl = RegExp('static (?:const|String) $key\\b[^;]*;')
          .firstMatch(src);
      expect(decl, isNotNull, reason: 'missing key $key');
      final text = literal.firstMatch(decl!.group(0)!)?.group(1) ?? '';
      if (text.length > 40) problems.add('$key: ${text.length} chars');
      if (RegExp(r'\d+\.\d+').hasMatch(text) ||
          text.toLowerCase().contains('build')) {
        problems.add('$key: version or build noise');
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('removed notices are not shown by any screen', () {
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (f.path.contains('l10n')) continue;
      final text = f.readAsStringSync();
      // only the calls to showMsg: a status line may keep the same text
      for (final m in RegExp(r'showMsg\(').allMatches(text)) {
        final call = text.substring(m.start, text.indexOf(');', m.start));
        for (final key in _removedKeys) {
          if (call.contains('S.$key')) hits.add('$key in ${f.path}');
        }
      }
    }
    expect(hits, isEmpty, reason: hits.join('\n'));
  });
}
