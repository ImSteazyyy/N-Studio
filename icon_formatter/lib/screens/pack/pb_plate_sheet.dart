import 'dart:io';

import 'package:flutter/material.dart';

import '../../app/design_tokens.dart';
import '../../app/state.dart';
import '../../app/storage.dart';
import '../../app/theme.dart';
import '../../l10n/strings.dart';
import '../../services/foreground_store.dart';
import '../../widgets/common.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/n_components.dart';
import 'pb_controller.dart';
import 'pb_model.dart';
import 'pb_theme_sheet.dart' show ShapeRiskDisclaimerBanner;

/// "Change background" of the whole pack: plate opacity and colour, applied to
/// every icon from its saved cut-out (no segmentation again).
Future<void> showPlateSheet(
  BuildContext context,
  PackBuilderController c, {
  List<PbRow>? onlyRows,
}) => showAppSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _PlateSheet(c: c, onlyRows: onlyRows),
);

class _PlateSheet extends StatefulWidget {
  const _PlateSheet({required this.c, this.onlyRows});

  final PackBuilderController c;
  final List<PbRow>? onlyRows;

  @override
  State<_PlateSheet> createState() => _PlateSheetState();
}

class _PlateSheetState extends State<_PlateSheet> {
  late double _opacity = (widget.c.plate?.opacity ?? (0x38 / 255)).clamp(
    0.12,
    0.35,
  );
  late String _mode = widget.c.plate?.mode ?? 'auto';
  late double _lightStrength = AppState.I.lightProtectionStrength;
  late bool _contactShadow = AppState.I.lightContactShadow;
  bool _applyFilteredOnly = false;

  /// True while the pack is re-composed: the sheet shows the progress and Cancel.
  bool _running = false;

  /// Starts the re-composition. The sheet stays open with progress and a
  /// Cancel button; icons already done are kept when it is cancelled.
  Future<void> _apply() async {
    final c = widget.c;
    c.plate = PlateOverride(opacity: _opacity, mode: _mode);
    AppState.I.update(() {
      AppState.I.lightProtectionStrength = _lightStrength;
      AppState.I.lightContactShadow = _contactShadow;
    });
    final filtered = widget.onlyRows;
    final targetRows =
        (_applyFilteredOnly && filtered != null && filtered.isNotEmpty)
        ? filtered
        : [
            for (final r in c.rows)
              if (!r.excluded) r,
          ];
    setState(() => _running = true);
    await c.generateFromOriginals(
      only: targetRows,
      dark: _mode == 'dark' ? true : (_mode == 'light' ? false : null),
    );
    if (mounted) setState(() => _running = false);
  }

  Future<void> _saveProfile() async {
    final ctrl = TextEditingController();
    final name = await showAppDialog<String>(
      context: context,
      builder: (ctx) => AppDialog(
        title: S.pbPlateSaveProfileTitle,
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(hintText: S.pbPlateProfileNameHint),
        ),
        actions: [
          NSecondaryButton(
            label: S.annulla,
            onPressed: () => Navigator.pop(ctx),
          ),
          NPrimaryButton(
            label: S.pbPlateSaveBtn,
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty) return;
    AppState.I.update(() {
      AppState.I.plateProfiles.removeWhere((p) => p['name'] == name);
      AppState.I.plateProfiles.add({
        'name': name,
        'opacity': _opacity,
        'mode': _mode,
      });
    });
    if (mounted) setState(() {});
  }

  Widget _sampleThumb(PackBuilderController c, PbRow r, {required bool dark}) {
    final altPath = dark
        ? c.darkVariantByKey[r.original.key]
        : c.lightVariantByKey[r.original.key];
    if (altPath != null && File(altPath).existsSync()) {
      return Image.file(
        File(altPath),
        width: 40,
        height: 40,
        fit: BoxFit.contain,
      );
    }
    final g = c.generatedById(r.generatedId);
    if (g != null) return g.image(size: 40);
    return const SizedBox(width: 40, height: 40);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final sampleRows = [
      for (final r in c.rows)
        if (!r.excluded && r.generatedId != null) r,
    ].take(4).toList();
    final profiles = AppState.I.plateProfiles;
    var readyCutouts = 0;
    if (AppPaths.ready) {
      final store = ForegroundStore.shared;
      for (final r in c.rows) {
        if (!r.excluded && store.has(c.masterKeyOf(r.original))) {
          readyCutouts++;
        }
      }
    }
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(
          AppSpace.xl,
          0,
          AppSpace.xl,
          AppSpace.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              S.ux1bChangeBg,
              textAlign: TextAlign.center,
              style: UiText.sheetTitle(context),
            ),
            const SizedBox(height: AppSpace.xs),
            Text(
              S.ux1bPlateHint,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: AppType.body, color: Palette.text2),
            ),
            const SizedBox(height: AppSpace.sm),
            const ShapeRiskDisclaimerBanner(),
            const SizedBox(height: AppSpace.md),
            Wrap(
              spacing: AppSpace.sm,
              runSpacing: AppSpace.sm,
              alignment: WrapAlignment.center,
              children: [
                for (final prof in profiles)
                  SizedBox(
                    height: 32,
                    child: InputChip(
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      label: Text(
                        '${prof['name'] ?? ''}',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: AppType.label,
                          color: ((prof['opacity'] as num?)?.toDouble() ==
                                      _opacity &&
                                  prof['mode'] == _mode)
                              ? context.tokens.accentRed
                              : Palette.text,
                        ),
                      ),
                      onPressed: _running
                          ? null
                          : () => setState(() {
                                _opacity = ((prof['opacity'] as num?)
                                            ?.toDouble() ??
                                        _opacity)
                                    .clamp(0.12, 0.35);
                                _mode = (prof['mode'] as String?) ?? _mode;
                              }),
                      onDeleted: (_running ||
                              AppState.defaultPlateProfiles().any(
                                (d) => d['name'] == prof['name'],
                              ))
                          ? null
                          : () {
                              AppState.I.update(() {
                                AppState.I.plateProfiles.removeWhere(
                                  (p) => p['name'] == prof['name'],
                                );
                              });
                              setState(() {});
                            },
                    ),
                  ),
                SizedBox(
                  height: 32,
                  child: ActionChip(
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    avatar: const Icon(Icons.bookmark_add_outlined, size: 15),
                    label: Text(
                      S.pbPlateAddProfileChip,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(fontSize: AppType.label),
                    ),
                    onPressed: _running ? null : _saveProfile,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.md),
            if (sampleRows.isNotEmpty) ...[
              Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadius.card),
                ),
                clipBehavior: Clip.antiAlias,
                child: IntrinsicHeight(
                  child: Row(
                    children: [
                      Expanded(
                        child: Container(
                          color: AppTokens.light.page,
                          padding: const EdgeInsets.all(AppSpace.sm),
                          child: Column(
                            children: [
                              Wrap(
                                spacing: AppSpace.xs,
                                runSpacing: AppSpace.xs,
                                alignment: WrapAlignment.center,
                                children: [
                                  for (final r in sampleRows)
                                    _sampleThumb(c, r, dark: false),
                                ],
                              ),
                              const SizedBox(height: AppSpace.xs),
                              Text(
                                S.pbPhaseLight,
                                style: TextStyle(
                                  fontSize: AppType.label,
                                  fontWeight: FontWeight.w600,
                                  color: AppTokens.light.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Container(
                        width: 1,
                        color: context.tokens.text3.withValues(alpha: 0.16),
                      ),
                      Expanded(
                        child: Container(
                          color: AppTokens.dark.page,
                          padding: const EdgeInsets.all(AppSpace.sm),
                          child: Column(
                            children: [
                              Wrap(
                                spacing: AppSpace.xs,
                                runSpacing: AppSpace.xs,
                                alignment: WrapAlignment.center,
                                children: [
                                  for (final r in sampleRows)
                                    _sampleThumb(c, r, dark: true),
                                ],
                              ),
                              const SizedBox(height: AppSpace.xs),
                              Text(
                                S.pbPhaseDark,
                                style: TextStyle(
                                  fontSize: AppType.label,
                                  fontWeight: FontWeight.w600,
                                  color: AppTokens.dark.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.md),
            ],
            NSegmented<String>(
              key: const ValueKey('plate-mode'),
              segments: [
                NSegment('auto', S.ux1bPlateAuto),
                NSegment('dark', S.ux1bPlateDark),
                NSegment('light', S.ux1bPlateLight),
              ],
              selected: _mode,
              onChanged: _running ? null : (v) => setState(() => _mode = v),
            ),
            const SizedBox(height: AppSpace.md),
            NPillSlider(
              key: const ValueKey('plate-opacity'),
              label: S.ux1bPlateOpacity,
              value: _opacity.clamp(0.12, 0.35),
              min: 0.12,
              max: 0.35,
              valueLabel: '${(_opacity * 100).round()}%',
              enabled: !_running,
              onChanged: _running
                  ? null
                  : (v) => setState(() => _opacity = v.clamp(0.12, 0.35)),
            ),
            const SizedBox(height: AppSpace.sm),
            NPillSlider(
              key: const ValueKey('plate-light-strength'),
              label: S.pbPlateLightProtection,
              value: _lightStrength,
              min: 0.5,
              max: 1.5,
              valueLabel: '${(_lightStrength * 100).round()}%',
              enabled: !_running,
              onChanged: _running
                  ? null
                  : (v) => setState(() => _lightStrength = v),
            ),
            const SizedBox(height: AppSpace.xs),
            SwitchListTile.adaptive(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(
                S.pbPlateContactShadow,
                style: TextStyle(fontSize: AppType.label, color: Palette.text),
              ),
              value: _contactShadow,
              onChanged: _running
                  ? null
                  : (v) => setState(() => _contactShadow = v),
            ),
            if (widget.onlyRows != null &&
                widget.onlyRows!.isNotEmpty &&
                widget.onlyRows!.length <
                    c.rows.where((r) => !r.excluded).length) ...[
              const SizedBox(height: AppSpace.xs),
              NSegmented<bool>(
                segments: [
                  NSegment(
                    false,
                    S.pbPlateScopeAll(c.rows.where((r) => !r.excluded).length),
                  ),
                  NSegment(
                    true,
                    S.pbPlateScopeFiltered(widget.onlyRows!.length),
                  ),
                ],
                selected: _applyFilteredOnly,
                onChanged: _running
                    ? null
                    : (v) => setState(() => _applyFilteredOnly = v),
              ),
            ],
            const SizedBox(height: AppSpace.xs),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.verified_outlined,
                  size: 15,
                  color: Palette.text2,
                ),
                const SizedBox(width: AppSpace.xs),
                Flexible(
                  child: Text(
                    readyCutouts > 0
                        ? S.pbPlateUseCutoutsCount(readyCutouts)
                        : S.pbPlateUseCutouts,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: Palette.text2,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.md),
            if (_running) ...[
              LinearProgressIndicator(
                key: const ValueKey('plate-progress'),
                value: c.progress,
              ),
              const SizedBox(height: AppSpace.sm),
              Text(
                c.status ?? '',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: AppType.label, color: Palette.text2),
              ),
              const SizedBox(height: AppSpace.md),
              SizedBox(
                height: 52,
                child: NSecondaryButton(
                  key: const ValueKey('plate-cancel'),
                  icon: Icons.close_rounded,
                  label: S.annulla,
                  expand: true,
                  onPressed: c.cancelGeneration,
                ),
              ),
            ] else
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 48,
                      child: NSecondaryButton(
                        key: const ValueKey('plate-cancel'),
                        label: S.annulla,
                        expand: true,
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    flex: 4,
                    child: SizedBox(
                      height: 48,
                      child: NPrimaryButton(
                        key: const ValueKey('plate-apply'),
                        icon: Icons.format_paint_outlined,
                        label: S.ux1bApplyAll,
                        onPressed: c.busy || c.rows.isEmpty ? null : _apply,
                      ),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
