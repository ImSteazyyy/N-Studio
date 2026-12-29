import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart' show Appearance;
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/l10n/strings_en.dart';
import 'package:icon_formatter/l10n/strings_it.dart';
import 'package:icon_formatter/screens/pack/pb_theme_sheet.dart';

void main() {
  testWidgets('ShapeRiskDisclaimerBanner wraps cleanly without overflow at 360dp and 412dp in IT/EN', (tester) async {
    Future<void> check(Strings s, double width) async {
      S.current = s;
      await tester.binding.setSurfaceSize(Size(width, 400));
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Appearance()),
          home: const Scaffold(
            body: Padding(
              padding: EdgeInsets.all(16),
              child: ShapeRiskDisclaimerBanner(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(S.formaSquircleDisclaimerTitolo), findsOneWidget);
      expect(find.text(S.formaSquircleDisclaimerTesto), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await check(const Strings(), 360);
    await check(const Strings(), 412);
    await check(const StringsEn(), 360);
    await check(const StringsEn(), 412);
  });
}
