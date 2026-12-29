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
              (
                c.nameOf(r),
                c.previewVariantPath(r, dark: true) != null
                    ? IconImage(path: c.previewVariantPath(r, dark: true)!)
                    : c.generatedById(r.generatedId)!.image(size: 56),
              ),
        ],
        lightApps: [
          for (final r in c.rows)
            if (!r.excluded && c.generatedById(r.generatedId) != null)
              (
                c.nameOf(r),
                c.previewVariantPath(r, dark: false) != null
                    ? IconImage(path: c.previewVariantPath(r, dark: false)!)
                    : c.generatedById(r.generatedId)!.image(size: 56),
              ),
        ],
        onContactSheet: _contactSheet,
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

  /// "Esporta / Importa Pack" (2f Stitch): full ZIP (with appfilter.xml and
  /// ready cutouts), changed-only ZIP, editable `.npack.zip`, or import pack/project.
  Future<void> _exportChoose() async {
    final shared = Platform.isAndroid
        ? await PlatformService.sharedPackFolderGet()
        : null;
    if (!mounted) return;
    final choice = await showAppSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SingleChildScrollView(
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
              S.pbEsportaImportaPack,
              style: UiText.sheetTitle(ctx),
            ),
            const SizedBox(height: AppSpace.xxs),
            Text(
              S.pbEsportaImportaPackSub,
              style: TextStyle(fontSize: AppType.label, color: Palette.text2),
            ),
            const SizedBox(height: AppSpace.md),
            NSectionHeader(S.pbSezioneEsporta),
            const SizedBox(height: AppSpace.xs),
            ListTile(
              minTileHeight: kRowMinHeight,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpace.sm,
              ),
              leading: const Icon(Icons.folder_zip_outlined),
              title: Row(
                children: [
                  Flexible(child: Text(S.pbPackZipCompleto)),
                  const SizedBox(width: AppSpace.xs),
                  ChipSurface(
                    color: ctx.tokens.accentRed.withValues(alpha: 0.14),
                    padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                    child: Text(
                      'Base/Beta',
                      style: TextStyle(
                        fontSize: AppType.caption,
                        fontWeight: FontWeight.w600,
                        color: ctx.tokens.accentRed,
                      ),
                    ),
                  ),
                ],
              ),
              subtitle: Text(
                S.pbPackZipCompletoSub,
                style: TextStyle(fontSize: AppType.label, color: Palette.text3),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(ctx, 'zip'),
            ),
            ListTile(
              minTileHeight: kRowMinHeight,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpace.sm,
              ),
              leading: const Icon(Icons.difference_outlined),
              title: Text(S.packEsportaModificate),
              subtitle: Text(
                c.hasExportBaseline
                    ? S.packEsportaModificateSub
                    : S.packEsportaPrimaSub,
                style: TextStyle(fontSize: AppType.label, color: Palette.text3),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(ctx, 'changed'),
            ),
            ListTile(
              minTileHeight: kRowMinHeight,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpace.sm,
              ),
              leading: const Icon(Icons.inventory_2_outlined),
              title: Text(S.pbProgettoPackMod),
              subtitle: Text(
                S.pbProgettoPackModSub,
                style: TextStyle(fontSize: AppType.label, color: Palette.text3),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(ctx, 'project'),
            ),
            const SizedBox(height: AppSpace.md),
            NSectionHeader(S.pbSezioneImporta),
            const SizedBox(height: AppSpace.xs),
            ListTile(
              minTileHeight: kRowMinHeight,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpace.sm,
              ),
              leading: const Icon(Icons.upload_file_outlined),
              title: Text(S.pbImportaPackZipOProgetto),
              subtitle: Text(
                S.pbImportaPackZipOProgettoSub,
                style: TextStyle(fontSize: AppType.label, color: Palette.text3),
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => Navigator.pop(ctx, 'import'),
            ),
            if (Platform.isAndroid) ...[
              const SizedBox(height: AppSpace.md),
              NSectionHeader(S.pbCartellaCondivisaSezione),
              const SizedBox(height: AppSpace.xs),
              if (shared == null)
                ListTile(
                  minTileHeight: kRowMinHeight,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.sm,
                  ),
                  leading: const Icon(Icons.folder_shared_outlined),
                  title: Text(S.pbCollegaCartellaCondivisa),
                  subtitle: Text(
                    S.pbCollegaCartellaCondivisaSub,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: Palette.text3,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.pop(ctx, 'shared_pick'),
                )
              else ...[
                ListTile(
                  minTileHeight: kRowMinHeight,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.sm,
                  ),
                  leading: const Icon(Icons.sync_rounded),
                  title: Text(S.pbSalvaInCondiviso(shared['name'])),
                  subtitle: Text(
                    S.pbSalvaInCondivisoSub,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: Palette.text3,
                    ),
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.pop(ctx, 'shared_save'),
                ),
                if (shared['hasPack'] == true)
                  ListTile(
                    minTileHeight: kRowMinHeight,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.sm,
                    ),
                    leading: const Icon(Icons.download_for_offline_outlined),
                    title: Text(S.pbCaricaCartellaCondivisa),
                    subtitle: Text(
                      S.pbCaricaCartellaCondivisaSub,
                      style: TextStyle(
                        fontSize: AppType.label,
                        color: Palette.text3,
                      ),
                    ),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.pop(ctx, 'shared_load'),
                  ),
                ListTile(
                  minTileHeight: kRowMinHeight,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.sm,
                  ),
                  leading: const Icon(Icons.link_off_rounded),
                  title: Text(S.pbScollegaCartellaCondivisa),
                  subtitle: Text(
                    shared['hasKey'] == true
                        ? S.pbChiaveCondivisaAttiva
                        : S.pbToccaPerScollegare,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: Palette.text3,
                    ),
                  ),
                  onTap: () => Navigator.pop(ctx, 'shared_clear'),
                ),
              ],
            ],
          ],
        ),
      ),
    );
    if (choice == 'zip') {
      await _export(changed: false);
    } else if (choice == 'changed') {
      await _export(changed: true);
    } else if (choice == 'project') {
      await _export(projectArchive: true);
    } else if (choice == 'import') {
      await _importPackArchive();
    } else if (choice == 'shared_pick') {
      await _pickSharedFolder();
    } else if (choice == 'shared_save') {
      await _saveSharedFolder();
    } else if (choice == 'shared_load') {
      await _loadSharedFolder();
    } else if (choice == 'shared_clear') {
      await PlatformService.sharedPackFolderClear();
      if (mounted) showMsg(context, S.pbCartellaCondivisaScollegata);
    }
  }

  Future<void> _pickSharedFolder() async {
    try {
      final info = await PlatformService.sharedPackFolderPick();
      if (info == null || !mounted) return;
      showMsg(
        context,
        S.pbCartellaCondivisaCollegata(info['name']),
      );
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  Future<void> _saveSharedFolder() async {
    try {
      final n = await c.syncToSharedFolder();
      if (!mounted) return;
      showMsg(
        context,
        n == null
            ? S.pbNienteDaEsportare
            : S.pbSharedSyncedCount(n),
      );
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  Future<void> _loadSharedFolder() async {
    try {
      final path = await PlatformService.sharedPackRead();
      if (path == null || !mounted) return;
      await c.openExistingPack(path);
      AppState.I.update(
        () => AppState.I.lastSharedPackMs =
            DateTime.now().millisecondsSinceEpoch,
      );
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  /// 1-tap rollback to one of the last 3 built pack APKs.
  Future<void> _rollbackPackSheet() async {
    final apks = await c.packHistoryApks();
    if (!mounted) return;
    if (apks.isEmpty) {
      showMsg(context, S.pbRollbackNessuna);
      return;
    }
    final picked = await showAppSheet<File>(
      context: context,
      builder: (ctx) => Padding(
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
            Text(S.pbRipristinaVersionePack, style: UiText.sheetTitle(ctx)),
            const SizedBox(height: AppSpace.xs),
            Text(
              S.pbRollbackUltimeBuild(apks.length),
              style: TextStyle(fontSize: AppType.label, color: Palette.text2),
            ),
            const SizedBox(height: AppSpace.md),
            for (final f in apks)
              ListTile(
                leading: const Icon(Icons.history_rounded),
                title: Text(f.uri.pathSegments.last),
                subtitle: Text(
                  '${(f.lengthSync() / (1024 * 1024)).toStringAsFixed(1)} MB · ${f.lastModifiedSync().toLocal().toString().substring(0, 16)}',
                  style: TextStyle(fontSize: AppType.label, color: Palette.text3),
                ),
                onTap: () => Navigator.pop(ctx, f),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await _run(() async {
      final msg = await c.restorePackHistory(picked.path);
      if (mounted && msg != null) showMsg(context, msg);
    });
  }

  /// Diagnostic preview of calendar day 1..31 without altering device clock.
  Future<void> _testCalendarDayDialog() async {
    var day = DateTime.now().day;
    await showAppDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AppDialog(
          title: S.pbTestGiornoCal,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 84,
                height: 84,
                decoration: BoxDecoration(
                  color: ctx.tokens.control,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                alignment: Alignment.center,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      'CAL',
                      style: TextStyle(
                        fontSize: AppType.caption,
                        fontWeight: FontWeight.w700,
                        color: ctx.tokens.accentRed,
                      ),
                    ),
                    Text(
                      '$day',
                      style: UiText.largeTitle(
                        nothing: true,
                        dotMatrix: true,
                        color: ctx.tokens.text,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.md),
              NPillSlider(
                label: S.pbGiornoSimulato,
                value: day.toDouble(),
                min: 1,
                max: 31,
                valueLabel: '$day',
                onChanged: (v) => setS(() => day = v.round()),
              ),
            ],
          ),
          actions: [
            NPrimaryButton(
              label: S.chiudi,
              onPressed: () => Navigator.pop(ctx),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _importPackArchive() async {
    final res = await FilePicker.platform.pickFiles(
      dialogTitle: S.pbPackDaFile,
      type: FileType.custom,
      allowedExtensions: const ['zip', 'apk'],
    );
    final path = res?.files.single.path;
    if (path == null || !mounted) return;
    try {
      await c.openExistingPack(path);
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  Future<void> _export({bool changed = false, bool projectArchive = false}) async {
    try {
      final r = await c.export(
        onlyChanged: changed,
        projectArchive: projectArchive,
      );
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

  /// "Visual set consistency": relative scan across the set, then review sheet.
  Future<void> _consistency() async {
    final report = await c.scanConsistency();
    if (!mounted) return;
    if (report.insufficientIcons) {
      showMsg(context, S.consPocheIcone);
      return;
    }
    if (report.anomalies.isEmpty) {
      showMsg(context, S.consOk);
      return;
    }
    await _openConsistencyReview();
  }

  Future<void> _openConsistencyReview() async {
    if (!mounted) return;
    if (Platform.isAndroid) {
      unawaited(PlatformService.clearConsistencyNotification());
    }
    await showConsistencySheet(
      context,
      controller: c,
      onOpenEditor: _edit,
      previewDark: previewDark,
    );
  }

  Future<void> _undoConsistencyFix() async {
    final ok = await c.undoLastConsistencyFix();
    if (mounted && ok) {
      showMsg(context, S.consAnnullataMsg);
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
                          _run(() async {
                            await c.generateFromOriginals(
                              only: redo,
                              forceFromApp: true,
                              overwriteCustom: false,
                            );
                            final preserved = c.lastSkippedCustomCount;
                            if (mounted && preserved > 0) {
                              showMsg(
                                context,
                                preserved == 1
                                    ? S.pbPreservedCustomOne
                                    : S.pbPreservedCustomMany(preserved),
                              );
                            }
                          });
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
          MenuRow(
            key: const ValueKey('pb-style-btn'),
            icon: Icons.auto_awesome_outlined,
            title: S.stileApp,
            onTap: busy
                ? null
                : () {
                    Navigator.pop(sheet);
                    showStyleSheet(context, c: styleCtl);
                  },
          ),
          MenuRow(
            key: const ValueKey('pb-theme-generate'),
            icon: Icons.contrast_rounded,
            title: S.temaIconeGeneraBtn,
            onTap: busy
                ? null
                : () async {
                    Navigator.pop(sheet);
                    final applied = await showThemeCounterpartSheet(
                      context,
                      controller: c,
                      forceRegenerate:
                          c.themePairsReadyCount >= c.themeEligibleCount,
                    );
                    if (mounted && applied != null && applied > 0) {
                      showMsg(context, S.temaIconeApplicateMsg(applied));
                    }
                  },
          ),
          MenuRow(
            key: const ValueKey('pb-altro-preview'),
            icon: Icons.smartphone_rounded,
            title: S.anteprimaHome,
            onTap: canPreview ? () => then(_homePreview) : null,
          ),
          MenuRow(
            key: const ValueKey('pb-altro-nip'),
            icon: Icons.inventory_2_outlined,
            title: S.nipSheetTitolo,
            onTap: busy
                ? null
                : () {
                    Navigator.pop(sheet);
                    _exportChoose();
                  },
          ),
          MenuRow(
            key: const ValueKey('pb-altro-advanced'),
            icon: Icons.tune_rounded,
            title: S.ux1bAdvanced,
            onTap: () {
              Navigator.pop(sheet);
              _advancedPackMenu(anchor);
            },
          ),
        ];
      },
    );
  }

  /// Advanced pack tools moved out of the main 5-item More menu (no features lost).
  Future<void> _advancedPackMenu(Rect anchor) {
    final busy = c.busy;
    final busyNote = busy ? S.studioAspettaPulizia : null;
    final canPreview =
        !busy &&
        c.rows.any(
          (r) => !r.excluded && c.generatedById(r.generatedId) != null,
        );
    return showMenuSheet<void>(
      context,
      title: S.ux1bAdvanced,
      rows: (sheet) {
        void then(Future<void> Function() tool) {
          Navigator.pop(sheet);
          _run(tool);
        }
        return [
          MenuRow(
            key: const ValueKey('pb-altro-verify'),
            icon: Icons.fact_check_outlined,
            title: S.altroSezVerifica,
            subtitle: busyNote ?? S.pbVerifyPackSub,
            onTap: () {
              Navigator.pop(sheet);
              _verifyPackSheet();
            },
          ),
          if (Platform.isAndroid)
            MenuRow(
              key: const ValueKey('pb-altro-launcher'),
              icon: Icons.rocket_launch_outlined,
              title: S.dpTitolo,
              onTap: () {
                Navigator.pop(sheet);
                _launcherSheet();
              },
            ),
          MenuRow(
            key: const ValueKey('pb-rematch'),
            icon: Icons.sync_alt_rounded,
            title: S.pbAbbina,
            onTap: busy || c.originals.isEmpty ? null : () => then(c.match),
          ),
          MenuRow(
            key: const ValueKey('pb-theme-remove-all'),
            icon: Icons.layers_clear_outlined,
            title: S.temaIconeRimuoviTutteBtn,
            onTap: busy
                ? null
                : () async {
                    Navigator.pop(sheet);
                    final generated = c.generatedThemePairsCount;
                    final manual = c.manualThemePairsCount;
                    if (generated == 0) {
                      showMsg(context, S.temaIconeRimuoviTutteVuoto);
                      return;
                    }
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (dCtx) => AlertDialog(
                        title: Text(S.temaIconeRimuoviTutteTitolo),
                        content: Text(
                          S.temaIconeRimuoviTutteMsg(generated, manual),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(dCtx, false),
                            child: Text(S.annulla),
                          ),
                          FilledButton(
                            key: const ValueKey('pb-theme-remove-confirm'),
                            onPressed: () => Navigator.pop(dCtx, true),
                            child: Text(S.temaIconeRimuoviTutteBtn),
                          ),
                        ],
                      ),
                    );
                    if (ok != true || !mounted) return;
                    final res = await c.removeAllGeneratedThemeCounterparts();
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          S.temaIconeRimuoviTutteFatto(
                            res.removed,
                            res.remaining,
                          ),
                        ),
                        action: SnackBarAction(
                          label: S.annulla,
                          onPressed: () async {
                            final restored =
                                await c.undoLastThemeCounterparts();
                            if (mounted && restored) {
                              showMsg(context, S.temaIconeRimuoviTutteAnnullato);
                            }
                          },
                        ),
                      ),
                    );
                  },
          ),
          MenuRow(
            key: const ValueKey('pb-glyph-regen'),
            icon: Icons.layers_outlined,
            title: S.glyphRegenTitolo,
            onTap: busy
                ? null
                : () async {
                    Navigator.pop(sheet);
                    final applied = await showGlyphRegenSheet(
                      context,
                      controller: c,
                    );
                    if (mounted && applied != null && applied > 0) {
                      showMsg(context, S.glyphRegenApplicatiMsg(applied));
                    }
                  },
          ),
          if (c.canUndoConsistency)
            MenuRow(
              key: const ValueKey('pb-altro-undo-consistency'),
              icon: Icons.undo_rounded,
              title: S.consAnnullaUltima,
              onTap: busy ? null : () => then(_undoConsistencyFix),
            ),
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
          if (AppState.I.developerMode)
            MenuRow(
              key: const ValueKey('pb-altro-cal-test'),
              icon: Icons.calendar_today_outlined,
              title: S.pbTestGiornoCalMenu,
              subtitle: S.pbTestGiornoCalSub,
              onTap: () => then(_testCalendarDayDialog),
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

  /// Opens the single launcher / Shizuku / rollback card from the overflow menu.
  Future<void> _launcherSheet() => showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          pageGutter(ctx),
          AppSpace.xs,
          pageGutter(ctx),
          AppSpace.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            LauncherApplyCard(builder: c),
          ],
        ),
      ),
    ),
  );

  /// Consolidated pack diagnostics sheet: quality, consistency, conflicts and log.
  Future<void> _verifyPackSheet() {
    final busy = c.busy;
    final busyNote = busy ? S.studioAspettaPulizia : null;
    return showMenuSheet<void>(
      context,
      title: S.altroSezVerifica,
      rows: (sheet) {
        void then(Future<void> Function() tool) {
          Navigator.pop(sheet);
          _run(tool);
        }
        return [
          MenuRow(
            key: const ValueKey('pb-altro-quality'),
            icon: Icons.fact_check_outlined,
            title: S.packQualita,
            subtitle: busyNote ?? S.altroControlloSub,
            onTap: busy ? null : () => then(_quality),
          ),
          if (AppState.I.consistencyManualEnabled)
            MenuRow(
              key: const ValueKey('pb-altro-consistency'),
              icon: Icons.auto_awesome_mosaic_outlined,
              title: S.consControlloBtn,
              subtitle: busyNote ?? S.consControlloSub,
              onTap: busy || c.consistencyScanning
                  ? null
                  : () => then(_consistency),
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
        ];
      },
    );
  }
}
