use std::collections::HashSet;

use image::RgbaImage;
use crate::imageops::resize;
use super::color_math::*;

// ---------------------------------------------------------------------------
// Stage 1: Strict full-image detection (anti-false-positive!)
// ---------------------------------------------------------------------------

/// Determines whether an icon is true edge-to-edge full-image artwork
/// (e.g., Honkai: Star Rail, Genshin Impact) rather than a glyph on a flat
/// solid/rounded plate (e.g., Chrome, Canva, Instagram, Brawl Stars, Disney+, Temu).
pub fn is_strict_full_image(img: &RgbaImage) -> bool {
    let (w, h) = img.dimensions();
    if w < 16 || h < 16 {
        return false;
    }
    let work = if w > 96 || h > 96 {
        resize(img, 96, 96)
    } else {
        img.clone()
    };
    let (ww, hh) = work.dimensions();

    // Sample perimeter ring (pixels near the square border, skipping extreme
    // rounded corners that launcher masks often clip to transparent).
    let mut ring_labs = Vec::new();
    let mut ring_lums = Vec::new();
    let mut opaque_ring = 0usize;
    let mut translucent_plate_ring = 0usize;
    let mut total_ring = 0usize;
    let m = ((ww.min(hh)) / 10).max(2) as i32;
    let corner_cut = ((ww.min(hh)) / 5) as i32;

    for y in 0..hh as i32 {
        for x in 0..ww as i32 {
            let near_edge = x < m || y < m || x >= ww as i32 - m || y >= hh as i32 - m;
            if !near_edge {
                continue;
            }
            let in_corner = (x < corner_cut || x >= ww as i32 - corner_cut)
                && (y < corner_cut || y >= hh as i32 - corner_cut);
            if in_corner {
                continue;
            }
            total_ring += 1;
            let p = work.get_pixel(x as u32, y as u32);
            if p[3] >= 220 {
                opaque_ring += 1;
                let lab = rgb_to_oklab(p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0);
                ring_labs.push(lab);
                ring_lums.push(rel_lum_u8(p[0], p[1], p[2]));
            } else if p[3] >= 15 && p[3] <= 180 {
                translucent_plate_ring += 1;
            }
        }
    }

    if total_ring == 0 {
        return false;
    }
    // Already-plated N-Studio icons (e.g. A=57 translucent glass plate like Brawl Stars)
    // must never be misclassified as raw full-image artwork.
    if translucent_plate_ring as f32 / total_ring as f32 >= 0.35 {
        return false;
    }
    let opaque_ratio = opaque_ring as f32 / total_ring as f32;
    if opaque_ratio < 0.94 {
        // Fallback for squircle-masked full-bleed artwork from a pre-plated dark pack:
        // check the inner squircle shell (radius 0.62..0.90) where artwork fills edge-to-edge.
        let cx = ww as f32 * 0.5;
        let cy = hh as f32 * 0.5;
        let max_r = (ww.min(hh) as f32) * 0.5;
        let mut sq_labs = Vec::new();
        let mut sq_lums = Vec::new();
        let mut sq_opaque = 0usize;
        let mut sq_total = 0usize;
        for y in 0..hh {
            for x in 0..ww {
                let dx = x as f32 + 0.5 - cx;
                let dy = y as f32 + 0.5 - cy;
                let r = (dx * dx + dy * dy).sqrt() / max_r.max(1.0);
                if !(0.62..=0.88).contains(&r) {
                    continue;
                }
                sq_total += 1;
                let p = work.get_pixel(x, y);
                if p[3] >= 220 {
                    sq_opaque += 1;
                    sq_labs.push(rgb_to_oklab(
                        p[0] as f32 / 255.0,
                        p[1] as f32 / 255.0,
                        p[2] as f32 / 255.0,
                    ));
                    sq_lums.push(rel_lum_u8(p[0], p[1], p[2]));
                }
            }
        }
        if sq_total == 0 || (sq_opaque as f32 / sq_total as f32) < 0.95 || sq_labs.len() < 40 {
            return false;
        }
        let sn = sq_labs.len() as f32;
        let ml = sq_labs.iter().map(|c| c.0).sum::<f32>() / sn;
        let ma = sq_labs.iter().map(|c| c.1).sum::<f32>() / sn;
        let mb = sq_labs.iter().map(|c| c.2).sum::<f32>() / sn;
        let sstd = (sq_labs
            .iter()
            .map(|c| {
                let dl = c.0 - ml;
                let da = c.1 - ma;
                let db = c.2 - mb;
                dl * dl + da * da + db * db
            })
            .sum::<f32>()
            / sn)
            .sqrt();
        let flat_m = sq_labs
            .iter()
            .filter(|&&c| oklab_dist(c, (ml, ma, mb)) < 0.055)
            .count() as f32
            / sn;
        let mut sbins = HashSet::new();
        for c in &sq_labs {
            sbins.insert((
                (c.0 * 14.0).round() as i32,
                ((c.1 + 0.4) * 14.0).round() as i32,
                ((c.2 + 0.4) * 14.0).round() as i32,
            ));
        }
        let sbin_r = sbins.len() as f32 / 120.0;
        let mut s_edges = 0usize;
        let mut s_samples = 0usize;
        for y in 1..hh - 1 {
            for x in 1..ww - 1 {
                let dx = x as f32 + 0.5 - cx;
                let dy = y as f32 + 0.5 - cy;
                let r = (dx * dx + dy * dy).sqrt() / max_r.max(1.0);
                if !(0.62..=0.88).contains(&r) {
                    continue;
                }
                let p0 = work.get_pixel(x, y);
                let px = work.get_pixel(x + 1, y);
                let py = work.get_pixel(x, y + 1);
                if p0[3] < 220 || px[3] < 220 || py[3] < 220 {
                    continue;
                }
                s_samples += 1;
                let gx = (p0[0] as i32 - px[0] as i32).abs()
                    + (p0[1] as i32 - px[1] as i32).abs()
                    + (p0[2] as i32 - px[2] as i32).abs();
                let gy = (p0[0] as i32 - py[0] as i32).abs()
                    + (p0[1] as i32 - py[1] as i32).abs()
                    + (p0[2] as i32 - py[2] as i32).abs();
                if gx + gy > 36 {
                    s_edges += 1;
                }
            }
        }
        let sedge = if s_samples > 0 {
            s_edges as f32 / s_samples as f32
        } else {
            0.0
        };
        let dark_plate_ref = rgb_to_oklab(0.094, 0.094, 0.102);
        let light_plate_ref = rgb_to_oklab(0.957, 0.957, 0.965);
        let near_plate = oklab_dist((ml, ma, mb), dark_plate_ref) < 0.08
            || oklab_dist((ml, ma, mb), light_plate_ref) < 0.08;
        return !near_plate
            && flat_m < 0.50
            && ((sstd >= 0.135 && sedge >= 0.075) || (sbin_r >= 0.42 && sedge >= 0.06));
    }

    // Measure color diversity / perimeter variance: a solid plate or simple
    // two-tone gradient background has very low variance and low gradient energy
    // across adjacent ring pixels. True illustrated artwork (Star Rail) has
    // multi-directional texture, edges, and hue variation all the way to the border.
    let n = ring_labs.len() as f32;
    let mean_l = ring_labs.iter().map(|c| c.0).sum::<f32>() / n;
    let mean_a = ring_labs.iter().map(|c| c.1).sum::<f32>() / n;
    let mean_b = ring_labs.iter().map(|c| c.2).sum::<f32>() / n;
    let var = ring_labs
        .iter()
        .map(|c| {
            let dl = c.0 - mean_l;
            let da = c.1 - mean_a;
            let db = c.2 - mean_b;
            dl * dl + da * da + db * db
        })
        .sum::<f32>()
        / n;
    let std_dev = var.sqrt();

    // Count distinct quantized color bins on the perimeter ring (16x16x16).
    let mut bins = HashSet::new();
    for c in &ring_labs {
        let bl = (c.0 * 14.0).round() as i32;
        let ba = ((c.1 + 0.4) * 14.0).round() as i32;
        let bb = ((c.2 + 0.4) * 14.0).round() as i32;
        bins.insert((bl, ba, bb));
    }
    let bin_ratio = bins.len() as f32 / 120.0;

    // Also measure high-frequency gradient energy across the whole icon edge band.
    let mut strong_edges = 0usize;
    let mut grad_samples = 0usize;
    for y in 1..hh - 1 {
        for x in 1..ww - 1 {
            let near_edge = (x as i32) < m + 4
                || (y as i32) < m + 4
                || (x as i32) >= ww as i32 - m - 4
                || (y as i32) >= hh as i32 - m - 4;
            if !near_edge {
                continue;
            }
            let p0 = work.get_pixel(x, y);
            let px = work.get_pixel(x + 1, y);
            let py = work.get_pixel(x, y + 1);
            if p0[3] < 220 || px[3] < 220 || py[3] < 220 {
                continue;
            }
            grad_samples += 1;
            let dx = (p0[0] as i32 - px[0] as i32).abs()
                + (p0[1] as i32 - px[1] as i32).abs()
                + (p0[2] as i32 - px[2] as i32).abs();
            let dy = (p0[0] as i32 - py[0] as i32).abs()
                + (p0[1] as i32 - py[1] as i32).abs()
                + (p0[2] as i32 - py[2] as i32).abs();
            if dx + dy > 42 {
                strong_edges += 1;
            }
        }
    }
    let edge_density = if grad_samples > 0 {
        strong_edges as f32 / grad_samples as f32
    } else {
        0.0
    };

    // Check if the icon is predominantly a single flat background (e.g., Chrome,
    // Disney+, PayPal, Temu, Brawl Stars badge on flat color, etc.)
    let flat_match = ring_labs
        .iter()
        .filter(|&&c| oklab_dist(c, (mean_l, mean_a, mean_b)) < 0.055)
        .count() as f32
        / n;

    // Require BOTH low flat dominance AND genuine multi-color perimeter detail/texture.
    // Smooth two-color gradients (Instagram, Canva) have low edge_density even if std_dev > 0.12!
    let lum_min = ring_lums.iter().copied().fold(1.0f32, f32::min);
    let lum_max = ring_lums.iter().copied().fold(0.0f32, f32::max);
    let has_complex_perimeter = (std_dev >= 0.125 && edge_density >= 0.085)
        || (bin_ratio >= 0.40 && edge_density >= 0.065 && (lum_max - lum_min) >= 0.30);

    flat_match < 0.55 && has_complex_perimeter
}

// ---------------------------------------------------------------------------
// Stage 2: Estimate outer plate color & Porter-Duff un-compositing
// ---------------------------------------------------------------------------

pub(crate) fn estimate_outer_plate_stats(
    img: &RgbaImage,
    shape_mask: &[f32],
    fallback: [u8; 4],
) -> ([u8; 4], f32) {
    let (w, h) = img.dimensions();
    let mut rs = Vec::new();
    let mut gs = Vec::new();
    let mut bs = Vec::new();
    let mut alphas = Vec::new();

    // Sample pixels inside the outer shell of the pack shape (mask in 0.90..=1.0)
    // near the perimeter where glyphs rarely sit.
    let cx = w as f32 * 0.5;
    let cy = h as f32 * 0.5;
    let max_r = (w.min(h) as f32) * 0.5;

    for y in 0..h {
        for x in 0..w {
            let m = shape_mask[(y * w + x) as usize];
            if m < 0.90 {
                continue;
            }
            let dx = x as f32 + 0.5 - cx;
            let dy = y as f32 + 0.5 - cy;
            let r = (dx * dx + dy * dy).sqrt() / max_r.max(1.0);
            if !(0.76..=0.96).contains(&r) {
                continue;
            }
            let p = img.get_pixel(x, y);
            if p[3] >= 20 {
                rs.push(p[0]);
                gs.push(p[1]);
                bs.push(p[2]);
                alphas.push(p[3]);
            }
        }
    }

    if rs.len() < 24 {
        return (fallback, 0.065);
    }
    rs.sort_unstable();
    gs.sort_unstable();
    bs.sort_unstable();
    alphas.sort_unstable();
    let mid = rs.len() / 2;
    let plate = [rs[mid], gs[mid], bs[mid], alphas[mid]];
    let p_lab = rgb_to_oklab(
        plate[0] as f32 / 255.0,
        plate[1] as f32 / 255.0,
        plate[2] as f32 / 255.0,
    );
    let mut dists = Vec::with_capacity(rs.len());
    for i in 0..rs.len() {
        let lab = rgb_to_oklab(rs[i] as f32 / 255.0, gs[i] as f32 / 255.0, bs[i] as f32 / 255.0);
        dists.push(oklab_dist(lab, p_lab));
    }
    dists.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let p90 = dists[(dists.len() * 9) / 10];
    let tol = (p90 * 1.6).clamp(0.06, 0.16);
    (plate, tol)
}
