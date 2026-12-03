//! Edge-aware Icon Enhancer (`Off / Subtle / Crisp`), sub-pixel alpha smoothing
//! without hallucinations, and edge-case cleanup (dual-app corner badges).

use crate::effects::unsharp;
use image::{Rgba, RgbaImage};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EnhanceMode {
    Off,
    Subtle,
    Crisp,
}

impl EnhanceMode {
    pub fn from_sharpen(sharpen: f32) -> Self {
        if sharpen <= 0.01 {
            Self::Off
        } else if sharpen <= 0.45 {
            Self::Subtle
        } else {
            Self::Crisp
        }
    }
}

/// Edge-aware 2x upscaling for low-resolution icon sources (`< 256 px`).
/// Preserves hard icon edges without introducing ringing or blur.
pub fn upscale_edge_aware_2x(img: &RgbaImage) -> RgbaImage {
    let (w, h) = img.dimensions();
    if w == 0 || h == 0 {
        return img.clone();
    }
    let nw = w * 2;
    let nh = h * 2;
    let mut out = RgbaImage::new(nw, nh);

    let sample = |x: i32, y: i32| -> [f32; 4] {
        let cx = x.clamp(0, w as i32 - 1) as u32;
        let cy = y.clamp(0, h as i32 - 1) as u32;
        let p = img.get_pixel(cx, cy);
        [p[0] as f32, p[1] as f32, p[2] as f32, p[3] as f32]
    };

    let lum = |p: [f32; 4]| -> f32 { (0.2126 * p[0] + 0.7152 * p[1] + 0.0722 * p[2]) * (p[3] / 255.0) };

    for oy in 0..nh {
        for ox in 0..nw {
            let sx = (ox as f32 + 0.5) * 0.5 - 0.5;
            let sy = (oy as f32 + 0.5) * 0.5 - 0.5;
            let x0 = sx.floor() as i32;
            let y0 = sy.floor() as i32;
            let fx = (sx - x0 as f32).clamp(0.0, 1.0);
            let fy = (sy - y0 as f32).clamp(0.0, 1.0);

            let p00 = sample(x0, y0);
            let p10 = sample(x0 + 1, y0);
            let p01 = sample(x0, y0 + 1);
            let p11 = sample(x0 + 1, y0 + 1);

            // Edge-directed weights: reduce blending across high-contrast edges
            let gx = (lum(p10) - lum(p00)).abs() + (lum(p11) - lum(p01)).abs();
            let gy = (lum(p01) - lum(p00)).abs() + (lum(p11) - lum(p10)).abs();
            let sharpen_x = if gx > 35.0 { (fx - 0.5) * 1.45 + 0.5 } else { fx }.clamp(0.0, 1.0);
            let sharpen_y = if gy > 35.0 { (fy - 0.5) * 1.45 + 0.5 } else { fy }.clamp(0.0, 1.0);

            let mut acc = [0.0f32; 4];
            let weights = [
                (1.0 - sharpen_x) * (1.0 - sharpen_y),
                sharpen_x * (1.0 - sharpen_y),
                (1.0 - sharpen_x) * sharpen_y,
                sharpen_x * sharpen_y,
            ];
            let pts = [p00, p10, p01, p11];
            // Premultiplied interpolation for RGB to prevent dark fringes
            let mut w_sum = 0.0f32;
            for k in 0..4 {
                let a = pts[k][3] / 255.0;
                let wk = weights[k] * a;
                acc[0] += pts[k][0] * wk;
                acc[1] += pts[k][1] * wk;
                acc[2] += pts[k][2] * wk;
                acc[3] += pts[k][3] * weights[k];
                w_sum += wk;
            }
            let a_out = acc[3].round().clamp(0.0, 255.0) as u8;
            if a_out == 0 || w_sum <= 1e-5 {
                out.put_pixel(ox, oy, Rgba([0, 0, 0, 0]));
            } else {
                out.put_pixel(
                    ox,
                    oy,
                    Rgba([
                        (acc[0] / w_sum).round().clamp(0.0, 255.0) as u8,
                        (acc[1] / w_sum).round().clamp(0.0, 255.0) as u8,
                        (acc[2] / w_sum).round().clamp(0.0, 255.0) as u8,
                        a_out,
                    ]),
                );
            }
        }
    }
    out
}

/// Applies deterministic edge-aware enhancement without hallucinating details.
/// Automatically upscales sources smaller than 256px on either axis when active.
pub fn enhance_glyph(img: &RgbaImage, mode: EnhanceMode) -> RgbaImage {
    if mode == EnhanceMode::Off {
        return img.clone();
    }
    let mut work = if img.width() < 256 && img.height() < 256 {
        upscale_edge_aware_2x(img)
    } else {
        img.clone()
    };

    // Sub-pixel alpha contour smoothing (reduces stair-stepping without blurring interior)
    let (w, h) = work.dimensions();
    if w >= 4 && h >= 4 {
        let orig = work.clone();
        let blend = match mode {
            EnhanceMode::Off => 0.0,
            EnhanceMode::Subtle => 0.30,
            EnhanceMode::Crisp => 0.45,
        };
        for y in 1..h - 1 {
            for x in 1..w - 1 {
                let a = orig.get_pixel(x, y)[3];
                if a > 8 && a < 248 {
                    let avg = (orig.get_pixel(x - 1, y)[3] as f32
                        + orig.get_pixel(x + 1, y)[3] as f32
                        + orig.get_pixel(x, y - 1)[3] as f32
                        + orig.get_pixel(x, y + 1)[3] as f32)
                        * 0.25;
                    let na = (a as f32 * (1.0 - blend) + avg * blend).round().clamp(0.0, 255.0) as u8;
                    work.get_pixel_mut(x, y)[3] = na;
                }
            }
        }
    }

    let amount = match mode {
        EnhanceMode::Off => 0.0,
        EnhanceMode::Subtle => 0.28,
        EnhanceMode::Crisp => 0.60,
    };
    unsharp(&mut work, amount);
    work
}

/// Removes small disconnected dual-app / work-profile corner badges in the
/// bottom-right quadrant (area < 14% of total foreground).
pub fn strip_corner_badge(glyph: &mut RgbaImage) -> bool {
    let (w, h) = (glyph.width() as usize, glyph.height() as usize);
    let n = w * h;
    if w < 24 || h < 24 {
        return false;
    }
    let raw = glyph.as_flat_samples_mut().samples;
    let mut visited = vec![false; n];
    let mut queue = Vec::with_capacity(64);
    let mut comps: Vec<Vec<usize>> = Vec::new();
    let mut total_fg = 0usize;

    for start in 0..n {
        if visited[start] || raw[start * 4 + 3] <= 20 {
            continue;
        }
        visited[start] = true;
        queue.clear();
        queue.push(start);
        let mut comp = Vec::with_capacity(64);
        let mut head = 0;
        while head < queue.len() {
            let p = queue[head];
            head += 1;
            comp.push(p);
            let x = p % w;
            let y = p / w;
            let nbs = [
                (x > 0).then(|| p - 1),
                (x + 1 < w).then(|| p + 1),
                (y > 0).then(|| p - w),
                (y + 1 < h).then(|| p + w),
            ];
            for nb in nbs.into_iter().flatten() {
                if !visited[nb] && raw[nb * 4 + 3] > 20 {
                    visited[nb] = true;
                    queue.push(nb);
                }
            }
        }
        total_fg += comp.len();
        comps.push(comp);
    }

    if comps.len() <= 1 || total_fg == 0 {
        return false;
    }
    let br_x = (w as f32 * 0.62) as usize;
    let br_y = (h as f32 * 0.62) as usize;
    let mut removed = false;

    for comp in comps {
        if comp.len() as f32 / total_fg as f32 >= 0.14 {
            continue;
        }
        let mut min_x = w;
        let mut min_y = h;
        for &idx in &comp {
            min_x = min_x.min(idx % w);
            min_y = min_y.min(idx / w);
        }
        if min_x >= br_x && min_y >= br_y {
            for idx in comp {
                raw[idx * 4] = 0;
                raw[idx * 4 + 1] = 0;
                raw[idx * 4 + 2] = 0;
                raw[idx * 4 + 3] = 0;
            }
            removed = true;
        }
    }
    removed
}

/// Strips downward drop-shadow fringes (`15 <= alpha <= 70` in the bottom band
/// with no opaque body below) so centering is not biased upward.
pub fn strip_drop_shadow(glyph: &mut RgbaImage) -> bool {
    let (w, h) = glyph.dimensions();
    if w < 16 || h < 16 {
        return false;
    }
    let y_start = (h as f32 * 0.72) as u32;
    let mut changed = false;
    for x in 0..w {
        let mut seen_opaque_below = false;
        for y in (y_start..h).rev() {
            let p = glyph.get_pixel_mut(x, y);
            if p[3] > 180 {
                seen_opaque_below = true;
            } else if !seen_opaque_below && p[3] >= 15 && p[3] <= 70 {
                *p = Rgba([0, 0, 0, 0]);
                changed = true;
            }
        }
    }
    changed
}

/// White-on-Alpha & Black-on-Alpha Rescue: ensures pure-white glyphs on a light
/// plate become charcoal (`#121214`) and pure-black glyphs on a dark plate become
/// neutral white (`#F2F2F2`) so they never disappear against the plate.
pub fn rescue_extreme_polarity(glyph: &mut RgbaImage, dark_plate: bool) -> bool {
    let mut opaque = 0usize;
    let mut extreme_white = 0usize;
    let mut extreme_black = 0usize;
    for p in glyph.pixels() {
        if p[3] > 128 {
            opaque += 1;
            let lum = 0.2126 * p[0] as f32 + 0.7152 * p[1] as f32 + 0.0722 * p[2] as f32;
            if lum > 240.0 {
                extreme_white += 1;
            } else if lum < 20.0 {
                extreme_black += 1;
            }
        }
    }
    if opaque == 0 {
        return false;
    }
    let wf = extreme_white as f32 / opaque as f32;
    let bf = extreme_black as f32 / opaque as f32;
    if !dark_plate && wf > 0.90 {
        for p in glyph.pixels_mut() {
            if p[3] > 0 {
                *p = Rgba([0x12, 0x12, 0x14, p[3]]);
            }
        }
        return true;
    }
    if dark_plate && bf > 0.90 {
        for p in glyph.pixels_mut() {
            if p[3] > 0 {
                *p = Rgba([0xF2, 0xF2, 0xF2, p[3]]);
            }
        }
        return true;
    }
    false
}

/// Hairline Rescue: when strokes are ultra-thin (`edge / opaque > 0.72` and
/// coverage `< 14%`), applies a subtle 0.4 sub-pixel expansion so lines stay crisp.
pub fn rescue_hairlines(glyph: &mut RgbaImage) -> bool {
    let (w, h) = glyph.dimensions();
    if w < 16 || h < 16 {
        return false;
    }
    let mut opaque = 0usize;
    let mut edge = 0usize;
    for y in 1..h - 1 {
        for x in 1..w - 1 {
            if glyph.get_pixel(x, y)[3] > 128 {
                opaque += 1;
                if glyph.get_pixel(x - 1, y)[3] <= 128
                    || glyph.get_pixel(x + 1, y)[3] <= 128
                    || glyph.get_pixel(x, y - 1)[3] <= 128
                    || glyph.get_pixel(x, y + 1)[3] <= 128
                {
                    edge += 1;
                }
            }
        }
    }
    let total = (w * h) as f32;
    if opaque == 0 || (opaque as f32 / total) >= 0.14 || (edge as f32 / opaque as f32) <= 0.72 {
        return false;
    }
    let orig = glyph.clone();
    let mut changed = false;
    for y in 1..h - 1 {
        for x in 1..w - 1 {
            let p = orig.get_pixel(x, y);
            if p[3] >= 128 {
                continue;
            }
            let nbs = [
                orig.get_pixel(x - 1, y),
                orig.get_pixel(x + 1, y),
                orig.get_pixel(x, y - 1),
                orig.get_pixel(x, y + 1),
            ];
            if let Some(best) = nbs.iter().max_by_key(|q| q[3]) {
                if best[3] > 180 {
                    let na = (p[3] as f32 + (best[3] as f32 * 0.40)).round().clamp(0.0, 255.0) as u8;
                    glyph.put_pixel(x, y, Rgba([best[0], best[1], best[2], na]));
                    changed = true;
                }
            }
        }
    }
    changed
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn small_source_upscales_2x_and_keeps_sharp_edges() {
        let mut small = RgbaImage::new(64, 64);
        for y in 16..48 {
            for x in 16..48 {
                small.put_pixel(x, y, Rgba([220, 30, 30, 255]));
            }
        }
        let out = enhance_glyph(&small, EnhanceMode::Crisp);
        assert_eq!(out.dimensions(), (128, 128));
        assert_eq!(out.get_pixel(64, 64)[3], 255);
        assert_eq!(out.get_pixel(4, 4)[3], 0);
    }

    #[test]
    fn strip_corner_badge_removes_dual_app_badge_only() {
        let mut img = RgbaImage::new(100, 100);
        // Main icon in center
        for y in 15..75 {
            for x in 15..75 {
                img.put_pixel(x, y, Rgba([240, 240, 240, 255]));
            }
        }
        // Small dual-app badge in bottom-right corner
        for y in 76..92 {
            for x in 76..92 {
                img.put_pixel(x, y, Rgba([215, 25, 33, 255]));
            }
        }
        assert!(strip_corner_badge(&mut img));
        assert_eq!(img.get_pixel(84, 84)[3], 0, "corner badge should be removed");
        assert_eq!(img.get_pixel(45, 45)[3], 255, "main symbol must stay intact");
    }
}
