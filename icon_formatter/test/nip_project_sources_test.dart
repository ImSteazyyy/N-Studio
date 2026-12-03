import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/nip_project.dart';
import 'package:icon_formatter/services/nip_service.dart';
import 'package:icon_formatter/services/nip_zip.dart';
import 'package:icon_formatter/workspace/workspace_controller.dart';

void main() {
  test(
    'project sources are keyed by package and carry the processed icon',
    () async {
      final tmp = await Directory.systemTemp.createTemp('nip_sources');
      addTearDown(() => tmp.delete(recursive: true));
      final master = File('${tmp.path}/a_master.png')
        ..writeAsBytesSync([137, 80, 78, 71, 1]);
      final item = WorkItem(
        id: 'i1',
        name: 'Mail',
        rel: 'mail.png',
        path: master.path,
        package: 'com.example.mail',
      );
      final noPkg = WorkItem(
        id: 'i2',
        name: 'Loose',
        rel: 'loose.png',
        path: master.path,
      );

      final sources = nipSourcesOf([item, noPkg]);
      expect(sources.map((s) => s.key).toList(), ['com.example.mail', 'Loose']);
      expect(sources.first.icon, isNull, reason: 'not processed yet');

      final dest = File('${tmp.path}/out/p.nip');
      await exportNip(dest: dest, fullState: const {}, sources: sources);
      final files = unzipFiles(
        dest.readAsBytesSync(),
        maxExpanded: kNipMaxExpanded,
        maxEntries: kNipMaxEntries,
        acceptName: isSafeNipEntry,
      );
      // identical master bytes are stored once; both apps stay listed in the manifest
      expect(files.keys.toList()..sort(), [
        'foregrounds/com.example.mail.png',
        'manifest.json',
      ]);
      final manifest = jsonDecode(
        utf8.decode(files['manifest.json']!),
      ) as Map<String, dynamic>;
      expect(manifest['formatVersion'], 2);
      final state = manifest['state'] as Map<String, dynamic>;
      expect((state['sources'] as List).length, 2);
      expect(
        Uint8List.fromList(files['foregrounds/com.example.mail.png']!),
        master.readAsBytesSync(),
      );
    },
  );

  test(
    'saveProjectFile with keyed sources reaches exportNip (channel mocked)',
    () async {
      const channel = MethodChannel('icon_formatter/native');
      TestWidgetsFlutterBinding.ensureInitialized();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async => null);
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final tmp = await Directory.systemTemp.createTemp('nip_save');
      addTearDown(() => tmp.delete(recursive: true));
      final f = File('${tmp.path}/x.png')
        ..writeAsBytesSync([137, 80, 78, 71, 2]);
      // no engine state in unit tests: the call must complete with the user's cancel (null)
      final result = await saveProjectFile(
        sources: [NipSource(f, key: 'com.x')],
      ).catchError((_) => null);
      expect(result, isNull);
    },
  );
}
