# N-Studio — Icon, Widget & Dock Suite for Nothing OS

This folder describes the files attached to the public GitHub release of N-Studio, formerly published as Icon Formatter. It covers what each file is, how to check it, how to install it, what the app does, what it sends over the network, and what is still unverified.

> **Disclaimer:** N-Studio is an independent, community-made open-source project and is not affiliated with, endorsed, or sponsored by Nothing Technology Limited.

Version 1.1.0, build 10 (`version: 1.1.0+10` in `icon_formatter/pubspec.yaml`).

## What the release files are

| File | What it is |
|---|---|
| `N-Studio-1.1.0-arm64-v8a.apk` | Build for 64-bit ARM phones. This is the right choice for most current phones, Nothing phones included. |
| `N-Studio-1.1.0-armeabi-v7a.apk` | Build for older 32-bit ARM phones. |
| `N-Studio-1.1.0-x86_64.apk` | Build for x86_64 devices, such as Android emulators and some ChromeOS machines. |
| `N-Studio-1.1.0-universal.apk` | One file that runs on every architecture. It is larger than the split builds. |
| `SHA256SUMS.txt` | SHA-256 checksums of the four APK files. |

The file names follow the release workflow described in `docs/RELEASE.md`. If the workflow changes the names, update this table to match.

All APKs are signed with the project's permanent release key. Its SHA-256 certificate fingerprint is:

```
443caf8009f0342c9abf74fa2f02cfdfe11aa560690c994dce565d2cf2fdf9ab
```

Any APK that claims to be N-Studio but carries a different signing certificate did not come from this project.

## Verify the download

Check the checksum first. Put the APK and `SHA256SUMS.txt` in the same folder.

On Linux, macOS or Git Bash on Windows:

```bash
sha256sum -c SHA256SUMS.txt
```

In PowerShell, print the hash of the file and compare it with the matching line in `SHA256SUMS.txt`:

```powershell
Get-FileHash .\N-Studio-1.1.0-arm64-v8a.apk -Algorithm SHA256
```

To check the signing certificate, use `apksigner` from the Android SDK build-tools:

```bash
apksigner verify --print-certs N-Studio-1.1.0-arm64-v8a.apk
```

The output contains a line starting with `Signer #1 certificate SHA-256 digest`. Its value must match the fingerprint above.

## Install

1. Choose the APK that matches your phone. If you are unsure, use the universal APK.
2. Download the APK and check it as described above.
3. Open the APK on the phone. Android asks whether to allow installs from the app you opened it with, such as your browser or file manager. Allow it for that source only. You can turn the permission off again afterwards.
4. Confirm the installation.
5. Open N-Studio. A short welcome tour explains the language, the automatic updates and the optional permissions. You can replay it from Settings.

**Upgrading from a build before 1.0.0+5.** Builds before 1.0.0+5 were signed with a debug key, and Android refuses to update an app when the signing key changes. Export your settings and presets first (Settings › Backup), then uninstall the old build, install this one and restore the backup. Later releases install over this one without any extra step.

### Shizuku (optional)

[Shizuku](https://shizuku.rikka.app/) is a free app that lets other apps use some system functions without a computer and without root. It works through the phone's wireless debugging. Install Shizuku, start it, and grant N-Studio access when N-Studio asks.

With Shizuku running, N-Studio can install the icon pack silently and select it in the launcher. It also refreshes the calendar icon each morning and runs the automatic updates. Without Shizuku, the app asks Android to install the pack, and you confirm the install in the system window. You then select the pack in your launcher's icon pack settings by hand. Shizuku is never required.

## Requirements

- Android 7.0 or later (minimum API level 24). Pinning a home-screen widget needs Android 8.0 or later, and the app checks the version before offering it.
- Nothing OS 5 is recommended. Automatic application through Shizuku is designed for the Nothing Launcher.
- Icon processing runs on the phone, so large icon sets take longer on older devices.

## What the app does

N-Studio redraws icons from different sources in one style, matches them to the apps installed on the phone, and packages the result as an icon pack.

**Studio.** Import PNG, JPG, WEBP or SVG images, a folder, a ZIP of icons, an icon pack (APK or ZIP), or the apps on the phone. Press Process all and every icon takes the same plate, size and background. Each icon can be adjusted, undo and redo work on every change, and a set can be searched, sorted and filtered. A watched folder sends new images to the Studio automatically.

**Icons tab.** Pairs the new icons with the installed apps. Each app gets one of five statuses: Matched, Checked, Uncertain, To check or Icon missing. An uncertain match states its reason, such as the same package name, the same name or visual similarity, and any match can be corrected. Checks look for empty, small, dark or low-contrast icons before export. Exports are available as a folder, a ZIP or an APK.

**Edit icon page.** Adjust one icon with its own symbol mode (automatic, normal, plate colour or full edge), plate shape, plate colour and plate opacity. Corrections are saved and reapplied each time the pack is rebuilt.

**Lucent plate.** Each icon sits on a translucent circle or squircle that follows the shape of the original icon. The symbol keeps its colours, or takes one colour for the whole set.

**Style presets.** Four built-in presets (Squircle · Colour, Squircle · Mono, Circle · Colour, Circle · Mono) and your own presets. A preset can be shared as a file or as a QR code, and imported on another device. The app interface offers a Nothing style and a Glass style.

**Dock Customizer (Smart dock in the app).** Pick up to six apps, put them in order, and apply the plate only to those icons.

**Pack inspector.** Opens an existing icon pack (ZIP or APK) and reads what it contains: icon count, covered apps, calendar entries and missing drawables. It does not change the pack.

**Widget Studio.** Two home-screen widgets. Pack status shows how many apps are matched, how many changes need review and when the last check ran. Quick apps shows up to six apps drawn with the pack icons, and a tap opens the app.

**Pack app.** The installed pack has its own app with every icon, a search box and filters for all, installed and missing icons.

**Dynamic calendar.** The pack declares calendar icons that change with the date. If the launcher does not change the day by itself, N-Studio updates the pack each morning with Shizuku, or straight away with Update day.

**Projects (.nip files).** Save presets, settings and the images you chose into one `.nip` file, and open it later or on another device. Opening a project offers Merge or Replace, and Replace says clearly that it removes the current presets and settings.

**Optional Gemini generator.** Makes square icon candidates from a text description, using your own Gemini API key. The key is encrypted on the device with the Android Keystore and is never shown again after you save it. Nothing is sent to Google until you accept the consent dialog and tap Generate. The page reminds you to check generated images for third-party logos or trademarks.

**Developer mode.** Hidden options live in Settings. They are turned on by tapping through a short sequence, and they can be hidden again. They include an editable Gemini model id.

## Privacy

- There are no accounts, no analytics, no telemetry and no automatic crash reports. The project includes no advertising SDK.
- Icon processing and background removal run on the device. The app works offline for everything except the items below.
- The app connects to the internet only in these cases:
  - **Update check** once per start, which asks the GitHub API for the latest release. It is on by default, you can turn it off in Settings, and it installs nothing by itself.
  - **remove.bg**, only if you choose that background removal method and save your own API key. Each image you process with it is sent to remove.bg.
  - **AI model**: the U²-Net-p background model (about 4.6 MB) is included in the app. The larger ISNet model is downloaded only when you tap Download, from the GitHub releases of the rembg project.
  - **Gemini generator**, only after you accept the consent dialog and tap Generate. The prompt and an optional reference image are sent to Google's Gemini API.
  - **External links** such as the Ko-fi page or the remove.bg pricing page, which open in your browser only when you tap them.
- Your Gemini key and your remove.bg key stay on the device. They are kept in the Android Keystore or in the operating system's secure storage, and they are not part of backups. The key is sent only inside the request to the service it belongs to.
- N-Studio does not request access to the full list of installed apps. It sees the launcher apps and the packages it needs.
- The "Copy info" text in Settings › System contains no personal data.

## Permissions

N-Studio asks for these Android permissions. Each one is explained in the store listing.

- Internet access, for the network cases listed above.
- Notifications, optional, for progress and new-app alerts.
- Install apps, only to install the pack when Shizuku is not used.
- Delete apps, only to remove the previous icon pack, and Android asks you to confirm.
- Run a background data-sync service and receive boot events, so that the pack can keep up with new and removed apps.

Shizuku access is granted inside the Shizuku app and is not a permission in the manifest.

## Known limits

- Launcher behaviour has been verified on the maintainer's device only, a Nothing phone running the Nothing Launcher. Other launchers install the pack as a normal icon pack, but automatic application is designed for the Nothing Launcher.
- Only apps with an icon on the home screen are listed. Apps without a home-screen icon and apps in a work profile do not appear.
- A pack built on the phone holds at most 2,000 icons.
- Without Shizuku, Android does not allow a silent install or an automatic launcher selection.
- Very thin outlines can look wrong at plate opacity 0.
- Plate opacity calibration is still pending.
- A pack made on another phone cannot be updated in place. N-Studio offers to replace it and keeps the same icons and your changes.
- After uninstalling the pack, Android may keep its data. Delete leftover data in the Pack removes it when Android allows it.
- Background removal is rule-based. Uncertain results are marked in yellow so you can correct them.
- Camera scanning of QR codes is not included. A preset QR code can be shown and copied, and a received code can be pasted.
- Widget Studio provides two widgets.
- The Gemini response format has been checked against the API documentation, but it still has to be verified on a device.
- The 5,000-icon stress test is a benchmark for comparing builds. Its memory budget is a chosen threshold and not a measurement of any phone.

## Source, licence and credits

N-Studio is licensed under [AGPL-3.0-only](https://github.com/ImSteazyyy/icon-formatter/blob/main/LICENSE). Source code, build instructions and the release process are in the repository: https://github.com/ImSteazyyy/icon-formatter

The Lucent rendering engine contains code derived from [nothing-icongen](https://github.com/linuxct/nothing-icongen) by linuxct, also AGPL-3.0-only. The Inter and Instrument Serif fonts are licensed under the SIL Open Font License 1.1. The full list of third-party components, with their licences, is in [THIRD_PARTY_NOTICES.md](https://github.com/ImSteazyyy/icon-formatter/blob/main/THIRD_PARTY_NOTICES.md) and on the Licences page of the app.

Product names and trademarks belong to their owners. They appear only to say which phones and launchers the app supports. The repository distributes no third-party icons. The app works with the icons present on the user's own device.

## Report a problem

Open an issue at https://github.com/ImSteazyyy/icon-formatter/issues and attach the output of Copy info from Settings › System.
