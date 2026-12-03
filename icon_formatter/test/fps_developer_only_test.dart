import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';

// The FPS counter is a developer tool: a stored "on" value shows nothing
// until developer options are unlocked, and hiding them switches it off.
void main() {
  final st = AppState.I;

  tearDown(() {
    st.showFps = false;
    st.developerMode = false;
  });

  test('FPS counter stays hidden outside developer mode', () {
    st.developerMode = false;
    st.showFps = true; // a value saved by an older build
    expect(st.fpsOverlayVisible, isFalse);
  });

  test('FPS counter shows in developer mode when switched on', () {
    st.developerMode = true;
    st.showFps = true;
    expect(st.fpsOverlayVisible, isTrue);
    st.showFps = false;
    expect(st.fpsOverlayVisible, isFalse);
  });

  test('hiding developer options also switches the counter off', () {
    st.developerMode = true;
    st.showFps = true;
    st.hideDeveloperOptions();
    expect(st.developerMode, isFalse);
    expect(st.showFps, isFalse);
    expect(st.fpsOverlayVisible, isFalse);
  });
}
