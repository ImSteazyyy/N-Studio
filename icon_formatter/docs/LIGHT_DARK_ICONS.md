# Light and dark icons

Status: implemented and unit-tested on the PC. Not built into an APK and not
run on a phone yet (see "Needs a phone check"). Kotlin was not compiled.

## What it does

Export card, option **Light and dark icons** (off by default). It can be
switched on only when the look has two tones: the Nothing presets (two-tone
glyph, plate follows the mode) or the Mono look. Other looks keep the plate
colour in both modes, and the row says so.

When on, each plain icon is rendered twice with the same preset:

- light plate: the day PNG, in `res/drawable-<density>/`
- dark plate: the night PNG, in `res/drawable-night-<density>/`

Android picks the night PNG in night mode, by itself. The same resource name
(`slot_NNNN`) is used in both folders, so aapt2 gives each slot a night
configuration. Checked with a scratch aapt2 link (not the pack):
`drawable/slot_0000` lists `(xxhdpi-v4)` and `(night-xxhdpi-v8)`.

Only icons still rendered by the default pipeline get two images. Matched
icons from other packs, manual matches, hand-made and Studio icons, and icons
with a chosen variant keep their single image. Calendar days and the clock
have no night image (Android uses the day one there). The export log reports
the extra size of the dark PNGs.

## Resources

- `assets/iconpack_base.apk`: unchanged, day slots only. Used when the option
  is off or when the night base is not bundled.
- `assets/iconpack_base_night.apk`: the same plus 2000 night slots per density
  (`slot_NNNN.png` in `drawable-night-<density>`). Built with
  `python tool/make_base_apk.py --night` on a PC with Gradle and the Android SDK.
  **Not in the repo yet.** To bundle it, add `- assets/iconpack_base_night.apk`
  under `flutter: assets:` in `pubspec.yaml` after the file exists (assets are
  listed per file; a listed file that is missing breaks the build). Until then
  the option builds a one-look pack, with no error.
- `DevicePack.build` (`lightDark = true`) fills each day slot with the day PNG
  and each night slot with the night PNG of the same icon, or the day PNG when
  the icon has none (so no 1x1 placeholder shows).

## Follow the phone theme (fallback)

Pack tab, auto-sync card: **Follow the phone theme**, off by default. Only for a
launcher that ignores night resources. It needs the option above, Shizuku and
the periodic job. The installed pack swaps its day and night slots when the
night flag changes, gets a new versionCode, and is installed through Shizuku.
`assets/pack.json` records which look the day slots show (`dayLook`).

Warning: on a launcher that uses night resources, turning this on inverts the
icons (the night slots would then hold the light look). Turn it on only for a
launcher that ignores night icons.

The night flag is read from the app's configuration in the periodic job (every
6 to 24 hours). A theme change can take that long to apply.

## Size

Measured on the current day base with `aapt2 dump`: 2378 resources, 5 configs
per slot. The day base is 4,147,475 bytes (11881 zip entries, 784 KB
`resources.arsc` compressed).

Estimate for the night base, not built: 10000 more entries (2000 slots x 5)
add about 2.2 MB of PNG and zip overhead, plus roughly 0.6 MB of
`resources.arsc`. Expected base about 7 MB (+2.9 MB). The real number comes
from `python tool/make_base_apk.py --night`, which prints the size.

The night base is bundled in the app as soon as it is listed in pubspec, so the
app APK grows by about 2.9 MB even with the option off. The day base and its
behaviour do not change.

## Verified

- Rust (`cargo test`, native/icon_core): `night_png_fills_the_night_folders_of_its_own_icon_only`
  checks night PNGs in `drawable-night-<density>` at each density size, with
  the dark centre pixel, and no night file for icons without one. The full
  icon_core suite passes (137 + 5 + 2 + 5, 4 ignored).
- Python (`tool/test_make_base_apk.py`, 5 tests): the slot layout of both bases,
  entry parsing (`-v4`, `-v8` and no suffix), the missing-entry check and the
  folders the generator writes. Gradle was not run.
- aapt2 (scratch resource test, not the pack): day and night configs share the
  name `slot_0000`, and the night folder becomes `drawable-night-xxhdpi-v8`.
  The Kotlin parses those names (folder contains `-night-`).
- Dart (`test/light_dark_icons_test.dart`, 13 tests): option off by default (also
  for an old settings file), persistence through `toJson` / `load`, the two-tone
  check, the Dark/Light flip of a look, and the row at text scale 1.0 and 1.3,
  light and dark theme, 360x780, with the switch disabled and the reason shown
  for one-tone looks.
- Full Flutter suite: 585 tests passed on the last run; `flutter analyze` 0 errors, 0 warnings (77 pre-existing info lints).
- Kotlin: not compiled. Re-read by hand (DevicePack.build, refreshTheme,
  AutoSync.refreshThemeIfDue, MainActivity channel).

## Needs a phone check (Nothing Launcher)

1. Generate the night base on the PC (`python tool/make_base_apk.py --night`),
   add it to pubspec, and compare its size with the estimate above.
2. Build and apply a pack with the option on (Shizuku). Check the icon files
   with `aapt2 dump resources` on the installed pack if needed.
3. Switch the phone to dark mode, check the dark plate. Then light mode.
4. Only if the launcher ignores night icons: turn on **Follow the phone theme**,
   and check that the icons change after the next periodic check.
5. Check a pack with more than 2000 icons: the rest keep the day look at night.

## Limits

- Calendar days and the clock stay day-look at night.
- Matched, manual, hand-made, Studio and variant icons have one image.
- At most 2000 icons get a night image.
- The theme check runs with the periodic job, not at the moment of the change.
