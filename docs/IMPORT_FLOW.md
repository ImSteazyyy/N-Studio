# Import flow

One import sheet (`lib/widgets/import_sheet.dart`, `ImportSheet`) serves Studio
and the Icons tab. It has four rows: **Files**, **Folder**, **Phone apps**
(Android only) and **Clipboard** (only when the clipboard holds something
importable). Studio then shows one review step before anything is added.

## Entry points, before and after

| Where | Before | After |
|---|---|---|
| Studio "Add" (centre button, "+", empty-state "Import icons") | sheet with 7 rows in 3 groups: Images or icon pack, Folder, ZIP of icons, Ready-made icons, Paste, Pack file (APK/ZIP), Apps | sheet with 4 rows: Files, Folder, Phone apps, Clipboard |
| Studio review step | calendar and clock switches | plus "Icons are already sized: only place them" (when icons were found) |
| Studio share intake (`ShareIntake.kt`, `takeSharedImages`) | direct import | unchanged, direct import |
| Studio folder watch | automatic | unchanged |
| Icons tab "Import" (`pb_screen.dart`, `pickKindImpl`) | sheet with Folder and Pack file | sheet with Files and Folder |
| Icons tab "Open a pack", "From file", "Refresh", "From Studio" | unchanged | unchanged |

Phone apps keeps the empty-state "Use my apps" button, and Clipboard keeps the
`Clipboard.hasStrings()` check: the clipboard content is not read when the
sheet opens.

## Services

- `lib/services/import_service.dart`:
  - `pickPaths`: one picker for images, ZIPs and APKs, multi-select.
  - `classify(path, {isDirectory})`: `ImportKind` (folder, image, archive, unsupported).
  - `readable(paths)`: keeps the readable paths; unsupported files are left out.
  - `pathsOf`, `pickSingle`, `pickFolder`, `expand`, `calendarIn` (dynamic
    calendar icons of APK, ZIP or folder sources), `installedCalendar`
    (keeps the days whose app is installed on Android), `clockIn` and
    `installedClock` (clock apps of the packs).
- `lib/services/pack_source_filter.dart`: day drawables of a pack and their app.
- `lib/workspace/workspace_controller.dart` `addCalendar`: adds the calendar days to Studio.
- `lib/screens/pack/pb_controller_sources.dart` `addSource`: a pack read by
  the Icons tab already adopts its calendar days (`_readSource`, `_adoptDays`).
  Its Files row takes the first ZIP or APK of the picks as the pack.

## Flow

1. Pick a source in the sheet. Files and Folder are read, Phone apps and
   Clipboard are listed by the platform.
2. `readable` checks each picked path. If none can be read, one error line
   says so ("Unsupported file: pick images, a ZIP or an APK") and nothing else happens.
3. The sources are expanded to images. A pack, APK, ZIP or folder is also
   checked for calendar and clock icons, so the detection is automatic: an
   icon pack gets its calendar and clock assignment, a ZIP or a folder of
   images gives images, plain images give images, and a mixed pick gives both.
4. Review step: icon count, the "only place them" switch (off by default, shown
   when there are icons and the mode is All), the calendar and clock rows when
   the pack has them, a mode control "What to import" for a pack, and one
   "Import" button. The control has the segments All icons, Only calendar
   (when the pack has calendar days) and Only clock (when it has a clock app).
   It is hidden for plain images.
5. `ImportChoice.mode` (`ImportMode.all`, `calendarOnly`, `clockOnly`) decides
   what `applyImportChoice` does. All adds the icons (placed and sized when the
   switch is on) plus the calendar days and the clock. Only calendar adds the
   calendar day icons and nothing else. Only clock switches the clock on and
   nothing else.
6. Icons tab: the same review (without the "only place" switch) runs after the
   read when the pack has calendar days or clock apps, and the mode decides
   what is adopted: all icons, only the calendar days, or only the clock.

Clock: the review switch assigns the clock icon of the pack. Whether the
launcher supports a dynamic clock is still unknown on some devices.
