import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/custom_widget/cw_format.dart';
import 'package:icon_formatter/custom_widget/cw_model.dart';

// Dart and Kotlin draw the same widget from the same JSON. These checks read the
// Kotlin renderer as text: every key of the JSON, every token of the formatter
// and every enum name must appear there as a quoted string. A rename on one
// side fails here, before it reaches the phone.

const _kotlin = 'android/app/src/main/kotlin/com/iconformatter/icon_formatter/CustomWidget.kt';

String _kotlinSource() => File(_kotlin).readAsStringSync();

Set<String> _keysOf(Object? json) {
  final out = <String>{};
  if (json is Map) {
    for (final e in json.entries) {
      out.add(e.key as String);
      out.addAll(_keysOf(e.value));
    }
  } else if (json is List) {
    for (final v in json) {
      out.addAll(_keysOf(v));
    }
  }
  return out;
}

void main() {
  test('every JSON key the renderer needs is read by Kotlin', () {
    // name, cols and rows are kept for the editor only: the phone draws the
    // widget at the size the launcher gives it. pkg names the app of an icon
    // layer; Kotlin draws the icon file (the asset), not the package.
    final json = jsonDecode(
      File('test/fixtures/custom_widget_v1.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final layers = json['layers'] as List;
    final needed = {
      'v', 'id', 'bg', 'radius', 'layers',
      for (final l in layers) ...(l as Map<String, Object?>).keys,
    }..removeWhere((k) => k == 'pkg');
    expect(needed, containsAll(_keysOf(json).where((k) => !{'name', 'cols', 'rows', 'pkg'}.contains(k))));
    final src = _kotlinSource();
    final missing = [
      for (final k in needed)
        if (!src.contains('"$k"')) k,
    ];
    expect(missing, isEmpty, reason: 'keys missing in $_kotlin: $missing');
  });

  test('every formatter token is handled by the Kotlin formatter', () {
    final src = _kotlinSource();
    final missing = [
      for (final t in kCwTokens)
        if (!src.contains('"$t" ->')) t,
    ];
    expect(missing, isEmpty, reason: 'tokens missing in Kotlin: $missing');
  });

  test('the Kotlin time and battery checks use the same tokens as Dart', () {
    final src = _kotlinSource();
    expect(src, contains('setOf("HH", "H", "hh", "h", "mm", "ss", "a")'));
    expect(src, contains('it.groupValues[1] == "bat"'));
  });

  test('every enum name the model stores is read by Kotlin', () {
    final src = _kotlinSource();
    final names = [
      for (final v in CwLayerKind.values) v.name,
      for (final v in CwShape.values) v.name,
      for (final v in CwAlign.values) v.name,
      for (final v in CwFont.values) v.name,
      for (final v in CwProgressStyle.values) v.name,
    ];
    final missing = [
      for (final n in names)
        if (!src.contains('"$n"')) n,
    ];
    expect(missing, isEmpty, reason: 'enum names missing in Kotlin: $missing');
  });

  test('Kotlin refuses a schema newer than the one it knows', () {
    expect(kCwSchemaVersion, 1);
    expect(_kotlinSource(), contains('optInt("v", 1) > 1'));
  });
}
