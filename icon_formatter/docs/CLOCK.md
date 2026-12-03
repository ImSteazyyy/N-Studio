# Dynamic clock icon

The pack can carry a clock icon that shows the real time on launchers that
support dynamic clocks, and 10:10 on the rest. It follows the calendar
feature (see `native/icon_core/src/calendar.rs`).

## Format (research)

Sources read:

- Lawnchair icon-pack docs, "Dynamic Clocks": https://docs.lawnchair.app/developers/concepts/icon-packs
- Kvaesitso icon-pack docs, "Clock icons": https://kvaesitso.mm20.de/docs/developer-guide/integrations/icon-packs.html#clock-icons

What they say:

- Two appfilter.xml entries per clock app: a plain `<item>` and a
  `<dynamic-clock>` element. The official attribute is `drawable`, not
  `image`:

  ```xml
  <dynamic-clock drawable="ic_clock" hourLayerIndex="1" minuteLayerIndex="2"
      secondLayerIndex="3" defaultHour="10" defaultMinute="10" defaultSecond="30" />
  ```

  A layer index can be omitted or set to -1 when a hand is missing.
- The drawable is a layer-list (or an adaptive icon whose foreground is one).
  Each hand is a `RotateDrawable` with `pivotX`/`pivotY` at 50%.
- Hand ranges: hour 300 to 5300 (5000 degrees), minute 60 to 60060, second
  180 to 6180. A level is 1/10000 of the range, so the launcher turns each
  hand by its level. The offsets are the 10:10:30 default pose.
- Lawnchair's page is marked as being rewritten. Its implementation status
  says `<dynamic-clock>` and the fallback `<iconback>` are not implemented in
  Lawnchair. Its wiki says the same. Treat Lawnchair's support as unclear and
  verify on a device.

Nothing Launcher: no official or third-party source found that says it reads
`<dynamic-clock>` or dynamic calendars. Pack developers advertise dynamic
calendars, but that is marketing, not launcher behaviour. Status: unknown.
This needs a check on the user's phone.

## What the pack gets

For each clock app `pkg/activity`:

- `res/drawable/ic_clock.xml`: layer-list. Layer 0 is the face, 1 the hour
  hand, 2 the minute hand, 3 the second hand (rotate drawables).
- `res/drawable-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/`: `ic_clock_face.png`,
  `ic_clock_hour.png`, `ic_clock_minute.png`, `ic_clock_second.png` (hands
  at 12 o'clock on a transparent full-size canvas, so the pivot is the
  centre), and `ic_clock_static.png` (10:10). Each density is rendered at its
  own size, no nodpi.
- `appfilter.xml`: `<item component=... drawable="ic_clock_static"/>` and
  `<dynamic-clock drawable="ic_clock" .../>` for each clock app.
- `drawable.xml`: a "Clock" category with the static icon for the picker.

Colours: the plate is the current look's card colour and the glyph (ring,
ticks, hands) is its text colour, dark or light, read from `AppTokens` when
the pack is built (`PackBuilderController._clockApps`). They reach Rust as
0xRRGGBB in `IconPackApp.clockPlate`/`clockGlyph`; the PNGs and layers are
rewritten with them after the build. Without colours the defaults are used
(`DEFAULT_COLORS` in `clock.rs`).

## Where the clock comes from

- Clock apps are the installed apps (`PlatformService.listApps`) whose
  package is `com.google.android.deskclock`, `com.android.deskclock` or
  `com.sec.android.app.clockpackage`, or whose label or activity contains
  "clock" (`lib/services/clock_apps.dart`). Each one is mapped by its real
  package and launcher activity. A clock app that already has an icon in the
  pack keeps its own icon and gets no clock.
- The switch "Icona orologio" (Clock icon) in the pack export card turns the
  clock on or off (`pb-clock-switch`). It is kept in memory for the session
  only; it is not saved with the pack builder data yet.
- The import review shows a Clock row (`import-clock`) when an imported pack
  has clock items for a clock app installed here. Its switch, on by default,
  turns the clock on for the pack (`ImportService.clockIn`, `installedClock`).
- Off the Android build the clock is never added.

## Detection on import

`clock::find_clock_report` counts `<dynamic-clock>` elements and `<item>`
entries whose component contains "clock", and returns their `pkg/activity`.
It reads the text appfilter.xml, or the binary one inside an APK through the
AXML reader (`axml::clock_report`). The binary path is not tested on a real
APK yet, only the text path has unit tests.

## APK build

`DevicePack.kt` packs only the PNGs of `res/drawable-*` into the template's
slots and compiles the XML files. It cannot compile the layer-list, so the
hand PNGs and `ic_clock.xml` are left out, and `<dynamic-clock>` lines are
removed from appfilter.xml before compiling. The static 10:10 item (and its
PNG) is packed. So an APK made by the app shows the clock at 10:10 only, and
the live clock needs an XML drawable slot in the base APK (not done).

## Verified

- `cargo test` in `native/icon_core`: clock tests cover the hand angles at
  3:00, 6:00 and 10:10, the plate and ring pixels, all five densities for
  each layer, the layer-list (three rotate drawables with the Kvaesitso
  ranges), the appfilter lines, the detection count and components, and the
  builder output (appfilter, drawable.xml, PNG sizes).
- `cargo check` in `rust/` after bridge regeneration.
- Dart tests in `test/clock_apps_test.dart`: clock app detection, mapping by
  package and activity, the colours, the own-icon exclusion, the import filter,
  and the import-review clock row (light and dark, text scale 1.0 and 1.3,
  360x780).

## Not verified / not done

- aapt2 build of a pack with the new layer-list: not run.
- Nothing Launcher and Lawnchair behaviour on a device: not tested. No
  emulator or device was used.
- The APK path packs only the static 10:10 clock (see above).
- The clock switch is not saved between app starts.
- Clock labels in other languages are only matched through the known packages
  and the word "clock" (English). A clock app with a translated name that is
  not in the known list is not found.
- The Studio "Clock" item next to "Calendar" is the review row in the import
  sheet and the switch in the export card; there is no separate Studio menu
  entry.
- The hand angles follow the Kvaesitso offsets. The 10:10 pose is checked by
  pixel tests, not by a launcher.
