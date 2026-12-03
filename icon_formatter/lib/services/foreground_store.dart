import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../app/storage.dart';
import '../src/rust/api/engine.dart';

/// Segmentation settings that take the source's own alpha: no cut-out, no AI.
SegmentSettings keepAlphaSegment() => SegmentSettings(
      mode: SegMode.keepAlpha,
      tolerance: 0.10,
      removeHoles: false,
      refineEdges: false,
    );

/// Where one icon is rendered from: its stored master (already cut out, [cutOut]
/// false) or its original ([cutOut] true unless the source is already a foreground).
/// [path] is null when there is no source at all.
({String? path, bool cutOut}) renderSource(
  ForegroundStore store,
  String key,
  String? originalPath, {
  bool alphaForeground = false,
}) {
  if (store.has(key)) return (path: store.pathFor(key), cutOut: false);
  return (path: originalPath, cutOut: !alphaForeground);
}

/// Keeps the cut-out of each [items] entry in the store (one preview each, through the
/// same cut cache). A failed preview only costs a segmentation on the next plate change.
Future<void> keepMasters(
  ForegroundStore store,
  Iterable<({String key, String path})> items,
  ProcessSettings settings,
) async {
  for (final it in items) {
    try {
      final r = await previewFile(path: it.path, settings: settings);
      await store.save(it.key, r.glyphPng);
    } catch (_) {
      // see above: the master is simply made again later
    }
  }
}

/// What the Pack takes from a Studio item: its stored cut-out when there is one (taken
/// with [alphaForeground] so the Pack plates it once), else its original, else (bytes
/// only, no file) its plated output, marked [plated] so the Pack does not plate it again.
({String? path, bool alphaForeground, bool plated}) packSourceFor(
  ForegroundStore store,
  String? key,
  String? originalPath, {
  bool alphaForeground = false,
  String? outputPath,
}) {
  // a null [key] (a calendar day) never takes the master of the app's own icon
  final master = key != null && store.has(key);
  if (master) return (path: store.pathFor(key), alphaForeground: true, plated: false);
  if (originalPath != null) {
    return (path: originalPath, alphaForeground: alphaForeground, plated: false);
  }
  return (path: outputPath, alphaForeground: false, plated: true);
}

/// Masters kept on disk at most (size and count); beyond them the least recently
/// used ones are removed by [pruneForegrounds].
const int kForegroundMaxBytes = 256 << 20;
const int kForegroundMaxFiles = 3000;

/// Removes the least recently used masters of [dir] until it is within [maxBytes] and
/// [maxFiles]. Masters named in [protectedFiles] (file names of the items still in the
/// Studio or the Pack) are never removed. Masters of an older [ForegroundStore.kMasterVersion]
/// are never read again and go first. Returns how many files were removed.
/// shortcut: last use is the file's modified time (a read does not touch it), upgrade: touch on read.
Future<int> pruneForegrounds(
  String dir, {
  required Set<String> protectedFiles,
  int maxBytes = kForegroundMaxBytes,
  int maxFiles = kForegroundMaxFiles,
}) async {
  final d = Directory(dir);
  if (!await d.exists()) return 0;
  final versioned = RegExp(r'_v(\d+)\.png$');
  var deleted = 0;
  final live = <({File file, int size, DateTime used})>[];
  await for (final e in d.list(followLinks: false)) {
    if (e is! File) continue;
    final name = p.basename(e.path);
    final m = versioned.firstMatch(name);
    final stale = name.endsWith('.tmp') ||
        (m != null && int.parse(m.group(1)!) != ForegroundStore.kMasterVersion);
    if (stale) {
      try {
        await e.delete();
        deleted++;
      } catch (_) {
        // in use or read-only: tried again on the next prune
      }
      continue;
    }
    if (m == null) continue;
    final st = await e.stat();
    live.add((file: e, size: st.size, used: st.modified));
  }
  var bytes = live.fold<int>(0, (s, e) => s + e.size);
  var count = live.length;
  live.sort((a, b) => a.used.compareTo(b.used));
  for (final e in live) {
    if (bytes <= maxBytes && count <= maxFiles) break;
    if (protectedFiles.contains(p.basename(e.file.path))) continue;
    try {
      await e.file.delete();
    } catch (_) {
      continue;
    }
    bytes -= e.size;
    count--;
    deleted++;
  }
  return deleted;
}

/// File-system safe key of an app (its package name) or of an imported image.
String foregroundKey(String name) {
  final k = name.trim().replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  if (k.isEmpty) return 'icon';
  return k.length > 120 ? k.substring(0, 120) : k;
}

/// Transparent cut-out masters, one PNG per key. A plate change composes on
/// these and never runs segmentation again: [ensure] cuts only when no master
/// is stored yet.
class ForegroundStore {
  ForegroundStore(this.dir);

  final String dir;

  /// The store of the app folder (`AppPaths.foregrounds`).
  static ForegroundStore get shared => ForegroundStore(AppPaths.I.foregrounds);

  /// Raise it with every change of the isolation or render rules: a master made by an
  /// older build holds the old glyph (tile body inside the holes, the source's corner
  /// bevel) and every later render would reuse it. Old files are simply not read
  /// again; hand edits live in the edit cache, so the new master is made with them.
  static const int kMasterVersion = 2;

  String pathFor(String key) =>
      p.join(dir, '${foregroundKey(key)}_v$kMasterVersion.png');

  bool has(String key) => File(pathFor(key)).existsSync();

  Future<void> save(String key, Uint8List glyphPng) async {
    await Directory(dir).create(recursive: true);
    final dest = pathFor(key);
    final tmp = File('$dest.tmp');
    await tmp.writeAsBytes(glyphPng, flush: true);
    await tmp.rename(dest);
  }

  /// Path of the stored master of [key]; when there is none, [cut] runs once
  /// and its PNG is kept for every later plate change.
  Future<String> ensure(String key, Future<Uint8List> Function() cut) async {
    if (!has(key)) await save(key, await cut());
    return pathFor(key);
  }
}
