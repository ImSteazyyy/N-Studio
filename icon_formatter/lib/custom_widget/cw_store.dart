import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cw_model.dart';

/// Saved custom widgets on the phone. Each widget is one JSON file
/// (`<id>.json`) and one folder (`<id>/`) with its image and icon files.
/// The folder is the only place assets are read from, so a widget can be
/// copied to the launcher side by its id alone.
class CwStore {
  CwStore(this.dir);

  final Directory dir;

  File _json(String id) => File('${dir.path}${Platform.pathSeparator}$id.json');

  /// The folder that holds the assets of widget [id].
  Directory assetDir(String id) =>
      Directory('${dir.path}${Platform.pathSeparator}$id');

  /// File of one asset, or null when the layer has no asset name.
  File? assetFile(String id, String name) =>
      name.isEmpty ? null : File('${assetDir(id).path}${Platform.pathSeparator}$name');

  /// All saved widgets, oldest first. A file that does not parse is skipped.
  Future<List<CwWidget>> list() async {
    if (!await dir.exists()) return [];
    final out = <(DateTime, CwWidget)>[];
    await for (final f in dir.list()) {
      if (f is! File || !f.path.endsWith('.json')) continue;
      try {
        final w = CwWidget.fromJson(
          jsonDecode(await f.readAsString()) as Map<String, Object?>,
        );
        out.add((await f.lastModified(), w));
      } on Object {
        continue;
      }
    }
    out.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final e in out) e.$2];
  }

  /// Writes one asset file of widget [id] (an image or an icon, picked now).
  Future<void> writeAsset(String id, String name, Uint8List bytes) async {
    await assetDir(id).create(recursive: true);
    await File('${assetDir(id).path}${Platform.pathSeparator}$name').writeAsBytes(bytes);
  }

  /// The bytes of every asset the widget uses, by file name: what native needs.
  Future<Map<String, Uint8List>> assetsOf(CwWidget w) async {
    final out = <String, Uint8List>{};
    for (final l in w.layers) {
      final f = assetFile(w.id, l.asset);
      if (f != null && await f.exists()) out[l.asset] = await f.readAsBytes();
    }
    return out;
  }

  /// Writes the widget JSON and removes asset files that no layer uses.
  Future<void> save(CwWidget w) async {
    await dir.create(recursive: true);
    final used = {for (final l in w.layers) if (l.asset.isNotEmpty) l.asset};
    final folder = assetDir(w.id);
    if (await folder.exists()) {
      await for (final f in folder.list()) {
        if (f is File && !used.contains(f.uri.pathSegments.last)) await f.delete();
      }
    }
    await _json(w.id).writeAsString(jsonEncode(w.toJson()));
  }

  Future<void> delete(String id) async {
    final f = _json(id);
    if (await f.exists()) await f.delete();
    final folder = assetDir(id);
    if (await folder.exists()) await folder.delete(recursive: true);
  }
}
