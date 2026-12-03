import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../l10n/strings.dart';
import '../../src/rust/api/engine.dart' as rust;
import '../../widgets/common.dart';
import '../../widgets/n_components.dart';
import '../../app/design_tokens.dart';

/// What a stroke or tap does: re-run the automatic cut-out, erase, or restore.
enum CutMode { auto, erase, restore }

/// The editor's calls into the engine. The app uses [RustCutEditorApi]; widget
/// tests supply a fake, so they run without the native library.
abstract class CutEditorApi {
  Future<rust.EditOpen> open();
  Future<rust.EditFrame> stroke(
    BigInt id,
    List<double> points,
    double radius,
    bool restore,
  );
  Future<rust.EditFrame> flood(BigInt id, double x, double y, double tolerance);
  Future<rust.EditFrame> auto(BigInt id, double tolerance);
  Future<rust.EditFrame> feather(BigInt id, double feather);
  Future<rust.EditFrame> undo(BigInt id);
  Future<rust.EditFrame> redo(BigInt id);
  Future<rust.EditFrame> reset(BigInt id);
  Future<void> commit(BigInt id);
  Future<void> close(BigInt id);
}

/// [CutEditorApi] over the Rust session calls for one source image.
class RustCutEditorApi implements CutEditorApi {
  RustCutEditorApi({required this.path, required this.settings});

  final String path;
  final rust.ProcessSettings settings;

  @override
  Future<rust.EditOpen> open() => rust.editOpen(path: path, settings: settings);

  @override
  Future<rust.EditFrame> stroke(
    BigInt id,
    List<double> points,
    double radius,
    bool restore,
  ) =>
      rust.editStroke(id: id, points: points, radius: radius, restore: restore);

  @override
  Future<rust.EditFrame> flood(
    BigInt id,
    double x,
    double y,
    double tolerance,
  ) => rust.editFlood(id: id, x: x, y: y, tolerance: tolerance);

  @override
  Future<rust.EditFrame> auto(BigInt id, double tolerance) =>
      rust.editAuto(id: id, tolerance: tolerance);

  @override
  Future<rust.EditFrame> feather(BigInt id, double feather) =>
      rust.editFeather(id: id, feather: feather);

  @override
  Future<rust.EditFrame> undo(BigInt id) => rust.editUndo(id: id);

  @override
  Future<rust.EditFrame> redo(BigInt id) => rust.editRedo(id: id);

  @override
  Future<rust.EditFrame> reset(BigInt id) => rust.editReset(id: id);

  @override
  Future<void> commit(BigInt id) => rust.editCommit(id: id);

  @override
  Future<void> close(BigInt id) => rust.editClose(id: id);
}

/// Cut-out editor: a zoomable canvas over a checkerboard, a Before/After
/// switch, the three modes and the undo history. Every change is saved as a
/// mask beside the cut-out cache, then [onCommitted] tells the page to render again.
class CutEditor extends StatefulWidget {
  const CutEditor({
    super.key,
    required this.api,
    required this.initialTolerance,
    this.initialFeather = 0,
    this.onCommitted,
    this.onStyle,
    this.onDrawing,
  });

  final CutEditorApi api;
  final double initialTolerance;
  final double initialFeather;

  /// After each saved change: the page renders the icon again.
  final VoidCallback? onCommitted;

  /// Tolerance and feather after a change, for "Copy style".
  final void Function(double tolerance, double feather)? onStyle;

  /// True while Erase or Restore is selected: the page must not scroll then, or a vertical stroke scrolls it instead.
  final ValueChanged<bool>? onDrawing;

  @override
  State<CutEditor> createState() => _CutEditorState();
}

const double _kCanvasHeight = 320;
const double _kBrushMin = 0.01;
const double _kBrushMax = 0.15;

class _CutEditorState extends State<CutEditor> {
  rust.EditOpen? _open;
  rust.EditFrame? _frame;
  Uint8List? _source;
  Object? _error;
  CutMode _mode = CutMode.auto;
  bool _original = false;
  double _brush = 0.05;
  late double _tolerance = widget.initialTolerance;
  late double _feather = widget.initialFeather;

  /// Stroke being drawn, in 0..1 of the glyph box (null when no stroke).
  List<Offset>? _stroke;

  /// Engine calls run one after the other, in the order the user made them.
  Future<void> _chain = Future<void>.value();
  int _pending = 0;
  bool _featherQueued = false;
  bool _disposed = false;

  /// Zoom and pan of the canvas. Brushing turns the viewer's own gestures off
  /// (its scale recogniser takes the drag), so zoom then uses the buttons.
  final TransformationController _view = TransformationController();

  @override
  void initState() {
    super.initState();
    _chain = _load();
  }

  @override
  void dispose() {
    _disposed = true;
    _view.dispose();
    final api = widget.api;
    final id = _open?.id;
    _chain
        .then((_) {
          if (id != null) return api.close(id);
        })
        .catchError((Object _) {});
    super.dispose();
  }

  Future<void> _load() async {
    _pending++;
    try {
      final o = await widget.api.open();
      if (_disposed) {
        await widget.api.close(o.id);
        return;
      }
      _open = o;
      _source = o.sourcePng;
      _tolerance = widget.initialTolerance;
      _feather = o.feather;
      if (mounted) setState(() => _frame = o.frame);
      // a pasted feather differs from the saved edit: apply it
      if (widget.initialFeather != o.feather)
        _setFeather(widget.initialFeather);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      _pending--;
    }
  }

  /// Queues an engine call behind the previous ones.
  Future<void> _run(Future<void> Function(rust.EditOpen o) op) {
    _pending++;
    final next = _chain.then((_) async {
      final o = _open;
      if (_disposed || o == null) return;
      try {
        await op(o);
      } catch (e) {
        if (mounted) setState(() => _error = e);
      }
    });
    _chain = next.whenComplete(() => _pending--);
    return _chain;
  }

  Future<void> _show(rust.EditFrame f) async {
    if (mounted) {
      setState(() {
        _frame = f;
        _error = null;
      });
    }
    await widget.api.commit(_open!.id);
    widget.onCommitted?.call();
    widget.onStyle?.call(_tolerance, _feather);
  }

  void _stroked(List<Offset> pts, bool restore) {
    final flat = [
      for (final p in pts) ...[p.dx, p.dy],
    ];
    _run(
      (o) async => _show(await widget.api.stroke(o.id, flat, _brush, restore)),
    );
  }

  void _tapped(Offset p) {
    final x = p.dx;
    final y = p.dy;
    _run((o) async => _show(await widget.api.flood(o.id, x, y, _tolerance)));
  }

  void _runAuto() {
    final t = _tolerance;
    _run((o) async => _show(await widget.api.auto(o.id, t)));
  }

  void _setFeather(double v) {
    setState(() => _feather = v);
    // one queued call reads the latest value, so dragging does not pile up calls
    if (_featherQueued) return;
    _featherQueued = true;
    _run((o) async {
      _featherQueued = false;
      await _show(await widget.api.feather(o.id, _feather));
    });
  }

  void _history(bool undo) {
    _run(
      (o) async =>
          _show(await (undo ? widget.api.undo(o.id) : widget.api.redo(o.id))),
    );
  }

  void _resetAll() {
    _run((o) async {
      _feather = 0;
      await _show(await widget.api.reset(o.id));
    });
  }

  String _modeHint() => switch (_mode) {
    CutMode.auto => S.cutHintAuto,
    CutMode.erase => S.cutHintErase,
    CutMode.restore => S.cutHintRestore,
  };

  @override
  Widget build(BuildContext context) {
    final f = _frame;
    final busy = _pending > 0 && f != null;
    if (_error != null && f == null) {
      return Text(
        S.errore(_error!),
        style: TextStyle(color: Palette.danger, fontSize: AppType.label),
      );
    }
    if (f == null) {
      return const SizedBox(
        height: _kCanvasHeight,
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final drawing = _mode != CutMode.auto;
    final noEngine = _pending > 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // section title with the one reset action on the right; disabled until an edit exists
        NSectionHeader(
          S.ux1a2Ritaglio,
          restoreLabel: S.cutReset,
          restoreKey: const ValueKey('cut-reset'),
          onRestore: f.edited && !noEngine ? _resetAll : null,
        ),
        const SizedBox(height: AppSpace.xs),
        NSegmented<CutMode>(
          key: const ValueKey('cut-mode'),
          segments: [
            NSegment(CutMode.auto, S.cutModeAuto),
            NSegment(CutMode.erase, S.cutModeErase),
            NSegment(CutMode.restore, S.cutModeRestore),
          ],
          selected: _mode,
          onChanged: (m) {
            setState(() {
              _mode = m;
              _stroke = null;
            });
            widget.onDrawing?.call(m != CutMode.auto);
          },
        ),
        const SizedBox(height: AppSpace.xs),
        Text(
          _modeHint(),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: AppType.label, color: Palette.text2),
        ),
        const SizedBox(height: AppSpace.sm),
        // fixed toolbar above the canvas: Before/After and history, in every mode
        Row(
          children: [
            Expanded(
              child: NSegmented<bool>(
                key: const ValueKey('cut-before-after'),
                segments: [
                  NSegment(true, S.cutOriginal),
                  NSegment(false, S.cutResult),
                ],
                selected: _original,
                onChanged: (v) => setState(() => _original = v),
              ),
            ),
            IconButton(
              key: const ValueKey('cut-undo'),
              tooltip: S.cutUndo,
              icon: const Icon(Icons.undo_rounded),
              onPressed: f.canUndo && !noEngine ? () => _history(true) : null,
            ),
            IconButton(
              key: const ValueKey('cut-redo'),
              tooltip: S.cutRedo,
              icon: const Icon(Icons.redo_rounded),
              onPressed: f.canRedo && !noEngine ? () => _history(false) : null,
            ),
          ],
        ),
        const SizedBox(height: AppSpace.xs),
        LayoutBuilder(
          builder: (context, box) {
            _viewport = Size(box.maxWidth, _kCanvasHeight);
            return _canvas(f, drawing: drawing);
          },
        ),
        if (busy || noEngine)
          const Padding(
            padding: EdgeInsets.only(top: AppSpace.xxs),
            child: LinearProgressIndicator(minHeight: 2),
          ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.xs),
            child: Text(
              S.errore(_error!),
              style: TextStyle(color: Palette.danger, fontSize: AppType.label),
            ),
          ),
        const SizedBox(height: AppSpace.xs),
        if (_mode == CutMode.auto)
          SliderRow(
            label: S.cutTolerance,
            value: _tolerance,
            min: 0.02,
            max: 0.35,
            format: _percentLike,
            onChanged: (v) => setState(() => _tolerance = v),
            onChangeEnd: (_) => _runAuto(),
          ),
        if (_mode == CutMode.erase)
          SliderRow(
            label: S.cutTolerance,
            value: _tolerance,
            min: 0.02,
            max: 0.35,
            format: _percentLike,
            onChanged: (v) => setState(() => _tolerance = v),
            onChangeEnd: (v) => widget.onStyle?.call(v, _feather),
          ),
        if (drawing)
          SliderRow(
            label: S.cutBrush,
            value: _brush,
            min: _kBrushMin,
            max: _kBrushMax,
            format: _percentLike,
            onChanged: (v) => setState(() => _brush = v),
          ),
        SliderRow(
          label: S.cutFeather,
          value: _feather,
          min: 0,
          max: 1,
          format: _percentLike,
          onChanged: _setFeather,
        ),
      ],
    );
  }

  /// Zoom in, zoom out and fit, stacked over the canvas' bottom-right corner.
  Widget _zoomOverlay() {
    Widget button(Key key, String tip, IconData icon, VoidCallback onTap) =>
        IconButton(
          key: key,
          tooltip: tip,
          icon: Icon(icon, size: 20),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(
            width: kTouchMin,
            height: kTouchMin,
          ),
          onPressed: onTap,
        );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: context.tokens.control.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          button(
            const ValueKey('cut-zoom-in'),
            S.cutZoomIn,
            Icons.zoom_in_rounded,
            () => _zoom(1.25),
          ),
          button(
            const ValueKey('cut-zoom-out'),
            S.cutZoomOut,
            Icons.zoom_out_rounded,
            () => _zoom(0.8),
          ),
          button(
            const ValueKey('cut-zoom-reset'),
            S.cutZoomReset,
            Icons.fit_screen_rounded,
            () => _view.value = Matrix4.identity(),
          ),
        ],
      ),
    );
  }

  static String _percentLike(double v) => '${(v * 100).round()}%';

  /// Zooms about the centre of the canvas, between 1x and 8x.
  void _zoom(double factor) {
    final current = _view.value.getMaxScaleOnAxis();
    final target = (current * factor).clamp(1.0, 8.0);
    if (target == current) return;
    final f = target / current;
    final cx = _viewport.width / 2;
    final cy = _viewport.height / 2;
    _view.value =
        (Matrix4.identity()
          ..translateByDouble(cx, cy, 0, 1)
          ..scaleByDouble(f, f, 1, 1)
          ..translateByDouble(-cx, -cy, 0, 1)) *
        _view.value;
  }

  /// Size of the canvas viewport after the last layout: zoom keeps its centre fixed.
  Size _viewport = const Size(320, _kCanvasHeight);

  Widget _canvas(rust.EditFrame f, {required bool drawing}) {
    final shown = _original ? _source : f.png;
    final aspect = f.width / f.height;
    return Semantics(
      label: S.cutCanvasLabel,
      child: SizedBox(
        key: const ValueKey('cut-view'),
        height: _kCanvasHeight,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(painter: _CheckerPainter()),
              InteractiveViewer(
                transformationController: _view,
                // brushing needs the drag: only the automatic mode pans and pinches
                panEnabled: !drawing,
                scaleEnabled: !drawing,
                minScale: 1,
                maxScale: 8,
                child: Center(
                  child: AspectRatio(
                    aspectRatio: aspect.isFinite && aspect > 0 ? aspect : 1,
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final size = box.biggest;
                        Widget image = shown == null
                            ? const SizedBox.shrink()
                            : Image.memory(
                                shown,
                                gaplessPlayback: true,
                                fit: BoxFit.fill,
                              );
                        if (!drawing || _original) return image;
                        return GestureDetector(
                          key: const ValueKey('cut-canvas'),
                          behavior: HitTestBehavior.opaque,
                          // the stroke starts where the finger went down, not where the drag was accepted
                          onPanDown: (d) => setState(
                            () => _stroke = [_norm(d.localPosition, size)],
                          ),
                          onPanUpdate: (d) {
                            final s = _stroke;
                            if (s == null) return;
                            setState(
                              () => _stroke = [
                                ...s,
                                _norm(d.localPosition, size),
                              ],
                            );
                          },
                          onPanEnd: (_) {
                            final s = _stroke;
                            setState(() => _stroke = null);
                            if (s != null && s.isNotEmpty)
                              _stroked(s, _mode == CutMode.restore);
                          },
                          onPanCancel: () => setState(() => _stroke = null),
                          onTapUp: _mode == CutMode.erase
                              ? (d) {
                                  setState(() => _stroke = null);
                                  _tapped(_norm(d.localPosition, size));
                                }
                              : null,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              image,
                              if (_stroke != null)
                                IgnorePointer(
                                  child: CustomPaint(
                                    painter: _BrushPainter(
                                      points: [
                                        for (final p in _stroke!)
                                          Offset(
                                            p.dx * size.width,
                                            p.dy * size.height,
                                          ),
                                      ],
                                      radius: _brush * size.longestSide,
                                      color: _mode == CutMode.restore
                                          ? Palette.selection
                                          : Palette.danger,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
              Positioned(
                right: AppSpace.sm,
                bottom: AppSpace.sm,
                child: _zoomOverlay(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Offset _norm(Offset local, Size size) => Offset(
    size.width > 0 ? (local.dx / size.width).clamp(0.0, 1.0) : 0,
    size.height > 0 ? (local.dy / size.height).clamp(0.0, 1.0) : 0,
  );
}

class _CheckerPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    const cell = 12.0;
    final a = Paint()..color = Palette.checkA;
    final b = Paint()..color = Palette.checkB;
    canvas.drawRect(Offset.zero & size, b);
    for (var y = 0.0, row = 0; y < size.height; y += cell, row++) {
      for (var x = (row.isEven ? 0.0 : cell); x < size.width; x += cell * 2) {
        canvas.drawRect(Rect.fromLTWH(x, y, cell, cell), a);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// The brush circles of the stroke being drawn (preview only; the engine
/// applies the stroke on release).
class _BrushPainter extends CustomPainter {
  _BrushPainter({
    required this.points,
    required this.radius,
    required this.color,
  });

  final List<Offset> points;
  final double radius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()..color = color.withValues(alpha: 0.28);
    final edge = Paint()
      ..color = color.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (final p in points) {
      canvas.drawCircle(p, radius, fill);
      canvas.drawCircle(p, radius, edge);
    }
  }

  @override
  bool shouldRepaint(covariant _BrushPainter old) =>
      old.points != points || old.radius != radius || old.color != color;
}

/// Dedicated full-screen page for manual cut-out (Auto / Erase / Restore).
class CutEditorPage extends StatelessWidget {
  const CutEditorPage({
    super.key,
    required this.api,
    required this.initialTolerance,
    this.initialFeather = 0,
    this.onCommitted,
    this.onStyle,
  });

  final CutEditorApi api;
  final double initialTolerance;
  final double initialFeather;
  final VoidCallback? onCommitted;
  final void Function(double tolerance, double feather)? onStyle;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Backdrop(
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  padding: dockPadding(context),
                  children: [
                    LargeHeader(
                      S.cutManualBtn,
                      onBack: () => Navigator.pop(context),
                    ),
                    const SizedBox(height: AppSpace.md),
                    CutEditor(
                      api: api,
                      initialTolerance: initialTolerance,
                      initialFeather: initialFeather,
                      onCommitted: onCommitted,
                      onStyle: onStyle,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.lg,
                  AppSpace.sm,
                  AppSpace.lg,
                  AppSpace.lg,
                ),
                child: NPrimaryButton(
                  key: const ValueKey('cut-done'),
                  icon: Icons.check_rounded,
                  label: S.ux3uDone,
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
