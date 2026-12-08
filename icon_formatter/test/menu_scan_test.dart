// Scan of lib/: every menu uses the shared menu sheet (no pop-up menus, no
// ad-hoc menu sheets outside the allowlist), and every icon-only button says
// what it does (tooltip or semantic label). Plain text search with balanced
// parentheses, so it reads the call as written, not its line number.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Content sheets that are not menus (a text box, a result, a picker of rows).
/// Each entry is file -> reason; any other showModalBottomSheet( is a failure.
const _contentSheets = <String, String>{
  'lib/widgets/liquid_glass.dart': 'the sheet host itself (showAppSheet)',
  'lib/extras/gemini_page.dart':
      'the key text box and the pick of a Gemini row (not menus)',
  'lib/screens/studio_screen.dart': 'studio mode/source picker content sheet',
  'lib/widgets/feature_guide_sheet.dart': 'first-visit feature guide sheet',
};

final _iconButton = RegExp(r'\b(IconButton|IconAction|GlassIconButton)\(');

/// The source of the call that opens at [open] (the "(" index), up to its ")".
String _callText(String src, int open) {
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    final ch = src[i];
    if (ch == '(') depth++;
    if (ch == ')') {
      depth--;
      if (depth == 0) return src.substring(open, i + 1);
    }
  }
  return src.substring(open);
}

List<File> _dartFiles() => [
  for (final f in Directory('lib').listSync(recursive: true))
    if (f is File && f.path.endsWith('.dart') && !f.path.contains('/src/rust/'))
      f,
];

String _rel(File f) => f.path.replaceAll('\\', '/');

void main() {
  final files = _dartFiles();

  test('no pop-up menus: every menu is a menu sheet', () {
    final bad = <String>[];
    final banned = RegExp(r'PopupMenuItem\b|PopupMenuButton\b|showMenu\s*[<(]');
    for (final f in files) {
      final src = f.readAsStringSync();
      for (final m in banned.allMatches(src)) {
        final line = '\n'.allMatches(src.substring(0, m.start)).length + 1;
        bad.add('${_rel(f)}:$line ${m.group(0)}');
      }
    }
    expect(bad, isEmpty, reason: 'use showMenuSheet / MenuRow instead');
  });

  test('bottom sheets: showModalBottomSheet only in the allowlisted host', () {
    final bad = <String>[];
    for (final f in files) {
      final rel = _rel(f);
      final src = f.readAsStringSync();
      if (!src.contains('showModalBottomSheet')) continue;
      if (_contentSheets.containsKey(rel)) continue;
      bad.add(rel);
    }
    expect(
      bad,
      isEmpty,
      reason: 'menus use showMenuSheet; content sheets must be allowlisted',
    );
  });

  test('every icon-only button has a tooltip or a semantic label', () {
    final bad = <String>[];
    for (final f in files) {
      final src = f.readAsStringSync();
      for (final m in _iconButton.allMatches(src)) {
        // the class declarations themselves are not buttons
        final before = src.substring(0, m.start);
        final lineStart = before.lastIndexOf('\n') + 1;
        if (src.substring(lineStart, m.start).trimLeft().startsWith('class ')) {
          continue;
        }
        final call = _callText(src, m.end - 1);
        // a constructor declaration (this.icon, super.key) is not a button
        if (call.contains('this.')) continue;
        final labelled =
            call.contains('tooltip:') ||
            call.contains('semanticLabel:') ||
            call.contains('label:');
        if (!labelled) {
          final line = '\n'.allMatches(before).length + 1;
          bad.add('${_rel(f)}:$line ${m.group(1)}');
        }
      }
    }
    expect(
      bad,
      isEmpty,
      reason: 'add tooltip: (it is also the semantics label) to each',
    );
  });
}
