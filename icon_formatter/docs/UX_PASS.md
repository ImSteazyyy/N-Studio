# UX pass: structural revision, block 1

## Done

- **Folded bar removed.** The bottom bar is always open. The round button that
  appeared bottom-left while scrolling is gone, with its fold timeline.
  Removed: `lib/widgets/barfold_geometry.dart`, `test/barfold_test.dart`, the
  scroll listener and fold state in `lib/app/shell.dart`, the `folded` and `fold`
  parts of `GlassInsets`, the folded layout of the action bar
  (`compactPrimary`, `compactLeading`, `compactPrimaryAction`) and the folded
  position of the jump buttons (`JumpButtonsSlot.foldedBottom`).
- **AI key entry moved to the header.** The key button of the Gemini page is the
  top-right `corner` of its `LargeHeader` (`pageWithHeader(..., corner:)`). The
  key status row on the page still opens the same sheet.
- **Corner radius 24 for cards.** `AppRadius.card` is added. `Glass`, `Tile`,
  solid `LiquidGlass`, `SettingsCard`, `StepCard`, the settings cards and the pack
  cards use it. Rows and chips inside cards keep their radii.
- **Dock padding.** `dockPadding(context)` in `lib/widgets/common.dart` is used by
  the Extras hub, the six Extras pages and both settings lists. The bottom
  clearance is 110 dp plus the system inset, or the shell height when larger.
- **Buttons.** `lib/widgets/n_components.dart` adds `NPrimaryButton`,
  `NSecondaryButton` and `NToggleTile` (plus `NFitLabel`). The theme sets the pill
  heights for plain buttons. Per-call `minimumSize` overrides were removed from
  15 buttons (gemini page, empty guide, Studio and Icons action bars, shape
  studio, widget studio).

## Studio top zone and the shared progress card

- **Preview card (phone Studio).** `StudioPreviewCard` in
  `lib/workspace/studio_top_zone.dart`: an 84 dp Before/After square on the left.
  The Before/After tags show only while the divider is dragged (`BeforeAfter`
  takes `tags: false`). The right column has the icon name on one line, the file
  (`it.rel`) on one line, and a status chip (Cleaned, Needs a look, Original kept)
  beside it. Zoom, save and more are 40 dp icon buttons with a 48 dp touch area.
  The technical line (size, method, confidence) is gone from the card.
- **Processing.** `SlimProgressCard` in `lib/widgets/slim_progress_card.dart` is
  one component for Studio and the Icons tab: 56 dp high, radius 24, one line that
  shrinks rather than cuts, a 4 dp bar, and an icon-only 40 dp Cancel. It leaves
  three seconds after completion unless there are errors (then Details). Studio
  and the pack Icons tab place it in the column above the cards, never over them.
- **Search row.** One 52 dp row pinned at the top of the grid (`SolidSearchHeader`)
  on the page colour, with a 1 dp hairline below, so no tile shows behind it. The
  sort and filter control is a 48 dp circle beside the field.
- **Floating jump buttons removed, then restored as a pair.** The old
  `ScrollJumpButtons` and `JumpButtonsSlot` stay deleted. The new pair sits above
  the nav pill's trailing end: up (`nav-scroll-top`) past 120 px, down
  (`nav-scroll-bottom`) while more than 120 px remain on a list longer than two
  screens. Both fade (no layout jump), are driven by `ScrollNotification` and
  `ScrollMetricsNotification` in `lib/app/shell.dart`, and reset on a section
  change. The rule is `jumpButtonsFor` in `lib/app/nav_scroll_top.dart`.
  Down goes to the end with `AppMotion.medium`, or jumps when the list is more than
  six screens away or animations are off.
- **Extras is a bottom tab.** It was a Settings row; it now sits between Widget and
  Settings, with no back arrow (`ExtrasRoutePage(embedded: true)`). The Settings
  row and its category are gone.
- **Texts.** New strings `studioStatoPulita`, `studioStatoVerifica` and
  `studioStatoOriginale` in six languages. The progress line reuses the existing
  "Processing", "Done" and "Cancel" texts.

## Pinned search, one solution

- **The Icons tab search is the Studio search.** `SliverPinnedSearch` is deleted.
  The Icons tab pins a `SolidSearchHeader` (an opaque band in the page colour,
  52 dp row, 1 dp hairline below) around `AppSearchField`, so rows no longer show
  translucent behind the field.
- **No frosted pill.** `AppSearchField` is a flat field with the theme look and,
  when a sort or filter is offered, a 48 dp control-fill circle beside it.
- **No stroke at rest.** `inputDecorationTheme` has no border or enabled border;
  the focused field keeps its line in `text2`. This applies to every text field
  in the app (all are filled, so they stay separated). `input_decoration_test`
  pins the new look.
- **Tests.** `test/pinned_search_test.dart`: at 360x780, text 1.0 and 1.3, light
  and dark, the band is opaque (alpha 1), spans the screen width, the first row
  starts below it when unscrolled, and rows scrolled under it are covered.

## Not done

- **NToggleTile has no call sites yet.** The widget and its test exist. The
  settings switches still use their own rows, so they can move to it next.
- **Card padding (item 2, open part).** Cards take the 24 radius, but most still
  pad with 16 dp (`AppSpace.lg`) and their spacing is not yet 8 to 10 dp. Only the
  pack card moved to 12 dp.
- **Dock check for the Studio page.** `test/dock_clearance_test.dart` covers
  Settings and the Icons tab with enough rows to scroll. The Studio page has no
  automated check yet: its empty state does not scroll, so the check would prove
  nothing. Its bottom clearance is set in code (`under + 136`).
- **Helper text removal (item 5).** No helper sublines were removed in this block.
  The examples in the brief ("Choose the pack in the launcher" and similar) are
  button labels or are used by tests, so each needs a copy review first. The
  candidates found so far: `pbSoloPosizione` (no code uses it), `dpScegliManuale`
  (a button label), `xtInspPick` (a button label), `dpSoloInstalla` (a button label).
- **Migration of all raw buttons.** About 170 `FilledButton`, `OutlinedButton`,
  `TextButton` and `ElevatedButton` calls without size overrides still use the
  theme. Only a few were moved to the new components.

## Icons and Studio (blocks 3 and 4)
### Done
- **Icons: coverage badge.** The third card ("245 of 245 apps have an icon") is
  gone. Its count is a pill `n/total · p%` in the title row of the first card
  (`StepCard.badge`, `_coverBadge` in `pb_screen_sheets.dart`); a tap still shows
  only the apps without an icon.
- **Icons: 42 dp buttons.** `ToolButton` takes `height` (default 48, unchanged
  elsewhere); the Icons tab passes 42.
- **Icons: export card.** One full-width column, 10 dp apart: `NToggleTile` for
  Dynamic Clock and Light and dark icons, `NSecondaryButton` for the plate,
  `NPrimaryButton` for the export, `NSecondaryButton` for Home preview. No switch
  shares a row with a button, and the helper line under the plate button is removed.
- **Icons: quick actions.** `NPrimaryButton` (Install and apply) and
  `NSecondaryButton` (Restore previous pack) in a column. The restore uses the
  existing `devicePackRestore` and asks for confirmation first.
- **Studio: one header row.** Title, "+ Add", "Stile" and a compact 38 dp Process
  button share one 52 dp row (`_phoneHeader`). Long press swaps that row for the
  selection bar (`_selectionHeader`, same 52 dp), so the grid does not move.
- **Studio: no floating start pill.** The start button left the floating bar, which
  keeps only "Altro".
- **Studio: progress card.** It leaves 3 s after a finished or cancelled batch (was 6 s).
- **Studio: preview.** The phone preview card is 104 dp high, with an 84 x 84
  Before/After box and one-line text.
- **Studio: no status dots on the grid.** The tooltip and the preview keep the status.
- **Icon style sheet.** One scroll view for the whole sheet; the example styles are
  a 3-column grid (two rows for the six built-in looks).
### Not done or to verify on the emulator
- The Android-only parts of the Icons header (coverage pill, Shizuku card) cannot
  run on the host test device; the 40% check runs the desktop variant of the card.
- The selection bar and the grid top offset are not measured by a widget test; the
  check is on the emulator.
- The Studio counter ("n of N ready") was not found as a separate string; the
  progress line counts the deduplicated list.



## Pass of 2026-11-26 (blocks 6 and 7)

- Settings > Processing: remove.bg removed. Two cut-out choices: Hybrid Smart (recommended)
  and Full Local AI. Engine details (model list, thresholds, mask test) only in developer mode.
- Extras moved out of System: its own row below Icons on the Settings home.
- Wallpaper Generator: real painter (solid, linear with angle, radial on black, dot matrix),
  Nothing quick palette, live preview at phone proportions, set as wallpaper (home, lock, both)
  through the native channel, Save PNG.
- AI generator: one row for style chips (scrolls sideways), candidates 1 to 4 on one row,
  reference mini-card, Generate above the keyboard.
- QR code 220 dp.
- Still open: the Shape Studio, Smart Dock, Pack Inspector and Icon Suggestions polish pass.
  Partly done in the final cleanup below.

## Final cleanup (2026-11-26)

- **Done:** one text field look. `inputDecorationTheme` in `lib/app/theme.dart` (fill
  `control`, 10 dp radius, `tertiary` outline, `text2` when focused, `text3` hint). The
  per-field decorations were removed: search fields (`searchFieldDecoration`), the
  slider edit field, the hex field, the ignored-apps search, the QR and inspector fields,
  the shape name dialog. `test/input_decoration_test.dart` scans `lib/` and fails on a
  border, fill, padding or density override in any `InputDecoration(`.
- **Done:** Shape Studio reset and apply buttons are `NSecondaryButton` and
  `NPrimaryButton`. Pack Inspector pick button is `NPrimaryButton`.
- **Done:** Settings > Backup "Save project" passes `sources: nipSourcesOf(items)` (through
  `AppState.projectItems`, set by the Studio), so `foregrounds/` and `icons/` are written.
  Items with a package are now keyed by package in the project; the old filter that left
  them out is gone.
- **Done:** `ExportService.stage` no longer takes the size argument (always the 512 px master).
- **Done:** `ux3a_polish_test` expects the clean batch to leave after 3 s.
- **Partly:** Smart Dock, Icon Suggestions and the remaining Shape Studio dialogs keep
  their own buttons. Gaps and card paddings were not measured on a phone.
- **Not done:** the dead `S.dimensione`, `S.dimensioneIcona` and `S.dimensioneSub` strings
  stay, because `test/l10n_test.dart` lists them as required keys.
- The search pill now shows the theme field (a rounded field inside the frosted pill).
  Check it on the phone.

## QA7 fixes (2026-11-26)

Status per item of `D:/Claude/perf-test/qa7/QA7_REPORT.md`. Host tests only; the phone
checks are listed in `docs/REVISION_2026-11-26.md`.

- Round "more actions" at phone width: now a square 48 dp item in the bar (`ActionBar`).
  Test: `test/studio_bars_test.dart`.
- Shape Studio actions above the dock (`dockPadding`). Test: apply button ends above the bar.
- Studio list lost: the Studio controller is now one instance for the app's life
  (`StudioScreen.controller`); the language change rebuilds the app and used to drop it.
  The list is saved to `studio.json` (debounced, temp file and rename) and restored at start,
  dropping items whose source file is gone. Sources are copied into `studio_inputs`.
  Tests: `test/studio_store_test.dart` (round trip, missing source, damaged file, language change).
- Studio header: title shrinks instead of "Stu...", Add and Stile are icon-only with tooltips.
- Shape tiles: 72 x 88, thumbnail 56 dp filled and stroked, one-line labels shrunk to fit.
- Icons step title: two lines at large text, never cut.
- Preset chooser: three columns, six looks in two rows.
- Icon style sheet: `belowStatusBar: true` (not covered by a host test: it needs app defaults).
- Studio selection bar: "N selected" count shrinks to fit; actions are icons with tooltips.
- Icons selection: "N selected" text; a tap on Process while a batch runs says so.
  The root cause of the QA report's "no batch started" was not reproduced on the host.
- Wallpaper: Set and Save are in a bar above the dock.
- Version: `kAppVersion` in `lib/app/app_version.dart`, checked against pubspec.yaml.
- Not done: the floating search ghost edge (item 12), and the Studio header and Process
  checks as widget tests.

## Compact bottom bars (Nothing gallery style)
- Nav: a centred, compact pill of three icons (236 x 64 dp, radius 32, 12 dp above the
  system inset), frosted and hairline-outlined. The active tab sits on a 52 x 44 disc that
  slides in 150 ms (off with animations off). Labels stay as tooltips and semantics.
  Code: `lib/app/nav_pill.dart`, `lib/app/shell.dart`.
- Action bar: 52 dp, centred, hugs its content, 12 dp above the pill. Without a primary
  button it is one square icon item. Code: `ActionBar` and `FloatingBarSlot`
  (`lib/workspace/workspace_view.dart`, `lib/widgets/liquid_glass.dart`).
- Spacing: `dockPadding(context)` is 96 dp plus the inset; `actionBar: true` adds 64 dp.
  The selection bar in Pack builder uses `actionBar: selecting`. The grid's bottom padding
  in Icons is `under + 96`.
- Tests: `test/bottom_bars_test.dart` (360x780 and 411x900, text 1.0 and 1.3, light and
  dark: centred pill under 70% width, three 48 dp+ labelled tabs, highlight follows the tab,
  action bar hugs and clears the pill, dock values). `test/dock_clearance_test.dart` and
  `test/studio_bars_test.dart` now use the 76 dp bar height.
- Not done or to check on the phone: the disc colour in dark mode (`card`) is subtle on the
  frosted pill; the grid's bottom padding (`under + 96`) and the Pack selection jump-button
  offset (74 dp) need a look on a real device.

## Notifications (in-app and Android)

- The notice is a compact pill above the bottom bars, one line, with a check or exclamation glyph; the full-width glass pill with a hairline is gone.
- Messages that repeated the screen (progress done, a list that grew, a toggle that changed, a pack opened or restored) are removed. Long sentences are shortened in all six languages; version numbers are dropped from the notice.
- Errors show a short reason in red for 5 s; the exception sits behind "Details".
- Android: the batch-finished notification is titled `N-Studio` with a short line ("N icons ready"); the pack-ready and auto-sync notifications are shorter.
- Audit table: `docs/NOTIFICATIONS.md`. Tests: `test/notifications_test.dart`, `test/toasts_test.dart`.
- To check on the phone: the pill against the action bar on a small phone, the Details dialog, and the Android notification texts (no build was run for the Kotlin change).

## Edit icon: lower part

- **Cut-out section.** The editor opens with a `NSectionHeader` titled "Cut-out".
  "Restore automatic" is its right-hand action, disabled until an edit exists.
  The Auto/Erase/Restore and Original/Result switches are `NSegmented`. The
  header hint is one line (`maxLines: 1`); the three `cutHint*` strings are shorter
  in all six languages.
- **Zoom overlay.** Zoom in, zoom out and fit are a vertical stack of 48 dp
  buttons on the canvas' bottom-right corner (`cut-zoom-in`, `cut-zoom-out`,
  `cut-zoom-reset`). The overlay uses the `control` token at 92% opacity.
- **Change and Customise.** One row of two equal `NSecondaryButton`s with a 12 dp
  gap and 16 dp above and below.
- **How the icon looks.** A `NSectionHeader`, then a 2x2 grid of single-choice
  radio cards. Each card is 96 dp high: a 40 dp thumbnail, the title on one line
  (scales down rather than wrapping), and one line below it. The line is a 24 dp
  "Recommended" chip on Automatic, or a short hint on the other cards. The chosen
  card has an accent ring and a check badge on its thumbnail. The hint strings are
  shortened to fit one line in all six languages.
- **Advanced fold.** Collapsed by default (`edit-more`), holding Place and Original.
  It works before an image is picked; only the cards are dimmed.
- **Bottom bar.** Cancel (`NSecondaryButton`) and Confirm (`NPrimaryButton`) share
  a row, 12 dp apart, both 52 dp high, with 16 dp of padding and the safe area
  below. The list ends with a 68 dp padding so the last card clears the bar.
- **Tests.** `test/pack_edit_lower_test.dart` checks each size (360x780, 411x900),
  text scale (1.0, 1.3) and theme (dark, light): the equal row, the 2x2 alignment
  and heights, the chip on Automatic only, the last card above the bar after
  scrolling, and no overflow. `test/pb_cut_editor_test.dart` checks that the zoom
  overlay sits inside the canvas with 48 dp targets.

## Whole-app sweep (side margin, segmented, rows)

Done, with the code changed and a test for each:

- **1. One side margin.** Icons tab: the grid, the section headers, the search
  row and the step cards moved from 24 dp (`AppSpace.xl`) to `kPageGutter` (16).
  Settings: section titles lost their extra 8 dp indent, the category pages'
  headers moved to the gutter, and the Nothing-style card rows use 16 dp inner
  padding (was 24). `test/page_gutter_test.dart` checks 22 pumps: Icons tab (empty
  and with apps), Settings home, Settings appearance, processing, bases, export,
  extras, Extras hub, Bases, Studio (empty), each at 360x780 and 411x900.
  Not pumped yet: Studio with items, Shape Studio, Wallpaper, AI generator, QR,
  Inspector, Suggestions, Smart dock, import review sheet, Icon style sheet,
  Edit icon, the plate and pack sheets, Settings Pack and System (they need the
  native engine at start).
- **2. Segmented switches.** Converted to `NSegmented`: the plate sheet mode, the
  home preview dark / light, the import review mode, wallpaper style (4) and
  target (3), dock slot count, and the AI candidate count (1 to 4). The cut
  editor already used `NSegmented`. The `SegmentedButton` theme in `theme.dart`
  is removed. `NSegmented` takes a null `onChanged` (disabled) and per-segment keys.
  Not converted: the Settings language list (about seven entries, too many for a
  pill row) and the Settings theme / style choice lists.
- **5. Switch rows.** `SettingSwitch` and the three Settings `SwitchListTile`
  rows are `NToggleTile` (haptics on each change). Still raw, counted by a ratchet:
  adjust panel (8), Pack details (2), Pack cards (3), studio colour section,
  bases, ignored apps, option switch row, dock and widget studio checkboxes.
- **8. Scans.** `design_consistency_test.dart`: no `SegmentedButton`, `ToggleButtons`
  or `CupertinoSegmentedControl` outside `n_components.dart`; ratchets for raw
  switch rows, raw Filled / Outlined / Elevated buttons (77 left) and off-scale
  `SizedBox` sizes. Existing radius, type, motion, spacing and dockPadding rules
  stay.

Not done, with the remaining work:

- **3. Section titles.** Only the Icons tab section headers use `NSectionHeader`.
  The Settings groups use `SectionTitle`, which is shared but is not
  `NSectionHeader`. Rows with a "Restore" action still need the header's action slot.
- **4. Raw buttons.** 77 `FilledButton` / `OutlinedButton` / `ElevatedButton` /
  `IconButton.filled` calls remain outside the shared components (ratchet in
  place). Files and counts are in `_rawButtonBaseline`.
- **6. Sublines.** "Shape, colour and plate applied" and "Re-apply the plate"
  are no longer used by any screen (the strings remain in the l10n files).
  "Choose the pack in the launcher" is the label of a real action (it opens the
  launcher picker) in `pb_cards.dart`, so it is kept; relabelling needs a decision.
  A general sweep for restating sublines is not done.
- **7. Vertical rhythm.** Off-scale `SizedBox` literals are ratcheted (15 lines
  today, in five files), not converted.

## Whole-app sweep, second pass (supersedes the counts above)

Test state: `flutter test --concurrency=6` 913 passed; `flutter analyze` 0 errors,
0 warnings (99 info lints, all pre-existing style lints).

- **Raw buttons.** The Filled / Outlined / Elevated / `IconButton.filled` calls
  outside `n_components.dart` and the theme are migrated to `NPrimaryButton`,
  `NSecondaryButton` or `IconAction`. Theme overrides (`*.styleFrom` in a subtree
  theme) are not buttons and are not counted. `dialogConfirmButton` uses
  `NPrimaryButton(destructive: true)`. `NPrimaryButton` gained `busy` (spinner
  in place of the icon) and `destructive`. One left: `ToolButton` in `common.dart`,
  the two-line tool pill of the bars (`NSecondaryButton` is one line). Its ratchet
  baseline is 1.
- **Icon-only.** `IconAction` (48 dp touch, 40 dp disc or a rounded square). Used
  for the Studio start control and the narrow "more" item. Plain `IconButton`
  calls elsewhere are not migrated yet.
- **Switch rows.** Converted to `NToggleTile`: all Settings and Adjust-panel
  `SwitchListTile`s, the Pack autosync and calendar switches, the option switch
  row, and the colour-section recolour switch. Left, in the ratchet (5 lines in
  4 files): the thumbnail multi-select pickers (`CheckboxListTile` in the dock,
  widget studio and ignored-apps sheets) and the "keep inner white" chip pill in
  Pack details.
- **Choices.** Settings theme and background provider, and the Pack interval
  choice (6, 12, 24 h), are `NSegmented`. The Settings language list stays a list
  (about seven entries).
- **Section titles.** `SectionTitle` now renders `NSectionHeader`, so every
  Settings group title is the same component.
- **Off-scale sizes.** 14 of the 15 lines are on the scale now (6 to 8, 10 to 12).
  One remains: a 110 dp spacer in the tour (`setup_screen.dart`), kept until that row
  is redesigned (ratchet baseline 1).
- **Gutter test.** `test/page_gutter_test.dart` has 34 pumps: Icons tab (empty and
  with apps), Settings home and categories (appearance, processing, bases, export,
  extras), Extras hub, Bases, Studio (empty), Smart dock, Suggestions, Wallpaper,
  AI generator, Inspector and Widget studio, each at 360x780 and 411x900.
  Not pumped: Studio with items, Shape Studio, QR (needs a code and the native
  engine), Edit icon, the icon style sheet, the import review sheet, Settings Pack
  and System (native engine at start).
- **Still open.** The sublines pass (item 7) is not finished beyond the earlier
  removals; the Settings language list is a list by choice; the Shape Studio, Edit
  icon, style sheet and import sheet gutter checks are not written.

## Icon style sheet (alignment pass)

Feedback on the phone: uneven rows, a half-width "Edit shape" pill, a helper line
over the apply button, and content running behind the bottom bar.

- **Rhythm.** Sections are 16 dp apart (`AppSpace.lg`), items inside a section 8 to
  12 dp apart. The sheet title, the "Choose a style" card and the panel share one
  16 dp side gutter.
- **One segmented control.** `NSegmented` (`widgets/n_components.dart`): 44 dp
  pill in the `control` token, the chosen segment in `on`, labels 14 dp w600,
  equal widths. Used for Original / Lucent / Preset and Dark / Light.
- **One section header row.** `NSectionHeader`: 40 dp row, title on the left, an
  optional info button (48 dp touch, 20 dp glyph) and a "Restore" action (text
  token, not red) on the right, all centred on one line. The action takes at most
  half of the row and its label scales down, so a German label at 1.3 does not
  overflow. Used for "Lucent" and "Symbol size calibration".
- **Slider rows.** `SliderRow` is compact: a 24 dp label row over a 36 dp track,
  64 dp in all, with no empty gap under the track.
- **Edit shape.** A full-width `NSecondaryButton` (48 dp) directly under the plate
  shape dropdown, 8 dp below it.
- **Preset tiles.** `PresetGrid` lays the looks out in rows of three. Every tile is
  72 dp of thumbnail plus a fixed 32 dp name box (two lines, scaled down if needed),
  so no tile is taller and the cells of a row share the top line. The helper line
  under "Choose a style" is gone; the title stays.
- **Helper lines removed.** "Re-apply the plate without cutting the icons again"
  is no longer shown. The English and Italian strings stay in the l10n files.
- **Apply bar.** "Apply to processed icons" is a pinned `NPrimaryButton` (52 dp)
  above the dock, full width, with the sheet's content scrolling above it. Its
  bottom padding is `dockPadding(context).bottom`, so it sits above the nav pill
  and the shell's `GlassInsets`. It appears only when processed icons exist and the
  plate changed since the sheet opened (`_plateSignature` in `style_sheet.dart`).
- **Tests.** `test/style_sheet_layout_test.dart` (360x780, text scale 1.0 and 1.3,
  light and dark): segmented controls at 44 dp with equal segments, section header
  rows centred within 2 px at 40 dp, "Edit shape" as wide as the dropdown, preset
  tiles of equal size with aligned rows, the import card without its helper line,
  all six languages at 1.3 without overflow, and the apply bar above the dock with
  the last row above it after scrolling.

## Widget tab (1.1.0)

- Fourth tab of the bottom bar, between Icons and Settings. Tabs are addressed by
  id in `lib/app/shell.dart`, never by index, so the insert moved no other tab.
  No saved last-tab index exists.
- Widget tab page: "My widgets" (cards with a preview), the empty state with the
  three-step guide, and the built-in widgets as one full-width button.
- Editor: canvas at the widget's true aspect ratio; drag moves a layer, the
  bottom-right handle resizes it; undo and redo sit above the canvas. A drag or
  a slider is one undo step. Properties open in a sheet, the widget background
  and size in a second sheet.
- Known gaps: the canvas has no rotate handle (rotation is a slider), no pinch,
  and no multi-select.

## Pack app (N-Studio Pack screen in every pack)
- Restyled to the app's tokens: true black page in dark mode (`res/values-night`), a clean light theme (`res/values`), the page title as the centred header (Nothing serif 32), a 48 dp search pill with no border and a clear button, tonal 44 dp chips (selection `on`), 24 dp cards on the `card` token with no outline, a 72 dp icon tile and a small accent check for installed apps.
- Edge-to-edge: the header clears the status bar and cutout, the last row clears the navigation bar or the keyboard. Columns follow the width, so landscape gets more.
- Rebuilt with `tool/make_base_apk.py` (day) and `--night`. The phone still sets the pack's version and signs it; the template needs no version bump.
- Open on the phone: light/dark switch, status bar icons in light, keyboard over the grid, text scale 1.3, TalkBack on chips and cards, the long-press dialog in light.

## Studio actions

### Inventory (before this pass)

Phone, Studio header row (52 dp, title on the left): five things, four of them
controls. "+" (`studio-add`, only with icons); "Personalizza" tune (`open-style`,
always, a mystery icon); the play button "Elabora tutte" (`studio-start`, icon
only, only with icons); "..." (`more-actions`). The selection header had five
more: close, the count, "Applica correzioni" (`studio-sel-apply`), "Escludi"
(`studio-sel-exclude`) and "Rimuovi" (`studio-sel-remove`).

Phone, under the header: the preview card with zoom (`preview-zoom`), save one
PNG (`preview-save`) and the per-icon menu (`preview-more`); the import
sheet and the empty-guide button are separate.

Medium and wide layouts: the toolbar with "Aggiungi", "Svuota", undo, redo,
"Duplicati" (`studio-dup`) and the plate redraw (`studio-recompose`); under
the grid the bottom actions "Elabora tutte", "Manda al Pack" (`send-to-pack`)
and "Esporta" (`studio-export`); the selection bar above the grid had the
count, apply, exclude, remove and close as buttons.

"..." menu (`openMoreActions`, before): Modifica (undo, redo, "Escludi
duplicati" when there are any, "Sfondo come il pack" when there are calendar
icons); Visualizza ("Guida area sicura"); Invia ("Manda al Pack", "Esporta"
with folder, ZIP and share, "Condividi" on Android); Rimuovi ("Svuota",
destructive). The .nip project save and open were in Settings only.

"+" menu (`_importMenu`): files, folder, the phone's apps (Android), paste
from the clipboard when there is something on it. Empty guide: "Importa icone"
(`studio-import`) and "Usa le mie app" (`studio-use-my-apps`, Android).

Per-icon menu (`WorkTile.menu`, long press or right click): zoom, redo, mode,
plate, shape, reset, apply to all, remove. Not part of the header; unchanged.

`ActionBar` (`workspace_view.dart`) is no longer used by the Studio. It stays
for the Pack's selection bar (`pb_screen_select.dart`).

### Design (this pass)

1. The header row shows at most three controls: "+" (add), one primary pill,
   and "..." (More). The style is a labelled row under the header:
   "Stile: Lucent   Cambia" (`open-style`). The tune icon is gone.
2. The primary pill is one state machine (`_primaryAction` in
   `studio_screen.dart`):
   - no icons: nothing (the guide has its own button);
   - icons not cleaned yet: "Pulisci tutte" (`studio-start`, filled);
   - cleaning: a disabled "Pulizia 12 / 80" (`studio-cleaning`). A tap shows
     why; the slim progress card keeps its Cancel, so the header stays at
     three controls;
   - all cleaned: "Manda al Pack" (`send-to-pack`), tappable only when there is
     an output to send;
   - results to look at: a badge "N da controllare" (`studio-need-look`) beside
     the style row.
3. The "..." menu has four groups with headings: Selection (select all,
   deselect, exclude duplicates, exclude the picked icons), Cleaning (undo,
   redo, apply corrections, clean the picked icons again, restore automatic,
   "Sfondo come il pack"), Export (folder, ZIP, share, send to the Pack),
   Project (open .nip, save .nip). "Visualizza" keeps the safe-area guide.
   Remove the picked icons and clear the list come last, in the danger colour,
   each behind the same confirmation as before.
4. Selection in the header row: close, the count, "..." (the same menu,
   with the picked icons' actions in it). The selection bar of the wide and
   medium layouts has the count, close and the same "..." button.
5. Desktop bottom actions: the same primary pill, then "Esporta".

### Done and tested

- `test/studio_header_test.dart`: header controls at most 3 in empty, ready,
  processing, done and done-with-results; the pill label per state; "Manda al
  Pack" absent while cleaning and the cleaning pill disabled; the More groups
  present; no overflow at 360 and 411 wide, text scale 1.3, six languages.
- `test/design_screens_test.dart`: the style row is a 48 dp row like the rest.

### Not done or to check on the phone

- The "cut-out mode" entry from the brief is not in the menu: no global
  cut-out mode action exists in the Studio (the per-icon "Rigenera in un altro
  modo" stays in the icon's own menu).
- The progress card keeps its own Cancel; the header pill has no separate stop
  button, to honour the three-control limit.
- Check on a phone: the pill and the style row at 1.3 text scale in German and
  French; the hint when a tap lands on the disabled pill; the long label
  "Pulizia 12 / 80" next to the title on a 360 dp screen.

## Navigation bar size (1.1.0)

Settings > Appearance has one control for the size of the bottom bars: a slider
from 80 % to 125 % (default 100 %), with a non-interactive preview pill on a card
below it that shows the chosen size. The shell, the nav pill, the jump buttons,
the selection-bar slot, the toasts and every scrolling page's bottom padding all
read the same `NavMetrics`, so the real bar behind the sheet updates live.

### Done and tested

- `test/nav_scale_test.dart`: the clamp (0.8 to 1.25, a non-number gives the
  default), the JSON key and a missing key keeping the current value, `NavMetrics`
  at 0.85, 1.0 and 1.2, the default pill width unchanged (268 dp for five tabs), five
  tabs at 1.2 and at 1.25 fitting 360 dp minus 32 dp at text scale 1.3, `dockPadding`
  following the full size, the Appearance page without overflow in six languages at
  text scale 1.3, and the size surviving a backup and a restore.
- `test/bottom_bars_test.dart`, `test/dock_clearance_test.dart` and the other bar
  tests keep their values at the default size.

### Not done or to check on the phone

- The Appearance page has no restore button of its own. The size goes back to 100 %
  with "Ripristina le impostazioni iniziali" (all settings), and a backup restore
  brings back the saved size.
- Check on a phone: the pill's glide when the slider moves, the jump buttons above
  the pill at 125 %, the selection bar and toasts clear of the pill at 80 % and 125 %,
  and the Android gesture inset under the larger pill.

## Menu audit 2026-11-26

Every menu, pop-up and sheet of `lib/` was inventoried by a scan (`test/menu_scan_test.dart`) and by reading the screens listed below. Each menu is now a `MenuSheet` (`showMenuSheet`, `MenuSection`, `MenuRow` in `lib/widgets/menu_sheet.dart`): a title, grouped sections, rows of at least 56 dp with a tonal disc, a verb, a one-line subtitle and a trailing chevron, check or count. A row that cannot run stays in the list, disabled, with its reason as the subtitle.

| Screen | Entry | Problem | Change |
| --- | --- | --- | --- |
| Studio header | "..." (`more-actions`) | Small pop-up, rows without icons, the export duplicated in three rows, no context | Bottom sheet titled "Icons" or "N selected", groups Selection, Cleaning, Save and share, Project, View, removals last in red; counts on Select all and Remove; reasons on disabled rows; "Edit one icon" and "Include again" added |
| Studio header | Style row "Stile: X  Cambia" | Read as plain text, not a button | Tonal card with a style swatch, the caption "Icon style", the style name and a "Change" pill; uncertain count on its own line below |
| Studio header | Export button | Opens the glass pop-up of folder, ZIP, share | Same sheet component (`showGlassMenu` is now a `MenuSheet` adapter) |
| Studio | Per-icon menu (long press, right click, preview "...") | Pop-up on desktop, plain list on phone, no grouping | One `MenuSheet` titled with the icon name, groups Cleaning and Remove |
| Pack | "Altro" sheet | Rows of the settings look, two cards | `MenuSheet` with Check, Project and Save and share groups; busy rows say why |
| Pack | Open pack, plate, quality, select menus | Glass pop-ups anchored to the button | Through `showGlassMenu`, now a `MenuSheet` (no anchor) |
| Bases | Per-base menu | `PopupMenuButton`, not a menu sheet | `IconButton` with tooltip and a `MenuSheet` (calibrate, rename, delete last) |
| Shape Studio | "..." (`shape-more`) | `PopupMenuButton` | `IconButton` with tooltip and a `MenuSheet` (same keys) |
| Extras, Gemini | Key and consent sheet | Hand-made tiles | `MenuSheet`; the consent note is a footer row |
| Import | Source sheet (`ImportSheet`) and review (`ImportReview`) | Rows already tonal with a chevron (`PackRow`) | Not switched to `MenuRow` yet (see not done) |
| Icons tab | Widget tab menus | Not reviewed in this pass | Not done |
| Settings | Home and all sub-pages | 1400-line screen, not regrouped | Not done (see not done) |
| Dialogs | `confirm` default labels | Default confirm is "Conferma" (Confirm), cancel "Annulla" | Labels kept; callers pass a verb where they had one |

### Not done in this pass
- Settings home and its sub-pages (`settings_screen.dart`, `settings_extras.dart`, `settings_whats_new.dart`): regrouping by task, helper texts and toggle subtitles were not reviewed row by row.
- Extras hub and sub-pages (`extras_hub.dart`, `hub_art.dart`), Widget tab menus (`widget_studio_view.dart`), onboarding and tour wording.
- Import sheets: rows are `PackRow`, not `MenuRow`. The look is close; the switch is one call per sheet.
- Sliders "show value and reset" and empty-state actions were not audited.
- Term unification: "Clean" is the Studio term; the Pack still uses "Process" in a few labels. Not changed here.

### To check on the phone
- Studio "..." at 360 dp and with text scale 1.3: the sheet scrolls, the title shows the count.
- The style button: one tap, ripple, the "Change" pill and the uncertain count below.
- Pack "Altro" and the per-base menu: the sheet opens from the bottom, not from the button.

### Status of the inventory (second pass, 2026-11-26)

| Screen | Entry | Status | Notes |
| --- | --- | --- | --- |
| Studio header | "..." | Done | Groups, reasons, badges, Edit one icon, Include again |
| Studio header | Style button | Done | Card with swatch and Change pill; sheet opening not run on device |
| Studio header | Export button | Done | Same sheet component |
| Studio | Per-icon menu | Done | One sheet titled with the icon name |
| Pack | "Altro" sheet | Done | Groups Verify, Pack, Export and share; busy rows say why |
| Pack | Open, plate, quality, select | Not done | Files lib/screens/pack/* are owned by another agent in this pass; no wording change made |
| Bases | Per-base menu | Done | IconButton with tooltip and sheet |
| Shape Studio | "..." | Done | IconButton with tooltip and sheet, 48 dp |
| Extras | Gemini key and consent sheet | Done | Menu sheet with footer note |
| Import | Source sheet | Done | MenuRow rows; titles "Import images", "Import a folder", "Use the apps on this phone"; title "Import icons" |
| Import | Review sheet | Partly | Info rows still PackRow; toggle and count wording not reworded |
| Icons tab | Widget menus, template picker, editor sheets | Not done | Not reviewed |
| Settings | Home and sub-pages | Partly | Animations toggle now explains its effect; the other 60-odd rows were not relabelled or regrouped |
| Extras | Hub and sub-pages (wallpaper, dock, inspector, suggestions, QR, AI) | Not done | Not reviewed |
| Dialogs | confirm() callers | Done | Every caller names its action; custom widget discard says Leave, delete says Delete; default fallback still "Confirm" |
| Terms | Clean / Process / Cut out / Apply / Export / Share | Partly | Processing words unified to Clean (Italian, English, Spanish, French, German, Portuguese values; keys unchanged). Cut-out and Apply not unified; English "Redo" for re-clean kept |
| Empty states and onboarding | Wording | Not done | Not reviewed |

### Status (third pass, 2026-11-27)

| Item | Status | What was done / why not |
| --- | --- | --- |
| Settings: slider values and reset | Partly | SliderRow has a reset control (defaultValue). Set on nav bar size, horizontal and vertical position, pack sensitivity. Not on the Widget editor sliders (defaults not verified) |
| Settings: slider effect line | Done | SliderRow takes an optional `subtitle` (caption under the label; without it the row is unchanged). Set on nav bar size, sensitivity, horizontal and vertical position. Other sliders outside Settings are not done (see Extras and Widget tab rows) |
| Settings: toggle effects | Done | Animations, removes enclosed background, refines edges, export as ZIP, FPS, cut-out notes, reset guide, export diagnostics, hide developer options, wallpaper third colour now state their effect |
| Settings: row-by-row relabel, duplicates, order | Partly | Reworded 1 text (nav bar size effect, its duplicate caption removed); added effect lines to 3 sliders (sensitivity, X, Y). Style and File names are now segments, Pack mode and preset are sheets. Not done: about 55 remaining rows (Processing, Pack toggles, Export, System) not re-checked for duplicates or order; System page not reviewed |
| Settings: mojibake | Done | Repaired in settings_extras, pb_screen_rows and adjust_panel |
| Extras: wallpaper sliders | Done | Angle, blur, opacity, scale and grain reset to the look default |
| Extras: dock, inspector, suggestions, QR | Not done | Rows and locked states not reviewed |
| Widget tab: editor sliders and menus, template picker | Not done | Not reviewed |
| Empty states and onboarding | Not done | Not reviewed |
| Terms: cut-out | Done | Italian Scontorno, English cut-out, Spanish and Portuguese Recorte, French Détourage, German Freistellung |
| Terms: Apply and Install | Done | Launcher step is Applica / Apply / Aplicar / Appliquer / Anwenden; Install kept for the APK step |
| Terms: Re-clean | Done | Ripulisci / Re-clean / Re-nettoyer / Relimpiar / Relimpar; German unchanged (Erneut bereinigen) |
| Terms: native-speaker review | Not done | The renames were checked by the author and the width tests only; a native speaker should read the six tables |
| Scan test for old terms | Done | test/term_consistency_test.dart |

### Status (fourth pass, 2026-11-27)

| Item | Status | What was done / why not |
| --- | --- | --- |
| 1. Settings rows, subtitles, order | Partly | Effect lines: nav bar size (now the slider subtitle), sensitivity, X and Y offsets. Controls: Style is a 3-segment control, File names a 3-segment control, Pack mode (4 options, long labels) and Preset are MenuRow sheets. Caption under the X/Y sliders kept because it gives the calibration source. Not done: rest of the Processing, Pack toggles, Export and System rows, duplicate check, category order |
| 1. SliderRow subtitle | Done | Optional `subtitle` in lib/widgets/common.dart; without it the row layout is unchanged |
| 1. Slider reset values | Partly | Reset set on the Settings sliders that have a verifiable default (`defaultSegment.tolerance`, `kNavScaleDefault`, offsets 0). Not verified for other sliders |
| 2. Extras: dock, inspector, suggestions, QR, Shape Studio, AI, wallpaper | Partly | Shape Studio sliders already reset to defaultShape() (rotation 0 verified). Wallpaper sliders reset (earlier). AI locked note now names the page: "Generatore AI". Dock, inspector, suggestions, QR: subtitles read, not reworded; no sliders there |
| 3. Widget tab: card menus, template picker, editor sheets | Partly | Editor sliders reset to the CwLayer and CwWidget constructor defaults: size 0.3, corner 0.25 (layer) and 0.2 (widget sheet), stroke 0.02, opacity 1, rotation 0. Card menu and template wording checked, no change needed. Not done: per-card menus not read line by line |
| 4. Empty states and first-run tour | Partly | Tour and onboarding Italian read; copy kept (already action-first). Widget empty state read. Studio and Pack EmptyGuide copy not reviewed (protected files) |
| 5. Dialogs: generic confirm labels | Done | Every confirm() caller passes an explicit `ok:`; the fallback "Confirm" is no longer reached from the app |
| 6. Term review de/fr/es/pt | Partly | Reviewed and kept: the strings written this pass (nav effect, sensitivity, Original, style note, segment note, X/Y effects, restore file subtitle, AI locked note). Not done: the whole week's diff of mechanical Clean/Re-clean renames and the rest of the tables; still needs a native reader |
| 1. Settings Italian grammar | Done | "scontorno" is masculine: "degli/gli scontorni", "dello scontorno" fixed in 6 Italian strings (cut-out cache title, cut-out notes and clear rows, rifinisci bordi). Two more got clearer wording: automatic backup subtitle and restore subtitle (translations of the restore one updated in 5 languages) |

## Phone Studio header, jump buttons, sheet and dropdown checks (2026-11-26)

### Studio header: the primary action has its own row
- The title row holds only the title, "+" and "...". The state-aware primary action
  (Clean all / Cleaning n/N / Send to Pack) is a full-width 52 dp pill directly under it,
  above the style row. Before, it was a 116 dp pill in the title row and its label cut to "Send to ...".
- The pill keeps 16 dp to each side (was 24 dp, for full-width pills only) and may shrink
  its label to 70% before any cut (`NFitLabel.floor`); other labels keep 80%.
- While cleaning, the pill shows the count, a thin progress bar sits under it with a stop
  button. The separate progress card is hidden on phones while a batch runs (one progress UI).
  Wide and medium layouts are unchanged.
- Selection mode keeps "X Selected: N" and "..." in the title row, and hides the primary row.
- Tests: `test/studio_header_test.dart` checks the label is not cut at 360 and 411 dp,
  text scale 1.3, in it, en, de, es, fr and pt (Studio title, primary and cleaning and Send labels).

### Jump buttons (down button did not react to a tap at the top of the Icons list)
- Cause: the shell took the scroll metrics of every vertical list that reported, including
  a list kept alive off to the side by the pager. Its metrics replaced the visible list's, so a tap
  scrolled a list nobody sees. Fix: `jumpOnScreen` ignores a notification whose scrollable is
  not on screen, and `jumpPositionOf` finds the position the buttons drive.
- Touch area: each button is at least 48 dp (`NavMetrics.jumpHit`); the 40 dp disc is centred
  in it, and the layout gap between the two areas keeps the visible 8 dp gap (`jumpCellGap`).
- Idle fade (2 s) keeps `IgnorePointer` on a hidden button, so only a shown button takes taps.
- Tests: `test/nav_jump_pack_test.dart`: a Pack-like `CustomScrollView` with a pinned header,
  inside a PageView whose side list changes after a visit; the down button reaches the end
  (verified to fail with the on-screen check removed); a tap 22 px outside the disc still works.

### Checks on tests only
- Sheet title clears the status bar: `test/sheet_safe_area_test.dart` (existing, passing).
- Floating label inside a dropdown field: `test/input_decoration_test.dart` (existing, passing).

### To verify on the phone
- Studio header: "Studio", "+" and "..." on the title row; the primary pill below it with the full label;
  while cleaning, the bar and stop button under the pill, and no second progress card.
- Icons tab: the down button at the top of a long list taps and goes to the end; it fades after 2 s
  without scrolling and then takes no taps.

## Pack and Studio pass (1.1.0)

- **Auto-import audit.** The Studio is filled only by user actions (import, paste, share, a project or Gemini result, a watched folder chosen in Settings). studio.json is restored at start, and its items are the user's own. Nothing reads pack.db rows into the Studio. Tests: 	est/studio_restore_test.dart, 	est/folder_watch_test.dart.
- **Density.** Pack imports keep the sharpest drawable of each component (packIconIndexes), as the Studio already does (dedupeDensityImages). Tests: 	est/pack_source_density_test.dart.
- **Pack list.** The heading above the matched icons is gone; the Dark / Light preview switch sits between the search bar and the icons (lib/screens/pack/pb_preview_toggle.dart). Test: 	est/pb_preview_toggle_test.dart.
- **Send to Pack.** The Pack receives the stored cut-out, else the original, rendered once by the Pack (
enderStudioSources). Test: 	est/foreground_prune_test.dart.
- **Cache.** Foreground masters are pruned by least recent use (pruneForegrounds), protecting masters in use; old master versions and temp files go first. Image cache cap 64 MB. Not done: clearing the preview of unselected items and decoded images of off-screen tiles.

## Menus, style sheet, fades and disabled buttons (1.1.0, 2026-11-27)
- **Icon style sheet.** Sized to its content, at most 85% of the screen (`showAppSheet(maxFraction:)`). The apply bar sits right under the content with the sheet's own margin, not the nav pill's room. Test: test/style_polish_test.dart.
- **Disabled primary buttons.** The label takes the disabled token `text3` on the tonal `control` fill, never black on a dark fill (NPrimaryButton and the theme FilledButton). Contrast is at least 3:1 in dark and light. Test: test/disabled_button_colour_test.dart.
- **Menu sheet.** A header at 22 dp bold with an optional count chip; section headers at 14 dp semibold, 12 dp above and 4 dp below; rows at least 56 dp with 14 dp subtitles. Test: test/menu_look_typography_test.dart.
- **Scroll fade.** One shared `ScrollFadeTop` / `ScrollFadeBottom` (lib/widgets/scroll_fade.dart), 24 dp of the page colour fading to transparent. The shell lays it over every tab body (phone and rail layouts). The menu sheet and the style sheet get it too, with a 24 dp top gap. The pinned search band uses the same gradient. It ignores pointers. Test: test/scroll_fade_test.dart.
- **Before/After.** Each half is clipped to its side and drawn on its own backdrop, so the Before half shows no After image and the reverse. No Before/After text over the images; the zoom dialog keeps its segmented control. Test: test/before_after_test.dart.
- **Studio preview card.** The name, the status line and the zoom / save / more row form one column on the right of the thumbnail, centred on its height.
- **Widget tab.** Headings are 15 dp semibold, helper text 14 dp, card subtitles 14 dp. No text below 12 dp in lib/custom_widget. Test: test/menu_look_typography_test.dart.
- **Not done here.** The Studio "..." menu list (`_moreActions` in lib/screens/studio_screen.dart) still has the folder export and the old groups. The folder export option also sits in pack_screen.dart, pb_screen_sheets.dart and settings_screen.dart.
