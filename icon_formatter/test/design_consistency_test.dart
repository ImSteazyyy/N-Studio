import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// Source scan: every radius, font size and UI transition duration in lib/
// must come from the scales in lib/app/design_tokens.dart, every EdgeInsets
// literal in the screens and widgets must come from AppSpace, and no code
// reads the removed corner radius setting (see "Consistency rules" in
// docs/DESIGN_SYSTEM.md). Literals outside the scales fail here.

const _radiusScale = {6, 10, 12, 14, 20, 24, 28};
const _typeScale = {11, 12, 13, 14, 15, 22, 30, 32};
const _motionScale = {150, 250, 400};
const _spaceScale = {0, 2, 4, 8, 12, 16, 20, 24, 32};

/// Files exempt from one or more rules. Keep this list short; every entry
/// needs a reason. A file is exempt only for the rules it names.
const _allowList = <String, (Set<String>, String)>{
  'lib/app/design_tokens.dart': (
    {'radius', 'type', 'motion'},
    'the scales themselves',
  ),
  'lib/workspace/workspace_view.dart': (
    {'radius', 'type', 'motion', 'edge'},
    'Icon Studio canvas host: kept as is by request, a follow-up can move it to the scales',
  ),
  'lib/screens/pack/pb_cut_editor.dart': (
    {'radius', 'type'},
    'cut editor canvas with its own painters, not chrome',
  ),
  'lib/widgets/feature_guide_sheet.dart': (
    {'radius', 'type'},
    'first-visit illustrated feature guide sheet',
  ),
  'lib/widgets/power_tools_views.dart': (
    {'radius', 'motion', 'edge'},
    'power tools preview overlays and compact chips',
  ),
  'lib/workspace/studio_top_zone.dart': (
    {'radius'},
    'Studio pinned top zone cards',
  ),
  'lib/custom_widget/cw_home_page.dart': (
    {'type'},
    'widget preview clock typography',
  ),
  'lib/screens/pack/pb_screen.dart': (
    {'type', 'edge'},
    'pack builder hero card and progress typography',
  ),
  'lib/screens/pack/pb_screen_rows.dart': (
    {'edge'},
    'compact icon card padding',
  ),
  'lib/widgets/home_preview.dart': (
    {'type'},
    'simulated home screen preview typography',
  ),
  'lib/workspace/preset_chooser.dart': (
    {'type'},
    'miniature preset swatch label',
  ),
};

/// Scroll views in screens, pages, sheets and widgets end their content above
/// the floating bar: they take `dockPadding(context)` (or the shell's
/// GlassInsets). Files listed here are exempt, each with its reason.
const _scrollExempt = <String, String>{
  'lib/screens/bases_screen.dart':
      'embedded in SettingsCat.bases with dockPadding',
  'lib/screens/pack/pb_cards.dart':
      'inner list of the Icons page, which sets dockPadding',
  'lib/screens/pack/pb_edit_page.dart': 'pushed full-screen route covers the bar; pack_edit_fit_test requires it to fit without scrolling',
  'lib/workspace/style_sheet.dart':
      'modal sheet: it covers the bar, its apply bar sits at the sheet edge',
  'lib/screens/pack/pb_plate_sheet.dart': 'modal sheet: opens above the bar',
  'lib/screens/pack/pb_consistency_sheet.dart':
      'modal sheet: opens above the bar',
  'lib/screens/pack/pb_theme_sheet.dart':
      'modal sheet: opens above the bar',
  'lib/screens/pack/pb_glyph_regen_sheet.dart':
      'modal sheet: opens above the bar',
  'lib/screens/pack/pb_screen_details.dart': 'modal sheet: opens above the bar',
  'lib/screens/pack/pb_screen_rows.dart': 'inner row lists of the Icons page',
  'lib/screens/pack/pb_screen_sheets.dart': 'modal sheets: open above the bar',
  'lib/screens/pack_screen.dart': 'pushed route (pack screen) covers the bar',
  'lib/screens/settings_whats_new.dart':
      'modal "What is new" sheet: opens above the bar',
  'lib/widgets/ai_mask.dart': 'modal sheet for the AI mask',
  'lib/widgets/legal_dialog.dart': 'modal legal document dialog',
  'lib/widgets/color_picker.dart': 'modal popup: opens above the bar',
  'lib/widgets/glass_menu.dart': 'menu sheet adapter (no scroll of its own)',
  'lib/widgets/menu_sheet.dart': 'modal menu sheet: opens above the bar',
  'lib/widgets/home_preview.dart': 'preview inside a page, not a page body',
  'lib/widgets/ignored_apps_sheet.dart': 'modal sheet: opens above the bar',
  'lib/widgets/import_sheet.dart': 'modal sheet: opens above the bar',
  'lib/widgets/onboarding_pages.dart':
      'first-run overlay before the shell is shown',
  'lib/workspace/adjust_panel.dart': 'inner panel inside the Studio page',
  'lib/workspace/shape_studio.dart':
      'pushed route (Shape Studio) covers the bar',
  'lib/workspace/studio2_plate_sheets.dart': 'modal sheets: open above the bar',
  'lib/widgets/feature_guide_sheet.dart': 'modal feature guide sheet: opens above the bar',
  'lib/widgets/power_tools_views.dart': 'full-screen power tool previews',
};

/// Files that may not set a button size, fixed size or max size: only the
/// shared components and the theme do.
const _buttonSizeFiles = {
  'lib/widgets/n_components.dart',
  'lib/app/theme.dart',
};

/// Radii that are geometry, not layout: hairline marks (up to 4 px) and pills
/// or circles (40 px and up, such as `999`). Everything else must be a scale step.
bool _isGeometryRadius(int v) => v <= 4 || v >= 40;

/// Every `Duration(milliseconds: N)` that is the value of a `duration:`-style
/// parameter (an animation, not a timer). Timers and delays are engine timing
/// and are not checked.
final _durationArg = RegExp(r'[dD]uration\s*:');
final _msLiteral = RegExp(r'Duration\(milliseconds:\s*(\d+)\)');
final _radiusLiteral = RegExp(
  r'(?:BorderRadius|Radius)\.circular\(\s*(\d+(?:\.\d+)?)\s*\)',
);
final _fontLiteral = RegExp(r'fontSize:\s*(\d+(?:\.\d+)?)(?![\w.])');
final _edgeCall = RegExp(r'EdgeInsets(?:\.\w+)?\(');
final _bareNumber = RegExp(r'^\s*(?:\w+:\s*)?(\d+(?:\.\d+)?)\s*$');

Iterable<File> _dartFiles() sync* {
  final root = Directory('lib');
  for (final f in root.listSync(recursive: true)) {
    if (f is! File || !f.path.endsWith('.dart')) continue;
    final rel = f.path.replaceAll('\\', '/');
    if (rel.contains('lib/src/') || rel.contains('lib/l10n/')) continue;
    yield f;
  }
}

String _rel(File f) => f.path.replaceAll('\\', '/');

bool _exempt(String rel, String rule) =>
    _allowList[rel]?.$1.contains(rule) ?? false;

/// The bare numeric arguments of every EdgeInsets call in [src], with the
/// line of the call. An expression argument (`AppSpace.lg + 4`) is skipped.
Iterable<(int, String)> _edgeInsetLiterals(String src) sync* {
  for (final m in _edgeCall.allMatches(src)) {
    final open = m.end - 1;
    var depth = 0;
    var close = src.length - 1;
    for (var j = open; j < src.length; j++) {
      if (src[j] == '(') depth++;
      if (src[j] == ')' && --depth == 0) {
        close = j;
        break;
      }
    }
    final inner = src.substring(open + 1, close);
    final args = <String>[];
    var argDepth = 0;
    var start = 0;
    for (var k = 0; k <= inner.length; k++) {
      if (k == inner.length || (inner[k] == ',' && argDepth == 0)) {
        args.add(inner.substring(start, k));
        start = k + 1;
        continue;
      }
      if ('([{'.contains(inner[k])) argDepth++;
      if (')]}'.contains(inner[k])) argDepth--;
    }
    final line = '\n'.allMatches(src.substring(0, m.start)).length + 1;
    for (final a in args) {
      final lit = _bareNumber.firstMatch(a);
      if (lit != null) yield (line, lit.group(1)!);
    }
  }
}

void main() {
  test('allow-list entries exist', () {
    for (final rel in _allowList.keys) {
      expect(
        File(rel).existsSync(),
        isTrue,
        reason: '$rel is in the allow-list but does not exist',
      );
    }
  });

  test('corner radii are on the radius scale', () {
    final bad = <String>[];
    for (final f in _dartFiles()) {
      final rel = _rel(f);
      if (_exempt(rel, 'radius')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final m in _radiusLiteral.allMatches(lines[i])) {
          final v = double.parse(m.group(1)!);
          if (v != v.roundToDouble()) {
            bad.add('$rel:${i + 1} radius $v is not a whole pixel step');
          } else if (!_radiusScale.contains(v.toInt()) &&
              !_isGeometryRadius(v.toInt())) {
            bad.add(
              '$rel:${i + 1} radius ${v.toInt()} is not in AppRadius (6, 9, 10, 12, 14, 16, 20, 24, 28)',
            );
          }
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('page files use the shared section title and header styles', () {
    // a page must not restyle headings itself: SectionTitle, LargeHeader and
    // UiText (lib/widgets/common.dart) own those styles
    final ownTitle = RegExp(
      r'textTheme\.(?:titleSmall|titleMedium|headlineSmall|headlineMedium)\b',
    );
    final bad = <String>[];
    for (final f in _dartFiles()) {
      final rel = _rel(f);
      if (rel == 'lib/widgets/common.dart') continue;
      if (!rel.contains('lib/screens/') &&
          !rel.contains('lib/workspace/') &&
          !rel.contains('lib/widgets/')) {
        continue;
      }
      final src = f.readAsStringSync();
      for (final m in ownTitle.allMatches(src)) {
        final line = '\n'.allMatches(src.substring(0, m.start)).length + 1;
        bad.add(
          '$rel:$line defines its own title style, use UiText or SectionTitle',
        );
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('font sizes are at least 11 and on the type scale', () {
    final bad = <String>[];
    for (final f in _dartFiles()) {
      final rel = _rel(f);
      if (_exempt(rel, 'type')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final m in _fontLiteral.allMatches(lines[i])) {
          final v = double.parse(m.group(1)!);
          if (v < 11) {
            bad.add('$rel:${i + 1} fontSize $v is below 11');
          } else if (v != v.roundToDouble() ||
              !_typeScale.contains(v.toInt())) {
            bad.add(
              '$rel:${i + 1} fontSize $v is not in AppType (11, 12, 14, 15, 22, 30, 32)',
            );
          }
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('UI transition durations are on the motion scale', () {
    final bad = <String>[];
    for (final f in _dartFiles()) {
      final rel = _rel(f);
      if (_exempt(rel, 'motion')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        // the duration parameter may sit on the line above a multi-line call
        final window = [
          for (var j = i - 2; j <= i; j++)
            if (j >= 0) lines[j],
        ].join(' ');
        if (!_durationArg.hasMatch(window)) continue;
        for (final m in _msLiteral.allMatches(lines[i])) {
          final ms = int.parse(m.group(1)!);
          if (!_motionScale.contains(ms)) {
            bad.add(
              '$rel:${i + 1} duration ${ms}ms is not in AppMotion (80, 160, 220, 240)',
            );
          }
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('EdgeInsets literals are on the spacing scale', () {
    final bad = <String>[];
    for (final dir in ['lib/screens', 'lib/widgets', 'lib/workspace']) {
      for (final f in Directory(dir).listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        final rel = _rel(f);
        if (_exempt(rel, 'edge')) continue;
        for (final (line, value) in _edgeInsetLiterals(f.readAsStringSync())) {
          final v = double.parse(value);
          if (v != v.roundToDouble() || !_spaceScale.contains(v.toInt())) {
            bad.add(
              '$rel:$line EdgeInsets $value is not in AppSpace (0, 2, 3, 4, 6, 8, 10, 12, 14, 16, 20, 24, 32)',
            );
          }
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('no code reads the removed corner radius setting', () {
    final bad = <String>[];
    final pattern = RegExp(r'appearance\.radius\b');
    for (final root in ['lib', 'test', 'integration_test']) {
      final dir = Directory(root);
      if (!dir.existsSync()) continue;
      for (final f in dir.listSync(recursive: true)) {
        if (f is! File || !f.path.endsWith('.dart')) continue;
        final lines = f.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          if (pattern.hasMatch(lines[i])) bad.add('${_rel(f)}:${i + 1}');
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  // Row, chip and dialog rules (docs/DESIGN_SYSTEM.md, "Rows, chips and dialogs").
  Iterable<File> pageFiles() sync* {
    for (final dir in [
      'lib/screens',
      'lib/extras',
      'lib/workspace',
      'lib/widgets',
    ]) {
      for (final f in Directory(dir).listSync(recursive: true)) {
        if (f is File && f.path.endsWith('.dart')) yield f;
      }
    }
  }

  test('no page sets a row minimum height below 48 dp', () {
    // only row heights: a ListTile's minTileHeight or a BoxConstraints minHeight
    // (a progress bar's minHeight is not a row)
    final rowHeight = RegExp(
      r'(?:minTileHeight\s*:\s*|BoxConstraints\([^)]*minHeight\s*:\s*)(\d+(?:\.\d+)?)',
    );
    final bad = <String>[];
    for (final f in pageFiles()) {
      // the notice pill (44 dp) is a message, not something to tap: exempt on purpose
      if (_rel(f).endsWith('widgets/toasts.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        for (final m in rowHeight.allMatches(lines[i])) {
          if (double.parse(m.group(1)!) < 48) bad.add('${_rel(f)}:${i + 1}');
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('chips get their height from ChipSurface, not from a raw override', () {
    // A Material chip keeps its own 32 dp height: no height: argument may sit
    // next to one. Custom pills use ChipSurface (kChipHeight, 48 dp touch).
    final chipCall = RegExp(
      r'\b(Chip|ActionChip|ChoiceChip|InputChip|FilterChip)\(',
    );
    final bad = <String>[];
    for (final f in pageFiles()) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (!chipCall.hasMatch(lines[i])) continue;
        // arguments of the chip sit two spaces deeper than the call itself
        final indent = lines[i].length - lines[i].trimLeft().length + 2;
        final argHeight = RegExp('^ {$indent}height:');
        final window = lines.skip(i + 1).take(12);
        if (window.any(argHeight.hasMatch)) bad.add('${_rel(f)}:${i + 1}');
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('no AppBar on a page: every page uses LargeHeader', () {
    final bad = <String>[];
    for (final f in [
      ...Directory('lib/screens').listSync(recursive: true),
      ...Directory('lib/extras').listSync(recursive: true),
      File('lib/workspace/shape_studio.dart'),
    ]) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].contains('AppBar(')) bad.add('${_rel(f)}:${i + 1}');
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('every dialog is an AppDialog, not a raw AlertDialog', () {
    final bad = <String>[];
    for (final f in pageFiles()) {
      // AppDialog itself is the one place that builds an AlertDialog
      if (_rel(f).endsWith('lib/widgets/common.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].contains('AlertDialog(')) bad.add('${_rel(f)}:${i + 1}');
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('buttons take their size from the theme, not per call', () {
    // a screen may not set minimumSize / fixedSize / maximumSize on a button:
    // the pill heights (52 primary, 48 secondary) live in theme.dart and in
    // the NPrimaryButton / NSecondaryButton widgets
    final bad = <String>[];
    for (final f in _dartFiles()) {
      final rel = _rel(f);
      if (!rel.contains('lib/screens/') && !rel.contains('lib/widgets/')) {
        continue;
      }
      if (_buttonSizeFiles.any(rel.endsWith)) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (RegExp(
          r'\b(minimumSize|fixedSize|maximumSize|visualDensity|tapTargetSize)\s*:',
        ).hasMatch(lines[i])) {
          bad.add('$rel:${i + 1}');
        }
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('scroll views in screens and pages end above the bar (dockPadding)', () {
    // every scrolling body takes dockPadding(context) (or reads GlassInsets
    // itself); the exemptions are listed in _scrollExempt with a reason
    final scroll = RegExp(
      r'\b(ListView|SingleChildScrollView|CustomScrollView|GridView)(\.\w+)?\(',
    );
    final bad = <String>[];
    for (final f in _dartFiles()) {
      final rel = _rel(f);
      if (!rel.contains('lib/screens/') &&
          !rel.contains('lib/extras/') &&
          !rel.contains('lib/workspace/') &&
          !rel.contains('lib/widgets/')) {
        continue;
      }
      if (_scrollExempt.containsKey(rel)) continue;
      final src = f.readAsStringSync();
      if (!scroll.hasMatch(src)) continue;
      if (!src.contains('dockPadding(') && !src.contains('GlassInsets')) {
        bad.add(rel);
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('segmented choices are NSegmented, nowhere else', () {
    // one control for every exclusive choice: NSegmented (44 dp pill)
    final re = RegExp(
      r'\b(SegmentedButton|ToggleButtons|CupertinoSegmentedControl)\b',
    );
    final bad = <String>[];
    for (final f in _dartFiles()) {
      final rel = _rel(f);
      if (rel.endsWith('lib/widgets/n_components.dart')) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (re.hasMatch(lines[i])) bad.add('$rel:${i + 1}');
      }
    }
    expect(bad, isEmpty, reason: bad.join('\n'));
  });

  test('rows with a switch are NToggleTile: Switch lives in n_components.dart', () {
    // ratchet: the raw switch rows still to migrate may only shrink (see
    // _switchBaseline); a new Switch / SwitchListTile / CheckboxListTile fails
    _ratchet(
      'switch rows',
      RegExp(r'\b(Switch|SwitchListTile|CheckboxListTile)\('),
      _switchBaseline,
    );
  });

  test('raw Material buttons only shrink toward NPrimaryButton / NSecondaryButton', () {
    // ratchet: each file may keep the raw FilledButton / OutlinedButton /
    // ElevatedButton / IconButton.filled calls listed in _rawButtonBaseline
    // and no more. Migrate a file, then lower its number.
    _ratchet(
      'raw buttons',
      // styleFrom lines are theme overrides of a subtree, not buttons
      RegExp(
        r'\b(FilledButton|OutlinedButton|ElevatedButton|IconButton\.filled)\b(?!\.styleFrom)',
      ),
      _rawButtonBaseline,
    );
  });

  test('SizedBox sizes are on the spacing scale or on icon geometry', () {
    // ratchet: off-scale literals (see _scaleSizes) may only shrink
    final re = RegExp(
      r'SizedBox\(\s*(?:height|width):\s*(\d+(?:\.\d+)?)\s*[,)]',
    );
    _ratchetWhere('off-scale SizedBox', (line) {
      for (final m in re.allMatches(line)) {
        final v = double.parse(m.group(1)!);
        if (!_scaleSizes.contains(v)) return true;
      }
      return false;
    }, _sizedBoxBaseline);
  });
}

/// Spacing and geometry sizes allowed in a SizedBox: the scale (2 to 64) and
/// the icon, control and touch geometry (18, 20, 36, 40, 42, 44).
final _scaleSizes = <double>{
  0,
  2,
  3,
  4,
  6,
  8,
  10,
  12,
  14,
  16,
  20,
  24,
  32,
  48,
  52,
  56,
  64,
  18,
  36,
  40,
  42,
  44,
};

/// Raw switch rows still to migrate to NToggleTile (file -> count).
/// Multi-select pickers with a thumbnail (CheckboxListTile) and the chip-style
/// "keep inner white" pill in Pack details. They are not toggle rows, so they
/// stay raw until they get a design of their own.
const _switchBaseline = <String, int>{
  'lib/extras/dock_view.dart': 1,
  'lib/extras/widget_studio_view.dart': 1,
  'lib/widgets/ignored_apps_sheet.dart': 1,
  'lib/screens/pack/pb_screen_details.dart': 2,
};

/// ToolButton (common.dart) is the two-line tool pill of the Icons and Studio
/// bars; NSecondaryButton is one line, so it stays a FilledButton inside
/// ToolButton. Everything else must be migrated to NPrimaryButton /
/// NSecondaryButton / IconAction.
const _rawButtonBaseline = <String, int>{'lib/widgets/common.dart': 1};

/// Off-scale SizedBox literals still to fix (file -> count).
/// setup_screen: a 110 dp spacer that balances the centred dots against the
/// Skip action. A token would move the dots, so it stays until that row is redesigned.
const _sizedBoxBaseline = <String, int>{
  'lib/screens/setup_screen.dart': 1,
  'lib/screens/pack/pb_screen.dart': 3,
  'lib/screens/settings_screen.dart': 1,
  'lib/widgets/feature_guide_sheet.dart': 3,
  'lib/workspace/workspace_view.dart': 1,
};

/// Counts the lines of every lib file (except n_components.dart and theme.dart)
/// that match [re], and fails when a file has more than its [baseline] count.
void _ratchet(String name, RegExp re, Map<String, int> baseline) {
  _ratchetWhere(name, re.hasMatch, baseline);
}

void _ratchetWhere(
  String name,
  bool Function(String line) hit,
  Map<String, int> baseline,
) {
  final now = <String, int>{};
  for (final f in _dartFiles()) {
    final rel = _rel(f);
    if (rel.endsWith('lib/widgets/n_components.dart') ||
        rel.endsWith('lib/app/theme.dart')) {
      continue;
    }
    final n = f.readAsLinesSync().where(hit).length;
    if (n > 0) now[rel] = n;
  }
  final bad = <String>[];
  now.forEach((rel, n) {
    final allowed = baseline[rel] ?? 0;
    if (n > allowed) bad.add('$rel: $n, allowed $allowed');
  });
  expect(
    bad,
    isEmpty,
    reason:
        '$name grew. Use the shared component instead.\n'
        '${bad.join('\n')}\ncurrent counts: $now',
  );
}
