import 'dart:io';

import 'package:path/path.dart' as p;

import '../src/rust/api/engine.dart';

/// Density rank of an Android resource folder inside [rel] (higher = sharper).
/// Same order as the Rust core (pack.rs): nodpi/anydpi, xxxhdpi, xxhdpi, ... mdpi.
int densityRank(String rel) {
  final parts = rel.replaceAll('\\', '/').split('/');
  final dir = parts.length >= 2 ? parts[parts.length - 2] : '';
  for (final e in const [
    ('nodpi', 8),
    ('anydpi', 8),
    ('xxxhdpi', 7),
    ('xxhdpi', 6),
    ('xhdpi', 5),
    ('hdpi', 4),
    ('mdpi', 3),
    ('ldpi', 2),
  ]) {
    if (dir.contains(e.$1)) return e.$2;
  }
  return 0;
}

int _fileBytes(String path) {
  try {
    return File(path).lengthSync();
  } on FileSystemException {
    return 0;
  }
}

/// One image per app: copies of the same icon in several density folders collapse to
/// the highest density; on a tie the larger file wins (a proxy for the pixel size), then
/// the first one. Images outside density folders are kept as they are. Order is kept.
List<PackImage> dedupeDensityImages(
  List<PackImage> images, {
  int Function(String path) sizeOf = _fileBytes,
}) {
  final best = <String, PackImage>{};
  final plain = <PackImage>[];
  final order = <String>[];
  for (final im in images) {
    final rank = densityRank(im.rel);
    if (rank == 0) {
      plain.add(im);
      continue;
    }
    final key = p.basenameWithoutExtension(im.rel);
    final cur = best[key];
    if (cur == null) {
      best[key] = im;
      order.add(key);
      continue;
    }
    final curRank = densityRank(cur.rel);
    final better = rank > curRank ||
        (rank == curRank && sizeOf(im.abs) > sizeOf(cur.abs));
    if (better) best[key] = im;
  }
  final out = <PackImage>[];
  final keep = Set<PackImage>.identity()..addAll(plain);
  for (final im in images) {
    if (keep.contains(im)) out.add(im);
  }
  for (final k in order) {
    out.add(best[k]!);
  }
  return out;
}
