part of 'pb_screen.dart';

extension _PbScreenSheets on _PackBuilderScreenState {
  /// "Apri un pack": the one installed on this phone, or an APK/ZIP file.
  Future<void> _openPack(Rect anchor) async {
    final installed = Platform.isAndroid
        ? await PlatformService.devicePackSource()
        : null;
    if (!mounted) return;
    final v = await showGlassMenu<String>(
      context,
      anchor: anchor,
      title: S.pbApriPack,
      items: [
        if (installed != null)
          GlassMenuItem(
            value: 'installed',
            label: S.pbPackInstallato,
            subtitle: S.pbPackInstallatoSub,
            icon: Icons.phone_android_rounded,
          ),
        GlassMenuItem(
          value: 'file',
          label: S.pbPackDaFile,
          subtitle: S.pbPackDaFileSub,
          icon: Icons.folder_zip_outlined,
        ),
        GlassMenuItem(
          value: 'mappings',
          label: S.pack3ImportaAbbinamenti,
          subtitle: S.pack3ImportaSub,
          icon: Icons.compare_arrows_rounded,
        ),
      ],
    );
    if (v == 'mappings') {
      await _importMappings();
      return;
    }
    String? path;
    if (v == 'installed') {
      path = installed;
    } else if (v == 'file') {
      final r = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['apk', 'zip'],
      );
      path = r?.files.single.path;
    }
    if (path == null) return;
    await c.openExistingPack(path);
  }

  /// "Home screen preview": the generated icons on a mock launcher.
  Future<void> _homePreview() async {
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => HomePreview(
        apps: [
          for (final r in c.rows)
            if (!r.excluded && c.generatedById(r.generatedId) != null)
              (c.nameOf(r), c.generatedById(r.generatedId)!.image(size: 56)),
        ],
        onApply: Platform.isAndroid
            ? () => _run(() async {
                final msg = await c.applyOnDevice(
                  confirmReplace: () => confirm(
                    context,
                    S.dpSostituireTitolo,
                    S.dpSostituireTesto,
                    ok: S.dpSostituisci,
                    destructive: true,
                  ),
                );
                if (mounted && msg != null) showMsg(context, msg);
              })
            : null,
      ),
    );
  }

  /// "Export preview": contact sheets of the icons, shared (Android).
  Future<void> _contactSheet() async {
    final files = await c.contactSheetFiles();
    if (!mounted) return;
    if (files.isEmpty) {
      showMsg(context, S.pack2AnteprimaVuota);
      return;
    }
    await ExportService.share(files, text: S.pack2AnteprimaTitolo);
  }

  /// Before/after with a draggable divider, from the details dialog.
  Future<void> _compare(PbRow r, PbIcon g) => showAppDialog<void>(
    context: context,
    builder: (ctx) => AppDialog(
      title: S.confrontoTitolo,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // the comparison needs a bounded height: the Stack fills it
          SizedBox(
            height: 240,
            child: BeforeAfter(
              before: r.original.image(size: 240),
              after: g.image(size: 240),
            ),
          ),
          const SizedBox(height: AppSpace.md),
          Text(
            S.confrontoSuggerimento,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppType.label, color: Palette.text3),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(S.chiudi)),
      ],
    ),
  );

  /// "Esporta": a ZIP of all the icons, or of the changed ones only (folders are not exported).
  Future<void> _exportChoose() async {
    final choice = await showAppSheet<bool>(
      context: context,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: AppSpace.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              minTileHeight: kRowMinHeight,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpace.xl,
              ),
              leading: const Icon(Icons.folder_zip_outlined),
              title: Text(S.pbEsportaZip),
              onTap: () => Navigator.pop(ctx, false),
            ),
            ListTile(
              minTileHeight: kRowMinHeight,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpace.xl,
              ),
              leading: const Icon(Icons.difference_outlined),
              title: Text(S.packEsportaModificate),
              subtitle: Text(
                c.hasExportBaseline
                    ? S.packEsportaModificateSub
                    : S.packEsportaPrimaSub,
                style: TextStyle(fontSize: AppType.label, color: Palette.text3),
              ),
              onTap: () => Navigator.pop(ctx, true),
            ),
          ],
        ),
      ),
    );
    if (choice != null) await _export(changed: choice);
  }

  Future<void> _export({bool changed = false}) async {
    try {
      final r = await c.export(onlyChanged: changed);
      if (mounted)
        showMsg(
          context,
          r?.message ??
              (changed ? S.packNessunaModificata : S.pbNienteDaEsportare),
        );
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  /// "Quality check": pixel checks, then the icons with problems.
  Future<void> _quality() async {
    final found = await c.scanQuality();
    if (!mounted) return;
    if (found.isEmpty) {
      showMsg(context, S.packQualitaOk);
      return;
    }
    final redo = [
      for (final f in found)
        if (c.hasSource(f.$1)) f.$1,
    ];
    await showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: AppSpace.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.xl,
                0,
                AppSpace.xl,
                AppSpace.sm,
              ),
              child: Text(
                S.packQualitaN(found.length),
                style: UiText.sheetTitle(context),
              ),
            ),
            for (final (r, probs) in found)
              ListTile(
                minTileHeight: kRowMinHeight,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.xl,
                ),
                leading: c.generatedById(r.generatedId)?.image(size: 44),
                title: Text(
                  c.nameOf(r),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [for (final prob in probs) _probChip(prob)],
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  _details(r);
                },
              ),
            if (redo.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.xl,
                  AppSpace.md,
                  AppSpace.xl,
                  0,
                ),
                child: NPrimaryButton(
                  icon: Icons.refresh_rounded,
                  label: S.packQualitaRielabora(redo.length),
                  onPressed: c.busy
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          _run(() => c.generateFromOriginals(only: redo));
                        },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _probChip(PbProblem prob) => ChipSurface(
    padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
    color: Palette.warn.withValues(alpha: 0.14),
    child: Text(
      _probLabel(prob),
      style: TextStyle(fontSize: AppType.label, color: Palette.warn),
    ),
  );

  String _probLabel(PbProblem prob) => switch (prob) {
    PbProblem.nearlyEmpty => S.packProbVuota,
    PbProblem.tooSmall => S.packProbPiccola,
    PbProblem.offCentre => S.packProbDecentrata,
    PbProblem.tooDark => S.packProbScura,
    PbProblem.lowContrast => S.pack2ProbContrasto,
  };

  /// Coverage of the installed apps as a compact pill "n/total · p%" in the
  /// first card's title row. A tap shows only the installed apps still without an icon.
  Widget _coverBadge() => InkWell(
    key: const ValueKey('pb-coverage'),
    borderRadius: BorderRadius.circular(AppRadius.md),
    onTap: () => rebuildScreen(() => installedMissing = !installedMissing),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: 4),
      decoration: BoxDecoration(
        color: installedMissing
            ? Palette.warn.withValues(alpha: 0.18)
            : Palette.fg.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Text(
        '${c.coverDone}/${c.coverTotal} · ${c.coverPercent}%',
        maxLines: 1,
        style: TextStyle(
          fontSize: AppType.label,
          fontWeight: FontWeight.w600,
          color: installedMissing ? Palette.warn : Palette.text,
        ),
      ),
    ),
  );

  /// "Pack log": what happened, copied as release notes.
  Future<void> _logSheet() async {
    await showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final log = AppState.I.packLog;
        return SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: AppSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.xl,
                  0,
                  AppSpace.xl,
                  AppSpace.sm,
                ),
                child: Text(S.packRegistro, style: UiText.sheetTitle(context)),
              ),
              if (log.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.xl,
                    AppSpace.sm,
                    AppSpace.xl,
                    AppSpace.lg,
                  ),
                  child: Text(
                    S.packRegistroVuoto,
                    style: TextStyle(color: Palette.text2),
                  ),
                ),
              for (final e in log)
                ListTile(
                  minTileHeight: kRowMinHeight,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.xl,
                  ),
                  title: Text(
                    '${e['text']}',
                    style: TextStyle(
                      fontSize: AppType.body,
                      color: Palette.text,
                    ),
                  ),
                  subtitle: Text(
                    _PackBuilderScreenState._fmtDate('${e['date']}'),
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: Palette.text3,
                    ),
                  ),
                ),
              if (log.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.xl,
                    AppSpace.md,
                    AppSpace.xl,
                    0,
                  ),
                  child: NSecondaryButton(
                    icon: Icons.copy_rounded,
                    label: S.packRegistroCopia,
                    onPressed: () async {
                      final text = [
                        for (final e in log)
                          '${_PackBuilderScreenState._fmtDate('${e['date']}')}  ${e['text']}',
                      ].join('\n');
                      await Clipboard.setData(ClipboardData(text: text));
                      if (mounted) showMsg(context, S.packRegistroCopiato);
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// "Pack salvati": named sets of corrections, loaded or deleted here.
  Future<void> _profilesSheet() async {
    await showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => ListenableBuilder(
        listenable: AppState.I,
        builder: (ctx, _) {
          final list = AppState.I.packProfiles;
          return SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: AppSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                ListTile(
                  minTileHeight: kRowMinHeight,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.xl,
                  ),
                  leading: const Icon(Icons.bookmark_add_outlined),
                  title: Text(S.packSalvaCome),
                  onTap: () {
                    Navigator.pop(ctx);
                    _saveProfile();
                  },
                ),
                if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.xl,
                      AppSpace.sm,
                      AppSpace.xl,
                      AppSpace.lg,
                    ),
                    child: Text(
                      S.packProfiliVuoto,
                      style: TextStyle(color: Palette.text2),
                    ),
                  ),
                for (final pr in list)
                  ListTile(
                    minTileHeight: kRowMinHeight,
                    contentPadding: const EdgeInsets.only(
                      left: AppSpace.xl,
                      right: AppSpace.sm,
                    ),
                    leading: const Icon(Icons.bookmark_outline),
                    title: Text(
                      '${pr['name']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      S.packProfiloN(
                        ((pr['corrections'] as Map?) ?? {}).length,
                        _PackBuilderScreenState._fmtDate('${pr['date']}'),
                      ),
                      style: TextStyle(
                        fontSize: AppType.label,
                        color: Palette.text3,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _loadProfile(pr);
                    },
                    trailing: IconButton(
                      tooltip: S.elimina,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: c.busy ? null : () => _deleteProfile(pr),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _saveProfile() async {
    final name = await askText(context, S.packSalvaCome);
    if (name == null || name.trim().isEmpty) return;
    c.saveProfile(name.trim());
    if (mounted) showMsg(context, S.packSalvato(name.trim()));
  }

  Future<void> _loadProfile(Map<String, dynamic> pr) async {
    final ok = await confirm(
      context,
      S.packCaricaConferma('${pr['name']}'),
      S.packCaricaCorpo,
      ok: S.packCarica,
    );
    if (!ok || !mounted) return;
    await _run(() => c.loadProfile(pr));
  }

  Future<void> _deleteProfile(Map<String, dynamic> pr) async {
    final name = '${pr['name']}';
    final ok = await confirm(
      context,
      S.packEliminaConferma(name),
      S.packEliminaCorpo,
      ok: S.elimina,
      destructive: true,
    );
    if (ok) c.deleteProfile(name);
  }

  /// "Altro": the tools used less often than the buttons of the page, in one
  /// sheet of rows grouped by section. The sheet closes, then the tool runs.
  Future<void> _moreSheet(Rect anchor) async {
    final busy = c.busy;
    // a row that cannot run says why: the pack is busy (subtitle) or empty
    final busyNote = busy ? S.studioAspettaPulizia : null;
    final canPreview =
        !busy &&
        c.rows.any(
          (r) => !r.excluded && c.generatedById(r.generatedId) != null,
        );
    await showMenuSheet<void>(
      context,
      title: S.altro,
      rows: (sheet) {
        void then(Future<void> Function() tool) {
          Navigator.pop(sheet);
          _run(tool);
        }
        return [
          MenuSection(S.altroSezVerifica),
          MenuRow(
            key: const ValueKey('pb-altro-quality'),
            icon: Icons.fact_check_outlined,
            title: S.packQualita,
            subtitle: busyNote ?? S.altroControlloSub,
            onTap: busy ? null : () => then(_quality),
          ),
          MenuRow(
            key: const ValueKey('pb-altro-conflicts'),
            icon: Icons.warning_amber_rounded,
            title: S.pack3Conflitti,
            subtitle: busyNote ?? S.pack3ConflittoCondiviso,
            onTap: busy ? null : () => then(_conflicts),
          ),
          MenuRow(
            key: const ValueKey('pb-altro-log'),
            icon: Icons.history_rounded,
            title: S.btnRegistro,
            subtitle: S.altroRegistroSub,
            onTap: () => then(_logSheet),
          ),
          MenuSection(S.pack),
          MenuRow(
            key: const ValueKey('pb-altro-profiles'),
            icon: Icons.bookmarks_outlined,
            title: S.packProfili,
            subtitle: busyNote ?? S.altroProfiliSub,
            onTap: busy ? null : () => then(_profilesSheet),
          ),
          MenuRow(
            key: const ValueKey('pb-altro-cleanup'),
            icon: Icons.cleaning_services_outlined,
            title: S.packCleanup,
            subtitle: S.altroPuliziaSub,
            onTap: () => then(_cleanup),
          ),
          MenuRow(
            key: const ValueKey('pb-altro-open'),
            icon: Icons.inventory_outlined,
            title: S.pbApriPack,
            subtitle: busyNote ?? S.altroApriSub,
            onTap: busy ? null : () => then(() => _openPack(anchor)),
          ),
          MenuRow(
            key: const ValueKey('pb-altro-import'),
            icon: Icons.collections_outlined,
            title: S.pbImportaGenerate,
            subtitle: busyNote ?? S.altroImportaSub,
            onTap: busy ? null : () => then(() => c.addSource(original: false)),
          ),
          MenuSection(S.altroSezEsporta),
          MenuRow(
            key: const ValueKey('pb-altro-plate'),
            icon: Icons.format_paint_outlined,
            title: S.ux1bChangeBg,
            subtitle: c.rows.isEmpty
                ? S.sfondoNientePack
                : (busyNote ?? S.ux1bPlateHint),
            onTap: busy || c.rows.isEmpty
                ? null
                : () => then(() => showPlateSheet(context, c)),
          ),
          MenuRow(
            key: const ValueKey('pb-altro-sheet'),
            icon: Icons.photo_library_outlined,
            title: S.pack2Anteprima,
            subtitle: canPreview
                ? S.altroAnteprimaSub
                : (busyNote ?? S.sfondoNientePack),
            onTap: canPreview ? () => then(_contactSheet) : null,
          ),
          if (Platform.isAndroid)
            MenuRow(
              key: const ValueKey('pb-altro-share'),
              icon: Icons.share_outlined,
              title: S.pbCondividiApk,
              subtitle: busyNote ?? S.altroCondividiSub,
              onTap: busy ? null : () => then(c.shareApk),
            ),
        ];
      },
    );
  }

  /// "Pulizia pack": the cleanup screen, pushed over the Pack tab.
  Future<void> _cleanup() async {
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ctx) => Scaffold(
          body: Backdrop(
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpace.xl,
                      AppSpace.md,
                      AppSpace.xl,
                      0,
                    ),
                    child: LargeHeader(
                      S.packCleanup,
                      onBack: () => Navigator.of(ctx).pop(),
                    ),
                  ),
                  Expanded(child: PackScreen(onOpenBases: () {})),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
