import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../app/design_tokens.dart';
import '../app/plate_shape_json.dart';
import '../app/theme.dart';
import '../l10n/strings.dart';
import '../src/rust/api/engine.dart';
import '../widgets/common.dart'
    show
        AppDialog,
        ChipSurface,
        LargeHeader,
        dockPadding,
        kPageGutter,
        kTouchMin,
        showMsg;
import '../widgets/menu_sheet.dart';
import '../widgets/n_components.dart';
import 'shape_geometry.dart';

/// Shape Studio: pick a plate shape, adjust it, see it on one icon or on a
/// 4x5 home grid. Every shape it can make is safe: every icon fits on the
/// plate (see [safeRatio]), so the sliders stop where an icon would be cut.
/// Lazily loaded (deferred import in the Extras hub and the look sheet).
class ShapeStudioPage extends StatefulWidget {
  const ShapeStudioPage({
    super.key,
    this.initial,
    required this.presetName,
    required this.plateDark,
    required this.onApply,
    required this.onSaveNamed,
  });

  /// The shape to start from (null: the reference squircle).
  final PlateShapeSettings? initial;

  /// Name of the preset the shape is applied to (shown above the button).
  final String presetName;

  /// Plate colour of the preset: black when true, white otherwise.
  final bool plateDark;

  /// Applies the shape to the current preset.
  final ValueChanged<PlateShapeSettings> onApply;

  /// Saves the shape as a named entry of the user's preset list.
  final void Function(String name, PlateShapeSettings spec) onSaveNamed;

  @override
  State<ShapeStudioPage> createState() => _ShapeStudioPageState();
}

enum _View { icon, home }

enum _More { save, share }

/// A shape the user can pick with one tap. [canon] is its canonical spec;
/// [keepRotation] keeps the rotation the user already has.
class _ShapeTile {
  const _ShapeTile({
    required this.id,
    required this.label,
    required this.canon,
    required this.isOn,
    this.keepRotation = false,
  });

  final String id;
  final String label;
  final PlateShapeSettings canon;
  final bool Function(PlateShapeSettings s) isOn;
  final bool keepRotation;
}

PlateShapeSettings _canon(
  PlateKind kind, {
  int sides = 4,
  double corner = 0,
  double inner = 0.5,
  double rotation = 0,
}) => PlateShapeSettings(
  kind: kind,
  exponent: 4.25,
  sides: sides,
  corner: corner,
  depth: 0.1,
  inner: inner,
  smoothing: 0,
  rotation: rotation,
  sizeRatio: 1.0,
);

const Color _plateLight = Color(0xFFFFFFFF);
const Color _plateDark = Color(0xFF000000);

class _ShapeStudioPageState extends State<ShapeStudioPage> {
  late final PlateShapeSettings _opened = sanitizeShape(
    widget.initial ?? defaultShape(),
  );
  late PlateShapeSettings _spec = _opened;
  late double _fit = safeRatio(_spec);
  _View _view = _View.icon;

  /// The slider whose value was stopped by the safe limit, if any.
  ShapeField? _limited;

  bool get _dirty => _spec != _opened;

  void _commit(PlateShapeSettings next, {ShapeField? limited}) {
    setState(() {
      _spec = next;
      _fit = safeRatio(next);
      _limited = limited;
    });
  }

  /// A slider moved to [v]: the value stops at the last safe one.
  void _edit(ShapeField f, double v) {
    final next = limitField(_spec, f, v);
    final wanted = shapeFieldValue(clampShape(shapeWithField(_spec, f, v)), f);
    final stopped = (shapeFieldValue(next, f) - wanted).abs() > 1e-9;
    _commit(next, limited: stopped ? f : null);
  }

  /// A shape tile: its canonical shape, keeping size and smoothing.
  void _pickTile(_ShapeTile t) {
    final cur = _spec;
    final c = t.canon;
    _commit(
      sanitizeShape(
        PlateShapeSettings(
          kind: c.kind,
          exponent: cur.exponent,
          sides: c.sides,
          corner: c.corner,
          depth: c.depth,
          inner: c.inner,
          smoothing: cur.smoothing,
          rotation: t.keepRotation ? cur.rotation : c.rotation,
          sizeRatio: cur.sizeRatio,
        ),
      ),
    );
  }

  void _apply() {
    widget.onApply(_spec);
    final nav = Navigator.of(context);
    if (nav.canPop()) nav.pop();
  }

  Future<void> _leave() async {
    final nav = Navigator.of(context);
    if (!_dirty) {
      nav.pop();
      return;
    }
    final danger = context.tokens.danger;
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) => AppDialog(
        title: S.shpDiscardTitle,
        body: S.shpDiscardBody,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(S.annulla),
          ),
          TextButton(
            key: const ValueKey('shape-discard'),
            style: TextButton.styleFrom(foregroundColor: danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(S.shpDiscard),
          ),
        ],
      ),
    );
    if (discard == true && mounted) nav.pop();
  }

  Future<void> _saveNamed() async {
    final ctrl = TextEditingController(text: S.shpDefaultName);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AppDialog(
        title: S.shpNameTitle,
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 40,
          decoration: const InputDecoration(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(S.annulla),
          ),
          NPrimaryButton(
            expand: false,
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            label: S.shpSaveNamed,
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    widget.onSaveNamed(name, _spec);
    showMsg(context, S.shpSaved);
  }

  Future<void> _share() => SharePlus.instance.share(
    ShareParams(text: jsonEncode(plateShapeToJson(_spec))),
  );

  List<_ShapeTile> _tiles() => [
    _ShapeTile(
      id: 'circle',
      label: S.shpKCircle,
      canon: _canon(PlateKind.circle),
      isOn: (x) => x.kind == PlateKind.circle,
      keepRotation: true,
    ),
    _ShapeTile(
      id: 'squircle',
      label: S.shpPSquircle,
      canon: _canon(PlateKind.superellipse),
      isOn: (x) => x.kind == PlateKind.superellipse && x.rotation == 0,
    ),
    _ShapeTile(
      id: 'rotated',
      label: S.shpPRotated,
      canon: _canon(PlateKind.superellipse, rotation: 45),
      isOn: (x) => x.kind == PlateKind.superellipse && x.rotation != 0,
    ),
    _ShapeTile(
      id: 'polygon',
      label: S.shpKPolygon,
      canon: _canon(PlateKind.polygon, sides: 5, corner: 0.1),
      isOn: (x) => x.kind == PlateKind.polygon && x.sides != 6,
      keepRotation: true,
    ),
    _ShapeTile(
      id: 'hexagon',
      label: S.shpPHexagon,
      canon: _canon(PlateKind.polygon, sides: 6, corner: 0.2),
      isOn: (x) => x.kind == PlateKind.polygon && x.sides == 6,
      keepRotation: true,
    ),
    _ShapeTile(
      id: 'star',
      label: S.shpKStar,
      canon: _canon(PlateKind.star, sides: 5, corner: 0.1),
      isOn: (x) => x.kind == PlateKind.star,
      keepRotation: true,
    ),
    _ShapeTile(
      id: 'drop',
      label: S.shpKTeardrop,
      canon: _canon(PlateKind.teardrop),
      isOn: (x) => x.kind == PlateKind.teardrop,
    ),
    // The flower kind is not offered: every depth that keeps the icons whole
    // is almost a circle. Saved flowers still load (clamped to safe values).
  ];

  /// The sliders that matter for the current kind, and the ones in "Fine
  /// tuning" (squareness and corner smoothing).
  (List<Widget>, List<Widget>) _sliders() {
    final s = _spec;
    final k = s.kind;
    final main = <Widget>[];
    final fine = <Widget>[];

    Widget count(
      ShapeField f,
      String label,
      String helper,
      int min,
      int max,
      String unit,
    ) => _FieldSlider(
      key: ValueKey('shape-slider-${f.name}'),
      label: label,
      helper: _limited == f ? S.shpLimited : helper,
      limited: _limited == f,
      value: shapeFieldValue(s, f),
      defaultValue: shapeFieldValue(defaultShape(), f),
      min: min.toDouble(),
      max: max.toDouble(),
      divisions: max - min,
      format: (v) => '${v.round()} $unit',
      onChanged: (v) => _edit(f, v),
    );

    Widget pct(
      ShapeField f,
      String label,
      String helper,
      double min,
      double max,
    ) => _FieldSlider(
      key: ValueKey('shape-slider-${f.name}'),
      label: label,
      helper: _limited == f ? S.shpLimited : helper,
      limited: _limited == f,
      value: shapeFieldValue(s, f),
      defaultValue: shapeFieldValue(defaultShape(), f),
      min: min,
      max: max,
      format: (v) => '${(v * 100).round()}%',
      onChanged: (v) => _edit(f, v),
    );

    if (k == PlateKind.polygon) {
      main.add(
        count(ShapeField.sides, S.shpSides, S.shpHSides, 3, 8, S.shpUnitSides),
      );
    }
    if (k == PlateKind.star) {
      main.add(
        count(
          ShapeField.sides,
          S.shpPoints,
          S.shpHPoints,
          4,
          12,
          S.shpUnitPoints,
        ),
      );
      main.add(pct(ShapeField.inner, S.shpInner, S.shpHPointDepth, 0.2, 0.9));
    }
    if (k == PlateKind.flower) {
      main.add(
        count(
          ShapeField.sides,
          S.shpLobes,
          S.shpHPetals,
          4,
          12,
          S.shpUnitPetals,
        ),
      );
      main.add(pct(ShapeField.depth, S.shpDepth, S.shpHPetalDepth, 0, 0.3));
    }
    if (k == PlateKind.polygon || k == PlateKind.star) {
      main.add(pct(ShapeField.corner, S.shpCorner, S.shpHCorner, 0, 1));
    }
    if (k != PlateKind.circle) {
      main.add(
        _FieldSlider(
          key: const ValueKey('shape-slider-rotation'),
          label: S.shpRotation,
          helper: _limited == ShapeField.rotation
              ? S.shpLimited
              : S.shpHRotation,
          limited: _limited == ShapeField.rotation,
          value: s.rotation,
          defaultValue: 0,
          min: 0,
          max: 360,
          format: (v) => '${v.round()}°',
          onChanged: (v) => _edit(ShapeField.rotation, v),
        ),
      );
    }
    main.add(
      _FieldSlider(
        key: const ValueKey('shape-slider-sizeRatio'),
        label: S.shpSize,
        helper: _limited == ShapeField.sizeRatio ? S.shpLimited : S.shpHSize,
        limited: _limited == ShapeField.sizeRatio,
        value: s.sizeRatio,
        defaultValue: defaultShape().sizeRatio,
        min: 0.8,
        max: 1.0,
        format: (v) => '${(v * 100).round()}%',
        onChanged: (v) => _edit(ShapeField.sizeRatio, v),
      ),
    );
    if (k == PlateKind.superellipse) {
      fine.add(
        _FieldSlider(
          key: const ValueKey('shape-slider-exponent'),
          label: S.shpExponent,
          helper: _limited == ShapeField.exponent
              ? S.shpLimited
              : S.shpHSquareness,
          limited: _limited == ShapeField.exponent,
          value: s.exponent,
          defaultValue: defaultShape().exponent,
          min: 2,
          max: 12,
          format: (v) => v.toStringAsFixed(1),
          onChanged: (v) => _edit(ShapeField.exponent, v),
        ),
      );
    }
    if (k != PlateKind.circle) {
      fine.add(pct(ShapeField.smoothing, S.shpSmooth, S.shpHSmooth, 0, 1));
    }
    return (main, fine);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final size = MediaQuery.sizeOf(context);
    final (main, fine) = _sliders();
    final tiles = _tiles();

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  kPageGutter,
                  AppSpace.sm,
                  kPageGutter,
                  0,
                ),
                child: LargeHeader(
                  S.shpTitle,
                  onBack: () => Navigator.of(context).maybePop(),
                ),
              ),
              SizedBox(
                height: size.height * 0.35,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    kPageGutter,
                    AppSpace.sm,
                    kPageGutter,
                    AppSpace.xs,
                  ),
                  child: Column(
                    children: [
                      _segmented(t),
                      const SizedBox(height: AppSpace.sm),
                      Expanded(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: t.card,
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(AppSpace.sm),
                            child: _view == _View.icon
                                ? _iconStage()
                                : _homeStage(),
                          ),
                        ),
                      ),
                      const SizedBox(height: AppSpace.xs),
                      _fitLine(t),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    kPageGutter,
                    AppSpace.md,
                    kPageGutter,
                    AppSpace.lg,
                  ),
                  children: [
                    Text(
                      S.shpSecShape,
                      style: TextStyle(fontSize: AppType.label, color: t.text2),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final tile in tiles)
                            Padding(
                              padding: const EdgeInsets.only(
                                right: AppSpace.sm,
                              ),
                              child: _TileView(
                                id: tile.id,
                                label: tile.label,
                                spec: makeSafeShape(tile.canon),
                                on: tile.isOn(_spec),
                                onTap: () => _pickTile(tile),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpace.lg),
                    Text(
                      S.shpSecAdjust,
                      style: TextStyle(fontSize: AppType.label, color: t.text2),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    NGroupedCard(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
                      children: main,
                    ),
                    if (fine.isNotEmpty)
                      Theme(
                        data: Theme.of(context)
                            .copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          key: const ValueKey('shape-fine-tuning'),
                          tilePadding: EdgeInsets.zero,
                          childrenPadding: EdgeInsets.zero,
                          title: Text(
                            S.shpFineTuning,
                            style: TextStyle(
                              fontSize: AppType.bodyLarge,
                              color: t.text,
                            ),
                          ),
                          children: fine,
                        ),
                      ),
                  ],
                ),
              ),
              _actionBar(t, dockPadding(context).bottom),
            ],
          ),
        ),
      ),
    );
  }

  Widget _segmented(AppTokens t) {
    Widget seg(_View v, String label, String id) {
      final on = _view == v;
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.xxs),
          child: Semantics(
            button: true,
            selected: on,
            child: ChipSurface(
              key: ValueKey('shape-view-$id'),
              color: on ? t.on : t.control,
              onTap: () => setState(() => _view = v),
              child: Center(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: AppType.body,
                    fontWeight: FontWeight.w600,
                    color: on ? t.onOn : t.text,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return SizedBox(
      height: kTouchMin,
      child: Row(
        children: [
          seg(_View.icon, S.shpViewIcon, 'icon'),
          seg(_View.home, S.shpViewHome, 'home'),
        ],
      ),
    );
  }

  Widget _iconStage() {
    final plate = widget.plateDark ? _plateDark : _plateLight;
    return LayoutBuilder(
      builder: (context, c) {
        final side = c.biggest.shortestSide;
        return Center(
          child: SizedBox.square(
            dimension: side,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(
                  key: const ValueKey('shape-sample'),
                  painter: PlateShapePainter(spec: _spec, color: plate),
                ),
                const Center(
                  child: FractionallySizedBox(
                    widthFactor: 0.56,
                    heightFactor: 0.56,
                    child: _Logo(),
                  ),
                ),
                // the applied shape, for comparison
                CustomPaint(
                  key: const ValueKey('shape-opened-outline'),
                  painter: _OutlinePainter(
                    spec: _opened,
                    color: context.tokens.text2,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _homeStage() {
    final plate = widget.plateDark ? _plateDark : _plateLight;
    return LayoutBuilder(
      builder: (context, c) {
        var h = c.maxHeight;
        var w = h * 4 / 5;
        if (w > c.maxWidth) {
          w = c.maxWidth;
          h = w * 5 / 4;
        }
        return Center(
          child: SizedBox(
            width: w,
            height: h,
            child: Column(
              children: [
                for (var row = 0; row < 5; row++)
                  Expanded(
                    child: Row(
                      children: [
                        for (var col = 0; col < 4; col++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.all(AppSpace.xxs),
                              child: Stack(
                                key: ValueKey('grid-$row-$col'),
                                fit: StackFit.expand,
                                children: [
                                  CustomPaint(
                                    painter: PlateShapePainter(
                                      spec: _spec,
                                      color: plate,
                                    ),
                                  ),
                                  Center(
                                    child: FractionallySizedBox(
                                      widthFactor: 0.56,
                                      heightFactor: 0.56,
                                      child: _Logo(
                                        filter: (row * 4 + col) % 5 == 2
                                            ? _swapRedBlue
                                            : null,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _fitLine(AppTokens t) => Wrap(
    key: const ValueKey('shape-fit'),
    alignment: WrapAlignment.center,
    crossAxisAlignment: WrapCrossAlignment.center,
    spacing: AppSpace.xs,
    children: [
      Icon(Icons.check_circle_rounded, size: 16, color: Palette.selection),
      Text(
        S.shpFitsEvery,
        style: TextStyle(fontSize: AppType.label, color: t.text),
      ),
      Text(
        '  ${(_fit * 100).round()}%',
        style: TextStyle(fontSize: AppType.label, color: t.text2),
      ),
    ],
  );

  /// Reset / apply / more: above the floating dock, so [dock] is its bottom inset.
  Widget _actionBar(AppTokens t, double dock) => DecoratedBox(
    decoration: BoxDecoration(color: t.page),
    child: Padding(
      padding: EdgeInsets.fromLTRB(kPageGutter, AppSpace.sm, kPageGutter, dock),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            S.shpAppliesTo(widget.presetName),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: AppType.label, color: t.text2),
          ),
          const SizedBox(height: AppSpace.xs),
          Row(
            children: [
              NSecondaryButton(
                key: const ValueKey('shape-reset'),
                label: S.shpReset,
                onPressed: _dirty ? () => _commit(_opened) : null,
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: NPrimaryButton(
                  key: const ValueKey('shape-apply'),
                  label: S.shpApply,
                  onPressed: _dirty ? _apply : null,
                ),
              ),
              IconButton(
                key: const ValueKey('shape-more'),
                tooltip: S.altreAzioni,
                icon: const Icon(Icons.more_vert_rounded),
                constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                onPressed: () async {
                  final m = await showMenuSheet<_More>(
                    context,
                    title: S.shpSaveAs,
                    rows: (sheet) => [
                      MenuRow(
                        key: const ValueKey('shape-save-named'),
                        icon: Icons.save_outlined,
                        title: S.shpSaveNamed,
                        onTap: () => Navigator.of(sheet).pop(_More.save),
                      ),
                      MenuRow(
                        key: const ValueKey('shape-share'),
                        icon: Icons.ios_share_rounded,
                        title: S.shpShare,
                        onTap: () => Navigator.of(sheet).pop(_More.share),
                      ),
                    ],
                  );
                  if (!context.mounted || m == null) return;
                  m == _More.save ? _saveNamed() : _share();
                },
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// Swaps red and blue: a second colour for a few cells of the home grid.
const ColorFilter _swapRedBlue = ColorFilter.matrix(<double>[
  0, 0, 1, 0, 0, //
  0, 1, 0, 0, 0, //
  1, 0, 0, 0, 0, //
  0, 0, 0, 1, 0,
]);

/// The app logo sample (assets/branding/preset_sample.png). A red disc stands
/// in when the asset cannot be loaded (host tests).
class _Logo extends StatelessWidget {
  const _Logo({this.filter});

  final ColorFilter? filter;

  @override
  Widget build(BuildContext context) {
    final img = Image.asset(
      'assets/branding/preset_sample.png',
      fit: BoxFit.contain,
      errorBuilder: (ctx, _, _) => Center(
        child: FractionallySizedBox(
          widthFactor: 0.6,
          heightFactor: 0.6,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: ctx.tokens.accentRed,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
    return filter == null
        ? img
        : ColorFiltered(colorFilter: filter!, child: img);
  }
}

/// Outline of a shape, drawn on top of the plate for comparison.
class _OutlinePainter extends CustomPainter {
  _OutlinePainter({required this.spec, required this.color});

  final PlateShapeSettings spec;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = clampShape(spec);
    final half = size.shortestSide * s.sizeRatio / 2;
    final path = shapeOutline(s, size.center(Offset.zero), half);
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = color.withValues(alpha: 0.6),
    );
  }

  @override
  bool shouldRepaint(covariant _OutlinePainter old) =>
      old.spec != spec || old.color != color;
}

/// One shape tile: the shape filled (and stroked) at 56 dp in a 72x88 cell,
/// a one-line label under it and a check when it is the current shape.
/// Every tile has the same height, so the labels line up.
class _TileView extends StatelessWidget {
  const _TileView({
    required this.id,
    required this.label,
    required this.spec,
    required this.on,
    required this.onTap,
  });

  final String id;
  final String label;
  final PlateShapeSettings spec;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final accent = Palette.selection;
    final ink = on ? accent : t.text2;
    return Semantics(
      button: true,
      selected: on,
      label: label,
      child: SizedBox(
        width: 72,
        height: 88,
        child: InkWell(
          key: ValueKey('shape-tile-$id'),
          borderRadius: BorderRadius.circular(AppRadius.md),
          onTap: onTap,
          child: Column(
            children: [
              SizedBox.square(
                dimension: 56,
                child: Stack(
                  children: [
                    CustomPaint(
                      key: ValueKey('shape-thumb-$id'),
                      size: const Size.square(56),
                      painter: _ThumbPainter(spec: spec, ink: ink),
                    ),
                    if (on)
                      Positioned(
                        right: 0,
                        top: 0,
                        child: Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: accent,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.check_rounded,
                            size: 11,
                            color: t.onOn,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              // one line, shrunk to fit instead of wrapping
              SizedBox(
                width: 72,
                height: 20,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: AppType.label,
                      color: on ? t.text : t.text2,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A shape thumbnail: the plate filled at 90% of the square, with a stroke.
class _ThumbPainter extends CustomPainter {
  _ThumbPainter({required this.spec, required this.ink});

  final PlateShapeSettings spec;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    final half = size.shortestSide * 0.45;
    final path = shapeOutline(clampShape(spec), size.center(Offset.zero), half);
    canvas.drawPath(path, Paint()..color = ink.withValues(alpha: 0.35));
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = ink,
    );
  }

  @override
  bool shouldRepaint(covariant _ThumbPainter old) =>
      old.spec != spec || old.ink != ink;
}

/// A slider with a plain label, a one-line helper, the value with its unit,
/// a reset icon and double-tap to reset.
class _FieldSlider extends StatelessWidget {
  const _FieldSlider({
    super.key,
    required this.label,
    required this.helper,
    required this.value,
    required this.defaultValue,
    required this.min,
    required this.max,
    required this.format,
    required this.onChanged,
    this.divisions,
    this.limited = false,
  });

  final String label;
  final String helper;
  final double value;
  final double defaultValue;
  final double min;
  final double max;
  final int? divisions;
  final String Function(double) format;
  final ValueChanged<double> onChanged;
  final bool limited;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final atDefault = value == defaultValue;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onDoubleTap: atDefault ? null : () => onChanged(defaultValue),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: AppType.bodyLarge,
                      fontWeight: FontWeight.w600,
                      color: t.text,
                    ),
                  ),
                ),
                Text(
                  format(value),
                  style: TextStyle(fontSize: AppType.body, color: t.text2),
                ),
                IconButton(
                  tooltip: S.ripristina,
                  constraints: const BoxConstraints(
                    minWidth: kTouchMin,
                    minHeight: kTouchMin,
                  ),
                  icon: const Icon(Icons.restart_alt_rounded, size: 20),
                  onPressed: atDefault ? null : () => onChanged(defaultValue),
                ),
              ],
            ),
          ),
          Text(
            helper,
            style: TextStyle(
              fontSize: AppType.label,
              color: limited ? t.warn : t.text2,
            ),
          ),
          Slider(
            activeColor: t.accentRed,
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}
