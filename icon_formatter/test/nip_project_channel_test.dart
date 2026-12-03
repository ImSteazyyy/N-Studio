import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/services/nip_project.dart';
import 'package:icon_formatter/services/nip_service.dart';

/// Channel of MainActivity.kt (icon_formatter/native).
const _channel = MethodChannel('icon_formatter/native');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory tmp;
  late List<MethodCall> calls;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('nip_channel_test');
    calls = [];
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_channel, null);
    tmp.deleteSync(recursive: true);
  });

  test('the save dialog gets the .nip name and no sniffed zip type', () async {
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls.add(call);
      return 'content://saf/document/42';
    });
    final file = File('${tmp.path}/project.$kNipExtension')
      ..writeAsBytesSync([0x50, 0x4b, 3, 4]);

    final uri = await createProjectDocument(file);

    expect(uri, 'content://saf/document/42');
    expect(calls.single.method, 'createDocument');
    final args = calls.single.arguments as Map;
    expect(args['name'], 'project.nip');
    expect((args['name'] as String).endsWith('.$kNipExtension'), isTrue);
    expect(args['mime'], 'application/octet-stream');
    expect(args['bytes'], [0x50, 0x4b, 3, 4]);
  });

  test('a cancelled save dialog gives null', () async {
    messenger.setMockMethodCallHandler(_channel, (call) async => null);
    final file = File('${tmp.path}/project.$kNipExtension')
      ..writeAsBytesSync([1]);
    expect(await createProjectDocument(file), isNull);
  });

  test('a failed write is reported as an io error', () async {
    messenger.setMockMethodCallHandler(_channel, (call) async {
      throw PlatformException(code: 'io', message: 'could not write the file');
    });
    final file = File('${tmp.path}/project.$kNipExtension')
      ..writeAsBytesSync([1]);
    expect(
      createProjectDocument(file),
      throwsA(isA<NipException>().having((e) => e.code, 'code', NipError.io)),
    );
  });

  test('a file arriving while the app runs calls the listener', () async {
    var opened = 0;
    listenOpenedProject(() => opened++);
    final codec = const StandardMethodCodec();
    await messenger.handlePlatformMessage(
      _channel.name,
      codec.encodeMethodCall(const MethodCall('openedFile')),
      (_) {},
    );
    expect(opened, 1);
    messenger.setMockMethodCallHandler(_channel, null);
  });
}
