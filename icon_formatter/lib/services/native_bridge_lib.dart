import 'dart:ffi';
import 'dart:io';

DynamicLibrary? _iconBridgeLib;
bool _openAttempted = false;

/// Opens the native `icon_bridge` dynamic library once per isolate.
/// Returns `null` in headless host tests where the native binary is absent.
DynamicLibrary? openIconBridgeLibrary() {
  if (_openAttempted) return _iconBridgeLib;
  _openAttempted = true;
  try {
    _iconBridgeLib = Platform.isAndroid
        ? DynamicLibrary.open('libicon_bridge.so')
        : Platform.isWindows
        ? DynamicLibrary.open('icon_bridge.dll')
        : Platform.isLinux
        ? DynamicLibrary.open('libicon_bridge.so')
        : DynamicLibrary.process();
  } catch (_) {
    _iconBridgeLib = null;
  }
  return _iconBridgeLib;
}
