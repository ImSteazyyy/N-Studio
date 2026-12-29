import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../app/design_tokens.dart';
import '../../app/theme.dart';
import '../../l10n/strings.dart';
import '../../widgets/common.dart';
import 'pb_model.dart';

/// One way to treat the icon, as the picker shows it.
class TreatmentOption {
  const TreatmentOption(
    this.value,
    this.icon,
    this.title,
    this.hint, {
    this.recommended = false,
  });

  final EditTreatment value;
  final IconData icon;
  final String title;
  final String hint;
  final bool recommended;
}

/// Height of one radio card. All cards share it, so a row always lines up.
const double _kCardHeight = 104;

/// Choice of the edit page: a 2x2 grid of single-choice radio cards, each with
/// a live thumbnail of the icon under that treatment. The rarer options sit
/// behind the "Advanced" fold, collapsed unless the icon already uses one.
class TreatmentPicker extends StatefulWidget {
  const TreatmentPicker({
    super.key,
    required this.value,
    required this.onChanged,
    this.thumbnail,
    this.enabled = true,
    this.promotePlaceOnly = false,
  });

  final EditTreatment value;
  final ValueChanged<EditTreatment> onChanged;

  /// Thumbnail of one treatment; null while there is no image to show.
  final Future<Uint8List> Function(EditTreatment treatment)? thumbnail;

  /// False until an image is picked: the cards stay visible but dimmed.
  final bool enabled;

  /// True when the picked image is already a transparent PNG with no background:
  /// promotes "Solo posizione" into the primary 2x2 grid as recommended.
  final bool promotePlaceOnly;

  @override
  State<TreatmentPicker> createState() => _TreatmentPickerState();
}

List<TreatmentOption> _mainOptionsFor({required bool promotePlaceOnly}) {
  if (promotePlaceOnly) {
    return [
      TreatmentOption(
        EditTreatment.placeOnly,
        Icons.crop_free_rounded,
        S.pbOptIconaT,
        S.editSoloPosizioneConsigliato,
        recommended: true,
      ),
      TreatmentOption(
        EditTreatment.auto,
        Icons.auto_awesome_rounded,
        S.modoAuto,
        S.ux1bHintAuto,
      ),
      TreatmentOption(
        EditTreatment.asIs,
        Icons.category_outlined,
        S.pbOptSimboloT,
        S.ux1bHintSymbol,
      ),
      TreatmentOption(
        EditTreatment.fullBleed,
        Icons.border_outer_rounded,
        S.modoBordoPieno,
        S.ux1bHintFull,
      ),
    ];
  }
  return [
    TreatmentOption(
      EditTreatment.auto,
      Icons.auto_awesome_rounded,
      S.modoAuto,
      S.ux1bHintAuto,
      recommended: true,
    ),
    TreatmentOption(
      EditTreatment.asIs,
      Icons.category_outlined,
      S.pbOptSimboloT,
      S.ux1bHintSymbol,
    ),
    TreatmentOption(
      EditTreatment.plateColor,
      Icons.palette_outlined,
      S.modoColorePiatto,
      S.ux1bHintPlate,
    ),
    TreatmentOption(
      EditTreatment.fullBleed,
      Icons.border_outer_rounded,
      S.modoBordoPieno,
      S.ux1bHintFull,
    ),
  ];
}

List<TreatmentOption> _moreOptionsFor({required bool promotePlaceOnly}) {
  if (promotePlaceOnly) {
    return [
      TreatmentOption(
        EditTreatment.plateColor,
        Icons.palette_outlined,
        S.modoColorePiatto,
        S.ux1bHintPlate,
      ),
      TreatmentOption(
        EditTreatment.raw,
        Icons.image_outlined,
        S.pbOptOriginaleT,
        S.ux1bHintRaw,
      ),
    ];
  }
  return [
    TreatmentOption(
      EditTreatment.placeOnly,
      Icons.crop_free_rounded,
      S.pbOptIconaT,
      S.ux1bHintPlace,
    ),
    TreatmentOption(
      EditTreatment.raw,
      Icons.image_outlined,
      S.pbOptOriginaleT,
      S.ux1bHintRaw,
    ),
  ];
}

class _TreatmentPickerState extends State<TreatmentPicker> {
  /// Opened by default when the icon already uses one of the rarer options.
  late bool _more = _moreOptionsFor(
    promotePlaceOnly: widget.promotePlaceOnly,
  ).any((o) => o.value == widget.value);

  @override
  Widget build(BuildContext context) {
    final mainOptions = _mainOptionsFor(
      promotePlaceOnly: widget.promotePlaceOnly,
    );
    final moreOptions = _moreOptionsFor(
      promotePlaceOnly: widget.promotePlaceOnly,
    );
    // the cards wait for an image; the fold only shows or hides them, so it always works
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _dimmed(_grid(mainOptions)),
        const SizedBox(height: AppSpace.xs),
        _advancedFold(),
        if (_more) ...[
          const SizedBox(height: AppSpace.xs),
          _dimmed(_grid(moreOptions)),
        ],
      ],
    );
  }

  Widget _dimmed(Widget child) => Opacity(
    opacity: widget.enabled ? 1 : 0.45,
    child: IgnorePointer(ignoring: !widget.enabled, child: child),
  );

  /// Two cards per row, equal heights, 12 dp between columns and 8 between rows.
  Widget _grid(List<TreatmentOption> items) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < items.length; i += 2) ...[
        if (i > 0) const SizedBox(height: AppSpace.xs),
        Row(
          children: [
            Expanded(child: _tile(items[i])),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: i + 1 < items.length
                  ? _tile(items[i + 1])
                  : const SizedBox(),
            ),
          ],
        ),
      ],
    ],
  );

  /// The "Advanced" fold: one 48 dp row, collapsed by default.
  Widget _advancedFold() {
    return Semantics(
      key: const ValueKey('edit-more'),
      button: true,
      expanded: _more,
      label: S.ux1bAdvanced,
      excludeSemantics: true,
      onTap: () => setState(() => _more = !_more),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () => setState(() => _more = !_more),
        child: SizedBox(
          height: kTouchMin,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  S.ux1bAdvanced,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppType.body,
                    fontWeight: FontWeight.w600,
                    color: Palette.text2,
                  ),
                ),
              ),
              Icon(
                _more ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                size: 22,
                color: Palette.text2,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _tile(TreatmentOption o) {
    final selected = o.value == widget.value;
    final radius = BorderRadius.circular(AppRadius.md);
    return Semantics(
      key: ValueKey('treatment-${o.value.name}'),
      button: true,
      selected: selected,
      label: o.recommended
          ? '${o.title}. ${S.pbEditConsigliato}'
          : '${o.title}. ${o.hint}',
      excludeSemantics: true,
      onTap: () => widget.onChanged(o.value),
      child: InkWell(
        borderRadius: radius,
        onTap: () => widget.onChanged(o.value),
        child: SizedBox(
          height: _kCardHeight,
          child: Container(
            // the ring is drawn over the card, so the card keeps its own fill
            foregroundDecoration: selected && widget.enabled
                ? BoxDecoration(
                    borderRadius: radius,
                    border: Border.all(color: Palette.selection, width: 2),
                  )
                : null,
            child: Tile(
              radius: AppRadius.md,
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.sm,
                vertical: AppSpace.xs,
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _thumb(o.value, selected: selected),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Flexible(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  o.title,
                                  maxLines: 1,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: AppType.body,
                                    fontWeight: FontWeight.w600,
                                    color: Palette.text,
                                  ),
                                ),
                              ),
                            ),
                            if (selected && widget.enabled) ...[
                              const SizedBox(width: AppSpace.xxs),
                              Icon(
                                Icons.check_circle_rounded,
                                size: 14,
                                color: Palette.selection,
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: AppSpace.xxs),
                        if (o.recommended)
                          _recommendedChip()
                        else
                          Flexible(
                            child: Text(
                              o.hint,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppType.caption,
                                height: 1.15,
                                color: Palette.text2,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _recommendedChip() => Container(
    height: 20,
    alignment: Alignment.center,
    padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
    decoration: BoxDecoration(
      color: Palette.fg.withValues(alpha: 0.08),
      // on the token scale; Flutter clamps it to a pill at the chip's 20 dp height
      borderRadius: BorderRadius.circular(AppRadius.xl),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(
        S.pbEditConsigliato,
        maxLines: 1,
        style: TextStyle(
          fontSize: AppType.caption,
          fontWeight: FontWeight.w700,
          color: Palette.text2,
        ),
      ),
    ),
  );

  /// The 60 dp thumbnail without overlapping badge.
  Widget _thumb(EditTreatment t, {required bool selected}) {
    final future = widget.thumbnail?.call(t);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: SizedBox(
        width: 60,
        height: 60,
        child: Checkerboard(
          cell: 5,
          child: future == null
              ? Center(
                  child: Icon(
                    Icons.image_outlined,
                    size: 24,
                    color: Palette.text3,
                  ),
                )
              : FutureBuilder<Uint8List>(
                  future: future,
                  builder: (context, snap) {
                    if (snap.hasData) {
                      return IconImage(bytes: snap.data);
                    }
                    if (snap.hasError) {
                      return Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          size: 22,
                          color: Palette.text3,
                        ),
                      );
                    }
                    return const Center(
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}
