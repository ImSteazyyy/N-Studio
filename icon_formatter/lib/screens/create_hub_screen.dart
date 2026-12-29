import 'package:flutter/material.dart';

import '../custom_widget/cw_home_page.dart';
import '../extras/extras_entry.dart';
import '../l10n/strings.dart';

/// Unified "Create" hub used in the default 3-tab layout (`Create | Icons | Settings`).
/// Hosts a nested [Navigator] so opening Studio, Widget, or any Extras tool keeps
/// the frosted icon-only bottom dock always visible, with zero duplicate Extras page.
class CreateHubScreen extends StatefulWidget {
  const CreateHubScreen({
    super.key,
    required this.onOpenStudio,
    required this.onOpenWidgets,
    required this.onOpenExtras,
    required this.studioBuilder,
  });

  final VoidCallback onOpenStudio;
  final VoidCallback onOpenWidgets;
  final VoidCallback onOpenExtras;
  final WidgetBuilder studioBuilder;

  @override
  State<CreateHubScreen> createState() => _CreateHubScreenState();
}

class _CreateHubScreenState extends State<CreateHubScreen> {
  final _navKey = GlobalKey<NavigatorState>();
  final _canPopNested = ValueNotifier<bool>(false);

  void _syncCanPop() {
    final can = _navKey.currentState?.canPop() ?? false;
    if (_canPopNested.value != can) _canPopNested.value = can;
  }

  void _push(WidgetBuilder builder) {
    _navKey.currentState?.push(MaterialPageRoute<void>(builder: builder));
  }

  @override
  void dispose() {
    _canPopNested.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: _canPopNested,
      builder: (context, hasNestedRoute, child) => PopScope(
        canPop: !hasNestedRoute,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && (_navKey.currentState?.canPop() ?? false)) {
            _navKey.currentState?.maybePop();
          }
        },
        child: child!,
      ),
      child: Navigator(
        key: _navKey,
        observers: [_NestedPopObserver(_syncCanPop)],
        onGenerateRoute: (_) => MaterialPageRoute<void>(
          builder: (_) => ExtrasRoutePage(
            embedded: true,
            title: S.navCreateTab,
            onOpenStudio: () => _push(
              (ctx) => Scaffold(
                backgroundColor: Colors.transparent,
                body: SafeArea(
                  bottom: false,
                  child: Stack(
                    children: [
                      widget.studioBuilder(ctx),
                      Positioned(
                        top: 4,
                        left: 4,
                        child: IconButton(
                          tooltip: MaterialLocalizations.of(
                            ctx,
                          ).backButtonTooltip,
                          icon: const Icon(Icons.arrow_back_rounded),
                          onPressed: () => _navKey.currentState?.maybePop(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            onOpenWidget: () => _push((_) => const CwHomePage(showBack: true)),
          ),
        ),
      ),
    );
  }
}

class _NestedPopObserver extends NavigatorObserver {
  _NestedPopObserver(this.onChanged);

  final VoidCallback onChanged;

  void _schedule() => WidgetsBinding.instance.addPostFrameCallback((_) => onChanged());

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _schedule();

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _schedule();

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _schedule();

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _schedule();
}
