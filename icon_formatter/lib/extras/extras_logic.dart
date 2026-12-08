import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:flutter/material.dart' show Color;

import '../app/design_tokens.dart';
import '../app/models.dart';
import '../services/pack_suggest.dart';
import '../services/preset_share.dart';
import '../src/rust/api/engine.dart' show AppfilterItem, TranslucentSettings;

// ---------------------------------------------------------------- dock

/// Apps on the mock dock: the phone docks show 4 to 6, 5 by default.
const dockMinSlots = 4;
const dockMaxSlots = 6;
const dockDefaultSlots = 5;

/// Adds [item] when there is room, removes it when already picked. Returns a new list.
List<T> dockToggle<T>(List<T> picks, T item, int slots) {
  if (picks.contains(item)) return [...picks]..remove(item);
  if (picks.length >= slots) return picks;
  return [...picks, item];
}

/// Moves the item at [from] to [to], the final index (onReorderItem gives it already adjusted).
List<T> dockMove<T>(List<T> list, int from, int to) {
  final out = [...list];
  if (from < 0 || from >= out.length) return out;
  final item = out.removeAt(from);
  out.insert(to.clamp(0, out.length).toInt(), item);
  return out;
}

// ---------------------------------------------------------- suggestions

/// An installed app without an icon in the pack.
class MissingApp {
  const MissingApp({
    required this.key,
    required this.label,
    required this.package,
    this.colour,
  });

  /// Stable key of the app row (see PbIcon.key or the app id).
  final String key;
  final String label;
  final String package;

  /// Dominant colour as ARGB, when known.
  final int? colour;
}

/// Best candidates for each missing app, in input order. A candidate that
/// wins for one app is not offered to the next one, so two apps never get the
/// same top icon from the same suggestion pass. Pure: no I/O.
Map<String, List<Suggestion>> suggestForMissing({
  required List<MissingApp> missing,
  required List<CandidateIcon> candidates,
  Set<String> usedIds = const {},
  int max = 3,
}) {
  final taken = {...usedIds};
  final out = <String, List<Suggestion>>{};
  for (final app in missing) {
    final free = [
      for (final c in candidates)
        if (!taken.contains(c.id)) c,
    ];
    final picks = suggestIcons(
      label: app.label,
      package: app.package,
      candidates: free,
      colour: app.colour,
      max: max,
    );
    out[app.key] = picks;
    if (picks.isNotEmpty) taken.add(picks.first.candidate.id);
  }
  return out;
}

// ------------------------------------------------------- pack inspector

final _densityDir = RegExp(r'(?:drawable|mipmap)-([a-z]+dpi|nodpi|anydpi)');

/// Icons per screen density, from the folder names of the pack (drawable-xxhdpi...).
/// Order: low to high density, then the rest alphabetically.
Map<String, int> densityCoverage(Iterable<String> relPaths) {
  final counts = <String, int>{};
  for (final rel in relPaths) {
    final m = _densityDir.firstMatch(rel.replaceAll('\\', '/'));
    if (m == null) continue;
    final d = m.group(1)!;
    counts[d] = (counts[d] ?? 0) + 1;
  }
  const order = [
    'ldpi',
    'mdpi',
    'hdpi',
    'xhdpi',
    'xxhdpi',
    'xxxhdpi',
    'nodpi',
    'anydpi',
  ];
  final keys = counts.keys.toList()
    ..sort((a, b) {
      final ia = order.indexOf(a), ib = order.indexOf(b);
      if (ia != ib) return (ia < 0 ? 99 : ia).compareTo(ib < 0 ? 99 : ib);
      return a.compareTo(b);
    });
  return {for (final k in keys) k: counts[k]!};
}

/// Package part of an appfilter component ("com.a.b/.Main" gives "com.a.b").
String packageOfComponent(String component) {
  final slash = component.indexOf('/');
  final pkg = slash < 0 ? component : component.substring(0, slash);
  return pkg.trim();
}

/// Appfilter components that occur more than once.
Map<String, List<String>> duplicateComponents(Iterable<AppfilterItem> items) {
  final groups = <String, List<String>>{};
  for (final item in items) {
    final component = item.component.trim();
    if (component.isEmpty) continue;
    groups.putIfAbsent(component, () => []).add(item.drawable);
  }
  groups.removeWhere((_, drawables) => drawables.length < 2);
  return groups;
}

/// Entries whose app is not among [installed] (package names).
List<AppfilterItem> unmatchedEntries(
  List<AppfilterItem> items,
  Set<String> installed,
) => [
  for (final i in items)
    if (!installed.contains(packageOfComponent(i.component))) i,
];

/// Entries whose component or drawable contains [query] (case-insensitive).
List<AppfilterItem> searchEntries(List<AppfilterItem> items, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return items;
  return [
    for (final i in items)
      if (i.component.toLowerCase().contains(q) ||
          i.drawable.toLowerCase().contains(q))
        i,
  ];
}

// ------------------------------------------------------------- QR share

/// Prefix of a shared preset code, so a pasted text can be recognised.
const presetCodePrefix = 'IFP1:';

/// Longest code that a phone camera reads reliably (about a QR version 20 symbol).
const presetCodeMaxChars = 1200;

/// Longest code accepted on import. Larger input is refused before decoding.
const _presetCodeInputMax = 2400;

/// Decompressed preset JSON larger than this is refused.
const _presetJsonMax = 65536;

/// The code of [presets]: the preset JSON, gzip-compressed, in URL-safe base64.
/// Null when the code would be longer than [presetCodeMaxChars].
String? presetCode(List<StylePreset> presets) {
  final json = utf8.encode(encodePresets(presets));
  final packed = base64Url.encode(gzip.encode(json)).replaceAll('=', '');
  final code = '$presetCodePrefix$packed';
  return code.length <= presetCodeMaxChars ? code : null;
}

/// Presets of a code made by [presetCode]. Throws FormatException on a bad or
/// oversized code; the preset rules (ranges, names) are those of [decodePresets].
List<({String name, TranslucentSettings params, LucentConfig? lucent})>
presetsFromCode(String text, TranslucentSettings defaults) {
  final code = text.trim();
  if (code.length > _presetCodeInputMax || !code.startsWith(presetCodePrefix)) {
    throw const FormatException('code');
  }
  final body = code.substring(presetCodePrefix.length);
  if (body.isEmpty || !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(body))
    throw const FormatException('code');
  final raw = _unpack(body);
  if (raw.length > _presetJsonMax) throw const FormatException('code');
  return decodePresets(utf8.decode(raw), defaults);
}

Uint8List _unpack(String body) {
  try {
    return Uint8List.fromList(
      gzip.decode(base64Url.decode(base64Url.normalize(body))),
    );
  } catch (_) {
    throw const FormatException('code');
  }
}

// ------------------------------------------------------------ wallpaper

/// Two colours of the theme for a wallpaper: the page and the card colour of
/// the dark or light tokens (tokens.dart), so the wallpaper matches the app.
List<Color> wallpaperColours({required bool dark}) {
  final t = dark ? AppTokens.dark : AppTokens.light;
  return [t.page, t.card];
}

/// Size of the generated wallpaper: a portrait phone screen.
const wallpaperWidth = 1080;
const wallpaperHeight = 2340;
