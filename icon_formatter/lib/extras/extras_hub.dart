import 'dart:io';

import 'package:flutter/material.dart';

import '../app/design_tokens.dart';
import '../app/state.dart';
import '../l10n/strings.dart';
import '../screens/pack/pb_controller.dart';
import '../screens/premium_screen.dart';
import '../services/gemini_key_store.dart';
import '../services/gemini_settings.dart';
import '../services/premium_service.dart';
import '../widgets/common.dart' show dockPadding, pageWithHeader, showMsg;
import '../widgets/n_components.dart';
import '../widgets/tour2_visibility.dart' show requestedTab;
import '../workspace/adjust_panel.dart' show openShapeStudio;
import 'dock_view.dart';
import 'gemini_page.dart';
import 'hub_art.dart';
import 'inspector_view.dart';
import 'qr_view.dart';
import 'suggest_view.dart';
import 'wallpaper_view.dart';

/// The Extras page. This file is loaded on demand (deferred import in
/// extras_entry.dart), so none of these screens cost anything at start-up.
/// Cards are grouped: Create, Tools, Share.
class ExtrasHubScreen extends StatefulWidget {
  const ExtrasHubScreen({
    super.key,
    this.embedded = false,
    this.title,
    this.onOpenStudio,
    this.onOpenWidget,
  });

  /// True on the bottom tab: the header has no back arrow.
  final bool embedded;

  /// Optional header override (e.g. "Create" when unified in 3-tab mode).
  final String? title;

  /// When provided, Studio and Widget are shown as large top tiles in this page
  /// so the user accesses every creation feature without nested submenus.
  final VoidCallback? onOpenStudio;
  final VoidCallback? onOpenWidget;

  @override
  State<ExtrasHubScreen> createState() => _ExtrasHubScreenState();
}

class _ExtrasHubScreenState extends State<ExtrasHubScreen> {
  // the AI card explains its gate while the user has not accepted the consent
  bool _aiConsent = false;
  // Hidden unless the user explicitly configured a personal Gemini API key.
  bool _hasGeminiKey = false;

  @override
  void initState() {
    super.initState();
    _loadConsent();
  }

  Future<void> _loadConsent() async {
    try {
      // app() reads AppPaths, which is not set up in some tests: then no gate note
      final s = GeminiSettings.app();
      await s.load();
      if (mounted) setState(() => _aiConsent = s.consent);
    } catch (_) {}
    try {
      final hasKey = await GeminiKeyStore.hasKey();
      if (mounted) setState(() => _hasGeminiKey = hasKey);
    } catch (_) {}
  }

  void _open(BuildContext context, Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  @override
  Widget build(BuildContext context) {
    final unified = widget.onOpenStudio != null || widget.onOpenWidget != null;
    return pageWithHeader(
      context,
      widget.title ?? S.xtExtras,
      ListView(
        padding: EdgeInsets.fromLTRB(
          pageGutter(context),
          AppSpace.xs,
          pageGutter(context),
          dockPadding(context).bottom,
        ),
        children: [
          if (!unified)
            NSectionHeader(S.xtGroupCreate)
          else
            const SizedBox(height: AppSpace.sm),
          if (unified)
            _BentoRow(
              left: _HubCard(
                id: 'create-open-studio',
                art: HubArt.studio,
                title: S.studio,
                line: S.creaStudioSub,
                onTap: widget.onOpenStudio ?? () {},
              ),
              right: _HubCard(
                id: 'create-open-widget',
                art: HubArt.widget,
                title: S.cwTab,
                line: S.creaWidgetSub,
                onTap: widget.onOpenWidget ?? () {},
              ),
            ),
          Builder(
            builder: (context) {
              final wallpaperCard = _HubCard(
                id: 'extra-wallpaper',
                art: HubArt.wallpaper,
                title: S.xtWallTitle,
                line: S.xtWallSub,
                onTap: () => _open(
                  context,
                  _Page(title: S.xtWallTitle, body: const WallpaperPage()),
                ),
              );
              if (!_hasGeminiKey) return wallpaperCard;
              return _BentoRow(
                left: wallpaperCard,
                right: _HubCard(
                  id: 'extra-gemini',
                  art: HubArt.ai,
                  title: S.xtGemTitle,
                  line: S.xtGemSub,
                  note: _aiConsent ? null : S.xtGemLocked,
                  onTap: () {
                    final gemini = GlobalKey<GeminiPageState>();
                    _open(
                      context,
                      _Page(
                        title: S.xtGemTitle,
                        body: GeminiPage(
                          key: gemini,
                          onOpenStudio: () {
                            Navigator.of(context).pop();
                            requestedTab.value = 'studio';
                          },
                        ),
                        corner: IconButton(
                          key: const ValueKey('gem-key'),
                          tooltip: S.gemManage,
                          icon: const Icon(Icons.key_rounded),
                          onPressed: () => gemini.currentState?.openKeySheet(),
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          ),
          NSectionHeader(S.xtGroupTools),
          _BentoRow(
            left: _HubCard(
              id: 'extra-dock',
              art: HubArt.dock,
              title: S.xtDockTitle,
              line: S.xtDockSub,
              onTap: () async {
                if (!await requirePremium(
                      context,
                      feature: ProFeature.smartDock,
                    ) ||
                    !context.mounted) {
                  return;
                }
                _open(context, const _DockPage());
              },
            ),
            right: _HubCard(
              id: 'extra-inspector',
              art: HubArt.inspector,
              title: S.xtInspTitle,
              line: S.xtInspSub,
              onTap: () => _open(
                context,
                _Page(title: S.xtInspTitle, body: const PackInspectorPage()),
              ),
            ),
          ),
          _BentoRow(
            left: _HubCard(
              id: 'extra-suggest',
              art: HubArt.suggest,
              title: S.xtSugTitle,
              line: S.xtSugSub,
              onTap: () => _open(context, const _SuggestPage()),
            ),
            right: _HubCard(
              id: 'extra-shapes',
              art: HubArt.shapes,
              title: S.shpTitle,
              line: S.shpSub,
              onTap: () => openShapeStudio(
                context,
                AppState.I,
                AppState.I.activePreset.lucent ?? AppState.I.lucent,
              ),
            ),
          ),
          NSectionHeader(S.xtGroupShare),
          _HubCard(
            id: 'extra-qr',
            art: HubArt.qr,
            title: S.xtQrTitle,
            line: S.xtQrSub,
            onTap: () async {
              if (!await requirePremium(
                    context,
                    feature: ProFeature.qrShare,
                  ) ||
                  !context.mounted) {
                return;
              }
              _open(
                context,
                _Page(title: S.xtQrTitle, body: const QrSharePage()),
              );
            },
          ),
          // Widget Studio is off in 1.1.0 (it returns as its own Widget tab):
          // the page stays in lib/extras/widget_studio_view.dart.
        ],
      ),
      back: !widget.embedded,
    );
  }
}

class _BentoRow extends StatelessWidget {
  const _BentoRow({required this.left, required this.right});
  final Widget left;
  final Widget right;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: left),
          const SizedBox(width: AppSpace.sm),
          Expanded(child: right),
        ],
      ),
    );
  }
}

/// A page with its own app bar and a body (used by the simpler tools).
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.body, this.corner});

  final String title;
  final Widget body;

  /// Top-right header button, if the page has one.
  final Widget? corner;

  @override
  Widget build(BuildContext context) =>
      pageWithHeader(context, title, body, corner: corner);
}

/// One extra: an illustration, its name, one line, and the action. The whole
/// card is the button ([id] is its key, for tests). [note] explains a gate.
class _HubCard extends StatelessWidget {
  const _HubCard({
    required this.id,
    required this.art,
    required this.title,
    required this.line,
    required this.onTap,
    this.note,
  });

  final String id;
  final HubArt art;
  final String title;
  final String line;
  final String? note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.tokens;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.sm),
      child: Container(
        decoration: BoxDecoration(
          color: t.card,
          borderRadius: BorderRadius.circular(AppRadius.card),
        ),
        clipBehavior: Clip.antiAlias,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: ValueKey(id),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        child: SizedBox(
                          width: 56,
                          height: 56,
                          child: CustomPaint(
                            painter: HubArtPainter(art, t),
                            size: Size.infinite,
                          ),
                        ),
                      ),
                      Icon(
                        note != null
                            ? Icons.lock_outline_rounded
                            : Icons.arrow_outward_rounded,
                        size: 18,
                        color: note != null ? t.warn : t.text3,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpace.md),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: AppType.bodyLarge,
                          fontWeight: FontWeight.w600,
                          color: t.text,
                        ),
                      ),
                      const SizedBox(height: AppSpace.xxs),
                      Text(
                        line,
                        style: TextStyle(fontSize: AppType.label, color: t.text2),
                      ),
                      if (note != null) ...[
                        const SizedBox(height: AppSpace.xs),
                        Text(
                          note!,
                          style: TextStyle(
                            fontSize: AppType.caption,
                            color: t.warn,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
      ),
      ),
    );
  }
}

/// Smart Dock page: the builder's apps and icons, loaded when the page opens.
class _DockPage extends StatefulWidget {
  const _DockPage();

  @override
  State<_DockPage> createState() => _DockPageState();
}

class _DockPageState extends State<_DockPage> {
  final _c = PackBuilderController.I;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid && _c.rows.isEmpty) _c.loadCatalog();
  }

  @override
  Widget build(BuildContext context) {
    return pageWithHeader(
      context,
      S.xtDockTitle,
      ListenableBuilder(
        listenable: _c,
        builder: (context, _) => DockCustomizerView(
          apps: _c.rows,
          generated: _c.generated,
          busy: _c.busy,
          onApply: _c.renderPicked,
        ),
      ),
    );
  }
}

/// Smart Icon Suggester page: apps without an icon, with the pack's icons to choose from.
class _SuggestPage extends StatefulWidget {
  const _SuggestPage();

  @override
  State<_SuggestPage> createState() => _SuggestPageState();
}

class _SuggestPageState extends State<_SuggestPage> {
  final _c = PackBuilderController.I;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid && _c.rows.isEmpty) _c.loadCatalog();
  }

  @override
  Widget build(BuildContext context) {
    return pageWithHeader(
      context,
      S.xtSugTitle,
      ListenableBuilder(
        listenable: _c,
        builder: (context, _) => IconSuggesterView(
          rows: _c.rows,
          generated: _c.generated,
          onAccept: (row, icon) {
            _c.acceptSuggestion(row, icon);
            showMsg(context, S.xtSugDone);
          },
        ),
      ),
    );
  }
}
