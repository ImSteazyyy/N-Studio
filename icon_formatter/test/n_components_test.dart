import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/widgets/common.dart' show kRowMinHeight;
import 'package:icon_formatter/widgets/n_components.dart';

Widget _host(Widget child, {double scale = 1.0, double width = 360}) {
  return MaterialApp(
    theme: buildTheme(AppState.I.appearance),
    home: MediaQuery(
      data: MediaQueryData(textScaler: TextScaler.linear(scale)),
      child: Scaffold(
        body: Center(
          child: SizedBox(width: width, child: child),
        ),
      ),
    ),
  );
}

void main() {
  setUp(() {
    AppState.I.appearance.style = UiStyle.nothing;
  });

  testWidgets('NPrimaryButton is a 52 dp pill and calls back on tap', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      _host(NPrimaryButton(label: 'Start', onPressed: () => taps++)),
    );
    final size = tester.getSize(find.byType(FilledButton));
    expect(size.height, NPrimaryButton.height);
    await tester.tap(find.text('Start'));
    expect(taps, 1);
  });

  testWidgets('NSecondaryButton is a 48 dp pill with an icon', (tester) async {
    await tester.pumpWidget(
      _host(NSecondaryButton(label: 'More', icon: Icons.add, onPressed: () {})),
    );
    expect(
      tester.getSize(find.byType(OutlinedButton)).height,
      NSecondaryButton.height,
    );
    expect(find.byIcon(Icons.add), findsOneWidget);
  });

  testWidgets('NFitLabel scales a slightly long label down, not with "..."', (
    tester,
  ) async {
    const label = 'Abcdefghijklmnopqrstuvwxyz';
    const style = TextStyle(fontSize: AppType.bodyLarge);
    // 90% of the natural width: the label shrinks a little to fit
    final natural = (TextPainter(
      text: const TextSpan(text: label, style: style),
      textDirection: TextDirection.ltr,
    )..layout()).width;
    await tester.pumpWidget(
      _host(const NFitLabel(label, style: style), width: natural * 0.9),
    );
    expect(find.byType(FittedBox), findsOneWidget);
    final text = tester.widget<Text>(find.text(label));
    expect(text.overflow, isNot(TextOverflow.ellipsis));
    expect(text.maxLines, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('NFitLabel never goes below 80% before it cuts with "..."', (
    tester,
  ) async {
    const label = 'Abcdefghijklmnopqrstuvwxyz';
    await tester.pumpWidget(
      _host(
        const NFitLabel(label, style: TextStyle(fontSize: AppType.bodyLarge)),
        width: 40,
      ),
    );
    final text = tester.widget<Text>(find.text(label));
    expect(text.overflow, TextOverflow.ellipsis);
    expect(text.style?.fontSize, AppType.bodyLarge * kLabelFloor);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'NToggleTile is a full-width row of at least 56 dp that toggles on a tap',
    (tester) async {
      var on = false;
      await tester.pumpWidget(
        _host(
          StatefulBuilder(
            builder: (context, set) => NToggleTile(
              icon: Icons.notifications_none,
              title: 'Notifications',
              subtitle: 'Shown on the home screen',
              value: on,
              onChanged: (v) => set(() => on = v),
            ),
          ),
        ),
      );
      final row = tester.getSize(find.byType(InkWell).first);
      expect(row.height, greaterThanOrEqualTo(kRowMinHeight));
      expect(row.width, 360);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
      await tester.tap(find.text('Notifications'));
      await tester.pump();
      expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    },
  );
}
