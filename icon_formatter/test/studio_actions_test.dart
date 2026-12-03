// Bottom layout of the phone at 360 x 780: no second bar stacked on the nav
// pill. The Studio actions sit in the header row, the Icons tab actions scroll
// inside the content, and a selection bar takes the pill's slot.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/widgets/liquid_glass.dart';
import 'package:icon_formatter/widgets/n_components.dart';
import 'package:icon_formatter/workspace/workspace_controller.dart';
import 'package:icon_formatter/workspace/workspace_view.dart';

/// A 1x1 transparent PNG, so the Studio tiles have pixels without touching disk.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

const _screen = Size(360, 780);

void _phone(WidgetTester tester) {
  tester.view.physicalSize = _screen;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppState.I.setupDone = true;
  AppState.I.appearance.style = UiStyle.nothing;
  addTearDown(() => navSwapped.value = false);
}

WorkItem _item(int i) => WorkItem(
  id: 'sa$i',
  name: 'icon$i',
  rel: 'icon$i.png',
  bytes: _png,
  label: 'Icon $i (com.example.app$i)',
);

Widget _studio(WorkspaceController c, {required bool studio}) => MaterialApp(
  theme: buildTheme(AppState.I.appearance),
  home: Scaffold(
    body: WorkspaceView(
      c: c,
      title: 'Studio',
      toolbar: const [],
      bottomActions: studio
          ? const []
          : [
              NSecondaryButton(
                key: const ValueKey('pack-refresh'),
                onPressed: () {},
                icon: Icons.refresh,
                label: 'Refresh',
              ),
            ],
      onAdd: studio ? (_) {} : null,
      moreActions: studio
          ? [MoreAction(Icons.undo_rounded, 'Undo', '', () {})]
          : const [],
    ),
  ),
);

void main() {
  testWidgets(
    'Studio with one icon: no bar over the pill, actions in the header',
    (tester) async {
      _phone(tester);
      final c = WorkspaceController(tag: 'studio-actions-one');
      c.addItem(_item(0));
      await tester.pumpWidget(_studio(c, studio: true));
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byKey(const ValueKey('action-bar')), findsNothing);
      final more = find.byKey(const ValueKey('more-actions'));
      expect(more, findsOneWidget);
      // in the header row at the top of the page, not at the bottom
      expect(tester.getRect(more).top, lessThan(_screen.height / 3));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Studio with several selected icons: selection header, no bar', (
    tester,
  ) async {
    _phone(tester);
    final c = WorkspaceController(tag: 'studio-actions-many');
    for (var i = 0; i < 3; i++) {
      c.addItem(_item(i));
    }
    await tester.pumpWidget(_studio(c, studio: true));
    await tester.pump(const Duration(milliseconds: 300));
    for (final it in c.items) {
      c.toggleSelect(it);
    }
    // the Studio rebuilds the view on every change; the test does the same
    await tester.pumpWidget(_studio(c, studio: true));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      find.byKey(const ValueKey('studio-selection-count')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('action-bar')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Icons tab actions scroll in the content, no bar over the pill', (
    tester,
  ) async {
    _phone(tester);
    final c = WorkspaceController(tag: 'studio-actions-pack');
    c.addItem(_item(0));
    await tester.pumpWidget(_studio(c, studio: false));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey('action-bar')), findsNothing);
    expect(find.byKey(const ValueKey('pack-refresh')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a selection bar takes the nav pill slot, and returns above it', (
    tester,
  ) async {
    _phone(tester);
    Widget host() => MaterialApp(
      theme: buildTheme(AppState.I.appearance),
      home: Material(
        child: GlassInsets(
          bottom: kNavPillH + kBarGap,
          child: Stack(
            children: const [
              FloatingBarSlot(
                child: SizedBox(
                  key: ValueKey('slot-bar'),
                  width: 200,
                  height: kActionBarH,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    await tester.pumpWidget(host());
    await tester.pump();
    // shown: above the pill (pill top at height - 12 - 56 = 712)
    expect(
      tester.getRect(find.byKey(const ValueKey('slot-bar'))).bottom,
      closeTo(_screen.height - (kNavPillH + kBarGap + kBarGap), 0.5),
    );

    navSwapped.value = true;
    await tester.pump();
    // swapped: in the pill's own slot, 12 dp above the bottom edge
    expect(
      tester.getRect(find.byKey(const ValueKey('slot-bar'))).bottom,
      closeTo(_screen.height - kBarGap, 0.5),
    );
    expect(kActionBarH, kNavPillH);
    expect(tester.takeException(), isNull);
  });
}
