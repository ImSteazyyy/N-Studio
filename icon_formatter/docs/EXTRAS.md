# Extras: audit and status

Phase 2 of the extras plan. Each wished extra was checked against the code
first, so the work reuses what already exists. Everything new lives in
`lib/extras/` and loads on demand: the Extras bottom tab (between Widget and
Settings) loads the page with a deferred import (`lib/extras/extras_entry.dart`),
so none of it costs anything at start-up.

## Audit

| Wished extra | What already existed | What was added |
|---|---|---|
| 1-tap preset | `workspace/preset_chooser.dart`: one tap applies a Studio preset. | Quick start on the empty Icons tab (`pb_screen.dart`, key `quick-start`): default preset, load apps, render all. **Studio empty state: not done.** |
| Live preview | Studio preview of the image and `workspace/preset_thumb.dart` thumbnails. | Nothing. |
| Home simulator | `widgets/home_preview.dart` (mock launcher with the pack's icons, dark or light). | Nothing. |
| Multi-profile | `packProfiles` in `app/state.dart`, saved and loaded by `screens/pack/pb_controller_corrections.dart`. | Nothing. |
| QR share | Preset share and import as JSON (`services/preset_share.dart`, `workspace/adjust_panel.dart`). | `lib/extras/extras_logic.dart` (`presetCode`, `presetsFromCode`, size cap), `lib/extras/qr_view.dart` (QR with `qr_flutter` 4.1.0, copy, paste import). **Camera scan: not done** (no scanner package is a dependency). |
| Icon Pack Inspector | Rust `openPack` / `PackInfo` used by the pack import summary (`screens/pack_screen.dart`); appfilter parsing (`services/pack_mapping_import.dart`). | `lib/extras/inspector_view.dart` (read-only view, search, density, unmatched entries) and pure helpers in `extras_logic.dart`. |
| Smart Icon Suggester | `services/pack_suggest.dart` (`suggestIcons`, name and colour score) and the per-app "Suggerisci" in `screens/pack/pb_screen_details.dart`. | `suggestForMissing` in `extras_logic.dart` (batch for all missing apps, one icon is not offered twice), `lib/extras/suggest_view.dart` (one tap to accept), `acceptSuggestion` in `screens/pack/pb_controller_extras.dart`. |
| Wallpaper Generator | Nothing. | `lib/extras/wallpaper_view.dart` (page), `wallpaper_painters.dart` (six looks, painted on the canvas), `wallpaper_store.dart` (saved styles), `lib/widgets/color_picker.dart` with `hex_color.dart` (shared HEX picker). See "Wallpaper generator" below. Saved with `ExportService.saveSingle`. |
| Font Manager | Nothing. | Not built, see below. |
| Custom Shape Studio | Lucent curvature slider (`shapeRatio` and `exponent` in `TranslucentSettings`, `LucentConfig` in `app/models.dart`). | Not built, see below. |
| Smart Dock Customizer | Icons tab selection and `generateFromOriginals(only:)` in the pack builder. | `lib/extras/dock_view.dart` (4 to 6 slots, pick, drag to reorder, mock dock, "Apply plate to these icons"), `dockToggle` and `dockMove` in `extras_logic.dart`, `renderPicked` in `pb_controller_extras.dart`. |

## Not built, and why

**Font Manager.** Android chooses the font of each app's labels, and an icon
pack only supplies drawables. A pack cannot set a font for one app, so there is
no path that works without root or a launcher-specific API. Smallest viable
design if Android ever exposes it: none for now.

**Custom Shape Studio.** The shape of the icon is the superellipse of the
Lucent curvature slider (`shapeRatio`, `exponent`). A second shape editor would
duplicate it. Smallest viable design if a free-form shape is ever wanted: an
extra SVG path field next to the curvature slider, applied as the plate mask.

## Hub

The Extras tab shows one card per extra, grouped under Create (wallpaper, AI
generator), Tools (Smart dock, Pack inspector, icon suggestions, Shape Studio)
and Share (QR). Each card has a small illustration drawn with shapes and the
theme tokens (`lib/extras/hub_art.dart`, no artwork). The whole card is the
button. The AI card says why it is locked while the Gemini consent is not given.

## Wallpaper generator

Six looks, all drawn on the canvas with no image asset:

| Look | Own controls |
|---|---|
| Gradient (`linear`) | colours, angle, optional third colour |
| Halo (`radial`) | colour, the black of the AMOLED screen |
| Solid (`solid`) | colour, grain |
| Dot grid (`dots`) | two colours, scale (24 columns at 100%), grain |
| Aurora (`aurora`) | blur, opacity, scale, third colour, variation (seed), grain |
| Glass (`glass`) | blur, opacity, scale, third colour, variation (seed), grain |

Every length is a fraction of the picture, so the 340 px preview and the
full-size file look the same. Randomness comes only from `WallSpec.seed`, so the
same style always paints the same pixels. Grain is a point density per area,
capped at 150 000 points.

Glass is an approximation: dart:ui cannot blur what is behind a shape, so the
frost is a pale translucent pill with a light rim, over blurred orbs and grain.

Colours are picked with `showColorPicker` (a bottom sheet): saturation and
brightness area, hue bar, saturation and brightness sliders, the HEX field and
the recent colours. The HEX field accepts `#RRGGBB`, `RRGGBB`, `#RGB` and `RGB`
(the short form doubles each digit). Anything else shows the error and does not
recolour.

Saved styles live in `wallpaper_styles.json` in the app folder (version 1, colours
as `#RRGGBB`, up to 40 characters per name). Writes are atomic (temp file, then
rename). A file that cannot be read is copied to `wallpaper_styles.json.unreadable`
before the store starts empty, so nothing is lost by the next save. Six starting
styles are built into the code and cannot be renamed or deleted.

Not done: sharing a style by QR code. The file format is already plain JSON, so
it would be a short addition to `qr_view.dart`, but it was left out to keep this
release small.

Setting the wallpaper needs no Kotlin change: the PNG goes to the existing
`setWallpaper` channel.

## Strings

59 keys, prefix `xt`, in `lib/l10n/source_it.dart` and `tool/l10n/{en,es,fr,de,pt}.tsv`,
generated with `py -3.10 tool/l10n_gen.py`.

## Tests

- `test/extras_logic_test.dart`: dock picks and order, suggester (no icon reused),
  density, appfilter helpers, preset code round trip, size cap (over 1200 characters
  is refused), bad input, wallpaper colours.
- `test/extras_widgets_test.dart`: Extras entry opens the page, Smart Dock
  (slots, picks, apply only the picked apps), Pack Inspector (counts, unmatched,
  search), Icon Suggester (one-tap accept), QR page (code, paste refusal).
  Each runs at text scale 1.0 and 1.3, light and dark, at 360x780.

- `test/wallpaper_style_test.dart`: hex parsing (valid, short, invalid), style JSON
  round trip and defaults, identical bytes for the same seed (and different ones
  for another seed), saved styles (save, reopen, rename, delete, recent colours,
  unreadable file copied aside).
- `test/color_picker_test.dart`: typed HEX recolours and applies, short form,
  invalid code shows the error, Annulla restores the first colour.
- `test/extras_layout_test.dart`: the hub and the wallpaper page at text 1.3, light
  and dark, in all six languages at 360x780; a style is saved, applied and deleted.
- `test/wallpaper_generator_test.dart`: pixels of the first four looks, PNG
  signature, the native channel call.

## Check on the phone

- Extras tab: cards grouped as Create, Tools, Share; the AI card explains its gate until consent.
- Wallpaper: each look shows its own sliders; a HEX value typed in the picker recolours the preview.
- Save as style, rename, apply and delete; the style survives an app restart.
- Set as wallpaper (home, lock, both) at the phone's resolution; the saved PNG looks like the preview.

## Check on the emulator

- Extras tab (bottom bar, between Widget and Settings): opens the page, with no back arrow.
- Icons tab, no apps yet: "Quick start" appears, renders everything with the default preset.
- Smart Dock: pick 5 apps, reorder, "Apply plate" updates only those icons.
- Pack Inspector: pick a pack zip; check counts against the pack screen.
- Suggester: an app without icon shows chips; a tap assigns the icon in the Icons tab.
- QR: the code scans with another phone's camera app; a pasted code imports the preset.
- Wallpaper: save writes a PNG through the system save dialog.
