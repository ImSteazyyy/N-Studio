import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app/design_tokens.dart';
import '../app/state.dart';
import '../l10n/strings.dart';
import '../screens/premium_screen.dart';
import '../services/export_service.dart';
import '../services/premium_service.dart';
import '../widgets/color_picker.dart';
import '../widgets/hex_color.dart' show hexOfColor;
import '../widgets/common.dart' show ChoicePill, SliderRow, kTouchMin, showMsg;
import '../widgets/liquid_glass.dart' show GlassInsets, showAppSheet;
import '../widgets/menu_sheet.dart';
import '../widgets/n_components.dart';
import '../widgets/secondary_dock.dart';
import 'wallpaper_painters.dart';
import 'wallpaper_store.dart';

/// Native channel (MainActivity.setWallpaper, WallpaperSetter.kt).
const _nativeChannel = MethodChannel('icon_formatter/native');

bool _isProWallStyle(WallStyle s) => switch (s) {
  WallStyle.mesh ||
  WallStyle.topo ||
  WallStyle.fluted ||
  WallStyle.matrix ||
  WallStyle.bauhaus ||
  WallStyle.orbital => true,
  _ => false,
};

/// Wallpaper Generator: procedural looks, colours picked with the shared HEX picker,
/// the look's own sliders, a live preview at the phone's proportions, saved
/// styles, then "Set as wallpaper" (home, lock or both) or "Save PNG".
/// Everything is drawn on the phone; nothing is sent anywhere.
class WallpaperPage extends StatefulWidget {
  const WallpaperPage({super.key, this.store});

  /// The saved styles; null uses the app's store.
  final WallStyleStore? store;

  @override
  State<WallpaperPage> createState() => _WallpaperPageState();
}

class _WallpaperPageState extends State<WallpaperPage> {
  WallSpec _spec = const WallSpec(
    primary: kNothingBlack,
    secondary: kNothingRed,
    style: WallStyle.concentric,
  );
  String _target = 'home';
  bool _busy = false;
  bool _showIcons = false;
  List<Uint8List> _previewIcons = const [];
  int _previewRequest = 0;
  late final WallStyleStore _store = widget.store ?? WallStyleStore.I;

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
    _store.load();
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _set(WallSpec next) => setState(() => _spec = next);

  Future<List<Uint8List>> _packPreviewIcons() async {
    final items = AppState.I.projectItems?.call() ?? const [];
    final out = <Uint8List>[];
    for (final it in items) {
      if (out.length >= 8) break;
      final p = it.result?.output ?? it.path;
      if (p != null) {
        try {
          final f = File(p);
          out.add(await f.readAsBytes());
        } catch (_) {}
      } else if (it.bytes != null) {
        out.add(it.bytes!);
      }
    }
    return out;
  }

  Future<void> _matchPack() async {
    final l = AppState.I.lucent.toSettings();
    final icons = await _packPreviewIcons();
    if (!mounted) return;
    Color primary = Color(l.backdrop).withAlpha(255);
    Color secondary = Color(l.ink).withAlpha(255);
    Color? tertiary;
    if (icons.isNotEmpty) {
      final sampled = <Color>[];
      for (final bytes in icons.take(4)) {
        try {
          final codec = await ui.instantiateImageCodec(
            bytes,
            targetWidth: 24,
            targetHeight: 24,
          );
          final frame = await codec.getNextFrame();
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          frame.image.dispose();
          codec.dispose();
          if (data != null) {
            Color? best;
            var bestScore = -1.0;
            for (var i = 0; i < data.lengthInBytes; i += 4) {
              final a = data.getUint8(i + 3);
              if (a < 140) continue;
              final c = Color.fromARGB(
                255,
                data.getUint8(i),
                data.getUint8(i + 1),
                data.getUint8(i + 2),
              );
              final hsl = HSLColor.fromColor(c);
              final score =
                  hsl.saturation * 2.0 + (1.0 - (hsl.lightness - 0.5).abs());
              if (score > bestScore) {
                bestScore = score;
                best = c;
              }
            }
            if (best != null) sampled.add(best);
          }
        } catch (_) {}
      }
      if (sampled.isNotEmpty) {
        secondary = sampled.first;
        if (sampled.length > 1) tertiary = sampled[1];
      }
    }
    if (!mounted) return;
    _set(
      generateUniqueWallSpec(
        _spec.seed + 1,
        current: _spec.copyWith(
          primary: primary,
          secondary: secondary,
          tertiary: tertiary,
        ),
        lockColors: true,
      ),
    );
    showMsg(context, S.wallMatchedPack);
  }

  Future<void> _toggleIcons(bool value) async {
    final request = ++_previewRequest;
    setState(() {
      _showIcons = value;
      _previewIcons = const [];
    });
    if (!value) return;
    final icons = await _packPreviewIcons();
    if (mounted && request == _previewRequest) {
      setState(() => _previewIcons = icons);
    }
  }

  Size _wallpaperScreen(BuildContext context) {
    final view = View.of(context).physicalSize;
    if (view.isEmpty) return const Size(1080, 2400);
    return Size(view.shortestSide, view.longestSide);
  }

  Future<void> _outputWallpaper({required bool save}) async {
    if (_busy) return;
    final (width, height) = wallpaperPixels(
      _wallpaperScreen(context),
      highResolution: save,
    );
    final target = _target;
    final spec = _spec;
    setState(() => _busy = true);
    try {
      final png = await renderWallpaperPng(spec, width: width, height: height);
      if (!mounted) return;
      if (save) {
        final res = await ExportService.saveSingle(
          png,
          'n-studio-wallpaper.png',
        );
        if (res != null && mounted) showMsg(context, res.message);
      } else {
        final applied = await _nativeChannel.invokeMethod<bool>(
          'setWallpaper',
          {'bytes': png, 'target': target},
        );
        if (mounted) {
          showMsg(
            context,
            applied == true ? S.wallSetDone : S.wallSetFailed,
            error: applied != true,
          );
        }
      }
    } catch (_) {
      if (mounted) {
        showMsg(
          context,
          save ? S.esportazioneNonRiuscita : S.wallSetFailed,
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<Color?> _pick(
    String title,
    Color current,
    ValueChanged<Color> onPick,
  ) async {
    final picked = await showColorPicker(
      context,
      initial: current.toARGB32(),
      title: title,
      onChanged: (v) {
        if (mounted) onPick(Color(v));
      },
    );
    return picked == null ? null : Color(picked);
  }

  Future<void> _saveStyle() async {
    final name = await _askName(S.wallSaveStyle, '');
    if (name == null || !mounted) return;
    final (_, ok) = await _store.saveAs(name, _spec);
    if (mounted) showMsg(context, ok ? S.wallStyleSaved : S.wallStoreFailed);
  }

  Future<void> _renameStyle(SavedWallStyle s) async {
    final name = await _askName(S.wallRename, s.name);
    if (name == null || !mounted) return;
    final ok = await _store.rename(s.id, name);
    if (mounted && !ok) showMsg(context, S.wallStoreFailed);
  }

  Future<String?> _askName(String action, String initial) =>
      showAppSheet<String>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => _NameSheet(action: action, initial: initial),
      );

  String _styleName(WallStyle s) => switch (s) {
    WallStyle.solid => S.wallSolid,
    WallStyle.linear => S.wallLinear,
    WallStyle.radial => S.wallRadial,
    WallStyle.dots => S.wallDots,
    WallStyle.aurora => S.wallAurora,
    WallStyle.glass => S.wallGlass,
    WallStyle.fluid => S.wallFluid,
    WallStyle.smoke => S.wallSmoke,
    WallStyle.slime => S.wallSlime,
    WallStyle.mesh => S.wallMesh,
    WallStyle.topo => S.wallTopo,
    WallStyle.fluted => S.wallFluted,
    WallStyle.matrix => S.wallMatrix,
    WallStyle.bauhaus => S.wallBauhaus,
    WallStyle.orbital => S.wallOrbital,
    WallStyle.concentric => S.wallConcentric,
    WallStyle.grid => S.wallGrid,
    WallStyle.dotWave => S.wallDotWave,
  };

  String _builtinName(String id) => switch (id) {
    'nothing' => S.wallBiNothing,
    'frost' => S.wallBiFrost,
    'aurora' => S.wallBiAurora,
    'mono' => S.wallBiMono,
    'dots' => S.wallBiDots,
    'topo' => S.wallBiTopo,
    'fluted' => S.wallBiFluted,
    'matrix' => S.wallBiMatrix,
    'mesh' => S.wallBiMesh,
    _ => S.wallBiBlend,
  };

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final spec = _spec;
    final screen = _wallpaperScreen(context);
    final aspect = screen.aspectRatio;
    final (width, height) = wallpaperPixels(screen, highResolution: true);
    final look = spec.style;
    const geometry = [WallStyle.concentric, WallStyle.grid, WallStyle.dotWave];
    final geometric = geometry.contains(look);
    // the body scrolls; the two actions stay in a bar above the dock
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.lg,
              AppSpace.lg,
              AppSpace.lg,
              AppSpace.lg,
            ),
            children: [
              SheetCard(
                radius: 22,
                padding: const EdgeInsets.symmetric(
                  vertical: 14,
                  horizontal: 12,
                ),
                child: Stack(
                  alignment: Alignment.topCenter,
                  children: [
                    SizedBox(
                      height: 186,
                      child: AspectRatio(
                        aspectRatio: aspect,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(20),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CustomPaint(
                                key: const ValueKey('wall-preview'),
                                painter: WallpaperPainter(spec),
                                size: Size.infinite,
                              ),
                              if (_showIcons)
                                _PreviewIconsOverlay(icons: _previewIcons),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Align(
                      alignment: AlignmentDirectional.topEnd,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: const ValueKey('wall-show-icons'),
                            style: IconButton.styleFrom(
                              minimumSize: const Size(kTouchMin, kTouchMin),
                              visualDensity: VisualDensity.standard,
                            ),
                            tooltip: S.wallShowIcons,
                            isSelected: _showIcons,
                            onPressed: () => _toggleIcons(!_showIcons),
                            icon: const Icon(Icons.apps_rounded),
                          ),
                          if (look != WallStyle.solid &&
                              look != WallStyle.linear &&
                              look != WallStyle.radial &&
                              look != WallStyle.dots)
                            IconButton(
                              key: const ValueKey('wall-seed'),
                              style: IconButton.styleFrom(
                                minimumSize: const Size(kTouchMin, kTouchMin),
                                visualDensity: VisualDensity.standard,
                              ),
                              tooltip: S.wallShuffle,
                              onPressed: () =>
                                  _set(spec.copyWith(seed: spec.seed + 1)),
                              icon: const Icon(Icons.shuffle_rounded),
                            ),
                        ],
                      ),
                    ),
                    Positioned(
                      right: 4,
                      bottom: 0,
                      child: Text(
                        '$width × $height',
                        style: TextStyle(
                          color: t.text3,
                          fontSize: AppType.caption,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SheetSectionLabel(S.wallStyle),
              Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.xs,
                children: [
                  for (final style in geometry)
                    ChoicePill(
                      key: ValueKey('wall-style-${style.name}'),
                      label: _styleName(style),
                      on: look == style,
                      onTap: () => _set(spec.copyWith(style: style)),
                    ),
                ],
              ),
              SheetSectionLabel(S.wallPaletteHex),
              _FourColorHexBar(spec: spec, onPickColor: _pick, onChanged: _set),
              const SizedBox(height: AppSpace.md),
              SizedBox(
                key: const ValueKey('wall-other-styles'),
                height: 92,
                // a row that scrolls sideways: every look is built, so each is reachable
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final s in WallStyle.values.where(
                        (style) => !geometry.contains(style),
                      ))
                        Padding(
                          padding: const EdgeInsets.only(right: AppSpace.sm),
                          child: _StyleTile(
                            key: ValueKey('wall-style-${s.name}'),
                            label: _styleName(s),
                            preview: spec.copyWith(style: s),
                            selected: s == look,
                            onTap: () async {
                              if (_isProWallStyle(s) &&
                                  (!await requirePremium(
                                        context,
                                        feature: ProFeature.wallpaperPro,
                                      ) ||
                                      !context.mounted)) {
                                return;
                              }
                              _set(spec.copyWith(style: s));
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (geometric) ...[
                SliderRow(
                  key: const ValueKey('wall-density'),
                  label: S.wallDensity,
                  defaultValue: 1,
                  value: spec.scale,
                  min: 0.5,
                  max: 2,
                  format: (v) => _percent((v - 0.5) / 1.5),
                  onChanged: (v) => _set(spec.copyWith(scale: v)),
                ),
                SliderRow(
                  key: const ValueKey('wall-glow'),
                  label: S.wallGlow,
                  defaultValue: 0.5,
                  value: spec.blur,
                  format: _percent,
                  onChanged: (v) => _set(spec.copyWith(blur: v)),
                ),
                Wrap(
                  spacing: AppSpace.sm,
                  runSpacing: AppSpace.sm,
                  children: [
                    _Chip(
                      label: S.wallRedAccent,
                      onTap: () => _set(
                        spec.copyWith(
                          primary: kNothingBlack,
                          secondary: kNothingRed,
                          clearTertiary: true,
                          clearQuaternary: true,
                        ),
                      ),
                    ),
                    _Chip(
                      label: S.wallWhiteAccent,
                      onTap: () => _set(
                        spec.copyWith(
                          primary: kNothingBlack,
                          secondary: Colors.white,
                          clearTertiary: true,
                          clearQuaternary: true,
                        ),
                      ),
                    ),
                    _Chip(
                      label: S.wallBiMono,
                      onTap: () => _set(
                        spec.copyWith(
                          primary: kNothingBlack,
                          secondary: const Color(0xFF777777),
                          clearTertiary: true,
                          clearQuaternary: true,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.md),
              ],
              // the sliders of the chosen look, then grain for all of them
              if (look == WallStyle.linear ||
                  look == WallStyle.fluid ||
                  look == WallStyle.smoke ||
                  look == WallStyle.mesh ||
                  look == WallStyle.topo ||
                  look == WallStyle.fluted ||
                  look == WallStyle.bauhaus)
                SliderRow(
                  key: const ValueKey('wall-angle'),
                  label: S.wallAngle,
                  defaultValue: 90,
                  value: spec.angleDeg,
                  min: 0,
                  max: 360,
                  format: (v) => '${v.round()}°',
                  onChanged: (v) => _set(spec.copyWith(angleDeg: v)),
                ),
              if (look == WallStyle.aurora ||
                  look == WallStyle.glass ||
                  look == WallStyle.fluid ||
                  look == WallStyle.smoke ||
                  look == WallStyle.slime ||
                  look == WallStyle.mesh ||
                  look == WallStyle.fluted ||
                  look == WallStyle.orbital)
                SliderRow(
                  key: const ValueKey('wall-blur'),
                  label: S.wallBlur,
                  defaultValue: 0.5,
                  value: spec.blur,
                  format: _percent,
                  onChanged: (v) => _set(spec.copyWith(blur: v)),
                ),
              if (look == WallStyle.aurora ||
                  look == WallStyle.glass ||
                  look == WallStyle.fluid ||
                  look == WallStyle.smoke ||
                  look == WallStyle.slime ||
                  look == WallStyle.mesh ||
                  look == WallStyle.topo ||
                  look == WallStyle.fluted ||
                  look == WallStyle.matrix ||
                  look == WallStyle.bauhaus ||
                  look == WallStyle.orbital)
                SliderRow(
                  key: const ValueKey('wall-opacity'),
                  label: S.wallOpacity,
                  defaultValue: 1,
                  value: spec.opacity,
                  format: _percent,
                  onChanged: (v) => _set(spec.copyWith(opacity: v)),
                ),
              if (!geometric &&
                  look != WallStyle.solid &&
                  look != WallStyle.linear &&
                  look != WallStyle.radial)
                SliderRow(
                  key: const ValueKey('wall-scale'),
                  label: S.wallScale,
                  defaultValue: 1,
                  value: spec.scale,
                  min: 0.5,
                  max: 2,
                  format: _percent,
                  onChanged: (v) => _set(spec.copyWith(scale: v)),
                ),
              SliderRow(
                key: const ValueKey('wall-grain'),
                label: S.wallGrain,
                defaultValue: 0,
                value: spec.grain,
                format: _percent,
                onChanged: (v) => _set(spec.copyWith(grain: v)),
              ),
              Row(
                children: [
                  Expanded(
                    child: NSecondaryButton(
                      key: const ValueKey('wall-unique'),
                      label: S.wallGenerateUnique,
                      icon: Icons.auto_awesome_outlined,
                      expand: true,
                      onPressed: () async {
                        if (!await requirePremium(
                              context,
                              feature: ProFeature.wallpaperPro,
                            ) ||
                            !context.mounted) {
                          return;
                        }
                        _set(
                          generateUniqueWallSpec(
                            DateTime.now().microsecondsSinceEpoch ^ spec.seed,
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(
                    child: NSecondaryButton(
                      key: const ValueKey('wall-match-pack'),
                      label: S.wallMatchPack,
                      icon: Icons.palette_outlined,
                      expand: true,
                      onPressed: () async {
                        if (!await requirePremium(
                              context,
                              feature: ProFeature.wallpaperPro,
                            ) ||
                            !context.mounted) {
                          return;
                        }
                        await _matchPack();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.lg),
              _Label(S.wallStarting),
              Wrap(
                spacing: AppSpace.sm,
                runSpacing: AppSpace.sm,
                children: [
                  for (final b in kWallBuiltins)
                    _Chip(
                      key: ValueKey('wall-builtin-${b.id}'),
                      label: _builtinName(b.id),
                      onTap: () => _set(b.spec),
                    ),
                ],
              ),
              const SizedBox(height: AppSpace.lg),
              NSectionHeader(S.wallMine),
              const SizedBox(height: AppSpace.xs),
              NSecondaryButton(
                key: const ValueKey('wall-save-style'),
                label: S.wallSaveStyle,
                icon: Icons.bookmark_add_outlined,
                expand: true,
                onPressed: _saveStyle,
              ),
              const SizedBox(height: AppSpace.sm),
              if (_store.styles.isEmpty)
                Text(
                  S.wallNoSaved,
                  style: TextStyle(color: t.text3, fontSize: AppType.label),
                ),
              for (final s in _store.styles)
                _SavedRow(
                  style: s,
                  onApply: () => _set(s.spec),
                  onRename: () => _renameStyle(s),
                  onDelete: () => _store.remove(s.id),
                ),
              const SizedBox(height: AppSpace.lg),
              _Label(S.wallApplyTo),
              NSegmented<String>(
                key: const ValueKey('wall-target'),
                segments: [
                  NSegment(
                    'home',
                    S.wallTargetHome,
                    key: const ValueKey('wall-target-home'),
                  ),
                  NSegment(
                    'lock',
                    S.wallTargetLock,
                    key: const ValueKey('wall-target-lock'),
                  ),
                  NSegment(
                    'both',
                    S.wallTargetBoth,
                    key: const ValueKey('wall-target-both'),
                  ),
                ],
                selected: _target,
                onChanged: (v) => setState(() => _target = v),
              ),
            ],
          ),
        ),
        // shared 3-pill secondary dock above the floating primary dock
        Padding(
          padding: EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.xs,
            AppSpace.lg,
            GlassInsets.of(context) + AppSpace.sm,
          ),
          child: SecondaryDock(
            leadingKey: const ValueKey('wall-save'),
            leadingIcon: Icons.save_alt_rounded,
            leadingTooltip: S.wallSave4K,
            onLeadingTap: _busy ? null : () => _outputWallpaper(save: true),
            centerKey: const ValueKey('wall-set'),
            centerIcon: Icons.wallpaper_rounded,
            centerLabel: S.wallSetWallpaper,
            centerActive: true,
            centerBusy: _busy,
            onCenterTap: _busy ? null : () => _outputWallpaper(save: false),
            moreKey: const ValueKey('wall-more'),
            moreTooltip: S.altreAzioni,
            onMoreTap: () => showMenuSheet<void>(
              context,
              title: S.xtWallTitle,
              rows: (sheet) => [
                MenuRow(
                  icon: Icons.apps_rounded,
                  title: S.wallShowIcons,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _toggleIcons(!_showIcons);
                  },
                ),
                if (look != WallStyle.solid &&
                    look != WallStyle.linear &&
                    look != WallStyle.radial &&
                    look != WallStyle.dots)
                  MenuRow(
                    icon: Icons.shuffle_rounded,
                    title: S.wallShuffle,
                    onTap: () {
                      Navigator.of(sheet).pop();
                      _set(spec.copyWith(seed: spec.seed + 1));
                    },
                  ),
                MenuRow(
                  icon: Icons.bookmark_add_outlined,
                  title: S.wallSaveStyle,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    _saveStyle();
                  },
                ),
                MenuRow(
                  icon: Icons.save_alt_rounded,
                  title: S.wallSave4K,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    if (!_busy) _outputWallpaper(save: true);
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  static String _percent(double v) => '${(v * 100).round()}%';
}

/// A small heading above a group of controls.
class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpace.xs),
    child: Text(
      text,
      style: TextStyle(fontSize: AppType.label, color: context.tokens.text2),
    ),
  );
}

/// One look as a small live thumbnail with its name. Ringed when chosen.
class _StyleTile extends StatelessWidget {
  const _StyleTile({
    super.key,
    required this.label,
    required this.preview,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final WallSpec preview;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: onTap,
        child: SizedBox(
          width: 88,
          child: Column(
            children: [
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(
                      color: selected ? t.on : t.handle,
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    child: CustomPaint(
                      painter: WallpaperPainter(preview),
                      size: Size.infinite,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: AppType.caption,
                  color: selected ? t.text : t.text2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Up to 4 colour slots, each opening the shared HEX picker on tap.
class _FourColorHexBar extends StatelessWidget {
  const _FourColorHexBar({
    required this.spec,
    required this.onPickColor,
    required this.onChanged,
  });

  final WallSpec spec;
  final Future<Color?> Function(
    String title,
    Color current,
    ValueChanged<Color> onPick,
  )
  onPickColor;
  final ValueChanged<WallSpec> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget slot({
      required String keyId,
      required String title,
      required Color? color,
      required VoidCallback onTap,
      VoidCallback? onRemove,
    }) {
      return Expanded(
        child: Container(
          decoration: BoxDecoration(
            color: t.card,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: t.text3.withValues(alpha: 0.16)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: ValueKey(keyId),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.xs,
                vertical: AppSpace.sm,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: color ?? t.control,
                          border: Border.all(
                            color: color == null
                                ? t.text3.withValues(alpha: 0.35)
                                : t.text.withValues(alpha: 0.25),
                            width: 1.5,
                          ),
                        ),
                        child: color == null
                            ? Icon(Icons.add_rounded, size: 18, color: t.text2)
                            : null,
                      ),
                      if (color != null && onRemove != null)
                        Positioned(
                          right: -6,
                          top: -6,
                          child: GestureDetector(
                            onTap: onRemove,
                            child: Container(
                              width: 18,
                              height: 18,
                              decoration: BoxDecoration(
                                color: t.card,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: t.text3.withValues(alpha: 0.3),
                                ),
                              ),
                              child: Icon(
                                Icons.close_rounded,
                                size: 11,
                                color: t.text2,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.xs),
                  Text(
                    color == null ? title : hexOfColor(color),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppType.caption,
                      fontWeight: FontWeight.w600,
                      color: color == null ? t.text3 : t.text2,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Row(
      children: [
        slot(
          keyId: 'wall-color-1',
          title: S.wallPrimary,
          color: spec.primary,
          onTap: () => onPickColor(
            S.wallPrimary,
            spec.primary,
            (c) => onChanged(spec.copyWith(primary: c)),
          ),
        ),
        const SizedBox(width: AppSpace.xs),
        slot(
          keyId: 'wall-color-2',
          title: S.wallSecondary,
          color: spec.secondary,
          onTap: () => onPickColor(
            S.wallSecondary,
            spec.secondary,
            (c) => onChanged(spec.copyWith(secondary: c)),
          ),
        ),
        const SizedBox(width: AppSpace.xs),
        slot(
          keyId: 'wall-color-3',
          title: S.wallThirdColour,
          color: spec.tertiary,
          onTap: () async {
            final picked = await onPickColor(
              S.wallThirdColour,
              spec.tertiary ?? kNothingGreyDark,
              (color) => onChanged(spec.copyWith(tertiary: color)),
            );
            if (context.mounted) {
              onChanged(
                picked == null ? spec : spec.copyWith(tertiary: picked),
              );
            }
          },
          onRemove: spec.tertiary == null
              ? null
              : () => onChanged(
                  spec.copyWith(clearTertiary: true, clearQuaternary: true),
                ),
        ),
        const SizedBox(width: AppSpace.xs),
        slot(
          keyId: 'wall-color-4',
          title: S.wallFourthColour,
          color: spec.quaternary,
          onTap: () async {
            WallSpec withFourth(Color color) => spec.copyWith(
              tertiary: spec.tertiary ?? kNothingGreyDark,
              quaternary: color,
            );
            final picked = await onPickColor(
              S.wallFourthColour,
              spec.quaternary ?? const Color(0xFF4B6BFB),
              (color) => onChanged(withFourth(color)),
            );
            if (context.mounted) {
              onChanged(picked == null ? spec : withFourth(picked));
            }
          },
          onRemove: spec.quaternary == null
              ? null
              : () => onChanged(spec.copyWith(clearQuaternary: true)),
        ),
      ],
    );
  }
}

/// A starting style or a saved one, as a pill.
class _Chip extends StatelessWidget {
  const _Chip({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Material(
      color: t.control,
      shape: StadiumBorder(side: BorderSide(color: t.handle)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kTouchMin),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                style: TextStyle(fontSize: AppType.body, color: t.text),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A saved style: a thumbnail, the name (tap to apply), rename and delete.
class _SavedRow extends StatelessWidget {
  const _SavedRow({
    required this.style,
    required this.onApply,
    required this.onRename,
    required this.onDelete,
  });

  final SavedWallStyle style;
  final VoidCallback onApply;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final id = style.id;
    return Row(
      children: [
        Expanded(
          child: InkWell(
            key: ValueKey('wall-saved-$id'),
            borderRadius: BorderRadius.circular(AppRadius.md),
            onTap: onApply,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                    child: SizedBox(
                      width: 26,
                      height: 44,
                      child: CustomPaint(
                        painter: WallpaperPainter(style.spec),
                        size: Size.infinite,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Text(
                      style.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: t.text),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          key: ValueKey('wall-saved-rename-$id'),
          tooltip: S.wallRename,
          icon: const Icon(Icons.edit_rounded),
          onPressed: onRename,
        ),
        IconButton(
          key: ValueKey('wall-saved-delete-$id'),
          tooltip: S.wallDelete,
          icon: const Icon(Icons.delete_outline_rounded),
          onPressed: onDelete,
        ),
      ],
    );
  }
}

/// A name typed for a saved style (or a new name when renaming).
class _NameSheet extends StatefulWidget {
  const _NameSheet({required this.action, required this.initial});

  final String action;
  final String initial;

  @override
  State<_NameSheet> createState() => _NameSheetState();
}

class _NameSheetState extends State<_NameSheet> {
  late final TextEditingController _c = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _ok() {
    final name = _c.text.trim();
    if (name.isEmpty) return;
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.sm,
        AppSpace.xl,
        AppSpace.xl + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            S.wallNameTitle,
            textAlign: TextAlign.center,
            style: UiText.sheetTitle(context),
          ),
          const SizedBox(height: AppSpace.lg),
          TextField(
            key: const ValueKey('wall-name-field'),
            controller: _c,
            autofocus: true,
            maxLength: WallStyleStore.maxNameLength,
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(labelText: S.wallNameHint),
            onSubmitted: (_) => _ok(),
          ),
          const SizedBox(height: AppSpace.lg),
          Row(
            children: [
              Expanded(
                child: NSecondaryButton(
                  onPressed: () => Navigator.pop(context),
                  label: S.annulla,
                  expand: true,
                ),
              ),
              const SizedBox(width: AppSpace.md),
              Expanded(
                child: NPrimaryButton(
                  key: const ValueKey('wall-name-ok'),
                  onPressed: _ok,
                  label: widget.action,
                  expand: true,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PreviewIconsOverlay extends StatelessWidget {
  const _PreviewIconsOverlay({required this.icons});

  final List<Uint8List> icons;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.md,
        AppSpace.lg,
        AppSpace.md,
        AppSpace.md,
      ),
      child: Column(
        children: [
          Text(
            '11:08',
            style: UiText.sheetTitle(context).copyWith(color: t.onScrim),
          ),
          const Spacer(),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 4,
              mainAxisSpacing: AppSpace.sm,
              crossAxisSpacing: AppSpace.sm,
            ),
            itemCount: 8,
            itemBuilder: (_, i) {
              if (i < icons.length) {
                return Image.memory(icons[i], fit: BoxFit.contain);
              }
              return DecoratedBox(
                decoration: BoxDecoration(
                  color: t.onScrim.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
