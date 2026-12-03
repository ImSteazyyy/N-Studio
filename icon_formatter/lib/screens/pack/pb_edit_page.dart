import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../app/state.dart';
import '../../workspace/adjust_panel.dart';
import '../../workspace/workspace_controller.dart';
import '../../app/storage.dart';
import '../../app/theme.dart';
import '../../l10n/strings.dart';
import '../../widgets/common.dart';
import '../../widgets/n_components.dart';
import '../../widgets/liquid_glass.dart';
import 'pb_model.dart';
import 'pb_controller.dart';
import 'pb_cut_editor.dart';
import 'pb_treatment_picker.dart';
import '../../app/design_tokens.dart';

/// Edge of the treatment thumbnails, in engine pixels (shown at 60 dp).
const int _kThumbPx = 128;

/// The style "Copy style" keeps for "Paste style": treatment and cut-out settings.
/// Process-wide, like a clipboard, so it survives closing one icon's editor.
class PbIconStyle {
  const PbIconStyle({
    required this.treatment,
    required this.tolerance,
    required this.feather,
  });

  final EditTreatment treatment;
  final double tolerance;
  final double feather;

  static PbIconStyle? copied;
}

/// "Edit icon": pick an image, process it with the pack pipeline,
/// compare Before/After, then confirm (returns the PNG) or cancel (null).
class IconEditPage extends StatefulWidget {
  const IconEditPage({
    super.key,
    required this.controller,
    required this.row,
    this.initialSource,
    this.pickSource,
  });

  final PackBuilderController controller;
  final PbRow row;

  /// Test seams: a source already chosen, and a replacement for the file dialog.
  final String? initialSource;
  final Future<String?> Function()? pickSource;

  @override
  State<IconEditPage> createState() => _IconEditPageState();
}

class _IconEditPageState extends State<IconEditPage> {
  /// The pack's generation settings (same panel as Studio > Personalizza).
  late final WorkspaceController _style = WorkspaceController(
    tag: 'edit',
    mode: AppState.I.packMode,
    packSettings: true,
  );

  /// Thumbnails of the picked image per treatment, rendered on first use.
  /// Cleared when the image or the pack settings change.
  final Map<EditTreatment, Future<Uint8List>> _thumbs = {};

  @override
  void initState() {
    super.initState();
    source = widget.initialSource;
    // a hand-made icon reopens on its source, so the saved edit (mask and feather) loads in the editor
    final saved = source == null
        ? widget.controller.customSource(widget.row)
        : null;
    if (saved != null) {
      source = saved.src;
      treatment = saved.treatment;
    }
    if (source != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _render());
    }
  }

  @override
  void dispose() {
    _style.dispose();
    super.dispose();
  }

  Future<void> _openStyle() async {
    await showAppSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.of(ctx).size.height * 0.80,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpace.xl,
                0,
                AppSpace.xl,
                AppSpace.xs,
              ),
              child: Text(S.stileTitolo, style: UiText.sheetTitle(context)),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpace.xl,
                0,
                AppSpace.xl,
                AppSpace.sm,
              ),
              child: Text(
                S.stileSpiegazioneModifica,
                style: TextStyle(fontSize: AppType.body, color: Palette.text2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.xl,
                0,
                AppSpace.xl,
                AppSpace.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: NSecondaryButton(
                      key: const ValueKey('edit-copy-style'),
                      icon: Icons.copy_rounded,
                      label: S.cutCopyStyle,
                      onPressed: source == null ? null : () => _copyStyle(),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: NSecondaryButton(
                      key: const ValueKey('edit-paste-style'),
                      icon: Icons.content_paste_rounded,
                      label: S.cutPasteStyle,
                      onPressed: working || PbIconStyle.copied == null
                          ? null
                          : () {
                              Navigator.pop(ctx);
                              _pasteStyle();
                            },
                    ),
                  ),
                ],
              ),
            ),
            Expanded(child: AdjustPanel(c: _style)),
          ],
        ),
      ),
    );
    // the new settings apply to the icon right away
    _thumbs.clear();
    await _render();
  }

  String? source;
  EditTreatment treatment = EditTreatment.auto;
  Uint8List? result;
  bool working = false;
  String? error;
  int _seq = 0;

  /// Cut-out tolerance and feather of the last editor change (for "Copy style").
  double? _tolerance;
  double _feather = 0;

  /// Bumped on paste so the cut-out editor reopens with the pasted style.
  int _editRev = 0;

  /// Erase or Restore is selected in the cut-out editor: the page holds still.
  bool _drawing = false;

  void _copyStyle() {
    final t =
        _tolerance ??
        widget.controller.editSettings(EditTreatment.auto).segment.tolerance;
    PbIconStyle.copied = PbIconStyle(
      treatment: treatment,
      tolerance: t,
      feather: _feather,
    );
    setState(() {});
  }

  Future<void> _pasteStyle() async {
    final c = PbIconStyle.copied;
    if (c == null) return;
    setState(() {
      treatment = c.treatment;
      _tolerance = c.tolerance;
      _feather = c.feather;
      _editRev++;
      _drawing = false;
    });
    await _render();
  }

  Future<String?> _chooseFile() async {
    final r = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
    );
    return r?.files.single.path;
  }

  Future<void> _pickImage() async {
    final path = await (widget.pickSource ?? _chooseFile)();
    if (path == null) return;
    // the picked file may be a temporary copy: keep our own one
    final dest = p.join(
      await AppPaths.I.workDir('edit'),
      'source${p.extension(path).toLowerCase()}',
    );
    await File(path).copy(dest);
    setState(() {
      source = dest;
      _thumbs.clear();
    });
    await _render();
  }

  Future<void> _openManualCut(dynamic autoSettings) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CutEditorPage(
          api: RustCutEditorApi(path: source!, settings: autoSettings),
          initialTolerance: _tolerance ?? autoSettings.segment.tolerance,
          initialFeather: _feather,
          onCommitted: () => _render(),
          onStyle: (t, f) {
            _tolerance = t;
            _feather = f;
          },
        ),
      ),
    );
  }

  Future<void> _render() async {
    if (source == null) return;
    final seq = ++_seq;
    setState(() {
      working = true;
      error = null;
    });
    try {
      final png = await widget.controller.renderEdit(
        source!,
        treatment,
        toleranceOverride: _tolerance,
      );
      if (!mounted || seq != _seq) return;
      setState(() => result = png);
    } catch (e) {
      if (mounted && seq == _seq) setState(() => error = S.errore(e));
    } finally {
      if (mounted && seq == _seq) setState(() => working = false);
    }
  }

  Future<Uint8List> _thumb(EditTreatment t) => _thumbs.putIfAbsent(
    t,
    () => widget.controller.renderEditThumb(source!, t, _kThumbPx),
  );

  /// No image yet: a muted placeholder and the hint, no before/after split.
  Widget _emptyPreview() => Center(
    // the box is 2.9:1, so the hint is a caption-size line and the padding is tight
    child: Padding(
      padding: const EdgeInsets.all(AppSpace.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Palette.fg.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Icon(Icons.image_outlined, size: 20, color: Palette.text3),
          ),
          const SizedBox(height: AppSpace.sm),
          Text(
            S.pbScegliImmagineHint,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: AppType.label, color: Palette.text2),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final current = widget.controller.generatedById(row.generatedId);
    final before = current ?? row.original;
    // the cut-out editor needs the cut-out cache: it is where edits are saved
    final autoSettings = source == null
        ? null
        : widget.controller.editSettings(EditTreatment.auto);
    final cutDir = autoSettings?.cutCacheDir;
    final cutEditable =
        source != null && treatment == EditTreatment.auto && cutDir != null;
    return Scaffold(
      body: Backdrop(
        child: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: ListView(
                  // a vertical brush stroke must not scroll the page (see CutEditor.onDrawing)
                  physics: _drawing
                      ? const NeverScrollableScrollPhysics()
                      : null,
                  // the end padding keeps the last card clear of the pinned bar
                  padding: const EdgeInsets.fromLTRB(
                    AppSpace.lg,
                    AppSpace.xs,
                    AppSpace.lg,
                    NPrimaryButton.height + AppSpace.lg,
                  ),
                  children: [
                    LargeHeader(
                      S.pbModificaIcona,
                      subtitle:
                          '${row.original.title}${row.original.package.isEmpty ? '' : ' · ${row.original.package}'}',
                      onBack: () => Navigator.pop(context),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 400),
                        child: AspectRatio(
                          aspectRatio: source == null ? 2.9 : 1.9,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(AppRadius.lg),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (source == null)
                                  _emptyPreview()
                                else
                                  BeforeAfter(
                                    key: const ValueKey('edit-before-after'),
                                    before: Padding(
                                      padding: const EdgeInsets.all(
                                        AppSpace.md,
                                      ),
                                      child: IconImage(
                                        bytes: before.bytes,
                                        path: before.path,
                                      ),
                                    ),
                                    after: Padding(
                                      padding: const EdgeInsets.all(
                                        AppSpace.md,
                                      ),
                                      child: result == null
                                          ? Center(
                                              child: Text(
                                                S.pbScegliImmagineHint,
                                                textAlign: TextAlign.center,
                                                style: TextStyle(
                                                  color: Palette.text3,
                                                ),
                                              ),
                                            )
                                          : IconImage(bytes: result),
                                    ),
                                  ),
                                if (working)
                                  const Center(
                                    child: CircularProgressIndicator(),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (source != null &&
                        treatment == EditTreatment.auto &&
                        cutDir == null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpace.xs),
                        child: Text(
                          S.cutNoCache,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: AppType.label,
                            color: Palette.text2,
                          ),
                        ),
                      ),
                    if (error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpace.sm),
                        child: Text(
                          error!,
                          style: TextStyle(
                            color: Palette.danger,
                            fontSize: AppType.label,
                          ),
                        ),
                      ),
                    const SizedBox(height: AppSpace.md),
                    Row(
                      children: [
                        Expanded(
                          child: NSecondaryButton(
                            key: const ValueKey('edit-pick'),
                            icon: Icons.photo_library_outlined,
                            label: source == null
                                ? S.pbScegliImmagine
                                : S.pbCambiaImmagine,
                            expand: true,
                            onPressed: working ? null : _pickImage,
                          ),
                        ),
                        const SizedBox(width: AppSpace.md),
                        Expanded(
                          child: NSecondaryButton(
                            key: const ValueKey('edit-style'),
                            icon: Icons.tune_rounded,
                            label: S.stile,
                            expand: true,
                            onPressed: working ? null : _openStyle,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpace.sm),
                    NSecondaryButton(
                      key: const ValueKey('edit-manual-cut'),
                      icon: Icons.cleaning_services_outlined,
                      label: S.cutManualBtn,
                      expand: true,
                      onPressed: (!cutEditable || working)
                          ? null
                          : () => _openManualCut(autoSettings!),
                    ),
                    const SizedBox(height: AppSpace.md),
                    NSectionHeader(S.pbEditComeAppare),
                    if (source == null) ...[
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        S.ux1bPickFirst,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppType.label,
                          color: Palette.text2,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpace.sm),
                    TreatmentPicker(
                      enabled: source != null,
                      value: treatment,
                      thumbnail: source == null ? null : _thumb,
                      onChanged: (v) {
                        setState(() => treatment = v);
                        _render();
                      },
                    ),
                  ],
                ),
              ),
              // confirm and cancel stay in view while the options scroll
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.lg,
                  AppSpace.sm,
                  AppSpace.lg,
                  AppSpace.lg,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SizedBox(
                        height: NPrimaryButton.height,
                        child: NSecondaryButton(
                          key: const ValueKey('edit-cancel'),
                          label: S.annulla,
                          expand: true,
                          onPressed: () => Navigator.pop(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpace.md),
                    Expanded(
                      child: NPrimaryButton(
                        key: const ValueKey('edit-confirm'),
                        icon: Icons.check_rounded,
                        label: S.pbConfermaSostituzione,
                        onPressed: result == null || working
                            ? null
                            : () => Navigator.pop(context, result),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
