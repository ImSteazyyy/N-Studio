import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

typedef _BatchNative = Int32 Function(
  Pointer<Uint8> reqPtr,
  IntPtr reqLen,
  Pointer<Pointer<Uint8>> outPtr,
  Pointer<IntPtr> outLen,
);
typedef _BatchDart = int Function(
  Pointer<Uint8> reqPtr,
  int reqLen,
  Pointer<Pointer<Uint8>> outPtr,
  Pointer<IntPtr> outLen,
);

typedef _FreeNative = Void Function(Pointer<Uint8> ptr, IntPtr len);
typedef _FreeDart = void Function(Pointer<Uint8> ptr, int len);

// Manual arena allocation via stdlib malloc/free (zero `package:ffi` dependency needed!)
typedef _MallocNative = Pointer<Uint8> Function(IntPtr size);
typedef _MallocDart = Pointer<Uint8> Function(int size);
typedef _StdFreeNative = Void Function(Pointer<Uint8> ptr);
typedef _StdFreeDart = void Function(Pointer<Uint8> ptr);

class _NativeCounterpartBindings {
  _NativeCounterpartBindings({
    required this.batch,
    required this.freeRustBuf,
    required this.malloc,
    required this.stdFree,
  });

  final _BatchDart batch;
  final _FreeDart freeRustBuf;
  final _MallocDart malloc;
  final _StdFreeDart stdFree;
}

_NativeCounterpartBindings? _bindings;
bool _attempted = false;

_NativeCounterpartBindings? _loadBindings() {
  if (_attempted) return _bindings;
  _attempted = true;
  try {
    final lib = Platform.isAndroid
        ? DynamicLibrary.open('libicon_bridge.so')
        : Platform.isWindows
        ? DynamicLibrary.open('icon_bridge.dll')
        : Platform.isLinux
        ? DynamicLibrary.open('libicon_bridge.so')
        : DynamicLibrary.process();
    final batch = lib.lookupFunction<_BatchNative, _BatchDart>(
      'nstudio_counterpart_batch_json',
    );
    final freeRust = lib.lookupFunction<_FreeNative, _FreeDart>(
      'nstudio_free_rust_buf',
    );
    final cLib = Platform.isWindows
        ? DynamicLibrary.open('msvcrt.dll')
        : DynamicLibrary.process();
    final malloc = cLib.lookupFunction<_MallocNative, _MallocDart>('malloc');
    final stdFree = cLib.lookupFunction<_StdFreeNative, _StdFreeDart>('free');
    _bindings = _NativeCounterpartBindings(
      batch: batch,
      freeRustBuf: freeRust,
      malloc: malloc,
      stdFree: stdFree,
    );
  } catch (_) {
    _bindings = null;
  }
  return _bindings;
}

/// True when the native Rust `icon_core` Rayon batch engine is loaded and available.
bool get isNativeCounterpartAvailable => _loadBindings() != null;

Map<String, dynamic>? _invokeSync(String reqJson) {
  final b = _loadBindings();
  if (b == null) return null;
  final utf8Bytes = utf8.encode(reqJson);
  final reqPtr = b.malloc(utf8Bytes.length.clamp(1, 1 << 30));
  if (reqPtr == nullptr) return null;
  // Allocate 2 pointers (16 bytes on 64-bit, 8 on 32-bit; allocate 32 bytes safely)
  final outMeta = b.malloc(32);
  if (outMeta == nullptr) {
    b.stdFree(reqPtr);
    return null;
  }
  final outPtrHolder = outMeta.cast<Pointer<Uint8>>();
  final outLenHolder = (outMeta + sizeOf<Pointer<Uint8>>()).cast<IntPtr>();
  outPtrHolder.value = nullptr;
  outLenHolder.value = 0;

  try {
    reqPtr.asTypedList(utf8Bytes.length).setAll(0, utf8Bytes);
    final rc = b.batch(reqPtr, utf8Bytes.length, outPtrHolder, outLenHolder);
    if (rc != 0) return null;
    final resPtr = outPtrHolder.value;
    final resLen = outLenHolder.value;
    if (resPtr == nullptr || resLen <= 0) return null;
    try {
      final respStr = utf8.decode(resPtr.asTypedList(resLen));
      return (jsonDecode(respStr) as Map).cast<String, dynamic>();
    } finally {
      b.freeRustBuf(resPtr, resLen);
    }
  } finally {
    b.stdFree(outMeta);
    b.stdFree(reqPtr);
  }
}

/// Runs a parallel Rayon counterpart batch off the UI isolate via native FFI.
/// Returns `null` only in headless Dart host tests where `libicon_bridge` is not loaded.
Future<Map<String, dynamic>?> runNativeCounterpartBatch(
  Map<String, dynamic> requestPayload,
) async {
  if (!isNativeCounterpartAvailable) return null;
  final reqJson = jsonEncode(requestPayload);
  return Isolate.run(() => _invokeSync(reqJson));
}
