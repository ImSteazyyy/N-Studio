import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app/design_tokens.dart';
import '../../l10n/strings.dart';
import '../../services/pack_consistency.dart';
import '../../widgets/common.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/n_components.dart';
import 'pb_controller.dart';
import 'pb_model.dart';

/// Human-readable reason label for a detected visual anomaly.
String consistencyReasonLabel(ConsistencyAnomalyKind kind) => switch (kind) {
  ConsistencyAnomalyKind.missingBackground => S.consMotivoSfondoAssente,
  ConsistencyAnomalyKind.unexpectedBackground => S.consMotivoSfondoPieno,
  ConsistencyAnomalyKind.plateOpacityMismatch => S.consMotivoOpacita,
  ConsistencyAnomalyKind.scaleOrPaddingMismatch => S.consMotivoScalaPadding,
  ConsistencyAnomalyKind.shapeMismatch => S.consMotivoForma,
};

/// Human-readable label for the proposed non-destructive fix.
String consistencyFixLabel(ConsistencyFixKind fix) => switch (fix) {
  ConsistencyFixKind.applyPackStyle => S.consFixStile,
  ConsistencyFixKind.reframeSubject => S.consFixInquadratura,
  ConsistencyFixKind.matchPlateShape => S.consFixForma,
  ConsistencyFixKind.openEditor => S.consFixEditor,
};

/// Formats concrete current -> proposed numeric metrics in simple language
/// (e.g. "Scala 71% → 65% · margine 9% → 16% · centro 6 px a sinistra").
String formatConsistencyDeltaSummary({
  required ConsistencyAnomaly anomaly,
  required SetConsistencyProfile? profile,
  ConsistencyProposalDelta? delta,
}) {
  String pct(double v) => '${(v * 100).round()}';

  if (delta != null) {
    if (delta.isVisuallyNegligible) {
      final curS = pct(delta.current.subjectScale);
      final propS = pct(delta.proposed.subjectScale);
      return '${S.consDiffTrascurabile} (${S.consDeltaScala(curS, propS)})';
    }
    final parts = <String>[];
    if (delta.backgroundChanged) {
      parts.add(
        delta.proposed.hasPlate
            ? S.consDeltaSfondoAggiunto
            : S.consDeltaSfondoRimosso,
      );
    }
    final showScale =
        anomaly.kind == ConsistencyAnomalyKind.scaleOrPaddingMismatch ||
        delta.scaleDelta.abs() >= 0.04;
    if (showScale) {
      parts.add(
        S.consDeltaScala(
          pct(delta.current.subjectScale),
          pct(delta.proposed.subjectScale),
        ),
      );
    }
    final hasAnyPlate = delta.current.hasPlate || delta.proposed.hasPlate;
    if (hasAnyPlate &&
        (!delta.backgroundChanged ||
            anomaly.kind == ConsistencyAnomalyKind.plateOpacityMismatch)) {
      parts.add(
        S.consDeltaOpacita(
          pct(delta.current.plateAlphaMedian),
          pct(delta.proposed.plateAlphaMedian),
        ),
      );
    }
    if (anomaly.kind == ConsistencyAnomalyKind.scaleOrPaddingMismatch ||
        delta.paddingDelta.abs() >= 0.03) {
      parts.add(
        S.consDeltaMargine(
          pct(delta.current.paddingRatio),
          pct(delta.proposed.paddingRatio),
        ),
      );
    }
    final shift = delta.shiftPx;
    if (shift >= 3) {
      final dx = delta.currentDxPx;
      final dy = delta.currentDyPx;
      final String dir;
      if (dx.abs() >= dy.abs()) {
        dir = dx < 0 ? S.consDirSinistra : S.consDirDestra;
      } else {
        dir = dy < 0 ? S.consDirAlto : S.consDirBasso;
      }
      parts.add('${S.consDeltaCentro(shift, dir)} → ${S.consCentrata}');
    }
    if (parts.isEmpty) {
      parts.add(S.consPixelDiff(pct(delta.pixelDiffRatio)));
    }
    return parts.join(' · ');
  }

  // Fallback while the proposal preview is still rendering: compare against set median.
  final m = anomaly.metrics;
  final p = profile;
  if (p == null) return consistencyFixLabel(anomaly.suggestedFix);
  return switch (anomaly.kind) {
    ConsistencyAnomalyKind.missingBackground => S.consDeltaSfondoAggiunto,
    ConsistencyAnomalyKind.unexpectedBackground => S.consDeltaSfondoRimosso,
    ConsistencyAnomalyKind.plateOpacityMismatch => S.consDeltaOpacita(
      pct(m.plateAlphaMedian),
      pct(p.medianPlateAlpha),
    ),
    ConsistencyAnomalyKind.shapeMismatch => S.consDeltaForma,
    ConsistencyAnomalyKind.scaleOrPaddingMismatch => [
      S.consDeltaScala(pct(m.subjectScale), pct(p.medianScale)),
      S.consDeltaMargine(pct(m.paddingRatio), pct(p.medianPadding)),
    ].join(' · '),
  };
}

/// Flat Nothing OS banner shown in the Pack tab when visual outliers are found
/// or an applied fix can be undone.
class PackConsistencyBanner extends StatelessWidget {
  const PackConsistencyBanner({
    super.key,
    required this.count,
    required this.canUndo,
    required this.busy,
    required this.onReview,
    required this.onUndo,
  });

  final int count;
  final bool canUndo;
  final bool busy;
  final VoidCallback onReview;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    if (count == 0 && !canUndo) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('pb-consistency-banner'),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpace.md,
        vertical: AppSpace.sm,
      ),
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: count > 0
                  ? t.accentRed.withValues(alpha: 0.14)
                  : t.control,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Icon(
              count > 0
                  ? Icons.auto_awesome_mosaic_outlined
                  : Icons.undo_rounded,
              size: 18,
              color: count > 0 ? t.accentRed : t.text,
            ),
          ),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Text(
              count > 0 ? S.consBannerTitolo(count) : S.consAnnullaUltima,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppType.label,
                fontWeight: FontWeight.w600,
                color: t.text,
              ),
            ),
          ),
          if (canUndo) ...[
            const SizedBox(width: AppSpace.xs),
            _BannerActionPill(
              key: const ValueKey('pb-consistency-banner-undo'),
              label: S.annulla,
              accent: false,
              onTap: busy ? null : onUndo,
            ),
          ],
          if (count > 0) ...[
            const SizedBox(width: AppSpace.xs),
            _BannerActionPill(
              key: const ValueKey('pb-consistency-banner-review'),
              label: S.consBannerRivedi,
              accent: true,
              onTap: busy ? null : onReview,
            ),
          ],
        ],
      ),
    );
  }
}

class _BannerActionPill extends StatelessWidget {
  const _BannerActionPill({
    super.key,
    required this.label,
    required this.accent,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool accent;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final bg = accent ? t.accentRed : t.control;
    final fg = accent ? t.onScrim : t.text;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: Material(
        color: onTap == null ? bg.withValues(alpha: 0.45) : bg,
        borderRadius: BorderRadius.circular(AppRadius.md),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.md,
              vertical: AppSpace.sm,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 14, color: fg),
                  const SizedBox(width: AppSpace.xs),
                ],
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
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
      ),
    );
  }
}

/// Opens the dedicated visual-consistency review sheet.
Future<void> showConsistencySheet(
  BuildContext context, {
  required PackBuilderController controller,
  required Future<void> Function(PbRow row) onOpenEditor,
  required bool previewDark,
}) {
  return showAppSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: false,
    maxFraction: 0.9,
    builder: (ctx) => PackConsistencySheet(
      controller: controller,
      onOpenEditor: onOpenEditor,
      previewDark: previewDark,
    ),
  );
}

/// Dedicated flat Nothing OS review sheet: current vs proposed preview with
/// concrete numeric deltas, separate Protected section (never pre-selected),
/// margin/bbox guide overlay, tap-to-zoom comparison, Ignore and Undo.
class PackConsistencySheet extends StatefulWidget {
  const PackConsistencySheet({
    super.key,
    required this.controller,
    required this.onOpenEditor,
    required this.previewDark,
  });

  final PackBuilderController controller;
  final Future<void> Function(PbRow row) onOpenEditor;
  final bool previewDark;

  @override
  State<PackConsistencySheet> createState() => _PackConsistencySheetState();
}

enum _ConsistencyBackdrop { checker, dark, light }

class _PackConsistencySheetState extends State<PackConsistencySheet> {
  final Set<String> _selectedKeys = {};
  final Map<String, Future<ConsistencyProposalPreview>> _previewFutures = {};
  final Map<String, ConsistencyProposalPreview> _resolvedPreviews = {};
  bool _applying = false;
  bool _showGuidesAll = false;
  bool _infoExpanded = false;
  late _ConsistencyBackdrop _backdrop = _ConsistencyBackdrop.dark;

  PackBuilderController get c => widget.controller;

  List<(PbRow, ConsistencyAnomaly)> _entries() {
    final rowByKey = {for (final r in c.rows) r.original.key: r};
    final out = <(PbRow, ConsistencyAnomaly)>[];
    for (final a in c.consistencyReport.anomalies) {
      final r = rowByKey[a.key];
      if (r != null && !r.excluded) {
        out.add((r, a));
      }
    }
    return out;
  }

  Future<ConsistencyProposalPreview> _previewOf(
    PbRow r,
    ConsistencyAnomaly a,
  ) {
    final cacheKey = '${a.key}|${a.fileSignature}|${a.suggestedFix.name}';
    return _previewFutures.putIfAbsent(cacheKey, () async {
      final res = await c.previewConsistencyProposal(r, a);
      _resolvedPreviews[a.key] = res;
      if (mounted) {
        setState(() {
          if (res.isNegligible) _selectedKeys.remove(a.key);
        });
      }
      return res;
    });
  }

  bool _isSelectable(ConsistencyAnomaly a) {
    final p = _resolvedPreviews[a.key];
    // Never allow selecting or applying while the preview is still loading
    // or when the measured delta is negligible.
    if (p == null || p.isNegligible) return false;
    return a.suggestedFix != ConsistencyFixKind.openEditor;
  }

  Widget _wrapBackdrop({
    required Widget child,
    required double radius,
    required double cell,
  }) {
    final r = BorderRadius.circular(radius);
    return ClipRRect(
      borderRadius: r,
      child: switch (_backdrop) {
        _ConsistencyBackdrop.checker => Checkerboard(
          cell: cell,
          child: child,
        ),
        _ConsistencyBackdrop.dark => DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppTokens.dark.raised, AppTokens.dark.page],
            ),
          ),
          child: child,
        ),
        _ConsistencyBackdrop.light => DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [AppTokens.light.card, AppTokens.light.tertiary],
            ),
          ),
          child: child,
        ),
      },
    );
  }

  Future<void> _applyTargets(List<(PbRow, ConsistencyAnomaly)> targets) async {
    final actionable = [
      for (final t in targets)
        if (_isSelectable(t.$2)) t,
    ];
    if (actionable.isEmpty || _applying) return;
    final customCount = actionable.where((t) => c.isUserCustomized(t.$1)).length;
    var confirmCustom = false;
    if (customCount > 0) {
      final ok =
          await showAppDialog<bool>(
            context: context,
            builder: (dialogCtx) => AppDialog(
              title: S.consConfermaCustomTitolo,
              body: S.consConfermaCustomCorpo(customCount),
              actions: [
                _BannerActionPill(
                  label: S.annulla,
                  accent: false,
                  onTap: () => Navigator.pop(dialogCtx, false),
                ),
                _BannerActionPill(
                  label: S.consApplica,
                  accent: true,
                  onTap: () => Navigator.pop(dialogCtx, true),
                ),
              ],
            ),
          ) ??
          false;
      if (!ok || !mounted) return;
      confirmCustom = true;
    }
    setState(() => _applying = true);
    try {
      final n = await c.applyConsistencyFixes(
        targets: actionable,
        confirmOverwriteCustomized: confirmCustom,
      );
      if (!mounted) return;
      _selectedKeys.removeAll(actionable.map((e) => e.$2.key));
      if (n > 0) {
        showMsg(
          context,
          S.consApplicataMsg(n),
          actionLabel: S.btnAnnulla,
          onAction: () => unawaited(c.undoLastConsistencyFix()),
        );
      }
    } catch (e) {
      if (mounted) showErr(context, e);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _openZoomCompare({
    required PbRow row,
    required ConsistencyAnomaly anomaly,
    required ConsistencyProposalPreview? preview,
  }) async {
    final t = context.tokens;
    final currentIcon = c.generatedById(row.generatedId);
    final safeMargin =
        (c.consistencyReport.profile?.medianPadding ?? 0.135).clamp(0.08, 0.22);
    final summary = formatConsistencyDeltaSummary(
      anomaly: anomaly,
      profile: c.consistencyReport.profile,
      delta: preview?.delta,
    );
    var showGuide = true;
    await showAppDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (dialogCtx, setD) {
          Widget zoomedBox({
            required String label,
            required Widget child,
            IconConsistencyMetrics? metrics,
          }) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 112,
                  height: 112,
                  child: _wrapBackdrop(
                    radius: AppRadius.md,
                    cell: 10,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Center(child: child),
                        if (showGuide && metrics != null)
                          CustomPaint(
                            painter: _GuideOverlayPainter(
                              metrics: metrics,
                              safeMargin: safeMargin,
                              safeColor: t.text2.withValues(alpha: 0.55),
                              bboxColor: t.accentRed.withValues(alpha: 0.75),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w600,
                    color: t.text2,
                  ),
                ),
              ],
            );
          }

          final curWidget = _currentIconWidget(currentIcon, size: 96, t: t);
          final propBytes = preview?.proposedBytes;
          final propWidget = (propBytes != null && propBytes.isNotEmpty)
              ? Image.memory(
                  propBytes,
                  width: 96,
                  height: 96,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                )
              : Icon(Icons.tune_rounded, size: 32, color: t.text2);

          return AppDialog(
            title: '${c.nameOf(row)} · ${S.consZoomTitolo}',
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    zoomedBox(
                      label: S.consAttuale,
                      child: curWidget,
                      metrics: anomaly.metrics,
                    ),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 18,
                      color: t.text3,
                    ),
                    zoomedBox(
                      label: S.consProposta,
                      child: propWidget,
                      metrics: preview?.proposedMetrics ?? anomaly.metrics,
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.md),
                Text(
                  summary,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
                if (preview?.delta != null) ...[
                  const SizedBox(height: AppSpace.xs),
                  Text(
                    S.consPixelDiff(
                      (preview!.delta!.pixelDiffRatio * 100).round(),
                    ),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: AppType.caption,
                      color: t.text3,
                    ),
                  ),
                ],
                const SizedBox(height: AppSpace.sm),
                Center(
                  child: _BannerActionPill(
                    label: S.consGuidaOverlay,
                    icon: showGuide
                        ? Icons.grid_on_rounded
                        : Icons.grid_off_rounded,
                    accent: false,
                    onTap: () => setD(() => showGuide = !showGuide),
                  ),
                ),
              ],
            ),
            actions: [
              _BannerActionPill(
                label: S.chiudi,
                accent: false,
                onTap: () => Navigator.pop(dialogCtx),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _currentIconWidget(
    PbIcon? currentIcon, {
    required double size,
    required AppTokens t,
  }) {
    if (currentIcon?.bytes != null) {
      return Image.memory(
        currentIcon!.bytes!,
        width: size,
        height: size,
        fit: BoxFit.contain,
        gaplessPlayback: true,
      );
    }
    if (currentIcon?.path != null) {
      return Image.file(
        File(currentIcon!.path!),
        width: size,
        height: size,
        fit: BoxFit.contain,
        cacheWidth: (size * 2).round(),
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Icon(
          Icons.image_not_supported_outlined,
          size: 24,
          color: t.text3,
        ),
      );
    }
    return Icon(Icons.image_not_supported_outlined, size: 24, color: t.text3);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final items = _entries();
        final validKeys = {for (final e in items) e.$2.key};
        _selectedKeys.removeWhere((k) => !validKeys.contains(k));

        final standardItems = <(PbRow, ConsistencyAnomaly)>[];
        final protectedItems = <(PbRow, ConsistencyAnomaly)>[];
        final infoOnlyItems = <(PbRow, ConsistencyAnomaly)>[];
        for (final entry in items) {
          final resolved = _resolvedPreviews[entry.$2.key];
          if (resolved != null && resolved.isNegligible) {
            infoOnlyItems.add(entry);
          } else if (c.isUserCustomized(entry.$1)) {
            protectedItems.add(entry);
          } else {
            standardItems.add(entry);
          }
        }
        final actionableCount = standardItems.length + protectedItems.length;

        final selectableStandardKeys = {
          for (final e in standardItems)
            if (_isSelectable(e.$2)) e.$2.key,
        };
        final allStandardSelected =
            selectableStandardKeys.isNotEmpty &&
            selectableStandardKeys.every(_selectedKeys.contains);

        final selectedTargets = [
          for (final e in [...standardItems, ...protectedItems])
            if (_selectedKeys.contains(e.$2.key) && _isSelectable(e.$2)) e,
        ];
        final selectedStdCount = selectedTargets
            .where((e) => !c.isUserCustomized(e.$1))
            .length;
        final selectedProtCount = selectedTargets.length - selectedStdCount;

        final applyLabel = switch ((selectedStdCount, selectedProtCount)) {
          (0, 0) => S.consApplica,
          (final s, 0) => S.consApplicaN(s),
          (0, final p) => S.consApplicaSoloProtette(p),
          (final s, final p) => S.consApplicaConProtette(s, p),
        };

        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.88,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.only(
                    top: AppSpace.sm,
                    bottom: AppSpace.md,
                  ),
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: t.handle,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      S.consFoglioTitolo(actionableCount),
                      style: UiText.sheetTitle(context),
                    ),
                    const SizedBox(height: AppSpace.xxs),
                    Text(
                      S.consFoglioSottotitolo,
                      style: TextStyle(
                        fontSize: AppType.label,
                        color: t.text2,
                      ),
                    ),
                    if (items.isNotEmpty) ...[
                      const SizedBox(height: AppSpace.sm),
                      Row(
                        children: [
                          Expanded(
                            child: NSegmented<_ConsistencyBackdrop>(
                              key: const ValueKey('cons-backdrop-seg'),
                              segments: [
                                NSegment(
                                  _ConsistencyBackdrop.checker,
                                  S.consSfondoScacchiera,
                                ),
                                NSegment(
                                  _ConsistencyBackdrop.dark,
                                  S.consSfondoScuro,
                                ),
                                NSegment(
                                  _ConsistencyBackdrop.light,
                                  S.consSfondoChiaro,
                                ),
                              ],
                              selected: _backdrop,
                              onChanged: (v) => setState(() => _backdrop = v),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpace.xs),
                      Wrap(
                        spacing: AppSpace.sm,
                        runSpacing: AppSpace.xs,
                        children: [
                          if (selectableStandardKeys.isNotEmpty)
                            _BannerActionPill(
                              key: const ValueKey('cons-select-all'),
                              label: allStandardSelected
                                  ? S.consDeseleziona
                                  : S.consSelezionaStandard,
                              accent: false,
                              onTap: _applying
                                  ? null
                                  : () => setState(() {
                                      if (allStandardSelected) {
                                        _selectedKeys.removeAll(
                                          selectableStandardKeys,
                                        );
                                      } else {
                                        _selectedKeys.addAll(
                                          selectableStandardKeys,
                                        );
                                      }
                                    }),
                            ),
                          _BannerActionPill(
                            key: const ValueKey('cons-toggle-guides'),
                            label: S.consGuidaOverlay,
                            icon: _showGuidesAll
                                ? Icons.grid_on_rounded
                                : Icons.grid_off_rounded,
                            accent: false,
                            onTap: () => setState(
                              () => _showGuidesAll = !_showGuidesAll,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(AppSpace.xxl),
                  child: Center(
                    child: Text(
                      S.consOk,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: AppType.body,
                        color: t.text2,
                      ),
                    ),
                  ),
                )
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.xl,
                    ),
                    children: [
                      if (standardItems.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.only(bottom: AppSpace.xs),
                          child: Text(
                            S.consSezioneStandard(standardItems.length),
                            key: const ValueKey('cons-section-standard'),
                            style: TextStyle(
                              fontSize: AppType.label,
                              fontWeight: FontWeight.w700,
                              color: t.text2,
                            ),
                          ),
                        ),
                        for (var i = 0; i < standardItems.length; i++) ...[
                          if (i > 0) const SizedBox(height: AppSpace.sm),
                          _anomalyCard(
                            context,
                            standardItems[i].$1,
                            standardItems[i].$2,
                            customized: false,
                          ),
                        ],
                      ],
                      if (protectedItems.isNotEmpty) ...[
                        SizedBox(
                          height: standardItems.isEmpty
                              ? 0
                              : AppSpace.lg,
                        ),
                        Row(
                          children: [
                            Icon(
                              Icons.shield_outlined,
                              size: 16,
                              color: t.text2,
                            ),
                            const SizedBox(width: AppSpace.xs),
                            Expanded(
                              child: Text(
                                S.consSezioneProtette(protectedItems.length),
                                key: const ValueKey('cons-section-protected'),
                                style: TextStyle(
                                  fontSize: AppType.label,
                                  fontWeight: FontWeight.w700,
                                  color: t.text,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpace.xxs),
                        Text(
                          S.consSezioneProtetteSub,
                          style: TextStyle(
                            fontSize: AppType.caption,
                            color: t.text3,
                          ),
                        ),
                        const SizedBox(height: AppSpace.sm),
                        for (var i = 0; i < protectedItems.length; i++) ...[
                          if (i > 0) const SizedBox(height: AppSpace.sm),
                          _anomalyCard(
                            context,
                            protectedItems[i].$1,
                            protectedItems[i].$2,
                            customized: true,
                          ),
                        ],
                      ],
                      if (infoOnlyItems.isNotEmpty) ...[
                        SizedBox(
                          height: (standardItems.isEmpty && protectedItems.isEmpty)
                              ? 0
                              : AppSpace.lg,
                        ),
                        InkWell(
                          key: const ValueKey('cons-toggle-solo-info'),
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          onTap: () =>
                              setState(() => _infoExpanded = !_infoExpanded),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpace.md,
                              vertical: AppSpace.sm,
                            ),
                            decoration: BoxDecoration(
                              color: t.raised,
                              borderRadius: BorderRadius.circular(AppRadius.md),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        S.consSezioneSoloInfo(infoOnlyItems.length),
                                        key: const ValueKey('cons-section-solo-info'),
                                        style: TextStyle(
                                          fontSize: AppType.label,
                                          fontWeight: FontWeight.w700,
                                          color: t.text2,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        S.consSoloInfoSub,
                                        style: TextStyle(
                                          fontSize: AppType.caption,
                                          color: t.text3,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  _infoExpanded
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  color: t.text3,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_infoExpanded) ...[
                          const SizedBox(height: AppSpace.sm),
                          for (var i = 0; i < infoOnlyItems.length; i++) ...[
                            if (i > 0) const SizedBox(height: AppSpace.sm),
                            _anomalyCard(
                              context,
                              infoOnlyItems[i].$1,
                              infoOnlyItems[i].$2,
                              customized: c.isUserCustomized(infoOnlyItems[i].$1),
                              infoOnly: true,
                            ),
                          ],
                        ],
                      ],
                    ],
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.xl,
                  AppSpace.md,
                  AppSpace.xl,
                  AppSpace.lg,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: NSecondaryButton(
                        key: const ValueKey('cons-close'),
                        label: S.chiudi,
                        expand: true,
                        onPressed: _applying
                            ? null
                            : () => Navigator.pop(context),
                      ),
                    ),
                    if (items.isNotEmpty) ...[
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        flex: 2,
                        child: NPrimaryButton(
                          key: const ValueKey('cons-apply-selected'),
                          icon: Icons.check_rounded,
                          label: applyLabel,
                          onPressed: _applying || selectedTargets.isEmpty
                              ? null
                              : () => _applyTargets(selectedTargets),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _anomalyCard(
    BuildContext context,
    PbRow row,
    ConsistencyAnomaly anomaly, {
    required bool customized,
    bool infoOnly = false,
  }) {
    final t = context.tokens;
    final currentIcon = c.generatedById(row.generatedId);
    final safeMargin =
        (c.consistencyReport.profile?.medianPadding ?? 0.135).clamp(0.08, 0.22);
    // Clean render by default: guides show only when explicitly toggled on.
    final showGuide = _showGuidesAll;

    return FutureBuilder<ConsistencyProposalPreview>(
      future: _previewOf(row, anomaly),
      builder: (ctx, snap) {
        final preview = snap.data ?? _resolvedPreviews[anomaly.key];
        final loading =
            snap.connectionState == ConnectionState.waiting && preview == null;
        final negligible = infoOnly || (preview?.isNegligible ?? false);
        final canApply =
            !loading &&
            !negligible &&
            anomaly.suggestedFix != ConsistencyFixKind.openEditor;
        final selected = canApply && _selectedKeys.contains(anomaly.key);
        final deltaSummary = formatConsistencyDeltaSummary(
          anomaly: anomaly,
          profile: c.consistencyReport.profile,
          delta: preview?.delta,
        );

        Widget previewTile({
          required String label,
          required Widget child,
          IconConsistencyMetrics? metrics,
        }) {
          return Column(
            children: [
              SizedBox(
                width: 68,
                height: 68,
                child: _wrapBackdrop(
                  radius: AppRadius.md,
                  cell: 8,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Center(child: child),
                      if (showGuide && metrics != null)
                        CustomPaint(
                          painter: _GuideOverlayPainter(
                            metrics: metrics,
                            safeMargin: safeMargin,
                            safeColor: t.text2.withValues(alpha: 0.50),
                            bboxColor: t.accentRed.withValues(alpha: 0.70),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              Text(
                label,
                style: TextStyle(fontSize: AppType.caption, color: t.text3),
              ),
            ],
          );
        }

        final propBytes = preview?.proposedBytes;
        final Widget proposedChild;
        if (loading) {
          proposedChild = SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: t.text2),
          );
        } else if (propBytes == null || propBytes.isEmpty) {
          proposedChild = Icon(Icons.tune_rounded, size: 22, color: t.text2);
        } else {
          proposedChild = Image.memory(
            propBytes,
            width: 56,
            height: 56,
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) =>
                Icon(Icons.auto_fix_high_rounded, size: 22, color: t.text2),
          );
        }

        return Container(
          key: ValueKey('cons-item-${anomaly.key}'),
          padding: const EdgeInsets.all(AppSpace.md),
          decoration: BoxDecoration(
            color: negligible ? t.page : t.card,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (!negligible) ...[
                    InkWell(
                      key: ValueKey('cons-check-${anomaly.key}'),
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      onTap: (_applying || !canApply)
                          ? null
                          : () => setState(() {
                              if (selected) {
                                _selectedKeys.remove(anomaly.key);
                              } else {
                                _selectedKeys.add(anomaly.key);
                              }
                            }),
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpace.xs),
                        child: Icon(
                          selected
                              ? Icons.check_box_rounded
                              : Icons.check_box_outline_blank_rounded,
                          size: 20,
                          color: !canApply
                              ? t.text3.withValues(alpha: 0.35)
                              : (selected ? t.accentRed : t.text3),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpace.xs),
                  ],
                  Expanded(
                    child: Text(
                      c.nameOf(row),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppType.body,
                        fontWeight: FontWeight.w700,
                        color: t.text,
                      ),
                    ),
                  ),
                  if (customized)
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.sm,
                          vertical: AppSpace.xxs,
                        ),
                        decoration: BoxDecoration(
                          color: t.control,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: t.text3.withValues(alpha: 0.24),
                          ),
                        ),
                        child: Text(
                          S.consProtettaBadge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppType.caption,
                            fontWeight: FontWeight.w600,
                            color: t.text2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppSpace.sm),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  InkWell(
                    key: ValueKey('cons-zoom-${anomaly.key}'),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    onTap: () => _openZoomCompare(
                      row: row,
                      anomaly: anomaly,
                      preview: preview,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        previewTile(
                          label: S.consAttuale,
                          child: _currentIconWidget(
                            currentIcon,
                            size: 56,
                            t: t,
                          ),
                          metrics: anomaly.metrics,
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            AppSpace.xs,
                            0,
                            AppSpace.xs,
                            AppSpace.lg,
                          ),
                          child: Icon(
                            Icons.arrow_forward_rounded,
                            size: 16,
                            color: t.text3,
                          ),
                        ),
                        previewTile(
                          label: S.consProposta,
                          child: proposedChild,
                          metrics: preview?.proposedMetrics ?? anomaly.metrics,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          consistencyReasonLabel(anomaly.kind),
                          style: TextStyle(
                            fontSize: AppType.label,
                            fontWeight: FontWeight.w600,
                            color: t.text,
                          ),
                        ),
                        const SizedBox(height: AppSpace.xs),
                        Text(
                          deltaSummary,
                          key: ValueKey('cons-delta-${anomaly.key}'),
                          style: TextStyle(
                            fontSize: AppType.caption,
                            fontWeight: FontWeight.w600,
                            color: negligible ? t.text3 : t.text2,
                          ),
                        ),
                        const SizedBox(height: AppSpace.xxs),
                        Text(
                          S.consToccaPerZoom,
                          style: TextStyle(
                            fontSize: AppType.caption,
                            color: t.text3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.sm),
              Row(
                children: [
                  _BannerActionPill(
                    key: ValueKey('cons-ignore-${anomaly.key}'),
                    label: S.consIgnoraBreve,
                    accent: false,
                    onTap: _applying
                        ? null
                        : () => c.ignoreConsistencyAnomaly(anomaly),
                  ),
                  const Spacer(),
                  _BannerActionPill(
                    key: ValueKey('cons-editor-${anomaly.key}'),
                    label: S.consApriEditorBreve,
                    icon: Icons.tune_rounded,
                    accent: false,
                    onTap: _applying
                        ? null
                        : () {
                            Navigator.pop(context);
                            widget.onOpenEditor(row);
                          },
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Draws a subtle safe-area margin guide and the measured subject bounding box
/// over the current / proposed previews so scale and padding shifts are visible.
class _GuideOverlayPainter extends CustomPainter {
  const _GuideOverlayPainter({
    required this.metrics,
    required this.safeMargin,
    required this.safeColor,
    required this.bboxColor,
  });

  final IconConsistencyMetrics metrics;
  final double safeMargin;
  final Color safeColor;
  final Color bboxColor;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final insetX = w * safeMargin;
    final insetY = h * safeMargin;
    final safeRect = Rect.fromLTRB(insetX, insetY, w - insetX, h - insetY);
    final safePaint = Paint()
      ..color = safeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    _drawDashedRect(canvas, safeRect, safePaint, dash: 3.5, gap: 2.5);

    if (metrics.subjectScale > 0.02 &&
        metrics.subjectRight > metrics.subjectLeft &&
        metrics.subjectBottom > metrics.subjectTop) {
      final subRect = Rect.fromLTRB(
        metrics.subjectLeft * w,
        metrics.subjectTop * h,
        metrics.subjectRight * w,
        metrics.subjectBottom * h,
      );
      final bboxPaint = Paint()
        ..color = bboxColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawRect(subRect, bboxPaint);
    }
  }

  void _drawDashedRect(
    Canvas canvas,
    Rect r,
    Paint p, {
    required double dash,
    required double gap,
  }) {
    void drawSeg(Offset a, Offset b) {
      final total = (b - a).distance;
      if (total <= 0) return;
      final dir = (b - a) / total;
      var d = 0.0;
      while (d < total) {
        final end = math.min(total, d + dash);
        canvas.drawLine(a + dir * d, a + dir * end, p);
        d += dash + gap;
      }
    }

    drawSeg(r.topLeft, r.topRight);
    drawSeg(r.topRight, r.bottomRight);
    drawSeg(r.bottomRight, r.bottomLeft);
    drawSeg(r.bottomLeft, r.topLeft);
  }

  @override
  bool shouldRepaint(covariant _GuideOverlayPainter old) =>
      old.metrics != metrics ||
      old.safeMargin != safeMargin ||
      old.safeColor != safeColor ||
      old.bboxColor != bboxColor;
}
