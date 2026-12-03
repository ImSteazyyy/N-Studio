import 'package:flutter/material.dart';

import '../../app/design_tokens.dart';
import '../../l10n/strings.dart';
import '../../widgets/n_components.dart';

/// Dark / light switch of the icon tiles of the Pack list: it only changes what
/// the grid shows (the tile behind each icon), so the two looks can be compared at once.
class PbPreviewToggle extends StatelessWidget {
  const PbPreviewToggle({super.key, required this.dark, required this.onChanged});

  /// True: the tiles are drawn on a dark ground.
  final bool dark;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      child: NSegmented<bool>(
        segments: [
          NSegment(
            false,
            S.pbAnteprimaChiara,
            key: const ValueKey('pb-preview-light'),
          ),
          NSegment(
            true,
            S.pbAnteprimaScura,
            key: const ValueKey('pb-preview-dark'),
          ),
        ],
        selected: dark,
        onChanged: onChanged,
      ),
    );
  }
}

/// Ground of a tile in the preview: the `control` token of the dark or the light
/// scheme, whatever the app theme is.
Color pbPreviewFill(bool dark) =>
    dark ? AppTokens.dark.control : const Color(0xCCF6F6F8);
