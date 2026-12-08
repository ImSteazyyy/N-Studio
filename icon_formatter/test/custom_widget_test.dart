import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/custom_widget/cw_editor_controller.dart';
import 'package:icon_formatter/custom_widget/cw_editor_page.dart';
import 'package:icon_formatter/custom_widget/cw_home_page.dart';
import 'package:icon_formatter/custom_widget/cw_model.dart';
import 'package:icon_formatter/custom_widget/cw_ops.dart';
import 'package:icon_formatter/custom_widget/cw_store.dart';
import 'package:icon_formatter/custom_widget/cw_templates.dart';
import 'package:icon_formatter/l10n/strings.dart';

// Custom widget: the editor's history and layer edits, the store on disk, the
// editor's drag and undo, and no overflow at text scale 1.3 in six languages.

const _langs = ['it', 'en', 'es', 'fr', 'de', 'pt'];

CwWidget _base() => CwWidget(
  id: 'w-test',
  name: 'Test',
  cols: 2,
  rows: 2,
  layers: const [
    CwLayer(id: 'a', kind: CwLayerKind.text, text: '{HH}:{mm}', x: 0.1, y: 0.1, w: 0.4, h: 0.4),
    CwLayer(id: 'b', kind: CwLayerKind.shape, x: 0.5, y: 0.5, w: 0.4, h: 0.4),
  ],
);

Widget _app(Widget body, double scale, Brightness brightness) => MaterialApp(
  theme: ThemeData(brightness: brightness, useMaterial3: true),
  builder: (ctx, child) => MediaQuery(
    data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
    child: child!,
  ),
  home: body,
);

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  group('editor history', () {
    test('one gesture is one undo step, however many updates it has', () {
      final c = CwEditorController(_base());
      final start = c.widget;
      c.update(start.copyWith(name: 'a'));
      c.update(start.copyWith(name: 'ab'));
      c.update(start.copyWith(name: 'abc'));
      c.endEdit();
      expect(c.canUndo, isTrue);
      c.undo();
      expect(c.widget, start);
      expect(c.canUndo, isFalse);
      c.redo();
      expect(c.widget.name, 'abc');
    });

    test('an ended edit with no change adds no step', () {
      final c = CwEditorController(_base());
      c.update(c.widget);
      c.endEdit();
      expect(c.canUndo, isFalse);
    });

    test('a new change clears the redo stack', () {
      final c = CwEditorController(_base());
      c.apply(c.widget.copyWith(name: 'one'));
      c.undo();
      expect(c.canRedo, isTrue);
      c.apply(c.widget.copyWith(name: 'two'));
      expect(c.canRedo, isFalse);
    });

    test('dirty follows the last saved state', () {
      final c = CwEditorController(_base());
      expect(c.dirty, isFalse);
      c.apply(c.widget.copyWith(name: 'x'));
      expect(c.dirty, isTrue);
      c.markSaved();
      expect(c.dirty, isFalse);
    });

    test('history keeps at most maxHistory steps', () {
      final c = CwEditorController(_base());
      for (var i = 0; i < CwEditorController.maxHistory + 5; i++) {
        c.apply(c.widget.copyWith(name: 'n$i'));
      }
      var undone = 0;
      while (c.canUndo) {
        c.undo();
        undone++;
      }
      expect(undone, CwEditorController.maxHistory);
    });

    test('undo drops a selection whose layer no longer exists', () {
      final c = CwEditorController(_base());
      final added = cwAddLayer(
        c.widget,
        const CwLayer(id: 'new', kind: CwLayerKind.shape),
      );
      c.apply(added);
      c.select('new');
      c.undo();
      expect(c.selectedId, isNull);
    });
  });

  group('layer operations', () {
    test('add puts the layer on top', () {
      final w = cwAddLayer(_base(), const CwLayer(id: 'top', kind: CwLayerKind.shape));
      expect(w.layers.last.id, 'top');
    });

    test('the layer limit stops adds and duplicates', () {
      var w = _base();
      while (w.layers.length < kCwMaxLayers) {
        w = cwAddLayer(w, CwLayer(id: 'x${w.layers.length}', kind: CwLayerKind.shape));
      }
      expect(cwAddLayer(w, const CwLayer(id: 'over', kind: CwLayerKind.shape)).layers.length, kCwMaxLayers);
      expect(cwDuplicateLayer(w, 'a').layers.length, kCwMaxLayers);
    });

    test('duplicate inserts a copy above, with a new id and an offset', () {
      final w = cwDuplicateLayer(_base(), 'a');
      expect(w.layers.length, 3);
      expect(w.layers[1].id, isNot('a'));
      expect(w.layers[1].text, '{HH}:{mm}');
      expect(w.layers[1].x, closeTo(0.14, 1e-9));
    });

    test('move swaps with the neighbour and stops at the ends', () {
      final up = cwMoveLayer(_base(), 'a', 1);
      expect(up.layers.map((l) => l.id), ['b', 'a']);
      final stuck = cwMoveLayer(_base(), 'b', 1);
      expect(stuck, _base());
    });

    test('remove and replace keep the other layers', () {
      final removed = cwRemoveLayer(_base(), 'a');
      expect(removed.layers.map((l) => l.id), ['b']);
      final moved = cwReplaceLayer(_base(), _base().layers.first.copyWith(x: 0.7));
      expect(moved.layers.first.x, 0.7);
      expect(moved.layers.length, 2);
    });
  });

  group('templates', () {
    test('every starter fits the grid sizes and the layer limit', () {
      final sizes = kCwSizes.toSet();
      for (final t in cwTemplates(AppTokens.light)) {
        expect(sizes, contains((t.cols, t.rows)), reason: t.id);
        expect(t.layers.length, lessThanOrEqualTo(kCwMaxLayers), reason: t.id);
      }
    });

    test('the clock template shows the time, the date one the battery', () {
      final all = cwTemplates(AppTokens.light);
      final clock = all.firstWhere((t) => t.id == 'tpl-clock');
      expect(clock.layers.single.text, '{HH}:{mm}');
      final date = all.firstWhere((t) => t.id == 'tpl-date');
      expect(date.layers.any((l) => l.text.contains('{bat}')), isTrue);
    });
  });

  group('store on disk', () {
    test('save, list and delete round trip, with the asset bytes', () async {
      final dir = Directory.systemTemp.createTempSync('cw_store');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = CwStore(Directory('${dir.path}/widgets'));
      final w = _base().copyWith(
        layers: [
          const CwLayer(id: 'img', kind: CwLayerKind.image, asset: 'img-1.png'),
        ],
      );
      await store.writeAsset(w.id, 'img-1.png', Uint8List.fromList([1, 2, 3]));
      await store.writeAsset(w.id, 'stale.png', Uint8List.fromList([9]));
      await store.save(w);
      expect(await store.assetsOf(w), {'img-1.png': Uint8List.fromList([1, 2, 3])});
      expect(store.assetFile(w.id, 'stale.png')!.existsSync(), isFalse);

      final listed = await store.list();
      expect(listed.length, 1);
      expect(listed.single.toJson(), w.toJson());

      await store.delete(w.id);
      expect(await store.list(), isEmpty);
    });

    test('a damaged file is skipped, the rest still list', () async {
      final dir = Directory.systemTemp.createTempSync('cw_store_bad');
      addTearDown(() => dir.deleteSync(recursive: true));
      final store = CwStore(dir);
      await store.save(_base());
      File('${dir.path}/broken.json').writeAsStringSync('{not json');
      expect((await store.list()).map((w) => w.id), ['w-test']);
    });
  });

  group('editor page', () {
    testWidgets('a drag moves the selected layer, undo brings it back', (tester) async {
      _phone(tester);
      final dir = Directory.systemTemp.createTempSync('cw_editor');
      addTearDown(() => dir.deleteSync(recursive: true));
      await tester.pumpWidget(_app(
        CwEditorPage(store: CwStore(dir), initial: _base()),
        1.0,
        Brightness.light,
      ));
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('cw-canvas')));
      await tester.pump();
      final before = tester.getCenter(find.byKey(const ValueKey('cw-handle')));

      // a finger moves in steps: one big move can start the drag without its delta
      final gesture = await tester.startGesture(tester.getCenter(find.byKey(const ValueKey('cw-canvas'))));
      for (var i = 0; i < 4; i++) {
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pump();
      final moved = tester.getCenter(find.byKey(const ValueKey('cw-handle')));
      expect(moved.dx, greaterThan(before.dx));
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip(S.cwUndo));
      await tester.pump();
      final back = tester.getCenter(find.byKey(const ValueKey('cw-handle')));
      expect(back.dx, closeTo(before.dx, 0.5));
    });

    testWidgets('adding a text layer lists it', (tester) async {
      _phone(tester);
      final dir = Directory.systemTemp.createTempSync('cw_editor_add');
      addTearDown(() => dir.deleteSync(recursive: true));
      await tester.pumpWidget(_app(
        CwEditorPage(store: CwStore(dir), initial: const CwWidget(id: 'w-new', name: 'N')),
        1.0,
        Brightness.dark,
      ));
      await tester.pump();
      expect(find.text(S.cwNoLayers), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cw-add-layer')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(S.cwAddText));
      await tester.pumpAndSettle();
      expect(find.text(S.cwNoLayers), findsNothing);
      expect(find.byKey(const ValueKey('cw-handle')), findsOneWidget);
    });
  });

  group('no overflow at text scale 1.3', () {
    for (final lang in _langs) {
      testWidgets('editor in $lang', (tester) async {
        _phone(tester);
        final before = S.current;
        addTearDown(() => S.current = before);
        S.current = stringsFor(lang);
        final dir = Directory.systemTemp.createTempSync('cw_ov');
        addTearDown(() => dir.deleteSync(recursive: true));
        await tester.pumpWidget(_app(
          CwEditorPage(store: CwStore(dir), initial: _base()),
          1.3,
          Brightness.dark,
        ));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });

      testWidgets('tab page in $lang', (tester) async {
        _phone(tester);
        final before = S.current;
        addTearDown(() => S.current = before);
        S.current = stringsFor(lang);
        await tester.pumpWidget(_app(const CwHomePage(), 1.3, Brightness.light));
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  });
}
