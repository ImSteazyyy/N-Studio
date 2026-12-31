//! Offline prototype: deterministic, region-based light/dark icon counterpart engine.
//!
//! Uses only crates already present in `icon_core/Cargo.toml`:
//! `image`, `imageproc` (`region_labelling::connected_components`, `contours::find_contours`),
//! `rayon`, `serde`.
//!
//! NOT wired into production (`counterpart.rs` stays untouched) until Andrea approves
//! the comparative contact sheet on the real 150-icon dataset.

use std::collections::{HashMap, HashSet};

use image::{GrayImage, Rgba, RgbaImage};
use imageproc::region_labelling::{connected_components, Connectivity};

use crate::counterpart::{apply_full_image_pack_mask, build_pack_shape_mask, PackShapeDto};
use crate::imageops::resize;


mod color_math;
mod types;

pub use self::color_math::{contrast_ratio, rel_lum_u8};
use self::color_math::*;
pub use self::types::*;

mod matching;
mod plate_analysis;
mod uncomposite;

pub use self::matching::{is_source_consistent_with_pack, process_icon_region_proto};
use self::matching::*;
pub use self::plate_analysis::is_strict_full_image;
use self::plate_analysis::*;
pub use self::uncomposite::decontaminate_fringe;
use self::uncomposite::*;

/// Run the full 5-stage deterministic region-based prototype using the BEST available source:
/// 1) pre-separated transparent `glyph_img` (validated via C1 against `pack_img`),
/// 2) `orig_img` for strict full-image check (validated via C1 against `pack_img`),
/// 3) `pack_img` fallback with `uncomposite_plate_with_tol` + perimeter flood fill (C2).
/// Stage 1 helper: builds the full-bleed artwork result when an edge-to-edge
/// source has no separate transparent foreground glyph.
fn build_full_bleed_result(
    full_image_source: &RgbaImage,
    orig_w: u32,
    orig_h: u32,
    shape: &PackShapeDto,
    source_fallback_reason: String,
) -> RegionProtoResult {
    let mut out = full_image_source.clone();
    if out.dimensions() != (orig_w, orig_h) {
        out = resize(&out, orig_w, orig_h);
    }
    let full_shape_mask_out = apply_full_image_pack_mask(&out, orig_w, orig_h, shape);
    let mut overlay = RgbaImage::new(orig_w, orig_h);
    let oc = RegionClass::FullImage.overlay_rgb();
    for y in 0..orig_h {
        for x in 0..orig_w {
            let a = full_shape_mask_out.get_pixel(x, y)[3];
            if a > 8 {
                overlay.put_pixel(x, y, Rgba([oc[0], oc[1], oc[2], 220]));
            } else {
                overlay.put_pixel(x, y, Rgba([20, 20, 22, 255]));
            }
        }
    }
    let node = RegionNode {
        id: 1,
        area: orig_w * orig_h,
        bbox: [0, 0, orig_w.saturating_sub(1), orig_h.saturating_sub(1)],
        mean_oklch: [0.5, 0.1, 0.0],
        hct_tone_approx: 50.0,
        touches_outer_plate: false,
        touches_canvas_edge: true,
        is_closed_hole: false,
        internal_variance: 0.25,
        neutral_ratio: 0.2,
        adjacent_chromatic: true,
        adjacent_dark_neutral: false,
        adjacent_light_neutral: false,
        semantic_class: RegionClass::FullImage,
        uncertain: false,
        confidence: 0.92,
        reason: "Artwork edge-to-edge complessa".to_string(),
    };
    let qa = RegionQaReport {
        dominant_class: "full-image".to_string(),
        status: "full-image".to_string(),
        needs_review: false,
        contrast_median: 9.9,
        contrast_p25: 9.9,
        contrast_launcher48: 9.9,
        darkened_color_pixels: 0,
        inverted_neutral_pixels: 0,
        removed_hole_pixels: 0,
        preserved_detail_pixels: 0,
        residual_halo_ratio: 0.0,
        review_reason: "Full-image · solo forma".to_string(),
        source_fallback_reason,
        chosen_candidate: "full_image".to_string(),
        bbox_scale_ratio: 1.0,
        regions_total: 1,
        regions_uncertain: 0,
    };
    RegionProtoResult {
        output_light: full_shape_mask_out,
        overlay,
        regions: vec![node],
        qa,
    }
}

/// Stage 5 helper: bilinearly interpolated OKLab gradient plate luminance.
#[inline]
fn local_plate_luminance(
    quad_oklab: Option<[(f32, f32, f32); 4]>,
    fallback_lum: f32,
    vx: f32,
    vy: f32,
) -> f32 {
    if let Some(q) = quad_oklab {
        let top_l = q[0].0 * (1.0 - vx) + q[1].0 * vx;
        let top_a = q[0].1 * (1.0 - vx) + q[1].1 * vx;
        let top_b = q[0].2 * (1.0 - vx) + q[1].2 * vx;
        let bot_l = q[2].0 * (1.0 - vx) + q[3].0 * vx;
        let bot_a = q[2].1 * (1.0 - vx) + q[3].1 * vx;
        let bot_b = q[2].2 * (1.0 - vx) + q[3].2 * vx;
        let rgb = oklab_to_rgb_gamut_safe(
            top_l * (1.0 - vy) + bot_l * vy,
            top_a * (1.0 - vy) + bot_a * vy,
            top_b * (1.0 - vy) + bot_b * vy,
        );
        rel_lum_u8(rgb[0], rgb[1], rgb[2])
    } else {
        fallback_lum
    }
}

/// Stage 5 helper: resizes working output and overlay back to original size when needed.
fn finalize_output_pair(
    output_light: RgbaImage,
    overlay: RgbaImage,
    orig_w: u32,
    orig_h: u32,
) -> (RgbaImage, RgbaImage) {
    if output_light.dimensions() != (orig_w, orig_h) {
        (resize(&output_light, orig_w, orig_h), resize(&overlay, orig_w, orig_h))
    } else {
        (output_light, overlay)
    }
}

pub fn process_icon_region_proto_with_glyph(
    pack_img: &RgbaImage,
    orig_img: Option<&RgbaImage>,
    glyph_img: Option<&RgbaImage>,
    dark_plate: [u8; 4],
    light_plate: [u8; 4],
    shape: &PackShapeDto,
) -> RegionProtoResult {
    let (orig_w, orig_h) = pack_img.dimensions();
    // Speed optimization: normalize internal working resolution to max 256x256 (~4x faster on
    // 512x512 inputs with crisp launcher rendering), then resize final outputs back to (orig_w, orig_h).
    let work_pack = if orig_w > 256 || orig_h > 256 {
        resize(pack_img, orig_w.min(256), orig_h.min(256))
    } else {
        pack_img.clone()
    };
    let (w, h) = work_pack.dimensions();
    let pack_img = &work_pack;
    let shape_mask = build_pack_shape_mask(w, h, shape);

    // C1: Validate `orig_img` and `glyph_img` against `pack_img`.
    let mut fallback_notes: Vec<&'static str> = Vec::new();
    let valid_orig = orig_img.filter(|o| {
        if is_source_consistent_with_pack(o, pack_img, dark_plate, shape) {
            true
        } else {
            fallback_notes.push("orig_mismatch_discarded");
            false
        }
    });
    let valid_glyph = glyph_img.filter(|g| {
        if is_source_consistent_with_pack(g, pack_img, dark_plate, shape) {
            true
        } else {
            fallback_notes.push("fg_mismatch_discarded");
            false
        }
    });
    let source_fallback_reason = fallback_notes.join(",");

    // Stage 1: Check strict full-image only when we do NOT already have a validated
    // transparent foreground glyph (prevents Brawl Stars' gold skull from falling into full-image).
    let full_image_source = valid_orig.unwrap_or(pack_img);
    if valid_glyph.is_none() && is_strict_full_image(full_image_source) {
        return build_full_bleed_result(
            full_image_source,
            orig_w,
            orig_h,
            shape,
            source_fallback_reason,
        );
    }

    // Stage 2: Prefer clean validated transparent `_glyph.png` scaled to match `pack_img`'s
    // real subject bbox (zero zoom loss); fall back to `uncomposite_plate_with_tol` (C2).
    let (est_dark_plate, plate_tol) = estimate_outer_plate_stats(pack_img, &shape_mask, dark_plate);
    let pack_subj_bbox = subject_bbox_of_pack(pack_img, &shape_mask, est_dark_plate, plate_tol);
    let (mut fg, is_plate, used_clean_glyph) = if let Some(g) = valid_glyph {
        if let Some((cfg, cip)) = prepare_clean_glyph_matching_pack(g, w, h, pack_subj_bbox) {
            (cfg, cip, true)
        } else {
            let (ufg, uip) = uncomposite_plate_with_tol(pack_img, &shape_mask, est_dark_plate, plate_tol);
            (ufg, uip, false)
        }
    } else {
        let (ufg, uip) = uncomposite_plate_with_tol(pack_img, &shape_mask, est_dark_plate, plate_tol);
        (ufg, uip, false)
    };
    let fg_subj_bbox = {
        let mut x0 = w;
        let mut y0 = h;
        let mut x1 = 0u32;
        let mut y1 = 0u32;
        let mut cnt = 0usize;
    for y in 0..h {
            for x in 0..w {
                if fg.get_pixel(x, y)[3] >= 40 {
                    cnt += 1;
                    x0 = x0.min(x);
                    y0 = y0.min(y);
                    x1 = x1.max(x);
                    y1 = y1.max(y);
                }
            }
        }
        if cnt >= 16 && x1 > x0 && y1 > y0 {
            Some([x0, y0, x1, y1])
        } else {
            None
        }
    };
    let bbox_scale_ratio = match (pack_subj_bbox, fg_subj_bbox) {
        (Some(pb), Some(fb)) => {
            let pa = ((pb[2] - pb[0] + 1) * (pb[3] - pb[1] + 1)).max(1) as f32;
            let fa = ((fb[2] - fb[0] + 1) * (fb[3] - fb[1] + 1)) as f32;
            (fa / pa).clamp(0.1, 5.0)
        }
        _ => 1.0,
    };
    let outer_plate_mask = mark_outer_connected_plate(&is_plate, w, h);
    if !used_clean_glyph {
        decontaminate_fringe(&mut fg, &outer_plate_mask, est_dark_plate);
    }
    let hole_border_pts = detect_contour_holes(&fg);

    // Build bucket image & run connected components (8-connectivity).
    let mut bucket_img = GrayImage::new(w, h);
    let mut buckets = vec![0u8; (w * h) as usize];
    for y in 0..h {
        for x in 0..w {
            let p = fg.get_pixel(x, y);
            let mut b = pixel_bucket(p[0], p[1], p[2], p[3]);
            // C3: On clean pre-separated glyphs, only merge clearly light mid-neutrals into bucket 1
            // and clearly dark mid-neutrals into bucket 2 so opaque dark objects (Nothing X, Meteo,
            // Fotocamera) stay dark instead of turning white/eroded!
            if used_clean_glyph && b == 3 {
                let (l, _, _) = rgb_to_oklab(
                    p[0] as f32 / 255.0,
                    p[1] as f32 / 255.0,
                    p[2] as f32 / 255.0,
                );
                b = if l >= 0.58 {
                    1
                } else if l < 0.44 {
                    2
                } else {
                    3
                };
            }
            buckets[(y * w + x) as usize] = b;
            bucket_img.put_pixel(x, y, image::Luma([b]));
        }
    }
    let labels = connected_components(&bucket_img, Connectivity::Eight, image::Luma([0u8]));

    // Gather per-region stats & adjacency graph.
    #[derive(Default)]
    struct Acc {
        bucket: u8,
        area: u32,
        min_x: u32,
        min_y: u32,
        max_x: u32,
        max_y: u32,
        sum_l: f32,
        sum_a: f32,
        sum_b: f32,
        sum_l2: f32,
        sum_c: f32,
        neutral_px: u32,
        touches_outer_plate: bool,
        touches_canvas_edge: bool,
        touches_inner_hole: bool,
        adj_chroma: bool,
        adj_dark_neutral: bool,
        adj_light_neutral: bool,
    }

    let mut accs: HashMap<u32, Acc> = HashMap::new();
    for y in 0..h {
        for x in 0..w {
            let lbl = labels.get_pixel(x, y)[0];
            if lbl == 0 {
                continue;
            }
            let idx = (y * w + x) as usize;
            let b = buckets[idx];
            let p = fg.get_pixel(x, y);
            let (l, aa, bb) = rgb_to_oklab(p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0);
            let (_, c, _) = oklab_to_oklch(l, aa, bb);
            let entry = accs.entry(lbl).or_insert_with(|| Acc {
                bucket: b,
                min_x: x,
                min_y: y,
                max_x: x,
                max_y: y,
                ..Default::default()
            });
            entry.area += 1;
            entry.min_x = entry.min_x.min(x);
            entry.min_y = entry.min_y.min(y);
            entry.max_x = entry.max_x.max(x);
            entry.max_y = entry.max_y.max(y);
            entry.sum_l += l;
            entry.sum_a += aa;
            entry.sum_b += bb;
            entry.sum_l2 += l * l;
            entry.sum_c += c;
            if c < 0.055 {
                entry.neutral_px += 1;
            }
            if x <= 1 || y <= 1 || x + 2 >= w || y + 2 >= h {
                entry.touches_canvas_edge = true;
            }
            if hole_border_pts[idx] {
                entry.touches_inner_hole = true;
            }
            for (nx, ny) in [
                (x.wrapping_sub(1), y),
                (x + 1, y),
                (x, y.wrapping_sub(1)),
                (x, y + 1),
            ] {
                if nx < w && ny < h {
                    let ni = (ny * w + nx) as usize;
                    if outer_plate_mask[ni] {
                        entry.touches_outer_plate = true;
                    } else if buckets[ni] == 0 && is_plate[ni] {
                        entry.touches_inner_hole = true;
                    } else {
                        let nb = buckets[ni];
                        if is_chromatic_bucket(nb) && nb != b {
                            entry.adj_chroma = true;
                        } else if nb == 2 && nb != b {
                            entry.adj_dark_neutral = true;
                        } else if nb == 1 && nb != b {
                            entry.adj_light_neutral = true;
                        }
                    }
                }
            }
        }
    }

    // Also compute global subject chromatic ratio for mascot/logo disambiguation.
    let total_fg_px: u32 = accs.values().map(|a| a.area).sum();
    let total_chroma_px: u32 = accs
        .values()
        .filter(|a| is_chromatic_bucket(a.bucket))
        .map(|a| a.area)
        .sum();
    let icon_chroma_ratio = if total_fg_px > 0 {
        total_chroma_px as f32 / total_fg_px as f32
    } else {
        0.0
    };
    let dark_plate_lab = rgb_to_oklab(
        est_dark_plate[0] as f32 / 255.0,
        est_dark_plate[1] as f32 / 255.0,
        est_dark_plate[2] as f32 / 255.0,
    );

    // Pre-compute stats per region for trapped-hole detection and topological containment.
    let mut region_stats: HashMap<u32, (f32, f32, f32, f32, f32)> = HashMap::with_capacity(accs.len());
    let mut trapped_holes: HashSet<u32> = HashSet::new();
    for (&lbl, a) in &accs {
        let n = a.area.max(1) as f32;
        let ml = a.sum_l / n;
        let ma = a.sum_a / n;
        let mb = a.sum_b / n;
        let var_l = (a.sum_l2 / n - ml * ml).max(0.0).sqrt();
        let dist_plate = oklab_dist((ml, ma, mb), dark_plate_lab);
        region_stats.insert(lbl, (ml, ma, mb, var_l, dist_plate));

        // C3: When starting from a clean pre-separated glyph, real holes are already
        // transparent (alpha==0); only strip opaque interior dark regions if they match the
        // outer dark plate very closely and are small enough not to eat KFC/Epic/Seal bodies.
        let area_ratio = a.area as f32 / (w * h).max(1) as f32;
        let is_trapped = if used_clean_glyph {
            !a.touches_outer_plate
                && (a.bucket == 2 || a.bucket == 3)
                && a.area >= 6
                && ((dist_plate < 0.075 && ml < 0.24 && var_l < 0.03 && area_ratio < 0.12)
                    || (a.adj_chroma
                        && !a.adj_light_neutral
                        && area_ratio < 0.03
                        && var_l < 0.06
                        && ml < 0.58))
        } else {
            !a.touches_outer_plate
                && (a.bucket == 2 || a.bucket == 3)
                && (dist_plate < 0.165 || ml < 0.42)
                && var_l < 0.08
                && a.area >= 4
        };
        if is_trapped {
            trapped_holes.insert(lbl);
        }
    }

    let region_bboxes: Vec<(u32, u8, u32, [u32; 4], bool)> = accs
        .iter()
        .map(|(&lbl, a)| {
            (
                lbl,
                a.bucket,
                a.area,
                [a.min_x, a.min_y, a.max_x, a.max_y],
                a.touches_outer_plate,
            )
        })
        .collect();

    // Small white badge enclosing dark text (e.g., Copilot '365' badge) -> preserve white
    // with thin neutral border instead of inverting into a solid black blob.
    let mut white_badges: HashSet<u32> = HashSet::new();
    let total_canvas_px = (w * h).max(1) as f32;
    if icon_chroma_ratio >= 0.30 {
        for &(plbl, pbucket, parea, pb, _) in &region_bboxes {
            let area_r = parea as f32 / total_canvas_px;
            let bbox_a = ((pb[2] - pb[0] + 1) * (pb[3] - pb[1] + 1)).max(1) as f32;
            if pbucket != 1 || parea < 120 || area_r >= 0.12 || (parea as f32 / bbox_a) < 0.62 {
                continue;
            }
            let has_dark_text = region_bboxes.iter().any(|&(clbl, cbucket, carea, cb, c_outer)| {
                clbl != plbl
                    && cbucket == 2
                    && !c_outer
                    && carea >= 3
                    && (carea as f32 / parea.max(1) as f32) < 0.25
                    && cb[0] + 2 >= pb[0]
                    && cb[1] + 2 >= pb[1]
                    && cb[2] <= pb[2] + 2
                    && cb[3] <= pb[3] + 2
            });
            if has_dark_text {
                white_badges.insert(plbl);
            }
        }
    }

    // Exclude any dark region that touches a `trapped_hole` bbox from `dark_feat_children`
    // (stops Calendar '9' rim fragments next to its center hole from triggering Mascot).
    let mut adj_to_hole: HashSet<u32> = HashSet::new();
    for &(dlbl, dbucket, _, db, _) in &region_bboxes {
        if dbucket != 2 || trapped_holes.contains(&dlbl) {
            continue;
        }
        let touches_h = region_bboxes.iter().any(|&(hlbl, _, _, hb, _)| {
            trapped_holes.contains(&hlbl)
                && db[0] <= hb[2] + 3
                && db[2] + 3 >= hb[0]
                && db[1] <= hb[3] + 3
                && db[3] + 3 >= hb[1]
        });
        if touches_h {
            adj_to_hole.insert(dlbl);
        }
    }

    // True mascot containment for white regions (`bucket == 1`):
    // EXCLUDE `trapped_holes`, `white_badges`, `adj_to_hole`, and large overlapping color letters.
    // - Achromatic icons (`icon_chroma_ratio < 0.03`): ChatGPT turns into clean dark GlyphNeutral
    //   when any trapped hole exists; only closed figures like Seal stay Mascot.
    // - Chromatic icons (`icon_chroma_ratio >= 0.12`): KFC/Reddit stay white Mascot when enclosing
    //   >=1 small chroma eye/feature OR >=2 crisp dark facial features (carea >= 4, cml < 0.35).
    let mut mascot_white_labels: HashSet<u32> = HashSet::new();
    let mut seal_transparent_facial_mask = vec![false; (w * h) as usize];
    for &(plbl, pbucket, parea, pb, _) in &region_bboxes {
        if pbucket != 1 || parea < 120 || white_badges.contains(&plbl) {
            continue;
        }
        // Require a substantial white mascot body (>= 15% of subject) so small letters like 'e'
        // in `enjoy` are never misclassified as mascots.
        if (parea as f32) < (total_fg_px as f32 * 0.15) {
            continue;
        }
        // Allow slightly shaded white mascot faces (KFC pml ~ 0.84 from hair/glasses AA),
        // while excluding darker grey bodies (Calcolatrice).
        if let Some(&(pml, _, _, _, _)) = region_stats.get(&plbl) {
            if pml < 0.82 {
                continue;
            }
        }
        let pw = (pb[2] - pb[0] + 1) as f32;
        let ph = (pb[3] - pb[1] + 1).max(1) as f32;
        let body_aspect = (pw / ph).max(ph / pw);
        let body_solidity = parea as f32 / (pw * ph).max(1.0);
        let is_organic_single_body = (parea as f32) >= (total_fg_px as f32 * 0.85)
            && body_aspect <= 1.35
            && body_solidity >= 0.55
            && body_solidity < 0.86;
        if icon_chroma_ratio < 0.03 {
            // Exclude wide cursive wordmarks (Spliiit) and hollow/irregular shapes (HP, Epic Games).
            if body_aspect > 1.38 || body_solidity < 0.55 {
                continue;
            }
            if !trapped_holes.is_empty() && (parea as f32) < (total_fg_px as f32 * 0.45) {
                continue;
            }
        }
        let mut chroma_children = 0usize;
        let mut left_chroma_children = 0usize;
        let mut right_chroma_children = 0usize;
        let mut dark_feat_children = 0usize;
        let mut small_round_eye_children = 0usize;
        let mut small_facial_holes = 0usize;
        let mut facial_hole_area = 0u32;
        let mut has_non_facial_hole = false;
        let mut total_dark_children = 0usize;
        let mut transparent_facial_px: Vec<usize> = Vec::new();
        let upper_y_limit = pb[1] + ((pb[3] - pb[1]) * 65) / 100;
        let body_mid_x = (pb[0] + pb[2]) / 2;
        for &(clbl, cbucket, carea, cb, c_outer) in &region_bboxes {
            if clbl == plbl || c_outer || adj_to_hole.contains(&clbl) {
                continue;
            }
            let inside = cb[0] + 2 >= pb[0]
                && cb[1] + 2 >= pb[1]
                && cb[2] <= pb[2] + 2
                && cb[3] <= pb[3] + 2;
            if !inside {
                continue;
            }
            if trapped_holes.contains(&clbl) {
                if icon_chroma_ratio < 0.03 && (parea as f32) >= (total_fg_px as f32 * 0.45) {
                    let c_ratio = carea as f32 / parea.max(1) as f32;
                    let cw = (cb[2] - cb[0] + 1) as f32;
                    let ch = (cb[3] - cb[1] + 1).max(1) as f32;
                    let child_aspect = (cw / ch).max(ch / cw);
                    let cy = (cb[1] + cb[3]) / 2;
                    let is_face_hole = (c_ratio < 0.04
                        && child_aspect <= 1.9
                        && cw <= pw * 0.22
                        && cy <= upper_y_limit)
                        || (is_organic_single_body && c_ratio < 0.03 && cw <= pw * 0.28);
                    if is_face_hole {
                        small_facial_holes += 1;
                        facial_hole_area += carea;
                    } else {
                        has_non_facial_hole = true;
                    }
                } else {
                    has_non_facial_hole = true;
                }
                continue;
            }
            if cbucket == 2 && carea >= 4 {
                total_dark_children += 1;
            }
            let c_ratio = carea as f32 / parea.max(1) as f32;
            if icon_chroma_ratio < 0.03 && (cbucket == 2 || cbucket == 3) && carea >= 12 {
                let cw = (cb[2] - cb[0] + 1) as f32;
                let ch = (cb[3] - cb[1] + 1).max(1) as f32;
                let child_aspect = (cw / ch).max(ch / cw);
                let cy = (cb[1] + cb[3]) / 2;
                if (cw >= pw * 0.32 && child_aspect >= 2.0)
                    || (cy > upper_y_limit && c_ratio >= 0.04)
                {
                    has_non_facial_hole = true;
                }
            }
            if icon_chroma_ratio >= 0.03 && is_chromatic_bucket(cbucket) && carea >= 8 && c_ratio < 0.22 {
                chroma_children += 1;
                let cx = (cb[0] + cb[2]) / 2;
                if cx < body_mid_x {
                    left_chroma_children += 1;
                } else {
                    right_chroma_children += 1;
                }
            } else if (cbucket == 2 || cbucket == 3) && carea >= 4 && c_ratio < 0.15 {
                if let Some(&(cml, _, _, _, d_plate)) = region_stats.get(&clbl) {
                    if icon_chroma_ratio < 0.03 {
                        let cw = (cb[2] - cb[0] + 1) as f32;
                        let ch = (cb[3] - cb[1] + 1).max(1) as f32;
                        let child_aspect = (cw / ch).max(ch / cw);
                        let cy = (cb[1] + cb[3]) / 2;
                        let is_seal_feat = (parea as f32) >= (total_fg_px as f32 * 0.45)
                            && c_ratio < 0.05
                            && child_aspect <= 1.9
                            && cw <= pw * 0.22
                            && cy <= upper_y_limit;
                        if cml < 0.45
                            && (is_seal_feat
                                || (is_organic_single_body && c_ratio < 0.03 && cw <= pw * 0.28)
                                || (c_ratio < 0.035 && child_aspect <= 1.9 && cw <= pw * 0.22 && cy <= upper_y_limit))
                        {
                            small_round_eye_children += 1;
                        }
                    } else if cbucket == 2 && cml < 0.35 && d_plate >= 0.08 {
                        dark_feat_children += 1;
                    }
                }
            }
        }
        // Scan transparent interior cutouts strictly inside `pb` (Seal eyes/nose are transparent holes!).
        if icon_chroma_ratio < 0.03 && (parea as f32) >= (total_fg_px as f32 * 0.45) {
            let bw = (pb[2] - pb[0] + 1) as usize;
            let bh = (pb[3] - pb[1] + 1) as usize;
            let mut visited = vec![false; bw * bh];
            let mut stack: Vec<(u32, u32)> = Vec::new();
            for sy in pb[1]..=pb[3] {
                for sx in pb[0]..=pb[2] {
                    let sidx = (sy * w + sx) as usize;
                    let lidx = ((sy - pb[1]) as usize) * bw + ((sx - pb[0]) as usize);
                    if visited[lidx] || !(is_plate[sidx] && !outer_plate_mask[sidx]) {
                        continue;
                    }
                    visited[lidx] = true;
                    stack.clear();
                    stack.push((sx, sy));
                    let mut comp: Vec<usize> = Vec::new();
                    let (mut cminx, mut cminy, mut cmaxx, mut cmaxy) = (sx, sy, sx, sy);
                    let mut touches_pb = false;
                    while let Some((cx, cy)) = stack.pop() {
                        comp.push((cy * w + cx) as usize);
                        cminx = cminx.min(cx);
                        cminy = cminy.min(cy);
                        cmaxx = cmaxx.max(cx);
                        cmaxy = cmaxy.max(cy);
                        if cx == pb[0] || cx == pb[2] || cy == pb[1] || cy == pb[3] {
                            touches_pb = true;
                        }
                        for (nx, ny) in [
                            (cx.wrapping_sub(1), cy),
                            (cx + 1, cy),
                            (cx, cy.wrapping_sub(1)),
                            (cx, cy + 1),
                        ] {
                            if nx < pb[0] || nx > pb[2] || ny < pb[1] || ny > pb[3] {
                                continue;
                            }
                            let nlidx = ((ny - pb[1]) as usize) * bw + ((nx - pb[0]) as usize);
                            let nidx = (ny * w + nx) as usize;
                            if !visited[nlidx] && is_plate[nidx] && !outer_plate_mask[nidx] {
                                visited[nlidx] = true;
                                stack.push((nx, ny));
                            }
                        }
                    }
                    if touches_pb || comp.len() < 4 {
                        continue;
                    }
                    let c_ratio = comp.len() as f32 / parea.max(1) as f32;
                    let cw = (cmaxx - cminx + 1) as f32;
                    let ch = (cmaxy - cminy + 1).max(1) as f32;
                    let child_aspect = (cw / ch).max(ch / cw);
                    let cy_mid = (cminy + cmaxy) / 2;
                    let is_upper_face_cut = c_ratio < 0.04
                        && child_aspect <= 1.9
                        && cw <= pw * 0.22
                        && cy_mid <= upper_y_limit;
                    let is_single_body_lower_accent = is_organic_single_body
                        && c_ratio < 0.03
                        && cw <= pw * 0.28;
                    if is_upper_face_cut || is_single_body_lower_accent {
                        small_facial_holes += 1;
                        facial_hole_area += comp.len() as u32;
                        transparent_facial_px.extend(comp);
                    } else {
                        has_non_facial_hole = true;
                    }
                }
            }
        }
        let achromatic_seal_feats = small_facial_holes + small_round_eye_children;
        let is_single_body_seal = is_organic_single_body
            && achromatic_seal_feats >= 2
            && small_facial_holes >= 2
            && total_dark_children <= 16;
        let p_fg_ratio = parea as f32 / total_fg_px.max(1) as f32;
        let is_multicolor_mascot = icon_chroma_ratio >= 0.25
            && p_fg_ratio >= 0.03
            && (dark_feat_children + chroma_children) >= 2
            && chroma_children >= 1
            && total_dark_children < 9;
        let is_mascot = (icon_chroma_ratio >= 0.01
            && (2..=3).contains(&chroma_children)
            && left_chroma_children >= 1
            && right_chroma_children >= 1
            && total_dark_children < 9)
            || (icon_chroma_ratio >= 0.08
                && dark_feat_children >= 2
                && chroma_children < 4
                && !(chroma_children >= 2 && (left_chroma_children == 0 || right_chroma_children == 0))
                && total_dark_children < 9)
            || is_multicolor_mascot
            || (icon_chroma_ratio < 0.03
                && !has_non_facial_hole
                && (facial_hole_area as f32) < (parea as f32 * 0.08)
                && (is_single_body_seal
                    || ((2..=5).contains(&achromatic_seal_feats) && total_dark_children <= 5)));
        if is_mascot {
            mascot_white_labels.insert(plbl);
            if icon_chroma_ratio < 0.03 {
                for pidx in transparent_facial_px {
                    seal_transparent_facial_mask[pidx] = true;
                }
            }
        }
    }

    // Propagate achromatic white-mascot classification to small detached white appendages
    // of the same figure (e.g. side flippers/ears) so they share the white fill + dark AA outline.
    if icon_chroma_ratio < 0.03 && !mascot_white_labels.is_empty() {
        for &(albl, abucket, aarea, _, _) in &region_bboxes {
            if abucket == 1
                && aarea >= 12
                && !trapped_holes.contains(&albl)
                && !white_badges.contains(&albl)
            {
                mascot_white_labels.insert(albl);
            }
        }
    }

    // Detect centered circular camera-lens cores (Fotocamera) without falsely catching
    // asymmetric edge-touching map roads (Maps).
    let total_canvas = (w * h).max(1) as f32;
    let has_dark_lens_core = accs.iter().any(|(_, a)| {
        if a.bucket != 2 || (a.area as f32 / total_canvas) < 0.08 || a.touches_canvas_edge {
            return false;
        }
        if !(a.adj_chroma || a.adj_light_neutral) {
            return false;
        }
        let bw = (a.max_x - a.min_x + 1) as f32;
        let bh = (a.max_y - a.min_y + 1).max(1) as f32;
        let ar = (bw / bh).max(bh / bw);
        let cx = (a.min_x + a.max_x) as f32 * 0.5;
        let cy = (a.min_y + a.max_y) as f32 * 0.5;
        let dx = (cx - w as f32 * 0.5).abs() / w.max(1) as f32;
        let dy = (cy - h as f32 * 0.5).abs() / h.max(1) as f32;
        ar <= 1.35 && dx <= 0.15 && dy <= 0.15
    });

    // Detect extended neutral grey/dark surfaces (e.g., Gboard keycaps, Maps roads)
    // that should invert to a clean LIGHT surface so the icon becomes a true light variant.
    // Restrict strictly so shaded glyphs (Calendar '9') and lenses (Fotocamera) are untouched!
    let mut light_surface_labels: HashSet<u32> = HashSet::new();
    let mut letters_in_light_surface: HashSet<u32> = HashSet::new();
    if !has_dark_lens_core {
        for &(plbl, pbucket, parea, pb, p_outer) in &region_bboxes {
            if !(pbucket == 2 || pbucket == 3) || parea < 80 || trapped_holes.contains(&plbl) {
                continue;
            }
            let area_ratio = parea as f32 / total_canvas;
            let has_white_child = region_bboxes.iter().any(|&(clbl, cbucket, carea, cb, c_outer)| {
                clbl != plbl
                    && cbucket == 1
                    && !c_outer
                    && carea >= 24
                    && (carea as f32 / parea.max(1) as f32) >= 0.02
                    && (carea as f32 / parea.max(1) as f32) < 0.25
                    && cb[0] + 2 >= pb[0]
                    && cb[1] + 2 >= pb[1]
                    && cb[2] <= pb[2] + 2
                    && cb[3] <= pb[3] + 2
            });
            // C2: Never treat tiny AA-speckled glyphs (Calendar '9', Star Rail) or huge outer dark
            // plates as inverted light surfaces.
            if area_ratio < 0.06 || (area_ratio > 0.38 && p_outer && !has_white_child) {
                continue;
            }
            let adj_light = accs.get(&plbl).map(|a| a.adj_light_neutral).unwrap_or(false);
            let is_extended = area_ratio >= 0.12 || has_white_child || (p_outer && parea >= 350 && !adj_light);
            if !is_extended {
                continue;
            }
            if let Some(&(_, _, _, var_l, _dist_plate)) = region_stats.get(&plbl) {
                let adj_chroma = accs.get(&plbl).map(|a| a.adj_chroma).unwrap_or(false);
                let has_chroma_child = region_bboxes.iter().any(|&(clbl, cbucket, carea, cb, c_outer)| {
                    clbl != plbl
                        && is_chromatic_bucket(cbucket)
                        && !c_outer
                        && carea >= 12
                        && cb[0] + 2 >= pb[0]
                        && cb[1] + 2 >= pb[1]
                        && cb[2] <= pb[2] + 2
                        && cb[3] <= pb[3] + 2
                });
                let is_flat_grey_surface = pbucket == 3
                    && var_l < 0.12
                    && !has_chroma_child
                    && (has_white_child || (area_ratio >= 0.25 && !adj_chroma && icon_chroma_ratio >= 0.12));
                if is_flat_grey_surface {
                    light_surface_labels.insert(plbl);
                }
            }
        }
        // Second pass for confirmed keyboard/map icons: also include adjacent mid/dark-grey
        // keycaps (e.g. Gboard center key) or flat road dividers (Maps).
        if !light_surface_labels.is_empty() {
            for &(plbl, pbucket, parea, pb, _p_outer) in &region_bboxes {
                if light_surface_labels.contains(&plbl)
                    || !(pbucket == 2 || pbucket == 3)
                    || parea < 80
                    || trapped_holes.contains(&plbl)
                {
                    continue;
                }
                let has_white_child = region_bboxes.iter().any(|&(clbl, cbucket, carea, cb, c_outer)| {
                    clbl != plbl
                        && cbucket == 1
                        && !c_outer
                        && carea >= 24
                        && (carea as f32 / parea.max(1) as f32) >= 0.02
                        && (carea as f32 / parea.max(1) as f32) < 0.25
                        && cb[0] + 2 >= pb[0]
                        && cb[1] + 2 >= pb[1]
                        && cb[2] <= pb[2] + 2
                        && cb[3] <= pb[3] + 2
                });
                let has_chroma_child = region_bboxes.iter().any(|&(clbl, cbucket, carea, cb, c_outer)| {
                    clbl != plbl
                        && is_chromatic_bucket(cbucket)
                        && !c_outer
                        && carea >= 12
                        && cb[0] + 2 >= pb[0]
                        && cb[1] + 2 >= pb[1]
                        && cb[2] <= pb[2] + 2
                        && cb[3] <= pb[3] + 2
                });
                if !has_chroma_child {
                    if let Some(&(ml, _, _, var_l, _)) = region_stats.get(&plbl) {
                        if (has_white_child && var_l < 0.15) || (var_l < 0.08 && ml > 0.12) {
                            light_surface_labels.insert(plbl);
                        }
                    }
                }
            }
        }
        // Prune any grey surface enclosing a large preserved white figure (Contatti person >= 25%)
        // so the dark grey backdrop stays dark behind the white silhouette.
        light_surface_labels.retain(|&plbl| {
            let Some(&(_, _, parea, pb, _)) = region_bboxes.iter().find(|r| r.0 == plbl) else {
                return false;
            };
            let has_large_white_figure = region_bboxes.iter().any(|&(clbl, cbucket, carea, cb, c_outer)| {
                clbl != plbl
                    && cbucket == 1
                    && !c_outer
                    && (carea as f32 / parea.max(1) as f32) >= 0.25
                    && cb[0] + 2 >= pb[0]
                    && cb[1] + 2 >= pb[1]
                    && cb[2] <= pb[2] + 2
                    && cb[3] <= pb[3] + 2
            });
            !has_large_white_figure
        });
    }
    // C4: Measure subject fill ratio early so hollow achromatic rings/watches
    // (FMC Companion) are excluded from filled keycap grids and thin chromatic glyphs
    // darken further in OKLCh to stay legible at 48x48 launcher scale.
    let (mut s_min_x, mut s_min_y, mut s_max_x, mut s_max_y) = (w, h, 0u32, 0u32);
    for a in accs.values() {
        if a.area >= 4 {
            s_min_x = s_min_x.min(a.min_x);
            s_min_y = s_min_y.min(a.min_y);
            s_max_x = s_max_x.max(a.max_x);
            s_max_y = s_max_y.max(a.max_y);
        }
    }
    let subj_bbox_area = if s_max_x > s_min_x && s_max_y > s_min_y {
        ((s_max_x - s_min_x + 1) * (s_max_y - s_min_y + 1)) as f32
    } else {
        (w * h).max(1) as f32
    };
    let subject_fill_ratio = total_fg_px as f32 / subj_bbox_area.max(1.0);
    let is_thin_glyph = subject_fill_ratio < 0.38;

    // Hollow achromatic rings/watches (e.g. FMC Companion, subject_fill_ratio < 0.42)
    // are NOT filled keycap grids (Gboard and unit-test keycaps have fill >= 0.65).
    if icon_chroma_ratio < 0.05 && subject_fill_ratio < 0.42 {
        light_surface_labels.clear();
    }
    // Single-component achromatic rings/watches (e.g. FMC Companion) are NOT keyboards:
    // require a solid filled surface (fill >= 0.45) containing an enclosed white letter.
    if icon_chroma_ratio < 0.12 && light_surface_labels.len() < 2 {
        let any_has_white_letter = light_surface_labels.iter().any(|&plbl| {
            let Some(&(_, _, parea, pb, _)) = region_bboxes.iter().find(|r| r.0 == plbl) else {
                return false;
            };
            let p_bbox_area = ((pb[2] - pb[0] + 1) * (pb[3] - pb[1] + 1)).max(1) as f32;
            let p_fill = parea as f32 / p_bbox_area;
            if p_fill < 0.45 {
                return false;
            }
            region_bboxes.iter().any(|&(clbl, cbucket, carea, cb, c_outer)| {
                clbl != plbl
                    && cbucket == 1
                    && !c_outer
                    && carea >= 24
                    && (carea as f32 / parea.max(1) as f32) < 0.25
                    && cb[0] + 2 >= pb[0]
                    && cb[1] + 2 >= pb[1]
                    && cb[2] <= pb[2] + 2
                    && cb[3] <= pb[3] + 2
            })
        });
        if !any_has_white_letter {
            light_surface_labels.clear();
        }
    }
    for &(plbl, _pbucket, parea, pb, _) in &region_bboxes {
        if !light_surface_labels.contains(&plbl) || parea < 80 {
            continue;
        }
        for &(clbl, cbucket, carea, cb, c_outer) in &region_bboxes {
            if clbl == plbl || cbucket != 1 || c_outer || carea < 4 {
                continue;
            }
            // Keep large central white silhouettes (Contatti person) and enclosed white symbols
            // inside chromatic circles (Maps white arrow) WHITE instead of inverting them!
            if (carea as f32 / parea.max(1) as f32) >= 0.25 {
                continue;
            }
            if accs.get(&clbl).map(|a| a.adj_chroma).unwrap_or(false) {
                continue;
            }
            let touches_canvas_edge = cb[0] <= 1 || cb[1] <= 1 || cb[2] + 2 >= w || cb[3] + 2 >= h;
            if touches_canvas_edge {
                continue;
            }
            let inside = cb[0] + 2 >= pb[0]
                && cb[1] + 2 >= pb[1]
                && cb[2] <= pb[2] + 2
                && cb[3] <= pb[3] + 2;
            if inside {
                letters_in_light_surface.insert(clbl);
            }
        }
    }

    // Stage 3: Semantic classification per region.
    let mut regions: Vec<RegionNode> = Vec::with_capacity(accs.len());
    let mut class_by_label: HashMap<u32, (RegionClass, bool)> = HashMap::with_capacity(accs.len());
    let mut recolor_op: HashMap<u32, u8> = HashMap::with_capacity(accs.len());
    // recolor_op: 0=none/default, 1=invert-to-dark, 2=invert-to-light-surface, 3=preserve-mascot-white-outline
    let mut has_any_mascot = false;
    let mut has_any_uncertain = false;
    let mut has_light_surface = false;

    for (&lbl, a) in &accs {
        if a.area < 4 {
            // Keep 1-3px AA pixels adjacent to real glyphs (eliminates grainy arc on Calendar '9')
            // and only strip isolated specks sitting purely on the outer plate.
            let touches_glyph = a.adj_light_neutral || a.adj_dark_neutral || a.adj_chroma;
            if touches_glyph {
                if is_chromatic_bucket(a.bucket) {
                    class_by_label.insert(lbl, (RegionClass::GlyphColor, false));
                    recolor_op.insert(lbl, 0);
                } else if a.bucket == 1 || (a.bucket == 3 && a.adj_light_neutral) {
                    class_by_label.insert(lbl, (RegionClass::GlyphNeutral, false));
                    recolor_op.insert(lbl, 1);
                } else if a.bucket == 2 || a.bucket == 3 {
                    class_by_label.insert(lbl, (RegionClass::GlyphNeutral, false));
                    recolor_op.insert(lbl, 0);
                } else {
                    class_by_label.insert(lbl, (RegionClass::Plate, false));
                }
            } else {
                class_by_label.insert(lbl, (RegionClass::Plate, false));
            }
            continue;
        }
        let n = a.area as f32;
        let (ml, ma, mb, var_l, dist_plate) = region_stats[&lbl];
        let (_, mc, mh) = oklab_to_oklch(ml, ma, mb);
        let neutral_ratio = a.neutral_px as f32 / n;
        let area_ratio = a.area as f32 / (w * h).max(1) as f32;
        let is_micro_aa = a.area < 24;
        let is_outer_sliver = {
            let b_cx = (a.min_x + a.max_x) as f32 * 0.5;
            let b_cy = (a.min_y + a.max_y) as f32 * 0.5;
            let d_center = ((b_cx - w as f32 * 0.5).powi(2) + (b_cy - h as f32 * 0.5).powi(2)).sqrt();
            let max_r = (w.min(h) as f32) * 0.5;
            let near_border = a.min_x < 10 || a.max_x + 10 >= w || a.min_y < 10 || a.max_y + 10 >= h;
            mc < 0.07 && a.area < 220 && near_border && d_center > max_r * 0.78
        };

        let mut uncertain = false;
        let mut confidence = 0.88f32;
        let mut op = 0u8;

        let (sem_class, reason) = if is_outer_sliver {
            // Isolated neutral bevel sliver along outer squircle rim -> strip completely.
            (RegionClass::Plate, "Bordo squircle rimosso".to_string())
        } else if trapped_holes.contains(&lbl) {
            // Closed interior matching the outer dark plate (CieID 'D', ChatGPT/Threads/HP gaps).
            (RegionClass::TrappedHole, "Foro piatto rimosso".to_string())
        } else if is_chromatic_bucket(a.bucket) {
            (RegionClass::GlyphColor, "Colore identità".to_string())
        } else if is_neutral_bucket(a.bucket) {
            if a.bucket == 1 && white_badges.contains(&lbl) {
                // Small white badge with dark text (e.g., Copilot '365') -> preserve white with thin rim.
                op = 4;
                (RegionClass::EnclosedDetail, "Badge bianco con testo preservato".to_string())
            } else if a.bucket == 1 && mascot_white_labels.contains(&lbl) {
                // True mascot face/body enclosing chromatic eyes or >=2 dark facial features
                // (Reddit, KFC, Seal) -> preserve white + add subtle dark outline on light plate!
                if !is_micro_aa {
                    has_any_mascot = true;
                }
                if ml > 0.78 && a.touches_outer_plate {
                    op = 3;
                }
                (RegionClass::Mascot, "Mascotte preservata con bordo".to_string())
            } else if a.bucket == 1 && letters_in_light_surface.contains(&lbl) {
                // White letter inside an inverted grey keycap (e.g., Gboard U/G/P/J/L) -> invert dark!
                op = 1;
                (RegionClass::GlyphNeutral, "Lettera su tasto chiaro invertita".to_string())
            } else if light_surface_labels.contains(&lbl) {
                // Extended neutral grey/dark surface (Gboard keys, Maps roads) -> true light surface!
                has_light_surface = true;
                op = 2;
                (RegionClass::GlyphNeutral, "Superficie neutra schiarita".to_string())
            } else if a.bucket == 3
                && (a.adj_light_neutral || a.adj_dark_neutral)
                && !light_surface_labels.contains(&lbl)
                && icon_chroma_ratio < 0.40
            {
                // Mid-grey shaded continuation of a white/dark neutral glyph (e.g., Calendar '9' bottom)
                // -> invert monotonically to dark neutral with smooth AA!
                op = 1;
                (RegionClass::GlyphNeutral, "Sfumatura neutra invertita".to_string())
            } else if !a.touches_outer_plate && (a.adj_chroma || a.adj_dark_neutral || a.bucket == 1) {
                // Only classify as EnclosedDetail if strictly enclosed inside a larger chromatic
                // or dark-neutral region's bbox (e.g. YouTube play triangle, Maps arrow).
                // Exposed wordmarks sitting adjacent to a logo (e.g. 3BMeteo "meteo", Star Rail,
                // ATM) invert cleanly to crisp dark charcoal.
                let strictly_enclosed = region_bboxes.iter().any(|&(plbl, pbucket, parea, pb, _)| {
                    let p_bbox_area = ((pb[2] - pb[0] + 1) * (pb[3] - pb[1] + 1)).max(1) as f32;
                    let p_fill = parea as f32 / p_bbox_area;
                    plbl != lbl
                        && (is_chromatic_bucket(pbucket) || pbucket == 2 || pbucket == 3)
                        && p_fill >= 0.45
                        && (parea > a.area.saturating_mul(2)
                            || (pbucket == 3 && (a.area as f32) >= (parea as f32 * 0.25)))
                        && pb[0] <= a.min_x + 2
                        && pb[1] <= a.min_y + 2
                        && pb[2] + 2 >= a.max_x
                        && pb[3] + 2 >= a.max_y
                });
                let is_gradient_blend_core = icon_chroma_ratio >= 0.85
                    && a.adj_chroma
                    && !a.touches_outer_plate
                    && (a.area as f32 / total_fg_px.max(1) as f32) < 0.06;
                if is_gradient_blend_core {
                    op = 0;
                    (RegionClass::EnclosedDetail, "Nucleo sfumato preservato".to_string())
                } else if a.bucket == 1 && (!strictly_enclosed || a.touches_inner_hole) && !is_micro_aa {
                    op = 1;
                    (RegionClass::GlyphNeutral, "Wordmark/neutro non racchiuso invertito".to_string())
                } else if var_l > 0.095 && icon_chroma_ratio > 0.15 && area_ratio > 0.06 {
                    if !is_micro_aa {
                        has_any_mascot = true;
                    }
                    (RegionClass::Mascot, "Dettaglio illustrativo preservato".to_string())
                } else {
                    (RegionClass::EnclosedDetail, "Dettaglio interno preservato".to_string())
                }
            } else if a.touches_outer_plate && a.bucket == 1 {
                // Glossy specular white highlight on a colorful glyph (HangUp, NetHome Plus, InstallerX)
                // stays luminous white instead of inverting to black. TikTok (icon_chroma_ratio < 0.45)
                // still inverts cleanly to crisp charcoal slate.
                if a.adj_chroma
                    && icon_chroma_ratio >= 0.45
                    && (a.area as f32 / total_fg_px.max(1) as f32) < 0.25
                {
                    op = 0;
                    (RegionClass::EnclosedDetail, "Riflesso lucido preservato".to_string())
                } else {
                    // Exposed white/light neutral glyph (ChatGPT, Threads, Epic Games, HP, Calendar '9',
                    // TikTok white note, PayPal 'P', Contatti, Traduttore, ATM, Star Rail text).
                    op = 1;
                    (
                        RegionClass::GlyphNeutral,
                        if a.adj_chroma {
                            "Neutro esposto con bordi cromatici".to_string()
                        } else {
                            "Neutro esposto invertito".to_string()
                        },
                    )
                }
            } else if a.touches_outer_plate && a.bucket == 2 && dist_plate > 0.08 {
                (RegionClass::GlyphNeutral, "Neutro scuro esposto".to_string())
            } else if !used_clean_glyph && dist_plate < 0.11 && var_l < 0.045 {
                (RegionClass::InnerPlate, "Piatto interno rimosso".to_string())
            } else if !is_micro_aa && a.area >= 80 && area_ratio >= 0.02 && (0.25..=0.68).contains(&ml) {
                // C5: On a clean pre-separated glyph, real holes are already transparent;
                // opaque mid-grey elements (Calcolatrice LCD, Gboard dividers, KFC banner) are
                // intentional UI/artwork unless they closely match the outer dark plate.
                let genuine_ambiguous = if light_surface_labels.contains(&lbl)
                    || !light_surface_labels.is_empty()
                    || a.adj_chroma
                {
                    false
                } else if used_clean_glyph {
                    dist_plate < 0.08 && area_ratio >= 0.06 && !a.adj_chroma
                } else {
                    true
                };
                if genuine_ambiguous {
                    uncertain = true;
                    confidence = 0.58;
                    (RegionClass::EnclosedDetail, "Interno neutro da verificare".to_string())
                } else {
                    (RegionClass::EnclosedDetail, "Dettaglio interno preservato".to_string())
                }
            } else {
                (RegionClass::EnclosedDetail, "Dettaglio neutro preservato".to_string())
            }
        } else {
            (RegionClass::Plate, "Piatto".to_string())
        };

        if uncertain && !is_micro_aa {
            has_any_uncertain = true;
        }
        class_by_label.insert(lbl, (sem_class, uncertain));
        recolor_op.insert(lbl, op);

        regions.push(RegionNode {
            id: lbl,
            area: a.area,
            bbox: [a.min_x, a.min_y, a.max_x, a.max_y],
            mean_oklch: [ml, mc, mh],
            hct_tone_approx: ok_l_to_tone_approx(ml),
            touches_outer_plate: a.touches_outer_plate,
            touches_canvas_edge: a.touches_canvas_edge,
            is_closed_hole: a.touches_inner_hole && !a.touches_outer_plate,
            internal_variance: var_l,
            neutral_ratio,
            adjacent_chromatic: a.adj_chroma,
            adjacent_dark_neutral: a.adj_dark_neutral,
            adjacent_light_neutral: a.adj_light_neutral,
            semantic_class: sem_class,
            uncertain,
            confidence,
            reason,
        });
    }

    // Consistency pass for multi-shape white exposed icons (e.g. Compositore):
    // if >= 2 non-mascot, non-badge exposed white regions exist and at least one is inverted,
    // invert all of them uniformly so there is no half-white / half-black split.
    let exposed_white_lbls: Vec<u32> = accs
        .iter()
        .filter(|(&lbl, a)| {
            a.bucket == 1
                && a.area >= 40
                && !mascot_white_labels.contains(&lbl)
                && !white_badges.contains(&lbl)
                && a.touches_outer_plate
        })
        .map(|(&lbl, _)| lbl)
        .collect();
    // Uniform multi-shape white consistency (e.g. Compositore, enjoy 'e'/'n'/'j'):
    // if >= 2 non-mascot exposed white shapes exist and at least one is inverted (`op == 1`),
    // invert ALL of them uniformly even if one touched a yellow/colored neighbor.
    if exposed_white_lbls.len() >= 2
        && exposed_white_lbls
            .iter()
            .any(|l| recolor_op.get(l).copied().unwrap_or(0) == 1)
    {
        for &lbl in &exposed_white_lbls {
            class_by_label.insert(lbl, (RegionClass::GlyphNeutral, false));
            recolor_op.insert(lbl, 1);
        }
    }

    // For pure achromatic inverted silhouettes (e.g. Seal), invert enclosed dark eyes/features
    // inside the white body to crisp light so they remain clearly visible on the dark slate body.
    if icon_chroma_ratio < 0.08 && !has_any_mascot {
        let inv_white_boxes: Vec<(u32, [u32; 4])> = accs
            .iter()
            .filter(|(&lbl, a)| {
                a.bucket == 1
                    && a.area >= 120
                    && recolor_op.get(&lbl).copied().unwrap_or(0) == 1
            })
            .map(|(&lbl, a)| (lbl, [a.min_x, a.min_y, a.max_x, a.max_y]))
            .collect();
        for (&lbl, a) in &accs {
            if a.bucket != 2 || a.touches_outer_plate || a.area < 4 {
                continue;
            }
            let b = [a.min_x, a.min_y, a.max_x, a.max_y];
            let inside_inv_white = inv_white_boxes.iter().any(|&(plbl, pb)| {
                plbl != lbl
                    && pb[0] <= b[0] + 2
                    && pb[1] <= b[1] + 2
                    && pb[2] + 2 >= b[2]
                    && pb[3] + 2 >= b[3]
            });
            if inside_inv_white {
                class_by_label.insert(lbl, (RegionClass::GlyphNeutral, false));
                recolor_op.insert(lbl, 5);
            }
        }
    }

    // Analyze dominant brand chromaticity from the segmented region graph (universal,
    // zero app-name exceptions!) to select among the 4 reference-derived archetypes:
    //   1) `brand_tinted_plate_white_glyph` (single-hue/gradient brand OR white mascot + brand accent)
    //   2) `brand_tinted_plate_gold` (saturated yellow/gold WITH dark/red internal features)
    //   3) `light_surface_keys` (keycap/map light grey surfaces + dark symbols)
    //   4) `white_plate_vivid` / `slate_neutral_grad` (multi-color or monochrome on clean white plate)
    let mut hue_hist = [0u32; 6];
    let mut hue_l_sum = [0.0f32; 6];
    let mut hue_c_sum = [0.0f32; 6];
    let mut hue_a_sum = [0.0f32; 6];
    let mut hue_b_sum = [0.0f32; 6];
    let mut total_h_px = 0u32;
    let mut has_dark_or_red_in_chroma = false;
    let mut chroma_l_weighted = 0.0f32;
    let mut chroma_l2_weighted = 0.0f32;
    let mut chroma_l_weight = 0.0f32;
    for (&lbl, a) in &accs {
        if !is_chromatic_bucket(a.bucket) || a.area < 8 {
            continue;
        }
        let n = a.area as f32;
        let (ml, ma, mb, var_l, _) = region_stats[&lbl];
        let (_, mc, mh) = oklab_to_oklch(ml, ma, mb);
        chroma_l_weighted += ml * n;
        chroma_l2_weighted += (ml * ml + var_l * var_l) * n;
        chroma_l_weight += n;
        if mc > 0.08 {
            let s = ((mh / 60.0).floor() as usize) % 6;
            hue_hist[s] += a.area;
            hue_l_sum[s] += ml * n;
            hue_c_sum[s] += mc * n;
            hue_a_sum[s] += ma * n;
            hue_b_sum[s] += mb * n;
            total_h_px += a.area;
        }
        // Check for substantial vivid red text enclosed inside a yellow region (MyFRITZ!).
        // Brown-orange eyes (Brawl Stars) and soft filaments (Note di Keep) do NOT trigger gold plate.
        if (55.0..=112.0).contains(&mh) && mc >= 0.12 {
            let pb = [a.min_x, a.min_y, a.max_x, a.max_y];
            let mut red_feat_area = 0u32;
            for &(clbl, cbucket, carea, cb, _) in &region_bboxes {
                if clbl == lbl || cbucket != 4 || carea < 24 {
                    continue;
                }
                if cb[0] + 4 >= pb[0] && cb[1] + 4 >= pb[1] && cb[2] <= pb[2] + 4 && cb[3] <= pb[3] + 4 {
                    if let Some(&(cml, cma, cmb, _, _)) = region_stats.get(&clbl) {
                        let (_, cmc, cmh) = oklab_to_oklch(cml, cma, cmb);
                        if (cmh < 35.0 || cmh > 340.0) && cmc >= 0.16 {
                            red_feat_area += carea;
                        }
                    }
                }
            }
            if red_feat_area as f32 >= total_fg_px as f32 * 0.10 {
                has_dark_or_red_in_chroma = true;
            }
        }
    }
    let chroma_l_std = if chroma_l_weight > 0.0 {
        let mu = chroma_l_weighted / chroma_l_weight;
        (chroma_l2_weighted / chroma_l_weight - mu * mu).max(0.0).sqrt()
    } else {
        0.0
    };
    let trapped_holes_area: u32 = trapped_holes
        .iter()
        .filter_map(|l| accs.get(l).map(|a| a.area))
        .sum();
    let enclosed_white_area: u32 = accs
        .values()
        .filter(|a| a.bucket == 1 && !a.touches_outer_plate && a.area >= 12)
        .map(|a| a.area)
        .sum();
    let transparent_hole_area: u32 = is_plate
        .iter()
        .zip(outer_plate_mask.iter())
        .filter(|&(&ip, &op)| ip && !op)
        .count() as u32;
    let real_cutout_ratio =
        (trapped_holes_area + enclosed_white_area + transparent_hole_area) as f32
            / total_fg_px.max(1) as f32;
    let mascot_white_area: u32 = mascot_white_labels
        .iter()
        .filter_map(|l| accs.get(l).map(|a| a.area))
        .sum();
    let mut top_s = 0usize;
    let mut top_cnt = 0u32;
    for s in 0..6 {
        if hue_hist[s] > top_cnt {
            top_cnt = hue_hist[s];
            top_s = s;
        }
    }
    let adj_prev = (top_s + 5) % 6;
    let adj_next = (top_s + 1) % 6;
    let adj_cnt = hue_hist[top_s] + hue_hist[adj_prev].max(hue_hist[adj_next]);
    let hue_concentration = if total_h_px > 0 {
        adj_cnt as f32 / total_h_px as f32
    } else {
        0.0
    };
    let dom_brand = if top_cnt > 0 {
        let tf = top_cnt as f32;
        let dl = hue_l_sum[top_s] / tf;
        let dc = hue_c_sum[top_s] / tf;
        let da = hue_a_sum[top_s] / tf;
        let db = hue_b_sum[top_s] / tf;
        let (_, _, dh) = oklab_to_oklch(dl, da, db);
        Some((dl, dc, dh))
    } else {
        None
    };

    let mut brand_plate_cfg: Option<(f32, f32, f32, bool)> = None; // (L, C, H, is_gold_plate)
    if !has_light_surface && white_badges.is_empty() {
        if let Some((dl, dc, dh)) = dom_brand {
            let is_yellow_gold_dom = (55.0..=112.0).contains(&dh);
            let is_yellow_dom = (72.0..=112.0).contains(&dh);
            if is_yellow_gold_dom && dc >= 0.12 && hue_concentration >= 0.75 && has_dark_or_red_in_chroma {
                // Andrea 2026-12-28: ZERO solid colored plates on non-full-image light icons.
                brand_plate_cfg = None;
            } else if !is_yellow_dom && dc >= 0.10 {
                // White mascot with substantial face area and dominant brand accent (Reddit, KFC, Brave).
                // Tiny white rings/dots inside a colored radar (Find Hub) do NOT trigger brand_plate_mascot.
                let mascot_brand = (has_any_mascot || !mascot_white_labels.is_empty())
                    && icon_chroma_ratio >= 0.02
                    && mascot_white_area as f32 >= total_fg_px as f32 * 0.14;
                // Single-hue or smooth adjacent-gradient brand glyph (Facebook, Instagram, Disney+,
                // Discord, Canva, Deliveroo, Claude, Etsy, Alexa, Adobe Scan, APKMirror, etc.).
                // Exclude 3D-shaded/multi-tone chromatic objects (Obsidian, PayPal) and mixed
                // red+black/white icons (N-Studio, Registratore, TikTok, Calendar, Compositore).
                // Reference-style brand/gradient plate is the DEFAULT for single-hue & smooth-gradient
                // chromatic icons (Instagram, Canva, YouTube, Dott, Temu, Facebook, Discord, etc.).
                // Fall back to white plate (`plate_only_oklch`) only for concrete visual reasons:
                //   - multicolor icons (`hue_concentration < 0.72`),
                //   - 3D-shaded/multi-tone solid shapes without cutout (Obsidian, PayPal, Keep, Brawl),
                //   - substantial neutral strokes (`neutral_stroke_ratio >= 0.12`, e.g. N-Studio, Registratore),
                //   - opposing chromatic accent (`has_opposing_chroma && icon_chroma_ratio < 0.90`).
                let neutral_stroke_px: u32 = accs
                    .values()
                    .filter(|a| {
                        let is_glossy_hi = a.bucket == 1
                            && a.adj_chroma
                            && (a.area as f32 / total_fg_px.max(1) as f32) < 0.25;
                        !is_glossy_hi
                            && (a.bucket == 2 || (a.bucket == 1 && a.touches_outer_plate))
                            && a.area >= 12
                    })
                    .map(|a| a.area)
                    .sum();
                let neutral_stroke_ratio = neutral_stroke_px as f32 / total_fg_px.max(1) as f32;
                let opp_s = (top_s + 3) % 6;
                let has_strong_opposite =
                    (hue_hist[opp_s] as f32) >= (total_h_px as f32 * 0.03);
                let has_opposing_chroma = (0..6).any(|s| {
                    if s == top_s || s == adj_prev || s == adj_next {
                        return false;
                    }
                    if (hue_hist[s] as f32) < (total_h_px as f32 * 0.05) {
                        return false;
                    }
                    // Smooth continuous gradient arc (e.g. violet->magenta->red->orange) is NOT opposing
                    // when it chains via a strong adjacent neighbor (>=12%) and the 180-deg sector is <3%.
                    let s_prev = (s + 5) % 6;
                    let s_next = (s + 1) % 6;
                    let chains_via_strong_adj = ((s_prev == adj_prev || s_prev == adj_next)
                        && (hue_hist[s_prev] as f32) >= (total_h_px as f32 * 0.12))
                        || ((s_next == adj_prev || s_next == adj_next)
                            && (hue_hist[s_next] as f32) >= (total_h_px as f32 * 0.12));
                    !chains_via_strong_adj || has_strong_opposite
                });
                let mut cutout_features: Vec<(u32, f32, f32)> = Vec::new();
                let enclosed_white_cutout_cnt = region_bboxes
                    .iter()
                    .filter(|&&(clbl, cbucket, carea, cb, c_outer)| {
                        let ok = cbucket == 1
                            && carea >= 24
                            && !c_outer
                            && region_bboxes.iter().any(|&(plbl, pbucket, parea, pb, _)| {
                                plbl != clbl
                                    && is_chromatic_bucket(pbucket)
                                    && parea > carea * 3
                                    && cb[0] + 1 >= pb[0]
                                    && cb[1] + 1 >= pb[1]
                                    && cb[2] <= pb[2] + 1
                                    && cb[3] <= pb[3] + 1
                            });
                        if ok {
                            cutout_features.push((
                                carea,
                                (cb[0] + cb[2]) as f32 * 0.5,
                                (cb[1] + cb[3]) as f32 * 0.5,
                            ));
                        }
                        ok
                    })
                    .count();
                let trapped_hole_cutout_cnt = region_bboxes
                    .iter()
                    .filter(|&&(clbl, _, carea, cb, _)| {
                        let ok = carea >= 24 && trapped_holes.contains(&clbl);
                        if ok {
                            cutout_features.push((
                                carea,
                                (cb[0] + cb[2]) as f32 * 0.5,
                                (cb[1] + cb[3]) as f32 * 0.5,
                            ));
                        }
                        ok
                    })
                    .count();
                let mut transparent_hole_comp_cnt = 0usize;
                if transparent_hole_area >= 12 {
                    let mut th_vis = vec![false; (w * h) as usize];
                    let mut th_stack: Vec<(u32, u32)> = Vec::new();
                    for sy in 0..h {
                        for sx in 0..w {
                            let sidx = (sy * w + sx) as usize;
                            if th_vis[sidx] || !(is_plate[sidx] && !outer_plate_mask[sidx]) {
                                continue;
                            }
                            th_vis[sidx] = true;
                            th_stack.clear();
                            th_stack.push((sx, sy));
                            let mut comp_area = 0u32;
                            let mut sx_sum = 0u64;
                            let mut sy_sum = 0u64;
                            while let Some((cx, cy)) = th_stack.pop() {
                                comp_area += 1;
                                sx_sum += cx as u64;
                                sy_sum += cy as u64;
                                for (nx, ny) in [
                                    (cx.wrapping_sub(1), cy),
                                    (cx + 1, cy),
                                    (cx, cy.wrapping_sub(1)),
                                    (cx, cy + 1),
                                ] {
                                    if nx < w && ny < h {
                                        let nidx = (ny * w + nx) as usize;
                                        if !th_vis[nidx] && is_plate[nidx] && !outer_plate_mask[nidx] {
                                            th_vis[nidx] = true;
                                            th_stack.push((nx, ny));
                                        }
                                    }
                                }
                            }
                            if comp_area >= 12 {
                                transparent_hole_comp_cnt += 1;
                                cutout_features.push((
                                    comp_area,
                                    sx_sum as f32 / comp_area as f32,
                                    sy_sum as f32 / comp_area as f32,
                                ));
                            }
                        }
                    }
                }
                let total_cutout_cnt =
                    enclosed_white_cutout_cnt + trapped_hole_cutout_cnt + transparent_hole_comp_cnt;
                let has_central_transparent_cutout = transparent_hole_area >= 24
                    && real_cutout_ratio >= 0.02
                    && real_cutout_ratio <= 0.18
                    && total_cutout_cnt == 1;
                let subj_w = (s_max_x.saturating_sub(s_min_x) + 1).max(1) as f32;
                let subj_h = (s_max_y.saturating_sub(s_min_y) + 1).max(1) as f32;
                let is_bilateral_eye_pair = cutout_features.len() == 2 && {
                    let (a0, x0, y0) = cutout_features[0];
                    let (a1, x1, y1) = cutout_features[1];
                    (y0 - y1).abs() <= subj_h * 0.10
                        && (x0 - x1).abs() >= subj_w * 0.14
                        && (a0.max(a1) as f32 / a0.min(a1).max(1) as f32) <= 1.45
                };
                let has_white_cutout_in_container = subject_fill_ratio >= 0.62
                    && hue_concentration >= 0.94
                    && chroma_l_std < 0.09
                    && real_cutout_ratio <= 0.18
                    && (has_central_transparent_cutout
                        || total_cutout_cnt == 1
                        || ((2..=3).contains(&total_cutout_cnt) && !is_bilateral_eye_pair));
                let has_internal_cut = real_cutout_ratio >= 0.012;
                let _single_hue_brand = !has_any_mascot
                    && icon_chroma_ratio >= 0.70
                    && hue_concentration >= 0.76
                    && total_fg_px >= 200
                    && (subject_fill_ratio < 0.72 || has_internal_cut)
                    && (chroma_l_std < 0.095 || subject_fill_ratio < 0.44)
                    && !has_opposing_chroma
                    && !has_white_cutout_in_container
                    && neutral_stroke_ratio < if hue_concentration >= 0.85 { 0.16 } else { 0.12 };
                // Default light mode adapts onto luminous white plates with legible colored/dark glyphs;
                // solid brand plates are reserved for white mascots (Reddit/KFC).
                if mascot_brand {
                    let mut pl = if (170.0..=215.0).contains(&dh) {
                        dl.clamp(0.46, 0.58)
                    } else if (115.0..=170.0).contains(&dh) {
                        dl.clamp(0.50, 0.64)
                    } else if is_thin_glyph {
                        dl.clamp(0.46, 0.62)
                    } else {
                        dl.clamp(0.50, 0.72)
                    };
                    let pc = (dc * 1.10).clamp(0.14, 0.26);
                    let mut prgb = oklch_to_rgb_gamut_safe(pl, pc, dh);
                    let mut plum = rel_lum_u8(prgb[0], prgb[1], prgb[2]);
                    // Deepen overly bright pastel brand plates (e.g. HangUp sky blue) so white glyphs stay legible.
                    while contrast_ratio(1.0, plum) < 2.45 && pl > 0.46 {
                        pl = (pl - 0.02).max(0.46);
                        prgb = oklch_to_rgb_gamut_safe(pl, pc, dh);
                        plum = rel_lum_u8(prgb[0], prgb[1], prgb[2]);
                    }
                    if contrast_ratio(1.0, plum) >= 1.85 {
                        brand_plate_cfg = None;
                    }
                }
            }
        }
    }

    // Reference-style single-hue brand icon with a white badge/speech bubble (e.g. Traduttore,
    // NOT multicolor Copilot where hue_concentration < 0.65): synthesize luminous brand gradient plate.
    let mut is_brand_badge_plate = false;
    if brand_plate_cfg.is_none()
        && !has_light_surface
        && !white_badges.is_empty()
        && hue_concentration >= 0.85
        && (0.25..0.75).contains(&icon_chroma_ratio)
    {
        if let Some((dl, dc, dh)) = dom_brand {
            if !(72.0..=112.0).contains(&dh) && dc >= 0.10 {
                let mut pl = dl.clamp(0.46, 0.64);
                let pc = (dc * 1.10).clamp(0.14, 0.26);
                let mut prgb = oklch_to_rgb_gamut_safe(pl, pc, dh);
                let mut plum = rel_lum_u8(prgb[0], prgb[1], prgb[2]);
                while contrast_ratio(1.0, plum) < 2.60 && pl > 0.46 {
                    pl = (pl - 0.02).max(0.46);
                    prgb = oklch_to_rgb_gamut_safe(pl, pc, dh);
                    plum = rel_lum_u8(prgb[0], prgb[1], prgb[2]);
                }
                brand_plate_cfg = None;
                is_brand_badge_plate = false;
            }
        }
    }

    let is_brand_white_glyph = brand_plate_cfg
        .map(|(_, _, _, is_gold)| {
            !is_gold && !is_brand_badge_plate && !has_any_mascot && mascot_white_labels.is_empty()
        })
        .unwrap_or(false);
    let is_brand_mascot_plate = brand_plate_cfg
        .map(|(_, _, _, is_gold)| !is_gold && (has_any_mascot || !mascot_white_labels.is_empty()))
        .unwrap_or(false);
    let is_brand_gold_plate = brand_plate_cfg
        .map(|(_, _, _, is_gold)| is_gold)
        .unwrap_or(false);

    let edges_touched = {
        let mut l_edge = false;
        let mut r_edge = false;
        let mut t_edge = false;
        let mut b_edge = false;
        for y in 0..h {
            for x in 0..w {
                if fg.get_pixel(x, y)[3] >= 120 {
                    if x <= 2 { l_edge = true; }
                    if x + 3 >= w { r_edge = true; }
                    if y <= 2 { t_edge = true; }
                    if y + 3 >= h { b_edge = true; }
                }
            }
        }
        (l_edge as u8) + (r_edge as u8) + (t_edge as u8) + (b_edge as u8)
    };
    let has_inv_n_early = recolor_op.values().any(|&op| op == 1);
    let is_edge_to_edge_light_grid = !has_light_surface
        && !has_dark_lens_core
        && !has_any_mascot
        && brand_plate_cfg.is_none()
        && edges_touched >= 3
        && has_inv_n_early
        && icon_chroma_ratio < 0.45;

    let chosen_candidate = if has_light_surface || is_edge_to_edge_light_grid {
        "light_surface_keys"
    } else if is_brand_gold_plate {
        "brand_tinted_plate_gold"
    } else if is_brand_mascot_plate {
        "brand_plate_mascot"
    } else if is_brand_badge_plate {
        "brand_badge_plate"
    } else if is_brand_white_glyph {
        "brand_tinted_plate_white_glyph"
    } else if has_any_mascot || !mascot_white_labels.is_empty() || !white_badges.is_empty() {
        "mascot_outline_aa"
    } else if exposed_white_lbls.is_empty() && icon_chroma_ratio >= 0.40 {
        "plate_only_oklch"
    } else {
        "slate_neutral_grad"
    };

    // Lift ALL neutral mid-grey background surfaces and shaded whites on a white-mascot brand plate
    // (e.g. KFC bucket base & bottom banner) to pure crisp white.
    let mut mascot_brand_grey_lift: HashSet<u32> = HashSet::new();
    if is_brand_mascot_plate {
        for (&lbl, a) in &accs {
            let ml = region_stats.get(&lbl).map(|s| s.0).unwrap_or(1.0);
            if !mascot_white_labels.contains(&lbl)
                && ((a.bucket == 3 && a.area >= 4) || (a.bucket == 1 && ml < 0.90))
            {
                mascot_brand_grey_lift.insert(lbl);
            }
        }
    }

    // Reference-style Contatti: large neutral grey/dark circle with transparent person cutout
    // (`touches_inner_hole` OR >=40 interior hole pixels OR enclosed white silhouette >=40px)
    // alongside colored side tabs (`icon_chroma_ratio >= 0.12`) -> soft silver-grey circle (op = 6)!
    let mut contatti_silver_labels: HashSet<u32> = HashSet::new();
    if !has_light_surface && icon_chroma_ratio >= 0.12 {
        for (&lbl, a) in &accs {
            if !(a.bucket == 2 || a.bucket == 3) {
                continue;
            }
            if (a.area as f32 / total_canvas) < 0.12 {
                continue;
            }
            let has_enclosed_white_sil = region_bboxes.iter().any(|&(clbl, cbucket, carea, cb, c_outer)| {
                clbl != lbl
                    && cbucket == 1
                    && carea >= 40
                    && !c_outer
                    && cb[0] + 2 >= a.min_x
                    && cb[1] + 2 >= a.min_y
                    && cb[2] <= a.max_x + 2
                    && cb[3] <= a.max_y + 2
            });
            let mut inner_hole_px = 0u32;
            if !a.touches_inner_hole && !has_enclosed_white_sil {
                'hole_scan: for y in a.min_y..=a.max_y.min(h.saturating_sub(1)) {
                    for x in a.min_x..=a.max_x.min(w.saturating_sub(1)) {
                        let idx = (y * w + x) as usize;
                        if is_plate[idx] && !outer_plate_mask[idx] {
                            inner_hole_px += 1;
                            if inner_hole_px >= 40 {
                                break 'hole_scan;
                            }
                        }
                    }
                }
            }
            if a.touches_inner_hole || inner_hole_px >= 40 || has_enclosed_white_sil {
                contatti_silver_labels.insert(lbl);
                recolor_op.insert(lbl, 6);
            }
        }
        // Propagate silver-grey op=6 to any thin neutral AA rim overlapping the silver circle.
        if !contatti_silver_labels.is_empty() {
            let base_boxes: Vec<[u32; 4]> = contatti_silver_labels
                .iter()
                .filter_map(|l| accs.get(l).map(|a| [a.min_x, a.min_y, a.max_x, a.max_y]))
                .collect();
            for (&lbl, a) in &accs {
                if contatti_silver_labels.contains(&lbl)
                    || !(a.bucket == 2 || a.bucket == 3)
                    || (a.area as f32 / total_canvas) >= 0.08
                {
                    continue;
                }
                let overlaps = base_boxes.iter().any(|b| {
                    a.max_x + 3 >= b[0]
                        && a.min_x <= b[2] + 3
                        && a.max_y + 3 >= b[1]
                        && a.min_y <= b[3] + 3
                });
                if overlaps {
                    contatti_silver_labels.insert(lbl);
                    recolor_op.insert(lbl, 6);
                }
            }
        }
    }

    // Detect tiny facial holes inside pure achromatic white mascots (Seal eyes/nose).
    let mut mascot_facial_holes: HashSet<u32> = HashSet::new();
    if icon_chroma_ratio < 0.03 && !mascot_white_labels.is_empty() {
        for &(plbl, _, parea, pb, _) in &region_bboxes {
            if !mascot_white_labels.contains(&plbl) {
                continue;
            }
            for &(clbl, _, carea, cb, _) in &region_bboxes {
                if !trapped_holes.contains(&clbl) {
                    continue;
                }
                let inside = cb[0] + 2 >= pb[0]
                    && cb[1] + 2 >= pb[1]
                    && cb[2] <= pb[2] + 2
                    && cb[3] <= pb[3] + 2;
                let pw = (pb[2] - pb[0] + 1).max(1) as f32;
                let c_ratio = carea as f32 / parea.max(1) as f32;
                let cw = (cb[2] - cb[0] + 1) as f32;
                let ch = (cb[3] - cb[1] + 1).max(1) as f32;
                let child_aspect = (cw / ch).max(ch / cw);
                if inside && ((c_ratio < 0.04 && child_aspect <= 2.6) || (c_ratio < 0.03 && cw <= pw * 0.28)) {
                    mascot_facial_holes.insert(clbl);
                }
            }
        }
    }

    // Stage 4: Pure opaque luminous white plate (#FCFCFE, zero dark-backdrop bleed!)
    // OR reference-style soft light grey gutter plate (Gboard/Maps/hardware tools)
    // OR vibrant reference-style brand-tinted/gradient plate.
    let mut mid_grey_px = 0u32;
    let mut dark_neutral_px = 0u32;
    for a in accs.values() {
        if a.bucket == 3 {
            mid_grey_px += a.area;
        } else if a.bucket == 2 {
            dark_neutral_px += a.area;
        }
    }
    let mid_grey_ratio = mid_grey_px as f32 / total_fg_px.max(1) as f32;
    let dark_neutral_ratio = dark_neutral_px as f32 / total_fg_px.max(1) as f32;
    let is_metallic_or_tool_surface = !has_light_surface
        && !is_edge_to_edge_light_grid
        && !has_any_mascot
        && brand_plate_cfg.is_none()
        && (has_dark_lens_core
            || !contatti_silver_labels.is_empty()
            || (mid_grey_ratio >= 0.35
                && dark_neutral_ratio >= 0.08
                && icon_chroma_ratio >= 0.05
                && icon_chroma_ratio < 0.45));
    let chosen_candidate = if is_metallic_or_tool_surface {
        "light_surface_keys"
    } else {
        chosen_candidate
    };
    let light_plate_rgb = if has_dark_lens_core {
        [220u8, 224, 229] // metallic silver-pearl housing behind optical lens (Fotocamera)
    } else if (has_light_surface || is_edge_to_edge_light_grid) && icon_chroma_ratio < 0.12 {
        [214u8, 218, 224] // crisp neutral light grey keyboard gutter matching reference pack
    } else if has_light_surface {
        [246u8, 247, 249] // clean bright map base
    } else if is_metallic_or_tool_surface {
        [240u8, 242, 245] // soft pearl grey for hardware/tool icons (Contatti, Calcolatrice, Maps)
    } else if is_edge_to_edge_light_grid && contatti_silver_labels.is_empty() {
        [238u8, 240, 243] // subtle neutral light grey for edge-to-edge grids
    } else {
        [242u8, 244, 248]
    };
    let _light_plate_lum = rel_lum_u8(light_plate_rgb[0], light_plate_rgb[1], light_plate_rgb[2]);
    let qa_plate_rgb = if let Some((pl, pc, ph, _)) = brand_plate_cfg {
        oklch_to_rgb_gamut_safe(pl, pc, ph)
    } else {
        light_plate_rgb
    };
    let qa_plate_lum = rel_lum_u8(qa_plate_rgb[0], qa_plate_rgb[1], qa_plate_rgb[2]);

    let mut out_fg = RgbaImage::new(w, h);
    let mut overlay = RgbaImage::new(w, h);
    let mut darkened_px = 0u32;
    let mut inverted_px = 0u32;
    let mut removed_hole_px = 0u32;
    let mut preserved_detail_px = 0u32;
    let mut mascot_outline_px = 0u32;

    let has_inverted_neutral = recolor_op.values().any(|&op| op == 1);
    let silver_bboxes_stage4: Vec<[u32; 4]> = contatti_silver_labels
        .iter()
        .filter_map(|l| accs.get(l).map(|a| [a.min_x, a.min_y, a.max_x, a.max_y]))
        .collect();
    for y in 0..h {
        for x in 0..w {
            let lbl = labels.get_pixel(x, y)[0];
            let p = *fg.get_pixel(x, y);
            if lbl == 0 || p[3] < 24 {
                if seal_transparent_facial_mask[(y * w + x) as usize] {
                    preserved_detail_px += 1;
                    out_fg.put_pixel(x, y, Rgba([38, 38, 42, 255]));
                    overlay.put_pixel(x, y, Rgba([245, 210, 60, 235]));
                } else {
                    out_fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                    overlay.put_pixel(x, y, Rgba([26, 26, 30, 255]));
                }
                continue;
            }
            let (cls, unc) = class_by_label
                .get(&lbl)
                .copied()
                .unwrap_or((RegionClass::Plate, false));
            let op = recolor_op.get(&lbl).copied().unwrap_or(0);
            let ov = if unc {
                [235, 55, 65] // red highlight for uncertain regions
            } else {
                cls.overlay_rgb()
            };
            overlay.put_pixel(x, y, Rgba([ov[0], ov[1], ov[2], 235]));

            match cls {
                RegionClass::TrappedHole if mascot_facial_holes.contains(&lbl) => {
                    // Keep tiny facial holes inside white achromatic mascots (Seal eyes/nose) crisp dark.
                    preserved_detail_px += 1;
                    out_fg.put_pixel(x, y, Rgba([38, 38, 42, p[3]]));
                }
                RegionClass::Plate | RegionClass::TrappedHole | RegionClass::InnerPlate => {
                    removed_hole_px += 1;
                    out_fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                }
                RegionClass::GlyphNeutral => {
                    let (l, aa, bb) = rgb_to_oklab(
                        p[0] as f32 / 255.0,
                        p[1] as f32 / 255.0,
                        p[2] as f32 / 255.0,
                    );
                    let (_, _c, _h_deg) = oklab_to_oklch(l, aa, bb);
                    if mascot_brand_grey_lift.contains(&lbl) {
                        // Pure crisp white for KFC bucket base & bottom banner on red brand plate.
                        preserved_detail_px += 1;
                        out_fg.put_pixel(x, y, Rgba([252, 252, 254, p[3]]));
                    } else if is_brand_white_glyph {
                        // Reference-style brand tile: turn ALL non-hole neutral shadow/outline specks
                        // cleanly white (zero black residue on Instant Gaming / HangUp!).
                        inverted_px += 1;
                        out_fg.put_pixel(x, y, Rgba([252, 252, 254, p[3]]));
                    } else if is_brand_gold_plate
                        && accs
                            .get(&lbl)
                            .map(|a| (a.bucket == 2 || a.bucket == 3) && a.area < 16)
                            .unwrap_or(false)
                    {
                        // Strip thin dark border specks on gold plate (MyFRITZ!).
                        removed_hole_px += 1;
                        out_fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                    } else if op == 5 {
                        // Crisp light eye/feature inside inverted dark slate achromatic silhouette.
                        inverted_px += 1;
                        out_fg.put_pixel(x, y, Rgba([230, 230, 234, p[3]]));
                    } else if !contatti_silver_labels.is_empty()
                        && !contatti_silver_labels.contains(&lbl)
                        && accs
                            .get(&lbl)
                            .map(|a| {
                                (a.bucket == 2 || a.bucket == 3)
                                    && a.area < 260
                                    && (a.max_x - a.min_x + 1) <= 6
                                    && (a.max_y - a.min_y + 1) >= 16
                            })
                            .unwrap_or(false)
                        && !silver_bboxes_stage4.iter().any(|b| {
                            x + 2 >= b[0] && x <= b[2] + 2 && y + 2 >= b[1] && y <= b[3] + 2
                        })
                    {
                        // Strip thin vertical grey cutout seam next to colored side tabs (Contatti).
                        removed_hole_px += 1;
                        out_fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                    } else if op == 6
                        || (!silver_bboxes_stage4.is_empty()
                            && l < 0.55
                            && silver_bboxes_stage4.iter().any(|b| {
                                x + 2 >= b[0] && x <= b[2] + 2 && y + 2 >= b[1] && y <= b[3] + 2
                            }))
                    {
                        // Soft slate-silver circle behind white person: deepened to L=0.52..0.56
                        // so 48px contrast stays clearly readable on pearl plates.
                        let silver_l = (0.52 + l * 0.04).clamp(0.52, 0.56);
                        let new_rgb = oklch_to_rgb_gamut_safe(silver_l, 0.0f32, 0.0);
                        inverted_px += 1;
                        out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                    } else if has_dark_lens_core && l >= 0.14 {
                        // Preserve metallic housing graduation around optical lens (Fotocamera).
                        preserved_detail_px += 1;
                        out_fg.put_pixel(x, y, p);
                    } else if is_brand_badge_plate && l < 0.60 {
                        // Crisp dark charcoal text inside white speech bubble (Traduttore 'A').
                        inverted_px += 1;
                        out_fg.put_pixel(x, y, Rgba([30, 32, 36, p[3]]));
                    } else if has_light_surface || (is_edge_to_edge_light_grid && icon_chroma_ratio < 0.12) {
                        let is_key_letter = (letters_in_light_surface.contains(&lbl) && l >= 0.84)
                            || (icon_chroma_ratio < 0.12 && l >= 0.89);
                        if is_key_letter {
                            // Bold charcoal letters inside Gboard/Gboard Patches keys
                            let inv_l = (0.14 + (1.0 - l) * 0.06).clamp(0.14, 0.20);
                            let new_rgb = oklch_to_rgb_gamut_safe(inv_l, 0.0f32, 0.0);
                            inverted_px += 1;
                            out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                        } else {
                            // ALL other neutral pixels (incl. silver keycap tops L=0.72..0.85 and grey bottoms)
                            // map smoothly to bright off-white keys (Gboard) or clean light-grey map (Maps).
                            let light_l = if icon_chroma_ratio < 0.12 {
                                (0.94 + l * 0.04).clamp(0.94, 0.98)
                            } else {
                                (0.91 + l * 0.06).clamp(0.91, 0.97)
                            };
                            let new_rgb = oklch_to_rgb_gamut_safe(light_l, 0.0f32, 0.0);
                            inverted_px += 1;
                            out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                        }
                    } else if !has_any_mascot
                        && has_inverted_neutral
                        && icon_chroma_ratio < 0.35
                    {
                        // Single continuous monotone curve; pin semi-transparent AA fringe to uniform
                        // charcoal so Calendar '9' edges stay smooth without sub-pixel noise.
                        let new_rgb = if icon_chroma_ratio < 0.05 {
                            if p[3] < 240 && l >= 0.75 {
                                [34u8, 34, 38]
                            } else {
                                let inv_l = (0.14 + (1.0 - l) * 0.72).clamp(0.14, 0.64);
                                oklch_to_rgb_gamut_safe(inv_l, 0.0f32, 0.0)
                            }
                        } else if p[3] < 240 {
                            [34u8, 34, 38]
                        } else {
                            let inv_l = (0.15 + (1.0 - l) * 0.12).clamp(0.15, 0.27);
                            oklch_to_rgb_gamut_safe(inv_l, 0.0f32, 0.0)
                        };
                        inverted_px += 1;
                        out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                    } else if op == 1
                        && !has_any_mascot
                        && icon_chroma_ratio >= 0.40
                        && hue_concentration >= 0.85
                        && accs.get(&lbl).map(|a| a.adj_chroma).unwrap_or(false)
                        && dom_brand
                            .map(|(_, dc, dh)| dc >= 0.12 && !(55.0..=115.0).contains(&dh))
                            .unwrap_or(false)
                    {
                        // Harmonized deep brand shade for exposed white touching vivid single-hue color
                        // (e.g. PayPal back 'P' turns royal navy blue instead of dead flat black!).
                        let (_, dc, dh) = dom_brand.unwrap();
                        let inv_l = (0.28 + (1.0 - l) * 0.10).clamp(0.28, 0.38);
                        let inv_c = (dc * 0.95).clamp(0.11, 0.17);
                        let inv_h = (dh + 18.0) % 360.0;
                        let new_rgb = oklch_to_rgb_gamut_safe(inv_l, inv_c, inv_h);
                        inverted_px += 1;
                        out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                    } else if op == 1 || l >= 0.56 {
                        // Bold deep charcoal for pure monochrome (FMC Companion, HP, ChatGPT, Epic Games),
                        // refined slate for mixed icons.
                        let inv_l = if icon_chroma_ratio < 0.05 {
                            (0.16 + (1.0 - l) * 0.14).clamp(0.16, 0.30)
                        } else {
                            (0.22 + (1.0 - l) * 0.18).clamp(0.22, 0.40)
                        };
                        let new_rgb = oklch_to_rgb_gamut_safe(inv_l, 0.0f32, 0.0);
                        inverted_px += 1;
                        out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                    } else if l < 0.16 && !used_clean_glyph {
                        // Gentle pure-neutral slate-lift on crushed black bodies (Seal, Meteo, Nothing X, HP)
                        // so internal shading/eyes never collapse into a flat black blob.
                        let lifted_l = (0.18 + l * 0.45).clamp(0.18, 0.26);
                        let new_rgb = oklch_to_rgb_gamut_safe(lifted_l, 0.0, 0.0);
                        out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                    } else {
                        out_fg.put_pixel(x, y, p);
                    }
                }
                RegionClass::GlyphColor => {
                    if is_brand_white_glyph {
                        // Reference-style inverted light tile: crisp white glyph on brand-tinted plate.
                        inverted_px += 1;
                        out_fg.put_pixel(x, y, Rgba([252, 252, 254, p[3]]));
                        continue;
                    }
                    if is_brand_mascot_plate || is_brand_badge_plate {
                        // Keep mascot brand accents (Reddit orange eyes, KFC red bands) crisp on brand plate.
                        out_fg.put_pixel(x, y, p);
                        continue;
                    }
                    if is_brand_badge_plate {
                        // Deepen Traduttore's chromatic bubble slightly so it pops cleanly on the sky-blue plate.
                        let (l, aa, bb) = rgb_to_oklab(
                            p[0] as f32 / 255.0,
                            p[1] as f32 / 255.0,
                            p[2] as f32 / 255.0,
                        );
                        let (_, c, h_deg) = oklab_to_oklch(l, aa, bb);
                        let deep = oklch_to_rgb_gamut_safe((l - 0.16).clamp(0.28, 0.52), (c * 1.15).min(0.32), h_deg);
                        out_fg.put_pixel(x, y, Rgba([deep[0], deep[1], deep[2], p[3]]));
                        continue;
                    }
                    if is_brand_badge_plate {
                        // Deepen second colored bubble so white glyph (e.g. Traduttore '文') pops sharply on brand gradient plate.
                        let (l, aa, bb) = rgb_to_oklab(
                            p[0] as f32 / 255.0,
                            p[1] as f32 / 255.0,
                            p[2] as f32 / 255.0,
                        );
                        let (_, c, h_deg) = oklab_to_oklch(l, aa, bb);
                        let deep = oklch_to_rgb_gamut_safe((l * 0.42).clamp(0.22, 0.34), (c * 1.10).min(0.24), h_deg);
                        out_fg.put_pixel(x, y, Rgba([deep[0], deep[1], deep[2], p[3]]));
                        continue;
                    }
                    if has_dark_lens_core {
                        // Preserve specular chromatic reflections inside optical lens with gentle saturation lift.
                        let (l, aa, bb) = rgb_to_oklab(
                            p[0] as f32 / 255.0,
                            p[1] as f32 / 255.0,
                            p[2] as f32 / 255.0,
                        );
                        let (_, c, h_deg) = oklab_to_oklch(l, aa, bb);
                        let boost_rgb = oklch_to_rgb_gamut_safe(l, (c * 1.20).min(0.34), h_deg);
                        out_fg.put_pixel(x, y, Rgba([boost_rgb[0], boost_rgb[1], boost_rgb[2], p[3]]));
                        continue;
                    }
                    if is_brand_gold_plate {
                        let (l, aa, bb) = rgb_to_oklab(
                            p[0] as f32 / 255.0,
                            p[1] as f32 / 255.0,
                            p[2] as f32 / 255.0,
                        );
                        let (_, c, h_deg) = oklab_to_oklch(l, aa, bb);
                        // Keep diamond body distinctly amber-gold against bright yellow plate so badge reads crisply.
                        if (55.0..=112.0).contains(&h_deg) {
                            let d_rgb = oklch_to_rgb_gamut_safe(0.58, (c * 1.15).clamp(0.18, 0.28), h_deg);
                            out_fg.put_pixel(x, y, Rgba([d_rgb[0], d_rgb[1], d_rgb[2], p[3]]));
                        } else {
                            out_fg.put_pixel(x, y, p);
                        }
                        continue;
                    }
                    // Keep already-legible dark-mode brand colors 100% verbatim on opaque #FCFCFE!
                    // Only apply a gentle chroma-boosted readability nudge to pale yellows, creams,
                    // or pastels (zero dark veil, zero muddy brown).
                    let mut p = p;
                    if !used_clean_glyph && rel_lum_u8(p[0], p[1], p[2]) < 0.05 {
                        if let Some(&(rml, rma, rmb, _, _)) = region_stats.get(&lbl) {
                            if rml > 0.55 {
                                let clean_rgb = oklab_to_rgb_gamut_safe(rml, rma, rmb);
                                p = Rgba([clean_rgb[0], clean_rgb[1], clean_rgb[2], p[3]]);
                            }
                        }
                    }
                    let lum = rel_lum_u8(p[0], p[1], p[2]);
                    let cr = contrast_ratio(lum, qa_plate_lum);
                    let (l, aa, bb) = rgb_to_oklab(
                        p[0] as f32 / 255.0,
                        p[1] as f32 / 255.0,
                        p[2] as f32 / 255.0,
                    );
                    let (_, c, h_deg) = oklab_to_oklch(l, aa, bb);
                    if has_light_surface && icon_chroma_ratio >= 0.12 && c < 0.115 && l < 0.80 {
                        // Soften low-chroma bluish glass-ring halo on light map surfaces (Maps)
                        // while preserving saturated blue pins/ribbons (c > 0.17).
                        let glass_rgb = oklch_to_rgb_gamut_safe(
                            (0.86 + l * 0.08).clamp(0.86, 0.94),
                            0.0,
                            0.0,
                        );
                        out_fg.put_pixel(x, y, Rgba([glass_rgb[0], glass_rgb[1], glass_rgb[2], p[3]]));
                        continue;
                    }
                    let is_yellow = (68.0..=114.0).contains(&h_deg);
                    let is_warm_orange_gold = (45.0..=68.0).contains(&h_deg) && c >= 0.12;
                    let is_warm_gold = (68.0..=96.0).contains(&h_deg) && c >= 0.12;
                    let is_vivid_yellow = is_yellow && c >= 0.15;
                    let is_muted_cream = is_yellow && c < 0.12;
                    let target_cr = if is_muted_cream {
                        2.35
                    } else if is_warm_orange_gold {
                        2.35
                    } else if is_warm_gold {
                        2.45
                    } else if is_vivid_yellow {
                        2.40
                    } else if is_yellow {
                        2.30
                    } else if is_thin_glyph {
                        2.90
                    } else {
                        2.45
                    };
                    if cr >= target_cr {
                        out_fg.put_pixel(x, y, p);
                        continue;
                    }
                    let max_delta = if is_warm_orange_gold {
                        0.16
                    } else if is_warm_gold {
                        0.18
                    } else if is_vivid_yellow {
                        0.14
                    } else if is_yellow && c >= 0.12 {
                        0.08
                    } else if is_muted_cream {
                        0.28
                    } else if is_thin_glyph {
                        0.28
                    } else {
                        0.22
                    };
                    let min_l = if is_warm_gold {
                        (l - max_delta).max(0.69)
                    } else if is_vivid_yellow {
                        (l - max_delta).max(0.77)
                    } else if is_yellow && c >= 0.12 {
                        (l - max_delta).max(0.78)
                    } else if is_muted_cream {
                        (l - max_delta).max(0.68)
                    } else if is_thin_glyph {
                        (l - max_delta).max(0.48)
                    } else {
                        (l - max_delta).max(0.58)
                    };
                    let boost = if is_muted_cream {
                        1.55
                    } else if is_warm_gold {
                        1.35
                    } else if is_vivid_yellow {
                        1.38
                    } else if is_yellow {
                        1.35
                    } else if is_thin_glyph {
                        1.32
                    } else {
                        1.30
                    };
                    let adj_h = if is_muted_cream {
                        h_deg.min(82.0)
                    } else if is_vivid_yellow {
                        h_deg.min(92.0)
                    } else {
                        h_deg
                    };
                    let mut target_l = l;
                    let mut best_rgb = [p[0], p[1], p[2]];
                    for _ in 0..12 {
                        target_l = (target_l - 0.025).max(min_l);
                        let cand = oklch_to_rgb_gamut_safe(target_l, (c * boost).min(0.36), adj_h);
                        best_rgb = cand;
                        if contrast_ratio(rel_lum_u8(cand[0], cand[1], cand[2]), qa_plate_lum)
                            >= target_cr
                            || target_l <= min_l
                        {
                            break;
                        }
                    }
                    darkened_px += 1;
                    out_fg.put_pixel(x, y, Rgba([best_rgb[0], best_rgb[1], best_rgb[2], p[3]]));
                }
                RegionClass::EnclosedDetail | RegionClass::Mascot => {
                    let (el, _, _) = rgb_to_oklab(
                        p[0] as f32 / 255.0,
                        p[1] as f32 / 255.0,
                        p[2] as f32 / 255.0,
                    );
                    if !contatti_silver_labels.is_empty()
                        && !contatti_silver_labels.contains(&lbl)
                        && accs
                            .get(&lbl)
                            .map(|a| {
                                (a.bucket == 2 || a.bucket == 3)
                                    && a.area < 260
                                    && (a.max_x - a.min_x + 1) <= 6
                                    && (a.max_y - a.min_y + 1) >= 16
                            })
                            .unwrap_or(false)
                        && !silver_bboxes_stage4.iter().any(|b| {
                            x + 2 >= b[0] && x <= b[2] + 2 && y + 2 >= b[1] && y <= b[3] + 2
                        })
                    {
                        removed_hole_px += 1;
                        out_fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                        continue;
                    }
                    if op == 6
                        || (!silver_bboxes_stage4.is_empty()
                            && el < 0.55
                            && silver_bboxes_stage4.iter().any(|b| {
                                x + 2 >= b[0] && x <= b[2] + 2 && y + 2 >= b[1] && y <= b[3] + 2
                            }))
                    {
                        // Soft slate-silver circle behind white person: deepened to L=0.52..0.56
                        // matching the GlyphNeutral branch for consistent 48px contrast.
                        let silver_l = (0.52 + el * 0.04).clamp(0.52, 0.56);
                        let new_rgb = oklch_to_rgb_gamut_safe(silver_l, 0.0f32, 0.0);
                        inverted_px += 1;
                        out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                        continue;
                    }
                    if (has_light_surface || is_edge_to_edge_light_grid)
                        && !has_any_mascot
                        && !has_dark_lens_core
                        && white_badges.is_empty()
                    {
                        let (l, aa, bb) = rgb_to_oklab(
                            p[0] as f32 / 255.0,
                            p[1] as f32 / 255.0,
                            p[2] as f32 / 255.0,
                        );
                        let (_, c, _) = oklab_to_oklch(l, aa, bb);
                        if icon_chroma_ratio < 0.12 && c < 0.05 {
                            if (letters_in_light_surface.contains(&lbl) && l >= 0.84) || l >= 0.89 {
                                let inv_l = (0.14 + (1.0 - l) * 0.06).clamp(0.14, 0.20);
                                let new_rgb = oklch_to_rgb_gamut_safe(inv_l, 0.0f32, 0.0);
                                inverted_px += 1;
                                out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                            } else {
                                // Uniform bright off-white keycap surface (fixes split silver/grey keycaps).
                                let light_l = (0.94 + l * 0.04).clamp(0.94, 0.98);
                                let new_rgb = oklch_to_rgb_gamut_safe(light_l, 0.0f32, 0.0);
                                inverted_px += 1;
                                out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                            }
                            continue;
                        } else if has_light_surface && icon_chroma_ratio >= 0.12 && c < 0.115 && el < 0.85 {
                            // Soften dark-plate/bluish translucent rings over light map surfaces (Maps).
                            let light_l = (0.86 + el * 0.08).clamp(0.86, 0.94);
                            let new_rgb = oklch_to_rgb_gamut_safe(light_l, 0.0f32, 0.0);
                            inverted_px += 1;
                            out_fg.put_pixel(x, y, Rgba([new_rgb[0], new_rgb[1], new_rgb[2], p[3]]));
                            continue;
                        }
                    }
                    if is_brand_mascot_plate || is_brand_badge_plate {
                        if mascot_brand_grey_lift.contains(&lbl) {
                            preserved_detail_px += 1;
                            out_fg.put_pixel(x, y, Rgba([252, 252, 254, p[3]]));
                            continue;
                        }
                        if mascot_white_labels.contains(&lbl) {
                            // Lift neutral white-to-grey shading across the ENTIRE connected bucket
                            // (e.g. KFC bottom banner fading to #9E9E9E) while preserving black ink (l < 0.45)!
                            let (l, aa, bb) = rgb_to_oklab(
                                p[0] as f32 / 255.0,
                                p[1] as f32 / 255.0,
                                p[2] as f32 / 255.0,
                            );
                            let (_, c, _) = oklab_to_oklch(l, aa, bb);
                            if c < 0.055 && l >= 0.45 {
                                let t = ((l - 0.45) / 0.10).clamp(0.0, 1.0);
                                let r = (p[0] as f32 * (1.0 - t) + 252.0 * t).round() as u8;
                                let g = (p[1] as f32 * (1.0 - t) + 252.0 * t).round() as u8;
                                let b = (p[2] as f32 * (1.0 - t) + 254.0 * t).round() as u8;
                                preserved_detail_px += 1;
                                out_fg.put_pixel(x, y, Rgba([r, g, b, p[3]]));
                                continue;
                            }
                        }
                        // On a vibrant brand plate (Reddit orange, KFC red, Brave orange), pure white
                        // mascot faces pop crisply without needing a dark outline!
                        preserved_detail_px += 1;
                        out_fg.put_pixel(x, y, p);
                        continue;
                    }
                    // Preserve original pixels intact (KFC text/face, Copilot '365' badge).
                    // Add soft, even separation outline only on exposed white mascot rims (op == 3)
                    // or very thin rim on white badges (op == 4).
                    let mut min_dist_sq = 99i32;
                    if op == 3 || op == 4 {
                        let max_r = if op == 4 { 1i32 } else { 3i32 };
                        let max_d2 = if op == 4 { 2i32 } else { 8i32 };
                        for dy in -max_r..=max_r {
                            for dx in -max_r..=max_r {
                                let d2 = dx * dx + dy * dy;
                                if d2 >= min_dist_sq || d2 > max_d2 {
                                    continue;
                                }
                                let nx = x as i32 + dx;
                                let ny = y as i32 + dy;
                                if nx >= 0 && ny >= 0 && (nx as u32) < w && (ny as u32) < h {
                                    if outer_plate_mask[(ny as u32 * w + nx as u32) as usize] {
                                        min_dist_sq = d2;
                                    }
                                }
                            }
                        }
                    }
                    if op == 4 && min_dist_sq <= 2 {
                        mascot_outline_px += 1;
                        out_fg.put_pixel(x, y, Rgba([116, 116, 122, p[3]]));
                    } else if op == 3 && min_dist_sq <= 9 {
                        // Crisp continuous AA outline (#24242A) for white mascots on white plate
                        // (Seal, Reddit, KFC, Brave) so silhouette reads cleanly at launcher size.
                        let d = (min_dist_sq as f32).sqrt();
                        let t = ((d - 2.0) / 1.1).clamp(0.0, 1.0);
                        let base = if icon_chroma_ratio < 0.03 {
                            [238.0f32, 240.0, 244.0]
                        } else {
                            [p[0] as f32, p[1] as f32, p[2] as f32]
                        };
                        let r = (36.0 * (1.0 - t) + base[0] * t).round().clamp(0.0, 255.0) as u8;
                        let g = (36.0 * (1.0 - t) + base[1] * t).round().clamp(0.0, 255.0) as u8;
                        let b = (42.0 * (1.0 - t) + base[2] * t).round().clamp(0.0, 255.0) as u8;
                        mascot_outline_px += 1;
                        out_fg.put_pixel(x, y, Rgba([r, g, b, p[3]]));
                    } else if op == 3 && icon_chroma_ratio < 0.03 && el >= 0.85 {
                        // Subtle cool-pearl tint inside achromatic white mascots (Seal) so body
                        // never disappears white-on-white against #FCFCFE.
                        preserved_detail_px += 1;
                        out_fg.put_pixel(x, y, Rgba([238, 240, 244, p[3]]));
                    } else {
                        preserved_detail_px += 1;
                        out_fg.put_pixel(x, y, p);
                    }
                }
                RegionClass::FullImage => {
                    out_fg.put_pixel(x, y, p);
                }
            }
        }
    }

    // Composite plate (clean white OR spatial 4-quadrant OKLab brand gradient) + foreground.
    // Sampling TL/TR/BL/BR quadrants preserves identity gradients (Instagram purple->pink->orange,
    // Canva cyan->purple, YouTube red sheen) instead of flattening them to a single hue!
    let mut output_light = RgbaImage::new(w, h);
    let quad_oklab: Option<[(f32, f32, f32); 4]> = brand_plate_cfg.map(|(pl, pc, ph, is_gold)| {
        let top_default = {
            let l = (pl + 0.045).clamp(0.0, 0.96);
            let hr = ph.to_radians();
            (l, pc * hr.cos(), pc * hr.sin())
        };
        let bot_default = {
            let l = (pl - 0.045).clamp(0.0, 0.96);
            let hr = ph.to_radians();
            (l, pc * hr.cos(), pc * hr.sin())
        };
        if is_gold {
            return [top_default, top_default, bot_default, bot_default];
        }
        let scx = (s_min_x + s_max_x) as f32 * 0.5;
        let scy = (s_min_y + s_max_y) as f32 * 0.5;
        let sw = (s_max_x - s_min_x + 1).max(1) as f32;
        let sh = (s_max_y - s_min_y + 1).max(1) as f32;
        let mut q_sum = [(0.0f32, 0.0f32, 0.0f32); 4];
        let mut q_wsum = [0.0f32; 4];
        let mut q_cnt = [0u32; 4];
    for y in 0..h {
            let qy = if (y as f32) < scy { 0 } else { 2 };
            let dy_norm = (y as f32 - scy).abs() / sh;
            for x in 0..w {
                let lbl = labels.get_pixel(x, y)[0];
                if lbl == 0 {
                    continue;
                }
                if !matches!(class_by_label.get(&lbl).map(|c| c.0), Some(RegionClass::GlyphColor)) {
                    continue;
                }
                let p = *fg.get_pixel(x, y);
                if p[3] < 120 {
                    continue;
                }
                let (l, aa, bb) = rgb_to_oklab(
                    p[0] as f32 / 255.0,
                    p[1] as f32 / 255.0,
                    p[2] as f32 / 255.0,
                );
                let (_, c, _) = oklab_to_oklch(l, aa, bb);
                if c <= 0.08 {
                    continue;
                }
                // Corner-weighted peak-chroma sampling so Instagram locks onto extreme violet/pink/yellow corners!
                let dx_norm = (x as f32 - scx).abs() / sw;
                let dist_corner = dx_norm + dy_norm;
                let wt = (c * c * c) * (0.25 + dist_corner * dist_corner);
                let q = qy + if (x as f32) < scx { 0 } else { 1 };
                q_sum[q].0 += l * wt;
                q_sum[q].1 += aa * wt;
                q_sum[q].2 += bb * wt;
                q_wsum[q] += wt;
                q_cnt[q] += 1;
            }
        }
        let mut out = [top_default, top_default, bot_default, bot_default];
        for q in 0..4 {
            if q_cnt[q] >= 16 && q_wsum[q] > 0.0 {
                let inv_w = 1.0 / q_wsum[q];
                let (ql, qa, qb) = (q_sum[q].0 * inv_w, q_sum[q].1 * inv_w, q_sum[q].2 * inv_w);
                let (_, qc, qh) = oklab_to_oklch(ql, qa, qb);
                let max_ql = if pl <= 0.64 { (pl + 0.06).min(0.70) } else { 0.82 };
                let mut adj_l = ql.clamp(0.46, max_ql);
                let adj_c = (qc * 1.18).clamp(0.16, 0.30);
                // Deepen overly bright pastel brand quadrants (e.g. HangUp sky blue) only for
                // single-hue plates, preserving multi-hue identity gradients (Instagram, Canva).
                if hue_concentration >= 0.85 && !(55.0..=112.0).contains(&qh) {
                    let mut qrgb = oklch_to_rgb_gamut_safe(adj_l, adj_c, qh);
                    let mut qlum = rel_lum_u8(qrgb[0], qrgb[1], qrgb[2]);
                    while contrast_ratio(1.0, qlum) < 2.45 && adj_l > 0.46 {
                        adj_l = (adj_l - 0.02).max(0.46);
                        qrgb = oklch_to_rgb_gamut_safe(adj_l, adj_c, qh);
                        qlum = rel_lum_u8(qrgb[0], qrgb[1], qrgb[2]);
                    }
                }
                let hr = qh.to_radians();
                out[q] = (adj_l, adj_c * hr.cos(), adj_c * hr.sin());
            }
        }
        out
    });
    // Lucent Nothing frosted translucent light plate (12-35%, default ~22% = 0x38,
    // matching dark-mode Lucent translucency while keeping glyphs 100% opaque).
    let plate_alpha = if light_plate[3] >= 240 {
        0.22f32
    } else {
        (light_plate[3] as f32 / 255.0).clamp(0.12, 0.35)
    };
    for y in 0..h {
        let vy = y as f32 / h.max(1) as f32;
        for x in 0..w {
            let m = shape_mask[(y * w + x) as usize];
            if m <= 0.004 {
                output_light.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                continue;
            }
            let row_plate_rgb = if let Some(q) = quad_oklab {
                let vx = x as f32 / w.max(1) as f32;
                let top_l = q[0].0 * (1.0 - vx) + q[1].0 * vx;
                let top_a = q[0].1 * (1.0 - vx) + q[1].1 * vx;
                let top_b = q[0].2 * (1.0 - vx) + q[1].2 * vx;
                let bot_l = q[2].0 * (1.0 - vx) + q[3].0 * vx;
                let bot_a = q[2].1 * (1.0 - vx) + q[3].1 * vx;
                let bot_b = q[2].2 * (1.0 - vx) + q[3].2 * vx;
                let rgb = oklab_to_rgb_gamut_safe(
                    top_l * (1.0 - vy) + bot_l * vy,
                    top_a * (1.0 - vy) + bot_a * vy,
                    top_b * (1.0 - vy) + bot_b * vy,
                );
                [rgb[0] as f32, rgb[1] as f32, rgb[2] as f32]
            } else {
                [
                    light_plate_rgb[0] as f32,
                    light_plate_rgb[1] as f32,
                    light_plate_rgb[2] as f32,
                ]
            };
            let pa = (plate_alpha * m).clamp(0.0, 1.0);
            let fp = *out_fg.get_pixel(x, y);
            let fa = (fp[3] as f32 / 255.0) * m;

            let out_a = fa + pa * (1.0 - fa);
            if out_a <= 0.002 {
                output_light.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                continue;
            }
            let r = (fp[0] as f32 * fa + row_plate_rgb[0] * pa * (1.0 - fa)) / out_a;
            let g = (fp[1] as f32 * fa + row_plate_rgb[1] * pa * (1.0 - fa)) / out_a;
            let b = (fp[2] as f32 * fa + row_plate_rgb[2] * pa * (1.0 - fa)) / out_a;
            output_light.put_pixel(
                x,
                y,
                Rgba([
                    r.round().clamp(0.0, 255.0) as u8,
                    g.round().clamp(0.0, 255.0) as u8,
                    b.round().clamp(0.0, 255.0) as u8,
                    (out_a * 255.0).round().clamp(0.0, 255.0) as u8,
                ]),
            );
        }
    }

    // Stage 5: Independent QA at full resolution AND 48x48 launcher scale.
    // Use local bilinearly interpolated OKLab gradient plate luminance when `quad_oklab` is active
    // so multi-color gradients (Canva, Instagram, Alexa) are measured against their true local plate!
    let plate_lum_at = |vx: f32, vy: f32| -> f32 {
        local_plate_luminance(quad_oklab, qa_plate_lum, vx, vy)
    };
    let mut subject_contrasts = Vec::new();
    let mut outline_or_detail_contrasts = Vec::new();
    let mut halo_px = 0u32;
    let mut edge_px = 0u32;
    let contatti_silver_boxes: Vec<[u32; 4]> = contatti_silver_labels
        .iter()
        .filter_map(|l| accs.get(l).map(|a| [a.min_x, a.min_y, a.max_x, a.max_y]))
        .collect();
    let silver_circle_lum = rel_lum_u8(152, 152, 152);
    for y in 0..h {
        let vy = y as f32 / h.max(1) as f32;
        for x in 0..w {
            let idx = (y * w + x) as usize;
            let fp = out_fg.get_pixel(x, y);
            let lbl = labels.get_pixel(x, y)[0];
            let op = recolor_op.get(&lbl).copied().unwrap_or(0);
            let (cls, _) = class_by_label
                .get(&lbl)
                .copied()
                .unwrap_or((RegionClass::Plate, false));
            if fp[3] >= 180 {
                let lum = rel_lum_u8(fp[0], fp[1], fp[2]);
                let in_silver_circle = !contatti_silver_boxes.is_empty()
                    && lum > 0.85
                    && contatti_silver_boxes
                        .iter()
                        .any(|b| x >= b[0] && x <= b[2] && y >= b[1] && y <= b[3]);
                let ref_lum = if in_silver_circle {
                    silver_circle_lum
                } else {
                    plate_lum_at(x as f32 / w.max(1) as f32, vy)
                };
                let cr = contrast_ratio(lum, ref_lum);
                if has_light_surface && op == 2 {
                    // Skip lightened keycap/road surface pixels so QA measures actual glyphs/pins!
                    continue;
                }
                if (has_light_surface || is_edge_to_edge_light_grid)
                    && icon_chroma_ratio < 0.12
                    && lum > 0.78
                {
                    // Skip uniform bright off-white keycap surface pixels (e.g. Gboard keys)
                    // so QA measures crisp dark keycap letters rather than key-vs-gutter contrast.
                    continue;
                }
                if !contatti_silver_labels.is_empty() && contatti_silver_labels.contains(&lbl) {
                    continue;
                }
                if (is_brand_mascot_plate || is_brand_gold_plate || is_brand_badge_plate) && cls == RegionClass::GlyphColor {
                    if let Some((_, _, ph, _)) = brand_plate_cfg {
                        let (fl, fa, fb) = rgb_to_oklab(
                            fp[0] as f32 / 255.0,
                            fp[1] as f32 / 255.0,
                            fp[2] as f32 / 255.0,
                        );
                        let (_, _, fh) = oklab_to_oklch(fl, fa, fb);
                        let dh_raw = (fh - ph).abs();
                        let dh = dh_raw.min(360.0 - dh_raw);
                        if dh <= 35.0 {
                            // Intentionally merges into the brand plate (e.g. Brave mane, KFC stripes).
                            continue;
                        }
                    }
                }
                subject_contrasts.push(cr);
                if has_any_mascot && (cls == RegionClass::GlyphColor || lum < 0.25) {
                    outline_or_detail_contrasts.push(cr);
                }
            }
            // Count REAL opaque dark halo only when NOT starting from a clean pre-separated glyph!
            if !used_clean_glyph && fp[3] >= 160 && shape_mask[idx] >= 0.96 && cls == RegionClass::GlyphColor {
                let lum = rel_lum_u8(fp[0], fp[1], fp[2]);
                let mut touches_plate = false;
                for (nx, ny) in [
                    (x.wrapping_sub(1), y),
                    (x + 1, y),
                    (x, y.wrapping_sub(1)),
                    (x, y + 1),
                ] {
                    if nx < w && ny < h && outer_plate_mask[(ny * w + nx) as usize] {
                        touches_plate = true;
                        break;
                    }
                }
                if touches_plate {
                    edge_px += 1;
                    if lum < 0.05 && qa_plate_lum > 0.55 {
                        if let Some(&(ml, _, _, _, _)) = region_stats.get(&lbl) {
                            if ml > 0.55 {
                                halo_px += 1;
                            }
                        }
                    }
                }
            }
        }
    }
    subject_contrasts.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    outline_or_detail_contrasts
        .sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let raw_median = if subject_contrasts.is_empty() {
        1.0
    } else {
        subject_contrasts[subject_contrasts.len() / 2]
    };
    let contrast_p25 = if subject_contrasts.is_empty() {
        1.0
    } else {
        subject_contrasts[subject_contrasts.len() / 4]
    };
    let contrast_median = if has_any_mascot && !outline_or_detail_contrasts.is_empty() && mascot_outline_px > 0 {
        outline_or_detail_contrasts[outline_or_detail_contrasts.len() / 2].max(raw_median)
    } else {
        raw_median
    };

    // Launcher 48x48 contrast check on composited output (core stroke 65th percentile).
    let thumb48 = resize(&output_light, 48, 48);
    let mut l48_contrasts = Vec::new();
    for y in 0..48 {
        for x in 0..48 {
            let p = *thumb48.get_pixel(x, y);
            if p[3] < 120 {
                continue;
            }
            let comp = composite_over(p.0, qa_plate_rgb);
            if is_brand_mascot_plate || is_brand_badge_plate {
                if let Some((_, _, ph, _)) = brand_plate_cfg {
                    let (fl, fa, fb) = rgb_to_oklab(
                        comp[0] as f32 / 255.0,
                        comp[1] as f32 / 255.0,
                        comp[2] as f32 / 255.0,
                    );
                    let (_, fc, fh) = oklab_to_oklch(fl, fa, fb);
                    let dh_raw = (fh - ph).abs();
                    let dh = dh_raw.min(360.0 - dh_raw);
                    if fc > 0.08 && dh <= 35.0 {
                        continue;
                    }
                }
            }
            let cr = contrast_ratio(
                rel_lum_u8(comp[0], comp[1], comp[2]),
                plate_lum_at((x as f32 + 0.5) / 48.0, (y as f32 + 0.5) / 48.0),
            );
            if cr > 1.22 {
                l48_contrasts.push(cr);
            }
        }
    }
    l48_contrasts.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let contrast_launcher48 = if l48_contrasts.is_empty() {
        1.0
    } else if chosen_candidate == "mascot_outline_aa" && mascot_outline_px >= 40 {
        // Measure the dark AA outline & facial traits instead of the white mascot belly on white plate.
        l48_contrasts[(l48_contrasts.len() * 90) / 100]
    } else if contrast_median >= 10.0 {
        l48_contrasts[(l48_contrasts.len() * 75) / 100]
    } else if is_thin_glyph {
        l48_contrasts[(l48_contrasts.len() * 72) / 100]
    } else {
        l48_contrasts[(l48_contrasts.len() * 65) / 100]
    };

    let residual_halo_ratio = if edge_px > 0 {
        halo_px as f32 / edge_px as f32
    } else {
        0.0
    };

    let dominant_class = if has_any_mascot {
        "mascot"
    } else if has_light_surface {
        "glyph-neutral"
    } else if inverted_px > darkened_px && inverted_px >= 60 {
        "glyph-neutral"
    } else if icon_chroma_ratio > 0.25 {
        "glyph-color"
    } else {
        "glyph-neutral"
    };

    let uncertain_count = regions.iter().filter(|r| r.uncertain && r.area >= 24).count();
    let uncertain_area_px: u32 = regions
        .iter()
        .filter(|r| r.uncertain && r.area >= 24)
        .map(|r| r.area)
        .sum();
    let _uncertain_pct = if total_fg_px > 0 {
        (uncertain_area_px as f32 / total_fg_px as f32 * 100.0).round() as u32
    } else {
        0
    };

    let mut reasons = Vec::new();
    let has_yellow_dominant = dom_brand
        .map(|(_, dc, dh)| (65.0..=115.0).contains(&dh) && dc >= 0.10)
        .unwrap_or(false);
    let (min_ok_contrast, min_ok_l48) = if !contatti_silver_labels.is_empty() {
        (2.4, 2.3)
    } else if chosen_candidate == "mascot_outline_aa" && mascot_outline_px >= 40 && icon_chroma_ratio < 0.03 {
        (2.9, 2.20)
    } else if brand_plate_cfg.is_some() {
        (1.75, 1.65)
    } else if icon_chroma_ratio > 0.35 && has_yellow_dominant {
        (1.45, 1.40)
    } else if icon_chroma_ratio > 0.25 {
        (1.75, 1.65)
    } else {
        (2.9, 2.70)
    };
    // Hard invariant: NEVER mark an icon `ready` if real contrast or thumb48 contrast is low.
    if contrast_median < min_ok_contrast
        || (!(has_light_surface || is_edge_to_edge_light_grid) && contrast_launcher48 < min_ok_l48)
    {
        reasons.push(format!(
            "Contrasto basso (med {:.1}:1, l48 {:.1}:1)",
            contrast_median, contrast_launcher48
        ));
    }
    if bbox_scale_ratio < 0.85 || bbox_scale_ratio > 1.25 {
        reasons.push(format!("Scala alterata ({:.2}x)", bbox_scale_ratio));
    }
    let mascot_touches_outer = mascot_white_labels
        .iter()
        .any(|l| accs.get(l).map(|a| a.touches_outer_plate).unwrap_or(false));
    if has_any_mascot
        && !is_brand_mascot_plate
        && mascot_touches_outer
        && contrast_p25 < 1.35
        && mascot_outline_px < 40
    {
        reasons.push("Contorno mascotte debole".to_string());
    }
    if has_any_uncertain {
        reasons.push("Interno grigio residuo · usa Solo piatto o Editor".to_string());
    }
    if residual_halo_ratio > 0.25 && halo_px >= 24 {
        reasons.push("Possibile alone su bordo cromatico".to_string());
    }
    let needs_review = !reasons.is_empty();
    let review_reason = if reasons.is_empty() {
        if has_any_mascot && mascot_outline_px > 0 {
            "Mascotte preservata con bordo".to_string()
        } else if has_light_surface {
            "Variante chiara neutra".to_string()
        } else if darkened_px > 0 {
            "Scurita OKLCh".to_string()
        } else if inverted_px > 0 {
            "Neutro invertito".to_string()
        } else if preserved_detail_px > 0 {
            "Dettagli preservati".to_string()
        } else {
            "Solo piatto".to_string()
        }
    } else {
        reasons.join(" · ")
    };

    let qa = RegionQaReport {
        dominant_class: dominant_class.to_string(),
        status: if needs_review { "review" } else { "ready" }.to_string(),
        needs_review,
        contrast_median,
        contrast_p25,
        contrast_launcher48,
        darkened_color_pixels: darkened_px,
        inverted_neutral_pixels: inverted_px,
        removed_hole_pixels: removed_hole_px,
        preserved_detail_pixels: preserved_detail_px,
        residual_halo_ratio,
        review_reason,
        source_fallback_reason,
        chosen_candidate: chosen_candidate.to_string(),
        bbox_scale_ratio,
        regions_total: regions.len(),
        regions_uncertain: uncertain_count,
    };

    // Resize back to exact original dimensions if we downscaled to 256x256 working size.
    let (final_out, final_overlay) = finalize_output_pair(output_light, overlay, orig_w, orig_h);

    RegionProtoResult {
        output_light: final_out,
        overlay: final_overlay,
        regions,
        qa,
    }
}


#[cfg(test)]
mod tests;
