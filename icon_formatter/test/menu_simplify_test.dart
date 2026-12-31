import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/screens/pack/pb_screen.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';

void main() {
  final c = PackBuilderController.I;

  Future<void> pumpPack(WidgetTester tester) async {
    final st = AppState.I;
    st.setupDone = true;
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
    final orig = PbIcon(
      id: 'app:com.example.demo',
      label: 'Demo App',
      package: 'com.example.demo',
      activity: 'MainActivity',
      file: 'demo.png',
    );
    final row = PbRow(orig)
      ..generatedId = 'gen:demo'
      ..auto = MatchState.confident;
    c.rows
      ..clear()
      ..add(row);
    c.originals
      ..clear()
      ..add(orig);
    addTearDown(() {
      c.rows.clear();
      c.originals.clear();
    });

    tester.view.physicalSize = const Size(432, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        key: UniqueKey(),
        theme: buildTheme(Appearance()),
        home: const Scaffold(body: PackBuilderScreen()),
      ),
    );
    await tester.pump(const Duration(milliseconds: 250));
  }

  testWidgets('More sheet is flat and merges Export, Checks and Advanced', (
    tester,
  ) async {
    await pumpPack(tester);

    // Inline undo buttons are gone from the main screen.
    expect(find.byKey(const ValueKey('pb-theme-undo')), findsNothing);
    expect(find.byKey(const ValueKey('pb-glyph-regen-undo')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('pb-dock-more-pill')));
    await tester.pumpAndSettle();

    // Flat Tools section: Checks, Light/Dark, Rebuild glyphs.
    expect(find.byKey(const ValueKey('pb-altro-verify')), findsOneWidget);
    expect(find.byKey(const ValueKey('pb-theme-generate')), findsOneWidget);
    expect(find.byKey(const ValueKey('pb-glyph-regen')), findsOneWidget);

    // Export menu opens ZIP, .nip, single PNGs.
    expect(find.byKey(const ValueKey('pb-export-menu')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('pb-export-menu')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pb-export-zip')), findsOneWidget);
    expect(find.byKey(const ValueKey('pb-export-nip')), findsOneWidget);
    expect(find.byKey(const ValueKey('pb-export-pngs')), findsOneWidget);
    Navigator.of(tester.element(find.byKey(const ValueKey('pb-export-zip')))).pop();
    await tester.pumpAndSettle();

    // Removed duplicates and nested submenu entries.
    expect(find.byKey(const ValueKey('pb-style-btn')), findsNothing);
    expect(find.byKey(const ValueKey('pb-altro-preview')), findsNothing);
    expect(find.byKey(const ValueKey('pb-altro-nip')), findsNothing);
    expect(find.byKey(const ValueKey('pb-altro-advanced')), findsNothing);
    expect(find.byKey(const ValueKey('pb-altro-launcher')), findsNothing);
    expect(find.byKey(const ValueKey('pb-rematch')), findsNothing);
    expect(find.byKey(const ValueKey('pb-altro-profiles')), findsNothing);
    expect(find.byKey(const ValueKey('pb-altro-open')), findsNothing);
    expect(find.byKey(const ValueKey('pb-altro-plate')), findsNothing);
    expect(find.byKey(const ValueKey('pb-altro-sheet')), findsNothing);
    expect(
      find.byKey(const ValueKey('pb-altro-undo-consistency')),
      findsNothing,
    );
  });

  testWidgets('Import menu is unified and Style sheet includes Change background', (
    tester,
  ) async {
    await pumpPack(tester);

    // Unified Import menu lives inside the More sheet in 1.2.0.
    await tester.tap(find.byKey(const ValueKey('pb-dock-more-pill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pb-more-import')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('pb-import-pack-archive')),
      findsOneWidget,
    );
    await tester.tap(find.text(S.annulla));
    await tester.pumpAndSettle();

    // Icon Style sheet includes Change background.
    await tester.tap(find.byKey(const ValueKey('pb-dock-more-pill')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('pb-more-style')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('style-change-bg')), findsOneWidget);
  });
}
