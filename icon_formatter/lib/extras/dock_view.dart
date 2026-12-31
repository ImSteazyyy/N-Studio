import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../l10n/strings.dart';
import '../screens/pack/pb_model.dart';
import '../widgets/common.dart' show kTouchMin;
import '../widgets/menu_sheet.dart';
import '../widgets/n_components.dart';
import '../widgets/secondary_dock.dart';
import 'extras_logic.dart';

/// Smart Dock Customizer: pick up to [dockMaxSlots] apps, order them, see them
/// on a mock dock with the pack's icons, then render just those apps.
class DockCustomizerView extends StatefulWidget {
  const DockCustomizerView({
    super.key,
    required this.apps,
    required this.generated,
    required this.onApply,
    this.busy = false,
  });

  /// Every app row that can go on the dock (excluded rows are skipped here).
  final List<PbRow> apps;

  /// Icons already rendered for the pack: shown on the mock dock when present.
  final List<PbIcon> generated;

  /// Renders the picked apps with the current plate (see PackBuilderController.renderPicked).
  final Future<void> Function(List<PbRow> picked) onApply;

  final bool busy;

  @override
  State<DockCustomizerView> createState() => _DockCustomizerViewState();
}

class _DockCustomizerViewState extends State<DockCustomizerView> {
  int _slots = dockDefaultSlots;
  List<PbRow> _picks = [];

  List<PbRow> get _choices => [
    for (final r in widget.apps)
      if (!r.excluded) r,
  ];

  /// The rendered icon of a row when the pack has one, else its launcher icon.
  Widget _icon(PbRow r, double size) {
    final g = widget.generated.where((g) => g.id == r.generatedId).firstOrNull;
    return (g ?? r.original).image(size: size);
  }

  void _toggle(PbRow r) =>
      setState(() => _picks = dockToggle(_picks, r, _slots));

  void _setSlots(int n) => setState(() {
    _slots = n;
    if (_picks.length > n) _picks = _picks.take(n).toList();
  });

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final choices = _choices;
    final full = _picks.length >= _slots;
    final hasPicks = _picks.isNotEmpty;
    return Stack(
      children: [
        ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.lg,
            AppSpace.lg,
            secondaryDockScrollBottom(context),
          ),
          children: [
        SheetSectionLabel(S.xtDockSlots),
        NSegmented<int>(
          segments: [
            for (var n = dockMinSlots; n <= dockMaxSlots; n++)
              NSegment(n, '$n', key: ValueKey('dock-slots-$n')),
          ],
          selected: _slots,
          onChanged: _setSlots,
        ),
        const SizedBox(height: AppSpace.md),
        // mock dock: the plate of the pack, one slot per chosen app
        SheetCard(
          key: const ValueKey('dock-preview'),
          padding: const EdgeInsets.all(AppSpace.md),
          radius: 20,
          child: Row(
            children: [
              for (var i = 0; i < _slots; i++)
                Expanded(
                  child: Center(
                    child: i < _picks.length
                        ? _icon(_picks[i], 48)
                        : SizedBox(
                            width: 48,
                            height: 48,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                  AppRadius.md,
                                ),
                                color: t.text3.withValues(alpha: 0.12),
                              ),
                            ),
                          ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpace.lg),
        SheetSectionLabel(S.xtDockOrder),
        if (_picks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
            child: Text(
              S.xtDockNone,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.text2, fontSize: AppType.label),
            ),
          )
        else
          ReorderableListView(
            key: const ValueKey('dock-order'),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            onReorderItem: (from, to) =>
                setState(() => _picks = dockMove(_picks, from, to)),
            children: [
              for (var i = 0; i < _picks.length; i++)
                ConstrainedBox(
                  key: ValueKey('dock-pick-${_picks[i].original.key}'),
                  constraints: const BoxConstraints(minHeight: kTouchMin),
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: _icon(_picks[i], 36),
                    title: Text(
                      _picks[i].original.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: ReorderableDragStartListener(
                      index: i,
                      child: const SizedBox(
                        width: kTouchMin,
                        height: kTouchMin,
                        child: Icon(Icons.drag_handle_rounded),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        const SizedBox(height: AppSpace.lg),
        SheetSectionLabel(S.xtDockPick),
        if (choices.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
            child: Text(
              S.xtNoApps,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.text2),
            ),
          )
        else
          SheetGroupedList(
            children: [
              for (final r in choices)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 50),
                  child: Material(
                    type: MaterialType.transparency,
                    child: CheckboxListTile(
                      key: ValueKey('dock-choice-${r.original.key}'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.lg,
                      ),
                      controlAffinity: ListTileControlAffinity.trailing,
                      secondary: _icon(r, 34),
                      title: Text(
                        r.original.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      value: _picks.contains(r),
                      // a full dock takes no more apps: only the ones on it can be unticked
                      onChanged: (!full || _picks.contains(r)) && !widget.busy
                          ? (_) => _toggle(r)
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
        Positioned(
          left: AppSpace.lg,
          right: AppSpace.lg,
          bottom: secondaryDockBottom(context),
          child: SecondaryDock(
            leadingIcon: Icons.clear_all_rounded,
            leadingTooltip: S.svuota,
            onLeadingTap: !hasPicks || widget.busy
                ? null
                : () => setState(() => _picks = []),
            centerKey: const ValueKey('dock-apply'),
            centerIcon: Icons.auto_awesome_outlined,
            centerLabel: hasPicks
                ? '${S.pbApplicaBreve} · ${_picks.length}'
                : S.pbApplicaBreve,
            centerActive: hasPicks,
            centerBusy: widget.busy,
            onCenterTap: widget.busy || !hasPicks
                ? null
                : () => widget.onApply(_picks),
            moreTooltip: S.xtDockSlots,
            onMoreTap: () => showMenuSheet<void>(
              context,
              title: S.xtDockSlots,
              rows: (sheet) => [
                for (var n = dockMinSlots; n <= dockMaxSlots; n++)
                  MenuRow(
                    icon: n == _slots
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_off_rounded,
                    title: '$n',
                    onTap: () {
                      Navigator.of(sheet).pop();
                      _setSlots(n);
                    },
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
