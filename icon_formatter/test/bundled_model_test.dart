import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/bundled_model.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('bundled U2-Net-p matches its pinned size and SHA-256', () async {
    final data = await rootBundle.load(BundledModel.assetPath);
    expect(data.lengthInBytes, BundledModel.size);
    expect(
      sha256.convert(data.buffer.asUint8List()).toString(),
      BundledModel.sha256Hex,
    );
  });
}
