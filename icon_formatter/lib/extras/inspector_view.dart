import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/storage.dart';
import '../l10n/strings.dart';
import '../services/import_service.dart';
import '../services/platform_service.dart';
import '../src/rust/api/engine.dart';
import '../widgets/common.dart'
    show kTouchMin, showMsg, ChipSurface;
import 'extras_logic.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/n_components.dart';
import '../widgets/secondary_dock.dart';

/// Longest list of entries drawn at once; the search narrows it further.
const _inspectorRowsMax = 200;

/// Read-only view of an icon pack: its counts, density, calendar entries and
/// the appfilter entries with no installed app. Nothing is written.
class PackInspectorView extends StatefulWidget {
  const PackInspectorView({
    super.key,
    required this.name,
    required this.info,
    required this.installed,
    required this.calendarCount,
    this.clockCount = 0,
    this.canCompareInstalled = true,
  });

  final String name;
  final PackInfo info;

  /// Package names of the apps on this phone.
  final Set<String> installed;
  final bool canCompareInstalled;

  /// Dynamic calendar entries found in the pack (one per app and day).
  final int calendarCount;

  /// Clock entries found in the pack (`<dynamic-clock>` or clock `<item>`s).
  final int clockCount;

  @override
  State<PackInspectorView> createState() => _PackInspectorViewState();
}

class _PackInspectorViewState extends State<PackInspectorView> {
  String _query = '';
  bool _exporting = false;

  Future<void> _exportReport(List<String> lines) async {
    if (_exporting) return;
    setState(() => _exporting = true);
    try {
      final result = await FilePicker.platform.saveFile(
        dialogTitle: S.devExport,
        fileName: 'n-studio-pack-report.txt',
        type: FileType.custom,
        allowedExtensions: const ['txt'],
        bytes: utf8.encode(lines.join('\n')),
      );
      if (result != null && mounted) showMsg(context, S.bkSalvato);
    } catch (_) {
      if (mounted) showMsg(context, S.esportazioneNonRiuscita, error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final info = widget.info;
    final density = densityCoverage([for (final i in info.images) i.rel]);
    final duplicates = duplicateComponents(info.appfilterItems);
    final missingApps = widget.canCompareInstalled
        ? unmatchedEntries(info.appfilterItems, widget.installed)
        : const <AppfilterItem>[];
    final unmatched = searchEntries(missingApps, _query);
    final packages = {
      for (final i in info.appfilterItems) packageOfComponent(i.component),
    };
    final shown = unmatched.take(_inspectorRowsMax).toList();
    final summary = [
      (S.xtInspName, widget.name),
      (S.xtInspIcons, '${info.images.length}'),
      (S.xtInspEntries, '${info.appfilterItems.length}'),
      (S.xtInspPackages, '${packages.length}'),
      (S.xtInspCalendar, '${widget.calendarCount}'),
      (S.xtInspClock, '${widget.clockCount}'),
      (S.xtInspMissing, '${info.missingDrawables.length}'),
      (S.xtInspDuplicates, '${duplicates.length}'),
    ];
    final hasDetails =
        duplicates.isNotEmpty || info.missingDrawables.isNotEmpty;

    final reportLines = <String>[
      for (final (label, value) in summary) '$label: $value',
      for (final entry in density.entries) '${entry.key}: ${entry.value}',
      if (duplicates.isNotEmpty) '\n${S.xtInspDuplicates}',
      for (final entry in duplicates.entries)
        '${entry.key}: ${entry.value.join(', ')}',
      if (info.missingDrawables.isNotEmpty) '\n${S.xtInspMissing}',
      ...info.missingDrawables,
      if (widget.canCompareInstalled) ...[
        '\n${S.xtInspUnmatched(missingApps.length)}',
        for (final entry in missingApps) entry.component,
      ],
    ];

    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.sm,
            AppSpace.lg,
            secondaryDockScrollBottom(context),
          ),
          children: [
            // Create 6 · 2x2 KPI tiles matching the approved mockup.
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.05,
              children: [
                _KpiTile(label: S.xtInspIcons, value: '${info.images.length}'),
                _KpiTile(
                  label: S.xtInspMissing,
                  value: '${info.missingDrawables.length}',
                  alert: info.missingDrawables.isNotEmpty,
                ),
                _KpiTile(
                  label: S.xtInspCalendar,
                  value: '${widget.calendarCount}',
                ),
                _KpiTile(
                  label: S.xtInspDuplicates,
                  value: '${duplicates.length}',
                  alert: duplicates.isNotEmpty,
                ),
              ],
            ),
            SheetSectionLabel(S.xtInspName),
            SheetGroupedList(
              children: [
                for (final (label, value) in summary)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _Row(label: label, value: value),
                  ),
              ],
            ),
        if (hasDetails) ...[
          if (duplicates.isNotEmpty)
            ExpansionTile(
              title: Text(S.xtInspDuplicates),
              children: [
                for (final entry in duplicates.entries.take(_inspectorRowsMax))
                  ListTile(
                    title: Text(entry.key),
                    subtitle: Text(entry.value.join(', ')),
                  ),
              ],
            ),
          if (info.missingDrawables.isNotEmpty)
            ExpansionTile(
              title: Text(S.xtInspMissing),
              children: [
                for (final drawable in info.missingDrawables.take(
                  _inspectorRowsMax,
                ))
                  ListTile(title: Text(drawable)),
              ],
            ),
        ],
        SheetSectionLabel(S.xtInspDensity),
        if (density.isEmpty)
          Text(
            S.xtInspNone,
            textAlign: TextAlign.center,
            style: TextStyle(color: t.text2),
          )
        else
          SheetGroupedList(
            children: [
              for (final e in density.entries)
                Padding(
                  key: ValueKey('density-${e.key}'),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: _Row(label: e.key, value: '${e.value}'),
                ),
            ],
          ),
        if (widget.canCompareInstalled) ...[
          const SizedBox(height: AppSpace.lg),
          Text(
            S.xtInspUnmatched(missingApps.length),
            style: UiText.sectionTitle(context),
          ),
          const SizedBox(height: AppSpace.sm),
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kTouchMin),
            child: TextField(
              key: const ValueKey('inspector-search'),
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: S.xtInspSearch,
                prefixIcon: const Icon(Icons.search_rounded),
              ),
            ),
          ),
          const SizedBox(height: AppSpace.sm),
          if (shown.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
              child: Text(S.xtInspNoResult, style: TextStyle(color: t.text2)),
            ),
          for (final (index, item) in shown.indexed)
            ConstrainedBox(
              key: ValueKey('inspector-entry-$index-${item.component}'),
              constraints: const BoxConstraints(minHeight: kTouchMin),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  item.component,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.text2, fontSize: AppType.body),
                ),
              ),
            ),
          if (unmatched.length > shown.length)
            Text(
              S.xtInspMore(unmatched.length - shown.length),
              style: TextStyle(color: t.text3),
            ),
        ],
      ],
    ),
        Positioned(
          left: AppSpace.lg,
          right: AppSpace.lg,
          bottom: secondaryDockBottom(context),
          child: SecondaryDock(
            centerKey: const ValueKey('inspector-report'),
            centerIcon: Icons.save_alt_rounded,
            centerLabel: S.devExport,
            centerActive: true,
            centerBusy: _exporting,
            onCenterTap: _exporting ? null : () => _exportReport(reportLines),
            moreTooltip: S.altreAzioni,
            onMoreTap: () => showMenuSheet<void>(
              context,
              title: S.xtInspTitle,
              rows: (sheet) => [
                for (final (label, value) in summary.take(4))
                  MenuRow(
                    icon: Icons.info_outline_rounded,
                    title: '$label · $value',
                    onTap: () => Navigator.of(sheet).pop(),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.label,
    required this.value,
    this.alert = false,
  });

  final String label;
  final String value;
  final bool alert;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SheetCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: t.text2),
          ),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: alert ? t.danger : t.text,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kTouchMin),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: TextStyle(color: context.tokens.text2)),
          ),
          const SizedBox(width: AppSpace.sm),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// Picks a pack (.zip or .apk), reads it and shows [PackInspectorView].
class PackInspectorPage extends StatefulWidget {
  const PackInspectorPage({super.key});

  @override
  State<PackInspectorPage> createState() => _PackInspectorPageState();
}

class _PackInspectorPageState extends State<PackInspectorPage> {
  PackInfo? _info;
  String? _path;
  String _name = '';
  int _calendar = 0;
  int _clock = 0;
  Set<String>? _installed;
  bool _busy = false;

  Future<void> _pick({bool rescan = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final path = rescan
          ? _path
          : (await FilePicker.platform.pickFiles(
              type: FileType.custom,
              allowedExtensions: ['zip', 'apk'],
            ))?.files.firstOrNull?.path;
      if (path == null || !mounted) return;
      final work = await AppPaths.I.workDir('inspect');
      final info = await openPack(input: path, workDir: work);
      final cal = await ImportService.calendarIn([path]);
      final clock = await findClockReport(input: path, workDir: work);
      Set<String>? installed;
      try {
        installed = {
          for (final a in await PlatformService.listApps()) a.package,
        };
      } catch (_) {
        // The installed-app catalog is unavailable outside Android.
      }
      if (!mounted) return;
      setState(() {
        _info = info;
        _path = path;
        _name = path.split(RegExp(r'[\\/]')).last;
        _calendar = cal.length;
        _clock = clock.dynamic_ > 0 ? clock.dynamic_ : clock.clockItems;
        _installed = installed;
      });
    } catch (_) {
      if (mounted) showMsg(context, S.xtInspErr, error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpace.lg),
          child: Row(
            children: [
              Expanded(
                child: NPrimaryButton(
                  key: const ValueKey('inspector-pick'),
                  onPressed: _busy ? null : _pick,
                  busy: _busy,
                  icon: Icons.folder_open_rounded,
                  label: S.xtInspPick,
                ),
              ),
              if (_path != null) ...[
                const SizedBox(width: AppSpace.sm),
                IconButton(
                  key: const ValueKey('inspector-rescan'),
                  onPressed: _busy ? null : () => _pick(rescan: true),
                  icon: const Icon(Icons.refresh_rounded),
                  tooltip: S.asControllaOra,
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: info == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.xl),
                    child: Text(
                      S.xtInspHint,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: context.tokens.text2),
                    ),
                  ),
                )
              : PackInspectorView(
                  name: _name,
                  info: info,
                  installed: _installed ?? const {},
                  canCompareInstalled: _installed != null,
                  calendarCount: _calendar,
                  clockCount: _clock,
                ),
        ),
      ],
    );
  }
}
