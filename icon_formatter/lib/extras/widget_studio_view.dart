import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../widgets/n_components.dart';

import '../app/design_tokens.dart';
import '../l10n/strings.dart';
import '../screens/pack/pb_controller.dart';
import '../screens/pack/pb_model.dart';
import '../services/platform_service.dart';
import '../widgets/common.dart' show IconImage, dockPadding;
import 'extras_logic.dart';

/// Most apps the Quick apps widget shows (a 3 by 2 grid in the widget).
const widgetQuickMax = 6;

/// Widget Studio: the two N-Studio home-screen widgets, a live preview of each,
/// the choice of the Quick apps, and the button that adds a widget to the home.
/// Only exclusive widgets: nothing here copies a clock, weather or battery widget.
class WidgetStudioPage extends StatefulWidget {
  const WidgetStudioPage({super.key});

  @override
  State<WidgetStudioPage> createState() => _WidgetStudioPageState();
}

class _WidgetStudioPageState extends State<WidgetStudioPage> {
  final _c = PackBuilderController.I;

  /// Quick apps in the order chosen; restored from the saved widget config.
  List<PbRow> _picks = [];
  int _pending = 0;

  /// Shown when the launcher refused to place a widget, or cannot place one.
  bool _showHowTo = false;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid && _c.rows.isEmpty) _c.loadCatalog();
    _load();
  }

  Future<void> _load() async {
    final state = await PlatformService.widgetState();
    final supported = await PlatformService.widgetPinSupported();
    if (!mounted) return;
    final saved = ((state['apps'] as List?) ?? const []).cast<Map>();
    setState(() {
      _picks = [
        for (final app in saved)
          ?_rowFor(app['pkg'] as String? ?? '', app['act'] as String? ?? ''),
      ];
      _pending = (state['pending'] as int?) ?? 0;
      _showHowTo = !supported;
    });
  }

  PbRow? _rowFor(String package, String activity) {
    for (final row in _c.rows) {
      if (row.original.package == package &&
          row.original.activity == activity) {
        return row;
      }
    }
    return null;
  }

  /// Apps the launcher shows: the pack's rows that are not excluded.
  List<PbRow> get _apps => [
    for (final r in _c.rows)
      if (!r.excluded) r,
  ];

  int get _matched => _apps.where((r) => r.state == PbState.confident).length;

  void _toggle(PbRow row) => setState(() {
    _picks = dockToggle(_picks, row, widgetQuickMax);
    _saved = false;
  });

  Future<Uint8List?> _iconBytes(PbIcon icon) async {
    if (icon.bytes != null) return icon.bytes;
    final path = icon.path;
    if (path == null) return null;
    try {
      return await File(path).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  Future<void> _save() async {
    final icons = <Uint8List?>[];
    for (final row in _picks) {
      icons.add(await _iconBytes(row.original));
    }
    final state = await PlatformService.widgetSaveConfig(
      apps: [
        for (final row in _picks)
          {
            'pkg': row.original.package,
            'act': row.original.activity,
            'label': row.original.label,
          },
      ],
      icons: icons,
      matched: _matched,
      total: _apps.length,
    );
    if (!mounted) return;
    setState(() {
      _pending = (state['pending'] as int?) ?? _pending;
      _saved = true;
    });
  }

  Future<void> _pin(String kind) async {
    final added = await PlatformService.widgetPin(kind);
    if (!mounted) return;
    setState(() => _showHowTo = !added);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final apps = _apps;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        AppSpace.lg,
        AppSpace.lg,
        AppSpace.lg,
        dockPadding(context).bottom,
      ),
      children: [
        Text(
          S.wsIntro,
          style: TextStyle(fontSize: AppType.body, color: t.text2),
        ),
        const SizedBox(height: AppSpace.lg),
        _WidgetSection(
          title: S.wsStatusTitle,
          subtitle: S.wsStatusSub,
          preview: _StatusPreview(
            matched: _matched,
            total: apps.length,
            pending: _pending,
          ),
          pinKey: const ValueKey('ws-pin-status'),
          onPin: () => _pin('status'),
        ),
        const SizedBox(height: AppSpace.lg),
        _WidgetSection(
          key: const ValueKey('ws-quick-card'),
          title: S.wsQuickTitle,
          subtitle: S.wsQuickSub,
          preview: _QuickPreview(picks: _picks),
          pinKey: const ValueKey('ws-pin-quick'),
          onPin: () => _pin('quick'),
        ),
        if (_showHowTo) ...[
          const SizedBox(height: AppSpace.sm),
          Text(
            S.wsHowTo,
            key: const ValueKey('ws-howto'),
            style: TextStyle(fontSize: AppType.body, color: t.text2),
          ),
        ],
        const SizedBox(height: AppSpace.xl),
        Text(S.wsPickTitle, style: UiText.sectionTitle(context)),
        const SizedBox(height: AppSpace.xs),
        Text(
          '${S.wsPicked(_picks.length, widgetQuickMax)}. ${S.wsPickHint}',
          style: TextStyle(fontSize: AppType.label, color: t.text2),
        ),
        const SizedBox(height: AppSpace.sm),
        if (apps.isEmpty)
          Text(
            S.wsNoApps,
            key: const ValueKey('ws-no-apps'),
            style: TextStyle(color: t.text2),
          )
        else
          SizedBox(
            height: 320,
            child: ListView.builder(
              key: const ValueKey('ws-pick-list'),
              itemCount: apps.length,
              itemBuilder: (_, i) {
                final row = apps[i];
                final picked = _picks.contains(row);
                return CheckboxListTile(
                  key: ValueKey('ws-pick-${row.original.id}'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.trailing,
                  secondary: SizedBox(
                    width: 32,
                    height: 32,
                    child: IconImage(
                      bytes: row.original.bytes,
                      path: row.original.path,
                    ),
                  ),
                  title: Text(
                    row.original.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  value: picked,
                  onChanged: (!picked && _picks.length >= widgetQuickMax)
                      ? null
                      : (_) => _toggle(row),
                );
              },
            ),
          ),
        const SizedBox(height: AppSpace.lg),
        NPrimaryButton(
          key: const ValueKey('ws-save'),
          onPressed: _picks.isEmpty ? null : _save,
          icon: Icons.save_rounded,
          label: S.wsSave,
        ),
        if (_saved)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.sm),
            child: Text(
              S.wsSaved,
              key: const ValueKey('ws-saved'),
              style: TextStyle(color: t.text2),
            ),
          ),
      ],
    );
  }
}

/// One widget: its title, the preview drawn like the home-screen widget, and the add button.
class _WidgetSection extends StatelessWidget {
  const _WidgetSection({
    super.key,
    required this.title,
    required this.subtitle,
    required this.preview,
    required this.pinKey,
    required this.onPin,
  });

  final String title;
  final String subtitle;
  final Widget preview;
  final Key pinKey;
  final VoidCallback onPin;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: UiText.sectionTitle(context)),
        const SizedBox(height: AppSpace.xs),
        Text(
          subtitle,
          style: TextStyle(fontSize: AppType.label, color: t.text2),
        ),
        const SizedBox(height: AppSpace.sm),
        preview,
        const SizedBox(height: AppSpace.sm),
        NSecondaryButton(
          key: pinKey,
          onPressed: onPin,
          icon: Icons.add_to_home_screen_rounded,
          label: S.wsAddHome,
        ),
      ],
    );
  }
}

/// Card look of the home-screen widgets (AppRadius.lg, AppSpace.lg, colours from the tokens).
class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(AppSpace.lg),
    decoration: BoxDecoration(
      color: context.tokens.card,
      borderRadius: BorderRadius.circular(AppRadius.lg),
    ),
    child: child,
  );
}

class _StatusPreview extends StatelessWidget {
  const _StatusPreview({
    required this.matched,
    required this.total,
    required this.pending,
  });

  final int matched;
  final int total;
  final int pending;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            S.wsStatusTitle,
            style: TextStyle(fontSize: AppType.label, color: t.text2),
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            S.wsPreviewCount(matched, total),
            style: UiText.sheetTitle(context),
          ),
          const SizedBox(height: AppSpace.xxs),
          Text(
            S.wsPreviewPending(pending),
            style: TextStyle(fontSize: AppType.body, color: t.text2),
          ),
          const SizedBox(height: AppSpace.sm),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.md,
              vertical: AppSpace.xs,
            ),
            decoration: BoxDecoration(
              color: t.raised,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Text(
              S.wsPreviewRefresh,
              style: TextStyle(fontSize: AppType.body, color: t.text),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuickPreview extends StatelessWidget {
  const _QuickPreview({required this.picks});

  final List<PbRow> picks;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (picks.isEmpty) {
      return _Card(
        child: Text(
          S.wsPreviewEmpty,
          style: TextStyle(fontSize: AppType.body, color: t.text2),
        ),
      );
    }
    Widget slot(int i) => Expanded(
      child: AspectRatio(
        aspectRatio: 1,
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.xs),
          child: i < picks.length
              ? IconImage(
                  bytes: picks[i].original.bytes,
                  path: picks[i].original.path,
                )
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.raised,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                ),
        ),
      ),
    );
    return _Card(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var row = 0; row < 2; row++)
            Row(
              children: [for (var col = 0; col < 3; col++) slot(row * 3 + col)],
            ),
        ],
      ),
    );
  }
}
