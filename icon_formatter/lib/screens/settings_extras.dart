import 'setup_screen.dart';

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app/state.dart';
import '../app/theme.dart';
import '../l10n/strings.dart';
import '../services/diagnostics.dart';
import '../services/extra2_auto_backup.dart';
import '../services/platform_service.dart';
import '../services/update_check.dart';
import '../widgets/common.dart';
import '../widgets/n_components.dart';
import 'settings_whats_new.dart';
import '../app/design_tokens.dart';

/// Automatic backup: the switch asks for a folder; the folder stays until the switch goes off.
class SettingsAutoBackupTile extends StatelessWidget {
  const SettingsAutoBackupTile({super.key});

  Future<void> _pick(BuildContext context) async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: S.extra2BkAutoCartella,
    );
    if (dir == null) return;
    final ok = await folderWritable(dir);
    if (!context.mounted) return;
    if (ok) {
      AppState.I.update(() => AppState.I.autoBackupDir = dir);
    } else {
      showMsg(context, S.extra2BkAutoNonScrivibile, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.I,
      builder: (context, _) {
        final st = AppState.I;
        final dir = st.autoBackupDir;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingSwitch(
              key: const ValueKey('settings-auto-backup'),
              icon: Icons.autorenew_rounded,
              title: S.extra2BkAutoTitolo,
              subtitle: S.extra2BkAutoSub,
              value: dir != null,
              onChanged: (v) {
                if (v) {
                  _pick(context);
                } else {
                  st.update(() => st.autoBackupDir = null);
                }
              },
            ),
            if (dir != null)
              ListTile(
                minTileHeight: kRowMinHeight,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.folder_outlined),
                title: Text(S.extra2BkAutoCartella),
                subtitle: Text(dir),
                onTap: () => _pick(context),
              ),
          ],
        );
      },
    );
  }
}

/// A newer release found at start: a card at the top of Settings until dismissed.
class SettingsUpdateCard extends StatelessWidget {
  const SettingsUpdateCard({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<UpdateInfo?>(
      valueListenable: AppState.I.newRelease,
      builder: (context, info, _) {
        if (info == null) return const SizedBox.shrink();
        final t = context.tokens;
        return Column(
          children: [
            Container(
              key: const ValueKey('settings-update'),
              padding: const EdgeInsets.fromLTRB(
                AppSpace.lg,
                AppSpace.sm,
                AppSpace.xs,
                AppSpace.sm,
              ),
              decoration: BoxDecoration(
                color: t.card,
                borderRadius: BorderRadius.circular(AppRadius.card),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.system_update_alt_rounded,
                    size: 22,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(width: AppSpace.lg),
                  Expanded(
                    child: Text(
                      S.wireNuovaVersione(info.version),
                      style: TextStyle(
                        fontSize: AppType.bodyLarge,
                        color: Palette.text,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => launchUrl(
                      Uri.parse(info.url),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: Text(S.apri),
                  ),
                  IconButton(
                    tooltip: S.chiudi,
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => AppState.I.newRelease.value = null,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpace.lg),
          ],
        );
      },
    );
  }
}

/// Settings > System: the start-up check for a newer release (on by default).
class SettingsUpdateSwitch extends StatelessWidget {
  const SettingsUpdateSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.I,
      builder: (context, _) {
        final st = AppState.I;
        return SettingSwitch(
          key: const ValueKey('settings-check-updates'),
          icon: Icons.system_update_alt_rounded,
          title: S.wireControllaAggiornamenti,
          subtitle: S.wireControllaAggiornamentiSub,
          value: st.checkUpdates,
          onChanged: (v) => st.update(() => st.checkUpdates = v),
        );
      },
    );
  }
}

/// Settings > System: the folder whose new images the Studio imports.
class SettingsWatchFolderTile extends StatelessWidget {
  const SettingsWatchFolderTile({super.key});

  Future<void> _pick(BuildContext context) async {
    final dir = await FilePicker.platform.getDirectoryPath(
      dialogTitle: S.wireScegliCartella,
    );
    if (dir == null || !context.mounted) return;
    try {
      // usable by dart:io only: Android content paths are refused here
      await Directory(dir).list(followLinks: false).take(1).toList();
      AppState.I.update(() => AppState.I.watchDir = dir);
    } catch (_) {
      if (context.mounted)
        showMsg(context, S.wireCartellaNonLeggibile, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppState.I,
      builder: (context, _) {
        final dir = AppState.I.watchDir;
        return NSettingsRow(
          key: const ValueKey('settings-watch-dir'),
          icon: Icons.folder_open_rounded,
          title: S.wireCartellaOsservata,
          subtitle: dir ?? S.wireCartellaOsservataSub,
          onTap: () => _pick(context),
          trailing: dir == null
              ? null
              : IconButton(
                  tooltip: S.wireRimuoviCartella,
                  icon: const Icon(Icons.close_rounded),
                  onPressed: () =>
                      AppState.I.update(() => AppState.I.watchDir = null),
                ),
        );
      },
    );
  }
}

/// "Copia info": a plain-text block for a problem report, on the clipboard.
class SettingsDiagnosticsTile extends StatelessWidget {
  const SettingsDiagnosticsTile({super.key, required this.version});

  final String version;

  static Future<void> copyText(String version) async {
    final st = AppState.I;
    final a = st.appearance;
    final env = Platform.environment;
    String? shizuku;
    bool? pack;
    if (Platform.isAndroid) {
      try {
        shizuku = await PlatformService.shizukuState();
      } catch (_) {}
      try {
        pack = (await PlatformService.activeIconPack()) != null;
      } catch (_) {}
    }
    final text = buildDiagnostics(
      DiagnosticsInput(
        appVersion: version,
        os: '${Platform.operatingSystem} ${Platform.operatingSystemVersion}',
        locale:
            '${a.languageCode} / ${WidgetsBinding.instance.platformDispatcher.locale.toLanguageTag()}',
        style: a.style.name,
        theme: '${a.themeChoice.name} (${a.light ? 'light' : 'dark'})',
        glassQuality: st.glass.quality.name,
        threads: st.threads,
        shizuku: shizuku,
        iconPackActive: pack,
        counts: {
          'presets': st.presets.length,
          'bases': st.bases.length,
          'packCorrections': st.packCorrections.length,
          'processedPackages': st.processedPackages.length,
        },
        redact: [
          for (final k in ['USERNAME', 'USER', 'COMPUTERNAME'])
            if (env[k] != null) env[k]!,
        ],
      ),
    );
    await Clipboard.setData(ClipboardData(text: text));
  }

  @override
  Widget build(BuildContext context) {
    return NSettingsRow(
      key: const ValueKey('settings-diagnostics'),
      icon: Icons.bug_report_outlined,
      title: S.extra2DiagTitolo,
      subtitle: S.extra2DiagSub,
      onTap: () => copyText(version),
    );
  }
}

/// "What is new" in Settings › Info: reopens the notes of this version.
class SettingsWhatsNewTile extends StatelessWidget {
  const SettingsWhatsNewTile({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      key: const ValueKey('settings-whats-new'),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kRowMinHeight),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: () => showWhatsNew(context),
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Row(
              children: [
                Icon(
                  Icons.new_releases_outlined,
                  size: 26,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpace.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        S.extra2NovitaTitolo,
                        style: TextStyle(
                          fontSize: AppType.bodyLarge,
                          fontWeight: FontWeight.w600,
                          color: Palette.text,
                        ),
                      ),
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        S.extra2NovitaSub,
                        style: TextStyle(
                          fontSize: AppType.body,
                          color: Palette.text2,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: Palette.text3,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Replay the tour": opens the first-run tour again.
class SettingsTourTile extends StatelessWidget {
  const SettingsTourTile({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      key: const ValueKey('settings-tour'),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kRowMinHeight),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: () => OnboardingScreen.show(context),
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Row(
              children: [
                Icon(
                  Icons.tour_outlined,
                  size: 26,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: AppSpace.lg),
                Expanded(
                  child: Text(
                    S.tourRivedi,
                    style: TextStyle(
                      fontSize: AppType.bodyLarge,
                      fontWeight: FontWeight.w600,
                      color: Palette.text,
                    ),
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: Palette.text3,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Developer options (unlocked by taps on the version): FPS overlay, cut-out
/// notes and cache, onboarding reset, diagnostics and hiding the group again.
class SettingsDeveloperGroup extends StatefulWidget {
  const SettingsDeveloperGroup({super.key, required this.version});

  final String version;

  @override
  State<SettingsDeveloperGroup> createState() => _SettingsDeveloperGroupState();
}

class _SettingsDeveloperGroupState extends State<SettingsDeveloperGroup> {
  late Future<int> _cacheBytes = AppState.I.cutCacheBytes();

  void _refreshCache() =>
      setState(() => _cacheBytes = AppState.I.cutCacheBytes());

  @override
  Widget build(BuildContext context) {
    final st = AppState.I;
    return ListenableBuilder(
      listenable: st,
      builder: (context, _) => SettingsCard(
        children: [
          SettingSwitch(
            icon: Icons.speed_rounded,
            title: S.devFps,
            subtitle: S.devFpsSub,
            value: st.showFps,
            onChanged: (v) => st.update(() => st.showFps = v),
          ),
          SettingSwitch(
            icon: Icons.notes_rounded,
            title: S.devCutoutNotes,
            subtitle: S.devCutoutNotesSub,
            value: st.devCutoutNotes,
            onChanged: (v) => st.update(() => st.devCutoutNotes = v),
          ),
          if (st.devCutoutNotes)
            FutureBuilder<int>(
              future: _cacheBytes,
              builder: (context, snap) => Padding(
                padding: const EdgeInsets.only(
                  left: AppSpace.lg,
                  right: AppSpace.lg,
                  bottom: AppSpace.sm,
                ),
                child: Text(
                  S.devCacheInfo(
                    ((snap.data ?? 0) / (1024 * 1024)).toStringAsFixed(1),
                  ),
                  style: TextStyle(
                    fontSize: AppType.body,
                    color: context.tokens.text2,
                  ),
                ),
              ),
            ),
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              key: const ValueKey('dev-clear-cache'),
              leading: const Icon(Icons.delete_sweep_outlined),
              title: Text(S.devClearCache),
              subtitle: Text(S.devClearCacheSub),
              onTap: () async {
                if (!await confirm(
                  context,
                  S.eliminare(S.ux3cCutoutTitle),
                  S.fileOriginaliNonVengonoToccati,
                  ok: S.elimina,
                  destructive: true,
                )) {
                  return;
                }
                await st.clearCutCache();
                if (!context.mounted) return;
                _refreshCache();
                showMsg(context, S.devCacheCleared);
              },
            ),
          ),
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              key: const ValueKey('dev-reset-onboarding'),
              leading: const Icon(Icons.restart_alt_rounded),
              title: Text(S.devResetOnboarding),
              subtitle: Text(S.devResetOnboardingSub),
              onTap: () {
                st.update(() => st.setupDone = false);
                showMsg(context, S.devOnboardingReset);
              },
            ),
          ),
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              key: const ValueKey('dev-export'),
              leading: const Icon(Icons.bug_report_outlined),
              title: Text(S.devExport),
              subtitle: Text(S.devExportSub),
              onTap: () => SettingsDiagnosticsTile.copyText(widget.version),
            ),
          ),
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              key: const ValueKey('dev-hide'),
              leading: const Icon(Icons.visibility_off_outlined),
              title: Text(S.devHide),
              subtitle: Text(S.devHideSub),
              onTap: st.hideDeveloperOptions,
            ),
          ),
        ],
      ),
    );
  }
}
