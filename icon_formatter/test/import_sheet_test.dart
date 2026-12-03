import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/services/import_service.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/widgets/import_sheet.dart';
import 'package:icon_formatter/widgets/menu_sheet.dart';

CalendarIconInfo _day(String pkg, int day) => CalendarIconInfo(
  component: '$pkg/main',
  package: pkg,
  activity: 'main',
  prefix: 'cal',
  day: day,
  path: '/tmp/$pkg-$day.png',
);

Widget _host(double scale, Brightness b, Widget Function(BuildContext) open) =>
    MaterialApp(
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
      themeMode: b == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Builder(
        builder: (ctx) => Scaffold(body: Center(child: open(ctx))),
      ),
    );

/// The four rows Studio shows (three without a clipboard), in the same order.
List<ImportEntry<String>> _rows({required bool clipboard}) => [
  ImportEntry(
    value: 'files',
    icon: Icons.image_outlined,
    title: S.importFiles,
    subtitle: S.importFilesSub,
  ),
  ImportEntry(
    value: 'folder',
    icon: Icons.folder_open_outlined,
    title: S.importaCartella,
    subtitle: S.importaCartellaSub,
  ),
  ImportEntry(
    value: 'apps',
    icon: Icons.apps_rounded,
    title: S.usaAppDelTelefono,
    subtitle: S.usaAppDelTelefonoSub,
  ),
  if (clipboard)
    ImportEntry(
      value: 'paste',
      icon: Icons.content_paste_rounded,
      title: S.studioIncollaAppunti,
      subtitle: S.studioIncollaAppuntiSub,
    ),
];

/// A phone-sized view (360x780) for the widget tests below.
void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(360, 780);
  t.view.devicePixelRatio = 1.0;
  addTearDown(() {
    t.view.resetPhysicalSize();
    t.view.resetDevicePixelRatio();
  });
}

/// Opens a review for a pack or a plain set of images and records the answer.
Future<void> _openReview(
  WidgetTester t, {
  required double scale,
  required Brightness b,
  required List<ImportChoice?> results,
  required int icons,
  int calendarDays = 0,
  int calendarApps = 0,
  int clockApps = 0,
  bool placeOnlyOffered = true,
}) async {
  _phone(t);
  await t.pumpWidget(
    _host(scale, b, (ctx) {
      return ElevatedButton(
        onPressed: () async => results.add(
          await showImportReview(
            ctx,
            icons: icons,
            calendarDays: calendarDays,
            calendarApps: calendarApps,
            clockApps: clockApps,
            placeOnlyOffered: placeOnlyOffered,
          ),
        ),
        child: const Text('open'),
      );
    }),
  );
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

Future<void> _pickMode(WidgetTester t, String label) async {
  await t.ensureVisible(find.text(label));
  await t.tap(find.text(label));
  await t.pumpAndSettle();
}

/// Fake Studio calls: they record what the choice asked for.
class _Fakes {
  final added = <String>[];
  final calendar = <String>[];
  var clockOn = false;

  Future<void> addImages(List<String> images, {required bool placeOnly}) async {
    added.addAll(images.map((i) => '$i${placeOnly ? ' (placed)' : ''}'));
  }

  void addCalendar(List<String> days) => calendar.addAll(days);
  void turnClockOn() => clockOn = true;
}

Future<_Fakes> _apply(ImportChoice choice) async {
  final f = _Fakes();
  await applyImportChoice<String, String>(
    choice,
    images: const ['a.png', 'b.png'],
    days: const ['day1', 'day2'],
    clocks: 1,
    addImages: f.addImages,
    addCalendar: f.addCalendar,
    turnClockOn: f.turnClockOn,
  );
  return f;
}

void main() {
  test('multi-select: 4 picked files give 4 paths, in the picker order', () {
    final picked = FilePickerResult([
      for (var i = 1; i <= 4; i++)
        PlatformFile(name: 'i$i.png', size: 100 + i, path: 'C:/x/i$i.png'),
    ]);
    expect(ImportService.pathsOf(picked), [
      'C:/x/i1.png',
      'C:/x/i2.png',
      'C:/x/i3.png',
      'C:/x/i4.png',
    ]);
  });

  test('multi-select: a file without a path is the only one skipped', () {
    final picked = FilePickerResult([
      PlatformFile(name: 'a.png', size: 1, path: 'C:/x/a.png'),
      PlatformFile(name: 'b.png', size: 1),
      PlatformFile(name: 'c.png', size: 1, path: 'C:/x/c.png'),
    ]);
    expect(ImportService.pathsOf(picked), ['C:/x/a.png', 'C:/x/c.png']);
    expect(ImportService.pathsOf(null), isEmpty);
  });

  test('detection: one Files pick of APK, ZIP and images routes each file', () {
    final picked = FilePickerResult([
      PlatformFile(name: 'pack.apk', size: 1, path: 'C:/x/pack.apk'),
      PlatformFile(name: 'icons.zip', size: 1, path: 'C:/x/icons.zip'),
      PlatformFile(name: 'a.PNG', size: 1, path: 'C:/x/a.PNG'),
      PlatformFile(name: 'b.jpeg', size: 1, path: 'C:/x/b.jpeg'),
      PlatformFile(name: 'c.webp', size: 1, path: 'C:/x/c.webp'),
      PlatformFile(name: 'notes.txt', size: 1, path: 'C:/x/notes.txt'),
    ]);
    expect(ImportService.pathsOf(picked).map(ImportService.classify).toList(), [
      ImportKind.archive,
      ImportKind.archive,
      ImportKind.image,
      ImportKind.image,
      ImportKind.image,
      ImportKind.unsupported,
    ]);
  });

  test('classify: folders, names without an extension and dotted folders', () {
    expect(
      ImportService.classify('C:/icons', isDirectory: true),
      ImportKind.folder,
    );
    expect(ImportService.classify('C:/x/README'), ImportKind.unsupported);
    expect(ImportService.classify('C:/x.v2/file'), ImportKind.unsupported);
    expect(ImportService.classify('C:/x/a.zip'), ImportKind.archive);
    expect(ImportService.classify('C:/x/a.APK'), ImportKind.archive);
  });

  test('readable: an unsupported file is left out, the rest is kept', () async {
    expect(
      await ImportService.readable([
        'C:/no/such/a.png',
        'C:/no/such/notes.txt',
        'C:/no/such/pack.zip',
      ]),
      ['C:/no/such/a.png', 'C:/no/such/pack.zip'],
    );
    expect(await ImportService.readable(['C:/no/such/notes.txt']), isEmpty);
  });

  test('calendar days: all kept off Android, only installed apps on it', () {
    final days = [_day('com.cal', 1), _day('com.cal', 2), _day('com.other', 3)];
    expect(ImportService.installedCalendar(days, null), days);
    expect(
      ImportService.installedCalendar(days, {'com.cal'}).map((d) => d.day),
      [1, 2],
    );
    expect(ImportService.installedCalendar(days, {}), isEmpty);
  });

  test(
    'modes: all keeps everything, only calendar and only clock keep one part',
    () {
      const all = ImportChoice();
      expect([all.images, all.calendar, all.clock], [true, true, true]);
      const cal = ImportChoice(mode: ImportMode.calendarOnly);
      expect([cal.images, cal.calendar, cal.clock], [false, true, false]);
      const clk = ImportChoice(mode: ImportMode.clockOnly);
      expect([clk.images, clk.calendar, clk.clock], [false, false, true]);
    },
  );

  test(
    'apply: all mode calls the image, calendar and clock functions',
    () async {
      final f = await _apply(const ImportChoice());
      expect(f.added, ['a.png', 'b.png']);
      expect(f.calendar, ['day1', 'day2']);
      expect(f.clockOn, isTrue);
    },
  );

  test('apply: only calendar adds the day icons and nothing else', () async {
    final f = await _apply(const ImportChoice(mode: ImportMode.calendarOnly));
    expect(f.added, isEmpty);
    expect(f.calendar, ['day1', 'day2']);
    expect(f.clockOn, isFalse);
  });

  test('apply: only clock switches the clock on and nothing else', () async {
    final f = await _apply(const ImportChoice(mode: ImportMode.clockOnly));
    expect(f.added, isEmpty);
    expect(f.calendar, isEmpty);
    expect(f.clockOn, isTrue);
  });

  test('apply: placeOnly reaches the image function', () async {
    final f = await _apply(const ImportChoice(placeOnly: true));
    expect(f.added, ['a.png (placed)', 'b.png (placed)']);
  });

  test('Studio sends the four sources, no separate ready or ZIP entries', () {
    final src = File('lib/screens/studio_screen.dart').readAsStringSync();
    for (final v in ['files', 'folder', 'apps', 'paste']) {
      expect(src, contains("value: '$v'"));
    }
    for (final v in ['file', 'zip', 'pack', 'ready']) {
      expect(src, isNot(contains("value: '$v'")));
    }
    expect(src, contains('ux3iUnsupportedFile'));
    expect(src, contains('applyImportChoice'));
  });

  for (final scale in [1.0, 1.3]) {
    for (final b in [Brightness.light, Brightness.dark]) {
      testWidgets(
        'sheet: exactly four rows at scale $scale, ${b.name}, 360x780',
        (t) async {
          _phone(t);
          String? picked;
          await t.pumpWidget(
            _host(scale, b, (ctx) {
              return ElevatedButton(
                onPressed: () async {
                  picked = await showImportSheet<String>(
                    ctx,
                    _rows(clipboard: true),
                  );
                },
                child: const Text('open'),
              );
            }),
          );
          await t.tap(find.text('open'));
          await t.pumpAndSettle();
          expect(find.byKey(const ValueKey('import-files')), findsOneWidget);
          expect(find.byKey(const ValueKey('import-folder')), findsOneWidget);
          expect(find.byKey(const ValueKey('import-apps')), findsOneWidget);
          expect(find.byKey(const ValueKey('import-paste')), findsOneWidget);
          expect(find.text(S.importFiles), findsOneWidget);
          expect(t.takeException(), isNull);
          await t.tap(find.byKey(const ValueKey('import-files')));
          await t.pumpAndSettle();
          expect(picked, 'files');
        },
      );

      testWidgets('sheet: three rows without a clipboard, $scale, ${b.name}', (
        t,
      ) async {
        _phone(t);
        await t.pumpWidget(
          _host(scale, b, (ctx) {
            return ElevatedButton(
              onPressed: () =>
                  showImportSheet<String>(ctx, _rows(clipboard: false)),
              child: const Text('open'),
            );
          }),
        );
        await t.tap(find.text('open'));
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('import-files')), findsOneWidget);
        expect(find.byKey(const ValueKey('import-folder')), findsOneWidget);
        expect(find.byKey(const ValueKey('import-apps')), findsOneWidget);
        expect(find.byKey(const ValueKey('import-paste')), findsNothing);
        expect(t.takeException(), isNull);
      });
    }
  }

  for (final scale in [1.0, 1.3]) {
    for (final b in [Brightness.light, Brightness.dark]) {
      testWidgets('review: pack shows all three modes, $scale, ${b.name}', (
        t,
      ) async {
        final results = <ImportChoice?>[];
        await _openReview(
          t,
          scale: scale,
          b: b,
          results: results,
          icons: 4,
          calendarDays: 3,
          calendarApps: 1,
          clockApps: 1,
        );
        expect(find.byKey(const ValueKey('import-mode')), findsOneWidget);
        expect(find.text(S.ux3iModeAll), findsOneWidget);
        expect(find.text(S.ux3iModeCalendar), findsOneWidget);
        expect(find.text(S.ux3iModeClock), findsOneWidget);
        expect(t.takeException(), isNull);

        await _pickMode(t, S.ux3iModeClock);
        await t.tap(find.byKey(const ValueKey('import-confirm')));
        await t.pumpAndSettle();
        expect(results.last?.mode, ImportMode.clockOnly);
      });
    }
  }

  testWidgets('review: only calendar mode is picked and confirmed', (t) async {
    final results = <ImportChoice?>[];
    await _openReview(
      t,
      scale: 1.0,
      b: Brightness.light,
      results: results,
      icons: 4,
      calendarDays: 3,
      calendarApps: 1,
    );
    expect(find.text(S.ux3iModeClock), findsNothing);
    await _pickMode(t, S.ux3iModeCalendar);
    await t.tap(find.byKey(const ValueKey('import-confirm')));
    await t.pumpAndSettle();
    expect(results.last?.mode, ImportMode.calendarOnly);
    expect(results.last?.calendar, isTrue);
    expect(results.last?.images, isFalse);
  });

  testWidgets('review: only clock segment for a pack with clock only', (
    t,
  ) async {
    final results = <ImportChoice?>[];
    await _openReview(
      t,
      scale: 1.0,
      b: Brightness.light,
      results: results,
      icons: 4,
      clockApps: 2,
    );
    expect(find.text(S.ux3iModeCalendar), findsNothing);
    expect(find.text(S.ux3iModeClock), findsOneWidget);
  });

  testWidgets('review: no mode control for plain images', (t) async {
    final results = <ImportChoice?>[];
    await _openReview(
      t,
      scale: 1.0,
      b: Brightness.dark,
      results: results,
      icons: 4,
      placeOnlyOffered: true,
    );
    expect(find.byKey(const ValueKey('import-mode')), findsNothing);
    expect(find.byKey(const ValueKey('import-place-only')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('import-place-only')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('import-confirm')));
    await t.pumpAndSettle();
    expect(results.last?.placeOnly, isTrue);
  });

  testWidgets('review: no "only place" toggle when the Icons tab offers none', (
    t,
  ) async {
    final results = <ImportChoice?>[];
    await _openReview(
      t,
      scale: 1.0,
      b: Brightness.light,
      results: results,
      icons: 4,
      placeOnlyOffered: false,
    );
    expect(find.byKey(const ValueKey('import-place-only')), findsNothing);
  });

  testWidgets('review: no calendar row when the source has no calendar icons', (
    t,
  ) async {
    _phone(t);
    await t.pumpWidget(
      _host(1.0, Brightness.light, (ctx) {
        return ElevatedButton(
          onPressed: () =>
              showImportReview(ctx, icons: 4, calendarDays: 0, calendarApps: 0),
          child: const Text('open'),
        );
      }),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('import-calendar')), findsNothing);
    expect(find.byKey(const ValueKey('import-confirm')), findsOneWidget);
  });
}
