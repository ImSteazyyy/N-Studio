import '../app/design_tokens.dart';

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../app/state.dart';
import '../app/theme.dart';
import '../l10n/strings.dart';
import '../services/haptics.dart';
import 'toasts.dart';
import 'liquid_glass.dart';
import 'n_components.dart';
import 'secondary_dock.dart' show SecondaryDockScope;

/// Height of every button in the app (pills, tool buttons, bars).
const double kButtonHeight = 48;

/// Side gutter of every page and list.
const double kPageGutter = AppSpace.lg;

/// Minimum height of a custom list row (Settings, Pack, import and style rows).
const double kRowMinHeight = 56;

/// Minimum height of any touch target: rows, chips and icon buttons.
const double kTouchMin = 48;

/// Height of filter chips, pills and badges.
const double kChipHeight = 32;

class Glass extends StatelessWidget {
  const Glass({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpace.lg),
    this.radius,
    this.live = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double? radius;

  /// Floats over other content: blur it (see [LiquidGlass.live]).
  final bool live;

  @override
  Widget build(BuildContext context) => LiquidGlass(
    radius: radius ?? AppRadius.card,
    padding: padding,
    live: live,
    child: child,
  );
}

/// Solid anthracite card for cells of long scrolling grids. A glass panel
/// re-samples (and blurs) what is behind it whenever it moves, so dozens of
/// glass cells make every scroll frame expensive; this surface costs nothing.
class Tile extends StatelessWidget {
  const Tile({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpace.sm),
    this.radius,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double? radius;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: NothingColors.card,
        borderRadius: BorderRadius.circular(radius ?? AppRadius.card),
      ),
      child: Padding(padding: padding, child: child),
    ),
  );
}

// Temporary: lib/screens/pack/pb_screen_details.dart (another agent's files)
// still calls these. Nothing has no glass cards; remove with those call sites.
const bool glassCards = false;
Widget glassPill(Widget child, {double radius = kButtonHeight / 2}) => child;

/// Soft ambient background so the glass panels have something to frost.
class Backdrop extends StatelessWidget {
  const Backdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // flat near-black page: the frosted bars and the content carry the colour
    return DecoratedBox(
      decoration: BoxDecoration(color: NothingColors.bg),
      child: child,
    );
  }
}

/// Checkerboard to show real alpha.
class Checkerboard extends StatelessWidget {
  const Checkerboard({
    super.key,
    required this.child,
    this.cell = 10,
    this.enabled = true,
  });

  final Widget child;
  final double cell;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    return CustomPaint(painter: _CheckerPainter(cell), child: child);
  }
}

class _CheckerPainter extends CustomPainter {
  _CheckerPainter(this.cell);

  final double cell;

  @override
  void paint(Canvas canvas, Size size) {
    // mid greys, far from the black of frosted plates: a plate at low alpha
    // still shows its edge, while the transparency itself is untouched
    final a = Paint()..color = Palette.checkA;
    final b = Paint()..color = Palette.checkB;
    canvas.drawRect(Offset.zero & size, b);
    for (var y = 0.0; y < size.height; y += cell) {
      for (var x = 0.0; x < size.width; x += cell) {
        if (((x / cell).floor() + (y / cell).floor()).isEven) {
          canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), a);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CheckerPainter old) => old.cell != cell;
}

/// Image from bytes or file with filter quality suited to icons.
class IconImage extends StatelessWidget {
  const IconImage({
    super.key,
    this.bytes,
    this.path,
    this.fit = BoxFit.contain,
  });

  final Uint8List? bytes;
  final String? path;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    if (bytes == null && path == null) return const SizedBox.shrink();
    // decode at the size shown (grids show 512-1024 px icons at ~80 px):
    // far less memory and decoding work while scrolling on phones
    return LayoutBuilder(
      builder: (context, box) {
        final dpr = MediaQuery.devicePixelRatioOf(context);
        final side = box.biggest.shortestSide;
        final cache = side.isFinite && side > 0
            ? (side * dpr).ceil().clamp(32, 2048)
            : null;
        final Widget img = bytes != null
            ? Image.memory(
                bytes!,
                fit: fit,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
                cacheWidth: cache,
              )
            : Image(
                // keyed by path + modification time: a file rewritten in place
                // (re-processing, Rielabora) never shows the old cached pixels
                image: ResizeImage.resizeIfNeeded(
                  cache,
                  null,
                  _VersionedFileImage(File(path!)),
                ),
                fit: fit,
                filterQuality: FilterQuality.medium,
                gaplessPlayback: true,
                errorBuilder: (_, _, _) => Center(
                  child: Icon(
                    Icons.broken_image_outlined,
                    color: Palette.text3,
                  ),
                ),
              );
        return RepaintBoundary(child: img);
      },
    );
  }
}

class _VersionedFileImage extends FileImage {
  _VersionedFileImage(super.file) : stamp = ImageStamps.of(file);
  final int stamp;

  @override
  bool operator ==(Object other) =>
      other is _VersionedFileImage &&
      other.file.path == file.path &&
      other.stamp == stamp &&
      other.scale == scale;

  @override
  int get hashCode => Object.hash(file.path, stamp, scale);
}

/// Before/After comparison with a draggable divider. Each side is its own
/// layer: clipped to its half and drawn on its own backdrop, so the Before half
/// never shows the After image and the reverse. No text tags over the images.
class BeforeAfter extends StatefulWidget {
  const BeforeAfter({
    super.key,
    required this.before,
    required this.after,
    this.checker = true,
  });

  final Widget before;
  final Widget after;
  final bool checker;

  @override
  State<BeforeAfter> createState() => _BeforeAfterState();
}

/// Where the divider starts: the "after" gets the larger part, so a glyph
/// on the right half is what the eye reads first.
const double kBeforeAfterSplit = 0.3;

/// Backdrop of [BeforeAfter] in theme tokens: a soft gradient from card to page
/// with a hint of ink, with the checker under its faint veil. Each half paints
/// its own copy, so a translucent image never sits over the other half's image.
class _HalfBackdrop extends StatelessWidget {
  const _HalfBackdrop({required this.checker, required this.child});

  final bool checker;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Stack(
      fit: StackFit.expand,
      children: [
        Checkerboard(enabled: checker, child: const SizedBox.expand()),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(t.card, t.on, 0.06)!.withValues(alpha: 0.94),
                t.page.withValues(alpha: 0.94),
              ],
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _BeforeAfterState extends State<BeforeAfter> {
  double split = kBeforeAfterSplit;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        return GestureDetector(
          onHorizontalDragUpdate: (d) =>
              setState(() => split = (split + d.delta.dx / w).clamp(0.0, 1.0)),
          onTapDown: (d) =>
              setState(() => split = (d.localPosition.dx / w).clamp(0.0, 1.0)),
          child: MouseRegion(
            cursor: SystemMouseCursors.resizeLeftRight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRect(
                  clipper: _SideClip(split, left: true),
                  child: _HalfBackdrop(
                    checker: widget.checker,
                    child: widget.before,
                  ),
                ),
                ClipRect(
                  clipper: _SideClip(split, left: false),
                  child: _HalfBackdrop(
                    checker: widget.checker,
                    child: widget.after,
                  ),
                ),
                Positioned(
                  left: w * split - 1,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: 2,
                    color: Palette.fg.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Clips to the left or the right of the divider at [split] (0..1 of the width).
class _SideClip extends CustomClipper<Rect> {
  _SideClip(this.split, {required this.left});

  final double split;
  final bool left;

  @override
  Rect getClip(Size size) => left
      ? Rect.fromLTWH(0, 0, size.width * split, size.height)
      : Rect.fromLTWH(
          size.width * split,
          0,
          size.width * (1 - split),
          size.height,
        );

  @override
  bool shouldReclip(covariant _SideClip old) =>
      old.split != split || old.left != left;
}

/// Labelled slider with value read-out.
class SliderRow extends StatefulWidget {
  const SliderRow({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.format,
    this.onChangeEnd,
    this.divisions,
    this.icon,
    this.defaultValue,
    this.subtitle,
  });

  /// Optional accent icon chip on the left (settings pages).
  final IconData? icon;

  /// Optional one-line effect under the label; adds a caption row, nothing otherwise.
  final String? subtitle;

  /// The app's default: when the value differs, a reset control restores it.
  final double? defaultValue;

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final String Function(double)? format;
  final int? divisions;

  @override
  State<SliderRow> createState() => _SliderRowState();
}

/// Display <-> value mapping derived from [SliderRow.format], which is affine
/// in every control of the app (`v*100`, `v*1000`, `round()`, `°`, …).
class SliderNumber {
  SliderNumber(this.format, this.min, this.max, this.divisions);

  final String Function(double) format;
  final double min;
  final double max;
  final int? divisions;

  static double? parse(String s) {
    final m = RegExp(r'-?\d+(?:[.,]\d+)?').firstMatch(s.trim());
    if (m == null) return null;
    return double.tryParse(m.group(0)!.replaceAll(',', '.'));
  }

  double get displayMin => parse(format(min)) ?? min;
  double get displayMax => parse(format(max)) ?? max;

  /// Decimal places shown for [v].
  int decimals(double v) {
    final m = RegExp(r'[.,](\d+)').firstMatch(format(v));
    return m?.group(1)?.length ?? 0;
  }

  String editText(double v) {
    final d = parse(format(v)) ?? v;
    return d.toStringAsFixed(decimals(v)).replaceAll('.', ',');
  }

  /// Value for a typed number, or null when not a number. Out-of-range input
  /// is clamped; [clamped] reports it.
  ({double value, bool clamped})? valueOf(String text) {
    final n = parse(text);
    if (n == null) return null;
    final d0 = displayMin, d1 = displayMax;
    final lo = d0 < d1 ? d0 : d1, hi = d0 < d1 ? d1 : d0;
    final c = n.clamp(lo, hi).toDouble();
    var v = d1 == d0 ? min : min + (c - d0) / (d1 - d0) * (max - min);
    final div = divisions;
    if (div != null && div > 0) {
      final step = (max - min) / div;
      v = min + ((v - min) / step).round() * step;
    }
    return (value: v.clamp(min, max).toDouble(), clamped: c != n);
  }
}

class _SliderRowState extends State<SliderRow> {
  final _ctrl = TextEditingController();
  final _focus = FocusNode();
  bool _editing = false;
  bool _invalid = false;

  String Function(double) get _f =>
      widget.format ?? (v) => (v * 100).round().toString();
  SliderNumber get _num =>
      SliderNumber(_f, widget.min, widget.max, widget.divisions);

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _editing) _commit();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _start() {
    setState(() {
      _editing = true;
      _invalid = false;
      _ctrl.text = _num.editText(widget.value);
      _ctrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _ctrl.text.length,
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  void _commit() {
    final r = _num.valueOf(_ctrl.text);
    if (r == null) {
      // not a number: keep the previous value
      _cancel();
      return;
    }
    setState(() {
      _editing = false;
      _invalid = r.clamped;
    });
    widget.onChanged(r.value);
    widget.onChangeEnd?.call(r.value);
    if (r.clamped) {
      Future.delayed(const Duration(milliseconds: 900), () {
        if (mounted) setState(() => _invalid = false);
      });
    }
  }

  void _cancel() {
    setState(() => _editing = false);
    _focus.unfocus();
  }

  double _snap(double v) {
    final div = widget.divisions;
    if (div != null && div > 0 && widget.max > widget.min) {
      final step = (widget.max - widget.min) / div;
      return (widget.min + ((v - widget.min) / step).round() * step)
          .clamp(widget.min, widget.max)
          .toDouble();
    }
    return v.clamp(widget.min, widget.max).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    if (!_editing && widget.icon == null && widget.subtitle == null) {
      final canReset =
          widget.defaultValue != null &&
          (widget.value - widget.defaultValue!).abs() > 1e-6;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.xxs),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                onLongPress: _start,
                child: NPillSlider(
                  label: widget.label,
                  value: widget.value,
                  min: widget.min,
                  max: widget.max,
                  valueLabel: _f(widget.value),
                  onChanged: (v) => widget.onChanged(_snap(v)),
                  onChangeEnd: widget.onChangeEnd == null
                      ? null
                      : (v) => widget.onChangeEnd!(_snap(v)),
                ),
              ),
            ),
            if (canReset) ...[
              const SizedBox(width: AppSpace.xs),
              IconButton(
                key: ValueKey('slider-reset-${widget.label}'),
                tooltip: S.ripristina,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 32,
                  height: 32,
                ),
                iconSize: 18,
                icon: Icon(Icons.restart_alt_rounded, color: Palette.text2),
                onPressed: () {
                  final d = widget.defaultValue!;
                  widget.onChanged(d);
                  widget.onChangeEnd?.call(d);
                },
              ),
            ],
          ],
        ),
      );
    }
    final style = TextStyle(
      fontSize: AppType.body,
      height: 1.2,
      color: _invalid ? Palette.warn : Palette.text2,
      fontFeatures: const [ui.FontFeature.tabularFigures()],
    );
    final value = SizedBox(
      width: 72,
      child: _editing
          ? CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): _cancel,
              },
              child: TextField(
                key: const ValueKey('slider-edit'),
                controller: _ctrl,
                focusNode: _focus,
                textAlign: TextAlign.right,
                style: style.copyWith(color: Palette.text),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                  signed: true,
                ),
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\-]')),
                ],
                onSubmitted: (_) => _commit(),
                onTapOutside: (_) => _focus.unfocus(),
              ),
            )
          : Tooltip(
              message: S.sliderEditHint,
              child: InkWell(
                key: const ValueKey('slider-value'),
                borderRadius: BorderRadius.circular(AppRadius.sm),
                onTap: _start,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
                  child: Text(
                    _f(widget.value),
                    textAlign: TextAlign.right,
                    style: style,
                  ),
                ),
              ),
            ),
    );
    // compact: a 24 dp label row over a 36 dp track, 64 dp in all, no empty gap
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xxs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.xxs),
            child: Row(
              children: [
                if (widget.icon != null) ...[
                  IconChip(icon: widget.icon!),
                  const SizedBox(width: AppSpace.md),
                ],
                Expanded(
                  child: Text(
                    widget.label,
                    maxLines: 2,
                    softWrap: true,
                    style: TextStyle(
                      fontSize: AppType.bodyLarge,
                      height: 1.2,
                      color: Palette.text,
                    ),
                  ),
                ),
                value,
                if (widget.defaultValue != null &&
                    (widget.value - widget.defaultValue!).abs() > 1e-6)
                  IconButton(
                    key: ValueKey('slider-reset-${widget.label}'),
                    tooltip: S.ripristina,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 24,
                      height: 24,
                    ),
                    iconSize: 16,
                    icon: Icon(Icons.restart_alt_rounded, color: Palette.text2),
                    onPressed: () {
                      final d = widget.defaultValue!;
                      widget.onChanged(d);
                      widget.onChangeEnd?.call(d);
                    },
                  ),
              ],
            ),
          ),
          if (widget.subtitle != null)
            Padding(
              padding: const EdgeInsets.only(left: AppSpace.xs),
              child: Text(
                widget.subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppType.caption,
                  height: 1.2,
                  color: Palette.text2,
                ),
              ),
            ),
          SizedBox(
            height: 36,
            child: Slider(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.xs),
              value: widget.value.clamp(widget.min, widget.max),
              min: widget.min,
              max: widget.max,
              divisions: widget.divisions,
              onChanged: widget.onChanged,
              onChangeEnd: widget.onChangeEnd,
            ),
          ),
        ],
      ),
    );
  }
}

/// Section heading used on every page. Replaces the private variants.
class SectionTitle extends StatelessWidget {
  const SectionTitle(
    this.text, {
    super.key,
    this.trailing,
    this.top = AppSpace.xs,
    this.bottom,
  });

  final String text;
  final Widget? trailing;

  /// Space above and below the title.
  final double top;
  final double? bottom;

  /// The one section title: the NSectionHeader row (title style, 40 dp).
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: bottom ?? AppSpace.xxs, top: top),
    child: Row(
      children: [
        Expanded(child: NSectionHeader(text)),
        ?trailing,
      ],
    ),
  );
}

class StatusDot extends StatelessWidget {
  const StatusDot({super.key, required this.color, this.size = 8, this.label});

  final Color color;
  final double size;

  /// What the colour means, read by screen readers (the status text of the item).
  final String? label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    ),
  );
}

/// Batch progress strip: done / remaining / errors, the cache note, and cancel
/// (running) or close (finished). It sits in the layout, never over content,
/// with the same frosted surface as the toasts and the bottom bar.
class ProgressStrip extends StatefulWidget {
  const ProgressStrip({
    super.key,
    required this.done,
    required this.total,
    required this.errors,
    required this.running,
    this.onCancel,
    this.label,
    this.note,
    this.onDismiss,
  });

  /// Strips on screen. The coach hint waits while one shows.
  static final ValueNotifier<int> live = ValueNotifier<int>(0);

  /// When finished, a tap on × or a swipe calls this. Without errors the strip
  /// calls it by itself three seconds after the batch ends or is cancelled.
  final VoidCallback? onDismiss;

  final int done;
  final int total;
  final int errors;
  final bool running;
  final VoidCallback? onCancel;
  final String? label;

  /// Second line: the cache note of the batch.
  final String? note;

  @override
  State<ProgressStrip> createState() => _ProgressStripState();
}

class _ProgressStripState extends State<ProgressStrip> {
  Timer? _autoHide;

  @override
  void initState() {
    super.initState();
    _count(1);
    _armAutoHide();
  }

  @override
  void didUpdateWidget(covariant ProgressStrip old) {
    super.didUpdateWidget(old);
    if (old.running != widget.running ||
        old.errors != widget.errors ||
        old.total != widget.total)
      _armAutoHide();
  }

  @override
  void dispose() {
    _autoHide?.cancel();
    _count(-1);
    super.dispose();
  }

  // counted after the frame: the strip is mounted inside a build pass
  void _count(int d) => SchedulerBinding.instance.addPostFrameCallback(
    (_) => ProgressStrip.live.value += d,
  );

  void _armAutoHide() {
    _autoHide?.cancel();
    _autoHide = null;
    final w = widget;
    if (!w.running && w.total > 0 && w.errors == 0 && w.onDismiss != null) {
      _autoHide = Timer(const Duration(seconds: 3), () {
        if (mounted) w.onDismiss!();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final v = w.total == 0 ? 0.0 : w.done / w.total;
    final closable = !w.running && w.onDismiss != null;
    final stripBox = Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.lg,
        AppSpace.md,
        AppSpace.sm,
        AppSpace.md,
      ),
      decoration: BoxDecoration(
        color: nothingStyle
            ? NothingColors.navPill
            : Color.alphaBlend(Palette.fg.withValues(alpha: 0.16), Palette.bg),
        borderRadius: BorderRadius.circular(AppRadius.xl),
        boxShadow: nothingStyle
            ? null
            : [
                BoxShadow(
                  color: AppTokens.dark.shadow,
                  blurRadius: 18,
                  offset: Offset(0, 6),
                ),
              ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  S.completateRimanentiErrori(
                    w.label ??
                        (w.running ? S.batchElaborazione : S.batchCompletato),
                    w.done,
                    w.total,
                    w.total - w.done,
                    w.errors,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: AppType.body, color: Palette.text),
                ),
                if (w.note != null)
                  Text(
                    w.note!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: Palette.text2,
                    ),
                  ),
                const SizedBox(height: AppSpace.sm),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: v,
                    minHeight: 3,
                    color: w.errors > 0 ? Palette.danger : Palette.text,
                    backgroundColor: Palette.fg.withValues(alpha: 0.10),
                  ),
                ),
              ],
            ),
          ),
          if (w.running && w.onCancel != null) ...[
            const SizedBox(width: AppSpace.md),
            NSecondaryButton(
              onPressed: w.onCancel,
              icon: Icons.stop_rounded,
              label: S.annulla,
            ),
          ],
          if (closable)
            IconButton(
              key: const ValueKey('progress-close'),
              tooltip: S.scorriGiuPerChiudere,
              icon: Icon(Icons.close_rounded, size: 18, color: Palette.text2),
              onPressed: w.onDismiss,
            ),
        ],
      ),
    );
    // Nothing style: frosted like the bars (content blurred behind it)
    final strip = nothingStyle
        ? ClipRRect(
            borderRadius: BorderRadius.circular(AppRadius.xl),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 32, sigmaY: 32),
              child: stripBox,
            ),
          )
        : stripBox;
    if (!closable) return strip;
    // finished: swipe left or right to remove it (like the notices)
    return Dismissible(
      key: const ValueKey('progress-strip'),
      direction: DismissDirection.horizontal,
      onDismissed: (_) => w.onDismiss!(),
      child: strip,
    );
  }
}

/// Page with the shared LargeHeader title (with back) over the body, no AppBar.
Widget pageWithHeader(
  BuildContext context,
  String title,
  Widget body, {
  Widget? corner,
  String? subtitle,
  // false on a bottom tab: the tab has no back arrow
  bool back = true,
}) {
  final inSheet = SecondaryDockScope.isInSheet(context);
  return Scaffold(
    backgroundColor: inSheet ? Colors.transparent : null,
    body: SafeArea(
      top: !inSheet,
      bottom: !inSheet,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              kPageGutter,
              0,
              kPageGutter,
              0,
            ),
            child: LargeHeader(
              title,
              onBack: (back && !inSheet)
                  ? () => Navigator.of(context).maybePop()
                  : null,
              corner: corner,
              subtitle: subtitle,
            ),
          ),
          Expanded(child: body),
        ],
      ),
    ),
  );
}

/// Single bottom clearance for scrolling bodies above the floating dock.
/// Uses [AppSpace.sm] on top of [NavMetrics.stackH] so the visual gap above
/// the painted pill matches the 16 dp lateral gutter (~47 px / 16.5 dp at 456 dpi).
double dockScrollBottom(BuildContext context) {
  final bottom = MediaQuery.viewPaddingOf(context).bottom;
  final dock = bottom + NavMetrics.current.stackH + AppSpace.sm;
  final glass = GlassInsets.of(context);
  return dock > glass ? dock : glass;
}

/// Padding for a scrolling body: 16 dp horizontal, 0 top (safe area + header
/// handle the exact 16 dp visual gap), plus [dockScrollBottom] above the dock.
EdgeInsets dockPadding(BuildContext context) {
  final gutter = pageGutter(context);
  return EdgeInsets.fromLTRB(
    gutter,
    0,
    gutter,
    dockScrollBottom(context),
  );
}

/// The one dialog shape: radius [AppRadius.lg], padding [AppSpace.xl], title
/// and body from [UiText]. Buttons go in [actions], safe choice first.
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    this.title,
    this.body,
    this.content,
    this.actions = const [],
    this.insetPadding,
  });

  final String? title;
  final String? body;

  /// Replaces [body] when the dialog needs its own widgets (a text field).
  final Widget? content;
  final List<Widget> actions;

  /// Only for the tall picker dialogs, which need more room on the sides.
  final EdgeInsets? insetPadding;

  @override
  Widget build(BuildContext context) {
    final bodyWidget =
        content ??
        (body == null ? null : Text(body!, style: UiText.dialogBody(context)));
    return AlertDialog(
      insetPadding: insetPadding,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      titlePadding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.xl,
        AppSpace.xl,
        AppSpace.md,
      ),
      contentPadding: EdgeInsets.fromLTRB(
        AppSpace.xl,
        title == null ? AppSpace.xl : 0,
        AppSpace.xl,
        AppSpace.xl,
      ),
      actionsPadding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        0,
        AppSpace.xl,
        AppSpace.xl,
      ),
      title: title == null
          ? null
          : Text(title!, style: UiText.dialogTitle(context)),
      content: bodyWidget,
      actions: actions,
    );
  }
}

/// Confirming button of an [AppDialog]: filled, in the danger colour when
/// [destructive] (delete, remove, reset).
Widget dialogConfirmButton(
  BuildContext context, {
  required String label,
  required VoidCallback onPressed,
  bool destructive = false,
}) => NPrimaryButton(
  label: label,
  onPressed: onPressed,
  expand: false,
  destructive: destructive,
);

/// Notice above the bottom bar (swipe down to remove it). A plain result is a
/// success (check glyph); [neutral] has no glyph; an error lasts 5 s and, with
/// [detail], offers a "Details" dialog.
void showMsg(
  BuildContext context,
  String msg, {
  bool error = false,
  bool warning = false,
  bool neutral = false,
  String? detail,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  if (error) Haptics.error();
  Toasts.show(
    msg,
    kind: error
        ? ToastKind.error
        : warning
        ? ToastKind.warning
        : neutral
        ? ToastKind.neutral
        : ToastKind.success,
    actionLabel: actionLabel,
    onAction: onAction,
    detail: detail,
  );
}

/// A failed action: the short reason ([reason], default "Operation failed") and
/// the exception behind "Details".
void showErr(BuildContext context, Object e, [String? reason]) =>
    showMsg(context, reason ?? S.erroreBreve, error: true, detail: '$e');

Future<String?> askText(
  BuildContext context,
  String title, {
  String initial = '',
  String hint = '',
}) async {
  final c = TextEditingController(text: initial);
  return showAppDialog<String>(
    context: context,
    builder: (ctx) => AppDialog(
      title: title,
      content: TextField(
        controller: c,
        autofocus: true,
        decoration: InputDecoration(hintText: hint),
        onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(S.annulla)),
        dialogConfirmButton(
          ctx,
          label: 'OK',
          onPressed: () => Navigator.pop(ctx, c.text.trim()),
        ),
      ],
    ),
  );
}

/// Yes/no question. [destructive] colours the confirming button in the danger
/// colour; use it for every delete, remove, reset and clear.
Future<bool> confirm(
  BuildContext context,
  String title,
  String body, {
  String? ok,
  String? cancel,
  bool destructive = false,
}) async {
  final r = await showAppDialog<bool>(
    context: context,
    builder: (ctx) => AppDialog(
      title: title,
      body: body,
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(cancel ?? S.annulla),
        ),
        dialogConfirmButton(
          ctx,
          label: ok ?? S.conferma,
          destructive: destructive,
          onPressed: () => Navigator.pop(ctx, true),
        ),
      ],
    ),
  );
  return r ?? false;
}

/// Full-screen zoomable viewer for one icon. With [beforeBytes] or [beforePath]
/// a "Before" / "After" switch above the image shows the original too.
Future<void> showZoom(
  BuildContext context, {
  Uint8List? bytes,
  String? path,
  String? title,
  Uint8List? beforeBytes,
  String? beforePath,
}) {
  final hasBefore = beforeBytes != null || beforePath != null;
  var showBefore = false;
  return showAppDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setZoom) => Dialog(
        insetPadding: const EdgeInsets.all(AppSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.lg,
                AppSpace.md,
                AppSpace.sm,
                AppSpace.xs,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title ?? S.anteprima,
                      style: UiText.dialogTitle(ctx),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(ctx),
                    icon: const Icon(Icons.close),
                    tooltip: S.chiudi,
                  ),
                ],
              ),
            ),
            if (hasBefore)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.lg,
                  0,
                  AppSpace.lg,
                  AppSpace.sm,
                ),
                child: NSegmented<bool>(
                  segments: [NSegment(true, S.prima), NSegment(false, S.dopo)],
                  selected: showBefore,
                  onChanged: (v) => setZoom(() => showBefore = v),
                ),
              ),
            Flexible(
              child: AspectRatio(
                aspectRatio: 1,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: Checkerboard(
                    cell: 16,
                    child: InteractiveViewer(
                      maxScale: 12,
                      child: IconImage(
                        bytes: showBefore ? beforeBytes : bytes,
                        path: showBefore ? beforePath : path,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.all(AppSpace.md),
              child: Text(
                S.rotellaPinchZoomTrascinaSpostare,
                style: TextStyle(
                  fontSize: AppType.caption,
                  color: Palette.text3,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Toolbar action as a liquid glass pill.
/// Marks a subtree that scrolls (cards of long pages): buttons inside it
/// use solid surfaces instead of glass.
class SolidSurfaces extends InheritedWidget {
  const SolidSurfaces({super.key, required super.child});

  @override
  bool updateShouldNotify(SolidSurfaces oldWidget) => false;
}

/// Label size of every [ToolButton], the same in all languages: the texts are
/// kept short enough to fit it (checked by test/btn_labels_test.dart).
const double kToolButtonFontSize = AppType.body;

/// Width budget of a [ToolButton] label: padding on both sides, icon, and the
/// gap the button puts between icon and label.
const double kToolButtonPadding = AppSpace.md;
const double kToolButtonIconSize = 20;
const double kToolButtonIconGap = AppSpace.sm;

class ToolButton extends StatelessWidget {
  const ToolButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.height = kButtonHeight,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  /// Minimum height of the pill (the Icons and Studio screens use 42).
  final double height;

  /// Accent pill like Studio's "Import icons". Inside a card: half its
  /// width, two per row (the card's Wrap spaces them 8 apart); in a
  /// scrolling toolbar (unbounded width): its own width.
  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final button = FilledButton.icon(
      onPressed: onTap,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: kToolButtonPadding),
        backgroundColor: nothingStyle ? NothingColors.raised : Palette.raised,
        foregroundColor: Palette.fg,
        iconColor: nothingStyle
            ? Palette.fg
            : Color.lerp(accent, Palette.fg, 0.35),
        side: nothingStyle
            ? BorderSide.none
            : BorderSide(color: Palette.fg.withValues(alpha: 0.06)),
      ),
      icon: Icon(icon, size: kToolButtonIconSize),
      // one size for every label; a long label at a large text scale wraps
      // onto a second line instead of being cut (the height grows with it)
      label: Text(
        label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: kToolButtonFontSize),
      ),
    );
    final fill =
        context.dependOnInheritedWidgetOfExactType<_FillButtons>() != null;
    final sized = ConstrainedBox(
      constraints: BoxConstraints(minHeight: height),
      child: button,
    );
    return LayoutBuilder(
      builder: (context, box) => box.hasBoundedWidth
          ? SizedBox(
              width: fill
                  ? double.infinity
                  : ((box.maxWidth - 8) / 2).floorToDouble(),
              child: sized,
            )
          : Padding(
              padding: const EdgeInsets.only(right: AppSpace.sm),
              child: sized,
            ),
    );
  }
}

/// Round liquid glass icon button.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = kButtonHeight,
    this.label,
  });

  final IconData icon;

  /// With a label the button is a pill "icon + text" (self-explaining).
  final String? label;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;

  @override
  Widget build(BuildContext context) {
    // The tap area is at least kTouchMin tall; the glass keeps its visual size.
    final touch = size < kTouchMin ? kTouchMin : size;
    if (label != null) {
      return SizedBox(
        height: touch,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: onPressed,
            child: Center(
              child: SizedBox(
                height: size,
                child: LiquidGlass(
                  radius: size / 2,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.lg,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(icon, color: Palette.fg, size: 20),
                        const SizedBox(width: AppSpace.sm),
                        Text(
                          label!,
                          style: TextStyle(
                            color: Palette.fg,
                            fontWeight: FontWeight.w600,
                            fontSize: AppType.body,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    final b = SizedBox(
      width: touch,
      height: touch,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: Center(
            child: SizedBox(
              width: size,
              height: size,
              child: LiquidGlass(
                radius: size / 2,
                child: Center(child: Icon(icon, color: Palette.fg)),
              ),
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? b : Tooltip(message: tooltip!, child: b);
  }
}

// ---------------------------------------------------------------- design kit
// Shared building blocks of the dark minimal UI: every screen, menu and
// settings page uses these instead of ad-hoc containers.

/// [accentForText] for the accent of the current theme.
Color accentTextOf(BuildContext context) => accentForText(
  Theme.of(context).colorScheme.primary,
  dark: Theme.of(context).brightness == Brightness.dark,
);

/// Accent icon in a soft rounded tile (settings rows, cards, headers).
class IconChip extends StatelessWidget {
  const IconChip({super.key, required this.icon, this.size = 36, this.color});

  final IconData icon;
  final double size;

  /// Status tint (ok, warning); the accent when null.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final hasCustom = color != null;
    final fg = color ?? t.text;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: hasCustom ? fg.withValues(alpha: 0.16) : t.control,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Icon(icon, size: size * 0.56, color: fg),
    );
  }
}

/// Large page title with an optional round glass back button.
class LargeHeader extends StatelessWidget {
  const LargeHeader(
    this.title, {
    super.key,
    this.onBack,
    this.trailing,
    this.corner,
    this.subtitle,
    this.actions = const [],
  });

  final String title;
  final String? subtitle;
  final VoidCallback? onBack;

  /// One control shown centred under the title (e.g. "Ripristina").
  final Widget? trailing;

  /// One icon button at the top right of the header row (e.g. the AI key).
  final Widget? corner;

  /// Header buttons: one row under the title, equal width, [kButtonHeight].
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final isTopLevel = onBack == null && corner == null;
    final sideSlot = (onBack != null || corner != null) ? 48.0 : 0.0;
    final titleBlock = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // rebuilt when the dot-matrix option changes
        ListenableBuilder(
          listenable: AppState.I,
          builder: (context, _) => Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: AppState.I.appearance.dotMatrix
                ? UiText.largeTitle(
                    nothing: nothingStyle,
                    dotMatrix: true,
                    color: context.tokens.text,
                  )
                : UiText.screenTitle(context).copyWith(
                    fontSize: isTopLevel ? AppType.display : AppType.pageTitle,
                    height: 1.0,
                  ),
          ),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: AppSpace.xs),
          Text(
            subtitle!,
            key: const ValueKey('header-subtitle'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: UiText.caption(context),
          ),
        ],
      ],
    );
    return Padding(
      padding: EdgeInsets.only(bottom: actions.isNotEmpty ? AppSpace.sm : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: (onBack != null || corner != null) ? 36 : 0,
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: sideSlot),
                  child: titleBlock,
                ),
                if (onBack != null)
                  Positioned(
                    left: 0,
                    child: SizedBox(
                      width: 36,
                      height: 36,
                      child: IconButton(
                        key: const ValueKey('header-back'),
                        icon: const Icon(Icons.arrow_back_outlined, size: 22),
                        padding: EdgeInsets.zero,
                        onPressed: onBack,
                        tooltip: S.indietro,
                      ),
                    ),
                  ),
                if (corner != null)
                  Positioned(
                    right: 0,
                    child: SizedBox(width: 40, height: 40, child: corner),
                  ),
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: AppSpace.sm),
            Row(
              children: [
                for (var i = 0; i < actions.length; i++) ...[
                  if (i > 0) const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: SizedBox(height: 44, child: actions[i]),
                  ),
                ],
              ],
            ),
          ],
          if (trailing != null) ...[
            const SizedBox(height: AppSpace.sm),
            Align(alignment: Alignment.centerLeft, child: trailing!),
          ],
        ],
      ),
    );
  }
}

/// Dark card holding a group of settings rows, separated by thin dividers.
class SettingsCard extends StatelessWidget {
  const SettingsCard({
    super.key,
    required this.children,
    this.padding = const EdgeInsets.symmetric(
      horizontal: AppSpace.lg,
      vertical: AppSpace.sm,
    ),
  });

  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (children.isNotEmpty && children.every((c) => c is NGroupedCard)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpace.sm),
            children[i],
          ],
        ],
      );
    }
    if (nothingStyle) {
      final big = Radius.circular(AppRadius.card);
      const small = Radius.circular(AppRadius.xs);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpace.xs),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.lg,
                vertical: AppSpace.xs,
              ),
              decoration: BoxDecoration(
                color: NothingColors.card,
                borderRadius: BorderRadius.vertical(
                  top: i == 0 ? big : small,
                  bottom: i == children.length - 1 ? big : small,
                ),
              ),
              // its own Material: a ListTile inside the coloured card paints its ink here
              child: Material(
                type: MaterialType.transparency,
                child: children[i],
              ),
            ),
          ],
        ],
      );
    }
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0)
        rows.add(
          Divider(
            height: 1,
            thickness: 1,
            color: Palette.fg.withValues(alpha: 0.06),
          ),
        );
      rows.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
          child: children[i],
        ),
      );
    }
    // glass card (static glass: no backdrop blur, cheap while scrolling)
    return Glass(
      padding: padding,
      radius: AppRadius.card,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: rows,
      ),
    );
  }
}

/// Splits a flat list of settings widgets into cards: every [SectionTitle]
/// starts a new card, plain vertical spacers are dropped.
List<Widget> sectioned(List<Widget> items) {
  final out = <Widget>[];
  var group = <Widget>[];
  void flush() {
    if (group.isNotEmpty) {
      out.add(SettingsCard(children: group));
      out.add(const SizedBox(height: AppSpace.sm));
    }
    group = <Widget>[];
  }

  for (final w in items) {
    if (w is SectionTitle) {
      flush();
      // flush to the page gutter like the cards: no extra indent
      out.add(w);
    } else if (w is SizedBox && w.child == null && w.width == null) {
      continue;
    } else if (w is SettingsCard || w is LargeHeader) {
      flush();
      out.add(w);
      out.add(const SizedBox(height: AppSpace.sm));
    } else {
      group.add(w);
    }
  }
  flush();
  return out;
}

/// Scrollable settings page body: cards from [sectioned], padding for the
/// floating glass bar.
class SettingsList extends StatelessWidget {
  const SettingsList({super.key, required this.children, this.header});

  final List<Widget> children;

  /// Pinned widget kept visible while scrolling (e.g. the glass preview).
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final gutter = pageGutter(context);
    final bottom = dockScrollBottom(context);
    final body = ListView(
      padding: EdgeInsets.fromLTRB(
        gutter,
        AppSpace.lg,
        gutter,
        bottom,
      ),
      children: sectioned(children),
    );
    if (header == null) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, AppSpace.lg, gutter, 0),
          child: header!,
        ),
        Expanded(
          // content fades under the sticky preview instead of being covered
          child: ShaderMask(
            shaderCallback: (r) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, AppTokens.dark.maskOpaque],
              stops: [0, 0.035],
            ).createShader(r),
            blendMode: BlendMode.dstIn,
            child: body,
          ),
        ),
      ],
    );
  }
}

/// Toggle row: icon chip, title, optional subtitle, switch.
class SettingSwitch extends StatelessWidget {
  const SettingSwitch({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.icon,
    this.subtitle,
    this.wrap = true,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    // the shared switch row: the whole row toggles, one row height on every page
    return NToggleTile(
      icon: icon,
      title: title,
      subtitle: subtitle,
      value: value,
      wrap: wrap,
      onChanged: onChanged,
    );
  }
}

/// Single-choice list (rows with a check mark on the selected one).
class ChoiceRows<T> extends StatelessWidget {
  const ChoiceRows({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final accent = Palette.selection;
    return Column(
      children: [
        for (var i = 0; i < options.length; i++) ...[
          if (i > 0)
            Divider(height: 1, color: Palette.fg.withValues(alpha: 0.06)),
          Semantics(
            selected: options[i].$1 == value,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kRowMinHeight),
              child: InkWell(
                onTap: () => onChanged(options[i].$1),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          options[i].$2,
                          style: TextStyle(
                            fontSize: AppType.bodyLarge,
                            color: options[i].$1 == value
                                ? Palette.text
                                : Palette.text2,
                          ),
                        ),
                      ),
                      if (options[i].$1 == value)
                        Icon(Icons.check_rounded, color: accent),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Numbered step of a guided flow (Pack: sources -> new icons -> apply).
class StepCard extends StatelessWidget {
  const StepCard({
    super.key,
    required this.step,
    required this.title,
    this.subtitle,
    this.children = const [],
    this.done = false,
    this.icon,
    this.badge,
  });

  final int step;
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final bool done;

  /// What the step is about, in the marker instead of its number.
  final IconData? icon;

  /// A small pill beside the title (e.g. the coverage count).
  final Widget? badge;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.md),
      // glass like the Studio card: static glass skips the backdrop blur, so
      // it scrolls as cheaply as a solid card
      child: Glass(
        radius: AppRadius.card,
        padding: const EdgeInsets.fromLTRB(
          AppSpace.lg,
          AppSpace.lg,
          AppSpace.lg,
          AppSpace.md,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            // marker and title centred over the buttons
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: done
                        ? context.tokens.accentRed
                        : context.tokens.control,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    border: Border.all(
                      color: done
                          ? context.tokens.accentRed
                          : context.tokens.fg.withValues(alpha: 0.08),
                    ),
                  ),
                  child: icon != null
                      ? Icon(
                          icon,
                          size: 18,
                          color: done
                              ? context.tokens.accentPaper
                              : Palette.fg,
                        )
                      : done
                      ? Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: context.tokens.accentPaper,
                        )
                      : step == 0
                      ? Icon(
                          Icons.memory_rounded,
                          size: 18,
                          color: nothingStyle ? Palette.fg : accent,
                        )
                      : Text(
                          '$step',
                          style: TextStyle(
                            color: nothingStyle
                                ? Palette.fg
                                : accentTextOf(context),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
                const SizedBox(width: AppSpace.md),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // two lines at large text scale, never cut
                      Text(
                        title,
                        maxLines: 2,
                        style: TextStyle(
                          fontSize: AppType.bodyLarge,
                          fontWeight: FontWeight.w600,
                          color: Palette.text,
                        ),
                      ),
                      // no subtitle under the section title: the buttons say it
                    ],
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: AppSpace.sm),
                  badge!,
                ],
              ],
            ),
            // two to a row, equal; a lone or last button spans the whole row
            if (children.isNotEmpty) ...[
              const SizedBox(height: AppSpace.md),
              ButtonRows(children: children),
            ],
          ],
        ),
      ),
    );
  }
}

/// Chip or pill surface: drawn [kChipHeight] high. With [onTap] it is a
/// button whose touch area is at least [kTouchMin] tall (the visible pill
/// stays [kChipHeight]); without it, it is a plain badge.
class ChipSurface extends StatelessWidget {
  const ChipSurface({
    super.key,
    required this.child,
    this.color = Colors.transparent,
    this.borderColor,
    this.padding = const EdgeInsets.symmetric(horizontal: AppSpace.lg),
    this.onTap,
  });

  final Widget child;
  final Color color;
  final Color? borderColor;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final visual = DecoratedBox(
      decoration: ShapeDecoration(
        color: color,
        shape: StadiumBorder(
          side: borderColor == null
              ? BorderSide.none
              : BorderSide(color: borderColor!),
        ),
      ),
      child: SizedBox(
        height: kChipHeight,
        child: Padding(
          padding: padding,
          child: Center(widthFactor: 1, child: child),
        ),
      ),
    );
    if (onTap == null) return visual;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: SizedBox(
          height: kTouchMin,
          child: Center(widthFactor: 1, child: visual),
        ),
      ),
    );
  }
}

/// Stadium on/off choice (chip height, 48 dp touch area): filters ("System apps")
/// and tabs ("Tema AI online" / "AI locale"). Selected: accent tint and a
/// check, or the [icon] when it has one.
class ChoicePill extends StatelessWidget {
  const ChoicePill({
    super.key,
    required this.label,
    required this.on,
    required this.onTap,
    this.icon,
    this.iconColor,
    this.iconSize = 18,
  });

  final String label;
  final bool on;
  final VoidCallback onTap;
  final IconData? icon;

  /// Leading icon colour (status dots); accent / grey by default.
  final Color? iconColor;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final accent = Palette.selection;
    final Widget lead = icon != null
        ? Icon(
            icon,
            key: ValueKey(on),
            size: iconSize,
            color: iconColor ?? (on ? accent : Palette.text2),
          )
        : (on
              ? Icon(
                  Icons.check_rounded,
                  key: const ValueKey(1),
                  size: 18,
                  color: accent,
                )
              : const SizedBox(key: ValueKey(0), width: 0));
    return ChipSurface(
      onTap: onTap,
      color: on
          ? accent.withValues(alpha: nothingStyle ? 0.14 : 0.18)
          : Colors.transparent,
      borderColor: on
          ? accent.withValues(alpha: 0.55)
          : Palette.fg.withValues(alpha: 0.14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(duration: AppMotion.fast, child: lead),
          if (icon != null || on) const SizedBox(width: AppSpace.sm),
          // shrinks a little instead of cutting the word
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  fontSize: AppType.body,
                  fontWeight: FontWeight.w600,
                  color: on ? Palette.text : Palette.text2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact filter: a single coloured icon in a [kChipHeight] pill, with a
/// tooltip and an accessible label (the visible name sits elsewhere).
class IconFilterPill extends StatelessWidget {
  const IconFilterPill({
    super.key,
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.on,
    required this.onTap,
    this.count,
  });

  final IconData icon;
  final Color color;
  final String tooltip;
  final bool on;
  final VoidCallback onTap;

  /// Shown next to the icon (how many items the filter keeps).
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Semantics(
        button: true,
        selected: on,
        label: tooltip,
        excludeSemantics: true,
        child: Builder(
          builder: (context) {
            final fg = nothingStyle
                ? (on ? NothingColors.onOn : Palette.text2)
                : color;
            // Nothing style: monochrome, the active filter is a white pill.
            // A long count (222) shrinks a little instead of leaving the pill.
            return ChipSurface(
              onTap: onTap,
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
              color: nothingStyle
                  ? (on ? NothingColors.on : NothingColors.raised)
                  : (on ? color.withValues(alpha: 0.20) : Colors.transparent),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 20, color: fg),
                    if (count != null) ...[
                      const SizedBox(width: AppSpace.xs),
                      Text(
                        '$count',
                        maxLines: 1,
                        style: TextStyle(
                          fontSize: AppType.bodyLarge,
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Marks the subtree where a [ToolButton] fills the width it is given.
class _FillButtons extends InheritedWidget {
  const _FillButtons({required super.child});

  @override
  bool updateShouldNotify(_FillButtons old) => false;
}

/// Buttons two to a row, equal; a lone or last button spans the whole row.
class ButtonRows extends StatelessWidget {
  const ButtonRows({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += 2) {
      rows.add(
        Row(
          children: [
            Expanded(child: children[i]),
            if (i + 1 < children.length) ...[
              const SizedBox(width: AppSpace.sm),
              Expanded(child: children[i + 1]),
            ],
          ],
        ),
      );
    }
    return _FillButtons(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpace.sm),
            rows[i],
          ],
        ],
      ),
    );
  }
}

/// Buttons one under the other, each as wide as the card.
class WideColumn extends StatelessWidget {
  const WideColumn({super.key, required this.children, this.gap = 8});

  final List<Widget> children;
  final double gap;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < children.length; i++) ...[
        if (i > 0) SizedBox(height: gap),
        children[i],
      ],
    ],
  );
}

/// Search field: the look comes from the theme (inputDecorationTheme); only hint and icon here.
InputDecoration searchFieldDecoration(String hint) =>
    InputDecoration(prefixIcon: const Icon(Icons.search), hintText: hint);

/// Version of each image file shown by [IconImage], so a file rewritten in
/// place never shows stale cached pixels.
///
/// Normally read from the file (modification time and length). While a batch
/// is writing ([busy] > 0) the disk is not touched from build methods: a
/// file stat on the UI thread competing with four workers writing PNGs
/// stalled frames for 200 ms on the test phone. The batch reports every
/// file it rewrites through [bump] instead.
class ImageStamps {
  static final Map<String, int> _memo = {};
  static int busy = 0;

  static int of(File f) {
    final p = f.path;
    if (busy > 0) {
      final m = _memo[p];
      if (m != null) return m;
    }
    int s;
    try {
      s = f.lastModifiedSync().microsecondsSinceEpoch ^ f.lengthSync();
    } catch (_) {
      s = 0;
    }
    return _memo[p] = s;
  }

  /// [path] was just (re)written.
  static void bump(String path) =>
      _memo[path] = DateTime.now().microsecondsSinceEpoch;
}
