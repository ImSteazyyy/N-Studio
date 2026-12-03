import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/design_tokens.dart';
import '../extras/wallpaper_store.dart';
import '../l10n/strings.dart';
import 'hex_color.dart';
import 'liquid_glass.dart' show showAppSheet;
import 'n_components.dart';
import 'common.dart' show SliderRow, kButtonHeight;

/// The one colour picker of the app, as a bottom sheet: a saturation and
/// brightness area, a hue bar, saturation and brightness sliders, a HEX field
/// (`#RRGGBB`, `RRGGBB`, `#RGB`, `RGB`) with a live swatch, and the recent
/// colours. [onChanged] runs live while the user edits (the app recolours behind
/// the sheet); "Annulla" or dismissing calls it once more with [initial]. Returns
/// the chosen colour, or null when cancelled.
Future<int?> showColorPicker(
  BuildContext context, {
  required int initial,
  required String title,
  required ValueChanged<int> onChanged,
}) async {
  final picked = await showAppSheet<int>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) =>
        _ColorPickerSheet(initial: initial, title: title, onChanged: onChanged),
  );
  if (picked == null) {
    onChanged(initial);
  } else {
    WallStyleStore.I.addRecent(Color(picked));
  }
  return picked;
}

/// Round rainbow swatch that opens [showColorPicker] ("Personalizzato"),
/// ringed when [selected].
class CustomColorSwatch extends StatelessWidget {
  const CustomColorSwatch({
    super.key,
    required this.selected,
    required this.onTap,
    this.size = 34,
  });

  final bool selected;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Tooltip(
      message: S.coloreSceglitu,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? kNothingWhite : Colors.transparent,
              width: 2.5,
            ),
            gradient: SweepGradient(
              colors: [
                for (var h = 0; h <= 360; h += 45)
                  HSVColor.fromAHSV(1, h % 360.0, 0.9, 1).toColor(),
              ],
            ),
          ),
          child: Icon(
            Icons.colorize_rounded,
            size: size * 0.5,
            color: kNothingWhite,
            shadows: [Shadow(color: t.shadow, blurRadius: 3)],
          ),
        ),
      ),
    );
  }
}

class _ColorPickerSheet extends StatefulWidget {
  const _ColorPickerSheet({
    required this.initial,
    required this.title,
    required this.onChanged,
  });

  final int initial;
  final String title;
  final ValueChanged<int> onChanged;

  @override
  State<_ColorPickerSheet> createState() => _ColorPickerSheetState();
}

class _ColorPickerSheetState extends State<_ColorPickerSheet> {
  late HSVColor hsv = HSVColor.fromColor(Color(widget.initial | 0xFF000000));
  late final TextEditingController hex = TextEditingController(
    text: _digits(hsv.toColor()),
  );
  String? hexError;

  static String _digits(Color c) => hexOfColor(c).substring(1);

  int get argb => hsv.toColor().toARGB32();

  void _set(HSVColor c, {bool fromHex = false}) {
    setState(() {
      hsv = c;
      hexError = null;
      if (!fromHex) hex.text = _digits(c.toColor());
    });
    widget.onChanged(argb);
  }

  // a valid code recolours at once; an empty field is not an error yet
  void _onHex(String v) {
    final text = v.trim();
    if (text.isEmpty) {
      setState(() => hexError = null);
      return;
    }
    final c = parseHexColor(text);
    if (c == null) {
      setState(() => hexError = S.formatoRrggbb);
      return;
    }
    _set(HSVColor.fromColor(c), fromHex: true);
  }

  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final pure = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor();
    final recent = WallStyleStore.I.recent;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.sm,
        AppSpace.xl,
        AppSpace.xl + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: AppType.title,
              fontWeight: FontWeight.w700,
              color: t.text,
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          // saturation (left to right) and brightness (bottom to top)
          AspectRatio(
            aspectRatio: 1.5,
            child: LayoutBuilder(
              builder: (context, box) {
                void pick(Offset p) => _set(
                  hsv
                      .withSaturation((p.dx / box.maxWidth).clamp(0.0, 1.0))
                      .withValue(1 - (p.dy / box.maxHeight).clamp(0.0, 1.0)),
                );
                return GestureDetector(
                  onPanDown: (d) => pick(d.localPosition),
                  onPanUpdate: (d) => pick(d.localPosition),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.lg),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [kNothingWhite, pure],
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.transparent, kNothingBlack],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: hsv.saturation * box.maxWidth - 12,
                          top: (1 - hsv.value) * box.maxHeight - 12,
                          child: IgnorePointer(
                            child: _Knob(
                              size: 24,
                              fill: hsv.toColor(),
                              shadow: t.shadow,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: AppSpace.lg),
          // hue
          LayoutBuilder(
            builder: (context, box) {
              void pick(double x) =>
                  _set(hsv.withHue((x / box.maxWidth * 360).clamp(0.0, 359.9)));
              return GestureDetector(
                onPanDown: (d) => pick(d.localPosition.dx),
                onPanUpdate: (d) => pick(d.localPosition.dx),
                child: SizedBox(
                  height: 32,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(AppRadius.md),
                            gradient: LinearGradient(
                              colors: [
                                for (var h = 0; h <= 360; h += 30)
                                  HSVColor.fromAHSV(
                                    1,
                                    h % 360.0,
                                    1,
                                    1,
                                  ).toColor(),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: hsv.hue / 360 * box.maxWidth - 14,
                        top: 2,
                        child: IgnorePointer(
                          child: _Knob(size: 28, fill: pure, shadow: t.shadow),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: AppSpace.sm),
          SliderRow(
            key: const ValueKey('picker-sat'),
            label: S.pickSat,
            value: hsv.saturation,
            format: (v) => '${(v * 100).round()}%',
            onChanged: (v) => _set(hsv.withSaturation(v)),
          ),
          SliderRow(
            key: const ValueKey('picker-bright'),
            label: S.pickBright,
            value: hsv.value,
            format: (v) => '${(v * 100).round()}%',
            onChanged: (v) => _set(hsv.withValue(v)),
          ),
          const SizedBox(height: AppSpace.md),
          // swatch and HEX field: the code is checked as it is typed
          Row(
            children: [
              Container(
                key: const ValueKey('picker-swatch'),
                width: kButtonHeight,
                height: kButtonHeight,
                decoration: BoxDecoration(
                  color: hsv.toColor(),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: t.handle),
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: TextField(
                  key: const ValueKey('picker-hex'),
                  controller: hex,
                  maxLength: 7,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp('[#0-9a-fA-F]')),
                  ],
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    letterSpacing: 1.5,
                  ),
                  decoration: InputDecoration(
                    counterText: '',
                    labelText: S.hex,
                    errorText: hexError,
                  ),
                  onChanged: _onHex,
                ),
              ),
            ],
          ),
          if (recent.isNotEmpty) ...[
            const SizedBox(height: AppSpace.lg),
            Text(
              S.pickRecent,
              style: TextStyle(fontSize: AppType.label, color: t.text2),
            ),
            const SizedBox(height: AppSpace.xs),
            Wrap(
              spacing: AppSpace.sm,
              runSpacing: AppSpace.sm,
              children: [
                for (final (i, c) in recent.indexed)
                  InkWell(
                    key: ValueKey('picker-recent-$i'),
                    customBorder: const CircleBorder(),
                    onTap: () => _set(HSVColor.fromColor(c)),
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(color: t.handle),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: AppSpace.lg),
          Row(
            children: [
              Expanded(
                child: NSecondaryButton(
                  onPressed: () => Navigator.pop(context),
                  label: S.annulla,
                  expand: true,
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: NPrimaryButton(
                  onPressed: () => Navigator.pop(context, argb),
                  label: S.applica,
                  expand: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// White ring knob of the area and the hue bar.
class _Knob extends StatelessWidget {
  const _Knob({required this.size, required this.fill, required this.shadow});

  final double size;
  final Color fill;
  final Color shadow;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: fill,
      border: Border.all(color: kNothingWhite, width: 3),
      boxShadow: [BoxShadow(color: shadow, blurRadius: 4)],
    ),
  );
}
