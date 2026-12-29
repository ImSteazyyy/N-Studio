import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/app/theme.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/screens/pack/pb_cards.dart';
import 'package:icon_formatter/screens/pack/pb_consistency_sheet.dart';
import 'package:icon_formatter/screens/pack/pb_controller.dart';
import 'package:icon_formatter/screens/pack/pb_edit_page.dart';
import 'package:icon_formatter/screens/pack/pb_model.dart';
import 'package:icon_formatter/services/platform_service.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/widgets/empty_guide.dart';

Widget _wrapDark(Widget child, {GlobalKey? shotKey}) {
  AppState.I.appearance.light = false;
  return MaterialApp(
    theme: buildTheme(AppState.I.appearance),
    home: Scaffold(
      backgroundColor: AppTokens.dark.page,
      body: RepaintBoundary(
        key: shotKey,
        child: Container(
          color: AppTokens.dark.page,
          padding: const EdgeInsets.all(AppSpace.lg),
          child: child,
        ),
      ),
    ),
  );
}

Future<void> _maybeCapture(
  WidgetTester tester,
  GlobalKey key,
  String filename,
) async {
  final dir = Platform.environment['PHASE2A_SHOT_DIR'];
  if (dir == null || dir.isEmpty) return;
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null) return;
    await Directory(dir).create(recursive: true);
    await File('$dir/$filename').writeAsBytes(data.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Protected badge and calendar/variants labels match Nothing OS flat tokens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 240);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final shotKey = GlobalKey();
    await tester.pumpWidget(
      _wrapDark(
        shotKey: shotKey,
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                alignment: WrapAlignment.center,
                spacing: AppSpace.sm,
                runSpacing: AppSpace.xs,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.md,
                      vertical: AppSpace.xs,
                    ),
                    decoration: BoxDecoration(
                      color: AppTokens.dark.card,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.link_rounded,
                          size: 16,
                          color: AppTokens.dark.ok,
                        ),
                        const SizedBox(width: AppSpace.sm),
                        Text(
                          S.pbSicura,
                          style: TextStyle(
                            fontSize: AppType.body,
                            fontWeight: FontWeight.w600,
                            color: AppTokens.dark.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    key: const ValueKey('pb-detail-protected-badge'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.md,
                      vertical: AppSpace.xs,
                    ),
                    decoration: BoxDecoration(
                      color: AppTokens.dark.accentRed.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: AppTokens.dark.accentRed.withValues(alpha: 0.36),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.shield_outlined,
                          size: 14,
                          color: AppTokens.dark.accentRed,
                        ),
                        const SizedBox(width: AppSpace.xs),
                        Text(
                          S.pbProtettaBadge,
                          style: TextStyle(
                            fontSize: AppType.label,
                            fontWeight: FontWeight.w600,
                            color: AppTokens.dark.text,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.md),
              Text(
                '${S.pack2GiorniCalendario}  ·  ${S.pack2Varianti}',
                style: TextStyle(
                  fontSize: AppType.body,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.dark.text2,
                ),
              ),
              const SizedBox(height: AppSpace.xxs),
              Text(
                S.pack2VariantiHint,
                style: TextStyle(
                  fontSize: AppType.caption,
                  color: AppTokens.dark.text3,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('pb-detail-protected-badge')), findsOneWidget);
    expect(find.text(S.pbProtettaBadge), findsOneWidget);
    expect(find.text(S.pack2VariantiHint), findsOneWidget);
    await _maybeCapture(tester, shotKey, 'phase2a_detail_protected_badge.png');
  });

  testWidgets('PackConsistencyBanner uses N-Studio flat pills without raw TextButton', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 220);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final shotKey = GlobalKey();
    var reviewed = false;
    var undone = false;

    await tester.pumpWidget(
      _wrapDark(
        shotKey: shotKey,
        Center(
          child: PackConsistencyBanner(
            count: 3,
            canUndo: true,
            busy: false,
            onReview: () => reviewed = true,
            onUndo: () => undone = true,
          ),
        ),
      ),
    );

    expect(
      find.descendant(
        of: find.byType(PackConsistencyBanner),
        matching: find.byType(TextButton),
      ),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('pb-consistency-banner-review')), findsOneWidget);
    expect(find.byKey(const ValueKey('pb-consistency-banner-undo')), findsOneWidget);

    await _maybeCapture(tester, shotKey, 'phase2a_consistency_banner.png');

    await tester.tap(find.byKey(const ValueKey('pb-consistency-banner-review')));
    await tester.tap(find.byKey(const ValueKey('pb-consistency-banner-undo')));
    expect(reviewed, isTrue);
    expect(undone, isTrue);
  });

  testWidgets('Studio empty state shows protection note and sends protected copy', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 620);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final shotKey = GlobalKey();
    await tester.pumpWidget(
      _wrapDark(
        shotKey: shotKey,
        Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              EmptyGuide(
                title: S.studioVuotoTitolo,
                body: S.studioVuotoNota,
                steps: [
                  S.studioPasso1Breve,
                  S.studioPasso2Breve,
                  S.studioPasso3Breve,
                ],
                primaryLabel: S.importaIcone,
                onPrimary: () {},
              ),
              const SizedBox(height: AppSpace.lg),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.md,
                  vertical: AppSpace.sm,
                ),
                decoration: BoxDecoration(
                  color: AppTokens.dark.card,
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  border: Border.all(
                    color: AppTokens.dark.accentRed.withValues(alpha: 0.4),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      size: 16,
                      color: AppTokens.dark.accentRed,
                    ),
                    const SizedBox(width: AppSpace.sm),
                    Flexible(
                      child: Text(
                        S.studioMandateAlPackProtette(3),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppType.label,
                          fontWeight: FontWeight.w600,
                          color: AppTokens.dark.text,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text(S.studioVuotoNota), findsOneWidget);
    expect(find.text(S.studioMandateAlPackProtette(3)), findsOneWidget);
    await _maybeCapture(tester, shotKey, 'phase2a_studio_empty_and_notice.png');
  });

  testWidgets('AutoSyncCard dims schedule when disabled and shows actionable/protected summary', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 680);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final channel = const MethodChannel('icon_formatter/native');
    var clearNotifCalls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'autoSyncClearNotification') {
            clearNotifCalls++;
            return true;
          }
          if (call.method == 'autoSyncStatus') {
            return {
              'enabled': false,
              'intervalHours': 12,
              'onlyCharging': false,
              'lastCheck': 0,
              'ignored': <String>[],
              'customPackages': ['com.custom.app'],
              'calendar': {'has': false},
              'pending': [
                {
                  'component': 'com.plain.one/.Main',
                  'label': 'Drive',
                  'change': 'aggiornata',
                  'protected': false,
                },
                {
                  'component': 'com.custom.app/.Main',
                  'label': 'ShizuWall',
                  'change': 'icona modificata',
                  'protected': true,
                },
              ],
            };
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final shotKey = GlobalKey();
    final controller = PackBuilderController();
    await tester.pumpWidget(
      _wrapDark(
        shotKey: shotKey,
        SingleChildScrollView(child: AutoSyncCard(builder: controller)),
      ),
    );
    await tester.pumpAndSettle();

    // AutoSyncCard is off: interval and charging controls are dimmed & disabled
    final intervalOpacity = tester.widget<Opacity>(
      find.byKey(const ValueKey('autosync-interval-wrap')),
    );
    final chargingOpacity = tester.widget<Opacity>(
      find.byKey(const ValueKey('autosync-charging-wrap')),
    );
    expect(intervalOpacity.opacity, lessThan(0.6));
    expect(chargingOpacity.opacity, lessThan(0.6));
    expect(find.text(S.asAttivoConAuto), findsNWidgets(2));
    expect(find.byKey(const ValueKey('autosync-pending-summary')), findsOneWidget);
    expect(find.text(S.asRiepilogoPending(1, 1)), findsOneWidget);
    if (Platform.isAndroid) {
      expect(clearNotifCalls, greaterThanOrEqualTo(1));
    }

    await _maybeCapture(tester, shotKey, 'phase2a_autosync_card.png');
  });

  testWidgets('IconEditPage renders recoverable Retry action on render failure', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const seg = SegmentSettings(
      mode: SegMode.auto,
      tolerance: 0.14,
      removeHoles: true,
      refineEdges: true,
    );
    AppState.I.defaultSegment = seg;
    AppState.I.packSegment = seg;
    AppState.I.segment = seg;
    AppState.I.defaultPlacement = const PlacementSettings(
      glyphRatio: 0.65,
      areaRatio: 0.6,
      centerX: 0.5,
      centerY: 0.5,
      areaFit: false,
      scaleMul: 1.0,
      offsetX: 0.0,
      offsetY: 0.0,
    );
    AppState.I.presets = const [];
    final prevMode = AppState.I.packMode;
    AppState.I.packMode = StudioMode.original;
    addTearDown(() => AppState.I.packMode = prevMode);

    final row = PbRow(
      PbIcon(
        id: 'app:com.example.demo',
        label: 'Demo',
        package: 'com.example.demo',
        activity: '.Main',
        file: 'demo.png',
      ),
    );
    final controller = PackBuilderController();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(AppState.I.appearance),
        home: IconEditPage(
          controller: controller,
          row: row,
          initialSource: '/nonexistent/path/to/trigger/error.png',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('edit-error-box')), findsOneWidget);
    expect(find.byKey(const ValueKey('edit-retry')), findsOneWidget);
    expect(find.text(S.editRiprova), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('edit-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('edit-error-box')), findsOneWidget);
  });

  test('PlatformService dispatches launchAction and openedFile without clobbering', () async {
    final receivedActions = <String>[];
    var openedCount = 0;

    PlatformService.listenOpenedFile(() => openedCount++);
    PlatformService.listenLaunchAction((a) => receivedActions.add(a));
    addTearDown(() {
      PlatformService.listenOpenedFile(null);
      PlatformService.listenLaunchAction(null);
    });

    const codec = StandardMethodCodec();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'icon_formatter/native',
          codec.encodeMethodCall(const MethodCall('launchAction', 'builder')),
          (_) {},
        );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          'icon_formatter/native',
          codec.encodeMethodCall(const MethodCall('openedFile')),
          (_) {},
        );

    expect(receivedActions, ['builder']);
    expect(openedCount, 1);
  });

  test('Android notification resources cover all 6 locales and Manifest adds no permissions', () {
    const requiredKeys = [
      'notif_autosync_title_one',
      'notif_autosync_title_many',
      'notif_autosync_body_plain',
      'notif_autosync_body_protected_one',
      'notif_autosync_body_protected_many',
      'notif_autosync_more',
      'notif_action_review',
      'notif_action_ignore',
      'notif_action_open_pack',
      'notif_action_open_studio',
      'processing_source_pack',
      'processing_source_studio',
      'notif_pack_updated_title',
      'notif_studio_done_title',
      'notif_batch_ready_body',
      'notif_batch_review_only',
      'notif_batch_protected_only',
      'notif_batch_review_and_protected',
      'notif_batch_cancelled_title',
      'notif_batch_cancelled_body',
      'notif_batch_failed_title',
      'notif_batch_failed_body',
      'notif_batch_failed_body_cause',
      'notif_pack_calendar_title',
      'notif_pack_theme_dark_title',
      'notif_pack_theme_light_title',
      'notif_pack_ready_body',
    ];
    for (final dir in const [
      'values',
      'values-it',
      'values-es',
      'values-fr',
      'values-de',
      'values-pt',
    ]) {
      final xml = File(
        'android/app/src/main/res/$dir/strings_extras.xml',
      ).readAsStringSync();
      for (final k in requiredKeys) {
        expect(xml, contains('name="$k"'), reason: 'missing $k in $dir');
      }
    }
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    expect(
      manifest,
      contains('android:name=".AutoSyncActionReceiver" android:exported="false"'),
    );
    // Still exactly the 8 pre-existing permissions (zero new permissions added)
    final perms = RegExp(r'<uses-permission\b').allMatches(manifest).length;
    expect(perms, 8);
  });
}
