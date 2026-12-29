import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import 'nip_service.dart' show kNipAppVersion, kNipFormat, kNipFormatVersion;
import 'nip_zip.dart' show zipFiles;

/// Portable metadata and optional local file paths for one Pack Builder row.
/// Paths are read locally during export and are never written to `manifest.json`.
class PackNipRowInput {
  const PackNipRowInput({
    required this.package,
    required this.label,
    required this.activity,
    this.file = '',
    this.treatment,
    this.protected = false,
    this.sourceKind = 'original',
    this.calendarDay = 0,
    this.originalPath,
    this.foregroundPath,
    this.iconPath,
    this.darkPath,
    this.lightPath,
  });

  final String package;
  final String label;
  final String activity;
  final String file;
  final String? treatment;
  final bool protected;
  final String sourceKind;
  final int calendarDay;
  final String? originalPath;
  final String? foregroundPath;
  final String? iconPath;
  final String? darkPath;
  final String? lightPath;
}

/// Result of building a full Pack `.nip` archive in memory.
class PackNipExportResult {
  const PackNipExportResult({
    required this.bytes,
    required this.fileName,
    required this.exportedCount,
    required this.totalRows,
    required this.partialErrors,
  });

  final Uint8List bytes;
  final String fileName;
  final int exportedCount;
  final int totalRows;
  final List<String> partialErrors;

  int get sizeBytes => bytes.length;
}

/// Deterministic export filename: `nstudio-pack-YYYYMMDD.nip`.
String packNipFileName([DateTime? now]) {
  final d = (now ?? DateTime.now()).toLocal();
  final y = d.year.toString().padLeft(4, '0');
  final m = d.month.toString().padLeft(2, '0');
  final day = d.day.toString().padLeft(2, '0');
  return 'nstudio-pack-$y$m$day.nip';
}

/// Sanitizes an archive entry key so it can never contain path separators,
/// traversal segments, or unsafe characters.
String sanitizePackNipKey(String raw) {
  final cleaned = raw
      .trim()
      .replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_')
      .replaceAll(RegExp(r'\.{2,}'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
    return 'icon';
  }
  return cleaned.length > 96 ? cleaned.substring(0, 96) : cleaned;
}

String _uniqueKey(String base, Set<String> used) {
  if (used.add(base)) return base;
  var n = 2;
  while (!used.add('${base}__$n')) {
    n++;
  }
  return '${base}__$n';
}

/// Builds a self-contained Pack `.nip` ZIP archive (read-only over inputs).
/// Duplicate package keys receive deterministic suffixes (`pkg`, `pkg__2`, ...).
/// Individual missing/unreadable files are recorded in `partialErrors` without
/// aborting the archive or leaking device paths.
Future<PackNipExportResult> buildPackNipArchive({
  required String packName,
  required List<PackNipRowInput> rows,
  Map<String, Object?> state = const {},
  DateTime? now,
  String appVersion = kNipAppVersion,
}) async {
  final stamp = (now ?? DateTime.now()).toUtc();
  final files = <String, List<int>>{};
  final items = <Map<String, Object?>>[];
  final partialErrors = <String>[];
  final usedKeys = <String>{};
  var exportedCount = 0;

  Future<Uint8List?> readSlot(String? path, String key, String slot) async {
    if (path == null || path.isEmpty) return null;
    try {
      final f = File(path);
      if (!await f.exists()) {
        partialErrors.add('$key:$slot:missing');
        return null;
      }
      return await f.readAsBytes();
    } catch (_) {
      partialErrors.add('$key:$slot:read_error');
      return null;
    }
  }

  for (final row in rows) {
    final rawBase = row.package.isNotEmpty
        ? row.package
        : (row.file.isNotEmpty ? row.file : row.label);
    final key = _uniqueKey(sanitizePackNipKey(rawBase), usedKeys);

    final origBytes = await readSlot(row.originalPath, key, 'original');
    final fgBytes = await readSlot(row.foregroundPath, key, 'foreground');
    final iconBytes = await readSlot(row.iconPath, key, 'icon');
    final darkBytes = await readSlot(row.darkPath, key, 'dark');
    final lightBytes = await readSlot(row.lightPath, key, 'light');

    if (origBytes != null) {
      files['originals/$key.png'] = origBytes;
    }
    if (fgBytes != null) {
      files['foregrounds/$key.png'] = fgBytes;
    }
    if (iconBytes != null) {
      files['icons/$key.png'] = iconBytes;
    }
    if (darkBytes != null) {
      files['icons_dark/$key.png'] = darkBytes;
    }
    if (lightBytes != null) {
      files['icons_light/$key.png'] = lightBytes;
    }

    final hasAnyImage =
        origBytes != null ||
        fgBytes != null ||
        iconBytes != null ||
        darkBytes != null ||
        lightBytes != null;
    if (hasAnyImage) {
      exportedCount++;
    }

    items.add({
      'key': key,
      'package': row.package,
      'label': row.label,
      'activity': row.activity,
      if (row.treatment != null) 'treatment': row.treatment,
      'protected': row.protected,
      'sourceKind': row.sourceKind,
      if (row.calendarDay > 0) 'calendarDay': row.calendarDay,
      'hasOriginal': origBytes != null,
      'hasForeground': fgBytes != null,
      'hasIcon': iconBytes != null,
      'hasDark': darkBytes != null,
      'hasLight': lightBytes != null,
      if (origBytes != null)
        'sha256Original': sha256.convert(origBytes).toString(),
      if (fgBytes != null)
        'sha256Foreground': sha256.convert(fgBytes).toString(),
      if (iconBytes != null) 'sha256Icon': sha256.convert(iconBytes).toString(),
    });
  }

  final manifest = <String, Object?>{
    'format': kNipFormat,
    'formatVersion': kNipFormatVersion,
    'packExport': true,
    'appVersion': appVersion,
    'createdAt': stamp.toIso8601String(),
    'name': packName,
    'packName': packName,
    'count': exportedCount,
    'totalRows': rows.length,
    'partialErrors': partialErrors,
    'items': items,
    'state': state,
  };
  files['manifest.json'] = utf8.encode(jsonEncode(manifest));

  final bytes = zipFiles(files);
  return PackNipExportResult(
    bytes: bytes,
    fileName: packNipFileName(now),
    exportedCount: exportedCount,
    totalRows: rows.length,
    partialErrors: partialErrors,
  );
}
