// Every sheet starts below the status bar and never grows past the room under it:
// the grabber and the title stay clear of the clock, even when the content is tall.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/widgets/liquid_glass.dart';

const _size = Size(360, 780);
const _status = 40.0;

void main() {
  testWidgets('a tall sheet keeps its grabber and title below the status bar', (
    tester,
  ) async {
    tester.view.physicalSize = _size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: _size,
          viewPadding: EdgeInsets.only(top: _status),
          padding: EdgeInsets.only(top: _status),
        ),
        child: MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  onPressed: () => showAppSheet<void>(
                    context: ctx,
                    isScrollControlled: true,
                    builder: (_) => const SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('sheet-title'),
                          SizedBox(height: 3000),
                        ],
                      ),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    final title = tester.getRect(find.text('sheet-title'));
    expect(title.top, greaterThanOrEqualTo(_status));
    // the sheet's own box ends above the bottom edge and under the status bar
    final sheet = tester.getRect(
      find
          .byWidgetPredicate(
            (w) =>
                w is Material &&
                w.shape is RoundedRectangleBorder &&
                (w.shape! as RoundedRectangleBorder).borderRadius ==
                    const BorderRadius.vertical(
                      top: Radius.circular(AppRadius.xl),
                    ),
          )
          .last,
    );
    expect(sheet.top, greaterThanOrEqualTo(_status));
    expect(sheet.bottom, lessThanOrEqualTo(_size.height));
    expect(sheet.height, lessThanOrEqualTo(_size.height * 0.78 + 0.5));
    expect(tester.takeException(), isNull);
  });
}
