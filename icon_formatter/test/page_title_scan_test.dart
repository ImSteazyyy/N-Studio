// Consistency scan: page files do not define their own title text style.
// Titles come from LargeHeader (pages) or UiText (sheets, dialogs, rows).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A TextStyle literal with a title size, written inside a page file.
final _ownTitle = RegExp(
  r'TextStyle\(\s*fontSize:\s*AppType\.(title|pageTitle|display)\b',
);

const _pageDirs = ['lib/screens', 'lib/extras', 'lib/workspace'];

const _pageFiles = ['lib/widgets/onboarding_pages.dart'];

const _exemptTitleFiles = {
  'lib/screens/settings_screen.dart', // app name hero card under icon
  'lib/screens/settings_whats_new.dart', // dedicated modal changelog sheet
};

void main() {
  test('page files do not define their own title TextStyle', () {
    final files = <File>[
      for (final d in _pageDirs)
        ...Directory(d)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart')),
      for (final f in _pageFiles) File(f),
    ];
    expect(files, isNotEmpty);
    final bad = <String>[];
    for (final f in files) {
      final rel = f.path.replaceAll('\\', '/');
      if (_exemptTitleFiles.contains(rel)) continue;
      final text = f.readAsStringSync();
      for (final m in _ownTitle.allMatches(text)) {
        final line = '\n'.allMatches(text.substring(0, m.start)).length + 1;
        bad.add('${f.path}:$line');
      }
    }
    expect(
      bad,
      isEmpty,
      reason: 'use UiText.sheetTitle or LargeHeader:\n${bad.join('\n')}',
    );
  });
}
