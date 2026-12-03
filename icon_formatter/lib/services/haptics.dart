import 'package:flutter/services.dart';

/// Haptic feedback for the app's own actions. AppState keeps [enabled] in step with
/// the Appearance switch and power saving. Android itself drops these calls when the
/// phone's touch-feedback setting is off (View.performHapticFeedback), so no extra
/// system check is needed here.
class Haptics {
  Haptics._();

  static bool enabled = true;

  /// Tab change, switches, menu opening.
  static Future<void> selection() => _fire(HapticFeedback.selectionClick);

  /// Primary actions (start a batch, apply).
  static Future<void> light() => _fire(HapticFeedback.lightImpact);

  /// A batch or export finished.
  static Future<void> success() => _fire(HapticFeedback.mediumImpact);

  /// A failure.
  static Future<void> error() => _fire(HapticFeedback.heavyImpact);

  static Future<void> _fire(Future<void> Function() play) async {
    if (!enabled) return;
    try {
      await play();
    } catch (_) {
      // no haptic hardware or channel: feedback is optional
    }
  }
}
