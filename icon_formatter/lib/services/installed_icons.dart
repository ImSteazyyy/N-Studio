// Keeps only the icons of an icon pack that belong to apps installed on this
// phone. Pure: the appfilter entries and the launcher apps are passed in.

import '../src/rust/api/engine.dart';
import 'pack_mapping_import.dart';

/// The installed app behind each drawable of a pack, keyed by drawable name.
/// Matching is by exact component, then by package (see
/// [importMappingsDetailed]). A label-only match is not used, so an app that
/// merely shares a name with a pack icon is never imported. Several entries of
/// one app give one icon; two apps sharing a drawable keep the first.
Map<String, InstalledAppInfo> installedIconsByDrawable({
  required List<AppFilterEntry> entries,
  required List<InstalledAppInfo> installed,
}) {
  final byPackage = {for (final a in installed) a.package: a};
  final out = <String, InstalledAppInfo>{};
  final matches = importMappingsDetailed(source: entries, installed: installed);
  for (final m in matches.entries) {
    if (m.value.match == MappingMatch.label) continue;
    out.putIfAbsent(m.value.drawable, () => byPackage[m.key]!);
  }
  return out;
}

/// The drawable name of an image: its file name without the extension.
/// Same rule as the Rust side (`pack::drawable_name`).
String drawableOf(String rel) {
  final file = rel.split(RegExp(r'[/\\]')).last;
  final dot = file.lastIndexOf('.');
  return dot < 0 ? file : file.substring(0, dot);
}

/// The images whose drawable belongs to an installed app, in their order.
List<PackImage> installedImages(
  List<PackImage> imgs,
  Map<String, InstalledAppInfo> byDrawable,
) => [
  for (final im in imgs)
    if (byDrawable.containsKey(drawableOf(im.rel))) im,
];

/// The appfilter entries of a pack, in the shape the matcher reads.
List<AppFilterEntry> appFilterEntriesOf(List<AppfilterItem> items) => [
  for (final i in items)
    AppFilterEntry(component: i.component, drawable: i.drawable),
];
