# N-Studio 1.0.0 — Google Play Store Listing & Release Kit

## 1. App Identity & Build Info
- **App Name:** N-Studio
- **Package ID (`applicationId`):** `com.nstudio.app`
- **Version:** `1.0.0` (`versionCode: 1`)
- **App Bundle (`.aab`):** `icon_formatter/build/app/outputs/bundle/release/app-release.aab`
- **In-App Product (Pro):** `nstudio_pro` (Non-consumable / One-time unlock — configure under *Monetize > Products > In-app products* in Play Console)

---

## 2. Store Listing (English — Primary)

### App Name (max 30 chars)
`N-Studio`

### Short Description (max 80 chars)
`On-device Android icon studio, Dark & Light plates, and instant icon packs.`

### Full Description (max 4000 chars)
Turn any app icon, logo, or existing icon pack into a cohesive home screen setup — processed 100% locally on your Android device.

**Studio & On-Device Cut-Outs**
• Clean dark or solid rounded backgrounds automatically with a hybrid on-device engine (no cloud uploads required).
• Fine-tune edge cleanup, optical centering, scale, and placement with live Before / After previews.
• Choose from curated styles including translucent dark glass, light plates, monochrome, and Nothing-inspired presets.

**Dark & Light Icon Variants**
• Generate both Dark and Light icon plates sequentially — including dynamic 31-day calendar variants.
• Preview Light and Dark icons directly inside the grid and export packs that adapt seamlessly to your phone theme.

**Instant Android Icon Packs**
• Automatically match installed apps with your generated icons.
• Export standalone icon pack APKs (`com.nstudio.pack.device`), ZIP archives, or apply packs directly via Shizuku on supported launchers such as Nothing Launcher.
• Built-in dynamic clock and 31-day calendar support.

**Extras & N-Studio Pro**
• Smart Dock, Shape Studio, Wallpaper Generator, QR sharing, and `.nip` project backups.
• Unlock **N-Studio Pro** (`nstudio_pro`) for Pro wallpaper styles, Shape Studio, `.nip` projects, Smart Dock, and Widget Studio.

**Privacy First**
• All icon processing runs locally on your phone.
• Your installed-apps list never leaves your device.
• Optional AI generator uses your own encrypted Gemini API key stored in Android Keystore.

---

## 3. Scheda Store (Italiano)

### Nome app
`N-Studio`

### Descrizione breve (max 80 caratteri)
`Studio icone in locale per Android, varianti Chiaro/Scuro e icon pack pronti.`

### Descrizione completa
Trasforma qualsiasi icona, logo o icon pack esistente in un set uniforme per la tua home Android, con elaborazione interamente in locale sul dispositivo.

**Studio e ritaglio in locale**
• Rimuove automaticamente sfondi scuri o pieni con un motore ibrido su dispositivo (nessun caricamento sul cloud).
• Regola pulizia dei bordi, centratura ottica, scala e posizione con anteprima Prima / Dopo in tempo reale.
• Scegli tra stili dedicati tra cui vetro traslucido scuro, piatto chiaro, monocromatico e preset in stile Nothing.

**Icone in modalità Chiara e Scura**
• Genera in sequenza entrambe le varianti Scura e Chiara per le tue app e per tutti i 31 giorni del calendario dinamico.
• Controlla l'anteprima Chiara e Scura direttamente nella griglia prima di esportare o applicare il pack.

**Icon Pack Android pronti all'uso**
• Abbina automaticamente le app installate alle icone generate.
• Esporta l'icon pack come APK (`com.nstudio.pack.device`), archivio ZIP oppure installalo e applicalo direttamente tramite Shizuku sui launcher compatibili (come Nothing Launcher).
• Supporto integrato per orologio dinamico e calendario a 31 giorni.

**Extras e N-Studio Pro**
• Smart Dock, Shape Studio, Generatore di sfondi, condivisione QR e progetti `.nip`.
• Sblocca **N-Studio Pro** (`nstudio_pro`) per stili sfondo Pro, Shape Studio, progetti `.nip`, Smart Dock e Widget Studio.

---

## 4. Release Notes (`1.0.0`)
**EN:**
`N-Studio 1.0.0 — First Google Play release! Includes on-device icon cut-outs, sequential Dark & Light icon + 31-day calendar generation, improved icon pack compatibility, in-app Privacy Policy & Terms of Service, and N-Studio Pro via Google Play Billing.`

**IT:**
`N-Studio 1.0.0 — Prima release su Google Play! Include ritaglio icone in locale, generazione sequenziale Chiaro/Scuro per app e calendario a 31 giorni, compatibilità migliorata per gli icon pack, Privacy Policy e Termini di servizio in-app e sblocco N-Studio Pro tramite Google Play Billing.`

---

## 5. Play Console Data Safety & Legal Checklist
- **Data collected:** None (no analytics, no developer backend, no account creation).
- **Data shared:** None (unless the user optionally enters their own Gemini API key and triggers the optional generator, which talks directly to Google Gemini API).
- **Installed apps query (`LAUNCHER` intent filter):** Used locally on-device only to match icons to installed apps; not transmitted off-device.
- **Privacy Policy & Terms of Service:** Ready in `docs/legal/PRIVACY_POLICY.md` and `docs/legal/TERMS_OF_SERVICE.md` (and viewable in-app under **Settings > About** and onboarding).

---

## 6. Graphic Assets & Trailer
- **App Icon (512x512):** `docs/release_assets/play_store/app-icon-512.png`
- **Feature Graphic (1024x500):** `docs/release_assets/play_store/feature-graphic-1024x500.png`
- **Phone Screenshots (1080x1920, 9:16):** `docs/release_assets/play_store/01-*.png` .. `06-*.png`
- **Promo Trailer (1080x1920, 9:16 MP4):** `docs/release_assets/play_store/nstudio-1.0-trailer-9x16.mp4`
