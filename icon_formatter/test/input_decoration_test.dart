import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/theme.dart';

// Every text field gets its look from inputDecorationTheme (theme.dart). Screens may
// set only labels, hints and icons, so this scan fails when one of them adds a border,
// fill, padding or density of its own.
const _forbidden = [
  'border',
  'enabledBorder',
  'focusedBorder',
  'disabledBorder',
  'errorBorder',
  'focusedErrorBorder',
  'fillColor',
  'filled',
  'contentPadding',
  'isDense',
  'hintStyle',
  'constraints',
  'labelStyle',
];

/// The argument text of every `InputDecoration(...)` call in [src].
Iterable<String> _decorationCalls(String src) sync* {
  for (final m in RegExp(r'\bInputDecoration\(').allMatches(src)) {
    var depth = 1;
    var i = m.end;
    while (i < src.length && depth > 0) {
      final ch = src[i];
      if (ch == '(') depth++;
      if (ch == ')') depth--;
      i++;
    }
    // top level arguments only: a nested IconButton(constraints: ...) is not the field's
    final body = StringBuffer();
    var level = 0;
    for (final ch in src.substring(m.end, i - 1).split('')) {
      if (ch == '(' || ch == '[' || ch == '{') level++;
      if (ch == ')' || ch == ']' || ch == '}') level--;
      if (level == 0) body.write(ch);
    }
    yield body.toString();
  }
}

void main() {
  test('the theme carries the one text field look', () {
    final theme = buildTheme(Appearance());
    final t = AppTokens.dark;
    final input = theme.inputDecorationTheme;
    expect(input.fillColor, t.control);
    expect(input.hintStyle?.color, t.text3);
    // no stroke at rest: the fill alone marks a field; the focused one has a line
    // rounded fields without a stroke at rest
    for (final b in [input.enabledBorder, input.border]) {
      final o = b! as OutlineInputBorder;
      expect(o.borderSide, BorderSide.none);
      expect(o.borderRadius, isNot(BorderRadius.zero));
    }
    final focused = input.focusedBorder! as OutlineInputBorder;
    expect(focused.borderSide.color, t.text2);
  });

  testWidgets('a plain TextField takes the theme decoration', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Appearance()),
        home: const Scaffold(
          body: TextField(decoration: InputDecoration(hintText: 'x')),
        ),
      ),
    );
    final decorator = tester.widget<InputDecorator>(
      find.byType(InputDecorator),
    );
    expect(decorator.decoration.fillColor, AppTokens.dark.control);
    expect(decorator.decoration.filled, isTrue);
  });

  test('no screen overrides the text field decoration', () {
    final offenders = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final path = f.path.replaceAll('\\', '/');
      if (path.contains('/l10n/') || path.endsWith('/app/theme.dart')) continue;
      final src = f.readAsStringSync();
      for (final body in _decorationCalls(src)) {
        final hit = _forbidden.where(
          (n) => RegExp('\\b$n\\s*:').hasMatch(body),
        );
        if (hit.isNotEmpty) offenders.add('$path: ${hit.join(', ')}');
      }
    }
    expect(offenders, isEmpty, reason: 'move these into inputDecorationTheme');
  });

  testWidgets('a floating label sits inside the field, not on its top edge', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(Appearance()),
        home: Scaffold(
          body: DropdownButtonFormField<int>(
            initialValue: 1,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Plate shape'),
            items: const [
              DropdownMenuItem(value: 1, child: Text('Squircle')),
              DropdownMenuItem(value: 2, child: Text('Circle')),
            ],
            onChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    final field = tester.getRect(find.byType(InputDecorator));
    final label = tester.getRect(find.text('Plate shape'));
    // the label must sit in the filled area, below the field's top edge
    expect(label.top, greaterThanOrEqualTo(field.top));
    expect(label.bottom, lessThanOrEqualTo(field.bottom));
  });
}
