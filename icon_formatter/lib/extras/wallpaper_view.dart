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
import '../widgets/common.dart'
    show SliderRow, dockPadding, kTouchMin, showMsg;
import '../widgets/liquid_glass.dart' show showAppSheet;
import '../widgets/n_components.dart';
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

/// Wallpaper Generator: six looks, colours picked with the shared HEX picker,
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
    style: WallStyle.linear,
  );
  String _target = 'home';
  bool _busy = false;
  bool _showIcons = false;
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

  List<Uint8List> _packPreviewIcons() {
    final items = AppState.I.projectItems?.call() ?? const [];
    final out = <Uint8List>[];
    for (final it in items) {
      if (out.length >= 8) break;
      final p = it.result?.output ?? it.path;
      if (p != null) {
        try {
          final f = File(p);
          if (f.existsSync()) out.add(f.readAsBytesSync());
        } catch (_) {}
      } else if (it.bytes != null) {
        out.add(it.bytes!);
      }
    }
    return out;
  }

  Future<void> _matchPack() async {
    final l = AppState.I.lucent.toSettings();
    final icons = _packPreviewIcons();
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
              final score = hsl.saturation * 2.0 + (1.0 - (hsl.lightness - 0.5).abs());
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

  /// Full-size render at the screen's physical pixels (the preview is only a scale-down).
  Future<Uint8List> _renderFull() {
    final px = View.of(context).physicalSize;
    final w = px.width > 0 ? px.width.round() : 1080;
    final h = px.height > 0 ? px.height.round() : 2340;
    return renderWallpaperPng(_spec, width: w, height: h);
  }

  Future<void> _setWallpaper() async {
    setState(() => _busy = true);
    try {
      final png = await _renderFull();
      await _nativeChannel.invokeMethod<bool>('setWallpaper', {
        'bytes': png,
        'target': _target,
      });
      if (mounted) showMsg(context, S.wallSetDone);
    } on PlatformException {
      if (mounted) showMsg(context, S.wallSetFailed);
    } on MissingPluginException {
      if (mounted) showMsg(context, S.wallSetFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final png = await _renderFull();
    final res = await ExportService.saveSingle(png, 'wallpaper-nothing.png');
    if (res != null && mounted) showMsg(context, res.message);
  }

  Future<void> _pick(
    String title,
    Color current,
    ValueChanged<Color> onPick,
  ) async {
    await showColorPicker(
      context,
      initial: current.toARGB32(),
      title: title,
      onChanged: (v) => onPick(Color(v)),
    );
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
    WallStyle.fluid => 'Fluido',
    WallStyle.smoke => 'Smoke',
    WallStyle.slime => 'Melma',
    WallStyle.mesh => S.wallMesh,
    WallStyle.topo => S.wallTopo,
    WallStyle.fluted => S.wallFluted,
    WallStyle.matrix => S.wallMatrix,
    WallStyle.bauhaus => S.wallBauhaus,
    WallStyle.orbital => S.wallOrbital,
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
    final media = MediaQuery.sizeOf(context);
    // the preview has the phone's proportions (the file is rendered at the screen's)
    final aspect = (media.width / media.height).clamp(0.4, 0.7);
    final look = spec.style;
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
              Text(S.xtWallSub, style: TextStyle(color: t.text2)),
              const SizedBox(height: AppSpace.lg),
              Center(
                child: SizedBox(
                  height: 220,
                  child: AspectRatio(
                    aspectRatio: aspect.toDouble(),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.xl),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CustomPaint(
                            key: const ValueKey('wall-preview'),
                            painter: WallpaperPainter(spec),
                            size: Size.infinite,
                          ),
                          if (_showIcons) _PreviewIconsOverlay(icons: _packPreviewIcons()),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.xs),
              Text(
                S.wallPreviewHint,
                textAlign: TextAlign.center,
                style: TextStyle(color: t.text3, fontSize: AppType.caption),
              ),
              const SizedBox(height: AppSpace.xs),
              NToggleTile(
                key: const ValueKey('wall-show-icons'),
                title: S.wallShowIcons,
                value: _showIcons,
                onChanged: (v) => setState(() => _showIcons = v),
              ),
              const SizedBox(height: AppSpace.lg),
              _Label(S.wallStyle),
              SizedBox(
                height: 92,
                // a row that scrolls sideways: every look is built, so each is reachable
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final s in WallStyle.values)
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
              const SizedBox(height: AppSpace.md),
              _Label('Colori (fino a 4 · HEX)'),
              _FourColorHexBar(
                spec: spec,
                onPickColor: _pick,
                onChanged: _set,
              ),
              const SizedBox(height: AppSpace.md),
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
              if (look != WallStyle.solid &&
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
              if (look != WallStyle.solid &&
                  look != WallStyle.linear &&
                  look != WallStyle.radial &&
                  look != WallStyle.dots) ...[
                const SizedBox(height: AppSpace.sm),
                NSecondaryButton(
                  key: const ValueKey('wall-seed'),
                  label: S.wallShuffle,
                  icon: Icons.shuffle_rounded,
                  expand: true,
                  onPressed: () => _set(spec.copyWith(seed: spec.seed + 1)),
                ),
              ],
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
        // the two actions, side-by-side above the floating dock
        Padding(
          padding: EdgeInsets.fromLTRB(
            AppSpace.lg,
            AppSpace.sm,
            AppSpace.lg,
            dockPadding(context).bottom,
          ),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: NPrimaryButton.height,
                  child: NSecondaryButton(
                    key: const ValueKey('wall-save'),
                    label: S.wallSavePng,
                    icon: Icons.save_alt_rounded,
                    expand: true,
                    onPressed: _save,
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: NPrimaryButton(
                  key: const ValueKey('wall-set'),
                  label: S.wallSetWallpaper,
                  icon: Icons.wallpaper_rounded,
                  onPressed: _busy ? null : _setWallpaper,
                ),
              ),
            ],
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
  final Future<void> Function(
    String title,
    Color current,
    ValueChanged<Color> onPick,
  ) onPickColor;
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
          title: 'Colore 1',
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
          title: 'Colore 2',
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
          title: '+ Col. 3',
          color: spec.tertiary,
          onTap: () {
            final start = spec.tertiary ?? kNothingGreyDark;
            if (spec.tertiary == null) {
              onChanged(spec.copyWith(tertiary: start));
            }
            onPickColor(
              S.wallThirdColour,
              start,
              (c) => onChanged(spec.copyWith(tertiary: c)),
            );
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
          title: '+ Col. 4',
          color: spec.quaternary,
          onTap: () {
            final start = spec.quaternary ?? const Color(0xFF4B6BFB);
            if (spec.tertiary == null) {
              onChanged(spec.copyWith(tertiary: kNothingGreyDark, quaternary: start));
            } else if (spec.quaternary == null) {
              onChanged(spec.copyWith(quaternary: start));
            }
            onPickColor(
              'Colore 4',
              start,
              (c) => onChanged(spec.copyWith(quaternary: c)),
            );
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
