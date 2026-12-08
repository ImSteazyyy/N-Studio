import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import '../app/design_tokens.dart';
import '../app/theme.dart';
import '../l10n/strings.dart';
import '../workspace/workspace_controller.dart';
import '../workspace/workspace_view.dart' show WorkTile;
import 'common.dart';
import 'n_components.dart';

/// Full-screen swipeable Quick Review ("Tinder-style") con stack di carte,
/// fisica Spring, rotazione ±14°, timbri APPROVA/ESCLUDI, animazione sui
/// pulsanti, Undo e accesso rapido a Modifica icona.
class QuickReviewPage extends StatefulWidget {
  const QuickReviewPage({super.key, required this.controller});

  final WorkspaceController controller;

  @override
  State<QuickReviewPage> createState() => _QuickReviewPageState();
}

class _QuickReviewPageState extends State<QuickReviewPage>
    with TickerProviderStateMixin {
  int _index = 0;
  double _dragX = 0;
  double _dragY = 0;
  bool _animatingOut = false;
  late final AnimationController _anim;
  double _startX = 0;
  double _startY = 0;
  double _targetX = 0;
  double _targetY = 0;
  final List<({int index, WorkItem item, bool prevExcluded})> _history = [];

  @override
  void initState() {
    super.initState();
    _anim = AnimationController.unbounded(vsync: this)
      ..addListener(() {
        final t = _anim.value.clamp(0.0, 1.5);
        setState(() {
          _dragX = _startX + (_targetX - _startX) * t;
          _dragY = _startY + (_targetY - _startY) * t;
        });
      });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  void _springBack() {
    _startX = _dragX;
    _startY = _dragY;
    _targetX = 0;
    _targetY = 0;
    _anim.value = 0;
    const spring = SpringDescription(mass: 1.0, stiffness: 320.0, damping: 24.0);
    _anim.animateWith(SpringSimulation(spring, 0.0, 1.0, 0.0));
  }

  Future<void> _flyOut(
    WorkItem it, {
    required bool approve,
    required int total,
  }) async {
    if (_animatingOut) return;
    _animatingOut = true;
    HapticFeedback.lightImpact();
    final width = MediaQuery.of(context).size.width;
    _startX = _dragX;
    _startY = _dragY;
    _targetX = (approve ? 1.0 : -1.0) * (width * 1.15);
    _targetY = _dragY + 28.0;
    _anim.value = 0;
    await _anim.animateTo(
      1.0,
      duration: const Duration(milliseconds: 230),
      curve: Curves.easeOutCubic,
    );
    if (!mounted) return;
    _history.add((index: _index, item: it, prevExcluded: it.excluded));
    widget.controller.setItemExcluded(it, !approve);
    setState(() {
      _dragX = 0;
      _dragY = 0;
      _animatingOut = false;
      if (_index + 1 < total) {
        _index++;
      } else {
        Navigator.pop(context);
      }
    });
  }

  void _undoLast() {
    if (_history.isEmpty || _animatingOut) return;
    final last = _history.removeLast();
    widget.controller.setItemExcluded(last.item, last.prevExcluded);
    HapticFeedback.selectionClick();
    setState(() {
      _index = last.index;
      _dragX = 0;
      _dragY = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.controller.visibleItems;
    final hasCards = items.isNotEmpty && _index < items.length;
    final it = hasCards ? items[_index] : null;
    final nextIt = hasCards && _index + 1 < items.length ? items[_index + 1] : null;
    final isIt = Localizations.localeOf(context).languageCode == 'it';

    return Scaffold(
      body: Backdrop(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: Column(
              children: [
                LargeHeader(
                  'Quick Review',
                  subtitle: it == null
                      ? ''
                      : '${_index + 1} / ${items.length} · ${it.displayName}',
                  onBack: () => Navigator.pop(context),
                ),
                const SizedBox(height: AppSpace.lg),
                Expanded(
                  child: it == null
                      ? Center(
                          child: Text(
                            isIt ? 'Nessuna icona' : 'No icons',
                            style: TextStyle(color: Palette.text2),
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, box) {
                            final norm = (_dragX / (box.maxWidth * 0.45)).clamp(-1.0, 1.0);
                            final angleRad = norm * (14.0 * math.pi / 180.0);
                            return Stack(
                              alignment: Alignment.center,
                              children: [
                                if (nextIt != null)
                                  Transform.scale(
                                    scale: 0.94 + 0.06 * norm.abs(),
                                    child: Opacity(
                                      opacity: 0.50 + 0.35 * norm.abs(),
                                      child: _ReviewCard(
                                        item: nextIt,
                                        isIt: isIt,
                                        stampAlpha: 0,
                                        approveStamp: true,
                                      ),
                                    ),
                                  ),
                                GestureDetector(
                                  onPanUpdate: (d) {
                                    if (_animatingOut) return;
                                    _anim.stop();
                                    setState(() {
                                      _dragX += d.delta.dx;
                                      _dragY += d.delta.dy * 0.35;
                                    });
                                  },
                                  onPanEnd: (d) {
                                    if (_animatingOut) return;
                                    final vx = d.velocity.pixelsPerSecond.dx;
                                    if (_dragX > 110 || vx > 350) {
                                      _flyOut(it, approve: true, total: items.length);
                                    } else if (_dragX < -110 || vx < -350) {
                                      _flyOut(it, approve: false, total: items.length);
                                    } else {
                                      _springBack();
                                    }
                                  },
                                  child: Transform.translate(
                                    offset: Offset(_dragX, _dragY),
                                    child: Transform.rotate(
                                      angle: angleRad,
                                      child: _ReviewCard(
                                        item: it,
                                        isIt: isIt,
                                        stampAlpha: norm.abs().clamp(0.0, 1.0),
                                        approveStamp: _dragX >= 0,
                                        onEdit: () => WorkTile.menu(
                                          context,
                                          widget.controller,
                                          it,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                ),
                if (it != null) ...[
                  const SizedBox(height: AppSpace.lg),
                  Row(
                    children: [
                      Expanded(
                        child: NSecondaryButton(
                          key: const ValueKey('quick-review-exclude'),
                          icon: Icons.close_rounded,
                          label: isIt ? 'Escludi' : 'Exclude',
                          expand: true,
                          onPressed: () =>
                              _flyOut(it, approve: false, total: items.length),
                        ),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      IconButton.filledTonal(
                        key: const ValueKey('quick-review-undo'),
                        tooltip: isIt ? 'Annulla' : 'Undo',
                        onPressed: _history.isEmpty ? null : _undoLast,
                        icon: const Icon(Icons.undo_rounded),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: NPrimaryButton(
                          key: const ValueKey('quick-review-approve'),
                          icon: Icons.check_rounded,
                          label: isIt ? 'Approva' : 'Approve',
                          expand: true,
                          onPressed: () =>
                              _flyOut(it, approve: true, total: items.length),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({
    required this.item,
    required this.isIt,
    required this.stampAlpha,
    required this.approveStamp,
    this.onEdit,
  });

  final WorkItem item;
  final bool isIt;
  final double stampAlpha;
  final bool approveStamp;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final stampColor = approveStamp ? const Color(0xFF2E9E5B) : Palette.danger;
    final stampLabel = approveStamp
        ? (isIt ? 'APPROVA' : 'APPROVE')
        : (isIt ? 'ESCLUDI' : 'EXCLUDE');
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Palette.card,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(
          color: stampAlpha > 0.12
              ? stampColor.withValues(alpha: 0.65 * stampAlpha)
              : Palette.text3.withValues(alpha: 0.2),
          width: stampAlpha > 0.12 ? 2 : 1,
        ),
      ),
      padding: const EdgeInsets.all(AppSpace.xl),
      child: Stack(
        children: [
          if (onEdit != null)
            Positioned(
              right: 0,
              top: 0,
              child: TextButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.tune_rounded, size: 18),
                label: Text(isIt ? 'Modifica' : 'Edit'),
              ),
            ),
          if (stampAlpha > 0.05)
            Positioned(
              left: approveStamp ? 8 : null,
              right: approveStamp ? null : 8,
              top: 8,
              child: Opacity(
                opacity: stampAlpha,
                child: Transform.rotate(
                  angle: approveStamp ? -0.18 : 0.18,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: stampColor, width: 2.5),
                      color: stampColor.withValues(alpha: 0.12),
                    ),
                    child: Text(
                      stampLabel,
                      style: TextStyle(
                        color: stampColor,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 148,
                  height: 148,
                  child: IconImage(
                    path: item.outputPath ?? item.path,
                    bytes: item.outputPath == null ? item.bytes : null,
                  ),
                ),
                const SizedBox(height: AppSpace.lg),
                Text(
                  item.displayName,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: Palette.text,
                  ),
                ),
                const SizedBox(height: AppSpace.xs),
                Text(
                  '${item.name} · ${item.excluded ? (isIt ? 'Esclusa' : 'Excluded') : (isIt ? 'Inclusa' : 'Included')}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: AppType.label,
                    color: item.excluded ? Palette.danger : Palette.text2,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Interactive 4x5 / 5x6 Home Screen Preview grid with simulated Nothing OS dock.
class HomePreviewSheet extends StatefulWidget {
  const HomePreviewSheet({super.key, required this.items});

  final List<WorkItem> items;

  @override
  State<HomePreviewSheet> createState() => _HomePreviewSheetState();
}

class _HomePreviewSheetState extends State<HomePreviewSheet> {
  int _cols = 4;
  bool _darkBg = true;

  @override
  Widget build(BuildContext context) {
    final active = [
      for (final i in widget.items)
        if (!i.excluded && ((i.outputPath ?? i.path) != null || i.bytes != null)) i,
    ];
    final gridItems = active.take(_cols * 4).toList();
    final dockItems = active.take(_cols).toList();

    return Scaffold(
      backgroundColor: _darkBg ? kNothingBlack : const Color(0xFFF2F2F2),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.lg),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: S.chiudi,
                    icon: Icon(
                      Icons.close_rounded,
                      color: _darkBg ? Colors.white : Colors.black,
                    ),
                    onPressed: () => Navigator.pop(context),
                  ),
                  const Spacer(),
                  NSegmented<int>(
                    segments: const [
                      NSegment(4, '4x5'),
                      NSegment(5, '5x6'),
                    ],
                    selected: _cols,
                    onChanged: (v) => setState(() => _cols = v),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  IconButton(
                    tooltip: _darkBg ? S.anteprimaChiaro : S.anteprimaScuro,
                    icon: Icon(
                      _darkBg
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                      color: _darkBg ? Colors.white : Colors.black,
                    ),
                    onPressed: () => setState(() => _darkBg = !_darkBg),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.md),
              Expanded(
                child: GridView.builder(
                  itemCount: gridItems.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: _cols,
                    mainAxisSpacing: AppSpace.md,
                    crossAxisSpacing: AppSpace.md,
                    childAspectRatio: 0.85,
                  ),
                  itemBuilder: (_, idx) {
                    final it = gridItems[idx];
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Expanded(
                          child: IconImage(
                            path: it.outputPath ?? it.path,
                            bytes: it.outputPath == null ? it.bytes : null,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          it.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: _darkBg ? Colors.white70 : Colors.black87,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.md,
                  vertical: AppSpace.sm,
                ),
                decoration: BoxDecoration(
                  color: (_darkBg ? Colors.white : Colors.black).withValues(
                    alpha: 0.08,
                  ),
                  borderRadius: BorderRadius.circular(AppRadius.xl),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    for (final it in dockItems)
                      SizedBox(
                        width: 48,
                        height: 48,
                        child: IconImage(
                          path: it.outputPath ?? it.path,
                          bytes: it.outputPath == null ? it.bytes : null,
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
