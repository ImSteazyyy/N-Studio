// The Studio list is saved and restored: a round trip, a restart with a source
// that is gone, and a damaged file that is kept aside.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/screens/studio_screen.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/src/rust/api/engine.dart'
    show ItemResult, LucentStrategy, SegMode, SegmentSettings;
import 'package:icon_formatter/workspace/studio_store.dart';
import 'package:icon_formatter/workspace/workspace_controller.dart';

void main() {
  late Directory dir;
  late String src;
  late String file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('studio_store_test');
    src = '${dir.path}/app.png';
    File(src).writeAsBytesSync([1, 2, 3]);
    file = '${dir.path}/studio.json';
  });

  tearDown(() => dir.deleteSync(recursive: true));

  WorkItem item(String id, String path) => WorkItem(
    id: id,
    name: 'app_$id',
    rel: 'app.png',
    path: path,
    package: 'com.example.$id',
    label: 'App $id',
  );

  test('save and restore keep the items and their overrides', () async {
    final a = WorkspaceController(tag: 'a');
    final it = item('i1', src)
      ..excluded = true
      ..alphaForeground = true
      ..calendarDay = 7
      ..strategyOverride = LucentStrategy.plateColor
      ..segOverride = const SegmentSettings(
        mode: SegMode.keepAlpha,
        tolerance: 0.25,
        removeHoles: false,
        refineEdges: true,
      );
    a.addItem(it);
    a.addItem(item('i2', src));
    a.selectedId = 'i2';
    final store = StudioStore(file);
    await store.save(a);

    final b = WorkspaceController(tag: 'b');
    expect(await StudioStore(file).restore(b), 2);
    expect(b.items.map((i) => i.id), ['i1', 'i2']);
    expect(b.selectedId, 'i2');
    final back = b.items.first;
    expect(back.name, 'app_i1');
    expect(back.package, 'com.example.i1');
    expect(back.label, 'App i1');
    expect(back.excluded, isTrue);
    expect(back.alphaForeground, isTrue);
    expect(back.calendarDay, 7);
    expect(back.strategyOverride, LucentStrategy.plateColor);
    expect(back.segOverride?.mode, SegMode.keepAlpha);
    expect(back.segOverride?.tolerance, 0.25);
    expect(File('$file.tmp').existsSync(), isFalse);
  });

  test(
    'a restart with a missing source drops that item and counts it',
    () async {
      final a = WorkspaceController(tag: 'a');
      a.addItem(item('i1', src));
      final gone = '${dir.path}/gone.png';
      File(gone).writeAsBytesSync([9]);
      a.addItem(item('i2', gone));
      await StudioStore(file).save(a);
      File(gone).deleteSync();

      final b = WorkspaceController(tag: 'b');
      final store = StudioStore(file);
      expect(await store.restore(b), 1);
      expect(store.dropped, 1);
      expect(b.items.map((i) => i.id), ['i1']);
    },
  );

  test('a finished output that still exists comes back as a result', () async {
    final out = '${dir.path}/out.png';
    File(out).writeAsBytesSync([7]);
    final a = WorkspaceController(tag: 'a');
    a.addItem(item('i1', src));
    a.items.first.result = ItemResult(
      id: 'i1',
      name: 'app_i1',
      ok: true,
      output: out,
      ambiguous: false,
      confidence: 1,
      method: 'test',
      notes: const [],
    );
    await StudioStore(file).save(a);
    final b = WorkspaceController(tag: 'b');
    await StudioStore(file).restore(b);
    expect(b.items.first.outputPath, out);
  });

  test('a damaged file is set aside and nothing is restored', () async {
    File(file).writeAsStringSync('{not json');
    final b = WorkspaceController(tag: 'b');
    expect(await StudioStore(file).restore(b), 0);
    expect(b.items, isEmpty);
    expect(File('$file.bad').existsSync(), isTrue);
  });

  testWidgets('a language or theme change keeps the Studio list', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppState.I.setupDone = true;
    AppState.I.appearance.style = UiStyle.nothing;
    final c = StudioScreen.controller;
    c.clear();
    addTearDown(c.clear);

    Widget app(String key, ThemeData theme) => MaterialApp(
      key: ValueKey(key),
      theme: theme,
      home: StudioScreen(onOpenBases: () {}),
    );

    await tester.pumpWidget(app('it', buildTheme(AppState.I.appearance)));
    await tester.pump(const Duration(milliseconds: 300));
    c.adopt([WorkItem(id: 'keep', name: 'keep', rel: 'keep.png')]);
    await tester.pump();
    expect(c.items, hasLength(1));

    // a new language rebuilds the whole app (a new State for the screen)
    await tester.pumpWidget(app('de', ThemeData.dark()));
    await tester.pump(const Duration(milliseconds: 300));
    expect(c.items.map((i) => i.id), ['keep']);
    expect(tester.takeException(), isNull);
  });
}
