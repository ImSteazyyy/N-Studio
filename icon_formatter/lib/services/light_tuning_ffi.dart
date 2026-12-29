import 'dart:ffi';
import 'dart:io';

typedef _SetLightTuningNative = Void Function(Uint32, Uint8);
typedef _SetLightTuningDart = void Function(int, int);

_SetLightTuningDart? _cachedFn;
bool _lookupAttempted = false;

/// Pushes [strength] (`0.4..1.6`) and [contactShadow] into the native Rust
/// `icon_core` engine. Safe no-op in headless unit tests without the native lib.
void syncLightTuningToNative({
  required double strength,
  required bool contactShadow,
}) {
  if (!_lookupAttempted) {
    _lookupAttempted = true;
    try {
      final lib = Platform.isAndroid
          ? DynamicLibrary.open('libicon_bridge.so')
          : Platform.isWindows
          ? DynamicLibrary.open('icon_bridge.dll')
          : Platform.isLinux
          ? DynamicLibrary.open('libicon_bridge.so')
          : DynamicLibrary.process();
      _cachedFn = lib.lookupFunction<_SetLightTuningNative, _SetLightTuningDart>(
        'nstudio_set_light_tuning',
      );
    } catch (_) {
      _cachedFn = null;
    }
  }
  final fn = _cachedFn;
  if (fn == null) return;
  final bps = (strength.clamp(0.4, 1.6) * 100).round();
  fn(bps, contactShadow ? 1 : 0);
}
