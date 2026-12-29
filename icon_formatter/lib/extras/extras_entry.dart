import 'package:flutter/material.dart';

import '../l10n/strings.dart';
// deferred: the Extras code is loaded on the first open only, not at start-up
import 'extras_hub.dart' deferred as hub;

/// Shows the Extras hub: the Extras bottom tab (embedded) or a pushed page. The
/// library loads on the first open; a load error shows the message instead of a blank page.
class ExtrasRoutePage extends StatelessWidget {
  const ExtrasRoutePage({
    super.key,
    this.embedded = false,
    this.title,
    this.onOpenStudio,
    this.onOpenWidget,
  });

  final bool embedded;
  final String? title;
  final VoidCallback? onOpenStudio;
  final VoidCallback? onOpenWidget;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<void>(
      future: hub.loadLibrary(),
      builder: (context, snap) {
        if (snap.hasError) {
          return Scaffold(body: Center(child: Text(S.errore(snap.error))));
        }
        if (snap.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return hub.ExtrasHubScreen(
          embedded: embedded,
          title: title,
          onOpenStudio: onOpenStudio,
          onOpenWidget: onOpenWidget,
        );
      },
    );
  }
}
