import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/widgets/empty_guide.dart';

// The three-step stepper of the empty states: one line at 1.0, stacked above
// 115% text or when a word would not fit its column. Words never break.
void main() {
  final saved = S.current;
  tearDown(() => S.current = saved);

  const langs = ['it', 'en', 'es', 'fr', 'de', 'pt'];

  for (final code in langs) {
    for (final scale in const [1.0, 1.3]) {
      testWidgets('stepper at $scale in $code, 320 dp wide', (tester) async {
        S.current = stringsFor(code);
        AppState.I.setupDone = true;
        tester.view.physicalSize = const Size(320, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final l = S.current;
        // the German and French labels are the long ones
        final steps = [
          l.studioPasso1Breve,
          l.studioPasso2Breve,
          l.studioPasso3Breve,
        ];
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(extensions: [AppTokens.of(Brightness.light)]),
            home: MediaQuery(
              data: MediaQueryData(
                size: const Size(320, 640),
                textScaler: TextScaler.linear(scale),
              ),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: EmptyGuide(
                    title: l.studioVuotoTitolo,
                    body: l.studioVuotoSub,
                    steps: steps,
                    primaryLabel: l.importaIcone,
                    onPrimary: () {},
                    secondaryLabel: l.studioUsaMieApp,
                    onSecondary: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
        expect(tester.takeException(), isNull);

        final vertical = find.byKey(const ValueKey('stepper-vertical'));
        final row = find.byKey(const ValueKey('stepper-row'));
        expect(vertical.evaluate().length + row.evaluate().length, 1);
        if (scale > 1.15) {
          expect(vertical, findsOneWidget, reason: 'large text stacks');
        }

        // every word is whole: its width fits the label box it sits in
        for (final step in steps) {
          final box = tester.getSize(find.text(step).first);
          final style = TextStyle(fontSize: AppType.caption * scale);
          for (final word in step.split(' ')) {
            final tp = TextPainter(
              text: TextSpan(text: word, style: style),
              textDirection: TextDirection.ltr,
              textScaler: TextScaler.linear(1),
            )..layout();
            expect(
              tp.width,
              lessThanOrEqualTo(box.width + 1),
              reason: '"$word" in "$step" ($code, $scale)',
            );
            tp.dispose();
          }
        }
      });
    }
  }
}
