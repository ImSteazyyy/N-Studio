import 'cw_model.dart';

/// Pure edits of a widget's layer list. Each returns a new widget; the editor
/// passes the result to CwEditorController.apply.

int _seq = 0;

/// A new layer id, unique within the session (the timestamp is enough for
/// the phone; the counter covers two layers made in the same microsecond).
String cwNewId(String prefix) =>
    '$prefix${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}${(_seq++).toRadixString(36)}';

/// Adds [layer] on top of the stack. Returns [w] unchanged at the layer limit.
CwWidget cwAddLayer(CwWidget w, CwLayer layer) =>
    w.layers.length >= kCwMaxLayers
    ? w
    : w.copyWith(layers: [...w.layers, layer]);

CwWidget cwRemoveLayer(CwWidget w, String id) =>
    w.copyWith(layers: [for (final l in w.layers) if (l.id != id) l]);

/// A copy of layer [id] just above it, offset a little so it can be seen.
CwWidget cwDuplicateLayer(CwWidget w, String id) {
  final i = w.layers.indexWhere((l) => l.id == id);
  if (i < 0 || w.layers.length >= kCwMaxLayers) return w;
  final src = w.layers[i];
  final copy = src.copyWith(id: cwNewId('l'), x: _clamp01(src.x + 0.04), y: _clamp01(src.y + 0.04));
  return w.copyWith(layers: [...w.layers]..insert(i + 1, copy));
}

/// Moves layer [id] one step in the stack: [delta] -1 goes down (drawn
/// first), +1 goes up (drawn last). Out of range returns [w] unchanged.
CwWidget cwMoveLayer(CwWidget w, String id, int delta) {
  final i = w.layers.indexWhere((l) => l.id == id);
  final j = i + delta;
  if (i < 0 || j < 0 || j >= w.layers.length) return w;
  final list = [...w.layers];
  final l = list.removeAt(i);
  list.insert(j, l);
  return w.copyWith(layers: list);
}

/// Replaces layer [id] with [next] (same id), keeping its place in the stack.
CwWidget cwReplaceLayer(CwWidget w, CwLayer next) => w.copyWith(
  layers: [for (final l in w.layers) if (l.id == next.id) next else l],
);

double _clamp01(double v) => v < 0 ? 0 : (v > 1 ? 1 : v);
