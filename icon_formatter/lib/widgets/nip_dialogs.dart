import 'package:flutter/material.dart';

import 'n_components.dart';

import '../app/state.dart';
import '../l10n/strings.dart';
import '../screens/premium_screen.dart';
import '../services/nip_project.dart';
import '../services/nip_service.dart';
import '../services/premium_service.dart';
import 'common.dart';

/// Merge or replace, the user's choice before any data changes. Null when cancelled.
Future<NipMode?> askNipMode(BuildContext context) {
  return showDialog<NipMode>(
    context: context,
    builder: (ctx) => AppDialog(
      title: S.nipImportTitle,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(S.nipImportBody),
          const SizedBox(height: 12),
          Text(S.nipReplaceWarn),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(S.btnAnnulla),
        ),
        TextButton(
          key: const ValueKey('nip-replace'),
          onPressed: () => Navigator.of(ctx).pop(NipMode.replace),
          child: Text(S.nipReplace),
        ),
        NPrimaryButton(
          key: const ValueKey('nip-merge'),
          expand: false,
          onPressed: () => Navigator.of(ctx).pop(NipMode.merge),
          label: S.nipMerge,
        ),
      ],
    ),
  );
}

/// Text for a refused project file.
String nipErrorText(NipException e) => switch (e.code) {
  NipError.tooLarge => S.nipErrTooLarge,
  NipError.notZip || NipError.notProject => S.nipErrNotProject,
  NipError.version => S.nipErrVersion,
  NipError.unsafePath => S.nipErrUnsafe,
  NipError.corrupt ||
  NipError.manifest ||
  NipError.unsupported => S.nipErrCorrupt,
  NipError.io => S.nipErrIo,
};

/// Save project (Settings > Backup).
Future<void> saveProjectFlow(BuildContext context) async {
  if (!await requirePremium(context, feature: ProFeature.nipProjects) ||
      !context.mounted) {
    return;
  }
  try {
    final path = await saveProjectFile(
      sources: nipSourcesOf(AppState.I.projectItems?.call() ?? const []),
    );
    if (path != null && context.mounted) showMsg(context, S.nipSaved);
  } on NipException catch (e) {
    if (context.mounted) showMsg(context, nipErrorText(e));
  }
}

/// Opens a project file: asks merge or replace, imports it and queues its images for the Studio.
Future<void> openProjectFlow(BuildContext context, String path) async {
  if (!await requirePremium(context, feature: ProFeature.nipProjects) ||
      !context.mounted) {
    return;
  }
  final mode = await askNipMode(context);
  if (mode == null || !context.mounted) return;
  try {
    final images = await importProjectFile(path, mode);
    AppState.I.pendingProjectImages.addAll(images);
    if (context.mounted) showMsg(context, S.nipImported);
  } on NipException catch (e) {
    if (context.mounted) showMsg(context, nipErrorText(e));
  }
}
