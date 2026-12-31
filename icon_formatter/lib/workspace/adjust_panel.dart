import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../app/models.dart';
import '../app/preset_names.dart';
import '../widgets/secondary_dock.dart';
import '../app/state.dart';
import '../app/storage.dart';
import '../app/theme.dart';
import '../screens/premium_screen.dart';
import '../services/premium_service.dart';
import '../services/preset_share.dart';
import '../src/rust/api/engine.dart';
import '../widgets/ai_mask.dart';
import '../widgets/common.dart';
import '../widgets/n_components.dart';
import 'preset_chooser.dart';
import 'shape_studio.dart' deferred as shapes;
import 'workspace_controller.dart';
import 'extra_compare_styles.dart';
import 'studio2_color_section.dart';
import '../l10n/strings.dart';
import '../app/design_tokens.dart';

/// The one "Icon style" panel, shared by Studio and Your apps (and the
/// pack's style editor). Order: the mode, the essentials of the style, the
/// symbol size calibration. Everything technical sits in "Advanced",
/// collapsed, with one-line descriptions.
class AdjustPanel extends StatelessWidget {
  const AdjustPanel({
    super.key,
    required this.c,
    this.showModes = true,
    this.onOpenBases,
    this.embedded = false,
  });

  final WorkspaceController c;
  final bool showModes;
  final VoidCallback? onOpenBases;

  /// Inside the Icon style sheet: one column in the sheet's own scroll view
  /// (no second scroller). Elsewhere it is a scrolling list.
  final bool embedded;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([c, AppState.I]),
      builder: (context, _) {
        final st = AppState.I;
        final body = <Widget>[
          if (showModes) ...[
            NSegmented<StudioMode>(
              key: const ValueKey('mode-switch'),
              segments: [
                NSegment(StudioMode.original, S.original),
                NSegment(StudioMode.translucent, S.translucent),
                NSegment(StudioMode.preset, S.preset),
              ],
              selected: c.mode,
              onChanged: (v) => c.mode = v,
            ),
            const SizedBox(height: AppSpace.lg),
          ],
          // the pack sheet has no mode switch: its presets are always one tap away
          if (_packSheet) ...[
            _packPresetStrip(st),
            const SizedBox(height: AppSpace.lg),
          ],
          ..._styleSection(context, st),
          const SizedBox(height: AppSpace.lg),
          ..._symbolSizeSection(),
          const SizedBox(height: AppSpace.lg),
          _advancedSection(context, st),
        ];
        const pad = EdgeInsets.fromLTRB(
          AppSpace.lg,
          AppSpace.lg,
          AppSpace.lg,
          AppSpace.xl,
        );
        if (embedded) {
          return Padding(
            padding: pad,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: body,
            ),
          );
        }
        return ListView(padding: pad, children: body);
      },
    );
  }

  /// The example styles in rows of three (built-in and saved looks alike).
  Widget _presetGrid(AppState st, StylePreset pr, bool on, Key key) =>
      PresetGrid(
        key: key,
        presets: st.presets,
        selectedId: on ? pr.id : null,
        onPick: (x) => applyPresetChoice(c, x),
      );

  /// Essentials of the chosen pipeline.
  List<Widget> _styleSection(BuildContext context, AppState st) {
    switch (c.mode) {
      case StudioMode.original:
        final b = st.selectedBase;
        return [
          SectionTitle(S.baseIcon),
          if (st.bases.isEmpty)
            Text(
              S.nessunBaseIconImportaneUno,
              style: TextStyle(color: Palette.text2),
            )
          else
            DropdownButtonFormField<String>(
              key: ValueKey('base${b?.id}'),
              initialValue: b?.id,
              isExpanded: true,
              items: [
                for (final x in st.bases)
                  DropdownMenuItem(
                    value: x.id,
                    child: Text('${x.name}  ·  ${x.width}×${x.height}'),
                  ),
              ],
              onChanged: (v) => st.update(() => st.selectedBaseId = v),
            ),
          const SizedBox(height: AppSpace.sm),
          if (b != null && b.calibration == null)
            Glass(
              padding: const EdgeInsets.all(AppSpace.md),
              child: Row(
                children: [
                  Icon(Icons.info_outline, color: Palette.warn, size: 18),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Text(
                      S.baseNonCalibratoUsoProporzioni,
                      style: TextStyle(
                        fontSize: AppType.label,
                        color: Palette.text2,
                      ),
                    ),
                  ),
                  if (onOpenBases != null)
                    TextButton(onPressed: onOpenBases, child: Text(S.calibra)),
                ],
              ),
            ),
        ];
      case StudioMode.translucent:
        return _lucentEssentialsFor(st, context);
      case StudioMode.preset:
        final id =
            c.presetId ??
            (c.packSettings ? st.packPresetId : st.activePresetId);
        return _presetBar(context, st, st.presetById(id));
    }
  }

  /// The Icons tab's sheet (no mode switch): the pack's look is shown here.
  bool get _packSheet => c.packSettings && !showModes;

  /// Preset strip of the pack sheet. Its title names the pack's preset when the
  /// pack renders with one, else the custom Lucent look it uses instead.
  Widget _packPresetStrip(AppState st) {
    final on = c.mode == StudioMode.preset;
    final pr = st.presetById(st.packPresetId);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(
          S.preset,
          trailing: Text(
            on ? presetDisplayName(pr) : S.lucentTitle,
            key: const ValueKey('pack-preset-name'),
            style: TextStyle(fontSize: AppType.label, color: Palette.text2),
          ),
        ),
        _presetGrid(st, pr, on, const ValueKey('pack-preset-strip')),
      ],
    );
  }

  /// Preset chooser with its state: name, "Modified" pill and the actions that
  /// belong to that state (update, reset, save as new, rename, delete).
  List<Widget> _presetBar(BuildContext context, AppState st, StylePreset pr) {
    final t = context.tokens;
    final modified = st.presetModified(pr);
    return [
      if (!_packSheet) ...[
        SectionTitle(S.preset, top: 0, bottom: AppSpace.sm),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                modified
                    ? S.ux1aModificatoNonSalvato
                    : (pr.builtIn ? S.ux1aPresetIntegrato : S.ux1aPresetSalvato),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppType.label,
                  color: modified ? Palette.text : Palette.text3,
                ),
              ),
            ),
            if (modified) ...[
              const SizedBox(width: AppSpace.sm),
              _ModifiedPill(label: S.ux1aModificato),
            ],
            const SizedBox(width: AppSpace.xs),
            _shareImportIcons(context, st, pr),
          ],
        ),
        const SizedBox(height: AppSpace.md),
        // every preset with its live thumbnail (rendered lazily, cached)
        _presetGrid(st, pr, true, const ValueKey('preset-strip')),
        const SizedBox(height: AppSpace.md),
      ] else
        Align(
          alignment: Alignment.center,
          child: _shareImportIcons(context, st, pr),
        ),
      if (modified || !pr.builtIn)
        Wrap(
          alignment: WrapAlignment.center,
          spacing: AppSpace.xs,
          runSpacing: AppSpace.xs,
          children: [
            if (modified && !pr.builtIn)
              TextButton(
                key: const ValueKey('preset-update'),
                style: TextButton.styleFrom(foregroundColor: t.text),
                onPressed: () => st.updatePreset(pr.id),
                child: Text(S.ux1aAggiornaPreset),
              ),
            if (modified)
              TextButton(
                key: const ValueKey('preset-reset'),
                style: TextButton.styleFrom(foregroundColor: t.text),
                onPressed: () => st.resetPreset(pr.id),
                child: Text(S.ux1aRipristinaPreset),
              ),
            if (!pr.builtIn)
              TextButton.icon(
                key: const ValueKey('preset-rename'),
                style: TextButton.styleFrom(foregroundColor: t.text),
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: Text(S.ux1aRinominaPreset),
                onPressed: () async {
                  final name = await askText(
                    context,
                    S.ux1aRinominaPreset,
                    initial: pr.name,
                  );
                  if (name != null) st.renamePreset(pr.id, name);
                },
              ),
            if (!pr.builtIn)
              // the only red text here: deleting is the destructive action
              TextButton.icon(
                key: const ValueKey('preset-delete'),
                style: TextButton.styleFrom(foregroundColor: t.danger),
                icon: const Icon(Icons.delete_outline, size: 18),
                label: Text(S.eliminaPreset),
                onPressed: () async {
                  if (await confirm(
                    context,
                    S.eliminarePreset,
                    pr.name,
                    ok: S.elimina,
                    destructive: true,
                  )) {
                    st.deletePreset(pr.id);
                    c.setPreset(null);
                  }
                },
              ),
          ],
        ),
      const SizedBox(height: AppSpace.sm),
      NSecondaryButton(
        key: const ValueKey('preset-save-new'),
        label: S.salvaComeNuovoPreset,
        icon: Icons.save_as_outlined,
        expand: true,
        onPressed: () async {
          final hasUserPreset = st.presets.any((e) => !e.builtIn);
          if (hasUserPreset &&
              (!await requirePremium(
                    context,
                    feature: ProFeature.extraPresets,
                  ) ||
                  !context.mounted)) {
            return;
          }
          final name = await askText(
            context,
            S.nomeDelPreset,
            initial: modified || pr.builtIn
                ? S.wsPresetCopy(pr.name)
                : pr.name,
          );
          if (name != null && name.isNotEmpty) {
            // the edited values become the new preset; the old one keeps its saved state
            final lk = pr.lucent;
            final n = lk != null
                ? st.savePresetLucent(name, lk)
                : st.savePresetAs(name, pr.params);
            c.setPreset(n.id);
          }
        },
      ),
      const SizedBox(height: AppSpace.sm),
      NSecondaryButton(
        key: const ValueKey('preset-compare'),
        label: S.extraConfrontaStili,
        icon: Icons.compare_outlined,
        expand: true,
        onPressed: () => showCompareStyles(context, c, pr.id),
      ),
    ];
  }

  /// Share and import of the presets, as labelled icon buttons (tooltips).
  Widget _shareImportIcons(BuildContext context, AppState st, StylePreset pr) =>
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconAction(
            key: const ValueKey('preset-share'),
            tooltip: S.presetCondividiCondividi,
            icon: Icons.ios_share,
            onPressed: () => _sharePreset(context, pr),
          ),
          IconAction(
            key: const ValueKey('preset-import'),
            tooltip: S.presetCondividiImporta,
            icon: Icons.file_download_outlined,
            onPressed: () => _importPresets(context, st),
          ),
        ],
      );

  /// Mobile: share sheet. Desktop: save dialog, like the settings backup.
  Future<void> _sharePreset(BuildContext context, StylePreset pr) async {
    if (!await requirePremium(context, feature: ProFeature.qrShare) ||
        !context.mounted) {
      return;
    }
    final bytes = Uint8List.fromList(utf8.encode(encodePresets([pr])));
    final fileName =
        'preset-${pr.name.replaceAll(RegExp(r'[^\w-]+'), '_')}.json';
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        final file = File('${AppPaths.I.cache.path}/$fileName');
        await file.writeAsBytes(bytes);
        await SharePlus.instance.share(ShareParams(files: [XFile(file.path)]));
      } else {
        final path = await FilePicker.platform.saveFile(
          fileName: fileName,
          bytes: bytes,
          type: FileType.custom,
          allowedExtensions: ['json'],
        );
        if (path == null) return;
        await File(path).writeAsBytes(bytes);
        if (context.mounted) showMsg(context, S.presetCondividiSalvato);
      }
    } catch (e) {
      if (context.mounted) showErr(context, e);
    }
  }

  Future<void> _importPresets(BuildContext context, AppState st) async {
    if (!await requirePremium(context, feature: ProFeature.qrShare) ||
        !context.mounted) {
      return;
    }
    final r = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['json'],
      withData: true,
    );
    final f = r?.files.firstOrNull;
    if (f == null) return;
    try {
      final data = f.bytes ?? await File(f.path!).readAsBytes();
      final items = decodePresets(utf8.decode(data), st.defaultTranslucent);
      final id = st.importPresets(items);
      if (id != null) {
        c.setPreset(id);
        if (!c.packSettings) st.update(() => st.activePresetId = id);
      }
      if (context.mounted) {
        showMsg(context, S.presetCondividiImportati(items.length));
      }
    } on FormatException {
      if (context.mounted) {
        showMsg(context, S.presetCondividiNonValido, error: true);
      }
    } catch (e) {
      if (context.mounted) showErr(context, e);
    }
  }

  /// The one symbol size control: a calibration around 100% (70-110%), with a
  /// reset. It is the placement scale, which applies to every pipeline. A saved
  /// value outside the range is shown at the nearest end.
  List<Widget> _symbolSizeSection() {
    final pl = c.editPlacement;
    return [
      NSectionHeader(
        S.ux3cSymbolCalib,
        restoreKey: const ValueKey('symbol-size-reset'),
        restoreLabel: S.ripristina,
        onRestore: pl.scaleMul == 1.0
            ? null
            : () => c.setPlacement(copyPlacement(pl, scaleMul: 1.0)),
      ),
      const SizedBox(height: AppSpace.sm),
      SliderRow(
        key: const ValueKey('symbol-size-slider'),
        label: S.ux1aSimbolo,
        value: pl.scaleMul.clamp(0.7, 1.1).toDouble(),
        min: 0.7,
        max: 1.1,
        format: (v) => '${(v * 100).round()}%',
        onChanged: (v) => c.setPlacement(copyPlacement(pl, scaleMul: v)),
      ),
    ];
  }

  /// Collapsed by default. Each group opens on its own.
  Widget _advancedSection(BuildContext context, AppState st) {
    final lucent = c.mode == StudioMode.translucent;
    final pr = st.presetById(
      c.presetId ?? (c.packSettings ? st.packPresetId : st.activePresetId),
    );
    return Glass(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        key: const ValueKey('style-advanced'),
        tilePadding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
        shape: const Border(),
        collapsedShape: const Border(),
        title: Text(
          S.ux1aAvanzate,
          style: TextStyle(
            fontSize: AppType.bodyLarge,
            fontWeight: FontWeight.w600,
            color: Palette.text,
          ),
        ),
        childrenPadding: const EdgeInsets.fromLTRB(
          AppSpace.md,
          0,
          AppSpace.md,
          AppSpace.md,
        ),
        children: [
          _group(S.ux1aTaglio, _segmentSection(context)),
          _group(S.composizione, _compositionSection()),
          if (c.mode == StudioMode.preset && pr.lucent != null)
            _group(S.ux1aAspetto, _lucentPresetControls(context, st, pr)),
          if (c.mode == StudioMode.preset && pr.lucent == null)
            _group(
              S.ux1aAspetto,
              translucentSliders(
                pr.params,
                (t) => st.setPresetParams(pr.id, t),
              ),
            ),
          // one heading: the colour section draws its own (it used to be wrapped twice)
          if (lucent || pr.lucent != null) Studio2ColorSection(c: c),
          if (lucent) _group(S.ux1aLancio, _launcherSection(st)),
        ],
      ),
    );
  }

  Widget _group(String title, List<Widget> children) => ExpansionTile(
    title: Text(
      title,
      style: TextStyle(
        fontSize: AppType.body,
        fontWeight: FontWeight.w600,
        color: Palette.text2,
      ),
    ),
    childrenPadding: const EdgeInsets.fromLTRB(
      AppSpace.xs,
      0,
      AppSpace.xs,
      AppSpace.md,
    ),
    shape: const Border(),
    collapsedShape: const Border(),
    children: children,
  );

  /// Position, size of the usable area and the per-icon switch.
  List<Widget> _compositionSection() {
    final it = c.selected;
    final pl = c.editPlacement;
    return [
      NToggleTile(
        title: S.correggiSoloLIconaSelezionata,
        subtitle: it == null ? S.nessunaIconaSelezionata : it.name,
        value: c.editSelectedOnly,
        onChanged: it == null
            ? null
            : (v) {
                c.editSelectedOnly = v;
                if (v) {
                  it.placementOverride ??= c.settings.placement;
                  it.segOverride ??= c.settings.segment;
                }
                c.notify();
              },
      ),
      SliderRow(
        label: S.posizioneX,
        value: pl.offsetX,
        min: -0.15,
        max: 0.15,
        format: (v) => (v * 100).toStringAsFixed(1),
        onChanged: (v) => c.setPlacement(copyPlacement(pl, offsetX: v)),
      ),
      SliderRow(
        label: S.posizioneY,
        value: pl.offsetY,
        min: -0.15,
        max: 0.15,
        format: (v) => (v * 100).toStringAsFixed(1),
        onChanged: (v) => c.setPlacement(copyPlacement(pl, offsetY: v)),
      ),
      NToggleTile(
        title: S.dimensioneOtticaArea,
        subtitle: S.uniformaGlyphLarghiStrettiArea,
        value: pl.areaFit,
        onChanged: c.editSelectedOnly
            ? (v) => c.setPlacement(copyPlacement(pl, areaFit: v))
            : null,
      ),
      NToggleTile(
        title: S.studio2CentraturaOttica,
        value: AppState.I.look.opticalCentre,
        onChanged: (v) =>
            AppState.I.update(() => AppState.I.look.opticalCentre = v),
      ),
      Text(
        S.ux1aUsoAreaHint(
          (pl.glyphRatio * pl.scaleMul * 100).toStringAsFixed(1),
          (pl.centerX + pl.offsetX).toStringAsFixed(3),
          (pl.centerY + pl.offsetY).toStringAsFixed(3),
        ),
        style: TextStyle(fontSize: AppType.caption, color: Palette.text3),
      ),
    ];
  }

  List<Widget> _segmentSection(BuildContext context) {
    final s = c.editSegment;
    return [
      DropdownButtonFormField<SegMode>(
        key: ValueKey('seg${s.mode}${c.editSelectedOnly}'),
        initialValue: s.mode,
        isExpanded: true,
        items: [
          for (final m in SegMode.values)
            DropdownMenuItem(value: m, child: Text(segModeLabel(m))),
        ],
        onChanged: (v) => c.setSegment(copySegment(s, mode: v)),
      ),
      const SizedBox(height: AppSpace.sm),
      SliderRow(
        label: S.sensibilita,
        value: s.tolerance,
        min: 0.03,
        max: 0.30,
        format: (v) => v.toStringAsFixed(2),
        onChanged: (v) => c.setSegment(copySegment(s, tolerance: v)),
      ),
      NToggleTile(
        title: S.rimuoviSfondoRacchiusoBuchi,
        value: s.removeHoles,
        onChanged: (v) => c.setSegment(copySegment(s, removeHoles: v)),
      ),
      NToggleTile(
        title: S.rifinisciBordiAntiAlias,
        value: s.refineEdges,
        onChanged: (v) => c.setSegment(copySegment(s, refineEdges: v)),
      ),
      if (AppState.I.aiSettings != null && c.selected != null)
        NSecondaryButton(
          icon: Icons.layers_outlined,
          label: S.aiAnteprimaMascheraSelezionata,
          onPressed: () => showAiMaskDialog(
            context,
            path: c.selected!.path,
            bytes: c.selected!.bytes,
          ),
        ),
    ];
  }

  /// Controls of a Lucent preset: they edit the preset itself (shape, glyph
  /// colour, plate alpha), so "Modified" and the reset follow them.
  List<Widget> _lucentPresetControls(
    BuildContext context,
    AppState st,
    StylePreset pr,
  ) {
    final l = pr.lucent!;
    void set(VoidCallback f) => st.update(f);
    return [
      // a Nothing look has a solid plate: its dark or light mode is chosen here
      if (l.nothingTone) ...[
        _darkLightSwitch(st, l),
        const SizedBox(height: AppSpace.sm),
      ],
      NToggleTile(
        key: const ValueKey('studio-lightdark-toggle'),
        icon: Icons.brightness_6_rounded,
        title: S.ldTitle,
        subtitle: st.export.lightDarkIcons ? S.ldOn : S.ldOff,
        value: st.export.lightDarkIcons,
        onChanged: (v) => st.update(() => st.export.lightDarkIcons = v),
      ),
      const SizedBox(height: AppSpace.md),
      DropdownButtonFormField<LucentShape>(
        key: ValueKey('plshape${pr.id}${l.shape}'),
        initialValue: l.shape,
        isExpanded: true,
        decoration: InputDecoration(labelText: S.lucentForma),
        items: [
          DropdownMenuItem(
            value: LucentShape.squircle,
            child: Text(S.lucentFormaSquircle),
          ),
          DropdownMenuItem(
            value: LucentShape.circle,
            child: Text(S.lucentFormaCerchio),
          ),
        ],
        onChanged: (v) => set(() {
          l.customShape = null;
          l.shape = v ?? l.shape;
        }),
      ),
      ..._shapeEditRow(context, st, l),
      NToggleTile(
        title: S.ux2cMonoGlyph,
        value: l.monochrome,
        onChanged: (v) => set(() => l.monochrome = v),
      ),
      SliderRow(
        label: S.ux1aOpacitaSfondo,
        value: l.backdropAlpha,
        onChanged: (v) => set(() => l.backdropAlpha = v),
      ),
    ];
  }

  List<Widget> _launcherSection(AppState st) {
    final l = st.lucent;
    void set(VoidCallback f) => st.update(f);
    return [
      NToggleTile(
        title: S.lucentOmbraLauncher,
        value: l.launcherShadow && !l.launcherEncode,
        onChanged: l.launcherEncode
            ? null
            : (v) => set(() => l.launcherShadow = v),
      ),
      NToggleTile(
        title: S.lucentCodificaLauncher,
        subtitle: S.lucentCodificaLauncherSub,
        value: l.launcherEncode,
        onChanged: (v) => set(() => l.launcherEncode = v),
      ),
    ];
  }
}

/// One preset of the strip: its live thumbnail and name. The selected one has
/// the selection colour (never the error colour).
/// Small "Modified" pill next to the preset chooser.
class _ModifiedPill extends StatelessWidget {
  const _ModifiedPill({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    return ChipSurface(
      borderColor: Palette.selection.withValues(alpha: 0.6),
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
      child: Text(
        label,
        style: TextStyle(
          fontSize: AppType.label,
          fontWeight: FontWeight.w600,
          color: Palette.text,
        ),
      ),
    );
  }
}

/// Live controls of the procedural translucent background.
List<Widget> translucentSliders(
  TranslucentSettings t,
  ValueChanged<TranslucentSettings> on,
) => [
  SliderRow(
    label: S.luminosita,
    value: t.brightness,
    onChanged: (v) => on(copyTranslucent(t, brightness: v)),
  ),
  SliderRow(
    label: S.frosting,
    value: t.frost,
    onChanged: (v) => on(copyTranslucent(t, frost: v)),
  ),
  SliderRow(
    label: S.trasparenzaSim,
    value: t.transparency,
    onChanged: (v) => on(copyTranslucent(t, transparency: v)),
  ),
  SliderRow(
    label: S.tintaNeutra,
    value: t.tint,
    min: -1,
    max: 1,
    format: (v) => v == 0
        ? '0'
        : (v > 0
              ? 'calda ${(v * 100).round()}'
              : 'fredda ${(-v * 100).round()}'),
    onChanged: (v) => on(copyTranslucent(t, tint: v)),
  ),
  SliderRow(
    label: S.contrasto,
    value: t.contrast,
    onChanged: (v) => on(copyTranslucent(t, contrast: v)),
  ),
  SliderRow(
    label: S.bordi,
    value: t.border,
    onChanged: (v) => on(copyTranslucent(t, border: v)),
  ),
  SliderRow(
    label: S.riflessi,
    value: t.reflection,
    onChanged: (v) => on(copyTranslucent(t, reflection: v)),
  ),
  SliderRow(
    label: S.profondita,
    value: t.depth,
    onChanged: (v) => on(copyTranslucent(t, depth: v)),
  ),
  SliderRow(
    label: S.curvatura,
    value: t.exponent,
    min: 3.0,
    max: 8.0,
    format: (v) => v.toStringAsFixed(2),
    onChanged: (v) => on(copyTranslucent(t, exponent: v)),
  ),
  SliderRow(
    label: S.dimensioneForma,
    value: t.shapeRatio,
    min: 0.80,
    max: 1.0,
    format: (v) => '${(v * 100).round()}%',
    onChanged: (v) => on(copyTranslucent(t, shapeRatio: v)),
  ),
];

/// Lucent essentials: the mode, the plate shape and its opacity. The rest of
/// the Lucent options sit in "Advanced" (see [AdjustPanel._launcherSection]).
/// Changes go through AppState, so the preview re-renders with the same Rust
/// function used by the export.
/// Dark/Light plate switch of a Lucent look. The Nothing looks add a line
/// under it: the plate follows this switch, and Export ships both icons.
Widget _darkLightSwitch(AppState st, LucentConfig l) {
  void set(VoidCallback f) => st.update(f);
  return Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      NSegmented<bool>(
        key: const ValueKey('dark-light-switch'),
        segments: [
          NSegment(true, S.lucentScuro),
          NSegment(false, S.lucentChiaro),
        ],
        selected: l.dark,
        onChanged: (v) => set(() => l.dark = v),
      ),
      if (l.nothingTone) ...[
        const SizedBox(height: AppSpace.sm),
        Text(
          S.ldNothingHint,
          key: const ValueKey('nothing-plate-hint'),
          style: TextStyle(fontSize: AppType.label, color: Palette.text2),
        ),
      ],
    ],
  );
}

List<Widget> _lucentEssentialsFor(AppState st, BuildContext context) {
  final l = st.lucent;
  void set(VoidCallback f) => st.update(f);
  return [
    NSectionHeader(
      S.lucentTitle,
      onInfo: () => showMsg(context, S.lucentInfo, neutral: true),
      infoTooltip: S.ux1aInfo,
      restoreLabel: S.ripristina,
      onRestore: () => set(l.reset),
    ),
    const SizedBox(height: AppSpace.sm),
    _darkLightSwitch(st, l),
    const SizedBox(height: AppSpace.md),
    DropdownButtonFormField<LucentShape>(
      key: ValueKey('lshape${l.shape}'),
      initialValue: l.shape,
      isExpanded: true,
      decoration: InputDecoration(labelText: S.lucentForma),
      items: [
        DropdownMenuItem(
          value: LucentShape.squircle,
          child: Text(S.lucentFormaSquircle),
        ),
        DropdownMenuItem(
          value: LucentShape.circle,
          child: Text(S.lucentFormaCerchio),
        ),
        DropdownMenuItem(
          value: LucentShape.original,
          child: Text(S.lucentFormaOriginale),
        ),
      ],
      onChanged: (v) => set(() {
        l.customShape = null;
        l.shape = v ?? l.shape;
      }),
    ),
    ..._shapeEditRow(context, st, l),
    const SizedBox(height: AppSpace.sm),
    SliderRow(
      label: S.ux1aOpacitaSfondo,
      value: l.backdropAlpha,
      onChanged: (v) => set(() => l.backdropAlpha = v),
    ),
  ];
}

/// "Edit shape": a full-width button right under the plate shape, then the
/// note of an active custom shape.
List<Widget> _shapeEditRow(
  BuildContext context,
  AppState st,
  LucentConfig l,
) => [
  const SizedBox(height: AppSpace.sm),
  NSecondaryButton(
    key: const ValueKey('shape-edit'),
    icon: Icons.crop_square_rounded,
    label: S.shpEdit,
    expand: true,
    onPressed: () => openShapeStudio(context, st, l),
  ),
  if (l.customShape != null)
    Padding(
      padding: const EdgeInsets.only(top: AppSpace.sm),
      child: Text(
        S.shpCustomActive,
        style: TextStyle(fontSize: AppType.label, color: context.tokens.text2),
      ),
    ),
];

/// Opens the Shape Studio on [l]: applying writes the shape to [l], saving
/// adds a named user preset with it. The page code is deferred until first use.
Future<void> openShapeStudio(
  BuildContext context,
  AppState st,
  LucentConfig l,
) async {
  if (!await requirePremium(context, feature: ProFeature.shapeStudio) ||
      !context.mounted) {
    return;
  }
  if (!context.mounted) return;
  final loadFuture = shapes.loadLibrary();
  await showCreateToolSheet<void>(
    context: context,
    builder: (_) => FutureBuilder<void>(
      future: loadFuture,
      builder: (ctx, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        return shapes.ShapeStudioPage(
          initial: l.customShape,
          presetName: presetDisplayName(st.activePreset),
          plateDark: l.dark,
          onApply: (spec) => st.update(() => l.customShape = spec),
          onSaveNamed: (name, spec) => st.savePresetLucent(
            name,
            LucentConfig()
              ..load(l.toJson())
              ..customShape = spec,
          ),
        );
      },
    ),
  );
}
