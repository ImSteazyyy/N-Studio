import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:icon_formatter/services/nip_service.dart'
    show kNipFormat, kNipFormatVersion;
import 'package:icon_formatter/services/nip_zip.dart' show unzipFiles;
import 'package:icon_formatter/services/pack_nip_export.dart';

void main() {
  test('packNipFileName formats YYYYMMDD', () {
    expect(
      packNipFileName(DateTime(2026, 12, 26, 17, 45)),
      'nstudio-pack-20261226.nip',
    );
  });

  test('sanitizePackNipKey strips traversal and unsafe chars', () {
    expect(sanitizePackNipKey('../com.foo/bar:baz'), 'com.foo_bar_baz');
    expect(sanitizePackNipKey('..'), 'icon');
    expect(sanitizePackNipKey('   '), 'icon');
  });

  test('buildPackNipArchive round-trips ZIP, handles duplicates, protected, no host paths, and partial errors', () async {
    final tmp = await Directory.systemTemp.createTemp('pack_nip_export_test_');
    addTearDown(() async {
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    final orig1 = File(p.join(tmp.path, 'orig1.png'));
    final fg1 = File(p.join(tmp.path, 'fg1.png'));
    final icon1 = File(p.join(tmp.path, 'icon1.png'));
    final dark1 = File(p.join(tmp.path, 'dark1.png'));
    final light1 = File(p.join(tmp.path, 'light1.png'));
    final orig2 = File(p.join(tmp.path, 'orig2.png'));

    final bOrig1 = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1]);
    final bFg1 = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 2]);
    final bIcon1 = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 3]);
    final bDark1 = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 4]);
    final bLight1 = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 5]);
    final bOrig2 = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 6]);

    await orig1.writeAsBytes(bOrig1);
    await fg1.writeAsBytes(bFg1);
    await icon1.writeAsBytes(bIcon1);
    await dark1.writeAsBytes(bDark1);
    await light1.writeAsBytes(bLight1);
    await orig2.writeAsBytes(bOrig2);

    final missingPath = p.join(tmp.path, 'does_not_exist.png');

    final result = await buildPackNipArchive(
      packName: 'My Pack',
      now: DateTime.utc(2026, 12, 26, 12, 0),
      state: const {
        'packName': 'My Pack',
        'packPresetId': 'nothing_dark',
        'iconThemeMode': 'dark',
      },
      rows: [
        PackNipRowInput(
          package: 'com.example.dup',
          label: 'Dup One',
          activity: '.Main',
          treatment: 'placeOnly',
          protected: true,
          sourceKind: 'custom',
          originalPath: orig1.path,
          foregroundPath: fg1.path,
          iconPath: icon1.path,
          darkPath: dark1.path,
          lightPath: light1.path,
        ),
        PackNipRowInput(
          package: 'com.example.dup',
          label: 'Dup Two',
          activity: '.Alt',
          sourceKind: 'generated',
          originalPath: orig2.path,
          iconPath: missingPath,
        ),
      ],
    );

    expect(result.fileName, 'nstudio-pack-20261226.nip');
    expect(result.totalRows, 2);
    expect(result.exportedCount, 2);
    expect(result.partialErrors, ['com.example.dup__2:icon:missing']);

    final entries = unzipFiles(
      result.bytes,
      maxExpanded: 10 * 1024 * 1024,
      maxEntries: 50,
      acceptName: (name) => !name.contains('..') && !name.startsWith('/'),
    );

    expect(entries.containsKey('manifest.json'), isTrue);
    expect(entries['originals/com.example.dup.png'], bOrig1);
    expect(entries['foregrounds/com.example.dup.png'], bFg1);
    expect(entries['icons/com.example.dup.png'], bIcon1);
    expect(entries['icons_dark/com.example.dup.png'], bDark1);
    expect(entries['icons_light/com.example.dup.png'], bLight1);
    expect(entries['originals/com.example.dup__2.png'], bOrig2);
    expect(entries.containsKey('icons/com.example.dup__2.png'), isFalse);

    final manifestRaw = utf8.decode(entries['manifest.json']!);
    // Zero private filesystem paths in manifest.json.
    expect(manifestRaw.contains(tmp.path), isFalse);
    expect(manifestRaw.contains(r'C:\Users'), isFalse);
    expect(manifestRaw.contains('does_not_exist.png'), isFalse);

    final manifest = jsonDecode(manifestRaw) as Map<String, dynamic>;
    expect(manifest['format'], kNipFormat);
    expect(manifest['formatVersion'], kNipFormatVersion);
    expect(manifest['packExport'], isTrue);
    expect(manifest['count'], 2);
    expect(manifest['totalRows'], 2);
    expect(manifest['packName'], 'My Pack');

    final items = manifest['items'] as List<dynamic>;
    expect(items.length, 2);
    final first = items[0] as Map<String, dynamic>;
    expect(first['key'], 'com.example.dup');
    expect(first['protected'], isTrue);
    expect(first['treatment'], 'placeOnly');
    expect(first['sourceKind'], 'custom');
    expect(first['hasOriginal'], isTrue);
    expect(first['hasForeground'], isTrue);
    expect(first['hasIcon'], isTrue);
    expect(first['hasDark'], isTrue);
    expect(first['hasLight'], isTrue);
    expect(first['sha256Original'], sha256.convert(bOrig1).toString());
    expect(first['sha256Foreground'], sha256.convert(bFg1).toString());
    expect(first['sha256Icon'], sha256.convert(bIcon1).toString());

    final second = items[1] as Map<String, dynamic>;
    expect(second['key'], 'com.example.dup__2');
    expect(second['protected'], isFalse);
    expect(second['hasOriginal'], isTrue);
    expect(second['hasIcon'], isFalse);
  });
}
