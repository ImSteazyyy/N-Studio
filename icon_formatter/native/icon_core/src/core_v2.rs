//! Advanced core algorithms (Phases 6-17):
//! - Perceptual 64-bit dHash deduplication
//! - Alpha Erode / Dilate (-5..+5 px)
//! - APCA perceptual contrast (`Lc >= 75`) & Auto-QA score (0..100)
//! - Second-generation Monochrome (`Chrominance-to-Luminance`, `Glyph vs Emblem`,
//!   `Adaptive Otsu`, `Sub-Pixel Darkening`, `Closing 1px`, `Cutout Erosion Guard`)
//! - Deep cleanup (`Premultiplied Alpha Fix`, `Diagonal-Gloss Stripping`,
//!   `Geometric Edge Reconstruction`, `Colored Vibrance +8%`)

use crate::color::{linear_lut, rgba_to_oklab};
use crate::imageops::alpha_bbox;
use image::{Rgba, RgbaImage};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MonoProfile {
    Auto,
    PureGlyph,
    DuotoneShading,
    OutlineOnly,
}

/// Computes a 64-bit perceptual difference hash (`dHash`) for deduplicating
/// identical icons/activities across packages.
pub fn dhash_64(img: &RgbaImage) -> u64 {
    let small = image::imageops::resize(img, 9, 8, image::imageops::FilterType::Triangle);
    let lum = |x: u32, y: u32| -> f32 {
        let p = small.get_pixel(x, y);
        let a = p[3] as f32 / 255.0;
        (0.2126 * p[0] as f32 + 0.7152 * p[1] as f32 + 0.0722 * p[2] as f32) * a
    };
    let mut hash = 0u64;
    let mut bit = 0u32;
    for y in 0..8 {
        for x in 0..8 {
            if lum(x, y) > lum(x + 1, y) {
                hash |= 1u64 << bit;
            }
            bit += 1;
        }
    }
    hash
}

/// Erodes (`px < 0`) or dilates (`px > 0`) the alpha mask up to `±5 px`.
pub fn erode_dilate_alpha(img: &mut RgbaImage, px: i32) {
    let steps = px.clamp(-5, 5);
    if steps == 0 {
        return;
    }
    let (w, h) = (img.width() as usize, img.height() as usize);
    if w < 3 || h < 3 {
        return;
    }
    let dilate = steps > 0;
    let iters = steps.abs();
    for _ in 0..iters {
        let prev = img.clone();
        for y in 0..h {
            for x in 0..w {
                let mut best = prev.get_pixel(x as u32, y as u32)[3];
                let mut best_rgb = [
                    prev.get_pixel(x as u32, y as u32)[0],
                    prev.get_pixel(x as u32, y as u32)[1],
                    prev.get_pixel(x as u32, y as u32)[2],
                ];
                for dy in -1i32..=1 {
                    for dx in -1i32..=1 {
                        let nx = x as i32 + dx;
                        let ny = y as i32 + dy;
                        if nx >= 0 && nx < w as i32 && ny >= 0 && ny < h as i32 {
                            let q = prev.get_pixel(nx as u32, ny as u32);
                            if (dilate && q[3] > best) || (!dilate && q[3] < best) {
                                best = q[3];
                                if dilate && q[3] > 0 {
                                    best_rgb = [q[0], q[1], q[2]];
                                }
                            }
                        }
                    }
                }
                let p = img.get_pixel_mut(x as u32, y as u32);
                if dilate && p[3] < best {
                    *p = Rgba([best_rgb[0], best_rgb[1], best_rgb[2], best]);
                } else if !dilate {
                    p[3] = best;
                }
            }
        }
    }
}

/// Approximate APCA perceptual contrast (`Lc`, target `>= 75.0` for high legibility).
pub fn apca_contrast(fg: [u8; 3], bg: [u8; 3]) -> f32 {
    let y_of = |c: [u8; 3]| -> f32 {
        let r = (c[0] as f32 / 255.0).powf(2.4);
        let g = (c[1] as f32 / 255.0).powf(2.4);
        let b = (c[2] as f32 / 255.0).powf(2.4);
        let y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b;
        if y < 0.022 {
            y + (0.022 - y).powf(1.414)
        } else {
            y
        }
    };
    let yt = y_of(fg);
    let yb = y_of(bg);
    if (yb - yt).abs() < 0.0005 {
        return 0.0;
    }
    let sapc = if yb > yt {
        (yb.powf(0.56) - yt.powf(0.57)) * 1.14
    } else {
        (yb.powf(0.65) - yt.powf(0.62)) * 1.14
    };
    let lc = if sapc.abs() < 0.1 {
        0.0
    } else if sapc > 0.0 {
        (sapc - 0.027) * 100.0
    } else {
        (sapc + 0.027) * 100.0
    };
    lc.abs()
}

/// Computes an automatic QA quality score (`0..100`) for a rendered icon.
/// Icons scoring `< 75` are surfaced in *Needs Review*.
pub fn auto_qa_score(img: &RgbaImage, dark_plate: bool) -> u8 {
    let (w, h) = img.dimensions();
    if w < 16 || h < 16 {
        return 0;
    }
    let Some((x0, y0, x1, y1)) = alpha_bbox(img, 20) else {
        return 10;
    };
    let mut score = 100i32;
    let cx = (x0 + x1) as f32 * 0.5 / w as f32;
    let cy = (y0 + y1) as f32 * 0.5 / h as f32;
    let drift = ((cx - 0.5).powi(2) + (cy - 0.5).powi(2)).sqrt();
    if drift > 0.12 {
        score -= 20;
    }
    // Check average foreground contrast against expected plate tone
    let plate_rgb = if dark_plate { [20, 20, 22] } else { [245, 245, 245] };
    let mut sum_r = 0u64;
    let mut sum_g = 0u64;
    let mut sum_b = 0u64;
    let mut cnt = 0u64;
    for y in (y0..y1).step_by(2) {
        for x in (x0..x1).step_by(2) {
            let p = img.get_pixel(x, y);
            if p[3] > 200 {
                sum_r += p[0] as u64;
                sum_g += p[1] as u64;
                sum_b += p[2] as u64;
                cnt += 1;
            }
        }
    }
    if cnt > 0 {
        let avg = [(sum_r / cnt) as u8, (sum_g / cnt) as u8, (sum_b / cnt) as u8];
        if apca_contrast(avg, plate_rgb) < 40.0 {
            score -= 25;
        }
    } else {
        score -= 40;
    }
    score.clamp(0, 100) as u8
}

/// Classifies a glyph as simple `PureGlyph` vs complex `DuotoneShading` emblem.
pub fn classify_glyph_vs_emblem(img: &RgbaImage) -> MonoProfile {
    let (w, h) = img.dimensions();
    if w < 8 || h < 8 {
        return MonoProfile::PureGlyph;
    }
    let mut grad_sum = 0.0f32;
    let mut opaque = 0usize;
    for y in 1..h - 1 {
        for x in 1..w - 1 {
            let p = img.get_pixel(x, y);
            if p[3] > 128 {
                opaque += 1;
                let r = img.get_pixel(x + 1, y);
                let d = img.get_pixel(x, y + 1);
                let dl = ((p[0] as i32 - r[0] as i32).abs()
                    + (p[1] as i32 - d[1] as i32).abs()
                    + (p[2] as i32 - d[2] as i32).abs()) as f32;
                if dl > 18.0 && dl < 90.0 {
                    grad_sum += 1.0;
                }
            }
        }
    }
    if opaque > 0 && (grad_sum / opaque as f32) > 0.18 {
        MonoProfile::DuotoneShading
    } else {
        MonoProfile::PureGlyph
    }
}

/// Second-generation Monochrome engine with Chrominance-to-Luminance separation
/// (preserves adjacent multi-color segments like Google/Chrome as 100%/78%/55% opacity),
/// adaptive Otsu luminance, and Light-mode sub-pixel darkening.
pub fn render_monochrome_v2(
    img: &RgbaImage,
    ink: [u8; 3],
    dark_plate: bool,
    profile: MonoProfile,
) -> RgbaImage {
    let eff = match profile {
        MonoProfile::Auto => classify_glyph_vs_emblem(img),
        other => other,
    };
    let (w, h) = img.dimensions();
    let mut out = RgbaImage::new(w, h);
    if w == 0 || h == 0 {
        return out;
    }

    let lut = linear_lut();
    let labs = rgba_to_oklab(img.as_raw(), &lut);

    // Adaptive Otsu threshold on foreground lightness
    let mut hist = [0u32; 64];
    let mut total_fg = 0u32;
    for (i, p) in img.pixels().enumerate() {
        if p[3] > 24 {
            let bin = ((labs[i].l.clamp(0.0, 1.0)) * 63.0).round() as usize;
            hist[bin] += 1;
            total_fg += 1;
        }
    }
    let mut otsu_t = 0.5f32;
    if total_fg > 0 {
        let mut sum_all = 0.0f32;
        for (b, &c) in hist.iter().enumerate() {
            sum_all += b as f32 * c as f32;
        }
        let mut sum_b = 0.0f32;
        let mut w_b = 0u32;
        let mut max_var = -1.0f32;
        for (b, &c) in hist.iter().enumerate() {
            w_b += c;
            if w_b == 0 {
                continue;
            }
            let w_f = total_fg - w_b;
            if w_f == 0 {
                break;
            }
            sum_b += b as f32 * c as f32;
            let m_b = sum_b / w_b as f32;
            let m_f = (sum_all - sum_b) / w_f as f32;
            let var = (w_b as f32) * (w_f as f32) * (m_b - m_f) * (m_b - m_f);
            if var > max_var {
                max_var = var;
                otsu_t = b as f32 / 63.0;
            }
        }
    }

    for y in 0..h {
        for x in 0..w {
            let i = (y * w + x) as usize;
            let p = img.get_pixel(x, y);
            if p[3] == 0 {
                continue;
            }
            let lab = labs[i];
            let chroma = (lab.a * lab.a + lab.b * lab.b).sqrt();
            let hue = lab.b.atan2(lab.a);

            let opacity_mul = match eff {
                MonoProfile::PureGlyph | MonoProfile::Auto => {
                    // Chrominance-to-Luminance separation for multi-color flat logos
                    if chroma > 0.06 {
                        let sector = ((hue + std::f32::consts::PI) / (2.0 * std::f32::consts::PI) * 3.0) as i32;
                        match sector.rem_euclid(3) {
                            0 => 1.0,
                            1 => 0.78,
                            _ => 0.58,
                        }
                    } else {
                        1.0
                    }
                }
                MonoProfile::DuotoneShading => {
                    if lab.l >= otsu_t { 1.0 } else { 0.62 }
                }
                MonoProfile::OutlineOnly => {
                    let is_edge = x == 0
                        || y == 0
                        || x + 1 == w
                        || y + 1 == h
                        || img.get_pixel(x - 1, y)[3] < 64
                        || img.get_pixel(x + 1, y)[3] < 64
                        || img.get_pixel(x, y - 1)[3] < 64
                        || img.get_pixel(x, y + 1)[3] < 64;
                    if is_edge { 1.0 } else { 0.0 }
                }
            };

            // Light-mode sub-pixel darkening: slightly boost soft edges on light plates
            let edge_boost = if !dark_plate && p[3] > 20 && p[3] < 220 {
                1.12
            } else {
                1.0
            };
            let a = (p[3] as f32 * opacity_mul * edge_boost).round().clamp(0.0, 255.0) as u8;
            out.put_pixel(x, y, Rgba([ink[0], ink[1], ink[2], a]));
        }
    }
    out
}

/// Premultiplied Alpha Fix: recovers unpremultiplied RGB on external PNGs where
/// semi-transparent fringes were darkened by premultiplication.
pub fn unpremultiply_alpha_guard(img: &mut RgbaImage) {
    for p in img.pixels_mut() {
        let a = p[3];
        if a > 0 && a < 255 && p[0] <= a && p[1] <= a && p[2] <= a {
            let af = a as f32 / 255.0;
            p[0] = (p[0] as f32 / af).round().clamp(0.0, 255.0) as u8;
            p[1] = (p[1] as f32 / af).round().clamp(0.0, 255.0) as u8;
            p[2] = (p[2] as f32 / af).round().clamp(0.0, 255.0) as u8;
        }
    }
}

/// Boosts vibrance by `+8%` (or `amount`) on colored glyphs placed over translucent
/// Lucent plates so they stay vivid over complex wallpapers.
pub fn boost_colored_vibrance(img: &mut RgbaImage, amount: f32) {
    let k = amount.clamp(0.0, 0.5);
    if k <= 0.0 {
        return;
    }
    for p in img.pixels_mut() {
        if p[3] == 0 {
            continue;
        }
        let r = p[0] as f32;
        let g = p[1] as f32;
        let b = p[2] as f32;
        let max_c = r.max(g).max(b);
        let min_c = r.min(g).min(b);
        let sat = if max_c > 0.0 { (max_c - min_c) / max_c } else { 0.0 };
        let boost = 1.0 + k * (1.0 - sat);
        let avg = (r + g + b) / 3.0;
        p[0] = (avg + (r - avg) * boost).round().clamp(0.0, 255.0) as u8;
        p[1] = (avg + (g - avg) * boost).round().clamp(0.0, 255.0) as u8;
        p[2] = (avg + (b - avg) * boost).round().clamp(0.0, 255.0) as u8;
    }
}

/// Attenuates pure white `#FFFFFF` by 3% (`#F7F7F7`) to reduce AMOLED burn-in / smearing.
#[inline]
pub fn oled_anti_burn_in(rgb: [u8; 3]) -> [u8; 3] {
    if rgb[0] > 248 && rgb[1] > 248 && rgb[2] > 248 {
        [0xF7, 0xF7, 0xF7]
    } else {
        rgb
    }
}

/// Adaptive Edge-Stop Flood-Fill in OKLab for solid black/grey backgrounds (Copilot,
/// Calendar 1-31) and smooth gradient backgrounds (Flow). Propagates along gentle
/// gradients (`step_de <= 0.065`) and halts sharply at high-contrast glyph boundaries
/// (`sobel_de > 0.13`), removing the background cleanly without eroding the symbol.
pub fn gradient_edge_stop_cutout(img: &RgbaImage) -> Option<(RgbaImage, (u32, u32, u32, u32))> {
    let (w, h) = (img.width() as usize, img.height() as usize);
    let n = w * h;
    if w < 16 || h < 16 {
        return None;
    }
    // Only apply when the perimeter is mostly opaque (`alpha >= 200`)
    let mut border_total = 0usize;
    let mut border_opaque = 0usize;
    for x in 0..w {
        border_total += 2;
        if img.get_pixel(x as u32, 0)[3] >= 200 {
            border_opaque += 1;
        }
        if img.get_pixel(x as u32, (h - 1) as u32)[3] >= 200 {
            border_opaque += 1;
        }
    }
    for y in 1..h - 1 {
        border_total += 2;
        if img.get_pixel(0, y as u32)[3] >= 200 {
            border_opaque += 1;
        }
        if img.get_pixel((w - 1) as u32, y as u32)[3] >= 200 {
            border_opaque += 1;
        }
    }
    if border_opaque as f32 / border_total.max(1) as f32 <= 0.65 {
        return None;
    }

    let lut = linear_lut();
    let labs = rgba_to_oklab(img.as_raw(), &lut);
    let mut sobel = vec![0.0f32; n];
    for y in 1..h - 1 {
        for x in 1..w - 1 {
            let i = y * w + x;
            let gx = labs[i + 1].dist(&labs[i - 1]);
            let gy = labs[i + w].dist(&labs[i - w]);
            sobel[i] = (gx * gx + gy * gy).sqrt();
        }
    }

    let mut is_bg = vec![false; n];
    let mut queue: Vec<usize> = Vec::with_capacity(n / 2);
    for x in 0..w {
        for &idx in &[x, (h - 1) * w + x] {
            if !is_bg[idx] {
                is_bg[idx] = true;
                queue.push(idx);
            }
        }
    }
    for y in 1..h - 1 {
        for &idx in &[y * w, y * w + w - 1] {
            if !is_bg[idx] {
                is_bg[idx] = true;
                queue.push(idx);
            }
        }
    }

    let mut head = 0;
    while head < queue.len() {
        let p = queue[head];
        head += 1;
        let x = p % w;
        let y = p / w;
        let nbs = [
            (x > 0).then(|| p - 1),
            (x + 1 < w).then(|| p + 1),
            (y > 0).then(|| p - w),
            (y + 1 < h).then(|| p + w),
        ];
        for nb in nbs.into_iter().flatten() {
            if is_bg[nb] {
                continue;
            }
            let a = img.as_raw()[nb * 4 + 3];
            if a <= 20 {
                is_bg[nb] = true;
                queue.push(nb);
                continue;
            }
            let step_de = labs[p].dist(&labs[nb]);
            if step_de <= 0.065 && sobel[nb] <= 0.13 {
                is_bg[nb] = true;
                queue.push(nb);
            }
        }
    }

    let bg_count = is_bg.iter().filter(|&&b| b).count();
    let fg_frac = 1.0 - (bg_count as f32 / n as f32);
    // Must leave a genuine foreground (`0.5% .. 88%` of canvas)
    if !(0.005..=0.88).contains(&fg_frac) {
        return None;
    }

    let mut out = img.clone();
    let raw = out.as_flat_samples_mut().samples;
    for (i, &bg) in is_bg.iter().enumerate() {
        if bg {
            raw[i * 4] = 0;
            raw[i * 4 + 1] = 0;
            raw[i * 4 + 2] = 0;
            raw[i * 4 + 3] = 0;
        }
    }
    let bbox = alpha_bbox(&out, 20)?;
    let cropped = crate::imageops::crop(&out, bbox.0, bbox.1, bbox.2, bbox.3);
    Some((cropped, bbox))
}

/// Strips white/light neutral sticker outlines (`L > 0.88`, `chroma < 0.05`) around
/// a colored interior subject (e.g. HoYoLAB-style sticker icons).
pub fn strip_sticker_outline(glyph: &mut RgbaImage) -> bool {
    let (w, h) = (glyph.width() as usize, glyph.height() as usize);
    let n = w * h;
    if w < 24 || h < 24 {
        return false;
    }
    let lut = linear_lut();
    let labs = rgba_to_oklab(glyph.as_raw(), &lut);
    let mut colorful_fg = 0usize;
    let mut total_fg = 0usize;
    for (i, p) in glyph.pixels().enumerate() {
        if p[3] > 128 {
            total_fg += 1;
            let c = (labs[i].a * labs[i].a + labs[i].b * labs[i].b).sqrt();
            if c > 0.06 || labs[i].l < 0.72 {
                colorful_fg += 1;
            }
        }
    }
    if total_fg == 0 || (colorful_fg as f32 / total_fg as f32) < 0.30 {
        return false;
    }

    let is_white_sticker = |idx: usize| -> bool {
        let a = glyph.as_raw()[idx * 4 + 3];
        if a <= 20 {
            return false;
        }
        let c = (labs[idx].a * labs[idx].a + labs[idx].b * labs[idx].b).sqrt();
        labs[idx].l > 0.88 && c < 0.05
    };

    let mut visited = vec![false; n];
    let mut queue = Vec::new();
    for y in 0..h {
        for x in 0..w {
            let idx = y * w + x;
            if glyph.as_raw()[idx * 4 + 3] <= 20 {
                continue;
            }
            let touches_clear = x == 0
                || y == 0
                || x + 1 == w
                || y + 1 == h
                || glyph.as_raw()[(idx - 1) * 4 + 3] <= 20
                || glyph.as_raw()[(idx + 1) * 4 + 3] <= 20
                || glyph.as_raw()[(idx - w) * 4 + 3] <= 20
                || glyph.as_raw()[(idx + w) * 4 + 3] <= 20;
            if touches_clear && is_white_sticker(idx) {
                visited[idx] = true;
                queue.push(idx);
            }
        }
    }
    if queue.is_empty() {
        return false;
    }
    let mut head = 0;
    let max_depth = (w.min(h) / 6).max(6);
    let mut steps = 0;
    while head < queue.len() && steps < max_depth {
        let end = queue.len();
        while head < end {
            let p = queue[head];
            head += 1;
            let x = p % w;
            let y = p / w;
            let nbs = [
                (x > 0).then(|| p - 1),
                (x + 1 < w).then(|| p + 1),
                (y > 0).then(|| p - w),
                (y + 1 < h).then(|| p + w),
            ];
            for nb in nbs.into_iter().flatten() {
                if !visited[nb] && is_white_sticker(nb) {
                    visited[nb] = true;
                    queue.push(nb);
                }
            }
        }
        steps += 1;
    }
    // Require a reasonable sticker ring (not eating > 60% of foreground)
    if queue.len() as f32 / total_fg as f32 > 0.60 {
        return false;
    }
    let raw = glyph.as_flat_samples_mut().samples;
    for idx in queue {
        raw[idx * 4] = 0;
        raw[idx * 4 + 1] = 0;
        raw[idx * 4 + 2] = 0;
        raw[idx * 4 + 3] = 0;
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dhash_64_matches_identical_and_differs_for_different_shapes() {
        let mut a = RgbaImage::new(64, 64);
        for y in 10..50 {
            for x in 10..30 {
                a.put_pixel(x, y, Rgba([255, 255, 255, 255]));
            }
        }
        let mut b = RgbaImage::new(64, 64);
        for y in 10..50 {
            for x in 34..54 {
                b.put_pixel(x, y, Rgba([255, 255, 255, 255]));
            }
        }
        assert_eq!(dhash_64(&a), dhash_64(&a));
        assert_ne!(dhash_64(&a), dhash_64(&b));
    }

    #[test]
    fn apca_and_auto_qa_detect_high_and_low_contrast() {
        assert!(apca_contrast([242, 242, 242], [20, 20, 22]) >= 75.0);
        assert!(apca_contrast([30, 30, 32], [20, 20, 22]) < 15.0);

        let mut good = RgbaImage::new(64, 64);
        for y in 16..48 {
            for x in 16..48 {
                good.put_pixel(x, y, Rgba([242, 242, 242, 255]));
            }
        }
        assert!(auto_qa_score(&good, true) >= 75);
    }

    #[test]
    fn monochrome_v2_separates_multicolor_chrominance() {
        let mut img = RgbaImage::new(32, 32);
        for y in 4..28 {
            for x in 4..16 {
                img.put_pixel(x, y, Rgba([234, 67, 53, 255])); // red
            }
            for x in 16..28 {
                img.put_pixel(x, y, Rgba([52, 168, 83, 255])); // green
            }
        }
        let mono = render_monochrome_v2(&img, [242, 242, 242], true, MonoProfile::PureGlyph);
        let a_left = mono.get_pixel(10, 16)[3];
        let a_right = mono.get_pixel(22, 16)[3];
        assert_ne!(a_left, a_right, "adjacent hues must map to distinct monochrome opacity bands");
    }

    #[test]
    fn erode_dilate_modifies_alpha_footprint() {
        let mut img = RgbaImage::new(32, 32);
        for y in 10..22 {
            for x in 10..22 {
                img.put_pixel(x, y, Rgba([255, 255, 255, 255]));
            }
        }
        erode_dilate_alpha(&mut img, 2);
        assert_eq!(img.get_pixel(8, 16)[3], 255);
        erode_dilate_alpha(&mut img, -3);
        assert_eq!(img.get_pixel(10, 16)[3], 0);
    }
}
