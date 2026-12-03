part of 'pb_screen.dart';

extension _PbScreenRows on _PackBuilderScreenState {
  Widget _card(PbRow r) {
    final t = context.tokens;
    final g = c.generatedById(r.generatedId);
    final picked = picks.contains(r.original.id);
    final st = r.state;
    final stColor = _color(st);
    final stLabel = _label(st);
    final variantPath = c.previewVariantPath(r, dark: previewDark);

    Widget iconBox() {
      final Widget img = variantPath != null
          ? SizedBox(
              width: 44,
              height: 44,
              child: IconImage(path: variantPath),
            )
          : (g?.image(size: 44) ??
                Icon(
                  Icons.add_photo_alternate_outlined,
                  color: t.text3,
                  size: 24,
                ));
      return Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(
          color: pbPreviewFill(previewDark),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: !previewDark
                ? Colors.black.withValues(alpha: 0.08)
                : t.text3.withValues(alpha: 0.14),
          ),
        ),
        child: Center(child: img),
      );
    }

    Widget actionBtn({
      required IconData icon,
      required VoidCallback? onTap,
      bool destructive = false,
    }) => Expanded(
      child: Material(
        color: t.control,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: SizedBox(
            height: 34,
            child: Icon(
              icon,
              size: 16,
              color: onTap == null
                  ? t.text3
                  : (destructive ? t.danger : t.text2),
            ),
          ),
        ),
      ),
    );

    return Container(
      key: ValueKey('pb-card-${r.original.id}'),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(
          color: picked
              ? t.accentRed
              : t.text3.withValues(alpha: 0.14),
          width: picked ? 1.5 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Builder(
        builder: (cctx) => InkWell(
          borderRadius: BorderRadius.circular(AppRadius.card),
          onTap: selecting ? () => _togglePick(r) : () => _details(r),
          onLongPress: () => _menu(r, anchorOf(cctx)),
          onSecondaryTap: () => _menu(r, anchorOf(cctx)),
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    iconBox(),
                    const SizedBox(width: AppSpace.xs),
                    if (picked)
                      Icon(
                        Icons.check_circle_rounded,
                        size: 20,
                        color: t.accentRed,
                      )
                    else
                      Flexible(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.sm,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: stColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            stLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: AppType.caption,
                              fontWeight: FontWeight.w600,
                              color: stColor,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: AppSpace.sm),
                Text(
                  c.nameOf(r),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppType.body,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  r.original.package.isNotEmpty
                      ? r.original.package
                      : r.reason,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppType.caption,
                    color: t.text3,
                  ),
                ),
                const Spacer(),
                Row(
                  children: [
                    actionBtn(
                      icon: st == PbState.missing
                          ? Icons.add_rounded
                          : Icons.compare_arrows_rounded,
                      onTap: c.busy
                          ? null
                          : () => st == PbState.missing
                                ? _edit(r)
                                : _pick(r),
                    ),
                    const SizedBox(width: AppSpace.xs),
                    actionBtn(
                      icon: st == PbState.doubtful
                          ? Icons.block_rounded
                          : Icons.tune_rounded,
                      destructive: st == PbState.doubtful,
                      onTap: c.busy
                          ? null
                          : () => st == PbState.doubtful
                                ? c.setExcluded(r, !r.excluded)
                                : _edit(r),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Long press: glass context menu next to the app (tap outside or
  /// drag down to close).
  Future<void> _menu(PbRow r, Rect anchor) async {
    final choice = await showGlassMenu<String>(
      context,
      anchor: anchor,
      title: r.original.title,
      items: [
        GlassMenuItem(
          value: 'pick',
          label: S.pbScegliIcona,
          icon: Icons.grid_view_rounded,
        ),
        GlassMenuItem(
          value: 'exclude',
          label: r.excluded ? S.pbIncludi : S.btnEscludi,
          icon: r.excluded ? Icons.add_circle_outline : Icons.block,
          destructive: !r.excluded,
        ),
      ],
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'pick':
        await _pick(r);
      case 'exclude':
        c.setExcluded(r, !r.excluded);
    }
  }

  Future<void> _edit(PbRow r) async {
    c.clearFresh(r);
    final png = await Navigator.of(context).push<Uint8List>(
      MaterialPageRoute(
        builder: (_) => IconEditPage(controller: c, row: r),
      ),
    );
    if (png == null || !mounted) return;
    await c.applyEdit(r, png);
    await _refreshPack();
  }

  /// The pack on the phone follows hand edits (Shizuku + pack installed).
  Future<void> _refreshPack() async {
    try {
      final msg = await c.refreshDevicePack();
      if (mounted && msg != null) showMsg(context, msg);
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  /// The days of a calendar app as one horizontal strip; a tap shows the day in
  /// the Before/After pair (the export keeps all the days as before).
  Widget _dayStrip(List<PbIcon> days, ValueNotifier<PbIcon?> pick) {
    return Column(
      children: [
        Text(
          S.pack2Varianti,
          style: TextStyle(
            fontSize: AppType.body,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
            color: Palette.text2,
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        SizedBox(
          height: 66,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: days.length,
            separatorBuilder: (_, _) => const SizedBox(width: AppSpace.sm),
            itemBuilder: (_, i) {
              final d = days[i];
              final on = identical(pick.value, d);
              return InkWell(
                borderRadius: BorderRadius.circular(AppRadius.md),
                onTap: () => pick.value = d,
                child: Container(
                  padding: const EdgeInsets.all(AppSpace.xs),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(
                      color: on ? Palette.selection : Colors.transparent,
                      width: 2,
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 40,
                        height: 40,
                        child: IconImage(path: d.path),
                      ),
                      Text(
                        '${d.calendarDay}',
                        style: TextStyle(
                          fontSize: AppType.caption,
                          color: Palette.text2,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  /// Variant thumbnails: the generated icon first, then up to two extra icons.
  /// A tap switches the icon used; a long press on an extra one removes it.
  Widget _variantStrip(PbRow r) {
    final base = c.generatedById(r.baseGeneratedId);
    final chosen = c.chosenVariant(r);
    final extras = c.variantPaths(r);
    Widget thumb(
      Widget img,
      bool on,
      VoidCallback onTap, {
      VoidCallback? onLong,
    }) => InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: onTap,
      onLongPress: onLong,
      child: Container(
        padding: const EdgeInsets.all(AppSpace.xs),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: on ? Palette.selection : Colors.transparent,
            width: 2,
          ),
        ),
        child: img,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          S.pack2Varianti,
          style: TextStyle(
            fontSize: AppType.body,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
            color: Palette.text2,
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            if (base != null)
              thumb(
                base.image(size: 44),
                chosen == null,
                () => c.chooseVariant(r, null),
              ),
            for (final e in extras)
              Tooltip(
                message: S.pack2VarianteTogli,
                child: thumb(
                  SizedBox(width: 44, height: 44, child: IconImage(path: e)),
                  chosen == e,
                  () => c.chooseVariant(r, e),
                  onLong: () => c.removeVariant(r, e),
                ),
              ),
            if (extras.length < 2)
              Tooltip(
                message: S.pack2VarianteAggiungi,
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  onTap: c.busy ? null : () => _pick(r, variant: true),
                  child: SizedBox(
                    width: 50,
                    height: 50,
                    child: Icon(Icons.add_rounded, color: Palette.text2),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
