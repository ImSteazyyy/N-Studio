// Generator page: setup steps, key sheet, consent gate, generate with a fake client,
// results, send to Studio, error states and layout. No network: the client is a fake.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/extras/gemini_page.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/services/gemini_client.dart';
import 'package:icon_formatter/services/gemini_key_store.dart';
import 'package:icon_formatter/services/gemini_settings.dart';
import 'package:icon_formatter/widgets/common.dart' show kButtonHeight;
import 'package:icon_formatter/widgets/liquid_glass.dart' show GlassInsets;

const _key = 'TEST-KEY-widget-0123456789';
const _ch = MethodChannel('test/gemini_widgets');

// the shell's floating nav height, passed as GlassInsets so the layout matches the app
const _navInset = 76.0;

// a real 1x1 PNG, so Image.memory can decode the candidates
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _FakeClient extends GeminiClient {
  int calls = 0;
  int? lastCount;
  String? lastKey;
  String? lastPrompt;

  /// When set, the call fails with this kind (after [gate] opens, if any).
  GeminiErrorKind? fail;

  /// When set, the call waits until the test completes it.
  Completer<void>? gate;

  @override
  Future<List<Uint8List>> generateCandidates({
    required String apiKey,
    required String model,
    required String prompt,
    required int count,
    Uint8List? reference,
    GeminiCancel? cancel,
  }) async {
    calls++;
    lastCount = count;
    lastKey = apiKey;
    lastPrompt = prompt;
    if (gate != null) await gate!.future;
    if (fail != null) throw GeminiException(fail!);
    return [for (var i = 0; i < count; i++) Uint8List.fromList(_png)];
  }
}

void main() {
  late Directory tmp;
  late GeminiSettings settings;
  late _FakeClient client;
  final store = <String, String>{};
  final calls = <String>[];
  final savedForStudio = <Uint8List>[];

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GeminiKeyStore.channel = _ch;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_ch, (call) async {
          calls.add(call.method);
          switch (call.method) {
            case 'geminiKeyStatus':
              return store.containsKey('k');
            case 'geminiKeySave':
              store['k'] = (call.arguments as Map)['key'] as String;
              return true;
            case 'geminiKeyLoad':
              return store['k'];
            case 'geminiKeyRemove':
              store.remove('k');
              return null;
          }
          return null;
        });
    // the key sheet's Paste button reads the clipboard
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') return {'text': _key};
          return null;
        });
  });

  setUp(() {
    store.clear();
    calls.clear();
    savedForStudio.clear();
    tmp = Directory.systemTemp.createTempSync('gemini_widgets');
    settings = GeminiSettings(File('${tmp.path}/gemini_settings.json'));
    client = _FakeClient();
    S.current = stringsFor('it');
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    AppState.I.pendingGeneratedImages.clear();
    AppState.I.developerMode = false;
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    ThemeData? theme,
    double textScale = 1.0,
    Size? size,
    String lang = 'it',
    VoidCallback? onOpenStudio,
  }) async {
    S.current = stringsFor(lang);
    tester.view.devicePixelRatio = 1;
    // tall by default so the buttons are on screen; the layout cases pass 360x780
    tester.view.physicalSize = size ?? const Size(360, 2400);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? ThemeData(extensions: const [AppTokens.light]),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!,
        ),
        home: Scaffold(
          body: GlassInsets(
            bottom: _navInset,
            child: GeminiPage(
              client: client,
              settings: settings,
              onOpenStudio: onOpenStudio,
              saveForStudio: (png) async {
                savedForStudio.add(png);
                return 'studio/test.png';
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> enterPrompt(WidgetTester tester, String text) async {
    await tester.enterText(find.byKey(const ValueKey('gem-prompt')), text);
    await tester.pump();
  }

  /// Ready state: key saved and consent given, so Generate is on.
  void makeReady() {
    store['k'] = _key;
    settings.consent = true;
  }

  Future<void> generate(WidgetTester tester, [String text = 'a fox']) async {
    await enterPrompt(tester, text);
    await tester.tap(find.text(S.gemGenerate));
    await tester.pumpAndSettle();
  }

  FilledButton generateButton(WidgetTester tester) => tester.widget(
    find.ancestor(
      of: find.text(S.gemGenerate),
      matching: find.byType(FilledButton),
    ),
  );

  testWidgets('no key: two setup steps, Generate is off and nothing is sent', (
    tester,
  ) async {
    await pumpPage(tester);
    expect(find.text(S.gemSetupTitle), findsOneWidget);
    expect(find.text(S.gemKeyAdd), findsOneWidget);
    expect(find.text(S.gemConsentAllow), findsOneWidget);
    await enterPrompt(tester, 'a fox');
    expect(generateButton(tester).onPressed, isNull);
    await tester.tap(find.text(S.gemGenerate));
    await tester.pump();
    expect(client.calls, 0);
    expect(find.text(S.gemConsentTitle), findsNothing);
  });

  testWidgets('consent gate: Allow opens the dialog; declining sends nothing', (
    tester,
  ) async {
    store['k'] = _key;
    await pumpPage(tester);
    await tester.tap(find.text(S.gemConsentAllow));
    await tester.pumpAndSettle();
    expect(find.text(S.gemConsentTitle), findsOneWidget);
    await tester.tap(find.text(S.gemConsentDecline));
    await tester.pumpAndSettle();
    expect(settings.consent, isFalse);
    expect(client.calls, 0);
    expect(client.lastKey, isNull);
  });

  testWidgets('accepting Allow completes the setup and shows the ready row', (
    tester,
  ) async {
    store['k'] = _key;
    await pumpPage(tester);
    await tester.tap(find.text(S.gemConsentAllow));
    await tester.pumpAndSettle();
    await tester.tap(find.text(S.gemConsentAccept));
    await tester.pumpAndSettle();
    expect(settings.consent, isTrue);
    expect(find.text(S.gemSetupTitle), findsNothing);
    expect(
      find.text(S.gemReadyStatus(GeminiKeyStore.mask(_key))),
      findsOneWidget,
    );
    expect(find.text(S.gemManage), findsOneWidget);
  });

  testWidgets('key sheet: paste, save; the page shows only the masked key', (
    tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.text(S.gemKeyAdd));
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('gem-key-field')),
    );
    expect(field.obscureText, isTrue);
    await tester.tap(find.text(S.gemPaste));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('gem-key-field')))
          .controller!
          .text,
      _key,
    );
    await tester.tap(find.text(S.gemKeySaveBtn));
    await tester.pumpAndSettle();
    expect(store['k'], _key);
    expect(find.textContaining(_key), findsNothing);
    expect(find.text(S.gemKeyDone(GeminiKeyStore.mask(_key))), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets(
    'manage sheet: removing the key asks first and returns to setup',
    (tester) async {
      makeReady();
      await pumpPage(tester);
      await tester.tap(find.text(S.gemManage));
      await tester.pumpAndSettle();
      await tester.tap(find.text(S.gemKeyRemove));
      await tester.pumpAndSettle();
      expect(find.text(S.gemKeyRemoveConfirm), findsOneWidget);
      await tester.tap(find.text(S.gemKeyRemove).last);
      await tester.pumpAndSettle();
      expect(store.containsKey('k'), isFalse);
      expect(find.text(S.gemSetupTitle), findsOneWidget);
      await tester.pump(const Duration(seconds: 8));
    },
  );

  testWidgets('manage sheet: revoking consent turns Generate off again', (
    tester,
  ) async {
    makeReady();
    await pumpPage(tester);
    await tester.tap(find.text(S.gemManage));
    await tester.pumpAndSettle();
    await tester.tap(find.text(S.gemConsentRevoke));
    await tester.pumpAndSettle();
    expect(settings.consent, isFalse);
    expect(find.text(S.gemSetupTitle), findsOneWidget);
    expect(find.text(S.gemConsentAllow), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('generate with the stored key shows the candidates', (
    tester,
  ) async {
    makeReady();
    await pumpPage(tester);
    await generate(tester);
    expect(client.calls, 1);
    expect(client.lastKey, _key);
    expect(client.lastCount, 1);
    expect(find.byType(Image), findsOneWidget);
    expect(find.text(S.gemSendStudio), findsOneWidget);
    expect(find.text(S.gemDisclaimer), findsOneWidget);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets(
    'keyboard open (viewInsets 300, 360x780): Generate and the prompt stay visible',
    (tester) async {
      makeReady();
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await pumpPage(tester, size: const Size(360, 780));
      await tester.pump(const Duration(milliseconds: 300));
      // the button rises above the keyboard: its bottom is above the 300 dp inset
      final gen = tester.getRect(find.text(S.gemGenerate));
      expect(gen.bottom, lessThanOrEqualTo(780 - 300 + 1));
      // the prompt field is on screen (scrolled into view if needed) and above the button
      await tester.ensureVisible(find.byKey(const ValueKey('gem-prompt')));
      await tester.pump();
      final prompt = tester.getRect(find.byKey(const ValueKey('gem-prompt')));
      expect(prompt.top, greaterThanOrEqualTo(0));
      expect(prompt.bottom, lessThanOrEqualTo(gen.top + 1));
    },
  );

  testWidgets('style reaches Gemini without rewriting the text field', (
    tester,
  ) async {
    makeReady();
    await pumpPage(tester);
    await enterPrompt(tester, 'a fox');
    await tester.ensureVisible(find.text(S.gemPresetRound));
    await tester.tap(find.text(S.gemPresetRound));
    await tester.pump();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('gem-prompt')))
          .controller!
          .text,
      'a fox',
    );
    await tester.tap(find.text(S.gemGenerate));
    await tester.pumpAndSettle();
    expect(client.lastPrompt, 'a fox\n${S.gemPresetRoundText}');
  });

  testWidgets('results: pick the second candidate and send it to the Studio', (
    tester,
  ) async {
    makeReady();
    var studioOpened = false;
    await pumpPage(tester, onOpenStudio: () => studioOpened = true);
    await tester.tap(find.text('2'));
    await tester.pump();
    await generate(tester);
    expect(find.byType(Image), findsNWidgets(2));
    await tester.tap(find.byType(Image).at(1));
    await tester.pump();
    await tester.tap(find.text(S.gemSendStudio));
    await tester.pumpAndSettle();
    expect(savedForStudio.length, 1);
    expect(AppState.I.pendingGeneratedImages, ['studio/test.png']);
    await tester.pump(const Duration(seconds: 8));
    expect(studioOpened, isTrue);
  });

  testWidgets('use as pack icon with an empty Pack shows the empty message', (
    tester,
  ) async {
    makeReady();
    await pumpPage(tester);
    await generate(tester);
    await tester.tap(find.text(S.gemSendPack));
    await tester.pumpAndSettle();
    // an empty Pack: no app to pick, so no sheet opens (the message is a toast,
    // which this harness does not mount)
    expect(find.byType(BottomSheet), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 8));
  });

  final errorCases = <String, (GeminiErrorKind, String Function())>{
    'bad key': (GeminiErrorKind.badKey, () => S.gemErrBadKey),
    'quota': (GeminiErrorKind.quota, () => S.gemErrQuota),
    'network': (GeminiErrorKind.network, () => S.gemErrNetwork),
    'blocked content': (GeminiErrorKind.blocked, () => S.gemErrBlocked),
  };
  for (final e in errorCases.entries) {
    testWidgets('error ${e.key}: plain message and Retry calls again', (
      tester,
    ) async {
      makeReady();
      client.fail = e.value.$1;
      await pumpPage(tester);
      await generate(tester);
      expect(find.text(e.value.$2()), findsOneWidget);
      expect(find.text(S.gemRetry), findsOneWidget);
      client.fail = null;
      await tester.tap(find.text(S.gemRetry));
      await tester.pumpAndSettle();
      expect(client.calls, 2);
      expect(find.text(e.value.$2()), findsNothing);
      expect(find.byType(Image), findsOneWidget);
    });
  }

  testWidgets('cancel while running: progress bar, then a neutral line', (
    tester,
  ) async {
    makeReady();
    client.gate = Completer<void>();
    client.fail = GeminiErrorKind.cancelled;
    await pumpPage(tester);
    await enterPrompt(tester, 'a fox');
    await tester.tap(find.text(S.gemGenerate));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(find.text(S.gemCancel));
    await tester.pump();
    client.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text(S.gemErrCancelled), findsOneWidget);
    expect(find.text(S.gemRetry), findsNothing);
    await tester.pump(const Duration(seconds: 8));
  });

  testWidgets('the developer model field shows only with developer mode', (
    tester,
  ) async {
    AppState.I.developerMode = false;
    await pumpPage(tester);
    expect(find.text(S.gemModelSection), findsNothing);
    AppState.I.developerMode = true;
    await pumpPage(tester);
    expect(find.text(S.gemModelSection), findsOneWidget);
  });

  // layout: the pinned Generate bar and the last card stay above the floating nav,
  // in every language, at both text scales, light and dark, on a 360x780 phone
  const phone = Size(360, 780);
  for (final lang in appLanguages.keys) {
    for (final scale in [1.0, 1.3]) {
      for (final dark in [false, true]) {
        testWidgets(
          'layout $lang, text scale $scale, ${dark ? 'dark' : 'light'}: '
          'results and bar clear of the nav',
          (tester) async {
            makeReady();
            await pumpPage(
              tester,
              size: phone,
              textScale: scale,
              lang: lang,
              theme: dark
                  ? ThemeData(
                      brightness: Brightness.dark,
                      extensions: const [AppTokens.dark],
                    )
                  : ThemeData(extensions: const [AppTokens.light]),
            );
            expect(tester.takeException(), isNull);
            await generate(tester);
            expect(tester.takeException(), isNull);

            // the pinned Generate bar sits above the floating nav
            final barTop =
                phone.height - _navInset - AppSpace.md - kButtonHeight;
            final button = tester.getRect(
              find.ancestor(
                of: find.text(S.gemGenerate),
                matching: find.byType(FilledButton),
              ),
            );
            expect(button.bottom, lessThanOrEqualTo(phone.height - _navInset));

            // scroll to the end: the last card must end above the pinned bar
            for (var i = 0; i < 12; i++) {
              await tester.drag(
                find.byKey(const ValueKey('gem-scroll')),
                const Offset(0, -400),
              );
              await tester.pump();
              expect(tester.takeException(), isNull);
            }
            expect(find.text(S.gemDisclaimer), findsOneWidget);
            final last = tester.getRect(find.text(S.gemDisclaimer));
            expect(last.bottom, lessThanOrEqualTo(barTop));
            await tester.pump(const Duration(seconds: 8));
          },
        );
      }
    }
  }

  for (final scale in [1.0, 1.3]) {
    testWidgets(
      'layout setup, text scale $scale, 360x780: all steps on screen',
      (tester) async {
        await pumpPage(tester, size: phone, textScale: scale, lang: 'de');
        expect(tester.takeException(), isNull);
        expect(find.text(S.gemSetupTitle), findsOneWidget);
        // the setup card may be taller than the phone: the second step scrolls into view
        await tester.ensureVisible(find.text(S.gemConsentAllow));
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.text(S.gemConsentAllow), findsOneWidget);
        await tester.pump(const Duration(seconds: 8));
      },
    );
  }
}
