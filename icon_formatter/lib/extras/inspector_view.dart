import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/storage.dart';
import '../l10n/strings.dart';
import '../services/import_service.dart';
import '../services/platform_service.dart';
import '../src/rust/api/engine.dart';
import '../widgets/common.dart'
    show dockPadding, kTouchMin, showMsg, ChipSurface;
import 'extras_logic.dart';
import '../widgets/n_components.dart';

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
  });

  final String name;
  final PackInfo info;

  /// Package names of the apps on this phone.
  final Set<String> installed;

  /// Dynamic calendar entries found in the pack (one per app and day).
  final int calendarCount;

  /// Clock entries found in the pack (`<dynamic-clock>` or clock `<item>`s).
  final int clockCount;

  @override
  State<PackInspectorView> createState() => _PackInspectorViewState();
}

class _PackInspectorViewState extends State<PackInspectorView> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final info = widget.info;
    final density = densityCoverage([for (final i in info.images) i.rel]);
    final unmatched = searchEntries(
      unmatchedEntries(info.appfilterItems, widget.installed),
      _query,
    );
    final packages = {
      for (final i in info.appfilterItems) packageOfComponent(i.component),
    };
    final shown = unmatched.take(_inspectorRowsMax).toList();

    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppSpace.lg,
        AppSpace.lg,
        AppSpace.lg,
        dockPadding(context).bottom,
      ),
      children: [
        _Row(label: S.xtInspName, value: widget.name),
        _Row(label: S.xtInspIcons, value: '${info.images.length}'),
        _Row(label: S.xtInspEntries, value: '${info.appfilterItems.length}'),
        _Row(label: S.xtInspPackages, value: '${packages.length}'),
        _Row(
          label: S.xtInspCalendar,
          value: widget.calendarCount == 0
              ? S.xtInspNone
              : '${widget.calendarCount}',
        ),
        _Row(
          label: S.xtInspClock,
          value: widget.clockCount == 0
              ? S.xtInspClockNo
              : '${widget.clockCount}',
        ),
        _Row(label: S.xtInspMissing, value: '${info.missingDrawables.length}'),
        const SizedBox(height: AppSpace.lg),
        Text(S.xtInspDensity, style: UiText.sectionTitle(context)),
        const SizedBox(height: AppSpace.sm),
        if (density.isEmpty)
          Text(S.xtInspNone, style: TextStyle(color: t.text2))
        else
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.sm,
            children: [
              for (final e in density.entries)
                ChipSurface(
                  key: ValueKey('density-${e.key}'),
                  child: Text('${e.key}: ${e.value}'),
                ),
            ],
          ),
        const SizedBox(height: AppSpace.lg),
        Text(
          S.xtInspUnmatched(unmatched.length),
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
        for (final i in shown)
          ConstrainedBox(
            key: ValueKey('inspector-entry-${i.component}'),
            constraints: const BoxConstraints(minHeight: kTouchMin),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(
                i.component,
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
  String _name = '';
  int _calendar = 0;
  int _clock = 0;
  Set<String> _installed = {};
  bool _busy = false;

  Future<void> _pick() async {
    final path = (await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip', 'apk'],
    ))?.files.firstOrNull?.path;
    if (path == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final work = await AppPaths.I.workDir('inspect');
      final info = await openPack(input: path, workDir: work);
      final cal = await ImportService.calendarIn([path]);
      final clock = await findClockReport(input: path, workDir: work);
      var installed = <String>{};
      try {
        installed = {
          for (final a in await PlatformService.listApps()) a.package,
        };
      } catch (_) {
        // not Android: nothing is installed for this check
      }
      if (!mounted) return;
      setState(() {
        _info = info;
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
          child: NPrimaryButton(
            key: const ValueKey('inspector-pick'),
            onPressed: _busy ? null : _pick,
            icon: Icons.folder_open_rounded,
            label: S.xtInspPick,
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
                  installed: _installed,
                  calendarCount: _calendar,
                  clockCount: _clock,
                ),
        ),
      ],
    );
  }
}
