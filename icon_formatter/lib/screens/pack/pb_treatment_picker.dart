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

/// Minimum height of one radio card. Expands gracefully under large text scale.
const double _kCardHeight = 72;

/// Choice of the edit page: a compact 2x2 grid of single-choice radio cards,
/// each with a live thumbnail on a visible mid/light grey checkerboard.
/// No separate "Advanced" fold: all four core modes are immediately visible.
class TreatmentPicker extends StatelessWidget {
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

  /// Kept for compatibility; when true, "Icona intera su piatto" is marked recommended.
  final bool promotePlaceOnly;

  List<TreatmentOption> _options() => [
    TreatmentOption(
      EditTreatment.auto,
      Icons.auto_awesome_rounded,
      S.modoAuto,
      S.ux1bHintAuto,
      recommended: !promotePlaceOnly,
    ),
    TreatmentOption(
      EditTreatment.asIs,
      Icons.category_outlined,
      S.pbOptSimboloT,
      S.ux1bHintSymbol,
    ),
    TreatmentOption(
      EditTreatment.placeOnly,
      Icons.crop_free_rounded,
      S.pbOptIconaT,
      S.ux1bHintPlace,
      recommended: promotePlaceOnly,
    ),
    TreatmentOption(
      EditTreatment.fullBleed,
      Icons.border_outer_rounded,
      S.modoBordoPieno,
      S.ux1bHintFull,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final items = _options();
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: IgnorePointer(
        ignoring: !enabled,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < items.length; i += 2) ...[
              if (i > 0) const SizedBox(height: AppSpace.sm),
              IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: _tile(context, items[i])),
                    const SizedBox(width: AppSpace.sm),
                    Expanded(child: _tile(context, items[i + 1])),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, TreatmentOption o) {
    final t = context.tokens;
    final selected = o.value == value;
    final radius = BorderRadius.circular(20);
    return Semantics(
      key: ValueKey('treatment-${o.value.name}'),
      button: true,
      selected: selected,
      label: o.recommended
          ? '${o.title}. ${S.pbEditConsigliato}'
          : '${o.title}. ${o.hint}',
      excludeSemantics: true,
      onTap: () => onChanged(o.value),
      child: InkWell(
        borderRadius: radius,
        onTap: () => onChanged(o.value),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _kCardHeight),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: selected && enabled ? t.control : t.card,
              borderRadius: radius,
            ),
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.all(AppSpace.md),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      _thumb(o.value),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              o.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: AppType.label,
                                fontWeight: FontWeight.w600,
                                height: 1.15,
                                color: t.text,
                              ),
                            ),
                            if (o.recommended) ...[
                              const SizedBox(height: AppSpace.xxs),
                              _recommendedChip(context),
                            ] else ...[
                              const SizedBox(height: 2),
                              Text(
                                o.hint,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: AppType.caption,
                                  height: 1.15,
                                  color: t.text2,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (selected && enabled)
                  Positioned(
                    top: 7,
                    right: 7,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: t.fg,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.check_rounded,
                        size: 12,
                        color: t.onFg,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _recommendedChip(BuildContext context) {
    final t = context.tokens;
    return Container(
      height: 18,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
      decoration: BoxDecoration(
        color: t.fg.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.xl),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          S.pbEditConsigliato,
          maxLines: 1,
          style: TextStyle(
            fontSize: AppType.caption,
            fontWeight: FontWeight.w600,
            color: t.text2,
          ),
        ),
      ),
    );
  }

  /// The 46 dp thumbnail on a mid/light grey checkerboard.
  Widget _thumb(EditTreatment t) {
    final future = thumbnail?.call(t);
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 46,
        height: 46,
        child: Checkerboard(
          cell: 6,
          child: future == null
              ? Center(
                  child: Icon(
                    Icons.image_outlined,
                    size: 22,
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
                          size: 20,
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
