import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app/design_tokens.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/n_components.dart';
import '../widgets/secondary_dock.dart';

import 'package:flutter/services.dart' show Clipboard;

import '../app/state.dart';
import '../app/storage.dart';
import '../services/export_service.dart';
import '../services/folder_watch.dart';
import '../services/foreground_store.dart';
import '../services/haptics.dart';
import '../services/import_service.dart';
import '../services/installed_icons.dart';
import '../services/nip_project.dart';
import '../services/nip_service.dart' show NipException;
import '../services/pack_mapping_import.dart' show InstalledAppInfo;
import '../services/platform_service.dart';
import '../services/share_intake.dart';
import '../widgets/nip_dialogs.dart';
import '../widgets/power_tools_views.dart';
import 'settings_screen.dart' show projectOpenPick;
import '../widgets/common.dart';
import '../widgets/feature_guide_sheet.dart';
import '../widgets/empty_guide.dart';
import '../widgets/glass_menu.dart';
import '../widgets/import_sheet.dart';
import 'pack_builder_screen.dart';
import '../workspace/studio_clipboard.dart';
import '../workspace/workspace_controller.dart';
import '../workspace/workspace_view.dart';
import '../l10n/strings.dart';
import '../src/rust/api/engine.dart'
    show CalendarIconInfo, PackImage, SegMode;

/// Original Composition / Translucent / Custom Presets.
class StudioScreen extends StatefulWidget {
  /// One controller for the app's life: a rebuilt State (language change, a new
  /// route, a theme change) keeps the list instead of starting empty.
  static final WorkspaceController controller = WorkspaceController(
    tag: 'studio',
    mode: StudioMode.translucent,
  );

  const StudioScreen({
    super.key,
    required this.onOpenBases,
    this.onOpenPack,
    this.onOpenApps,
    this.onShow,
    this.tabShown,
  });

  final VoidCallback onOpenBases;

  /// Android: opens the installed-apps section (icons of the phone's apps).
  final VoidCallback? onOpenApps;

  /// Switches to the Pack tab (after "Manda al Pack").
  final VoidCallback? onOpenPack;

  /// Shows this tab (images shared to the app while another tab is open).
  final VoidCallback? onShow;

  /// True while this tab is shown; the folder watch runs only then.
  final ValueListenable<bool>? tabShown;

  @override
  State<StudioScreen> createState() => _StudioScreenState();
}

class _StudioScreenState extends State<StudioScreen>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  final c = StudioScreen.controller;
  static Future<void>? _loading;

  /// Starts Studio empty on launch (no auto-restored icons), while still
  /// wiring the input folder for newly imported items.
  static Future<void> _loadStudio() {
    return _loading ??= () async {
      if (!AppPaths.ready) return;
      StudioScreen.controller.inputDir = AppPaths.I.studioInputs;
      StudioScreen.controller.schedulePreview(immediate: true);
    }();
  }

  FolderWatch? _watch;
  String? _watchedDir;
  bool _tabShown = true;
  bool _appActive = true;
  bool _sendingToPack = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_StudioScreenState._loadStudio());
    _tabShown = widget.tabShown?.value ?? true;
    widget.tabShown?.addListener(_onTabShown);
    AppState.I.addListener(_syncWatch);
    AppState.I.projectItems = () => c.items;
    _syncWatch();
    // after the first frame: images shared to the app before it was opened
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeShared());
    // a .nip file opened while the app runs (singleTop: no resume is sent)
    listenOpenedProject(() {
      if (mounted) _takeShared();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // inactive (window unfocused, e.g. files saved in Explorer) keeps the watch
    _appActive =
        state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;
    _syncWatch();
    if (state == AppLifecycleState.resumed) _takeShared();
  }

  void _onTabShown() {
    _tabShown = widget.tabShown?.value ?? true;
    _syncWatch();
    // projects imported from Settings while the Studio was closed
    if (_tabShown) _takeShared();
  }

  /// Runs the folder watch only while this tab is shown and the app is active.
  void _syncWatch() {
    final dir = AppState.I.watchDir;
    if (dir == null || !_tabShown || !_appActive) {
      _watch?.stop();
      _watchedDir = null;
      return;
    }
    if (_watchedDir == dir && (_watch?.isRunning ?? false)) return;
    _watchedDir = dir;
    (_watch ??= FolderWatch()).start(dir, _onWatched);
  }

  void _onWatched(List<String> paths) {
    if (mounted) _import(() => ImportService.expand(paths));
  }

  /// Images sent to the app from the share sheet: shown here and imported.
  Future<void> _takeShared() async {
    // a .nip project opened from another app: merge or replace is asked first
    try {
      final opened = await takeOpenedProject();
      if (opened != null && mounted) await openProjectFlow(context, opened);
    } on NipException catch (e) {
      if (mounted) showMsg(context, nipErrorText(e), error: true);
    }
    // images of a project opened from Settings
    final projectImages = AppState.I.takePendingProjectImages();
    if (projectImages.isNotEmpty && mounted) {
      widget.onShow?.call();
      await _import(() => ImportService.expand(projectImages));
    }
    // PNGs made by the Gemini generator (Extra page)
    final generated = AppState.I.takePendingGeneratedImages();
    if (generated.isNotEmpty && mounted) {
      widget.onShow?.call();
      await _import(() => ImportService.expand(generated));
    }
    final paths = await takeSharedImages();
    if (paths.isEmpty || !mounted) return;
    widget.onShow?.call();
    await _import(() => ImportService.expand(paths));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.tabShown?.removeListener(_onTabShown);
    AppState.I.removeListener(_syncWatch);
    AppState.I.projectItems = null;
    _watch?.stop();
    // the shared controller outlives this State (see StudioScreen.controller)
    super.dispose();
  }

  Future<void> _import(
    Future<List<PackImage>> Function() f, {
    bool placeOnly = false,
  }) async {
    try {
      final imgs = await f();
      if (imgs.isEmpty || !mounted) return;
      await _addImages(imgs, placeOnly: placeOnly);
    } catch (e) {
      if (mounted) showErr(context, e, S.importazioneNonRiuscita);
    }
  }

  Future<void> _addImages(
    List<PackImage> all, {
    bool placeOnly = false,
    Map<String, InstalledAppInfo>? apps,
  }) async {
    var imgs = all;
    // an icon pack or a big folder: the user picks the icons wanted
    if (imgs.length > 24) {
      final picked = await pickImagesDialog(context, imgs);
      if (picked == null || picked.isEmpty || !mounted) return;
      imgs = picked;
    }
    final added = c.addPaths(imgs, placeOnly: placeOnly, apps: apps);
    // ready-made icons: size them in background so import returns immediately
    if (placeOnly && mounted && added.isNotEmpty) {
      unawaited(c.process(only: added));
    }
  }

  /// "Export": ZIP of the PNGs, or (Android) share the ZIP. Folders are not exported.
  Future<void> _chooseExport() async {
    final size = MediaQuery.sizeOf(context);
    final choice = await showGlassMenu<int>(
      context,
      anchor: Rect.fromCenter(
        center: Offset(size.width / 2, size.height - 90),
        width: 2,
        height: 2,
      ),
      title: S.ux1aEsporta,
      items: [
        GlassMenuItem(
          value: 1,
          label: S.esportaZip,
          icon: Icons.archive_outlined,
        ),
        if (Platform.isAndroid)
          GlassMenuItem(
            value: 2,
            label: S.condividi,
            icon: Icons.share_outlined,
          ),
      ],
    );
    switch (choice) {
      case 1:
        await _export();
      case 2:
        await _export(share: true);
    }
  }

  Future<void> _export({bool share = false}) async {
    if (c.batch.running) return;
    if (c.processed.length < c.active.length) {
      await c.process();
      if (c.batch.cancelled) return;
    }
    final done = c.processed;
    if (done.isEmpty) {
      if (mounted)
        showMsg(context, S.nessunaIconaElaborataEsportare, error: true);
      return;
    }
    try {
      final stage = await ExportService.stage({
        for (final i in done) i.name: i.outputPath!,
      });
      final name = S.iconformatter(
        c.mode.name,
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );
      if (share) {
        await ExportService.shareDirAsZip(stage, name);
        return;
      }
      final r = await ExportService.exportDir(stage, name: name, zip: true);
      if (r != null && mounted) await showExportDone(context, r);
    } catch (e) {
      if (mounted) showErr(context, e, S.esportazioneNonRiuscita);
    }
  }

  /// Sends the processed icons to the Pack builder (step 2).
  Future<void> _sendToPack({bool auto = false}) async {
    if (_sendingToPack) return;
    final done = c.processed;
    if (done.isEmpty) {
      if (!auto && mounted) {
        showMsg(context, S.nessunaIconaElaborataEsportare, error: true);
      }
      return;
    }
    setState(() => _sendingToPack = true);
    try {
      // the Pack gets the source (the stored cut-out, else the original), never the
      // plated output, so it plates each icon once with its own look
      final sources = [
        for (final it in done)
          packSourceFor(
            ForegroundStore.shared,
            // calendar days (and the ready-made PNGs of a pack) have no master of their own
            (it.calendarDay ?? 0) > 0 ? null : it.package ?? it.name,
            it.path,
            alphaForeground:
                it.alphaForeground ||
                it.segOverride?.mode == SegMode.keepAlpha,
            outputPath: it.outputPath,
          ),
      ];
      final useStudioOut = [
        for (var i = 0; i < done.length; i++) done[i].outputPath != null,
      ];
      final n = await PackBuilderController.I.addFromStudio(
        [
          for (var i = 0; i < done.length; i++)
            PbIcon(
              id: 'studio:${done[i].id}',
              label: done[i].displayName,
              package: done[i].package ?? '',
              activity: done[i].activity ?? '',
              file: '${done[i].name}.png',
              // ERRORE 1: mappa due file fisici distinti (${id}_dark.png e ${id}_light.png)
              // allo slot Scura e allo slot Chiara, senza mai sovrascrivere Scura con Light.
              path:
                  (done[i].darkOutputPath != null &&
                      File(done[i].darkOutputPath!).existsSync())
                  ? done[i].darkOutputPath
                  : (useStudioOut[i] ? done[i].outputPath : sources[i].path),
              darkPath:
                  (done[i].darkOutputPath != null &&
                      File(done[i].darkOutputPath!).existsSync())
                  ? done[i].darkOutputPath
                  : null,
              lightPath:
                  (done[i].lightOutputPath != null &&
                      File(done[i].lightOutputPath!).existsSync())
                  ? done[i].lightOutputPath
                  : null,
              variant:
                  (done[i].darkOutputPath != null &&
                      File(done[i].darkOutputPath!).existsSync())
                  ? IconThemeVariant.dark
                  : null,
              alphaForeground: sources[i].alphaForeground,
              calendarDay: done[i].calendarDay ?? 0,
            )..sourcePath = sources[i].path,
        ],
        // Le icone elaborate in Studio sono già finite: il Pack non le rielabora né ridimensiona.
        plated: {
          for (var i = 0; i < done.length; i++) 'studio:${done[i].id}',
        },
      );
      if (!mounted) return;
      showMsg(context, S.studioMandateAlPackProtette(n));
      if (!auto) widget.onOpenPack?.call();
    } finally {
      if (mounted) setState(() => _sendingToPack = false);
    }
  }

  Future<void> _process() async {
    await c.process();
    if (!c.batch.cancelled && AppState.I.autoSendToPack)
      await _sendToPack(auto: true);
  }

  /// "Incolla dagli appunti": image files or a copied bitmap on the clipboard.
  Future<void> _paste() async {
    final paths = await clipboardImagePaths();
    if (!mounted) return;
    if (paths.isEmpty) {
      showMsg(context, S.studioAppuntiVuoti, error: true);
      return;
    }
    await _import(() => ImportService.expand(paths));
  }

  /// Undo, redo and duplicates, as toolbar buttons (enabled state
  /// read on each rebuild). The phone has them in "Altro".
  List<Widget> _studioTools() => [
    ToolButton(
      key: const ValueKey('studio-guide'),
      icon: Icons.help_outline_rounded,
      label: '?',
      onTap: () => showFeatureGuideSheet(context),
    ),
    ToolButton(
      key: const ValueKey('studio-quick-review'),
      icon: Icons.style_outlined,
      label: 'Revisiona',
      onTap: c.visibleItems.isEmpty
          ? null
          : () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => QuickReviewPage(controller: c),
                ),
              ),
    ),
    ToolButton(
      key: const ValueKey('studio-undo'),
      icon: Icons.undo_rounded,
      label: S.btnAnnulla,
      onTap: c.canUndo
          ? () {
              Haptics.selection();
              c.undo();
            }
          : null,
    ),
    ToolButton(
      key: const ValueKey('studio-redo'),
      icon: Icons.redo_rounded,
      label: S.btnRipristina,
      onTap: c.canRedo
          ? () {
              Haptics.selection();
              c.redo();
            }
          : null,
    ),
    if (c.duplicateCount > 0)
      ToolButton(
        key: const ValueKey('studio-dup'),
        icon: Icons.content_copy_outlined,
        label: S.btnDuplicati,
        onTap: () => _excludeDuplicates(),
      ),
    // the plate of the processed icons, from their saved cut-outs
    ToolButton(
      key: const ValueKey('studio-recompose'),
      icon: Icons.format_paint_outlined,
      label: S.ux2bChangeBgTitle,
      onTap: c.canRecompose ? () => c.recomposeProcessed() : null,
    ),
  ];

  void _excludeDuplicates() {
    final n = c.excludeDuplicates();
    if (mounted) showMsg(context, S.studioDuplicatiEsclusi(n), warning: true);
  }

  /// The one import menu (centre button and "+"): files, folder, ZIP/APK
  /// and, on Android, the phone's apps. Glass pop-up.
  Future<void> _importMenu(Rect anchor) async {
    // hasStrings reads the clip's type only: Android's "pasted from your clipboard" notice fires on a read, not here
    final hasClip = await Clipboard.hasStrings();
    if (!mounted) return;
    final v = await showImportSheet<String>(context, [
      ImportEntry(
        value: 'files',
        icon: Icons.image_outlined,
        title: S.importFiles,
        subtitle: S.importFilesSub,
      ),
      ImportEntry(
        value: 'folder',
        icon: Icons.folder_open_outlined,
        title: S.importaCartella,
        subtitle: S.importaCartellaSub,
      ),
      if (Platform.isAndroid && widget.onOpenApps != null)
        ImportEntry(
          value: 'apps',
          icon: Icons.apps_rounded,
          title: S.usaAppDelTelefono,
          subtitle: S.usaAppDelTelefonoSub,
        ),
      if (hasClip)
        ImportEntry(
          value: 'paste',
          icon: Icons.content_paste_rounded,
          title: S.studioIncollaAppunti,
          subtitle: S.studioIncollaAppuntiSub,
        ),
    ]);
    switch (v) {
      case 'files':
        await _reviewImport(ImportService.pickPaths);
      case 'folder':
        final dir = await ImportService.pickFolder();
        if (dir != null) await _reviewImport(() async => [dir]);
      case 'paste':
        await _paste();
      case 'apps':
        widget.onOpenApps?.call();
    }
  }

  /// The guided import: shows an immediate loading indicator, reads the source
  /// in parallel, then opens the review sheet.
  Future<void> _reviewImport(Future<List<String>> Function() pick) async {
    var loaderOpen = false;
    try {
      final picked = await pick();
      if (picked.isEmpty || !mounted) return;
      final paths = await ImportService.readable(picked);
      if (!mounted) return;
      if (paths.isEmpty) {
        showMsg(context, S.ux3iUnsupportedFile, error: true);
        return;
      }
      final mayContainPack = paths.any((e) {
        final l = e.toLowerCase();
        return l.endsWith('.apk') ||
            l.endsWith('.zip') ||
            FileSystemEntity.isDirectorySync(e);
      });
      if (!mayContainPack) {
        c.addPaths([
          for (final f in paths)
            PackImage(
              rel: p.basename(f),
              abs: f,
              outputRel: p.basename(f),
              width: 0,
              height: 0,
            ),
        ]);
        return;
      }
      loaderOpen = true;
      unawaited(
        showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const PopScope(
            canPop: false,
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      );
      final results = await Future.wait<dynamic>([
        ImportService.expand(paths),
        if (mayContainPack)
          ImportService.calendarIn(paths)
        else
          Future.value(const <CalendarIconInfo>[]),
        if (mayContainPack)
          ImportService.clockIn(paths)
        else
          Future.value(const <String>[]),
        if (Platform.isAndroid && mayContainPack)
          PlatformService.listApps()
        else
          Future.value(const <InstalledApp>[]),
      ]);
      final imgs = results[0] as List<PackImage>;
      var days = results[1] as List<CalendarIconInfo>;
      var clocks = results[2] as List<String>;
      final installedApps = results[3] as List<InstalledApp>;
      if (Platform.isAndroid && days.isNotEmpty) {
        days = ImportService.installedCalendar(days, {
          for (final a in installedApps) a.package,
        });
      }
      if (Platform.isAndroid && clocks.isNotEmpty) {
        clocks = ImportService.installedClock(clocks, {
          for (final a in installedApps) a.package,
        });
      }
      final byDrawable = Platform.isAndroid && mayContainPack && imgs.isNotEmpty
          ? await ImportService.installedIconsIn(paths, [
              for (final a in installedApps)
                InstalledAppInfo(
                  package: a.package,
                  label: a.label,
                  activity: a.activity,
                ),
            ])
          : null;
      final matched = byDrawable == null
          ? null
          : installedImages(imgs, byDrawable);
      if (loaderOpen && mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        loaderOpen = false;
      }
      if (!mounted) return;
      if (imgs.isEmpty && days.isEmpty && clocks.isEmpty) {
        showMsg(context, S.ux3iNothingFound, error: true);
        return;
      }
      final apps = days.map((d) => d.package).toSet().length;
      final choice = await showImportReview(
        context,
        icons: imgs.length,
        calendarDays: days.length,
        calendarApps: apps,
        clockApps: clocks.map((k) => k.split('/').first).toSet().length,
        installedIcons: matched?.length,
      );
      if (choice == null || !mounted) return;
      final onlyInstalled = choice.installedOnly && matched != null;
      await applyImportChoice(
        choice,
        images: onlyInstalled ? matched : imgs,
        days: days,
        clocks: clocks.length,
        addImages: (i, {required placeOnly}) => _addImages(
          i,
          placeOnly: placeOnly,
          apps: onlyInstalled ? byDrawable : null,
        ),
        addCalendar: c.addCalendar,
        turnClockOn: () => PackBuilderController.I.clockOn = true,
      );
    } catch (e) {
      if (mounted) showErr(context, e, S.importazioneNonRiuscita);
    }
  }

  /// The one primary action, labelled by where the list stands: clean first,
  /// then send to the Pack. While cleaning it is a disabled count, and a tap
  /// says why; the progress card keeps its own Cancel.
  Widget _primaryAction({required bool compact}) => ListenableBuilder(
    listenable: c.batch,
    builder: (context, _) {
      final b = c.batch;
      if (b.running) {
        return GestureDetector(
          onTap: () => showMsg(context, S.studioAspettaPulizia),
          // no spinner glyph: its width would cut the progress label; the bar under it moves
          child: NPrimaryButton(
            key: const ValueKey('studio-cleaning'),
            compact: compact,
            onPressed: null,
            label: S.studioPuliziaProgresso(b.done, b.total),
          ),
        );
      }
      // some icons are not cleaned yet: that is the next step
      if (c.active.any((i) => i.result == null)) {
        return NPrimaryButton(
          key: const ValueKey('studio-start'),
          compact: compact,
          icon: Icons.auto_fix_high_rounded,
          label: S.studioPulisciTutte,
          onPressed: _process,
        );
      }
      // all cleaned: send them to the Pack
      final sendable = !_sendingToPack && c.items.any((i) => !i.excluded && i.outputPath != null);
      return NPrimaryButton(
        key: const ValueKey('send-to-pack'),
        compact: compact,
        icon: Icons.dashboard_customize_outlined,
        label: S.mandaAlPack,
        busy: _sendingToPack,
        onPressed: sendable ? _sendToPack : null,
      );
    },
  );

  /// Menu "..." di Studio ridotto alle 6 voci essenziali in italiano coerente.
  List<MoreAction> _moreActions() {
    final hasItems = c.items.isNotEmpty;
    final sel = c.selecting;
    final busy = c.batch.running;
    final busyReason = busy ? S.studioAspettaPulizia : null;
    final current = c.selected;
    final targetEdit = sel && c.selection.length == 1
        ? c.selectedItems.single
        : current;
    return [
      if (hasItems)
        MoreAction(
          sel ? Icons.filter_center_focus_rounded : Icons.select_all_rounded,
          sel ? S.studioSelectOnly : S.studioSelectAll,
          '',
          sel ? () => c.includeOnlySelected() : c.selectAll,
          badge: sel ? '${c.selection.length}' : '${c.items.length}',
        ),
      if (targetEdit != null)
        MoreAction(
          Icons.tune_rounded,
          S.studioEditSelected,
          targetEdit.displayName,
          busy ? null : () => WorkTile.menu(context, c, targetEdit),
          reason: busyReason,
        ),
      if (hasItems)
        MoreAction(
          Icons.apps_rounded,
          'Anteprima Home',
          '',
          () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => HomePreviewSheet(items: c.items),
            ),
          ),
        ),
      MoreAction(
        Icons.inventory_2_outlined,
        S.nipSheetTitolo,
        '',
        () => _showNipMenu(hasItems),
      ),
      if (hasItems)
        MoreAction(
          Icons.archive_outlined,
          S.studioExportZip,
          '',
          busy ? null : () => _export(),
          reason: busyReason,
        ),
      if (hasItems)
        MoreAction(
          Icons.delete_outline_rounded,
          S.studioClearList,
          '',
          _clearAll,
          destructive: true,
        ),
    ];
  }

  Future<void> _showNipMenu(bool hasItems) => showNipProjectSheet(
    context,
    onSaveStudio: hasItems ? () => saveProjectFlow(context) : null,
    onOpenProject: () => projectOpenPick(context),
  );

  Future<void> _clearAll() async {
    if (c.items.isNotEmpty &&
        await confirm(
          context,
          S.ux1aSvuotaTitolo,
          S.ux1aSvuotaCorpo(c.items.length),
          ok: S.svuota,
          destructive: true,
        )) {
      c.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // the Nothing style never reads Theme below: depend on it so a light/dark switch rebuilds the cards
    Theme.of(context);
    final toolbar = [
      Builder(
        builder: (bctx) => ToolButton(
          icon: Icons.add_rounded,
          label: S.aggiungi,
          onTap: () => _importMenu(anchorOf(bctx)),
        ),
      ),
      ToolButton(
        icon: Icons.clear_all,
        label: S.svuota,
        onTap: () async {
          if (c.items.isNotEmpty &&
              await confirm(
                context,
                S.svuotareLista,
                S.fileOriginaliNonVengonoToccati,
                ok: S.svuota,
                destructive: true,
              ))
            c.clear();
        },
      ),
    ];
    // empty Studio: one obvious primary action, the steps underneath
    final empty = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Builder(
        builder: (bctx) => EmptyGuide(
          title: S.studioVuotoTitolo,
          body: S.studioVuotoNota,
          steps: [
            S.studioPasso1Breve,
            S.studioPasso2Breve,
            S.studioPasso3Breve,
          ],
          primaryKey: const ValueKey('studio-import'),
          primaryLabel: S.importaIcone,
          onPrimary: () => _importMenu(anchorOf(bctx)),
          // the same Apps source as the import sheet's "Apps" entry
          secondaryKey: const ValueKey('studio-use-my-apps'),
          secondaryLabel: Platform.isAndroid && widget.onOpenApps != null
              ? S.studioUsaMieApp
              : null,
          onSecondary: widget.onOpenApps,
        ),
      ),
    );
    final Widget view = ListenableBuilder(
      listenable: c,
      builder: (context, _) => Stack(
        children: [
          WorkspaceView(
            c: c,
            title: S.studio,
            // nothing to act on yet: only the empty-state action is shown
            toolbar: c.items.isEmpty ? const [] : [...toolbar, ..._studioTools()],
            // actions live in the shared 3-pill SecondaryDock below
            bottomActions: const [],
            onAdd: _importMenu,
            primaryAction: null,
            // grouped by purpose, see _moreActions
            moreActions: _moreActions(),
            emptyHint: empty,
            onOpenBases: widget.onOpenBases,
          ),
          if (c.items.isNotEmpty)
            Positioned(
              left: AppSpace.lg,
              right: AppSpace.lg,
              bottom: secondaryDockBottom(context),
              child: ListenableBuilder(
                listenable: c.batch,
                builder: (context, _) {
                  final b = c.batch;
                  final needsClean = c.active.any((i) => i.result == null);
                  final sendable = !_sendingToPack &&
                      c.items.any((i) => !i.excluded && i.outputPath != null);
                  final Key centerKey;
                  final IconData? centerIcon;
                  final String centerLabel;
                  final VoidCallback? onCenterTap;
                  final bool centerActive;
                  final bool centerBusy;
                  if (b.running) {
                    centerKey = const ValueKey('studio-cleaning');
                    centerIcon = Icons.auto_fix_high_rounded;
                    centerLabel = S.studioPuliziaProgresso(b.done, b.total);
                    onCenterTap = () => showMsg(context, S.studioAspettaPulizia);
                    centerActive = true;
                    centerBusy = true;
                  } else if (needsClean) {
                    centerKey = const ValueKey('studio-start');
                    centerIcon = Icons.auto_fix_high_rounded;
                    centerLabel = S.studioPulisciTutte;
                    onCenterTap = _process;
                    centerActive = true;
                    centerBusy = false;
                  } else {
                    centerKey = const ValueKey('send-to-pack');
                    centerIcon = Icons.dashboard_customize_outlined;
                    centerLabel = S.mandaAlPack;
                    onCenterTap = sendable ? _sendToPack : null;
                    centerActive = sendable;
                    centerBusy = _sendingToPack;
                  }
                  return Builder(
                    builder: (dctx) => SecondaryDock(
                      leadingIcon: Icons.add_rounded,
                      leadingTooltip: S.aggiungi,
                      onLeadingTap: () => _importMenu(anchorOf(dctx)),
                      centerKey: centerKey,
                      centerIcon: centerIcon,
                      centerLabel: centerLabel,
                      centerActive: centerActive,
                      centerBusy: centerBusy,
                      onCenterTap: onCenterTap,
                      moreTooltip: S.altreAzioni,
                      onMoreTap: () => showMenuSheet<void>(
                        context,
                        title: S.studio,
                        rows: (sheet) => [
                          MenuRow(
                            key: const ValueKey('studio-export'),
                            icon: Icons.file_download_outlined,
                            title: S.ux1aEsporta,
                            onTap: c.items.isEmpty
                                ? null
                                : () {
                                    Navigator.of(sheet).pop();
                                    _chooseExport();
                                  },
                          ),
                          MenuRow(
                            icon: Icons.clear_all_rounded,
                            title: S.svuota,
                            destructive: true,
                            onTap: () async {
                              Navigator.of(sheet).pop();
                              if (c.items.isNotEmpty &&
                                  await confirm(
                                    context,
                                    S.svuotareLista,
                                    S.fileOriginaliNonVengonoToccati,
                                    ok: S.svuota,
                                    destructive: true,
                                  )) {
                                c.clear();
                              }
                            },
                          ),
                          for (final act in _moreActions())
                            if (!act.isSection)
                              MenuRow(
                                icon: act.icon ?? Icons.more_horiz_rounded,
                                title: act.label,
                                destructive: act.destructive,
                                onTap: act.onTap == null
                                    ? null
                                    : () {
                                        Navigator.of(sheet).pop();
                                        act.onTap!();
                                      },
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
    );
    return view;
  }
}
