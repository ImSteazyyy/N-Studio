import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_edit_page.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:path/path.dart' as p;

final Uint8List _kTinyPng = Uint8List.fromList([
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
  0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99, 0x3D, 0x1D, 0x00, 0x00,
  0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('unified_editor_test_');
    AppState.I.setupDone = true;
    AppState.I.appearance.style = UiStyle.nothing;
    AppState.I.appearance.themeChoice = ThemeChoice.dark;
  });

  tearDown(() {
    try {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  testWidgets(
    'unified editor starts from user icon, shows matched via, protects manual, keeps Auto click-only, and returns per-icon scale',
    (tester) async {
      tester.view.physicalSize = const Size(824, 1720);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final userOrig = File(p.join(tmp.path, 'user_orig.png'))
        ..writeAsBytesSync(_kTinyPng);
      final packBase = File(p.join(tmp.path, 'pack_base.png'))
        ..writeAsBytesSync(_kTinyPng);

      final c = PackBuilderController.I;
      final row = PbRow(
        PbIcon(
          id: 'app:com.example.demo',
          label: 'Demo App',
          package: 'com.example.demo',
          path: userOrig.path,
          bytes: _kTinyPng,
        ),
      )
        ..reason = 'package · somiglianza 96%'
        ..generatedId = 'gen:demo'
        ..manual = true
        ..customLocked = true;
      c.generated.removeWhere((g) => g.id == 'gen:demo');
      c.generated.add(
        PbIcon(
          id: 'gen:demo',
          label: 'Demo App',
          package: 'com.example.demo',
          path: packBase.path,
          bytes: _kTinyPng,
        ),
      );

      final renderedSources = <String>[];
      final renderedScales = <double?>[];
      var autoClicked = 0;
      IconEditResult? confirmed;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const ValueKey('open-editor'),
                  onPressed: () async {
                    confirmed = await Navigator.of(ctx).push<IconEditResult>(
                      MaterialPageRoute(
                        builder: (_) => IconEditPage(
                          controller: c,
                          row: row,
                          detectTransparentOverride: (_) async => false,
                          renderOverride: (
                            source,
                            t, {
                            toleranceOverride,
                            glyphScaleOverride,
                            dark,
                          }) async {
                            renderedSources.add(source);
                            renderedScales.add(glyphScaleOverride);
                            return _kTinyPng;
                          },
                          onAutoCounterparts: (_) async => autoClicked++,
                          onChoosePackIcon: () async => null,
                          onReuseForOthers: () async {},
                          onRename: () async {},
                          onToggleExclude: () async {},
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open-editor')));
      await tester.pumpAndSettle();

      // Starts from user's original icon, NOT pack base.
      expect(renderedSources, isNotEmpty);
      expect(renderedSources.first, userOrig.path);

      // Editor 2 hero preview and mode grid visible; metadata hidden inside More.
      expect(find.byKey(const ValueKey('edit-hero-preview')), findsOneWidget);
      expect(find.textContaining(S.editMatchedVia), findsNothing);
      expect(find.byKey(const ValueKey('edit-protected-badge')), findsNothing);
      // No separate Advanced fold inside TreatmentPicker; 4 modes visible in 2x2 grid.
      expect(find.byKey(const ValueKey('edit-more')), findsNothing);
      expect(find.byKey(const ValueKey('treatment-auto')), findsOneWidget);
      expect(find.byKey(const ValueKey('treatment-asIs')), findsOneWidget);
      expect(find.byKey(const ValueKey('treatment-placeOnly')), findsOneWidget);
      expect(find.byKey(const ValueKey('treatment-fullBleed')), findsOneWidget);

      // Per-icon scale slider present and Auto has NOT run on open.
      expect(find.byKey(const ValueKey('edit-glyph-scale')), findsOneWidget);
      expect(autoClicked, 0);

      // Expand unified extra tools section.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('edit-tools-more')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('edit-tools-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edit-tools-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('menu-${S.pbEditAltre}')));
      await tester.pumpAndSettle();

      // Metadata revealed inside More; Manual protected badge is NEVER shown visually.
      expect(find.byKey(const ValueKey('edit-details-card')), findsOneWidget);
      expect(find.textContaining(S.editMatchedVia), findsOneWidget);
      expect(find.textContaining('package · somiglianza 96%'), findsOneWidget);
      expect(find.byKey(const ValueKey('edit-protected-badge')), findsNothing);
      expect(row.customLocked, isTrue);

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('edit-auto-counterparts-btn')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const ValueKey('edit-manual-cut')), findsOneWidget);
      expect(find.byKey(const ValueKey('edit-save-png')), findsOneWidget);
      expect(find.byKey(const ValueKey('edit-choose-pack-icon')), findsOneWidget);
      expect(find.byKey(const ValueKey('edit-reuse-others')), findsOneWidget);
      expect(find.byKey(const ValueKey('edit-toggle-exclude')), findsOneWidget);
      expect(find.byKey(const ValueKey('edit-rename')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('edit-auto-counterparts-card')),
        findsOneWidget,
      );

      // Auto runs strictly on explicit click.
      await tester.ensureVisible(
        find.byKey(const ValueKey('edit-auto-counterparts-btn')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('edit-auto-counterparts-btn')),
      );
      await tester.pumpAndSettle();
      expect(autoClicked, 1);

      // Verify return object type is IconEditResult via Navigator pop.
      await tester.tap(find.byKey(const ValueKey('edit-confirm')));
      await tester.pumpAndSettle();
      expect(confirmed, isNotNull);
      expect(confirmed!.png, _kTinyPng);
      expect(confirmed!.glyphScale, isNull);
    },
  );

  testWidgets(
    'selecting a pack icon replaces custom icon, updates hero/Confirm, and Undo snapshot restores previous custom',
    (tester) async {
      tester.view.physicalSize = const Size(824, 1720);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);

      final blackAuth = File(p.join(tmp.path, 'auth_black.png'))
        ..writeAsBytesSync(_kTinyPng);
      final whiteOracle = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
        0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
        0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
        0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0xF8, 0xFF, 0xFF, 0xFF,
        0x7F, 0x00, 0x09, 0xFB, 0x03, 0xFD, 0x9E, 0xA6, 0x5A, 0x1B, 0x00, 0x00,
        0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
      ]);
      final oracleFile = File(p.join(tmp.path, 'oracle_white.png'))
        ..writeAsBytesSync(whiteOracle);

      final c = PackBuilderController.I;
      final row = PbRow(
        PbIcon(
          id: 'app:com.oracle.auth',
          label: 'Authenticator',
          package: 'com.oracle.auth',
          path: blackAuth.path,
          bytes: _kTinyPng,
        ),
      )
        ..generatedId = 'custom:app:com.oracle.auth'
        ..manual = true
        ..customLocked = true;
      c.custom[row.original.key] = {
        'path': blackAuth.path,
        'src': blackAuth.path,
        'treatment': EditTreatment.auto.name,
      };
      final undoSnap = c.captureEditUndo(row);
      final oracleIcon = PbIcon(
        id: 'gen:oracle_white',
        label: 'Oracle',
        package: 'com.oracle.auth',
        path: oracleFile.path,
        bytes: whiteOracle,
      );

      final renderedSources = <String>[];
      IconEditResult? confirmed;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: Center(
                child: ElevatedButton(
                  key: const ValueKey('open-auth-editor'),
                  onPressed: () async {
                    confirmed = await Navigator.of(ctx).push<IconEditResult>(
                      MaterialPageRoute(
                        builder: (_) => IconEditPage(
                          controller: c,
                          row: row,
                          detectTransparentOverride: (_) async => false,
                          renderOverride: (
                            source,
                            t, {
                            toleranceOverride,
                            glyphScaleOverride,
                            dark,
                          }) async {
                            renderedSources.add(source);
                            return source.contains('packpick_')
                                ? whiteOracle
                                : _kTinyPng;
                          },
                          onChoosePackIcon: () async {
                            c.assign(row, oracleIcon);
                            return oracleIcon;
                          },
                        ),
                      ),
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('open-auth-editor')));
      await tester.pumpAndSettle();

      // Opens with existing custom source.
      expect(renderedSources.first, blackAuth.path);

      // Expand More and choose white Oracle from pack.
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('edit-tools-more')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.byKey(const ValueKey('edit-tools-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edit-tools-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('menu-${S.pbEditAltre}')));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('edit-choose-pack-icon')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('edit-choose-pack-icon')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edit-choose-pack-icon')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();

      // Stale custom entry was cleared and render switched to the newly picked Oracle icon.
      expect(c.custom.containsKey(row.original.key), isFalse);
      expect(row.generatedId, oracleIcon.id);
      expect(renderedSources.any((s) => s.contains('packpick_')), isTrue);

      // Confirm returns white Oracle bytes, never the stale black icon.
      await tester.tap(find.byKey(const ValueKey('edit-confirm')));
      await tester.pumpAndSettle();
      expect(confirmed, isNotNull);
      expect(confirmed!.png, whiteOracle);

      // Undo snapshot restores the previous custom entry cleanly.
      await tester.runAsync(() => c.undoEditSnapshot(row, undoSnap));
      expect(c.custom.containsKey(row.original.key), isTrue);
      expect(c.custom[row.original.key]!['path'], blackAuth.path);
    },
  );
}
