import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/services/export_service.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

void main() {
  test('ZIP masters: one <package>.png per app, no density folders', () async {
    final tmp = await Directory.systemTemp.createTemp('masters_test');
    addTearDown(() => tmp.delete(recursive: true));
    final src = Directory('${tmp.path}/src')..createSync();
    for (final n in ['a', 'b', 'c']) {
      File('${src.path}/$n.png').writeAsBytesSync([137, 80, 78, 71]);
    }
    File('${src.path}/a_night.png').writeAsBytesSync([137, 80, 78, 71]);
    final apps = [
      IconPackApp(label: 'A', package: 'com.a', activity: '', png: '${src.path}/a.png', nightPng: '${src.path}/a_night.png'),
      IconPackApp(label: 'A day 2', package: 'com.a', activity: '', png: '${src.path}/a.png', calendarDay: 2),
      IconPackApp(label: 'B', package: 'com.b', activity: '', png: '${src.path}/b.png'),
      IconPackApp(label: 'C', package: 'com.c', activity: '', png: '${src.path}/c.png'),
      IconPackApp(label: 'Clock', package: 'com.clock', activity: '', png: '', clock: true),
    ];
    final out = await ExportService.writeMasters(apps, '${tmp.path}/masters');
    expect(out.count, 3);
    final names = Directory(out.dir).listSync(recursive: true).whereType<File>().map((f) => f.path.split(Platform.pathSeparator).last).toList()..sort();
    expect(names, ['com.a.png', 'com.b.png', 'com.c.png']);
    expect(Directory(out.dir).listSync().every((e) => !e.path.contains('drawable')), isTrue);
  });

  test('export size is fixed at 512: an old saved size is read and ignored', () {
    final s = ExportSettings()..load({'size': 192, 'naming': 'original'});
    expect(s.size, 512);
  });
}
