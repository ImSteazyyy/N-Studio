import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/custom_widget/cw_home_page.dart';
import 'package:icon_formatter/extras/dock_view.dart';
import 'package:icon_formatter/extras/extras_hub.dart';
import 'package:icon_formatter/extras/gemini_page.dart';
import 'package:icon_formatter/extras/inspector_view.dart';
import 'package:icon_formatter/extras/suggest_view.dart';
import 'package:icon_formatter/extras/wallpaper_view.dart';
import 'package:icon_formatter/extras/widget_studio_view.dart';
import 'package:icon_formatter/screens/bases_screen.dart';
import 'package:icon_formatter/screens/settings_screen.dart';
import 'package:icon_formatter/screens/studio_screen.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/screens/pack/pb_screen.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

// One side margin for the whole app: every top-level block of a page starts
// and ends at kPageGutter from the screen edge. The test pumps each screen at
// two phone sizes, collects the global left and right edge of every top-level
// block and fails when an edge is more than 1 px away from the gutter.

/// Blocks that span the full content width: cards, search row, full-width
/// buttons, headers. Both edges must sit on the gutter.
const _fullWidthBlocks = <String>{
  'StepCard',
  'SettingsCard',
  'NGroupedCard',
  'LargeHeader',
  'AppSearchField',
  'LauncherApplyCard',
  'SlimProgressCard',
  'EmptyGuide',
  'SectionTitle',
  'NPrimaryButton',
  'NSecondaryButton',
  'NToggleTile',
  'NSectionHeader',
  'NSegmented',
};

/// Grid tiles: the outermost column must start on the gutter and the last
/// column must end on it. Inner columns are free.
const _gridBlocks = <String>{'Tile'};

/// Intentional exceptions: a block type listed here may sit off the gutter.
/// Every entry needs a reason.
const _allowList = <String, String>{
  // full-bleed bands are not measured: they are not in _fullWidthBlocks
  'NavPill': 'floating navigation pill, centred on the screen',
  'Toast': 'toasts float over the page and are centred on the screen',
};

const double _gutter = 16; // kPageGutter

String _typeName(Element e) => e.widget.runtimeType.toString();

/// The top-level blocks of [names] under the current tree: a block nested in
/// another measured block is not checked on its own.
List<({String type, double left, double right})> _blocks(
  WidgetTester tester,
  Set<String> names,
) {
  final out = <({String type, double left, double right})>[];
  final finder = find.byWidgetPredicate(
    (w) => names.contains(w.runtimeType.toString()),
  );
  for (final el in finder.evaluate()) {
    var nested = false;
    el.visitAncestorElements((a) {
      if (names.contains(_typeName(a))) {
        nested = true;
        return false;
      }
      return true;
    });
    if (nested) continue;
    final ro = el.renderObject;
    if (ro is! RenderBox || !ro.hasSize) continue;
    final left = ro.localToGlobal(Offset.zero).dx;
    out.add((type: _typeName(el), left: left, right: left + ro.size.width));
  }
  return out;
}

/// Fails with one line per offending block.
void checkGutter(WidgetTester tester, String screen) {
  final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
  final problems = <String>[];
  for (final b in _blocks(tester, _fullWidthBlocks)) {
    if (_allowList.containsKey(b.type)) continue;
    final isButton = b.type == 'NPrimaryButton' || b.type == 'NSecondaryButton';
    if (isButton &&
        b.left >= _gutter - 1 &&
        b.right <= width - _gutter + 1) {
      continue;
    }
    if ((b.left - _gutter).abs() > 1) {
      problems.add('${b.type} left ${b.left.toStringAsFixed(1)}');
    }
    if ((b.right - (width - _gutter)).abs() > 1) {
      problems.add('${b.type} right ${b.right.toStringAsFixed(1)}');
    }
  }
  final tiles = _blocks(tester, _gridBlocks);
  if (tiles.isNotEmpty) {
    final left = tiles.map((t) => t.left).reduce((a, b) => a < b ? a : b);
    final right = tiles.map((t) => t.right).reduce((a, b) => a > b ? a : b);
    if ((left - _gutter).abs() > 1) {
      problems.add('grid left ${left.toStringAsFixed(1)}');
    }
    if ((right - (width - _gutter)).abs() > 1) {
      problems.add('grid right ${right.toStringAsFixed(1)}');
    }
  }
  expect(problems, isEmpty, reason: '$screen at ${width.round()} px');
}

/// Main screens that can be pumped on their own under a MaterialApp.
final _screens = <(String, Widget Function())>[
  ('Settings home', () => const SettingsScreen()),
  // Settings > Pack reads the pack cleanup segment and System reads the Rust
  // bridge and app paths, all set up at app start; they are not pumped here
  // (checked on the phone instead)
  for (final cat in SettingsCat.values.where(
    (c) => c != SettingsCat.pack && c != SettingsCat.system,
  ))
    ('Settings ${cat.name}', () => SettingsScreen(initial: cat)),
  ('Extras hub', () => const ExtrasHubScreen()),
  ('Bases', () => const Material(child: BasesScreen())),
  ('Studio empty', () => StudioScreen(onOpenBases: () {})),
  (
    'Smart dock',
    () => Material(
      child: DockCustomizerView(
        apps: const [],
        generated: const [],
        onApply: (_) async {},
      ),
    ),
  ),
  (
    'Suggestions',
    () => Material(
      child: IconSuggesterView(
        rows: const [],
        generated: const [],
        onAccept: (_, _) {},
      ),
    ),
  ),
  ('Wallpaper', () => const Material(child: WallpaperPage())),
  ('AI generator', () => const Material(child: GeminiPage())),
  ('Inspector', () => const Material(child: PackInspectorPage())),
  ('Widget studio', () => const Material(child: WidgetStudioPage())),
  ('Widget tab', () => const Material(child: CwHomePage())),
];

void main() {
  final c = PackBuilderController.I;

  for (final (name, build) in _screens) {
    for (final size in const [Size(360, 780), Size(411, 900)]) {
      final label = '${size.width.round()}x${size.height.round()}';
      testWidgets('$name keeps the gutter at $label', (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        AppState.I.setupDone = true;
        await tester.pumpWidget(MaterialApp(key: UniqueKey(), home: build()));
        // a pushed category page slides in: let the transition finish first
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        checkGutter(tester, name);
      });
    }
  }

  PbRow matched(String id) =>
      PbRow(PbIcon(id: 'app:$id', label: id, package: 'pkg.$id'))
        ..generatedId = 'g$id'
        ..auto = MatchState.confident;

  for (final size in const [Size(360, 780), Size(411, 900)]) {
    final label = '${size.width.round()}x${size.height.round()}';

    testWidgets('Icons tab empty keeps the gutter at $label', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      AppState.I.setupDone = true;
      c.rows.clear();
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: const Material(child: PackBuilderScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      checkGutter(tester, 'Icons tab (empty)');
    });

    testWidgets('Icons tab with apps keeps the gutter at $label', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      AppState.I.setupDone = true;
      c.rows
        ..clear()
        ..addAll([matched('one'), matched('two'), matched('three')]);
      addTearDown(c.rows.clear);
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: const Material(child: PackBuilderScreen()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      checkGutter(tester, 'Icons tab (with apps)');
    });
  }
}
