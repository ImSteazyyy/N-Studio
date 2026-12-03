import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/services/haptics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final calls = <String?>[];

  setUp(() {
    calls.clear();
    Haptics.enabled = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') calls.add(call.arguments as String?);
        return null;
      },
    );
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null);
    Haptics.enabled = true;
  });

  test('each helper sends its own feedback type', () async {
    await Haptics.selection();
    await Haptics.light();
    await Haptics.success();
    await Haptics.error();
    expect(calls, [
      'HapticFeedbackType.selectionClick',
      'HapticFeedbackType.lightImpact',
      'HapticFeedbackType.mediumImpact',
      'HapticFeedbackType.heavyImpact',
    ]);
  });

  test('turned off, no call reaches the platform', () async {
    Haptics.enabled = false;
    await Haptics.selection();
    await Haptics.light();
    await Haptics.success();
    await Haptics.error();
    expect(calls, isEmpty);
  });

  test('a failing channel does not throw', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => throw PlatformException(code: 'no-haptics'),
    );
    await expectLater(Haptics.selection(), completes);
  });

  test('the setting is off while power saving is on', () {
    final a = Appearance();
    expect(a.hapticsOn, isTrue);
    a.haptics = false;
    expect(a.hapticsOn, isFalse);
    a.haptics = true;
    a.powerSaving = true;
    expect(a.hapticsOn, isFalse);
  });

  test('the setting survives a JSON round trip and defaults to on', () {
    final a = Appearance()..haptics = false;
    final b = Appearance()..load(a.toJson());
    expect(b.haptics, isFalse);
    expect(Appearance().haptics, isTrue);
    expect(Appearance().toJson()['haptics'], isTrue);
  });
}
