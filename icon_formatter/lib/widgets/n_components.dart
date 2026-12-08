import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../services/haptics.dart';
import 'common.dart' show kRowMinHeight, kTouchMin;

/// The three standard controls of the Nothing style. Colours come only from
/// the theme tokens, so they follow light and dark mode.

/// Labels shrink to this share of their size before they are cut with "...".
const double kLabelFloor = 0.8;

/// One line of text that scales down to fit ([kLabelFloor] at the least),
/// so a long German or French label at a large text scale never breaks mid-word.
class NFitLabel extends StatelessWidget {
  const NFitLabel(
    this.text, {
    super.key,
    required this.style,
    this.floor = kLabelFloor,
  });

  final String text;
  final TextStyle style;

  /// The least share of the size the label may shrink to before it is cut.
  final double floor;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final size = style.fontSize ?? AppType.body;
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final fits = !box.maxWidth.isFinite || painter.width <= box.maxWidth;
        if (fits) {
          return Text(text, maxLines: 1, softWrap: false, style: style);
        }
        final ratio = box.maxWidth / painter.width;
        if (ratio >= floor) {
          return FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(text, maxLines: 1, softWrap: false, style: style),
          );
        }
        // below the floor the label keeps its floor size and ends with "..."
        return Text(
          text,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.ellipsis,
          style: style.copyWith(fontSize: size * floor),
        );
      },
    );
  }
}

/// The one main action of a card or screen: a 52 dp pill, filled with the
/// `on` token (white in dark, near black in light). At most one per screen.
class NPrimaryButton extends StatelessWidget {
  const NPrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expand = true,
    this.busy = false,
    this.destructive = false,
    this.compact = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;

  /// Fills the width it is given (a full-width pill); off = as wide as the label.
  final bool expand;

  /// A job is running: a spinner replaces the icon.
  final bool busy;

  /// The danger colour, for delete, remove and reset.
  final bool destructive;

  /// The short pill of a header row: same look, 38 dp high, body-size text.
  final bool compact;

  static const double height = 52;
  static const double compactHeight = 38;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // no colour here: the button's foreground (below) owns the label colour, so
    // the disabled state can change it (an explicit colour would stay black)
    final style = TextStyle(
      fontSize: compact ? AppType.body : AppType.bodyLarge,
      fontWeight: FontWeight.w600,
    );
    // a full-width pill may shrink its label further (70%) before any cut: at
    // text scale 1.3 the longest state labels need that room on a 360 dp phone
    final labelWidget = NFitLabel(
      label,
      style: style,
      floor: expand ? 0.7 : kLabelFloor,
    );
    // a running job shows a spinner in place of the icon
    final Widget? glyph = busy
        ? SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: t.onOn,
            ),
          )
        : (icon == null ? null : Icon(icon, size: 20));
    // a full-width pill keeps 16 dp to each side (not 24): more room for the label
    final pad = expand
        ? const EdgeInsets.symmetric(horizontal: 16)
        : null;
    // destructive: the danger colour (delete, remove, reset)
    // disabled: a tonal fill with the grey text3 label, never black on dark
    final fill = destructive ? t.danger : t.accentRed;
    final ink = destructive ? t.card : t.accentPaper;
    final btnStyle = ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled) && !busy ? t.control : fill,
      ),
      foregroundColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled) && !busy ? t.text3 : ink,
      ),
      iconColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.disabled) && !busy ? t.text3 : ink,
      ),
      padding: pad == null ? null : WidgetStatePropertyAll(pad),
    );
    final button = glyph == null
        ? FilledButton(
            style: btnStyle,
            onPressed: onPressed,
            child: labelWidget,
          )
        : FilledButton.icon(
            style: btnStyle,
            onPressed: onPressed,
            icon: glyph,
            label: labelWidget,
          );
    return SizedBox(
      height: compact ? compactHeight : height,
      width: expand ? double.infinity : null,
      child: button,
    );
  }
}

/// A secondary action: a 48 dp pill in the `control` token with a 1 dp
/// `tertiary` outline and `text` label.
class NSecondaryButton extends StatelessWidget {
  const NSecondaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.expand = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool expand;

  static const double height = 48;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final style = TextStyle(
      fontSize: AppType.body,
      fontWeight: FontWeight.w500,
      color: t.text,
    );
    final labelWidget = NFitLabel(label, style: style);
    final button = icon == null
        ? OutlinedButton(onPressed: onPressed, child: labelWidget)
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 18),
            label: labelWidget,
          );
    return SizedBox(
      height: height,
      width: expand ? double.infinity : null,
      child: button,
    );
  }
}

/// A full-width row with a switch: the whole row toggles. Title on one line,
/// an optional one-line subtitle, the icon in a 36 dp box.
class NToggleTile extends StatelessWidget {
  const NToggleTile({
    super.key,
    this.icon,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });

  final IconData? icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      width: double.infinity,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.card),
        onTap: onChanged == null
            ? null
            : () {
                Haptics.selection();
                onChanged!(!value);
              },
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kRowMinHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpace.md,
              vertical: AppSpace.sm,
            ),
            child: Row(
              children: [
                if (icon != null) ...[
                  Container(
                    width: 36,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: t.control,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Icon(icon, size: 20, color: t.text),
                  ),
                  const SizedBox(width: AppSpace.md),
                ],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      NFitLabel(
                        title,
                        style: TextStyle(
                          fontSize: AppType.bodyLarge,
                          fontWeight: FontWeight.w500,
                          color: t.text,
                        ),
                      ),
                      if (subtitle != null)
                        Text(
                          subtitle!,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppType.label,
                            color: t.text3,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.sm),
                // the row handles the tap, so the switch itself ignores it
                IgnorePointer(
                  child: Switch(value: value, onChanged: onChanged),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// An icon-only action: a 40 dp `control` disc with a 20 dp glyph, inside a 48 dp
/// touch target. Every round icon control in the app uses this.
class IconAction extends StatelessWidget {
  const IconAction({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.square = false,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;

  /// A rounded square instead of a disc (the "more" item of a narrow bar).
  final bool square;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      width: kTouchMin,
      height: kTouchMin,
      child: Center(
        child: Material(
          type: MaterialType.transparency,
          child: IconButton(
            tooltip: tooltip,
            onPressed: onPressed,
            icon: Icon(icon, size: 20),
            color: t.text,
            disabledColor: t.text3,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            style: IconButton.styleFrom(
              backgroundColor: t.control,
              shape: square
                  ? RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    )
                  : const CircleBorder(),
            ),
          ),
        ),
      ),
    );
  }
}

/// One segment of an [NSegmented] control.
class NSegment<T> {
  const NSegment(this.value, this.label, {this.key});

  final T value;
  final String label;

  /// Optional key on the segment, for tests and automation.
  final Key? key;
}

/// The two- or three-way switch of the sheets: one 44 dp pill in the `control`
/// token, the chosen segment filled with `on`. Segments share the width
/// equally; the labels are 14 dp w600 (`onOn` when chosen, `text2` otherwise).
class NSegmented<T> extends StatelessWidget {
  const NSegmented({
    super.key,
    required this.segments,
    required this.selected,
    required this.onChanged,
  });

  final List<NSegment<T>> segments;
  final T selected;

  /// Null = the control is disabled (it keeps showing [selected]).
  final ValueChanged<T>? onChanged;

  static const double height = 44;
  static const double _inset = 3;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    // the track is the only frame: the pill is inset by _inset on every side
    // (cells are 48 dp touch areas, centred, so the pill never gets a rim)
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: t.control,
        borderRadius: BorderRadius.circular(height / 2),
      ),
      child: Center(
        child: OverflowBox(
          minHeight: kTouchMin,
          maxHeight: kTouchMin,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _inset),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final s in segments)
                  Expanded(
                    child: _NSegmentCell(
                      key: s.key,
                      label: s.label,
                      on: s.value == selected,
                      onTap: onChanged == null
                          ? null
                          : () => onChanged!(s.value),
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

/// The painted pill of a segment: the control height less its inset on each side.
const double _pillHeight = NSegmented.height - 2 * NSegmented._inset;

class _NSegmentCell extends StatelessWidget {
  const _NSegmentCell({
    super.key,
    required this.label,
    required this.on,
    required this.onTap,
  });

  final String label;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        borderRadius: BorderRadius.circular(_pillHeight / 2),
        onTap: on ? null : onTap,
        child: Container(
          alignment: Alignment.center,
          // the 38 dp pill is centred in the 48 dp touch area
          margin: EdgeInsets.symmetric(vertical: (kTouchMin - _pillHeight) / 2),
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
          decoration: BoxDecoration(
            color: on ? t.on : Colors.transparent,
            borderRadius: BorderRadius.circular(_pillHeight / 2),
          ),
          child: NFitLabel(
            label,
            style: TextStyle(
              fontSize: AppType.body,
              fontWeight: FontWeight.w600,
              color: on ? t.onOn : t.text2,
            ),
          ),
        ),
      ),
    );
  }
}

/// Title row of a section: the title on the left, an optional info button and
/// a "Restore" action on the right. One 40 dp row, everything centred on the
/// same line. The action is shown disabled when [onRestore] is null.
class NSectionHeader extends StatelessWidget {
  const NSectionHeader(
    this.title, {
    super.key,
    this.onInfo,
    this.infoTooltip,
    this.restoreLabel,
    this.onRestore,
    this.restoreKey,
  });

  final String title;
  final VoidCallback? onInfo;
  final String? infoTooltip;
  final String? restoreLabel;
  final VoidCallback? onRestore;
  final Key? restoreKey;

  static const double height = 40;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return SizedBox(
      height: height,
      child: LayoutBuilder(
        builder: (context, box) {
          // the action takes at most half of what the info button leaves; the
          // title gets the rest and clips with an ellipsis
          final free = box.maxWidth - (onInfo != null ? kTouchMin : 0);
          return Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: (onInfo == null && restoreLabel == null)
                        ? TextAlign.center
                        : TextAlign.start,
                    style: UiText.sectionTitle(context),
                  ),
                ),
              ),
              if (onInfo != null)
                IconButton(
                  tooltip: infoTooltip,
                  icon: const Icon(Icons.info_outline, size: 20),
                  iconSize: 20,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: kTouchMin,
                    height: height,
                  ),
                  onPressed: onInfo,
                ),
              if (restoreLabel != null)
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: free * 0.5),
                  child: FilledButton.tonal(
                    key: restoreKey,
                    onPressed: onRestore,
                    style: FilledButton.styleFrom(
                      backgroundColor: t.control,
                      foregroundColor: t.text,
                      disabledBackgroundColor: t.control.withValues(alpha: 0.5),
                      disabledForegroundColor: t.text3,
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpace.md,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: const StadiumBorder(),
                    ),
                    // scales down to the room it is given, never wider than the row
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        restoreLabel!,
                        maxLines: 1,
                        softWrap: false,
                        style: const TextStyle(
                          fontSize: AppType.body,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Nothing-style full-width pill slider with red progress fill, left label and
/// right formatted value, supporting tap and horizontal drag gestures.
class NPillSlider extends StatelessWidget {
  const NPillSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.valueLabel,
    required this.onChanged,
    this.onChangeEnd,
    this.enabled = true,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String valueLabel;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final bool enabled;

  static const double height = 46;

  double _fraction() {
    if (max <= min) return 0;
    return ((value - min) / (max - min)).clamp(0.0, 1.0);
  }

  double _valueAt(double dx, double width) {
    if (width <= 0 || max <= min) return min;
    final t = (dx / width).clamp(0.0, 1.0);
    return min + t * (max - min);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final frac = _fraction();
    final active = enabled && onChanged != null;
    final fillColor = active ? t.accentRed : t.text3.withValues(alpha: 0.3);

    Widget rowContent(Color textColor) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: AppType.body,
                fontWeight: FontWeight.w600,
                color: textColor,
              ),
            ),
          ),
          const SizedBox(width: AppSpace.sm),
          Text(
            valueLabel,
            style: TextStyle(
              fontSize: AppType.body,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: textColor,
            ),
          ),
        ],
      ),
    );

    return Semantics(
      slider: true,
      label: label,
      value: valueLabel,
      enabled: active,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: active
                ? (d) {
                    final v = _valueAt(d.localPosition.dx, w);
                    onChanged!(v);
                    onChangeEnd?.call(v);
                  }
                : null,
            onHorizontalDragStart: active
                ? (d) => onChanged!(_valueAt(d.localPosition.dx, w))
                : null,
            onHorizontalDragUpdate: active
                ? (d) => onChanged!(_valueAt(d.localPosition.dx, w))
                : null,
            onHorizontalDragEnd: active
                ? (_) => onChangeEnd?.call(value.clamp(min, max))
                : null,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: Container(
                height: height,
                decoration: BoxDecoration(
                  color: t.control,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: t.text3.withValues(alpha: 0.14),
                  ),
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: frac,
                      child: ColoredBox(color: fillColor),
                    ),
                    Center(
                      child: ShaderMask(
                        blendMode: BlendMode.srcIn,
                        shaderCallback: (bounds) {
                          final onFill = active ? t.accentPaper : t.text2;
                          final onTrack = active ? t.text : t.text3;
                          return LinearGradient(
                            colors: [onFill, onFill, onTrack, onTrack],
                            stops: [0.0, frac, frac, 1.0],
                          ).createShader(bounds);
                        },
                        child: rowContent(Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Rounded grouped card with subtle 1px inset dividers between children,
/// matching the Stitch N-Studio list cards and sheets.
class NGroupedCard extends StatelessWidget {
  const NGroupedCard({
    super.key,
    required this.children,
    this.padding = EdgeInsets.zero,
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    final t = context.tokens;
    return Material(
      color: t.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.card),
        side: BorderSide(color: t.text3.withValues(alpha: 0.14)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  indent: AppSpace.lg,
                  endIndent: AppSpace.lg,
                  color: t.text3.withValues(alpha: 0.14),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}
