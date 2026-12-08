// Icon style sheet layout: one segmented control, one section header row, the
// full-width "Edit shape" button, equal preset tiles, no helper line, and the
// apply bar pinned above the dock with the content scrolling above it.
// Runs on the host at a 360x780 phone size, text scale 1.0 and 1.3, light and dark.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/src/rust/api/engine.dart'
    show
        ItemResult,
        LucentShape,
        PlacementSettings,
        SegMode,
        SegmentSettings,
        TranslucentSettings;
import 'package:icon_formatter/widgets/liquid_glass.dart';
import 'package:icon_formatter/widgets/n_components.dart';
import 'package:icon_formatter/workspace/adjust_panel.dart';
import 'package:icon_formatter/workspace/preset_chooser.dart';
import 'package:icon_formatter/workspace/style_sheet.dart';
import 'package:icon_formatter/workspace/workspace_controller.dart';

const _size = Size(360, 780);
const _dock = 76.0; // the shell's GlassInsets on a phone (76 + inset)

Widget _scaled(Widget child, double scale) => MediaQuery(
  data: MediaQueryData(textScaler: TextScaler.linear(scale)),
  child: Scaffold(body: child),
);

/// The apply bar's button is enabled when it has a press handler.
bool _barEnabled(WidgetTester tester) => tester
    .widget<NPrimaryButton>(find.byKey(const ValueKey('style-recompose')))
    .onPressed != null;

void _phone(WidgetTester tester, double scale, bool light) {
  tester.view.physicalSize = _size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final st = AppState.I;
  st.setupDone = true;
  st.appearance.style = UiStyle.nothing;
  st.appearance.light = light;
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

double _cy(WidgetTester t, Finder f) => t.getCenter(f).dy;

Finder _inHeader(Finder header, Finder what) =>
    find.descendant(of: header, matching: what);

void main() {
  final orig = S.current;
  tearDownAll(() => S.current = orig);

  for (final scale in const [1.0, 1.3]) {
    for (final light in const [false, true]) {
      final name = '${light ? 'light' : 'dark'} x$scale';

      testWidgets('segmented controls: 44 dp pill, equal segments, $name', (
        tester,
      ) async {
        _phone(tester, scale, light);
        final c = WorkspaceController(
          tag: 'lay-seg-$name',
          mode: StudioMode.translucent,
        );
        await tester.pumpWidget(
          MaterialApp(home: _scaled(AdjustPanel(c: c), scale)),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);

        final modes = find.byKey(const ValueKey('mode-switch'));
        final dark = find.byKey(const ValueKey('dark-light-switch'));
        expect(tester.getSize(modes).height, NSegmented.height);
        expect(tester.getSize(dark).height, NSegmented.height);
        expect(tester.getSize(modes).height, tester.getSize(dark).height);

        for (final seg in [modes, dark]) {
          final cells = find.descendant(
            of: seg,
            matching: find.byType(InkWell),
          );
          final widths = [
            for (var i = 0; i < tester.widgetList(cells).length; i++)
              tester.getSize(cells.at(i)).width,
          ];
          expect(widths.length, greaterThanOrEqualTo(2));
          for (final w in widths) {
            expect(
              (w - widths.first).abs() <= 1,
              isTrue,
              reason: 'segments $widths',
            );
          }
        }
      });

      testWidgets(
        'section header rows: Restore and title share a centre line, 40 dp, $name',
        (tester) async {
          _phone(tester, scale, light);
          final c = WorkspaceController(
            tag: 'lay-hdr-$name',
            mode: StudioMode.translucent,
          );
          await tester.pumpWidget(
            MaterialApp(home: _scaled(AdjustPanel(c: c), scale)),
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);

          // Lucent header: title, info icon and Restore
          final lucent = find.ancestor(
            of: find.text(S.lucentTitle),
            matching: find.byType(NSectionHeader),
          );
          expect(tester.getSize(lucent).height, NSectionHeader.height);
          final title = _inHeader(lucent, find.text(S.lucentTitle));
          final restore = _inHeader(lucent, find.text(S.ripristina));
          expect(
            (_cy(tester, title) - _cy(tester, restore)).abs() <= 2,
            isTrue,
          );
          expect(
            (_cy(tester, title) -
                        _cy(
                          tester,
                          _inHeader(lucent, find.byIcon(Icons.info_outline)),
                        ))
                    .abs() <=
                2,
            isTrue,
          );

          // symbol size header: title and Restore on the same line
          final symbol = find.ancestor(
            of: find.text(S.ux3cSymbolCalib),
            matching: find.byType(NSectionHeader),
          );
          expect(tester.getSize(symbol).height, NSectionHeader.height);
          final symRestore = _inHeader(
            symbol,
            find.byKey(const ValueKey('symbol-size-reset')),
          );
          expect(
            (_cy(tester, _inHeader(symbol, find.text(S.ux3cSymbolCalib))) -
                        _cy(tester, symRestore))
                    .abs() <=
                2,
            isTrue,
          );
        },
      );

      testWidgets(
        'edit shape: full-width button under the plate shape dropdown, $name',
        (tester) async {
          _phone(tester, scale, light);
          final c = WorkspaceController(
            tag: 'lay-shape-$name',
            mode: StudioMode.translucent,
          );
          await tester.pumpWidget(
            MaterialApp(home: _scaled(AdjustPanel(c: c), scale)),
          );
          await tester.pump(const Duration(milliseconds: 300));
          final dropdown = find.byType(DropdownButtonFormField<LucentShape>);
          final edit = find.byKey(const ValueKey('shape-edit'));
          expect(
            tester.getSize(edit).width,
            closeTo(tester.getSize(dropdown).width, 0.5),
          );
          expect(
            tester.getTopLeft(edit).dy >= tester.getBottomLeft(dropdown).dy,
            isTrue,
          );
          expect(
            tester.getTopLeft(edit).dy - tester.getBottomLeft(dropdown).dy <=
                AppSpace.sm + 1,
            isTrue,
          );
          expect(tester.getSize(edit).height, NSecondaryButton.height);
        },
      );

      testWidgets('preset tiles: equal size and aligned rows, $name', (
        tester,
      ) async {
        _phone(tester, scale, light);
        final c = WorkspaceController(
          tag: 'lay-tiles-$name',
          mode: StudioMode.preset,
        );
        await tester.pumpWidget(
          MaterialApp(home: _scaled(AdjustPanel(c: c), scale)),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        final tiles = find.byType(PresetTile);
        final n = tester.widgetList(tiles).length;
        expect(n, greaterThanOrEqualTo(6));
        final nonReplace = [
          for (var i = 0; i < n; i++)
            if (tester.widget<PresetTile>(tiles.at(i)).preset.id != 'plateReplace')
              tester.getSize(tiles.at(i)),
        ];
        final baseSize = nonReplace.first;
        for (var i = 0; i < n; i++) {
          final tile = tiles.at(i);
          final id = tester.widget<PresetTile>(tile).preset.id;
          final sz = tester.getSize(tile);
          expect(sz.width, baseSize.width, reason: 'tile $i width');
          if (id != 'plateReplace') {
            expect(sz, baseSize, reason: 'tile $i');
          }
          // cells of a row share the top line
          expect(
            tester.getTopLeft(tile).dy,
            tester.getTopLeft(tiles.at(i - i % 3)).dy,
            reason: 'tile $i row top',
          );
        }
      });

      testWidgets('import style card: no helper line, equal tiles, $name', (
        tester,
      ) async {
        _phone(tester, scale, light);
        final c = WorkspaceController(
          tag: 'lay-card-$name',
          mode: StudioMode.preset,
        );
        await tester.pumpWidget(
          MaterialApp(home: _scaled(ImportStyleCard(c: c), scale)),
        );
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull);
        expect(find.text(S.ux2cChooseStyle), findsOneWidget);
        expect(find.text(S.ux2cChooseStyleSub), findsNothing);
        final tiles = find.byType(PresetTile);
        final n = tester.widgetList(tiles).length;
        final baseSize = [
          for (var i = 0; i < n; i++)
            if (tester.widget<PresetTile>(tiles.at(i)).preset.id != 'plateReplace')
              tester.getSize(tiles.at(i)),
        ].first;
        for (var i = 0; i < n; i++) {
          final tile = tiles.at(i);
          final id = tester.widget<PresetTile>(tile).preset.id;
          final sz = tester.getSize(tile);
          expect(sz.width, baseSize.width);
          if (id != 'plateReplace') {
            expect(sz, baseSize);
          }
        }
      });
    }
  }

  for (final code in const ['it', 'en', 'de', 'fr', 'es', 'pt']) {
    testWidgets('style sheet panel lays out without overflow in $code at 1.3', (
      tester,
    ) async {
      S.current = stringsFor(code);
      _phone(tester, 1.3, false);
      final c = WorkspaceController(
        tag: 'lay-lang-$code',
        mode: StudioMode.translucent,
      );
      await tester.pumpWidget(
        MaterialApp(home: _scaled(AdjustPanel(c: c), 1.3)),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: _scaled(
            AdjustPanel(
              c: WorkspaceController(
                tag: 'lay-lang-p-$code',
                mode: StudioMode.preset,
              ),
            ),
            1.3,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull);
    });
  }

  for (final scale in const [1.0, 1.3]) {
    for (final light in const [false, true]) {
      final name = '${light ? 'light' : 'dark'} x$scale';

      testWidgets(
        'apply bar: pinned above the dock after a plate change, scroll ends above it, $name',
        (tester) async {
          _phone(tester, scale, light);
          final st = AppState.I;
          final file = File(
            '${Directory.systemTemp.path}/lay_bar_${scale}_$light.png',
          )..writeAsBytesSync([0x89, 0x50, 0x4E, 0x47]);
          addTearDown(() {
            if (file.existsSync()) file.deleteSync();
          });
          final c = WorkspaceController(
            tag: 'lay-bar-$name',
            mode: StudioMode.translucent,
          );
          final it = WorkItem(
            id: 'a',
            name: 'a',
            rel: 'a.png',
            path: file.path,
          );
          it.result = ItemResult(
            id: 'a',
            name: 'a',
            ok: true,
            output: file.path,
            ambiguous: false,
            confidence: 1,
            method: 'test',
            notes: const [],
          );
          c.items.add(it);

          await tester.pumpWidget(
            // the dock sits under the sheet: GlassInsets wraps the whole app, so the sheet's route sees it
            GlassInsets(
              bottom: _dock,
              child: MaterialApp(
                home: Builder(
                  builder: (ctx) => _scaled(
                    Center(
                      child: ElevatedButton(
                        onPressed: () => showStyleSheet(ctx, c: c),
                        child: const Text('open sheet'),
                      ),
                    ),
                    scale,
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('open sheet'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
          expect(tester.takeException(), isNull);

          // nothing changed yet: the bar is there, disabled, with the reason
          expect(find.byKey(const ValueKey('style-recompose')), findsOneWidget);
          expect(_barEnabled(tester), isFalse);
          expect(find.text(S.ux1bHintRaw), findsOneWidget);
          expect(find.text(S.ux2bChangeBgSub), findsNothing);

          // a plate change makes the bar appear
          final l = st.lucent;
          final before = l.backdropAlpha;
          st.update(() => l.backdropAlpha = before > 0.5 ? 0.2 : 0.8);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          final bar = find.byKey(const ValueKey('style-recompose'));
          expect(bar, findsOneWidget);
          expect(_barEnabled(tester), isTrue);
          expect(find.text(S.ux1bHintRaw), findsNothing);
          final barRect = tester.getRect(bar);
          // the sheet covers the dock: the bar sits right under the content with
          // the sheet's own margin (12 + 12 dp), no dock room reserved inside it
          expect(
            _size.height - barRect.bottom,
            lessThanOrEqualTo(28),
            reason: 'bar $barRect: no dead space under it',
          );
          expect(tester.getSize(bar).height, NPrimaryButton.height);
          // the bar spans the sheet's content width (the sheet has side margins)
          expect(tester.getSize(bar).width > _size.width / 2, isTrue);

          // scrolled to the end, the last row ends above the pinned bar
          await tester.drag(
            find.byType(Scrollable).last,
            const Offset(0, -3000),
          );
          await tester.pump(const Duration(milliseconds: 300));
          final lastBottom = tester
              .getRect(find.byKey(const ValueKey('style-advanced')))
              .bottom;
          expect(
            lastBottom <= barRect.top,
            isTrue,
            reason: 'last row $lastBottom above bar ${barRect.top}',
          );

          // reverting the plate disables the bar again, with the reason
          st.update(() => l.backdropAlpha = before);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.byKey(const ValueKey('style-recompose')), findsOneWidget);
          expect(_barEnabled(tester), isFalse);
          expect(find.text(S.ux1bHintRaw), findsOneWidget);
        },
      );
    }
  }
}
