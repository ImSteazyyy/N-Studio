import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_cut_editor.dart';
import 'package:icon_formatter/src/rust/api/engine.dart' as rust;

// Synthetic only: a 1x1 transparent PNG. The "result" frame adds trailing bytes,
// which PNG decoders ignore, so the two images can be told apart by length.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);
final Uint8List _source = _png;
final Uint8List _result = Uint8List.fromList([..._png, 0, 0, 0]);

rust.EditFrame _frame({
  bool undo = false,
  bool redo = false,
  bool edited = false,
}) => rust.EditFrame(
  png: _result,
  width: 40,
  height: 20,
  bbox: Uint32List.fromList([0, 0, 40, 20]),
  key: '0123456789abcdef',
  edited: edited,
  canUndo: undo,
  canRedo: redo,
);

/// Records the calls the editor makes; no native code runs.
class FakeCutApi implements CutEditorApi {
  FakeCutApi({this.hasUndo = false, this.hasRedo = false});

  final bool hasUndo;
  final bool hasRedo;
  final calls = <String>[];
  final strokes = <({List<double> points, double radius, bool restore})>[];
  final committed = <BigInt>[];

  static final BigInt _id = BigInt.one;

  @override
  Future<rust.EditOpen> open() async {
    calls.add('open');
    return rust.EditOpen(
      id: _id,
      frame: _frame(undo: hasUndo, redo: hasRedo),
      sourcePng: _source,
      sourceWidth: 40,
      sourceHeight: 20,
      tolerance: 0.10,
      feather: 0,
    );
  }

  @override
  Future<rust.EditFrame> stroke(
    BigInt id,
    List<double> points,
    double radius,
    bool restore,
  ) async {
    calls.add('stroke');
    strokes.add((points: points, radius: radius, restore: restore));
    return _frame(undo: true);
  }

  @override
  Future<rust.EditFrame> flood(
    BigInt id,
    double x,
    double y,
    double tolerance,
  ) async => _frame(undo: true);

  @override
  Future<rust.EditFrame> auto(BigInt id, double tolerance) async {
    calls.add('auto');
    return _frame();
  }

  @override
  Future<rust.EditFrame> feather(BigInt id, double feather) async =>
      _frame(undo: true, edited: true);

  @override
  Future<rust.EditFrame> undo(BigInt id) async => _frame(redo: true);

  @override
  Future<rust.EditFrame> redo(BigInt id) async => _frame(undo: true);

  @override
  Future<rust.EditFrame> reset(BigInt id) async => _frame();

  @override
  Future<void> commit(BigInt id) async {
    calls.add('commit');
    committed.add(id);
  }

  @override
  Future<void> close(BigInt id) async {
    calls.add('close');
  }
}

Future<void> _pumpEditor(
  WidgetTester tester, {
  required CutEditorApi api,
  double textScale = 1.0,
  VoidCallback? onCommitted,
}) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: CutEditor(
              api: api,
              initialTolerance: 0.10,
              onCommitted: onCommitted,
            ),
          ),
        ),
      ),
    ),
  );
  // a few frames: the open call and the first build (no pumpAndSettle, the progress bar runs)
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

void main() {
  testWidgets('mode switch shows the sliders of that mode', (tester) async {
    final api = FakeCutApi();
    await _pumpEditor(tester, api: api);
    // Auto-Magic: tolerance, no brush
    expect(find.text(S.cutTolerance), findsOneWidget);
    expect(find.text(S.cutBrush), findsNothing);

    await tester.tap(find.text(S.cutModeErase));
    await tester.pump();
    expect(find.text(S.cutBrush), findsOneWidget);
    expect(find.text(S.cutTolerance), findsOneWidget);

    await tester.tap(find.text(S.cutModeRestore));
    await tester.pump();
    expect(find.text(S.cutBrush), findsOneWidget);
    expect(
      find.text(S.cutTolerance),
      findsNothing,
      reason: 'restore has no tolerance',
    );
    expect(
      find.text(S.cutFeather),
      findsOneWidget,
      reason: 'feather is in every mode',
    );
  });

  testWidgets('undo and redo are disabled without history', (tester) async {
    await _pumpEditor(tester, api: FakeCutApi());
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('cut-undo')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('cut-redo')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('undo is enabled after an edit, redo only after an undo', (
    tester,
  ) async {
    await _pumpEditor(tester, api: FakeCutApi(hasUndo: true));
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('cut-undo')))
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('cut-redo')))
          .onPressed,
      isNull,
    );
  });

  testWidgets('before/after switch shows the original or the result', (
    tester,
  ) async {
    await _pumpEditor(tester, api: FakeCutApi());
    Iterable<int> shownLengths() => tester
        .widgetList<Image>(find.byType(Image))
        .map((i) => (i.image as MemoryImage).bytes.length);
    expect(
      shownLengths(),
      contains(_result.length),
      reason: 'result is the default',
    );

    await tester.tap(find.text(S.cutOriginal));
    await tester.pump();
    expect(shownLengths(), contains(_source.length));
    expect(shownLengths(), isNot(contains(_result.length)));

    await tester.tap(find.text(S.cutResult));
    await tester.pump();
    expect(shownLengths(), contains(_result.length));
  });

  testWidgets(
    'a brush stroke sends its points and mode to the engine, then commits',
    (tester) async {
      final api = FakeCutApi();
      var commits = 0;
      await _pumpEditor(tester, api: api, onCommitted: () => commits++);
      await tester.tap(find.text(S.cutModeErase));
      await tester.pump();

      final canvas = find.byKey(const ValueKey('cut-canvas'));
      final box = tester.getRect(canvas);
      final start = Offset(
        box.left + box.width * 0.2,
        box.top + box.height * 0.5,
      );
      // a finger sends many small moves; one big jump is accepted without updates
      final gesture = await tester.startGesture(start);
      for (var i = 0; i < 8; i++) {
        await gesture.moveBy(Offset(box.width * 0.05, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pump();

      expect(api.strokes, isNotEmpty, reason: 'drag reaches the engine');
      final s = api.strokes.last;
      expect(s.restore, isFalse, reason: 'erase mode');
      expect(s.points.length.isEven, isTrue, reason: 'x,y pairs');
      expect(s.points.first, closeTo(0.2, 0.05));
      expect(
        s.points.length,
        greaterThan(4),
        reason: 'more than the two end points',
      );
      expect(
        s.points[s.points.length - 2],
        greaterThan(s.points[0]),
        reason: 'the stroke moved right',
      );
      expect(api.committed, isNotEmpty);
      expect(
        commits,
        greaterThan(0),
        reason: 'the page renders again after a save',
      );
    },
  );

  testWidgets('modes and sliders fit at text scale 1.3 on a 360 dp screen', (
    tester,
  ) async {
    await _pumpEditor(tester, api: FakeCutApi(hasUndo: true), textScale: 1.3);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text(S.cutModeRestore));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text(S.cutModeErase));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'zoom overlay sits inside the canvas, bottom-right, with 48 dp targets',
    (tester) async {
      for (final size in const [Size(360, 780), Size(411, 900)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CutEditor(api: FakeCutApi(), initialTolerance: 0.10),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        final canvas = tester.getRect(find.byKey(const ValueKey('cut-view')));
        for (final key in ['cut-zoom-in', 'cut-zoom-out', 'cut-zoom-reset']) {
          final b = tester.getRect(find.byKey(ValueKey(key)));
          expect(
            canvas.contains(b.center),
            isTrue,
            reason: '$key inside the canvas',
          );
          expect(
            b.width,
            greaterThanOrEqualTo(48),
            reason: '$key is a 48 dp target',
          );
          expect(
            b.height,
            greaterThanOrEqualTo(48),
            reason: '$key is a 48 dp target',
          );
          expect(
            b.right,
            lessThanOrEqualTo(canvas.right),
            reason: '$key stays in the canvas',
          );
          expect(
            b.bottom,
            lessThanOrEqualTo(canvas.bottom),
            reason: '$key stays in the canvas',
          );
        }
        final zoomIn = tester.getRect(
          find.byKey(const ValueKey('cut-zoom-in')),
        );
        expect(
          zoomIn.center.dx,
          greaterThan(canvas.center.dx),
          reason: 'right half',
        );
        expect(
          zoomIn.center.dy,
          greaterThan(canvas.center.dy),
          reason: 'bottom half',
        );
        expect(tester.takeException(), isNull);
      }
    },
  );
}
