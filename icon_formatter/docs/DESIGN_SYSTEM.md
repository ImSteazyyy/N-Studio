# Design system

This page describes the design tokens of Icon Formatter: the colours, spacing,
radii, type sizes and motion durations that every screen uses.

The source of truth is `lib/app/design_tokens.dart`. The machine-readable copy
in `docs/design_tokens.json` is generated from that file by
`tool/gen_design_tokens.py`, and `test/design_tokens_test.dart` fails when the
two disagree. Change the Dart file first, then run:

    py -3.10 tool/gen_design_tokens.py

## Colour tokens

Each token has one explicit light and one explicit dark value. Hex values are
ARGB as written in Dart (`#AARRGGBB`); the alpha byte is shown where it is not
`FF`. Contrast ratios are WCAG 2.x, measured on the opaque surfaces listed.

| Token | Light | Dark | Role |
| --- | --- | --- | --- |
| `page` | `#FFF2F2F2` | `#FF000000` | App background. Dark is pure black (AMOLED). |
| `card` | `#FFFCFCFC` | `#FF141414` | Cards, sheets, dialogs, inputs, chips. |
| `raised` | `#FFE9E9E9` | `#FF1C1C1C` | Raised controls, snack bars, popup menus. |
| `control` | `#FFE3E3E3` | `#FF292929` | Darker control surface (`LiquidGlass(dark: true)`). |
| `tertiary` | `#FFC8C8C8` | `#FF323232` | Chip selected fill, switch track when off. |
| `overlay` | `#FFF7F7F9` | `#FF1C1C1F` | Base of dialogs, sheets and menus. |
| `menuTint` | `#FFE2E2E8` | `#FF2A2930` | Faint tint over `overlay` for menus. |
| `toast` | `#F2FFFFFF` | `#F2242329` | Notices and toasts. |
| `navPill` | `#99FFFFFF` | `#8C2E2E2E` | Blurred floating bar and notice pill. |
| `checkA` | `#FFD9D9DE` | `#FF55555C` | Checkerboard, first colour. |
| `checkB` | `#FFF1F1F3` | `#FF3E3E44` | Checkerboard, second colour. |
| `handle` | `#FF888888` | `#FF666666` | Sheet drag handle. Needs 3:1 on `card` (light 3.46, dark 3.21). |
| `text` | `#FF1C1C1C` | `#FFF2F2F2` | Primary text. 15.2:1 on `page` and 16.6:1 on `card` in light; 18.8:1 and 16.5:1 in dark. |
| `text2` | `#FF484848` | `#FFC8C8C8` | Secondary text. At least 5:1 on every surface. |
| `text3` | `#FF6E6E6E` | `#FF929292` | Hints and captions. At least 3:1 on every surface, 4.5:1 on `page` and `card` in light. |
| `fg` | `#FF111114` | `#FFFFFFFF` | Icon and mark colour, primary button fill. |
| `onFg` | `#FFFFFFFF` | `#FF111114` | Label on `fg`. |
| `on` | `#FF1C1C1C` | `#FFF2F2F2` | The "on" pill: selection, active filter, switch track. |
| `onOn` | `#FFFFFFFF` | `#FF000000` | Text and icons on `on`. |
| `thumb` | `#FFFFFFFF` | `#FFFFFFFF` | Slider thumb. |
| `danger` | `#FFB23A2B` | `#FFD07A6A` | Error status. Text on `card`: 5.8:1 light, 5.9:1 dark. |
| `warn` | `#FF8C6A10` | `#FFD6B25E` | Warning status. 4.9:1 light, 9.1:1 dark on `card`. |
| `ok` | `#FF3E7A2B` | `#FF8FB07A` | Success status. 5.1:1 light, 7.6:1 dark on `card`. |
| `info` | `#FF2B63C4` | `#FF6FA8FF` | Review and information status. 5.6:1 light, 7.7:1 dark on `card`. |
| `accentRed` | `#FFD71921` | `#FFD71921` | Mono & Red accent. Same value in both themes. |
| `accentInk` | `#FF17150F` | `#FF17150F` | Label on a light accent fill. |
| `accentPaper` | `#FFFFFFFF` | `#FFFFFFFF` | Label on a dark accent fill. Also the base of `accentForText`. |
| `scrimDialog` | `#59000000` | `#59000000` | Dim behind dialogs and sheets (35% black). Fixed. |
| `scrimMenu` | `#38000000` | `#38000000` | Dim behind menus (22% black). Fixed. |
| `scrimPhoto` | `#8C000000` | `#8C000000` | Chip over a photo or a thumbnail (55% black). Fixed. |
| `scrimStrong` | `#CC000000` | `#CC000000` | FPS counter background (80% black). Fixed. |
| `onScrim` | `#FFFFFFFF` | `#FFFFFFFF` | Text on a fixed scrim. Fixed. |
| `shadow` | `#66000000` | `#66000000` | Drop shadow of floating surfaces (40% black). Fixed. |
| `maskOpaque` | `#FF000000` | `#FF000000` | Opaque colour used only as the alpha mask of a fade. |

Fixed tokens have the same value in both columns.

Tokens marked "Fixed" are the same in both themes on purpose: they sit over
photos, previews or the FPS counter, which do not change with the theme.

### Palette and NothingColors

`Palette` (`lib/app/theme.dart`) and `NothingColors` (`lib/widgets/liquid_glass.dart`)
are thin accessors of the same values. They read `AppState` and exist for code
without a `BuildContext` (painters, one-off helpers). Their public names did
not change.

Where the two old classes disagreed, the design system keeps one value:

- `card`: `NothingColors.card` (dark `#141414`) replaces `Palette.card` (dark `#1C1B20`). `Palette.surface` maps to the same token.
- `raised`: `NothingColors.raised` (dark `#1C1C1C`) replaces `Palette.raised` (dark `#26262B`).
- `text3` light: `#6E6E6E`, darker than the old `#777777`, to reach 4.5:1 on `card`.
- `danger`, `ok`, `warn` are no longer `const`; they follow the theme.
- `Palette.bg` is now the token `page`, pure black in dark (it was `#0B0B0D`).

## Spacing, radii, type and motion

These scales are defined in `design_tokens.dart`. Existing layouts keep their
own values for now; new code should use the scales.

| Scale | Values (logical px) |
| --- | --- |
| `AppSpace` | xxs 2, xs 4, sm 8, md 12, lg 16, xl 24, xxl 32 |
| `AppRadius` | xs 6, sm 10, md 14, lg 20, card 24, xl 28 |
| `AppType` | caption 11, label 12, body 14, bodyLarge 15, title 22, pageTitle 30, display 32 |
| `AppMotion` | fast 150 ms, medium 250 ms, slow 400 ms |

Font weights and letter spacing stay with the text theme in `theme.dart`.
Curves stay at the call sites.

Two surfaces take padding by default, and they differ on purpose:

- `Glass` (panels, bars, sheets content) pads `AppSpace.lg` (16).
- `Tile` (solid cells of long grids, where the cell is small and dense) pads
  `AppSpace.sm` (8).

Use `Glass` for anything outside a grid. Use `Tile` only for grid cells, and
pass its padding explicitly when a cell needs more room.

## Usage rules

1. In a widget `build`, read colours with `context.tokens`. The lookup depends on
   the theme, so the widget rebuilds when light or dark changes. Widgets that
   are `const` and read a static accessor do not rebuild on their own.
2. Code without a `BuildContext` may use `Palette` or `NothingColors`.
3. Use a status colour (`danger`, `warn`, `ok`, `info`) only for status. Use
   `on` for selection and the normal state. Do not use `accentRed` for selection.
4. Text needs its contrast: primary text 4.5:1, secondary and tertiary 3:1, on the surface it sits on.
5. Any scrim, shadow or chip that sits over a photo uses a fixed token, not a theme token.
6. Do not write a colour literal in `lib/`. The test rejects `Colors.white`,
   `Colors.black` (and `black54`, `white70`, ...) and `Color(0x...)` outside the allow-list.

### Do and do not

| Do | Do not |
| --- | --- |
| `color: context.tokens.text` | `color: Colors.black` |
| `decoration: BoxDecoration(color: context.tokens.card)` | `color: Color(0xFF1C1C1C)` |
| `const TextStyle(...)` only when the colour is not a token | `const TextStyle(color: Palette.text)` (a getter is not const) |
| `AppTokens.dark.scrimPhoto` for a chip over a photo | a theme token for a chip over a photo |
| `context.tokens.handle` for a sheet grab handle | `NothingColors.tertiary` (too light on a light sheet) |

## Allow-list

These files may contain colour literals. The test `test/design_tokens_test.dart`
reads the list. Every entry is art or a picker, not chrome.

| File | Reason |
| --- | --- |
| `lib/app/design_tokens.dart` | The token values themselves. |
| `lib/widgets/color_picker.dart` | The picker's swatch ring, gradients and hex field are white and black by definition. |
| `lib/workspace/preset_thumb.dart` | Preset sample artwork: the red sample icon is part of the picture. |
| `lib/services/extra_contact_sheet.dart` | Exported contact-sheet image on a fixed background. Not on-screen UI. |
| `lib/widgets/home_preview.dart` | Simulated phone home screen with its own fixed wallpapers. |

`Colors.transparent` is not a colour and is not checked.

## Adding a token

1. Add a field to `AppTokens` in `lib/app/design_tokens.dart`, with a
   constructor parameter, a `required this.name` entry, and a `lerp` line.
2. Give it a value in `AppTokens.light` and a value in `AppTokens.dark`.
   Check its contrast if it is text or a status colour.
3. Add it to `_fieldsOf` in `test/design_tokens_test.dart`.
4. Run `py -3.10 tool/gen_design_tokens.py` and then the test file.
5. Add a row to the table above.

## Consistency rules
Screens take their sizes from the scales above, not from literal numbers.
`test/design_consistency_test.dart` scans `lib/` and fails when:
- a `BorderRadius.circular` or `Radius.circular` literal is not in `AppRadius`
  (6, 10, 14, 20, 24, 28). Two kinds of value are geometry and pass: hairlines up
  to 4 px (bars and progress marks) and pills or circles from 40 px up (`999`).
- a `fontSize` literal is below 11 or not in `AppType` (11, 12, 14, 15, 22, 30, 32).
- a `duration:` animation parameter is not in `AppMotion` (150, 250, 400 ms).
  Timers, debounce and `Future.delayed` are engine timing and are not scanned.
- an `EdgeInsets` constructor (`all`, `symmetric`, `fromLTRB`, `only`) in
  `lib/screens`, `lib/widgets` or `lib/workspace` has a bare literal argument
  that is not on `AppSpace` (2, 4, 8, 12, 16, 24, 32; 0 is allowed).
- any code reads `appearance.radius`. The "Corner radius" setting is gone.
- a screen or widget sets `minimumSize`, `fixedSize` or `maximumSize` on a button
  (only `n_components.dart` and `theme.dart` may).
- a scroll view in `lib/screens`, `lib/extras`, `lib/workspace` or `lib/widgets`
  does not use `dockPadding` or `GlassInsets` and is not in `_scrollExempt`.

Expressions are not scanned (for example `AppSpace.lg + 4` or `12 + bottom`),
and painter geometry is not scanned either. Use `AppSpace` in new code.

### Corners
The corner radius setting was removed, so corners come only from the scale:

| Surface | Radius | Token |
| --- | --- | --- |
| Cards: tiles, settings groups, step cards, pack cards | 24 | `AppRadius.card` |
| Rows and chips inside a card | 14 | `AppRadius.md` |
| Sheets (top corners) and dialogs | 20 | `AppRadius.lg` |
| Floating bars, toasts, snack bars, menus, dropdowns, progress strip | 28 | `AppRadius.xl` |
| Inputs (every TextField, from `inputDecorationTheme`) | 10 | `AppRadius.sm` |
| Buttons | pill (`StadiumBorder`) | — |

### Cards and paddings
A card has the radius `AppRadius.card` (24) and a background of the `card`
token. The target is 8 to 10 dp between cards and 12 dp of inner padding (14
when the card has a title). `Glass`, `Tile`, `LiquidGlass` (solid) and the
settings and step cards default to the 24 radius. Most cards still pad with
`AppSpace.lg` (16); moving them to 12 is the open part of the card item, see
`docs/UX_PASS.md`.

### Buttons and components
The three standard controls live in `lib/widgets/n_components.dart`. Colours
come only from the theme tokens, so they follow light and dark mode:
- `NPrimaryButton`: a 52 dp pill filled with `on`, label and icon in `onOn`,
  15 semibold. At most one per card or screen.
- `NSecondaryButton`: a 48 dp pill filled with `control`, a 1 dp `tertiary`
  outline, label in `text`, 14 medium.
- `NToggleTile`: a full-width row (56 dp minimum) with an optional 36 dp icon
  box (`control`, radius 10), a one-line title, an optional one-line subtitle in
  `text3`, and a `Switch`. The whole row toggles, with haptics. `SettingSwitch`
  is a thin wrapper over it.
- `NSegmented<T>`: every exclusive choice (two to four segments). A 44 dp pill in
  `control`, the chosen segment filled with `on`, labels 14 w600. The tap area
  is 48 dp. A null `onChanged` disables it. Segments take an optional `key`.
  `SegmentedButton`, `ToggleButtons` and `CupertinoSegmentedControl` are not used.
  Multi-select filters stay `ChoicePill` / `ChipSurface`.
- Labels use `NFitLabel`: one line, scaled down to fit, and cut with "..." only
  below 80% of the font size. A German or French label at text scale 1.3 never
  breaks mid-word.

The theme (`buildTheme`) gives plain `FilledButton`, `OutlinedButton` and
`TextButton` the same pill shapes and heights (52, 48, 48). Screens do not set
`minimumSize`, `fixedSize` or `maximumSize` on a button. Round icon-only buttons
use `IconButton` with the 48 dp touch size.

### One side margin
Every top-level block of a page (cards, grids, search row, full-width buttons,
section headers, the page header) starts and ends `kPageGutter` (16 dp) from the
screen edge. Inner content of a card uses its own 12 to 16 dp padding. A
grid's outer columns sit on the same gutter as the cards.
`test/page_gutter_test.dart` pumps the main screens at 360x780 and 411x900,
collects the global left and right edge of each top-level block and fails when
an edge is more than 1 px off the gutter. Its allow-list (`_allowList`) holds the
exceptions with reasons: the nav pill and toasts. Screens that need the native
engine or app paths at start (Settings Pack and System) are not pumped there.

### Ratchets (`test/design_consistency_test.dart`)
Raw `Switch` rows, raw `FilledButton` / `OutlinedButton` / `ElevatedButton` /
`IconButton.filled`, and off-scale `SizedBox` sizes are counted per file. A file
may keep its listed count (`_switchBaseline`, `_rawButtonBaseline`,
`_sizedBoxBaseline`) and no more. When a file is migrated, lower its number.
Segmented controls have no ratchet: any `SegmentedButton`, `ToggleButtons` or
`CupertinoSegmentedControl` outside `n_components.dart` fails.

### Floating bar and the dock
The bottom bar is always open (no folding into a round button). Every scrolling
body (list, grid, scroll view) takes `dockPadding(context)` from
`lib/widgets/common.dart`: 16 dp sides, 12 dp top, and a bottom of the full bar
stack at the chosen size plus the system inset (`NavMetrics.stackH` + 20 dp of air;
at the default size that is 88 dp). The full pill counts, never the compact one.
A selection bar takes the pill's slot, so it needs no room of its own. The shell's
`GlassInsets` height (`NavMetrics.stackH` + inset) is the floor. Test: `test/dock_clearance_test.dart`,
`test/bottom_bars_test.dart`.

### Bottom bars
Nothing gallery style, phones only (the rail on wide screens is unchanged).
Never two bars stacked: no action chip floats above the nav pill. Studio actions
live in the header row ("..." opens the Altro menu); the Icons tab actions scroll
inside the content; a selection bar takes the nav pill's slot (`navSwapped`).
- Nav pill (`NavPill` in `lib/app/nav_pill.dart`): centred, five tabs (Studio,
  Icons, Widget, Extras, Settings), 268 dp wide at the default size (five 52 dp tabs
  and 4 dp inner margin), 56 dp high, radius half the height, 12 dp above the system
  inset. Icons only, 22 dp.
  Each tab keeps its label as tooltip and semantics. Fill `navPill` behind a 32
  sigma blur, a very soft shadow, and no border or outline at all.
- Compact: once a list is scrolled past 24 px the pill scales to 0.92 around its
  bottom centre (`AnimatedScale`, `AppMotion.fast`). Its layout box stays full size,
  so `dockPadding` and the lists never move. Animations off: it jumps.
- Active tab: a 44 dp disc in `fg` at 16 % alpha behind a full-contrast, filled
  icon. Idle icons are outlined in `text2`. The disc slides in `AppMotion.fast`,
  and jumps when animations are off.
- Jump pair: two 44 dp glass circles above the pill's trailing end, 8 dp apart,
  up (`nav-scroll-top`) and down (`nav-scroll-bottom`). Fade only.
- Selection bar (`ActionBar`, `FloatingBarSlot` in `lib/widgets/liquid_glass.dart`):
  56 dp high, centred, hugs its content (never wider than the screen minus 32 dp).
  While `navSwapped` is true the pill fades out and the bar sits in its slot;
  otherwise the bar sits 12 dp above the pill.
- Constants (the 1.0 sizes, in `lib/app/nav_metrics.dart`): `kNavPillH` 56,
  `kBarGap` 12, `kNavTab` 52, `kNavTopSize` 44. In `lib/widgets/liquid_glass.dart`:
  `kActionBarH` 56. In `lib/app/nav_pill.dart`: `kNavCompactScale` 0.92.
  In `lib/app/nav_scroll_top.dart`: `kNavJumpGap` 8.
- Bar size: Settings > Appearance, "Navigation bar size", a slider from 80 % to 125 %
  (steps of 5 %, default 100 %) with a live preview pill on a small card. It is
  `Appearance.navScale` (JSON key `navScale`, clamped, a missing key keeps the current
  value, in the settings backup). Every size comes from `NavMetrics(scale)`: pill
  height, tab width, disc, icon, the gap above the inset, the radius and the jump
  buttons. Only the pill and its bars change, never the text. At 125 % the tabs shrink
  so five tabs keep 16 dp to each edge at 360 dp (`NavMetrics.tabWidthFor`). A size
  change glides over `AppMotion.fast`, or jumps with animations off, and ticks once per
  step. Never read `kNavPillH` or `kBarGap` directly in a bar: use `NavMetrics.current`.
- Pinned bars (Shape Studio, Wallpaper, AI generator, style sheet) take
  `dockPadding` or `GlassInsets`, never a literal height.

Modal sheets, popups and pushed full-screen routes open above or cover the bar,
so they are exempt. The exemptions are listed in `_scrollExempt` in
`test/design_consistency_test.dart`, each with its reason.

Allow-list (keep it short, every entry needs a reason):
| File | Rules | Reason |
| --- | --- | --- |
| `lib/app/design_tokens.dart` | all | The scales themselves. |
| `lib/workspace/workspace_view.dart` | radius, type, motion | Icon Studio canvas host, left as it was on request. A follow-up can move it to the scales. |
| `lib/screens/pack/pb_cut_editor.dart` | radius, type | Cut editor canvas with its own painters, not chrome. |

Scroll-view exemptions are in `_scrollExempt` (`design_consistency_test.dart`).
Button size exemptions: only `lib/widgets/n_components.dart` and `lib/app/theme.dart`.

### Rows, chips and dialogs
- Pages: `pageWithHeader(context, title, body)` (`lib/widgets/common.dart`) is the
  one page frame: a `LargeHeader` with back, gutter `kPageGutter` (16), no AppBar.
  Every screen and Extras page uses it.
- Rows: a list row is at least `kRowMinHeight` (56). A `ListTile`, `SwitchListTile`
  or `CheckboxListTile` sets `minTileHeight: kRowMinHeight`. A custom `InkWell` row
  is wrapped in `ConstrainedBox(minHeight: kRowMinHeight)`. No page sets a row
  height below `kTouchMin` (48). Test: `design_consistency_test.dart`.
- Chips and pills: drawn `kChipHeight` (32). `ChipSurface` draws the pill; with
  `onTap` its touch area is `kTouchMin` (48). `ChoicePill` (filter, tab, choice)
  is built on it. A badge uses `ChipSurface` without `onTap`. Material `Chip`
  widgets are not used.
- Dialogs: `AppDialog` is the only dialog shape: radius `AppRadius.lg` (20),
  padding `AppSpace.xl`, title and body from `UiText.dialogTitle` and
  `UiText.dialogBody`. Buttons go in one row, the safe choice first, the
  confirming one last, right-aligned. `confirm(..., destructive: true)` makes the
  confirming button the danger colour. Use it for every delete, remove, reset,
  clear and replace. Test: `design_consistency_test.dart` (no `AlertDialog(` outside `AppDialog`).

## Files

- `lib/app/design_tokens.dart`: the source.
- `lib/app/theme.dart`: `Palette` and `buildTheme`, which attaches `AppTokens` as a theme extension.
- `lib/widgets/liquid_glass.dart`: `NothingColors` and the glass widgets.
- `docs/design_tokens.json`: generated copy for publishing.
- `tool/gen_design_tokens.py`: the generator.
- `test/design_tokens_test.dart`: source scan, contrast, rebuild and JSON checks.


## Additions (2026-11-26)

- Wallpaper palette tokens: kNothingBlack, kNothingRed, kNothingCharcoal, kNothingWhite,
  kNothingGreyDark, kNothingGreyLight, kNothingWallpaperPalette (lib/app/design_tokens.dart).
- Wallpaper swatches are 48 dp touch targets.
- Reference mini-card (AI generator): radius 12, padding 8, 44 dp thumbnail.

### Text fields (one look)
`inputDecorationTheme` in `lib/app/theme.dart` is the only definition: fill `control`,
10 dp radius, 1 dp `tertiary` outline, `text2` outline when focused, `text3` hint, padding
14 x 12. Screens pass labels, hints, icons and suffixes only. `test/input_decoration_test.dart`
fails on a border, fill, padding, density or hint style set in an `InputDecoration(`.

## Notifications

One notice at a time, shown by `ToastHost` (`lib/widgets/toasts.dart`) and called with `showMsg` / `showErr` (`lib/widgets/common.dart`).

- Shape: a pill, fill `context.tokens.toast` with a 24 sigma blur, no border, radius 22, min height 44, max width 85% of the screen, centred.
- Position: 12 dp above the nav pill (`Toasts.bottomInset`), and 12 dp above the action bar as well when a `NoticeLift` (the `FloatingBarSlot`) is on screen. Above the keyboard when it is open.
- Text: one line, 14 w500, shrinks to 80% at most, then an ellipsis. Errors too: the exception text is never inline, it sits behind `Details`.
- Glyph: 18 dp. Success is a check in the accent (`Palette.selection`), warning and error an exclamation (`warn` / `danger`), neutral has none.
- Motion: 150 ms fade and an 8 dp rise (`AppMotion.fast`); instant when animations are off.
- Lifetime: 2.2 s for a plain notice, 4 s with a button, 5 s for an error. A swipe down or sideways removes it.
- Errors: `showErr(context, e, reason)` shows the short reason (default "Operation failed") and, behind "Details", the exception in a small `AppDialog`.
- Semantics: a live region with the message as its label.
- Rules for what gets a notice, and the audit of every call, are in `docs/NOTIFICATIONS.md`.

## Icon pack app (N-Studio Pack)
The app inside each generated pack lives in `iconpack_template/` and is compiled into `assets/iconpack_base.apk` and `assets/iconpack_base_night.apk`. It uses the same values as the app: `res/values/colors.xml` (day) and `res/values-night/colors.xml` (true black page), written from the tokens above. Its layout is code in `MainActivity.java`: title 32 in the Nothing serif, search pill 48 dp on `card` with no border, chips 44 dp with `on` for the selection, cards 24 dp on `card` with no outline, body 14, caption 12. Content descriptions come from `res/values*/strings.xml` (six languages). After a change, rebuild both bases with `python tool/make_base_apk.py` and `python tool/make_base_apk.py --night`.

### Menus (`lib/widgets/menu_sheet.dart`)

- `showMenuSheet<T>(context, title:, rows: (sheet) => [...])`: the one menu. A glass sheet with a title, a grabber, and a scrolling body. A row pops its value with `Navigator.of(sheet).pop(value)`.
- `MenuSection(title)`: a group header (`NSectionHeader`). Put destructive rows last, in their own section.
- `MenuRow(icon:, title:, subtitle:, onTap:, destructive:, selected:, badge:, trailing:)`: min 56 dp, a tonal disc with the icon, a verb title, a one-line subtitle (on a disabled row, the reason), and a trailing chevron, check, count or control. `onTap: null` disables it.
- `showGlassMenu` keeps its signature for the callers and opens a `MenuSheet`; new code uses `showMenuSheet` directly.
- No `PopupMenuButton`, `PopupMenuItem` or `showMenu` in `lib/`, and `showModalBottomSheet` only in the sheet host or an allowlisted content sheet. `test/menu_scan_test.dart` holds this, and that every icon-only button has a tooltip.
- Button wording for menus: Save (folder, ZIP, project), Share (the phone's share sheet), Clean (processing), Remove (from the list, destructive), Cancel for the dismiss action.

## Additions (2026-11-27)
- **Menu sheet anatomy** (lib/widgets/menu_sheet.dart): title 22 dp bold (`UiText.sheetTitle`), optional count chip (`t.control` fill, text2), section header 14 dp semibold text2 (12 above, 4 below), row min 56 dp, subtitle 14 dp text2. The same for every menu.
- **Scroll fade** (lib/widgets/scroll_fade.dart): `kScrollFadeH` is 24 dp, a gradient from `t.page` (solid) to transparent. Use `ScrollFadeTop` / `ScrollFadeBottom` in a Stack; do not write a new gradient.
- **Disabled colours**: a disabled primary label is `t.text3` on `t.control`. The label colour is never fixed to `onOn`, which would stay black. Contrast is at least 3:1 (text3 on control: about 4.0:1 light, 4.7:1 dark).
- **Before/After**: two clipped layers, each with its own backdrop (checker plus wallpaper). No tags over the images.
- **Sheets**: `showAppSheet(maxFraction:)` caps the height. A sheet with a bar under its content has no extra bottom room.
