import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

/// The U2-Net-p model shipped inside the app (assets/models). It is copied into
/// the models folder, where the cut-out reads it. Copied when missing or when
/// the size differs; the copy is checked by SHA-256 and moved into place
/// atomically, so a half-written file never counts as ready.
class BundledModel {
  static const assetPath = 'assets/models/u2netp.onnx';
  static const fileName = 'u2netp.onnx';
  static const size = 4574861;
  static const sha256Hex =
      '309c8469258dda742793dce0ebea8e6dd393174f89934733ecc8b14c76f4ddd8';

  /// Starts the copy and returns at once; the UI never waits for it. Failure
  /// leaves the model absent, and the Automatic cut-out then keeps the classic
  /// result with a note.
  static void ensure(String modelsDir) {
    unawaited(_copy(modelsDir));
  }

  static Future<void> _copy(String modelsDir) async {
    try {
      final dest = File(p.join(modelsDir, fileName));
      if (await dest.exists() && await dest.length() == size) return;
      final data = await rootBundle.load(assetPath);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      // hashing 4.5 MB is slow enough to keep off the UI isolate
      final digest = await Isolate.run(() => sha256.convert(bytes).toString());
      if (digest != sha256Hex) return;
      final tmp = File('${dest.path}.part');
      await tmp.writeAsBytes(bytes, flush: true);
      await tmp.rename(dest.path);
    } catch (_) {
      // not fatal: see ensure()
    }
  }
}
