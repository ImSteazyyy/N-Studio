import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../l10n/strings.dart';
import '../app/design_tokens.dart';
import 'n_components.dart';

/// Wallpaper chosen in this app session. Not persisted.
ImageProvider? _sessionWallpaper;

/// Mock launcher home screen filled with the pack's icons, on a dark or
/// light wallpaper. The apps are (name, icon) pairs, in pack order.
class HomePreview extends StatefulWidget {
  const HomePreview({
    super.key,
    required this.apps,
    this.lightApps,
    this.onApply,
    this.onContactSheet,
  });

  final List<(String, Widget)> apps;
  final List<(String, Widget)>? lightApps;
  final VoidCallback? onApply;
  final VoidCallback? onContactSheet;

  @override
  State<HomePreview> createState() => _HomePreviewState();
}

class _HomePreviewState extends State<HomePreview> {
  bool _dark = true;
  bool _splitCompare = false;
  double _splitPos = 0.5;
  int _presetBg = 0; // 0=Auto, 1=AMOLED, 2=Light, 3=Accent Gradient, 4=Frost
  ImageProvider? _wallpaper = _sessionWallpaper;

  /// Picked image, decoded at phone width so the full file never stays in memory.
  Future<void> _pickWallpaper() async {
    final path = (await FilePicker.platform.pickFiles(type: FileType.image))
        ?.files
        .firstOrNull
        ?.path;
    if (path == null || !mounted) return;
    _setWallpaper(ResizeImage(FileImage(File(path)), width: 720));
  }

  void _setWallpaper(ImageProvider? img) {
    _wallpaper?.evict(); // frees the decoded copy from the image cache
    _sessionWallpaper = img;
    setState(() => _wallpaper = img);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final fg = _dark ? Colors.white : const Color(0xFF1C1C1C);
    final shadow = _dark ? Colors.black54 : Colors.white70;
    final screenBg = _dark ? const Color(0xFF0A0A0C) : const Color(0xFFF3F3F5);
    final cardBg = _dark ? const Color(0xFF151518) : Colors.white;
    final height = (MediaQuery.sizeOf(context).height * 0.44).clamp(
      280.0,
      460.0,
    );
    final image = _wallpaper;

    Widget launcherHeader() => Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.md, AppSpace.md, 0),
      child: Column(
        children: [
          Row(
            children: [
              Text(
                '09:41',
                style: TextStyle(
                  fontSize: AppType.label,
                  fontWeight: FontWeight.w600,
                  color: fg.withValues(alpha: 0.8),
                ),
              ),
              const Spacer(),
              Icon(Icons.signal_cellular_alt_rounded, size: 13, color: fg.withValues(alpha: 0.8)),
              const SizedBox(width: 4),
              Icon(Icons.wifi_rounded, size: 13, color: fg.withValues(alpha: 0.8)),
              const SizedBox(width: 4),
              Icon(Icons.battery_full_rounded, size: 13, color: fg.withValues(alpha: 0.8)),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(AppSpace.md),
                  decoration: BoxDecoration(
                    color: cardBg.withValues(alpha: image == null ? 0.92 : 0.72),
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    border: Border.all(color: fg.withValues(alpha: 0.08)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'GIO 3 DIC',
                        style: TextStyle(
                          fontSize: AppType.caption,
                          letterSpacing: 0.8,
                          color: fg.withValues(alpha: 0.55),
                        ),
                      ),
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        '09:41',
                        style: UiText.largeTitle(
                          nothing: true,
                          dotMatrix: true,
                          color: fg,
                        ).copyWith(fontSize: 22),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.all(AppSpace.md),
                  decoration: BoxDecoration(
                    color: cardBg.withValues(alpha: image == null ? 0.92 : 0.72),
                    borderRadius: BorderRadius.circular(AppRadius.card),
                    border: Border.all(color: fg.withValues(alpha: 0.08)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.wb_sunny_outlined, size: 14, color: t.accentRed),
                          const Spacer(),
                          Container(
                            width: 6,
                            height: 6,
                            decoration: BoxDecoration(
                              color: t.accentRed,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpace.xs),
                      Text(
                        '18°',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    Widget buildScreen(bool isDark, List<(String, Widget)> items) {
      final localFg = isDark ? AppTokens.dark.text : AppTokens.light.text;
      final localCardBg = isDark ? AppTokens.dark.card : AppTokens.light.card;
      final localBg = switch (_presetBg) {
        1 => AppTokens.dark.page,
        2 => AppTokens.light.page,
        3 => t.accentRed.withValues(alpha: isDark ? 0.28 : 0.16),
        4 => localCardBg,
        _ => isDark ? screenBg : AppTokens.light.page,
      };
      return Container(
        decoration: BoxDecoration(
          color: localBg,
          gradient: _presetBg == 3 && image == null
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    t.accentRed.withValues(alpha: isDark ? 0.45 : 0.25),
                    isDark ? AppTokens.dark.page : AppTokens.light.page,
                  ],
                )
              : null,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          border: Border.all(color: t.text3.withValues(alpha: 0.16)),
          image: image == null
              ? null
              : DecorationImage(image: image, fit: BoxFit.cover),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            launcherHeader(),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(AppSpace.xl),
                        child: Text(
                          S.anteprimaVuota,
                          textAlign: TextAlign.center,
                          style: TextStyle(color: localFg),
                        ),
                      ),
                    )
                  : GridView.builder(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpace.md,
                        AppSpace.md,
                        AppSpace.md,
                        AppSpace.md,
                      ),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            mainAxisExtent: 86,
                            crossAxisSpacing: 4,
                            mainAxisSpacing: 6,
                          ),
                      itemCount: items.length,
                      itemBuilder: (_, i) {
                        final (name, icon) = items[i];
                        Widget label = Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: AppType.caption,
                            color: localFg,
                            shadows: [Shadow(color: shadow, blurRadius: 4)],
                          ),
                        );
                        // subtle scrim under the names so they read on a photo
                        if (image != null) {
                          label = DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.28),
                              borderRadius: BorderRadius.circular(AppRadius.xs),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpace.xs,
                                vertical: AppSpace.xxs,
                              ),
                              child: label,
                            ),
                          );
                        }
                        return Column(
                          children: [
                            icon,
                            const SizedBox(height: AppSpace.xs),
                            label,
                          ],
                        );
                      },
                    ),
            ),
          ],
        ),
      );
    }

    final darkScreen = buildScreen(true, widget.apps);
    final lightScreen = buildScreen(false, widget.lightApps ?? widget.apps);
    Widget screen = _splitCompare
        ? LayoutBuilder(
            builder: (ctx, box) {
              final w = box.maxWidth;
              final splitX = (w * _splitPos).clamp(32.0, w - 32.0);
              return GestureDetector(
                onHorizontalDragUpdate: (d) => setState(() {
                  _splitPos = ((splitX + d.delta.dx) / w).clamp(0.1, 0.9);
                }),
                child: Stack(
                  children: [
                    Positioned.fill(child: lightScreen),
                    Positioned.fill(
                      child: ClipRect(
                        clipper: _LeftClipper(splitX),
                        child: darkScreen,
                      ),
                    ),
                    Positioned(
                      left: splitX - 1,
                      top: 0,
                      bottom: 0,
                      child: Container(width: 2, color: t.accentRed),
                    ),
                    Positioned(
                      left: splitX - 14,
                      top: (box.maxHeight - 28) / 2,
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: t.accentRed,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.drag_indicator_rounded,
                          size: 16,
                          color: AppTokens.dark.text,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          )
        : (_dark ? darkScreen : lightScreen);

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        AppSpace.xl,
        AppSpace.lg,
        AppSpace.xl,
        AppSpace.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: 40),
              Expanded(
                child: Column(
                  children: [
                    Text(
                      S.anteprimaTitolo,
                      textAlign: TextAlign.center,
                      style: UiText.sheetTitle(context),
                    ),
                    Text(
                      'Nothing OS Launcher · ${_dark ? S.anteprimaScuro : S.anteprimaChiaro}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: AppType.label,
                        color: t.text2,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: S.chiudi,
                icon: const Icon(Icons.close_rounded),
                onPressed: () => Navigator.pop(context),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.md),
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              NSegmented<int>(
                segments: [
                  NSegment(0, S.anteprimaScuro),
                  NSegment(1, S.anteprimaChiaro),
                  const NSegment(2, 'Split'),
                ],
                selected: _splitCompare ? 2 : (_dark ? 0 : 1),
                onChanged: (v) => setState(() {
                  if (v == 2) {
                    _splitCompare = true;
                  } else {
                    _splitCompare = false;
                    _dark = v == 0;
                  }
                }),
              ),
              NSecondaryButton(
                onPressed: _pickWallpaper,
                icon: Icons.wallpaper_outlined,
                label: S.extraSfondo,
              ),
              if (image != null)
                TextButton(
                  onPressed: () => _setWallpaper(null),
                  child: Text(S.rimuovi),
                ),
            ],
          ),
          const SizedBox(height: AppSpace.xs),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final p in [
                  (0, 'Auto'),
                  (1, 'AMOLED'),
                  (2, S.pbPhaseLight),
                  (3, 'Red'),
                  (4, 'Glass'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpace.xs),
                    child: ChoiceChip(
                      label: Text(
                        p.$2,
                        style: TextStyle(fontSize: AppType.caption),
                      ),
                      selected: _presetBg == p.$1 && image == null,
                      onSelected: (_) {
                        _setWallpaper(null);
                        setState(() => _presetBg = p.$1);
                      },
                    ),
                  ),
                if (widget.onContactSheet != null)
                  ActionChip(
                    avatar: const Icon(Icons.grid_on_rounded, size: 15),
                    label: Text(
                      'Contact Sheet',
                      style: TextStyle(fontSize: AppType.caption),
                    ),
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onContactSheet!();
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.md),
          SizedBox(height: height.toDouble(), child: screen),
          if (widget.onApply != null) ...[
            const SizedBox(height: AppSpace.md),
            Row(
              children: [
                Expanded(
                  child: NSecondaryButton(
                    label: S.chiudi,
                    expand: true,
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
                const SizedBox(width: AppSpace.md),
                Expanded(
                  child: NPrimaryButton(
                    icon: Icons.bolt_rounded,
                    label: S.dpApplica,
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onApply!();
                    },
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LeftClipper extends CustomClipper<Rect> {
  const _LeftClipper(this.width);

  final double width;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, width, size.height);

  @override
  bool shouldReclip(covariant _LeftClipper old) => old.width != width;
}
