import '../../app/design_tokens.dart';

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import '../../app/state.dart';
import '../../app/theme.dart';
import '../../l10n/strings.dart';
import '../../services/export_service.dart';
import '../../services/pack3_logic.dart';
import '../../services/pack_conflicts.dart';
import '../../widgets/import_sheet.dart';
import '../../services/pack_mapping_import.dart';
import '../../services/pack_quality.dart';
import '../../services/pack_suggest.dart';
import '../../services/platform_service.dart';
import '../../widgets/app_search.dart';
import 'pb_preview_toggle.dart';
import '../../widgets/common.dart';
import '../../widgets/feature_guide_sheet.dart';
import '../../widgets/n_components.dart';
import '../../widgets/empty_guide.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/menu_sheet.dart';
import '../../widgets/home_preview.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/hand_edit_note.dart';
import '../../widgets/pack_rows.dart';
import '../../workspace/style_sheet.dart';
import '../../workspace/studio_top_zone.dart';
import '../../workspace/workspace_controller.dart';
import '../studio_screen.dart';
import '../../workspace/workspace_view.dart';
import '../pack_screen.dart';
import 'pb_model.dart';
import 'pb_plate_sheet.dart';
import 'pb_controller.dart';
import 'pb_edit_page.dart';
import 'pb_cards.dart';
import '../../widgets/slim_progress_card.dart';

part 'pb_screen_sheets.dart';
part 'pb_screen_rows.dart';
part 'pb_screen_details.dart';
part 'pb_screen_select.dart';

class PackBuilderScreen extends StatefulWidget {
  const PackBuilderScreen({super.key});

  @override
  State<PackBuilderScreen> createState() => _PackBuilderScreenState();
}

class _PackBuilderScreenState extends State<PackBuilderScreen> {
  final c = PackBuilderController.I;

  /// From the coverage line: only the installed apps still without an icon.
  bool installedMissing = false;
  String _filter = 'all';
  String query = '';

  /// Selection mode (the former "Your apps" multi-select) and the picked row ids.
  bool selecting = false;
  final Set<String> picks = {};

  /// Pack style sheet: writes the pack mode and preset (see WorkspaceController.packSettings).
  late final WorkspaceController styleCtl = WorkspaceController(
    tag: 'icons',
    packSettings: true,
  );
  final _scroll = ScrollController();
  final _search = TextEditingController();

  /// The dark / light preview of the tiles, kept for the session. Null: it follows the theme.
  static bool? _previewDarkChoice;

  bool get previewDark =>
      _previewDarkChoice ?? Theme.of(context).brightness == Brightness.dark;

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    styleCtl.dispose();
    navSwapped.removeListener(_onNavSwap);
    if (selecting) navSwapped.value = false;
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    navSwapped.addListener(_onNavSwap);
    // the same import sheet as Studio: a pack's calendar icons are assigned by the read itself
    c.pickKindImpl = () => showImportSheet<String>(context, [
      ImportEntry(
        value: 'files',
        icon: Icons.folder_zip_outlined,
        title: S.importFiles,
        subtitle: S.ux3iIconsTabFilesSub,
      ),
      ImportEntry(
        value: 'folder',
        icon: Icons.folder_open_outlined,
        title: S.cartella,
        subtitle: S.ux3iFolderPackSub,
      ),
    ]);
    c.pickModeImpl =
        ({
          required icons,
          required calendarDays,
          required calendarApps,
          required clockApps,
        }) => showImportReview(
          context,
          icons: icons,
          calendarDays: calendarDays,
          calendarApps: calendarApps,
          clockApps: clockApps,
          placeOnlyOffered: false,
        );
    // the catalogue of installed apps is always shown (read once per run)
    if (Platform.isAndroid) {
      WidgetsBinding.instance.addPostFrameCallback((_) => c.loadCatalog());
    } else if (c.rows.isEmpty && c.originals.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => c.match());
    }
    // lazy and in the background: changed system icons are marked for review
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => c.checkChangedOriginals(),
    );
  }

  // the controller is shared by the whole app (Studio sends icons to it):
  // it is never disposed with the screen

  /// A titled block of cards in the Pack list: the same card grid for each section.
  List<Widget> section(
    String key,
    String title,
    List<PbRow> rows,
    IconData icon, {
    // the matched icons sit right under the search bar: no heading there
    bool header = true,
  }) {
    if (rows.isEmpty) return const [];
    return [
      if (header)
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(kPageGutter, 0, kPageGutter, 0),
          sliver: SliverToBoxAdapter(
            // selection mode: the action ticks or clears the whole section
            child: NSectionHeader(
              title,
              key: ValueKey(key),
              restoreKey: ValueKey('$key-select'),
              restoreLabel: selecting ? S.ux3uSelectSection : null,
              onRestore: selecting ? () => _pickSection(rows) : null,
            ),
          ),
        ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(kPageGutter, 0, kPageGutter, 0),
        sliver: SliverGrid.builder(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 130,
            mainAxisExtent: 124,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
          ),
          itemCount: rows.length,
          itemBuilder: (context, i) => _card(rows[i]),
        ),
      ),
    ];
  }

  /// Rebuilds through the State, for the extension parts (setState is protected).
  void rebuildScreen(VoidCallback fn) => setState(fn);

  Color _color(PbState s) => switch (s) {
    PbState.confident => context.tokens.ok,
    PbState.review => Palette.info,
    PbState.doubtful => context.tokens.warn,
    PbState.missing => context.tokens.danger,
    PbState.excluded => context.tokens.text3,
  };

  IconData _icon(PbState s) => switch (s) {
    PbState.confident => Icons.link_rounded,
    PbState.review => Icons.visibility_outlined,
    PbState.doubtful => Icons.help_outline_rounded,
    PbState.missing => Icons.hide_image_outlined,
    PbState.excluded => Icons.block_rounded,
  };

  String _label(PbState s) => switch (s) {
    PbState.confident => S.pbSicura,
    PbState.review => S.pbDaVerificare,
    PbState.doubtful => S.pbDubbia,
    PbState.missing => S.pbMancante,
    PbState.excluded => S.pbEsclusa,
  };

  /// Adds the installed apps; says once how many icons were generated and
  /// opens the first one to check.
  Future<void> _addApps() async {
    await _run(c.addInstalledApps);
    final n = c.takeFreshNotice();
    if (n == 0 || !mounted) return;
    showMsg(
      context,
      S.ux1bGenBanner(n),
      actionLabel: S.ux1bReviewStart,
      onAction: () {
        final first = c.rows.where((r) => r.original.isFresh).firstOrNull;
        if (first != null) _details(first);
      },
    );
  }

  Future<void> _run(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final q = query.toLowerCase();
        final review = <PbRow>[],
            doubtful = <PbRow>[],
            confident = <PbRow>[],
            missing = <PbRow>[],
            excluded = <PbRow>[];
        for (final r in c.rows) {
          final st = r.state;
          if (installedMissing && !(c.isInstalled(r) && st == PbState.missing))
            continue;
          if (q.isNotEmpty &&
              !r.original.title.toLowerCase().contains(q) &&
              !r.original.package.toLowerCase().contains(q))
            continue;
          switch (st) {
            case PbState.review:
              review.add(r);
            case PbState.doubtful:
              doubtful.add(r);
            case PbState.confident:
              confident.add(r);
            case PbState.missing:
              missing.add(r);
            case PbState.excluded:
              excluded.add(r);
          }
        }
        // Matched: the rows to check come first, each with its own marker
        final matched = [...review, ...doubtful, ...confident];
        // what the selection bar's select-all covers: every row on screen
        final shown = [...matched, ...missing, ...excluded];
        // progress is a slim card in the column, above the first card (nothing
        // overlaps it); it leaves three seconds after the work is done
        final status = c.status == null
            ? null
            : SlimProgressCard(
                line: c.status!,
                value: c.progress,
                done: !c.busy,
                onCancel: c.busy ? c.cancelGeneration : null,
                onDismiss: c.hideStatus,
              );
        final t = context.tokens;
        final reviewAll = [...review, ...doubtful];
        final List<PbRow> visibleRows = switch (_filter) {
          'review' => reviewAll,
          'missing' => missing,
          'matched' => confident,
          'excluded' => excluded,
          _ => [...reviewAll, ...confident, ...missing],
        };
        final packTitle = AppState.I.export.packNameOr('N-Studio Pack');
        final totalCount = c.coverTotal > 0 ? c.coverTotal : c.rows.length;
        final doneCount = c.coverTotal > 0 ? c.coverDone : matched.length;
        final ratio = totalCount == 0
            ? 0.0
            : (doneCount / totalCount).clamp(0.0, 1.0);
        final ownPackOrig = c.originals
            .where((o) => o.package.startsWith('com.iconformatter'))
            .firstOrNull;
        final Widget packThumb =
            (c.packIconPath != null && File(c.packIconPath!).existsSync())
            ? ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.md),
                child: Image.file(
                  File(c.packIconPath!),
                  width: 44,
                  height: 44,
                  fit: BoxFit.cover,
                ),
              )
            : (ownPackOrig != null
                  ? ownPackOrig.image(size: 44)
                  : Icon(
                      Icons.apps_rounded,
                      size: 26,
                      color: t.accentRed,
                    ));

        Widget headerBtn(
          IconData icon, {
          Key? key,
          String? tooltip,
          VoidCallback? onPressed,
          bool active = false,
        }) => Material(
          key: key,
          color: active ? t.accentRed.withValues(alpha: 0.16) : t.control,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onPressed,
            child: Tooltip(
              message: tooltip ?? '',
              child: SizedBox(
                width: 40,
                height: 40,
                child: Icon(
                  icon,
                  size: 19,
                  color: onPressed == null
                      ? t.text3
                      : (active ? t.accentRed : t.text),
                ),
              ),
            ),
          ),
        );

        Widget filterChip(String id, String label) {
          final active = _filter == id;
          return Material(
            key: ValueKey('pb-filter-$id'),
            color: active ? t.on : t.card,
            borderRadius: BorderRadius.circular(999),
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () => setState(() => _filter = id),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.md,
                  vertical: AppSpace.sm,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: active
                        ? t.on
                        : t.text3.withValues(alpha: 0.14),
                  ),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w600,
                    color: active ? t.onOn : t.text2,
                  ),
                ),
              ),
            ),
          );
        }

        Future<void> showImportMenu() => showAppSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (sctx) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.xl,
                0,
                AppSpace.xl,
                AppSpace.lg,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    S.pbPasso1,
                    textAlign: TextAlign.center,
                    style: UiText.sheetTitle(context),
                  ),
                  const SizedBox(height: AppSpace.md),
                  NGroupedCard(
                    children: [
                      if (Platform.isAndroid)
                        PackRow(
                          icon: Icons.refresh_rounded,
                          title: S.pbAggiornaCatalogo,
                          onTap: c.busy
                              ? null
                              : () {
                                  Navigator.pop(sctx);
                                  _addApps();
                                },
                        ),
                      PackRow(
                        icon: Icons.file_open_outlined,
                        title: Platform.isAndroid ? S.pbDaFile : S.pbOriginali,
                        onTap: c.busy
                            ? null
                            : () {
                                Navigator.pop(sctx);
                                _run(() => c.addSource(original: true));
                              },
                      ),
                      PackRow(
                        key: const ValueKey('pb-import-custom'),
                        icon: Icons.add_photo_alternate_outlined,
                        title: 'Icone custom',
                        onTap: c.busy
                            ? null
                            : () {
                                Navigator.pop(sctx);
                                _run(() => c.addSource(original: false));
                              },
                      ),
                      if (c.originals.any((o) => !o.id.startsWith('app:')))
                        PackRow(
                          icon: Icons.clear_all,
                          title: S.svuota,
                          onTap: c.busy
                              ? null
                              : () async {
                                  Navigator.pop(sctx);
                                  if (await confirm(
                                    context,
                                    S.svuotareLista,
                                    S.fileOriginaliNonVengonoToccati,
                                    ok: S.svuota,
                                    destructive: true,
                                  )) {
                                    _run(c.clearFileOriginals);
                                  }
                                },
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.md),
                  NSecondaryButton(
                    label: S.annulla,
                    expand: true,
                    onPressed: () => Navigator.pop(sctx),
                  ),
                ],
              ),
            ),
          ),
        );

        // one scroll view, the grid is lazy (only visible cards are built)
        final page = CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                kPageGutter,
                AppSpace.md,
                kPageGutter,
                0,
              ),
              sliver: SliverList.list(
                children: [
                  Row(
                    children: [
                      headerBtn(
                        Icons.add_rounded,
                        key: const ValueKey('pb-header-import'),
                        tooltip: S.pbPasso1,
                        onPressed: c.busy ? null : showImportMenu,
                      ),
                      const SizedBox(width: AppSpace.xs),
                      Builder(
                        builder: (bctx) => headerBtn(
                          Icons.more_horiz_rounded,
                          key: const ValueKey('pb-altro'),
                          tooltip: S.altro,
                          onPressed: () => _moreSheet(anchorOf(bctx)),
                        ),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            Text(
                              S.pbTitolo,
                              textAlign: TextAlign.center,
                              style: UiText.largeTitle(
                                nothing: true,
                                dotMatrix: AppState.I.appearance.dotMatrix,
                                color: t.text,
                              ).copyWith(fontSize: 26, height: 1.05),
                            ),
                            Text(
                              packTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: AppType.label,
                                color: t.text2,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (Platform.isAndroid && c.rows.isNotEmpty) ...[
                        headerBtn(
                          selecting ? Icons.close_rounded : Icons.checklist_rounded,
                          key: const ValueKey('pb-select'),
                          tooltip: selecting ? S.ux3uDone : S.ux3uSelect,
                          active: selecting,
                          onPressed: () =>
                              selecting ? _endSelect() : _beginSelect(),
                        ),
                        const SizedBox(width: AppSpace.xs),
                      ] else
                        const SizedBox(width: 40),
                      headerBtn(
                        Icons.help_outline_rounded,
                        key: const ValueKey('pb-header-guide'),
                        tooltip: 'Guida',
                        onPressed: () => showFeatureGuideSheet(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.md),
                  if (status != null) ...[
                    status,
                    const SizedBox(height: AppSpace.md),
                  ],
                  Container(
                    key: const ValueKey('pb-summary-card'),
                    padding: const EdgeInsets.all(AppSpace.lg),
                    decoration: BoxDecoration(
                      color: t.card,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                      border: Border.all(
                        color: t.text3.withValues(alpha: 0.14),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              padding: const EdgeInsets.all(4),
                              decoration: BoxDecoration(
                                color: t.control,
                                borderRadius: BorderRadius.circular(AppRadius.md),
                              ),
                              child: Center(child: packThumb),
                            ),
                            const SizedBox(width: AppSpace.md),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    packTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: AppType.bodyLarge,
                                      fontWeight: FontWeight.w700,
                                      color: t.text,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Row(
                                    children: [
                                      Container(
                                        width: 7,
                                        height: 7,
                                        decoration: BoxDecoration(
                                          color: t.ok,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Flexible(
                                        child: Text(
                                          '$doneCount / $totalCount ${S.pbSicura.toLowerCase()}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: AppType.label,
                                            color: t.text2,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            headerBtn(
                              Icons.smartphone_rounded,
                              key: const ValueKey('pb-home-preview'),
                              tooltip: S.anteprimaHome,
                              onPressed: c.busy ||
                                      !c.rows.any(
                                        (r) =>
                                            !r.excluded &&
                                            c.generatedById(r.generatedId) !=
                                                null,
                                      )
                                  ? null
                                  : _homePreview,
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpace.md),
                        Row(
                          children: [
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: ratio,
                                  minHeight: 5,
                                  backgroundColor: t.control,
                                  color: t.ok,
                                ),
                              ),
                            ),
                            const SizedBox(width: AppSpace.md),
                            Text(
                              '${missing.length} ${S.pbMancante.toLowerCase()}',
                              style: TextStyle(
                                fontSize: AppType.caption,
                                fontWeight: FontWeight.w600,
                                color: t.warn,
                              ),
                            ),
                          ],
                        ),
                        if (c.busy && c.status != null) ...[
                          const SizedBox(height: AppSpace.md),
                          LinearProgressIndicator(
                            value: c.progress,
                            minHeight: 5,
                          ),
                          const SizedBox(height: AppSpace.xs),
                          Text(
                            c.status!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppType.caption,
                              color: t.text2,
                            ),
                          ),
                        ],
                        const SizedBox(height: AppSpace.md),
                        Row(
                          children: [
                            if (Platform.isAndroid) ...[
                              Expanded(
                                child: NPrimaryButton(
                                  key: const ValueKey('pb-apply-shizuku'),
                                  icon: Icons.bolt_rounded,
                                  label: S.dpApplica,
                                  compact: true,
                                  onPressed: c.busy ||
                                          !c.rows.any(
                                            (r) =>
                                                !r.excluded &&
                                                r.generatedId != null,
                                          )
                                      ? null
                                      : () => _run(() async {
                                          final msg = await c.applyOnDevice(
                                            confirmReplace: () => confirm(
                                              context,
                                              S.dpSostituireTitolo,
                                              S.dpSostituireTesto,
                                              ok: S.dpSostituisci,
                                              destructive: true,
                                            ),
                                          );
                                          if (mounted && msg != null) {
                                            showMsg(context, msg);
                                          }
                                        }),
                                ),
                              ),
                              const SizedBox(width: AppSpace.sm),
                            ],
                            Expanded(
                              child: SizedBox(
                                height: NPrimaryButton.compactHeight,
                                child: NSecondaryButton(
                                  key: const ValueKey('pb-export'),
                                  icon: Icons.download_rounded,
                                  label: S.pbEsporta,
                                  expand: true,
                                  onPressed: c.busy ? null : _exportChoose,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  Row(
                    children: [
                      Expanded(
                        child: _CompactCardButton(
                          key: const ValueKey('pb-style-btn'),
                          icon: Icons.auto_awesome_outlined,
                          label: S.stile,
                          onTap: c.busy
                              ? null
                              : () => showStyleSheet(context, c: styleCtl),
                        ),
                      ),
                      const SizedBox(width: AppSpace.xs),
                      Expanded(
                        child: _CompactCardButton(
                          key: const ValueKey('pb-rematch'),
                          icon: Icons.sync_alt_rounded,
                          label: S.pbAbbina,
                          onTap: c.busy || c.originals.isEmpty
                              ? null
                              : () => _run(c.match),
                        ),
                      ),
                      const SizedBox(width: AppSpace.xs),
                      Expanded(
                        child: _CompactCardButton(
                          key: const ValueKey('pb-create-from-apps'),
                          icon: Icons.auto_fix_high_rounded,
                          label: 'Crea dalle app',
                          onTap: c.busy || c.originals.isEmpty
                              ? null
                              : () => _run(
                                  () => c.generateFromOriginals(
                                    dark: previewDark,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.xs),
                  Row(
                    children: [
                      Expanded(
                        child: _CompactCardButton(
                          key: const ValueKey('pb-change-bg-quick'),
                          icon: Icons.format_paint_outlined,
                          label: 'Opacità piatto',
                          onTap: c.busy
                              ? null
                              : () => showPlateSheet(context, c),
                        ),
                      ),
                      const SizedBox(width: AppSpace.xs),
                      Expanded(
                        child: _CompactCardButton(
                          key: const ValueKey('pb-sync-studio'),
                          icon: Icons.sync_rounded,
                          label: 'Applica ultime',
                          onTap: c.busy || c.rows.isEmpty
                              ? null
                              : () => _run(() async {
                                  final done = StudioScreen.controller.processed;
                                  if (done.isNotEmpty) {
                                    await c.addFromStudio(
                                      [
                                        for (final it in done)
                                          PbIcon(
                                            id: 'studio:${it.id}',
                                            label: it.displayName,
                                            package: it.package ?? '',
                                            activity: it.activity ?? '',
                                            file: '${it.name}.png',
                                            path: (it.darkOutputPath != null &&
                                                    File(it.darkOutputPath!)
                                                        .existsSync())
                                                ? it.darkOutputPath
                                                : it.outputPath,
                                            darkPath:
                                                (it.darkOutputPath != null &&
                                                        File(it.darkOutputPath!)
                                                            .existsSync())
                                                    ? it.darkOutputPath
                                                    : null,
                                            lightPath:
                                                (it.lightOutputPath != null &&
                                                        File(it.lightOutputPath!)
                                                            .existsSync())
                                                    ? it.lightOutputPath
                                                    : null,
                                            variant: (it.darkOutputPath != null &&
                                                    File(it.darkOutputPath!)
                                                        .existsSync())
                                                ? IconThemeVariant.dark
                                                : null,
                                            alphaForeground: it.alphaForeground,
                                            calendarDay: it.calendarDay ?? 0,
                                          ),
                                      ],
                                      plated: {
                                        for (final it in done)
                                          'studio:${it.id}',
                                      },
                                    );
                                  }
                                  await c.applyLatestStudioIcons();
                                }),
                        ),
                      ),
                      const SizedBox(width: AppSpace.xs),
                      Expanded(
                        child: _CompactCardButton(
                          key: const ValueKey('pb-clean-light-dark'),
                          icon: Icons.brightness_6_rounded,
                          label: 'Chiaro & Scuro',
                          active: c.lightDarkOn && c.lightDarkSupported,
                          onTap: c.lightDarkSupported && !c.busy
                              ? () => c.lightDarkOn = !c.lightDarkOn
                              : null,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.sm),
                  // empty Icons tab: the guide with the one primary action
                  if (c.rows.isEmpty && !c.busy)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpace.lg),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: EmptyGuide(
                            title: S.pbTitolo,
                            body: c.originals.isEmpty
                                ? S.pbVuoto
                                : S.pbPremiAbbina,
                            steps: [S.pbPasso1Catalogo, S.pbPasso2, S.pbAbbina],
                            // default preset on every app, rendered at once
                            primaryKey: const ValueKey('quick-start'),
                            primaryIcon: Icons.bolt_rounded,
                            primaryLabel: S.xtQuickStart,
                            onPrimary: () => _run(c.quickStart),
                            secondaryLabel: Platform.isAndroid
                                ? S.pbAggiornaCatalogo
                                : S.pbDaFile,
                            onSecondary: Platform.isAndroid
                                ? (c.busy ? null : _addApps)
                                : (c.busy
                                      ? null
                                      : () => _run(
                                          () => c.addSource(original: true),
                                        )),
                          ),
                        ),
                      ),
                    ),
                  // while the work runs the status line says what happens
                  if (c.rows.isEmpty && c.busy)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpace.xxl,
                      ),
                      child: Center(
                        child: Text(
                          c.originals.isEmpty ? S.pbVuoto : S.pbPremiAbbina,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: context.tokens.text2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // the search stays at the top while the cards scroll under it
            if (c.originals.isNotEmpty ||
                c.rows.isNotEmpty ||
                query.isNotEmpty) ...[
              SliverPersistentHeader(
                pinned: true,
                delegate: SolidSearchHeader(
                  color: context.tokens.page,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: kPageGutter,
                    ),
                    child: AppSearchField(
                      controller: _search,
                      hint: S.cercaNomeOPackage,
                      onChanged: (v) => setState(() => query = v),
                      onClear: () => setState(() => query = ''),
                    ),
                  ),
                ),
              ),
            ],
            if (c.rows.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  kPageGutter,
                  0,
                  kPageGutter,
                  AppSpace.md,
                ),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SingleChildScrollView(
                        key: const ValueKey('pb-filter-chips'),
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            filterChip(
                              'review',
                              'Da rivedere · ${reviewAll.length}',
                            ),
                            const SizedBox(width: AppSpace.xs),
                            filterChip(
                              'missing',
                              '${S.pbMancante} · ${missing.length}',
                            ),
                            const SizedBox(width: AppSpace.xs),
                            filterChip(
                              'matched',
                              '${S.pbSicura} · ${confident.length}',
                            ),
                            const SizedBox(width: AppSpace.xs),
                            filterChip('all', 'Tutte · ${c.rows.length}'),
                            if (excluded.isNotEmpty) ...[
                              const SizedBox(width: AppSpace.xs),
                              filterChip(
                                'excluded',
                                '${S.pbEsclusa} · ${excluded.length}',
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (matched.isNotEmpty) ...[
                        const SizedBox(height: AppSpace.sm),
                        PbPreviewToggle(
                          dark: previewDark,
                          onChanged: (v) =>
                              setState(() => _previewDarkChoice = v),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (visibleRows.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  kPageGutter,
                  0,
                  kPageGutter,
                  AppSpace.xl,
                ),
                sliver: SliverGrid.builder(
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisExtent: 176,
                    crossAxisSpacing: AppSpace.sm,
                    mainAxisSpacing: AppSpace.sm,
                  ),
                  itemCount: visibleRows.length,
                  itemBuilder: (context, i) => _card(visibleRows[i]),
                ),
              ),
            SliverPadding(
              // room under the last card for the selection bar
              padding: dockPadding(context),
              sliver: SliverList.list(
                children: [
                  if (Platform.isAndroid) LauncherApplyCard(builder: c),
                  if (c.rows.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(bottom: AppSpace.md),
                      padding: const EdgeInsets.all(AppSpace.md),
                      decoration: BoxDecoration(
                        color: t.card,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                        border: Border.all(
                          color: t.text3.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          NToggleTile(
                            key: const ValueKey('pb-clock-row'),
                            icon: Icons.schedule_rounded,
                            title: S.clockTitle,
                            subtitle: S.clockSub,
                            value: c.clockOn,
                            onChanged: c.busy ? null : (v) => c.clockOn = v,
                          ),
                          const SizedBox(height: AppSpace.sm),
                          NToggleTile(
                            key: const ValueKey('pb-lightdark-row'),
                            icon: Icons.brightness_6_rounded,
                            title: S.ldTitle,
                            subtitle: !c.lightDarkSupported
                                ? S.ldUnsupported
                                : c.lightDarkOn
                                ? S.ldOn
                                : S.ldOff,
                            value: c.lightDarkOn && c.lightDarkSupported,
                            onChanged: c.lightDarkSupported && !c.busy
                                ? (v) => c.lightDarkOn = v
                                : null,
                          ),
                        ],
                      ),
                    ),
                  if (Platform.isAndroid) AutoSyncCard(builder: c),
                ],
              ),
            ),
          ],
        );
        // jump to the top / bottom, right side, above the navigation bar
        // back leaves the selection first; the tab itself is left only from outside it
        return PopScope(
          canPop: !selecting,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && selecting) _endSelect();
          },
          child: Stack(
            children: [
              page,
              if (selecting && MediaQuery.viewInsetsOf(context).bottom == 0)
                _selectionBar(shown),
            ],
          ),
        );
      },
    );
  }

  static String _fmtDate(String iso) {
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
  }
}

class _CompactCardButton extends StatelessWidget {
  const _CompactCardButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
    this.trailingInfo,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;
  final VoidCallback? trailingInfo;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final fg = onTap == null ? t.text3 : (active ? t.accentRed : t.text);
    return Material(
      color: active ? t.accentRed.withValues(alpha: 0.14) : t.control,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active
                  ? t.accentRed.withValues(alpha: 0.45)
                  : t.fg.withValues(alpha: 0.08),
            ),
          ),
          child: Row(
            children: [
              Icon(icon, size: 17, color: fg),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ),
              if (trailingInfo != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: trailingInfo,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 4),
                    child: Icon(
                      Icons.info_outline_rounded,
                      size: 14,
                      color: t.text2,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
