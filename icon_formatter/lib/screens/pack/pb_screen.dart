import '../../app/design_tokens.dart';

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import '../../app/state.dart';
import '../../app/storage.dart';
import '../../app/theme.dart';
import '../../l10n/strings.dart';
import '../../services/export_service.dart';
import '../../services/foreground_store.dart';
import '../../services/icon_theme_engine.dart';
import '../../services/pack_conflicts.dart';
import '../../widgets/import_sheet.dart';
import '../../services/pack_mapping_import.dart';
import '../../services/pack_quality.dart';
import '../../services/platform_service.dart';
import '../../widgets/app_search.dart';
import 'pb_preview_toggle.dart';
import '../../widgets/common.dart';
import '../../widgets/n_components.dart';
import '../../widgets/empty_guide.dart';
import '../../widgets/glass_menu.dart';
import '../../widgets/menu_sheet.dart';
import '../../widgets/home_preview.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/hand_edit_note.dart';
import '../../widgets/nip_dialogs.dart';
import '../../widgets/pack_rows.dart';
import '../../workspace/style_sheet.dart';
import '../../workspace/studio_top_zone.dart';
import '../../workspace/workspace_controller.dart';
import '../settings_screen.dart' show projectOpenPick;
import '../studio_screen.dart';
import '../../workspace/workspace_view.dart';
import '../pack_screen.dart';
import 'pb_model.dart';
import 'pb_consistency_sheet.dart';
import 'pb_glyph_regen_sheet.dart';
import 'pb_plate_sheet.dart';
import 'pb_theme_sheet.dart';
import 'pb_controller.dart';
import 'pb_edit_page.dart';
import 'pb_cards.dart';
import '../../widgets/slim_progress_card.dart';

part 'pb_screen_sheets.dart';
part 'pb_screen_rows.dart';
part 'pb_screen_details.dart';
part 'pb_screen_select.dart';

/// Sub-action deep link into the Icons tab (e.g. 'autosync', 'consistency', 'review').
final ValueNotifier<String?> pbDeepLinkRequest = ValueNotifier<String?>(null);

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
  final _autoSyncKey = GlobalKey();

  /// The dark / light preview of the tiles, kept for the session. Null: it follows the theme.
  static bool? _previewDarkChoice;

  bool _sharedKeyActive = false;
  bool _sharedPackNewer = false;

  bool get previewDark {
    if (_previewDarkChoice != null) return _previewDarkChoice!;
    return switch (c.iconThemeMode) {
      IconPackThemeMode.dark => true,
      IconPackThemeMode.light => false,
      IconPackThemeMode.followSystem =>
        Theme.of(context).brightness == Brightness.dark,
    };
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    styleCtl.dispose();
    navSwapped.removeListener(_onNavSwap);
    pbDeepLinkRequest.removeListener(_consumeDeepLink);
    if (selecting) navSwapped.value = false;
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    navSwapped.addListener(_onNavSwap);
    pbDeepLinkRequest.addListener(_consumeDeepLink);
    WidgetsBinding.instance.addPostFrameCallback((_) => _consumeDeepLink());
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      c.checkChangedOriginals();
      c.maybeRunPeriodicConsistencyCheck();
      if (Platform.isAndroid) _checkSharedPackState();
    });
  }

  Future<void> _consumeDeepLink() async {
    final target = pbDeepLinkRequest.value;
    if (target == null || !mounted) return;
    pbDeepLinkRequest.value = null;
    switch (target) {
      case 'autosync':
        if (Platform.isAndroid) {
          unawaited(PlatformService.autoSyncClearNotification());
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final ctx = _autoSyncKey.currentContext;
          if (ctx != null) {
            Scrollable.ensureVisible(
              ctx,
              duration: AppMotion.medium,
              curve: Curves.easeOutCubic,
            );
          } else if (_scroll.hasClients) {
            _scroll.animateTo(
              _scroll.position.maxScrollExtent,
              duration: AppMotion.medium,
              curve: Curves.easeOutCubic,
            );
          }
        });
      case 'consistency':
        if (c.consistencyAnomalyCount > 0 || c.canUndoConsistency) {
          await _openConsistencyReview();
        } else {
          await _run(_consistency);
        }
      case 'review':
        setState(() => _filter = 'review');
        if (_scroll.hasClients) {
          _scroll.animateTo(
            0,
            duration: AppMotion.medium,
            curve: Curves.easeOutCubic,
          );
        }
    }
  }

  Future<void> _checkSharedPackState() async {
    try {
      final info = await PlatformService.devicePackInfo();
      final shared = await PlatformService.sharedPackFolderGet();
      if (!mounted) return;
      final hasNewer =
          shared != null &&
          shared['hasPack'] == true &&
          ((shared['packModifiedMs'] as num?)?.toInt() ?? 0) >
              AppState.I.lastSharedPackMs;
      setState(() {
        _sharedKeyActive = info['sharedKeyActive'] == true;
        _sharedPackNewer = hasNewer;
      });
    } catch (_) {}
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
          'contrast' => [
            for (final r in c.rows)
              if (!r.excluded &&
                  (c.contrastByKey[r.original.key] ?? 99) < 2.2)
                r,
          ],
          'inconsistent' => [
            for (final r in c.rows)
              if (!r.excluded && c.consistencyByKey.containsKey(r.original.key))
                r,
          ],
          _ => [...reviewAll, ...confident, ...missing],
        };
        final packTitle = AppState.I.export.packNameOr('N-Studio Pack');
        final totalCount = c.coverTotal > 0 ? c.coverTotal : c.rows.length;
        final doneCount = c.coverTotal > 0 ? c.coverDone : matched.length;

        final gutter = pageGutter(context);
        Widget headerBtn(
          IconData icon, {
          Key? key,
          String? tooltip,
          VoidCallback? onPressed,
          bool active = false,
        }) => Material(
          key: key,
          color: active ? t.accentRed.withValues(alpha: 0.16) : t.control,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: InkWell(
            borderRadius: BorderRadius.circular(AppRadius.sm),
            onTap: onPressed,
            child: Tooltip(
              message: tooltip ?? '',
              child: SizedBox(
                width: 40,
                height: 40,
                child: Icon(
                  icon,
                  size: 20,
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
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () => setState(() => _filter = id),
              child: Container(
                height: 32,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  color: active ? t.on : t.card,
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w600,
                    color: active ? t.onOn : t.text2,
                  ),
                ),
              ),
            ),
          );
        }

        Future<void> importFromStudio() async {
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
                            File(it.darkOutputPath!).existsSync())
                        ? it.darkOutputPath
                        : it.outputPath,
                    darkPath: (it.darkOutputPath != null &&
                            File(it.darkOutputPath!).existsSync())
                        ? it.darkOutputPath
                        : null,
                    lightPath: (it.lightOutputPath != null &&
                            File(it.lightOutputPath!).existsSync())
                        ? it.lightOutputPath
                        : null,
                    variant: (it.darkOutputPath != null &&
                            File(it.darkOutputPath!).existsSync())
                        ? IconThemeVariant.dark
                        : null,
                    alphaForeground: it.alphaForeground,
                    calendarDay: it.calendarDay ?? 0,
                  ),
              ],
              plated: {for (final it in done) 'studio:${it.id}'},
            );
          }
          await c.applyLatestStudioIcons();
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
                      PackRow(
                        key: const ValueKey('pb-create-from-apps'),
                        icon: Icons.auto_fix_high_rounded,
                        title: S.pbCreaDalleApp,
                        onTap: c.busy || c.originals.isEmpty
                            ? null
                            : () {
                                Navigator.pop(sctx);
                                _run(
                                  () => c.generateFromOriginals(
                                    dark: previewDark,
                                  ),
                                );
                              },
                      ),
                      PackRow(
                        key: const ValueKey('pb-sync-studio'),
                        icon: Icons.move_to_inbox_outlined,
                        title: S.pbImportaStudioBreve,
                        onTap: c.busy || c.rows.isEmpty
                            ? null
                            : () {
                                Navigator.pop(sctx);
                                _run(importFromStudio);
                              },
                      ),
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
                        title: S.pbIconeCustom,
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
        final hasVisibleFilters =
            _filter != 'all' ||
            reviewAll.isNotEmpty ||
            missing.isNotEmpty ||
            excluded.isNotEmpty ||
            c.lowContrastCount > 0;
        final activeThemeLabel = c.showOriginalsInGrid
            ? S.pbMostraOriginali
            : switch (c.iconThemeMode) {
                IconPackThemeMode.followSystem => S.pbTemaAutoBreve,
                IconPackThemeMode.dark => S.temaIconeScuro,
                IconPackThemeMode.light => S.temaIconeChiaro,
              };
        final activeThemeKey = c.showOriginalsInGrid
            ? 'orig'
            : switch (c.iconThemeMode) {
                IconPackThemeMode.followSystem => 'auto',
                IconPackThemeMode.dark => 'dark',
                IconPackThemeMode.light => 'light',
              };
        final canApplyPack =
            !c.busy &&
            c.rows.any((r) => !r.excluded && r.generatedId != null);

        Future<void> onSelectThemeSegment(String v) async {
          if (v == 'orig') {
            if (!c.showOriginalsInGrid) {
              c.toggleShowOriginalsInGrid();
            }
            return;
          }
          if (c.showOriginalsInGrid) {
            c.toggleShowOriginalsInGrid();
          }
          final mode = switch (v) {
            'dark' => IconPackThemeMode.dark,
            'light' => IconPackThemeMode.light,
            _ => IconPackThemeMode.followSystem,
          };
          final phoneDark = Theme.of(context).brightness == Brightness.dark;
          setState(
            () => _previewDarkChoice = v == 'auto' ? null : v == 'dark',
          );
          await c.setIconThemeMode(mode, phoneIsDark: phoneDark);
          if (!mounted) return;
          final staleCount = c.themePairsStaleCount;
          final needsBuild =
              c.themeEligibleCount > 0 &&
              (staleCount > 0 ||
                  c.themePairsCurrentCount < c.themeEligibleCount);
          if (needsBuild &&
              (mode == IconPackThemeMode.followSystem ||
                  mode == IconPackThemeMode.light)) {
            final applied = await showThemeCounterpartSheet(
              context,
              controller: c,
              forceRegenerate: staleCount > 0,
            );
            if (mounted && applied != null && applied > 0) {
              showMsg(context, S.temaIconeApplicateMsg(applied));
            }
          }
        }

        Widget secondaryPackBtn({
          Key? key,
          required IconData icon,
          required String label,
          required VoidCallback? onTap,
          int flex = 1,
        }) => Expanded(
          flex: flex,
          child: Material(
            key: key,
            color: t.control,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onTap,
              child: Container(
                height: 44,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      icon,
                      size: 18,
                      color: onTap == null ? t.text3 : t.text,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          label,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontFamily: 'Inter',
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: onTap == null ? t.text3 : t.text,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        Widget themeSegment(String id, String label) {
          final active = activeThemeKey == id;
          return Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              onTap: () => onSelectThemeSegment(id),
              child: Container(
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
                decoration: BoxDecoration(
                  color: active ? t.on : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontFamily: 'Inter',
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: active ? t.onOn : t.text2,
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        final page = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Sticky top section anchored above the scrolling icon grid (down to Auto/Dark/Light/Originals).
            Padding(
              padding: EdgeInsets.fromLTRB(gutter, AppSpace.sm, gutter, AppSpace.xs),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 1. Compact header: clean full title on left (KPI lives once inside pack card), overflow menu on right.
                  ConstrainedBox(
                    key: c.rows.isEmpty
                        ? const ValueKey('pb-summary-card')
                        : null,
                    constraints: const BoxConstraints(minHeight: 48),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          S.pbTitolo,
                          maxLines: 1,
                          softWrap: false,
                          textAlign: TextAlign.center,
                          style: AppState.I.appearance.dotMatrix
                              ? UiText.largeTitle(
                                  nothing: true,
                                  dotMatrix: true,
                                  color: t.text,
                                ).copyWith(
                                  fontSize: AppType.display,
                                  height: 1.15,
                                )
                              : UiText.screenTitle(context).copyWith(
                                  fontSize: AppType.display,
                                ),
                        ),
                      ],
                    ),
                  ),
                  // 2. Pack management surface: info + primary Applica, grouped secondary row.
                  if (c.rows.isNotEmpty) ...[
                    const SizedBox(height: AppSpace.sm),
                    Container(
                      key: const ValueKey('pb-summary-card'),
                      padding: const EdgeInsets.all(AppSpace.lg),
                      decoration: BoxDecoration(
                        color: t.card,
                        borderRadius: BorderRadius.circular(AppRadius.card),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      packTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontFamily: 'Inter',
                                        fontSize: AppType.body,
                                        fontWeight: FontWeight.w600,
                                        color: t.text,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _sharedKeyActive
                                          ? '$activeThemeLabel · $doneCount/$totalCount · ${S.pbChiaveCondivisa}'
                                          : '$activeThemeLabel · $doneCount/$totalCount',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: UiText.caption(context),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: AppSpace.sm),
                              Material(
                                key: ValueKey(
                                  Platform.isAndroid
                                      ? 'pb-apply-shizuku'
                                      : 'pb-export',
                                ),
                                color: canApplyPack ? t.accentRed : t.control,
                                borderRadius: BorderRadius.circular(
                                  AppRadius.md,
                                ),
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.md,
                                  ),
                                  onTap: !canApplyPack
                                      ? null
                                      : (Platform.isAndroid
                                            ? () => _run(() async {
                                                final msg = await c
                                                    .applyOnDevice(
                                                      confirmReplace: () =>
                                                          confirm(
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
                                              })
                                            : _exportChoose),
                                  child: Container(
                                    height: 48,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: AppSpace.lg,
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Platform.isAndroid
                                              ? Icons.bolt_outlined
                                              : Icons.download_outlined,
                                          size: 18,
                                          color: canApplyPack
                                              ? t.accentPaper
                                              : t.text3,
                                        ),
                                        const SizedBox(width: AppSpace.sm),
                                        Text(
                                          Platform.isAndroid
                                              ? S.pbApplicaBreve
                                              : S.pbEsporta,
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(
                                            fontFamily: 'Inter',
                                            fontSize: AppType.body,
                                            fontWeight: FontWeight.w600,
                                            fontVariations: const [
                                              FontVariation('wght', 650),
                                            ],
                                            color: canApplyPack
                                                ? t.accentPaper
                                                : t.text3,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpace.sm),
                          Row(
                            children: [
                              secondaryPackBtn(
                                key: const ValueKey('pb-header-import'),
                                icon: Icons.add_outlined,
                                label: S.ux3iImportBtn,
                                flex: 1,
                                onTap: c.busy ? null : showImportMenu,
                              ),
                              const SizedBox(width: AppSpace.sm),
                              secondaryPackBtn(
                                key: const ValueKey('pb-header-style'),
                                icon: Icons.auto_awesome_outlined,
                                label: S.stileApp,
                                flex: 1,
                                onTap: c.busy
                                    ? null
                                    : () => showStyleSheet(
                                        context,
                                        c: styleCtl,
                                      ),
                              ),
                              const SizedBox(width: AppSpace.sm),
                              Builder(
                                builder: (mctx) => secondaryPackBtn(
                                  key: const ValueKey('pb-header-more'),
                                  icon: Icons.more_horiz_rounded,
                                  label: S.altro,
                                  flex: 1,
                                  onTap: () => _moreSheet(anchorOf(mctx)),
                                ),
                              ),
                            ],
                          ),
                          // Divisore interno sottile tra azioni pack e selettore tema/ricerca.
                          if (matched.isNotEmpty) ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                vertical: AppSpace.sm,
                              ),
                              child: Divider(
                                height: 1,
                                color: t.fg.withValues(alpha: 0.08),
                              ),
                            ),
                            Container(
                              key: const ValueKey('pb-theme-card'),
                              height: 38,
                              padding: const EdgeInsets.all(3),
                              decoration: BoxDecoration(
                                color: t.control,
                                borderRadius: BorderRadius.circular(11),
                              ),
                              child: Row(
                                key: const ValueKey('pb-theme-mode-seg'),
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  themeSegment('auto', S.pbTemaAutoBreve),
                                  themeSegment('dark', S.temaIconeScuro),
                                  themeSegment('light', S.temaIconeChiaro),
                                  themeSegment('orig', S.pbMostraOriginali),
                                ],
                              ),
                            ),
                          ],
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpace.sm,
                            ),
                            child: Divider(
                              height: 1,
                              color: t.fg.withValues(alpha: 0.08),
                            ),
                          ),
                          // Barra di ricerca integrata SOTTO il selettore tema.
                          Container(
                            height: 44,
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpace.md,
                            ),
                            decoration: BoxDecoration(
                              color: t.control,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.search_outlined, size: 18, color: t.text2),
                                const SizedBox(width: AppSpace.sm),
                                Expanded(
                                  child: TextField(
                                    key: const ValueKey('pb-cmd-search'),
                                    controller: _search,
                                    onChanged: (v) => setState(() => query = v),
                                    style: TextStyle(
                                      fontSize: AppType.body,
                                      color: t.text,
                                    ),
                                    decoration: InputDecoration(
                                      hintText: S.androidIgnorateCerca,
                                      hintStyle: TextStyle(
                                        fontSize: AppType.body,
                                        color: t.text2,
                                      ),
                                      filled: false,
                                      isDense: true,
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      contentPadding: const EdgeInsets.symmetric(
                                        vertical: AppSpace.sm,
                                      ),
                                    ),
                                  ),
                                ),
                                if (query.isNotEmpty)
                                  InkWell(
                                    key: const ValueKey('pb-cmd-clear'),
                                    borderRadius: BorderRadius.circular(AppRadius.sm),
                                    onTap: () {
                                      _search.clear();
                                      setState(() => query = '');
                                    },
                                    child: SizedBox(
                                      width: 36,
                                      height: 36,
                                      child: Icon(
                                        Icons.close_outlined,
                                        size: 16,
                                        color: t.text2,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  // On Android, long processing runs use the system notification (ProcessingService.kt)
                  // instead of a persistent in-app banner blocking Icons.
                  if (status != null && !Platform.isAndroid) ...[
                    const SizedBox(height: AppSpace.sm),
                    status,
                  ],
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
            Expanded(
              child: Stack(
                children: [
                  CustomScrollView(
                    controller: _scroll,
                    slivers: [
            // Filters and priority banners above the compact 4-column grid.
            if (c.rows.isNotEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, AppSpace.xs, gutter, AppSpace.sm),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (hasVisibleFilters)
                        SizedBox(
                          height: 32,
                          child: SingleChildScrollView(
                            key: const ValueKey('pb-filter-chips'),
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                if (c.consistencyAnomalyCount > 0) ...[
                                  Material(
                                    key: const ValueKey(
                                      'pb-filter-consistency-open',
                                    ),
                                    color: t.accentRed.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.sm,
                                    ),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(
                                        AppRadius.sm,
                                      ),
                                      onTap: c.busy || c.consistencyScanning
                                          ? null
                                          : _openConsistencyReview,
                                      child: Container(
                                        height: 32,
                                        alignment: Alignment.center,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: AppSpace.md,
                                        ),
                                        child: Text(
                                          S.consChipFiltro(
                                            c.consistencyAnomalyCount,
                                          ),
                                          maxLines: 1,
                                          softWrap: false,
                                          style: TextStyle(
                                            fontFamily: 'Inter',
                                            fontSize: AppType.label,
                                            fontWeight: FontWeight.w600,
                                            color: t.accentRed,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: AppSpace.sm),
                                ],
                                if (reviewAll.isNotEmpty || _filter == 'review') ...[
                                  filterChip(
                                    'review',
                                    S.pbFiltroDaRivedere(reviewAll.length),
                                  ),
                                  const SizedBox(width: AppSpace.sm),
                                ],
                                if (missing.isNotEmpty || _filter == 'missing') ...[
                                  filterChip(
                                    'missing',
                                    '${S.pbMancante} · ${missing.length}',
                                  ),
                                  const SizedBox(width: AppSpace.sm),
                                ],
                                if (confident.isNotEmpty || _filter == 'matched') ...[
                                  filterChip(
                                    'matched',
                                    '${S.pbSicura} · ${confident.length}',
                                  ),
                                  const SizedBox(width: AppSpace.sm),
                                ],
                                filterChip('all', S.pbFiltroTutte(c.rows.length)),
                                if (c.lowContrastCount > 0 ||
                                    _filter == 'contrast') ...[
                                  const SizedBox(width: AppSpace.sm),
                                  filterChip(
                                    'contrast',
                                    S.pbFiltroDaControllare(c.lowContrastCount),
                                  ),
                                ],
                                if (excluded.isNotEmpty ||
                                    _filter == 'excluded') ...[
                                  const SizedBox(width: AppSpace.sm),
                                  filterChip(
                                    'excluded',
                                    '${S.pbEsclusa} · ${excluded.length}',
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      // Single priority banner slot above the grid so icons stay visible earlier.
                      if (_sharedPackNewer) ...[
                        const SizedBox(height: AppSpace.sm),
                        Container(
                          key: const ValueKey('pb-shared-pack-banner'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.md,
                            vertical: AppSpace.sm,
                          ),
                          decoration: BoxDecoration(
                            color: t.card,
                            borderRadius: BorderRadius.circular(AppRadius.card),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.sync_outlined,
                                size: 18,
                                color: t.accentRed,
                              ),
                              const SizedBox(width: AppSpace.sm),
                              Expanded(
                                child: Text(
                                  S.pbSharedPackTrovato,
                                  style: TextStyle(
                                    fontSize: AppType.label,
                                    color: t.text,
                                  ),
                                ),
                              ),
                              NSecondaryButton(
                                label: S.pbCarica,
                                onPressed: () async {
                                  await _loadSharedFolder();
                                  if (mounted) {
                                    setState(() => _sharedPackNewer = false);
                                  }
                                },
                              ),
                            ],
                          ),
                        ),
                      ] else if (c.lowContrastCount > 0) ...[
                        const SizedBox(height: AppSpace.sm),
                        Container(
                          key: const ValueKey('pb-low-contrast-banner'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.md,
                            vertical: AppSpace.sm,
                          ),
                          decoration: BoxDecoration(
                            color: t.card,
                            borderRadius: BorderRadius.circular(AppRadius.card),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.contrast_outlined,
                                size: 18,
                                color: t.accentRed,
                              ),
                              const SizedBox(width: AppSpace.sm),
                              Expanded(
                                child: Text(
                                  S.pbContrastoBassoN(c.lowContrastCount),
                                  style: TextStyle(
                                    fontSize: AppType.label,
                                    fontWeight: FontWeight.w600,
                                    color: t.text,
                                  ),
                                ),
                              ),
                              NSecondaryButton(
                                label: S.pbAutoSistema,
                                onPressed: c.busy
                                    ? null
                                    : () async {
                                        final fixed =
                                            await c.autoFixLowContrast();
                                        if (mounted && fixed > 0) {
                                          showMsg(
                                            context,
                                            S.pbContrastoCorrette(fixed),
                                          );
                                        }
                                      },
                              ),
                              const SizedBox(width: AppSpace.xs),
                              NSecondaryButton(
                                label: S.pbFiltraBreve,
                                onPressed: () =>
                                    setState(() => _filter = 'contrast'),
                              ),
                            ],
                          ),
                        ),
                      ],
                      if (matched.isNotEmpty &&
                          (c.canUndoThemeCounterparts ||
                              c.canUndoGlyphRegeneration)) ...[
                        const SizedBox(height: AppSpace.sm),
                        Wrap(
                          spacing: AppSpace.sm,
                          children: [
                            if (c.canUndoThemeCounterparts)
                              _CompactCardButton(
                                key: const ValueKey('pb-theme-undo'),
                                icon: Icons.undo_outlined,
                                label: S.annulla,
                                onTap: c.busy
                                    ? null
                                    : () async {
                                        final ok = await c
                                            .undoLastThemeCounterparts();
                                        if (mounted && ok) {
                                          showMsg(
                                            context,
                                            S.temaIconeAnnullaMsg,
                                          );
                                        }
                                      },
                              ),
                            if (c.canUndoGlyphRegeneration)
                              _CompactCardButton(
                                key: const ValueKey('pb-glyph-regen-undo'),
                                icon: Icons.undo_outlined,
                                label: S.annulla,
                                onTap: c.busy
                                    ? null
                                    : () async {
                                        final ok = await c
                                            .undoLastGlyphRegeneration();
                                        if (mounted && ok) {
                                          showMsg(
                                            context,
                                            S.glyphRegenAnnullaMsg,
                                          );
                                        }
                                      },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            if (visibleRows.isNotEmpty)
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.md),
                sliver: SliverGrid.builder(
                  // 4 compact columns on phones (>= 370dp), 3 only on very narrow 360dp devices
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount:
                        MediaQuery.sizeOf(context).width >= 370 ? 4 : 3,
                    mainAxisExtent: 108,
                    crossAxisSpacing: 6,
                    mainAxisSpacing: 6,
                  ),
                  itemCount: visibleRows.length,
                  itemBuilder: (context, i) => _card(visibleRows[i]),
                ),
              ),
            SliverPadding(
              // Real clearance for the floating NavPill without leaving an oversized empty void.
              padding: EdgeInsets.fromLTRB(
                gutter,
                0,
                gutter,
                MediaQuery.paddingOf(context).bottom +
                    NavMetrics.current.stackH +
                    AppSpace.xxl,
              ),
              sliver: SliverList.list(
                children: [
                  if (c.rows.isNotEmpty)
                    Container(
                      margin: const EdgeInsets.only(bottom: AppSpace.md),
                      padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
                      decoration: BoxDecoration(
                        color: t.card,
                        borderRadius: BorderRadius.circular(AppRadius.card),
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
                            wrap: true,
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
                            wrap: true,
                            value: c.lightDarkOn && c.lightDarkSupported,
                            onChanged: c.lightDarkSupported && !c.busy
                                ? (v) => c.lightDarkOn = v
                                : null,
                          ),
                        ],
                      ),
                    ),
                  if (Platform.isAndroid)
                    AutoSyncCard(key: _autoSyncKey, builder: c),
                ],
              ),
            ),
          ],
        ),
                  // Top vertical fade so scrolled icons melt smoothly underneath the sticky header.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 20,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              t.page,
                              t.page.withValues(alpha: 0.0),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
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
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final fg = onTap == null ? t.text3 : t.text;
    return Material(
      color: t.control,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: onTap,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
          child: Row(
            children: [
              Icon(icon, size: 18, color: fg),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: TextStyle(
                    fontFamily: 'Inter',
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w600,
                    color: fg,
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
