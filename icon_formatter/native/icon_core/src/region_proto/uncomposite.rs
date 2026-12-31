use image::{GrayImage, Rgba, RgbaImage};
use imageproc::contours::{find_contours, BorderType};
use super::color_math::*;

#[cfg(test)]
pub(crate) fn uncomposite_plate(img: &RgbaImage, shape_mask: &[f32], plate: [u8; 4]) -> (RgbaImage, Vec<bool>) {
    uncomposite_plate_with_tol(img, shape_mask, plate, 0.065)
}

pub(crate) fn uncomposite_plate_with_tol(
    img: &RgbaImage,
    shape_mask: &[f32],
    plate: [u8; 4],
    plate_tol: f32,
) -> (RgbaImage, Vec<bool>) {
    let (w, h) = img.dimensions();
    let total = (w * h) as usize;
    let mut fg = RgbaImage::new(w, h);
    let mut is_plate = vec![false; total];
    let mut labs = vec![(0.0f32, 0.0f32, 0.0f32); total];
    let mut chromas = vec![0.0f32; total];
    let p_lab = rgb_to_oklab(
        plate[0] as f32 / 255.0,
        plate[1] as f32 / 255.0,
        plate[2] as f32 / 255.0,
    );
    let (_, plate_chroma, _) = oklab_to_oklch(p_lab.0, p_lab.1, p_lab.2);
    let plate_is_neutral = plate_chroma < 0.055;

    // Precompute near-outer-edge mask in O(W*H) instead of a per-pixel 5x5 loop.
    let mut near_outer_mask = vec![false; total];
    let wf = w as f32 * 0.5;
    let hf = h as f32 * 0.5;
    let inv_wf = 1.0 / wf.max(1.0);
    let inv_hf = 1.0 / hf.max(1.0);
    for y in 0..h {
        let norm_dy = ((y as f32 + 0.5) - hf).abs() * inv_hf;
        for x in 0..w {
            let idx = (y * w + x) as usize;
            let mask_val = shape_mask[idx];
            let norm_dx = ((x as f32 + 0.5) - wf).abs() * inv_wf;
            if mask_val < 0.995 || norm_dx.max(norm_dy) >= 0.87 {
                near_outer_mask[idx] = true;
            }
        }
    }
    // 2-pass dilation of low-mask pixels (~2px radius)
    let low_mask: Vec<bool> = shape_mask.iter().map(|&m| m < 0.50).collect();
    for y in 0..h {
        let y0 = y.saturating_sub(2);
        let y1 = (y + 2).min(h - 1);
        for x in 0..w {
            let idx = (y * w + x) as usize;
            if near_outer_mask[idx] {
                continue;
            }
            let x0 = x.saturating_sub(2);
            let x1 = (x + 2).min(w - 1);
            'chk: for ny in y0..=y1 {
                let row = (ny * w) as usize;
                if low_mask[row + x0 as usize] || low_mask[row + x1 as usize] {
                    near_outer_mask[idx] = true;
                    break 'chk;
                }
            }
        }
    }

    for y in 0..h {
        for x in 0..w {
            let idx = (y * w + x) as usize;
            let p = *img.get_pixel(x, y);
            if p[3] <= 8 {
                is_plate[idx] = true;
                fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                continue;
            }
            let lab = rgb_to_oklab(p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0);
            let (_, c_pix, _) = oklab_to_oklch(lab.0, lab.1, lab.2);
            labs[idx] = lab;
            chromas[idx] = c_pix;
            let dist = oklab_dist(lab, p_lab);
            let mask_val = shape_mask[idx];
            let alpha_close = (p[3] as i32 - plate[3] as i32).abs() <= 38;

            // Strip dark/neutral bevel slivers along the outer squircle rim.
            if near_outer_mask[idx] && c_pix < 0.07 && (dist < 0.24 || lab.0 < 0.48) {
                is_plate[idx] = true;
                fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                continue;
            }
            // Outer squircle anti-aliasing shell of the dark plate.
            if mask_val < 0.88 && dist < 0.14 {
                is_plate[idx] = true;
                fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                continue;
            }
            // Clear translucent plate pixel directly (handles real N-Studio glass plates like A=57).
            if plate[3] < 220 && p[3] <= plate[3].saturating_add(24) && dist < plate_tol.max(0.10) {
                is_plate[idx] = true;
                fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                continue;
            }
            // Clear plate pixel if it matches the plate color closely.
            if mask_val >= 0.05 && dist < 0.036 && (alpha_close || p[3] < 245) {
                is_plate[idx] = true;
                fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                continue;
            }
            // Anti-aliased boundary pixel blending plate and subject.
            if dist < 0.12 && alpha_close && p[3] <= plate[3].saturating_add(24) {
                let t = ((dist - 0.030) / 0.090).clamp(0.0, 1.0);
                let out_a = (t * 255.0).round() as u8;
                if out_a <= 12 {
                    is_plate[idx] = true;
                    fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                    continue;
                }
                let inv = 1.0 / t.max(0.20);
                let ur = (plate[0] as f32 + (p[0] as f32 - plate[0] as f32) * inv)
                    .round()
                    .clamp(0.0, 255.0) as u8;
                let ug = (plate[1] as f32 + (p[1] as f32 - plate[1] as f32) * inv)
                    .round()
                    .clamp(0.0, 255.0) as u8;
                let ub = (plate[2] as f32 + (p[2] as f32 - plate[2] as f32) * inv)
                    .round()
                    .clamp(0.0, 255.0) as u8;
                fg.put_pixel(x, y, Rgba([ur, ug, ub, out_a]));
                continue;
            }

            let out_a = if plate[3] < 220 && p[3] > plate[3].saturating_add(24) && p[3] < 245 {
                let denom = (255.0 - plate[3] as f32).max(1.0);
                (((p[3] as f32 - plate[3] as f32) / denom).clamp(0.0, 1.0) * 255.0)
                    .round()
                    .clamp(0.0, 255.0) as u8
            } else if p[3] >= plate[3].saturating_add(12) {
                255
            } else {
                p[3]
            };
            fg.put_pixel(x, y, Rgba([p[0], p[1], p[2], out_a]));
        }
    }

    // C2: Perimeter-seeded flood fill for opaque neutral dark/grey outer plates
    // (fixes fallback icons without foreground: Authenticator Oracle, BTL-link,
    // OpenCode, Antigravity, Muse, MyFRITZ!, Obsidian, Overcast, Reflux Player).
    if plate_is_neutral {
        let mut visited = vec![false; total];
        let mut stack = Vec::new();
    for y in 0..h {
            for x in 0..w {
                let idx = (y * w + x) as usize;
                if shape_mask[idx] < 0.96 || is_plate[idx] {
                    if is_plate[idx] {
                        visited[idx] = true;
                        stack.push((x, y));
                    } else if chromas[idx] < 0.05 && oklab_dist(labs[idx], p_lab) <= plate_tol {
                        visited[idx] = true;
                        is_plate[idx] = true;
                        fg.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                        stack.push((x, y));
                    }
                }
            }
        }
        while let Some((x, y)) = stack.pop() {
            for (nx, ny) in [
                (x.wrapping_sub(1), y),
                (x + 1, y),
                (x, y.wrapping_sub(1)),
                (x, y + 1),
            ] {
                if nx < w && ny < h {
                    let ni = (ny * w + nx) as usize;
                    if visited[ni] {
                        continue;
                    }
                    visited[ni] = true;
                    if is_plate[ni] {
                        stack.push((nx, ny));
                    } else {
                        let p = img.get_pixel(nx, ny);
                        let is_trans_plate = p[3] <= plate[3].saturating_add(24)
                            && chromas[ni] < 0.06
                            && oklab_dist(labs[ni], p_lab) <= plate_tol.max(0.12);
                        let is_opaque_plate = p[3] >= 12
                            && chromas[ni] < 0.05
                            && oklab_dist(labs[ni], p_lab) <= plate_tol;
                        if is_trans_plate || is_opaque_plate {
                            is_plate[ni] = true;
                            fg.put_pixel(nx, ny, Rgba([0, 0, 0, 0]));
                            stack.push((nx, ny));
                        }
                    }
                }
            }
        }
    }

    (fg, is_plate)
}

// ---------------------------------------------------------------------------
// Stage 3: Region Graph Builder (quantized buckets + connected components + contour holes)
// ---------------------------------------------------------------------------

/// Quantize foreground pixels into coarse perceptual buckets so connected
/// components naturally split neutral regions (white note in TikTok, white head
/// in Reddit) from chromatic accents (cyan/pink edges, orange eyes).
pub(crate) fn pixel_bucket(r: u8, g: u8, b: u8, a: u8) -> u8 {
    if a < 24 {
        return 0; // transparent / plate
    }
    let (l, ab_a, ab_b) = rgb_to_oklab(r as f32 / 255.0, g as f32 / 255.0, b as f32 / 255.0);
    let (_, c, h) = oklab_to_oklch(l, ab_a, ab_b);
    if c < 0.055 || (l >= 0.88 && c < 0.080 && !(50.0..=120.0).contains(&h)) {
        // Neutral buckets by lightness (keeps pastel yellows/blues chromatic like Overcast & WallpaperExport)
        if l >= 0.72 {
            1 // neutral light (white/near-white)
        } else if l <= 0.34 {
            2 // neutral dark (black/near-black)
        } else {
            3 // neutral mid (grey)
        }
    } else {
        // 6 chromatic hue sectors (60 deg each) => buckets 4..=9
        let sector = ((h / 60.0).floor() as u8) % 6;
        4 + sector
    }
}

pub(crate) fn is_neutral_bucket(b: u8) -> bool {
    matches!(b, 1..=3)
}

pub(crate) fn is_chromatic_bucket(b: u8) -> bool {
    b >= 4
}

pub(crate) fn mark_outer_connected_plate(is_plate: &[bool], w: u32, h: u32) -> Vec<bool> {
    let mut outer = vec![false; (w * h) as usize];
    let mut stack = Vec::new();
    for x in 0..w {
        let top = x as usize;
        let bot = ((h - 1) * w + x) as usize;
        if is_plate[top] && !outer[top] {
            outer[top] = true;
            stack.push((x, 0));
        }
        if is_plate[bot] && !outer[bot] {
            outer[bot] = true;
            stack.push((x, h - 1));
        }
    }
    for y in 0..h {
        let left = (y * w) as usize;
        let right = (y * w + w - 1) as usize;
        if is_plate[left] && !outer[left] {
            outer[left] = true;
            stack.push((0, y));
        }
        if is_plate[right] && !outer[right] {
            outer[right] = true;
            stack.push((w - 1, y));
        }
    }
    while let Some((x, y)) = stack.pop() {
        for (nx, ny) in [
            (x.wrapping_sub(1), y),
            (x + 1, y),
            (x, y.wrapping_sub(1)),
            (x, y + 1),
        ] {
            if nx < w && ny < h {
                let ni = (ny * w + nx) as usize;
                if is_plate[ni] && !outer[ni] {
                    outer[ni] = true;
                    stack.push((nx, ny));
                }
            }
        }
    }
    outer
}

/// Detect closed interior holes via `imageproc::contours::find_contours` using a flat bitmask.
pub(crate) fn detect_contour_holes(fg: &RgbaImage) -> Vec<bool> {
    let (w, h) = fg.dimensions();
    let mut bin = GrayImage::new(w, h);
    for y in 0..h {
        for x in 0..w {
            let a = fg.get_pixel(x, y)[3];
            bin.put_pixel(x, y, image::Luma([if a >= 40 { 255 } else { 0 }]));
        }
    }
    let contours = find_contours::<i32>(&bin);
    let mut hole_seeds = vec![false; (w * h) as usize];
    for c in &contours {
        if c.border_type == BorderType::Hole && c.points.len() >= 6 {
            for pt in &c.points {
                if pt.x >= 0 && pt.y >= 0 && (pt.x as u32) < w && (pt.y as u32) < h {
                    hole_seeds[(pt.y as u32 * w + pt.x as u32) as usize] = true;
                }
            }
        }
    }
    hole_seeds
}

/// Remove dark/light plate fringe contamination from foreground pixels within 2px of
/// `outer_plate_mask` without eroding thin strokes or losing smooth anti-aliasing.
pub fn decontaminate_fringe(fg: &mut RgbaImage, outer_plate_mask: &[bool], plate: [u8; 4]) {
    let (w, h) = fg.dimensions();
    let src = fg.clone();
    let p_rgb = [plate[0] as f32, plate[1] as f32, plate[2] as f32];

    for y in 0..h {
        for x in 0..w {
            let idx = (y * w + x) as usize;
            let p = *src.get_pixel(x, y);
            if p[3] < 16 || outer_plate_mask[idx] {
                continue;
            }
            // Only process pixels within distance 2px of the outer plate.
            let mut near_plate = false;
            'np: for dy in -2i32..=2 {
                for dx in -2i32..=2 {
                    if dx == 0 && dy == 0 {
                        continue;
                    }
                    let nx = x as i32 + dx;
                    let ny = y as i32 + dy;
                    if nx >= 0 && ny >= 0 && (nx as u32) < w && (ny as u32) < h {
                        if outer_plate_mask[(ny as u32 * w + nx as u32) as usize] {
                            near_plate = true;
                            break 'np;
                        }
                    }
                }
            }
            if !near_plate {
                continue;
            }

            let (pl, pa, pb) = rgb_to_oklab(
                p[0] as f32 / 255.0,
                p[1] as f32 / 255.0,
                p[2] as f32 / 255.0,
            );
            let (_, pc, _) = oklab_to_oklch(pl, pa, pb);

            // Never decontaminate bright neutral pixels (TikTok white note, Copilot '365' badge,
            // KFC white face) or intentional crisp black text next to white (KFC / 365).
            if pc < 0.055 && pl > 0.60 {
                continue;
            }
            if pl < 0.14 {
                let mut near_white = false;
                'nw: for dy in -2i32..=2 {
                    for dx in -2i32..=2 {
                        let nx = x as i32 + dx;
                        let ny = y as i32 + dy;
                        if nx >= 0 && ny >= 0 && (nx as u32) < w && (ny as u32) < h {
                            let np = *src.get_pixel(nx as u32, ny as u32);
                            if np[3] >= 200 && np[0] > 210 && np[1] > 210 && np[2] > 210 {
                                near_white = true;
                                break 'nw;
                            }
                        }
                    }
                }
                if near_white {
                    continue;
                }
            }

            // Search within 2px for the cleanest opaque CHROMATIC interior pixel only.
            let mut best: Option<([u8; 3], f32)> = None;
            for dy in -2i32..=2 {
                for dx in -2i32..=2 {
                    if dx == 0 && dy == 0 {
                        continue;
                    }
                    let nx = x as i32 + dx;
                    let ny = y as i32 + dy;
                    if nx < 0 || ny < 0 || (nx as u32) >= w || (ny as u32) >= h {
                        continue;
                    }
                    let np = *src.get_pixel(nx as u32, ny as u32);
                    if np[3] < 220 {
                        continue;
                    }
                    let (nl, na, nb) = rgb_to_oklab(
                        np[0] as f32 / 255.0,
                        np[1] as f32 / 255.0,
                        np[2] as f32 / 255.0,
                    );
                    let (_, nc, _) = oklab_to_oklch(nl, na, nb);
                    if nc < 0.065 || pl >= nl - 0.08 {
                        continue;
                    }
                    let score = (nl - pl).max(0.0) + (nc - pc).max(0.0) * 1.4;
                    if best.map(|(_, s)| score > s).unwrap_or(true) {
                        best = Some(([np[0], np[1], np[2]], score));
                    }
                }
            }

            if let Some((inner, _)) = best {
                let d_vec = [
                    inner[0] as f32 - p_rgb[0],
                    inner[1] as f32 - p_rgb[1],
                    inner[2] as f32 - p_rgb[2],
                ];
                let norm2 = d_vec[0] * d_vec[0] + d_vec[1] * d_vec[1] + d_vec[2] * d_vec[2];
                if norm2 < 25.0 {
                    continue;
                }
                let q_vec = [
                    p[0] as f32 - p_rgb[0],
                    p[1] as f32 - p_rgb[1],
                    p[2] as f32 - p_rgb[2],
                ];
                let t = ((q_vec[0] * d_vec[0] + q_vec[1] * d_vec[1] + q_vec[2] * d_vec[2]) / norm2)
                    .clamp(0.0, 1.0);
                let ex = q_vec[0] - t * d_vec[0];
                let ey = q_vec[1] - t * d_vec[1];
                let ez = q_vec[2] - t * d_vec[2];
                let err = (ex * ex + ey * ey + ez * ez).sqrt();
                if err < 38.0 {
                    let out_a = ((p[3] as f32 / 255.0) * t.clamp(0.15, 1.0) * 255.0)
                        .round()
                        .clamp(0.0, 255.0) as u8;
                    fg.put_pixel(x, y, Rgba([inner[0], inner[1], inner[2], out_a]));
                }
            }
        }
    }
}
