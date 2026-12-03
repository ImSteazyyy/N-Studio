# N-Studio — Store listing

Copy for the GitHub release page and for any future store listing. Fields are in the order a store form asks for them. Character counts are given where a limit applies.

## Title

N-Studio — Icon, Widget & Dock Suite for Nothing OS

## Short description (80 characters maximum)

Icon, widget and dock suite for Nothing OS. Builds and installs icon packs.

## Full description (4,000 characters maximum)

N-Studio turns the icons on your phone, and the icons you collect from other sources, into one consistent set. Every icon gets the same plate, the same size and the same background. The result can be packaged as an icon pack and applied in the Nothing Launcher.

The Studio is where you start. Import PNG, JPG, WEBP or SVG images, a folder, a ZIP of icons, an existing icon pack, or the apps installed on your phone. Press Process all and every icon takes the same style. You can then adjust a single icon, copy the correction to the others, undo and redo each change, and search, sort or filter the whole set.

The Icons tab builds the pack. It matches your new icons to the apps on the phone and shows a status for each app: Matched, Checked, Uncertain, To check or Icon missing. An uncertain match says why it was made, and you can correct any match. Before you export, checks look for empty, small, dark or low-contrast icons.

On Android, N-Studio can install the pack and select it in the launcher. With Shizuku running, this needs no computer and no root. Without Shizuku, you confirm the installation in the system window and select the pack in your launcher settings. You can also export the pack as a ZIP or an APK and install it by hand. Once installed, the pack follows your apps: when you add, remove or change an app, the pack updates itself. Calendar icons show the current day.

Other tools in the app:

- The Edit icon page adjusts one icon, with its own symbol mode, plate shape, plate colour and plate opacity.
- Style presets: four built-in presets and your own. Presets can be shared as a file or as a QR code.
- Smart dock: pick up to six apps and apply the plate only to them.
- Pack inspector: opens an existing icon pack and lists what it contains, without changing it.
- Widget Studio: two home-screen widgets, one for the pack status and one for quick apps drawn with the pack icons.
- Projects (.nip files): save presets, settings and chosen images in one file, and open it on another device.
- Optional Gemini generator: makes icon candidates from a description, using your own Gemini API key. Nothing is sent until you accept the consent dialog and tap Generate.

N-Studio works offline. It has no accounts, no analytics and no telemetry. Background removal runs on the device. The app contacts the internet only for an update check (you can turn it off), for the background removal method that uses your own remove.bg key, for an optional model download, and for the Gemini generator.

The app is available in Italian, English, Spanish, French, German and Portuguese. It is free and open source under the AGPL-3.0-only licence.

N-Studio is an independent, community-made open-source project and is not affiliated with, endorsed, or sponsored by Nothing Technology Limited.

## Feature bullets

- Import images, folders, ZIP archives, icon packs and the apps on your phone.
- One style for every icon, with a translucent Lucent plate that follows the shape of the original icon.
- Edit any icon, with undo and redo, multi-select, search, sort and filter.
- Match icons to installed apps, review every match, and check the pack before export.
- Install the pack and select it in the launcher, with Shizuku or by hand.
- The pack keeps up to date when apps change, and the calendar icon shows today's date.
- Style presets you can share as a file or a QR code.
- Smart dock, Pack inspector and Widget Studio with two widgets.
- Save and open whole projects in .nip files.
- Optional Gemini generator with your own key.
- No accounts, no analytics, no telemetry.

## What's new in 1.0.0 (build 9)

- Studio: import images, folders, icon packs or the phone's apps, and turn them all into the same style.
- Adjustments for each icon, background removal, and plate shape and colour for each icon.
- Undo and redo, multi-select, search, sort and filter.
- Style presets you can share or import from a file.
- Pack: matches new icons to your installed apps, lets you check every match and builds the icon pack.
- Quality check and conflicts before you build the pack, with aliases and variants for other apps.
- Dynamic calendar: the calendar icon always shows today's date. Home-screen preview to check the result.
- Background like the pack: the background transparency matches the other icons.
- On Android you install and apply the pack directly, or export it and install it by hand.
- Automatic update: when you install a new app, the pack updates itself.
- Your apps: process the icons of installed apps and send them to the pack.
- Share with N-Studio and watched folder: images arrive in the Studio.
- Automatic backup and update check, which you can turn off in Settings.
- Welcome tour, which you can replay from Settings.
- Phase additions: Widget Studio (pack status and quick apps), Smart dock, Pack inspector, preset QR codes, .nip project files, and the optional Gemini generator with your own key.
- Two styles in the app interface, Nothing and Glass, in light or dark mode.
- Languages: Italian, English, Spanish, French, German and Portuguese.

## Categories and tags

- Category (primary): Personalization
- Category (secondary): Tools
- Tags: icon pack, icons, launcher, Nothing OS, Nothing Launcher, Shizuku, icon editor, icon styling, widgets, open source

## Content rating notes

- No advertising.
- No in-app purchases or paid features. The app is free.
- No user accounts and no sign-in to any service. The Gemini and remove.bg keys belong to the user and are stored on the device.
- No user-generated content is shared with other users. Generated and imported images stay on the device, except when the user sends a prompt to Gemini or an image to remove.bg.
- No violence, sexual content, gambling or gambling-like mechanics.
- Suggested rating answer: no restricted content. Users may generate images with the optional Gemini feature, so the listing should carry the note that generated images must be checked for third-party logos or trademarks.

## Data safety answers

- Does the app collect user data? No. The developer does not collect or receive any data from the app.
- Does the app share data with third parties? Only when the user starts one of these actions: a prompt and optional reference image are sent to Google Gemini after consent; an image is sent to remove.bg when that method is chosen with the user's own key; the update check and model download make ordinary HTTPS requests to GitHub.
- Is data encrypted in transit? Yes. All network requests use HTTPS.
- Can users request data deletion? Data lives on the device. Uninstalling the app removes it. The Gemini key is stored in the Android Keystore and is removed with the app.
- Is data processed on the device? Yes. Icon processing, matching and background removal (standard method, or the optional local model) run on the device.
- Are backups included? Settings and presets can be exported by the user. The Gemini key is excluded from backups.

## Permissions and reasons

| Permission | Why N-Studio asks for it |
|---|---|
| INTERNET | Update check, the optional remove.bg method, the optional model download, and the optional Gemini generator. Each use starts only from an action the user takes or a setting the user keeps on. |
| RECEIVE_BOOT_COMPLETED | Restarts the automatic pack check after the phone reboots, so new apps are noticed. |
| POST_NOTIFICATIONS | Shows progress while a batch runs and alerts about new apps. Optional. |
| REQUEST_INSTALL_PACKAGES | Asks Android to install the built pack when Shizuku is not used. The user confirms every install. |
| REQUEST_DELETE_PACKAGES | Asks Android to remove the previous icon pack before a new one is installed. The user confirms. |
| FOREGROUND_SERVICE | Keeps a batch running and visible in a notification while the app is in the background. |
| FOREGROUND_SERVICE_DATA_SYNC | Declares the data-sync type of that foreground service. |

Shizuku access is granted in the Shizuku app and is optional. The app also declares package-visibility entries so it can see launcher apps and compatible icon pack apps. It does not request the full list of installed apps.

## Screenshot checklist

Capture every screen on a clean emulator or a test device that has only N-Studio and a few demo apps with synthetic icons. Use English and set the clock to 09:41 with the demo status bar from `docs/media/PLAN.md`. Capture each screen in Nothing dark, and the appearance screen also in light.

Use only synthetic icons: 8 to 10 simple shapes in two colours with invented names such as "Weather Demo", "Notes Demo" or "Maps Demo". Do not show any real app icon, logo, launcher app icon from another vendor, store name, social network or the Shizuku logo. Check the status bar and menus for these as well. Do not show a path that contains a user name.

1. Studio, empty, with the Add sheet open and the sources visible (Nothing dark).
2. Studio, filled with synthetic icons and Process all finished (Nothing dark).
3. Studio, before and after comparison on one icon, with the white line in the middle (Nothing dark).
4. Icons tab, with the matched, uncertain and missing statuses visible (Nothing dark).
5. Edit icon page, with symbol mode and plate controls visible (Nothing dark).
6. Style sheet (Customise panel), with the Lucent plate and presets (Nothing dark).
7. Smart dock, with up to six demo apps in order (Nothing dark).
8. Widget Studio, with the Pack status and Quick apps previews (Nothing dark).
9. Pack inspector, reading a synthetic test pack (Nothing dark).
10. Settings, showing the update check and Privacy-related switches (Nothing dark).
11. Style sheet or Settings in light mode (`appearance-light.png` in `docs/media/SHOTS.md`).
12. Optional: Gemini generator page with the consent note visible and no key shown (Nothing dark). Do not show a real key.

Existing images in `docs/media/` (hero, calendar, onboarding, settings, studio GIFs) were captured with build 1 in Italian and must be captured again before they are used in a listing. Replace them only with the synthetic captures above.

## Notes for whoever updates this listing

- The release file names still use the IconFormatter prefix in `docs/RELEASE.md`. Update the listing if the workflow changes.
- The minimum Android version in the code is API 24 (Android 7.0). Widget pinning needs Android 8.0.
- Keep the disclaimer in the full description and on the release page.
