import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/nip_service.dart';
import 'package:icon_formatter/services/nip_zip.dart';

/// Synthetic "image" bytes: deterministic, not a real picture and not anyone's icon.
Uint8List _fake(int seed, int size) => Uint8List.fromList([for (var i = 0; i < size; i++) (i * 31 + seed * 7) & 0xFF]);

Map<String, dynamic> _fullState() => {
      'presets': [
        {'id': 'p1', 'name': 'Soft', 'params': {'frost': 0.3}},
        {'id': 'p2', 'name': 'Hard', 'params': {'frost': 0.9}},
      ],
      'activePresetId': 'p1',
      'scaleMul': 1.2,
      'appearance': {'accent': 0xFFBA4CD4, 'language': 'it', 'style': 'nothing', 'animations': true},
      'bases': [
        {'path': 'C:/Users/someone/private.png'},
      ],
      'autoBackupDir': 'C:/Users/someone/backup',
    };

void main() {
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('nip_test_');
  });

  tearDown(() {
    if (root.existsSync()) root.deleteSync(recursive: true);
  });

  Directory dir(String name) => Directory('${root.path}/$name')..createSync(recursive: true);

  /// Writes a project made of [files] (archive name to bytes) and returns it.
  File writeZip(String name, Map<String, List<int>> files) {
    final f = File('${root.path}/$name');
    f.writeAsBytesSync(zipFiles(files));
    return f;
  }

  List<int> jsonBytes(Object v) => utf8.encode(jsonEncode(v));

  group('round trip', () {
    test('export then import keeps the state, the images and de-duplicates by hash', () async {
      final a = File('${dir('src').path}/one.png')..writeAsBytesSync(_fake(1, 4000));
      final b = File('${dir('src').path}/two.png')..writeAsBytesSync(_fake(2, 3000));
      // same content as one.png under another name: stored once
      final copy = File('${dir('src').path}/copy-of-one.png')..writeAsBytesSync(_fake(1, 4000));

      final dest = File('${root.path}/project.nip');
      await exportNip(
        dest: dest,
        fullState: _fullState(),
        sources: [NipSource(a), NipSource(b), NipSource(copy)],
        now: DateTime.utc(2026, 1, 2, 3, 4, 5),
      );
      expect(dest.existsSync(), isTrue);

      final temp = dir('tmp');
      final bundle = await readNip(dest, temp);
      expect(bundle.manifest.formatVersion, kNipFormatVersion);
      expect(bundle.manifest.createdAt, '2026-01-02T03:04:05.000Z');
      expect(bundle.assetFiles.length, 2, reason: 'identical images share one asset');
      expect(bundle.state['sources'], hasLength(3));

      // personal device data never reaches the file
      expect(bundle.state.containsKey('bases'), isFalse);
      expect(bundle.state.containsKey('autoBackupDir'), isFalse);
      final ap = bundle.state['appearance'] as Map;
      expect(ap.containsKey('language'), isFalse);
      expect(ap['accent'], 0xFFBA4CD4);

      final assets = dir('assets');
      final applied = applyNip(
        bundle: bundle,
        mode: NipMode.replace,
        currentState: const {},
        assetsDir: assets,
      );
      expect(applied.images, hasLength(3));
      expect(File(applied.images[0]).readAsBytesSync(), _fake(1, 4000));
      expect(File(applied.images[1]).readAsBytesSync(), _fake(2, 3000));
      expect(File(applied.images[2]).readAsBytesSync(), _fake(1, 4000));
      expect(applied.state['scaleMul'], 1.2);
    });

    test('a second import into the same assets folder keeps the files already there', () async {
      final a = File('${dir('src').path}/one.png')..writeAsBytesSync(_fake(3, 500));
      final dest = await exportNip(dest: File('${root.path}/p.nip'), fullState: _fullState(), sources: [NipSource(a)]);
      final assets = dir('assets');
      for (var i = 0; i < 2; i++) {
        final bundle = await readNip(dest, dir('tmp$i'));
        final applied = applyNip(bundle: bundle, mode: NipMode.merge, currentState: const {}, assetsDir: assets);
        expect(applied.images, hasLength(1));
      }
      expect(assets.listSync().whereType<File>(), hasLength(1));
    });

    test('a missing source file is skipped, not an error', () async {
      final ghost = File('${root.path}/gone.png');
      final dest = await exportNip(dest: File('${root.path}/p.nip'), fullState: _fullState(), sources: [NipSource(ghost)]);
      final bundle = await readNip(dest, dir('tmp'));
      expect(bundle.assetFiles, isEmpty);
      expect(bundle.state['sources'], isEmpty);
    });
  });

  group('safety', () {
    test('zip slip: an entry that climbs out of the folder is refused', () async {
      final f = writeZip('slip.nip', {
        'manifest.json': jsonBytes({'format': kNipFormat, 'formatVersion': 1}),
        'state.json': jsonBytes({}),
        '../../evil.json': utf8.encode('{}'),
      });
      await expectLater(
        readNip(f, dir('tmp')),
        throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.unsafePath)),
      );
    });

    test('name rules: absolute, backslash, drive letter, dot segments and folders are refused', () {
      for (final bad in ['/etc/passwd', '..\\evil', 'C:/x', 'assets/../x', 'assets/.hidden', 'assets/', 'other/a.png', 'a/b/c.png', '']) {
        expect(isSafeNipEntry(bad), isFalse, reason: bad);
      }
      for (final good in ['manifest.json', 'state.json', 'assets/abc123.png', 'thumbnails/t1.jpg']) {
        expect(isSafeNipEntry(good), isTrue, reason: good);
      }
    });

    test('oversize file is refused before it is read', () async {
      final a = File('${dir('src').path}/one.png')..writeAsBytesSync(_fake(4, 2000));
      final dest = await exportNip(dest: File('${root.path}/p.nip'), fullState: _fullState(), sources: [NipSource(a)]);
      await expectLater(
        readNip(dest, dir('tmp'), maxBytes: 100),
        throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.tooLarge)),
      );
    });

    test('an entry whose declared size passes the cap is refused', () async {
      final f = writeZip('big.nip', {
        'manifest.json': jsonBytes({'format': kNipFormat, 'formatVersion': 1}),
        'state.json': jsonBytes({}),
        'assets/big.bin': _fake(5, 5000),
      });
      await expectLater(
        readNip(f, dir('tmp'), maxExpanded: 1000),
        throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.tooLarge)),
      );
    });

    test('export refuses a project over the size cap', () async {
      final a = File('${dir('src').path}/one.png')..writeAsBytesSync(_fake(6, 3000));
      await expectLater(
        exportNip(dest: File('${root.path}/p.nip'), fullState: _fullState(), sources: [NipSource(a)], maxBytes: 200),
        throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.tooLarge)),
      );
      expect(File('${root.path}/p.nip').existsSync(), isFalse);
    });

    test('a file that is not a zip is refused', () async {
      final f = File('${root.path}/fake.nip')..writeAsStringSync('just text, no archive here at all');
      await expectLater(
        readNip(f, dir('tmp')),
        throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.notZip)),
      );
    });

    test('a corrupted entry fails its CRC check', () async {
      final f = writeZip('crc.nip', {
        'manifest.json': jsonBytes({'format': kNipFormat, 'formatVersion': 1}),
        'state.json': jsonBytes({}),
      });
      final bytes = f.readAsBytesSync();
      // first byte of the manifest payload: local header (30) + "manifest.json" (13)
      bytes[30 + 'manifest.json'.length] ^= 0x55;
      f.writeAsBytesSync(bytes);
      await expectLater(
        readNip(f, dir('tmp')),
        throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.corrupt)),
      );
    });

    test('nothing is written into the temporary folder for a refused file', () async {
      final f = writeZip('slip2.nip', {
        'manifest.json': jsonBytes({'format': kNipFormat, 'formatVersion': 1}),
        'state.json': jsonBytes({}),
        'assets/ok.png': _fake(7, 10),
        'assets/../../x.png': _fake(8, 10),
      });
      final temp = dir('tmp');
      await expectLater(readNip(f, temp), throwsA(isA<NipException>()));
      expect(temp.listSync(), isEmpty);
    });
  });

  group('manifest', () {
    test('a manifest of another format is not a project', () async {
      final f = writeZip('other.nip', {
        'manifest.json': jsonBytes({'format': 'something-else', 'formatVersion': 1}),
        'state.json': jsonBytes({}),
      });
      await expectLater(
        readNip(f, dir('tmp')),
        throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.notProject)),
      );
    });

    test('a bad manifest (missing or wrong version field) is refused', () async {
      for (final m in [
        {'format': kNipFormat},
        {'format': kNipFormat, 'formatVersion': 'one'},
        {'format': kNipFormat, 'formatVersion': 0},
        {'format': kNipFormat, 'formatVersion': 1, 'name': 42},
      ]) {
        final f = writeZip('bad.nip', {'manifest.json': jsonBytes(m), 'state.json': jsonBytes({})});
        await expectLater(
          readNip(f, dir('tmp')),
          throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.manifest)),
          reason: '$m',
        );
      }
    });

    test('a manifest that is not JSON is refused', () async {
      final f = writeZip('broken.nip', {
        'manifest.json': utf8.encode('{not json'),
        'state.json': jsonBytes({}),
      });
      await expectLater(
        readNip(f, dir('tmp')),
        throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.manifest)),
      );
    });

    test('a project from a newer format is refused with a version error', () async {
      final f = writeZip('new.nip', {
        'manifest.json': jsonBytes({'format': kNipFormat, 'formatVersion': kNipFormatVersion + 1}),
        'state.json': jsonBytes({}),
      });
      await expectLater(
        readNip(f, dir('tmp')),
        throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.version)),
      );
    });

    test('a state.json whose presets are not a list is refused', () async {
      final f = writeZip('state.nip', {
        'manifest.json': jsonBytes({'format': kNipFormat, 'formatVersion': 1}),
        'state.json': jsonBytes({'presets': 'nope'}),
      });
      await expectLater(
        readNip(f, dir('tmp')),
        throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.corrupt)),
      );
    });
  });

  group('merge or replace', () {
    final current = {
      'presets': [
        {'id': 'a', 'name': 'Preset', 'params': {}},
      ],
      'activePresetId': 'a',
      'scaleMul': 2.0,
    };
    final imported = {
      'presets': [
        {'id': 'a', 'name': 'Preset', 'params': {}}, // same id: the same preset
        {'id': 'b', 'name': 'Preset', 'params': {'x': 1}}, // new id, clashing name
      ],
      'activePresetId': 'b',
      'scaleMul': 0.5,
    };

    test('merge keeps the current settings and adds the new presets with a free name', () {
      final out = mergeNipState(current, imported, mode: NipMode.merge);
      final presets = (out['presets'] as List).cast<Map>();
      expect(presets.map((p) => p['id']), ['a', 'b']);
      expect(presets[1]['name'], 'Preset (2)');
      expect(out['scaleMul'], 2.0);
      expect(out['activePresetId'], 'a');
    });

    test('replace takes the project as it is', () {
      final out = mergeNipState(current, imported, mode: NipMode.replace);
      expect((out['presets'] as List).map((p) => (p as Map)['id']), ['a', 'b']);
      expect(out['scaleMul'], 0.5);
      expect(out['activePresetId'], 'b');
    });

    test('replace keeps the current keys the project does not carry', () {
      final out = mergeNipState({'scaleMul': 2.0, 'offsetX': 3.0}, {'scaleMul': 0.5}, mode: NipMode.replace);
      expect(out, {'scaleMul': 0.5, 'offsetX': 3.0});
    });
  });

  group('state filter', () {
    test('only shared keys and the shared part of the appearance are kept', () {
      final out = nipStateFrom(_fullState());
      expect(out.keys, containsAll(['presets', 'activePresetId', 'scaleMul']));
      expect(out.containsKey('bases'), isFalse);
      expect((out['appearance'] as Map).keys, unorderedEquals(['accent', 'style']));
    });
  });

  test('an empty file is refused', () async {
    final f = File('${root.path}/empty.nip')..writeAsBytesSync(Uint8List(0));
    await expectLater(readNip(f, dir('tmp')), throwsA(isA<NipException>()));
  });
}
