# Widgets: audit, design and status

Phase 3b of the extras plan: a Widget Studio where the user adds N-Studio
widgets to the home screen. This file records what the code already had, what
the launcher can host, which widgets were built, and which ideas were dropped.

## Audit

**Home-screen widgets: none before this phase.** A search of the working tree
(Kotlin, Java, Dart, XML, Markdown) finds no `AppWidgetProvider`, no
`RemoteViews`, no `appwidget-provider` resource and no `android.appwidget`
reference. `git log -S AppWidgetProvider`, `-S RemoteViews` and `-S appwidget`
return no commits. So nothing was removed; there was never a home widget to
restore.

Where the word "widget" appears in the code, it means something else:

| Where | What it is |
|---|---|
| `lib/widgets/*.dart` | Flutter UI widgets (buttons, sheets, the mock launcher `home_preview.dart`). |
| `lib/widgets/liquid_glass.dart`, `glass_menu.dart` | The Liquid Glass look of the app UI (commit `3c3258f`, 1.2.0). Not a home-screen widget. |
| `iconpack_template/app/.../MainActivity.java` | The pack viewer app: a single activity with a grid of its icons. No widget. |
| "Calendar" in `DevicePack.kt` (`calendarPlan`, `refreshCalendar`) and `AutoSync.kt` (`calendarDaily`) | The dynamic calendar icons inside the built pack. The launcher picks today's day icon. It is an icon, not a widget. |

Existing state that a widget can read:

- `AutoSync` (`auto_sync` prefs): `lastCheck`, the `pending` list of app changes, and
  `pendingCount()`. Background job: `AutoSyncJob`, run only when auto-sync is on.
- `DevicePack` (`device_pack` prefs): the installed pack version.
- `PackBuilderController.I.rows` (Dart): every app with its state (`PbState`).
  `PbState.confident` counts as matched, `excluded` rows are not counted.
- Smart Dock picks (`dockToggle`, `dockMove` in `lib/extras/extras_logic.dart`): held in
  memory only, not saved. Widget Studio reuses the same two functions for its
  Quick apps choice.

## What the launcher can host

- A home widget is an `AppWidgetProvider` in an installed APK. N-Studio can host
  its own, since the app is a normal installed app. No separate app is needed.
- A widget is drawn by `RemoteViews`. The allowed views are a short list:
  `FrameLayout`, `LinearLayout`, `RelativeLayout`, `TextView`, `ImageView`,
  `Button`, `ProgressBar`, and others. There is no custom view, no `<View>`, no
  `<Space>`, and no Flutter. A widget cannot show a Flutter screen or a live
  Dart preview.
- Images go in as bitmaps (`setImageViewBitmap`). The bitmap size is capped by the
  binder transaction, so icons are scaled to 128 px before they are saved.
- Attributes in `values` and `values-night` resolve with the launcher's night mode.
  `?attr/` does not work in widget layouts, so colours are `@color/` values.
- Pinning a widget from the app (`AppWidgetManager.requestPinAppWidget`) needs
  Android 8.0 (API 26) or later and a launcher that allows it. `minSdk` is 24, so
  the code checks the version. Where pinning is refused, the page shows a how-to.
- `updatePeriodMillis="0"`: no polling. Widgets are refreshed by push, from our own code.
- Tapping a widget opens the app or runs a broadcast. A `PendingIntent` needs a
  unique request code per widget and slot, and `FLAG_IMMUTABLE`.

## Design

Four ideas were considered. The brief asked for widgets that do not repeat
what the system provides (no plain clock, weather or battery). Each idea was
judged on whether it can be built with RemoteViews and whether it is exclusive.

| Idea | Verdict | Reason |
|---|---|---|
| (a) Plate preview: mini dock of the current pack style | Not built | It needs a PNG rendered from the Flutter plate. The render-to-PNG path and its size handling are a separate piece of work. The Quick apps widget already shows pack icons in a grid, so this would repeat it. |
| (b) Pack status: matched count, changes to review, last check | **Built** | Feasible with RemoteViews. Exclusive to N-Studio. |
| (c) Quick apps: 4 to 6 user-chosen apps drawn with the pack icons | **Built** | Feasible: a 3 by 2 grid of ImageViews, each with its own launch intent. Exclusive: the icons come from the pack. |
| (d) Today's calendar icon, big | Not built | The day icon is in the built pack zip, and `refreshCalendar` changes it each day. A widget would need the day PNG saved and refreshed from the daily path. It is feasible, but it would show a stale day when N-Studio does not run. A plain date widget would also repeat the system's date widget, so only the pack-art version is worth building. Deferred. |

### Built widgets

**Pack status** (`StatusWidgetProvider`, layout `widget_status`):
- Line 1: "matched of total apps with icon". Matched means `PbState.confident`.
  The counts are a snapshot saved from Dart when the user presses Save. They are
  not recomputed by Kotlin, because Kotlin cannot resolve pack icons.
- Line 2: changes to review (`AutoSync.pendingCount()`), or "no changes".
- Line 3: last check time (`AutoSync.status()["lastCheck"]`), or "never checked".
- Tap on the card: opens N-Studio. Tap on "Refresh": runs `AutoSync.check` when
  auto-sync is on, in a background thread with `goAsync()`, then redraws.

**Quick apps** (`QuickAppsWidgetProvider`, layout `widget_quick`):
- Up to six apps from the saved selection, in order. Each icon has its own
  launch intent (`ComponentName.unflattenFromString(pkg/act)`, or the package's
  launcher intent when the activity is unknown).
- Icons are the pack's icons, as Dart holds them: the PNG bytes are sent in the save call.
- Empty state: a text line asks the user to pick apps in N-Studio.

### Data flow

1. Dart (`widget_studio_view.dart`) sends the picked apps, their PNG icons (from
   `PbIcon.bytes` or read from `PbIcon.path`), and the matched and total counts
   through `widgetSaveConfig`.
2. `WidgetStudio.saveConfig` (Kotlin) scales each icon to 128 px, writes it to
   `filesDir/widget/slot<N>.png`, stores the list in the `widget_studio` prefs,
   and calls `updateAll`.
3. `updateAll` runs on every path that can change the status: `AutoSyncJob` after
   the check, `autoSyncCheckNow`, `autoSyncClear`, and the Save action.
4. Pinning: `widgetPin` with kind `status` or `quick` calls `requestPinAppWidget`.
   `false` shows the how-to text.

The widgets never call `ActivePack.current`, Shizuku or the shell, so they stay
cheap and do not depend on `DevicePack.appCtx`, which is set only when the
Flutter engine starts.

## Files

Kotlin (`android/app/src/main/kotlin/com/iconformatter/icon_formatter/`):
- `WidgetStudio.kt`: prefs, icon files, save, state, `updateAll`, pinning.
- `WidgetProviders.kt`: `StatusWidgetProvider`, `QuickAppsWidgetProvider`.
- `MainActivity.kt`: channel cases `widgetState`, `widgetSaveConfig`,
  `widgetPinSupported`, `widgetPin`; `updateAll` after `autoSyncCheckNow` and `autoSyncClear`.
- `AutoSync.kt`: `updateAll` at the end of `AutoSyncJob`.

Android resources (`android/app/src/main/res/`):
- `layout/widget_status.xml`, `layout/widget_quick.xml`.
- `xml/widget_status_info.xml`, `xml/widget_quick_info.xml`: provider info, `updatePeriodMillis="0"`, 180 by 110 dp minimum, resizable.
- `drawable/widget_surface.xml` (corner 20 dp, AppRadius.lg), `widget_chip.xml` (14 dp, AppRadius.md), `widget_slot_empty.xml`, `widget_preview.xml`.
- `values/colors_widget.xml`, `values-night/colors_widget.xml`: colours from the light and dark tokens in `lib/app/design_tokens.dart`. The dark chip (`#262626`) is one step above the dark card, chosen by eye, not a token.
- `values*/strings_widget.xml`: 13 strings in en (default), it, es, fr, de, pt.
- Padding and corners use the token values in dp: 4, 8, 12, 16 and 14, 20.

`AndroidManifest.xml`: two `<receiver>` entries with `exported="true"` and the
`APPWIDGET_UPDATE` filter.

Dart:
- `lib/extras/widget_studio_view.dart`: `WidgetStudioPage`, the preview cards, the
  Quick apps picker (max 6), the save and pin actions.
- `lib/extras/extras_hub.dart`: entry `extra-widgets`, opened through the existing deferred Extras page.
- `lib/services/platform_service.dart`: `widgetState`, `widgetSaveConfig`,
  `widgetPinSupported`, `widgetPin`.
- `lib/l10n/source_it.dart` and `tool/l10n/{en,es,fr,de,pt}.tsv`: 19 `ws` keys,
  generated with `py -3.10 tool/l10n_gen.py`.

Tests: `test/widget_studio_test.dart` (10 tests). They use a fake
`icon_formatter/native` channel. Layout at text scale 1.0 and 1.3, light and dark,
360 by 780. Also: no apps, the save arguments, the six-app limit, a refused pin,
a launcher without pinning, and the entry in the Extras hub.

## Not verified here

The Gradle build, the APK and the launcher were not run in this phase. The
following have to be checked on a device or emulator:

- Both widgets appear in the widget picker, with the label and description, and
  the preview image.
- Pinning works on the launcher in use. When the launcher refuses, the how-to
  text is shown instead.
- The widgets resize from the minimum 180 by 110 dp, and the layout holds at
  large font sizes and in dark mode.
- Save from Widget Studio updates the widgets right away. Background checks and
  "Refresh" update them too.
- Quick apps tap opens the right app. An uninstalled app keeps its saved icon and
  its tap does nothing, so the selection should be saved again.
- Icons do not run out of memory when six are saved (they are scaled to 128 px).

## Custom widgets (Widget tab, 1.1.0)

The fourth tab of the bottom bar, after Icons and before Settings, is Widget.
It lists the custom widgets the user made, offers four starter templates
(clock, date and battery, shape dock, blank), and holds the two built-in
widgets (pack status and Quick apps), which open the Widget Studio page.

### Renderer: one renderer, in Kotlin

The home-screen view is drawn in Kotlin (`CustomWidget.kt`) from the saved JSON,
so the clock and the battery refresh without the Flutter engine. The Flutter
preview (`lib/custom_widget/cw_preview.dart`) uses the same geometry and the same
JSON, but it is a second implementation: small differences in text metrics and
anti-aliasing are expected. `test/custom_widget_parity_test.dart` checks that
every key of the JSON, every token and every enum name is read by the Kotlin
side. It does not compare pixels.

### Units

- Layer position `x`, `y` and size `w`, `h` are fractions 0 to 1 of the widget
  box. `x`, `y` is the top-left corner.
- `rot` is degrees, clockwise, around the centre of the layer's box.
- `op` is opacity 0 to 1.
- `size` (text) and `sw` (stroke width) are fractions of the widget height.
  Never sp, because the bitmap size follows the launcher.
- `corner` is a fraction of the shorter side of the box.
- The widget background `radius` is a fraction of the shorter side.
- Colours are ARGB integers.

### JSON (schema `v` = 1)

Widget: `v`, `id`, `name`, `cols`, `rows` (the designed grid size, 2x2, 4x2 or
4x1; the launcher can show the widget larger), `bg` (ARGB, alpha 0 is
transparent), `radius`, `layers` (at most 24).

Layer: `id`, `kind` (`text`, `shape`, `image`, `icon`, `progress`), `x`, `y`,
`w`, `h`, `rot`, `op`, `color`, `text`, `size`, `font` (`doto`, `sans`, `serif`,
`mono`), `align` (`start`, `center`, `end`), `shape` (`rect`, `rounded`,
`circle`), `fill`, `stroke`, `sw`, `corner`, `asset` (file name in the widget's
folder), `pkg` (package of an icon layer), `prog` (`arc`, `bar`).

A reader ignores unknown keys and falls back to defaults for missing ones. The
Kotlin renderer refuses a schema newer than 1 and shows the placeholder.

### Text tokens

`{HH}` 24-hour, `{H}`, `{hh}` 12-hour, `{h}`, `{mm}`, `{ss}`, `{a}` AM/PM,
`{ddd}` Mon, `{dddd}` Monday, `{d}`, `{dd}`, `{MMM}` Jan, `{MMMM}` January, `{M}`,
`{MM}`, `{yyyy}`, `{yy}`, `{bat}` battery percent. Unknown tokens stay as written.
Day and month names are English in both renderers; a localised name list is not
done yet.

### Storage and the phone

- Dart keeps the widgets in `<app data>/IconFormatter/custom_widgets/` (one JSON
  file and one folder of assets per widget). Images and pack icons are copied in
  when the user picks them.
- Save sends the JSON and the asset bytes to Kotlin (`cwSave`). Kotlin writes
  them under `filesDir/cw/<id>/` and redraws every bound widget. Delete is
  `cwDelete`.
- Pinning (`cwPin`) calls `requestPinAppWidget` with a success callback that is
  a mutable broadcast carrying the widget id. The launcher adds its
  `appWidgetId`, and Kotlin stores the binding in the `cw_bindings` preferences.
- A widget the user places from the launcher's own picker has no binding. It
  shows "Set up in N-Studio" until it is set up from the Widget tab. Known limit.
- Refresh: the provider's `updatePeriodMillis` is 30 minutes (the system minimum).
  When a bound widget shows `{HH}`, `{mm}` or other time tokens, or `{bat}`, an
  inexact alarm fires at each minute boundary. Inexact on purpose: no exact-alarm
  permission, so under Doze the clock can lag by a few minutes. The battery is
  read from the sticky battery broadcast at each draw.
- Size: the bitmap follows the size the launcher gives the widget (min or max
  dimension by orientation, times density), capped at 150,000 pixels so the
  RemoteViews transaction stays small.
- Taps open the app. Opening the Widget tab directly from a widget is not done.
- Doto is read from the Flutter asset `flutter_assets/assets/fonts/Doto-Variable.ttf`
  with `Typeface.createFromAsset`. It uses the variable font's default weight.
- User font files are not supported in this version (the editor offers the four
  built-in families). This is a deliberate cut.

### Not built, and why

- Calendar events as a field: the existing calendar code only drives the pack's
  day icon. Reading events would need READ_CALENDAR; left out of this version.
- Localised weekday and month names (see Text tokens).
- A launcher-side configuration activity to bind widgets from the picker.

### Files (custom widgets)

Dart (`lib/custom_widget/`): `cw_model.dart` (model and JSON), `cw_format.dart`
(tokens), `cw_templates.dart` (starters, colours from the theme tokens),
`cw_store.dart` (files), `cw_editor_controller.dart` (undo and redo, one gesture
is one step), `cw_ops.dart` (layer edits), `cw_preview.dart` (preview),
`cw_editor_page.dart` (editor), `cw_home_page.dart` (Widget tab).
`lib/services/platform_service.dart`: `cwSave`, `cwDelete`, `cwPin`.
Strings: the `cw*` keys in `lib/l10n/source_it.dart` and `tool/l10n/*.tsv`.

Kotlin (`android/app/src/main/kotlin/com/iconformatter/icon_formatter/`):
`CustomWidget.kt` (store, bindings, renderer, tokens, tick), `CustomWidgetProvider.kt`
(the provider), `MainActivity.kt` (channel cases `cwSave`, `cwDelete`, `cwPin`).

Android resources: `layout/widget_cw.xml`, `xml/cw_widget_info.xml`,
`values*/strings_cw.xml` (six languages).

`AndroidManifest.xml`: the two built-in `<receiver>` entries of the pack status
and Quick apps are back (they were commented out in 1.1.0); the new
`CustomWidgetProvider` receiver is added.

Tests: `test/custom_widget_model_test.dart`, `test/custom_widget_parity_test.dart`,
`test/custom_widget_test.dart` (history, layer edits, store on disk, editor drag and
undo, templates, overflow at text 1.3 in six languages). The page gutter test lists
the Widget tab.

### Not verified here

The Kotlin side has not been compiled and no APK was built. On a phone, check:
the widget appears in the picker with its label; pinning from the Widget tab binds
the widget and draws it; the clock and battery change over a few minutes; the
Doto font draws; a widget resized from the minimum keeps its layout; the two
built-in widgets still refresh.
