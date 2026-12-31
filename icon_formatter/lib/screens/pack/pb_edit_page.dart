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
import '../../services/export_service.dart';
import '../../services/foreground_store.dart';
import '../../widgets/common.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/menu_sheet.dart';
import '../../widgets/n_components.dart';
import '../../widgets/secondary_dock.dart';
import 'pb_model.dart';
import 'pb_controller.dart';
import 'pb_cut_editor.dart';
import 'pb_treatment_picker.dart';
import '../../app/design_tokens.dart';

/// Result returned when confirming an edit in [IconEditPage].
class IconEditResult {
  const IconEditResult({required this.png, this.glyphScale});

  final Uint8List png;
  final double? glyphScale;
}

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

/// "Edit icon": unified icon editor. Pick or start from the user's own icon,
/// adjust per-icon symbol scale, style/plate, cut-out, replacements, variants,
/// rename/exclude/reset, single PNG export, and explicit on-click Auto counterparts.
class IconEditPage extends StatefulWidget {
  const IconEditPage({
    super.key,
    required this.controller,
    required this.row,
    this.initialSource,
    this.pickSource,
    this.renderOverride,
    this.detectTransparentOverride,
    this.onChoosePackIcon,
    this.onReuseForOthers,
    this.onRefineCutout,
    this.onRename,
    this.onToggleExclude,
    this.onRestoreCustom,
    this.onPickVariant,
    this.onGenerateFromApp,
    this.onAutoCounterparts,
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
    double? glyphScaleOverride,
    bool? dark,
  })?
  renderOverride;
  final Future<bool> Function(String path)? detectTransparentOverride;

  /// Optional unified-editor actions wired by PackBuilderScreen.
  final Future<PbIcon?> Function()? onChoosePackIcon;
  final Future<void> Function()? onReuseForOthers;
  final Future<void> Function()? onRefineCutout;
  final Future<void> Function()? onRename;
  final Future<void> Function()? onToggleExclude;
  final Future<void> Function()? onRestoreCustom;
  final Future<void> Function()? onPickVariant;
  final Future<void> Function(bool dark)? onGenerateFromApp;
  final Future<void> Function(bool dark)? onAutoCounterparts;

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
  final Map<EditTreatment, Uint8List> _cachedThumbs = {};
  final Map<EditTreatment, int> _thumbHashes = {};
  Timer? _scaleDebounce;
  bool _usingCustomSource = false;
  PbIcon? _pickedPackIcon;

  @override
  void initState() {
    super.initState();
    _defaultScale = widget.controller.defaultEditGlyphScale();
    _glyphScale = widget.controller.customGlyphScale(widget.row);
    source = widget.initialSource;
    if (source != null) {
      _usingCustomSource = true;
    }
    // Priority 1: user's custom or Studio icon source (keeping mask/feather/scale).
    final saved = source == null
        ? widget.controller.customSource(widget.row)
        : null;
    if (saved != null) {
      source = saved.src;
      treatment = saved.treatment;
      _usingCustomSource = true;
    }
    // Priority 2: app original/base icon when no custom/Studio icon is set.
    if (source == null) {
      final origPath = widget.row.original.path;
      if (origPath != null &&
          origPath.isNotEmpty &&
          File(origPath).existsSync()) {
        source = origPath;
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
    // Prefer the user's original icon bytes; never fall back to the pack base
    // unless the original icon is completely absent.
    final origBytes = widget.row.original.bytes;
    final bytes = (origBytes != null && origBytes.isNotEmpty)
        ? origBytes
        : widget.controller.generatedById(widget.row.generatedId)?.bytes;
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
    _scaleDebounce?.cancel();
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
    _thumbHashes.clear();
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

  /// Per-icon symbol scale override (null = pack default, never touches other icons).
  double? _glyphScale;
  double _defaultScale = 0.72;
  /// True while the user is actively dragging the Symbol scale slider.
  bool _draggingScale = false;
  /// Unplated clean glyph bytes (transparent background, no Lucent plate) so
  /// continuous live drag scales ONLY the glyph on top of a fixed Lucent plate.
  Uint8List? _liveGlyphBytes;
  String? _liveGlyphSource;

  /// Controls whether the unified extra tools section is expanded.
  bool _moreOpen = false;

  /// Selected calendar day preview when the app has dynamic calendar days.
  PbIcon? _selectedCalendarDay;

  bool _effectiveDark(BuildContext context) =>
      _plateDark ?? Theme.of(context).brightness == Brightness.dark;

  Future<void> _exportSinglePng() async {
    Uint8List? bytes = result;
    if (bytes == null) {
      final g = widget.controller.generatedById(widget.row.generatedId);
      if (g?.bytes != null && g!.bytes!.isNotEmpty) {
        bytes = g.bytes;
      } else if (g?.path != null && File(g!.path!).existsSync()) {
        bytes = await File(g.path!).readAsBytes();
      } else if (widget.row.original.bytes != null) {
        bytes = widget.row.original.bytes;
      } else if (widget.row.original.path != null &&
          File(widget.row.original.path!).existsSync()) {
        bytes = await File(widget.row.original.path!).readAsBytes();
      }
    }
    if (bytes == null || !mounted) return;
    final safeName = widget.controller
        .nameOf(widget.row)
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .trim();
    final res = await ExportService.saveSingle(
      bytes,
      '${safeName.isEmpty ? 'icon' : safeName}.png',
    );
    if (!mounted || res == null) return;
    showMsg(context, S.editEsportataPng);
  }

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
    // Use a unique copy name so Flutter's image cache never serves a stale image.
    final dest = p.join(
      await AppPaths.I.workDir('edit'),
      'source_${DateTime.now().millisecondsSinceEpoch}${p.extension(path).toLowerCase()}',
    );
    await File(path).copy(dest);
    try {
      FileImage(File(dest)).evict();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      source = dest;
      _usingCustomSource = true;
      _pickedPackIcon = null;
      _tolerance = null;
      _feather = 0;
      _sourceTransparent = false;
      _thumbs.clear();
      _thumbHashes.clear();
    });
    await _inspectSourceTransparency(dest);
    await _render();
  }

  Future<void> _pickFromPack() async {
    if (widget.onChoosePackIcon == null) return;
    final picked = await widget.onChoosePackIcon!();
    if (picked == null || !mounted) return;
    String? nextPath;
    final baseDir = AppPaths.ready
        ? await AppPaths.I.workDir('edit')
        : Directory.systemTemp.path;
    if (picked.path != null &&
        picked.path!.isNotEmpty &&
        File(picked.path!).existsSync()) {
      final dest = p.join(
        baseDir,
        'packpick_${DateTime.now().millisecondsSinceEpoch}${p.extension(picked.path!).toLowerCase()}',
      );
      await File(picked.path!).copy(dest);
      nextPath = dest;
    } else if (picked.bytes != null && picked.bytes!.isNotEmpty) {
      final dest = p.join(
        baseDir,
        'packpick_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await File(dest).writeAsBytes(picked.bytes!, flush: true);
      nextPath = dest;
    }
    if (nextPath == null || !mounted) return;
    try {
      FileImage(File(nextPath)).evict();
    } catch (_) {}
    setState(() {
      source = nextPath;
      _usingCustomSource = true;
      _pickedPackIcon = picked;
      treatment = EditTreatment.auto;
      _tolerance = null;
      _feather = 0;
      _sourceTransparent = false;
      result = picked.bytes;
      _thumbs.clear();
      _thumbHashes.clear();
    });
    unawaited(_inspectSourceTransparency(nextPath));
    await _render();
  }

  Future<void> _generateFromAppAndReload(bool dark) async {
    if (widget.onGenerateFromApp == null) return;
    await widget.onGenerateFromApp!(dark);
    if (!mounted) return;
    final gen = widget.controller.generatedById(widget.row.generatedId);
    final orig = widget.row.original;
    String? nextPath;
    final baseDir = AppPaths.ready
        ? await AppPaths.I.workDir('edit')
        : Directory.systemTemp.path;
    final srcPath = gen?.path ?? orig.path;
    final srcBytes = gen?.bytes ?? orig.bytes;
    if (srcPath != null && srcPath.isNotEmpty && File(srcPath).existsSync()) {
      final dest = p.join(
        baseDir,
        'fromapp_${DateTime.now().millisecondsSinceEpoch}${p.extension(srcPath).toLowerCase()}',
      );
      await File(srcPath).copy(dest);
      nextPath = dest;
    } else if (srcBytes != null && srcBytes.isNotEmpty) {
      final dest = p.join(
        baseDir,
        'fromapp_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await File(dest).writeAsBytes(srcBytes, flush: true);
      nextPath = dest;
    }
    if (nextPath == null || !mounted) return;
    try {
      FileImage(File(nextPath)).evict();
    } catch (_) {}
    setState(() {
      source = nextPath;
      _usingCustomSource = true;
      _pickedPackIcon = null;
      treatment = EditTreatment.auto;
      _tolerance = null;
      _feather = 0;
      _thumbs.clear();
      _thumbHashes.clear();
    });
    unawaited(_inspectSourceTransparency(nextPath));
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

  Future<void> _ensureLiveGlyph(String path) async {
    if (_liveGlyphSource == path && _liveGlyphBytes != null) return;
    try {
      final raw = await File(path).readAsBytes();
      final cleaned = await widget.controller.stripPreBakedLucentPlate(raw);
      if (!mounted || source != path) return;
      await precacheImage(MemoryImage(cleaned), context);
      if (!mounted || source != path) return;
      setState(() {
        _liveGlyphSource = path;
        _liveGlyphBytes = cleaned;
      });
    } catch (_) {}
  }

  Future<void> _render() async {
    if (source == null) return;
    final currentSource = source!;
    unawaited(_ensureLiveGlyph(currentSource));
    final seq = ++_seq;
    setState(() {
      working = true;
      error = null;
    });
    final dark = mounted ? _effectiveDark(context) : null;
    try {
      final png = widget.renderOverride != null
          ? await widget.renderOverride!(
              currentSource,
              treatment,
              toleranceOverride: _tolerance,
              glyphScaleOverride: _glyphScale,
              dark: dark,
            )
          : await widget.controller.renderEdit(
              currentSource,
              treatment,
              toleranceOverride: _tolerance,
              glyphScaleOverride: _glyphScale,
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
    () async {
      final dark = mounted ? _effectiveDark(context) : null;
      final bytes = widget.renderOverride != null
          ? await widget.renderOverride!(
              source!,
              t,
              toleranceOverride: _tolerance,
              glyphScaleOverride: _glyphScale,
              dark: dark,
            )
          : await widget.controller.renderEditThumb(
              source!,
              t,
              _kThumbPx,
              glyphScaleOverride: _glyphScale,
              dark: dark,
            );
      final h = Object.hashAll(bytes.take(256)) ^ bytes.length;
      _cachedThumbs[t] = bytes;
      if (mounted && _thumbHashes[t] != h) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _thumbHashes[t] = h);
        });
      }
      return bytes;
    },
  );

  /// No image yet: a muted placeholder and the hint, no before/after split.
  Widget _emptyPreview() => Center(
    child: Padding(
      padding: const EdgeInsets.all(AppSpace.xs),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: Palette.fg.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Icon(Icons.image_outlined, size: 18, color: Palette.text3),
            ),
            const SizedBox(height: 4),
            Text(
              S.pbScegliImmagineHint,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: AppType.caption, color: Palette.text2),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _buildMoreSection(
    BuildContext context, {
    required PbRow row,
    required dynamic autoSettings,
    required bool cutEditable,
    required bool hasCutoutMaster,
    required bool customized,
  }) {
    final t = context.tokens;
    final base = widget.controller.generatedById(row.baseGeneratedId);
    final chosenVar = widget.controller.chosenVariant(row);
    final extras = widget.controller.variantPaths(row);
    final days = widget.controller.calendarDaysOf(row);
    final hasSource = row.original.path != null || row.original.bytes != null;
    final excluded = row.excluded;
    final dark = _effectiveDark(context);

    Widget groupCard(List<Widget> children, {Key? key}) => Container(
      key: key,
      decoration: BoxDecoration(
        color: t.card,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: AppSpace.lg,
                endIndent: AppSpace.lg,
                color: t.text3.withValues(alpha: 0.14),
              ),
            children[i],
          ],
        ],
      ),
    );

    Widget actionTile({
      Key? key,
      required IconData icon,
      required String title,
      String? subtitle,
      VoidCallback? onTap,
    }) => Material(
      color: Colors.transparent,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.lg,
            vertical: AppSpace.md,
          ),
          child: Row(
            children: [
              Icon(icon, size: 20, color: onTap == null ? t.text3 : t.text),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: AppType.body,
                        fontWeight: FontWeight.w500,
                        color: onTap == null ? t.text3 : t.text,
                      ),
                    ),
                    if (subtitle != null && subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: AppType.caption,
                          color: t.text2,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, size: 18, color: t.text3),
            ],
          ),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: AppSpace.sm),
        // Details moved out of the hero area into More: Matched via, package, status, Safe area.
        Container(
          key: const ValueKey('edit-details-card'),
          padding: const EdgeInsets.all(AppSpace.md),
          decoration: BoxDecoration(
            color: t.card,
            borderRadius: BorderRadius.circular(AppRadius.card),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${S.editMatchedVia}: ${row.reason.trim().isNotEmpty ? row.reason.trim() : (customized ? S.pbIconaPersonalizzata : S.pbNessunaIcona)}',
                softWrap: true,
                style: TextStyle(
                  fontSize: AppType.label,
                  color: t.text,
                  height: 1.3,
                ),
              ),
              if (row.original.package.isNotEmpty) ...[
                const SizedBox(height: AppSpace.xxs),
                Text(
                  row.original.package,
                  softWrap: true,
                  style: TextStyle(
                    fontSize: AppType.caption,
                    color: t.text2,
                  ),
                ),
              ],
              if (_sourceTransparent || source != null) ...[
                const SizedBox(height: AppSpace.sm),
                Wrap(
                  spacing: AppSpace.xs,
                  runSpacing: AppSpace.xs,
                  children: [
                    if (source != null && _sourceTransparent)
                      Container(
                        key: const ValueKey('edit-transparent-chip'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.md,
                          vertical: AppSpace.xs,
                        ),
                        decoration: BoxDecoration(
                          color: t.ok.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.check_circle_outline_rounded,
                              size: 14,
                              color: t.ok,
                            ),
                            const SizedBox(width: AppSpace.xs),
                            Flexible(
                              child: Text(
                                S.editPngTrasparenteChip,
                                softWrap: true,
                                style: TextStyle(
                                  fontSize: AppType.label,
                                  fontWeight: FontWeight.w600,
                                  color: t.text,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (source != null)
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
            ],
          ),
        ),
        const SizedBox(height: AppSpace.sm),
        // Cutout & Refine
        groupCard([
          actionTile(
            key: const ValueKey('edit-manual-cut'),
            icon: Icons.cleaning_services_outlined,
            title: S.cutManualBtn,
            subtitle: cutEditable ? null : S.cutNoCache,
            onTap: (!cutEditable || working)
                ? null
                : () => _openManualCut(autoSettings!),
          ),
          if (hasCutoutMaster && widget.onRefineCutout != null)
            actionTile(
              key: const ValueKey('edit-refine-cutout'),
              icon: Icons.auto_fix_normal_rounded,
              title: S.pbRaffinaCutout,
              subtitle: S.pbRaffinaCutoutSub,
              onTap: working ? null : () => widget.onRefineCutout!(),
            ),
        ]),
        const SizedBox(height: AppSpace.sm),
        // Replace, Reuse & Export PNG
        groupCard(
          [
            if (widget.onChoosePackIcon != null)
              actionTile(
                key: const ValueKey('edit-choose-pack-icon'),
                icon: Icons.grid_view_rounded,
                title: S.btnScegliIcona,
                subtitle: S.ux1bSubChoose,
                onTap: working ? null : _pickFromPack,
              ),
            if (hasSource && widget.onGenerateFromApp != null)
              actionTile(
                key: const ValueKey('edit-generate-from-app'),
                icon: Icons.auto_fix_high_rounded,
                title: S.pbCreaDallApp,
                subtitle: S.pbCreaDallAppSub,
                onTap: working ? null : () => _generateFromAppAndReload(dark),
              ),
            if (widget.onReuseForOthers != null)
              actionTile(
                key: const ValueKey('edit-reuse-others'),
                icon: Icons.layers_outlined,
                title: S.pack2UsaPerAltre,
                subtitle: S.ux1bSubReuse,
                onTap: working ? null : () => widget.onReuseForOthers!(),
              ),
            actionTile(
              key: const ValueKey('edit-save-png'),
              icon: Icons.download_rounded,
              title: S.editSalvaPngSingola,
              onTap: (result == null &&
                      widget.controller.generatedById(row.generatedId) == null &&
                      !hasSource)
                  ? null
                  : _exportSinglePng,
            ),
          ],
          key: const ValueKey('edit-replace-group'),
        ),
        // Variants & calendar days
        if (base != null || extras.isNotEmpty || widget.onPickVariant != null) ...[
          const SizedBox(height: AppSpace.sm),
          Container(
            key: const ValueKey('edit-variants-card'),
            padding: const EdgeInsets.all(AppSpace.md),
            decoration: BoxDecoration(
              color: t.card,
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  S.pack2Varianti,
                  style: TextStyle(
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w600,
                    color: t.text2,
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: AppSpace.sm,
                  runSpacing: AppSpace.sm,
                  children: [
                    if (base != null)
                      InkWell(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        onTap: () {
                          widget.controller.chooseVariant(row, null);
                          setState(() {});
                        },
                        child: Container(
                          padding: const EdgeInsets.all(AppSpace.xs),
                          decoration: BoxDecoration(
                            color: chosenVar == null
                                ? t.control
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(AppRadius.md),
                          ),
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              base.image(size: 44),
                              if (chosenVar == null)
                                Positioned(
                                  top: -3,
                                  right: -3,
                                  child: Icon(
                                    Icons.check_circle_rounded,
                                    size: 16,
                                    color: t.text,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    for (final vPath in extras)
                      Tooltip(
                        message: S.pack2VarianteTogli,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          onTap: () {
                            widget.controller.chooseVariant(row, vPath);
                            setState(() {});
                          },
                          onLongPress: () {
                            widget.controller.removeVariant(row, vPath);
                            setState(() {});
                          },
                          child: Container(
                            padding: const EdgeInsets.all(AppSpace.xs),
                            decoration: BoxDecoration(
                              color: chosenVar == vPath
                                  ? t.control
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(AppRadius.md),
                            ),
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                SizedBox(
                                  width: 44,
                                  height: 44,
                                  child: IconImage(path: vPath),
                                ),
                                if (chosenVar == vPath)
                                  Positioned(
                                    top: -3,
                                    right: -3,
                                    child: Icon(
                                      Icons.check_circle_rounded,
                                      size: 16,
                                      color: t.text,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (extras.length < 2 && widget.onPickVariant != null)
                      Tooltip(
                        message: S.pack2VarianteAggiungi,
                        child: InkWell(
                          key: const ValueKey('edit-add-variant'),
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          onTap: working ? null : () => widget.onPickVariant!(),
                          child: Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: t.control,
                              borderRadius: BorderRadius.circular(AppRadius.md),
                            ),
                            child: Icon(Icons.add_rounded, color: t.text2),
                          ),
                        ),
                      ),
                  ],
                ),
                if (days.isNotEmpty) ...[
                  const SizedBox(height: AppSpace.sm),
                  SizedBox(
                    height: 64,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: days.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(width: AppSpace.xs),
                      itemBuilder: (_, i) {
                        final d = days[i];
                        final on = identical(_selectedCalendarDay, d);
                        return InkWell(
                          borderRadius: BorderRadius.circular(AppRadius.md),
                          onTap: () => setState(() => _selectedCalendarDay = d),
                          child: Container(
                            padding: const EdgeInsets.all(AppSpace.xs),
                            decoration: BoxDecoration(
                              color: on ? t.control : Colors.transparent,
                              borderRadius: BorderRadius.circular(AppRadius.md),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 36,
                                  height: 36,
                                  child: IconImage(path: d.path),
                                ),
                                Text(
                                  '${d.calendarDay}',
                                  style: TextStyle(
                                    fontSize: AppType.caption,
                                    color: t.text2,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        // Auto counterparts: strictly on explicit click, explains counterparts & protection
        if (widget.onAutoCounterparts != null) ...[
          const SizedBox(height: AppSpace.sm),
          Container(
            key: const ValueKey('edit-auto-counterparts-card'),
            padding: const EdgeInsets.all(AppSpace.md),
            decoration: BoxDecoration(
              color: t.card,
              borderRadius: BorderRadius.circular(AppRadius.card),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  S.editAutoContropartiTitolo,
                  style: TextStyle(
                    fontSize: AppType.label,
                    fontWeight: FontWeight.w600,
                    color: t.text,
                  ),
                ),
                const SizedBox(height: AppSpace.xxs),
                Text(
                  S.editAutoContropartiHint,
                  style: TextStyle(
                    fontSize: AppType.caption,
                    color: t.text2,
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
                NSecondaryButton(
                  key: const ValueKey('edit-auto-counterparts-btn'),
                  icon: Icons.auto_awesome_rounded,
                  label: S.editAutoContropartiBtn,
                  expand: true,
                  onPressed:
                      working ? null : () => widget.onAutoCounterparts!(dark),
                ),
              ],
            ),
          ),
        ],
        // Reset / Exclude / Rename
        const SizedBox(height: AppSpace.sm),
        groupCard(
          [
            if (customized && widget.onRestoreCustom != null)
              actionTile(
                key: const ValueKey('edit-restore-custom'),
                icon: Icons.restore_rounded,
                title: S.pbRipristinaPrecedente,
                subtitle: S.pbRimuoviProtettaSub,
                onTap: working ? null : () => widget.onRestoreCustom!(),
              ),
            if (widget.onToggleExclude != null)
              actionTile(
                key: const ValueKey('edit-toggle-exclude'),
                icon: excluded ? Icons.add_circle_outline : Icons.block,
                title: excluded ? S.pbIncludi : S.btnEscludi,
                subtitle: excluded ? S.ux1bSubInclude : S.ux1bSubExclude,
                onTap: () => widget.onToggleExclude!(),
              ),
            if (widget.onRename != null)
              actionTile(
                key: const ValueKey('edit-rename'),
                icon: Icons.drive_file_rename_outline,
                title: S.pack2Rinomina,
                subtitle: S.ux1bSubRename,
                onTap: () => widget.onRename!(),
              ),
          ],
          key: const ValueKey('edit-reset-group'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final t = context.tokens;
    final hasOriginal =
        row.original.path != null || row.original.bytes != null;
    final current = widget.controller.generatedById(row.generatedId);
    final customized = widget.controller.isUserCustomized(row);
    final effectiveScale = (_glyphScale ?? _defaultScale).clamp(0.42, 0.92);
    // the cut-out editor needs the cut-out cache: it is where edits are saved
    final autoSettings = (source == null || widget.renderOverride != null)
        ? null
        : widget.controller.editSettings(EditTreatment.auto);
    final cutDir = autoSettings?.cutCacheDir;
    final cutEditable =
        source != null && treatment == EditTreatment.auto && cutDir != null;
    final hasCutoutMaster =
        AppPaths.ready &&
        ForegroundStore.shared.has(widget.controller.masterKeyOf(row.original));
    final isSheet = SecondaryDockScope.isInSheet(context);
    final tLabel = switch (treatment) {
      EditTreatment.auto => 'Automatic',
      EditTreatment.plateColor => 'Plate color',
      EditTreatment.fullBleed => 'Full-edge',
      EditTreatment.asIs => 'Whole',
      EditTreatment.placeOnly => 'Symbol only',
      EditTreatment.raw => 'Raw',
    };
    final _ = hasOriginal || current != null;
    return Scaffold(
      backgroundColor: isSheet ? Colors.transparent : null,
      body: Stack(
        children: [
          Column(
            children: [
              Expanded(
                child: ListView(
                  // a vertical brush stroke must not scroll the page (see CutEditor.onDrawing)
                  physics: _drawing
                      ? const NeverScrollableScrollPhysics()
                      : null,
                  padding: EdgeInsets.fromLTRB(
                    AppSpace.lg,
                    isSheet ? 4 : AppSpace.lg,
                    AppSpace.lg,
                    secondaryDockScrollBottom(context),
                  ),
                  children: [
                    // Editor 2 · Hero Split card (preview left, meta + actions right).
                    Container(
                      padding: const EdgeInsets.all(AppSpace.md),
                      decoration: BoxDecoration(
                        color: t.raised,
                        borderRadius: BorderRadius.circular(AppRadius.xl),
                        border: Border.all(
                          color: t.text.withValues(alpha: 0.06),
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            key: const ValueKey('edit-hero-preview'),
                            width: 84,
                            height: 84,
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(AppRadius.xl),
                              border: Border.all(
                                color: t.text.withValues(alpha: 0.14),
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: t.shadow.withValues(alpha: 0.45),
                                  blurRadius: 20,
                                  offset: const Offset(0, 8),
                                ),
                              ],
                            ),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (source == null)
                                  _emptyPreview()
                                else
                                  Checkerboard(
                                    cell: 7,
                                    child: _draggingScale &&
                                            _liveGlyphBytes != null
                                        ? _LiveGlyphOnFixedPlate(
                                            glyphBytes: _liveGlyphBytes!,
                                            scale: effectiveScale,
                                            dark: _effectiveDark(context),
                                            plateOpacity: widget
                                                .controller
                                                .plate
                                                ?.opacity,
                                          )
                                        : (result == null
                                              ? IconImage(path: source!)
                                              : IconImage(bytes: result)),
                                  ),
                                if (result != null && _showSafeArea)
                                  IgnorePointer(
                                    child: CustomPaint(
                                      key: const ValueKey(
                                        'edit-safe-area-overlay',
                                      ),
                                      painter: _EditSafeAreaPainter(
                                        color: t.text.withValues(alpha: 0.40),
                                      ),
                                    ),
                                  ),
                                if (working && result == null)
                                  const Center(
                                    child: CircularProgressIndicator(),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.controller.nameOf(row),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontFamily: 'InstrumentSerif',
                                    fontSize: AppType.pageTitle,
                                    fontWeight: FontWeight.w400,
                                    height: 1.05,
                                    color: t.text,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  '$tLabel · Fixed plate',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: t.text.withValues(alpha: 0.48),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: [
                                    _HeroChip(
                                      key: const ValueKey('edit-pick'),
                                      label: S.stileOriginale,
                                      onTap: working ? null : _pickImage,
                                    ),
                                    if (widget.onToggleExclude != null)
                                      _HeroChip(
                                        label: row.excluded
                                            ? S.includi
                                            : S.escludi,
                                        onTap: working
                                            ? null
                                            : () async {
                                                await widget.onToggleExclude!();
                                                if (mounted) setState(() {});
                                              },
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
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
                            color: t.danger.withValues(alpha: 0.12),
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
                    const SizedBox(height: 14),
                    Center(
                      child: Text(
                        'MODE',
                        style: TextStyle(
                          fontSize: AppType.caption,
                          letterSpacing: 1.4,
                          color: t.text.withValues(alpha: 0.45),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    TreatmentPicker(
                      enabled: source != null,
                      value: treatment,
                      promotePlaceOnly: _sourceTransparent,
                      thumbnail: source == null ? null : _thumb,
                      onChanged: (v) {
                        setState(() {
                          treatment = v;
                          final instant = _cachedThumbs[v];
                          if (instant != null) result = instant;
                        });
                        _render();
                      },
                    ),
                    if (source != null) ...[
                      const SizedBox(height: 14),
                      Center(
                        child: Text(
                          'SCALE',
                          style: TextStyle(
                            fontSize: AppType.caption,
                            letterSpacing: 1.4,
                            color: t.text.withValues(alpha: 0.45),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpace.lg,
                          vertical: AppSpace.md,
                        ),
                        decoration: BoxDecoration(
                          color: t.raised,
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                          border: Border.all(
                            color: t.text.withValues(alpha: 0.06),
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  S.editScalaSingola,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: t.text,
                                  ),
                                ),
                                Text(
                                  '${(effectiveScale * 100).round()}%',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: t.text.withValues(alpha: 0.72),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                _StepCircle(
                                  label: '−',
                                  onTap: working
                                      ? null
                                      : () {
                                          final next = (effectiveScale - 0.02)
                                              .clamp(0.42, 0.92);
                                          setState(() => _glyphScale = next);
                                          _thumbs.clear();
                                          _thumbHashes.clear();
                                          _render();
                                        },
                                ),
                                Expanded(
                                  child: SliderTheme(
                                    data: SliderTheme.of(context).copyWith(
                                      trackHeight: 6,
                                      activeTrackColor: t.accentRed,
                                      inactiveTrackColor: t.text.withValues(
                                        alpha: 0.12,
                                      ),
                                      thumbColor: t.text,
                                      overlayColor: t.accentRed.withValues(
                                        alpha: 0.16,
                                      ),
                                      thumbShape: const RoundSliderThumbShape(
                                        enabledThumbRadius: 10,
                                      ),
                                    ),
                                    child: Slider(
                                      key: const ValueKey('edit-glyph-scale'),
                                      value: effectiveScale,
                                      min: 0.42,
                                      max: 0.92,
                                      onChanged: (v) {
                                        setState(() {
                                          _glyphScale = v;
                                          _draggingScale = true;
                                        });
                                      },
                                      onChangeEnd: (_) {
                                        _scaleDebounce?.cancel();
                                        setState(() => _draggingScale = false);
                                        _thumbs.clear();
                                        _thumbHashes.clear();
                                        _render();
                                      },
                                    ),
                                  ),
                                ),
                                _StepCircle(
                                  label: '+',
                                  onTap: working
                                      ? null
                                      : () {
                                          final next = (effectiveScale + 0.02)
                                              .clamp(0.42, 0.92);
                                          setState(() => _glyphScale = next);
                                          _thumbs.clear();
                                          _thumbHashes.clear();
                                          _render();
                                        },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_moreOpen)
                      _buildMoreSection(
                        context,
                        row: row,
                        autoSettings: autoSettings,
                        cutEditable: cutEditable,
                        hasCutoutMaster: hasCutoutMaster,
                        customized: customized,
                      ),
                  ],
                ),
              ),
            ],
          ),
          Positioned(
            left: AppSpace.lg,
            right: AppSpace.lg,
            bottom: secondaryDockBottom(context),
            child: SecondaryDock(
              leadingKey: const ValueKey('edit-cancel'),
              leadingIcon: Icons.restart_alt_rounded,
              leadingTooltip: _glyphScale != null ? S.ripristina : S.annulla,
              onLeadingTap: working
                  ? null
                  : () {
                      if (_glyphScale != null) {
                        setState(() {
                          _glyphScale = null;
                          _thumbs.clear();
                          _thumbHashes.clear();
                        });
                        _render();
                      } else {
                        Navigator.pop(context);
                      }
                    },
              centerKey: const ValueKey('edit-confirm'),
              centerIcon: Icons.check_rounded,
              centerLabel: S.pbConfermaSostituzione,
              centerActive: result != null && !working,
              onCenterTap: result == null || working
                  ? null
                  : () => Navigator.pop(
                      context,
                      IconEditResult(png: result!, glyphScale: _glyphScale),
                    ),
              moreKey: const ValueKey('edit-tools-more'),
              moreTooltip: S.pbEditAltre,
              onMoreTap: () => showMenuSheet<void>(
                context,
                title: S.pbEditAltre,
                rows: (sheet) => [
                  MenuRow(
                    key: const ValueKey('edit-style'),
                    icon: Icons.tune_rounded,
                    title: S.editStileDelPack,
                    onTap: working
                        ? null
                        : () {
                            Navigator.of(sheet).pop();
                            _openStyle();
                          },
                  ),
                  if (source != null)
                    MenuRow(
                      key: const ValueKey('edit-plate-polarity'),
                      icon: _effectiveDark(context)
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                      title: _effectiveDark(context)
                          ? S.editPiattoChiaro
                          : S.editPiattoScuro,
                      onTap: working
                          ? null
                          : () {
                              Navigator.of(sheet).pop();
                              setState(() {
                                _plateDark = !_effectiveDark(context);
                                _thumbs.clear();
                                _thumbHashes.clear();
                              });
                              _render();
                            },
                    ),
                  MenuRow(
                    icon: Icons.more_horiz_rounded,
                    title: _moreOpen ? S.chiudi : S.pbEditAltre,
                    onTap: () {
                      Navigator.of(sheet).pop();
                      setState(() => _moreOpen = !_moreOpen);
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeroChip extends StatelessWidget {
  const _HeroChip({super.key, required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: context.tokens.control,
    borderRadius: BorderRadius.circular(999),
    child: InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: context.tokens.text.withValues(alpha: 0.8),
          ),
        ),
      ),
    ),
  );
}

class _StepCircle extends StatelessWidget {
  const _StepCircle({required this.label, this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: context.tokens.control,
    shape: const CircleBorder(),
    child: InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: SizedBox(
        width: 32,
        height: 32,
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontSize: AppType.bodyLarge,
              fontWeight: FontWeight.w600,
              color: onTap != null
                  ? context.tokens.text
                  : context.tokens.text.withValues(alpha: 0.3),
            ),
          ),
        ),
      ),
    ),
  );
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
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: active ? t.onOn : t.text2),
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

class _EditorPillButton extends StatelessWidget {
  const _EditorPillButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final fg = onTap == null ? t.text3 : t.text;
    return Material(
      color: t.control,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: SizedBox(
          height: 40,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: AppSpace.xs),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.label,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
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

/// Zero-latency GPU preview used during continuous Symbol scale slider drags:
/// keeps the Lucent plate fixed at full squircle bounds (alpha 0 = no plate,
/// default 22%) and scales ONLY the unplated glyph at 120 Hz.
class _LiveGlyphOnFixedPlate extends StatelessWidget {
  const _LiveGlyphOnFixedPlate({
    required this.glyphBytes,
    required this.scale,
    required this.dark,
    required this.plateOpacity,
  });

  final Uint8List glyphBytes;
  final double scale;
  final bool dark;
  final double? plateOpacity;

  @override
  Widget build(BuildContext context) {
    final op = plateOpacity;
    final alpha = op == null
        ? 0x38
        : (op <= 0.001 ? 0 : (op.clamp(0.12, 0.35) * 255.0).round());
    final plateColor = dark
        ? Color.fromARGB(alpha, 0, 0, 0)
        : Color.fromARGB(alpha, 0xF2, 0xF4, 0xF8);
    return Stack(
      fit: StackFit.expand,
      children: [
        if (alpha > 0) ColoredBox(color: plateColor),
        Center(
          child: Transform.scale(
            scale: scale.clamp(0.42, 0.92),
            child: Image.memory(
              glyphBytes,
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: FilterQuality.medium,
            ),
          ),
        ),
      ],
    );
  }
}
