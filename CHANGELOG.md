# Changelog

## 1.1.1

I’ve refined how N-Studio cuts out icons. The Icons tab now starts from the original icon when it generates a light or dark version. That prevents a second cut-out pass on an already processed image. I also fixed the extra background that made Gboard look darker than the other icons in the pack.

- **Wallpaper Generator.** Try three new styles, Concentric, Grid, and Dot Wave. Pick up to four HEX colors, tweak density and glow, and export your wallpaper as a 4K PNG.
- **Pack Inspector.** Rescan a pack, spot duplicate app assignments, and export a TXT report.
- **Widget Editor and QR Share.** Edit widget layers, undo changes, and save preset QR codes as PNG images.
- **Studio and Settings.** Open generated icons directly in Studio, check Shizuku status, and restore excluded apps.
- **Calendar.** Refresh dynamic calendar icons from Settings.

### Looking ahead to 1.1.2

I’ll focus on light icons. Their cut-outs and edges still need work to match the consistency of the dark versions.

## 1.1.0 — 2026-12-03
This release introduces the N-Studio visual overhaul, 2-layer cached plate recomposition, instant Studio imports, expanded Wallpaper Generator styles, and the custom Widget builder.

### Studio, Pack and cache
- The Studio fills only from explicit imports and from its own saved list: nothing is added from the icon pack or from a watched folder that was not chosen to be watched at start-up.
- Icons from an APK or icon pack keep the highest density available (xxxhdpi first) and are never resized on import; the Pack resizes them when it builds the pack.
- Pack: the matched icons sit right under the search bar, with a Dark / Light switch to preview the tiles on either ground.
- Send to Pack sends the original source (or the saved cut-out), so the Pack plates each icon once, and not the Studio's plated output.
- Saved cut-outs are kept within 256 MB and 3000 files: the least recently used ones go first, and those of icons still in use are kept. The image cache is capped at 64 MB.
### Look and feel
- Menus and the icon style sheet: a clean header with a count, readable section headers and rows of 56 dp. The style sheet sizes to its content (at most 85% of the screen). Content that scrolls under a header or the nav bar fades out. Disabled buttons keep a grey label on a tonal fill. The Before/After preview shows each image only on its own side, with no labels over the images.
- A design system with one set of colours, radii and spacing. Dark mode can use true black (AMOLED), which saves power on OLED screens.
- Titles, rows, chips and dialogs follow the same rules on every screen. Empty screens (Studio and the Icons tab) show a short before-and-after picture, a three-step guide and one main button.
- Optional dot-matrix font (Doto) for page titles, and an optional glyph glow. Both are off by default and live in Settings.
- Notifications and haptics for finished work. Each one can be turned off, and both stop in power-saving mode.
- The icon pack's own screen follows the new look: true black in dark mode, a clean light theme, and the same search bar, chips and cards.
- Studio: one clear action in the header (Clean all, then Send to Pack, with a count while cleaning). The style is a real button with a swatch and a Change pill, and the "..." menu is a sheet in groups (Selection, Cleaning, Save and share, Project, View), with reasons on the rows that cannot run.
- Menus: every menu in the app is the same sheet, with grouped rows of at least 56 dp. Pack, Bases, Shape Studio and the item menus use it too.
- Settings > Appearance: the bottom navigation bar can be made smaller or larger (80 to 125 %), with a live preview.
- Settings > Pack and Export: the style and file-name choices are one-tap segments, the cut-out mode and the preset are list sheets, and the sensitivity, bar size and position sliders say what they change.

### Getting started
- A welcome guide on first start explains the Studio, the pack and the main settings. You can replay it from Settings.
- Developer mode is hidden until you unlock it in Settings. It shows the advanced options, such as the model field of the AI generator.

### Widgets
- Widget tab, between Icons and Settings: build your own home-screen widgets from text (with clock, date and battery tokens), shapes, images, pack icons and a battery ring or bar.
- Four starter templates (clock, date and battery, shape dock, blank). Undo and redo, layer reorder, duplicate and delete, and a 2x2, 4x2 or 4x1 grid size.
- The widgets are drawn on the phone from the saved design, so the clock and the battery stay current without opening the app.
- The pack status and Quick apps widgets are back, reachable from the Widget tab.

### Editing
- Icon Studio editor: a single view for adjusting each icon, with an immediate preview.
- Colour decontamination: the edges of an icon lose the tint of the old background, so the icon sits cleanly on the plate.
- .nip projects: save a whole piece of work in one file and open it again later.
- Local AI cut-out: the U²-Net-p model ships inside the app, so the standard cut-out uses AI with no download. The larger ISNet model stays an optional download.
- Glyph placement: every icon's symbol fills 75% of the plate, using the real plate size. Small symbols are enlarged up to 3x their own size and stay smaller than the box when they would need more. Star, flower and teardrop plates keep the symbol inside the shape.
- Icon pack import: an option to import only the icons of the apps installed on this phone. It is on by default for a pack with an appfilter.xml, with the count shown ("Importing 87 of 2140 icons"); the choice lasts for the session. Icons keep the app name and package, so the Pack matches them exactly. Plain images and folders without an appfilter are not affected.

### Extras
- Smart dock: arrange the apps on your dock with suggested picks.
- Pack inspector: check what a built pack contains and where something is missing.
- Icon suggestions: apps without an icon get one or more matches from your pack.
- QR share: share a pack or a link as a QR code.
- Wallpaper generator: 15 procedural styles (including **Fluid**, **Smoke**, **Slime**, **Glass**, **Aurora**, **Mesh**, **Topo**, **Fluted**, **Matrix**, **Bauhaus**, **Orbital**, **Dots**, **Linear**, **Radial**, and **Solid**), each with live preview and sliders for angle, blur, opacity, scale, and grain. Pick up to 4 colours with the shared HEX picker (`#RRGGBB` / `#RGB`). Styles are drawn from a seed and saved in `wallpaper_styles.json`.
- Icons & Pack builder: new 2-column app grid with status filter chips (`Review`, `Missing`, `Matched`, `All`), pack summary card with home preview and live Shizuku apply progress bar, single-icon editor with manual brush cut-out, and 2-layer plate opacity recomposition (`22%` dark default) reusing cached level-1 glyphs.
- Instant Studio import: direct image files (PNG/JPG/WEBP) are added to Studio immediately without blocking dialogs, copying work files in the background.
- AI generator: create icons with your own Gemini API key. The key is stored on the device and only sent to Google when you generate.
- Extras page redesigned as cards grouped under Create, Tools and Share, each with a short illustration. A card that is still locked says why (the AI generator needs its key and consent).

### Clock
- Clock icons are in progress. See `docs/CLOCK.md` for the current state.

### Other
- Widgets show the state of your pack on the home screen.
- Fixes from the UX pass: labels wrap at large text sizes instead of being cut, and the Settings export no longer offers a pack colour picker. The pack always uses the Mono & Red accent.

## 1.0.0 — 2026-11-20

First public release.

### What it does

- **Studio:** import images (PNG, JPG, WEBP, SVG), folders, icon packs or installed apps on your phone and convert them all into a unified Lucent translucent squircle style. Supports per-icon manual tweaks and on-device background removal.
- **Pack builder:** match new icons to installed apps, review match status (**Matched**, **Checked**, **Uncertain**, **To check**, **Icon missing**), and build an installable icon pack APK.
- **Launcher integration (Shizuku):** with optional Shizuku permission, builds, signs, installs, and applies the pack directly in the Nothing Launcher with zero PC or root required. Also supports standard manual export and install.
- **Your apps:** process icons directly from apps currently installed on your device and send them straight to the pack.
- **Dynamic calendar:** automatic date switching on calendar icons. Declares dynamic entries and a fixed icon for today, with morning automatic sync or an immediate "Update day" action.
- **Background like the pack:** adjusts the transparency of an icon's background (e.g. calendar pages or cut-out cache items) to seamlessly match the other icons in the pack.
- **Automatic updates:** automatically monitors for newly installed apps and updates the pack on the fly.
- **Presets:** 4 built-in presets (**Squircle · Colour**, **Squircle · Mono**, **Circle · Colour**, **Circle · Mono**) plus custom presets that can be shared and imported.

### Appearance

- **Nothing-style UI:** black, grey cards, serif titles, red accent, and frosted floating bars.
- **Light and dark modes:** smooth circular transition animation from the touch point.
- **Responsive bottom navigation bar** that bends gracefully while scrolling, paired with compact contextual actions.
- **Base icons:** Circle and Squircle included, with support for importing and calibrating custom bases.

### Languages

Italian, English, Spanish, French, German, and Portuguese. The app follows the system language and can be adjusted in **Settings › Appearance**.

### Notes

- On first launch, a brief setup guides you through language selection, automatic updates, and optional Shizuku authorization.
- On-device background removal with optional local neural model (U²-Net-p, ~4.6 MB, downloaded only on demand).
- Release assets are signed with a permanent key: builds prior to `1.0.0+5` require a one-time uninstall before upgrading.
- Third-party component licences and attributions are listed in `THIRD_PARTY_NOTICES.md` and in the in-app Licences screen.
