import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:path/path.dart' as p;

import 'foreground_store.dart';
import 'nip_zip.dart';
import 'preset_share.dart' show uniqueName;
import '../app/app_version.dart';

export 'nip_zip.dart' show NipError, NipException;

/// Project file (.nip): a ZIP with manifest.json, state.json and assets/. The format
/// is described in docs/NIP_FORMAT.md; keep the constants in step with that file.
const kNipExtension = 'nip';
const kNipMime = 'application/x-nstudio-project';
const kNipFormat = 'nstudio-project';
const kNipFormatVersion = 2;
const kNipMaxBytes = 200 * 1024 * 1024;
const kNipMaxExpanded = 512 * 1024 * 1024;
const kNipMaxEntries = 2000;
const kNipAppVersion = kAppVersionFull;

/// Settings of the app that are kept in a project (the rest stays on the device).
const _sharedKeys = [
  'presets',
  'activePresetId',
  'scaleMul',
  'offsetX',
  'offsetY',
  'segment',
  'packSegment',
  'useBaseCalibrationForTranslucent',
  'packCorrections',
  'packProfiles',
];
const _sharedAppearance = [
  'accent',
  'style',
  'themeChoice',
  'dotMatrix',
  'glyphGlow',
  'compact',
];

enum NipMode { merge, replace }

/// One image the user chose in the app (never a pack icon of another app).
class NipSource {
  NipSource(this.file, {this.key, this.icon});
  final File file;

  /// App key (package name) for the file names in the project; default: the file stem.
  final String? key;

  /// Composited icon shown as a preview (icons/<key>.png), optional.
  final File? icon;
}

class NipManifest {
  NipManifest({
    required this.formatVersion,
    required this.appVersion,
    required this.createdAt,
    required this.name,
  });
  final int formatVersion;
  final String appVersion;
  final String createdAt;
  final String name;
}

/// A validated project read from disk. Assets sit in the temporary folder given to [readNip].
class NipBundle {
  NipBundle({
    required this.manifest,
    required this.state,
    required this.assetFiles,
  });
  final NipManifest manifest;
  final Map<String, dynamic> state;

  /// File name in assets/ (`<sha256>.<ext>`) to the copy in the temporary folder.
  final Map<String, File> assetFiles;
}

class NipApplied {
  NipApplied({required this.state, required this.images});

  /// The state to restore (see [mergeNipState]).
  final Map<String, dynamic> state;

  /// Paths of the project's images in the assets folder, in the order they were saved.
  final List<String> images;
}

/// Keeps only the parts of the app state that belong in a project: no device paths,
/// no caches, no secrets. [full] is the map produced by AppState.toJson().
Map<String, dynamic> nipStateFrom(Map<String, dynamic> full) {
  final out = <String, dynamic>{};
  for (final k in _sharedKeys) {
    if (full.containsKey(k)) out[k] = full[k];
  }
  final ap = full['appearance'];
  if (ap is Map) {
    out['appearance'] = {
      for (final k in _sharedAppearance)
        if (ap.containsKey(k)) k: ap[k],
    };
  }
  return out;
}

/// Combines the project state with the current one. Replace takes the project as it is.
/// Merge keeps the current settings and adds the project's presets: a preset whose id is
/// already here is the same preset and is skipped, and a clashing name gets " (2)" etc.
Map<String, dynamic> mergeNipState(
  Map<String, dynamic> current,
  Map<String, dynamic> imported, {
  required NipMode mode,
}) {
  if (mode == NipMode.replace) return {...current, ...imported};
  final presets = [
    for (final x in (current['presets'] as List? ?? const []))
      if (x is Map) x.cast<String, dynamic>(),
  ];
  final ids = {for (final x in presets) x['id']};
  final names = [for (final x in presets) '${x['name']}'];
  final result = <Map<String, dynamic>>[...presets];
  for (final x in (imported['presets'] as List? ?? const [])) {
    if (x is! Map || ids.contains(x['id'])) continue;
    final name = uniqueName('${x['name']}', names);
    names.add(name);
    ids.add(x['id']);
    result.add({...x.cast<String, dynamic>(), 'name': name});
  }
  return {...current, 'presets': result};
}

/// Entry names the reader accepts: manifest.json (and state.json in v1), one flat
/// leaf under assets/ or thumbnails/ (v1), foregrounds/ and icons/ (v2).
bool isSafeNipEntry(String name) {
  if (name.isEmpty || name.length > 200) return false;
  if (name.contains('\\') ||
      name.contains(':') ||
      name.startsWith('/') ||
      name.contains('\u0000'))
    return false;
  if (name == 'manifest.json' || name == 'state.json') return true;
  final parts = name.split('/');
  if (parts.length != 2 ||
      !const {
        'assets',
        'thumbnails',
        'foregrounds',
        'icons',
      }.contains(parts[0]))
    return false;
  return RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$').hasMatch(parts[1]);
}

/// Writes a v2 project to [dest]: manifest.json (state inside), foregrounds/<key>.png (the
/// transparent master of each app, one per key) and icons/<key>.png (the composited
/// icon, optional). No density folders. Written through a temporary file.
Future<File> exportNip({
  required File dest,
  required Map<String, dynamic> fullState,
  required List<NipSource> sources,
  String name = 'N-Studio project',
  String appVersion = kNipAppVersion,
  DateTime? now,
  int maxBytes = kNipMaxBytes,
}) async {
  final files = <String, List<int>>{};
  final refs = <Map<String, String>>[];
  var expanded = 0;
  void put(String entry, List<int> bytes) {
    if (files.containsKey(entry)) return;
    expanded += bytes.length;
    if (expanded > kNipMaxExpanded)
      throw NipException(NipError.tooLarge, 'images');
    files[entry] = bytes;
  }

  final keys = <String>{};
  final byHash = <String, String>{};
  for (final s in sources) {
    final Uint8List bytes;
    try {
      bytes = await s.file.readAsBytes();
    } on FileSystemException {
      continue;
    }
    final key = foregroundKey(s.key ?? p.basenameWithoutExtension(s.file.path));
    if (!keys.add(key)) continue; // one master per app
    // identical content is stored once and shared by every app that uses it
    final hash = sha256.convert(bytes).toString();
    final fg = byHash.putIfAbsent(hash, () => 'foregrounds/$key.png');
    put(fg, bytes);
    final icon = s.icon;
    if (icon != null) {
      try {
        put('icons/$key.png', await icon.readAsBytes());
      } on FileSystemException {
        // no preview for this app: the master alone is enough
      }
    }
    refs.add({'name': key, 'asset': fg});
  }
  final stamp = (now ?? DateTime.now()).toUtc().toIso8601String();
  final manifest = {
    'format': kNipFormat,
    'formatVersion': kNipFormatVersion,
    'appVersion': appVersion,
    'createdAt': stamp,
    'name': name,
    'state': {...nipStateFrom(fullState), 'sources': refs},
  };
  final bytes = zipFiles({
    'manifest.json': utf8.encode(
      const JsonEncoder.withIndent('  ').convert(manifest),
    ),
    ...files,
  });
  if (bytes.length > maxBytes) throw NipException(NipError.tooLarge, 'project');
  await dest.parent.create(recursive: true);
  final tmp = File('${dest.path}.tmp');
  await tmp.writeAsBytes(bytes, flush: true);
  await tmp.rename(dest.path);
  return dest;
}

/// Reads and validates [file] without touching the app's data: image entries are written
/// only into [tempDir] (under their folder). v1 (state.json) and v2 (state in the
/// manifest) are both read. Throws [NipException]; any other failure is reported as corrupt.
Future<NipBundle> readNip(
  File file,
  Directory tempDir, {
  int maxBytes = kNipMaxBytes,
  int maxExpanded = kNipMaxExpanded,
  int maxEntries = kNipMaxEntries,
}) async {
  final int size;
  try {
    size = await file.length();
  } on FileSystemException {
    throw NipException(NipError.io);
  }
  if (size > maxBytes) throw NipException(NipError.tooLarge, 'file');
  final Uint8List bytes;
  try {
    bytes = await file.readAsBytes();
  } on FileSystemException {
    throw NipException(NipError.io);
  }
  final Map<String, Uint8List> files;
  try {
    files = unzipFiles(
      bytes,
      maxExpanded: maxExpanded,
      maxEntries: maxEntries,
      acceptName: isSafeNipEntry,
    );
  } on NipException {
    rethrow;
  } catch (_) {
    throw NipException(NipError.corrupt, 'archive');
  }
  final manifest = _manifestFrom(files['manifest.json']);
  if (manifest.formatVersion > kNipFormatVersion) {
    throw NipException(NipError.version, '${manifest.formatVersion}');
  }
  final Map<String, dynamic> state;
  if (manifest.formatVersion >= 2) {
    final raw = _jsonMap(files['manifest.json'], NipError.manifest)['state'];
    if (raw is! Map) throw NipException(NipError.corrupt, 'state');
    state = raw.cast<String, dynamic>();
  } else {
    state = _jsonMap(files['state.json'], NipError.corrupt);
  }
  if (state.containsKey('presets') && state['presets'] is! List)
    throw NipException(NipError.corrupt, 'presets');

  final assetFiles = <String, File>{};
  for (final e in files.entries) {
    if (!e.key.contains('/')) continue;
    final out = File(p.join(tempDir.path, e.key));
    if (!p.isWithin(tempDir.path, out.path))
      throw NipException(NipError.unsafePath, e.key);
    out.parent.createSync(recursive: true);
    await out.writeAsBytes(e.value, flush: true);
    assetFiles[e.key] = out;
  }
  return NipBundle(manifest: manifest, state: state, assetFiles: assetFiles);
}

/// Copies the project's masters into [assetsDir] (an image already there is kept) and
/// returns the state to restore with the chosen [mode]. Masters are already cut out.
NipApplied applyNip({
  required NipBundle bundle,
  required NipMode mode,
  required Map<String, dynamic> currentState,
  required Directory assetsDir,
}) {
  assetsDir.createSync(recursive: true);
  final images = <String>[];
  for (final ref in (bundle.state['sources'] as List? ?? const [])) {
    if (ref is! Map || ref['asset'] is! String) continue;
    final entry = ref['asset'] as String;
    final from = bundle.assetFiles[entry];
    if (from == null) continue;
    final to = File(p.join(assetsDir.path, p.basename(entry)));
    if (!to.existsSync()) from.copySync(to.path);
    images.add(to.path);
  }
  final merged = mergeNipState(currentState, bundle.state, mode: mode);
  return NipApplied(state: merged, images: images);
}

NipManifest _manifestFrom(Uint8List? bytes) {
  final j = _jsonMap(bytes, NipError.manifest);
  if (j['format'] != kNipFormat)
    throw NipException(NipError.notProject, 'format');
  final v = j['formatVersion'];
  if (v is! int || v < 1)
    throw NipException(NipError.manifest, 'formatVersion');
  final app = j['appVersion'];
  final created = j['createdAt'];
  final name = j['name'];
  if (app != null && app is! String)
    throw NipException(NipError.manifest, 'appVersion');
  if (created != null && created is! String)
    throw NipException(NipError.manifest, 'createdAt');
  if (name != null && name is! String)
    throw NipException(NipError.manifest, 'name');
  return NipManifest(
    formatVersion: v,
    appVersion: (app as String?) ?? '',
    createdAt: (created as String?) ?? '',
    name: (name as String?) ?? '',
  );
}

Map<String, dynamic> _jsonMap(Uint8List? bytes, NipError onError) {
  if (bytes == null) throw NipException(onError, 'missing');
  try {
    final j = jsonDecode(utf8.decode(bytes));
    if (j is! Map) throw NipException(onError, 'not an object');
    return j.cast<String, dynamic>();
  } on NipException {
    rethrow;
  } catch (_) {
    throw NipException(onError, 'json');
  }
}
