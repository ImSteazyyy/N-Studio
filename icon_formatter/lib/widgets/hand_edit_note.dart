import 'package:flutter/material.dart';

import '../app/theme.dart';
import '../l10n/strings.dart';
import '../app/design_tokens.dart';

/// "Hand edit applied" with the way back to the automatic cut-out. Shown where
/// a saved hand edit changes the cut-out of an icon (Studio and the pack).
class HandEditNote extends StatelessWidget {
  const HandEditNote({super.key, required this.onRestore});

  /// Clears the saved edit and cuts the icon out again; null while busy.
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      label: S.pbModificaManuale,
      child: Row(
        children: [
          Icon(Icons.edit_rounded, size: 14, color: Palette.text2),
          const SizedBox(width: AppSpace.xs),
          Flexible(
            child: Text(
              S.pbModificaManuale,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: AppType.label, color: Palette.text2),
            ),
          ),
          TextButton(
            key: const ValueKey('hand-edit-restore'),
            onPressed: onRestore,
            child: Text(
              S.pbTornaAutomatico,
              style: const TextStyle(fontSize: AppType.label),
            ),
          ),
        ],
      ),
    );
  }
}
