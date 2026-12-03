import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/l10n/strings.dart';
import 'package:icon_formatter/services/installed_icons.dart';
import 'package:icon_formatter/services/pack_mapping_import.dart';
import 'package:icon_formatter/src/rust/api/engine.dart';
import 'package:icon_formatter/widgets/import_sheet.dart';

// Synthetic appfilter: no real icon pack is named here.
const _appfilter = '''
<resources>
  <item component="ComponentInfo{com.example.mail/com.example.mail.Main}" drawable="mail_icon"/>
  <item component="ComponentInfo{com.example.mail/com.example.mail.Compose}" drawable="mail_compose"/>
  <item component="ComponentInfo{com.example.notes/.NotesActivity}" drawable="notes"/>
  <item component="ComponentInfo{com.example.clock/.Old}" drawable="clock_old"/>
  <item component="ComponentInfo{com.example.shared/.Main}" drawable="shared_a"/>
  <item component="ComponentInfo{com.example.twin/.Main}" drawable="shared_a"/>
  <item component="ComponentInfo{com.example.gone/.Main}" drawable="gone"/>
</resources>
''';

PackImage _img(String drawable) => PackImage(
  rel: 'res/drawable-xxhdpi/$drawable.png',
  abs: '/tmp/$drawable.png',
  outputRel: 'res/drawable-xxhdpi/$drawable.png',
  width: 48,
  height: 48,
);

void main() {
  final entries = parseAppFilter(_appfilter);

  group('installedIconsByDrawable', () {
    test('matches by package and component, one icon per app', () {
      final byDrawable = installedIconsByDrawable(
        entries: entries,
        installed: [
          const InstalledAppInfo(
            package: 'com.example.mail',
            label: 'Mail',
            activity: 'com.example.mail.Main',
          ),
          const InstalledAppInfo(package: 'com.example.notes', label: 'Notes'),
        ],
      );
      // two entries for the mail app give one icon: the first one
      expect(byDrawable.keys.toSet(), {'mail_icon', 'notes'});
      expect(byDrawable['mail_icon']!.label, 'Mail');
      expect(byDrawable['notes']!.package, 'com.example.notes');
    });

    test('an activity mismatch still matches the package', () {
      final byDrawable = installedIconsByDrawable(
        entries: entries,
        installed: [
          const InstalledAppInfo(
            package: 'com.example.clock',
            label: 'Clock',
            activity: '.Current',
          ),
        ],
      );
      expect(byDrawable.keys, ['clock_old']);
    });

    test('a label-only match is not imported', () {
      // "Gone" matches the label fallback of the entry "gone", but not its package
      final byDrawable = installedIconsByDrawable(
        entries: entries,
        installed: [
          const InstalledAppInfo(package: 'com.example.other', label: 'Gone'),
        ],
      );
      expect(byDrawable, isEmpty);
    });

    test('two apps sharing a drawable give one icon', () {
      final byDrawable = installedIconsByDrawable(
        entries: entries,
        installed: [
          const InstalledAppInfo(package: 'com.example.shared', label: 'A'),
          const InstalledAppInfo(package: 'com.example.twin', label: 'B'),
        ],
      );
      expect(byDrawable.keys, ['shared_a']);
      expect(byDrawable['shared_a']!.package, 'com.example.shared');
    });

    test('no installed app gives an empty result', () {
      expect(
        installedIconsByDrawable(entries: entries, installed: const []),
        isEmpty,
      );
    });
  });

  group('installedImages', () {
    test('keeps only the images of installed apps, in order', () {
      final byDrawable = installedIconsByDrawable(
        entries: entries,
        installed: [
          const InstalledAppInfo(package: 'com.example.notes', label: 'Notes'),
          const InstalledAppInfo(package: 'com.example.mail', label: 'Mail'),
        ],
      );
      final kept = installedImages([
        _img('gone'),
        _img('mail_compose'),
        _img('notes'),
        _img('mail_icon'),
      ], byDrawable);
      expect(kept.map((i) => drawableOf(i.rel)).toList(), [
        'notes',
        'mail_icon',
      ]);
    });

    test('an empty match keeps nothing', () {
      expect(installedImages([_img('notes')], const {}), isEmpty);
    });

    test('drawableOf drops the directory and the extension', () {
      expect(drawableOf('res/drawable-hdpi/a.b.png'), 'a.b');
      expect(drawableOf('plain'), 'plain');
      expect(drawableOf(r'folder\x.webp'), 'x');
    });
  });

  group('toggle in the import review', () {
    const langs = ['it', 'en', 'es', 'fr', 'de', 'pt'];

    tearDown(() {
      S.current = stringsFor('it');
      forgetInstalledOnlyChoice();
    });

    Future<void> pumpReview(WidgetTester t, String lang, int? installed) async {
      S.current = stringsFor(lang);
      t.view.physicalSize = const Size(360, 780);
      t.view.devicePixelRatio = 1.0;
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(ctx)
                .copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ImportReview(
                icons: 2140,
                calendarDays: 0,
                calendarApps: 0,
                installedIcons: installed,
              ),
            ),
          ),
        ),
      );
      await t.pump();
    }

    for (final lang in langs) {
      testWidgets('count and toggle fit at 1.3 text scale ($lang)', (t) async {
        forgetInstalledOnlyChoice();
        await pumpReview(t, lang, 87);
        expect(t.takeException(), isNull);
        expect(find.text(S.ux3iInstalledCount(87, 2140)), findsOneWidget);
        expect(find.byKey(const ValueKey('import-installed-only')), findsOne);

        // switching the toggle off shows the whole count again
        await t.tap(find.byKey(const ValueKey('import-installed-only')));
        await t.pump();
        expect(t.takeException(), isNull);
        expect(find.text(S.ux3iFoundIcons(2140)), findsOneWidget);
      });

      testWidgets('no match shows the message and no toggle ($lang)', (
        t,
      ) async {
        forgetInstalledOnlyChoice();
        await pumpReview(t, lang, 0);
        expect(t.takeException(), isNull);
        expect(find.text(S.ux3iInstalledNone(2140)), findsOneWidget);
        expect(
          find.byKey(const ValueKey('import-installed-only')),
          findsNothing,
        );
      });
    }

    testWidgets('no toggle for a source without an appfilter', (t) async {
      forgetInstalledOnlyChoice();
      await pumpReview(t, 'it', null);
      expect(find.byKey(const ValueKey('import-installed-only')), findsNothing);
      expect(find.text(S.ux3iFoundIcons(2140)), findsOneWidget);
    });
  });
}
