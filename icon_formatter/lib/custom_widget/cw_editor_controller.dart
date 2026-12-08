import 'package:flutter/foundation.dart';

import 'cw_model.dart';

/// Editor state of one widget: the widget being edited, the selected layer,
/// and a snapshot undo/redo stack.
///
/// A drag or a slider is one history step: call [update] while it moves and
/// [endEdit] when it ends. A discrete change calls [apply] once.
class CwEditorController extends ChangeNotifier {
  CwEditorController(CwWidget initial) : _w = initial, _saved = initial;

  static const int maxHistory = 100;

  CwWidget _w;
  CwWidget _saved;
  String? selectedId;
  CwWidget? _gestureBase;
  final List<CwWidget> _undo = [];
  final List<CwWidget> _redo = [];

  CwWidget get widget => _w;
  bool get canUndo => _undo.isNotEmpty;
  bool get canRedo => _redo.isNotEmpty;

  /// True when the widget differs from the last saved state.
  bool get dirty => _w != _saved;

  CwLayer? get selected {
    for (final l in _w.layers) {
      if (l.id == selectedId) return l;
    }
    return null;
  }

  /// Marks the current state as saved (after the store wrote it).
  void markSaved() {
    _saved = _w;
  }

  /// Replaces the widget without recording history. Starts a gesture on the
  /// first call, so [endEdit] knows what to undo to.
  void update(CwWidget next) {
    _gestureBase ??= _w;
    _w = next;
    notifyListeners();
  }

  /// Ends a gesture: if the widget changed, the state before it is one undo step.
  void endEdit() {
    final base = _gestureBase;
    _gestureBase = null;
    if (base == null || base == _w) return;
    _undo.add(base);
    if (_undo.length > maxHistory) _undo.removeAt(0);
    _redo.clear();
    notifyListeners();
  }

  /// One discrete change, recorded as one step.
  void apply(CwWidget next) {
    endEdit();
    update(next);
    endEdit();
  }

  void undo() {
    endEdit();
    if (_undo.isEmpty) return;
    _redo.add(_w);
    _w = _undo.removeLast();
    _dropStaleSelection();
    notifyListeners();
  }

  void redo() {
    endEdit();
    if (_redo.isEmpty) return;
    _undo.add(_w);
    _w = _redo.removeLast();
    _dropStaleSelection();
    notifyListeners();
  }

  void select(String? id) {
    if (selectedId == id) return;
    endEdit();
    selectedId = id;
    notifyListeners();
  }

  void _dropStaleSelection() {
    if (selected == null) selectedId = null;
  }
}
