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
      if (r['verified'] == true) _log(S.packLogApplicato(n, v));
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

  /// [onlyChanged]: only the icons changed since the last export (calendars
  /// are left out, they have no per-icon state).
  Future<ExportResult?> export({bool onlyChanged = false}) async {
    final all = rows
        .where((r) => !r.excluded && r.generatedId != null)
        .toList();
    final ok = onlyChanged ? all.where(_changedSince).toList() : all;
    if (ok.isEmpty) return null;
    final variants = await _lightDarkVariants(ok);
    final apps = [
      ...await _packEntries(ok, variants: variants),
      if (!onlyChanged) ..._calendarApps,
      if (!onlyChanged) ...await _clockApps(),
    ];
    // ZIP: one 512 px master per app; the density folders are made for the APK only
    final m = await ExportService.writeMasters(apps, await AppPaths.I.workDir('masters'));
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
      zip: true,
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
}
