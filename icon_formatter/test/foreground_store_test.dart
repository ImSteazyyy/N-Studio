import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/foreground_store.dart';

void main() {
  test('cut-out master is cut once; two plate changes run zero extra cuts', () async {
    final tmp = await Directory.systemTemp.createTemp('fg_store');
    addTearDown(() => tmp.delete(recursive: true));
    final store = ForegroundStore('${tmp.path}/foregrounds');
    var cuts = 0;
    Future<Uint8List> cut() async {
      cuts++;
      return Uint8List.fromList([137, 80, 78, 71, 1]);
    }

    // first processing: segmentation runs once
    final first = await store.ensure('com.example.app', cut);
    expect(cuts, 1);
    expect(first.endsWith('com.example.app_v${ForegroundStore.kMasterVersion}.png'), isTrue);
    // two plate changes: the stored master is reused, no segmentation
    await store.ensure('com.example.app', cut);
    await store.ensure('com.example.app', cut);
    expect(cuts, 1);
    expect(File(first).readAsBytesSync().last, 1);
  });

  test('keys are file-system safe', () {
    expect(foregroundKey('com.a/b c:d'), 'com.a_b_c_d');
    expect(foregroundKey('  '), 'icon');
  });
}
