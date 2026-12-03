// The clean app name (no "(package.id)" in the Studio) and the preview card
// without its file path line: the name, the status line, then the actions.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/workspace/studio_top_zone.dart';
import 'package:icon_formatter/workspace/workspace_controller.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

void main() {
  group('cleanAppName', () {
    test('strips a trailing " (package.id)"', () {
      expect(cleanAppName('Clock (com.example.clock)'), 'Clock');
      expect(cleanAppName('Maps (com.google.android.apps.maps)'), 'Maps');
      expect(cleanAppName('Trailing  (a.b)  '), 'Trailing');
      expect(cleanAppName('Clock (com.example.clock)_2'), 'Clock');
    });

    test('keeps names that are not a package in brackets', () {
      expect(cleanAppName('Clock'), 'Clock');
      expect(cleanAppName('Foo (bar)'), 'Foo (bar)');
      expect(cleanAppName('Notes (beta version)'), 'Notes (beta version)');
      expect(cleanAppName('Mid (com.x) name'), 'Mid (com.x) name');
      expect(cleanAppName('Notes (v1.2)'), 'Notes (v1.2)');
    });

    test('falls back to the raw text when nothing is left', () {
      expect(cleanAppName('(com.example.only)'), '(com.example.only)');
    });

    test('an imported app (no label) shows the clean name from its stem', () {
      // addPaths builds items from file stems: the name carries the package
      final it = WorkItem(
        id: 'n2',
        name: 'Clock (com.example.clock)',
        rel: 'Clock (com.example.clock).png',
      );
      expect(it.displayName, 'Clock');
    });

    test('the item shows the clean name and keeps the stored label', () {
      final it = WorkItem(
        id: 'n1',
        name: 'clock',
        rel: 'clock.png',
        label: 'Clock (com.example.clock)',
      );
      expect(it.displayName, 'Clock');
      expect(it.label, 'Clock (com.example.clock)');
    });
  });

  testWidgets('preview card: clean name, no path line, actions below', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    AppState.I.setupDone = true;
    final c = WorkspaceController(tag: 'studio-card-name');
    c.addItem(
      WorkItem(
        id: 'card1',
        name: 'clock',
        rel: 'icons/Clock (com.example.clock).png',
        bytes: _png,
        label: 'Clock (com.example.clock)',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: StudioPreviewCard(c: c),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    final name = tester.widget<Text>(
      find.byKey(const ValueKey('preview-name')),
    );
    expect(name.data, 'Clock');
    // the file path line is gone
    expect(find.byKey(const ValueKey('preview-file')), findsNothing);
    expect(find.textContaining('icons/'), findsNothing);
    expect(find.textContaining('(com.example'), findsNothing);
    // the actions are present, aligned in a horizontal row below the preview stage
    final nameRect = tester.getRect(find.byKey(const ValueKey('preview-name')));
    final zoom = tester.getCenter(find.byKey(const ValueKey('preview-zoom')));
    final save = tester.getCenter(find.byKey(const ValueKey('preview-save')));
    final more = tester.getCenter(find.byKey(const ValueKey('preview-more')));
    expect((zoom.dy - save.dy).abs(), lessThan(1));
    expect((save.dy - more.dy).abs(), lessThan(1));
    expect(zoom.dy, greaterThan(nameRect.bottom));
    expect(zoom.dx, lessThan(save.dx));
    expect(save.dx, lessThan(more.dx));
    expect(tester.takeException(), isNull);
  });
}
