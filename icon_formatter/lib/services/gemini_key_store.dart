import 'package:flutter/services.dart';

/// The user's own Gemini API key. The Android side encrypts it with a Keystore
/// key and keeps it in the no-backup folder (android/.../GeminiKeyStore.kt).
/// Dart reads it only to make one request; it is never stored, logged or exported.
class GeminiKeyStore {
  GeminiKeyStore._();

  static MethodChannel channel = const MethodChannel('icon_formatter/native');

  static Future<bool> hasKey() async =>
      (await channel.invokeMethod<bool>('geminiKeyStatus')) ?? false;

  static Future<bool> save(String key) async =>
      (await channel.invokeMethod<bool>('geminiKeySave', {'key': key})) ??
      false;

  /// The stored key, or null when none is stored or it can no longer be read.
  static Future<String?> load() =>
      channel.invokeMethod<String>('geminiKeyLoad');

  static Future<void> remove() => channel.invokeMethod<void>('geminiKeyRemove');

  /// The key for display: first four and last four characters only.
  static String mask(String key) {
    final k = key.trim();
    if (k.length <= 10) return '••••••••';
    return '${k.substring(0, 4)}••••••••${k.substring(k.length - 4)}';
  }
}
