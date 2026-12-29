import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../app/models.dart' show kMasterSize;
import '../app/state.dart';
import '../app/storage.dart';
import '../src/rust/api/engine.dart';
import 'extra_contact_sheet.dart';
import 'platform_service.dart';
import '../l10n/strings.dart';

class ExportResult {
  ExportResult(this.message, {this.location});

  final String message;
  final String? location;
}

/// Exports never overwrite: existing names get a " (n)" suffix.
class ExportService {
  /// Copies [filesByStem] (already rendered 512 px masters) into a staging folder
  /// using the naming pattern. Returns the staging folder.
  static Future<String> stage(Map<String, String> filesByStem) async {
    final dir = await AppPaths.I.workDir('stage');
    final ex = AppState.I.export;
    for (final e in filesByStem.entries) {
      final dest = uniquePath(p.join(dir, ex.fileName(e.key, kMasterSize)));
      await File(e.value).copy(dest);
    }
    return dir;
  }

  /// ZIP masters: one `<package>.png` per app (no density folders, no night
  /// variants, calendar days and clock layers skipped). Returns the folder and
  /// the number of PNGs written.
  static String _xmlAttr(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  /// Checks `apps` for duplicate ComponentInfo entries or non-standard drawable names.
  static List<String> validateAppfilter(List<IconPackApp> apps) {
    final issues = <String>[];
    final seenComp = <String>{};
    final badChars = RegExp(r'[^a-zA-Z0-9_.]');
    for (final a in apps) {
      if (a.clock || a.calendarDay > 0 || a.package.isEmpty) continue;
      final comp = a.activity.isEmpty
          ? '${a.package}/'
          : '${a.package}/${a.activity}';
      if (!seenComp.add(comp)) {
        issues.add('Duplicate ComponentInfo: $comp');
      }
      if (badChars.hasMatch(a.package)) {
        issues.add('Invalid drawable name characters: ${a.package}');
      }
    }
    return issues;
  }

  static Future<({String dir, int count})> writeMasters(
    List<IconPackApp> apps,
    String dir, {
    Map<String, String> cutouts = const {},
    String? projectJson,
  }) async {
    final d = Directory(dir);
    if (d.existsSync()) d.deleteSync(recursive: true);
    d.createSync(recursive: true);
    final seen = <String>{};
    final seenComp = <String>{};
    final xml = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="utf-8"?>')
      ..writeln('<resources>');
    for (final a in apps) {
      if (a.clock ||
          a.calendarDay > 0 ||
          a.package.isEmpty ||
          !seen.add(a.package)) {
        continue;
      }
      final comp = a.activity.isEmpty
          ? '${a.package}/'
          : '${a.package}/${a.activity}';
      if (!seenComp.add(comp)) continue;
      final drawable = a.package.replaceAll(RegExp(r'[^a-zA-Z0-9_.]'), '_');
      await File(a.png).copy(p.join(dir, '$drawable.png'));
      xml.writeln(
        '    <item component="ComponentInfo{${_xmlAttr(comp)}}" drawable="${_xmlAttr(drawable)}" />',
      );
    }
    xml.writeln('</resources>');
    await File(p.join(dir, 'appfilter.xml')).writeAsString(xml.toString());
    if (cutouts.isNotEmpty) {
      final cutDir = Directory(p.join(dir, 'cutouts'));
      await cutDir.create(recursive: true);
      for (final e in cutouts.entries) {
        if (e.key.isEmpty) continue;
        final src = File(e.value);
        if (src.existsSync()) {
          await src.copy(p.join(cutDir.path, '${e.key}.png'));
        }
      }
    }
    if (projectJson != null && projectJson.isNotEmpty) {
      await File(
        p.join(dir, 'nstudio_pack_project.json'),
      ).writeAsString(projectJson);
    }
    return (dir: dir, count: seen.length);
  }

  /// Exports a whole folder (folder or ZIP depending on [zip]).
  static Future<ExportResult?> exportDir(
    String dir, {
    required String name,
    required bool zip,
    String zipExt = '.zip',
  }) async {
    if (zip) {
      final z = p.join(await AppPaths.I.workDir('zip'), '$name$zipExt');
      await zipDirectory(dir: dir, zipPath: z);
      final bytes = await File(z).readAsBytes();
      final saved = await FilePicker.platform.saveFile(
        dialogTitle: S.salvaZip,
        fileName: '$name$zipExt',
        bytes: bytes,
      );
      if (saved == null) return null;
      return ExportResult(S.zipSalvato, location: saved);
    }
    final tree = await PlatformService.pickTree();
    if (tree == null) return null;
    final n = await PlatformService.writeDirToTree(tree, dir, subfolder: name);
    return ExportResult(S.fileSalvatiNellaCartellaScelta(n));
  }

  /// Saves a single PNG.
  static Future<ExportResult?> saveSingle(
    Uint8List png,
    String fileName,
  ) async {
    final saved = await FilePicker.platform.saveFile(
      dialogTitle: S.salvaPng,
      fileName: fileName,
      bytes: png,
    );
    return saved == null ? null : ExportResult(S.pngSalvato, location: saved);
  }

  /// Android Share Sheet.
  static Future<void> share(List<String> files, {String? text}) async {
    await SharePlus.instance.share(
      ShareParams(files: files.map((f) => XFile(f)).toList(), text: text),
    );
  }

  /// Zips a folder into the cache and shares it.
  static Future<void> shareDirAsZip(String dir, String name) async {
    final z = p.join(await AppPaths.I.workDir('share'), '$name.zip');
    await zipDirectory(dir: dir, zipPath: z);
    await share([z]);
  }

  /// Contact sheet PNGs of the generated icons (names under each, up to 400
  /// icons, 96 per sheet). Writes to the cache and returns the first sheet's
  /// path, or null when there is nothing to draw.
  static Future<String?> exportContactSheet(
    List<({String name, Uint8List png})> icons,
  ) async {
    if (icons.isEmpty) return null;
    final dir = await AppPaths.I.workDir('sheet');
    final pages = contactSheetPages(icons.length);
    String? first;
    var start = 0;
    for (var i = 0; i < pages.length; i++) {
      final png = await renderContactSheet(
        icons.sublist(start, start + pages[i]),
      );
      start += pages[i];
      if (png == null) continue;
      final path = p.join(dir, 'contact_sheet_${i + 1}.png');
      await File(path).writeAsBytes(png);
      first ??= path;
    }
    return first;
  }
}
