# Icon Formatter 1.0.0

**Released:** 2026-11-19

First public release of Icon Formatter — an Android app (Flutter + Rust + Kotlin, AGPL-3.0) that turns app icons into a consistent icon pack in the Lucent translucent squircle style.

---

## What it does

- **Studio:** import images (PNG, JPG, WEBP, SVG), folders, icon packs (ZIP/APK), or installed apps on your phone. Transform them into a consistent style with per-icon adjustments and on-device background removal.
- **Pack builder:** match new icons to installed apps, review match confidence (**Matched**, **Checked**, **Uncertain**, **To check**, **Icon missing**), and build an installable icon pack.
- **Launcher integration (Shizuku):** with optional Shizuku authorization, silently installs the generated pack and selects it directly in the launcher. Without Shizuku, standard system installation confirmation and manual launcher selection are supported.
- **Dynamic calendar:** automatic date switching on the calendar icon. The pack provides both dynamic declarations and a fixed icon for today, with morning auto-updates or an immediate "Update day" action.
- **Background like the pack:** normalises background transparency (e.g. for calendar sheets or cut-out cache items) to seamlessly match the pack.
- **Automatic updates:** automatically monitors for newly installed apps and updates the icon pack.
- **Presets:** 4 built-in presets (**Squircle · Colour**, **Squircle · Mono**, **Circle · Colour**, **Circle · Mono**) plus custom user presets that can be shared and imported.

---

## Appearance

- **Nothing-style UI:** black, grey cards, serif titles, red accent, and frosted floating bars.
- **Light, dark, and system themes:** smooth circular transition animation originating from the tap coordinate.
- **Responsive bottom navigation bar** that bends gracefully while scrolling.
- **Base icons:** Circle and Squircle included out of the box, with support for importing and calibrating custom base icons.

---

## Languages

Full support for 6 languages:
- English
- Italian
- Spanish
- French
- German
- Portuguese

The app automatically follows the device language and can be manually changed in **Settings › Appearance**.

---

## Installing

Download the APK matching your device architecture:

| Asset | Architecture / Device |
|-------|-----------------------|
| `IconFormatter-1.0.0-arm64-v8a.apk` | Most modern Android devices (arm64, 64-bit) — **Recommended** |
| `IconFormatter-1.0.0-armeabi-v7a.apk` | Legacy 32-bit ARM devices |
| `IconFormatter-1.0.0-x86_64.apk` | Android emulators on PC / x86_64 devices |
| `IconFormatter-1.0.0-universal.apk` | Universal package supporting all architectures |

> [!IMPORTANT]
> **Upgrading from builds prior to 1.0.0+5:**  
> Releases starting from build 5 use a permanent, stable release signing key. Builds prior to `1.0.0+5` were signed with a debug key. Android will refuse in-place updates across different signing keys ("signatures do not match"). You must perform a one-time uninstall of the pre-build 5 app before installing this release (back up your settings beforehand via Settings if needed). Future updates will install seamlessly over this release.

---

## SHA-256 Checksums

Checksums for the official signed release assets (`IconFormatter-1.0.0+9`):

```
f3fc81e46d1e5952904b7d9df9945b94b6be0ebcb02c7283825cf998458d2e5f  IconFormatter-1.0.0-arm64-v8a.apk
34a3264d01f0703c403e7fc09074284db9b224d828bdb6d687a08d44a514540c  IconFormatter-1.0.0-armeabi-v7a.apk
36a50dbf3fe3aba53c120993505c10880214047a50b0413fc73f190d51b2e9b5  IconFormatter-1.0.0-x86_64.apk
b79dd9fbc2a76318e2dd78140c094553f3c5e8b37a238a928d360351082bb470  IconFormatter-1.0.0-universal.apk
```

To verify on Windows (PowerShell):
```powershell
Get-FileHash IconFormatter-1.0.0-arm64-v8a.apk -Algorithm SHA256
```

On Linux / macOS:
```bash
sha256sum IconFormatter-1.0.0-arm64-v8a.apk
```

---

## Privacy & Network Disclosure

- **100% Free & Open Source:** No ads, no account creation, no analytics or telemetry SDKs.
- **On-device first:** Background removal and pack compilation run locally on your device.
- **Network requests occur solely for:**
  - **Release update check:** checks GitHub Releases via `api.github.com` once on launch (can be toggled off in *Settings › System*).
  - **Optional local AI model:** downloads the U²-Net-p model (~4.6 MB) from GitHub releases only upon explicit user request.
  - **Optional remove.bg integration:** calls remove.bg API only if configured with the user's personal API key.
  - **External links:** opens developer Ko-fi page or remove.bg pricing only when explicitly tapped.

---

## Notes & Compatibility

- Tested specifically on **Nothing Launcher** on Nothing OS. On third-party launchers, the generated APK installs as a standard icon pack, but automatic launcher selection via Shizuku is tailored for Nothing Launcher.
- Minimum requirement: Android 7.0+ (API 24).
- Component licences and attributions are detailed in [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md).
