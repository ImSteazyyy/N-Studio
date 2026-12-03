import 'dart:io' show File;

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app/design_tokens.dart';
import '../app/state.dart';
import '../app/theme.dart';
import '../services/export_service.dart';
import '../services/haptics.dart';
import '../widgets/display_fx.dart';
import '../widgets/common.dart';
import '../widgets/n_components.dart';
import '../widgets/empty_state.dart';
import '../widgets/glass_menu.dart';
import '../widgets/menu_sheet.dart';
import 'studio2_plate_sheets.dart';
import '../widgets/liquid_glass.dart';
import '../widgets/pack_rows.dart';
import '../widgets/studio_guide.dart';
import 'adjust_panel.dart';
import 'style_sheet.dart';
import 'studio_list.dart';
import 'studio_top_zone.dart';
import 'workspace_controller.dart';
import '../l10n/strings.dart';
import '../src/rust/api/engine.dart';
import '../services/batch_controller.dart' show kEditAppliedNote;
import '../widgets/hand_edit_note.dart';
import '../widgets/slim_progress_card.dart';

/// Phone Studio header row (title and buttons) and the buttons in it.
const double kPhoneHeaderHeight = 52;
const double kHeaderButtonHeight = 38;

/// Grid tile with source or processed icon and status.
class WorkTile extends StatelessWidget {
  const WorkTile({
    super.key,
    required this.c,
    required this.it,
    this.selectable = false,
    this.checked = false,
    this.onCheck,
  });

  final WorkspaceController c;
  final WorkItem it;
  final bool selectable;
  final bool checked;
  final ValueChanged<bool>? onCheck;

  @override
  Widget build(BuildContext context) {
    final sel = c.selectedId == it.id;
    final r = it.result;
    final dualOn = AppState.I.export.lightDarkIcons;
    final variantOut = dualOn
        ? (c.previewThemeDark ? it.darkOutputPath : it.lightOutputPath)
        : null;
    final out = (variantOut != null && File(variantOut).existsSync())
        ? variantOut
        : it.outputPath;
    // the status is read from the tooltip and the preview, never a dot on the icon
    String tip = S.nonElaborata;
    if (r != null) {
      if (!r.ok) {
        tip = r.error ?? S.errore4;
      } else if (r.ambiguous) {
        tip = S.verificare(r.notes.join('; '));
      } else {
        tip = S.ok(r.method);
      }
    }
    if (c.batch.handEdited.contains(it.id))
      tip = '$tip\n${S.pbModificaManuale}';
    final accent = Palette.selection;
    final picked = c.isSelected(it);
    return Tooltip(
      message: '${it.label == null ? it.rel : it.displayName}\n$tip',
      waitDuration: const Duration(milliseconds: 600),
      child: GestureDetector(
        // a tap picks the preview; while icons are selected it toggles them
        onTap: () => c.selecting ? c.toggleSelect(it) : c.select(it.id),
        onDoubleTap: () => showZoom(
          context,
          path: out ?? it.path,
          bytes: out == null ? it.bytes : null,
          title: it.displayName,
        ),
        // long press starts the selection; the menu is on right click and in the preview
        onLongPress: () {
          Haptics.selection();
          c.toggleSelect(it);
        },
        onSecondaryTapDown: (d) => menu(context, c, it, d.globalPosition),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.lg),
            color: sel || picked
                ? accent.withValues(alpha: 0.12)
                : Palette.card,
            border: Border.all(
              color: sel || picked
                  ? accent.withValues(alpha: 0.75)
                  : Palette.fg.withValues(alpha: 0.08),
            ),
          ),
          padding: const EdgeInsets.all(8),
          child: Column(
            children: [
              Expanded(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Opacity(
                        opacity: it.excluded ? 0.3 : 1,
                        child: glowIf(
                          sel,
                          () {
                            final dPath = it.darkOutputPath;
                            final lPath = it.lightOutputPath;
                            final hasDual = dualOn &&
                                dPath != null &&
                                lPath != null &&
                                File(dPath).existsSync() &&
                                File(lPath).existsSync();
                            if (hasDual) {
                              return Row(
                                children: [
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(right: 2),
                                      child: IconImage(
                                        key: ValueKey('d:$dPath:${r.hashCode}'),
                                        path: dPath,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.only(left: 2),
                                      child: IconImage(
                                        key: ValueKey('l:$lPath:${r.hashCode}'),
                                        path: lPath,
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            }
                            return out != null
                                ? IconImage(
                                    key: ValueKey('$out${r.hashCode}'),
                                    path: out,
                                  )
                                : IconImage(path: it.path, bytes: it.bytes);
                          }(),
                        ),
                      ),
                    ),
                    if (it.hasOverride)
                      Positioned(
                        left: 0,
                        top: 0,
                        child: Icon(Icons.edit, size: 12, color: Palette.text2),
                      ),
                    if (it.isDuplicate)
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: Tooltip(
                          message: S.studioDuplicato,
                          child: Icon(
                            Icons.content_copy_rounded,
                            size: 14,
                            color: Palette.warn,
                          ),
                        ),
                      ),
                    if (picked)
                      Positioned(
                        left: 0,
                        bottom: 0,
                        child: Icon(
                          Icons.check_circle,
                          size: 18,
                          color: accent,
                        ),
                      ),
                    if (selectable)
                      Positioned(
                        left: -8,
                        bottom: -8,
                        child: Checkbox(
                          value: checked,
                          onChanged: (v) => onCheck?.call(v ?? false),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              Text(
                it.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: it.excluded ? Palette.text3 : Palette.text2,
                  decoration: it.excluded ? TextDecoration.lineThrough : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Menu singola icona ridotto alle 5 azioni rapide; le opzioni avanzate
  /// sono raccolte dentro "Modifica icona" nella card collassabile.
  static Future<void> menu(
    BuildContext context,
    WorkspaceController c,
    WorkItem it, [
    Offset? pos,
  ]) async {
    final busy = c.batch.running;
    final v = await showMenuSheet<String>(
      context,
      title: it.displayName,
      rows: (sheet) {
        void pick(String value) => Navigator.of(sheet).pop(value);
        return [
          MenuRow(
            icon: Icons.tune_rounded,
            title: 'Modifica icona',
            onTap: busy ? null : () => pick('edit'),
            subtitle: busy ? S.studioAspettaPulizia : null,
          ),
          MenuRow(
            icon: Icons.refresh_rounded,
            title: 'Ripulisci di nuovo',
            onTap: busy ? null : () => pick('redo'),
            subtitle: busy ? S.studioAspettaPulizia : null,
          ),
          MenuRow(
            icon: Icons.block_rounded,
            title: it.excluded ? 'Includi nel pack' : 'Escludi dal pack',
            onTap: () => pick('exclude'),
          ),
          MenuRow(
            icon: Icons.zoom_in_rounded,
            title: 'Anteprima a schermo intero',
            onTap: () => pick('zoom'),
          ),
          MenuRow(
            icon: Icons.close_rounded,
            title: 'Rimuovi dalla lista',
            destructive: true,
            onTap: () => pick('remove'),
          ),
        ];
      },
    );
    switch (v) {
      case 'edit':
        if (context.mounted) await _openEditIconSheet(context, c, it);
      case 'zoom':
        if (context.mounted) {
          showZoom(
            context,
            path: it.outputPath ?? it.path,
            bytes: it.outputPath == null ? it.bytes : null,
            title: it.displayName,
          );
        }
      case 'exclude':
        c.toggleExcluded(it);
      case 'redo':
        c.process(only: [it]);
      case 'white':
        c.setKeepInnerWhite(it, !c.keepsInnerWhite(it));
      case 'plate':
        final r = await c.matchPlateOf([it]);
        if (context.mounted)
          showMsg(context, plateMatchMessage(r), error: r == null);
      case 'enhance':
        if (!context.mounted) return;
        final st = AppState.I;
        final cur = st.look.sharpen <= 0.01
            ? 0.0
            : st.look.sharpen <= 0.45
                ? 0.30
                : 0.65;
        final chosen = await showAppSheet<double>(
          context: context,
          builder: (ctx) => Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('AI Enhance', style: UiText.sheetTitle(ctx)),
                const SizedBox(height: 8),
                for (final (val, label) in const [
                  (0.0, 'Off'),
                  (0.30, 'Subtle'),
                  (0.65, 'Crisp'),
                ])
                  MenuRow(
                    icon: (cur - val).abs() < 0.05
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    title: label,
                    onTap: () => Navigator.pop(ctx, val),
                  ),
              ],
            ),
          ),
        );
        if (chosen != null) {
          st.update(() => st.look.sharpen = chosen);
          await c.process(only: [it]);
        }
      case 'shape':
        if (context.mounted) await studio2PlateShapeSheet(context, c, it);
      case 'backdrop':
        if (context.mounted) await studio2PlateColorSheet(context, c, it);
      case 'mode':
        if (!context.mounted) return;
        final cur = it.strategyOverride ?? LucentStrategy.auto;
        final st = await showAppSheet<LucentStrategy>(
          context: context,
          builder: (ctx) => SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.lg,
                0,
                AppSpace.lg,
                12,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    S.modalitaSimbolo(it.displayName),
                    style: UiText.sheetTitle(ctx),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    S.modalitaSimboloInfo,
                    style: TextStyle(fontSize: 12, color: Palette.text2),
                  ),
                  const SizedBox(height: 8),
                  for (final (v, t, d) in [
                    (LucentStrategy.auto, S.modoAuto, S.modoAutoDesc),
                    (
                      LucentStrategy.plateColor,
                      S.modoColorePiatto,
                      S.modoColorePiattoDesc,
                    ),
                    (
                      LucentStrategy.fullBleed,
                      S.modoBordoPieno,
                      S.modoBordoPienoDesc,
                    ),
                    (LucentStrategy.asIs, S.modoNormale, S.modoNormaleDesc),
                    (
                      LucentStrategy.cleanEdge,
                      S.modoSenzaAlone,
                      S.modoSenzaAloneDesc,
                    ),
                    (LucentStrategy.tile, S.modoPagina, S.modoPaginaDesc),
                  ])
                    ListTile(
                      minTileHeight: kRowMinHeight,
                      key: ValueKey('mode-${v.name}'),
                      title: Text(t),
                      subtitle: Text(d),
                      trailing: v == cur
                          ? Icon(Icons.check_rounded, color: Palette.selection)
                          : null,
                      onTap: () => Navigator.pop(ctx, v),
                    ),
                ],
              ),
            ),
          ),
        );
        if (st != null) c.setStrategy(it, st);
      case 'reset':
        c.clearOverrides(it);
      case 'applyAll':
        if (!context.mounted) return;
        final n = c.overrideTargets(it).length;
        if (await confirm(
              context,
              S.applicaATutte,
              S.applicaATutteConferma(n),
              ok: S.applicaATutteOk,
            ) &&
            context.mounted) {
          final done = await c.applyOverridesToAll(it);
          if (context.mounted) showMsg(context, S.applicaATutteFatto(done));
        }
      case 'remove':
        c.remove(it);
    }
  }

  static Future<void> _openEditIconSheet(
    BuildContext context,
    WorkspaceController c,
    WorkItem it,
  ) async {
    final st = AppState.I;
    await showAppSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final curSharpen = st.look.sharpen <= 0.01
              ? 0.0
              : st.look.sharpen <= 0.45
                  ? 0.30
                  : 0.65;
          final keepWhite = c.keepsInnerWhite(it);
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, 4, AppSpace.lg, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Modifica icona · ${it.displayName}', style: UiText.sheetTitle(ctx)),
                const SizedBox(height: AppSpace.md),
                Row(
                  children: [
                    Text(
                      'AI Icon Enhancer',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Palette.text,
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(width: 24, height: 24),
                      icon: Icon(Icons.info_outline_rounded, size: 16, color: Palette.text2),
                      tooltip: 'Info AI Icon Enhancer',
                      onPressed: () => showMsg(
                        ctx,
                        'AI Icon Enhancer rifinisce bordi sgranati e tratti sottili senza deformare il logo.',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                for (final (val, label, sub) in const [
                  (0.0, 'Spento', 'Mantiene l\'immagine originale senza ritocchi.'),
                  (0.30, 'Naturale (Consigliato)', 'Rende i bordi più nitidi ed elimina la sfocatura senza alterare il logo.'),
                  (0.65, 'Nitido', 'Rinforza i tratti sottili e massimizza la definizione dei contorni.'),
                ])
                  MenuRow(
                    icon: (curSharpen - val).abs() < 0.05
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    title: label,
                    subtitle: sub,
                    onTap: () async {
                      st.update(() => st.look.sharpen = val);
                      setSheetState(() {});
                      await c.process(only: [it]);
                    },
                  ),
                const SizedBox(height: AppSpace.sm),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    'Regolazioni avanzate',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Palette.text,
                    ),
                  ),
                  children: [
                    MenuRow(
                      icon: Icons.format_color_fill_rounded,
                      title: keepWhite ? S.togliBiancoInterno : S.mantieniBiancoInterno,
                      subtitle: 'Preserva eventuali aree bianche interne al logo (es. testo o occhi).',
                      onTap: () {
                        Navigator.pop(ctx);
                        c.setKeepInnerWhite(it, !keepWhite);
                      },
                    ),
                    MenuRow(
                      icon: Icons.opacity_rounded,
                      title: S.sfondoComePack,
                      onTap: () async {
                        Navigator.pop(ctx);
                        final r = await c.matchPlateOf([it]);
                        if (context.mounted) {
                          showMsg(context, plateMatchMessage(r), error: r == null);
                        }
                      },
                    ),
                    MenuRow(
                      icon: Icons.auto_fix_high_rounded,
                      title: S.rigeneraConModalita,
                      onTap: () {
                        Navigator.pop(ctx);
                        menu(context, c, it);
                      },
                    ),
                    if (c.mode == StudioMode.translucent) ...[
                      MenuRow(
                        icon: Icons.crop_free_rounded,
                        title: S.studio2FormaPiattoMenu,
                        onTap: () {
                          Navigator.pop(ctx);
                          studio2PlateShapeSheet(context, c, it);
                        },
                      ),
                      MenuRow(
                        icon: Icons.palette_outlined,
                        title: S.studio2ColorePiattoMenu,
                        onTap: () {
                          Navigator.pop(ctx);
                          studio2PlateColorSheet(context, c, it);
                        },
                      ),
                    ],
                    if (it.hasOverride)
                      MenuRow(
                        icon: Icons.restart_alt_rounded,
                        title: S.rimuoviCorrezioni,
                        onTap: () {
                          Navigator.pop(ctx);
                          c.clearOverrides(it);
                        },
                      ),
                    if (it.hasOverride && c.overrideTargets(it).isNotEmpty)
                      MenuRow(
                        icon: Icons.done_all_rounded,
                        title: S.applicaATutte,
                        onTap: () async {
                          Navigator.pop(ctx);
                          final done = await c.applyOverridesToAll(it);
                          if (context.mounted) {
                            showMsg(context, S.applicaATutteFatto(done));
                          }
                        },
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// What "Background like the pack" did, for a notice.
String plateMatchMessage(PlateMatch? r) {
  if (r == null) return S.sfondoNientePack;
  if (r.changed == 0) return S.sfondoGiaUguale;
  return S.sfondoUniformato(r.changed);
}

/// Large preview with Before/After, zoom, alpha checkerboard and diagnostics.
class PreviewPane extends StatelessWidget {
  const PreviewPane({super.key, required this.c});

  final WorkspaceController c;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final it = c.selected;
        if (it == null) {
          return EmptyState(
            icon: Icons.image_outlined,
            title: S.nessunaIconaSelezionata,
            hint: S.selezionaOImportaIcona,
          );
        }
        final info = c.previewInfo;
        final compare = ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.expand,
            children: [
              BeforeAfter(
                before: Padding(
                  padding: const EdgeInsets.all(AppSpace.lg),
                  child: IconImage(path: it.path, bytes: it.bytes),
                ),
                after: c.previewPng != null
                    ? GlyphGlow(child: IconImage(bytes: c.previewPng))
                    : Center(
                        child: c.previewError != null
                            ? Padding(
                                padding: const EdgeInsets.all(8),
                                child: Text(
                                  c.previewError!,
                                  maxLines: 4,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Palette.danger,
                                    fontSize: 11,
                                  ),
                                ),
                              )
                            : const CircularProgressIndicator(strokeWidth: 2),
                      ),
              ),
              // preview only: the guide is never written to the output
              if (c.safeGuide)
                const Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(painter: StudioGuidePainter()),
                  ),
                ),
            ],
          ),
        );
        final zoom = IconButton(
          constraints: const BoxConstraints(
            minWidth: kTouchMin,
            minHeight: kTouchMin,
          ),
          tooltip: S.ingrandisci,
          icon: const Icon(Icons.zoom_in),
          onPressed: c.previewPng == null
              ? null
              : () => showZoom(
                  context,
                  bytes: c.previewPng,
                  title: it.displayName,
                ),
        );
        final save = IconButton(
          constraints: const BoxConstraints(
            minWidth: kTouchMin,
            minHeight: kTouchMin,
          ),
          tooltip: S.salvaQuestaIconaPng,
          icon: const Icon(Icons.download_outlined),
          onPressed: c.previewPng == null
              ? null
              : () async {
                  final r = await ExportService.saveSingle(
                    c.previewPng!,
                    '${it.name}.png',
                  );
                  if (r != null && context.mounted)
                    showMsg(
                      context,
                      '${r.message}${r.location != null ? ': ${r.location}' : ''}',
                    );
                },
        );
        final guide = IconButton(
          constraints: const BoxConstraints(
            minWidth: kTouchMin,
            minHeight: kTouchMin,
          ),
          key: const ValueKey('preview-guide'),
          tooltip: S.studioGuidaArea,
          isSelected: c.safeGuide,
          icon: const Icon(Icons.crop_square_outlined),
          selectedIcon: Icon(
            Icons.crop_square_rounded,
            color: Palette.selection,
          ),
          onPressed: c.toggleSafeGuide,
        );
        final more = IconButton(
          constraints: const BoxConstraints(
            minWidth: kTouchMin,
            minHeight: kTouchMin,
          ),
          key: const ValueKey('preview-more'),
          tooltip: S.studioAltreIcona,
          icon: const Icon(Icons.more_horiz_rounded),
          onPressed: () => WorkTile.menu(context, c, it),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Center(child: AspectRatio(aspectRatio: 1, child: compare)),
            ),
            const SizedBox(height: AppSpace.md),
            Row(
              children: [
                if (info != null) ...[
                  StatusDot(color: info.ambiguous ? Palette.warn : Palette.ok),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      S.pxConfidenza(
                        it.displayName,
                        info.size,
                        info.method,
                        (info.confidence * 100).round(),
                      ),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: Palette.text2),
                    ),
                  ),
                ] else
                  const Spacer(),
                if (c.previewBusy)
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                zoom,
                save,
                guide,
                more,
              ],
            ),
            if (info != null && info.notes.contains(kEditAppliedNote))
              HandEditNote(onRestore: () => c.restoreAutomatic(it)),
            if (info != null &&
                (info.ambiguous ||
                    info.notes.where((n) => n != kEditAppliedNote).isNotEmpty))
              Text(
                (info.ambiguous ? S.risultatoAmbiguoVerifica : '') +
                    info.notes.where((n) => n != kEditAppliedNote).join(' · '),
                style: TextStyle(
                  fontSize: 11,
                  color: info.ambiguous ? Palette.warn : Palette.text3,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Generic responsive workspace: grid + preview + adjustments.
class WorkspaceView extends StatelessWidget {
  const WorkspaceView({
    super.key,
    required this.c,
    required this.title,
    required this.toolbar,
    required this.bottomActions,
    this.header,
    this.emptyHint,
    this.showModes = true,
    this.onOpenBases,
    this.tileBuilder,
    this.onAdd,
    this.primaryAction,
    this.moreActions = const [],
  });

  /// Phones: round "+" next to Personalizza, shown once the list has icons
  /// (before that the centre button does the same). Gets the button rect.
  final void Function(Rect anchor)? onAdd;

  /// Phones: the one big action of the bottom bar ("Process all").
  final Widget? primaryAction;

  /// Phones: the other actions, in a sheet opened from "Altro" (tap or drag up).
  final List<MoreAction> moreActions;

  final WorkspaceController c;
  final String title;
  final List<Widget> toolbar;
  final List<Widget> bottomActions;
  final Widget? header;
  final Widget? emptyHint;
  final bool showModes;
  final VoidCallback? onOpenBases;
  final Widget Function(WorkItem it)? tileBuilder;

  /// Title of the "..." menu: the context ("Icons", or the count picked).
  String get _menuTitle =>
      c.selecting ? S.studioSelezionate(c.selection.length) : S.icone;

  /// "Stile": every adjustment of the icons, in the shared style sheet.
  Future<void> openStyleSheet(BuildContext context) => showStyleSheet(
    context,
    c: c,
    showModes: showModes,
    onOpenBases: onOpenBases,
  );

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final wide = w >= 1080;
        final medium = w >= 720;
        final grid = _grid(context, medium ? 112 : 92, search: true);
        // phone: the primary row shows the cleaning progress, so the card waits
        final phoneLayout = !wide && !medium;
        final progressOwned = phoneLayout && primaryAction != null;
        // one slim card in the column (not floating): the count never cuts
        final progress = ListenableBuilder(
          listenable: c.batch,
          builder: (context, _) {
            final b = c.batch;
            if (b.total == 0 && b.fatal == null && b.notice == null)
              return const SizedBox.shrink();
            if (progressOwned && b.running) return const SizedBox.shrink();
            final errs = b.errors > 0 || b.fatal != null;
            return Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // the cache note lives inside the card; without a batch it is a plain line
                  if (b.total > 0)
                    SlimProgressCard(
                      line: b.cancelled
                          ? '${S.annullato} · ${b.done} / ${b.total}'
                          : b.running
                          ? '${b.phase ?? S.batchElaborazione} ${b.done} / ${b.total}'
                          : errs
                          ? S.completateRimanentiErrori(
                              S.batchCompletato,
                              b.done,
                              b.total,
                              b.total - b.done,
                              b.errors,
                            )
                          : '${S.batchCompletato} · ${b.total}',
                      value: b.total == 0 ? null : b.done / b.total,
                      done: !b.running,
                      autoLeave: !errs,
                      onCancel: b.running ? b.cancel : null,
                      onDismiss: b.dismissProgress,
                      action: errs && !b.running
                          ? TextButton(
                              key: const ValueKey('progress-details'),
                              onPressed: () => showMsg(
                                context,
                                b.fatal ??
                                    S.completateRimanentiErrori(
                                      S.batchCompletato,
                                      b.done,
                                      b.total,
                                      b.total - b.done,
                                      b.errors,
                                    ),
                              ),
                              child: Text(S.dettagli),
                            )
                          : null,
                    )
                  else if (b.notice != null)
                    Text(
                      b.notice!,
                      style: TextStyle(fontSize: 12, color: Palette.text2),
                    ),
                  if (b.fatal != null && b.total == 0)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpace.sm),
                      child: Text(
                        b.fatal!,
                        style: TextStyle(color: Palette.danger),
                      ),
                    ),
                ],
              ),
            );
          },
        );
        final actions = Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          children: bottomActions,
        );
        final head = Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: UiText.sheetTitle(context),
                maxLines: 1,
                softWrap: false,
              ),
              if (medium) ...[
                const SizedBox(height: AppSpace.sm),
                Wrap(spacing: 2, runSpacing: 2, children: toolbar),
              ],
            ],
          ),
        );

        if (wide) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.lg,
              AppSpace.lg,
              AppSpace.lg,
              AppSpace.lg,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: 5,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      head,
                      ?header,
                      Expanded(
                        child: Glass(
                          padding: const EdgeInsets.all(AppSpace.sm),
                          child: grid,
                        ),
                      ),
                      progress,
                      const SizedBox(height: AppSpace.md),
                      actions,
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  flex: 5,
                  child: Glass(child: PreviewPane(c: c)),
                ),
                const SizedBox(width: 16),
                SizedBox(
                  width: 360,
                  child: Glass(
                    padding: EdgeInsets.zero,
                    child: AdjustPanel(
                      c: c,
                      showModes: showModes,
                      onOpenBases: onOpenBases,
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        if (medium) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(
              16,
              AppSpace.md,
              16,
              AppSpace.md,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      head,
                      ?header,
                      SizedBox(
                        height: box.maxHeight * 0.42,
                        child: Glass(child: PreviewPane(c: c)),
                      ),
                      const SizedBox(height: AppSpace.md),
                      Expanded(
                        child: Glass(
                          padding: const EdgeInsets.all(8),
                          child: grid,
                        ),
                      ),
                      progress,
                      const SizedBox(height: 8),
                      actions,
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 330,
                  child: Glass(
                    padding: EdgeInsets.zero,
                    child: AdjustPanel(
                      c: c,
                      showModes: showModes,
                      onOpenBases: onOpenBases,
                    ),
                  ),
                ),
              ],
            ),
          );
        }
        // phone portrait: the grid scrolls under the nav pill; no bar floats above
        // it. The actions live in the header row ("..." opens the Altro menu).
        final under = GlassInsets.of(context);
        return Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, 8, AppSpace.lg, 0),
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // one row of 52 dp: the title and the header buttons, or while icons
                  // are picked the selection bar in the same place (the grid never moves)
                  SizedBox(
                    height: kPhoneHeaderHeight,
                    child: c.selecting
                        ? _selectionHeader(context)
                        : _phoneHeader(context),
                  ),
                  // one progress row while a batch runs (any mode); the pill returns after
                  if (primaryAction != null) _progressRow(context),
                  if (!c.selecting && primaryAction != null) _primaryRow(context),
                  // progress / completion floats over the content right under the
                  // title (nothing moves); a sideways swipe removes it
                  Expanded(
                    child: Stack(
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // chips scroll out to the screen edge (no straight cut at the page padding)
                            if (toolbar.isNotEmpty && onAdd == null)
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                clipBehavior: Clip.none,
                                child: Row(children: toolbar),
                              ),
                            // pages without the Studio header: their actions scroll sideways in the content
                            if (onAdd == null && bottomActions.isNotEmpty)
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                clipBehavior: Clip.none,
                                padding: const EdgeInsets.only(
                                  bottom: AppSpace.sm,
                                ),
                                child: Row(
                                  children: [
                                    for (final a in bottomActions)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          right: AppSpace.sm,
                                        ),
                                        child: a,
                                      ),
                                  ],
                                ),
                              ),
                            ?header,
                            // the preview card appears once there is something to show
                            if (c.items.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(
                                  bottom: AppSpace.md,
                                ),
                                child: StudioPreviewCard(c: c),
                              ),
                            progress,
                            Expanded(
                              child: _grid(
                                context,
                                92,
                                // the last row clears the nav pill with air
                                bottomPad: under + AppSpace.lg,
                                search: true,
                                selectionInGrid: false,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  /// Phone header: the title, "+" (Studio) and "..." (More). The primary action
  /// has its own full-width row under it (see [_primaryRow]), so its label never cuts.
  /// The style is a labelled row under that.
  Widget _phoneHeader(BuildContext context) {
    final ap = AppState.I.appearance;
    final review = onAdd != null && !c.batch.running ? c.ambiguous.length : 0;
    final hasStyle = onAdd == null || c.items.isNotEmpty;
    final hasAdd = onAdd != null && c.items.isNotEmpty;
    final hasMore = moreActions.isNotEmpty && (onAdd == null || c.items.isNotEmpty);
    final left = <Widget>[
      if (review > 0)
        Padding(
          padding: const EdgeInsets.only(right: AppSpace.sm),
          child: GlassIconButton(
            key: const ValueKey('studio-need-look'),
            tooltip: '${S.studioDaControllare(review)} · ${S.ux1bReviewStart}',
            icon: Icons.warning_amber_rounded,
            label: '$review',
            size: kHeaderButtonHeight,
            onPressed: () {
              final next = c.filter == StudioFilter.errors
                  ? StudioFilter.all
                  : StudioFilter.errors;
              c.setFilter(next);
              if (next == StudioFilter.errors && c.ambiguous.isNotEmpty) {
                c.select(c.ambiguous.first.id);
              }
            },
          ),
        ),
      if (hasStyle) ...[
        GlassIconButton(
          key: const ValueKey('open-style'),
          tooltip: S.menuCambiaStile,
          icon: Icons.palette_outlined,
          size: kHeaderButtonHeight,
          onPressed: () => openStyleSheet(context),
        ),
        const SizedBox(width: AppSpace.sm),
        ListenableBuilder(
          listenable: Listenable.merge([c, AppState.I]),
          builder: (context, _) {
            if (AppState.I.export.lightDarkIcons) {
              return const SizedBox.shrink();
            }
            return GlassIconButton(
              key: const ValueKey('studio-dark-light-toggle'),
              tooltip: c.previewThemeDark ? S.lucentChiaro : S.lucentScuro,
              icon: c.previewThemeDark
                  ? Icons.dark_mode_outlined
                  : Icons.light_mode_outlined,
              size: kHeaderButtonHeight,
              onPressed: c.togglePreviewTheme,
            );
          },
        ),
      ],
    ];
    final right = <Widget>[
      if (hasAdd)
        Builder(
          builder: (bctx) => GlassIconButton(
            key: const ValueKey('studio-add'),
            tooltip: S.aggiungi,
            icon: Icons.add_rounded,
            size: kHeaderButtonHeight,
            onPressed: () => onAdd!(anchorOf(bctx)),
          ),
        ),
      if (hasMore)
        Builder(
          builder: (bctx) => Padding(
            padding: EdgeInsets.only(left: hasAdd ? AppSpace.sm : 0),
            child: GlassIconButton(
              key: const ValueKey('more-actions'),
              tooltip: S.altreAzioni,
              icon: Icons.more_horiz_rounded,
              size: kHeaderButtonHeight,
              onPressed: () => openMoreActions(
                context,
                moreActions,
                anchorOf(bctx),
                _menuTitle,
              ),
            ),
          ),
        ),
    ];
    return Row(
      children: [
        if (left.isNotEmpty) ...left,
        Expanded(
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    softWrap: false,
                    textAlign: TextAlign.center,
                    style: UiText.largeTitle(
                      nothing: true,
                      dotMatrix: ap.dotMatrix,
                      color: Palette.text,
                    ),
                  ),
                  if (c.items.isNotEmpty)
                    Text(
                      '${c.items.length}',
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: AppType.caption,
                        color: Palette.text3,
                        height: 1.0,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (right.isNotEmpty) ...right,
      ],
    );
  }

  /// Phone: the state-aware primary action (Clean all / Send to Pack) as a full-width
  /// 52 dp pill under the header, so its label keeps the whole width. Hidden while a
  /// batch runs: the progress row takes its place (see [_progressRow]).
  Widget _primaryRow(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([c.batch, AppState.I]),
    builder: (context, _) {
      if (c.batch.running) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpace.sm),
        child: primaryAction!,
      );
    },
  );

  /// Phone: ONE progress row while a batch runs, in every mode (plain, selection,
  /// after a restart): "Cleaning 125 / 164", a thin bar and a stop button, 56 dp.
  /// It sits in the fixed column above the grid, so it stays put while the list scrolls.
  Widget _progressRow(BuildContext context) => ListenableBuilder(
    listenable: c.batch,
    builder: (context, _) {
      final b = c.batch;
      if (!b.running) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpace.sm),
        child: SizedBox(
          key: const ValueKey('studio-progress'),
          height: 56,
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        S.studioPuliziaProgresso(b.done, b.total),
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: AppType.bodyLarge,
                          fontWeight: FontWeight.w600,
                          color: Palette.text,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpace.xs),
                    LinearProgressIndicator(
                      value: b.total == 0 ? null : b.done / b.total,
                      minHeight: 3,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              GlassIconButton(
                key: const ValueKey('studio-stop'),
                tooltip: S.annulla,
                icon: Icons.stop_rounded,
                size: kHeaderButtonHeight,
                onPressed: b.cancel,
              ),
            ],
          ),
        ),
      );
    },
  );

  /// Selection in the header row: close, the count, and "..." (the More menu
  /// holds the actions on the picked icons). Three controls at most.
  Widget _selectionHeader(BuildContext context) {
    final n = c.selection.length;
    return Row(
      children: [
        IconButton(
          tooltip: S.studioDeselezionaTutte,
          icon: const Icon(Icons.close_rounded),
          onPressed: c.clearSelection,
        ),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              S.studioSelezionate(n),
              key: const ValueKey('studio-selection-count'),
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: Palette.text,
              ),
            ),
          ),
        ),
        if (n == 1)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GlassIconButton(
              key: const ValueKey('selection-edit-one'),
              tooltip: S.menuEditOne,
              icon: Icons.tune_rounded,
              size: kHeaderButtonHeight,
              onPressed: () =>
                  WorkTile.menu(context, c, c.selectedItems.single),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: GlassIconButton(
            key: const ValueKey('studio-include-only'),
            tooltip: Localizations.localeOf(context).languageCode == 'it'
                ? 'Includi solo selezionate'
                : 'Include only selected',
            icon: Icons.filter_center_focus_rounded,
            size: kHeaderButtonHeight,
            onPressed: c.batch.running ? null : c.includeOnlySelected,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: GlassIconButton(
            key: const ValueKey('selection-remove'),
            tooltip: S.studioRimuoviSelezionate,
            icon: Icons.delete_outline_rounded,
            size: kHeaderButtonHeight,
            onPressed: () async {
              if (await confirm(
                context,
                S.studioRimuoviSelezioneTitolo(n),
                S.studioRimuoviSelezioneSub,
                ok: S.studioRimuovi,
                destructive: true,
              )) {
                c.removeSelected();
              }
            },
          ),
        ),
        if (c.selection.length < c.items.length)
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GlassIconButton(
              key: const ValueKey('selection-select-all'),
              tooltip: S.studioSelezionaTutte,
              icon: Icons.select_all_rounded,
              size: kHeaderButtonHeight,
              onPressed: c.selectAll,
            ),
          ),
        if (moreActions.isNotEmpty)
          Builder(
            builder: (bctx) => GlassIconButton(
              key: const ValueKey('more-actions'),
              tooltip: S.altreAzioni,
              icon: Icons.more_horiz_rounded,
              size: kHeaderButtonHeight,
              onPressed: () => openMoreActions(
                context,
                moreActions,
                anchorOf(bctx),
                _menuTitle,
              ),
            ),
          ),
      ],
    );
  }

  /// Bar above the grid while icons are picked (wide and medium layouts): the
  /// count, the close button and the same "..." menu as the header.
  Widget _selectionBar(BuildContext context) {
    final n = c.selection.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
      child: Row(
        children: [
          IconButton(
            tooltip: S.studioDeselezionaTutte,
            icon: const Icon(Icons.close_rounded),
            onPressed: c.clearSelection,
          ),
          Expanded(
            child: Text(
              S.studioSelezionate(n),
              key: const ValueKey('studio-selection-count'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: Palette.text,
              ),
            ),
          ),
          if (c.selection.length < c.items.length)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GlassIconButton(
                key: const ValueKey('selection-select-all'),
                tooltip: S.studioSelezionaTutte,
                icon: Icons.select_all_rounded,
                size: kHeaderButtonHeight,
                onPressed: c.selectAll,
              ),
            ),
          if (moreActions.isNotEmpty)
            Builder(
              builder: (bctx) => NSecondaryButton(
                key: const ValueKey('more-actions'),
                onPressed: () => openMoreActions(
                  context,
                  moreActions,
                  anchorOf(bctx),
                  _menuTitle,
                ),
                icon: Icons.more_horiz_rounded,
                label: S.altreAzioni,
              ),
            ),
        ],
      ),
    );
  }

  Widget _grid(
    BuildContext context,
    double tile, {
    double bottomPad = 0,
    bool search = false,
    bool selectionInGrid = true,
  }) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (c.items.isEmpty) {
          // scrollable: the guide never overflows on short screens
          return LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              padding: EdgeInsets.only(bottom: bottomPad, top: 2),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (box.maxHeight - bottomPad - 8).clamp(
                    0,
                    double.infinity,
                  ),
                ),
                // right under the header: centred it left a big empty gap
                child: Align(
                  alignment: Alignment.topCenter,
                  child:
                      emptyHint ??
                      Text(
                        S.nessunaIcona,
                        style: TextStyle(color: Palette.text3),
                      ),
                ),
              ),
            ),
          );
        }
        final list = c.visibleItems;
        final dualOn = AppState.I.export.lightDarkIcons;
        final viewingDark = c.previewThemeDark;
        final otherVariants = <({WorkItem item, String path})>[
          if (dualOn)
            for (final it in list)
              if (!it.excluded)
                if ((viewingDark ? it.lightOutputPath : it.darkOutputPath)
                    case final vp?)
                  if (File(vp).existsSync()) (item: it, path: vp),
        ];
        final view = CustomScrollView(
          controller: c.gridScroll,
          slivers: [
            // the search stays at the top while the icons scroll under it
            // one row pinned at the top on a solid background: no tile shows behind it
            if (search || c.query.isNotEmpty)
              SliverPersistentHeader(
                pinned: true,
                delegate: SolidSearchHeader(
                  // phone: the page colour; in a Glass card (desktop) the card colour
                  color: selectionInGrid ? Palette.card : context.tokens.page,
                  child: StudioSearch(c: c),
                ),
              ),
            if (c.selecting && selectionInGrid)
              SliverToBoxAdapter(child: _selectionBar(context)),
            if (list.isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(
                    c.filter != StudioFilter.all && c.query.trim().isEmpty
                        ? S.studioNessunaIconaFiltrata
                        : S.nessunRisultato(c.query),
                    key: const ValueKey('studio-no-results'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Palette.text2),
                  ),
                ),
              ),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                4,
                4,
                4,
                otherVariants.isEmpty ? 4 + bottomPad : 12,
              ),
              sliver: SliverGrid.builder(
                gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: tile,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 0.82,
                ),
                itemCount: list.length,
                itemBuilder: (context, i) =>
                    tileBuilder?.call(list[i]) ?? WorkTile(c: c, it: list[i]),
              ),
            ),
            if (otherVariants.isNotEmpty) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 12, 8, 8),
                  child: Text(
                    viewingDark
                        ? 'Varianti Chiare (${otherVariants.length})'
                        : 'Varianti Scure (${otherVariants.length})',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Palette.text2,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(4, 4, 4, 4 + bottomPad),
                sliver: SliverGrid.builder(
                  gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: tile,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 0.82,
                  ),
                  itemCount: otherVariants.length,
                  itemBuilder: (context, i) {
                    final v = otherVariants[i];
                    return Container(
                      decoration: BoxDecoration(
                        color: viewingDark
                            ? const Color(0xCCF6F6F8)
                            : const Color(0xFF1E1E22),
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(
                          color: Palette.text3.withValues(alpha: 0.16),
                        ),
                      ),
                      padding: const EdgeInsets.all(6),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Expanded(child: IconImage(path: v.path)),
                          const SizedBox(height: 4),
                          Text(
                            v.item.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              color: viewingDark
                                  ? const Color(0xFF18181B)
                                  : const Color(0xFFF4F4F6),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        );
        return view;
      },
    );
  }
}

/// Search on the file names (and app names) of the Studio project.
class StudioSearch extends StatefulWidget {
  const StudioSearch({super.key, required this.c});
  final WorkspaceController c;

  @override
  State<StudioSearch> createState() => _StudioSearchState();
}

class _StudioSearchState extends State<StudioSearch> {
  late final TextEditingController t = TextEditingController(
    text: widget.c.query,
  );

  @override
  void initState() {
    super.initState();
    // the clear button follows the text
    t.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.c,
      builder: (context, _) => StudioSearchRow(
        controller: t,
        hint: S.cercaLista,
        filterTooltip: S.studioOrdinaFiltra,
        filterOn:
            widget.c.sort != StudioSort.added ||
            widget.c.filter != StudioFilter.all,
        onFilter: () => showArrangeSheet(context, widget.c),
        onChanged: widget.c.setQuery,
        onClear: () => widget.c.setQuery(''),
      ),
    );
  }
}

/// Sort and filter of the list. Stays open, so both can be combined.
Future<void> showArrangeSheet(BuildContext context, WorkspaceController c) {
  return showAppSheet(
    context: context,
    isScrollControlled: true,
    builder: (ctx) => ListenableBuilder(
      listenable: c,
      builder: (ctx, _) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                S.studioOrdinaFiltra,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: Palette.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                S.studioFiltroSub,
                style: TextStyle(fontSize: 12, color: Palette.text2),
              ),
              const SizedBox(height: AppSpace.md),
              SectionTitle(S.ux2cSortBy),
              for (final (v, t, icon) in [
                (
                  StudioSort.added,
                  S.studioOrdineAggiunta,
                  Icons.schedule_rounded,
                ),
                (
                  StudioSort.name,
                  S.studioOrdinaNome,
                  Icons.sort_by_alpha_rounded,
                ),
                (StudioSort.state, S.studioOrdinaStato, Icons.flag_outlined),
              ])
                PackRow(
                  key: ValueKey('sort-${v.name}'),
                  icon: icon,
                  title: t,
                  trailing: _arrangeCheck(c.sort == v),
                  onTap: () => c.setSort(v),
                ),
              const SizedBox(height: 8),
              SectionTitle(S.ux2cShowOnly),
              for (final (f, t, icon) in [
                (StudioFilter.all, S.studioFiltroTutte, Icons.apps_rounded),
                (
                  StudioFilter.modified,
                  S.studioFiltroModificate,
                  Icons.edit_outlined,
                ),
                (
                  StudioFilter.errors,
                  S.studioFiltroErrori,
                  Icons.error_outline_rounded,
                ),
                (
                  StudioFilter.excluded,
                  S.studioFiltroEscluse,
                  Icons.block_rounded,
                ),
              ])
                PackRow(
                  key: ValueKey('filter-${f.name}'),
                  icon: icon,
                  title: t,
                  trailing: _arrangeCheck(c.filter == f),
                  onTap: () => c.setFilter(f),
                ),
              const SizedBox(height: AppSpace.sm),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const ValueKey('arrange-reset'),
                  icon: const Icon(Icons.restart_alt_rounded, size: 20),
                  label: Text(S.ripristina),
                  onPressed:
                      c.sort == StudioSort.added && c.filter == StudioFilter.all
                      ? null
                      : () {
                          c.setSort(StudioSort.added);
                          c.setFilter(StudioFilter.all);
                        },
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// The check that marks the chosen row of the sort and filter sheet.
Widget? _arrangeCheck(bool on) =>
    on ? Icon(Icons.check_rounded, color: Palette.selection) : null;

/// Result summary dialog after an export.
Future<void> showExportDone(BuildContext context, ExportResult r) async {
  if (!context.mounted) return;
  showMsg(
    context,
    '${r.message}${r.location != null ? ' · ${r.location}' : ''}',
  );
}

/// One entry of the "Altro" sheet.
class MoreAction {
  const MoreAction(
    this.icon,
    this.label,
    this.subtitle,
    this.onTap, {
    this.destructive = false,
    this.reason,
    this.badge,
  }) : isSection = false;

  /// Why the row cannot run now; shown in its place while [onTap] is null.
  final String? reason;

  /// A count shown on the row ("3").
  final String? badge;

  /// Group title of the menu (no action): entries after it belong to it.
  const MoreAction.section(this.label)
    : icon = null,
      subtitle = '',
      onTap = null,
      destructive = false,
      reason = null,
      badge = null,
      isSection = true;

  final IconData? icon;
  final String label;
  final String subtitle;
  final VoidCallback? onTap;
  final bool destructive;
  final bool isSection;
}

/// The "..." menu: one menu sheet titled [title] (the context: "Icons" or
/// "3 selected"), its rows grouped by the section rows. A row that cannot run
/// shows its [MoreAction.reason] instead of its subtitle.
Future<void> openMoreActions(
  BuildContext context,
  List<MoreAction> more, [
  Rect? anchor,
  String? title,
]) async {
  final i = await showMenuSheet<int>(
    context,
    title: title ?? S.altreAzioni,
    rows: (sheet) => [
      for (var k = 0; k < more.length; k++)
        if (more[k].isSection)
          MenuSection(more[k].label)
        else
          MenuRow(
            icon: more[k].icon ?? Icons.more_horiz_rounded,
            title: more[k].label,
            subtitle: more[k].onTap == null && more[k].reason != null
                ? more[k].reason
                : (more[k].subtitle.isEmpty ? null : more[k].subtitle),
            destructive: more[k].destructive,
            badge: more[k].badge,
            onTap: more[k].onTap == null
                ? null
                : () => Navigator.of(sheet).pop<int>(k),
          ),
    ],
  );
  if (i != null) more[i].onTap?.call();
}

/// Bottom bar on phones: one big start button and "Altro" (the other
/// actions, in a glass pop-up menu). Used for a selection, in place of the nav pill.
class ActionBar extends StatelessWidget {
  const ActionBar({
    super.key,
    this.primary,
    required this.more,
    this.header,
    this.leading,
  });

  /// Null on phones where the start button sits in the header: the bar keeps "Altro".
  final Widget? primary;
  final List<MoreAction> more;

  /// Small control before the start button, on the same row.
  final Widget? leading;

  /// Small line above the buttons (e.g. selection count + "Select all").
  final Widget? header;

  Future<void> _open(BuildContext context, [Rect? anchor]) =>
      openMoreActions(context, more, anchor);

  @override
  Widget build(BuildContext context) {
    return LiquidGlass(
      key: const ValueKey('action-bar'),
      radius: kActionBarH / 2,
      live: true,
      child: _barButtons(
        context,
        Padding(
          // 4 dp + 48 dp buttons + 4 dp = the 56 dp bar, the pill's height
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.sm,
            vertical: 4,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (header != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(AppSpace.sm, 2, 0, 4),
                  child: header,
                ),
              Row(
                // hugs its buttons; the primary button (when there is one) fills the rest
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (leading != null) ...[
                    SizedBox(height: kButtonHeight, child: leading),
                    const SizedBox(width: 8),
                  ],
                  // both buttons share one height (the start button used the
                  // theme's own, shorter than "Altro")
                  if (primary != null) ...[
                    Expanded(
                      child: SizedBox(height: kButtonHeight, child: primary),
                    ),
                    const SizedBox(width: 8),
                  ],
                  // narrow bar: "Altro" is just its arrow, so the start button
                  // keeps a readable label
                  LayoutBuilder(
                    builder: (bctx, _) {
                      // without a primary button the bar is only icons: a square "more" item
                      final narrow =
                          primary == null ||
                          MediaQuery.sizeOf(bctx).width < 400;
                      void open() => _open(context, anchorOf(bctx));
                      return SizedBox(
                        height: kButtonHeight,
                        width: narrow ? kButtonHeight : null,
                        // a square 48 dp item in the row: the theme's icon button is a circle
                        child: narrow
                            ? IconAction(
                                key: const ValueKey('more-actions'),
                                onPressed: more.isEmpty ? null : open,
                                icon: Icons.more_horiz_rounded,
                                tooltip: S.altro,
                                square: true,
                              )
                            : NSecondaryButton(
                                key: const ValueKey('more-actions'),
                                onPressed: more.isEmpty ? null : open,
                                icon: Icons.more_horiz_rounded,
                                label: S.altro,
                              ),
                      );
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Glass style: the buttons speak the bottom bar's language. No outlines;
  /// the start button is the white puck of the active tab ("Scheda attiva").
  static Widget _barButtons(BuildContext context, Widget child) {
    if (nothingStyle) return child;
    final g = AppState.I.glass;
    final puck = Palette.fg.withValues(
      alpha: g.native ? g.nActiveTab.clamp(0.12, 1.0) : 0.18,
    );
    final t = Theme.of(context);
    return Theme(
      data: t.copyWith(
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            side: BorderSide.none,
            foregroundColor: Palette.fg,
            backgroundColor: Colors.transparent,
          ),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: puck,
            foregroundColor: Palette.fg,
            disabledBackgroundColor: puck,
            disabledForegroundColor: Palette.fg.withValues(alpha: 0.85),
          ),
        ),
      ),
      child: child,
    );
  }
}

/// Many images at once (an icon pack, a big folder): pick the ones to add.
/// Returns null when cancelled.
Future<List<PackImage>?> pickImagesDialog(
  BuildContext context,
  List<PackImage> all,
) {
  final chosen = <String>{};
  var q = '';
  return showAppDialog<List<PackImage>>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final list = q.isEmpty
            ? all
            : all.where((i) => i.rel.toLowerCase().contains(q)).toList();
        final mq = MediaQuery.of(ctx);
        final avail =
            mq.size.height - mq.viewInsets.bottom - mq.padding.vertical - 220;
        final allShown =
            list.isNotEmpty && list.every((i) => chosen.contains(i.abs));
        return AppDialog(
          title: S.scegliIconeTitolo(all.length),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 24,
          ),
          content: SizedBox(
            width: 560,
            height: avail.clamp(200.0, 560.0),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: searchFieldDecoration(S.cercaIcone),
                        onChanged: (v) =>
                            setS(() => q = v.trim().toLowerCase()),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () => setS(
                        () => allShown
                            ? chosen.removeAll(list.map((i) => i.abs))
                            : chosen.addAll(list.map((i) => i.abs)),
                      ),
                      child: Text(allShown ? S.nessuna : S.selezionaTutte),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: GridView.builder(
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 88,
                          mainAxisExtent: 100,
                          crossAxisSpacing: 4,
                          mainAxisSpacing: 4,
                        ),
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final im = list[i];
                      final on = chosen.contains(im.abs);
                      return InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setS(
                          () => on ? chosen.remove(im.abs) : chosen.add(im.abs),
                        ),
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: on
                                  ? Palette.selection
                                  : Colors.transparent,
                              width: 2,
                            ),
                            color: on
                                ? Palette.selection.withValues(alpha: 0.14)
                                : null,
                          ),
                          child: Column(
                            children: [
                              SizedBox(
                                width: 60,
                                height: 60,
                                child: IconImage(path: im.abs),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                p.basenameWithoutExtension(im.rel),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 10),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(S.annulla),
            ),
            NPrimaryButton(
              expand: false,
              label: S.aggiungiN(chosen.length),
              onPressed: chosen.isEmpty
                  ? null
                  : () => Navigator.pop(
                      ctx,
                      all.where((i) => chosen.contains(i.abs)).toList(),
                    ),
            ),
          ],
        );
      },
    ),
  );
}
