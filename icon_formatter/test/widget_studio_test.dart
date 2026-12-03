import 'package:flutter/material.dart';
import 'package:icon_formatter/widgets/n_components.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/extras/extras_hub.dart';
import 'package:icon_formatter/extras/widget_studio_view.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';

// Widget Studio with a fake native channel: layout at text scale 1.0 and 1.3,
// light and dark, 360x780; the saved config sent to native; the add-to-home
// fallback; and the entry in the Extras hub. Any overflow or exception fails.

const _channel = MethodChannel('icon_formatter/native');
const _scales = [1.0, 1.3];
const _brightness = {'light': Brightness.light, 'dark': Brightness.dark};

final _c = PackBuilderController.I;

/// What the fake native side answers, and what the page sent to it.
class _Native {
  Map<String, dynamic> state = {
    'apps': <Map<String, String>>[],
    'matched': 0,
    'total': 0,
    'pending': 2,
    'lastCheck': 0,
  };
  bool supported = true;
  bool pinResult = true;
  final calls = <MethodCall>[];

  Future<Object?> handle(MethodCall call) async {
    calls.add(call);
    switch (call.method) {
      case 'widgetState':
        return state;
      case 'widgetPinSupported':
        return supported;
      case 'widgetPin':
        return pinResult;
      case 'widgetSaveConfig':
        return {...state, 'pending': 0};
      default:
        return null;
    }
  }
}

late _Native _native;

void _install(_Native native) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, native.handle);
}

PbRow _row(String pkg, String label) => PbRow(
  PbIcon(id: 'app:$pkg/.Main', label: label, package: pkg, activity: '.Main'),
);

List<PbRow> _apps() => [
  _row('com.a', 'Alpha'),
  _row('com.b', 'Bravo'),
  _row('com.c', 'Charlie'),
];

Widget _app(Widget body, double scale, Brightness brightness) => MaterialApp(
  theme: ThemeData(brightness: brightness, useMaterial3: true),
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

/// Scrolls the page (and, for [inList], the app list inside it) until [key]
/// is on screen, then taps it.
Future<void> _tapKey(
  WidgetTester tester,
  Key key, {
  bool inList = false,
}) async {
  final finder = find.byKey(key);
  if (inList) {
    await tester.ensureVisible(find.byKey(const ValueKey('ws-pick-list')));
    await tester.pumpAndSettle();
    final list = find.descendant(
      of: find.byKey(const ValueKey('ws-pick-list')),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(finder, 40, scrollable: list);
  } else {
    await tester.scrollUntilVisible(
      finder,
      80,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Scrolls the page until [key] is built and on screen (no tap).
Future<void> _reveal(WidgetTester tester, Key key) async {
  await tester.scrollUntilVisible(
    find.byKey(key),
    80,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

/// Lets the fake channel replies (real async work) finish, then rebuilds.
Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 20)),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    _native = _Native();
    _c.rows
      ..clear()
      ..addAll(_apps());
    _install(_native);
  });

  tearDown(() {
    _c.rows.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  });

  for (final scale in _scales) {
    for (final entry in _brightness.entries) {
      testWidgets('layout at scale $scale, ${entry.key}, 360x780', (
        tester,
      ) async {
        _phone(tester);
        _native.state['apps'] = [
          {'pkg': 'com.a', 'act': '.Main', 'label': 'Alpha'},
          {'pkg': 'com.b', 'act': '.Main', 'label': 'Bravo'},
        ];
        await tester.pumpWidget(
          _app(const WidgetStudioPage(), scale, entry.value),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('ws-pin-status')), findsOneWidget);
        expect(find.byKey(const ValueKey('ws-quick-card')), findsOneWidget);
        await _reveal(tester, const ValueKey('ws-save'));
        expect(find.byKey(const ValueKey('ws-save')), findsOneWidget);
        // the two saved apps are restored and ticked
        await _reveal(tester, const ValueKey('ws-pick-list'));
        expect(
          tester
              .widget<CheckboxListTile>(
                find.byKey(const ValueKey('ws-pick-app:com.a/.Main')),
              )
              .value,
          isTrue,
        );
        expect(
          tester
              .widget<CheckboxListTile>(
                find.byKey(const ValueKey('ws-pick-app:com.c/.Main')),
              )
              .value,
          isFalse,
        );
      });
    }
  }

  testWidgets('no apps loaded shows the hint and no save', (tester) async {
    _phone(tester);
    _c.rows.clear();
    await tester.pumpWidget(
      _app(const WidgetStudioPage(), 1.0, Brightness.light),
    );
    await tester.pumpAndSettle();

    await _reveal(tester, const ValueKey('ws-no-apps'));
    expect(find.byKey(const ValueKey('ws-no-apps')), findsOneWidget);
    await _reveal(tester, const ValueKey('ws-save'));
    expect(
      tester
          .widget<NPrimaryButton>(find.byKey(const ValueKey('ws-save')))
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('save sends the picked apps, icons and pack counts', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(
      _app(const WidgetStudioPage(), 1.0, Brightness.light),
    );
    await tester.pumpAndSettle();

    await _tapKey(
      tester,
      const ValueKey('ws-pick-app:com.b/.Main'),
      inList: true,
    );
    await _tapKey(
      tester,
      const ValueKey('ws-pick-app:com.c/.Main'),
      inList: true,
    );
    await _tapKey(tester, const ValueKey('ws-save'));
    await _settle(tester);

    final save = _native.calls.singleWhere(
      (c) => c.method == 'widgetSaveConfig',
    );
    final args = save.arguments as Map;
    final apps = (args['apps'] as List).cast<Map>();
    expect(apps.map((a) => a['pkg']).toList(), ['com.b', 'com.c']);
    expect(apps.first['act'], '.Main');
    expect(apps.first['label'], 'Bravo');
    expect(args['icons'], [null, null]);
    expect(args['matched'], 0);
    expect(args['total'], 3);
    await _reveal(tester, const ValueKey('ws-saved'));
    expect(find.byKey(const ValueKey('ws-saved')), findsOneWidget);
  });

  testWidgets('at most six Quick apps can be picked', (tester) async {
    _phone(tester);
    _c.rows
      ..clear()
      ..addAll([for (var i = 0; i < 7; i++) _row('com.p$i', 'App $i')]);
    await tester.pumpWidget(
      _app(const WidgetStudioPage(), 1.0, Brightness.light),
    );
    await tester.pumpAndSettle();

    for (var i = 0; i < 6; i++) {
      await _tapKey(
        tester,
        ValueKey('ws-pick-app:com.p$i/.Main'),
        inList: true,
      );
    }
    final seventh = tester.widget<CheckboxListTile>(
      find.byKey(const ValueKey('ws-pick-app:com.p6/.Main')),
    );
    expect(seventh.onChanged, isNull);
  });

  testWidgets('a refused add shows the how-to text', (tester) async {
    _phone(tester);
    _native.pinResult = false;
    await tester.pumpWidget(
      _app(const WidgetStudioPage(), 1.0, Brightness.light),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ws-howto')), findsNothing);
    await _tapKey(tester, const ValueKey('ws-pin-quick'));
    expect(find.byKey(const ValueKey('ws-howto')), findsOneWidget);
    expect(
      _native.calls.where((c) => c.method == 'widgetPin').single.arguments,
      {'kind': 'quick'},
    );
  });

  testWidgets('a launcher without pinning shows the how-to text at once', (
    tester,
  ) async {
    _phone(tester);
    _native.supported = false;
    await tester.pumpWidget(
      _app(const WidgetStudioPage(), 1.0, Brightness.light),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ws-howto')), findsOneWidget);
    expect(find.text(S.wsHowTo), findsOneWidget);
  });

  // Widget Studio is off in 1.1.0 (extras_hub.dart): no entry in the hub
  testWidgets('the Extras hub does not list Widget Studio in 1.1.0', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(
      _app(const ExtrasHubScreen(), 1.0, Brightness.dark),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('extra-widgets')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
