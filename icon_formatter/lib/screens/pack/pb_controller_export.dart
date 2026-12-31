part of 'pb_controller.dart';

/// The pack colour is always the fixed Mono & Red accent (no user picker).
final _packAccentHex =
    '#${(Appearance.nothingRed & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// Export and device apply.
extension PbControllerExport on PackBuilderController {
  /// Android: builds the pack APK on the phone, installs it and (with
  /// Shizuku) selects it in the system launcher. Returns the user message.
  Future<String?> applyOnDevice({
    String name = 'N-Studio Pack',
    Future<bool> Function()? confirmReplace,
  }) async {
    name = AppState.I.export.packNameOr(name);
    _set(S.dpCompilazione, running: true);
    try {
      final dir = await _buildPackDir(name);
      if (dir == null) {
        _set(S.pbNienteDaEsportare, running: false);
        return S.pbNienteDaEsportare;
      }
      var built = await PlatformService.devicePackBuild(
        dir,
        name,
        _packAccentHex,
        lightDark: _nightPack,
      );
      var apk = built['apk'] as String;
      await _savePackHistorySnapshot(apk);
      final n = (built['count'] as num).toInt();
      var v = built['version'] as String? ?? '';
      final shizuku = await PlatformService.shizukuState() == 'granted';
      _set(S.dpInstallazione, running: true);
      try {
        try {
          await PlatformService.devicePackInstall(apk, shizuku: shizuku);
        } catch (e) {
          // Android still remembers a newer number of our pack (removed with
          // "keep data", or installed for another user): the native side
          // noted it, one rebuild with the next number installs in place
          if (!'$e'.contains('VERSION_RETRY')) rethrow;
          built = await PlatformService.devicePackBuild(
            dir,
            name,
            _packAccentHex,
            lightDark: _nightPack,
          );
          apk = built['apk'] as String;
          v = built['version'] as String? ?? '';
          await PlatformService.devicePackInstall(apk, shizuku: shizuku);
        }
      } catch (e) {
        // the installed pack was signed on another phone: it cannot be
        // updated in place; replaced only if the user agrees
        if (!'$e'.contains('SIGNATURE_MISMATCH')) rethrow;
        if (confirmReplace == null || !await confirmReplace()) {
          _set(S.dpFirmaDiversa, running: false);
          return S.dpFirmaDiversa;
        }
        _set(S.dpSostituzione, running: true);
        await PlatformService.devicePackUninstall();
        // without Shizuku the system asks for the uninstall, then installs the build by itself
        if (!shizuku) {
          _set(S.ux3fDisinstallaConferma, running: false);
          return S.ux3fDisinstallaConferma;
        }
        await PlatformService.devicePackInstall(apk, shizuku: shizuku);
      }
      if (!shizuku) {
        _set(S.dpConfermaSistema, running: false);
        return S.dpConfermaSistema;
      }
      final info = await PlatformService.devicePackInfo();
      if (info['launcher'] == null) {
        _set(S.dpInstallato(n, v), running: false);
        return S.dpNoLauncher;
      }
      _set(S.dpApplicazione, running: true);
      final r = await PlatformService.devicePackApply();
      final msg = r['verified'] == true ? S.dpFatto(n) : S.dpNonVerificato;
      if (r['verified'] == true) {
        if (_nightPack) {
          unawaited(PlatformService.followThemeSet(true));
        }
        _log(S.packLogApplicato(n, v));
        // Best-effort sync of the editable project + cutouts into the shared SAF folder.
        try {
          if (await PlatformService.sharedPackFolderGet() != null) {
            await syncToSharedFolder();
          }
        } catch (_) {}
      }
      _set(msg, running: false);
      return msg;
    } catch (e) {
      _set(S.errore(e), running: false);
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// Android: builds the pack APK on the phone (signed, not installed) and
  /// opens the share sheet, e.g. to move it to another phone.
  Future<void> shareApk({String name = 'N-Studio Pack'}) async {
    name = AppState.I.export.packNameOr(name);
    _set(S.dpCompilazione, running: true);
    try {
      final dir = await _buildPackDir(name);
      if (dir == null) {
        _set(S.pbNienteDaEsportare, running: false);
        return;
      }
      final built = await PlatformService.devicePackBuild(
        dir,
        name,
        _packAccentHex,
        lightDark: _nightPack,
      );
      final v = built['version'] as String? ?? '';
      final out = p.join(
        await AppPaths.I.workDir('share'),
        'N-Studio-Pack-$v.apk',
      );
      await File(built['apk'] as String).copy(out);
      _set(S.pbApkPronto(v), running: false);
      await ExportService.share([out], text: 'N-Studio Pack $v');
    } catch (e) {
      _set(S.errore(e), running: false);
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// After a hand edit: the pack on the phone is rebuilt and re-applied when
  /// it is installed and Shizuku is ready. Returns the message, or null.
  Future<String?> refreshDevicePack() async {
    if (!Platform.isAndroid) return null;
    final info = await PlatformService.devicePackInfo();
    if (info['installed'] != true || info['shizuku'] != 'granted') return null;
    return applyOnDevice();
  }

  /// Light and dark icons (Export card): the pack holds a light-plate and a
  /// dark-plate icon, Android picks the dark one at night.
  bool get lightDarkOn => AppState.I.export.lightDarkIcons;
  set lightDarkOn(bool v) {
    if (AppState.I.export.lightDarkIcons == v) return;
    AppState.I.update(() => AppState.I.export.lightDarkIcons = v);
    notifyListeners();
    if (v && !busy && lightDarkSupported) {
      unawaited(ensureLightDarkGenerated());
    }
  }

  /// The look has two tones (the Nothing presets, Mono): the option can apply.
  bool get lightDarkSupported => supportsLightDark(_packLook);

  /// Builds the `masters` directory (icons + appfilter.xml + cutouts + optional
  /// `nstudio_pack_project.json`) shared by file export and SAF folder sync.
  Future<({String dir, int count})> _prepareMasters(
    List<PbRow> ok, {
    required bool onlyChanged,
    required bool projectArchive,
    bool partial = false,
  }) async {
    final variants = await _lightDarkVariants(ok);
    final apps = [
      ...await _packEntries(ok, variants: variants),
      if (!onlyChanged && !partial) ..._calendarApps,
      if (!onlyChanged && !partial) ...await _clockApps(),
    ];
    final cutouts = <String, String>{};
    if (AppPaths.ready) {
      final store = ForegroundStore.shared;
      final byKey = {for (final r in rows) r.original.key: r};
      for (final r in ok) {
        final pkg = r.original.package;
        final key = masterKeyOf(r.original);
        if (pkg.isNotEmpty && store.has(key)) {
          cutouts[pkg] = store.pathFor(key);
        }
        final fallback = pkg.isNotEmpty && store.has(key)
            ? store.pathFor(key)
            : null;
        for (final k in aliasesOf(r)) {
          final t = byKey[k];
          if (t == null || t.excluded || t.original.package.isEmpty) continue;
          final tKey = masterKeyOf(t.original);
          if (store.has(tKey)) {
            cutouts[t.original.package] = store.pathFor(tKey);
          } else if (fallback != null) {
            cutouts.putIfAbsent(t.original.package, () => fallback);
          }
        }
      }
    }
    String? projectJson;
    if (projectArchive) {
      projectJson = encodeProjectJson();
    }
    final m = await ExportService.writeMasters(
      apps,
      await AppPaths.I.workDir('masters'),
      cutouts: cutouts,
      projectJson: projectJson,
    );
    return (dir: m.dir, count: m.count);
  }

  /// Serializes `nstudio_pack_project.json` including pack settings,
  /// corrections and portable user-customization protection metadata.
  String encodeProjectJson() {
    final st = AppState.I;
    final customMeta = <String, Map<String, Object?>>{};
    for (final e in custom.entries) {
      final corr = st.packCorrections[e.key];
      customMeta[e.key] = {
        'locked': true,
        'origin': (corr?['customOrigin'] as String?) ?? 'edit',
        if (e.value['treatment'] != null) 'treatment': e.value['treatment'],
        if (corr?['customAtMs'] is num)
          'atMs': (corr!['customAtMs'] as num).toInt(),
      };
    }
    for (final r in rows) {
      if (!isUserCustomized(r)) continue;
      final k = r.original.key;
      if (customMeta.containsKey(k)) continue;
      final corr = st.packCorrections[k];
      final origin = (corr?['customOrigin'] as String?) ??
          (r.custom
              ? 'edit'
              : r.manual
              ? 'manual'
              : r.variant
              ? 'variant'
              : (r.generatedId?.startsWith('studio:') == true
                    ? 'studio'
                    : 'edit'));
      customMeta[k] = {
        'locked': true,
        'origin': origin,
        if (corr?['customAtMs'] is num)
          'atMs': (corr!['customAtMs'] as num).toInt(),
      };
    }
    st.packCorrections.forEach((k, corr) {
      if (customMeta.containsKey(k) || !isKeyUserCustomized(k)) return;
      customMeta[k] = {
        'locked': true,
        'origin': (corr['customOrigin'] as String?) ?? 'manual',
        if (corr['customAtMs'] is num)
          'atMs': (corr['customAtMs'] as num).toInt(),
      };
    });
    return jsonEncode({
      'version': 2,
      'packName': st.export.packName,
      'packMode': st.packMode.name,
      'packPresetId': st.packPresetId,
      'lightDarkIcons': st.export.lightDarkIcons,
      'iconThemeMode': st.export.iconThemeMode.name,
      if (plate != null)
        'plate': {'opacity': plate!.opacity, 'mode': plate!.mode},
      'packCorrections': st.packCorrections,
      'customMeta': customMeta,
    });
  }

  /// Applies a previously exported `nstudio_pack_project.json` payload in place.
  Future<void> importProjectJson(String raw) async {
    final j = jsonDecode(raw);
    if (j is! Map) return;
    final st = AppState.I;
    st.update(() {
      final name = j['packName'];
      if (name is String && name.trim().isNotEmpty) {
        st.export.packName = name;
      }
      final modeName = j['packMode'];
      if (modeName is String) {
        st.packMode = StudioMode.values.firstWhere(
          (m) => m.name == modeName,
          orElse: () => st.packMode,
        );
      }
      final preset = j['packPresetId'];
      if (preset is String && preset.isNotEmpty) {
        st.packPresetId = migratePresetId(
          preset,
          st.presets.map((e) => e.id),
        );
      }
      if (j['lightDarkIcons'] is bool) {
        st.export.lightDarkIcons = j['lightDarkIcons'] as bool;
      }
      if (j['iconThemeMode'] is String) {
        st.export.iconThemeMode = IconPackThemeMode.values.firstWhere(
          (m) => m.name == j['iconThemeMode'],
          orElse: () => st.export.iconThemeMode,
        );
      }
      final corr = j['packCorrections'];
      if (corr is Map) {
        for (final entry in corr.entries) {
          if (entry.key is String && entry.value is Map) {
            st.packCorrections[entry.key as String] =
                Map<String, dynamic>.from(entry.value as Map);
          }
        }
      }
      final customMeta = j['customMeta'];
      if (customMeta is Map) {
        for (final entry in customMeta.entries) {
          if (entry.key is String && entry.value is Map) {
            final k = entry.key as String;
            final meta = entry.value as Map;
            final existing = st.packCorrections[k] ?? {};
            st.packCorrections[k] = {
              ...existing,
              'customLocked': meta['locked'] != false,
              if (meta['origin'] is String)
                'customOrigin': meta['origin'] as String,
              if (meta['atMs'] is num)
                'customAtMs': (meta['atMs'] as num).toInt(),
              if (meta['treatment'] is String)
                'customTreatment': meta['treatment'] as String,
            };
          }
        }
      }
    });
    final pl = j['plate'];
    if (pl is Map) {
      final op = (pl['opacity'] as num?)?.toDouble();
      final md = pl['mode'];
      if (op != null && md is String) {
        plate = PlateOverride(opacity: op.clamp(0.0, 1.0), mode: md);
      }
    }
    _migrateCustomLocks();
    restorePersistedThemePairs();
    await flushPersist();
    await syncCustomPackages();
  }

  /// Writes the editable `.npack.zip` (icons, cutouts, settings) into the
  /// user-selected shared SAF folder so Base and Beta share the same project.
  Future<int?> syncToSharedFolder() async {
    if (!Platform.isAndroid) return null;
    final all = rows
        .where((r) => !r.excluded && r.generatedId != null)
        .toList();
    if (all.isEmpty) return null;
    final m = await _prepareMasters(
      all,
      onlyChanged: false,
      projectArchive: true,
    );
    final z = p.join(
      await AppPaths.I.workDir('zip'),
      'nstudio_shared_pack.npack.zip',
    );
    await zipDirectory(dir: m.dir, zipPath: z);
    final ok = await PlatformService.sharedPackWrite(z);
    if (ok) {
      AppState.I.update(
        () => AppState.I.lastSharedPackMs =
            DateTime.now().millisecondsSinceEpoch,
      );
    }
    return ok ? m.count : null;
  }

  /// Keeps at most the last 3 built pack APKs for 1-tap rollback.
  Future<void> _savePackHistorySnapshot(String apkPath) async {
    try {
      if (!AppPaths.ready) return;
      final dir = Directory(await AppPaths.I.workDir('pack_history'));
      final ts = DateTime.now().millisecondsSinceEpoch;
      await File(apkPath).copy(p.join(dir.path, 'pack_$ts.apk'));
      final files = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.apk'))
          .toList()
        ..sort((a, b) => b.path.compareTo(a.path));
      for (var i = 3; i < files.length; i++) {
        try {
          await files[i].delete();
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Returns up to 3 previous pack APKs (newest first) for 1-tap rollback.
  Future<List<File>> packHistoryApks() async {
    if (!Platform.isAndroid || !AppPaths.ready) return const [];
    final dir = Directory(await AppPaths.I.workDir('pack_history'));
    if (!await dir.exists()) return const [];
    return dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.apk'))
        .toList()
      ..sort((a, b) => b.path.compareTo(a.path));
  }

  /// Re-installs and applies a previously saved pack APK from [apkPath].
  Future<String?> restorePackHistory(String apkPath) async {
    if (!Platform.isAndroid || !File(apkPath).existsSync()) return null;
    _set(S.dpInstallazione, running: true);
    try {
      final shizuku = await PlatformService.shizukuState() == 'granted';
      await PlatformService.devicePackInstall(apkPath, shizuku: shizuku);
      if (!shizuku) {
        _set(S.dpConfermaSistema, running: false);
        return S.dpConfermaSistema;
      }
      final r = await PlatformService.devicePackApply();
      final msg = r['verified'] == true
          ? S.pbPrevVersionRestored
          : S.dpNonVerificato;
      _set(msg, running: false);
      return msg;
    } catch (e) {
      _set(S.errore(e), running: false);
      rethrow;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// [onlyChanged]: only the icons changed since the last export (calendars
  /// are left out, they have no per-icon state).
  /// [projectArchive]: exports `.npack.zip` including pack settings, plate
  /// settings, aliases and manual corrections in `nstudio_pack_project.json`.
  Future<ExportResult?> export({
    bool onlyChanged = false,
    bool projectArchive = false,
    bool asZip = true,
    List<PbRow>? onlyRows,
  }) async {
    final sourceRows =
        onlyRows ??
        rows.where((r) => !r.excluded && r.generatedId != null).toList();
    final all = sourceRows
        .where((r) => !r.excluded && r.generatedId != null)
        .toList();
    final ok = onlyChanged ? all.where(_changedSince).toList() : all;
    if (ok.isEmpty) return null;
    final partial = onlyRows != null;
    // ZIP: one 512 px master per app (+ appfilter.xml and ready cutouts); density folders are made for the APK only
    final m = await _prepareMasters(
      ok,
      onlyChanged: onlyChanged,
      projectArchive: projectArchive,
      partial: partial,
    );
    final icons = m.count;
    final base = onlyChanged
        ? 'N-Studio-pack-modificate'
        : 'N-Studio-pack';
    // the ZIP is named with the pack name, version and date
    final name = exportFileName(
      packName: AppState.I.export.packNameOr(base),
      version: appVersion,
      date: DateTime.now(),
      ext: '',
    );
    final saved = await ExportService.exportDir(
      m.dir,
      name: name,
      zip: asZip,
      zipExt: projectArchive ? '.npack.zip' : '.zip',
    );
    if (saved != null) {
      final snap = AppState.I.packExportSnapshot;
      final now = {for (final r in all) r.original.key: _sig(r)};
      var added = 0, changed = 0;
      if (snap != null) {
        for (final e in now.entries) {
          final old = snap[e.key];
          if (old == null) {
            added++;
          } else if (old != e.value) {
            changed++;
          }
        }
      }
      final removed = snap == null
          ? 0
          : snap.keys.where((k) => !now.containsKey(k)).length;
      _log(
        onlyChanged
            ? S.packLogEsportataSolo(icons)
            : snap == null
            ? S.packLogEsportataPrima(icons)
            : S.packLogEsportata(icons, added, changed, removed),
      );
      final next = onlyChanged
          ? {...?snap, for (final r in ok) r.original.key: _sig(r)}
          : now;
      AppState.I.update(() => AppState.I.packExportSnapshot = next);
    }
    _set(S.pbEsportate(icons));
    return saved;
  }

  /// Exports the full Pack Builder dataset (originals, stored foregrounds,
  /// rendered icons, optional dark/light variants, and portable metadata)
  /// as a `.nip` archive saved via Android SAF (`createDocument`).
  /// Strictly read-only over rows: no edits, no pack apply, no premium gate.
  /// Returns null if the user cancels the save dialog.
  Future<({String saved, String fileName, int count, int sizeBytes, int errors})?>
  exportPackProjectNip({
    String name = 'N-Studio Pack',
    DateTime? now,
  }) async {
    final st = AppState.I;
    final packName = st.export.packNameOr(name);
    final store = AppPaths.ready ? ForegroundStore.shared : null;
    final inputs = <PackNipRowInput>[];
    for (final r in rows) {
      final k = r.original.key;
      final corr = st.packCorrections[k];
      final customEntry = custom[k];
      final treatment = customEntry?['treatment'];
      final gen = r.generatedId != null ? _genById[r.generatedId!] : null;
      final mKey = masterKeyOf(r.original);
      final fgPath = (store != null && store.has(mKey))
          ? store.pathFor(mKey)
          : null;
      final isProtected = isUserCustomized(r);
      final origin = (corr?['customOrigin'] as String?) ??
          (r.custom
              ? 'custom'
              : r.manual
              ? 'manual'
              : r.variant
              ? 'variant'
              : (r.generatedId?.startsWith('studio:') == true
                    ? 'studio'
                    : r.original.alphaForeground
                    ? 'alphaForeground'
                    : r.original.isFresh
                    ? 'fresh'
                    : gen != null
                    ? 'generated'
                    : 'original'));
      final iconPath = customEntry?['path'] ?? gen?.path;
      final darkPath = darkVariantByKey[k] ?? gen?.darkPath;
      final lightPath = lightVariantByKey[k] ?? gen?.lightPath;

      inputs.add(
        PackNipRowInput(
          package: r.original.package,
          label: r.original.label,
          activity: r.original.activity,
          file: r.original.file,
          treatment: treatment,
          protected: isProtected,
          sourceKind: origin,
          calendarDay: r.original.calendarDay,
          originalPath: r.original.path,
          foregroundPath: fgPath,
          iconPath: iconPath,
          darkPath: darkPath,
          lightPath: lightPath,
        ),
      );
    }

    final portableState = <String, Object?>{
      'packName': packName,
      'packMode': st.packMode.name,
      'packPresetId': st.packPresetId,
      'lightDarkIcons': st.export.lightDarkIcons,
      'iconThemeMode': st.export.iconThemeMode.name,
      if (plate != null)
        'plate': {'opacity': plate!.opacity, 'mode': plate!.mode},
    };

    final archive = await buildPackNipArchive(
      packName: packName,
      rows: inputs,
      state: portableState,
      now: now,
    );

    final tmpRoot = await getTemporaryDirectory();
    final work = Directory(
      p.join(tmpRoot.path, 'pack_nip_${DateTime.now().microsecondsSinceEpoch}'),
    )..createSync(recursive: true);
    try {
      final file = File(p.join(work.path, archive.fileName));
      await file.writeAsBytes(archive.bytes, flush: true);
      final saved = await createProjectDocument(file);
      if (saved == null) return null;
      return (
        saved: saved,
        fileName: archive.fileName,
        count: archive.exportedCount,
        sizeBytes: archive.sizeBytes,
        errors: archive.partialErrors.length,
      );
    } finally {
      try {
        work.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}
