//! General class-based Lucent icon pair transformer (zero per-app name patches).
//!
//! Converts a real default/adaptive source icon (RGBA) into a matching Light and Dark
//! Lucent icon pair on Squircle exp=4.25 translucent glass plates (`#F2F4F8` / `#000000`,
//! default alpha 22% / `0x38`).
//!
//! Guarantees:
//! - Zero app-name or package-name checks.
//! - Zero copied third-party pack assets.
//! - Zero opaque white or solid colored background plates.
//! - Consistent optical bbox framing across Light and Dark (0.0 px geometry drift).

use std::collections::VecDeque;

use image::{Rgba, RgbaImage};

use crate::imageops::resize;
use crate::squircle;

/// Output pair and diagnostics for a single icon processed by general class rules.
#[derive(Clone, Debug)]
pub struct LucentPairResult {
    pub light: RgbaImage,
    pub dark: RgbaImage,
    pub glyph_class: &'static str,
    pub removed_bg_ratio: f32,
    pub plate_removed_rgb: Option<[u8; 3]>,
}

/// Statistics computed on opaque foreground pixels.
#[derive(Clone, Copy, Debug)]
struct FgStats {
    #[allow(dead_code)]
    total_px: usize,
    chroma_ratio: f32,
    white_ratio: f32,
    dark_ratio: f32,
    has_chromatic_accent: bool,
    bbox: (u32, u32, u32, u32), // inclusive (min_x, min_y, max_x, max_y)
    fill_in_bbox: f32,
}

use crate::color::srgb_u8_to_linear as srgb_to_lin;

#[inline]
fn lin_to_srgb(c: f32) -> u8 {
    let c = c.clamp(0.0, 1.0);
    let s = if c <= 0.0031308 {
        c * 12.92
    } else {
        1.055 * c.powf(1.0 / 2.4) - 0.055
    };
    (s * 255.0).round().clamp(0.0, 255.0) as u8
}

#[inline]
fn rgb_to_oklab(r: u8, g: u8, b: u8) -> (f32, f32, f32) {
    let lr = srgb_to_lin(r);
    let lg = srgb_to_lin(g);
    let lb = srgb_to_lin(b);
    let l = (0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb).cbrt();
    let m = (0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb).cbrt();
    let s = (0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb).cbrt();
    let big_l = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s;
    let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
    let b_ = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
    (big_l, a, b_)
}

#[inline]
fn oklab_to_rgb(big_l: f32, a: f32, b: f32) -> [u8; 3] {
    let l_ = big_l + 0.3963377774 * a + 0.2158037573 * b;
    let m_ = big_l - 0.1055613458 * a - 0.0638541728 * b;
    let s_ = big_l - 0.0894841775 * a - 1.2914855480 * b;
    let l = l_ * l_ * l_;
    let m = m_ * m_ * m_;
    let s = s_ * s_ * s_;
    let lr = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
    let lg = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
    let lb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
    [lin_to_srgb(lr), lin_to_srgb(lg), lin_to_srgb(lb)]
}

#[inline]
fn rgb_chroma(r: u8, g: u8, b: u8) -> f32 {
    let (_, a, b_) = rgb_to_oklab(r, g, b);
    (a * a + b_ * b_).sqrt()
}

#[inline]
fn rgb_dist_sq(p: [u8; 3], q: [u8; 3]) -> i32 {
    let dr = p[0] as i32 - q[0] as i32;
    let dg = p[1] as i32 - q[1] as i32;
    let db = p[2] as i32 - q[2] as i32;
    dr * dr + dg * dg + db * db
}

/// Remove a solid, uniform full-bleed background plate connected to the canvas border.
/// Never strips partial banners whose opposite border is transparent.
fn strip_uniform_full_bleed_bg(src: &RgbaImage) -> (RgbaImage, Option<[u8; 3]>, f32) {
    let (w, h) = src.dimensions();
    if w < 16 || h < 16 {
        return (src.clone(), None, 0.0);
    }
    let inset = (w.min(h) / 32).max(2);
    let corners = [
        src.get_pixel(inset, inset).0,
        src.get_pixel(w - 1 - inset, inset).0,
        src.get_pixel(inset, h - 1 - inset).0,
        src.get_pixel(w - 1 - inset, h - 1 - inset).0,
    ];
    let opaque_corners: Vec<[u8; 3]> = corners
        .iter()
        .filter(|c| c[3] >= 220)
        .map(|c| [c[0], c[1], c[2]])
        .collect();
    // Allow 3 matching opaque corners (e.g. a mascot overlapping one corner on a solid dark square),
    // while never stripping partial banners whose opposite half is transparent.
    if opaque_corners.len() < 3 {
        return (src.clone(), None, 0.0);
    }
    // Choose the corner color with the most neighbors (wider tolerance for near-black dark plates).
    let mut best_bg = opaque_corners[0];
    let mut best_cnt = 0usize;
    for &cand in &opaque_corners {
        let (cl, ca, cb) = rgb_to_oklab(cand[0], cand[1], cand[2]);
        let cc = (ca * ca + cb * cb).sqrt();
        let d_lim = if cl <= 0.25 && cc < 0.04 { 45 * 45 } else { 28 * 28 };
        let cnt = opaque_corners
            .iter()
            .filter(|&&c| rgb_dist_sq(c, cand) <= d_lim)
            .count();
        if cnt > best_cnt {
            best_cnt = cnt;
            best_bg = cand;
        }
    }
    if best_cnt < 3 {
        return (src.clone(), None, 0.0);
    }
    let bg = best_bg;

    let (bg_l, bg_a, bg_b) = rgb_to_oklab(bg[0], bg[1], bg[2]);
    let bg_chroma = (bg_a * bg_a + bg_b * bg_b).sqrt();
    let is_neutral_white_bg = bg_l >= 0.90 && bg_chroma < 0.04;
    let is_neutral_dark_bg = bg_l <= 0.25 && bg_chroma < 0.04;

    // Verify majority of perimeter matches `bg`.
    let mut perim_total = 0usize;
    let mut perim_match = 0usize;
    let perim_tol_sq = if is_neutral_dark_bg { 48 * 48 } else { 30 * 30 };
    for x in 0..w {
        for y in [inset, h - 1 - inset] {
            let p = src.get_pixel(x, y).0;
            perim_total += 1;
            if p[3] >= 220 && rgb_dist_sq([p[0], p[1], p[2]], bg) <= perim_tol_sq {
                perim_match += 1;
            }
        }
    }
    for y in 0..h {
        for x in [inset, w - 1 - inset] {
            let p = src.get_pixel(x, y).0;
            perim_total += 1;
            if p[3] >= 220 && rgb_dist_sq([p[0], p[1], p[2]], bg) <= perim_tol_sq {
                perim_match += 1;
            }
        }
    }
    let min_perim = if is_neutral_dark_bg {
        0.55
    } else if opaque_corners.len() == 4 && best_cnt == 4 {
        0.80
    } else {
        0.65
    };
    if (perim_match as f32 / perim_total.max(1) as f32) < min_perim {
        return (src.clone(), None, 0.0);
    }

    // Flood-fill outer background pixels matching `bg` (plus soft neutral shadows for white bg).
    let total = (w * h) as usize;
    let mut visited = vec![false; total];
    let mut removed = vec![false; total];
    let mut q = VecDeque::new();
    let tol_sq = if is_neutral_dark_bg { 48 * 48 } else { 32 * 32 };
    let push_if = |x: u32, y: u32, visited: &mut [bool], q: &mut VecDeque<(u32, u32)>| {
        let idx = (y * w + x) as usize;
        if visited[idx] {
            return;
        }
        let p = src.get_pixel(x, y).0;
        let d_sq = rgb_dist_sq([p[0], p[1], p[2]], bg);
        let soft_shadow = if is_neutral_white_bg && p[3] >= 20 {
            let (pl, pa, pb) = rgb_to_oklab(p[0], p[1], p[2]);
            let pc = (pa * pa + pb * pb).sqrt();
            pc < 0.032 && pl >= 0.72
        } else {
            false
        };
        if p[3] < 20 || d_sq <= tol_sq || soft_shadow {
            visited[idx] = true;
            q.push_back((x, y));
        }
    };
    for x in 0..w {
        push_if(x, 0, &mut visited, &mut q);
        push_if(x, h - 1, &mut visited, &mut q);
    }
    for y in 0..h {
        push_if(0, y, &mut visited, &mut q);
        push_if(w - 1, y, &mut visited, &mut q);
    }
    while let Some((x, y)) = q.pop_front() {
        removed[(y * w + x) as usize] = true;
        if x > 0 { push_if(x - 1, y, &mut visited, &mut q); }
        if x + 1 < w { push_if(x + 1, y, &mut visited, &mut q); }
        if y > 0 { push_if(x, y - 1, &mut visited, &mut q); }
        if y + 1 < h { push_if(x, y + 1, &mut visited, &mut q); }
    }

    // Also clear enclosed holes matching a strongly chromatic removed plate (e.g. inside 'A' or 'O').
    let mut out = src.clone();
    let mut removed_count = 0usize;
    for y in 0..h {
        for x in 0..w {
            let idx = (y * w + x) as usize;
            let p = src.get_pixel(x, y).0;
            let d_sq = rgb_dist_sq([p[0], p[1], p[2]], bg);
            if removed[idx] || (bg_chroma >= 0.08 && p[3] >= 180 && d_sq <= 22 * 22) {
                out.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                removed_count += 1;
            } else if d_sq <= 56 * 56 {
                // Gentle anti-aliased edge un-mixing only adjacent to removed outer background.
                let near_removed = (x > 0 && removed[idx - 1])
                    || (x + 1 < w && removed[idx + 1])
                    || (y > 0 && removed[idx - w as usize])
                    || (y + 1 < h && removed[idx + w as usize]);
                if near_removed {
                    let frac = ((d_sq as f32).sqrt() / 56.0).clamp(0.0, 1.0);
                    let na = (p[3] as f32 * frac).round().clamp(0.0, 255.0) as u8;
                    out.put_pixel(x, y, Rgba([p[0], p[1], p[2], na]));
                }
            }
        }
    }
    let ratio = removed_count as f32 / total.max(1) as f32;
    if ratio < 0.15 || ratio > 0.96 {
        return (src.clone(), None, 0.0);
    }
    (out, Some(bg), ratio)
}

fn analyze_fg(img: &RgbaImage) -> Option<FgStats> {
    let (w, h) = img.dimensions();
    let mut min_x = w;
    let mut min_y = h;
    let mut max_x = 0u32;
    let mut max_y = 0u32;
    let mut total_px = 0usize;
    let mut chroma_px = 0usize;
    let mut white_px = 0usize;
    let mut dark_px = 0usize;

    for y in 0..h {
        for x in 0..w {
            let p = img.get_pixel(x, y).0;
            if p[3] >= 24 {
                if x < min_x { min_x = x; }
                if y < min_y { min_y = y; }
                if x > max_x { max_x = x; }
                if y > max_y { max_y = y; }
            }
            if p[3] >= 120 {
                total_px += 1;
                let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
                let c = (a * a + b * b).sqrt();
                if c >= 0.08 {
                    chroma_px += 1;
                } else if l >= 0.85 {
                    white_px += 1;
                } else if l <= 0.28 {
                    dark_px += 1;
                }
            }
        }
    }
    if total_px == 0 || min_x > max_x || min_y > max_y {
        return None;
    }
    let bw = (max_x - min_x + 1) as usize;
    let bh = (max_y - min_y + 1) as usize;
    Some(FgStats {
        total_px,
        chroma_ratio: chroma_px as f32 / total_px as f32,
        white_ratio: white_px as f32 / total_px as f32,
        dark_ratio: dark_px as f32 / total_px as f32,
        has_chromatic_accent: chroma_px >= (total_px / 100).max(8),
        bbox: (min_x, min_y, max_x, max_y),
        fill_in_bbox: total_px as f32 / (bw * bh).max(1) as f32,
    })
}

/// Crop tightly to `bbox` and optically fit the glyph inside a `size x size` canvas.
fn fit_glyph(img: &RgbaImage, bbox: (u32, u32, u32, u32), size: u32, target_ratio: f32) -> RgbaImage {
    let (min_x, min_y, max_x, max_y) = bbox;
    let cw = max_x - min_x + 1;
    let ch = max_y - min_y + 1;
    let mut cropped = RgbaImage::new(cw, ch);
    for y in 0..ch {
        for x in 0..cw {
            cropped.put_pixel(x, y, *img.get_pixel(min_x + x, min_y + y));
        }
    }
    let max_dim = cw.max(ch) as f32;
    let scale = (size as f32 * target_ratio) / max_dim.max(1.0);
    let tw = ((cw as f32 * scale).round() as u32).clamp(1, size);
    let th = ((ch as f32 * scale).round() as u32).clamp(1, size);
    let scaled = resize(&cropped, tw, th);
    let mut out = RgbaImage::new(size, size);
    let ox = (size - tw) / 2;
    let oy = (size - th) / 2;
    for y in 0..th {
        for x in 0..tw {
            out.put_pixel(ox + x, oy + y, *scaled.get_pixel(x, y));
        }
    }
    out
}

/// Compute a flood-filled mask of neutral white pixels connected to the transparent exterior.
/// Distinguishes exposed neutral wordmarks (e.g. 'My' under a banner) from enclosed white emblem text.
fn exposed_white_mask(img: &RgbaImage) -> Vec<bool> {
    let (w, h) = img.dimensions();
    let total = (w * h) as usize;
    let mut outside = vec![false; total];
    let mut q = VecDeque::new();
    for x in 0..w {
        for y in [0, h - 1] {
            let idx = (y * w + x) as usize;
            if !outside[idx] && img.get_pixel(x, y).0[3] < 40 {
                outside[idx] = true;
                q.push_back((x, y));
            }
        }
    }
    for y in 0..h {
        for x in [0, w - 1] {
            let idx = (y * w + x) as usize;
            if !outside[idx] && img.get_pixel(x, y).0[3] < 40 {
                outside[idx] = true;
                q.push_back((x, y));
            }
        }
    }
    while let Some((x, y)) = q.pop_front() {
        let mut try_push = |nx: u32, ny: u32| {
            let idx = (ny * w + nx) as usize;
            if outside[idx] { return; }
            if img.get_pixel(nx, ny).0[3] < 40 {
                outside[idx] = true;
                q.push_back((nx, ny));
            }
        };
        if x > 0 { try_push(x - 1, y); }
        if x + 1 < w { try_push(x + 1, y); }
        if y > 0 { try_push(x, y - 1); }
        if y + 1 < h { try_push(x, y + 1); }
    }

    // Only invert opaque components that are standalone neutral white wordmarks (e.g. 'My'),
    // never pale rim/bevel pixels attached to a chromatic emblem/diamond (e.g. gradient icons).
    let mut comp_seen = vec![false; total];
    let mut exposed = vec![false; total];
    let mut stack = Vec::new();
    for sy in 0..h {
        for sx in 0..w {
            let sidx = (sy * w + sx) as usize;
            if comp_seen[sidx] || outside[sidx] || img.get_pixel(sx, sy).0[3] < 40 {
                continue;
            }
            let mut comp_px = Vec::new();
            let mut white_cnt = 0usize;
            let mut chroma_cnt = 0usize;
            comp_seen[sidx] = true;
            stack.push((sx, sy));
            while let Some((x, y)) = stack.pop() {
                let idx = (y * w + x) as usize;
                let p = img.get_pixel(x, y).0;
                if p[3] >= 80 {
                    let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
                    let c = (a * a + b * b).sqrt();
                    if l >= 0.84 && c < 0.045 {
                        white_cnt += 1;
                    }
                    if c >= 0.07 {
                        chroma_cnt += 1;
                    }
                }
                comp_px.push(idx);
                let mut push_nb = |nx: u32, ny: u32| {
                    let nidx = (ny * w + nx) as usize;
                    if !comp_seen[nidx] && !outside[nidx] && img.get_pixel(nx, ny).0[3] >= 40 {
                        comp_seen[nidx] = true;
                        stack.push((nx, ny));
                    }
                };
                if x > 0 { push_nb(x - 1, y); }
                if x + 1 < w { push_nb(x + 1, y); }
                if y > 0 { push_nb(x, y - 1); }
                if y + 1 < h { push_nb(x, y + 1); }
            }
            if !comp_px.is_empty()
                && chroma_cnt == 0
                && (white_cnt as f32 / comp_px.len() as f32) >= 0.70
            {
                // Ensure the component is NOT completely enclosed inside a chromatic ring/emblem
                // (e.g. a pin's center hole) by checking a few ray steps from bbox center outward.
                let mut mn_x = w; let mut mx_x = 0u32;
                let mut mn_y = h; let mut mx_y = 0u32;
                for &idx in &comp_px {
                    let y = idx as u32 / w;
                    let x = idx as u32 % w;
                    if x < mn_x { mn_x = x; } if x > mx_x { mx_x = x; }
                    if y < mn_y { mn_y = y; } if y > mx_y { mx_y = y; }
                }
                let cy = (mn_y + mx_y) / 2;
                let cx = (mn_x + mx_x) / 2;
                let mut blocked_dirs = 0u8;
                // Left, Right, Up, Down rays looking for chromatic ring pixels.
                if (0..mn_x).any(|x| { let p = img.get_pixel(x, cy).0; p[3] >= 120 && rgb_chroma(p[0], p[1], p[2]) >= 0.08 }) { blocked_dirs += 1; }
                if (mx_x + 1..w).any(|x| { let p = img.get_pixel(x, cy).0; p[3] >= 120 && rgb_chroma(p[0], p[1], p[2]) >= 0.08 }) { blocked_dirs += 1; }
                if (0..mn_y).any(|y| { let p = img.get_pixel(cx, y).0; p[3] >= 120 && rgb_chroma(p[0], p[1], p[2]) >= 0.08 }) { blocked_dirs += 1; }
                if (mx_y + 1..h).any(|y| { let p = img.get_pixel(cx, y).0; p[3] >= 120 && rgb_chroma(p[0], p[1], p[2]) >= 0.08 }) { blocked_dirs += 1; }
                if blocked_dirs < 4 {
                    for idx in comp_px {
                        exposed[idx] = true;
                    }
                }
            }
        }
    }
    exposed
}

/// Remove a single compact neutral-white circular hole completely enclosed inside a
/// highly chromatic ring/pin (e.g. a map pin center dot), revealing the translucent
/// Lucent plate beneath. Leaves irregular mascot faces, eyes, and white-with-ink
/// portraits strictly untouched.
fn strip_enclosed_chromatic_pin_hole(img: &mut RgbaImage) -> usize {
    let (w, h) = img.dimensions();
    if w < 24 || h < 24 {
        return 0;
    }
    let total = (w * h) as usize;
    let is_neutral_white = |p: [u8; 4]| -> bool {
        if p[3] < 180 { return false; }
        let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
        l >= 0.88 && (a * a + b * b).sqrt() < 0.045
    };
    let is_dark_ink = |p: [u8; 4]| -> bool {
        if p[3] < 120 { return false; }
        let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
        l <= 0.30 && (a * a + b * b).sqrt() < 0.06
    };
    let is_saturated_chroma = |p: [u8; 4]| -> bool {
        if p[3] < 150 { return false; }
        rgb_chroma(p[0], p[1], p[2]) >= 0.12
    };

    // Count opaque subject pixels so we can bound hole area ratio.
    let mut fg_px = 0usize;
    let mut dark_ink_px = 0usize;
    for y in 0..h {
        for x in 0..w {
            let p = img.get_pixel(x, y).0;
            if p[3] >= 120 {
                fg_px += 1;
                if is_dark_ink(p) {
                    dark_ink_px += 1;
                }
            }
        }
    }
    // Skip illustrations/mascots containing notable dark ink outlines or eyes.
    if fg_px == 0 || (dark_ink_px as f32 / fg_px as f32) > 0.02 {
        return 0;
    }

    let mut seen = vec![false; total];
    let mut stack = Vec::new();
    let mut holes_to_clear: Vec<Vec<usize>> = Vec::new();

    for sy in 1..h - 1 {
        for sx in 1..w - 1 {
            let sidx = (sy * w + sx) as usize;
            if seen[sidx] || !is_neutral_white(img.get_pixel(sx, sy).0) {
                continue;
            }
            seen[sidx] = true;
            stack.push((sx, sy));
            let mut comp = Vec::new();
            let mut touches_border = false;
            let mut min_x = w; let mut max_x = 0u32;
            let mut min_y = h; let mut max_y = 0u32;
            let mut ring_total = 0usize;
            let mut ring_chroma = 0usize;
            while let Some((x, y)) = stack.pop() {
                comp.push((y * w + x) as usize);
                if x < min_x { min_x = x; } if x > max_x { max_x = x; }
                if y < min_y { min_y = y; } if y > max_y { max_y = y; }
                if x == 0 || y == 0 || x + 1 == w || y + 1 == h {
                    touches_border = true;
                }
                let nbs = [
                    (x.saturating_sub(1), y),
                    ((x + 1).min(w - 1), y),
                    (x, y.saturating_sub(1)),
                    (x, (y + 1).min(h - 1)),
                ];
                for (nx, ny) in nbs {
                    let nidx = (ny * w + nx) as usize;
                    let np = img.get_pixel(nx, ny).0;
                    if is_neutral_white(np) {
                        if !seen[nidx] {
                            seen[nidx] = true;
                            stack.push((nx, ny));
                        }
                    } else if np[3] >= 120 {
                        // Sample slightly past 1-2px anti-aliased pale fringe when checking ring chroma.
                        let dx = nx as i32 - x as i32;
                        let dy = ny as i32 - y as i32;
                        let mut sample = np;
                        for step in 1..=3 {
                            let sx2 = (nx as i32 + dx * step).clamp(0, w as i32 - 1) as u32;
                            let sy2 = (ny as i32 + dy * step).clamp(0, h as i32 - 1) as u32;
                            let sp = img.get_pixel(sx2, sy2).0;
                            if sp[3] >= 150 && !is_neutral_white(sp) {
                                sample = sp;
                                if is_saturated_chroma(sp) {
                                    break;
                                }
                            }
                        }
                        ring_total += 1;
                        if is_saturated_chroma(sample) {
                            ring_chroma += 1;
                        }
                    }
                }
            }
            if touches_border || ring_total == 0 {
                continue;
            }
            let ratio = comp.len() as f32 / fg_px as f32;
            let bw = (max_x - min_x + 1) as f32;
            let bh = (max_y - min_y + 1).max(1) as f32;
            let aspect = bw / bh;
            let fill = comp.len() as f32 / (bw * bh).max(1.0);
            let chroma_border = ring_chroma as f32 / ring_total as f32;
            // Compact circular white dot surrounded tightly by saturated color on all sides.
            if (0.015..=0.26).contains(&ratio)
                && (0.78..=1.28).contains(&aspect)
                && fill >= 0.70
                && chroma_border >= 0.85
            {
                holes_to_clear.push(comp);
            }
        }
    }

    // Only clear when there is exactly one clean enclosed pin hole.
    if holes_to_clear.len() != 1 {
        return 0;
    }
    let hole = &holes_to_clear[0];
    let mut cleared = vec![false; total];
    for &idx in hole {
        cleared[idx] = true;
        let x = idx as u32 % w;
        let y = idx as u32 / w;
        img.put_pixel(x, y, Rgba([0, 0, 0, 0]));
    }
    // Gentle anti-aliased edge smoothing on the 1px inner lip directly bordering the cleared hole.
    for y in 1..h - 1 {
        for x in 1..w - 1 {
            let idx = (y * w + x) as usize;
            if cleared[idx] { continue; }
            let near = cleared[idx - 1]
                || cleared[idx + 1]
                || cleared[idx - w as usize]
                || cleared[idx + w as usize];
            if !near { continue; }
            let p = img.get_pixel(x, y).0;
            if p[3] == 0 { continue; }
            let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
            let c = (a * a + b * b).sqrt();
            if l >= 0.78 && c < 0.08 {
                let na = (p[3] as f32 * 0.25).round() as u8;
                img.put_pixel(x, y, Rgba([p[0], p[1], p[2], na]));
            }
        }
    }
    hole.len()
}

/// Strip an inset rounded white card/plate surrounded by transparent outer corners
/// (e.g. a chromatic pin or emblem resting on a white rounded square).
fn strip_inset_white_plate(src: &RgbaImage) -> (RgbaImage, f32) {
    let (w, h) = src.dimensions();
    if w < 16 || h < 16 {
        return (src.clone(), 0.0);
    }
    let total = (w * h) as usize;
    let is_white = |p: [u8; 4]| -> bool {
        if p[3] < 200 { return false; }
        let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
        l >= 0.90 && (a * a + b * b).sqrt() < 0.04
    };

    // Find all outer transparent pixels connected to the canvas border.
    let mut outside = vec![false; total];
    let mut q = VecDeque::new();
    for x in 0..w {
        for y in [0, h - 1] {
            let idx = (y * w + x) as usize;
            if !outside[idx] && src.get_pixel(x, y).0[3] < 40 {
                outside[idx] = true;
                q.push_back((x, y));
            }
        }
    }
    for y in 0..h {
        for x in [0, w - 1] {
            let idx = (y * w + x) as usize;
            if !outside[idx] && src.get_pixel(x, y).0[3] < 40 {
                outside[idx] = true;
                q.push_back((x, y));
            }
        }
    }
    if q.is_empty() {
        return (src.clone(), 0.0);
    }
    while let Some((x, y)) = q.pop_front() {
        let mut try_push = |nx: u32, ny: u32| {
            let nidx = (ny * w + nx) as usize;
            if !outside[nidx] && src.get_pixel(nx, ny).0[3] < 40 {
                outside[nidx] = true;
                q.push_back((nx, ny));
            }
        };
        if x > 0 { try_push(x - 1, y); }
        if x + 1 < w { try_push(x + 1, y); }
        if y > 0 { try_push(x, y - 1); }
        if y + 1 < h { try_push(x, y + 1); }
    }

    // Check whether the outer silhouette perimeter is predominantly pure white.
    let mut edge_total = 0usize;
    let mut edge_white = 0usize;
    let mut white_seeds = Vec::new();
    for y in 0..h {
        for x in 0..w {
            let idx = (y * w + x) as usize;
            if outside[idx] { continue; }
            let p = src.get_pixel(x, y).0;
            if p[3] < 120 { continue; }
            let touches = (x > 0 && outside[idx - 1])
                || (x + 1 < w && outside[idx + 1])
                || (y > 0 && outside[idx - w as usize])
                || (y + 1 < h && outside[idx + w as usize]);
            if touches {
                edge_total += 1;
                if is_white(p) {
                    edge_white += 1;
                    white_seeds.push((x, y));
                }
            }
        }
    }
    if edge_total < 40 || (edge_white as f32 / edge_total as f32) < 0.78 {
        return (src.clone(), 0.0);
    }

    // Flood-fill inward from white silhouette seeds through connected pure-white pixels.
    let mut removed = vec![false; total];
    let mut q2 = VecDeque::new();
    for (sx, sy) in white_seeds {
        let idx = (sy * w + sx) as usize;
        if !removed[idx] {
            removed[idx] = true;
            q2.push_back((sx, sy));
        }
    }
    while let Some((x, y)) = q2.pop_front() {
        let mut try_push = |nx: u32, ny: u32| {
            let nidx = (ny * w + nx) as usize;
            if !removed[nidx] && !outside[nidx] && is_white(src.get_pixel(nx, ny).0) {
                removed[nidx] = true;
                q2.push_back((nx, ny));
            }
        };
        if x > 0 { try_push(x - 1, y); }
        if x + 1 < w { try_push(x + 1, y); }
        if y > 0 { try_push(x, y - 1); }
        if y + 1 < h { try_push(x, y + 1); }
    }

    let removed_cnt = removed.iter().filter(|&&r| r).count();
    let ratio = removed_cnt as f32 / total.max(1) as f32;
    // Must remove a meaningful white card while keeping a substantial non-white subject.
    if ratio < 0.14 || ratio > 0.70 {
        return (src.clone(), 0.0);
    }

    // Require substantial chromatic content with minimal neutral black ink remaining
    // so we never strip a white mascot's body (e.g. face/ears around eyes & dark mouth).
    let mut rem_total = 0usize;
    let mut rem_chroma = 0usize;
    let mut rem_dark = 0usize;
    for y in 0..h {
        for x in 0..w {
            let idx = (y * w + x) as usize;
            if outside[idx] || removed[idx] { continue; }
            let p = src.get_pixel(x, y).0;
            if p[3] >= 120 {
                rem_total += 1;
                let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
                let c = (a * a + b * b).sqrt();
                if c >= 0.08 {
                    rem_chroma += 1;
                } else if l <= 0.28 {
                    rem_dark += 1;
                }
            }
        }
    }
    if rem_total < (total / 10).max(40)
        || (rem_chroma as f32 / rem_total as f32) < 0.50
        || (rem_dark as f32 / rem_total as f32) > 0.06
    {
        return (src.clone(), 0.0);
    }

    let mut out = src.clone();
    for y in 0..h {
        for x in 0..w {
            let idx = (y * w + x) as usize;
            if removed[idx] {
                out.put_pixel(x, y, Rgba([0, 0, 0, 0]));
            }
        }
    }
    (out, ratio)
}

/// Apply a subtle 2px contrast halo behind thin wordmark/glyph strokes so they stay legible
/// on opposing wallpapers through the translucent 22% Lucent plate.
fn add_subtle_halo(glyph: &mut RgbaImage, halo_rgb: [u8; 3], strength: f32) {
    let (w, h) = glyph.dimensions();
    let src = glyph.clone();
    for y in 0..h {
        for x in 0..w {
            let cur = src.get_pixel(x, y).0;
            if cur[3] >= 220 {
                continue;
            }
            let mut max_nb = 0u8;
            for dy in -2i32..=2 {
                for dx in -2i32..=2 {
                    if dx * dx + dy * dy > 5 { continue; }
                    let nx = x as i32 + dx;
                    let ny = y as i32 + dy;
                    if nx >= 0 && nx < w as i32 && ny >= 0 && ny < h as i32 {
                        let na = src.get_pixel(nx as u32, ny as u32).0[3];
                        if na > max_nb { max_nb = na; }
                    }
                }
            }
            if max_nb >= 140 {
                let ha = ((max_nb as f32 / 255.0) * strength).clamp(0.0, 0.72);
                let ca = cur[3] as f32 / 255.0;
                let out_a = (ca + ha * (1.0 - ca)).clamp(0.0, 1.0);
                if out_a > 0.005 {
                    let r = (cur[0] as f32 * ca + halo_rgb[0] as f32 * ha * (1.0 - ca)) / out_a;
                    let g = (cur[1] as f32 * ca + halo_rgb[1] as f32 * ha * (1.0 - ca)) / out_a;
                    let b = (cur[2] as f32 * ca + halo_rgb[2] as f32 * ha * (1.0 - ca)) / out_a;
                    glyph.put_pixel(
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
        }
    }
}

/// Composite a glyph over a pure rimless Lucent squircle plate (`exp = 4.25`, zero extra border,
/// zero true blur).
pub fn compose_lucent_plate(
    glyph: &RgbaImage,
    plate_rgb: [u8; 3],
    plate_alpha: u8,
    size: u32,
) -> RgbaImage {
    let mut canvas = RgbaImage::new(size, size);
    let mask = squircle::mask(size, &squircle::Shape::default());
    for y in 0..size {
        for x in 0..size {
            let m = mask[(y * size + x) as usize] as f32 / 255.0;
            if m <= 0.001 {
                continue;
            }
            let out_a = ((plate_alpha as f32 / 255.0) * m).clamp(0.0, 1.0);
            canvas.put_pixel(
                x,
                y,
                Rgba([
                    plate_rgb[0],
                    plate_rgb[1],
                    plate_rgb[2],
                    (out_a * 255.0).round().clamp(0.0, 255.0) as u8,
                ]),
            );
        }
    }
    let scaled = if glyph.dimensions() == (size, size) {
        glyph.clone()
    } else {
        resize(glyph, size, size)
    };
    for y in 0..size {
        for x in 0..size {
            let sp = scaled.get_pixel(x, y).0;
            let sa = sp[3] as f32 / 255.0;
            if sa <= 0.001 {
                continue;
            }
            let dp = canvas.get_pixel(x, y).0;
            let da = dp[3] as f32 / 255.0;
            let out_a = (sa + da * (1.0 - sa)).clamp(0.0, 1.0);
            let r = (sp[0] as f32 * sa + dp[0] as f32 * da * (1.0 - sa)) / out_a.max(0.001);
            let g = (sp[1] as f32 * sa + dp[1] as f32 * da * (1.0 - sa)) / out_a.max(0.001);
            let b = (sp[2] as f32 * sa + dp[2] as f32 * da * (1.0 - sa)) / out_a.max(0.001);
            canvas.put_pixel(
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
    canvas
}

/// Process a real default/adaptive source image into a matching Light and Dark Lucent pair.
pub fn process_default_to_lucent_pair(
    src: &RgbaImage,
    light_plate: [u8; 4],
    dark_plate: [u8; 4],
    out_size: u32,
) -> LucentPairResult {
    // Preserve original aspect ratio when normalizing working resolution (never squash wide wordmarks).
    let work = if src.width() > 256 || src.height() > 256 {
        let scale = 256.0 / src.width().max(src.height()) as f32;
        let nw = ((src.width() as f32 * scale).round() as u32).max(1);
        let nh = ((src.height() as f32 * scale).round() as u32).max(1);
        resize(src, nw, nh)
    } else {
        src.clone()
    };

    let (stripped0, removed_bg_rgb, mut removed_ratio) = strip_uniform_full_bleed_bg(&work);
    let (stripped, inset_ratio) = if removed_bg_rgb.is_none() {
        strip_inset_white_plate(&stripped0)
    } else {
        (stripped0, 0.0)
    };
    removed_ratio += inset_ratio;
    let stats = match analyze_fg(&stripped) {
        Some(s) => s,
        None => {
            let empty = RgbaImage::new(out_size, out_size);
            return LucentPairResult {
                light: compose_lucent_plate(&empty, [light_plate[0], light_plate[1], light_plate[2]], light_plate[3], out_size),
                dark: compose_lucent_plate(&empty, [dark_plate[0], dark_plate[1], dark_plate[2]], dark_plate[3], out_size),
                glyph_class: "empty",
                removed_bg_ratio: removed_ratio,
                plate_removed_rgb: removed_bg_rgb,
            };
        }
    };

    let bw = (stats.bbox.2 - stats.bbox.0 + 1) as f32;
    let bh = (stats.bbox.3 - stats.bbox.1 + 1).max(1) as f32;
    let aspect = bw / bh;
    // Unified optical bbox scale: dense geometric blocks/diamonds/badges sit compactly
    // inside the squircle for generous, uniform breathing room across all 190 icons at 48px home.
    let target_ratio = if aspect >= 1.8 {
        0.88
    } else if stats.fill_in_bbox >= 0.78 {
        0.60
    } else if stats.fill_in_bbox >= 0.56 {
        0.56
    } else {
        0.66
    };
    let fitted = fit_glyph(&stripped, stats.bbox, out_size, target_ratio);
    let (w, h) = fitted.dimensions();

    // Determine general visual class from image statistics only.
    let plate_chroma = removed_bg_rgb
        .map(|rgb| rgb_chroma(rgb[0], rgb[1], rgb[2]))
        .unwrap_or(0.0);

    let glyph_class = if removed_bg_rgb.is_some() && plate_chroma >= 0.08 && stats.white_ratio >= 0.60 {
        "white_logo_on_brand_bg"
    } else if stats.white_ratio >= 0.65
        && stats.dark_ratio >= 0.04
        && stats.dark_ratio < 0.14
        && stats.chroma_ratio < 0.16
        && stats.has_chromatic_accent
    {
        "shaded_white_mascot"
    } else if stats.white_ratio >= 0.45
        && stats.dark_ratio >= 0.14
        && stats.chroma_ratio >= 0.10
    {
        "high_contrast_portrait"
    } else if stats.dark_ratio >= 0.65 && stats.chroma_ratio < 0.03 && stats.fill_in_bbox < 0.42 {
        "line_art_mascot"
    } else if stats.chroma_ratio < 0.05 && !stats.has_chromatic_accent {
        "mono_neutral"
    } else if (stats.chroma_ratio < 0.08 && stats.has_chromatic_accent)
        || (stats.dark_ratio >= 0.45 && stats.chroma_ratio < 0.24 && stats.has_chromatic_accent)
    {
        "mono_with_accent"
    } else if aspect >= 1.4
        && stats.chroma_ratio >= 0.16
        && stats.white_ratio >= 0.25
        && stats.fill_in_bbox < 0.55
    {
        "wordmark_outline_logo"
    } else {
        "chromatic_emblem"
    };

    let mut light_fg = fitted.clone();
    let mut dark_fg = fitted.clone();

    match glyph_class {
        "white_logo_on_brand_bg" => {
            // Preserve brand identity inside the glyph on Light (deepened brand hue + subtle halo).
            // On Dark, preserve saturated vivid brand hue (e.g. bright red >= 0.16 chroma) as luminous
            // color rather than washing it to flat white; otherwise crisp pure white with subtle rim.
            let brand = removed_bg_rgb.unwrap_or([220, 80, 20]);
            let (bl, ba, bb) = rgb_to_oklab(brand[0], brand[1], brand[2]);
            let bchroma = (ba * ba + bb * bb).sqrt();
            let target_l = bl.clamp(0.46, 0.62);
            let boost = 1.18f32;
            let light_brand = oklab_to_rgb(target_l, ba * boost, bb * boost);
            let dark_rgb = if bchroma >= 0.18 && ba > 0.12 {
                // Vivid red brand (distinct red dominance): preserve luminous saturated red in Dark.
                oklab_to_rgb((bl + 0.14).clamp(0.56, 0.66), ba * 1.12, bb * 1.12)
            } else {
                [255, 255, 255]
            };
            for y in 0..h {
                for x in 0..w {
                    let p = fitted.get_pixel(x, y).0;
                    if p[3] < 8 { continue; }
                    let (l, _, _) = rgb_to_oklab(p[0], p[1], p[2]);
                    if l >= 0.60 {
                        light_fg.put_pixel(x, y, Rgba([light_brand[0], light_brand[1], light_brand[2], p[3]]));
                        dark_fg.put_pixel(x, y, Rgba([dark_rgb[0], dark_rgb[1], dark_rgb[2], p[3]]));
                    }
                }
            }
            add_subtle_halo(&mut light_fg, [242, 244, 248], 0.54);
            add_subtle_halo(&mut dark_fg, [14, 16, 22], 0.30);
        }
        "shaded_white_mascot" => {
            // Light: soften white body into readable dark grey while keeping shading, eyes, and mouth.
            // Dark: keep crisp bright white body and vivid accents.
            for y in 0..h {
                for x in 0..w {
                    let p = fitted.get_pixel(x, y).0;
                    if p[3] < 8 { continue; }
                    let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
                    let c = (a * a + b * b).sqrt();
                    if c < 0.06 {
                        let mapped_l = if l >= 0.45 {
                            0.30 + ((l - 0.45) / 0.55) * 0.24
                        } else {
                            (l * 0.72).clamp(0.08, 0.30)
                        };
                        let lg = oklab_to_rgb(mapped_l, a * 0.4, b * 0.4);
                        light_fg.put_pixel(x, y, Rgba([lg[0], lg[1], lg[2], p[3]]));
                        if l >= 0.65 {
                            let dl = (0.86 + (l - 0.65) * 0.35).clamp(0.86, 0.99);
                            let dg = oklab_to_rgb(dl, a * 0.3, b * 0.3);
                            dark_fg.put_pixel(x, y, Rgba([dg[0], dg[1], dg[2], p[3]]));
                        }
                    }
                }
            }
        }
        "high_contrast_portrait" => {
            // Light: keep crisp bright white face (not muddy grey!) paired with ultra-sharp
            // deepened black ink + thin bold rim so details pop effortlessly on light glass.
            // Dark: keep crisp white face, sharp ink, and vivid chromatic accents intact.
            for y in 0..h {
                for x in 0..w {
                    let p = fitted.get_pixel(x, y).0;
                    if p[3] < 8 { continue; }
                    let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
                    if (a * a + b * b).sqrt() < 0.05 {
                        if l >= 0.78 {
                            light_fg.put_pixel(x, y, Rgba([250, 251, 253, p[3]]));
                        } else if l <= 0.42 {
                            light_fg.put_pixel(x, y, Rgba([8, 9, 12, p[3]]));
                        }
                    }
                }
            }
            add_subtle_halo(&mut light_fg, [14, 16, 20], 0.58);
        }
        "line_art_mascot" => {
            // Light: bold solid charcoal strokes (2-pass reinforced) for crisp 48px contrast.
            // Dark: bold solid pure white strokes (2-pass reinforced).
            for y in 0..h {
                for x in 0..w {
                    let p = fitted.get_pixel(x, y).0;
                    if p[3] < 8 { continue; }
                    let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
                    if (a * a + b * b).sqrt() < 0.05 && l <= 0.45 {
                        light_fg.put_pixel(x, y, Rgba([14, 16, 20, p[3]]));
                        dark_fg.put_pixel(x, y, Rgba([255, 255, 255, p[3]]));
                    }
                }
            }
            add_subtle_halo(&mut light_fg, [14, 16, 20], 0.78);
            add_subtle_halo(&mut light_fg, [242, 244, 248], 0.35);
            add_subtle_halo(&mut dark_fg, [255, 255, 255], 0.72);
            add_subtle_halo(&mut dark_fg, [12, 14, 18], 0.35);
        }
        "mono_neutral" | "mono_with_accent" => {
            // Neutral shapes flip cleanly: crisp charcoal on Light, crisp bright white on Dark.
            // Vivid chromatic accents stay untouched.
            for y in 0..h {
                for x in 0..w {
                    let p = fitted.get_pixel(x, y).0;
                    if p[3] < 8 { continue; }
                    let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
                    if (a * a + b * b).sqrt() < 0.06 {
                        let light_val = oklab_to_rgb(0.18 + (l * 0.06).min(0.06), 0.0, 0.0);
                        let dark_val = oklab_to_rgb(0.95 - ((1.0 - l) * 0.04).min(0.04), 0.0, 0.0);
                        light_fg.put_pixel(x, y, Rgba([light_val[0], light_val[1], light_val[2], p[3]]));
                        dark_fg.put_pixel(x, y, Rgba([dark_val[0], dark_val[1], dark_val[2], p[3]]));
                    }
                }
            }
        }
        "wordmark_outline_logo" => {
            // Light: darken white ink slightly with soft light-grey halo for dark-wallpaper legibility.
            // Dark: keep white crisp with subtle dark halo.
            for y in 0..h {
                for x in 0..w {
                    let p = fitted.get_pixel(x, y).0;
                    if p[3] < 8 { continue; }
                    let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
                    if (a * a + b * b).sqrt() < 0.05 && l >= 0.78 {
                        light_fg.put_pixel(x, y, Rgba([36, 40, 48, p[3]]));
                    }
                }
            }
            add_subtle_halo(&mut light_fg, [242, 244, 248], 0.52);
            add_subtle_halo(&mut dark_fg, [18, 20, 26], 0.35);
        }
        _ => {
            // Chromatic emblem / multi-color logo / banner + exposed white wordmark:
            // Preserve all brand colors and inner white emblem details faithfully.
            // Remove a single enclosed white pin hole inside a saturated ring so the
            // translucent Lucent plate shows cleanly through the pin center.
            // Only invert EXPOSED white neutral text sitting outside chromatic shapes (e.g. 'My').
            strip_enclosed_chromatic_pin_hole(&mut light_fg);
            strip_enclosed_chromatic_pin_hole(&mut dark_fg);
            let exposed = exposed_white_mask(&fitted);
            for y in 0..h {
                for x in 0..w {
                    let idx = (y * w + x) as usize;
                    let p = fitted.get_pixel(x, y).0;
                    if p[3] < 8 { continue; }
                    let (l, a, b) = rgb_to_oklab(p[0], p[1], p[2]);
                    let c = (a * a + b * b).sqrt();
                    if exposed[idx] {
                        light_fg.put_pixel(x, y, Rgba([30, 32, 38, p[3]]));
                        dark_fg.put_pixel(x, y, Rgba([248, 250, 252, p[3]]));
                    } else if c >= 0.07 && l > 0.78 {
                        // Slightly deepen very bright pastel colors on Light for crisp glass legibility.
                        let dl = (l * 0.88).clamp(0.55, 0.76);
                        let lr = oklab_to_rgb(dl, a * 1.08, b * 1.08);
                        light_fg.put_pixel(x, y, Rgba([lr[0], lr[1], lr[2], p[3]]));
                    } else if c >= 0.06 && l < 0.45 {
                        // Lift very dark chromatic glyphs (e.g. deep indigo/purple) on Dark glass
                        // so they stay crisp, vivid, and unmistakable at 48px home.
                        let dl = (0.68 + l * 0.24).clamp(0.68, 0.80);
                        let dr = oklab_to_rgb(dl, a * 1.32, b * 1.32);
                        dark_fg.put_pixel(x, y, Rgba([dr[0], dr[1], dr[2], p[3]]));
                    }
                }
            }
        }
    }

    LucentPairResult {
        light: compose_lucent_plate(&light_fg, [light_plate[0], light_plate[1], light_plate[2]], light_plate[3], out_size),
        dark: compose_lucent_plate(&dark_fg, [dark_plate[0], dark_plate[1], dark_plate[2]], dark_plate[3], out_size),
        glyph_class,
        removed_bg_ratio: removed_ratio,
        plate_removed_rgb: removed_bg_rgb,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn white_logo_on_orange_full_bleed_strips_plate_and_keeps_identity() {
        let mut img = RgbaImage::from_pixel(128, 128, Rgba([235, 100, 30, 255]));
        for y in 44..84 {
            for x in 28..100 {
                img.put_pixel(x, y, Rgba([255, 255, 255, 255]));
            }
        }
        let res = process_default_to_lucent_pair(&img, [242, 244, 248, 0x38], [0, 0, 0, 0x38], 128);
        assert_eq!(res.glyph_class, "white_logo_on_brand_bg");
        assert!(res.removed_bg_ratio > 0.45);
        // Plate corner inside squircle remains translucent (alpha ~0x38, never opaque orange/white).
        let p = res.light.get_pixel(24, 24).0;
        assert!(p[3] <= 0x45, "plate must stay translucent, got alpha {}", p[3]);
    }

    #[test]
    fn shaded_white_mascot_darkens_body_in_light_and_keeps_white_in_dark() {
        let mut img = RgbaImage::new(128, 128);
        for y in 24..104 {
            for x in 24..104 {
                img.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
        }
        // Chromatic eyes + dark mouth.
        for y in 52..62 {
            for x in 42..52 { img.put_pixel(x, y, Rgba([255, 69, 0, 255])); }
            for x in 76..86 { img.put_pixel(x, y, Rgba([255, 69, 0, 255])); }
        }
        for y in 74..82 {
            for x in 48..80 { img.put_pixel(x, y, Rgba([18, 20, 24, 255])); }
        }
        let res = process_default_to_lucent_pair(&img, [242, 244, 248, 0x38], [0, 0, 0, 0x38], 128);
        assert_eq!(res.glyph_class, "shaded_white_mascot");
        let light_body = res.light.get_pixel(64, 34).0;
        let dark_body = res.dark.get_pixel(64, 34).0;
        assert!(light_body[0] < 155, "light body should be softened dark grey, got {:?}", light_body);
        assert!(dark_body[0] > 215, "dark body should stay bright white, got {:?}", dark_body);
    }

    #[test]
    fn line_art_mascot_is_dark_on_light_and_white_on_dark() {
        let mut img = RgbaImage::new(128, 128);
        for i in 28..100 {
            for t in 0..4 {
                img.put_pixel(i, 28 + t, Rgba([10, 10, 12, 255]));
                img.put_pixel(i, 96 + t, Rgba([10, 10, 12, 255]));
                img.put_pixel(28 + t, i, Rgba([10, 10, 12, 255]));
                img.put_pixel(96 + t, i, Rgba([10, 10, 12, 255]));
            }
        }
        let res = process_default_to_lucent_pair(&img, [242, 244, 248, 0x38], [0, 0, 0, 0x38], 128);
        assert_eq!(res.glyph_class, "line_art_mascot");
    }

    #[test]
    fn no_partial_banner_removal_when_bottom_is_transparent() {
        let mut img = RgbaImage::new(128, 128);
        for y in 0..64 {
            for x in 0..128 {
                img.put_pixel(x, y, Rgba([248, 236, 23, 255]));
            }
        }
        for y in 76..108 {
            for x in 36..92 {
                img.put_pixel(x, y, Rgba([255, 255, 255, 255]));
            }
        }
        let res = process_default_to_lucent_pair(&img, [242, 244, 248, 0x38], [0, 0, 0, 0x38], 128);
        assert!(res.plate_removed_rgb.is_none(), "partial banner must NOT be stripped");
        let my_light = res.light.get_pixel(64, 92).0;
        assert!(my_light[0] < 90, "exposed white wordmark should invert dark on light plate, got {:?}", my_light);
    }

    #[test]
    fn dark_shapes_with_red_accent_invert_to_white_in_dark_mode() {
        let mut img = RgbaImage::new(128, 128);
        // Three dark neutral blocks + one red accent block (like a minimalist glyph grid).
        for y in 28..96 {
            for x in 24..54 { img.put_pixel(x, y, Rgba([18, 20, 24, 255])); }
            for x in 60..82 { img.put_pixel(x, y, Rgba([18, 20, 24, 255])); }
            for x in 88..108 { img.put_pixel(x, y, Rgba([18, 20, 24, 255])); }
        }
        for y in 28..52 {
            for x in 24..54 { img.put_pixel(x, y, Rgba([220, 28, 34, 255])); }
        }
        let res = process_default_to_lucent_pair(&img, [242, 244, 248, 0x38], [0, 0, 0, 0x38], 128);
        assert_eq!(res.glyph_class, "mono_with_accent");
        let dark_shape_in_dark = res.dark.get_pixel(70, 64).0;
        let red_dot_in_dark = res.dark.get_pixel(38, 40).0;
        assert!(dark_shape_in_dark[0] > 180, "neutral dark shapes must invert white in dark mode, got {:?}", dark_shape_in_dark);
        assert!(red_dot_in_dark[0] > 160 && red_dot_in_dark[1] < 80, "red accent must stay red, got {:?}", red_dot_in_dark);
    }

    #[test]
    fn three_corner_dark_bg_is_stripped_when_mascot_overlaps_corner() {
        let mut img = RgbaImage::from_pixel(128, 128, Rgba([6, 8, 10, 255]));
        // Mascot touching bottom-right corner.
        for y in 60..128 {
            for x in 60..128 { img.put_pixel(x, y, Rgba([248, 200, 32, 255])); }
        }
        let res = process_default_to_lucent_pair(&img, [242, 244, 248, 0x38], [0, 0, 0, 0x38], 128);
        assert!(res.removed_bg_ratio > 0.45, "dark full-bleed bg with 3 corners must be stripped, got {}", res.removed_bg_ratio);
        let plate_edge = res.light.get_pixel(64, 10).0;
        assert!(plate_edge[3] <= 0x45, "plate must remain translucent, got alpha {}", plate_edge[3]);
    }

    #[test]
    fn dark_chromatic_glyph_is_lifted_on_dark_plate() {
        let mut img = RgbaImage::new(128, 128);
        for y in 28..100 {
            for x in 28..100 {
                img.put_pixel(x, y, Rgba([58, 25, 107, 255]));
            }
        }
        let res = process_default_to_lucent_pair(&img, [242, 244, 248, 0x38], [0, 0, 0, 0x38], 128);
        let p = res.dark.get_pixel(64, 64).0;
        assert!(p[2] > 140 && p[0] > 90, "dark purple glyph must be lifted on dark glass, got {:?}", p);
    }

    #[test]
    fn vivid_red_brand_logo_stays_red_on_dark_plate() {
        let mut img = RgbaImage::from_pixel(128, 128, Rgba([223, 0, 0, 255]));
        for y in 44..84 {
            for x in 32..96 {
                img.put_pixel(x, y, Rgba([255, 255, 255, 255]));
            }
        }
        let res = process_default_to_lucent_pair(&img, [242, 244, 248, 0x38], [0, 0, 0, 0x38], 128);
        assert_eq!(res.glyph_class, "white_logo_on_brand_bg");
        let p = res.dark.get_pixel(64, 64).0;
        assert!(p[0] > 180 && p[1] < 120 && p[2] < 120, "vivid red brand must stay red on dark glass, got {:?}", p);
    }

    #[test]
    fn non_square_wordmark_preserves_exact_aspect_ratio() {
        let mut img = RgbaImage::new(400, 200);
        for y in 40..160 {
            for x in 20..380 {
                img.put_pixel(x, y, Rgba([220, 60, 120, 255]));
            }
        }
        let res = process_default_to_lucent_pair(&img, [242, 244, 248, 0x38], [0, 0, 0, 0x38], 128);
        // Tight bbox of colored pixels in output must remain wide (~3:1), never squashed to square.
        let mut mn_x = 128u32; let mut mx_x = 0u32;
        let mut mn_y = 128u32; let mut mx_y = 0u32;
        for y in 0..128 {
            for x in 0..128 {
                let p = res.light.get_pixel(x, y).0;
                if p[0] > 160 && p[1] < 120 {
                    if x < mn_x { mn_x = x; } if x > mx_x { mx_x = x; }
                    if y < mn_y { mn_y = y; } if y > mx_y { mx_y = y; }
                }
            }
        }
        let bw = (mx_x - mn_x + 1) as f32;
        let bh = (mx_y - mn_y + 1).max(1) as f32;
        assert!(bw / bh > 2.4, "wide wordmark must not be squashed, got ratio {}", bw / bh);
    }

    #[test]
    fn lucent_plate_has_no_extra_border_rim() {
        let empty = RgbaImage::new(128, 128);
        let light = compose_lucent_plate(&empty, [242, 244, 248], 0x38, 128);
        let dark = compose_lucent_plate(&empty, [0, 0, 0], 0x38, 128);
        // Every non-transparent plate pixel must stay at exact uniform alpha <= 0x38 (zero extra rim).
        for y in 0..128 {
            for x in 0..128 {
                let lp = light.get_pixel(x, y).0;
                let dp = dark.get_pixel(x, y).0;
                assert!(lp[3] <= 0x38, "light plate rim detected at ({x},{y}): alpha {}", lp[3]);
                assert!(dp[3] <= 0x38, "dark plate rim detected at ({x},{y}): alpha {}", dp[3]);
                if lp[3] > 0 {
                    assert_eq!([lp[0], lp[1], lp[2]], [242, 244, 248]);
                }
                if dp[3] > 0 {
                    assert_eq!([dp[0], dp[1], dp[2]], [0, 0, 0]);
                }
            }
        }
    }

    #[test]
    fn enclosed_chromatic_pin_hole_becomes_transparent() {
        let mut img = RgbaImage::new(96, 96);
        let cx = 48.0f32;
        let cy = 44.0f32;
        for y in 0..96 {
            for x in 0..96 {
                let dx = x as f32 - cx;
                let dy = y as f32 - cy;
                let d = (dx * dx + dy * dy).sqrt();
                if d <= 10.0 {
                    img.put_pixel(x, y, Rgba([255, 255, 255, 255]));
                } else if d <= 28.0 {
                    img.put_pixel(x, y, Rgba([26, 115, 232, 255]));
                }
            }
        }
        let res = process_default_to_lucent_pair(&img, [242, 244, 248, 0x38], [0, 0, 0, 0x38], 128);
        // Center of the pin must show the translucent Lucent plate (alpha == 0x38), not opaque white.
        let lp = res.light.get_pixel(64, 64).0;
        let dp = res.dark.get_pixel(64, 64).0;
        assert_eq!(lp[3], 0x38, "light pin center hole must be transparent, got {:?}", lp);
        assert_eq!(dp[3], 0x38, "dark pin center hole must be transparent, got {:?}", dp);
    }
}
