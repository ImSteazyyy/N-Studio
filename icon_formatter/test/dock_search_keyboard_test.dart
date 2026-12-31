import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/screens/pack/pb_screen.dart';
import 'package:icon_formatter/widgets/secondary_dock.dart';

void main() {
  testWidgets('dock search TextField keeps focus when keyboard opens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 860);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.reset();
      SecondaryDockSlot.hosted = false;
      SecondaryDockSlot.content.value = null;
    });

    SecondaryDockSlot.hosted = true;
    AppState.I.setupDone = true;

    Widget buildHost(double kbBottom) => MaterialApp(
      theme: buildTheme(Appearance()..light = false),
      home: MediaQuery(
        data: MediaQueryData(
          size: const Size(412, 860),
          viewInsets: EdgeInsets.only(bottom: kbBottom),
        ),
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          body: Stack(
            children: [
              const Positioned.fill(child: PackBuilderScreen()),
              if (kbBottom == 0)
                Positioned(
                  left: 16,
                  right: 16,
                  bottom: 84,
                  child: ValueListenableBuilder<Widget?>(
                    valueListenable: SecondaryDockSlot.content,
                    builder: (_, w, _) => w ?? const SizedBox.shrink(),
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    await tester.pumpWidget(buildHost(0));
    await tester.pumpAndSettle();

    // Open dock search pill (hosted in SecondaryDockSlot while kb == 0)
    await tester.tap(find.byKey(const ValueKey('pb-dock-search-pill')));
    await tester.pumpAndSettle();

    final fieldFinder = find.byType(TextField);
    expect(fieldFinder, findsOneWidget);
    final fieldStateBefore = tester.state(fieldFinder);

    // Keyboard rises (viewInsets.bottom > 0): TextField must NOT be reparented/disposed.
    await tester.pumpWidget(buildHost(280));
    await tester.pumpAndSettle();

    expect(fieldFinder, findsOneWidget);
    final fieldStateAfter = tester.state(fieldFinder);
    expect(identical(fieldStateBefore, fieldStateAfter), isTrue);

    await tester.enterText(fieldFinder, 'maps');
    await tester.pump();
    expect(find.text('maps'), findsOneWidget);
  });
}
