# Unified Icons view

The Android app used to have two tabs for the same job: **Pack** (the icon pack
builder) and **Your apps** (the list of installed apps). They are now one
**Icons** tab, titled "Icons". The bottom bar has three tabs: Studio, Icons, Settings.

The code lives in `icon_formatter/lib/screens/pack/` (the class and file names
keep the old "pack builder" wording; the user-facing names are listed in
`docs/NAMING_ICONS_TAB.md`). The Pack builder is the base; the selection mode of
Your apps was added to it in `pb_screen_select.dart`.

## What each tab did, and where it lives now

| Capability | Your apps (removed) | Icons tab (now) |
| --- | --- | --- |
| Installed-app list with launcher icons | Grid, sorted by name | Step 1 catalogue, same source (`loadCatalog`) |
| Search | Pinned field | Pinned field (`SliverPinnedSearch`) |
| Hide system apps | Filter pill | Not a pill any more; system apps are in the list with their badge |
| Only unprocessed apps | Filter pill | Missing section (an app without an icon) |
| Multi-select, select all | Tap toggles, select-all button | Select button, tap a card, "Select section" in each section |
| Process selected apps | Start button, `c.process` on a separate pipeline | "Process (n)" in the selection bar, `generateFromOriginals(only:)` |
| Customise style (shared sheet) | Style sheet bound to its own controller | Style sheet bound to a pack-settings controller, so it writes the pack mode and preset |
| Pipeline choice (translucent / original / preset) | Row in the style sheet | Pack mode, chosen in Settings (the sheet hides the mode row here) |
| Long-press preview and tweaks | Long-press opens a sheet | Long-press menu and details sheet (unchanged) |
| Exclude apps | Not available | Exclude / Include in the selection bar; Excluded section |
| Export ZIP, folder, PNG, share | Menu actions | Pack export card (unchanged) |
| Saved app lists | "Liste" in the menu | Not carried over in this step |
| Per-app style overrides | Possible in the workspace | Not carried over (the style is per pack) |
| Calendar rows | Not present | "Dynamic" section (unchanged) |

## State detection

A row is **Matched** when it has an icon (from an installed pack, from Studio or
generated, or made by hand) and **Missing** when it has none. Excluded rows are
listed apart. The source badge on each card shows where the icon comes from.

## Saved data

No migration. `pack.db`, the corrections and the app state keep their format.
A saved `apps` tab id (there is none today; the tab was never persisted) maps to
`builder`.

## Known gaps

- Saved app lists are not shown any more. The data stays in AppState.
- Per-app style overrides from Your apps are gone; the style applies to the pack.
- The import wizard (Phase 1, item 3) is the next step and is not part of this change.
