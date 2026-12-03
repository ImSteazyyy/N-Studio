import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// A UTF-8 text read as Latin-1 shows a lead byte (C2, C3, E2...) followed by a
// C1 or Latin-1 symbol: "Â·" for "·", "Ã©" for "é". Legit text never has these.
final _mojibake = RegExp('[ÂÃâÅÄ][\u0080-¿]');

void main() {
  test('no double-encoded UTF-8 in lib/ or the l10n sources', () {
    final files = <File>[
      for (final root in ['lib', 'tool/l10n'])
        ...Directory(root)
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart') || f.path.endsWith('.tsv'))
            // generated bridge code, not written by hand
            .where((f) => !f.path.replaceAll('\\', '/').contains('src/rust/')),
    ];
    expect(files, isNotEmpty);
    final hits = <String>[];
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final m = _mojibake.firstMatch(lines[i]);
        if (m != null) {
          hits.add('${f.path}:${i + 1}: "${m.group(0)}"');
        }
      }
    }
    expect(hits, isEmpty, reason: hits.join('\n'));
  });
}
