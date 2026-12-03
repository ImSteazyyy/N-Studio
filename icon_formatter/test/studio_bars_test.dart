// Floating-bar layout at a 360 x 780 phone: no round button outside the bar,
// the Shape Studio and Wallpaper actions above the dock, one-line shape tiles,
// three preset columns, and the app version read from pubspec.yaml.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/app_version.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/extras/wallpaper_view.dart';
import 'package:icon_formatter/widgets/common.dart'
    show StepCard, kButtonHeight;
import 'package:icon_formatter/widgets/liquid_glass.dart';
import 'package:icon_formatter/workspace/preset_chooser.dart';
import 'package:icon_formatter/workspace/shape_studio.dart';
import 'package:icon_formatter/workspace/workspace_view.dart';
import 'package:icon_formatter/src/rust/api/engine.dart'
    show TranslucentSettings;

// the nav pill is 56 dp tall plus its 12 dp margin (see dock_clearance_test)
const _screen = Size(360, 780);
const _barHeight = kNavPillH + kBarGap;

const _translucent = TranslucentSettings(
  brightness: 0,
  frost: 0.5,
  transparency: 0.5,
  tint: 0,
  contrast: 0.5,
  border: 0.5,
  reflection: 0.5,
  depth: 0.5,
  shapeRatio: 0.93,
  exponent: 4.25,
  seed: 1,
);

void _phone(WidgetTester tester, {double scale = 1}) {
  tester.view.physicalSize = _screen;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppState.I.setupDone = true;
  AppState.I.appearance.style = UiStyle.nothing;
  addTearDown(() => AppState.I.appearance.style = UiStyle.nothing);
  // scale is applied by the caller's MediaQuery
  expect(scale > 0, isTrue);
}

Widget _scaled(double scale, Widget child) => MaterialApp(
  theme: buildTheme(AppState.I.appearance),
  builder: (ctx, c) => MediaQuery(
    data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
    child: c!,
  ),
  home: Material(
    child: Stack(
      children: [
        Positioned.fill(
          child: GlassInsets(bottom: _barHeight, child: child),
        ),
      ],
    ),
  ),
);

void main() {
  testWidgets('the more-actions item is a square row item inside the bar', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(
      _scaled(
        1,
        Align(
          alignment: Alignment.bottomCenter,
          child: ActionBar(
            more: [MoreAction(Icons.tune_rounded, 'Customise', 'sub', () {})],
          ),
        ),
      ),
    );
    await tester.pump();
    final button = find.byKey(const ValueKey('more-actions'));
    expect(button, findsOneWidget);
    // a rounded square item (IconAction, square), not a round disc
    final shape = tester
        .widget<IconButton>(
          find.descendant(of: button, matching: find.byType(IconButton)),
        )
        .style!
        .shape!
        .resolve(<WidgetState>{});
    expect(shape, isA<RoundedRectangleBorder>());
    final size = tester.getSize(button);
    expect(size.width, lessThanOrEqualTo(kButtonHeight));
    expect(size.height, lessThanOrEqualTo(kButtonHeight));
    // inside the bar, nowhere else on the screen
    final bar = tester.getRect(find.byKey(const ValueKey('action-bar')));
    expect(bar.contains(tester.getCenter(button)), isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shape Studio: the apply button ends above the dock', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(
      _scaled(
        1,
        ShapeStudioPage(
          presetName: 'Test look',
          plateDark: true,
          onApply: (_) {},
          onSaveNamed: (_, _) {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    final apply = find.byKey(const ValueKey('shape-apply'));
    expect(apply, findsOneWidget);
    expect(
      tester.getRect(apply).bottom,
      lessThanOrEqualTo(_screen.height - _barHeight),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Shape Studio tiles: 72 x 88, one top line, at 1.0 and 1.3', (
    tester,
  ) async {
    for (final scale in [1.0, 1.3]) {
      _phone(tester);
      await tester.pumpWidget(
        _scaled(
          scale,
          ShapeStudioPage(
            presetName: 'Test look',
            plateDark: true,
            onApply: (_) {},
            onSaveNamed: (_, _) {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      final tops = <double>{};
      for (final id in [
        'circle',
        'squircle',
        'rotated',
        'polygon',
        'hexagon',
        'star',
        'drop',
      ]) {
        final tile = find.byKey(ValueKey('shape-tile-$id'));
        expect(tile, findsOneWidget, reason: id);
        expect(
          tester.getSize(tile),
          const Size(72, 88),
          reason: '$id at $scale',
        );
        tops.add(tester.getTopLeft(tile).dy);
        // the thumbnail is 56 dp square
        expect(
          tester.getSize(find.byKey(ValueKey('shape-thumb-$id'))),
          const Size.square(56),
        );
      }
      expect(tops.length, 1, reason: 'tiles misaligned at $scale');
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('wallpaper: Set as wallpaper sits above the dock', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(_scaled(1, const WallpaperPage()));
    await tester.pump(const Duration(milliseconds: 300));
    final set = find.byKey(const ValueKey('wall-set'));
    expect(set, findsOneWidget);
    expect(
      tester.getRect(set).bottom,
      lessThanOrEqualTo(_screen.height - _barHeight),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('preset chooser: six looks in two rows of three', (tester) async {
    _phone(tester);
    // six built-in looks (plain values: the engine is not loaded in host tests)
    AppState.I.presets = [
      for (var i = 0; i < 6; i++)
        StylePreset(
          id: 'look$i',
          name: 'Look $i',
          params: _translucent,
          builtIn: true,
        ),
    ];
    await tester.pumpWidget(
      _scaled(
        1,
        Center(
          child: PresetChooser(selectedId: null, thumb: 64, onPick: (_) {}),
        ),
      ),
    );
    await tester.pump();
    final tiles = find.byType(PresetTile);
    expect(tiles, findsNWidgets(6));
    final rows = <double>{
      for (var i = 0; i < 6; i++) tester.getTopLeft(tiles.at(i)).dy,
    };
    expect(rows.length, 2);
    expect(tester.takeException(), isNull);
  });

  test('the version in the app is the one in pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsLinesSync();
    final line = pubspec.firstWhere((l) => l.startsWith('version:'));
    final full = line.substring('version:'.length).trim();
    expect(kAppVersionFull, full);
    expect(kAppVersion, full.split('+').first);
  });

  testWidgets('Icons step title wraps to two lines at 1.3, never cut', (
    tester,
  ) async {
    _phone(tester);
    await tester.pumpWidget(
      _scaled(
        1.3,
        const StepCard(step: 1, title: 'Apps on this phone', children: []),
      ),
    );
    await tester.pump();
    final text = tester.widget<Text>(find.text('Apps on this phone'));
    expect(text.maxLines, 2);
    expect(text.overflow, isNot(TextOverflow.ellipsis));
    expect(tester.takeException(), isNull);
  });
}
