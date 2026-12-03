import 'dart:io';

import 'package:file_picker/file_picker.dart';

import '../app/storage.dart';
import '../src/rust/api/engine.dart';
import 'installed_icons.dart';
import 'pack_mapping_import.dart';
import 'platform_service.dart';
import '../l10n/strings.dart';

/// Picks images, folders or ZIPs and expands them into a flat image list.
/// Sources are only read; ZIPs/SAF folders are copied into the cache.
/// The kinds of picked path, see [ImportService.classify].
enum ImportKind { folder, image, archive, unsupported }

class ImportService {
  static const exts = ['png', 'jpg', 'jpeg', 'webp'];

  /// The paths of every file picked at once (multi-select). A file the
  /// picker gives without a path is skipped; the others are all kept.
  static Future<List<String>> pickPaths() async {
    final r = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: [...exts, 'zip', 'apk'],
      dialogTitle: S.importaIconePngJpgWebp,
    );
    return pathsOf(r);
  }

  /// Every picked file with a path, in the order the picker gave them.
  static List<String> pathsOf(FilePickerResult? r) => r == null
      ? []
      : [
          for (final f in r.files)
            if (f.path != null) f.path!,
        ];

  /// What a picked path is: a folder, an image, a ZIP or APK (icons or an
  /// icon pack, told apart after the read), or something this import cannot read.
  static ImportKind classify(String path, {bool isDirectory = false}) {
    if (isDirectory) return ImportKind.folder;
    final dot = path.lastIndexOf('.');
    final ext = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
    if (ext.contains('/') || ext.contains('\\')) return ImportKind.unsupported;
    if (exts.contains(ext)) return ImportKind.image;
    if (ext == 'zip' || ext == 'apk') return ImportKind.archive;
    return ImportKind.unsupported;
  }

  /// The picked paths this import can read; the others are left out.
  static Future<List<String>> readable(List<String> paths) async {
    final out = <String>[];
    for (final p in paths) {
      final dir = await Directory(p).exists();
      if (classify(p, isDirectory: dir) != ImportKind.unsupported) out.add(p);
    }
    return out;
  }

  static Future<List<PackImage>> pickFiles() async => expand(await pickPaths());

  /// One ZIP (icons only) or one APK/ZIP (icon pack), or null.
  static Future<String?> pickSingle({
    required List<String> extensions,
    required String title,
  }) async {
    final r = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: extensions,
      dialogTitle: title,
    );
    return r?.files.single.path;
  }

  static Future<List<PackImage>> pickZip() async {
    final path = await pickSingle(
      extensions: ['zip', 'apk'],
      title: S.importaZip,
    );
    if (path == null) return [];
    return expand([path]);
  }

  /// Folder import: native dialog on Windows, SAF tree copy on Android.
  static Future<String?> pickFolder() async {
    if (Platform.isAndroid) {
      final tree = await PlatformService.pickTree();
      if (tree == null) return null;
      final dir = await AppPaths.I.workDir('saf');
      await PlatformService.copyTreeToDir(tree, dir);
      return dir;
    }
    return FilePicker.platform.getDirectoryPath(
      dialogTitle: S.importaCartellaIcone,
    );
  }

  static Future<List<PackImage>> pickFolderImages() async {
    final dir = await pickFolder();
    if (dir == null) return [];
    return expand([dir]);
  }

  static Future<List<PackImage>> expand(List<String> paths) async {
    if (paths.isEmpty) return [];
    final work = await AppPaths.I.workDir('import');
    return collectImages(inputs: paths, workDir: work);
  }

  /// Dynamic calendar icons inside the sources that can hold them: an APK,
  /// a ZIP or a folder (with an appfilter.xml). Plain images give nothing.
  /// A source that cannot be read gives nothing: detection never blocks an import.
  static Future<List<CalendarIconInfo>> calendarIn(List<String> paths) async {
    final out = <CalendarIconInfo>[];
    for (final path in paths) {
      final isDir = await Directory(path).exists();
      final ext = path.toLowerCase().split('.').last;
      if (!isDir && ext != 'zip' && ext != 'apk') continue;
      try {
        final work = await AppPaths.I.workDir(
          'calendar_${DateTime.now().microsecondsSinceEpoch}',
        );
        out.addAll(await findCalendarIcons(input: path, workDir: work));
      } catch (_) {}
    }
    return out;
  }

  /// The calendar days whose app is installed on this phone (all of them off Android).
  static List<CalendarIconInfo> installedCalendar(
    List<CalendarIconInfo> days,
    Set<String>? installed,
  ) {
    if (installed == null) return days;
    return [
      for (final d in days)
        if (installed.contains(d.package)) d,
    ];
  }

  /// Clock apps (`pkg/activity`) of the imported icon packs: the clock items
  /// of an APK, ZIP or folder. A source that cannot be read gives nothing.
  static Future<List<String>> clockIn(List<String> paths) async {
    final out = <String>{};
    for (final path in paths) {
      final isDir = await Directory(path).exists();
      final ext = path.toLowerCase().split('.').last;
      if (!isDir && ext != 'zip' && ext != 'apk') continue;
      try {
        final work = await AppPaths.I.workDir(
          'clock_${DateTime.now().microsecondsSinceEpoch}',
        );
        out.addAll(
          (await findClockReport(input: path, workDir: work)).components,
        );
      } catch (_) {}
    }
    return out.toList();
  }

  /// The pack icons matched to [installed] apps, keyed by drawable name. Null
  /// when the feature does not apply: a plain image or a folder without an
  /// appfilter is picked, so every icon is imported as before.
  static Future<Map<String, InstalledAppInfo>?> installedIconsIn(
    List<String> paths,
    List<InstalledAppInfo> installed,
  ) async {
    final entries = <AppFilterEntry>[];
    for (final path in paths) {
      final isDir = await Directory(path).exists();
      if (!isDir && classify(path) != ImportKind.archive) return null;
      try {
        final work = await AppPaths.I.workDir(
          'appfilter_${DateTime.now().microsecondsSinceEpoch}',
        );
        final info = await openPack(input: path, workDir: work);
        if (info.appfilterItems.isEmpty) return null;
        entries.addAll(appFilterEntriesOf(info.appfilterItems));
      } catch (_) {
        return null;
      }
    }
    return installedIconsByDrawable(entries: entries, installed: installed);
  }

  /// The clock apps whose package is installed on this phone (all of them off Android).
  static List<String> installedClock(
    List<String> components,
    Set<String>? installed,
  ) {
    if (installed == null) return components;
    return [
      for (final c in components)
        if (installed.contains(c.split('/').first)) c,
    ];
  }
}
