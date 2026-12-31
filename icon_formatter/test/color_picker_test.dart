// The shared colour picker: the HEX field (valid, short, invalid), the live
// swatch, and Annulla restoring the first colour.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/widgets/color_picker.dart';

Future<BuildContext> _host(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  late BuildContext ctx;
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Appearance()..light = false),
      home: Builder(
        builder: (c) {
          ctx = c;
          return const Scaffold(body: SizedBox());
        },
      ),
    ),
  );
  return ctx;
}

Color _swatch(WidgetTester tester) {
  final box = tester.widget<Container>(
    find.byKey(const ValueKey('picker-swatch')),
  );
  return (box.decoration as BoxDecoration).color!;
}

void main() {
  testWidgets('a typed #RRGGBB recolours live and applies', (tester) async {
    final ctx = await _host(tester);
    final seen = <int>[];
    final result = showColorPicker(
      ctx,
      initial: 0xFF000000,
      title: 'Pick',
      onChanged: seen.add,
    );
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('picker-hex')), '#12ab34');
    await tester.pump();
    expect(seen.last, 0xFF12AB34);
    expect(_swatch(tester), const Color(0xFF12AB34));
    expect(find.text(S.formatoRrggbb), findsNothing);

    await tester.ensureVisible(find.text(S.applica));
    await tester.pumpAndSettle();
    await tester.tap(find.text(S.applica));
    await tester.pumpAndSettle();
    expect(await result, 0xFF12AB34);
  });

  testWidgets(
    'a short form and a bad code: the short one applies, the bad one shows the error',
    (tester) async {
      final ctx = await _host(tester);
      final seen = <int>[];
      showColorPicker(
        ctx,
        initial: 0xFF000000,
        title: 'Pick',
        onChanged: seen.add,
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const ValueKey('picker-hex')), 'F80');
      await tester.pump();
      expect(seen.last, 0xFFFF8800);

      final before = seen.length;
      await tester.enterText(find.byKey(const ValueKey('picker-hex')), '#12');
      await tester.pump();
      expect(find.text(S.formatoRrggbb), findsOneWidget);
      expect(seen.length, before, reason: 'an invalid code does not recolour');
    },
  );

  testWidgets('Annulla gives null and restores the first colour', (
    tester,
  ) async {
    final ctx = await _host(tester);
    final seen = <int>[];
    final result = showColorPicker(
      ctx,
      initial: 0xFFD71921,
      title: 'Pick',
      onChanged: seen.add,
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('picker-hex')), '#00FF00');
    await tester.pump();
    await tester.ensureVisible(find.text(S.annulla));
    await tester.pumpAndSettle();
    await tester.tap(find.text(S.annulla));
    await tester.pumpAndSettle();
    expect(await result, isNull);
    expect(seen.last, 0xFFD71921);
  });
}
