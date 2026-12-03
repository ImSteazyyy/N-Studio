// The key store channel, the masking, and proof that the key stays out of backup and diagnostics.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/services/diagnostics.dart';
import 'package:icon_formatter/services/gemini_key_store.dart';
import 'package:icon_formatter/services/gemini_settings.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

const _key = 'TEST-KEY-9f8e7d6c5b4a3210';
const _ch = MethodChannel('test/gemini_key_store');

/// The defaults AppState.load() sets (no storage in tests), as the other tests do.
void _loadDefaults() {
  final st = AppState.I;
  st.defaultTranslucent = const TranslucentSettings(
    brightness: 0.5,
    frost: 0.5,
    transparency: 0.5,
    tint: 0,
    contrast: 0.5,
    border: 0.5,
    reflection: 0.5,
    depth: 0.5,
    shapeRatio: 0.9,
    exponent: 5,
    seed: 1,
  );
  st.defaultPlacement = const PlacementSettings(
    glyphRatio: 0.7,
    areaRatio: 0.7,
    centerX: 0.5,
    centerY: 0.5,
    areaFit: false,
    scaleMul: 1,
    offsetX: 0,
    offsetY: 0,
  );
  st.defaultSegment = SegmentSettings(
    mode: SegMode.values.first,
    tolerance: 0.1,
    removeHoles: false,
    refineEdges: false,
  );
  st.segment = st.defaultSegment;
  st.packSegment = st.defaultSegment;
  st.presets = builtInPresets(st.defaultTranslucent);
}

void main() {
  final store = <String, String>{};
  late Directory tmp;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    GeminiKeyStore.channel = _ch;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_ch, (call) async {
          switch (call.method) {
            case 'geminiKeyStatus':
              return store.containsKey('k');
            case 'geminiKeySave':
              store['k'] = (call.arguments as Map)['key'] as String;
              return true;
            case 'geminiKeyLoad':
              return store['k'];
            case 'geminiKeyRemove':
              store.remove('k');
              return null;
          }
          return null;
        });
  });

  setUp(() {
    store.clear();
    tmp = Directory.systemTemp.createTempSync('gemini_key_test');
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('save, load, status and remove go through the channel', () async {
    expect(await GeminiKeyStore.hasKey(), isFalse);
    expect(await GeminiKeyStore.save(_key), isTrue);
    expect(await GeminiKeyStore.hasKey(), isTrue);
    expect(await GeminiKeyStore.load(), _key);
    await GeminiKeyStore.remove();
    expect(await GeminiKeyStore.hasKey(), isFalse);
    expect(await GeminiKeyStore.load(), isNull);
  });

  test('the mask shows only the first four and last four characters', () {
    final m = GeminiKeyStore.mask('AIzaSyA-1234567890abcd');
    expect(m, startsWith('AIza'));
    expect(m, endsWith('abcd'));
    expect(m, isNot(contains('SyA')));
    expect(GeminiKeyStore.mask('short'), isNot(contains('short')));
    expect(GeminiKeyStore.mask(''), isNot(contains('AIza')));
  });

  test('the key is in neither the backup file, nor diagnostics, nor the generator settings file', () async {
    await GeminiKeyStore.save(_key);
    expect(await GeminiKeyStore.load(), _key);

    _loadDefaults();
    expect(AppState.I.backupJson(), isNot(contains(_key)));

    final diag = buildDiagnostics(
      const DiagnosticsInput(
        appVersion: '1.0.0 (9)',
        os: 'Android 15',
        locale: 'it',
        style: 'Nothing',
        theme: 'dark',
        glassQuality: 'high',
        threads: 0,
        counts: {'bases': 2},
      ),
    );
    expect(diag, isNot(contains(_key)));

    final settings = GeminiSettings(File('${tmp.path}/gemini_settings.json'));
    settings
      ..consent = true
      ..modelOverride = 'gemini-test-model';
    await settings.save();
    final text = await settings.file.readAsString();
    expect(text, isNot(contains(_key)));
    expect(jsonDecode(text), {'consent': true, 'model': 'gemini-test-model'});
  });

  test('generator settings default to no consent and the default model, and survive a reload', () async {
    final file = File('${tmp.path}/none.json');
    final s = GeminiSettings(file);
    await s.load();
    expect(s.consent, isFalse);
    expect(s.model, 'gemini-3.1-flash-image');

    s
      ..consent = true
      ..modelOverride = '  my-model  ';
    await s.save();
    final again = GeminiSettings(file);
    await again.load();
    expect(again.consent, isTrue);
    expect(again.model, 'my-model');

    await File(file.path).writeAsString('{broken');
    final broken = GeminiSettings(file);
    await broken.load();
    expect(broken.consent, isFalse);
  });
}
