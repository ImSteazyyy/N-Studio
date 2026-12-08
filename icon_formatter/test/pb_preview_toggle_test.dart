import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_preview_toggle.dart';

/// The dark / light preview switch of the Pack list: both labels, no overflow at
/// phone widths with large text, and a tap reports the chosen side.
void main() {
  Future<void> pump(
    WidgetTester tester, {
    required double width,
    double textScale = 1,
    required ValueChanged<bool> onChanged,
    bool dark = false,
  }) async {
    tester.view.physicalSize = Size(width, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
          ),
          child: child!,
        ),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: PbPreviewToggle(dark: dark, onChanged: onChanged),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  for (final width in [360.0, 411.0]) {
    testWidgets('both sides show at $width dp, text 1.3, no overflow', (tester) async {
      await pump(tester, width: width, textScale: 1.3, onChanged: (_) {});

      expect(find.byKey(const ValueKey('pb-preview-light')), findsOneWidget);
      expect(find.byKey(const ValueKey('pb-preview-dark')), findsOneWidget);
      expect(find.text(S.pbAnteprimaChiara), findsOneWidget);
      expect(find.text(S.pbAnteprimaScura), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('tapping a side reports it', (tester) async {
    final got = <bool>[];
    await pump(tester, width: 360, onChanged: got.add);
    await tester.tap(find.byKey(const ValueKey('pb-preview-dark')));
    await tester.pump();
    expect(got, [true]);

    // the parent rebuilds with the new value; the light side is then the tap
    await pump(tester, width: 360, dark: true, onChanged: got.add);
    await tester.tap(find.byKey(const ValueKey('pb-preview-light')));
    await tester.pump();
    expect(got, [true, false]);
  });

  test('the preview grounds are the dark control and light translucent plate tokens', () {
    expect(pbPreviewFill(true), AppTokens.dark.control);
    expect(pbPreviewFill(false), const Color(0xCCF6F6F8));
    expect(pbPreviewFill(true) == pbPreviewFill(false), isFalse);
  });
}
