import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../l10n/strings.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/n_components.dart';
import 'pb_controller.dart';
import 'pb_model.dart';
import '../../app/design_tokens.dart';

/// "Change background" of the whole pack: plate opacity and colour, applied to
/// every icon from its saved cut-out (no segmentation again).
Future<void> showPlateSheet(BuildContext context, PackBuilderController c) =>
    showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _PlateSheet(c: c),
    );

class _PlateSheet extends StatefulWidget {
  const _PlateSheet({required this.c});

  final PackBuilderController c;

  @override
  State<_PlateSheet> createState() => _PlateSheetState();
}

class _PlateSheetState extends State<_PlateSheet> {
  late double _opacity = widget.c.plate?.opacity ?? (0x38 / 255);
  late String _mode = widget.c.plate?.mode ?? 'auto';

  /// True while the pack is re-composed: the sheet shows the progress and Cancel.
  bool _running = false;

  /// Starts the re-composition. The sheet stays open with progress and a
  /// Cancel button; icons already done are kept when it is cancelled.
  Future<void> _apply() async {
    final c = widget.c;
    c.plate = PlateOverride(opacity: _opacity, mode: _mode);
    setState(() => _running = true);
    await c.generateFromOriginals(
      only: [
        for (final r in c.rows)
          if (!r.excluded) r,
      ],
      dark: _mode == 'dark' ? true : (_mode == 'light' ? false : null),
    );
    if (mounted) setState(() => _running = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final shown = c.generated.take(6).toList();
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => Padding(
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
            const SizedBox(height: AppSpace.lg),
            // the icons as they are now: the new plate shows once applied
            if (shown.isNotEmpty) ...[
              Container(
                height: 76,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.md,
                  vertical: AppSpace.sm,
                ),
                decoration: BoxDecoration(
                  color: context.tokens.control,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  border: Border.all(
                    color: context.tokens.text3.withValues(alpha: 0.14),
                  ),
                ),
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final g in shown)
                      Padding(
                        padding: const EdgeInsets.only(right: AppSpace.sm),
                        child: Center(child: g.image(size: 52)),
                      ),
                  ],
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
              value: _opacity,
              min: 0.1,
              max: 1.0,
              valueLabel: '${(_opacity * 100).round()}%',
              enabled: !_running,
              onChanged: _running ? null : (v) => setState(() => _opacity = v),
            ),
            const SizedBox(height: AppSpace.lg),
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
                    child: SizedBox(
                      height: 52,
                      child: NSecondaryButton(
                        key: const ValueKey('plate-cancel'),
                        label: S.annulla,
                        expand: true,
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: NPrimaryButton(
                      key: const ValueKey('plate-apply'),
                      icon: Icons.format_paint_outlined,
                      label: S.ux1bApplyAll,
                      onPressed: c.busy || c.rows.isEmpty ? null : _apply,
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
