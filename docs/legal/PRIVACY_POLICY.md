# Privacy Policy — N-Studio

**Effective Date:** November 29, 2026  
**Developer:** Andrea (ImSteazyyy)  
**App Package:** `com.nstudio.app`  

## 1. Overview
N-Studio is designed as an **on-device** icon studio and Android icon pack builder. Your privacy is central to how the app works: **N-Studio does not collect, sell, rent, or transmit your personal data to developer-owned servers.**

## 2. Data Processed Locally on Your Device
All core features run locally on your device:
- **Images and Icon Files:** Icons, images, and `.nip` project files you import, edit, or export are processed locally on your device.
- **Installed Applications List:** On Android, N-Studio queries installed launcher activities (`MAIN` / `LAUNCHER`) locally to match your icons with installed apps and build your custom icon pack. This list never leaves your device.
- **Settings and Projects:** Your preferences, presets, and pack builder state are stored locally in the app's private storage.

## 3. Optional Third-Party & System Integrations
N-Studio only communicates externally or with system tools when you explicitly choose to use optional features:
- **Optional Gemini API Integration:** If you choose to enable the optional AI generator and enter your own Google Gemini API key, your key is stored encrypted on your device using Android Keystore (`GeminiKeyStore` / secure storage). Prompts or images sent through that feature go directly from your device to Google's Gemini API under Google's own terms and privacy policy.
- **Optional Shizuku Integration:** If you grant Shizuku permission, N-Studio uses Shizuku locally on your device solely to install and select your generated icon pack (`com.nstudio.pack.device`) on supported launchers.
- **Optional Update Check:** If enabled in Settings, the app may perform a lightweight check for new release metadata. You can disable this at any time.

## 4. Permissions
N-Studio requests only permissions required for the features you use:
- **Notifications (`POST_NOTIFICATIONS`):** Progress notifications during batch icon rendering and dynamic calendar refresh alerts.
- **Install / Uninstall Generated Packs (`REQUEST_INSTALL_PACKAGES`, `REQUEST_DELETE_PACKAGES`):** Used only for installing or removing icon packs you build yourself.
- **Wallpaper (`SET_WALLPAPER`):** Used only when you explicitly apply a generated wallpaper from Extras.
- **Internet (`INTERNET`):** Used only for optional user-triggered features (such as optional Gemini API requests with your own key).

## 5. Children's Privacy
N-Studio is a general utility and customization tool and does not knowingly collect personal information from children.

## 6. Contact
For privacy questions or support requests, please contact the developer through the support email listed on the Google Play Store listing.
