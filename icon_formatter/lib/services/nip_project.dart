import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../app/state.dart';
import '../app/storage.dart';
import '../workspace/workspace_controller.dart';
import 'nip_service.dart';

const _channel = MethodChannel('icon_formatter/native');

/// Writes the project (the shared settings and the given sources) to a file the user picks.
/// Null when the user cancels. Throws [NipException].
Future<String?> saveProjectFile({required List<NipSource> sources}) async {
  final tmpRoot = await getTemporaryDirectory();
  final work = Directory(p.join(tmpRoot.path, 'nip_export'));
  final file = await exportNip(
    dest: File(p.join(work.path, 'project.$kNipExtension')),
    fullState: AppState.I.toJson(),
    sources: sources,
  );
  try {
    return await createProjectDocument(file);
  } finally {
    try {
      work.deleteSync(recursive: true);
    } catch (_) {
      // a leftover temporary file is removed by the system cache clean-up
    }
  }
}

/// Project sources of workspace items: each app is keyed by its package (else its name),
/// and carries its processed icon (icons/<key>.png) when it has one.
List<NipSource> nipSourcesOf(Iterable<WorkItem> items) => [
  for (final it in items)
    if (it.path != null)
      NipSource(
        File(it.path!),
        key: (it.package?.isNotEmpty ?? false) ? it.package : it.name,
        icon: it.outputPath == null ? null : File(it.outputPath!),
      ),
];

/// Lets the user pick where [file] is saved, through the system create-document dialog.
/// The name is passed as is and no extension filter is used: file_picker's saveFile sniffs the
/// bytes (a zip) and then saves "project.nip (2).zip". Null when cancelled.
Future<String?> createProjectDocument(File file) async {
  try {
    return await _channel.invokeMethod<String>('createDocument', {
      'name': p.basename(file.path),
      'mime': 'application/octet-stream',
      'bytes': await file.readAsBytes(),
    });
  } on PlatformException catch (e) {
    throw NipException(NipError.io, e.message);
  }
}

/// Imports a project after the user chose merge or replace. The project's images are
/// copied into the app's folder and their paths are returned for the Studio. Throws
/// [NipException] before anything is changed when the file is refused.
Future<List<String>> importProjectFile(String path, NipMode mode) async {
  final tmpRoot = await getTemporaryDirectory();
  final temp = Directory(
    p.join(tmpRoot.path, 'nip_import_${DateTime.now().microsecondsSinceEpoch}'),
  )..createSync(recursive: true);
  try {
    final bundle = await readNip(File(path), temp);
    final applied = applyNip(
      bundle: bundle,
      mode: mode,
      currentState: AppState.I.toJson(),
      assetsDir: Directory(p.join(AppPaths.I.root.path, 'project_images')),
    );
    await AppState.I.restoreBackup(jsonEncode(applied.state));
    return applied.images;
  } finally {
    try {
      temp.deleteSync(recursive: true);
    } catch (_) {
      // temporary folder: cleared by the system later
    }
  }
}

/// Copy of a .nip file the app was opened with (from a file manager or an attachment), once.
/// Null when nothing was opened. Throws [NipException] when the file cannot be read.
Future<String?> takeOpenedProject() async {
  if (!Platform.isAndroid) return null;
  try {
    return await _channel.invokeMethod<String>('takeOpenedFile');
  } on PlatformException catch (e) {
    throw NipException(NipError.io, e.message);
  } on MissingPluginException {
    return null;
  }
}

/// Calls [onOpened] when a .nip file arrives while the app is running (a new VIEW intent).
void listenOpenedProject(void Function() onOpened) {
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'openedFile') onOpened();
  });
}
