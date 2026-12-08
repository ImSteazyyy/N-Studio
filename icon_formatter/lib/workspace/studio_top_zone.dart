import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/theme.dart';
import '../l10n/strings.dart';
import '../services/export_service.dart';
import '../widgets/app_search.dart';
import '../widgets/common.dart';
import '../widgets/display_fx.dart';
import '../widgets/scroll_fade.dart';
import '../widgets/hand_edit_note.dart';
import '../services/batch_controller.dart' show kEditAppliedNote;
import '../src/rust/api/engine.dart' show ItemResult, PreviewResult;
import 'workspace_controller.dart';
import 'workspace_view.dart' show WorkTile;

/// Height of the Studio search row (52 dp, one row, no floating pill).
const double kStudioSearchRowHeight = 52;

/// Side of the Before/After square in the Studio preview card.
const double kStudioThumb = 84;

/// Phone preview card: the Before/After square on the left, the clean app name,
/// the status chip on its own line, and the zoom / save / more buttons.
class StudioPreviewCard extends StatelessWidget {
  const StudioPreviewCard({super.key, required this.c});

  final WorkspaceController c;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final it = c.selected;
        if (it == null) return const SizedBox.shrink();
        final info = c.previewInfo;
        final r = it.result;
        final name = it.displayName;
        final status = _statusOf(r, info);
        final thumb = Container(
          width: kStudioThumb,
          height: kStudioThumb,
          padding: const EdgeInsets.all(AppSpace.xs),
          decoration: BoxDecoration(
            color: context.tokens.page.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Palette.fg.withValues(alpha: 0.08)),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: c.previewPng != null
                ? GlyphGlow(child: IconImage(bytes: c.previewPng))
                : Center(
                    child: c.previewError != null
                        ? Tooltip(
                            message: c.previewError!,
                            child: Icon(
                              Icons.broken_image_outlined,
                              color: Palette.danger,
                            ),
                          )
                        : const CircularProgressIndicator(strokeWidth: 2),
                  ),
          ),
        );
        final zoom = _ActionIcon(
          key: const ValueKey('preview-zoom'),
          tooltip: S.ingrandisci,
          icon: Icons.zoom_in,
          onPressed: c.previewPng == null
              ? null
              : () => showZoom(
                  context,
                  bytes: c.previewPng,
                  title: it.displayName,
                  beforeBytes: it.bytes,
                  beforePath: it.path,
                ),
        );
        final save = _ActionIcon(
          key: const ValueKey('preview-save'),
          tooltip: S.salvaQuestaIconaPng,
          icon: Icons.download_outlined,
          onPressed: c.previewPng == null
              ? null
              : () async {
                  final res = await ExportService.saveSingle(
                    c.previewPng!,
                    '${it.name}.png',
                  );
                  if (res != null && context.mounted) {
                    showMsg(
                      context,
                      '${res.message}${res.location != null ? ': ${res.location}' : ''}',
                    );
                  }
                },
        );
        final more = _ActionIcon(
          key: const ValueKey('preview-more'),
          tooltip: S.menuEditOne,
          icon: Icons.tune_rounded,
          onPressed: () => WorkTile.menu(context, c, it),
        );
        return Container(
          padding: const EdgeInsets.all(AppSpace.sm),
          decoration: BoxDecoration(
            color: Palette.card,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Palette.fg.withValues(alpha: 0.08)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.md,
                  AppSpace.xs,
                  AppSpace.md,
                  AppSpace.sm,
                ),
                decoration: BoxDecoration(
                  color: context.tokens.page.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Palette.fg.withValues(alpha: 0.06)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    if (status != null)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpace.sm,
                            vertical: AppSpace.xxs,
                          ),
                          decoration: BoxDecoration(
                            color: Palette.card.withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Palette.fg.withValues(alpha: 0.08),
                            ),
                          ),
                          child: _StatusChip(status),
                        ),
                      ),
                    thumb,
                    const SizedBox(height: AppSpace.xs),
                    Text(
                      name,
                      key: const ValueKey('preview-name'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: UiText.sheetTitle(context).copyWith(height: 1.2),
                    ),
                    if (info != null && info.notes.contains(kEditAppliedNote))
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpace.xs),
                        child: HandEditNote(
                          onRestore: () => c.restoreAutomatic(it),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              Row(
                children: [
                  Expanded(child: zoom),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(child: save),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(child: more),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

/// What the status chip says about the icon, from the preview and the batch result.
class StudioStatus {
  const StudioStatus(this.label, this.icon, this.color);
  final String label;
  final IconData icon;
  final Color color;
}

/// Cleaned, Needs a look or Original kept. Null until there is a preview.
StudioStatus? _statusOf(ItemResult? r, PreviewResult? info) {
  if (info == null) return null;
  if (info.ambiguous) {
    return StudioStatus(
      S.studioStatoVerifica,
      Icons.error_outline_rounded,
      Palette.warn,
    );
  }
  // a failed icon keeps its original look
  if (r != null && !r.ok) {
    return StudioStatus(
      S.studioStatoOriginale,
      Icons.image_outlined,
      Palette.text2,
    );
  }
  return StudioStatus(
    S.studioStatoPulita,
    Icons.check_circle_outline_rounded,
    Palette.ok,
  );
}

class _StatusChip extends StatelessWidget {
  const _StatusChip(this.status);
  final StudioStatus status;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(status.icon, size: 18, color: status.color),
        const SizedBox(width: AppSpace.xs),
        // shrinks rather than cutting the word
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              status.label,
              key: const ValueKey('preview-status'),
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: status.color,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 40 dp icon in a 40 dp row, with a 48 dp touch area that overflows the row
/// (the row stays 40 dp high, the touch target stays 48 dp).
class _ActionIcon extends StatelessWidget {
  const _ActionIcon({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });
  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: OverflowBox(
        maxHeight: kTouchMin,
        child: Tooltip(
          message: tooltip,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: onPressed,
              child: SizedBox(
                height: kTouchMin,
                child: Center(
                  child: Container(
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Palette.fg.withValues(
                        alpha: onPressed == null ? 0.04 : 0.08,
                      ),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: Palette.fg.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Icon(
                      icon,
                      size: 20,
                      color: onPressed == null ? Palette.text3 : Palette.text,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The search row of the list: an input pill in the control fill and a 48 dp
/// sort / filter circle beside it. One row, no floating pill.
class StudioSearchRow extends StatelessWidget {
  const StudioSearchRow({
    super.key,
    required this.controller,
    required this.hint,
    required this.filterTooltip,
    required this.filterOn,
    required this.onChanged,
    required this.onClear,
    required this.onFilter,
  });

  final TextEditingController controller;
  final String hint;
  final String filterTooltip;
  final bool filterOn;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final VoidCallback onFilter;

  @override
  Widget build(BuildContext context) {
    // the shared AppSearchField: pill, filter disc beside it, one height
    return SizedBox(
      height: kStudioSearchRowHeight,
      child: Center(
        child: AppSearchField(
          fieldKey: const ValueKey('studio-search'),
          filterKey: const ValueKey('studio-arrange'),
          controller: controller,
          hint: hint,
          filterTooltip: filterTooltip,
          filterOn: filterOn,
          onChanged: onChanged,
          onClear: onClear,
          onFilter: onFilter,
        ),
      ),
    );
  }
}

/// Pinned header of the grid: the search row on a solid [color], then a soft
/// fade into the content beneath it (no hard line).
class SolidSearchHeader extends SliverPersistentHeaderDelegate {
  SolidSearchHeader({required this.child, required this.color});

  final Widget child;
  final Color color;

  static const double fadeH = kScrollFadeH;
  static const double extent = kStudioSearchRowHeight + fadeH;

  @override
  double get minExtent => extent;
  @override
  double get maxExtent => extent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    return SizedBox(
      key: const ValueKey('pinned-search-band'),
      height: extent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ColoredBox(
            key: const ValueKey('pinned-search-surface'),
            color: color,
            child: SizedBox(height: kStudioSearchRowHeight, child: child),
          ),
          Expanded(child: _PinnedFade(color: color)),
        ],
      ),
    );
  }

  @override
  bool shouldRebuild(covariant SolidSearchHeader old) =>
      old.child != child || old.color != color;
}

class _PinnedFade extends StatefulWidget {
  const _PinnedFade({required this.color});
  final Color color;

  @override
  State<_PinnedFade> createState() => _PinnedFadeState();
}

class _PinnedFadeState extends State<_PinnedFade> {
  ScrollPosition? _pos;
  bool _show = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = Scrollable.maybeOf(context)?.position;
    if (next != _pos) {
      _pos?.removeListener(_onScroll);
      _pos = next;
      _pos?.addListener(_onScroll);
    }
    _show = (_pos?.pixels ?? 0) > 0;
  }

  @override
  void dispose() {
    _pos?.removeListener(_onScroll);
    super.dispose();
  }

  void _onScroll() {
    final show = (_pos?.pixels ?? 0) > 0;
    if (show != _show && mounted) setState(() => _show = show);
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SizedBox.expand(
        child: Opacity(
          key: const ValueKey('pinned-search-fade'),
          opacity: _show ? 1 : 0,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: scrollFadeGradient(widget.color, fromTop: true),
            ),
          ),
        ),
      ),
    );
  }
}
