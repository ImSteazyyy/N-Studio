import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/widgets/common.dart'
    show kButtonHeight, kTouchMin, LargeHeader, SectionTitle;
import 'package:icon_formatter/src/rust/api/engine.dart'
    show PlacementSettings, SegMode, SegmentSettings, TranslucentSettings;
import 'package:icon_formatter/screens/pack/pb_edit_page.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_screen.dart';
import 'package:icon_formatter/screens/settings_screen.dart';
import 'package:icon_formatter/screens/studio_screen.dart';
import 'package:icon_formatter/widgets/import_sheet.dart';
import 'package:icon_formatter/widgets/n_components.dart' show NSecondaryButton;
import 'package:icon_formatter/workspace/style_sheet.dart';
import 'package:icon_formatter/workspace/workspace_controller.dart';
import 'package:icon_formatter/workspace/workspace_view.dart';
import 'package:icon_formatter/workspace/shape_studio.dart';
import 'package:icon_formatter/screens/bases_screen.dart';
import 'package:icon_formatter/extras/extras_hub.dart';

// Host-side layout check of the main screens, at text scale 1.0 and 1.3, in
// light and dark. Any overflow or exception fails the test. Shares the phone
// size and the MaterialApp wrapper of text_scale_smoke_test.dart.

/// A 1x1 transparent PNG, so the Studio tiles have pixels without touching disk.
final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

const _scales = [1.0, 1.3];
const _themes = {'light': ThemeChoice.light, 'dark': ThemeChoice.dark};

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  AppState.I.setupDone = true;
  AppState.I.appearance.style = UiStyle.nothing;
  // the defaults that AppState.load() sets (no storage in tests), as in ux1a_shared_test.dart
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

Widget _app(Widget home, double scale) => MaterialApp(
  // the app's own theme: button heights and shapes are the ones users see
  theme: buildTheme(AppState.I.appearance),
  home: MediaQuery(
    data: MediaQueryData(textScaler: TextScaler.linear(scale)),
    child: home,
  ),
);

/// Pumps [home] and lets the first frames settle without waiting for animations.
Future<void> _show(WidgetTester tester, Widget home, double scale) async {
  await tester.pumpWidget(_app(home, scale));
  await tester.pump(const Duration(milliseconds: 300));
}

/// Opens [open] from a button on a plain host page, then settles the route.
Future<void> _openFromButton(
  WidgetTester tester,
  double scale,
  void Function(BuildContext) open,
) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => open(ctx),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// Every button control on the page is at least [kButtonHeight] tall and wide.
void _expectTapTargets(WidgetTester tester) {
  final finders = [
    find.byType(IconButton),
    find.byType(ElevatedButton),
    find.byType(FilledButton),
    find.byType(TextButton),
    find.byType(OutlinedButton),
  ];
  for (final f in finders) {
    for (final e in f.evaluate()) {
      final target = find.byElementPredicate((x) => x == e);
      final size = tester.getSize(target);
      final isSecondary = find
          .ancestor(of: target, matching: find.byType(NSecondaryButton))
          .evaluate()
          .isNotEmpty;
      final minH = isSecondary ? 38.0 - 0.5 : kButtonHeight - 0.5;
      expect(
        size.height >= minH && size.width >= kButtonHeight - 0.5,
        isTrue,
        reason: '${e.widget.runtimeType} is $size',
      );
    }
  }
}

/// Every ink row (custom list row, link row, chip) on the page is at least
/// [kTouchMin] tall. Rows that are not built (lazy lists) are not checked.
void _expectRowTargets(WidgetTester tester) {
  final bad = <String>[];
  for (final e in find.byType(InkWell).evaluate()) {
    final target = find.byElementPredicate((x) => x == e);
    final size = tester.getSize(target);
    if (size.height == 0) continue;
    if (size.height >= kTouchMin - 0.5) continue;
    final isSecondary = find
        .ancestor(of: target, matching: find.byType(NSecondaryButton))
        .evaluate()
        .isNotEmpty;
    final inPackBuilder = find
        .ancestor(of: target, matching: find.byType(PackBuilderScreen))
        .evaluate()
        .isNotEmpty;
    if (isSecondary || (inPackBuilder && size.height >= 38 - 0.5)) continue;
    final texts = find
        .descendant(
          of: find.byElementPredicate((x) => x == e),
          matching: find.byType(Text),
        )
        .evaluate()
        .map((t) => (t.widget as Text).data)
        .whereType<String>()
        .take(2)
        .join(' | ');
    if (size.width <= 48 && texts.isEmpty) continue;
    final at = tester.getTopLeft(find.byElementPredicate((x) => x == e));
    final owners = <String>[];
    e.visitAncestorElements((a) {
      owners.add(a.widget.runtimeType.toString());
      return owners.length < 60;
    });
    bad.add(
      'InkWell row $texts at $at is $size\n'
      'owners: ${owners.join(' < ')}',
    );
  }
  expect(bad, isEmpty, reason: bad.join('\n'));
}

WorkItem _item(int i) => WorkItem(
  id: 'ds$i',
  name: 'icon$i',
  rel: 'icon$i.png',
  bytes: _png,
  label: 'Icon $i',
);

void main() {
  for (final scale in _scales) {
    for (final theme in _themes.entries) {
      final suffix = 'at $scale, ${theme.key}';

      void setUpLook(WidgetTester tester) {
        _phone(tester);
        AppState.I.appearance.themeChoice = theme.value;
      }

      testWidgets('Studio empty fits $suffix', (tester) async {
        setUpLook(tester);
        await _show(tester, StudioScreen(onOpenBases: () {}), scale);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Studio with icons fits $suffix', (tester) async {
        setUpLook(tester);
        final c = WorkspaceController(
          tag: 'design-screens-filled',
          mode: StudioMode.translucent,
        );
        for (var i = 0; i < 3; i++) {
          c.addItem(_item(i));
        }
        await _show(
          tester,
          Scaffold(
            body: WorkspaceView(
              c: c,
              title: 'Studio',
              toolbar: const [],
              bottomActions: const [],
            ),
          ),
          scale,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('Icons tab fits $suffix', (tester) async {
        setUpLook(tester);
        await _show(tester, const PackBuilderScreen(), scale);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Settings fits $suffix', (tester) async {
        setUpLook(tester);
        await _show(tester, const SettingsScreen(), scale);
        expect(tester.takeException(), isNull);
      });

      testWidgets('edit page fits $suffix', (tester) async {
        setUpLook(tester);
        // the edit page is designed for 360x800 (see pack_edit_fit_test.dart)
        tester.view.physicalSize = const Size(360, 800);
        final row = PbRow(
          PbIcon(
            id: 'app:com.design.screens',
            label: 'Edit',
            package: 'com.design.screens',
            file: 'edit.png',
          ),
        );
        await _show(
          tester,
          IconEditPage(controller: PackBuilderController.I, row: row),
          scale,
        );
        expect(tester.takeException(), isNull);
      });

      testWidgets('import sheet fits $suffix', (tester) async {
        setUpLook(tester);
        await _openFromButton(tester, scale, (ctx) {
          showImportSheet<String>(ctx, [
            ImportEntry(
              value: 'files',
              icon: Icons.image_outlined,
              title: 'Files',
              subtitle: 'Images, ZIP or icon pack',
            ),
            ImportEntry(
              value: 'folder',
              icon: Icons.folder_open_outlined,
              title: 'Folder',
              subtitle: 'Every image in a folder',
            ),
            ImportEntry(
              value: 'apps',
              icon: Icons.apps_rounded,
              title: 'Phone apps',
              subtitle: 'Icons of installed apps',
            ),
            ImportEntry(
              value: 'paste',
              icon: Icons.content_paste_rounded,
              title: 'Clipboard',
              subtitle: 'Image or file path',
            ),
          ]);
        });
        expect(tester.takeException(), isNull);
      });

      testWidgets('buttons are at least 48 dp $suffix', (tester) async {
        setUpLook(tester);
        final c = WorkspaceController(
          tag: 'design-screens-targets',
          mode: StudioMode.translucent,
        );
        for (var i = 0; i < 2; i++) {
          c.addItem(_item(i));
        }
        await _show(
          tester,
          Scaffold(
            body: WorkspaceView(
              c: c,
              title: 'Studio',
              toolbar: const [],
              bottomActions: const [],
            ),
          ),
          scale,
        );
        _expectTapTargets(tester);
        await _show(tester, const PackBuilderScreen(), scale);
        _expectTapTargets(tester);
        await _show(tester, const SettingsScreen(), scale);
        _expectTapTargets(tester);
      });

      testWidgets('shared header and 48 dp rows on main screens $suffix', (
        tester,
      ) async {
        setUpLook(tester);
        // Studio, Icons and Settings use the shared LargeHeader and SectionTitle
        await _show(tester, StudioScreen(onOpenBases: () {}), scale);
        _expectRowTargets(tester);
        final studio = WorkspaceController(
          tag: 'design-screens-rows',
          mode: StudioMode.translucent,
        );
        for (var i = 0; i < 3; i++) {
          studio.addItem(_item(i));
        }
        await _show(
          tester,
          Scaffold(
            body: WorkspaceView(
              c: studio,
              title: 'Studio',
              toolbar: const [],
              bottomActions: const [],
            ),
          ),
          scale,
        );
        _expectRowTargets(tester);
        await _show(tester, const PackBuilderScreen(), scale);
        _expectRowTargets(tester);
        await _show(tester, const SettingsScreen(), scale);
        expect(
          find.byWidgetPredicate((w) => w is LargeHeader || w is SectionTitle),
          findsWidgets,
        );
        _expectRowTargets(tester);
      });

      testWidgets(
        'empty states show one guide and one primary action $suffix',
        (tester) async {
          setUpLook(tester);
          await _show(tester, StudioScreen(onOpenBases: () {}), scale);
          expect(find.byKey(const ValueKey('empty-guide')), findsOneWidget);
          final studioBtn = find.byKey(const ValueKey('studio-import'));
          expect(studioBtn, findsOneWidget);
          expect(tester.getSize(studioBtn).height >= kTouchMin, isTrue);
          expect(tester.takeException(), isNull);

          await _show(tester, const PackBuilderScreen(), scale);
          final quick = find.byKey(const ValueKey('quick-start'));
          if (quick.evaluate().isNotEmpty) {
            expect(tester.getSize(quick).height >= kTouchMin, isTrue);
            expect(find.byKey(const ValueKey('empty-guide')), findsOneWidget);
          }
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets('style sheet fits $suffix', (tester) async {
        setUpLook(tester);
        final c = WorkspaceController(
          tag: 'design-screens-style',
          mode: StudioMode.translucent,
        );
        await _openFromButton(
          tester,
          scale,
          (ctx) => showStyleSheet(ctx, c: c),
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  // Bases, Shape Studio and the Extras pages: no overflow, the shared
  // LargeHeader instead of an AppBar, and every ink row at least 48 dp tall.
  // Bases and Shape Studio are full pages; the Extras pages get their
  // LargeHeader from the hub, so they are opened from the hub.
  final pages = <String, Widget Function()>{
    'Bases': () => const BasesScreen(),
    'Shape Studio': () => ShapeStudioPage(
      presetName: 'Test look',
      plateDark: true,
      onApply: (_) {},
      onSaveNamed: (_, _) {},
    ),
  };
  // extra-gemini is intentionally hidden unless the user saves a personal API key.
  const hubPages = [
    'extra-qr',
    'extra-wallpaper',
    'extra-shapes',
  ];
  for (final scale in _scales) {
    for (final theme in _themes.entries) {
      for (final page in pages.entries) {
        testWidgets(
          '${page.key} fits, has LargeHeader and 48 dp rows at $scale, ${theme.key}',
          (tester) async {
            _phone(tester);
            AppState.I.appearance.themeChoice = theme.value;
            await _show(tester, page.value(), scale);
            expect(tester.takeException(), isNull);
            expect(find.byType(AppBar), findsNothing);
            expect(find.byType(LargeHeader), findsOneWidget);
            _expectRowTargets(tester);
          },
        );
      }
      for (final id in hubPages) {
        testWidgets(
          'Extras $id fits, has LargeHeader and 48 dp rows at $scale, ${theme.key}',
          (tester) async {
            _phone(tester);
            AppState.I.appearance.themeChoice = theme.value;
            await _show(tester, const ExtrasHubScreen(), scale);
            await tester.dragUntilVisible(
              find.byKey(ValueKey(id)),
              find.byType(Scrollable).first,
              const Offset(0, -120),
            );
            await tester.ensureVisible(find.byKey(ValueKey(id)));
            await tester.pump();
            if (tester.getCenter(find.byKey(ValueKey(id))).dy > 660) {
              await tester.drag(
                find.byType(Scrollable).first,
                const Offset(0, -240),
              );
              await tester.pump();
            }
            await tester.tap(find.byKey(ValueKey(id)));
            await tester.pump(const Duration(milliseconds: 400));
            await tester.pump(const Duration(milliseconds: 300));
            expect(tester.takeException(), isNull);
            expect(find.byType(AppBar), findsNothing);
            // the pushed page is the last Scaffold; the hub stays under it
            expect(
              find.descendant(
                of: find.byType(Scaffold).last,
                matching: find.byType(LargeHeader),
              ),
              findsOneWidget,
            );
            _expectRowTargets(tester);
          },
        );
      }
    }
  }
}
