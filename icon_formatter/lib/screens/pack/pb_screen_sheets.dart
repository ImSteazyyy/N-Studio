part of 'pb_screen.dart';

extension _PbScreenSheets on _PackBuilderScreenState {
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

  Future<void> _export({
    bool changed = false,
    bool projectArchive = false,
    bool asZip = true,
  }) async {
    try {
      final r = await c.export(
        onlyChanged: changed,
        projectArchive: projectArchive,
        asZip: asZip,
      );
      if (mounted) {
        showMsg(
          context,
          r?.message ??
              (changed ? S.packNessunaModificata : S.pbNienteDaEsportare),
        );
      }
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  Future<void> _exportNip() async {
    try {
      final r = await c.exportPackProjectNip();
      if (!mounted) return;
      if (r == null) return;
      showMsg(context, '${r.fileName} (${r.count})');
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  /// Unified checks sheet: quality, consistency (when enabled), conflicts and log.
  Future<void> _runCombinedChecks() async {
    final qualityFound = await c.scanQuality();
    final consistencyReport =
        AppState.I.consistencyManualEnabled ? await c.scanConsistency() : null;
    final conflictList = findConflicts(c.conflictInput().entries);
    if (!mounted) return;
    final hasConsistency =
        consistencyReport != null && consistencyReport.anomalies.isNotEmpty;
    if (qualityFound.isEmpty && !hasConsistency && conflictList.isEmpty) {
      showMsg(context, S.packQualitaOk);
      return;
    }
    final redo = [
      for (final f in qualityFound)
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
                S.altroSezVerifica,
                style: UiText.sheetTitle(context),
              ),
            ),
            if (hasConsistency)
              ListTile(
                key: const ValueKey('checks-consistency-row'),
                minTileHeight: kRowMinHeight,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.xl,
                ),
                leading: const Icon(Icons.auto_awesome_mosaic_outlined),
                title: Text(S.consControlloBtn),
                subtitle: Text(S.consChipFiltro(consistencyReport.anomalies.length)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.pop(ctx);
                  _openConsistencyReview();
                },
              ),
            if (conflictList.isNotEmpty)
              ListTile(
                key: const ValueKey('checks-conflicts-row'),
                minTileHeight: kRowMinHeight,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.xl,
                ),
                leading: const Icon(Icons.warning_amber_rounded),
                title: Text(S.pack3Conflitti),
                subtitle: Text(S.pack3ConflittiN(conflictList.length)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.pop(ctx);
                  _conflicts();
                },
              ),
            ListTile(
              key: const ValueKey('checks-log-row'),
              minTileHeight: kRowMinHeight,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: AppSpace.xl,
              ),
              leading: const Icon(Icons.history_rounded),
              title: Text(S.btnRegistro),
              subtitle: Text(S.altroRegistroSub),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () {
                Navigator.pop(ctx);
                _logSheet();
              },
            ),
            if (qualityFound.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.xl,
                  AppSpace.md,
                  AppSpace.xl,
                  AppSpace.xs,
                ),
                child: Text(
                  S.packQualitaN(qualityFound.length),
                  style: TextStyle(
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w600,
                    color: Palette.text2,
                  ),
                ),
              ),
              for (final (r, probs) in qualityFound)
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
          ],
        ),
      ),
    );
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

  /// Exact millimeter implementation of approved Stitch mockup "More 2 · Tile + Lista"
  /// with centered section subtitles (`Export`, `Tools`).
  Future<void> _moreSheet(
    Rect anchor, {
    VoidCallback? onImport,
    VoidCallback? onStyle,
  }) async {
    final busy = c.busy;
    final hasGenerated =
        !busy &&
        c.rows.any(
          (r) => !r.excluded && c.generatedById(r.generatedId) != null,
        );
    await showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      maxFraction: 0.90,
      builder: (sheet) {
        final t = sheet.tokens;
        void then(Future<void> Function() tool) {
          Navigator.pop(sheet);
          _run(tool);
        }

        Widget tile({
          Key? key,
          required IconData icon,
          required String label,
          bool primary = false,
          VoidCallback? onTap,
        }) => Expanded(
          child: Material(
            key: key,
            color: primary
                ? (onTap == null ? t.control : t.accentRed)
                : t.control,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      icon,
                      size: 20,
                      color: onTap == null
                          ? t.text3
                          : (primary ? t.onScrim : t.text),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'Inter',
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: onTap == null
                            ? t.text3
                            : (primary ? t.onScrim : t.text),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        Widget secLabel(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.sm,
            AppSpace.md,
            AppSpace.sm,
            AppSpace.xs,
          ),
          child: Text(
            text.toUpperCase(),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Inter',
              fontSize: 11,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.66,
              color: t.text3,
            ),
          ),
        );

        Widget groupRow({
          Key? key,
          required IconData icon,
          required String label,
          VoidCallback? onTap,
        }) => Material(
          color: Colors.transparent,
          child: InkWell(
            key: key,
            onTap: onTap,
            child: SizedBox(
              height: 46,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
                child: Row(
                  children: [
                    Icon(
                      icon,
                      size: 18,
                      color: onTap == null ? t.text3 : t.text2,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'Inter',
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: onTap == null ? t.text3 : t.text,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 15,
                      color: t.text3,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        Widget groupCard(List<Widget> rows) => Container(
          decoration: BoxDecoration(
            color: t.raised,
            borderRadius: BorderRadius.circular(20),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0)
                  Container(
                    height: 1,
                    color: t.text.withValues(alpha: 0.06),
                  ),
                rows[i],
              ],
            ],
          ),
        );

        return Container(
          color: t.card,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'More',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'InstrumentSerif',
                    fontSize: 30,
                    fontWeight: FontWeight.w400,
                    height: 1.0,
                    color: t.text,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    tile(
                      key: const ValueKey('pb-more-apply-shizuku'),
                      icon: Icons.bolt_rounded,
                      label: 'Apply pack',
                      primary: true,
                      onTap: !Platform.isAndroid || !hasGenerated
                          ? null
                          : () {
                              Navigator.pop(sheet);
                              _run(() async {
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
                              });
                            },
                    ),
                    const SizedBox(width: 8),
                    tile(
                      key: const ValueKey('pb-more-import'),
                      icon: Icons.add_rounded,
                      label: 'Import',
                      onTap: onImport == null
                          ? null
                          : () {
                              Navigator.pop(sheet);
                              onImport();
                            },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    tile(
                      key: const ValueKey('pb-more-style'),
                      icon: Icons.tune_rounded,
                      label: 'Pack style',
                      onTap: onStyle == null
                          ? null
                          : () {
                              Navigator.pop(sheet);
                              onStyle();
                            },
                    ),
                    const SizedBox(width: 8),
                    tile(
                      key: const ValueKey('pb-more-density'),
                      icon: Icons.grid_view_rounded,
                      label: 'Grid · ${AppState.I.appearance.iconGridCols}×',
                      onTap: () {
                        final cur = AppState.I.appearance.iconGridCols;
                        final next = cur == 3 ? 4 : (cur == 4 ? 5 : 3);
                        AppState.I.update(
                          () => AppState.I.appearance.iconGridCols = next,
                        );
                        Navigator.pop(sheet);
                        rebuildScreen(() {});
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                secLabel('Export'),
                groupCard([
                  groupRow(
                    key: const ValueKey('pb-export-menu'),
                    icon: Icons.download_rounded,
                    label: 'ZIP / Project (.nip) / PNGs',
                    onTap: busy
                        ? null
                        : () {
                            Navigator.pop(sheet);
                            showMenuSheet<void>(
                              context,
                              title: 'Export',
                              rows: (es) => [
                                MenuRow(
                                  key: const ValueKey('pb-export-zip'),
                                  icon: Icons.folder_zip_outlined,
                                  title: 'ZIP',
                                  onTap: hasGenerated
                                      ? () {
                                          Navigator.pop(es);
                                          _run(() => _export(asZip: true));
                                        }
                                      : null,
                                ),
                                MenuRow(
                                  key: const ValueKey('pb-export-nip'),
                                  icon: Icons.inventory_2_outlined,
                                  title: 'Project (.nip)',
                                  onTap: c.rows.isNotEmpty
                                      ? () {
                                          Navigator.pop(es);
                                          _run(_exportNip);
                                        }
                                      : null,
                                ),
                                MenuRow(
                                  key: const ValueKey('pb-export-pngs'),
                                  icon: Icons.collections_outlined,
                                  title: 'PNGs',
                                  onTap: hasGenerated
                                      ? () {
                                          Navigator.pop(es);
                                          _run(() => _export(asZip: false));
                                        }
                                      : null,
                                ),
                              ],
                            );
                          },
                  ),
                ]),
                secLabel('Tools'),
                groupCard([
                  groupRow(
                    key: const ValueKey('pb-altro-verify'),
                    icon: Icons.fact_check_outlined,
                    label: 'Checks',
                    onTap: busy ? null : () => then(_runCombinedChecks),
                  ),
                  groupRow(
                    key: const ValueKey('pb-theme-generate'),
                    icon: Icons.contrast_rounded,
                    label: 'Light / Dark',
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
                              showMsg(
                                context,
                                S.temaIconeApplicateMsg(applied),
                                actionLabel: S.btnAnnulla,
                                onAction: () async {
                                  final ok = await c.undoLastThemeCounterparts();
                                  if (mounted && ok) {
                                    showMsg(context, S.temaIconeAnnullaMsg);
                                  }
                                },
                              );
                            }
                          },
                  ),
                  groupRow(
                    key: const ValueKey('pb-glyph-regen'),
                    icon: Icons.layers_outlined,
                    label: 'Rebuild glyphs',
                    onTap: busy
                        ? null
                        : () async {
                            Navigator.pop(sheet);
                            final applied = await showGlyphRegenSheet(
                              context,
                              controller: c,
                            );
                            if (mounted && applied != null && applied > 0) {
                              showMsg(
                                context,
                                S.glyphRegenApplicatiMsg(applied),
                                actionLabel: S.btnAnnulla,
                                onAction: () async {
                                  final ok = await c.undoLastGlyphRegeneration();
                                  if (mounted && ok) {
                                    showMsg(context, S.glyphRegenAnnullaMsg);
                                  }
                                },
                              );
                            }
                          },
                  ),
                ]),
              ],
            ),
          ),
        );
      },
    );
  }

  /// "Pack cleanup" merged with "Open pack": direct screen action to open an
  /// APK/ZIP in the Pack Builder without nested menus.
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
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        LargeHeader(
                          S.packCleanup,
                          onBack: () => Navigator.of(ctx).pop(),
                        ),
                        const SizedBox(height: AppSpace.sm),
                        NSecondaryButton(
                          key: const ValueKey('pb-cleanup-open-pack'),
                          icon: Icons.inventory_outlined,
                          label: S.pbApriPack,
                          expand: true,
                          onPressed: c.busy
                              ? null
                              : () async {
                                  Navigator.of(ctx).pop();
                                  await _run(_importPackArchive);
                                },
                        ),
                      ],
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
