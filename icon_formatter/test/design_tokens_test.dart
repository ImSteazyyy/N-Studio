import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:icon_formatter/app/design_tokens.dart';
import 'package:icon_formatter/app/models.dart';
import 'package:icon_formatter/app/state.dart';
import 'package:icon_formatter/widgets/liquid_glass.dart';
import 'package:icon_formatter/app/theme.dart';

/// Files allowed to write a colour literal (`Colors.white|black*`, `Color(0x...)`).
/// Each one is art or a picker, not UI chrome. Keep this list short and give
/// every entry a reason. `Colors.transparent` is not a colour and is not checked.
const _allowList = <String, String>{
  'lib/app/design_tokens.dart': 'the token values themselves',
  'lib/widgets/color_picker.dart': 'colour picker: swatch ring, gradients and hex field are white and black by definition',
  'lib/workspace/preset_thumb.dart':
      'preset sample artwork: the red sample icon is part of the picture',
  'lib/workspace/shape_studio.dart': 'Shape Studio preview: the Nothing plates (black, white) are artwork, like the sample icon',
  'lib/services/extra_contact_sheet.dart':
      'exported contact-sheet image on a fixed background, not on-screen UI',
  'lib/widgets/home_preview.dart':
      'simulated phone home screen with its own fixed wallpapers',
  'lib/extras/qr_view.dart':
      'QR code bitmap and high-contrast white QR background',
  'lib/extras/wallpaper_view.dart':
      'wallpaper generator palette swatches and preview artwork',
  'lib/screens/pack/pb_preview_toggle.dart':
      'light-mode translucent glass preview ground (#CCF6F6F8)',
  'lib/screens/pack/pb_screen_rows.dart':
      'checkerboard/tile shadow overlay on icon preview cards',
  'lib/screens/settings_whats_new.dart':
      'dedicated Whats New dark modal sheet palette',
  'lib/widgets/power_tools_views.dart':
      'full-screen preview overlay with explicit dark/light icons',
  'lib/widgets/feature_guide_sheet.dart':
      'before/after onboarding guide artwork diagram',
  'lib/widgets/n_components.dart':
      'shared component contrast foreground over accent surface',
  'lib/workspace/workspace_view.dart':
      'Studio preview swatches for light and dark glass surfaces',
};

final _literal = RegExp(r'Colors\.(white|black)\d*\b|\bColor\(0x');

/// Every token field, by name, so the checks below cover the whole set.
Map<String, Color> _fieldsOf(AppTokens t) => {
  'page': t.page,
  'card': t.card,
  'raised': t.raised,
  'control': t.control,
  'tertiary': t.tertiary,
  'overlay': t.overlay,
  'menuTint': t.menuTint,
  'toast': t.toast,
  'navPill': t.navPill,
  'checkA': t.checkA,
  'checkB': t.checkB,
  'handle': t.handle,
  'text': t.text,
  'text2': t.text2,
  'text3': t.text3,
  'fg': t.fg,
  'onFg': t.onFg,
  'on': t.on,
  'onOn': t.onOn,
  'thumb': t.thumb,
  'danger': t.danger,
  'warn': t.warn,
  'ok': t.ok,
  'info': t.info,
  'accentRed': t.accentRed,
  'accentInk': t.accentInk,
  'accentPaper': t.accentPaper,
  'scrimDialog': t.scrimDialog,
  'scrimMenu': t.scrimMenu,
  'scrimPhoto': t.scrimPhoto,
  'scrimStrong': t.scrimStrong,
  'onScrim': t.onScrim,
  'shadow': t.shadow,
  'maskOpaque': t.maskOpaque,
};

/// WCAG contrast ratio of two opaque colours.
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('source scan', () {
    test('no colour literal outside the allow-list', () {
      final offenders = <String>[];
      final seen = <String>{};
      for (final f in Directory(
        'lib',
      ).listSync(recursive: true).whereType<File>()) {
        if (!f.path.endsWith('.dart')) continue;
        final rel = f.path.replaceAll(r'\', '/');
        if (rel.contains('/src/rust/')) continue; // generated bridge code
        if (_allowList.containsKey(rel)) {
          seen.add(rel);
          continue;
        }
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final code = lines[i].replaceAll(RegExp(r'//.*$'), '');
          if (_literal.hasMatch(code))
            offenders.add('$rel:${i + 1}: ${lines[i].trim()}');
        }
      }
      expect(
        offenders,
        isEmpty,
        reason:
            'Use a token from lib/app/design_tokens.dart, or add the file to _allowList with a reason.\n${offenders.join('\n')}',
      );
      // a stale entry (file renamed or cleaned up) must be removed from the list
      expect(
        seen,
        _allowList.keys.toSet(),
        reason:
            'allow-list entries that no longer exist or still contain literals',
      );
    });
  });

  group('contrast', () {
    for (final entry in {
      'light': AppTokens.light,
      'dark': AppTokens.dark,
    }.entries) {
      final name = entry.key;
      final t = entry.value;

      test(
        '$name: primary text reads on page, card, raised, control and tertiary (4.5:1)',
        () {
          for (final bg in [t.page, t.card, t.raised, t.control, t.tertiary]) {
            expect(
              _contrast(t.text, bg),
              greaterThanOrEqualTo(4.5),
              reason: '$name text on ${bg.toARGB32().toRadixString(16)}',
            );
          }
        },
      );

      test('$name: secondary and tertiary text read at 3:1 or more', () {
        for (final bg in [t.page, t.card, t.raised, t.control, t.tertiary]) {
          expect(
            _contrast(t.text2, bg),
            greaterThanOrEqualTo(3.0),
            reason: '$name text2 on ${bg.toARGB32().toRadixString(16)}',
          );
          expect(
            _contrast(t.text3, bg),
            greaterThanOrEqualTo(3.0),
            reason: '$name text3 on ${bg.toARGB32().toRadixString(16)}',
          );
        }
      });

      test('$name: drag handle is visible on a sheet (3:1)', () {
        expect(_contrast(t.handle, t.card), greaterThanOrEqualTo(3.0));
      });

      test('$name: status colours read as text on card (4.5:1)', () {
        for (final c in [t.danger, t.warn, t.ok, t.info]) {
          expect(
            _contrast(c, t.card),
            greaterThanOrEqualTo(4.5),
            reason: '$name status ${c.toARGB32().toRadixString(16)}',
          );
        }
      });

      test('$name: label on the on-pill and on the primary button (4.5:1)', () {
        expect(_contrast(t.onOn, t.on), greaterThanOrEqualTo(4.5));
        expect(_contrast(t.onFg, t.fg), greaterThanOrEqualTo(4.5));
      });
    }

    test('accent matches Appearance.nothingRed', () {
      expect(AppTokens.light.accentRed.toARGB32(), Appearance.nothingRed);
      expect(AppTokens.dark.accentRed.toARGB32(), Appearance.nothingRed);
    });

    test('dark page is pure black (AMOLED)', () {
      expect(AppTokens.dark.page.toARGB32(), 0xFF000000);
    });
  });

  group('theme wiring', () {
    test('buildTheme carries the matching colour set', () {
      final light = Appearance()..light = true;
      final dark = Appearance()..light = false;
      expect(
        buildTheme(light).extension<AppTokens>()!.page,
        AppTokens.light.page,
      );
      expect(
        buildTheme(dark).extension<AppTokens>()!.page,
        AppTokens.dark.page,
      );
    });

    test('Palette and NothingColors accessors follow AppState', () {
      final prev = AppState.I.appearance.light;
      addTearDown(() => AppState.I.appearance.light = prev);
      AppState.I.appearance.light = true;
      expect(NothingColors.bg, AppTokens.light.page);
      expect(Palette.card, AppTokens.light.card);
      AppState.I.appearance.light = false;
      expect(NothingColors.bg, AppTokens.dark.page);
      expect(Palette.card, AppTokens.dark.card);
    });
  });

  testWidgets('kept-alive page rebuilds when light / dark changes', (
    tester,
  ) async {
    Widget app(bool light) => MaterialApp(
      theme: buildTheme(Appearance()..light = light),
      home: const Scaffold(body: _KeptPage()),
    );

    await tester.pumpWidget(app(true));
    expect(_cardColour(tester), AppTokens.light.card);
    expect(_glassColour(tester), AppTokens.light.card);

    // MaterialApp animates the theme change (AnimatedTheme), so let it settle
    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    expect(_cardColour(tester), AppTokens.dark.card);
    expect(_glassColour(tester), AppTokens.dark.card);

    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    expect(_cardColour(tester), AppTokens.light.card);
    expect(_glassColour(tester), AppTokens.light.card);
  });

  test('docs/design_tokens.json matches AppTokens', () {
    final json = jsonDecode(
      File('docs/design_tokens.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final colours = json['colors'] as Map<String, dynamic>;
    expect(colours.keys.toSet(), _fieldsOf(AppTokens.light).keys.toSet());
    for (final name in colours.keys) {
      final pair = colours[name] as Map<String, dynamic>;
      expect(
        pair['light'],
        _hex(_fieldsOf(AppTokens.light)[name]!),
        reason: 'light $name',
      );
      expect(
        pair['dark'],
        _hex(_fieldsOf(AppTokens.dark)[name]!),
        reason: 'dark $name',
      );
    }
  });
}

String _hex(Color c) =>
    '#${c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';

/// The solid card of a const LiquidGlass: it must follow the theme on its own.
Color _glassColour(WidgetTester tester) {
  final box = tester.widget<Container>(
    find.descendant(
      of: find.byType(LiquidGlass),
      matching: find.byType(Container),
    ),
  );
  return (box.decoration as BoxDecoration).color!;
}

Color _cardColour(WidgetTester tester) {
  final box = tester.widget<DecoratedBox>(
    find.byKey(const ValueKey('studio-card')),
  );
  return (box.decoration as BoxDecoration).color!;
}

/// A page kept alive in the shell: its card is const and reads the theme
/// through `context.tokens`, the way the Studio and Pack screens do.
class _KeptPage extends StatefulWidget {
  const _KeptPage();

  @override
  State<_KeptPage> createState() => _KeptPageState();
}

class _KeptPageState extends State<_KeptPage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return const Column(
      children: [
        _Card(),
        LiquidGlass(child: SizedBox(width: 10, height: 10)),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      key: const ValueKey('studio-card'),
      decoration: BoxDecoration(color: context.tokens.card),
      child: const SizedBox(width: 120, height: 60),
    );
  }
}
