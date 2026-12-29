import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/services/export_service.dart';
import 'package:icon_formatter/services/pack_source_filter.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

void main() {
  test('ZIP masters: <package>.png, appfilter.xml and ready cutouts, no density folders', () async {
    final tmp = await Directory.systemTemp.createTemp('masters_test');
    addTearDown(() => tmp.delete(recursive: true));
    final src = Directory('${tmp.path}/src')..createSync();
    for (final n in ['a', 'b', 'c', 'cut_a']) {
      File('${src.path}/$n.png').writeAsBytesSync([137, 80, 78, 71]);
    }
    File('${src.path}/a_night.png').writeAsBytesSync([137, 80, 78, 71]);
    final apps = [
      IconPackApp(label: 'A', package: 'com.a', activity: '.Main', png: '${src.path}/a.png', nightPng: '${src.path}/a_night.png'),
      IconPackApp(label: 'A day 2', package: 'com.a', activity: '.Main', png: '${src.path}/a.png', calendarDay: 2),
      IconPackApp(label: 'B', package: 'com.b', activity: '', png: '${src.path}/b.png'),
      IconPackApp(label: 'C', package: 'com.c', activity: '', png: '${src.path}/c.png'),
      IconPackApp(label: 'Clock', package: 'com.clock', activity: '', png: '', clock: true),
    ];
    final out = await ExportService.writeMasters(
      apps,
      '${tmp.path}/masters',
      cutouts: {'com.a': '${src.path}/cut_a.png'},
    );
    expect(out.count, 3);
    final rels = Directory(out.dir)
        .listSync(recursive: true)
        .whereType<File>()
        .map((f) => f.path.substring(out.dir.length + 1).replaceAll('\\', '/'))
        .toList()
      ..sort();
    expect(rels, [
      'appfilter.xml',
      'com.a.png',
      'com.b.png',
      'com.c.png',
      'cutouts/com.a.png',
    ]);
    final xml = File('${out.dir}/appfilter.xml').readAsStringSync();
    expect(xml, contains('ComponentInfo{com.a/.Main}'));
    expect(xml, contains('drawable="com.a"'));
    expect(xml, contains('ComponentInfo{com.b/}'));
    final kept = packIconIndexes(rels, {
      'com.a': ('com.a', '.Main'),
      'com.b': ('com.b', ''),
      'com.c': ('com.c', ''),
    });
    expect(kept.map((i) => rels[i]).toList(), ['com.a.png', 'com.b.png', 'com.c.png']);
    expect(Directory(out.dir).listSync().every((e) => !e.path.contains('drawable')), isTrue);
  });

  test('export size is fixed at 512: an old saved size is read and ignored', () {
    final s = ExportSettings()..load({'size': 192, 'naming': 'original'});
    expect(s.size, 512);
  });

  test('validateAppfilter flags duplicate ComponentInfo and invalid drawable chars', () {
    final issues = ExportService.validateAppfilter([
      IconPackApp(label: 'A', package: 'com.a', activity: '.Main', png: 'a.png'),
      IconPackApp(label: 'A dup', package: 'com.a', activity: '.Main', png: 'a2.png'),
      IconPackApp(label: 'Bad', package: 'com.bad-pkg', activity: '', png: 'b.png'),
    ]);
    expect(issues.length, 2);
  });
}
