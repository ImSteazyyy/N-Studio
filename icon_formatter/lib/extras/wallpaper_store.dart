import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app/design_tokens.dart';
import '../app/storage.dart';
import '../widgets/hex_color.dart';
import 'wallpaper_painters.dart';

/// A style the user saved under a name, kept in `wallpaper_styles.json`.
@immutable
class SavedWallStyle {
  const SavedWallStyle({
    required this.id,
    required this.name,
    required this.spec,
  });

  final String id;
  final String name;
  final WallSpec spec;

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'spec': spec.toJson(),
  };

  static SavedWallStyle? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    final name = j['name'];
    final spec = j['spec'];
    if (id is! String || name is! String || spec is! Map) return null;
    return SavedWallStyle(
      id: id,
      name: name,
      spec: WallSpec.fromJson(spec.cast<String, Object?>()),
    );
  }
}

/// A starting style shipped with the app. Its name is looked up by [id] in the
/// strings, so it follows the language.
class WallBuiltin {
  const WallBuiltin(this.id, this.spec);

  final String id;
  final WallSpec spec;
}

const kWallBuiltins = <WallBuiltin>[
  WallBuiltin(
    'nothing',
    WallSpec(
      primary: kNothingBlack,
      secondary: kNothingRed,
      style: WallStyle.linear,
      grain: 0.06,
    ),
  ),
  WallBuiltin(
    'frost',
    WallSpec(
      primary: kNothingCharcoal,
      secondary: kNothingGreyDark,
      tertiary: kNothingWhite,
      style: WallStyle.glass,
      blur: 0.6,
      opacity: 0.8,
      seed: 4,
    ),
  ),
  WallBuiltin(
    'aurora',
    WallSpec(
      primary: kNothingBlack,
      secondary: kNothingRed,
      tertiary: kNothingGreyDark,
      style: WallStyle.aurora,
      blur: 0.7,
      seed: 3,
    ),
  ),
  WallBuiltin(
    'mono',
    WallSpec(
      primary: kNothingCharcoal,
      secondary: kNothingWhite,
      style: WallStyle.solid,
      grain: 0.35,
    ),
  ),
  WallBuiltin(
    'dots',
    WallSpec(
      primary: kNothingBlack,
      secondary: kNothingRed,
      style: WallStyle.dots,
    ),
  ),
  WallBuiltin(
    'blend',
    WallSpec(
      primary: kNothingRed,
      secondary: kNothingCharcoal,
      style: WallStyle.linear,
      angleDeg: 45,
    ),
  ),
  WallBuiltin(
    'topo',
    WallSpec(
      primary: kNothingBlack,
      secondary: kNothingGreyDark,
      tertiary: kNothingRed,
      style: WallStyle.topo,
      scale: 1.1,
      seed: 12,
    ),
  ),
  WallBuiltin(
    'fluted',
    WallSpec(
      primary: kNothingBlack,
      secondary: kNothingRed,
      tertiary: kNothingCharcoal,
      style: WallStyle.fluted,
      angleDeg: 90,
      blur: 0.65,
      seed: 8,
    ),
  ),
  WallBuiltin(
    'matrix',
    WallSpec(
      primary: kNothingBlack,
      secondary: kNothingWhite,
      tertiary: kNothingRed,
      style: WallStyle.matrix,
      scale: 1.0,
      seed: 5,
    ),
  ),
  WallBuiltin(
    'mesh',
    WallSpec(
      primary: kNothingCharcoal,
      secondary: kNothingRed,
      tertiary: kNothingGreyDark,
      style: WallStyle.mesh,
      blur: 0.7,
      opacity: 0.9,
      seed: 17,
    ),
  ),
];

/// The user's saved styles and recent colours, in one versioned JSON file.
/// Writes are atomic (temp file, then rename). A file that cannot be read is
/// copied aside first, so a bad file is never lost by the next save.
class WallStyleStore extends ChangeNotifier {
  WallStyleStore({this.file});

  /// Null: nothing is written (tests, or before the app folders exist).
  final File? file;

  static const maxNameLength = 40;
  static const _maxRecent = 10;

  final List<SavedWallStyle> _styles = [];
  final List<Color> _recent = [];
  bool _loaded = false;

  List<SavedWallStyle> get styles => List.unmodifiable(_styles);
  List<Color> get recent => List.unmodifiable(_recent);

  static WallStyleStore? _shared;

  /// The app's store, in the app folder once [AppPaths] is ready.
  static WallStyleStore get I => _shared ??= WallStyleStore(
    file: AppPaths.ready
        ? File(p.join(AppPaths.I.root.path, 'wallpaper_styles.json'))
        : null,
  );

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final f = file;
    if (f == null || !await f.exists()) return;
    try {
      final j = jsonDecode(await f.readAsString());
      if (j is! Map || j['version'] != 1) {
        throw const FormatException('unknown version');
      }
      for (final s in (j['styles'] as List?) ?? const []) {
        final v = SavedWallStyle.fromJson(s);
        if (v != null) _styles.add(v);
      }
      for (final c in (j['recent'] as List?) ?? const []) {
        final v = c is String ? parseHexColor(c) : null;
        if (v != null) _recent.add(v);
      }
    } catch (_) {
      // keep the unreadable file as a copy, then start empty
      try {
        await f.copy('${f.path}.unreadable');
      } catch (_) {}
      _styles.clear();
      _recent.clear();
    }
    notifyListeners();
  }

  /// Saves a style and returns it. Null name or too long name: the caller checks first.
  Future<(SavedWallStyle, bool)> saveAs(String name, WallSpec spec) async {
    final s = SavedWallStyle(
      id: DateTime.now().microsecondsSinceEpoch.toRadixString(36),
      name: name.trim(),
      spec: spec,
    );
    _styles.add(s);
    notifyListeners();
    return (s, await _persist());
  }

  Future<bool> rename(String id, String name) {
    final i = _styles.indexWhere((s) => s.id == id);
    if (i < 0) return Future.value(true);
    _styles[i] = SavedWallStyle(
      id: id,
      name: name.trim(),
      spec: _styles[i].spec,
    );
    notifyListeners();
    return _persist();
  }

  Future<bool> remove(String id) {
    _styles.removeWhere((s) => s.id == id);
    notifyListeners();
    return _persist();
  }

  /// Puts [c] first in the recent colours (no duplicates, at most 10).
  Future<bool> addRecent(Color c) {
    final opaque = c.withValues(alpha: 1);
    _recent.remove(opaque);
    _recent.insert(0, opaque);
    if (_recent.length > _maxRecent) {
      _recent.removeRange(_maxRecent, _recent.length);
    }
    notifyListeners();
    return _persist();
  }

  /// False when the file could not be written; the change stays in memory for this run.
  Future<bool> _persist() async {
    final f = file;
    if (f == null) return true;
    try {
      final body = jsonEncode({
        'version': 1,
        'styles': [for (final s in _styles) s.toJson()],
        'recent': [for (final c in _recent) hexOfColor(c)],
      });
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(body, flush: true);
      await tmp.rename(f.path);
      return true;
    } catch (_) {
      return false;
    }
  }
}
