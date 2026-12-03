# Naming and icons of the Icons tab

After the merge of "Your apps" and the pack builder, the tab is about the user's
own icons: the apps on the phone and the icon pack that carries them. The names
and icons below describe what the user does, not how the code is built.

Principles:

- The page is called **Icons**. The words "Pack Builder" do not appear in
  user-facing text. Class and file names (`PackBuilderScreen`, `pb_*.dart`) keep
  their old names.
- Cards and buttons are named by the user's action: look at apps, create icons,
  export, apply, keep up to date.
- One action, one name. Studio's "Process all" and the Icons tab's "Process" are
  the same action, so the Icons tab uses "Process" everywhere.
- Each control on the screen has its own icon, unless two controls do the same
  action. The tab bar icon differs from every icon on the page.
- Button labels must fit two per row on a 360 dp phone at text scale 1.0 (the
  budget in `test/btn_labels_test.dart`), and must not be cut with an ellipsis at
  text scale 1.3 (checked on the emulator). That limit, about 10 characters, decided
  several short forms below.

## Inventory

Old text and icon are the ones in the build before this change. "unchanged"
means the text and the icon stayed as they were.

| Place | Old text | Old icon | New text | New icon | Why |
| --- | --- | --- | --- | --- | --- |
| Bottom bar, Icons tab | Icons | `dashboard_customize_outlined` | Icons | `apps_rounded` | The old icon reads as a QR code or a dashboard. Apps grid says "app icons" and differs from Studio (`auto_awesome_mosaic_outlined`) and Settings (gear). |
| Page title (LargeHeader) | Icon Pack Builder | none | Icons | none | The page is about the user's icons; the pack is the output. Same serif header as Studio and Settings. |
| Step 1 card | Installed apps · N | `apps_rounded` | Apps on this phone · N | `phone_android_rounded` | Says where the apps are. The grid icon moved to the tab. |
| Step 1, button | Refresh | `refresh_rounded` | Refresh list | `refresh_rounded` | Says what is refreshed. Italian keeps the short "Aggiorna" (budget). |
| Step 1, button | Select | `checklist_rounded` | Select | `checklist_rounded` | Unchanged. In selection mode it becomes Done. |
| Step 1, button | From file | `inventory_2_outlined` | Import | `file_open_outlined` | Same word as the import sheet and the Studio. The file is read through that sheet. |
| Step 1, button | Clear | `clear_all` | Clear | `clear_all` | Unchanged. |
| Step 2 card | New icons | `auto_awesome_mosaic_outlined` | Create icons | `auto_fix_high_outlined` | Names the action. The mosaic icon is the Studio's. |
| Step 2, button | From Studio | `auto_fix_high_outlined` | Use Studio (IT: Da Studio; ES: Del Studio; FR: Du Studio; DE: Aus Studio; PT: Do Studio) | `brush_outlined` | Brush means the Studio's editing; the process icon moved to Process. "Studio icons" and "Auto-match" were tried first but were cut with an ellipsis at text scale 1.3, so the shorter forms are used. |
| Step 2, button | Match | `join_inner_rounded` | Match (IT: Abbina; ES: Emparejar; FR: Associer; DE: Zuordnen; PT: Associar) | `link_rounded` | A link is a match (same as the "Matched" state icon). The old word is kept because "Auto-match" was cut at text scale 1.3. |
| Step 2, button | Process N (missing) | `add_photo_alternate_outlined` | Process N (IT: Elabora N; ES: Procesa N; FR: Traiter N; DE: Erstelle N; PT: Gera N) | `auto_fix_high_outlined` | Same action as Studio's "Process all". The wording "missing" was dropped for the budget: the coverage line says how many apps lack an icon. |
| Coverage line | 26 icons of 26 installed apps (100%) | `pie_chart_outline_rounded` | 26 of 26 apps have an icon (100%) (IT: 26 di 26 app hanno un'icona (100%)) | unchanged | Counts apps, which is what the user is checking. |
| Search hint | Search apps | none | unchanged | none | Already says apps. |
| Section | Matched icons (n) | none | Matched icons (n) | `check_circle_outline_rounded` | Kept as the user asked for this name. Icon added. |
| Section | Missing icons (n) | none | Missing icons (n) | `image_not_supported_outlined` | Kept as the user asked for this name. Icon added. |
| Section | Excluded (n) | none | Excluded (n) (IT: Escluse) | `block_rounded` | Same icon as the Excluded state. |
| Selection bar, count | N selected | `check_box` icons | unchanged | unchanged | Already clear. |
| Selection bar, select all | Select section | none | unchanged | none | Already clear. |
| Selection bar, primary | Generate (n) / Generate | `play_arrow_rounded` | Process (n) / Process | `auto_fix_high_outlined` | Same action as Studio's "Process all". Play suggested "run", not "make icons". |
| Selection More, style | Customise style | `format_paint_outlined` | Pack style (IT: Stile del pack) | `tune_rounded` | The paint icon is "Change background" on the page; tune fits a style sheet. The subtitle is unchanged. |
| Selection More, exclude | Exclude / Include | `block_rounded` / `check_circle_outline_rounded` | unchanged | unchanged | Already clear. |
| Selection More, done | Done | `close_rounded` | unchanged | unchanged | Unchanged. |
| Export card | Export | `ios_share_rounded` (header: none) | Export files | `ios_share_rounded` | The card exports files (folder, ZIP, APK). Installing happens in the launcher card, so "Export and install" would be wrong. Card icon added. |
| Export card, button | Export | `ios_share_rounded` | Export | `ios_share_rounded` | Same action as the card icon. Unchanged. |
| Export card, subtitle | Folder, ZIP or APK | none | unchanged | none | Unchanged. |
| Change background | Change background | `format_paint_outlined` | unchanged | unchanged | Unchanged. The subtitle is unchanged. |
| Home view | Home view | `phone_android_rounded` | Home view | `home_outlined` | The phone icon moved to step 1; home is the launcher. |
| Launcher card, install | Install and apply | `auto_awesome_outlined` | Install and apply | `rocket_launch_rounded` | Launch is the action; the sparkle was the Studio's. |
| Launcher card, install only | Install (with system confirmation) | `download_rounded` | unchanged | unchanged | Unchanged. |
| Launcher card, title | Apply in the launcher | none | unchanged | none | Clear as it is. |
| Auto-update card, title | Automatic update | none | Keep it up to date (IT: Tieni tutto aggiornato; ES: Mantener al día; FR: Garder à jour; DE: Immer aktuell halten; PT: Manter atualizado) | `sync_rounded` (on the check row) | Says what the user gets. |
| Auto-update rows | Automatic check, Check every, Only while charging, Check now, Mark seen, Redo N | various | unchanged | unchanged | Already plain. |
| Calendar day row | Calendar day, Daily update | `today_rounded` | unchanged | unchanged | There is no "Dynamic icons" section in the tab, so none was created. Calendar days live in the auto-update card. |
| More button | More (Altro) | `more_horiz_rounded` | unchanged | unchanged | Unchanged. |
| More sheet, section | Checks, Export and share, Pack | none | unchanged | unchanged | Unchanged. |
| More sheet, row | Check | `fact_check_outlined` | Check icons | unchanged | Says what is checked. |
| More sheet, row | Conflicts | `warning_amber_rounded` | unchanged | unchanged | Unchanged. |
| More sheet, row | Log | `history_rounded` | unchanged | unchanged | Unchanged. |
| More sheet, row | Saved packs | `bookmarks_outlined` | Corrections (IT: Correzioni; ES: Guardadas; FR: Corrections; DE: Korrekturen; PT: Correções) | `bookmarks_outlined` | The row saves and reloads corrections, not whole packs; subtitle says "Save and reload corrections". |
| More sheet, row | Pack cleanup | `cleaning_services_outlined` | unchanged | unchanged | Unchanged. |
| More sheet, row | Open a pack | `inventory_outlined` | unchanged | unchanged | Unchanged. |
| More sheet, row | Import | `collections_outlined` | Import (IT: Importa) | `collections_outlined` | Same word as the step 1 Import; the subtitle "Folder or ZIP of generated icons" says what it takes. |
| More sheet, row | Change background | `format_paint_outlined` | unchanged | unchanged | Unchanged. |
| More sheet, row | Preview | `photo_library_outlined` | unchanged | unchanged | Unchanged. |
| More sheet, row | Share | `share_outlined` | Share APK (IT: Condividi; ES: Compartir; FR: Partager; DE: APK teilen; PT: Enviar APK) | `share_outlined` | Says what is shared. |
| Fresh-app banner | N icons were generated, check them | none | unchanged | none | Clear as it is. |
| Coach hint (first visit) | All your apps are here. Tap an app to pick it, or Select to work on several at once. | none | Your phone's apps are listed here. Tap one to pick it, or Select to work on several. | none | Uses the new name for the apps. |
| Tour, All set, step 1 | In the Studio you edit icons and build the pack. | none | In the Studio you edit icons, in Icons you apply them to your apps. | none | Names the tab and what it does. |
| Tour, All set, steps 2 and 3 | Settings has style, language and permissions. / You can open this guide again from Settings. | none | unchanged | none | Unchanged. |
| Settings, Reset hints | Reset hints | none | unchanged | none | It resets the coach hints of the whole app, not only this tab. |
| Single icon sheet | Choose icon, Process again, Exclude | `grid_view_rounded`, `refresh_rounded`, `block_rounded` | unchanged | unchanged | Unchanged; "Process again" re-runs the same action as "Process". |
| Edit page | Edit icon | `edit_outlined` | unchanged | unchanged | Unchanged. |
| Toasts of the tab | Choose at least one app | none | unchanged | none | Unchanged. |
| Docs | Pack tab, Icons tab, Generate (n), Pack builder | none | Icons tab, Auto-match, Export files, Process (n) | none | `README.md`, `icon_formatter/README.md`, `docs/UNIFIED_VIEW.md` follow the new names. |

## Icon map of the Icons tab

On the same screen each icon is used by one action only. The exceptions are
deliberate: Process (card, button and selection bar) and Export (card and button)
are the same action, and Import appears in step 1 and in the More sheet with the
same icon family (file and collection icons).

- Tab bar: `apps_rounded`
- Step 1 card: `phone_android_rounded`; Refresh `refresh_rounded`; Select `checklist_rounded`; Import `file_open_outlined`; Clear `clear_all`
- Step 2 card: `auto_fix_high_outlined`; Use Studio `brush_outlined`; Match `link_rounded`; Process `auto_fix_high_outlined`
- Coverage: `pie_chart_outline_rounded`
- Sections: Matched `check_circle_outline_rounded`; Missing `image_not_supported_outlined`; Excluded `block_rounded`
- Export card: `ios_share_rounded`; Change background `format_paint_outlined`; Home view `home_outlined`
- Launcher card: Install and apply `rocket_launch_rounded`; Install `download_rounded`
- Auto-update: `sync_rounded`, timers and charging icons unchanged
- More button: `more_horiz_rounded`
- Selection bar: Process `auto_fix_high_outlined`; Pack style `tune_rounded`; Exclude `block_rounded`; Done `close_rounded`

## Left unchanged on purpose

- The Studio tab and its icon `auto_awesome_mosaic_outlined`.
- Settings and its gear.
- Class, file and key names (`PackBuilderScreen`, `pb_*`, `ux3u*`, `pbTitolo` and the others kept their key names; only the text changed).
- Localised texts that were already short and right in every language.
- The section names "Matched icons" and "Missing icons" were kept in every language, as the user asked. Only their icons were added.
