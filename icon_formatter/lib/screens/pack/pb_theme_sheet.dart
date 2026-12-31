import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/design_tokens.dart';
import '../../l10n/strings.dart';
import '../../services/icon_theme_engine.dart';
import '../../widgets/common.dart' show showMsg;
import '../../widgets/liquid_glass.dart';
import '../../widgets/menu_sheet.dart';
import '../../widgets/n_components.dart';
import 'pb_controller.dart';
import 'pb_model.dart';

/// Opens the flat Nothing OS WYSIWYG counterpart preview sheet. Nothing is saved
/// or modified in `theme_variants/` until the user explicitly confirms "Applica coppie".
Future<int?> showThemeCounterpartSheet(
  BuildContext context, {
  required PackBuilderController controller,
  bool forceRegenerate = false,
}) => showAppSheet<int>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (ctx) => PackThemeCounterpartSheet(
    controller: controller,
    forceRegenerate: forceRegenerate,
  ),
);

enum _ThemeTab { ready, review, fullImage, excluded }

/// Backdrop behind WYSIWYG icon previews:
/// - [control] (default): neutral mid-tone checker/wallpaper where both dark
///   and light translucent plates reveal their true shape, opacity and edges.
/// - [dark] / [light]: check against dark AMOLED or light launcher wallpaper.
enum PreviewBackdropMode { control, dark, light }

/// Reusable flat WYSIWYG preview box rendering the exact pack PNG at compact scale.
class WysiwygIconPreviewBox extends StatelessWidget {
  const WysiwygIconPreviewBox({
    super.key,
    this.filePath,
    this.bytes,
    this.backdrop = PreviewBackdropMode.control,
    this.highlighted = false,
    this.size = 48,
  });

  final String? filePath;
  final Uint8List? bytes;
  final PreviewBackdropMode backdrop;
  final bool highlighted;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasFile =
        filePath != null && filePath!.isNotEmpty && File(filePath!).existsSync();
    final Widget imageWidget = hasFile
        ? Image.file(
            File(filePath!),
            fit: BoxFit.contain,
            filterQuality: FilterQuality.medium,
            gaplessPlayback: true,
          )
        : (bytes != null && bytes!.isNotEmpty
              ? Image.memory(
                  bytes!,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  gaplessPlayback: true,
                )
              : const SizedBox.shrink());

    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: switch (backdrop) {
          PreviewBackdropMode.dark => AppTokens.dark.page,
          PreviewBackdropMode.light => AppTokens.light.page,
          PreviewBackdropMode.control => AppTokens.dark.checkA,
        },
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: highlighted
            ? Border.all(color: t.accentRed, width: 1.5)
            : null,
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (backdrop == PreviewBackdropMode.control)
            const CustomPaint(painter: _NeutralControlBackdropPainter()),
          Padding(
            padding: const EdgeInsets.all(AppSpace.xs),
            child: imageWidget,
          ),
        ],
      ),
    );
  }
}

class _NeutralControlBackdropPainter extends CustomPainter {
  const _NeutralControlBackdropPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final bgPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [AppTokens.dark.checkA, AppTokens.dark.handle],
      ).createShader(rect);
    canvas.drawRect(rect, bgPaint);

    final cellPaint = Paint()
      ..color = AppTokens.dark.fg.withValues(alpha: 0.10);
    const step = 8.0;
    for (var y = 0.0; y < size.height; y += step) {
      final rowIdx = (y / step).floor();
      for (var x = 0.0; x < size.width; x += step) {
        final colIdx = (x / step).floor();
        if ((rowIdx + colIdx).isEven) {
          canvas.drawRect(Rect.fromLTWH(x, y, step, step), cellPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Simplified, compact WYSIWYG preview of generated light/dark counterparts.
class PackThemeCounterpartSheet extends StatefulWidget {
  const PackThemeCounterpartSheet({
    super.key,
    required this.controller,
    this.forceRegenerate = false,
    this.useIsolate = true,
  });

  final PackBuilderController controller;
  final bool forceRegenerate;
  final bool useIsolate;

  @override
  State<PackThemeCounterpartSheet> createState() =>
      _PackThemeCounterpartSheetState();
}

/// Compact, non-truncating notice warning that squircle/square shapes applied
/// to round source icons can cause clipping, distortion, or lost details.
class ShapeRiskDisclaimerBanner extends StatelessWidget {
  const ShapeRiskDisclaimerBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Container(
      key: const ValueKey('shape-risk-disclaimer'),
      padding: const EdgeInsets.all(AppSpace.sm),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.xxs),
            child: Icon(
              Icons.info_outline_rounded,
              size: 18,
              color: t.text2,
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  S.formaSquircleDisclaimerTitolo,
                  softWrap: true,
                  style: TextStyle(
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  S.formaSquircleDisclaimerTesto,
                  softWrap: true,
                  style: TextStyle(
                    fontSize: AppType.caption,
                    height: 1.32,
                    color: t.text2,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PackThemeCounterpartSheetState extends State<PackThemeCounterpartSheet> {
  bool _includeProtected = false;
  bool _loading = true;
  bool _applying = false;
  bool _cancelled = false;
  int _done = 0;
  int _total = 0;
  ThemeCounterpartPreviewReport? _report;
  _ThemeTab _tab = _ThemeTab.ready;
  PreviewBackdropMode _backdrop = PreviewBackdropMode.control;
  final Set<String> _recomputingKeys = {};

  @override
  void initState() {
    super.initState();
    _generatePreview();
  }

  Future<void> _generatePreview() async {
    setState(() {
      _loading = true;
      _cancelled = false;
      _done = 0;
      _total = 0;
      _report = null;
    });
    final report = await widget.controller.previewThemeCounterpartsReport(
      includeProtected: _includeProtected,
      forceRegenerate: widget.forceRegenerate,
      useIsolate: widget.useIsolate,
      onProgress: (d, tot) {
        if (!mounted) return;
        setState(() {
          _done = d;
          _total = tot;
        });
      },
      onPartialReport: (partial) {
        if (!mounted) return;
        setState(() {
          _report = partial;
        });
      },
      isCancelled: () => _cancelled || !mounted,
    );
    if (!mounted) return;
    _ThemeTab initialTab = _tab;
    if (report.readySafe.isNotEmpty) {
      initialTab = _ThemeTab.ready;
    } else if (report.needsReview.isNotEmpty) {
      initialTab = _ThemeTab.review;
    } else if (report.fullImages.isNotEmpty) {
      initialTab = _ThemeTab.fullImage;
    } else if (report.excluded.isNotEmpty) {
      initialTab = _ThemeTab.excluded;
    }
    setState(() {
      _report = report;
      _tab = initialTab;
      _loading = false;
    });
  }

  String _qaReasonShort(String code) => switch (code) {
    'low_contrast' => S.temaIconeQaContrasto,
    'invisible_details' => S.temaIconeQaInvisibili,
    'hue_shift' => S.temaIconeQaTinta,
    'chroma_shift' => S.temaIconeQaCroma,
    'internal_detail_inverted' => S.temaIconeQaDettagliInvertiti,
    'trapped_plate_unremoved' => S.temaIconeQaInternoNonRimosso,
    'trapped_grey_hole' => S.temaIconeQaForoGrigio,
    'uncertain_interior' => S.temaIconeQaInternoIncerto,
    'uncertain_semantics' => S.temaIconeQaIncerto,
    'full_image_source_missing' => S.temaIconeQaSorgenteFullImage,
    _ => '',
  };

  String _localizeQaDetail(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final map = <String, String>{
      'Scurita OKLCh': S.qaDetailDarkenedOklch,
      'Neutro invertito': S.qaDetailNeutralInv,
      'Mascotte preservata con bordo': S.qaDetailMascotOutline,
      'Variante chiara neutra': S.qaDetailLightNeutral,
      'Dettagli preservati': S.qaDetailPreserved,
      'Solo piatto': S.qaDetailPlateOnly,
      'Contorno mascotte debole': S.qaDetailWeakMascot,
      'Interno grigio residuo · usa Solo piatto o Editor':
          S.qaDetailGreyInterior,
      'Possibile alone su bordo cromatico': S.qaDetailHalo,
    };
    return trimmed
        .split(' · ')
        .map((part) => map[part.trim()] ?? part.trim())
        .join(' · ');
  }

  String _qaReasonText(IconThemeQaMetrics qa) {
    final base = _qaReasonShort(qa.reviewReason);
    if (base.isEmpty) return '';
    final detail = _localizeQaDetail(qa.reviewDetail);
    return detail.isEmpty ? base : '$base · $detail';
  }

  String _modeLabel(IconThemeTransformMode m) => switch (m) {
    IconThemeTransformMode.plateOnly => S.temaIconeModoSoloPiatto,
    IconThemeTransformMode.invertNeutralGlyph => S.temaIconeModoInvertiNeutri,
    IconThemeTransformMode.keepOriginal => S.temaIconeModoOriginale,
    IconThemeTransformMode.fullImageShapeOnly => S.temaIconeFullImageChip,
    IconThemeTransformMode.exclude => S.temaIconeModoEscludi,
    IconThemeTransformMode.auto => S.pbTemaAutoBreve,
  };

  String _excludeReasonText(ThemeExcludeReason r) => switch (r) {
    ThemeExcludeReason.packExcluded => S.temaIconeEsclPack,
    ThemeExcludeReason.missingIcon => S.temaIconeEsclMancante,
    ThemeExcludeReason.protectedSkipped => S.temaIconeEsclProtetta,
    ThemeExcludeReason.alreadyPaired => S.temaIconeEsclGiaPronta,
    ThemeExcludeReason.missingFile => S.temaIconeEsclFile,
    ThemeExcludeReason.userExcluded => S.temaIconeEsclUtente,
  };

  Future<void> _changeMode(
    ThemeCounterpartDraft d,
    IconThemeTransformMode nextMode,
  ) async {
    final k = d.row.original.key;
    if (_recomputingKeys.contains(k)) return;
    setState(() => _recomputingKeys.add(k));
    try {
      await widget.controller.recomputeThemeDraft(
        d,
        nextMode,
        useIsolate: widget.useIsolate,
      );
    } finally {
      if (mounted) setState(() => _recomputingKeys.remove(k));
    }
  }

  Future<void> _apply() async {
    final rep = _report;
    if (_applying || rep == null) return;
    setState(() => _applying = true);
    try {
      final applied = await widget.controller.applyThemeCounterpartDrafts(
        rep.drafts,
      );
      if (mounted) Navigator.pop(context, applied);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  void _handleSelectionAction(String action, ThemeCounterpartPreviewReport rep) {
    setState(() {
      switch (action) {
        case 'readable':
          for (final d in rep.needsReview) {
            if (d.qa.isBorderlineReadable) d.selected = true;
          }
          break;
        case 'plateOnly':
          for (final d in rep.drafts) {
            if (!d.isExcludedByMode &&
                d.qa.appliedMode == IconThemeTransformMode.plateOnly) {
              d.selected = true;
            }
          }
          break;
        case 'clearUncertain':
          for (final d in rep.needsReview) {
            d.selected = false;
          }
          break;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hPad = pageGutter(context);
    final bottomPad = AppSpace.md + MediaQuery.paddingOf(context).bottom;
    final rep = _report;
    final ready = rep?.readySafe ?? const <ThemeCounterpartDraft>[];
    final review = rep?.needsReview ?? const <ThemeCounterpartDraft>[];
    final fullImg = rep?.fullImages ?? const <ThemeCounterpartDraft>[];
    final exclDrafts = rep?.excludedByMode ?? const <ThemeCounterpartDraft>[];
    final exclEntries = rep?.excluded ?? const <ThemeExcludedEntry>[];
    final excludedTotal = exclEntries.length + exclDrafts.length;
    final selectedCount = rep?.selectedCount ?? 0;
    final maxH = MediaQuery.sizeOf(context).height * 0.90;
    final hasAnyContent =
        rep != null && (rep.drafts.isNotEmpty || rep.excluded.isNotEmpty);

    if (_tab == _ThemeTab.excluded && excludedTotal == 0) {
      _tab = ready.isNotEmpty
          ? _ThemeTab.ready
          : (review.isNotEmpty ? _ThemeTab.review : _ThemeTab.fullImage);
    }

    final hasReadable = review.any((d) => d.qa.isBorderlineReadable);
    final hasPlateOnly = rep?.drafts.any(
          (d) =>
              !d.isExcludedByMode &&
              d.qa.appliedMode == IconThemeTransformMode.plateOnly,
        ) ??
        false;
    final hasUncertainSelected = review.any((d) => d.selected);
    final hasSelectionActions =
        hasReadable || hasPlateOnly || hasUncertainSelected;

    return ConstrainedBox(
      key: const ValueKey('theme-counterpart-sheet'),
      constraints: BoxConstraints(maxHeight: maxH, maxWidth: 560),
      child: Padding(
        padding: EdgeInsets.fromLTRB(hPad, 0, hPad, bottomPad),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Compact header: title, concise KPI line, 1-line explanation + QA export icon
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        S.temaIconeAnteprimaTitolo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: UiText.sheetTitle(context),
                      ),
                      const SizedBox(height: AppSpace.xs),
                      Text(
                        rep != null
                            ? S.temaIconeRiepilogoBreve(
                                rep.totalPackRows,
                                selectedCount,
                              )
                            : S.temaIconeAnteprimaSub,
                        key: const ValueKey('theme-reconciled-summary'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.label,
                          fontWeight: FontWeight.w600,
                          color: t.text2,
                        ),
                      ),
                      if (rep != null)
                        Text(
                          S.temaIconeAnteprimaSub,
                          softWrap: true,
                          style: TextStyle(
                            fontSize: AppType.caption,
                            color: t.text3,
                          ),
                        ),
                    ],
                  ),
                ),
                if (rep != null)
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: IconButton(
                      key: const ValueKey('theme-export-qa-log'),
                      tooltip: S.temaIconeEsportaQa,
                      padding: EdgeInsets.zero,
                      icon: Icon(Icons.copy_outlined, size: 20, color: t.text2),
                      onPressed: () async {
                        final json = widget.controller.exportThemeQaReport(rep);
                        await Clipboard.setData(ClipboardData(text: json));
                        if (!context.mounted) return;
                        showMsg(context, S.temaIconeQaCopiato);
                      },
                    ),
                  ),
              ],
            ),
            const SizedBox(height: AppSpace.sm),
            Flexible(
              child: CustomScrollView(
                shrinkWrap: true,
                slivers: [
                  SliverToBoxAdapter(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const ShapeRiskDisclaimerBanner(),
                        const SizedBox(height: AppSpace.sm),
                        // Plain-language toggle for manually chosen icons
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.lg,
                            vertical: AppSpace.xs,
                          ),
                          decoration: BoxDecoration(
                            color: t.card,
                            borderRadius: BorderRadius.circular(AppRadius.md),
                          ),
                          child: NToggleTile(
                            key: const ValueKey('theme-include-protected'),
                            title: S.temaIconeIncludiProtette,
                            subtitle: S.temaIconeIncludiProtetteSub,
                            value: _includeProtected,
                            wrap: true,
                            onChanged: _loading || _applying
                                ? null
                                : (v) {
                                    setState(() => _includeProtected = v);
                                    _generatePreview();
                                  },
                          ),
                        ),
                        const SizedBox(height: AppSpace.sm),
                        if (_loading) ...[
                          Container(
                            padding: const EdgeInsets.all(AppSpace.sm),
                            decoration: BoxDecoration(
                              color: t.card,
                              borderRadius: BorderRadius.circular(AppRadius.md),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  S.temaIconeProgresso(_done, _total),
                                  style: TextStyle(
                                    fontSize: AppType.caption,
                                    fontWeight: FontWeight.w600,
                                    color: t.text,
                                  ),
                                ),
                                const SizedBox(height: AppSpace.xs),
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
                          if (hasAnyContent)
                            const SizedBox(height: AppSpace.sm),
                        ],
                        if (!_loading &&
                            (rep == null || rep.totalPackRows == 0)) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpace.xl,
                            ),
                            child: Text(
                              S.temaIconeNessunaDaGenerare,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: AppType.body,
                                color: t.text2,
                              ),
                            ),
                          ),
                        ] else if (rep != null &&
                            (hasAnyContent || !_loading)) ...[
                          // Row 1: Wrapping filter chips so Full-image & counts are NEVER truncated
                          Wrap(
                            spacing: AppSpace.sm,
                            runSpacing: AppSpace.xs,
                            children: [
                              _FilterTabChip(
                                key: const ValueKey('theme-tab-ready'),
                                label: S.temaIconeTabPronte(ready.length),
                                selected: _tab == _ThemeTab.ready,
                                accentWhenSelected: false,
                                onTap: () =>
                                    setState(() => _tab = _ThemeTab.ready),
                              ),
                              _FilterTabChip(
                                key: const ValueKey('theme-tab-review'),
                                label: S.temaIconeTabControllare(review.length),
                                selected: _tab == _ThemeTab.review,
                                accentWhenSelected: review.isNotEmpty,
                                onTap: () =>
                                    setState(() => _tab = _ThemeTab.review),
                              ),
                              _FilterTabChip(
                                key: const ValueKey('theme-tab-fullimage'),
                                label: S.temaIconeTabFullImage(fullImg.length),
                                selected: _tab == _ThemeTab.fullImage,
                                accentWhenSelected: false,
                                onTap: () =>
                                    setState(() => _tab = _ThemeTab.fullImage),
                              ),
                              if (excludedTotal > 0)
                                _FilterTabChip(
                                  key: const ValueKey('theme-tab-excluded'),
                                  label: S.temaIconeTabEscluse(excludedTotal),
                                  selected: _tab == _ThemeTab.excluded,
                                  accentWhenSelected: false,
                                  onTap: () =>
                                      setState(() => _tab = _ThemeTab.excluded),
                                ),
                            ],
                          ),
                          const SizedBox(height: AppSpace.sm),
                          // Row 2: Neutral backdrop segmented + compact selection menu in one row
                          Row(
                            children: [
                              Expanded(
                                child: _BackdropSegmented(
                                  active: _backdrop,
                                  onChanged: (m) =>
                                      setState(() => _backdrop = m),
                                ),
                              ),
                              if (hasSelectionActions) ...[
                                const SizedBox(width: AppSpace.sm),
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    key: const ValueKey('theme-selection-menu'),
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.sm,
                                    ),
                                    onTap: () async {
                                      final v = await showMenuSheet<String>(
                                        context,
                                        title: S.temaIconeSelezioneMenu,
                                        rows: (sheet) => [
                                          if (hasReadable)
                                            MenuRow(
                                              key: const ValueKey(
                                                'theme-quick-readable',
                                              ),
                                              icon: Icons.auto_awesome_outlined,
                                              title: S.temaIconeSelLeggibili,
                                              onTap: () => Navigator.of(
                                                sheet,
                                              ).pop('readable'),
                                            ),
                                          if (hasPlateOnly)
                                            MenuRow(
                                              key: const ValueKey(
                                                'theme-quick-plateonly',
                                              ),
                                              icon: Icons.layers_outlined,
                                              title: S.temaIconeSelSoloPiatto,
                                              onTap: () => Navigator.of(
                                                sheet,
                                              ).pop('plateOnly'),
                                            ),
                                          if (hasUncertainSelected)
                                            MenuRow(
                                              key: const ValueKey(
                                                'theme-quick-clear-uncertain',
                                              ),
                                              icon: Icons.filter_alt_off_outlined,
                                              title: S.temaIconeDeselIncerte,
                                              onTap: () => Navigator.of(
                                                sheet,
                                              ).pop('clearUncertain'),
                                            ),
                                        ],
                                      );
                                      if (v != null && mounted) {
                                        _handleSelectionAction(v, rep);
                                      }
                                    },
                                    child: Container(
                                      height: 36,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: AppSpace.md,
                                      ),
                                      decoration: BoxDecoration(
                                        color: t.control,
                                        borderRadius: BorderRadius.circular(
                                          AppRadius.sm,
                                        ),
                                        border: Border.all(
                                          color: t.text3.withValues(alpha: 0.18),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            S.temaIconeSelezioneMenu,
                                            style: TextStyle(
                                              fontSize: AppType.label,
                                              fontWeight: FontWeight.w600,
                                              color: t.text,
                                            ),
                                          ),
                                          const SizedBox(width: AppSpace.xs),
                                          Icon(
                                            Icons.expand_more_rounded,
                                            size: 16,
                                            color: t.text2,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: AppSpace.sm),
                        ],
                      ],
                    ),
                  ),
                  if (rep != null && (hasAnyContent || !_loading))
                    _buildActiveListSliver(
                      context,
                      rep: rep,
                      ready: ready,
                      review: review,
                      fullImg: fullImg,
                      exclDrafts: exclDrafts,
                      exclEntries: exclEntries,
                    ),
                ],
              ),
            ),
            const SizedBox(height: AppSpace.md),
            Row(
              children: [
                Expanded(
                  child: NSecondaryButton(
                    key: const ValueKey('theme-sheet-cancel'),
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
                    key: const ValueKey('theme-sheet-apply'),
                    icon: Icons.check_rounded,
                    label: selectedCount > 0
                        ? '${S.temaIconeApplicaCoppie} ($selectedCount)'
                        : S.temaIconeApplicaCoppie,
                    expand: true,
                    busy: _applying,
                    onPressed:
                        _loading ||
                            _applying ||
                            rep == null ||
                            (selectedCount == 0 && exclDrafts.isEmpty)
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

  Widget _buildActiveListSliver(
    BuildContext context, {
    required ThemeCounterpartPreviewReport rep,
    required List<ThemeCounterpartDraft> ready,
    required List<ThemeCounterpartDraft> review,
    required List<ThemeCounterpartDraft> fullImg,
    required List<ThemeCounterpartDraft> exclDrafts,
    required List<ThemeExcludedEntry> exclEntries,
  }) {
    final t = context.tokens;
    if (_tab == _ThemeTab.excluded) {
      final total = exclDrafts.length + exclEntries.length;
      if (total == 0) {
        return SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
            child: Text(
              S.temaIconeNessunaDaGenerare,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: AppType.body, color: t.text2),
            ),
          ),
        );
      }
      return SliverList.separated(
        itemCount: total,
        separatorBuilder: (_, _) => const SizedBox(height: AppSpace.sm),
        itemBuilder: (_, i) {
          if (i < exclDrafts.length) {
            return _draftCard(context, exclDrafts[i], rep.duplicateNames);
          }
          final entry = exclEntries[i - exclDrafts.length];
          return _excludedCard(context, entry, rep.duplicateNames);
        },
      );
    }

    final list = switch (_tab) {
      _ThemeTab.ready => ready,
      _ThemeTab.review => review,
      _ThemeTab.fullImage => fullImg,
      _ThemeTab.excluded => const <ThemeCounterpartDraft>[],
    };

    if (list.isEmpty) {
      return SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.lg),
          child: Text(
            S.temaIconeNessunaDaGenerare,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppType.body, color: t.text2),
          ),
        ),
      );
    }

    return SliverList.separated(
      itemCount: list.length,
      separatorBuilder: (_, _) => const SizedBox(height: AppSpace.sm),
      itemBuilder: (_, i) => _draftCard(context, list[i], rep.duplicateNames),
    );
  }

  String _subtitleForRow(PbRow row, Set<String> duplicateNames) {
    final pkg = row.original.package;
    final act = row.original.activity;
    final normName = widget.controller.nameOf(row).trim().toLowerCase();
    final isDup = duplicateNames.contains(normName);
    if (!isDup || pkg.isEmpty) return '';
    if (act.isNotEmpty) {
      final shortAct = act.contains('.') ? act.split('.').last : act;
      return '$pkg · $shortAct';
    }
    return pkg;
  }

  Widget _draftCard(
    BuildContext context,
    ThemeCounterpartDraft d,
    Set<String> duplicateNames,
  ) {
    final t = context.tokens;
    final needsRev = d.isNeedsReview;
    final isFull = d.isFullImage;
    final isExcl = d.isExcludedByMode;
    final recomputing = _recomputingKeys.contains(d.row.original.key);
    final subPkg = _subtitleForRow(d.row, duplicateNames);

    final leftPath = d.sourceIsDark ? d.darkCachePath : d.lightCachePath;
    final rightPath = d.sourceIsDark ? d.lightCachePath : d.darkCachePath;
    final leftBytes = leftPath != null
        ? null
        : (d.sourceIsDark ? d.darkBytes : d.lightBytes);
    final rightBytes = rightPath != null
        ? null
        : (d.sourceIsDark ? d.lightBytes : d.darkBytes);

    final statusText = isFull
        ? S.temaIconeFullImageChip
        : needsRev
        ? _qaReasonText(d.qa)
        : '${S.temaIconePronteN(1).split(' ').first} · ${d.qa.contrastRatio.toStringAsFixed(1)}:1';
    final statusColor = isFull ? t.text : (needsRev ? t.warn : t.ok);

    return Container(
      key: ValueKey('theme-draft-${d.row.original.key}'),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(
          color: t.text3.withValues(alpha: 0.14),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top row: checkbox + name/package + compact mode menu
          Row(
            children: [
              if (!isExcl)
                InkWell(
                  key: ValueKey('theme-check-${d.row.original.key}'),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  onTap: () => setState(() => d.selected = !d.selected),
                  child: SizedBox(
                    width: 40,
                    height: 40,
                    child: Center(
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
                            ? Icon(
                                Icons.check_rounded,
                                size: 15,
                                color: t.onScrim,
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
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
              const SizedBox(width: AppSpace.sm),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  key: ValueKey('theme-mode-menu-${d.row.original.key}'),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  onTap: recomputing || _applying
                      ? null
                      : () async {
                          final m = await showMenuSheet<IconThemeTransformMode>(
                            context,
                            title: S.temaIconeModoTitolo,
                            rows: (sheet) => [
                              for (final mode in const [
                                IconThemeTransformMode.plateOnly,
                                IconThemeTransformMode.invertNeutralGlyph,
                                IconThemeTransformMode.keepOriginal,
                                IconThemeTransformMode.exclude,
                              ])
                                MenuRow(
                                  key: ValueKey(
                                    'theme-mode-${d.row.original.key}-${mode.name}',
                                  ),
                                  icon:
                                      (d.qa.appliedMode == mode ||
                                          d.modeOverride == mode)
                                      ? Icons.check_rounded
                                      : Icons.circle_outlined,
                                  title: _modeLabel(mode),
                                  onTap: () => Navigator.of(sheet).pop(mode),
                                ),
                            ],
                          );
                          if (m != null && mounted) _changeMode(d, m);
                        },
                  child: Container(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                  decoration: BoxDecoration(
                    color: t.control,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        recomputing ? '…' : _modeLabel(d.qa.appliedMode),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.caption,
                          fontWeight: FontWeight.w600,
                          color: t.text2,
                        ),
                      ),
                      const SizedBox(width: 2),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: t.text2,
                      ),
                    ],
                  ),
                ),
              ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          // Bottom row: Prima -> Dopo + concise reason + optional automatic-guard tag
          Row(
            children: [
              WysiwygIconPreviewBox(
                filePath: leftPath,
                bytes: leftBytes,
                backdrop: _backdrop,
                size: 48,
              ),
              const SizedBox(width: AppSpace.xs),
              Icon(Icons.arrow_forward_rounded, size: 14, color: t.text3),
              const SizedBox(width: AppSpace.xs),
              WysiwygIconPreviewBox(
                filePath: rightPath,
                bytes: rightBytes,
                backdrop: _backdrop,
                size: 48,
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      statusText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppType.label,
                        fontWeight: FontWeight.w600,
                        color: statusColor,
                      ),
                    ),
                    if (d.isProtected) ...[
                      const SizedBox(height: AppSpace.xs),
                      Text(
                        S.pbProtettaBadge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.caption,
                          color: t.text3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _excludedCard(
    BuildContext context,
    ThemeExcludedEntry entry,
    Set<String> duplicateNames,
  ) {
    final t = context.tokens;
    final subPkg = _subtitleForRow(entry.row, duplicateNames);
    return Container(
      key: ValueKey('theme-excl-${entry.row.original.key}'),
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Row(
        children: [
          Icon(Icons.remove_circle_outline_rounded, size: 18, color: t.text3),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.controller.nameOf(entry.row),
                  maxLines: 1,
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
                const SizedBox(height: AppSpace.xxs),
                Text(
                  _excludeReasonText(entry.reason),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: AppType.caption, color: t.text2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterTabChip extends StatelessWidget {
  const _FilterTabChip({
    super.key,
    required this.label,
    required this.selected,
    required this.accentWhenSelected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool accentWhenSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bg = selected
        ? (accentWhenSelected ? t.accentRed : t.fg)
        : t.control;
    final fg = selected
        ? (accentWhenSelected ? t.accentPaper : t.page)
        : t.text2;
    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: AppType.label,
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BackdropSegmented extends StatelessWidget {
  const _BackdropSegmented({required this.active, required this.onChanged});

  final PreviewBackdropMode active;
  final ValueChanged<PreviewBackdropMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final items = <(PreviewBackdropMode, String, String)>[
      (PreviewBackdropMode.control, S.temaIconeSfondoNeutro, 'theme-backdrop-control'),
      (PreviewBackdropMode.dark, S.temaIconeScuraLabel, 'theme-backdrop-dark'),
      (PreviewBackdropMode.light, S.temaIconeChiaraLabel, 'theme-backdrop-light'),
    ];
    return Container(
      height: 36,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.control,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        children: [
          for (final (mode, label, keyStr) in items)
            Expanded(
              child: Material(
                key: ValueKey(keyStr),
                color: active == mode ? t.card : Colors.transparent,
                borderRadius: BorderRadius.circular(AppRadius.sm - 2),
                child: InkWell(
                  borderRadius: BorderRadius.circular(AppRadius.sm - 2),
                  onTap: () => onChanged(mode),
                  child: Center(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppType.caption,
                        fontWeight: active == mode
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: active == mode ? t.text : t.text2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
