# N-Studio

N-Studio (formerly Icon Formatter) turns app icons into one consistent style and builds icon packs you can install. On Android it installs the pack and selects it in the launcher through Shizuku, with no PC and no root.

> **Disclaimer:** N-Studio is an independent, community-made open-source project and is not affiliated with, endorsed, or sponsored by Nothing Technology Limited.

[![License](https://img.shields.io/github/license/ImSteazyyy/N-Studio)](LICENSE)
[![Latest release](https://img.shields.io/github/v/release/ImSteazyyy/N-Studio)](https://github.com/ImSteazyyy/N-Studio/releases/latest)
[![Platform: Android](https://img.shields.io/badge/platform-Android-3DDC84)](#install)
[![Built with Flutter and Rust](https://img.shields.io/badge/built%20with-Flutter%20%2B%20Rust-02569B)](#build-from-source)

![N-Studio Showcase](docs/media/showcase-hero.png)

## What's new in 1.1.1

- Refined plate removal, glyph scaling and edge finishing for dark and light icon packs.
- Wallpaper Generator adds Concentric, Grid and Dot Wave, with up to four HEX colours and 4K PNG export.
- Widget Editor improves layer controls and undo. Pack Inspector adds rescanning and a text report. QR Share can save a PNG.
- Generated icons can open directly in Studio. System settings show Shizuku status, and Base Icons includes calendar refresh and excluded-app controls.

### Studio & Cut-out Flow

![Studio Before/After Cut-out](docs/media/studio-clean-flow.gif)

### Dual Dark & Light Variants

![Dark and Light Icon Variants](docs/media/dark-light-switch.gif)

### Installed Apps Filter & Instant Sync

![Instant Import and Sync](docs/media/quick-import-sync.gif)

> **Promo Trailer:** Watch the [N-Studio 1.1.0 Promo Trailer](docs/media/n-studio-1.1.0-trailer.mp4) (rendered with Remotion).

The full changelog is in [CHANGELOG.md](CHANGELOG.md).

## What it does

Icons collected from different sources rarely match. Each one has its own background, shape and size. N-Studio redraws them in one style, matches them to the apps installed on your phone, and packages the result as an icon pack.

The icons use the **Lucent** style: each one sits on a translucent plate, a circle or a squircle that follows the shape of the original icon. The symbol keeps its colours, or takes one colour for the whole set. The app interface uses the **Nothing** style: black and grey cards, serif titles, a red accent and frosted floating bars.

Processing happens on the device. The only online services are optional, and they are listed in [Privacy](#privacy).

- **Platform:** Android 7.0 or later.
- **Languages:** Italian, English, Spanish, French, German and Portuguese. The app follows the language of the phone and can be changed in Settings.
- **Cost:** free. No ads, no accounts, no analytics.
- **Licence:** AGPL-3.0-only.

## Features

### Studio

The Studio is where you start. The Add sheet groups the sources: your files (PNG, JPG, WEBP or SVG images, a folder, a ZIP of icons, ready icons, pasted images), icon packs (an APK or ZIP) and the apps on your phone. Images shared from other apps arrive directly. After you pick a source, one review step shows what was found and imports it. A pack's dynamic calendar icons are assigned during that import, and a switch in the review step leaves them out. A watched folder sends new images to the Studio by itself.

Press **Process all**, and every icon gets the same plate, the same size and the same background.

After processing you can refine each result:

- correct one icon (size, position, symbol colour, optical centring, plate shape and colour), then copy the correction to all the others with **Apply corrections**;
- undo and redo every change;
- select several icons, search them by name, sort them, and filter them to edited, failed or excluded icons;
- find duplicate files and exclude them with **Exclude duplicates**;
- show the safe-area guide (plate edge and centre cross, in the preview only);
- compare the before and after results by dragging the white line;
- remove the background in one of three ways: the standard method on the device, AI on the device (an optional model), or remove.bg with your own API key.

### Styles

- **Lucent:** a translucent dark or light plate on the shape of the original icon (circle or squircle). The symbol stays as it was, with its own colours or in a single colour.
- **Translucent:** the classic style with a semi-transparent plate.
- **Original composition:** every icon keeps its position and proportions inside the size of the base icon you chose.
- **Presets:** 4 built-in presets (Squircle · Colour, Squircle · Mono, Circle · Colour, Circle · Mono) and your own custom presets. Presets can be shared as a file and imported on another device.
- **Base icons:** Circle and Squircle are included. You can import your own base and calibrate it with about twenty sample icons, so the margins and the centre are measured instead of guessed.

### Icons tab

The **Icons** tab turns your icons into an icon pack. It works in three steps: **Apps on this phone** (the apps that receive new icons), **Create icons** (the icons from the Studio or imported files), and **Export files**. Press **Match** to pair the new icons with the installed apps.

Each app gets a status: **Matched**, **Checked**, **Uncertain**, **To check** or **Icon missing**. An uncertain match shows the reason it was made: same package, same name, same file name, or visual similarity (for example "similarity 87%"). You can open the details of any match and correct it.

- **Checks:** find empty, small, dark or low-contrast icons before exporting.
- **Pack cleanup:** takes an existing icon pack (ZIP, APK or folder) and lets you edit, clean up and re-export it.
- **Preview:** shows every icon together on sheets of 20 to 100 icons, to review the whole pack at a glance.
- **Auto-update:** when you install a new app, the pack updates itself with no manual steps.

Less frequent actions sit in the **More** sheet, grouped as **Checks**, **Export and share**, **Pack log**, **Saved packs**, **Open a pack**, **Import**, **Pack cleanup**, **Preview**, **Share** and **Build APK**.

### Editing one icon

Open the edit page with **Edit icon** for an app in the Pack, then pick an image from the cut-outs, the Studio or your files.

Choose how the symbol is taken:

- **Automatic (recommended):** opens full-tile icons and recolours dark symbols on coloured plates.
- **Normal:** the cut-out symbol as it was.
- **Plate colour:** the symbol takes the colour of the original background.
- **Full edge:** for full-tile icons (such as maps or keyboards), the image reaches the edge of the plate.

The page uses the same style panel as the Studio. Hand-made corrections are saved and reapplied each time the pack is rebuilt.

## Android

On the phone, the pack comes to life.

- **Install and apply with Shizuku:** with Shizuku running, N-Studio builds the pack APK on the phone, signs it with a key generated on the device, installs it silently, and selects it in the launcher. When you reinstall, the key is reused so the pack updates in place.
- **Without Shizuku:** you can build and install the pack with the standard Android prompt, then select it by hand in your launcher settings.
- **Dynamic calendar:** icons that change every day. The pack provides a dynamic calendar declaration plus a fixed icon for today. If your launcher does not change the day on its own, N-Studio updates the pack every morning with Shizuku, or right away with **Update day**.
- **Background like the pack:** adjusts the transparency of an icon's background (for example calendar sheets) to match the other icons in the pack.
- **Watched folder:** new images placed in the folder you choose are imported into the Studio.
- **Pack app:** the installed pack has its own app with every icon, a search box, filters (All, Installed, Missing) and sorting. Hold an app to copy its package name or to open it.

### Large icon sets

Processed results and cut-outs are cached inside the app, so reprocessing an icon is faster. The cut-out cache has a size limit you can set, and you can clear it from Settings.

## Appearance and settings

- **Nothing style:** black and grey cards, serif titles, a red accent and frosted floating bars. Light, dark, or the phone's setting — the change starts as a circle from the point you touch.
- **Bottom bar** that bends while you scroll, with compact actions next to it.
- **Power saving:** fewer effects and animations, for longer battery life.
- **Welcome tour:** a short introduction to the language, the automatic updates and the optional permissions. You can replay it from Settings.

## Install

Download the APK that matches your phone's processor from the [Releases](https://github.com/ImSteazyyy/N-Studio/releases) page:

| File | Processor | Note |
|---|---|---|
| `N-Studio-<version>-arm64-v8a.apk` | 64-bit ARM | Most modern phones (recommended) |
| `N-Studio-<version>-armeabi-v7a.apk` | 32-bit ARM | Older phones |
| `N-Studio-<version>-x86_64.apk` | x86_64 | Emulators and ChromeOS devices |
| `N-Studio-<version>-universal.apk` | All | Larger file, works everywhere |

### Upgrading from a build before 1.0.0+5

Builds starting with 1.0.0+5 are signed with a permanent release key. Builds before 1.0.0+5 used a debug key. Android cannot update an app when the signing key changes, so updating from an earlier build requires a one-time uninstall:

1. Open the app, go to **Settings › Backup** and export your settings and presets.
2. Uninstall N-Studio. The icon pack installed on your phone stays where it is.
3. Install `N-Studio-<version>-arm64-v8a.apk` (or the APK for your device).
4. Restore your settings from the backup.

Future updates will install directly over this version.

### Shizuku (optional)

[Shizuku](https://shizuku.rikka.app/) is a free app that lets other apps use some system functions without a PC and without root, through the phone's Wireless debugging. With Shizuku running, N-Studio installs and selects the pack by itself, updates the calendar day, and runs the automatic updates.

Open the Pack, build the pack, and tap **Apply in the launcher**:

- **With Shizuku:** choose **Install and apply**. The pack is built, installed silently, and selected in the launcher.
- **Without Shizuku:** choose **Install (with system confirmation)**. Confirm the install in the system window, then select the pack in your launcher's icon pack settings.
- **By hand:** choose **Export** and save a folder, a ZIP or an APK. Install it with any icon pack flow you already use.

## Quick start

1. **Import the icons** into the Studio: images, a folder, an icon pack, or the apps on your phone.
2. **Customise the style and tap Process all.** Icons marked in yellow are uncertain — check and correct them by hand.
3. **Send to Pack** and press **Match**. Review uncertain matches, then **Install and apply** with Shizuku, or **Export** a ZIP or APK and install it yourself.

On Android, the pack keeps itself up to date when you install, remove or change apps.

## Build from source

Prerequisites: Flutter 3.47.9 or later, the Android SDK, and a stable Rust toolchain (1.75+).

```bash
git clone https://github.com/ImSteazyyy/N-Studio.git
cd N-Studio/icon_formatter

# Install Flutter dependencies
flutter pub get

# Check code
flutter analyze --no-fatal-infos

# Run unit tests
flutter test test

# Build release APKs (one per ABI)
flutter build apk --release --flavor github --split-per-abi

# Build the Google Play bundle
flutter build appbundle --release --flavor gplay
```

Rust compiles automatically as part of the Flutter build via [Cargokit](https://github.com/nickel-lang/cargokit); no separate `cargo build` step is needed for a normal build.

To sign a release with your own key, create `android/key.properties` with `storeFile`, `storePassword`, `keyAlias` and `keyPassword`. Without that file, the release build uses the debug key. That is fine for testing, but not for distribution.

Support scripts:

- `tool/l10n_gen.py`: translates and updates the language files from `tool/l10n/en.tsv`.
- `tool/version.py`: reads and bumps the version in `pubspec.yaml`.

Tests and the release process are described in [icon_formatter/docs/TESTING.md](icon_formatter/docs/TESTING.md) and [docs/RELEASE.md](docs/RELEASE.md).

## Project structure

```
icon-formatter/
├── .github/                 CI and release workflows
├── docs/media/              screenshots and sample images used by this README
└── icon_formatter/          the app
    ├── lib/                 Flutter interface: app state, screens (Studio, Pack, Settings), workspace, services, widgets, l10n
    ├── native/icon_core/    Rust engine: symbol cut-out, plates and shapes, composition, icon matching, pack writing
    ├── rust/                flutter_rust_bridge layer (crate icon_bridge)
    ├── rust_builder/        Cargokit integration that compiles Rust inside the Flutter build
    ├── android/             Android app: installed apps, Shizuku, automatic updates, on-device pack, sharing
    ├── iconpack_template/   the pack project the base APK is built from
    ├── assets/              base icons, fonts, branding, base APK, template ZIP, release notes
    ├── tool/                build and maintenance scripts
    └── test/, integration_test/
```

## Privacy

- The app works offline. Background removal runs on the device, with the standard method or with the local AI model.
- There are no accounts, analytics, telemetry or automatic crash reports. The project includes no SDK of this kind.
- The app connects to the internet only in these cases:
  - **Update check**, once per start: the app asks `api.github.com` for the latest published release and tells you if a newer version exists. It is on by default and can be turned off in Settings › System. It installs nothing by itself.
  - **remove.bg**, only if you choose that method and save your own API key. Each image you process is sent to remove.bg. Checking the key and reading your credits also call the remove.bg API.
  - **AI model**: the U²-Net-p model (about 4.6 MB) is included in the app, with no download. The larger ISNet model is downloaded only when you tap **Download**, from the GitHub releases of the rembg project.
  - **External links:** the Ko-fi page and the remove.bg pricing page open in your browser, and only when you tap them.
- The remove.bg API key is kept in the operating system's secure storage.
- The app asks for these permissions: internet access (for the cases above), notifications (optional, for progress and new-app alerts), permission to install apps (only to install the pack), and the Shizuku permission (optional).
- On Android the app does not declare `QUERY_ALL_PACKAGES`. It sees only the apps it needs: launchers and compatible pack apps.
- The info you copy for a bug report contains no personal data.

## Known limits

- Tested only with the Nothing Launcher on Nothing OS. On other launchers the pack installs as a normal icon pack, but automatic application with Shizuku is designed for the Nothing Launcher.
- On Android, only apps with an icon on the home screen are listed. Apps without a home-screen icon and apps in a work profile do not appear.
- A pack built on the phone holds at most 2,000 icons.
- Without Shizuku, Android does not allow a silent install or selecting the pack in the launcher automatically.
- Icons with very thin outlines at plate opacity 0 may not look right.
- A pack made on another phone cannot be updated in place. N-Studio then offers to replace it, keeping the same icons and your changes.
- After you uninstall the pack, Android may keep its data. **Delete leftover data** in the Pack removes it when Android allows it.
- Background removal is rule-based. Uncertain results are marked in yellow so you can correct them by hand.
- The 5,000-icon stress test is a benchmark to compare versions. Its memory budget is a chosen threshold, not a measurement of any phone, and results depend on the device.

## Support

N-Studio is free. If you find it useful, you can buy the developer a coffee on [Ko-fi](https://ko-fi.com/imsteazyy). The link is also in the **Support the project** card in Settings.

To report a problem, open an issue on [GitHub](https://github.com/ImSteazyyy/N-Studio/issues) and attach the output of **Copy info** from Settings › System.

## Licence and credits

N-Studio is licensed under [AGPL-3.0-only](LICENSE). The Inter and Instrument Serif fonts are licensed under the SIL Open Font License 1.1. The full list of third-party components is in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and on the Licences page of the app.

N-Studio is an independent project and is not affiliated with Nothing Technology Limited, Google or any other company whose name appears here. Product names, logos and trademarks belong to their owners and are mentioned only to indicate compatibility. The "Nothing" style is the name of one of the app's looks and is not a claim of endorsement. The repository distributes no third-party icons: the app works on the icons present on the user's own device.

Developed with Claude (Anthropic) through Claude Code. Claude is listed as a co-author of the commits.
