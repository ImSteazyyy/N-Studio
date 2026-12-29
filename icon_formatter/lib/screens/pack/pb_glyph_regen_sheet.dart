import 'package:flutter/material.dart';

import '../../app/design_tokens.dart';
import '../../l10n/strings.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/n_components.dart';
import 'pb_controller.dart';
import 'pb_model.dart';

/// Opens the flat Nothing OS "Rigenera glyph" preview sheet. Nothing is saved
/// to ForegroundStore until the user explicitly confirms "Salva glyph".
Future<int?> showGlyphRegenSheet(
  BuildContext context, {
  required PackBuilderController controller,
}) => showAppSheet<int>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (ctx) => PackGlyphRegenSheet(controller: controller),
);

enum _GlyphTab { regenerated, review, unchanged, skipped }

class PackGlyphRegenSheet extends StatefulWidget {
  const PackGlyphRegenSheet({
    super.key,
    required this.controller,
    this.useIsolate = true,
  });

  final PackBuilderController controller;
  final bool useIsolate;

  @override
  State<PackGlyphRegenSheet> createState() => _PackGlyphRegenSheetState();
}

class _PackGlyphRegenSheetState extends State<PackGlyphRegenSheet> {
  bool _includeProtected = false;
  bool _loading = true;
  bool _applying = false;
  bool _cancelled = false;
  int _done = 0;
  int _total = 0;
  GlyphRegenReport? _report;
  _GlyphTab _tab = _GlyphTab.regenerated;

  @override
  void initState() {
    super.initState();
    _runPreview();
  }

  Future<void> _runPreview() async {
    setState(() {
      _loading = true;
      _cancelled = false;
      _done = 0;
      _total = 0;
      _report = null;
    });
    final report = await widget.controller.previewGlyphRegeneration(
      includeProtected: _includeProtected,
      useIsolate: widget.useIsolate,
      onProgress: (d, tot) {
        if (!mounted) return;
        setState(() {
          _done = d;
          _total = tot;
        });
      },
      isCancelled: () => _cancelled || !mounted,
    );
    if (!mounted) return;
    _GlyphTab nextTab = _GlyphTab.regenerated;
    if (report.regenerated.isEmpty) {
      if (report.ambiguous.isNotEmpty) {
        nextTab = _GlyphTab.review;
      } else if (report.unchanged.isNotEmpty) {
        nextTab = _GlyphTab.unchanged;
      } else {
        nextTab = _GlyphTab.skipped;
      }
    }
    setState(() {
      _report = report;
      _tab = nextTab;
      _loading = false;
    });
  }

  Future<void> _apply() async {
    final rep = _report;
    if (_applying || rep == null) return;
    setState(() => _applying = true);
    try {
      final applied = await widget.controller.applyGlyphRegeneration(
        rep.drafts,
      );
      if (mounted) Navigator.pop(context, applied);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  String _skipReasonText(GlyphRegenSkipReason r) => switch (r) {
    GlyphRegenSkipReason.packExcluded => S.temaIconeEsclPack,
    GlyphRegenSkipReason.missingSource => S.glyphRegenSaltataSorgente,
    GlyphRegenSkipReason.protectedSkipped => S.temaIconeEsclProtetta,
  };

  String _subtitleForRow(PbRow row, Set<String> duplicateNames) {
    final pkg = row.original.package;
    final act = row.original.activity;
    final normName = widget.controller.nameOf(row).trim().toLowerCase();
    final isDup = duplicateNames.contains(normName);
    if (pkg.isEmpty) return row.original.file;
    if (isDup && act.isNotEmpty) {
      final shortAct = act.contains('.') ? act.split('.').last : act;
      return '$pkg · $shortAct';
    }
    return pkg;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final rep = _report;
    final regen = rep?.regenerated ?? const <GlyphRegenDraft>[];
    final ambig = rep?.ambiguous ?? const <GlyphRegenDraft>[];
    final unch = rep?.unchanged ?? const <GlyphRegenDraft>[];
    final fullImg = rep?.fullImages ?? const <GlyphRegenDraft>[];
    final skip = rep?.skipped ?? const <GlyphRegenSkipped>[];
    final skippedTotal = fullImg.length + skip.length;
    final selectedCount = rep?.selectedCount ?? 0;
    final maxH = MediaQuery.sizeOf(context).height * 0.90;

    return ConstrainedBox(
      key: const ValueKey('glyph-regen-sheet'),
      constraints: BoxConstraints(maxHeight: maxH, maxWidth: 560),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.lg,
          0,
          AppSpace.lg,
          AppSpace.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(S.glyphRegenTitolo, style: UiText.sheetTitle(context)),
            const SizedBox(height: AppSpace.xs),
            Text(
              S.glyphRegenSub,
              style: TextStyle(fontSize: AppType.label, color: t.text2),
            ),
            const SizedBox(height: AppSpace.sm),
            Container(
              decoration: BoxDecoration(
                color: t.card,
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: NToggleTile(
                key: const ValueKey('glyph-include-protected'),
                title: S.temaIconeIncludiProtette,
                subtitle: S.temaIconeIncludiProtetteSub,
                value: _includeProtected,
                wrap: true,
                onChanged: _loading || _applying
                    ? null
                    : (v) {
                        setState(() => _includeProtected = v);
                        _runPreview();
                      },
              ),
            ),
            const SizedBox(height: AppSpace.sm),
            if (_loading) ...[
              Container(
                padding: const EdgeInsets.all(AppSpace.md),
                decoration: BoxDecoration(
                  color: t.card,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      S.glyphRegenProgresso(_done, _total),
                      style: TextStyle(
                        fontSize: AppType.label,
                        fontWeight: FontWeight.w600,
                        color: t.text,
                      ),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: _total == 0 ? null : _done / _total,
                        minHeight: 4,
                        backgroundColor: t.control,
                        color: t.accentRed,
                      ),
                    ),
                  ],
                ),
              ),
            ] else if (rep == null || rep.totalPackRows == 0) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: AppSpace.xl),
                child: Text(
                  S.glyphRegenNessuno,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: AppType.body, color: t.text2),
                ),
              ),
            ] else ...[
              Text(
                S.temaIconeRiepilogoTotale(rep.totalPackRows, selectedCount),
                key: const ValueKey('glyph-reconciled-summary'),
                style: TextStyle(
                  fontSize: AppType.caption,
                  fontWeight: FontWeight.w600,
                  color: t.text2,
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _GlyphTabChip(
                      label: S.glyphRegenTabNuovi(regen.length),
                      selected: _tab == _GlyphTab.regenerated,
                      warn: false,
                      onTap: () => setState(() => _tab = _GlyphTab.regenerated),
                    ),
                    const SizedBox(width: AppSpace.xs),
                    _GlyphTabChip(
                      label: S.glyphRegenTabControllare(ambig.length),
                      selected: _tab == _GlyphTab.review,
                      warn: ambig.isNotEmpty,
                      onTap: () => setState(() => _tab = _GlyphTab.review),
                    ),
                    const SizedBox(width: AppSpace.xs),
                    _GlyphTabChip(
                      label: S.glyphRegenTabInvariati(unch.length),
                      selected: _tab == _GlyphTab.unchanged,
                      warn: false,
                      onTap: () => setState(() => _tab = _GlyphTab.unchanged),
                    ),
                    const SizedBox(width: AppSpace.xs),
                    _GlyphTabChip(
                      label: S.glyphRegenTabSaltati(skippedTotal),
                      selected: _tab == _GlyphTab.skipped,
                      warn: false,
                      onTap: () => setState(() => _tab = _GlyphTab.skipped),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              Flexible(
                child: _buildList(
                  context,
                  rep: rep,
                  regen: regen,
                  ambig: ambig,
                  unch: unch,
                  fullImg: fullImg,
                  skip: skip,
                ),
              ),
            ],
            const SizedBox(height: AppSpace.md),
            Row(
              children: [
                Expanded(
                  child: NSecondaryButton(
                    key: const ValueKey('glyph-sheet-cancel'),
                    label: _loading ? S.annulla : S.chiudi,
                    expand: true,
                    onPressed: _applying
                        ? null
                        : () {
                            _cancelled = true;
                            Navigator.pop(context);
                          },
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  flex: 2,
                  child: NPrimaryButton(
                    key: const ValueKey('glyph-sheet-apply'),
                    icon: Icons.check_rounded,
                    label: selectedCount > 0
                        ? '${S.glyphRegenApplicaBtn} ($selectedCount)'
                        : S.glyphRegenApplicaBtn,
                    onPressed: _loading || _applying || selectedCount == 0
                        ? null
                        : _apply,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(
    BuildContext context, {
    required GlyphRegenReport rep,
    required List<GlyphRegenDraft> regen,
    required List<GlyphRegenDraft> ambig,
    required List<GlyphRegenDraft> unch,
    required List<GlyphRegenDraft> fullImg,
    required List<GlyphRegenSkipped> skip,
  }) {
    final t = context.tokens;
    if (_tab == _GlyphTab.skipped) {
      final total = fullImg.length + skip.length;
      if (total == 0) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
          child: Text(
            S.glyphRegenNessuno,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppType.label, color: t.text3),
          ),
        );
      }
      return ListView.separated(
        shrinkWrap: true,
        itemCount: total,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpace.sm),
        itemBuilder: (_, i) {
          if (i < fullImg.length) {
            return _draftCard(context, fullImg[i], rep.duplicateNames);
          }
          final sk = skip[i - fullImg.length];
          final subPkg = _subtitleForRow(sk.row, rep.duplicateNames);
          return Container(
            padding: const EdgeInsets.all(AppSpace.md),
            decoration: BoxDecoration(
              color: t.card,
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.controller.nameOf(sk.row),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: AppType.body,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
                if (subPkg.isNotEmpty)
                  Text(
                    subPkg,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: AppType.caption, color: t.text3),
                  ),
                const SizedBox(height: 2),
                Text(
                  _skipReasonText(sk.reason),
                  style: TextStyle(fontSize: AppType.caption, color: t.text2),
                ),
              ],
            ),
          );
        },
      );
    }

    final list = switch (_tab) {
      _GlyphTab.regenerated => regen,
      _GlyphTab.review => ambig,
      _GlyphTab.unchanged => unch,
      _GlyphTab.skipped => const <GlyphRegenDraft>[],
    };
    if (list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
        child: Text(
          S.glyphRegenNessuno,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: AppType.label, color: t.text3),
        ),
      );
    }
    return ListView.separated(
      shrinkWrap: true,
      itemCount: list.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpace.sm),
      itemBuilder: (_, i) => _draftCard(context, list[i], rep.duplicateNames),
    );
  }

  Widget _draftCard(
    BuildContext context,
    GlyphRegenDraft d,
    Set<String> duplicateNames,
  ) {
    final t = context.tokens;
    final canSelect = d.nextGlyphBytes != null;
    final subPkg = _subtitleForRow(d.row, duplicateNames);
    final statusLine = switch (d.status) {
      GlyphRegenStatus.regenerated =>
        'Δ ${(d.deltaRatio * 100).round()}% · ${d.sourceKind}',
      GlyphRegenStatus.unchanged => S.glyphRegenInvariatoNota,
      GlyphRegenStatus.ambiguous => S.glyphRegenAmbiguoNota,
      GlyphRegenStatus.fullImage => S.glyphRegenFullImageNota,
    };

    return Container(
      key: ValueKey('glyph-draft-${d.row.original.key}'),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(
          color: d.status == GlyphRegenStatus.ambiguous
              ? t.warn.withValues(alpha: 0.45)
              : t.text3.withValues(alpha: 0.14),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (canSelect)
                InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  onTap: () => setState(() => d.selected = !d.selected),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpace.xs),
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: d.selected ? t.accentRed : Colors.transparent,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        border: Border.all(
                          color: d.selected ? t.accentRed : t.text3,
                          width: 1.5,
                        ),
                      ),
                      child: d.selected
                          ? Icon(Icons.check_rounded, size: 15, color: t.onScrim)
                          : null,
                    ),
                  ),
                ),
              if (canSelect) const SizedBox(width: AppSpace.xs),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.controller.nameOf(d.row),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppType.body,
                        fontWeight: FontWeight.w600,
                        color: t.text,
                      ),
                    ),
                    if (subPkg.isNotEmpty)
                      Text(
                        subPkg,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.caption,
                          color: t.text3,
                        ),
                      ),
                  ],
                ),
              ),
              if (d.status == GlyphRegenStatus.fullImage)
                Container(
                  key: ValueKey('glyph-fullimage-chip-${d.row.original.key}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpace.sm,
                    vertical: AppSpace.xxs,
                  ),
                  decoration: BoxDecoration(
                    color: t.control,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    S.temaIconeFullImageChip,
                    style: TextStyle(
                      fontSize: AppType.caption,
                      fontWeight: FontWeight.w600,
                      color: t.text2,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          Row(
            children: [
              _tile(
                d.prevGlyphBytes != null
                    ? S.glyphRegenPrimaLabel
                    : S.temaIconeOrigineLabel,
                d.prevGlyphBytes ?? d.sourceBytes,
                t,
              ),
              const SizedBox(width: AppSpace.sm),
              Icon(Icons.arrow_forward_rounded, size: 16, color: t.text3),
              const SizedBox(width: AppSpace.sm),
              _tile(
                d.nextGlyphBytes != null
                    ? S.glyphRegenDopoLabel
                    : S.temaIconeFullImageChip,
                d.nextGlyphBytes ?? d.sourceBytes,
                t,
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Text(
                  statusLine,
                  style: TextStyle(
                    fontSize: AppType.caption,
                    fontWeight: FontWeight.w600,
                    color: d.status == GlyphRegenStatus.ambiguous
                        ? t.warn
                        : (d.status == GlyphRegenStatus.regenerated
                              ? t.ok
                              : t.text2),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _tile(String label, dynamic bytes, AppTokens t) => Column(
    children: [
      Container(
        width: 52,
        height: 52,
        padding: const EdgeInsets.all(AppSpace.xs),
        decoration: BoxDecoration(
          color: AppTokens.dark.page,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Image.memory(bytes, fit: BoxFit.contain),
      ),
      const SizedBox(height: AppSpace.xxs),
      SizedBox(
        width: 68,
        child: Text(
          label,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: AppType.caption, color: t.text3),
        ),
      ),
    ],
  );
}

class _GlyphTabChip extends StatelessWidget {
  const _GlyphTabChip({
    required this.label,
    required this.selected,
    required this.warn,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool warn;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bg = selected
        ? t.accentRed
        : (warn ? t.warn.withValues(alpha: 0.14) : t.control);
    final fg = selected ? t.accentPaper : (warn ? t.warn : t.text);
    final border = selected
        ? t.accentRed
        : (warn
              ? t.warn.withValues(alpha: 0.45)
              : t.text3.withValues(alpha: 0.18));
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.md,
            vertical: AppSpace.xs,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: AppType.label,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
        ),
      ),
    );
  }
}
