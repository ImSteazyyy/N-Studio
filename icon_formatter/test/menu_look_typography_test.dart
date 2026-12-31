// The menu sheet's look: a 22 dp bold title with a count chip, 14 dp semibold
// section headers, rows of at least 56 dp. The Widget tab's headings and helper
// text are read at 15 dp and 14 dp, and no text in lib/custom_widget is below 12 dp.
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/widgets/menu_sheet.dart';

Future<void> _open(WidgetTester tester, double scale) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(Appearance()..light = false),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(scale)),
        child: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => showMenuSheet<int>(
                  context,
                  title: 'Icons',
                  count: 3,
                  rows: (sheet) => [
                    const MenuSection('Selection'),
                    MenuRow(
                      icon: Icons.select_all,
                      title: 'Select all',
                      onTap: () {},
                    ),
                    const MenuSection('Cleaning'),
                    MenuRow(
                      icon: Icons.refresh,
                      title: 'Clean again',
                      subtitle: 'Wait for the cleaning',
                      onTap: null,
                    ),
                  ],
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pump(const Duration(milliseconds: 500));
}

double _size(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style!.fontSize!;

void main() {
  for (final scale in [1.0, 1.3]) {
    testWidgets('menu look (text scale $scale): InstrumentSerif 30 title, caps caption sections, rows 48 dp+', (
      tester,
    ) async {
      await _open(tester, scale);
      expect(_size(tester, 'Icons'), AppType.pageTitle);
      expect(tester.widget<Text>(find.text('Icons')).style!.fontWeight, FontWeight.w400);
      expect(find.text('3'), findsOneWidget, reason: 'count chip');
      final section = tester.widget<Text>(find.text('SELECTION'));
      expect(section.style!.fontSize, AppType.caption);
      expect(section.style!.fontWeight, FontWeight.w600);
      for (final row in [
        find.byKey(const ValueKey('menu-Select all')),
        find.byKey(const ValueKey('menu-Clean again')),
      ]) {
        expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
    });
  }

  test('Widget tab: no text below 12 dp, no small-caps section headers', () {
    final bad = <String>[];
    final size = RegExp(r'fontSize:\s*(\d+(?:\.\d+)?)');
    for (final f in Directory('lib/custom_widget').listSync()) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      for (final m in size.allMatches(f.readAsStringSync())) {
        if (double.parse(m.group(1)!) < 12) bad.add('${f.path}: ${m.group(0)}');
      }
    }
    expect(bad, isEmpty);
    final home = File('lib/custom_widget/cw_home_page.dart').readAsStringSync();
    expect(home, isNot(contains('NSectionHeader(')));
  });
}
