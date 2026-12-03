# Google Play Console Listing — N-Studio (1.1.0)

> Package / Application ID: `com.n_studio`
> Version: `1.1.0` (`versionCode: 11` for `gplay` AAB)
> Category: Personalization
> Content rating: Everyone (PEGI 3 / ESRB E)
> Contact & Privacy: On-device processing; no ads, no analytics, no user accounts.

---

## English (en-US / Default)

### App Name (max 30 chars)
`N-Studio: Icon & Widget Maker`

### Short Description (max 80 chars)
`Restyle app icons, build Android icon packs, custom widgets, and wallpapers.`

### Full Description
N-Studio turns mixed app icons into one cohesive, clean icon pack directly on your device — with no PC required.

**Key Features**
- **Studio & Local AI Cut-out**: Import PNG, JPG, WEBP, folders, ZIPs, or existing icon packs. Remove backgrounds offline with the bundled U²-Net model, refine edges manually with the brush eraser/restore tool, and batch-apply consistent plates, scale, and colour decontamination.
- **2-Layer Glass & Translucent Plates**: Customize Dark and Light plate opacity independently (`22%` dark default) and switch looks in seconds by reusing cached foreground glyphs.
- **Icons Pack Builder**: Automatically matches icons to your installed apps, highlights missing or doubtful matches, previews your pack on a mock launcher home screen, and exports a signed APK or applies directly via Shizuku.
- **Custom Home Widgets**: Design dot-matrix clock, battery, quick-app dock, and agenda widgets with a layer-based editor.
- **Procedural Wallpaper Generator**: Create AMOLED and coloured wallpapers offline across 15 styles — including Fluid, Smoke, Slime, Glass, Aurora, Mesh, Fluted, Orbital, and Dot Grid — using up to 4 HEX colours.
- **Extra Tools**: Shape Studio, Smart Dock, Pack Inspector, QR `.nip` Preset Share, and optional Gemini AI icon generation using your own API key.

**Privacy First**
All image processing, icon pack building, and wallpaper rendering run locally on your device. No ads, no tracking, no accounts.

### Release Notes (`1.1.0`)
- Redesigned Icons tab with 2-column grid, status filter chips, and live Shizuku apply progress
- 2-layer plate recomposition (`22%` dark default) reusing cached level-1 foreground glyphs
- Instant Studio image import without blocking dialogs
- Restored single-icon editor with direct access to manual brush cut-out
- Wallpaper Generator expanded to 15 styles (Fluid, Smoke, Slime, Glass, and more) with up to 4 HEX colours
- Custom Widget builder and N-Studio pill sliders across the app

---

## Italiano (it-IT)

### Nome app (max 30 caratteri)
`N-Studio: Icone e Widget`

### Descrizione breve (max 80 caratteri)
`Uniforma le icone, crea icon pack Android, widget personalizzati e sfondi.`

### Descrizione completa
N-Studio trasforma le icone delle tue app in un icon pack coerente e pulito direttamente sul telefono, senza bisogno del PC.

**Funzioni principali**
- **Studio e scontorno AI locale**: importa immagini PNG, JPG, WEBP, cartelle, ZIP o icon pack. Rimuovi lo sfondo offline con il modello U²-Net integrato, rifinisci i bordi con il pennello Cancella/Ripristina e applica in blocco piatto, dimensioni e pulizia dei colori.
- **Sistema a 2 livelli (Glifo + Piatto)**: regola separatamente l'opacità del piatto scuro e chiaro (22% di default per lo scuro) e cambia stile rapidamente riutilizzando i glifi in cache.
- **Icons Pack Builder**: abbina automaticamente le icone alle app installate, gestisci le icone mancanti o da rivedere, prova l'anteprima del launcher ed esporta l'APK firmato o applicalo subito con Shizuku.
- **Widget personalizzati**: crea widget per la schermata Home con orologio a matrice, batteria, dock rapida ed editor a livelli.
- **Generatore Sfondi procedurale**: genera sfondi AMOLED o colorati offline in 15 stili (tra cui Fluido, Smoke, Melma, Glass, Aurora, Mesh, Fluted e Griglia) scegliendo fino a 4 colori dal picker HEX.
- **Strumenti Extra**: Shape Studio, Smart Dock, Pack Inspector, condivisione preset `.nip` via QR e generazione opzionale con la tua chiave API Gemini.

**Privacy al primo posto**
Tutta l'elaborazione delle immagini, la creazione dei pack e il rendering degli sfondi avvengono localmente sul dispositivo. Nessuna pubblicità, nessun tracciamento, nessun account.

### Note di rilascio (`1.1.0`)
- Nuova scheda Icons con griglia a 2 colonne, filtri rapidi e barra di avanzamento Shizuku
- Sistema a 2 livelli con cache dei glifi e opacità scura predefinita al 22%
- Importazione istantanea delle immagini in Studio
- Editor singola icona con accesso diretto al pennello di scontorno manuale
- Generatore sfondi con 15 stili (Fluido, Smoke, Melma, Glass, ecc.) e fino a 4 colori HEX
- Nuovo layout per Widget ed elementi N-Studio in tutta l'app

---

## Play Console Submission Checklist

- **Signed App Bundle**: `release/1.1.0/N-Studio-1.1.0-gplay.aab` (built with `flutter build appbundle --release --flavor gplay --build-number 11`)
- **Data Safety**:
  - Data collected: None (all processing happens on-device; optional Gemini API key is stored locally in Android Keystore and sent only to Google Gemini when the user triggers AI generation).
  - Ads: No.
  - In-app purchases: Yes (N-Studio Pro unlock via Google Play Billing).
- **Graphic Assets** (see `docs/release_assets/` and `docs/media/`):
  - App icon: 512 × 512 PNG
  - Feature graphic: 1024 × 500 PNG
  - Phone screenshots: at least 2–8 screenshots (1080 × 2400 or 9:16) covering Studio, Icons, Widgets, Wallpaper Generator, and Extras.
