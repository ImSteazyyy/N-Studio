import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/state.dart';
import '../../app/theme.dart';
import '../../l10n/strings.dart';
import '../../services/platform_service.dart';
import '../../widgets/ignored_apps_sheet.dart';
import '../../widgets/refresh_time_row.dart';
import '../../widgets/common.dart';
import '../../widgets/option_switch_row.dart';
import '../../widgets/pack_rows.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/n_components.dart';
import 'pb_controller.dart';
import '../../app/design_tokens.dart';

/// Android: automatic change detection and launcher refresh helpers.
class AutoSyncCard extends StatefulWidget {
  const AutoSyncCard({super.key, required this.builder});
  final PackBuilderController builder;

  @override
  State<AutoSyncCard> createState() => _AutoSyncCardState();
}

class _AutoSyncCardState extends State<AutoSyncCard> {
  Map<String, dynamic> st = {};
  bool busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(PlatformService.autoSyncClearNotification());
    _load(PlatformService.autoSyncStatus);
  }

  Future<void> _load(Future<Map<String, dynamic>> Function() f) async {
    setState(() => busy = true);
    try {
      final r = await f();
      if (mounted) setState(() => st = r);
    } catch (e) {
      if (mounted) showErr(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Apps the automatic check leaves out; saved on the native side.
  Future<void> _editIgnored() async {
    setState(() => busy = true);
    try {
      final apps = await PlatformService.listApps();
      if (!mounted) return;
      final picked = await showIgnoredAppsSheet(
        context,
        current: ((st['ignored'] as List?) ?? const []).cast<String>(),
        apps: apps,
      );
      if (picked == null || !mounted) return;
      await PlatformService.autoSyncIgnoredSet(picked);
      await _load(PlatformService.autoSyncStatus);
    } catch (e) {
      if (mounted) showErr(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// "Aggiorna giorno": today's day into the installed pack now.
  Future<void> _refreshCalendar() async {
    setState(() => busy = true);
    try {
      final r = await PlatformService.calendarRefreshNow();
      if (!mounted) return;
      final msg = switch (r['state']) {
        'updated' => S.calAggiornato(r['changed'] ?? 0),
        'current' => S.calGiaOggi,
        'no_shizuku' => S.calServeShizuku,
        'error' => S.errore(r['message'] ?? ''),
        _ => S.calNessuno,
      };
      showMsg(
        context,
        msg,
        error: r['state'] == 'error' || r['state'] == 'no_shizuku',
      );
      await _load(PlatformService.autoSyncStatus);
    } catch (e) {
      if (mounted) showErr(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// "Check every": the check interval, picked from a short list.
  Future<void> _pickInterval() async {
    final current = (st['intervalHours'] as num?)?.toInt() ?? 6;
    final h = await showAppSheet<int>(
      context: context,
      builder: (ctx) => SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: AppSpace.sm),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.xl,
                AppSpace.xs,
                AppSpace.xl,
                AppSpace.sm,
              ),
              child: Align(
                alignment: Alignment.center,
                child: Text(
                  S.asOgni,
                  textAlign: TextAlign.center,
                  style: UiText.sheetTitle(context),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
              child: NSegmented<int>(
                segments: [
                  for (final v in const [6, 12, 24]) NSegment(v, S.asOre(v)),
                ],
                selected: current,
                onChanged: (v) => Navigator.pop(ctx, v),
              ),
            ),
          ],
        ),
      ),
    );
    if (h == null || !mounted) return;
    await _load(
      () => PlatformService.autoSyncScheduleSet(h, st['onlyCharging'] == true),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = ((st['pending'] as List?) ?? []).cast<Map>();
    final customPkgs = ((st['customPackages'] as List?) ?? const [])
        .cast<String>()
        .toSet();
    bool isProtectedPending(Map m) {
      if (m['protected'] == true) return true;
      final comp = m['component'] as String? ?? '';
      final pkg = comp.split('/').first;
      return pkg.isNotEmpty &&
          (customPkgs.contains(pkg) ||
              widget.builder.isPackageUserCustomized(pkg));
    }

    final actionablePending = [
      for (final m in pending)
        if (m['change'] != 'disinstallata' && !isProtectedPending(m)) m,
    ];
    final protectedPending = [
      for (final m in pending)
        if (m['change'] != 'disinstallata' && isProtectedPending(m)) m,
    ];
    final last = (st['lastCheck'] as num?)?.toInt() ?? 0;
    final hasCal = (st['calendar'] as Map?)?['has'] == true;
    final ignored = ((st['ignored'] as List?) ?? const []).cast<String>();
    final enabled = st['enabled'] == true;
    final daily = st['calendarDaily'] != false;
    final charging = st['onlyCharging'] == true;
    final interval = (st['intervalHours'] as num?)?.toInt() ?? 6;
    final follow = st['followTheme'] == true;
    final lightDark = AppState.I.export.lightDarkIcons;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionTitle(S.asSezione, top: 0, bottom: 8),
        SettingsCard(
          children: [
            NToggleTile(
              key: const ValueKey('autosync-switch'),
              icon: Icons.sync_rounded,
              title: S.asControlloAuto,
              subtitle: last == 0
                  ? S.asMai
                  : S.asUltimo(
                      DateTime.fromMillisecondsSinceEpoch(last)
                          .toLocal()
                          .toString()
                          .substring(0, 16),
                    ),
              value: enabled,
              onChanged: busy
                  ? null
                  : (v) => _load(() => PlatformService.autoSyncSetEnabled(v)),
            ),
            Opacity(
              key: const ValueKey('autosync-interval-wrap'),
              opacity: enabled ? 1.0 : 0.45,
              child: PackRow(
                key: const ValueKey('autosync-interval'),
                icon: Icons.timer_outlined,
                title: S.asOgni,
                subtitle: enabled ? null : S.asAttivoConAuto,
                onTap: (busy || !enabled) ? null : _pickInterval,
                trailing: PackValue(S.asOre(interval), chevron: enabled),
              ),
            ),
            Opacity(
              key: const ValueKey('autosync-charging-wrap'),
              opacity: enabled ? 1.0 : 0.45,
              child: NToggleTile(
                key: const ValueKey('autosync-charging'),
                icon: Icons.battery_charging_full_rounded,
                title: S.asSoloInCarica,
                subtitle: enabled ? null : S.asAttivoConAuto,
                value: charging,
                onChanged: (busy || !enabled)
                    ? null
                    : (v) => _load(
                        () => PlatformService.autoSyncScheduleSet(interval, v),
                      ),
              ),
            ),
            OptionSwitchRow(
              icon: Icons.palette_outlined,
              title: S.ldFollowTitle,
              subtitle: lightDark ? S.ldFollowSub : S.ldFollowOff,
              value: follow,
              enabled: lightDark && !busy,
              onChanged: (v) => _load(() => PlatformService.followThemeSet(v)),
              switchKey: const ValueKey('autosync-follow-theme'),
            ),
          ],
        ),
        // the pack has calendar apps: today's day, every morning
        if (hasCal) ...[
          const SizedBox(height: AppSpace.xl),
          SectionTitle(S.calGiornaliero, top: 0, bottom: 8),
          SettingsCard(
            children: [
              NToggleTile(
                key: const ValueKey('calendar-daily-switch'),
                icon: Icons.today_rounded,
                title: S.calAggiornamentoGiornaliero,
                subtitle: S.calGiornalieroInfo,
                value: daily,
                onChanged: busy
                    ? null
                    : (v) => _load(() => PlatformService.calendarDailySet(v)),
              ),
              RefreshTimeRow(status: st, busy: busy, load: _load),
            ],
          ),
        ],
        const SizedBox(height: AppSpace.md),
        // actions: two to a row, equal; the quiet row of ignored apps below
        ButtonRows(
          children: [
            if (hasCal)
              ToolButton(
                key: const ValueKey('calendar-refresh-now'),
                icon: Icons.today_rounded,
                label: S.calAggiornaOra,
                onTap: busy ? null : _refreshCalendar,
              ),
            ToolButton(
              key: const ValueKey('autosync-check'),
              icon: Icons.refresh_rounded,
              label: S.asControllaOra,
              onTap: busy
                  ? null
                  : () => _load(PlatformService.autoSyncCheckNow),
            ),
            if (pending.isNotEmpty && actionablePending.isEmpty)
              ToolButton(
                icon: Icons.done_all_rounded,
                label: S.asSegnaViste,
                onTap: busy
                    ? null
                    : () async {
                        await PlatformService.autoSyncClear();
                        await _load(PlatformService.autoSyncStatus);
                      },
              ),
            if (actionablePending.isNotEmpty)
              ToolButton(
                icon: Icons.auto_fix_high_outlined,
                label: S.asRielabora(actionablePending.length),
                onTap: busy || widget.builder.busy
                    ? null
                    : () async {
                        final comps = actionablePending
                            .map((m) => m['component'] as String)
                            .toSet();
                        await widget.builder.addInstalledComponents(comps);
                        // only non-customized apps reported by the change check are rendered again
                        await widget.builder.generateFromOriginals(
                          only: widget.builder.rowsOfComponents(comps),
                          forceFromApp: true,
                          overwriteCustom: false,
                        );
                        final preserved =
                            protectedPending.length +
                            widget.builder.lastSkippedCustomCount;
                        await PlatformService.autoSyncClear(
                          pending.map((m) => m['component'] as String).toList(),
                        );
                        await _load(PlatformService.autoSyncStatus);
                        if (context.mounted && preserved > 0) {
                          showMsg(context, S.asPreservateN(preserved));
                        }
                        // with Shizuku the refreshed pack is re-applied right away
                        final info = await PlatformService.devicePackInfo();
                        if (info['shizuku'] == 'granted' &&
                            info['installed'] == true) {
                          final msg = await widget.builder.applyOnDevice();
                          if (context.mounted && msg != null)
                            showMsg(context, msg);
                        }
                      },
              ),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        SettingsCard(
          children: [
            PackRow(
              key: const ValueKey('autosync-ignored'),
              icon: Icons.visibility_off_outlined,
              title: ignored.isEmpty
                  ? S.wireAppIgnorate
                  : S.wireAppIgnorateN(ignored.length),
              onTap: busy ? null : _editIgnored,
              trailing: Icon(Icons.chevron_right_rounded, color: Palette.text3),
            ),
          ],
        ),
        if (pending.isNotEmpty) ...[
          const SizedBox(height: AppSpace.md),
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.xs),
            child: Text(
              S.asRiepilogoPending(
                actionablePending.length,
                protectedPending.length,
              ),
              key: const ValueKey('autosync-pending-summary'),
              style: TextStyle(
                fontSize: AppType.label,
                fontWeight: FontWeight.w600,
                color: context.tokens.text,
              ),
            ),
          ),
          for (final m in pending.take(6))
            Text(
              isProtectedPending(m)
                  ? '· ${m['label']} — ${m['change']} · ${S.asProtettaTag}'
                  : '· ${m['label']} — ${m['change']}',
              style: TextStyle(fontSize: AppType.label, color: Palette.text2),
            ),
          if (pending.length > 6)
            Text(
              S.asAltre(pending.length - 6),
              style: TextStyle(fontSize: AppType.caption, color: Palette.text3),
            ),
        ],
      ],
    );
  }
}

/// Android: install the pack and select it in the system launcher through
/// Shizuku (DevicePack.kt). Without Shizuku: system installer + manual pick.
class LauncherApplyCard extends StatefulWidget {
  const LauncherApplyCard({super.key, required this.builder});
  final PackBuilderController builder;

  @override
  State<LauncherApplyCard> createState() => _LauncherApplyCardState();
}

class _LauncherApplyCardState extends State<LauncherApplyCard>
    with WidgetsBindingObserver {
  Map<String, dynamic> info = {};
  bool busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refresh();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // changes made in the Shizuku app (start, permission) show up on return
  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) _refresh();
  }

  Future<void> _refresh() async {
    try {
      final r = await PlatformService.devicePackInfo();
      if (!mounted) return;
      setState(() => info = r);
      // the pack was uninstalled since the last look: say so once
      if (r['removed'] == true)
        showMsg(
          context,
          r['selectorReset'] == true ? S.dpRimossoRipristinato : S.dpRimosso,
        );
    } catch (_) {}
  }

  Future<void> _do(Future<String?> Function() f) async {
    setState(() => busy = true);
    try {
      final msg = await f();
      if (mounted && msg != null) showMsg(context, msg);
    } catch (e) {
      if (mounted) showErr(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
      await _refresh();
    }
  }

  /// Puts the previous pack back after a confirm (the same native call as before).
  Future<void> _confirmRestore() async {
    final ok = await confirm(
      context,
      S.ux4RestoreTitle,
      S.ux4RestoreBody,
      ok: S.dpRipristina,
      destructive: true,
    );
    if (!ok) return;
    await _do(
      () async => S.dpRipristinato(await PlatformService.devicePackRestore()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.builder,
      builder: (context, _) {
        final sh = info['shizuku'] as String? ?? 'missing';
        final launcher = info['launcher'];
        final installed = info['version'] != null;
        final (stateText, stateColor, stateIcon) = switch (sh) {
      'granted' => (
        S.dpShizukuOk,
        Palette.ok,
        Icons.check_circle_outline_rounded,
      ),
      'denied' => (
        S.dpShizukuPermesso,
        Palette.warn,
        Icons.warning_amber_rounded,
      ),
      'stopped' => (
        S.dpShizukuNonAttivo,
        Palette.warn,
        Icons.warning_amber_rounded,
      ),
      'old' => (
        S.dpShizukuVecchioBreve,
        Palette.danger,
        Icons.warning_amber_rounded,
      ),
      _ => (
        S.dpShizukuNonInstallato,
        Palette.text2,
        Icons.info_outline_rounded,
      ),
    };
    final working = busy || widget.builder.busy;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.md),
      child: Tile(
        key: const ValueKey('launcher-apply-card'),
        radius: AppRadius.md,
        padding: const EdgeInsets.fromLTRB(
          AppSpace.lg,
          AppSpace.md,
          AppSpace.lg,
          AppSpace.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // header like the other step cards: centred, number badge and title
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Palette.selection.withValues(alpha: 0.16),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '3',
                    style: TextStyle(
                      color: Palette.text,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpace.md),
                Flexible(
                  child: Text(
                    S.dpTitolo,
                    style: TextStyle(
                      fontSize: AppType.bodyLarge,
                      fontWeight: FontWeight.w600,
                      color: Palette.text,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.lg),
            // status rows: Shizuku, pack, launcher; the icon says ok or attention
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.lg,
                vertical: AppSpace.xs,
              ),
              decoration: BoxDecoration(
                color: Palette.fg.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Column(
                children: [
                  PackRow(
                    key: const ValueKey('shizuku-state'),
                    icon: stateIcon,
                    iconColor: stateColor,
                    title: stateText,
                  ),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: Palette.fg.withValues(alpha: 0.06),
                  ),
                  PackRow(
                    icon: installed
                        ? Icons.check_circle_outline_rounded
                        : Icons.info_outline_rounded,
                    iconColor: installed ? Palette.ok : Palette.text2,
                    title: S.dpInfoPack,
                    trailing: PackMuted(
                      installed
                          ? S.dpInfoVersione(info['version'])
                          : S.dpInfoNonInstallato,
                    ),
                  ),
                  Divider(
                    height: 1,
                    thickness: 1,
                    color: Palette.fg.withValues(alpha: 0.06),
                  ),
                  PackRow(
                    icon: launcher != null
                        ? Icons.check_circle_outline_rounded
                        : Icons.warning_amber_rounded,
                    iconColor: launcher != null ? Palette.ok : Palette.warn,
                    title: S.dpInfoLauncher,
                    trailing: PackMuted(launcher ?? S.dpInfoNonTrovato),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpace.md),
            if (info['state'] == 'residual') ...[
              const SizedBox(height: AppSpace.sm),
              Text(
                S.dpResiduo(info['residualVersion']),
                key: const ValueKey('dp-residual'),
                style: TextStyle(fontSize: AppType.label, color: Palette.warn),
              ),
            ],
            const SizedBox(height: AppSpace.md),
            if (working) ...[
              Container(
                key: const ValueKey('dp-progress-box'),
                padding: const EdgeInsets.all(AppSpace.md),
                decoration: BoxDecoration(
                  color: Palette.fg.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.builder.status ?? S.dpCompilazione,
                      style: TextStyle(
                        fontSize: AppType.label,
                        fontWeight: FontWeight.w500,
                        color: Palette.text,
                      ),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: widget.builder.progress,
                        minHeight: 6,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.md),
            ],
            // one full-width column, 10 dp apart: no two actions share a row
            // Primary Apply CTA lives in the top pack management card.
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: _spaced([
                if (sh == 'granted' && info['installed'] == true)
                  NSecondaryButton(
                    key: const ValueKey('dp-restore'),
                    icon: Icons.history_rounded,
                    label: S.dpRipristina,
                    expand: true,
                    onPressed: working ? null : _confirmRestore,
                  ),
                if (sh == 'denied')
                  NSecondaryButton(
                    onPressed: PlatformService.shizukuRequest,
                    label: S.dpConcedi,
                  ),
                if (sh == 'stopped' || sh == 'old')
                  NSecondaryButton(
                    onPressed: PlatformService.openShizuku,
                    label: S.dpApriShizuku,
                  ),
                if (sh == 'granted' && info['state'] == 'residual')
                  NSecondaryButton(
                    key: const ValueKey('dp-cleanup'),
                    icon: Icons.cleaning_services_outlined,
                    label: S.dpPulisciResidui,
                    onPressed: working
                        ? null
                        : () => _do(
                            () async =>
                                await PlatformService.devicePackCleanup()
                                ? S.dpResiduiPuliti
                                : S.dpResiduiRimasti,
                          ),
                  ),
                TextButton(
                  onPressed: () async {
                    if (!await PlatformService.openLauncherPicker())
                      await PlatformService.openHomeSettings();
                  },
                  child: Text(S.dpScegliManuale),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
      },
    );
  }
}

/// Children of a column, 10 dp apart (no empty slot for a missing item).
List<Widget> _spaced(List<Widget> items) => [
  for (var i = 0; i < items.length; i++) ...[
    if (i > 0) const SizedBox(height: AppSpace.md),
    items[i],
  ],
];
