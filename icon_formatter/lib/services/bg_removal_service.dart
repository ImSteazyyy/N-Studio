import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Cut-out mode. Hybrid Smart (`local`) is the default: flood fill on flat
/// backgrounds, the on-device AI only on complex icons. Full Local AI
/// (`localAi`) runs the model on every icon. Everything runs on the phone.
/// Older saved values (the removed online provider) fall back to `local`.
enum BgProvider { local, localAi }

/// Deletes the API key that older versions stored for the removed online
/// provider. Fire and forget at start-up; a failure leaves nothing to show.
void purgeLegacyBgKey() {
  const storage = FlutterSecureStorage();
  storage.delete(key: 'bg_api_key_removebg').catchError((_) {});
}
