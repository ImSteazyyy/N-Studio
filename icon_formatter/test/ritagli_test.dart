import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/storage.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');

  test('cut-outs are always kept: the saved switch is ignored, the limit is kept', () async {
    final tmp = await Directory.systemTemp.createTemp('ritagli_test');
    addTearDown(() => tmp.delete(recursive: true));
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async => tmp.path);
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    await AppPaths.init();

    final st = AppState.I;
    // save() reads these; load() would need the Rust library, which tests do not load
    st.segment = st.defaultSegment = st.packSegment = SegmentSettings(mode: SegMode.auto, tolerance: 0.1, removeHoles: true, refineEdges: true);
    st.cutoutLimitMb = 123;
    await st.save();
    final saved = jsonDecode(await File(AppPaths.I.stateFile).readAsString()) as Map<String, dynamic>;
    // the key is still written for compatibility, always true
    expect(saved['keepCutouts'], true);
    expect(saved['cutoutLimitMb'], 123);
    expect(st.cutCacheDir, AppPaths.I.cutouts);

    // an old file that says "off" does not switch the cache off
    final off = Map<String, dynamic>.from(saved)..['keepCutouts'] = false;
    st.cutoutLimitMb = 500;
    await st.restoreBackup(jsonEncode(off));
    expect(st.keepCutouts, true);
    expect(st.cutCacheDir, AppPaths.I.cutouts);
    expect(st.cutoutLimitMb, 123);
  });
}
