// One term per concept in every language: the old words left by earlier
// passes do not come back in the texts (source Italian and the five tables).
// Apply is the launcher step, Install only the APK step, Clean the whole
// cleaning step, Cut out the background step, Re-clean the repeat.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Old or mixed words per language (case-insensitive substrings of the texts).
const _banned = <String, List<String>>{
  'it': ['installa e applica', 'ritaglio', 'ritagli', 'pulisci di nuovo', 'elabora'],
  'en': ['install and apply', 'redo this'],
  'es': ['instalar y aplicar', 'procesar'],
  'fr': ['installer et appliquer', 'renettoyer', 'traiter'],
  'de': ['installieren und anwenden', 'verarbeiten'],
  'pt': ['instalar e aplicar', 'processar'],
};

/// The texts of one table: the value part of each `key<TAB>value` line.
Iterable<String> _values(String path) sync* {
  for (final line in File(path).readAsLinesSync()) {
    final tab = line.indexOf('\t');
    if (tab > 0 && !line.startsWith('#')) yield line.substring(tab + 1);
  }
}

void main() {
  test('the Italian source texts use no old term', () {
    final src = File('lib/l10n/source_it.dart').readAsStringSync();
    final lits = RegExp(r"'([^'\n]*)'").allMatches(src).map((m) => m.group(1)!);
    final bad = <String>[];
    for (final s in lits) {
      for (final w in _banned['it']!) {
        if (s.toLowerCase().contains(w)) bad.add('it: $s');
      }
    }
    expect(bad, isEmpty);
  });

  for (final code in _banned.keys.where((c) => c != 'it')) {
    test('the $code texts use no old term', () {
      final bad = <String>[];
      for (final v in _values('tool/l10n/$code.tsv')) {
        for (final w in _banned[code]!) {
          if (v.toLowerCase().contains(w)) bad.add('$code: $v');
        }
      }
      expect(bad, isEmpty);
    });
  }
}
