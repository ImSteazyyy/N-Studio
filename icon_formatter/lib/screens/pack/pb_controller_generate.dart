part of 'pb_controller.dart';

/// Generation, matching and hand edits.
extension PbControllerGenerate on PackBuilderController {
  void _evictImage(String? path) {
    if (path == null || path.isEmpty) return;
    try {
      FileImage(File(path)).evict();
    } catch (_) {
      // pure Dart unit tests without a Flutter binding have no imageCache
    }
  }

  /// The plate of the pack with [plate] applied: the alpha of the frosted
  /// backdrop and its colour. The segmentation is not touched, so the cut-outs
  /// in the cache are reused and only the composition runs again.
  ProcessSettings _withPlate(ProcessSettings s) => plateSettings(s, plate);

  /// Renders the originals with the current Studio settings (pack mode).
  /// When [dark] is provided and the active look supports light/dark plates,
  /// renders in that polarity instead of the preset's default polarity.
  /// By default [overwriteCustom] is false: user-customized icons are always
  /// preserved and counted in [lastSkippedCustomCount]. Pass
  /// `overwriteCustom: true` only for an explicit single-app reset gesture.
  Future<void> generateFromOriginals({
    List<PbRow>? only,
    bool? dark,
    bool forceFromApp = false,
    bool overwriteCustom = false,
  }) async {
    final st = AppState.I;
    lastSkippedCustomCount = 0;
    if (runBatchOverride == null) {
      syncLightTuningToNative(
        strength: st.lightProtectionStrength,
        contactShadow: st.lightContactShadow,
      );
    }
    final rowById = {for (final r in rows) r.original.id: r};
    // icons imported from a pack, folder, or Studio are finished: a bulk render
    // leaves them alone (only missing apps or previously generated icons are
    // rendered; an imported row is rendered again only when asked via "Rielabora")
    final finished = {
      for (final r in rows)
        if (r.generatedId != null && !r.generatedId!.startsWith('gen:'))
          r.original.id,
    };
    final targets = <PbIcon>[];
    if (only != null) {
      for (final r in only) {
        if (!overwriteCustom && isUserCustomized(r)) {
          lastSkippedCustomCount++;
          continue;
        }
        targets.add(r.original);
      }
    } else {
      for (final o in originals) {
        if (o.path == null && o.bytes == null) continue;
        final row = rowById[o.id];
        final isCust = row != null
            ? isUserCustomized(row)
            : isKeyUserCustomized(o.key);
        if (!overwriteCustom && isCust) {
          lastSkippedCustomCount++;
          continue;
        }
        if (renderOnBulk(
          originalId: o.id,
          hasStudioIcon: _studioFor(o) != null,
          rowFinished: finished.contains(o.id),
        )) {
          targets.add(o);
        }
      }
    }
    final wantDual = runBatchOverride == null && lightDarkOn && lightDarkSupported;
    final dualFallbackRows = (targets.isEmpty && wantDual && !forceFromApp)
        ? [
            for (final r in (only ?? rows))
              if (!isUserCustomized(r) &&
                  r.generatedId != null &&
                  (r.original.path != null || r.original.bytes != null))
                r,
          ]
        : const <PbRow>[];
    if (targets.isEmpty && dualFallbackRows.isEmpty && !(wantDual && calendars.isNotEmpty)) {
      return;
    }
    final byId = {for (final t in targets) t.id: t};
    final out = await AppPaths.I.outputSession('builder');
    final items = <BatchItem>[];
    final toCache = <({String key, String path})>[];
    for (final o in targets) {
      // When [forceFromApp] is true (explicit "Rielabora" from the installed
      // app), cut again from the app's own icon rather than reusing a cached
      // master. For plate-only changes, reuse the cached master in
      // ForegroundStore so segmentation does not run again from scratch.
      final src = forceFromApp
          ? (path: o.path, cutOut: !o.alphaForeground)
          : _lookSource(o);
      if (src.path == null && o.bytes == null) continue;
      if (src.cutOut && o.path != null && !o.alphaForeground) {
        toCache.add((key: masterKeyOf(o), path: o.path!));
      }
      items.add(
        BatchItem(
          id: o.id,
          name: o.title,
          path: src.path,
          bytes: src.path == null ? o.bytes : null,
          output: p.join(
            out,
            '${_sanitizeDrawable(o.package.isNotEmpty ? o.package : o.title)}_${o.id.hashCode.toUnsigned(32).toRadixString(16)}.png',
          ),
          // Reuse the cached level-1 glyph when present; otherwise cut out once.
          segment: !src.cutOut
              ? keepAlphaSegment()
              : st.packCorrections[o.key]?['keepWhite'] == true
              ? copySegment(st.packSegment, removeHoles: false)
              : null,
          skipIsolation: !src.cutOut,
        ),
      );
    }
    _set(S.pbGenerazione(0, items.length), prog: 0, running: true);
    _deferAppSaves = true;
    final cancel = runBatchOverride != null
        ? _dummyCancelToken()
        : CancelToken();
    _runCancel = cancel;
    var done = 0;
    var okCount = 0;
    var reviewCount = 0;
    var unlockedAny = false;
    String? fatalErr;
    final notifyBatch =
        Platform.isAndroid && runBatchOverride == null && items.length > 8;
    var lastNotifPush = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      if (notifyBatch) {
        unawaited(
          PlatformService.processingStart(items.length, source: 'builder'),
        );
      }
      if (targets.isNotEmpty) {
        final baseSettings = packSettingsOverride != null
            ? packSettingsOverride!()
            : (dark != null && _packLook != null)
            ? _lookSettings(dark)
            : _withPlate(
                st.settingsFor(
                  st.packMode,
                  presetId: st.packPresetId,
                  seg: st.packSegment,
                ),
              );
        final stream = runBatchOverride != null
            ? runBatchOverride!(
                items: items,
                settings: baseSettings,
                threads: st.threads,
                cancel: cancel,
              )
            : runBatch(
                items: items,
                settings: baseSettings,
                threads: st.threads,
                cancel: cancel,
              );
        await for (final ev in stream) {
          done = ev.done;
          final r = ev.result;
          final o = byId[r.id];
          if (o != null && r.ok && r.output != null) {
            _evictImage(r.output);
            final gid = 'gen:${o.id}';
            okCount++;
            if (r.ambiguous) reviewCount++;
            // a scan of the whole list per icon was quadratic over a 5000 batch
            if (_genById.containsKey(gid)) {
              generated.removeWhere((g) => g.id == gid);
            }
            // same name/package as the original: the association is exact
            final g = PbIcon(
              id: gid,
              label: o.label,
              package: o.package,
              activity: o.activity,
              file: o.file.isNotEmpty ? o.file : p.basename(r.output!),
              path: r.output,
            );
            generated.add(g);
            _genById[gid] = g;
            // the new render is the reference for the change check of the system icon
            _changedKeys.remove(o.key);
            if (o.id.startsWith('app:')) unawaited(_rememberFingerprint(o));
            final row = rowById[o.id];
            if (row != null && (overwriteCustom || !isUserCustomized(row))) {
              if (overwriteCustom && isUserCustomized(row)) {
                _clearCustomLock(row, deleteFiles: true);
                unlockedAny = true;
              }
              if (forceFromApp) {
                lightVariantByKey.remove(row.original.key);
                darkVariantByKey.remove(row.original.key);
              }
              row.generatedId = gid;
              row.baseGeneratedId = gid;
              row.auto = MatchState.confident;
              row.manual = false;
              row.original.isFresh = false;
              row.changedOriginal = false;
              row.reason = S.pbRielaborata;
              _forgetChoice(row);
              _save(row);
            }
          }
          _set(
            S.pbGenerazione(done, ev.total),
            prog: ev.total == 0 ? null : done / ev.total,
            throttle: done < ev.total,
          );
          if (notifyBatch) {
            final now = DateTime.now();
            if (done == ev.total ||
                now.difference(lastNotifPush).inMilliseconds >= 500) {
              lastNotifPush = now;
              unawaited(
                PlatformService.processingProgress(
                  done,
                  ev.total,
                  source: 'builder',
                ).then((stop) {
                  if (stop) cancelGeneration();
                }),
              );
            }
          }
        }
        if (okCount > 0) {
          _log(
            only == null ? S.packLogCreate(okCount) : S.packLogRielabora(okCount),
          );
        }
        if (only == null || !forceFromApp) await _redoCustom();
        // the cut-out of every app cut here is kept for the plate-only renders
        if (toCache.isNotEmpty && runBatchOverride == null) {
          await keepMasters(
            ForegroundStore.shared,
            toCache,
            st.settingsFor(st.packMode, presetId: st.packPresetId, seg: st.packSegment),
          );
        }
      }
      if (wantDual) {
        final dualRows = only != null
            ? [
                for (final r in only)
                  if (!isUserCustomized(r) &&
                      (r.original.path != null || r.original.bytes != null))
                    r,
              ]
            : [
                for (final r in rows)
                  if (!isUserCustomized(r) &&
                      r.generatedId != null &&
                      (r.original.path != null || r.original.bytes != null))
                    r,
              ];
        if (dualRows.isNotEmpty) {
          // Sequential order: all dark icons first, then all light icons.
          final night = await _renderLook(
            dualRows,
            dark: true,
            phaseLabel: S.pbPhaseDark,
          );
          final day = await _renderLook(
            dualRows,
            dark: false,
            phaseLabel: S.pbPhaseLight,
          );
          for (final r in dualRows) {
            final dPath = day[r.original.id];
            final nPath = night[r.original.id];
            if (dPath != null && dPath.isNotEmpty) {
              lightVariantByKey[r.original.key] = dPath;
            }
            if (nPath != null && nPath.isNotEmpty) {
              darkVariantByKey[r.original.key] = nPath;
            }
          }
        }
        if (only == null && calendars.isNotEmpty) {
          await _ensureCalendarLightDarkVariants(force: true);
        }
      }
    } catch (e) {
      fatalErr = e.toString();
      rethrow;
    } finally {
      if (notifyBatch) {
        unawaited(
          PlatformService.processingDone(
            ok: fatalErr == null,
            cancelled: cancel.isCancelled(),
            done: okCount,
            total: items.length,
            source: 'builder',
            reviewCount: reviewCount,
            protectedCount: lastSkippedCustomCount,
            errorHint: fatalErr,
          ),
        );
      }
      _runCancel = null;
      _deferAppSaves = false;
      if (_appSavePending) {
        _appSavePending = false;
        AppState.I.update(() {});
      }
      _recount();
      _set(S.pbGenerateCaricate(generated.length), running: false);
      if (unlockedAny) {
        await flushPersist();
        await syncCustomPackages();
      }
      if (runBatchOverride == null) {
        unawaited(st.pruneCutouts());
      }
    }
    if (only == null) await match();
    unawaited(maybeRunPostImportConsistencyCheck());
  }

  /// Placeholder token used only when [runBatchOverride] supplies synthetic events in tests.
  CancelToken _dummyCancelToken() => _FakeCancelToken();

  /// Studio icons sent to the Pack, rendered from their source with the Pack's own
  /// settings. A stored cut-out (alphaForeground) is plated once; the render goes to
  /// [PbIcon.path] and the source is kept in [PbIcon.sourcePath].
  /// shortcut: the Studio's per-icon placement and strategy are not carried over, only its segmentation.
  Future<void> renderStudioSources(List<PbIcon> icons) async {
    final todo = [
      for (final g in icons)
        if (g.path != null) g,
    ];
    if (todo.isEmpty) return;
    final st = AppState.I;
    syncLightTuningToNative(
      strength: st.lightProtectionStrength,
      contactShadow: st.lightContactShadow,
    );
    final out = await AppPaths.I.outputSession('builder');
    final byId = {for (final g in todo) g.id: g};
    final items = [
      for (final g in todo)
        BatchItem(
          id: g.id,
          name: g.title,
          path: g.path,
          output: p.join(
            out,
            'studio_${g.id.hashCode.toUnsigned(32).toRadixString(16)}.png',
          ),
          segment: g.alphaForeground ? keepAlphaSegment() : null,
          skipIsolation: false,
        ),
    ];
    for (final g in todo) {
      g.sourcePath = g.path;
    }
    await for (final ev in runBatch(
      items: items,
      settings: _withPlate(
        st.settingsFor(st.packMode, presetId: st.packPresetId, seg: st.packSegment),
      ),
      threads: st.threads,
      cancel: CancelToken(),
    )) {
      final r = ev.result;
      final g = byId[r.id];
      if (g != null && r.ok && r.output != null) {
        _evictImage(r.output);
        g.path = r.output;
      }
    }
  }

  /// Name/package index first, visual comparison only where needed: the
  /// heavy work runs in Rust (rayon pool, cached signatures), off the UI.
  Future<void> match() async {
    if (originals.isEmpty) return;
    _set(S.pbAbbinamento, running: true);
    try {
      _reindex();
      _migrateCustomLocks();
      if (!_sigCacheSet && (generated.isNotEmpty || setMatchCacheFileOverride != null)) {
        _sigCacheSet = true;
        final cachePath = p.join(AppPaths.I.root.path, 'match_signatures.bin');
        if (setMatchCacheFileOverride != null) {
          await setMatchCacheFileOverride!(cachePath);
        } else {
          await setMatchCacheFile(path: cachePath);
        }
      }
      final res = generated.isEmpty
          ? const <MatchOutput>[]
          : matchIconsOverride != null
          ? await matchIconsOverride!(
              originals: [for (final o in originals) o.toInput()],
              generated: [for (final g in generated) g.toInput()],
            )
          : await matchIcons(
              originals: [for (final o in originals) o.toInput()],
              generated: [for (final g in generated) g.toInput()],
            );
      final byId = {for (final r in res) r.original: r};
      rows
        ..clear()
        ..addAll(originals.map(PbRow.new));
      final corr = AppState.I.packCorrections;
      // saved hand associations point at an app key: when several icons
      // share it, a Studio icon is the one meant
      final genByKey = <String, PbIcon>{};
      for (final g in generated) {
        if (g.id.startsWith('studio:')) {
          genByKey[g.key] = g;
        } else {
          genByKey.putIfAbsent(g.key, () => g);
        }
      }
      for (final row in rows) {
        final m = byId[row.original.id];
        if (m != null) {
          row.generatedId = m.generated;
          row.auto = m.state;
          row.reason = m.generated == null
              ? S.pbNessunaIcona
              : matchReasonText(m.reason);
        } else {
          row.reason = S.pbNessunaIcona;
        }
        // icons of an opened pack are finished: they count as confident
        final pkIcon = generatedById(row.generatedId);
        if (pkIcon != null &&
            pkIcon.id.startsWith('pk') &&
            pkIcon.package == row.original.package) {
          row.auto = MatchState.confident;
        }
        // saved corrections win over the automatic association
        final c = corr[row.original.key];
        if (c != null) {
          row.excluded = c['excluded'] == true;
          row.customLocked = c['customLocked'] == true;
          // saved by icon id now; an older save holds the app key (first icon of it)
          final gk = c['generated'] as String?;
          final pick = gk == null ? null : (_genById[gk] ?? genByKey[gk]);
          if (pick != null) {
            row.generatedId = pick.id;
            row.manual = true;
            row.customLocked = true;
            row.reason = S.pbCorrezioneSalvata;
          }
        }
        // saved flag of an app added earlier: it stays "please check" until the user looks
        if (row.original.id.startsWith('app:')) {
          row.original.isFresh = corr[row.original.key]?['fresh'] == true;
        }
        _applyCustom(row);
        if (_applyStudio(row)) {
          row.customLocked = true;
        }
        row.baseGeneratedId = row.generatedId;
        _linkVariant(row);
        if (row.variant) {
          row.customLocked = true;
        }
        // A customization whose icon file vanished on disk must never stay
        // stuck in confident state without a valid image.
        final resolved = generatedById(row.generatedId);
        if (row.generatedId != null && !_iconFilePresent(resolved)) {
          row.generatedId = null;
          row.baseGeneratedId = null;
          row.custom = false;
          row.manual = false;
          row.variant = false;
          row.customLocked = false;
          row.auto = MatchState.missing;
          row.reason = S.pbNessunaIcona;
        } else if (row.generatedId == null) {
          row.custom = false;
          row.manual = false;
          row.variant = false;
          row.customLocked = false;
        }
        // an added app never reuses a pack, Studio or saved icon: only its own render,
        // EXCEPT when the user already customized this app (customization always wins).
        if (row.original.isFresh && !isUserCustomized(row)) {
          final own = generatedById('gen:${row.original.id}');
          row.generatedId = own?.id;
          row.baseGeneratedId = row.generatedId;
          row.manual = false;
          row.auto = own == null ? MatchState.missing : MatchState.confident;
          row.reason = own == null ? S.ux1bGenNotice : S.pbRielaborata;
        } else if (isUserCustomized(row)) {
          row.original.isFresh = false;
          row.changedOriginal = false;
          _changedKeys.remove(row.original.key);
        } else {
          row.changedOriginal = _changedKeys.contains(row.original.key);
        }
      }
      _recount();
      final n = rows.where((r) => r.state == PbState.confident).length;
      _set(S.pbRisultatoAbbinamento(n, rows.length), running: false);
    } catch (e) {
      _set(S.errore(e), running: false);
    }
  }

  /// The Studio icon made for [o]: same component, else same package, else
  /// a file name that spells the package. The newest one wins.
  PbIcon? _studioFor(PbIcon o, {Iterable<PbIcon>? among}) {
    if (o.package.isEmpty) return null;
    PbIcon? byComp, byPkg;
    for (final g in among ?? generated) {
      if (!g.id.startsWith('studio:') || !_iconFilePresent(g)) continue;
      final pkg = g.package.isNotEmpty ? g.package : null;
      if (pkg == o.package) {
        if (g.activity.isNotEmpty && g.activity == o.activity) byComp = g;
        if (g.activity.isEmpty || g.activity == o.activity) byPkg = g;
      } else if (pkg == null &&
          PackBuilderController._norm(p.basenameWithoutExtension(g.file)) ==
              PackBuilderController._norm(o.package)) {
        byPkg = g;
      }
    }
    return byComp ?? byPkg;
  }

  /// Studio icons apply when no explicit manual correction owns the row.
  bool _applyStudio(PbRow row) {
    if (row.manual || row.custom) {
      return false;
    }
    final g = _studioFor(row.original);
    if (g == null) return false;
    row.generatedId = g.id;
    row.auto = MatchState.confident;
    row.reason = S.pbDaStudio;
    return true;
  }

  /// Hand-made icons follow the pack style too: each one is rendered again
  /// from its own source image with its own treatment, on the current
  /// background/plate ("Use as is" icons stay untouched).
  Future<void> _redoCustom() async {
    for (final e in custom.entries.toList()) {
      final src = e.value['src'];
      final t = EditTreatment.values
          .where((v) => v.name == e.value['treatment'])
          .firstOrNull;
      final path = e.value['path'];
      if (src == null ||
          t == null ||
          t == EditTreatment.raw ||
          path == null ||
          !File(src).existsSync()) {
        continue;
      }
      try {
        final png = await renderEdit(src, t);
        await File(path).writeAsBytes(png, flush: true);
    _evictImage(path);
        ImageStamps.bump(path);
      } catch (_) {
        // the previous file stays
      }
    }
  }

  /// A hand-made icon replaces whatever the matcher chose.
  void _applyCustom(PbRow row) {
    final c = custom[row.original.key];
    if (c == null) return;
    final path = c['path'];
    final id = 'custom:${row.original.key}';
    if (path == null || path.isEmpty || !File(path).existsSync()) {
      generated.removeWhere((g) => g.id == id);
      _genById.remove(id);
      return;
    }
    var g = _genById[id];
    if (g == null) {
      g = PbIcon(
        id: id,
        label: row.original.label,
        package: row.original.package,
        activity: row.original.activity,
        file: p.basename(path),
        path: path,
      );
      generated.add(g);
      _genById[id] = g;
    }
    row.generatedId = id;
    row.custom = true;
    row.customLocked = true;
    row.changedOriginal = false;
    row.original.isFresh = false;
    row.reason = S.pbIconaPersonalizzata;
  }

  /// Marks [row] as user-customized in persistent `packCorrections`.
  void _setCustomLock(PbRow row, String origin) {
    final key = row.original.key;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    row.customLocked = true;
    row.changedOriginal = false;
    row.original.isFresh = false;
    _changedKeys.remove(key);
    final old = AppState.I.packCorrections[key] ?? {};
    final next = {
      ...old,
      'customLocked': true,
      'customOrigin': origin,
      'customAtMs': nowMs,
      'fresh': false,
    };
    if (_deferAppSaves) {
      AppState.I.packCorrections[key] = next;
      _appSavePending = true;
    } else {
      AppState.I.update(() => AppState.I.packCorrections[key] = next);
    }
  }

  /// Removes every user-customization lock and metadata on [row] (explicit restore).
  void _clearCustomLock(PbRow row, {bool deleteFiles = false}) {
    final key = row.original.key;
    final c = custom.remove(key);
    if (c != null) {
      final id = 'custom:$key';
      generated.removeWhere((g) => g.id == id);
      _genById.remove(id);
      if (deleteFiles) {
        if (c['path'] != null) {
          unawaited(File(c['path']!).delete().then<void>((_) {}, onError: (_) {}));
        }
        if (c['src'] != null) {
          unawaited(File(c['src']!).delete().then<void>((_) {}, onError: (_) {}));
        }
      }
    }
    // Remove Studio override for this app so an explicit reset is not re-claimed on match().
    final stIcon = _studioFor(row.original);
    if (stIcon != null) {
      generated.removeWhere((g) => g.id == stIcon.id);
      _genById.remove(stIcon.id);
    }
    row.custom = false;
    row.manual = false;
    row.variant = false;
    row.customLocked = false;
    final old = Map<String, dynamic>.from(AppState.I.packCorrections[key] ?? {});
    old.remove('customLocked');
    old.remove('customOrigin');
    old.remove('customAtMs');
    old.remove('generated');
    old.remove('variant');
    void apply() {
      if (old.isEmpty) {
        AppState.I.packCorrections.remove(key);
      } else {
        AppState.I.packCorrections[key] = old;
      }
    }

    if (_deferAppSaves) {
      apply();
      _appSavePending = true;
    } else {
      AppState.I.update(apply);
    }
  }

  void _save(PbRow row) {
    final g = generatedById(row.generatedId);
    // keeps the other saved fields (label, aliases, variants, keepWhite, customLocked)
    final old = AppState.I.packCorrections[row.original.key] ?? {};
    void apply() => AppState.I.packCorrections[row.original.key] = {
      ...old,
      // ids of an opened pack change at each opening: its app key is saved instead
      'generated': row.manual && g != null
          ? (g.id.startsWith('pk') ? g.key : g.id)
          : null,
      'excluded': row.excluded,
      'fresh': row.original.isFresh,
    };
    // a batch saves per icon: one app-wide rebuild and one disk save at the end
    if (_deferAppSaves) {
      apply();
      _appSavePending = true;
    } else {
      AppState.I.update(apply);
    }
  }

  void assign(PbRow row, PbIcon g) {
    final key = row.original.key;
    // Replacing an icon via pack picker must drop any stale custom file entry
    // so customSource() and the editor always reflect the newly selected icon.
    final stale = custom.remove(key);
    if (stale != null) {
      _handEdit.remove(key);
      _evictImage(stale['path']);
      _evictImage(stale['src']);
    }
    final customId = 'custom:$key';
    if (g.id != customId) {
      generated.removeWhere((item) => item.id == customId);
      _genById.remove(customId);
    }
    _genById[g.id] = g;
    row.generatedId = g.id;
    row.baseGeneratedId = g.id;
    row.manual = true;
    row.reason = S.pbAssegnataManualmente;
    _forgetChoice(row);
    _setCustomLock(row, 'manual');
    _save(row);
    if (row.original.path != null) unawaited(_rememberFingerprint(row.original));
    _recount();
    notifyListeners();
    if (AppPaths.ready) unawaited(flushPersist());
    unawaited(syncCustomPackages());
  }

  /// Captures the current icon state (including custom file bytes if present)
  /// so an Undo snackbar can revert even when replacing an existing custom icon.
  PbEditUndoSnapshot captureEditUndo(PbRow row) {
    final key = row.original.key;
    final entry = custom[key];
    Uint8List? pathBytes;
    Uint8List? srcBytes;
    final cp = entry?['path'];
    if (cp != null && cp.isNotEmpty) {
      try {
        final f = File(cp);
        if (f.existsSync()) pathBytes = f.readAsBytesSync();
      } catch (_) {}
    }
    final cs = entry?['src'];
    if (cs != null && cs.isNotEmpty) {
      try {
        final f = File(cs);
        if (f.existsSync()) srcBytes = f.readAsBytesSync();
      } catch (_) {}
    }
    return PbEditUndoSnapshot(
      generatedId: row.generatedId,
      baseGeneratedId: row.baseGeneratedId,
      manual: row.manual,
      customLocked: row.customLocked,
      reason: row.reason,
      customEntry: entry == null ? null : Map<String, String?>.from(entry),
      customBytes: pathBytes,
      customSrcBytes: srcBytes,
    );
  }

  /// Restores [row] to a previously captured [PbEditUndoSnapshot].
  Future<void> undoEditSnapshot(PbRow row, PbEditUndoSnapshot snap) async {
    final key = row.original.key;
    final currentEntry = custom.remove(key);
    _handEdit.remove(key);
    _evictImage(currentEntry?['path']);
    _evictImage(currentEntry?['src']);
    final customId = 'custom:$key';
    generated.removeWhere((g) => g.id == customId);
    _genById.remove(customId);

    if (snap.customEntry != null) {
      if (AppPaths.ready) await Directory(_customDir).create(recursive: true);
      final restored = Map<String, String?>.from(snap.customEntry!);
      final rp = restored['path'];
      if (rp != null && rp.isNotEmpty && snap.customBytes != null) {
        await File(rp).writeAsBytes(snap.customBytes!, flush: true);
        _evictImage(rp);
        ImageStamps.bump(rp);
      }
      final rs = restored['src'];
      if (rs != null && rs.isNotEmpty && snap.customSrcBytes != null) {
        await File(rs).writeAsBytes(snap.customSrcBytes!, flush: true);
        _evictImage(rs);
        ImageStamps.bump(rs);
      }
      custom[key] = restored;
      _applyCustom(row);
    } else {
      row.generatedId = snap.generatedId;
      row.baseGeneratedId = snap.baseGeneratedId;
      row.manual = snap.manual;
      row.customLocked = snap.customLocked;
      row.reason = snap.reason;
      if (!snap.customLocked) {
        _clearCustomLock(row, deleteFiles: false);
      }
      _save(row);
    }
    _recount();
    notifyListeners();
    if (AppPaths.ready) await flushPersist();
    await syncCustomPackages();
  }

  /// Per app: keep the white areas closed inside the symbol (Calendar's
  /// page) instead of removing them as background. Regenerates that icon.
  bool keepsInnerWhite(PbRow row) =>
      AppState.I.packCorrections[row.original.key]?['keepWhite'] == true;

  Future<void> setKeepInnerWhite(PbRow row, bool keep) async {
    final c = Map<String, dynamic>.from(
      AppState.I.packCorrections[row.original.key] ?? {},
    );
    if (keep) {
      c['keepWhite'] = true;
    } else {
      c.remove('keepWhite');
    }
    AppState.I.update(() => AppState.I.packCorrections[row.original.key] = c);
    notifyListeners();
    await generateFromOriginals(only: [row], forceFromApp: true);
  }

  void setExcluded(PbRow row, bool v) {
    row.excluded = v;
    _linkVariant(row);
    _save(row);
    _recount();
    notifyListeners();
  }

  /// Batch form of [setExcluded] for the selection bar: one save and one rebuild.
  void setExcludedMany(Iterable<PbRow> list, bool v) {
    _deferAppSaves = true;
    try {
      for (final row in list) {
        row.excluded = v;
        _linkVariant(row);
        _save(row);
      }
    } finally {
      _deferAppSaves = false;
      if (_appSavePending) {
        _appSavePending = false;
        AppState.I.update(() {});
      }
    }
    _recount();
    notifyListeners();
  }

  /// Settings of the pack mode with the per-icon treatment applied.
  /// When [dark] is provided and the active look supports light/dark polarity,
  /// overrides the plate polarity for preview/export in the Editor.
  ProcessSettings editSettings(
    EditTreatment t, {
    int? size,
    double? toleranceOverride,
    double? glyphScaleOverride,
    bool? dark,
  }) {
    final st = AppState.I;
    syncLightTuningToNative(
      strength: st.lightProtectionStrength,
      contactShadow: st.lightContactShadow,
    );
    final seg = toleranceOverride == null
        ? st.packSegment
        : copySegment(st.packSegment, tolerance: toleranceOverride);
    final s = st.settingsFor(
      st.packMode,
      presetId: st.packPresetId,
      seg: seg,
    );
    final strategy = switch (t) {
      EditTreatment.plateColor => LucentStrategy.plateColor,
      EditTreatment.fullBleed => LucentStrategy.fullBleed,
      EditTreatment.asIs => LucentStrategy.asIs,
      // the image as it is: only size and position on the plate, nothing
      // cut out, colours untouched (a full tile covers the plate edge)
      EditTreatment.placeOnly => LucentStrategy.tile,
      _ => LucentStrategy.auto,
    };
    final overrideScale = glyphScaleOverride?.clamp(0.42, 0.92).toDouble();
    int resolvePlateAlpha(int fallbackAlpha) {
      final op = plate?.opacity;
      if (op == null) return fallbackAlpha;
      if (op <= 0.001) return 0;
      return (op.clamp(0.12, 0.35) * 255.0).round().clamp(1, 255);
    }

    var bg = s.background;
    if (dark != null && _packLook != null) {
      final l = lookInMode(_packLook!, dark: dark).toSettings();
      final bd = l.backdrop;
      final plateA = resolvePlateAlpha((bd >> 24) & 0xFF);
      bg = BackgroundSettings.lucent(
        params: LucentSettings(
          ink: l.ink,
          backdrop: (bd & 0x00FFFFFF) | (plateA << 24),
          shape: l.shape,
          customShape: l.customShape,
          nothingTone: l.nothingTone,
          monochrome: l.monochrome,
          keepComposition: l.keepComposition,
          glyphScale: overrideScale ?? l.glyphScale,
          rim: l.rim,
          launcherShadow: l.launcherShadow,
          launcherEncode: l.launcherEncode,
          strategy: strategy,
        ),
      );
    } else if (bg is BackgroundSettings_Lucent) {
      final l = bg.params;
      final bd = l.backdrop;
      final plateA = resolvePlateAlpha((bd >> 24) & 0xFF);
      bg = BackgroundSettings.lucent(
        params: LucentSettings(
          ink: l.ink,
          backdrop: (bd & 0x00FFFFFF) | (plateA << 24),
          shape: l.shape,
          customShape: l.customShape,
          nothingTone: l.nothingTone,
          monochrome: l.monochrome,
          keepComposition: l.keepComposition,
          glyphScale: overrideScale ?? l.glyphScale,
          rim: l.rim,
          launcherShadow: l.launcherShadow,
          launcherEncode: l.launcherEncode,
          strategy: strategy,
        ),
      );
    }
    return ProcessSettings(
      size: size ?? s.size,
      background: bg,
      placement: s.placement,
      segment: s.segment,
      ai: s.ai,
      effects: AppState.I.look.effects,
      cutCacheDir: s.cutCacheDir,
    );
  }

  Future<Uint8List> renderEdit(
    String source,
    EditTreatment t, {
    double? toleranceOverride,
    double? glyphScaleOverride,
    bool? dark,
  }) {
    _lastEdit = (source, t);
    return _renderEditAt(
      source,
      t,
      null,
      toleranceOverride: toleranceOverride,
      glyphScaleOverride: glyphScaleOverride,
      dark: dark,
    );
  }

  /// Small render of [t] (about [size] px) for the treatment picker: the same
  /// engine path as [renderEdit], kept apart from the big preview's state.
  Future<Uint8List> renderEditThumb(
    String source,
    EditTreatment t,
    int size, {
    double? glyphScaleOverride,
    bool? dark,
  }) {
    // "Originale" is the source itself: no engine call needed
    if (t == EditTreatment.raw) return File(source).readAsBytes();
    return _renderEditAt(
      source,
      t,
      size,
      glyphScaleOverride: glyphScaleOverride,
      dark: dark,
    );
  }

  Future<Uint8List> _renderEditAt(
    String source,
    EditTreatment t,
    int? size, {
    double? toleranceOverride,
    double? glyphScaleOverride,
    bool? dark,
  }) async {
    if (t == EditTreatment.raw) {
      final dest = p.join(await AppPaths.I.workDir('edit'), 'raw.png');
      await importAsPng(src: source, dest: dest);
      return File(dest).readAsBytes();
    }
    final editDir = await AppPaths.I.workDir('edit');
    if (t == EditTreatment.placeOnly) {
      // Whole icon resized on the fixed Lucent plate; strip any pre-baked
      // translucent plate from the source so lowering Symbol scale only
      // scales the glyph/content and never produces a double plate.
      final dest = p.join(editDir, 'place${size ?? ''}.png');
      await importAsPng(src: source, dest: dest);
      final cleaned = await stripPreBakedLucentPlate(
        await File(dest).readAsBytes(),
      );
      return composeGlyphPng(
        glyphPng: cleaned,
        settings: editSettings(
          t,
          size: size,
          toleranceOverride: toleranceOverride,
          glyphScaleOverride: glyphScaleOverride,
          dark: dark,
        ),
      );
    }
    if (t == EditTreatment.fullBleed) {
      // Full icon on the fixed Lucent plate: strips any pre-baked translucent
      // plate from the source so the outer squircle plate stays fixed and
      // Symbol scale only scales the content inside it.
      final dest = p.join(editDir, 'full${size ?? ''}.png');
      await importAsPng(src: source, dest: dest);
      final cleaned = await stripPreBakedLucentPlate(
        await File(dest).readAsBytes(),
      );
      final s = editSettings(
        EditTreatment.placeOnly,
        size: size,
        toleranceOverride: toleranceOverride,
        glyphScaleOverride: glyphScaleOverride,
        dark: dark,
      );
      return _renderFullBleedOnPlate(
        cleaned,
        s,
        glyphScale: glyphScaleOverride,
      );
    }
    // Strip any pre-baked translucent plate from custom/saved sources before
    // running Automatic / Symbol only so we never composite a double plate.
    var effectiveSource = source;
    try {
      final srcBytes = await File(source).readAsBytes();
      final cleaned = await stripPreBakedLucentPlate(srcBytes);
      if (!identical(cleaned, srcBytes)) {
        final cleanPath = p.join(editDir, 'clean_${p.basename(source)}');
        await File(cleanPath).writeAsBytes(cleaned, flush: true);
        effectiveSource = cleanPath;
      }
    } catch (_) {}
    final r = await previewFile(
      path: effectiveSource,
      settings: editSettings(
        t,
        size: size,
        toleranceOverride: toleranceOverride,
        glyphScaleOverride: glyphScaleOverride,
        dark: dark,
      ),
    );
    return r.png;
  }

  Future<Uint8List> _renderFullBleedOnPlate(
    Uint8List srcBytes,
    ProcessSettings settings, {
    double? glyphScale,
  }) async {
    final targetSize = settings.size.clamp(64, 1024);
    final srcCodec = await ui.instantiateImageCodec(srcBytes);
    final srcFrame = await srcCodec.getNextFrame();
    final srcImg = srcFrame.image;
    try {
      final wf = targetSize.toDouble();
      final hf = targetSize.toDouble();
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec, Rect.fromLTWH(0, 0, wf, hf));

      // Exact squircle matching Rust lucent.rs (exponent 4.25, full-bleed plate).
      final bg = settings.background;
      final shape = bg is BackgroundSettings_Lucent
          ? bg.params.shape
          : LucentShape.squircle;
      final plateRect = Rect.fromLTWH(0, 0, wf, hf);
      final clipPath = Path();
      if (shape == LucentShape.circle) {
        clipPath.addOval(plateRect);
      } else {
        final half = wf * 0.5;
        final cx = half;
        final cy = half;
        const exp = 4.25;
        const steps = 128;
        for (var i = 0; i <= steps; i++) {
          final theta = (i / steps) * 6.283185307179586;
          final ct = math.cos(theta);
          final st = math.sin(theta);
          final sx = ct < 0 ? -1.0 : 1.0;
          final sy = st < 0 ? -1.0 : 1.0;
          final px = cx + sx * math.pow(ct.abs(), 2.0 / exp) * half;
          final py = cy + sy * math.pow(st.abs(), 2.0 / exp) * half;
          if (i == 0) {
            clipPath.moveTo(px, py);
          } else {
            clipPath.lineTo(px, py);
          }
        }
        clipPath.close();
      }
      canvas.clipPath(clipPath);

      // Fixed full-squircle Lucent plate painted first so lowering Symbol scale
      // only scales the content, never the outer plate (alpha 0 = no plate).
      if (bg is BackgroundSettings_Lucent) {
        final bd = bg.params.backdrop;
        if (((bd >> 24) & 0xFF) > 0) {
          canvas.drawPath(
            clipPath,
            Paint()
              ..color = Color(bd)
              ..style = PaintingStyle.fill,
          );
        }
      }

      // Cover-fit original image filling edges, scaled by the glyph slider.
      final defaultScale = defaultEditGlyphScale();
      final zoom = glyphScale == null
          ? 1.0
          : (glyphScale / defaultScale).clamp(0.75, 1.45);
      final srcW = srcImg.width.toDouble();
      final srcH = srcImg.height.toDouble();
      final baseFactor = (plateRect.width / srcW) > (plateRect.height / srcH)
          ? (plateRect.width / srcW)
          : (plateRect.height / srcH);
      final drawW = srcW * baseFactor * zoom;
      final drawH = srcH * baseFactor * zoom;
      final dst = Rect.fromCenter(
        center: plateRect.center,
        width: drawW,
        height: drawH,
      );
      canvas.drawImageRect(
        srcImg,
        Rect.fromLTWH(0, 0, srcW, srcH),
        dst,
        Paint()..filterQuality = FilterQuality.high,
      );

      final outImg = await rec.endRecording().toImage(targetSize, targetSize);
      try {
        final bd = await outImg.toByteData(format: ui.ImageByteFormat.png);
        return bd?.buffer.asUint8List() ?? srcBytes;
      } finally {
        outImg.dispose();
      }
    } finally {
      srcImg.dispose();
    }
  }

  /// Confirms a hand-made icon for [row]: stored in the app folder, linked
  /// to the app's package/activity and used by every export and by the pack
  /// applied on the phone. The previous choice is kept for "Ripristina".
  Future<void> applyEdit(
    PbRow row,
    Uint8List png, {
    double? glyphScale,
  }) async {
    _handEdit.remove(row.original.key);
    await Directory(_customDir).create(recursive: true);
    final name =
        '${_sanitizeDrawable(row.original.package.isNotEmpty ? row.original.package : row.original.title)}_${DateTime.now().millisecondsSinceEpoch}.png';
    final path = p.join(_customDir, name);
    await File(path).writeAsBytes(png, flush: true);
    _evictImage(path);
    final old = custom[row.original.key];
    final prev = old != null
        ? old['prev']
        : (row.custom ? null : generatedById(row.generatedId)?.id);
    // an older hand-made file of the same app is replaced
    if (old?['path'] != null) {
      try {
        await File(old!['path']!).delete();
      } catch (_) {}
    }
    // the source image and treatment, to redo this icon when the pack's
    // background/plate settings change (the user's choice stays)
    String? src;
    final le = _lastEdit;
    if (le != null && File(le.$1).existsSync()) {
      src = p.join(
        _customDir,
        '${p.basenameWithoutExtension(name)}_src${p.extension(le.$1)}',
      );
      await File(le.$1).copy(src);
    }
    if (old?['src'] != null) {
      try {
        await File(old!['src']!).delete();
      } catch (_) {}
    }
    final clampedScale = glyphScale?.clamp(0.42, 0.92).toDouble();
    custom[row.original.key] = {
      'path': path,
      'prev': prev,
      'src': ?src,
      if (le != null) 'treatment': le.$2.name,
      if (clampedScale != null) 'glyphScale': clampedScale.toStringAsFixed(3),
    };
    final id = 'custom:${row.original.key}';
    generated.removeWhere((g) => g.id == id);
    _genById.remove(id);
    row.variant = false;
    _applyCustom(row);
    row.baseGeneratedId = row.generatedId;
    _setCustomLock(row, 'edit');
    if (row.original.path != null) {
      await _rememberFingerprint(row.original);
    }
    _recount();
    status = S.pbIconaAggiornata(row.original.title);
    notifyListeners();
    await flushPersist();
    await syncCustomPackages();
  }

  /// Per-icon symbol scale persisted in [custom] (null = pack default).
  double? customGlyphScale(PbRow row) {
    final raw = custom[row.original.key]?['glyphScale'];
    if (raw == null || raw.isEmpty) return null;
    final parsed = double.tryParse(raw);
    if (parsed == null) return null;
    return parsed.clamp(0.42, 0.92).toDouble();
  }

  /// Current pack default symbol scale, used as the baseline for the slider.
  double defaultEditGlyphScale() {
    try {
      final bg = editSettings(EditTreatment.auto).background;
      if (bg is BackgroundSettings_Lucent) {
        return bg.params.glyphScale.clamp(0.42, 0.92).toDouble();
      }
    } catch (_) {
      // Uninitialized AppState (e.g. standalone widget tests) falls back cleanly.
    }
    return 0.72;
  }

  static final Map<String, Uint8List> _stripPlateCache = {};

/// Detects and removes a pre-baked translucent Lucent squircle/circle plate
/// from an already-plated custom source PNG while keeping the foreground glyph
/// untouched. Returns the exact original [srcBytes] instance when no uniform
/// translucent plate is detected (opaque icons and clean transparent glyphs
/// pass through unchanged).
Future<Uint8List> stripPreBakedLucentPlate(Uint8List srcBytes) async {
  final cacheKey =
      '${srcBytes.length}:${Object.hashAll(srcBytes.take(128))}:${Object.hashAll(srcBytes.skip(srcBytes.length > 128 ? srcBytes.length - 128 : 0))}';
  final cached = _stripPlateCache[cacheKey];
  if (cached != null) return cached;
  try {
    final codec = await ui.instantiateImageCodec(srcBytes);
    final frame = await codec.getNextFrame();
    final img = frame.image;
    try {
      final w = img.width;
      final h = img.height;
      if (w < 32 || h < 32) {
        _stripPlateCache[cacheKey] = srcBytes;
        return srcBytes;
      }
      final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bd == null) return srcBytes;
      final px = bd.buffer.asUint8List();

      int alphaAt(int x, int y) => px[(y * w + x) * 4 + 3];

      // 1. All four outer corners must be transparent (squircle/circle plate).
      final cx = (w * 0.02).round().clamp(1, w - 2);
      final cy = (h * 0.02).round().clamp(1, h - 2);
      if (alphaAt(cx, cy) > 16 ||
          alphaAt(w - 1 - cx, cy) > 16 ||
          alphaAt(cx, h - 1 - cy) > 16 ||
          alphaAt(w - 1 - cx, h - 1 - cy) > 16) {
        _stripPlateCache[cacheKey] = srcBytes;
        return srcBytes;
      }

      // 2. Sample the interior ring (inside the plate rim, outside the glyph).
      final samples = <List<int>>[];
      final x0 = (w * 0.09).round();
      final x1 = (w * 0.91).round();
      final y0 = (h * 0.09).round();
      final y1 = (h * 0.91).round();
      final stepX = ((x1 - x0) / 16).round().clamp(1, w);
      final stepY = ((y1 - y0) / 16).round().clamp(1, h);

      void sample(int x, int y) {
        if (x < 0 || x >= w || y < 0 || y >= h) return;
        final off = (y * w + x) * 4;
        final a = px[off + 3];
        if (a >= 16 && a <= 115) {
          samples.add([px[off], px[off + 1], px[off + 2], a]);
        }
      }

      for (var x = x0; x <= x1; x += stepX) {
        sample(x, y0);
        sample(x, y1);
      }
      for (var y = y0; y <= y1; y += stepY) {
        sample(x0, y);
        sample(x1, y);
      }
      if (samples.length < 16) {
        _stripPlateCache[cacheKey] = srcBytes;
        return srcBytes;
      }

      // Median color & alpha of the translucent ring pixels.
      int medianOf(int idx) {
        final vals = [for (final s in samples) s[idx]]..sort();
        return vals[vals.length ~/ 2];
      }

      final pr = medianOf(0);
      final pg = medianOf(1);
      final pb = medianOf(2);
      final pa = medianOf(3);

      var matching = 0;
      for (final s in samples) {
        if ((s[0] - pr).abs() <= 24 &&
            (s[1] - pg).abs() <= 24 &&
            (s[2] - pb).abs() <= 24 &&
            (s[3] - pa).abs() <= 24) {
          matching++;
        }
      }
      if (matching / samples.length < 0.60) {
        _stripPlateCache[cacheKey] = srcBytes;
        return srcBytes;
      }

      // 3. Remove the uniform translucent plate across the image.
      final out = Uint8List.fromList(px);
      var removed = 0;
      for (var i = 0; i < out.length; i += 4) {
        final a = out[i + 3];
        if (a == 0) continue;
        if (a <= pa + 26 &&
            (out[i] - pr).abs() <= 28 &&
            (out[i + 1] - pg).abs() <= 28 &&
            (out[i + 2] - pb).abs() <= 28) {
          out[i] = 0;
          out[i + 1] = 0;
          out[i + 2] = 0;
          out[i + 3] = 0;
          removed++;
        }
      }
      if (removed < (w * h * 0.08).round()) {
        _stripPlateCache[cacheKey] = srcBytes;
        return srcBytes;
      }

      final comp = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        out,
        w,
        h,
        ui.PixelFormat.rgba8888,
        comp.complete,
      );
      final cleanImg = await comp.future;
      try {
        final encoded = await cleanImg.toByteData(
          format: ui.ImageByteFormat.png,
        );
        final res = encoded?.buffer.asUint8List() ?? srcBytes;
        if (_stripPlateCache.length > 32) _stripPlateCache.clear();
        _stripPlateCache[cacheKey] = res;
        return res;
      } finally {
        cleanImg.dispose();
      }
    } finally {
      img.dispose();
    }
  } catch (_) {
    return srcBytes;
  }
}

/// Source and treatment of [row]'s hand-made or Studio icon, when its file is there.
  /// Priority: saved custom `src` -> saved custom `path` -> Studio output (`studio:*`).
  ({String src, EditTreatment treatment})? customSource(PbRow row) {
    final c = custom[row.original.key];
    final t =
        EditTreatment.values
            .where((v) => v.name == c?['treatment'])
            .firstOrNull ??
        EditTreatment.auto;
    final src = c?['src'];
    if (src != null && src.isNotEmpty && File(src).existsSync()) {
      return (src: src, treatment: t);
    }
    final customPath = c?['path'];
    if (customPath != null &&
        customPath.isNotEmpty &&
        File(customPath).existsSync()) {
      return (src: customPath, treatment: t);
    }
    if (row.generatedId != null && row.generatedId!.startsWith('studio:')) {
      final studioPath = generatedById(row.generatedId)?.path;
      if (studioPath != null &&
          studioPath.isNotEmpty &&
          File(studioPath).existsSync()) {
        return (src: studioPath, treatment: t);
      }
    }
    return null;
  }

  /// Whether a saved hand edit shapes the hand-made icon of [row] (only for
  /// automatic cut-outs, where the editor applies). Cached until it changes.
  Future<bool> handEditSaved(PbRow row) {
    final s = customSource(row);
    if (s == null || s.treatment != EditTreatment.auto) {
      return Future.value(false);
    }
    return _handEdit.putIfAbsent(
      row.original.key,
      () => editSaved(path: s.src, settings: editSettings(EditTreatment.auto)),
    );
  }

  /// Drops the saved hand edit of [row]'s source and renders the icon with the
  /// automatic cut-out again. Other icons of the same source follow on their next run.
  Future<void> restoreAutomatic(PbRow row) async {
    final s = customSource(row);
    final path = custom[row.original.key]?['path'];
    if (s == null || path == null || s.treatment != EditTreatment.auto) return;
    _handEdit.remove(row.original.key);
    await editClear(path: s.src, settings: editSettings(EditTreatment.auto));
    final png = await renderEdit(s.src, EditTreatment.auto);
    await File(path).writeAsBytes(png, flush: true);
    _evictImage(path);
    ImageStamps.bump(path);
    notifyListeners();
  }

  bool hasCustom(PbRow row) => custom.containsKey(row.original.key);

  /// Back to the icon used before manual customization ("Edit icon", manual
  /// pick, variant, or Studio icon) and removes the customization lock.
  Future<void> restoreEdit(PbRow row) async {
    final prevId = custom[row.original.key]?['prev'];
    if (!isUserCustomized(row)) return;
    _clearCustomLock(row, deleteFiles: true);
    final prev = generatedById(prevId) ?? generatedById('gen:${row.original.id}');
    row.baseGeneratedId = prev?.id;
    row.generatedId = prev?.id;
    _linkVariant(row);
    _recount();
    row.reason = prev == null ? S.pbNessunaIcona : S.pbRipristinata;
    status = S.pbIconaRipristinata(row.original.title);
    notifyListeners();
    await flushPersist();
    await syncCustomPackages();
  }

  /// Builds the pack folder (drawables, appfilter.xml, mapping.json).
  Future<String?> _buildPackDir(String name) async {
    final ok = rows.where((r) => !r.excluded && r.generatedId != null).toList();
    if (ok.isEmpty) return null;
    final dir = await AppPaths.I.workDir('iconpack');
    final variants = await _lightDarkVariants(ok);
    _nightPack = variants != null && variants.isNotEmpty;
    final apps = [
      ...await _packEntries(ok, variants: variants),
      ..._calendarApps,
      ...await _clockApps(),
    ];
    final res = await buildIconPack(
      apps: apps,
      outDir: dir,
      packName: name,
      zipPath: null,
    );
    return res.outDir;
  }

  /// Pack entries of [ok]: each icon under its own app and under the apps it
  /// is aliased to (an alias replaces that app's own entry). Label = pack name.
  Future<List<IconPackApp>> _packEntries(
    List<PbRow> ok, {
    Map<String, (String, String)>? variants,
  }) async {
    final byKey = {for (final r in rows) r.original.key: r};
    final pngByKey = <String, String>{};
    final nightByKey = <String, String>{};
    final keyed = <(String, IconPackApp)>[];
    for (final r in ok) {
      final g = generatedById(r.generatedId)!;
      final v = variants?[r.original.key];
      final png = pngByKey[r.original.key] =
          v?.$1 ?? g.path ?? await _materialize(g);
      final night = nightByKey[r.original.key] = v?.$2 ?? '';
      keyed.add((
        PackBuilderController._compKey(r.original),
        IconPackApp(
          label: nameOf(r),
          package: r.original.package,
          activity: r.original.activity,
          png: png,
          nightPng: night,
        ),
      ));
    }
    for (final r in ok) {
      for (final k in aliasesOf(r)) {
        final t = byKey[k];
        if (t == null || t.excluded || t.original.package.isEmpty) continue;
        keyed.add((
          PackBuilderController._compKey(t.original),
          IconPackApp(
            label: nameOf(t),
            package: t.original.package,
            activity: t.original.activity,
            png: pngByKey[r.original.key]!,
            nightPng: nightByKey[r.original.key] ?? '',
          ),
        ));
      }
    }
    return pack2LastWins(keyed);
  }

  /// Ensures both dark and light variants (and 31-day calendar variants) exist
  /// for all eligible rows when [lightDarkOn] is active.
  Future<void> ensureLightDarkGenerated({bool forceCalendar = false}) async {
    if (!lightDarkOn || !supportsLightDark(_packLook) || busy) return;
    final targets = [
      for (final r in rows)
        if (!isUserCustomized(r) &&
            r.generatedId != null &&
            (r.original.path != null ||
                r.original.bytes != null ||
                generatedById(r.generatedId)?.path != null))
          r,
    ];
    final hasCal = calendars.isNotEmpty;
    if (targets.isEmpty && !hasCal) return;
    _set(S.pbGenerazione(0, targets.length), prog: 0, running: true);
    try {
      if (targets.isNotEmpty) {
        await _lightDarkVariants(targets);
      }
      if (hasCal) {
        await _ensureCalendarLightDarkVariants(force: forceCalendar);
      }
    } finally {
      _set(S.pbGenerateCaricate(generated.length), running: false);
      notifyListeners();
    }
  }

  /// Light and dark icons: uses persisted OKLab/Studio/generated dark+light
  /// pairs for every row that has both files on disk (including protected
  /// custom icons that the user explicitly paired), and renders any remaining
  /// non-customized icons when [lightDarkOn] is active.
  Future<Map<String, (String, String)>?> _lightDarkVariants(
    List<PbRow> ok,
  ) async {
    if (!lightDarkOn && iconThemeMode != IconPackThemeMode.followSystem) {
      return null;
    }
    final out = <String, (String, String)>{};
    final missing = <PbRow>[];
    for (final r in ok) {
      final l = lightVariantByKey[r.original.key];
      final d = darkVariantByKey[r.original.key];
      if (l != null &&
          d != null &&
          File(l).existsSync() &&
          File(d).existsSync()) {
        out[r.original.key] = (l, d);
      } else if (supportsLightDark(_packLook) &&
          !isUserCustomized(r) &&
          (r.original.path != null || r.original.bytes != null)) {
        missing.add(r);
      }
    }
    if (missing.isNotEmpty) {
      // Sequential order: all dark icons first, then all light icons.
      final night = await _renderLook(
        missing,
        dark: true,
        phaseLabel: S.pbPhaseDark,
      );
      final day = await _renderLook(
        missing,
        dark: false,
        phaseLabel: S.pbPhaseLight,
      );
      for (final r in missing) {
        final dPath = day[r.original.id];
        final nPath = night[r.original.id];
        if (dPath != null && nPath != null) {
          lightVariantByKey[r.original.key] = dPath;
          darkVariantByKey[r.original.key] = nPath;
          out[r.original.key] = (dPath, nPath);
        }
      }
    }
    if (calendars.isNotEmpty && supportsLightDark(_packLook)) {
      await _ensureCalendarLightDarkVariants();
    }
    return out.isEmpty ? null : out;
  }

  /// Forces the latest icons sent from Studio to take effect across matching
  /// rows in Icons, evicting cached thumbnails.
  Future<int> applyLatestStudioIcons() async {
    final studio = generated.where((g) => g.id.startsWith('studio:')).toList();
    if (studio.isEmpty) return 0;
    var updated = 0;
    for (final g in studio) {
      _evictImage(g.path);
    }
    for (final r in rows) {
      final g = _studioFor(r.original, among: studio);
      if (g != null) {
        r.generatedId = g.id;
        r.baseGeneratedId = g.id;
        r.manual = false;
        r.custom = false;
        r.customLocked = true;
        r.changedOriginal = false;
        r.original.isFresh = false;
        _changedKeys.remove(r.original.key);
        r.auto = MatchState.confident;
        r.reason = S.pbDaStudio;
        final corr = AppState.I.packCorrections[r.original.key];
        AppState.I.update(
          () => AppState.I.packCorrections[r.original.key] = {
            ...?corr,
            'generated': null,
            'fresh': false,
            'customLocked': true,
            'customOrigin': 'studio',
            'customAtMs': DateTime.now().millisecondsSinceEpoch,
          },
        );
        updated++;
      }
    }
    _recount();
    notifyListeners();
    await flushPersist();
    await syncCustomPackages();
    if (lightDarkOn && lightDarkSupported) {
      for (final r in rows) {
        final g = generatedById(r.generatedId);
        if (g == null || !g.id.startsWith('studio:')) continue;
        if (g.darkPath != null && await File(g.darkPath!).exists()) {
          darkVariantByKey[r.original.key] = g.darkPath!;
        }
        if (g.lightPath != null && await File(g.lightPath!).exists()) {
          lightVariantByKey[r.original.key] = g.lightPath!;
        }
      }
      if (calendars.isNotEmpty) {
        await _ensureCalendarLightDarkVariants(force: true);
      }
      notifyListeners();
    }
    return updated;
  }

  /// Renders the originals of [rows] in one look (light or dark plate).
  /// Returns the output path of each icon id that rendered.
  Future<Map<String, String>> _renderLook(
    List<PbRow> rows, {
    required bool dark,
    String? phaseLabel,
  }) async {
    final st = AppState.I;
    syncLightTuningToNative(
      strength: st.lightProtectionStrength,
      contactShadow: st.lightContactShadow,
    );
    final out = await AppPaths.I.outputSession(dark ? 'packnight' : 'packday');
    final settings = _lookSettings(dark);
    final done = <String, String>{};
    final items = <BatchItem>[];
    final originalsById = {for (final icon in originals) icon.id: icon};
    for (final r in rows) {
      final g = generatedById(r.generatedId);
      final generatedId = g?.id;
      final generatedFrom = generatedId?.startsWith('gen:') == true
          ? originalsById[generatedId!.substring('gen:'.length)]
          : null;
      final importedPack =
          g != null &&
          generatedFrom == null &&
          (g.id.startsWith('pk') || g.id.startsWith('g')) &&
          g.path != null &&
          await File(g.path!).exists();
      // Option B: imported packs (e.g. pre-plated dark packs) also go through the core
      // cutout + Plate-to-Plate Ratio Lock pipeline so Dark and Light share the
      // exact N-Studio plate while preserving original symbol proportions.
      // Reusing the original also preserves the ratio metadata in the native
      // cut cache, which is not stored in a flattened foreground PNG.
      final original = generatedFrom ?? r.original;
      final src = generatedFrom != null
          ? (path: original.path, cutOut: !original.alphaForeground)
          : importedPack
          ? (path: g.sourcePath ?? g.path, cutOut: true)
          : _lookSource(original);
      if (src.path == null && original.bytes == null) continue;
      items.add(
        BatchItem(
          id: r.original.id,
          name: r.original.title,
          path: src.path,
          bytes: src.path == null ? original.bytes : null,
          output: p.join(
            out,
            '${sanitizeDrawableName(name: r.original.package.isNotEmpty ? r.original.package : r.original.title)}_${r.original.id.hashCode.toUnsigned(32).toRadixString(16)}.png',
          ),
          // a stored master or imported pack icon is placed as it is; otherwise the per-app choice
          segment: !src.cutOut
              ? keepAlphaSegment()
              : st.packCorrections[original.key]?['keepWhite'] == true
              ? copySegment(st.packSegment, removeHoles: false)
              : null,
          skipIsolation: !src.cutOut,
        ),
      );
    }
    if (items.isEmpty) return done;
    await for (final ev in runBatch(
      items: items,
      settings: settings,
      threads: st.threads,
      cancel: CancelToken(),
    )) {
      final res = ev.result;
      if (res.ok && res.output != null) {
        _evictImage(res.output);
        done[res.id] = res.output!;
      }
      _set(
        phaseLabel == null
            ? S.pbGenerazione(ev.done, ev.total)
            : '$phaseLabel: ${ev.done}/${ev.total}',
        prog: ev.total == 0 ? null : ev.done / ev.total,
        throttle: ev.done < ev.total,
      );
    }
    await keepMasters(
      ForegroundStore.shared,
      [
        for (final r in rows)
          if (_lookSource(r.original).cutOut && r.original.path != null && !r.original.alphaForeground)
            (key: masterKeyOf(r.original), path: r.original.path!),
      ],
      settings,
    );
    return done;
  }

  /// Renders all dynamic calendar day icons sequentially: first dark mode
  /// (all 31 days per app), then light mode (all 31 days per app).
  Future<void> _ensureCalendarLightDarkVariants({bool force = false}) async {
    if (!lightDarkOn || !supportsLightDark(_packLook) || calendars.isEmpty) {
      return;
    }
    final todo = <PbIcon>[];
    for (final g in calendars) {
      if (g.path == null || g.calendarDay < 1 || g.calendarDay > 31) continue;
      final k = '${g.package}:${g.calendarDay}';
      if (!force) {
        final l = calendarLightVariantByKey[k];
        final d = calendarDarkVariantByKey[k];
        if (l != null && d != null && File(l).existsSync() && File(d).existsSync()) {
          continue;
        }
      }
      todo.add(g);
    }
    if (todo.isEmpty) return;

    Future<Map<String, String>> renderCalLook({
      required bool dark,
      required String phaseLabel,
    }) async {
      final st = AppState.I;
    syncLightTuningToNative(
      strength: st.lightProtectionStrength,
      contactShadow: st.lightContactShadow,
    );
      final out = await AppPaths.I.outputSession(
        dark ? 'calnight' : 'calday',
      );
      final items = [
        for (final g in todo)
          BatchItem(
            id: '${g.package}:${g.calendarDay}',
            name: '${g.package}_${g.calendarDay}',
            path: g.sourcePath ?? g.path,
            output: p.join(
              out,
              'cal_${sanitizeDrawableName(name: g.package)}_${g.calendarDay}.png',
            ),
            segment: g.alphaForeground ? keepAlphaSegment() : null,
            skipIsolation: false,
          ),
      ];
      final resMap = <String, String>{};
      await for (final ev in runBatch(
        items: items,
        settings: _lookSettings(dark),
        threads: st.threads,
        cancel: CancelToken(),
      )) {
        final r = ev.result;
        if (r.ok && r.output != null) {
          _evictImage(r.output);
          resMap[r.id] = r.output!;
        }
        _set(
          '$phaseLabel: ${ev.done}/${ev.total}',
          prog: ev.total == 0 ? null : ev.done / ev.total,
          throttle: ev.done < ev.total,
        );
      }
      return resMap;
    }

    final darkMap = await renderCalLook(
      dark: true,
      phaseLabel: S.pbPhaseCalDark,
    );
    final lightMap = await renderCalLook(
      dark: false,
      phaseLabel: S.pbPhaseCalLight,
    );
    for (final entry in darkMap.entries) {
      calendarDarkVariantByKey[entry.key] = entry.value;
    }
    for (final entry in lightMap.entries) {
      calendarLightVariantByKey[entry.key] = entry.value;
    }
  }

  /// Where a row is rendered from: its stored foreground master, else its original.
  ({String? path, bool cutOut}) _lookSource(PbIcon o) => renderSource(
        ForegroundStore.shared,
        masterKeyOf(o),
        o.path,
        alphaForeground: o.alphaForeground,
      );

  /// Key of an app's master: its package (one master per app), else its key.
  String masterKeyOf(PbIcon o) => o.package.isNotEmpty ? o.package : o.key;

  /// The pack's settings with the Lucent plate in the dark or the light mode.
  ProcessSettings _lookSettings(bool dark) {
    final st = AppState.I;
    syncLightTuningToNative(
      strength: st.lightProtectionStrength,
      contactShadow: st.lightContactShadow,
    );
    final s = st.settingsFor(
      st.packMode,
      presetId: st.packPresetId,
      seg: st.packSegment,
    );
    final look = _packLook!;
    final built = ProcessSettings(
      size: s.size,
      background: BackgroundSettings.lucent(
        params: lookInMode(look, dark: dark).toSettings(),
      ),
      placement: s.placement,
      segment: s.segment,
      ai: s.ai,
      effects: s.effects,
      cutCacheDir: s.cutCacheDir,
    );
    // a whole-pack plate colour would make both looks the same: only its opacity applies
    final p = plate;
    return plateSettings(
      built,
      p == null ? null : PlateOverride(opacity: p.opacity, mode: 'auto'),
    );
  }

  /// The Lucent look the pack renders with; falls back to the active Studio
  /// Lucent look when packMode is original so dual light/dark generation can
  /// still render day and night plates.
  LucentConfig? get _packLook {
    final st = AppState.I;
    syncLightTuningToNative(
      strength: st.lightProtectionStrength,
      contactShadow: st.lightContactShadow,
    );
    return switch (st.packMode) {
      StudioMode.translucent => st.lucent,
      StudioMode.preset => st.presetById(st.packPresetId).lucent,
      StudioMode.original => st.presetById(st.activePresetId).lucent ?? st.lucent,
    };
  }

  /// Entries the pack will hold (each icon's own app and its aliases), as
  /// findConflicts reads them, with the row each entry belongs to.
  ({List<PackEntryInfo> entries, List<PbRow> owners}) conflictInput() {
    final ok = rows
        .where((r) => !r.excluded && generatedById(r.generatedId) != null)
        .toList();
    final byKey = {for (final r in rows) r.original.key: r};
    final entries = <PackEntryInfo>[];
    final owners = <PbRow>[];
    PackEntryInfo entryOf(PbRow t) => packEntryFor(
      package: t.original.package,
      activity: t.original.activity,
      label: nameOf(t),
      drawableOf: (k) => sanitizeDrawableName(name: k),
    );
    for (final r in ok) {
      entries.add(entryOf(r));
      owners.add(r);
    }
    for (final r in ok) {
      for (final k in aliasesOf(r)) {
        final t = byKey[k];
        if (t == null || t.excluded || t.original.package.isEmpty) continue;
        entries.add(entryOf(t));
        owners.add(t);
      }
    }
    return (entries: entries, owners: owners);
  }

  /// Icons of another pack (its appfilter links them to apps) matched to the
  /// rows without an icon. Nothing changes until [applyMatches].
  Future<List<PbMatch>> matchFromPack(String path) async {
    _set(S.pbLettura, running: true);
    try {
      final (src, _, _) = await _readSource(
        path,
        'im${DateTime.now().millisecondsSinceEpoch}_',
      );
      final open = [
        for (final r in rows)
          if (r.generatedId == null &&
              !r.excluded &&
              r.original.package.isNotEmpty)
            r,
      ];
      final byPkg = <String, PbRow>{};
      for (final r in open) {
        byPkg.putIfAbsent(r.original.package, () => r);
      }
      final installed = [
        for (final r in byPkg.values)
          InstalledAppInfo(
            package: r.original.package,
            label: nameOf(r),
            activity: r.original.activity,
          ),
      ];
      final entries = mappingSourceEntries([
        for (final g in src)
          (
            package: g.package,
            activity: g.activity,
            drawable: p.basenameWithoutExtension(g.file),
          ),
      ]);
      final icons = {
        for (final g in src)
          if (g.package.isNotEmpty)
            p.basenameWithoutExtension(g.file).toLowerCase(): g,
      };
      final mapped = importMappingsDetailed(
        source: entries,
        installed: installed,
      );
      _set(null, running: false);
      return [
        for (final e in mapped.entries)
          if (byPkg[e.key] != null && icons[e.value.drawable] != null)
            PbMatch(
              row: byPkg[e.key]!,
              icon: icons[e.value.drawable]!,
              match: e.value.match,
            ),
      ];
    } catch (e) {
      _set(S.errore(e), running: false);
      rethrow;
    }
  }

  /// Assigns the matched icons, copied next to the app data first. Rows that
  /// got an icon meanwhile are skipped. Returns how many were assigned.
  Future<int> applyMatches(List<PbMatch> matches) async {
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final dir = Directory(
      p.join(AppPaths.I.root.path, 'pack_imported', '$stamp'),
    );
    await dir.create(recursive: true);
    var n = 0;
    for (final m in matches) {
      final src = m.icon.path;
      if (m.row.generatedId != null || src == null) continue;
      final dest = p.join(dir.path, 'icon_$n.png');
      await File(src).copy(dest);
      final g = PbIcon(
        id: 'im${stamp}_$n',
        label: m.icon.label,
        package: m.icon.package,
        activity: m.icon.activity,
        file: m.icon.file,
        path: dest,
      );
      generated.add(g);
      _reindex();
      assign(m.row, g);
      n++;
    }
    return n;
  }
}

/// Pure-Dart CancelToken stub used only when [PackBuilderController.runBatchOverride]
/// is injected in host unit tests (avoids loading the Rust FFI DLL).
class _FakeCancelToken implements CancelToken {
  bool _cancelled = false;

  @override
  void cancel() => _cancelled = true;

  @override
  void dispose() {}

  @override
  bool get isDisposed => false;

  @override
  bool isCancelled() => _cancelled;
}
