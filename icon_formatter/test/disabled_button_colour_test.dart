// A disabled primary button keeps its label in the disabled token (text3) on
// the tonal control fill, in dark and light, with at least 3:1 contrast. The
// label used to stay black on the dark fill: the label colour now comes from
// the button's foreground state, not from a fixed TextStyle colour.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/widgets/n_components.dart';

double _contrast(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final hi = l1 > l2 ? l1 : l2;
  final lo = l1 > l2 ? l2 : l1;
  return (hi + 0.05) / (lo + 0.05);
}

Future<void> _pump(WidgetTester tester, {required bool light, required Widget button}) async {
  final a = Appearance()..light = light;
  AppState.I.appearance.light = light;
  addTearDown(() => AppState.I.appearance.light = false);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(a),
      home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(16), child: button),
      ),
    ),
  );
  await tester.pump();
}

Color _labelColour(WidgetTester tester, String label) {
  final ctx = tester.element(find.text(label));
  return DefaultTextStyle.of(ctx).style.color!;
}

void main() {
  for (final light in [false, true]) {
    final name = light ? 'light' : 'dark';
    final tokens = light ? AppTokens.light : AppTokens.dark;

    testWidgets('disabled NPrimaryButton ($name): token text3 on control, >= 3:1', (
      tester,
    ) async {
      await _pump(
        tester,
        light: light,
        button: NPrimaryButton(
          label: 'Apply to cleaned icons',
          icon: Icons.format_paint_outlined,
          onPressed: null,
        ),
      );
      final colour = _labelColour(tester, 'Apply to cleaned icons');
      expect(colour, tokens.text3, reason: 'disabled label is the grey token');
      expect(colour.toARGB32(), isNot(tokens.onOn.toARGB32()));
      expect(
        _contrast(colour, tokens.control),
        greaterThanOrEqualTo(3.0),
        reason: 'disabled label on its tonal fill',
      );
    });

    testWidgets('enabled NPrimaryButton ($name): accent paper on red', (
      tester,
    ) async {
      await _pump(
        tester,
        light: light,
        button: NPrimaryButton(label: 'Apply in pack', onPressed: () {}),
      );
      final label = _labelColour(tester, 'Apply in pack');
      final button = tester.widget<FilledButton>(find.byType(FilledButton));
      final fill = button.style!.backgroundColor!.resolve({})!;
      expect(label, tokens.accentPaper);
      expect(fill, tokens.accentRed);
      expect(_contrast(label, fill), greaterThanOrEqualTo(4.5));
    });

    testWidgets('disabled theme FilledButton ($name): same grey label, not black', (
      tester,
    ) async {
      await _pump(
        tester,
        light: light,
        button: FilledButton(onPressed: null, child: const Text('Plain action')),
      );
      final colour = _labelColour(tester, 'Plain action');
      expect(colour, tokens.text3);
      expect(_contrast(colour, tokens.control), greaterThanOrEqualTo(3.0));
    });
  }
}
