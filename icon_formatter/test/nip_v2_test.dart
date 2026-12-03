import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/nip_service.dart';
import 'package:icon_formatter/services/nip_zip.dart';

Uint8List _png(int seed) => Uint8List.fromList([137, 80, 78, 71, seed, seed, seed, seed]);

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('nip_v2'));
  tearDown(() => root.deleteSync(recursive: true));

  Directory dir(String n) => Directory('${root.path}/$n')..createSync(recursive: true);

  test('v2 project holds manifest, foregrounds and icons only: no density folders', () async {
    final src = dir('src');
    final a = File('${src.path}/a.png')..writeAsBytesSync(_png(1));
    final aIcon = File('${src.path}/a_icon.png')..writeAsBytesSync(_png(7));
    final b = File('${src.path}/b.png')..writeAsBytesSync(_png(2));
    final dest = File('${root.path}/p.nip');
    await exportNip(
      dest: dest,
      fullState: const {},
      sources: [NipSource(a, key: 'com.a', icon: aIcon), NipSource(b, key: 'com.b')],
    );
    final files = unzipFiles(dest.readAsBytesSync(), maxExpanded: kNipMaxExpanded, maxEntries: kNipMaxEntries, acceptName: isSafeNipEntry);
    final names = files.keys.toList()..sort();
    expect(names, ['foregrounds/com.a.png', 'foregrounds/com.b.png', 'icons/com.a.png', 'manifest.json']);
    expect(names.any((n) => n.contains('drawable')), isFalse);
    final manifest = jsonDecode(utf8.decode(files['manifest.json']!)) as Map<String, dynamic>;
    expect(manifest['formatVersion'], 2);
    expect(manifest.containsKey('state'), isTrue);
    expect(manifest.containsKey('state.json'), isFalse);
  });

  test('v2 read gives the foregrounds back as masters', () async {
    final src = dir('src');
    final a = File('${src.path}/a.png')..writeAsBytesSync(_png(3));
    final dest = File('${root.path}/q.nip');
    await exportNip(dest: dest, fullState: const {}, sources: [NipSource(a, key: 'com.a')]);
    final bundle = await readNip(dest, dir('tmp'));
    expect(bundle.manifest.formatVersion, 2);
    expect(bundle.assetFiles.keys, ['foregrounds/com.a.png']);
    expect(bundle.assetFiles['foregrounds/com.a.png']!.readAsBytesSync(), _png(3));
    final applied = applyNip(bundle: bundle, mode: NipMode.replace, currentState: const {}, assetsDir: dir('assets'));
    expect(applied.images.single.endsWith('com.a.png'), isTrue);
  });

  test('v1 project (state.json and assets/) is still readable', () async {
    final v1Manifest = utf8.encode(jsonEncode({'format': kNipFormat, 'formatVersion': 1, 'appVersion': '1.0.0', 'createdAt': '2026-01-01T00:00:00Z', 'name': 'old'}));
    final v1State = utf8.encode(jsonEncode({'sources': [{'name': 'x.png', 'asset': 'assets/abc.png'}]}));
    final zip = zipFiles({'manifest.json': v1Manifest, 'state.json': v1State, 'assets/abc.png': _png(9)});
    final file = File('${root.path}/v1.nip')..writeAsBytesSync(zip);
    final bundle = await readNip(file, dir('tmp1'));
    expect(bundle.manifest.formatVersion, 1);
    expect(bundle.assetFiles['assets/abc.png']!.readAsBytesSync(), _png(9));
    final applied = applyNip(bundle: bundle, mode: NipMode.replace, currentState: const {}, assetsDir: dir('a1'));
    expect(applied.images.single.endsWith('abc.png'), isTrue);
  });

  test('zip-slip and unknown folders are refused by the name check', () {
    expect(isSafeNipEntry('foregrounds/com.a.png'), isTrue);
    expect(isSafeNipEntry('icons/com.a.png'), isTrue);
    expect(isSafeNipEntry('foregrounds/../evil.png'), isFalse);
    expect(isSafeNipEntry('drawable-xxhdpi/com.a.png'), isFalse);
    expect(isSafeNipEntry('/icons/a.png'), isFalse);
  });
}
