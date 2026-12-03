import 'package:flutter/material.dart';

import '../app/models.dart';
import '../app/preset_names.dart';
import '../app/state.dart';
import '../app/theme.dart';
import '../l10n/strings.dart';
import 'preset_thumb.dart';
import 'workspace_controller.dart';
import '../app/design_tokens.dart';

/// Height of the name under a look: room for two lines, so every tile is the
/// same height whether its name takes one line or two.
const double kPresetLabelHeight = 32;

/// One look as a tile: the live thumbnail (rendered by the engine) with its
/// name under it, two lines at most. Selected: the accent outline.
class PresetTile extends StatelessWidget {
  const PresetTile({
    super.key,
    required this.preset,
    required this.selected,
    required this.onTap,
    this.thumb = 72,
  });

  final StylePreset preset;
  final bool selected;
  final VoidCallback onTap;

  /// Edge of the thumbnail in dp (at least 64).
  final double thumb;

  @override
  Widget build(BuildContext context) {
    final name = presetDisplayName(preset);
    final tileWidth = thumb + 12;
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      excludeSemantics: true,
      child: SizedBox(
        width: tileWidth,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: thumb,
                height: thumb,
                padding: const EdgeInsets.all(AppSpace.xs),
                decoration: BoxDecoration(
                  color: Palette.raised,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  border: Border.all(
                    color: selected
                        ? Palette.selection
                        : Palette.fg.withValues(alpha: 0.12),
                    width: selected ? 2 : 1,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: PresetThumb(preset: preset),
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              // a fixed box for the name: it is scaled down, never taller
              SizedBox(
                height: kPresetLabelHeight,
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: SizedBox(
                      width: tileWidth,
                      child: Text(
                        name,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.label,
                          height: 1.2,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                          color: selected ? Palette.text : Palette.text2,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (preset.id == 'plateReplace') ...[
                const SizedBox(height: 2),
                Text(
                  'Rimuove bordi lucidi e sfondi bianchi su plate Lucent',
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.15,
                    color: Palette.text3,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The looks in rows of three. Every cell has the same size and the cells of
/// a row share the top line, so a row never moves when a name wraps.
class PresetGrid extends StatelessWidget {
  const PresetGrid({
    super.key,
    required this.presets,
    required this.selectedId,
    required this.onPick,
    this.thumb = 72,
  });

  final List<StylePreset> presets;
  final String? selectedId;
  final ValueChanged<StylePreset> onPick;
  final double thumb;

  static const int columns = 3;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < presets.length; i += columns) {
      if (rows.isNotEmpty) rows.add(const SizedBox(height: AppSpace.sm));
      rows.add(
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var j = 0; j < columns; j++)
              Expanded(
                child: i + j < presets.length
                    ? Center(
                        child: PresetTile(
                          preset: presets[i + j],
                          selected: presets[i + j].id == selectedId,
                          thumb: thumb,
                          onTap: () => onPick(presets[i + j]),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
          ],
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: rows,
    );
  }
}

/// The built-in looks in rows of three: six looks make two rows.
class PresetChooser extends StatelessWidget {
  const PresetChooser({
    super.key,
    required this.selectedId,
    required this.onPick,
    this.thumb = 72,
  });

  final String? selectedId;
  final ValueChanged<StylePreset> onPick;
  final double thumb;

  @override
  Widget build(BuildContext context) => PresetGrid(
    presets: AppState.I.presets.where((p) => p.builtIn).toList(),
    selectedId: selectedId,
    onPick: onPick,
    thumb: thumb,
  );
}

/// Applies a look to the workspace: switches to the preset pipeline and makes
/// it the active look (the pack keeps its own choice).
void applyPresetChoice(WorkspaceController c, StylePreset p) {
  c.mode = StudioMode.preset;
  c.setPreset(p.id);
  if (!c.packSettings) {
    AppState.I.update(() => AppState.I.activePresetId = p.id);
  }
}

/// "Choose a style" card shown right after icons are imported: the four looks
/// as tiles; a tap applies the look. Processing starts only from the bottom
/// "Process all" button, so the screen has one start action.
class ImportStyleCard extends StatelessWidget {
  const ImportStyleCard({super.key, required this.c});
  final WorkspaceController c;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([c, AppState.I]),
      builder: (context, _) {
        final st = AppState.I;
        final selected = c.packSettings ? st.packPresetId : st.activePresetId;
        return Padding(
          padding: const EdgeInsets.fromLTRB(0, AppSpace.xs, 0, AppSpace.lg),
          child: Container(
            key: const ValueKey('import-style-card'),
            width: double.infinity,
            padding: const EdgeInsets.all(AppSpace.lg),
            decoration: BoxDecoration(
              color: context.tokens.card,
              borderRadius: BorderRadius.circular(AppRadius.card),
              border: Border.all(
                color: context.tokens.text3.withValues(alpha: 0.16),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  S.ux2cChooseStyle,
                  textAlign: TextAlign.center,
                  style: UiText.sheetTitle(context),
                ),
                const SizedBox(height: AppSpace.md),
                PresetChooser(
                  selectedId: selected,
                  thumb: 76,
                  onPick: (p) => applyPresetChoice(c, p),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
