import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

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
import '../../widgets/liquid_glass.dart';
import '../../widgets/n_components.dart';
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
    this.renderOverride,
    this.detectTransparentOverride,
  });

  final PackBuilderController controller;
  final PbRow row;

  /// Test seams: a source already chosen, and a replacement for the file dialog.
  final String? initialSource;
  final Future<String?> Function()? pickSource;
  final Future<Uint8List> Function(
    String source,
    EditTreatment treatment, {
    double? toleranceOverride,
    bool? dark,
  })?
  renderOverride;
  final Future<bool> Function(String path)? detectTransparentOverride;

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
    // Fallback to the existing app/pack icon so Edit never opens on an empty screen.
    if (source == null) {
      final origPath = widget.row.original.path;
      final genPath = widget.controller
          .generatedById(widget.row.generatedId)
          ?.path;
      if (origPath != null &&
          origPath.isNotEmpty &&
          File(origPath).existsSync()) {
        source = origPath;
      } else if (genPath != null &&
          genPath.isNotEmpty &&
          File(genPath).existsSync()) {
        source = genPath;
      }
    }
    if (source != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_inspectSourceTransparency(source!));
        _render();
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_loadExistingIconBytes());
      });
    }
  }

  Future<void> _loadExistingIconBytes() async {
    final bytes =
        widget.row.original.bytes ??
        widget.controller.generatedById(widget.row.generatedId)?.bytes;
    if (bytes == null || bytes.isEmpty || !AppPaths.ready) return;
    try {
      final dir = await AppPaths.I.workDir('edit');
      final f = File(
        p.join(
          dir,
          'src_${widget.row.original.id.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '_')}.png',
        ),
      );
      await f.writeAsBytes(bytes, flush: true);
      if (!mounted || source != null) return;
      setState(() => source = f.path);
      unawaited(_inspectSourceTransparency(f.path));
      await _render();
    } catch (_) {}
  }

  Future<void> _inspectSourceTransparency(String path) async {
    try {
      final transparent = widget.detectTransparentOverride != null
          ? await widget.detectTransparentOverride!(path)
          : await detectTransparentPngBytes(await File(path).readAsBytes());
      if (!mounted || source != path) return;
      setState(() => _sourceTransparent = transparent);
    } catch (_) {
      if (mounted && source == path) {
        setState(() => _sourceTransparent = false);
      }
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

  /// True when the picked image already has real transparent background.
  bool _sourceTransparent = false;

  /// Active plate polarity previewed in the editor (null = follows app theme).
  bool? _plateDark;

  /// Dashed safe-area guide over the "After" icon preview.
  bool _showSafeArea = true;

  bool _effectiveDark(BuildContext context) =>
      _plateDark ?? Theme.of(context).brightness == Brightness.dark;

  /// Cut-out tolerance and feather of the last editor change (for "Copy style").
  double? _tolerance;
  double _feather = 0;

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
      _sourceTransparent = false;
      _thumbs.clear();
    });
    await _inspectSourceTransparency(dest);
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
    final dark = mounted ? _effectiveDark(context) : null;
    try {
      final png = widget.renderOverride != null
          ? await widget.renderOverride!(
              source!,
              treatment,
              toleranceOverride: _tolerance,
              dark: dark,
            )
          : await widget.controller.renderEdit(
              source!,
              treatment,
              toleranceOverride: _tolerance,
              dark: dark,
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
    () {
      final dark = mounted ? _effectiveDark(context) : null;
      if (widget.renderOverride != null) {
        return widget.renderOverride!(
          source!,
          t,
          toleranceOverride: _tolerance,
          dark: dark,
        );
      }
      return widget.controller.renderEditThumb(
        source!,
        t,
        _kThumbPx,
        dark: dark,
      );
    },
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
    final autoSettings = (source == null || widget.renderOverride != null)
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
                                          : Stack(
                                              fit: StackFit.expand,
                                              children: [
                                                IconImage(bytes: result),
                                                if (_showSafeArea)
                                                  IgnorePointer(
                                                    child: CustomPaint(
                                                      key: const ValueKey(
                                                        'edit-safe-area-overlay',
                                                      ),
                                                      painter:
                                                          _EditSafeAreaPainter(
                                                            color: context
                                                                .tokens
                                                                .text
                                                                .withValues(
                                                                  alpha: 0.45,
                                                                ),
                                                          ),
                                                    ),
                                                  ),
                                              ],
                                            ),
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
                    if (source != null) ...[
                      const SizedBox(height: AppSpace.sm),
                      Wrap(
                        alignment: WrapAlignment.center,
                        spacing: AppSpace.xs,
                        runSpacing: AppSpace.xs,
                        children: [
                          if (_sourceTransparent)
                            Container(
                              key: const ValueKey('edit-transparent-chip'),
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpace.md,
                                vertical: AppSpace.xs,
                              ),
                              decoration: BoxDecoration(
                                color: context.tokens.ok.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.check_circle_outline_rounded,
                                    size: 14,
                                    color: context.tokens.ok,
                                  ),
                                  const SizedBox(width: AppSpace.xs),
                                  Flexible(
                                    child: Text(
                                      S.editPngTrasparenteChip,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: AppType.label,
                                        fontWeight: FontWeight.w600,
                                        color: context.tokens.text,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          _EditorToggleChip(
                            key: const ValueKey('edit-plate-polarity'),
                            icon: _effectiveDark(context)
                                ? Icons.dark_mode_outlined
                                : Icons.light_mode_outlined,
                            label: _effectiveDark(context)
                                ? S.editPiattoScuro
                                : S.editPiattoChiaro,
                            active: false,
                            onTap: working
                                ? null
                                : () {
                                    setState(() {
                                      _plateDark = !_effectiveDark(context);
                                      _thumbs.clear();
                                    });
                                    _render();
                                  },
                          ),
                          _EditorToggleChip(
                            key: const ValueKey('edit-safe-area-toggle'),
                            icon: Icons.grid_goldenratio_rounded,
                            label: S.editAreaSicura,
                            active: _showSafeArea,
                            onTap: () =>
                                setState(() => _showSafeArea = !_showSafeArea),
                          ),
                        ],
                      ),
                    ],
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
                        child: Container(
                          key: const ValueKey('edit-error-box'),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.md,
                            vertical: AppSpace.sm,
                          ),
                          decoration: BoxDecoration(
                            color: context.tokens.danger.withValues(
                              alpha: 0.12,
                            ),
                            borderRadius: BorderRadius.circular(AppRadius.md),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  error!,
                                  style: TextStyle(
                                    color: Palette.danger,
                                    fontSize: AppType.label,
                                  ),
                                ),
                              ),
                              if (source != null) ...[
                                const SizedBox(width: AppSpace.sm),
                                NSecondaryButton(
                                  key: const ValueKey('edit-retry'),
                                  icon: Icons.refresh_rounded,
                                  label: S.editRiprova,
                                  onPressed: working ? null : _render,
                                ),
                              ],
                            ],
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
                            label: S.editStileDelPack,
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
                    ] else ...[
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        S.editInquadraturaNota,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppType.caption,
                          color: context.tokens.text2,
                        ),
                      ),
                    ],
                    const SizedBox(height: AppSpace.sm),
                    TreatmentPicker(
                      enabled: source != null,
                      value: treatment,
                      promotePlaceOnly: _sourceTransparent,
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

/// Fast, pure-Dart check to surface the "Transparent PNG · cut-out skipped" chip
/// in the Editor UI. Matches the Phase 2 rules:
/// - All-opaque RGBA (alpha == 255 everywhere) -> false
/// - Pre-plated rounded tile (only 4 tiny corners transparent, 4 side midpoints opaque) -> false
/// - Real transparent background (floating subject or touching 1-2 sides) -> true
Future<bool> detectTransparentPngBytes(Uint8List bytes) async {
  try {
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 64,
      targetHeight: 64,
    );
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final bd = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bd == null) return false;
      final w = image.width;
      final h = image.height;
      final px = bd.buffer.asUint8List();
      var transparent = 0;
      var opaque = 0;
      final total = w * h;
      for (var i = 0; i < px.length; i += 4) {
        final a = px[i + 3];
        if (a <= 16) {
          transparent++;
        } else if (a >= 200) {
          opaque++;
        }
      }
      if (opaque == 0) return false;
      final transRatio = transparent / total;
      if (transRatio < 0.10) return false;

      // Perimeter transparency (outer 2 px ring)
      var ringTotal = 0;
      var ringTrans = 0;
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          if (x < 2 || x >= w - 2 || y < 2 || y >= h - 2) {
            ringTotal++;
            if (px[(y * w + x) * 4 + 3] <= 16) ringTrans++;
          }
        }
      }
      final ringRatio = ringTotal == 0 ? 0.0 : ringTrans / ringTotal;
      if (ringRatio < 0.35) return false;

      // Reject closed pre-plated rounded tiles: if all 4 edge midpoints are
      // solid opaque (alpha >= 200) at 4px inset while corners are transparent,
      // it is a closed plate rather than a free-floating transparent subject.
      bool sideSolid(int x0, int y0, int x1, int y1) {
        var count = 0;
        var solid = 0;
        for (var y = y0; y <= y1; y++) {
          for (var x = x0; x <= x1; x++) {
            count++;
            if (px[(y * w + x) * 4 + 3] >= 200) solid++;
          }
        }
        return count > 0 && solid / count >= 0.85;
      }

      final midA = (w * 0.35).round();
      final midB = (w * 0.65).round();
      final inLo = (w * 0.08).round();
      final inHi = (w * 0.18).round();
      final topSolid = sideSolid(midA, inLo, midB, inHi);
      final botSolid = sideSolid(midA, h - 1 - inHi, midB, h - 1 - inLo);
      final leftSolid = sideSolid(inLo, midA, inHi, midB);
      final rightSolid = sideSolid(w - 1 - inHi, midA, w - 1 - inLo, midB);
      if (topSolid && botSolid && leftSolid && rightSolid && transRatio < 0.34) {
        return false;
      }
      return true;
    } finally {
      image.dispose();
    }
  } catch (_) {
    return false;
  }
}

class _EditorToggleChip extends StatelessWidget {
  const _EditorToggleChip({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Material(
      color: active ? t.on : t.control,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.md,
            vertical: AppSpace.xs,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: active ? Border.all(color: t.on) : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: active ? t.onOn : t.text2),
              const SizedBox(width: AppSpace.xs),
              Text(
                label,
                style: TextStyle(
                  fontSize: AppType.label,
                  fontWeight: FontWeight.w600,
                  color: active ? t.onOn : t.text,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EditSafeAreaPainter extends CustomPainter {
  const _EditSafeAreaPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final box = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: side,
      height: side,
    );
    // Inscribed safe area matching the plate safe-margin proportion (~14% inset).
    final safe = box.deflate(side * 0.14);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    const dash = 5.0;
    const gap = 3.5;
    void dashedLine(Offset a, Offset b) {
      final total = (b - a).distance;
      final dir = (b - a) / total;
      var d = 0.0;
      while (d < total) {
        final end = (d + dash).clamp(0.0, total);
        canvas.drawLine(a + dir * d, a + dir * end, paint);
        d += dash + gap;
      }
    }

    dashedLine(safe.topLeft, safe.topRight);
    dashedLine(safe.topRight, safe.bottomRight);
    dashedLine(safe.bottomRight, safe.bottomLeft);
    dashedLine(safe.bottomLeft, safe.topLeft);
  }

  @override
  bool shouldRepaint(covariant _EditSafeAreaPainter oldDelegate) =>
      oldDelegate.color != color;
}
