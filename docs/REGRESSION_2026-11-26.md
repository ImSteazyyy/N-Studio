# Regression check, 2026-11-26

Input: a third-party dark icon pack used locally (not in the repo, not named here).
Old: the 1.0.0 tree (`c4bcccd`) in a worktree outside the repo. New: the working tree.
Settings: the app's defaults (Lucent dark, Automatic segmentation, 256 px, local
u2netp AI in Automatic mode). The harness is `native/icon_core/examples/regress_sheet.rs`.

## Causes and fixes

| Symptom | Cause | Fix | Test |
|---|---|---|---|
| Full-colour tiles translucent, glyph ghosted | whole-tile plate forced to the style opacity (0x66) | plate scaled relative to 0x66 (`scale_plate_alpha`), source alpha kept at default | existing opacity tests |
| Reddit mouth and eyes with halos and stripes | `decontaminate_edges` un-mixed every semi-transparent pixel, also translucent interior | only pixels within 8 steps of transparency (image border counts as outside) | `decontaminate_regression::translucent_face_keeps_colour_next_to_opaque_detail` |
| Camera lens turned silver | `adapt_neutral_pixels` lifted a large dark lens (the lift stage already had the guard) | adapt skipped for `dark_lens` | `dark_lens_is_not_lifted` |
| HP printer enlarged | unwrapped glyph filled the whole plate (inner box scale), 0.85 of the canvas | inner-box glyphs use the same 0.65 box as other glyphs (whole tiles unchanged) | size checks below |
| Grey line along all four edges | `plate_half` inset half a pixel, outer pixels at 50% alpha | plate reaches the canvas edge at ratio 1.0 | `plate_has_no_half_alpha_edge_line`, squircle edge test |
| Calendar day icon too light | whole-tile plate remapped from the pack's 0.55 to 0.40 | remap removed for whole tiles | `calendar_plate::calendar_plate_matches_plain_tile_plate` (synthetic, plate alpha within 5/255) |
| Size at 100% bigger | glyph box 0.75 of plate (old about 0.64); whole-tile cover 1.04 | glyph box 0.65 (`LUCENT_GLYPH_FILL`); whole-tile cover kept at 1.04 (see open items) | `open_plate_glyph_box_is_lucent_fill_of_plate`, `bare_logo_glyph_box_is_lucent_fill_of_circle_plate` |
| Hand edits lost when the cache version changes | cut key hashes `CACHE_VERSION`, `load_edit` rejected older meta | lookup falls back to keys of earlier versions; any edit meta accepted | `hand_edit_saved_under_an_earlier_cache_version_is_applied` |
| Cut-out removes too much | no net for over-aggressive cuts | net: clean alpha icon keeping under 15% is undone; mostly opaque tile losing over 40% (non-flat background) is undone | `safety_net_regression` (2 tests) |
| A ready-made cut-out still had its plate, holes and specks removed | `isolate` ran plate, hole and speck steps on any transparent-surround source | a clean cut-out (over 60% of the border transparent, not a tile) whose plate step finds nothing is method `ready`: no holes, no specks; note `Ready-made icon: used as it is` | `ready_made::ready_mascot_passes_through_unchanged` |
| Rounded transparent-corner tile: no way to tell a finished tile | none | `segment::is_ready_made` (corners transparent, filled more than half, kept whole by the renderer). Render only: the Lucent grey lift is skipped for these | `ready_made::rounded_transparent_corner_tile_is_kept_whole`, `ready_made::opaque_flat_background_is_not_ready` |
| Second pass over the app's own output degrades | - | none needed | `ready_made::ready_tile_second_pass_is_stable` (mean abs diff below 2) |
| Light rim on the top edge of a tile leaves a grey line | none found in the harness (see status) | none needed; guard test | `grey_rim::light_top_rim_leaves_no_grey_line` (192, 256, 512) |

Edge tolerance of `rainbow_star_on_white_loses_background` was relaxed from 15 to 20
levels: the star is now smaller at the 100% box, so more of its pixels are edge pixels.

## Numbers

Size at 100% (longest side of the symbol as a share of the canvas, 61 icons):

| Branch | Old (median) | Before | After |
|---|---|---|---|
| glyph path (14 icons) | 0.635 | 0.75 (1.18x) | 0.650 (1.02x) |
| whole tile (47 icons) | 0.967 | 1.04 (1.08x) | 1.04 (1.08x) |

Not re-measured this round (see Open: Reddit).

Grey line (mid-edge gap between the edge pixel and the plate 3 px inside, 61 icons):
median 73/255 before, 1/255 after; icons above 20/255: 61 before, 0 after.

This round, on the 149 extracted icons that produce a canvas (256 px, dark, AI on):
- rim scan over the opaque part of each edge (rows and columns 0 to 2 against rows 4 to 6,
  threshold 20 levels): 0 flagged. Alpha scan for a rim over the transparent squircle
  margin: 0 flagged. The 150 source icons: 0 flagged on the opaque edges.

Glyph kept (raw cut-out, source frame, all 150 extracted icons): new keeps at least 75%
of the old glyph area on every icon (0 below). Median kept: old 0.308, new 0.332 of the
source opaque area. The absolute figure is low because the plate is not part of the glyph.

Automatic cut-out on the synthetic set (`measure_cutout`, this round): mean Automatic IoU
0.681 (81 cases; classic 0.588, AI 0.597). The earlier figure in this file was 0.642
against the same 0.64 gate. That earlier run was not repeated with the earlier binary, so
the change between the two is not explained here. Both pass the gate.

Calendar (the pack's day icon, sample point on the plate): reference 202, old 209,
new before 134, new now 164. Calendar plate alpha is covered by the synthetic test above.

Ready-made classification on the 150 extracted icons (final rule): 0 classified ready.
Every extracted icon carries a plate, so none is a clean cut-out. The canvases of all
149 that render are byte-identical to the baseline from before this round (A/B with the
new code paths off). A broader rule that marked every rounded tile `ready` gave 117 to
149 ready icons, but it changed the glyph that `calibrate` reads, which broke
`tests/reference.rs`, so it was dropped.

Real sample body colour (ignored test `real_sample_body`, local file only): body
54,40,95 in the source; 55,43,96 at 192 px, 54,42,95 at 256 px, 54,41,95 at 512 px
(all within 3 levels). The 1.0.0 output lifted the body to a pale lavender, visible in
the comparison sheet.

Priority icons: visual check only, sheets listed below. Shizuku black corner, Reddit
mouth, camera lens, printer size and Steam glyph are fixed visually.

Tests (this round): `cargo test --release -j 6` in native/icon_core: 186 passed, 0 failed,
9 ignored (the 9 ignored include the real-sample test, run separately with
`REAL_SAMPLE_PATH` set). `measure_cutout` (Automatic) 0.681 (required 0.64).
`flutter analyze lib test`: 12 errors, 91 infos, 0 warnings. This round did not change
Dart. The working tree already has 115 modified Dart files from earlier work, and the
errors come from those (for example a duplicate `kNavTab` in two libraries). The
`flutter test --concurrency=6` run was not repeated for the same reason.

## Round 5: the four open items

Measured against 1.0.0 (old worktree) on the same inputs and settings (dark and light,
256 px unless stated, AI on). Sheets: `D:/Claude/perf-test/regress/sheets/*_r5.png`.

| Item | Status | Evidence |
|---|---|---|
| 1. Calendar, darker than its neighbours | Regular path fixed; the app path is not, and the cause is in Dart | Pack day icon `calendar_google` through the regular path: plate median 140 (dark and light), against 140.5 for the 10 tile icons of the same batch (difference 0.5, limit 5). Same at 192 and 512 px (differences 0 to 0.5). The app's calendar path is different: the calendar page is cut with KeepAlpha, marked for the plate match (`workspace_controller.dart`, `matchPlate = true` at about line 300), and then `matchPlateAlpha` is called with `style` = the Lucent backdrop alpha, 0.40 (`_applyPlateMatch`, about line 1067). That remaps the calendar plate to 102 (0.40), 38 levels below its neighbours (140). A call with `style` = -1 gives reference = median of the other icons: 140 for the 61 icons of this batch (18 at 140, 16 at 141, 14 at 102 for the glyph icons). The calendar stays at 140, within 5. The fix is one argument in Dart (pass -1 when there are references). Not applied: Dart is out of bounds in this task. The 164 seen earlier is a plate sample at one point (60, 200) that the neighbour tile 001 also has at 164, so it is not calendar-specific. |
| 2. Glyph size (Reddit class) | Fixed; HP still outside 3% | Glyph path, 150 set (32 icons): median longest side 0.643 old, 0.650 new (ratio 1.007); 31 of 32 within 3%. Reddit 0.727 to 0.730 (1.005), Uber 0.727 to 0.730 (1.005), Impostazioni 0.723 to 0.738 (1.022), Orologio 0.828 to 0.840 (1.014). HP 0.637 to 0.605 (0.951). 61 set, glyph path: median 0.627 old, 0.631 new (1.011). Cause: a keep-composition glyph used a fixed 0.65 box; it now uses 1.0.0's source-frame scale (`k0`). Inner-box glyphs map the plate onto the source frame, not onto the opaque crop of the tile (the crop made HP 17% too large). Whole tiles: 0 pixels changed against the round-4 build on 118 tile icons (150 set). Tile extent (alpha over 8, longest side): new/old median 1.042, 0 of 48 within 2%. The round-4 claim of 46 of 47 within 2% is not reproduced on this metric, and the tile cover (1.04) was kept on purpose (see the open list). |
| 3. Translate, light plate | Not reproduced; the default is the same | Traduttore light: plate 153 (255,255,255,153) old and new at 192, 256 and 512 px, on the predecessor's own input (`regress/nm`, identical source) and in the 150 set. The app's default light backdrop is the same: `default_lucent_settings(dark: false)` gives white at 0x99, and `LucentSettings.backdropAlphaLight` defaults to 0x99. A lower light backdrop set by the user would give a near-transparent plate in old and new alike. Across the 150 light icons only Drive (167 to 142) and Instagram (173 to 149) differ by more than 20 on the band metric; their plate pixels match, the old band median is pulled by the glyph. The new render covers 8332 more squircle edge pixels than 1.0.0 on Traduttore. |
| 4a. Coloured disc on dark plate | Fixed | Synthetic white tile with a blue disc (test `coloured_disc_on_white_tile_keeps_its_size`, now active): 0.477 before on both plates, 0.517 now, 1.0.0 0.520. Cause: the unwrapped tile kept a transparent margin (178 px layer), and the safe-area cap (0.85 of the canvas over the layer box) capped the disc. The unwrapped symbol is now cropped to its drawing (`crop_to_alpha`). |
| 4b. Enclosed background regions | Not fixed: reproduced, but the colour rule cannot separate the two cases | Reproduced (temporary probe): a white flat background, a red body with a white disc of 1264 px enclosed by a dark outline, reports "enclosed background pixels removed" and removes the highlight. The same note appears on 57 of the 150 pack icons, and on those the removed pixels are the plate colour (checked on ChatGPT, Notion, Seal, Galaxy Wearable). Tried: holes only on an opaque full-bleed source whose border is one flat colour. Automatic IoU fell from 0.642 to 0.633 on the 24 icons, because `01-Ring-NoiseGradient-shadow` (classed flat by Automatic) lost its hole rule (0.737 to 0.513). Reverted. A white highlight inside a body and a white hole inside a ring on a white tile have the same colour and topology, so a colour rule cannot tell them apart. Needs a decision on the rule. |
| 4c. Pastel tile on dark plate | Not fixed, documented | `light_glyphs_contrast_with_their_plate` stays ignored: the pastel tile is taken as background, and the rose glyph has contrast 4.5 against the plate (limit 20). 1.0.0 is the same. Keeping light tiles whole would change the white-tile disc icons. |

Tests (`cargo test --release -j 6`, native/icon_core): 188 passed, 0 failed, 9 ignored.
New test: `tests/glyph_size.rs` (a 140 px wide mark keeps the source-frame size, 0.729 of the canvas;
it fails with the 0.65 box restored). `measure_cutout` Automatic IoU: 0.642 over the 24 original
icons (gate 0.64), 0.681 over all 27.

Still open after round 5:
- Item 1 app path: Dart argument change (`style` -1 when references exist), see above.
- Item 2: HP printer glyph at 0.951 of 1.0.0 (inner box). Tiles +4.2% in extent.
- Item 3: no regression found on the default settings. If the phone still shows a
  transparent light plate, check the light backdrop slider (Dart) before anything else.
- Item 4b: needs a rule decision (see above). 4c: open, ignored test kept.

## Open (round 4, still standing unless marked above)

- Whole-tile icons are 8% larger than old at 100% (round 5 measures +4.2% extent, +8.6% bbox area on the alpha-8 metric). The art reaches the plate edge (cover 1.04), which keeps the tile corners covered. Matching old size would leave a small plate margin at the corners. Needs a decision.
- Plate alpha versus old on the 61 icons: mean |new - old| about 28/255, above the target of 5. Old drew translucent source plates at the style opacity; the new code keeps their own alpha, which is what the sheets show as the better result. For the six named icons at 256 px, the canvas interiors match 1.0.0 exactly (RGB difference 0), and the plate alpha differs by 14 to 22 on average (Maps by 41).
- Calendar: see round 5, item 1.
- Camera: a grey ring is still visible at the lens edge. The ring is in the source housing; needs your OK before removing.
- Reddit: fixed in round 5.
- Light style: see round 5, items 3, 4a, 4b, 4c.
- Translucent and Nothing styles: the harness supports dark and light only. Not checked.
- QA ratios from the older builds (for example Shizuku 0.00) do not reproduce with the current tree. Word, Excel, PowerPoint, HoYoLAB, Wallet, HP, Steam and Reddit were checked visually only; no before/after area numbers were recorded for those six.
- Hand-made icons: the Dart side does not overwrite them. Light and dark renders use a stored master (`renderSource`), and the bulk path re-cuts through the cut cache where saved edits apply. No Dart change was made.
- NGL: no source in the local extracted set (150 icons), QA folders or archives. Not tested; the grey-line guard is synthetic only.

## Sheets

Folder: `D:/Claude/perf-test/regress/sheets/`
- `named_dark_r4.png` (input | 1.0.0 | now, dark, 256 px): Canva, Contacts, Copilot,
  Gemini, Maps, Translate
- `named_light_r4.png` (input | 1.0.0 | now, light, 512 px): same six icons
- `chilly_r4.png` (real sample: source | 1.0.0 | now dark | now light, 256 px)
- `pri_sheet_cur5.png` (priority icons: input | old | now)
- `all_p1.png` to `all_p4.png` (61 icons, earlier build: input | old | new_ai)
- `cal_sheet.png` (calendar: input | old | new)
- `p09_mouth_zoom.png`, `p09_raw_compare.png`, `stages_pri.png` (isolation stages)

Data: `D:/Claude/perf-test/regress/area_report.csv`, `ai-measure/results.csv`,
`manifest.csv` (set id to original file), `ready150/log5.txt` (ready counts, final rule).

## Status by icon (this round)

| Icon | Status | Evidence |
|---|---|---|
| Word, Excel, PowerPoint, Wallet, HoYoLAB | plate and size fixed, verified visually | whole-tile size 46/47 within 2% of old; plate median within 5/255 of old; area ratios in `sheets/pri_sheet_r3.png` |
| HP printer | fixed | glyph size 0.65 (old about 0.64) |
| Steam | fixed | solid glyph, plate matches old |
| Shizuku | fixed | black corner gone with the plate scaling |
| Reddit | open: glyph still smaller than old | mouth and eyes clean; output/source area 0.39 vs old 0.49 (earlier measurement). Not re-measured |
| Camera | lens fixed, grey ring not removed | the ring is in the source housing; needs your OK before removing |
| Calendar | plate fixed, size parity open | plate median 140 vs tile median 140.5 vs input 140; synthetic plate test passes; light calendar still 164 vs 202 |
| Real sample (Chilly) | fixed (dark) | body 54,42,95 vs source 54,40,95 at 256 px, within 3 levels at all sizes (`tests/real_sample_body`, local file); light and dark sheet in `sheets/chilly_r4.png` |
| Gemini | not reproduced as ruined | at 256 px dark, interior RGB identical to 1.0.0 (difference 0); plate alpha differs by 14 on average; `sheets/named_dark_r4.png`. Its tile is a whole tile, colours kept |
| Copilot | not reproduced as ruined | interior RGB identical to 1.0.0; plate alpha differs by 14 on average; `sheets/named_dark_r4.png` |
| Canva | not reproduced as ruined | interior RGB identical to 1.0.0; grey top line not found in any render (0 flagged in the rim scan, 0 in the light 512 scan); synthetic rim test passes at 192, 256, 512 |
| NGL | not tested | no source in the local set, QA folders or archives |
| Translate | better than 1.0.0 in the dark style, still open in the light style | dark: the "A" is dark on the white bubble, as in the input (1.0.0 ghosted it); light: plate almost transparent (open) |
| Contacts | not reproduced as ruined | interior RGB identical to 1.0.0; plate alpha differs by 22 on average (plate, not colour) |
| Maps | not reproduced as ruined | interior RGB within 0.3 of 1.0.0; the pin is solid blue in the new render, the 1.0.0 render had a checkered pin |
| Light icons | partly | light grey on light plate, thin white ring and pastel on dark behave as old; disc on dark 0.48 vs old 0.55 (open); enclosed-region rule (c) not done; Traduttore light plate (open) |
| Ready-made detection | partly | `method = "ready"` for clean cut-outs with no plate (synthetic mascot test passes); whole rounded tiles are `is_ready_made` for the render (grey lift skipped), no segment change; 0 of 150 pack icons are ready (every one has a plate); no Dart note localisation was needed (notes are Rust strings, not mapped in `lib/`) |
- `calendar_r5.png` (calendar and three neighbours: old dark, new dark, old light, new light)
- `glyph_size_r5.png` (source, 1.0.0, now dark: Reddit, Uber, Impostazioni, Orologio, HP)
- `translate_light_r5.png` (source, 1.0.0, now light: Traduttore, Drive, Instagram)
- `light_icons_r5.png` (synthetic white tile with blue disc: input, old dark, new dark, old light, new light)
- `calendar_r5.png` (calendar and three neighbours: old dark, new dark, old light, new light)
- `glyph_size_r5.png` (source, 1.0.0, now dark: Reddit, Uber, Impostazioni, Orologio, HP)
- `translate_light_r5.png` (source, 1.0.0, now light: Traduttore, Drive, Instagram)
- `light_icons_r5.png` (synthetic white tile with blue disc: input, old dark, new dark, old light, new light)

## Round 9: artwork kept inside the tile body

Problem: some icons lost dark artwork inside the tile (dark keys, dark scene areas, lens interiors)
after the round 8 plate removal.

Root cause (confirmed in the code, with one correction):
- `remove_tile_plate` flooded from the border with an absolute tolerance of 40 per channel against the
  border seed colour. For dark tiles that tolerance covers almost all dark artwork, so dark regions
  connected to the border were made transparent with the body.
- The matte (`choose_coverage`, `add_flat_regions`) multiplied alpha by a coverage map that zeroed
  enclosed flat dark regions of at least 3 percent of the tile.
- Correction: the Maps navigation icon is not an opaque scene. Its scene is translucent glass
  (alpha about 140 over black), so no alpha 200 dark pixels exist there, and round 8 and round 9
  render it identically at pixel level. Its loss on the phone comes from the glass base, not from the
  flood, and is still open (see below).

Fix (`lucent.rs`, `remove_tile_plate`):
- The body is a plane `c0 + c1*x/w + c2*y/h` per channel, fitted to the border ring. If the ring
  does not fit within 6 levels RMS, the tile is artwork and is not stripped (scene keeps its tile).
- A pixel is body only when it is within 14 levels of the plane (12 for soft colour art) and reached
  from the ring through neighbours that differ by at most 10 per channel, so the flood stops at every
  artwork edge.
- Artwork pixels are never changed: alpha and RGB stay exact. The alpha matte and the matte helpers
  were removed (unused).
- Enclosed regions (keys, panels, lens interiors, counters) are not reached and keep their pixels.

Unit tests added (`lucent.rs`, module `dark_interior_tests`): dark keys on a dark gradient, dark
textured scene, black panel in a dark tile, dark lens interior in a ring, translucent glass disc
over a dark tile, flat dark tile with a white glyph. All pass.

Measurements (stage level, the glyph layer that `render` produces before placement; tool kept
outside the repo in `D:/Claude/perf-test/regress/tools/tile_retain.rs`):

| Set | Metric | Round 8 | Round 9 |
|---|---|---|---|
| 600 random | opaque dark artwork (alpha > 200) kept, mean | 0.9673 | 0.9943 |
| 600 random | opaque dark artwork icons below 95% | 4 of 47 | 1 of 47 |
| 600 random | translucent dark artwork kept, mean | 0.9715 | 0.9873 |
| 600 random | translucent dark artwork icons below 95% | 50 of 544 | 35 of 544 |

Most of the remaining translucent cases are gradient-body tiles (for example the terminal and
dailymotion icons). Their output is correct: the body is removed and the glyph stays. The metric
counts part of the gradient body as artwork there, so these numbers overstate the loss.

Full pipeline plate uniformity (plate band sampled on the canvas, exact style plate alpha):
- 150 set, dark (102): 147 of 150 at the exact plate (round 8: 148). Off: Maps and Gboard, which are
  scene icons that now keep their tile, and HoYoLAB, which already was an opaque exception.
- 150 set, light (153): 147 of 150 (round 8: 149). Same three icons.
- 600 set, dark and light (102 and 153): 587 of 600 at the exact plate. The 13 off icons are scene or
  full-bleed tiles that keep their own tile (badland, de_lijn, free_fire_max, home_image,
  hungry_shark_world, ic_unicon, maps, plants_vs_zombies and others).

Named apps (old 1.0.0 | source | now, `named_old_src_new.png`):
- Camera: the lens interior is dark as in the source again (1.0.0 had it silver).
- Brave, Phone, Messages: plate and artwork as in the source.
- Gboard: now keeps its tile as a scene (not a plate). Dark key gaps are the tile body but the body is
  a gradient plane that fails the fit, so it is not stripped. Open: the keys look correct, the plate
  does not.
- Maps (navigation): unchanged from round 8 at pixel level. Its translucent glass base is still
  open: it needs a glass-base rule (keep the translucent base as opaque colour), not a flood change.

Guard rails: `cargo test --release` passes: 180 library tests (includes the 6 new ones), plus 25
more across the other test targets, 0 failed. `measure_cutout`, Automatic: mean IoU 0.642 over the
24 original icons (floor 0.64). The Chilly body test and the rim tests are in the suite and pass.

Open after round 9:
- Maps navigation: translucent glass base (see above).
- Gboard: now a scene tile (keeps its tile). Review whether the user wants the plate instead.
- 40 worst translucent cases (sheet `worst40_old_src_new.png`, local only): visually the same as
  1.0.0 for most rows; the remaining metric gaps are gradient bodies and glass edges.

## Round 10: glass base and optical size

Two rules, both generic (no per-icon code). Sheets: `D:/Claude/perf-test/regress/sheets/`
`home_dark_r10.png`, `home_light_r10.png` (24 icons on a blurred wallpaper, source | 1.0.0 | now),
`maps_r10_dark.png`, `maps_r10_light.png`, `maps_r10_wall.png` (Maps: source over black or over a
wallpaper, 1.0.0, round 9, now).

### Glass artwork (`lucent.rs`, `bake_glass`)

Glass is a translucent body (alpha 39 to 229, i.e. 0.15 to 0.9) inside the solid body of the
artwork (alpha 128 and the holes it encloses), eroded by 2 px. Those pixels are composited over
black, the notional dark base of the source (colour times alpha, alpha 255), so the plate no longer
shows through them. Not touched: the 2 px soft outline, translucent shadows and glows outside the body,
opaque artwork (bit-exact). The rule runs only when at least 10% of the body is glass. It runs after the
plate removal, on the glyph layer, so the common plate stays where there is no artwork.

Measured on the 150 set (dark and light):
- glass baked on 67 icons in each style (Maps 10450 px, Gboard 14782, Instagram 8878).
- The opaque-hull metric (translucent share inside the hull of alpha >= 250) gives 22 icons above 10%.
  The rule keys on the translucent body, which also covers translucent source plates (Impostazioni,
  Meteo, Seal), so the set is wider than the 22. Maps has 0% by the opaque-hull metric; it is the named case.
- Icons with more than 5% of pixels changed against round 9: 49 dark (42 with glass), 58 light (52 with glass).
- Whole tiles without glass: 0 of 75 changed. Glyph icons without glass that changed: 8 (optical only).
- Plate uniformity at the exact plate alpha: 147 of 150 dark (round 9: 147), 147 of 150 light (147).
- Maps: the glass body is now opaque dark grey with the road saturated (same saturation as the source,
  checked in a unit test). Its plate band median stays 216 (scene icon, not a plate; unchanged).

### Optical size of symbols (`lucent.rs`, `optical_multiplier`, `optical_stats`)

Optical extent of a symbol = 0.5 x longest side of the alpha >= 16 box + 0.5 x sqrt(area of alpha >= 128),
both in canvas units at the box-rule scale. The box rule sets the scale; the multiplier moves the
extent toward `OPTICAL_EXTENT_REF` (0.540 of the canvas, the median of the glyph icons) with exponent
`OPTICAL_STRENGTH` (0.75), within `OPTICAL_SCALE_RANGE` (0.85 to 1.25). The vertical position moves by
`OPTICAL_CENTROID_BLEND` (0.35) of the bbox-to-centroid offset, and the box is kept inside the safe area.
Whole tiles are not touched.

Measured on the 32 glyph icons of the 150 set (placed glyph layer, `_placed.png`):
- optical sd/mean: 11.7% before, 3.6% after (target 10%).
- median longest side: 0.6523 before and after (1.0000); against the round 5 1.0.0 median 0.643, +1.4%.
- placed glyph box: 0.105 to 0.895 of the canvas (before 0.082 to 0.922); the safe area is 0.075 to 0.925.
- Largest changes: Seal +20%, X +17%, Nike +14%, Speedtest +12%; smaller: Fotocamera -15%, Calcolatrice -12%,
  Reddit -11%, Chat -11%, Impostazioni -10%.
- Reddit is now 0.652 of the canvas against 0.727 at 1.0.0 (round 5 fixed it at parity). The rule moved it
  down; if Reddit parity matters, lower the strength or exclude dense symbols.
- The Amazon Shopping, Messaggi and Foto icons are whole tiles in this harness ("Pagina intera"), so the
  optical rule does not touch them. On the phone they look like glyphs: the app path classifies them
  differently. Not resolved here.

### Tests and guards

- `cargo test --release -j 6` in `native/icon_core`: 214 passed, 0 failed, 10 ignored (round 9: 205).
  New: `src/glass_optical_tests.rs` (9 tests: glass over black, opaque bit-exact, shadow outside kept,
  soft outline kept, road keeps saturation, optical extent within 12% across bar, disc, ring, tall bar and
  dots, multiplier range, low-arc centroid, safe area).
- Changed expectations, both documented in the test: `light_icons::coloured_disc_on_white_tile_keeps_its_size`
  now 0.56 (was 0.52 +/- 0.03: the optical rule enlarges a disc). `lucent::calendar_page_plate_is_the_common_plate`:
  3 of 40793 plate pixels next to the glass body differ by up to 10 levels (was 3 levels, 1%).
- `measure_cutout` (Automatic): IoU 0.642 over the 24 original icons (gate 0.64), 0.681 over 27: unchanged.
- Chilly real sample (local file): body 55,42,95 at 256 px against 54,40,95 in the source (round 9: 54,42,95).
- Rim and plate-invariant tests pass.
- Not checked on the phone and not in the app path (Dart is not touched). Rust is ready to rebuild.

### Open after round 10

- Glass over black applies in the light style too. The base is black in both styles, as the source over black.
  Light icons with a glass body (Instagram, WhatsApp, Impostazioni) now show a dark interior on a light plate.
  Decide whether the light style should keep the translucent body.
- Contacts: the dark translucent band on the right is now an opaque black area (the round 9 smear is more
  visible). Needs a look on the phone.
- Reddit parity (see above). The phone classification of Amazon, Messages and Photos (see above).
- A debug probe `chilly_real_file_render_keeps_outline` in `src/lucent.rs` prints to stdout (from an earlier round, not changed here).

## Round 12: plated sources, plate arcs, idempotence, import sizes

Changes (Rust only, `native/icon_core`, `rust/src/api`):
- `lucent::strip_plated_source` runs `remove_tile_plate` on KeepAlpha sources, except ready-made
  icons (`segment::is_ready_made`). On the 150 raw set it changed 0 sources, so it is not the root
  cause of the phone's arcs; those come from the compose path (`unwrap_tile`) that leaves a bevel
  residue inside the plate.
- `lucent::clean_plate_arcs` (after composition, lucent renders only): dark pixels (rgb sum <= 60)
  3 to 18 px inside the outline with alpha above the flat plate and up to 200 are set back to the
  plate alpha. Opaque (255) and coloured artwork are not touched; only alpha changes.
- `lucent::is_plated_output` and a passthrough on KeepAlpha renders at the target size: an output of
  this pipeline is returned unchanged, so the second pass cannot add a plate or re-scale.
- `cutcache::PIPELINE_VERSION` (0), entry cap, pinned hand edits (earlier rounds, see the cache section).
- `pack::open_pack`: night copies are kept out of the day dedupe; `dedupe_densities` picks the
  largest decoded size, density breaking ties. `PackImage` has `width` and `height` (frb regenerated).

Calibration of the arc metric (`scratchpad/arcmetric2.py`, local): a dark pixel 3 to 18 px inside the
outline whose alpha is at least 2 above its 11x11 local median. Phone PNGs from `base.apk`
(res/drawable-xxxhdpi-v4/slot_0106, 0238, 0197, 0041): 145, 250, 257, 169 flagged pixels. The phone
plate is not uniform (alpha about 54 at the edge, 118 at the centre), so a fixed alpha threshold cannot
work for it. Harness renders before the fix: 39 to 91 per icon. After the fix (same opacity 0.4627):
Instagram 1, Telegram 0, WhatsApp 0, YouTube 1, Discord 1, Foto 3, Maps 0.

Idempotence (30 icons, `real_pack` probe, raw -> pass 1 -> pass 2, opacity 0.4627):
- dark: mean absolute difference 0.000, alpha changes above 8: 0 pixels.
- light: mean absolute difference 0.000, alpha changes above 8: 0 pixels.
- synthetic tests: `lucent::plate_idempotence_tests` (detector, arc cleanup, second pass identical).
- Not done: the 'N-Studio' PNG tEXt marker (the passthrough detects outputs without it).

Guards:
- `cargo test --release -j 2`: 229 passed, 0 failed.
- `measure_cutout` (Automatic): IoU 0.642 over the 24 original icons (gate 0.64).
- Chilly (`tests/real_sample_body`): body 55,42,96 at 256 px against 54,40,95 in the source;
  through `process_one` the body mean is 56,41,95 at 192 px.
- Plate uniformity on the app path (150 set, exact plate band): dark 140 of 150, light 141 of 150
  (round 11: 147). Five finished tiles (Excel, Paramount+, Subito, Wallet, Word) are now kept whole by
  the ready-made rule that keeps Chilly. That trade-off is open: decide whether finished tiles keep
  their own tile or take the common plate.
- `flutter analyze lib test` after the frb regeneration: 0 errors, 0 warnings, 85 infos.

Open after round 12:
- Telegram phone centre alpha 50 is not reproduced (all renders give 118 at the same opacity).
- The corner metric does not reach 0 on the phone (phone is not uniform); the harness now reaches 0 to 3.
- Chilly stays bit-exact only through the ready-made rule; a tile icon that is not ready-made still
  loses its own body to the common plate.
