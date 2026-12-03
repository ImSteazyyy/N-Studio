import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/nav_pill.dart';
import 'package:icon_formatter/app/nav_scroll_top.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/widgets/app_search.dart';
import 'package:icon_formatter/widgets/common.dart';
import 'package:icon_formatter/widgets/liquid_glass.dart';
import 'package:icon_formatter/workspace/studio_top_zone.dart';

// Polish pass: no Before/After labels over the images, every search bar is the
// same pill, the pinned band has no hard line, and the scroll-to-top button
// sits on the pill's row. Phone width 360 dp.

const _phone = Size(360, 780);

void _size(WidgetTester tester) {
  tester.view.physicalSize = _phone;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppState.I.setupDone = true;
  AppState.I.appearance.style = UiStyle.nothing;
}

Widget _app(Widget home, {double scale = 1.0}) => MaterialApp(
  theme: buildTheme(AppState.I.appearance),
  builder: (ctx, c) => MediaQuery(
    data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
    child: c!,
  ),
  home: home,
);

void main() {
  // the Studio preview square: no Before/After text over the images (the
  // divider alone tells the two halves apart), every language, text scale 1.3
  for (final code in const ['it', 'en', 'de', 'fr', 'es', 'pt']) {
    testWidgets('Before/After has no labels over the images (, 1.3)', (
      tester,
    ) async {
      _size(tester);
      final saved = S.current;
      addTearDown(() => S.current = saved);
      S.current = stringsFor(code);
      await tester.pumpWidget(
        _app(
          Scaffold(
            body: Center(
              child: SizedBox(
                width: kStudioThumb,
                height: kStudioThumb,
                child: BeforeAfter(
                  before: const ColoredBox(color: Colors.red),
                  after: const ColoredBox(color: Colors.blue),
                ),
              ),
            ),
          ),
          scale: 1.3,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text(S.prima), findsNothing);
      expect(find.text(S.dopo), findsNothing);
    });
  }
  testWidgets('search bar: one pill, 48 high, filter disc on the same centre', (
    tester,
  ) async {
    _size(tester);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(AppSpace.lg),
            child: AppSearchField(
              fieldKey: const ValueKey('field'),
              filterKey: const ValueKey('filter'),
              controller: controller,
              hint: 'Search in the list',
              onChanged: (_) {},
              onFilter: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final field = tester.getRect(find.byKey(const ValueKey('field')));
    final disc = tester.getRect(find.byKey(const ValueKey('filter')));
    expect(field.height, kSearchBarH);
    expect(kSearchBarH, kButtonHeight);
    expect(disc.size, const Size(kButtonHeight, kButtonHeight));
    expect(disc.center.dy, closeTo(field.center.dy, 0.5));
    // no clear button while the field is empty, one once there is text
    expect(find.byIcon(Icons.close_rounded), findsNothing);
    controller.text = 'abc';
    await tester.pump();
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
  });

  testWidgets('pinned search band: no hairline, fades into the content', (
    tester,
  ) async {
    _size(tester);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: CustomScrollView(
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: SolidSearchHeader(
                  color: AppTokens.light.page,
                  child: StudioSearchRow(
                    controller: controller,
                    hint: 'Search',
                    filterTooltip: 'Sort',
                    filterOn: false,
                    onChanged: (_) {},
                    onClear: () {},
                    onFilter: () {},
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 400)),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    final band = find.byKey(const ValueKey('pinned-search-band'));
    expect(tester.getSize(band).height, SolidSearchHeader.extent);
    // no decoration with a border anywhere in the band
    final borders = tester
        .widgetList<DecoratedBox>(
          find.descendant(of: band, matching: find.byType(DecoratedBox)),
        )
        .map((d) => d.decoration)
        .whereType<BoxDecoration>()
        .where((d) => d.border != null);
    expect(borders, isEmpty);
    // the fade is a gradient ending transparent at the bottom of the band
    final gradients = tester
        .widgetList<DecoratedBox>(
          find.descendant(of: band, matching: find.byType(DecoratedBox)),
        )
        .map((d) => d.decoration)
        .whereType<BoxDecoration>()
        .map((d) => d.gradient)
        .whereType<LinearGradient>();
    expect(gradients, isNotEmpty);
    expect(gradients.first.colors.last.a, 0);
  });

  testWidgets('scroll-to-top: glass circle on the pill row, fades in', (
    tester,
  ) async {
    _size(tester);
    var taps = 0;
    final visible = ValueNotifier<bool>(false);
    addTearDown(visible.dispose);
    await tester.pumpWidget(
      _app(
        Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: kBarGap,
                child: Stack(
                  children: [
                    Align(
                      alignment: Alignment.center,
                      child: NavPill(
                        index: 3,
                        icons: const [
                          Icons.home_outlined,
                          Icons.apps_outlined,
                          Icons.widgets_outlined,
                          Icons.settings_outlined,
                        ],
                        labels: const ['Studio', 'Icons', 'Widget', 'Settings'],
                        onTap: (_) {},
                        animate: false,
                      ),
                    ),
                    Positioned(
                      right: AppSpace.lg,
                      // the touch area is 48 dp (the disc inside it stays 40 dp)
                      top: (kNavPillH - 48) / 2,
                      child: ValueListenableBuilder<bool>(
                        valueListenable: visible,
                        builder: (_, v, _) => NavScrollTop(
                          visible: v,
                          animate: false,
                          onTap: () => taps++,
                        ),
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
    await tester.pump();
    final pill = tester.getRect(find.byType(NavPill));
    final top = find.byKey(const ValueKey('nav-scroll-top'));
    // the fade is the icon's alpha (the glass fades by blur and tint, no Opacity widget)
    final fade = find.descendant(
      of: find.byType(NavScrollTop),
      matching: find.byType(Icon),
    );
    // hidden: transparent and not tappable
    expect(tester.widget<Icon>(fade).color!.a, 0);
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .descendant(
                  of: find.byType(NavScrollTop),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring,
      isTrue,
    );
    visible.value = true;
    await tester.pump();
    // at rest the button is fully shown (its glass is the pill's fairly opaque tint)
    expect(tester.widget<Icon>(fade).color!.a, 1);
    await tester.tap(top);
    expect(taps, 1);
    // 44 dp, beside the pill: right of it, centred on its row, on screen
    final btn = tester.getRect(top);
    // touch area 48 dp; the visible disc is 40 dp, centred in it
    expect(btn.size, const Size(48, 48));
    final discSize = tester.getSize(
      find.descendant(of: top, matching: find.byType(ClipOval)),
    );
    expect(discSize, const Size(kNavTopSize, kNavTopSize));
    // clear of the last tab's icon (the pill's own edge may sit under it)
    final lastIcon = tester.getRect(find.byIcon(Icons.settings_outlined));
    // the Icon box is its whole tab (tight parent); the 24 dp glyph is centred in it
    final glyphRight = lastIcon.center.dx + 12;
    expect(btn.left, greaterThanOrEqualTo(glyphRight));
    expect(btn.center.dx, greaterThan(pill.center.dx));
    expect(btn.center.dy, closeTo(pill.center.dy, 0.5));
    expect(btn.right, lessThanOrEqualTo(_phone.width - AppSpace.lg + 0.5));
    // the pill stays centred on the screen
    expect(pill.center.dx, closeTo(_phone.width / 2, 0.5));
    // the highlight disc follows tab 3 of 4 (generic in the tab count)
    final disc = tester.getRect(find.byKey(const ValueKey('nav-highlight')));
    expect(
      disc.center.dx,
      closeTo(pill.left + 4 + 3 * kNavTab + kNavTab / 2, 1),
    );
  });
}
