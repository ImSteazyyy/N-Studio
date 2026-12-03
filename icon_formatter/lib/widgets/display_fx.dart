import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/state.dart';

/// Optional glyph glow, off by default (Settings > Appearance). Respects power saving:
/// when animations are off, the glow is not drawn. The dot-matrix titles are text
/// styles (UiText.largeTitle), not a widget here.

/// Soft accent glow behind an icon or a selected tile. Drawn from the tokens
/// (accent at [AppGlow.alpha]); off unless the option is on and animations are on.
class GlyphGlow extends StatelessWidget {
  const GlyphGlow({super.key, required this.child, this.radius = AppRadius.md});

  final Widget child;
  final double radius;

  /// Whether the glow is drawn now (the option is on and power saving is off).
  static bool active() =>
      AppState.I.appearance.glyphGlow && AppState.I.appearance.animations;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppState.I,
    builder: (context, _) {
      if (!active()) return child;
      final glow = context.tokens.accentRed.withValues(alpha: AppGlow.alpha);
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          boxShadow: [
            BoxShadow(
              color: glow,
              blurRadius: AppGlow.blur,
              spreadRadius: AppGlow.spread,
            ),
          ],
        ),
        child: child,
      );
    },
  );
}

/// [child] with the glow when [on] (a selected tile), else [child] as it is.
Widget glowIf(bool on, Widget child) => on ? GlyphGlow(child: child) : child;
