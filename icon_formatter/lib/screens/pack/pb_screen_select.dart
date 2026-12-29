part of 'pb_screen.dart';

// Icons tab = the Pack builder with the selection mode of the former "Your apps".
//
// Capability map (Your apps -> Icons tab):
// - Installed-app catalogue, app icons, search: Step 1 and the pinned search
//   (already in the Pack builder).
// - Hide system apps / only unprocessed apps: the Matched and Missing sections
//   (an app with no icon is Missing; "Excluded" hides the rest).
// - Multi-select, select all, select per section: Select button, tap on a card,
//   "Select" in each section title (this file, pb_screen_rows.dart, pb_screen.dart).
// - Process selected apps: "Generate" in the selection bar, which renders only
//   the picked rows through PackBuilderController.generateFromOriginals(only:).
// - Customise style (shared style sheet): "Customise style" in the selection bar.
//   The sheet writes the pack style (packMode, packPresetId), so it applies to
//   every icon the pack renders, the picked ones included.
// - Long-press preview and per-app tweaks: long-press menu and details sheet.
// - Export ZIP / folder / PNG / share: the Pack export card (unchanged).
// - Saved app lists: not carried over in this step; the data stays in AppState.
// - Per-app style overrides of Your apps: not carried over (the style is per pack).
// - Source badge (pack / generated / manual) and the "fresh" notice: on each card.
// - Calendar rows: the "Dynamic" section, as before.
//
// See docs/UNIFIED_VIEW.md for the full table.

extension _PbScreenSelect on _PackBuilderScreenState {
  /// Rows the selection bar acts on: the picked ones that are not excluded.
  List<PbRow> _pickedRows() => [
    for (final r in c.rows)
      if (picks.contains(r.original.id) && !r.excluded) r,
  ];

  void _togglePick(PbRow r) => rebuildScreen(() {
    final id = r.original.id;
    if (!picks.remove(id)) picks.add(id);
  });

  /// Section title in selection mode: ticks every row of the section, or clears them.
  void _pickSection(List<PbRow> rows) => rebuildScreen(() {
    final all =
        rows.isNotEmpty && rows.every((r) => picks.contains(r.original.id));
    for (final r in rows) {
      all ? picks.remove(r.original.id) : picks.add(r.original.id);
    }
  });

  void _endSelect() {
    navSwapped.value = false;
    rebuildScreen(() {
      selecting = false;
      picks.clear();
    });
  }

  /// The pill came back (the shell left this section): a selection still open ends with it.
  void _onNavSwap() {
    if (!navSwapped.value && selecting) _endSelect();
  }

  /// Selection starts: the selection bar takes the nav pill's slot.
  void _beginSelect() {
    navSwapped.value = true;
    rebuildScreen(() => selecting = true);
  }

  Future<void> _customise() async {
    await showStyleSheet(context, c: styleCtl, showModes: false);
  }

  /// Renders the picked apps with the current pack style, skipping
  /// user-customized icons and reporting how many were preserved.
  Future<void> _processPicked() async {
    final rows = _pickedRows();
    if (rows.isEmpty) {
      showMsg(context, S.ux3uPickFirst, warning: true);
      return;
    }
    await _run(() async {
      await c.generateFromOriginals(
        only: rows,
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
  }

  void _setPickedExcluded(bool v) {
    final rows = _pickedRows();
    if (rows.isEmpty) {
      showMsg(context, S.ux3uPickFirst, warning: true);
      return;
    }
    c.setExcludedMany(rows, v);
  }

  /// The bottom bar while selecting: count and select-all on the left, the
  /// main action in the middle, the rest in "Altro".
  Widget _selectionBar(List<PbRow> shown) {
    final picked = _pickedRows().length;
    final allShown =
        shown.isNotEmpty && shown.every((r) => picks.contains(r.original.id));
    final allExcluded =
        _pickedRows().isNotEmpty && _pickedRows().every((r) => r.excluded);
    final busy = c.busy;
    return FloatingBarSlot(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ActionBar(
            leading: Tooltip(
              message: S.ux3uSelCount(picked),
              child: NSecondaryButton(
                key: const ValueKey('pb-sel-all'),
                onPressed: shown.isEmpty ? null : () => _pickSection(shown),
                icon: allShown
                    ? Icons.check_box_rounded
                    : Icons.check_box_outline_blank_rounded,
                // "N selected" in words; the label scales down rather than cut at 360 dp
                label: S.ux3uSelCount(picked),
              ),
            ),
            primary: NPrimaryButton(
              key: const ValueKey('pb-generate-picked'),
              // a tap while a batch runs says so, instead of doing nothing
              onPressed: picked == 0
                  ? null
                  : busy
                  ? () => showMsg(context, S.elaborazione, warning: true)
                  : _processPicked,
              icon: Icons.auto_fix_high_outlined,
              label: picked == 0 ? S.ux3uGenerateNone : S.ux3uGenerate(picked),
            ),
            more: [
              MoreAction(
                Icons.tune_rounded,
                S.ux3uCustomise,
                S.ux3uCustomiseSub,
                busy ? null : _customise,
              ),
              MoreAction(
                Icons.inventory_2_outlined,
                S.pbExportSelTitle,
                S.pbExportSelSub,
                busy || picked == 0
                    ? null
                    : () async {
                        final r = await c.export(
                          projectArchive: true,
                          onlyRows: _pickedRows(),
                        );
                        if (mounted && r != null) showMsg(context, r.message);
                      },
              ),
              MoreAction(
                allExcluded
                    ? Icons.check_circle_outline_rounded
                    : Icons.block_rounded,
                allExcluded ? S.ux3uInclude : S.ux3uExclude,
                S.ux3uExcludeSub,
                busy ? null : () => _setPickedExcluded(!allExcluded),
              ),
              MoreAction(
                Icons.delete_sweep_outlined,
                S.pbResetPack,
                S.pbResetPackTitle,
                busy
                    ? null
                    : () async {
                        if (await confirm(
                          context,
                          S.pbResetPackTitle,
                          S.pbResetPackBody,
                          ok: S.elimina,
                          destructive: true,
                        )) {
                          await _run(c.resetPack);
                        }
                      },
                destructive: true,
              ),
              MoreAction(
                Icons.close_rounded,
                S.ux3uDone,
                S.ux3uDoneSub,
                _endSelect,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
