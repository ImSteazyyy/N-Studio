import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Every asset the code loads by path must be declared in pubspec.yaml, or the
// release build fails to find it (the Licenses page once asked for a missing file).
void main() {
  test('assets named in lib/ are declared in pubspec.yaml', () {
    final pub = File('pubspec.yaml').readAsStringSync();
    final declared = RegExp(r'^\s+-\s+(assets/\S+)\s*$', multiLine: true)
        .allMatches(pub)
        .map((m) => m.group(1)!)
        .toList();
    bool covered(String path) => declared.any((d) => d.endsWith('/') ? path.startsWith(d) : d == path);

    final use = RegExp(r"""['"](assets/[A-Za-z0-9_./-]+\.[A-Za-z0-9]+)['"]""");
    final missing = <String>[];
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!f.path.endsWith('.dart')) continue;
      for (final m in use.allMatches(f.readAsStringSync())) {
        final a = m.group(1)!;
        if (!File(a).existsSync()) continue; // not a real asset path (a string in a message, etc.)
        if (!covered(a)) missing.add('$a (in ${f.path})');
      }
    }
    expect(missing, isEmpty, reason: 'declare these in pubspec.yaml: $missing');
  });
}
