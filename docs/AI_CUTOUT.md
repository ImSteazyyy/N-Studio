# AI cut-out: measurement on hard synthetic icons

## What was measured
Three cut-out paths on 24 icons generated in code (`native/icon_core/examples/measure_cutout.rs`), so each glyph's mask is known exactly:

- **Classic**: border flood fill (`SegmentMode::RemoveBackground`).
- **AI**: U²-Net-p (`ai::isolate_ai`, tract, CPU).
- **Automatic**: the app's default (`batch::isolate_auto`). The classic cut-out is always computed first. The AI runs only when the classic mask looks doubtful (see below), and the AI mask is used only when it is the better choice.

Cases (24 plus 3 pixel-art stand-ins, see below): 6 shapes (disc, ring, star, bolt, thin 6 px strokes, plus sign) x 4 backgrounds (noisy gradient, diagonal stripes, checkerboard, light-on-light), with soft drop shadows on half of them and an own rounded tile on a third. No third-party icons.

Metrics: IoU against the ground-truth glyph mask, and the mean colour error (0 to 1, RGB) on the glyph's edge band after edge decontamination. Timing is a release build on this Windows PC, one icon at a time, CPU only.

Outputs (outside the repo): `D:/Claude/perf-test/ai-measure/results.csv` (one row per icon and method, with `ai_called`), `signals.csv` (the classic mask signals per icon) and `contact_sheet.png` (columns: input, ground truth, classic, AI, Automatic).

## How Automatic decides

1. Transparent icons keep their alpha (no AI).
2. The classic mask is judged by four signals: coverage (share of the image), sides (how many image edges the mask touches), contrast (OKLab distance of the mask edge from the border colour, the light-on-light test) and fragmentation (several pieces, none dominant).
3. A mask is **doubtful** when it is degenerate (empty, under 3% or over 85% coverage, or touching 3+ sides), or its edge contrast is under 0.10, or it is fragmented. Only doubtful icons call the AI. The old busy-border check no longer decides this.
4. When the AI runs, its mask is taken only if the classic one is degenerate, or if the classic one is non-thin, low-contrast or fragmented and the two masks disagree (IoU under 0.5). The AI mask is never taken when it is itself degenerate. A thin classic mask that the AI covers less than half of keeps the classic result.
5. If the AI is unavailable or fails, the classic result is kept with a note.

The thresholds were chosen on this 24-icon set, so the numbers below are in-sample. They are not a claim about real icons.

## Results (latest run, u2netp)

| Method | Mean IoU | Mean edge colour error | Time per icon |
|---|---|---|---|
| Classic | 0.538 | 0.046 | 13 ms |
| AI (U²-Net-p) | 0.587 | 0.043 | 698 ms |
| Automatic (before this change) | 0.538 | 0.046 | 16 ms |
| Automatic (now) | 0.642 | 0.034 | 194 ms |

Best of classic or AI per icon (oracle, not reachable without knowing the truth): 0.654.

Mean IoU by background, with how often Automatic called the AI and its mean time:

| Background | Classic | AI | Automatic | AI calls | Automatic time |
|---|---|---|---|---|---|
| Noisy gradient | 0.637 | 0.643 | 0.637 | 0 / 6 | 17 ms |
| Stripes | 0.702 | 0.573 | 0.702 | 0 / 6 | 15 ms |
| Checkerboard | 0.704 | 0.607 | 0.704 | 0 / 6 | 15 ms |
| Light on light | 0.108 | 0.526 | 0.526 | 4 / 6 | 730 ms |

Across the set, Automatic called the AI on 4 of 24 icons. Those 4 are the light-on-light icons that are not own-tile icons (disc, ring, bolt, thin stroke). The alpha tile icons never reach the AI.

Per icon, Automatic against classic and AI (IoU):

| Icon | Classic | AI | Automatic |
|---|---|---|---|
| Disc, light on light | 0.283 | 0.997 | 0.997 (AI) |
| Ring, light on light | 0.001 | 0.003 | 0.003 (AI, both fail) |
| Bolt, light on light | 0.000 | 0.963 | 0.963 (AI) |
| Thin, light on light | 0.041 | 0.866 | 0.866 (AI) |
| Thin 6 px, stripes | 1.000 | 0.591 | 1.000 (classic kept) |
| Thin 6 px, checkerboard | 1.000 | 0.448 | 1.000 (classic kept) |
| Thin 6 px, noisy gradient | 0.980 | 0.996 | 0.980 (classic kept) |
| Bolt, noisy gradient, shadow | 0.783 | 0.990 | 0.783 (classic kept) |

## What the numbers say
- **The gate was the problem.** The old busy-border check classed the noisy gradient, stripes, checkerboard and light-on-light as flat, so Automatic equalled classic. It now reaches 0.642 mean IoU, above the 0.62 target, and above the better single method (AI, 0.587) on the whole set.
- **Light on light is fixed for three of the four non-tile icons** (disc, bolt, thin stroke). The classic mask there is either the whole image, almost nothing, or a thin outline, and the new signals catch all three. The ring stays bad with both methods.
- **Thin strokes over busy backgrounds keep the classic result.** They were not called to the AI at all, so the AI's loss on them (0.59 and 0.45) does not apply.
- **Not fixed: a shadowed bolt on noise.** Its classic mask looks sound by the signals (0.783 against 0.990 for the AI), so Automatic keeps the classic. Per background, the noisy gradient group is 0.637 for Automatic against 0.643 for the AI alone, because of that icon. On the stripes and checkerboard groups Automatic equals the best single method, and on light on light it equals the AI.
- **Own-tile icons are not measured fairly.** Every method keeps the whole tile (a transparent margin is read as "already cut out"), so their IoU of 0.14 and 0.18 measures the tile against the glyph, not the cut-out quality. They are unchanged from the earlier run.
- **Edge colour is similar across methods** (0.034 to 0.046).
- **Time:** Automatic adds the AI cost only on the doubtful icons. The signals cost a few milliseconds per icon.

## Pixel art and dark outlines (added)
Three synthetic pixel-art stand-ins were added to the set (`pixel_sprite` in the example, 96 cells of 4 px, hard edges, no anti-aliasing): a dark purple body with a 2-cell near-black outline (8, 8, 14), cyan and pink ears with white top-left highlights, a pale cloud and sparks. Each sits on one flat background. The outline has 8,608 pixels.

| Background | Automatic IoU before | after | Outline kept before | after |
|---|---|---|---|---|
| Black (0, 0, 0) | 1.000 | 1.000 | 8,608 | 8,608 |
| Near-black (14, 14, 20) | 0.842 | 1.000 | 0 | 8,608 |
| White | 0.926 | 0.969 | 8,608 | 8,608 |

Cause: the border flood used the slider tolerance (OKLab 0.10), and the outline (8, 8, 14) is inside it next to a (14, 14, 20) background, so the whole ring was flooded away. Fix: when the image is opaque, has at most 256 colours and a border flat to 2 levels, the background is that colour exactly (flood with a gap of 3 levels), there is no plate stripping, holes are matched exactly, and edge un-mixing is skipped (the hard edges have nothing to un-mix). Automatic then returns the classic result without calling the AI (`hard-edged flat-background pixel art -> classic only`), unless the classic mask is degenerate.

On the white background the 1,696 white highlights inside the outline are removed as enclosed background colour (holes). That is the existing hole rule, not a new loss.

Already cut out icons (transparent surround) also skip edge un-mixing now. Un-mixing against a near-transparent fringe moved 562 edge pixels of a real icon by 1 to 2 levels. Their colours and alpha are unchanged now.

Dark plate (Lucent). `adapt_neutrals` lifts near-neutral dark pixels to near white so dark details stay visible on a dark plate. It also lifted the glyph's own near-black outline to near white, so the outline showed up as a white rim. Dark neutral pixels that sit within 3 px of coloured art (and the dark pixels linked to them) are now the outline and keep their colour. A solid dark glyph with no coloured art next to it is still lifted. Measured on a user-supplied pixel-art mascot (not in the repo; counts only): near-black opaque pixels in the Lucent render went from 0 to 2,409 at 192 px and from 0 to 19,524 at 512 px (19,990 with the adaptation off). Isolation of the same icon kept all 203,153 dark pixels; before, 41 were dropped and 562 changed by 1 to 2 levels.

Mean IoU over the 24 original icons is unchanged for every method and every icon (Classic 0.538, AI 0.587, Automatic 0.642). The 27-icon mean for Automatic went from 0.673 to 0.681.

Limits:
- The pixel-art path needs an opaque image with a flat border and at most 256 colours. Anti-aliased art, noisy backgrounds and icons with a transparent surround use the old code.
- The outline reach is a fixed 3 px. A thicker dark outline keeps its inner part lifted on a dark plate.
- The gamma lift (`lift_greys`) has no outline exemption; it is off in the dark preset.
- The synthetic pixel-art cases are one generator, one sprite and three backgrounds; the thresholds were chosen on them.

## Limits
- 24 synthetic icons, one model, one CPU, one OS. The thresholds were tuned on this set, so the 0.642 result is in-sample.
- Ground truth is the exact glyph shape; real icons have ambiguous edges.
- U²-Net-p is the only model measured. ISNet (optional download, 1024 px input) was not run here.
- The AI pass sees 320 px, so anything thinner than about 3 px at the source size is at risk. The thin-stroke rule only protects strokes the classic mask already found.
- Shadowed icons on busy backgrounds can keep a classic mask that includes the shadow, and the signals do not see this.

## Next steps
1. Add a ground truth for own-tile icons (tile removed, glyph kept) to measure them properly.
2. Measure on a second set of icons that was not used to pick the thresholds.
3. Look for a shadow signal (soft edge gradient on the mask boundary) to catch the shadowed-bolt case.

Re-run: `MODEL=D:/Claude/perf-test/onnx/u2netp.onnx cargo run --release --example measure_cutout` in `native/icon_core`, or the ignored test `cargo test -- --ignored measurement_rerun_when_model_is_set` with the same `MODEL` variable.
