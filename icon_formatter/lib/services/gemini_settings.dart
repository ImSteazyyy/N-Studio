import 'dart:convert';
import 'dart:io';

import '../app/storage.dart';
import 'gemini_client.dart';

/// Opt-in state of the Gemini generator: the consent flag and an optional model id.
/// Kept in its own file, outside the backup file (state.json) and never holding the key.
class GeminiSettings {
  GeminiSettings(this.file);

  /// The app's settings file for the generator.
  factory GeminiSettings.app() =>
      GeminiSettings(File('${AppPaths.I.root.path}/gemini_settings.json'));

  final File file;

  bool consent = false;

  /// Model id typed in the Developer section; null means [kGeminiDefaultModel].
  String? modelOverride;

  String get model {
    final m = modelOverride?.trim();
    return (m == null || m.isEmpty) ? kGeminiDefaultModel : m;
  }

  Future<void> load() async {
    try {
      if (!await file.exists()) return;
      final j = jsonDecode(await file.readAsString());
      if (j is Map) {
        consent = j['consent'] == true;
        final m = j['model'];
        modelOverride = m is String && m.trim().isNotEmpty ? m.trim() : null;
      }
    } catch (_) {
      // an unreadable file means: no consent, default model
      consent = false;
      modelOverride = null;
    }
  }

  Future<void> save() async {
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode({'consent': consent, 'model': modelOverride}),
      flush: true,
    );
  }
}
