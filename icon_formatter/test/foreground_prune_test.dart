import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/foreground_store.dart';

void main() {
  late Directory tmp;
  late String dir;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('fg_prune_test');
    dir = '${tmp.path}/foregrounds';
    Directory(dir).createSync();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  /// A master of [name] written [ageDays] days ago (larger age = less recently used).
  File master(String name, {int ageDays = 0, int bytes = 10}) {
    final f = File('$dir/$name')..writeAsBytesSync(List.filled(bytes, 1));
    f.setLastModifiedSync(DateTime.now().subtract(Duration(days: ageDays)));
    return f;
  }

  String v(String key) => '${key}_v${ForegroundStore.kMasterVersion}.png';

  test('over the file cap the least recently used masters go first', () async {
    final oldest = master(v('a'), ageDays: 9);
    final mid = master(v('b'), ageDays: 5);
    final newest = master(v('c'), ageDays: 1);

    final n = await pruneForegrounds(
      dir,
      protectedFiles: const {},
      maxFiles: 2,
    );

    expect(n, 1);
    expect(oldest.existsSync(), isFalse);
    expect(mid.existsSync(), isTrue);
    expect(newest.existsSync(), isTrue);
  });

  test('over the byte cap removes until the folder fits', () async {
    final a = master(v('a'), ageDays: 3, bytes: 100);
    final b = master(v('b'), ageDays: 2, bytes: 100);
    final c = master(v('c'), ageDays: 1, bytes: 100);

    await pruneForegrounds(dir, protectedFiles: const {}, maxBytes: 250);

    expect(a.existsSync(), isFalse);
    expect(b.existsSync() && c.existsSync(), isTrue);
  });

  test('masters of items still in use are never removed', () async {
    final protectedOld = master(v('keep'), ageDays: 30);
    final other = master(v('other'), ageDays: 1);

    await pruneForegrounds(
      dir,
      protectedFiles: {v('keep')},
      maxFiles: 1,
    );

    // the protected master stays even though it is the least recently used one
    expect(protectedOld.existsSync(), isTrue);
    expect(other.existsSync(), isFalse, reason: 'the only unprotected master goes');
  });

  test('masters of an older version and leftover temp files go at once', () async {
    final stale = master('app_v1.png', ageDays: 0);
    final tmpFile = master('app_v2.png.tmp', ageDays: 0);
    final current = master(v('app'), ageDays: 0);

    final n = await pruneForegrounds(dir, protectedFiles: {v('app')});

    expect(n, 2);
    expect(stale.existsSync(), isFalse);
    expect(tmpFile.existsSync(), isFalse);
    expect(current.existsSync(), isTrue);
  });

  test('a missing folder is a no-op', () async {
    expect(
      await pruneForegrounds('${tmp.path}/none', protectedFiles: const {}),
      0,
    );
  });

  group('packSourceFor (what the Pack takes from a Studio item)', () {
    late ForegroundStore store;
    setUp(() => store = ForegroundStore(dir));

    test('a stored cut-out is used with alpha, so the Pack plates it once', () async {
      await store.save('com.a', Uint8List.fromList([1]));
      final s = packSourceFor(
        store,
        'com.a',
        '/src/a.png',
        outputPath: '/out/a.png',
      );
      expect(s.path, store.pathFor('com.a'));
      expect(s.alphaForeground, isTrue);
      expect(s.plated, isFalse);
    });

    test('with no cut-out the original is the source, never the plated output', () {
      final s = packSourceFor(
        store,
        'com.b',
        '/src/b.png',
        outputPath: '/out/b.png',
      );
      expect(s.path, '/src/b.png');
      expect(s.alphaForeground, isFalse);
      expect(s.plated, isFalse);
    });

    test('a ready-made PNG keeps its alpha flag', () {
      final s = packSourceFor(
        store,
        'com.c',
        '/src/c.png',
        alphaForeground: true,
        outputPath: '/out/c.png',
      );
      expect(s.path, '/src/c.png');
      expect(s.alphaForeground, isTrue);
    });

    test('bytes only: the plated output is used as it is', () {
      final s = packSourceFor(store, 'com.d', null, outputPath: '/out/d.png');
      expect(s.path, '/out/d.png');
      expect(s.plated, isTrue);
    });

    test('a calendar day never takes the master of the app icon', () async {
      await store.save('com.e', Uint8List.fromList([1]));
      final s = packSourceFor(
        store,
        null,
        '/src/day3.png',
        alphaForeground: true,
        outputPath: '/out/day3.png',
      );
      expect(s.path, '/src/day3.png');
      expect(s.alphaForeground, isTrue);
    });
  });
}
