// The shared scroll fade: a tight gradient under the pinned search band that
// appears only when content scrolls underneath it. No fade in the shell or in
// modal sheets (MenuSheet, style sheet).
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/widgets/scroll_fade.dart';
import 'package:icon_formatter/workspace/studio_top_zone.dart';

void main() {
  test('kScrollFadeH is tight (12..16 dp)', () {
    expect(kScrollFadeH, inInclusiveRange(12, 16));
  });

  for (final light in [false, true]) {
    final name = light ? 'light' : 'dark';
    testWidgets('SolidSearchHeader ($name): fade hidden at rest, visible on scroll', (
      tester,
    ) async {
      final tokens = light ? AppTokens.light : AppTokens.dark;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(Appearance()..light = light),
          home: Scaffold(
            body: CustomScrollView(
              key: const ValueKey('fade-scroll'),
              slivers: [
                SliverPersistentHeader(
                  pinned: true,
                  delegate: SolidSearchHeader(
                    color: tokens.page,
                    child: const SizedBox.expand(),
                  ),
                ),
                SliverList.builder(
                  itemCount: 30,
                  itemBuilder: (_, i) => SizedBox(height: 60, child: Text('row $i')),
                ),
              ],
            ),
          ),
        ),
      );

      final fadeFinder = find.byKey(const ValueKey('pinned-search-fade'));
      expect(fadeFinder, findsOneWidget);
      expect(tester.getSize(fadeFinder).height, kScrollFadeH);
      expect(tester.widget<Opacity>(fadeFinder).opacity, 0);

      await tester.drag(find.byKey(const ValueKey('fade-scroll')), const Offset(0, -120));
      await tester.pump();
      expect(tester.widget<Opacity>(fadeFinder).opacity, 1);

      final box = tester.widget<DecoratedBox>(
        find.descendant(of: fadeFinder, matching: find.byType(DecoratedBox)),
      );
      final gradient = (box.decoration as BoxDecoration).gradient! as LinearGradient;
      expect(gradient.colors.first, tokens.page);
      expect(gradient.colors.last.a, 0);
      expect(tester.takeException(), isNull);
    });
  }

  test('no scroll fade in shell, menu sheet or style sheet', () {
    String read(String p) => File(p).readAsStringSync();
    for (final path in const [
      'lib/app/shell.dart',
      'lib/widgets/menu_sheet.dart',
      'lib/workspace/style_sheet.dart',
    ]) {
      final src = read(path);
      expect(src, isNot(contains('ScrollFadeTop')), reason: path);
      expect(src, isNot(contains('ScrollFadeBottom')), reason: path);
    }
    expect(read('lib/workspace/studio_top_zone.dart'), contains('scrollFadeGradient'));
  });
}
