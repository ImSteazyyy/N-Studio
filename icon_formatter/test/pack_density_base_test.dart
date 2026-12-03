import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// Entry names of a ZIP file, read from its central directory (no extraction).
List<String> zipEntryNames(Uint8List b) {
  var eocd = -1;
  for (var i = b.length - 22; i >= 0 && i >= b.length - 22 - 65535; i--) {
    if (b[i] == 0x50 && b[i + 1] == 0x4b && b[i + 2] == 0x05 && b[i + 3] == 0x06) {
      eocd = i;
      break;
    }
  }
  expect(eocd, isNonNegative, reason: 'not a ZIP file');
  final bd = ByteData.sublistView(b);
  final count = bd.getUint16(eocd + 10, Endian.little);
  var p = bd.getUint32(eocd + 16, Endian.little);
  final names = <String>[];
  for (var n = 0; n < count; n++) {
    expect(bd.getUint32(p, Endian.little), 0x02014b50, reason: 'central directory entry');
    final len = bd.getUint16(p + 28, Endian.little);
    final extra = bd.getUint16(p + 30, Endian.little);
    final comment = bd.getUint16(p + 32, Endian.little);
    names.add(String.fromCharCodes(b.sublist(p + 46, p + 46 + len)));
    p += 46 + len + extra + comment;
  }
  return names;
}

void main() {
  // The phone fills the base APK's slots per density (DevicePack.kt), so each
  // slot must exist once for every launcher density, under the names aapt2
  // gave the folders (drawable-<density> with an optional -v4 suffix).
  const densities = ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi'];
  test('base APK has every slot in all five densities and no nodpi copies', () {
    final apk = File('assets/iconpack_base.apk');
    if (!apk.existsSync()) return; // asset not built in this checkout
    final names = zipEntryNames(apk.readAsBytesSync());
    final slotRe = RegExp(r'^res/drawable-([a-z]+)(?:-v4)?/slot_(\d{4})\.png$');
    final found = <String, Set<String>>{};
    for (final n in names) {
      final m = slotRe.firstMatch(n);
      if (m != null) (found[m.group(2)!] ??= {}).add(m.group(1)!);
    }
    expect(found.length, 2000, reason: 'one entry per slot');
    for (final e in found.entries) {
      expect(e.value, unorderedEquals(densities), reason: 'slot ${e.key}');
    }
    expect(names.any((n) => n.contains('drawable-nodpi')), isFalse);
  });

  test('base APK has every calendar day slot (cal00_1..cal11_31) in all five densities', () {
    final apk = File('assets/iconpack_base.apk');
    if (!apk.existsSync()) return; // asset not built in this checkout
    final names = zipEntryNames(apk.readAsBytesSync());
    final calRe = RegExp(r'^res/drawable-([a-z]+)(?:-v4)?/(cal\d{2}_\d{1,2})\.png$');
    final found = <String, Set<String>>{};
    for (final n in names) {
      final m = calRe.firstMatch(n);
      if (m != null) (found[m.group(2)!] ??= {}).add(m.group(1)!);
    }
    expect(found.length, 12 * 31, reason: '12 calendar apps x 31 days');
    for (final e in found.entries) {
      expect(e.value, unorderedEquals(densities), reason: 'calendar slot ${e.key}');
    }
  });
}
