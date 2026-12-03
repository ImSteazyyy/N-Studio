import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/workspace/studio_store.dart';
import 'package:icon_formatter/workspace/workspace_controller.dart';

void main() {
  late Directory root;
  late String studioFile;

  setUp(() {
    root = Directory.systemTemp.createTempSync('studio_restore_test');
    studioFile = '${root.path}/studio.json';
  });
  tearDown(() => root.deleteSync(recursive: true));

  WorkspaceController fresh() =>
      WorkspaceController(tag: 'test', mode: StudioMode.translucent);

  test('cold start with no studio.json leaves Studio empty', () async {
    // a populated pack is not read by the Studio: only studio.json is restored
    File('${root.path}/pack.db').writeAsBytesSync([0]);
    final c = fresh();
    final n = await StudioStore(studioFile).restore(c);

    expect(n, 0);
    expect(c.items, isEmpty);
  });

  test('an empty studio.json leaves Studio empty', () async {
    File(studioFile).writeAsStringSync(jsonEncode({'v': 1, 'items': []}));
    final c = fresh();
    expect(await StudioStore(studioFile).restore(c), 0);
    expect(c.items, isEmpty);
  });

  test('items the user added are restored from studio.json', () async {
    final src = File('${root.path}/icon.png')..writeAsBytesSync([137, 80]);
    File(studioFile).writeAsStringSync(
      jsonEncode({
        'v': 1,
        'selected': 'a1',
        'items': [
          {
            'id': 'a1',
            'name': 'icon',
            'rel': 'icon.png',
            'path': src.path,
            'package': 'com.example.app',
          },
          // a source that is gone is dropped, not imported from elsewhere
          {'id': 'a2', 'name': 'gone', 'rel': 'gone.png', 'path': '${root.path}/gone.png'},
        ],
      }),
    );
    final store = StudioStore(studioFile);
    final c = fresh();

    expect(await store.restore(c), 1);
    expect(store.dropped, 1);
    expect(c.items.single.id, 'a1');
    expect(c.items.single.package, 'com.example.app');
  });
}
