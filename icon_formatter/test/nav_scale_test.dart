import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/nav_metrics.dart';
import 'package:icon_formatter/app/nav_pill.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/storage.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/settings_screen.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/widgets/common.dart';
import 'package:icon_formatter/widgets/liquid_glass.dart';

// Navigation bar size (Settings > Appearance): the scale is clamped and kept in
// the Appearance, every bar size is a multiple of the 1.0 sizes, and the pill
// fits a 360 dp phone at the largest size and text 1.3.

const _icons = [
  Icons.home_outlined,
  Icons.search_rounded,
  Icons.grid_view_rounded,
  Icons.tune_rounded,
  Icons.settings_outlined,
];

/// The defaults AppState.load() sets (no storage here), so the backup can be built.
void _loadDefaults() {
  final st = AppState.I;
  st.defaultTranslucent = const TranslucentSettings(
    brightness: 0.5,
    frost: 0.5,
    transparency: 0.5,
    tint: 0,
    contrast: 0.5,
    border: 0.5,
    reflection: 0.5,
    depth: 0.5,
    shapeRatio: 0.9,
    exponent: 5,
    seed: 1,
  );
  st.defaultPlacement = const PlacementSettings(
    glyphRatio: 0.7,
    areaRatio: 0.7,
    centerX: 0.5,
    centerY: 0.5,
    areaFit: false,
    scaleMul: 1,
    offsetX: 0,
    offsetY: 0,
  );
  st.defaultSegment = SegmentSettings(
    mode: SegMode.values.first,
    tolerance: 0.1,
    removeHoles: false,
    refineEdges: false,
  );
  st.segment = st.defaultSegment;
  st.packSegment = st.defaultSegment;
  st.presets = builtInPresets(st.defaultTranslucent);
}

void _resetScale() {
  AppState.I.appearance.navScale = kNavScaleDefault;
  NavMetrics.chosen.value = kNavScaleDefault;
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tmp = await Directory.systemTemp.createTemp('nav_scale_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => tmp.path,
        );
    await AppPaths.init();
  });

  setUp(_resetScale);
  tearDown(_resetScale);

  group('scale clamp and parse', () {
    test('values are clamped to 0.8 .. 1.25', () {
      expect(clampNavScale(0.5), 0.8);
      expect(clampNavScale(3), 1.25);
      expect(clampNavScale(1), 1.0);
      expect(clampNavScale(1.2), 1.2);
    });

    test('a value that is not a finite number gives the default', () {
      expect(clampNavScale(null), kNavScaleDefault);
      expect(clampNavScale('1.2'), kNavScaleDefault);
      expect(clampNavScale(double.nan), kNavScaleDefault);
      expect(clampNavScale(double.infinity), kNavScaleDefault);
    });

    test('defaults to 1.0 and is saved in the Appearance JSON', () {
      expect(Appearance().navScale, 1.0);
      final a = Appearance()..navScale = 1.2;
      expect(a.toJson()['navScale'], 1.2);
    });

    test('a saved value outside the range is clamped on load', () {
      final a = Appearance()..load({'navScale': 9});
      expect(a.navScale, 1.25);
      expect((Appearance()..load({'navScale': 0.1})).navScale, 0.8);
    });

    test('settings from before the key keep the current size', () {
      final a = Appearance()..navScale = 0.9;
      a.load({'accent': 0xFFBA4CD4, 'animations': true});
      expect(a.navScale, 0.9);
    });

    test('setting it updates the chosen scale the bars listen to', () {
      AppState.I.appearance.navScale = 1.2;
      expect(NavMetrics.chosen.value, 1.2);
      expect(NavMetrics.current.scale, 1.2);
    });
  });

  group('NavMetrics', () {
    test('sizes at 0.85, 1.0 and 1.2', () {
      const small = NavMetrics(0.85);
      expect(small.pillH, closeTo(47.6, 1e-9));
      expect(small.tab, closeTo(44.2, 1e-9));
      expect(small.disc, closeTo(37.4, 1e-9));
      expect(small.icon, closeTo(18.7, 1e-9));
      expect(small.barGap, closeTo(10.2, 1e-9));
      expect(small.jumpSize, closeTo(34.0, 1e-9));

      const normal = NavMetrics(1.0);
      expect(normal.pillH, kNavPillH);
      expect(normal.tab, kNavTab);
      expect(normal.disc, 44);
      expect(normal.icon, 22);
      expect(normal.barGap, kBarGap);
      expect(normal.jumpSize, kNavTopSize);

      const large = NavMetrics(1.2);
      expect(large.pillH, closeTo(67.2, 1e-9));
      expect(large.tab, closeTo(62.4, 1e-9));
      expect(large.disc, closeTo(52.8, 1e-9));
      expect(large.icon, closeTo(26.4, 1e-9));
      expect(large.barGap, closeTo(14.4, 1e-9));
      expect(large.stackH, closeTo(67.2 + 14.4, 1e-9));
    });

    test(
      'the default size gives the same pill width as before (268 for 5 tabs)',
      () {
        expect(NavPill.widthFor(5, metrics: const NavMetrics(1)), 268);
        expect(NavPill.widthFor(4, metrics: const NavMetrics(1)), 216);
      },
    );

    test('five tabs at Large fit 360 dp with 16 dp margins', () {
      const large = NavMetrics(1.2);
      expect(large.pillWidthFor(5, 360), lessThanOrEqualTo(360 - 32));
    });

    test('the largest size clamps its tabs to fit 360 dp', () {
      const max = NavMetrics(kNavScaleMax);
      final w = max.pillWidthFor(5, 360);
      expect(w, lessThanOrEqualTo(360 - 32 + 1e-9));
      expect(max.tabWidthFor(5, 360), lessThan(max.tab));
      // a wide phone keeps the full tab
      expect(max.tabWidthFor(5, 800), max.tab);
    });
  });

  group('layout', () {
    Widget host({required double scale, required double textScale}) =>
        MaterialApp(
          theme: buildTheme(AppState.I.appearance),
          builder: (ctx, c) => MediaQuery(
            data: MediaQuery.of(ctx)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: c!,
          ),
          home: Material(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: NavPill(
                index: 0,
                icons: _icons,
                labels: List.filled(_icons.length, 'Tab'),
                onTap: (_) {},
                metrics: NavMetrics(scale),
              ),
            ),
          ),
        );

    testWidgets('five tabs at Large and text 1.3 fit a 360 dp phone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(host(scale: kNavScaleMax, textScale: 1.3));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final w = tester.getSize(find.byType(NavPill)).width;
      expect(w, lessThanOrEqualTo(360 - 32 + 1e-6));
    });

    testWidgets('dockPadding follows the full size, not the scrolled one', (
      tester,
    ) async {
      EdgeInsets dock = EdgeInsets.zero;
      Future<void> pumpAt(double scale) async {
        NavMetrics.chosen.value = scale;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(size: Size(360, 780)),
              child: GlassInsets(
                bottom: 0,
                child: Builder(
                  builder: (context) {
                    dock = dockPadding(context);
                    return const SizedBox();
                  },
                ),
              ),
            ),
          ),
        );
      }

      await pumpAt(1.0);
      expect(
        dock.bottom,
        closeTo(kBarGap + kNavPillH + NavMetrics(1.0).jumpColumn + 20, 1e-9),
      );
      await pumpAt(1.2);
      expect(
        dock.bottom,
        closeTo(
          1.2 * (kBarGap + kNavPillH) + NavMetrics(1.2).jumpColumn + 20 * 1.2,
          1e-9,
        ),
      );
      await pumpAt(0.85);
      expect(
        dock.bottom,
        closeTo(
          0.85 * (kBarGap + kNavPillH) +
              NavMetrics(0.85).jumpColumn +
              20 * 0.85,
          1e-9,
        ),
      );
    });

    testWidgets('the Appearance page has no overflow in 6 languages at 1.3', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      addTearDown(() => S.current = stringsFor('it'));
      AppState.I.setupDone = true;
      for (final lang in const ['it', 'en', 'es', 'fr', 'de', 'pt']) {
        S.current = stringsFor(lang);
        AppState.I.appearance.navScale = kNavScaleMax;
        await tester.pumpWidget(
          MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
              child: Scaffold(
                body: SettingsScreen(initial: SettingsCat.appearance),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: lang);
        final slider = find.byKey(const ValueKey('settings-nav-size'));
        await tester.scrollUntilVisible(
          slider,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(slider, findsOneWidget);
        expect(
          find.byKey(const ValueKey('settings-nav-preview')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull, reason: lang);
      }
    });
  });

  group('backup', () {
    setUpAll(_loadDefaults);

    test('the size survives a backup and a restore', () async {
      AppState.I.appearance.navScale = 1.2;
      final text = AppState.I.backupJson();
      AppState.I.appearance.navScale = 0.9;
      await AppState.I.restoreBackup(text);
      expect(AppState.I.appearance.navScale, 1.2);
      expect(NavMetrics.chosen.value, 1.2);
    });

    test('a backup from before the setting keeps the current size', () async {
      AppState.I.appearance.navScale = 0.9;
      final j = jsonDecode(AppState.I.backupJson()) as Map<String, dynamic>;
      (j['appearance'] as Map).remove('navScale');
      await AppState.I.restoreBackup(jsonEncode(j));
      expect(AppState.I.appearance.navScale, 0.9);
    });
  });
}
