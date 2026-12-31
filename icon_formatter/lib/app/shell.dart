import 'design_tokens.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../custom_widget/cw_home_page.dart';
import '../extras/extras_entry.dart';
import '../screens/settings_whats_new.dart';
import '../screens/pack_builder_screen.dart';
import '../services/haptics.dart';
import '../services/platform_service.dart';
import '../services/update_check.dart';
import '../screens/create_hub_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/studio_screen.dart';
import '../widgets/common.dart';
import '../widgets/liquid_glass.dart';
import 'nav_pill.dart';
import 'nav_scroll_top.dart';
import '../widgets/tour2_visibility.dart';
import '../widgets/secondary_dock.dart';
import '../widgets/toasts.dart';
import 'state.dart';
import '../l10n/strings.dart';

class _Dest {
  const _Dest(this.id, this.label, this.icon, [this.shortLabel]);

  final String id;
  final String label;
  final IconData icon;
  final String? shortLabel;

  /// Compact label for the phone tab bar.
  String get short => shortLabel ?? label;

  /// Filled icon of the selected tab (the outline [icon] is shown when idle).
  IconData get selectedIcon => switch (id) {
    'create' => Icons.add_circle_rounded,
    'studio' => Icons.auto_awesome_mosaic_rounded,
    'builder' => Icons.apps_rounded,
    'widget' => Icons.widgets_rounded,
    'extras' => Icons.extension_rounded,
    'settings' => Icons.settings_rounded,
    _ => icon,
  };
}

/// Destinations: default 3-tab (`Create | Icons | Settings`, Icons in center),
/// or extended 5-tab (`Studio | Widget | Icons | Extras | Settings`, Icons in center).
List<_Dest> _destsFor({required bool fiveTabs}) {
  if (fiveTabs) {
    return [
      _Dest('studio', S.studio, Icons.auto_awesome_mosaic_outlined),
      _Dest('widget', S.cwTab, Icons.widgets_outlined),
      _Dest('builder', S.ux3uIcons, Icons.apps_outlined),
      _Dest('extras', S.xtExtras, Icons.extension_outlined),
      _Dest('settings', S.impostazioni, Icons.settings_outlined, S.opzioni),
    ];
  }
  return [
    _Dest('create', S.navCreateTab, Icons.add_circle_outline_rounded),
    _Dest('builder', S.ux3uIcons, Icons.apps_outlined),
    _Dest('settings', S.impostazioni, Icons.settings_outlined, S.opzioni),
  ];
}

class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with SingleTickerProviderStateMixin {
  int index = 0;

  /// Height of the floating nav pill plus its margin at the chosen size: content scrolls under it.
  double get _navH => NavMetrics.current.stackH;

  /// The pill is always open; it never folds into a round button.
  Widget _nothingNav(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: _pillCompact,
    builder: (_, compact, _) => NavPill(
      index: index,
      icons: [for (final x in dests) x.icon],
      labels: [for (final x in dests) x.label],
      selectedIcons: [for (final x in dests) x.selectedIcon],
      animate: AppState.I.appearance.animations,
      compact: compact,
      onTap: _select,
    ),
  );

  /// The pill shrinks a little once the visible list is scrolled past [_pillCompactAt].
  final _pillCompact = ValueNotifier<bool>(false);
  static const _pillCompactAt = 24.0;

  final _settingsKey = GlobalKey<SettingsScreenState>();
  late bool _fiveTabs;
  late List<_Dest> dests;
  late List<Widget> pages;

  /// True while the Studio tab is shown (its folder watch runs only then).
  final studioShown = ValueNotifier<bool>(false);
  Timer? _updateTimer;
  static bool _updateScheduled = false;

  /// Android: sections side by side, reachable with a horizontal swipe.
  late PageController _pager;

  /// The scroll-to-top button shows once the visible list is well down.
  /// Jump buttons: up past [_jumpAt] px, down while more than [_jumpAt] px remain
  /// and the list is longer than two screens.
  final _jumpUp = ValueNotifier<bool>(false);
  final _jumpDown = ValueNotifier<bool>(false);
  // the buttons fade after two idle seconds and come back with the next scroll
  final _jumpIdle = ValueNotifier<bool>(false);
  Timer? _jumpIdleTimer;
  BuildContext? _scrollCtx;
  double _lastScrollPx = 0.0;

  /// Follows the vertical list of the visible section (the last one that scrolled
  /// or reported new metrics, so the buttons show without a drag).
  bool _onScroll(Notification n) {
    final ScrollMetrics m;
    final BuildContext? ctx;
    if (n is ScrollNotification) {
      m = n.metrics;
      ctx = n.context;
    } else if (n is ScrollMetricsNotification) {
      m = n.metrics;
      ctx = n.context;
    } else {
      return false;
    }
    if (m.axis != Axis.vertical) return false;
    // a list off to the side (kept alive by the pager) is not the one on screen
    if (ctx == null || !jumpOnScreen(ctx)) return false;
    _scrollCtx = ctx;
    final px = m.pixels;
    final delta = px - _lastScrollPx;
    if (px <= _pillCompactAt) {
      _pillCompact.value = false;
    } else if (delta < -4.0) {
      _pillCompact.value = false;
    } else if (delta > 4.0) {
      _pillCompact.value = true;
    }
    _lastScrollPx = px;
    final jump = jumpButtonsFor(m);
    _jumpUp.value = jump.up;
    _jumpDown.value = jump.down;
    if (n is ScrollNotification) {
      _jumpIdle.value = false;
      _jumpIdleTimer?.cancel();
      _jumpIdleTimer = Timer(kNavJumpIdle, () => _jumpIdle.value = true);
    }
    return false;
  }

  ScrollPosition? _position() => jumpPositionOf(_scrollCtx);

  void _scrollTop() => _position()?.animateTo(
    0,
    duration: AppMotion.medium,
    curve: Curves.easeOutCubic,
  );

  /// The pill, centred, and the scroll-to-top button at its trailing end on the same row.
  /// Four tabs make the pill wide, so the button sits above its trailing end, not beside it.
  Widget _navRow(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(
            right: AppSpace.lg,
            bottom: AppSpace.sm,
          ),
          child: ValueListenableBuilder<bool>(
            valueListenable: _jumpUp,
            builder: (_, upVisible, _) => ValueListenableBuilder<bool>(
              valueListenable: _jumpDown,
              builder: (_, downVisible, _) => ValueListenableBuilder<bool>(
                valueListenable: _jumpIdle,
                builder: (_, idle, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (upVisible && dests[index].id != 'builder')
                      NavScrollTop(
                        visible: upVisible,
                        idle: idle,
                        animate: AppState.I.appearance.animations,
                        onTap: _scrollTop,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      _nothingNav(context),
    ],
  );

  List<Widget> _buildPages(List<_Dest> dList) => [
    for (final d in dList)
      switch (d.id) {
        'create' => CreateHubScreen(
          onOpenStudio: () => _go('studio'),
          onOpenWidgets: () => _go('widget'),
          onOpenExtras: () => _go('extras'),
          studioBuilder: (_) => StudioScreen(
            onOpenBases: _openBases,
            onOpenPack: () => _go('builder'),
            onOpenApps: () => _go('builder'),
            onShow: () {},
            tabShown: ValueNotifier<bool>(true),
          ),
        ),
        'studio' => StudioScreen(
          onOpenBases: _openBases,
          onOpenPack: () => _go('builder'),
          // the phone's apps now live in the Icons tab
          onOpenApps: () => _go('builder'),
          onShow: () => _go('studio'),
          tabShown: studioShown,
        ),
        'builder' => const PackBuilderScreen(),
        'widget' => const CwHomePage(),
        'extras' => const ExtrasRoutePage(embedded: true),
        _ => SettingsScreen(key: _settingsKey),
      },
  ];

  void _onNavLayoutChanged() {
    final wantFive = AppState.I.appearance.navLayout5Tabs;
    if (wantFive == _fiveTabs || !mounted) return;
    final currentId = dests[index].id;
    _fiveTabs = wantFive;
    dests = _destsFor(fiveTabs: _fiveTabs);
    pages = _buildPages(dests);
    final nextIdx = dests.indexWhere((d) => d.id == currentId);
    final target = nextIdx >= 0
        ? nextIdx
        : dests.indexWhere((d) => d.id == 'builder');
    index = target < 0 ? 0 : target;
    studioShown.value = dests[index].id == 'studio';
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pager.hasClients) _pager.jumpToPage(index);
    });
  }

  @override
  void initState() {
    super.initState();
    SecondaryDockSlot.hosted = true;
    _fiveTabs = AppState.I.appearance.navLayout5Tabs;
    dests = _destsFor(fiveTabs: _fiveTabs);
    // Home is always Icons in the center (index 1 in 3-tab, index 2 in 5-tab).
    final iconsIdx = dests.indexWhere((d) => d.id == 'builder');
    index = iconsIdx >= 0 ? iconsIdx : 0;
    _pager = PageController(initialPage: index);
    _pager.addListener(_syncDockPresence);
    studioShown.value = dests[index].id == 'studio';
    AppState.I.addListener(_onNavLayoutChanged);
    // after the first frame: "What is new" after an update, one message if the automatic backup fails
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) checkWhatsNew(context, appVersion);
    });
    AppState.I.autoBackupFailed.addListener(_onAutoBackupFailed);
    // the tour may request a section before this shell exists (first run)
    requestedTab.addListener(_onRequestedTab);
    WidgetsBinding.instance.addPostFrameCallback((_) => _onRequestedTab());
    // one check per start, a few seconds after the first frame; off = no timer
    if (!_updateScheduled && AppState.I.checkUpdates) {
      _updateScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _updateTimer = Timer(const Duration(seconds: 3), _checkUpdate);
      });
    }
    if (Platform.isAndroid) {
      // opened from a notification (cold start or while app is already open)
      PlatformService.listenLaunchAction(_handleLaunchAction);
      PlatformService.takeLaunchAction().then((a) {
        if (a != null && mounted) _handleLaunchAction(a);
      });
    }
    pages = _buildPages(dests);
  }

  void _handleLaunchAction(String action) {
    if (!mounted) return;
    final parts = action.split(':');
    final tabId = parts.first;
    final i = dests.indexWhere((d) => d.id == tabId);
    if (i >= 0) _select(i);
    if (tabId == 'builder' && parts.length >= 2 && parts[1].isNotEmpty) {
      pbDeepLinkRequest.value = parts[1];
    }
  }

  void _onRequestedTab() {
    final id = requestedTab.value;
    if (id == null || !mounted) return;
    requestedTab.value = null;
    _go(id);
  }

  void _syncDockPresence() {
    final builderIdx = dests.indexWhere((d) => d.id == 'builder');
    if (builderIdx < 0) {
      Toasts.secondaryDockPresence.value = 0.0;
      return;
    }
    final page = _pager.hasClients && _pager.position.haveDimensions
        ? (_pager.page ?? index.toDouble())
        : index.toDouble();
    final next = (1.0 - (page - builderIdx).abs()).clamp(0.0, 1.0);
    if ((Toasts.secondaryDockPresence.value - next).abs() > 0.001) {
      Toasts.secondaryDockPresence.value = next;
    }
  }

  @override
  void dispose() {
    SecondaryDockSlot.hosted = false;
    SecondaryDockSlot.content.value = null;
    _pager.removeListener(_syncDockPresence);
    AppState.I.removeListener(_onNavLayoutChanged);
    if (Platform.isAndroid) PlatformService.listenLaunchAction(null);
    requestedTab.removeListener(_onRequestedTab);
    AppState.I.autoBackupFailed.removeListener(_onAutoBackupFailed);
    _updateTimer?.cancel();
    studioShown.dispose();
    _jumpIdleTimer?.cancel();
    _jumpIdle.dispose();
    _jumpUp.dispose();
    _jumpDown.dispose();
    _pager.dispose();
    _pillCompact.dispose();
    super.dispose();
  }

  /// Looks for a newer release; the Settings card shows it. Never throws.
  Future<void> _checkUpdate() async {
    if (!AppState.I.checkUpdates) return;
    final info = await checkForUpdate(currentVersion: appVersion);
    if (info != null) AppState.I.newRelease.value = info;
  }

  void _onAutoBackupFailed() {
    if (AppState.I.autoBackupFailed.value && mounted)
      showMsg(context, S.extra2BkAutoFallito, error: true);
  }

  // 'apps' (the removed tab) opens the Icons tab, for any old caller
  void _go(String id) {
    final targetId = id == 'apps' ? 'builder' : id;
    var i = dests.indexWhere((d) => d.id == targetId);
    if (i < 0 && (targetId == 'studio' || targetId == 'widget' || targetId == 'extras')) {
      i = dests.indexWhere((d) => d.id == 'create');
    }
    _select(i);
  }

  /// Selects a section from the bar (or code); the pager follows. Adjacent
  /// sections slide, farther ones jump (no intermediate page is built).
  /// A section change closes the keyboard and the notice on screen.
  void _leaveSection() {
    // a selection bar in the Icons tab gives the pill back when its section is left
    navSwapped.value = false;
    _jumpUp.value = false;
    _jumpDown.value = false;
    _pillCompact.value = false;
    _scrollCtx = null;
    Toasts.dismiss();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _select(int i) {
    if (i < 0) return;
    if (i != index) Haptics.selection();
    final from = index;
    _leaveSection();
    setState(() => index = i);
    studioShown.value = dests[i].id == 'studio';
    if (!_pager.hasClients) return;
    if ((i - from).abs() == 1 && AppState.I.appearance.animations) {
      _pager.animateToPage(
        i,
        duration: AppMotion.medium,
        curve: Curves.easeOutCubic,
      );
    } else {
      _pager.jumpToPage(i);
      _syncDockPresence();
    }
  }

  /// Swipeable sections; each one is kept alive (no reload when coming back).
  Widget _pagerView() => PageView(
    controller: _pager,
    // pages may draw under the status bar ("Your apps" scrolls up under
    // it instead of being cut at the safe area); sideways the neighbours
    // are off screen anyway
    clipBehavior: Clip.none,
    physics: const PageScrollPhysics(parent: ClampingScrollPhysics()),
    onPageChanged: (i) {
      if (i != index) {
        _leaveSection();
        setState(() => index = i);
        studioShown.value = dests[i].id == 'studio';
      }
    },
    children: [for (final p in pages) _KeepAlive(child: p)],
  );

  void _openBases() => _openSettings(SettingsCat.bases);

  void _openSettings(SettingsCat c) {
    _go('settings');
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _settingsKey.currentState?.open(c),
    );
  }

  @override
  Widget build(BuildContext context) {
    // no first-run hints: the sections open without overlays
    return _shellBody(context);
  }

  Widget _shellBody(BuildContext context) => ValueListenableBuilder<double>(
    // the bar size changes in Settings: the shell redraws its insets and bars
    valueListenable: NavMetrics.chosen,
    builder: (context, _, _) => _shellLayout(context),
  );

  Widget _shellLayout(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    if (Platform.isAndroid && w < 840) {
      final stack = _pagerView();
      // Floating navigation pill: content scrolls underneath it (fixed height).
      // the notice floats above the bar
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted)
          Toasts.bottomInset.value =
              _navH + MediaQuery.viewPaddingOf(context).bottom;
      });
      final inset = MediaQuery.of(context).viewPadding.bottom;
      final covered = _navH + inset;
      return Scaffold(
        // the keyboard slides over the page instead of squeezing it: the
        // floating bars stay at the bottom, under the keyboard, and never
        // jump up over the search field and filters
        resizeToAvoidBottomInset: false,
        body: Backdrop(
          child: Stack(
            children: [
              Positioned.fill(
                child: GlassInsets(
                  bottom: covered,
                  child: NotificationListener<Notification>(
                    onNotification: _onScroll,
                    child: SafeArea(bottom: false, child: stack),
                  ),
                ),
              ),
              // Subtle bottom gradient fade behind the frosted dock so scrolled content melts cleanly.
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: covered + 32,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          context.tokens.page.withValues(alpha: 0.0),
                          context.tokens.page.withValues(alpha: 0.55),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              // Secondary dock physically anchored to the primary dock *behind* it.
              // When switching sections it shrinks and slides down behind NavPill
              // without sliding sideways with the PageView page.
              if (MediaQuery.viewInsetsOf(context).bottom == 0)
                Positioned(
                  left: kPageGutter,
                  right: kPageGutter,
                  bottom: inset + NavMetrics.current.stackH + AppSpace.sm,
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      tourOpen,
                      navSwapped,
                      Toasts.secondaryDockPresence,
                      SecondaryDockSlot.content,
                    ]),
                    builder: (context, _) {
                      if (tourOpen.value || navSwapped.value) {
                        return const SizedBox.shrink();
                      }
                      final dockWidget = SecondaryDockSlot.content.value;
                      if (dockWidget == null) return const SizedBox.shrink();
                      final p = Toasts.secondaryDockPresence.value.clamp(
                        0.0,
                        1.0,
                      );
                      if (p <= 0.02) return const SizedBox.shrink();
                      final dy = (1.0 - p) * 76.0;
                      final sc = 0.72 + 0.28 * p;
                      return Transform.translate(
                        offset: Offset(0, dy),
                        child: Transform.scale(
                          scale: sc,
                          child: IgnorePointer(
                            ignoring: p < 0.15,
                            child: dockWidget,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              // typing (search): the keyboard owns the bottom, the bar steps aside
              if (MediaQuery.viewInsetsOf(context).bottom == 0)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: inset + NavMetrics.current.barGap,
                  // nav redraws on every settings change (accent, theme)
                  // the tour owns the screen: the bar fades out while it is open
                  // a selection bar takes this slot: the pill steps aside then
                  child: ListenableBuilder(
                    listenable: Listenable.merge([tourOpen, navSwapped]),
                    builder: (context, bar) {
                      final hidden = tourOpen.value || navSwapped.value;
                      return IgnorePointer(
                        ignoring: hidden,
                        child: AnimatedOpacity(
                          opacity: hidden ? 0 : 1,
                          duration: AppMotion.fast,
                          child: bar,
                        ),
                      );
                    },
                    child: ListenableBuilder(
                      listenable: AppState.I,
                      builder: (context, _) => _navRow(context),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    final stack = _pagerView();
    return Scaffold(
      body: Backdrop(
        child: SafeArea(
          child: Row(
            children: [
              NavigationRail(
                backgroundColor: Colors.transparent,
                selectedIndex: index,
                labelType: NavigationRailLabelType.all,
                onDestinationSelected: _select,
                destinations: [
                  for (final d in dests)
                    NavigationRailDestination(
                      icon: Icon(d.icon),
                      label: Text(d.label),
                    ),
                ],
              ),
              Expanded(child: stack),
            ],
          ),
        ),
      ),
    );
  }
}

class _KeepAlive extends StatefulWidget {
  const _KeepAlive({required this.child});
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
