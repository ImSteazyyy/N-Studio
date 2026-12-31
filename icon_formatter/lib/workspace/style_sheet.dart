import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../screens/pack/pb_theme_sheet.dart' show ShapeRiskDisclaimerBanner;
import '../services/preset_share.dart';
import '../widgets/liquid_glass.dart';
import '../widgets/n_components.dart';
import 'adjust_panel.dart';
import 'preset_chooser.dart';
import 'workspace_controller.dart';
import '../app/design_tokens.dart';
import '../app/state.dart';

/// The one "Icon style" sheet: Studio and Your apps both open it, so the two
/// stay identical. [modeChooser] is an optional row above the panel (Your apps
/// uses it for its pipeline choice); it gets the sheet's setState so it can
/// redraw the panel too.
///
/// The content scrolls. The apply bar is pinned under it, above the dock, and
/// shows only when the plate has changed since the sheet opened.
Future<void> showStyleSheet(
  BuildContext context, {
  required WorkspaceController c,
  bool showModes = true,
  VoidCallback? onOpenBases,
  VoidCallback? onChangeBackground,
  Widget Function(StateSetter setSheet)? modeChooser,
}) {
  final opened = _plateSignature(c);
  return showAppSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    // sized to its content; a long one scrolls within 85% of the screen
    belowStatusBar: true,
    maxFraction: 0.85,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheet) => ListenableBuilder(
        listenable: Listenable.merge([c, c.batch, AppState.I]),
        builder: (ctx, _) {
          // the bar is there in every tab; it is enabled once the plate changed
          // and there are cleaned icons to re-compose, else it says why not
          final changed = _plateSignature(c) != opened;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpace.lg,
                          0,
                          AppSpace.lg,
                          AppSpace.xs,
                        ),
                        child: Text(
                          S.stileTitolo,
                          textAlign: TextAlign.center,
                          style: UiText.sheetTitle(context),
                        ),
                      ),
                      if (modeChooser != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpace.lg,
                            0,
                            AppSpace.lg,
                            0,
                          ),
                          child: modeChooser(setSheet),
                        ),
                      const Padding(
                        padding: EdgeInsets.fromLTRB(
                          AppSpace.lg,
                          AppSpace.xs,
                          AppSpace.lg,
                          AppSpace.sm,
                        ),
                        child: ShapeRiskDisclaimerBanner(),
                      ),
                      if (onChangeBackground != null)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpace.lg,
                            0,
                            AppSpace.lg,
                            AppSpace.sm,
                          ),
                          child: NSecondaryButton(
                            key: const ValueKey('style-change-bg'),
                            icon: Icons.format_paint_outlined,
                            label: S.ux1bChangeBg,
                            expand: true,
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              onChangeBackground();
                            },
                          ),
                        ),
                      // icons waiting to be processed: the four looks are one tap away
                      if (c.active.isNotEmpty && c.processed.isEmpty)
                        ImportStyleCard(c: c),
                      AdjustPanel(
                        c: c,
                        showModes: showModes,
                        onOpenBases: onOpenBases,
                        embedded: true,
                      ),
                    ],
                  ),
                ),
              ),
              _RecomposeBar(c: c, changed: changed),
            ],
          );
        },
      ),
    ),
  );
}

/// Everything the plate of the processed icons depends on: the look and its
/// settings, the Lucent plate and the symbol size. A change of any of them
/// makes the apply bar appear.
String _plateSignature(WorkspaceController c) {
  final st = AppState.I;
  final pl = c.editPlacement;
  return jsonEncode([
    c.mode.name,
    c.presetId,
    st.activePresetId,
    st.packPresetId,
    st.lucent.toJson(),
    encodePresets(st.presets),
    [
      pl.scaleMul,
      pl.offsetX,
      pl.offsetY,
      pl.areaFit,
      pl.glyphRatio,
      pl.centerX,
      pl.centerY,
    ],
  ]);
}

/// Re-composes the processed icons with the plate chosen above, from their
/// saved cut-outs: no segmentation, so no "Process all" is needed for a plate change.
/// Pinned under the scrolling sheet, full width, above the dock. Disabled,
/// with the reason in a caption, when nothing changed or nothing is cleaned yet.
class _RecomposeBar extends StatelessWidget {
  const _RecomposeBar({required this.c, required this.changed});

  final WorkspaceController c;
  final bool changed;

  @override
  Widget build(BuildContext context) {
    final ready = c.canRecompose && changed;
    final reason = !c.canRecompose
        ? S.ux2bNothingToRecompose
        : (changed ? null : S.ux1bHintRaw);
    // the bar keeps the dock's own padding: it stays above the nav pill
    // the sheet already keeps its own bottom margin: the bar sits right under the content
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.sm, AppSpace.lg, AppSpace.md),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (reason != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.sm),
              child: Text(
                reason,
                key: const ValueKey('style-recompose-reason'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppType.label,
                  color: context.tokens.text2,
                ),
              ),
            ),
          NPrimaryButton(
            key: const ValueKey('style-recompose'),
            // close the sheet first: the progress strip behind it is the feedback
            onPressed: ready
                ? () {
                    Navigator.of(context).pop();
                    c.recomposeProcessed();
                  }
                : null,
            icon: Icons.format_paint_outlined,
            label: S.ux2bApplyProcessed,
          ),
        ],
      ),
    );
  }
}
