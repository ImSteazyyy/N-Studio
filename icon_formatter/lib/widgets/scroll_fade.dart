import 'package:flutter/material.dart';

/// Height of the fade where scrolling content meets a pinned search band.
const double kScrollFadeH = 24;

/// Page-colour gradient from solid [color] to transparent, placed under a
/// pinned search band while content scrolls beneath it.
Gradient scrollFadeGradient(Color color, {required bool fromTop}) =>
    LinearGradient(
      begin: fromTop ? Alignment.topCenter : Alignment.bottomCenter,
      end: fromTop ? Alignment.bottomCenter : Alignment.topCenter,
      colors: [color, color.withValues(alpha: 0.72), color.withValues(alpha: 0)],
      stops: const [0.0, 0.45, 1.0],
    );
