import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/widgets/hand_edit_note.dart';

void main() {
  testWidgets('hand edit note names the edit and calls back to automatic', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: HandEditNote(onRestore: () => taps++)),
      ),
    );
    expect(find.text(S.pbModificaManuale), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('hand-edit-restore')));
    expect(taps, 1);
  });
}
