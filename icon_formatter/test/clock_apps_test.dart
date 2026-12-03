import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/services/clock_apps.dart';
import 'package:icon_formatter/services/import_service.dart';
import 'package:icon_formatter/services/platform_service.dart';
import 'package:icon_formatter/widgets/import_sheet.dart';

InstalledApp _app(String label, String pkg, String act) => InstalledApp(
  label: label,
  package: pkg,
  activity: act,
  isSystem: true,
  isAdaptive: false,
  hasMonochrome: false,
);

void main() {
  group('clock apps', () {
    test('the known clock packages are clock apps, whatever their label', () {
      expect(
        isClockApp(
          package: 'com.google.android.deskclock',
          label: 'Clock',
          activity: 'x.DeskClock',
        ),
        isTrue,
      );
      expect(
        isClockApp(package: 'com.android.deskclock', label: '', activity: ''),
        isTrue,
      );
      expect(
        isClockApp(
          package: 'com.sec.android.app.clockpackage',
          label: '',
          activity: '',
        ),
        isTrue,
      );
    });

    test('an app with clock in its label or activity is a clock app', () {
      expect(
        isClockApp(
          package: 'com.nothing.clock',
          label: 'Clock',
          activity: 'com.nothing.clock.Main',
        ),
        isTrue,
      );
      expect(
        isClockApp(
          package: 'com.example.x',
          label: 'World Clock',
          activity: 'com.example.x.A',
        ),
        isTrue,
      );
    });

    test('other apps are not clock apps', () {
      expect(
        isClockApp(
          package: 'com.android.chrome',
          label: 'Chrome',
          activity: 'com.google.android.apps.chrome.Main',
        ),
        isFalse,
      );
    });

    test('clockPackApps maps the installed clock apps by package and activity, with the colours', () {
      final installed = [
        _app(
          'Clock',
          'com.google.android.deskclock',
          'com.android.deskclock.DeskClock',
        ),
        _app(
          'Chrome',
          'com.android.chrome',
          'com.google.android.apps.chrome.Main',
        ),
        _app(
          'Clock',
          'com.google.android.deskclock',
          'com.android.deskclock.DeskClock',
        ), // same key twice
        _app(
          'Clock again',
          'com.sec.android.app.clockpackage',
          '',
        ), // no launcher activity
        _app('Nothing clock', 'com.nothing.clock', 'com.nothing.clock.Main'),
      ];
      final out = clockPackApps(
        installed: installed,
        ownPackages: {},
        plate: 0x112233,
        glyph: 0xAABBCC,
      );
      expect(out.map((a) => a.package), [
        'com.google.android.deskclock',
        'com.nothing.clock',
      ]);
      expect(out.first.activity, 'com.android.deskclock.DeskClock');
      expect(out.every((a) => a.clock && a.png.isEmpty), isTrue);
      expect(out.first.clockPlate, 0x112233);
      expect(out.first.clockGlyph, 0xAABBCC);
    });

    test('an app that already has an icon in the pack keeps its own icon', () {
      final installed = [
        _app(
          'Clock',
          'com.google.android.deskclock',
          'com.android.deskclock.DeskClock',
        ),
      ];
      expect(
        clockPackApps(
          installed: installed,
          ownPackages: {'com.google.android.deskclock'},
          plate: 0,
          glyph: 0,
        ),
        isEmpty,
      );
    });

    test('the import keeps only the clock apps installed on this phone', () {
      final found = [
        'com.google.android.deskclock/com.android.deskclock.DeskClock',
        'com.nothing.clock/com.nothing.clock.Main',
      ];
      expect(ImportService.installedClock(found, null), found);
      expect(ImportService.installedClock(found, {'com.nothing.clock'}), [
        'com.nothing.clock/com.nothing.clock.Main',
      ]);
      expect(ImportService.installedClock(found, {}), isEmpty);
    });
  });

  for (final light in [true, false]) {
    for (final scale in [1.0, 1.3]) {
      testWidgets(
        'clock toggle in the import review, ${light ? 'light' : 'dark'}, text scale $scale, 360x780',
        (t) async {
          final prev = AppState.I.appearance.light;
          AppState.I.appearance.light = light;
          addTearDown(() => AppState.I.appearance.light = prev);
          await t.binding.setSurfaceSize(const Size(360, 780));
          addTearDown(() => t.binding.setSurfaceSize(null));

          final results = <ImportChoice?>[];
          await t.pumpWidget(
            MaterialApp(
              builder: (ctx, child) => MediaQuery(
                data: MediaQuery.of(ctx)
                    .copyWith(textScaler: TextScaler.linear(scale)),
                child: child!,
              ),
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () async => results.add(
                        await showImportReview(
                          ctx,
                          icons: 0,
                          calendarDays: 0,
                          calendarApps: 0,
                          clockApps: 2,
                        ),
                      ),
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
          );
          await t.tap(find.text('open'));
          await t.pumpAndSettle();

          expect(find.byKey(const ValueKey('import-clock')), findsOneWidget);
          expect(find.text(S.ux3iClockFound(2)), findsOneWidget);
          expect(find.text(S.ux3iClockSub), findsOneWidget);
          expect(t.takeException(), isNull);
          // the clock row is at least 48 dp tall; the mode control offers "Only clock"
          expect(
            t.getSize(find.byKey(const ValueKey('import-clock'))).height,
            greaterThanOrEqualTo(48),
          );
          expect(find.text(S.ux3iModeClock), findsOneWidget);
          await t.ensureVisible(find.text(S.ux3iModeClock));
          await t.tap(find.text(S.ux3iModeClock));
          await t.pumpAndSettle();
          await t.tap(find.byKey(const ValueKey('import-confirm')));
          await t.pumpAndSettle();
          expect(results.last?.mode, ImportMode.clockOnly);
          expect(results.last?.clock, isTrue);
          expect(results.last?.calendar, isFalse);
        },
      );
    }
  }

  testWidgets('no clock row when the pack has no installed clock app', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showImportReview(
                ctx,
                icons: 4,
                calendarDays: 0,
                calendarApps: 0,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('import-clock')), findsNothing);
  });
}
