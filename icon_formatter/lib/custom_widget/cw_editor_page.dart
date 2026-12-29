import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../l10n/strings.dart';
import '../screens/pack/pb_controller.dart';
import '../screens/pack/pb_model.dart';
import '../services/platform_service.dart';
import '../widgets/color_picker.dart';
import '../widgets/common.dart';
import '../widgets/liquid_glass.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/n_components.dart';
import 'cw_editor_controller.dart';
import 'cw_model.dart';
import 'cw_ops.dart';
import 'cw_preview.dart';
import 'cw_store.dart';

/// Editor of one custom widget: the canvas at the widget's true aspect ratio,
/// the layer list, and the sheets for the properties of a layer and of the
/// whole widget. Drag moves a layer, the corner handle resizes it, a tap
/// selects. Every gesture or slider is one undo step.
class CwEditorPage extends StatefulWidget {
  const CwEditorPage({super.key, required this.store, required this.initial});

  final CwStore store;
  final CwWidget initial;

  @override
  State<CwEditorPage> createState() => _CwEditorPageState();
}

enum _Drag { none, move, resize }

/// Pixel radius around the corner handle that starts a resize.
const double _handleHit = 28;

double _clampTo(double v, double lo, double hi) => v < lo ? lo : (v > hi ? hi : v);

class _CwEditorPageState extends State<CwEditorPage> {
  late final CwEditorController c = CwEditorController(widget.initial);
  _Drag _drag = _Drag.none;

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  String _assetName(String prefix, String ext) =>
      '$prefix-${cwNewId('a')}.$ext';

  // ---- canvas gestures ----

  CwLayer? _hit(Offset p, Size s) {
    for (final l in c.widget.layers.reversed) {
      if (cwLayerRect(l, s).inflate(4).contains(p)) return l;
    }
    return null;
  }

  void _panStart(Offset p, Size s) {
    final sel = c.selected;
    if (sel != null && (p - cwLayerRect(sel, s).bottomRight).distance < _handleHit) {
      _drag = _Drag.resize;
    } else {
      final hit = _hit(p, s);
      c.select(hit?.id);
      _drag = hit == null ? _Drag.none : _Drag.move;
    }
    if (_drag != _Drag.none) c.update(c.widget);
  }

  void _panUpdate(Offset delta, Size s) {
    final sel = c.selected;
    if (_drag == _Drag.none || sel == null) return;
    final dx = delta.dx / s.width;
    final dy = delta.dy / s.height;
    final next = _drag == _Drag.move
        ? sel.copyWith(
            x: _clampTo(sel.x + dx, 0, 1 - sel.w),
            y: _clampTo(sel.y + dy, 0, 1 - sel.h),
          )
        : sel.copyWith(
            w: _clampTo(sel.w + dx, 0.05, 1 - sel.x),
            h: _clampTo(sel.h + dy, 0.05, 1 - sel.y),
          );
    c.update(cwReplaceLayer(c.widget, next));
  }

  void _panEnd() {
    if (_drag != _Drag.none) c.endEdit();
    _drag = _Drag.none;
  }

  // ---- layers ----

  void _addLayer(CwLayer layer) {
    if (c.widget.layers.length >= kCwMaxLayers) {
      showMsg(context, S.cwLimit);
      return;
    }
    c.apply(cwAddLayer(c.widget, layer));
    c.select(layer.id);
  }

  Future<void> _chooseLayer() async {
    final options = [
      (CwLayerKind.text, S.cwAddText, Icons.title_rounded),
      (CwLayerKind.shape, S.cwAddShape, Icons.interests_outlined),
      (CwLayerKind.image, S.cwAddImage, Icons.image_outlined),
      (CwLayerKind.icon, S.cwAddIcon, Icons.apps_rounded),
      (CwLayerKind.progress, S.cwAddBattery, Icons.battery_std_rounded),
    ];
    final kind = await showMenuSheet<CwLayerKind>(
      context,
      title: S.cwLayers,
      rows: (sheet) => [
        for (final (kind, label, icon) in options)
          MenuRow(
            title: label,
            icon: icon,
            onTap: () => Navigator.pop(sheet, kind),
          ),
      ],
    );
    if (kind != null && mounted) await _addKind(kind);
  }

  Future<void> _addKind(CwLayerKind kind) async {
    final t = context.tokens;
    final id = cwNewId('l');
    switch (kind) {
      case CwLayerKind.text:
        _addLayer(CwLayer(id: id, kind: kind, x: 0.15, y: 0.3, w: 0.7, h: 0.4, color: t.fg.toARGB32(), text: '{HH}:{mm}', size: 0.4));
      case CwLayerKind.shape:
        _addLayer(CwLayer(id: id, kind: kind, x: 0.2, y: 0.2, w: 0.6, h: 0.6, fill: t.control.toARGB32(), shape: CwShape.rounded));
      case CwLayerKind.progress:
        _addLayer(CwLayer(id: id, kind: kind, x: 0.2, y: 0.2, w: 0.6, h: 0.6, color: t.ok.toARGB32(), fill: t.control.toARGB32(), sw: 0.08));
      case CwLayerKind.image:
        await _pickImage();
      case CwLayerKind.icon:
        await _pickIcon();
    }
  }

  Future<void> _pickImage({String? layerId}) async {
    final r = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    final file = r?.files.single;
    final bytes = file?.bytes;
    if (file == null || bytes == null || !mounted) return;
    try {
      final name = _assetName('img', file.extension ?? 'png');
      await widget.store.writeAsset(c.widget.id, name, bytes);
      if (layerId == null) {
        final id = cwNewId('l');
        _addLayer(CwLayer(id: id, kind: CwLayerKind.image, x: 0.15, y: 0.15, w: 0.7, h: 0.7, asset: name));
      } else {
        final sel = c.selected;
        if (sel != null) c.apply(cwReplaceLayer(c.widget, sel.copyWith(asset: name)));
      }
    } catch (e) {
      if (mounted) showErr(context, e, S.cwImageBad);
    }
  }

  /// Picks an app of the current pack and stores its icon bytes as an asset.
  Future<void> _pickIcon({String? layerId}) async {
    final rows = [
      for (final r in PackBuilderController.I.rows)
        if (!r.excluded) r,
    ];
    if (rows.isEmpty) {
      showMsg(context, S.cwNoPackIcons);
      return;
    }
    final picked = await showAppSheet<PbRow>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _IconPickSheet(rows: rows),
    );
    if (picked == null || !mounted) return;
    final icon = picked.original;
    final bytes = icon.bytes ?? await _readPath(icon.path);
    if (bytes == null) return;
    final pkg = icon.package;
    final name = 'icon-${pkg.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_')}.png';
    await widget.store.writeAsset(c.widget.id, name, bytes);
    if (layerId == null) {
      _addLayer(CwLayer(id: cwNewId('l'), kind: CwLayerKind.icon, x: 0.2, y: 0.2, w: 0.6, h: 0.6, asset: name, pkg: pkg));
    } else {
      final sel = c.selected;
      if (sel != null) c.apply(cwReplaceLayer(c.widget, sel.copyWith(asset: name, pkg: pkg)));
    }
  }

  Future<Uint8List?> _readPath(String? path) async {
    if (path == null) return null;
    try {
      return await File(path).readAsBytes();
    } catch (_) {
      return null;
    }
  }

  void _moveSelected(String id, int delta) => c.apply(cwMoveLayer(c.widget, id, delta));

  // ---- save and pin ----

  Future<bool> _save() async {
    final w = c.widget;
    try {
      await widget.store.save(w);
      final assets = await widget.store.assetsOf(w);
      await PlatformService.cwSave(jsonEncode(w.toJson()), assets);
      c.markSaved();
      if (mounted) showMsg(context, S.cwSaved);
      return true;
    } catch (e) {
      if (mounted) showErr(context, e);
      return false;
    }
  }

  Future<void> _addToHome() async {
    if (c.dirty && !await _save()) return;
    try {
      final ok = await PlatformService.cwPin(c.widget.id);
      if (!ok && mounted) showMsg(context, S.cwAddHomeHow);
    } catch (e) {
      if (mounted) showErr(context, e);
    }
  }

  Future<void> _rename() async {
    final name = await askText(context, S.cwRename, initial: c.widget.name, hint: S.cwNameLabel);
    if (name == null || name.trim().isEmpty) return;
    c.apply(c.widget.copyWith(name: name.trim()));
  }

  // ---- sheets ----

  Future<void> _openLayerSheet() async {
    c.endEdit();
    await showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => ListenableBuilder(
        listenable: c,
        builder: (ctx, _) {
          final l = c.selected;
          if (l == null) return const SizedBox.shrink();
          return _LayerSheet(
            key: ValueKey(l.id),
            layer: l,
            onChanged: (next, {bool end = true}) {
              c.update(cwReplaceLayer(c.widget, next));
              if (end) c.endEdit();
            },
            onPickImage: () => _pickImage(layerId: l.id),
            onPickIcon: () => _pickIcon(layerId: l.id),
          );
        },
      ),
    );
    if (mounted) c.endEdit();
  }

  void _openWidgetSheet() {
    showAppSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => ListenableBuilder(
        listenable: c,
        builder: (ctx, _) => _WidgetSheet(widget: c.widget, onChanged: c.apply, onChangedLive: c.update, onEnd: c.endEdit),
      ),
    );
  }

  // ---- build ----

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !c.dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        final ok = await confirm(
          context,
          S.cwDiscard,
          S.cwDiscardBody,
          ok: S.cwLeave,
          destructive: true,
        );
        if (ok && mounted) nav.pop();
      },
      child: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final w = c.widget;
          return pageWithHeader(
            context,
            w.name.isEmpty ? S.cwNew : w.name,
            _body(context),
            subtitle: '${w.cols} × ${w.rows}',
            corner: IconAction(
              icon: Icons.add_to_home_screen_rounded,
              tooltip: S.cwAddHome,
              onPressed: _addToHome,
            ),
          );
        },
      ),
    );
  }

  Widget _body(BuildContext context) {
    final t = context.tokens;
    final sel = c.selected;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) => ListView(
        padding: EdgeInsets.fromLTRB(kPageGutter, AppSpace.lg, kPageGutter, dockPadding(context).bottom),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconAction(icon: Icons.undo_rounded, tooltip: S.cwUndo, onPressed: c.canUndo ? c.undo : null),
              IconAction(icon: Icons.redo_rounded, tooltip: S.cwRedo, onPressed: c.canRedo ? c.redo : null),
              IconAction(icon: Icons.edit_outlined, tooltip: S.cwRename, onPressed: _rename),
            ],
          ),
          _canvas(t),
          const SizedBox(height: AppSpace.md),
          NSectionHeader(
            S.cwLayers,
            restoreLabel: S.aggiungi,
            onRestore: _chooseLayer,
            restoreKey: const ValueKey('cw-add-layer'),
          ),
          const SizedBox(height: AppSpace.sm),
          if (c.widget.layers.isEmpty)
            Text(S.cwNoLayers, style: TextStyle(fontSize: AppType.body, color: t.text2))
          else
            NGroupedCard(
              children: [
                for (var i = c.widget.layers.length - 1; i >= 0; i--)
                  _layerRow(c.widget.layers[i], i),
              ],
            ),
          const SizedBox(height: AppSpace.md),
          if (sel != null && sel.kind == CwLayerKind.text) ...[
            NGroupedCard(
              padding: const EdgeInsets.all(AppSpace.md),
              children: [
                SliderRow(
                  key: const ValueKey('cw-selected-text-size'),
                  label: S.cwSizeLabel,
                  value: sel.size,
                  min: 0.05,
                  max: 1,
                  defaultValue: 0.3,
                  onChanged: (v) => c.update(
                    cwReplaceLayer(c.widget, sel.copyWith(size: v)),
                  ),
                  onChangeEnd: (_) => c.endEdit(),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.md),
          ],
          Row(
            children: [
              Expanded(
                child: NSecondaryButton(
                  label: S.cwProps,
                  icon: Icons.tune_rounded,
                  onPressed: sel == null ? null : _openLayerSheet,
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: NSecondaryButton(
                  label: S.cwBackground,
                  icon: Icons.dashboard_customize_outlined,
                  onPressed: _openWidgetSheet,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.xl),
          NPrimaryButton(label: S.cwSave, icon: Icons.check_rounded, onPressed: _save),
          const SizedBox(height: AppSpace.sm),
          Text(S.cwNamesNote, style: TextStyle(fontSize: AppType.label, color: t.text3)),
        ],
      ),
    );
  }

  Widget _canvas(AppTokens t) {
    final w = c.widget;
    final sel = c.selected;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: AspectRatio(
          aspectRatio: w.cols / w.rows,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: t.page,
              borderRadius: BorderRadius.circular(AppRadius.lg),
              border: Border.all(color: t.tertiary),
            ),
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.xs),
              child: LayoutBuilder(
                builder: (context, box) {
                  final size = Size(box.maxWidth, box.maxHeight);
                  return GestureDetector(
                    key: const ValueKey('cw-canvas'),
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) => c.select(_hit(d.localPosition, size)?.id),
                    onPanStart: (d) => _panStart(d.localPosition, size),
                    onPanUpdate: (d) => _panUpdate(d.delta, size),
                    onPanEnd: (_) => _panEnd(),
                    onPanCancel: _panEnd,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fill(
                          child: CwPreview(
                            widget: w,
                            assetFile: (n) => widget.store.assetFile(w.id, n),
                            selectedId: sel?.id,
                            selectionColor: t.fg,
                          ),
                        ),
                        if (sel != null)
                          Positioned(
                            left: cwLayerRect(sel, size).right - 12,
                            top: cwLayerRect(sel, size).bottom - 12,
                            width: 24,
                            height: 24,
                            child: DecoratedBox(
                              key: const ValueKey('cw-handle'),
                              decoration: BoxDecoration(
                                color: t.fg,
                                shape: BoxShape.circle,
                                border: Border.all(color: t.page, width: 2),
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
      ),
    );
  }

  Widget _layerRow(CwLayer l, int index) {
    final t = context.tokens;
    final sel = l.id == c.selectedId;
    final count = c.widget.layers.length;
    final label = switch (l.kind) {
      CwLayerKind.text => S.cwAddText,
      CwLayerKind.shape => S.cwAddShape,
      CwLayerKind.image => S.cwAddImage,
      CwLayerKind.icon => S.cwAddIcon,
      CwLayerKind.progress => S.cwAddBattery,
    };
    final detail = l.kind == CwLayerKind.text && l.text.isNotEmpty ? l.text : '';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.xs),
      child: Container(
        decoration: BoxDecoration(
          color: sel ? t.control : null,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        padding: const EdgeInsets.only(left: AppSpace.sm),
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.md),
                onTap: () => c.select(l.id),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
                  child: Text(
                    detail.isEmpty ? label : '$label · $detail',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: AppType.body, color: t.text),
                  ),
                ),
              ),
            ),
            IconAction(icon: Icons.arrow_upward_rounded, tooltip: S.cwMoveUp, onPressed: index < count - 1 ? () => _moveSelected(l.id, 1) : null),
            IconAction(icon: Icons.arrow_downward_rounded, tooltip: S.cwMoveDown, onPressed: index > 0 ? () => _moveSelected(l.id, -1) : null),
            IconAction(icon: Icons.copy_rounded, tooltip: S.cwDuplicate, onPressed: count < kCwMaxLayers ? () => c.apply(cwDuplicateLayer(c.widget, l.id)) : null),
            IconAction(icon: Icons.delete_outline_rounded, tooltip: S.cwDelete, onPressed: () => c.apply(cwRemoveLayer(c.widget, l.id))),
          ],
        ),
      ),
    );
  }
}

/// Picks one app of the pack. Shows the apps the pack has an icon for.
class _IconPickSheet extends StatelessWidget {
  const _IconPickSheet({required this.rows});

  final List<PbRow> rows;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(kPageGutter, AppSpace.sm, kPageGutter, dockPadding(context).bottom),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final r = rows[i];
        return InkWell(
          key: ValueKey('cw-pick-${r.original.package}'),
          onTap: () => Navigator.of(context).pop(r),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
            child: Row(
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: IconImage(bytes: r.original.bytes, path: r.original.path),
                ),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: Text(
                    r.original.label.isEmpty ? r.original.package : r.original.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: AppType.bodyLarge, color: t.text),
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

/// Properties of one layer. Changes go to [onChanged]; [end] marks the end of
/// a slider drag or a colour pick, so it is one undo step.
class _LayerSheet extends StatelessWidget {
  const _LayerSheet({
    super.key,
    required this.layer,
    required this.onChanged,
    required this.onPickImage,
    required this.onPickIcon,
  });

  final CwLayer layer;
  final void Function(CwLayer next, {bool end}) onChanged;
  final VoidCallback onPickImage;
  final VoidCallback onPickIcon;

  @override
  Widget build(BuildContext context) {
    final l = layer;
    final children = <Widget>[NSectionHeader(S.cwProps), const SizedBox(height: AppSpace.sm)];
    switch (l.kind) {
      case CwLayerKind.text:
        children.addAll([
          _TextField(layer: l, onChanged: onChanged),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.sm,
            children: [
              NSecondaryButton(label: S.cwInsertTime, onPressed: () => onChanged(l.copyWith(text: '${l.text}{HH}:{mm}'))),
              NSecondaryButton(label: S.cwInsertDate, onPressed: () => onChanged(l.copyWith(text: '${l.text}{ddd} {d} {MMM}'))),
              NSecondaryButton(label: S.cwInsertDay, onPressed: () => onChanged(l.copyWith(text: '${l.text}{dddd}'))),
              NSecondaryButton(label: S.cwAddBattery, onPressed: () => onChanged(l.copyWith(text: '${l.text}{bat}%'))),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          NSegmented<CwFont>(
            selected: l.font,
            onChanged: (v) => onChanged(l.copyWith(font: v)),
            segments: [
              NSegment(CwFont.doto, 'Doto'),
              NSegment(CwFont.sans, S.cwFontSans),
              NSegment(CwFont.serif, S.cwFontSerif),
              NSegment(CwFont.mono, S.cwFontMono),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          NSegmented<CwAlign>(
            selected: l.align,
            onChanged: (v) => onChanged(l.copyWith(align: v)),
            segments: [
              NSegment(CwAlign.start, S.cwAlignStart),
              NSegment(CwAlign.center, S.cwAlignCenter),
              NSegment(CwAlign.end, S.cwAlignEnd),
            ],
          ),
          _slider(context, S.cwSizeLabel, l.size, 0.05, 1, (v, end) => onChanged(l.copyWith(size: v), end: end), defaultValue: 0.3),
          _colour(context, S.cwColor, l.color, (v, end) => onChanged(l.copyWith(color: v), end: end)),
        ]);
      case CwLayerKind.shape:
        children.addAll([
          NSegmented<CwShape>(
            selected: l.shape,
            onChanged: (v) => onChanged(l.copyWith(shape: v)),
            segments: [
              NSegment(CwShape.rect, S.cwShapeRect),
              NSegment(CwShape.rounded, S.cwShapeRounded),
              NSegment(CwShape.circle, S.cwShapeCircle),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          if (l.shape == CwShape.rounded)
            _slider(context, S.cwCorner, l.corner, 0, 0.5, (v, end) => onChanged(l.copyWith(corner: v), end: end), defaultValue: 0.25),
          _colour(context, S.cwFill, l.fill, (v, end) => onChanged(l.copyWith(fill: v), end: end)),
          _colour(context, S.cwStroke, l.stroke, (v, end) => onChanged(l.copyWith(stroke: v), end: end)),
          _slider(context, S.cwStrokeWidth, l.sw, 0, 0.2, (v, end) => onChanged(l.copyWith(sw: v), end: end), defaultValue: 0.02),
        ]);
      case CwLayerKind.image:
        children.add(NSecondaryButton(label: S.cwChooseImage, icon: Icons.image_outlined, onPressed: onPickImage));
      case CwLayerKind.icon:
        children.add(NSecondaryButton(label: S.cwChooseApp, icon: Icons.apps_rounded, onPressed: onPickIcon));
      case CwLayerKind.progress:
        children.addAll([
          NSegmented<CwProgressStyle>(
            selected: l.prog,
            onChanged: (v) => onChanged(l.copyWith(prog: v)),
            segments: [
              NSegment(CwProgressStyle.arc, S.cwProgArc),
              NSegment(CwProgressStyle.bar, S.cwProgBar),
            ],
          ),
          const SizedBox(height: AppSpace.sm),
          _colour(context, S.cwColor, l.color, (v, end) => onChanged(l.copyWith(color: v), end: end)),
          _colour(context, S.cwFill, l.fill, (v, end) => onChanged(l.copyWith(fill: v), end: end)),
          _slider(context, S.cwStrokeWidth, l.sw, 0.01, 0.3, (v, end) => onChanged(l.copyWith(sw: v), end: end), defaultValue: 0.02),
        ]);
    }
    children.addAll([
      _slider(context, S.cwOpacity, l.op, 0, 1, (v, end) => onChanged(l.copyWith(op: v), end: end), defaultValue: 1),
      _slider(context, S.cwRotation, l.rot, -180, 180, (v, end) => onChanged(l.copyWith(rot: v), end: end), format: (v) => '${v.round()}°', defaultValue: 0),
    ]);
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(kPageGutter, AppSpace.sm, kPageGutter, dockPadding(context).bottom),
        children: children,
      ),
    );
  }

  Widget _slider(
    BuildContext context,
    String label,
    double value,
    double min,
    double max,
    void Function(double v, bool end) onChanged, {
    String Function(double)? format,
    double? defaultValue,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpace.sm),
    child: SliderRow(
      label: label,
      value: value,
      min: min,
      max: max,
      format: format,
      defaultValue: defaultValue,
      onChanged: (v) => onChanged(v, false),
      onChangeEnd: (v) => onChanged(v, true),
    ),
  );

  Widget _colour(BuildContext context, String label, int argb, void Function(int v, bool end) onChanged) =>
      Padding(
        padding: const EdgeInsets.only(bottom: AppSpace.sm),
        child: NSecondaryButton(
          label: label,
          icon: Icons.palette_outlined,
          onPressed: () async {
            final picked = await showColorPicker(
              context,
              initial: argb,
              title: label,
              onChanged: (v) {
                if (context.mounted) onChanged(v, false);
              },
            );
            if (context.mounted) onChanged(picked ?? argb, true);
          },
        ),
      );
}

/// The text of a text layer. Keeps its own controller so the cursor stays put.
class _TextField extends StatefulWidget {
  const _TextField({required this.layer, required this.onChanged});

  final CwLayer layer;
  final void Function(CwLayer next, {bool end}) onChanged;

  @override
  State<_TextField> createState() => _TextFieldState();
}

class _TextFieldState extends State<_TextField> {
  late final TextEditingController _text = TextEditingController(text: widget.layer.text);

  @override
  void didUpdateWidget(covariant _TextField old) {
    super.didUpdateWidget(old);
    if (_text.text != widget.layer.text) _text.text = widget.layer.text;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    decoration: InputDecoration(hintText: S.cwTextHint),
    onChanged: (v) => widget.onChanged(widget.layer.copyWith(text: v), end: false),
    onEditingComplete: () => widget.onChanged(widget.layer.copyWith(text: _text.text), end: true),
  );
}

/// Widget-level settings: the designed grid size, the background and the corner.
class _WidgetSheet extends StatelessWidget {
  const _WidgetSheet({
    required this.widget,
    required this.onChanged,
    required this.onChangedLive,
    required this.onEnd,
  });

  final CwWidget widget;
  final void Function(CwWidget next) onChanged;
  final void Function(CwWidget next) onChangedLive;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final transparent = (widget.background >> 24) == 0;
    return SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.fromLTRB(kPageGutter, AppSpace.sm, kPageGutter, dockPadding(context).bottom),
        children: [
          NSectionHeader(S.cwSizeLabel),
          const SizedBox(height: AppSpace.sm),
          NSegmented<int>(
            selected: kCwSizes.indexWhere((s) => s.$1 == widget.cols && s.$2 == widget.rows),
            onChanged: (i) => onChanged(widget.copyWith(cols: kCwSizes[i].$1, rows: kCwSizes[i].$2)),
            segments: [
              for (var i = 0; i < kCwSizes.length; i++)
                NSegment(i, '${kCwSizes[i].$1}×${kCwSizes[i].$2}'),
            ],
          ),
          const SizedBox(height: AppSpace.lg),
          NSectionHeader(S.cwBackground),
          const SizedBox(height: AppSpace.sm),
          NToggleTile(
            title: S.cwTransparent,
            value: transparent,
            onChanged: (v) => onChanged(widget.copyWith(background: v ? 0 : t.card.toARGB32())),
          ),
          if (!transparent)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.sm),
              child: NSecondaryButton(
                label: S.cwBackground,
                icon: Icons.palette_outlined,
                onPressed: () async {
                  await showColorPicker(
                    context,
                    initial: widget.background,
                    title: S.cwBackground,
                    onChanged: (v) => onChangedLive(widget.copyWith(
                      background: (widget.background & 0xFF000000) | (v & 0xFFFFFF),
                    )),
                  );
                  onEnd();
                },
              ),
            ),
          if (!transparent)
            SliderRow(
              label: S.cwOpacity,
              value: ((widget.background >> 24) & 255) / 255.0,
              defaultValue: 1.0,
              min: 1 / 255,
              max: 1,
              onChanged: (v) => onChangedLive(widget.copyWith(
                background: ((v * 255).round() << 24) | (widget.background & 0xFFFFFF),
              )),
              onChangeEnd: (_) => onEnd(),
            ),
          const SizedBox(height: AppSpace.sm),
          SliderRow(
            label: S.cwCorner,
            value: widget.radius,
            defaultValue: 0.2,
            min: 0,
            max: 0.5,
            onChanged: (v) => onChangedLive(widget.copyWith(radius: v)),
            onChangeEnd: (_) => onEnd(),
          ),
        ],
      ),
    );
  }
}
