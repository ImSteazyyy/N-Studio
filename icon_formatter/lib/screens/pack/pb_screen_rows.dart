part of 'pb_screen.dart';

extension _PbScreenRows on _PackBuilderScreenState {
  Widget _card(PbRow r) {
    final t = context.tokens;
    final g = c.generatedById(r.generatedId);
    final picked = picks.contains(r.original.id);
    final st = r.state;
    final hasIssue = st != PbState.confident;
    final stColor = _color(st);
    final variantPath = c.previewVariantPath(r, dark: previewDark);

    final Widget img = c.showOriginalsInGrid
        ? r.original.image(size: 60)
        : (variantPath != null
              ? SizedBox(
                  width: 60,
                  height: 60,
                  child: IconImage(path: variantPath),
                )
              : (g?.image(size: 60) ??
                    Icon(
                      Icons.add_photo_alternate_outlined,
                      color: t.text3,
                      size: 28,
                    )));

    // Card background deliberately contrasts with the translucent Lucent plate (#000000 / #F2F4F8 at 0x38)
    // so every icon silhouette reads crisply in both Dark and Light previews.
    final isLightPage = Theme.of(context).brightness == Brightness.light;
    final tileBg = picked
        ? t.accentRed.withValues(alpha: 0.16)
        : (isLightPage ? const Color(0xFFFFFFFF) : const Color(0xFF1F2127));

    return Material(
      key: ValueKey('pb-card-${r.original.id}'),
      color: tileBg,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: Builder(
        builder: (cctx) => InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: selecting ? () => _togglePick(r) : () => _details(r),
          onLongPress: () => _menu(r, anchorOf(cctx)),
          onSecondaryTap: () => _menu(r, anchorOf(cctx)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(3, 8, 3, 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    SizedBox(
                      width: 62,
                      height: 62,
                      child: Center(child: img),
                    ),
                    // Show a subtle dot/badge ONLY for issues/review/missing/excluded (zero Matched noise).
                    if (picked)
                      Positioned(
                        top: -3,
                        right: -3,
                        child: Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: t.accentRed,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.check_rounded,
                            size: 12,
                            color: Colors.white,
                          ),
                        ),
                      )
                    else if (hasIssue)
                      Positioned(
                        top: -2,
                        right: -2,
                        child: Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(
                            color: stColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 5),
                Builder(
                  builder: (_) {
                    final label = c.nameOf(r);
                    final style = TextStyle(
                      fontFamily: 'Inter',
                      fontSize: AppType.caption,
                      letterSpacing: -0.2,
                      height: 1.12,
                      fontWeight: FontWeight.w500,
                      color: t.text,
                    );
                    if (!label.contains(' ')) {
                      return FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          label,
                          maxLines: 1,
                          softWrap: false,
                          textAlign: TextAlign.center,
                          style: style,
                        ),
                      );
                    }
                    return Text(
                      label,
                      maxLines: 2,
                      softWrap: true,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: style,
                    );
                  },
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
