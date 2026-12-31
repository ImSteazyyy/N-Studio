import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app/design_tokens.dart';
import '../app/storage.dart';
import '../extras/widget_studio_view.dart';
import '../l10n/strings.dart';
import '../services/platform_service.dart';
import '../widgets/common.dart';
import '../widgets/empty_guide.dart';
import '../widgets/liquid_glass.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/n_components.dart';
import '../widgets/secondary_dock.dart';
import 'cw_editor_page.dart';
import 'cw_model.dart';
import 'cw_ops.dart';
import 'cw_preview.dart';
import 'cw_store.dart';
import 'cw_templates.dart';

/// The Widget tab: the custom widgets the user made, the starter templates,
/// and the two built-in widgets (pack status and Quick apps).
class CwHomePage extends StatefulWidget {
  const CwHomePage({super.key, this.store, this.showBack = false});

  /// Where the widgets are kept. Null: the app's data folder.
  final CwStore? store;

  /// When pushed inside a nested navigator (from Create), show a back arrow.
  final bool showBack;

  @override
  State<CwHomePage> createState() => _CwHomePageState();
}

class _CwHomePageState extends State<CwHomePage> {
  CwStore? _store;
  List<CwWidget> _widgets = const [];
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _store =
        widget.store ??
        (AppPaths.ready
            ? CwStore(Directory(p.join(AppPaths.I.root.path, 'custom_widgets')))
            : null);
    if (_store == null) {
      _loaded = true;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    final s = _store;
    final list = s == null ? <CwWidget>[] : await s.list();
    if (!mounted) return;
    setState(() {
      _widgets = list;
      _loaded = true;
    });
  }

  Future<void> _open(CwWidget w) async {
    final s = _store;
    if (s == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CwEditorPage(store: s, initial: w),
      ),
    );
    _load();
  }

  /// A new widget from a template (or a blank one), with its own id.
  CwWidget _fresh(CwWidget tpl, String name) => tpl.copyWith(
    id: cwNewId('w'),
    name: name,
    layers: [for (final l in tpl.layers) l.copyWith(id: cwNewId('l'))],
  );

  void _chooseTemplate() {
    final t = context.tokens;
    showAppSheet<void>(
      context: context,
      builder: (ctx) {
        final tpls = cwTemplates(t);
        final names = [S.cwTplClock, S.cwTplDate, S.cwTplDock, S.cwTplBlank];
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.fromLTRB(
              kPageGutter,
              AppSpace.lg,
              kPageGutter,
              dockScrollBottom(ctx),
            ),
            children: [
              _TabHeading(S.cwTemplates),
              const SizedBox(height: AppSpace.sm),
              for (var i = 0; i < tpls.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.sm),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 96,
                        child: AspectRatio(
                          aspectRatio: tpls[i].cols / tpls[i].rows,
                          child: CwPreview(
                            widget: tpls[i],
                            assetFile: (_) => null,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpace.md),
                      Expanded(
                        child: NSecondaryButton(
                          key: ValueKey('cw-tpl-${tpls[i].id}'),
                          label: names[i],
                          expand: true,
                          onPressed: () {
                            Navigator.of(ctx).pop();
                            _createAndOpen(_fresh(tpls[i], names[i]));
                          },
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _createAndOpen(CwWidget w) async {
    final s = _store;
    if (s == null) return;
    await s.save(w);
    await _load();
    if (!mounted) return;
    await _open(w);
  }

  Future<void> _delete(CwWidget w) async {
    final ok = await confirm(
      context,
      S.cwDeleteTitle,
      S.cwDeleteBody,
      ok: S.elimina,
      destructive: true,
    );
    if (!ok) return;
    try {
      await _store?.delete(w.id);
      await PlatformService.cwDelete(w.id);
      if (mounted) showMsg(context, S.cwDeleteDone);
    } catch (e) {
      if (mounted) showErr(context, e);
    }
    _load();
  }

  Future<void> _openBuiltIn(Widget page) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final tpls = cwTemplates(t);
    final tplNames = [S.cwTplClock, S.cwTplDate, S.cwTplDock, S.cwTplBlank];
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: !_loaded
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      pageGutter(context),
                      AppSpace.lg,
                      pageGutter(context),
                      0,
                    ),
                    child: SizedBox(
                      height: 56,
                      child: Center(
                        child: Text(
                          S.cwTab,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: UiText.screenTitle(context),
                        ),
                      ),
                    ),
                  ),
                  const Expanded(
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ],
              )
            : Stack(
                children: [
                  ListView(
                    padding: EdgeInsets.fromLTRB(
                      pageGutter(context),
                      dockPadding(context).top,
                      pageGutter(context),
                      secondaryDockScrollBottom(context),
                    ),
                    children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        if (widget.showBack)
                          Positioned(
                            left: 0,
                            child: IconButton(
                              tooltip: MaterialLocalizations.of(
                                context,
                              ).backButtonTooltip,
                              icon: const Icon(Icons.arrow_back_rounded),
                              onPressed: () => Navigator.of(context).maybePop(),
                            ),
                          ),
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              S.cwTab,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: UiText.screenTitle(context),
                            ),
                            Text(
                              '${_widgets.length} ${S.cwMine.toLowerCase()}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: UiText.caption(context),
                            ),
                          ],
                        ),
                        // the primary action moved to the shared 3-pill SecondaryDock below
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  SheetSectionLabel(S.cwTemplates),
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisExtent: 120,
                          crossAxisSpacing: AppSpace.sm,
                          mainAxisSpacing: AppSpace.sm,
                        ),
                    itemCount: tpls.length,
                    itemBuilder: (context, i) => SheetCard(
                      padding: EdgeInsets.zero,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AppRadius.lg),
                        onTap: () =>
                            _createAndOpen(_fresh(tpls[i], tplNames[i])),
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpace.md),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Expanded(
                                child: Center(
                                  child: AspectRatio(
                                    aspectRatio: tpls[i].cols / tpls[i].rows,
                                    child: CwPreview(
                                      widget: tpls[i],
                                      assetFile: (_) => null,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: AppSpace.xs),
                              Text(
                                tplNames[i],
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: AppType.body,
                                  fontWeight: FontWeight.w600,
                                  color: t.text,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                  if (_widgets.isEmpty)
                    SheetCard(
                      key: const ValueKey('cw-empty-compact'),
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        children: [
                          Text(
                            S.cwEmptyTitle,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: AppType.bodyLarge,
                              fontWeight: FontWeight.w600,
                              color: t.text,
                            ),
                          ),
                          const SizedBox(height: AppSpace.xxs),
                          Text(
                            S.cwEmptyBody,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: AppType.label,
                              color: t.text2,
                            ),
                          ),
                        ],
                      ),
                    )
                  else ...[
                    SheetSectionLabel(S.cwMine),
                    for (final w in _widgets)
                      _WidgetCard(
                        key: ValueKey('cw-card-${w.id}'),
                        widget: w,
                        store: _store,
                        onOpen: () => _open(w),
                        onDelete: () => _delete(w),
                      ),
                  ],
                  SheetSectionLabel(S.cwBuiltIn),
                  Text(
                    S.cwBuiltInSub,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: AppType.label, color: t.text2),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  Container(
                    decoration: BoxDecoration(
                      color: t.card,
                      borderRadius: BorderRadius.circular(AppRadius.card),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        key: const ValueKey('cw-builtin-studio'),
                        onTap: () => _openBuiltIn(const WidgetStudioPage()),
                        child: Padding(
                          padding: const EdgeInsets.all(AppSpace.lg),
                          child: Row(
                            children: [
                              const NSettingsIconBox(Icons.widgets_outlined),
                              const SizedBox(width: AppSpace.md),
                              Expanded(
                                child: Text(
                                  S.wsTitle,
                                  style: TextStyle(
                                    fontSize: AppType.bodyLarge,
                                    fontWeight: FontWeight.w600,
                                    color: t.text,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.arrow_outward_rounded,
                                size: 18,
                                color: t.text3,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
                  Positioned(
                    left: AppSpace.lg,
                    right: AppSpace.lg,
                    bottom: secondaryDockBottom(context),
                    child: SecondaryDock(
                      leadingIcon: Icons.dashboard_customize_outlined,
                      leadingTooltip: S.cwTemplates,
                      onLeadingTap: _chooseTemplate,
                      centerKey: const ValueKey('cw-new'),
                      centerIcon: Icons.add_rounded,
                      centerLabel: S.cwNew,
                      centerActive: true,
                      onCenterTap: _chooseTemplate,
                      moreTooltip: S.altreAzioni,
                      onMoreTap: () => showMenuSheet<void>(
                        context,
                        title: S.cwTab,
                        rows: (sheet) => [
                          MenuRow(
                            icon: Icons.add_rounded,
                            title: S.cwNew,
                            onTap: () {
                              Navigator.of(sheet).pop();
                              _chooseTemplate();
                            },
                          ),
                          MenuRow(
                            icon: Icons.refresh_rounded,
                            title: S.ricarica,
                            onTap: () {
                              Navigator.of(sheet).pop();
                              _load();
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// One saved widget: a small preview, its name and size, and delete.
class _WidgetCard extends StatelessWidget {
  const _WidgetCard({
    super.key,
    required this.widget,
    required this.store,
    required this.onOpen,
    required this.onDelete,
  });

  final CwWidget widget;
  final CwStore? store;
  final VoidCallback onOpen;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    final w = widget;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.sm),
      child: Container(
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        padding: const EdgeInsets.all(AppSpace.sm),
        child: Row(
          children: [
            SizedBox(
              width: 104,
              child: AspectRatio(
                aspectRatio: w.cols / w.rows,
                child: CwPreview(
                  widget: w,
                  assetFile: (n) => store?.assetFile(w.id, n),
                ),
              ),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(AppRadius.md),
                onTap: onOpen,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        w.name.isEmpty ? S.cwNew : w.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.bodyLarge,
                          color: t.text,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        '${w.cols}×${w.rows}',
                        style: TextStyle(
                          fontSize: AppType.body,
                          color: t.text3,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconAction(
              icon: Icons.delete_outline_rounded,
              tooltip: S.cwDelete,
              onPressed: onDelete,
            ),
          ],
        ),
      ),
    );
  }
}

/// Three synthetic widget tiles (a clock, a bar, a dot) for the empty state.
class _WidgetMock extends StatelessWidget {
  const _WidgetMock();

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    Widget tile(double w, Widget child) => Container(
      width: w,
      height: 56,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: t.raised,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: child,
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        tile(
          84,
          // shrinks at large text instead of overflowing its tile
          FittedBox(
            child: Text(
              '10:10',
              style: TextStyle(
                fontSize: AppType.title,
                fontWeight: FontWeight.w700,
                color: t.text,
              ),
            ),
          ),
        ),
        const SizedBox(width: AppSpace.sm),
        tile(
          84,
          FractionallySizedBox(
            widthFactor: 0.6,
            child: Container(
              height: 6,
              decoration: BoxDecoration(
                color: t.accentRed,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ),
        const SizedBox(width: AppSpace.sm),
        tile(56, Icon(Icons.circle, size: 18, color: t.text)),
      ],
    );
  }
}

/// Section heading of this tab: 15 dp semibold, the readable size (the small
/// caps of [NSectionHeader] are too small for a tab of cards and helper text).
class _TabHeading extends StatelessWidget {
  const _TabHeading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: AppSpace.xs),
    child: Text(
      text,
      style: TextStyle(
        fontSize: AppType.bodyLarge,
        fontWeight: FontWeight.w600,
        color: context.tokens.text,
      ),
    ),
  );
}
