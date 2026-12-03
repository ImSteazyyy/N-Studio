import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/foreground_store.dart';
import 'package:icon_formatter/services/platform_service.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

const _channel = MethodChannel('icon_formatter/native');

Map<String, Object?> _app(String pkg, {required bool glyph}) => {
  'label': pkg,
  'package': pkg,
  'activity': '',
  'isSystem': false,
  'isAdaptive': true,
  'hasMonochrome': false,
  'glyph': glyph,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, null);
  });

  test('catalogue payload: adaptive foreground apps carry glyph=true, legacy apps false', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(_channel, (call) async {
      expect(call.method, 'appCatalog');
      return {
        'apps': [
          {..._app('com.adaptive', glyph: true), 'icon': '/cache/a.png'},
          {..._app('com.legacy', glyph: false), 'icon': '/cache/b.png'},
        ],
        'visible': 2,
      };
    });
    final (list, visible) = await PlatformService.appCatalog('/cache');
    expect(visible, 2);
    expect(list[0].$1.package, 'com.adaptive');
    expect(list[0].$1.glyph, isTrue);
    expect(list[0].$2, '/cache/a.png');
    expect(list[1].$1.glyph, isFalse);
  });

  test('a glyph app is placed without a cut-out; a legacy icon keeps its cut-out', () {
    final store = ForegroundStore(Directory.systemTemp.path);
    final glyph = renderSource(store, 'no.such.app.glyph', '/x.png', alphaForeground: true);
    final legacy = renderSource(store, 'no.such.app.legacy', '/y.png', alphaForeground: false);
    expect(glyph.cutOut, isFalse);
    expect(legacy.cutOut, isTrue);
    expect(keepAlphaSegment().mode, SegMode.keepAlpha);
  });

  test('two plate changes after the first cut run zero extra cuts', () async {
    final tmp = await Directory.systemTemp.createTemp('adaptive_fg');
    addTearDown(() => tmp.delete(recursive: true));
    final store = ForegroundStore('${tmp.path}/foregrounds');
    var cuts = 0;
    Future<void> render(String key, String original) async {
      final src = renderSource(store, key, original);
      if (src.cutOut) {
        cuts++; // stands for the cut + keepMasters of the real pipeline
        await store.save(key, Uint8List.fromList([137, 80, 78, 71]));
      }
    }

    await render('com.example', '/orig/example.png'); // first processing: one cut
    await render('com.example', '/orig/example.png'); // plate change 1
    await render('com.example', '/orig/example.png'); // plate change 2
    expect(cuts, 1);
    expect(store.has('com.example'), isTrue);
    expect(renderSource(store, 'com.example', '/orig/example.png').cutOut, isFalse);
  });
}
