//! Two-tone "Nothing" glyph (the built-in presets "Nothing" and "Nothing round").
//!
//! The glyph becomes a flat two-colour mark: its neutral part is the ink
//! (#F2F2F2 on the black plate of the dark mode, #1C1C1C on the white plate of
//! the light mode) and its dominant chromatic area is the accent red #D71921.
//! Everything is computed in OKLab, so the result is deterministic.
//!
//! Rules:
//! * a pixel is chromatic when its OKLab chroma exceeds `CHROMA_MIN`;
//! * the dominant hue is the bin (12 hue sectors) with the largest alpha-weighted
//!   area among chromatic pixels; it must cover at least `MIN_RED_SHARE` of the
//!   glyph's opaque area, otherwise the glyph stays fully neutral;
//! * pixels of the dominant hue become red keeping their lightness relation to
//!   the cluster mean; every other pixel becomes neutral ink, by luminance;
//! * the alpha channel is never changed (anti-aliased edges are kept).

use image::{Rgba, RgbaImage};
use std::f32::consts::PI;

pub const ACCENT_RED: [u8; 3] = [0xD7, 0x19, 0x21];
/// Neutral ink on the black plate (dark mode).
pub const INK_DARK: [u8; 3] = [0xF2, 0xF2, 0xF2];
/// Neutral ink on the white plate (light mode).
pub const INK_LIGHT: [u8; 3] = [0x1C, 0x1C, 0x1C];

const CHROMA_MIN: f32 = 0.05;
const MIN_RED_SHARE: f32 = 0.01;
const HUE_BINS: usize = 12;

fn srgb_to_linear(c: f32) -> f32 {
    if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) }
}

fn linear_to_srgb(c: f32) -> f32 {
    if c <= 0.0031308 { 12.92 * c } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 }
}

/// sRGB bytes to OKLab (L, a, b).
pub fn oklab(rgb: [u8; 3]) -> (f32, f32, f32) {
    let r = srgb_to_linear(rgb[0] as f32 / 255.0);
    let g = srgb_to_linear(rgb[1] as f32 / 255.0);
    let b = srgb_to_linear(rgb[2] as f32 / 255.0);
    let l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b).cbrt();
    let m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b).cbrt();
    let s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b).cbrt();
    (
        0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
        1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
        0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s,
    )
}

/// OKLab to sRGB bytes (clamped to the gamut).
pub fn srgb_of(lab: (f32, f32, f32)) -> [u8; 3] {
    let (ll, a, b) = lab;
    let l = (ll + 0.3963377774 * a + 0.2158037573 * b).powi(3);
    let m = (ll - 0.1055613458 * a - 0.0638541728 * b).powi(3);
    let s = (ll - 0.0894841775 * a - 1.2914855480 * b).powi(3);
    let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s;
    let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s;
    let bl = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s;
    let enc = |v: f32| (linear_to_srgb(v.clamp(0.0, 1.0)) * 255.0).round() as u8;
    [enc(r), enc(g), enc(bl)]
}

/// Recolours a glyph to the two-tone look. `dark` selects the black plate
/// (ink #F2F2F2) or the white plate (ink #1C1C1C).
pub fn tone(img: &RgbaImage, dark: bool) -> RgbaImage {
    let ink = if dark { INK_DARK } else { INK_LIGHT };
    let plate = if dark { [0u8, 0, 0] } else { [255u8, 255, 255] };
    let accent = oklab(ACCENT_RED);

    // dominant chroma cluster: alpha-weighted hue histogram
    let mut area = [0.0f32; HUE_BINS];
    let mut sum_l = [0.0f32; HUE_BINS];
    let mut sum_c = [0.0f32; HUE_BINS];
    let mut opaque = 0.0f32;
    let bin_of = |a: f32, b: f32| {
        let h = b.atan2(a).rem_euclid(2.0 * PI);
        ((h / (2.0 * PI) * HUE_BINS as f32) as usize).min(HUE_BINS - 1)
    };
    for p in img.pixels() {
        if p[3] == 0 {
            continue;
        }
        let w = p[3] as f32 / 255.0;
        opaque += w;
        let (l, a, b) = oklab([p[0], p[1], p[2]]);
        let c = (a * a + b * b).sqrt();
        if c > CHROMA_MIN {
            let k = bin_of(a, b);
            area[k] += w;
            sum_l[k] += w * l;
            sum_c[k] += w * c;
        }
    }
    let mut best = None;
    for k in 0..HUE_BINS {
        if area[k] > 0.0 && best.map_or(true, |j: usize| area[k] > area[j]) {
            best = Some(k);
        }
    }
    let red = best.filter(|&k| area[k] >= MIN_RED_SHARE * opaque.max(1e-6)).map(|k| {
        let mean_l = sum_l[k] / area[k];
        let mean_c = (sum_c[k] / area[k]).max(1e-6);
        (k, mean_l, mean_c)
    });

    let mut out = RgbaImage::new(img.width(), img.height());
    for (x, y, p) in img.enumerate_pixels() {
        if p[3] == 0 {
            out.put_pixel(x, y, Rgba([0, 0, 0, 0]));
            continue;
        }
        let (l, a, b) = oklab([p[0], p[1], p[2]]);
        let c = (a * a + b * b).sqrt();
        let rgb = match red {
            Some((k, mean_l, mean_c)) if c > CHROMA_MIN && bin_of(a, b) == k => {
                // red keeps the lightness relation to the cluster mean
                let lr = (accent.0 + (l - mean_l) * 0.6).clamp(accent.0 - 0.2, accent.0 + 0.2);
                let s = (c / mean_c).clamp(0.6, 1.0);
                srgb_of((lr, accent.1 * s, accent.2 * s))
            }
            _ => {
                // neutral: full ink for the extremes, a softer mix for mid greys
                let w = 0.6 + 0.4 * (2.0 * l - 1.0).abs();
                let mix = |p0: u8, i: u8| (p0 as f32 + (i as f32 - p0 as f32) * w).round() as u8;
                [mix(plate[0], ink[0]), mix(plate[1], ink[1]), mix(plate[2], ink[2])]
            }
        };
        out.put_pixel(x, y, Rgba([rgb[0], rgb[1], rgb[2], p[3]]));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn close(a: [u8; 3], b: [u8; 3], tol: i32) -> bool {
        (0..3).all(|i| (a[i] as i32 - b[i] as i32).abs() <= tol)
    }

    /// Pixels close to the accent red.
    fn red_mask(img: &RgbaImage) -> Vec<bool> {
        img.pixels().map(|p| p[3] > 0 && close([p[0], p[1], p[2]], ACCENT_RED, 14)).collect()
    }

    /// Number of 4-connected components of a mask.
    fn components(mask: &[bool], w: usize, h: usize) -> usize {
        let mut seen = vec![false; w * h];
        let mut n = 0;
        for s in 0..w * h {
            if !mask[s] || seen[s] {
                continue;
            }
            n += 1;
            let mut st = vec![s];
            seen[s] = true;
            while let Some(i) = st.pop() {
                let (x, y) = (i % w, i / w);
                let mut nb = Vec::new();
                if x > 0 { nb.push(i - 1); }
                if x + 1 < w { nb.push(i + 1); }
                if y > 0 { nb.push(i - w); }
                if y + 1 < h { nb.push(i + w); }
                for j in nb {
                    if mask[j] && !seen[j] {
                        seen[j] = true;
                        st.push(j);
                    }
                }
            }
        }
        n
    }

    fn paint(img: &mut RgbaImage, x0: u32, y0: u32, w: u32, h: u32, rgb: [u8; 3]) {
        for y in y0..y0 + h {
            for x in x0..x0 + w {
                img.put_pixel(x, y, Rgba([rgb[0], rgb[1], rgb[2], 255]));
            }
        }
    }

    #[test]
    fn colour_glyph_gets_exactly_one_red_region() {
        let mut g = RgbaImage::new(40, 20);
        paint(&mut g, 2, 2, 16, 12, [0xD0, 0x20, 0x25]); // red, twice the area
        paint(&mut g, 24, 2, 8, 12, [0x20, 0x50, 0xFF]); // blue, other hue
        let out = tone(&g, true);
        let mask = red_mask(&out);
        assert_eq!(components(&mask, 40, 20), 1);
        // the blue block is neutral, not red
        assert!(!mask[(8 * 40 + 28) as usize]);
        let q = out.get_pixel(28, 8).0;
        assert!(q[0] == q[1] && q[1] == q[2], "blue must be neutral: {q:?}");
    }

    #[test]
    fn grey_glyph_has_no_red() {
        let mut g = RgbaImage::new(30, 30);
        paint(&mut g, 5, 5, 20, 20, [120, 120, 120]);
        paint(&mut g, 10, 10, 6, 6, [200, 200, 200]);
        let out = tone(&g, false);
        assert!(red_mask(&out).iter().all(|&r| !r));
    }

    #[test]
    fn tiny_coloured_speck_is_not_a_red_cluster() {
        let mut g = RgbaImage::new(100, 100);
        paint(&mut g, 0, 0, 100, 100, [90, 90, 90]);
        paint(&mut g, 40, 40, 2, 2, [0xD0, 0x20, 0x25]); // 4 of 10000 pixels
        let out = tone(&g, true);
        assert!(red_mask(&out).iter().all(|&r| !r));
    }

    #[test]
    fn white_and_black_glyphs_become_the_ink_on_both_plates() {
        let mut white = RgbaImage::new(4, 4);
        paint(&mut white, 0, 0, 4, 4, [255, 255, 255]);
        let mut black = RgbaImage::new(4, 4);
        paint(&mut black, 0, 0, 4, 4, [0, 0, 0]);
        let d = tone(&white, true).get_pixel(1, 1).0;
        assert!(close([d[0], d[1], d[2]], INK_DARK, 2), "dark white {d:?}");
        let l = tone(&white, false).get_pixel(1, 1).0;
        assert!(close([l[0], l[1], l[2]], INK_LIGHT, 2), "light white {l:?}");
        // a black glyph is still visible: it takes the ink too
        let db = tone(&black, true).get_pixel(1, 1).0;
        assert!(close([db[0], db[1], db[2]], INK_DARK, 2), "dark black {db:?}");
        let lb = tone(&black, false).get_pixel(1, 1).0;
        assert!(close([lb[0], lb[1], lb[2]], INK_LIGHT, 2), "light black {lb:?}");
    }

    #[test]
    fn mid_grey_is_a_softer_mix_of_the_plate_and_the_ink() {
        let mut g = RgbaImage::new(2, 2);
        paint(&mut g, 0, 0, 2, 2, [128, 128, 128]);
        let v = tone(&g, true).get_pixel(0, 0)[0] as i32;
        // between the black plate (0) and the ink (242), not at either end
        assert!(v > 100 && v < 220, "mid grey {v}");
    }

    #[test]
    fn alpha_is_kept_on_every_pixel() {
        let mut g = RgbaImage::new(3, 1);
        g.put_pixel(0, 0, Rgba([200, 30, 30, 77]));
        g.put_pixel(1, 0, Rgba([250, 250, 250, 0]));
        g.put_pixel(2, 0, Rgba([10, 10, 10, 255]));
        let out = tone(&g, true);
        assert_eq!(out.get_pixel(0, 0)[3], 77);
        assert_eq!(out.get_pixel(1, 0)[3], 0);
        assert_eq!(out.get_pixel(2, 0)[3], 255);
    }

    #[test]
    fn oklab_round_trip_is_exact_within_one_level() {
        for c in [[0u8, 0, 0], [255, 255, 255], [0xD7, 0x19, 0x21], [30, 200, 90]] {
            let back = srgb_of(oklab(c));
            assert!(close(back, c, 1), "{c:?} -> {back:?}");
        }
    }

    #[test]
    fn lucent_render_applies_the_two_tone_on_the_plate() {
        use crate::lucent::{render, LucentParams};
        // a coloured glyph (red disc with a blue bar) on a transparent canvas
        let size = 96u32;
        let mut src = RgbaImage::new(size, size);
        for y in 24..72 {
            for x in 24..72 {
                let d = ((x as i32 - 48).pow(2) + (y as i32 - 48).pow(2)) as f32;
                if d <= 20.0 * 20.0 {
                    src.put_pixel(x, y, Rgba([0xD0, 0x20, 0x25, 255]));
                }
            }
        }
        paint(&mut src, 20, 44, 56, 8, [0x20, 0x50, 0xFF]);
        let mut p = LucentParams::dark();
        p.nothing_tone = true;
        p.adapt_neutrals = false;
        p.backdrop = [0, 0, 0, 255];
        let out = render(&src, &src, (20, 20, 76, 76), size, &p).image;
        // the plate centre is opaque black-ish; the red disc becomes the accent
        assert!(red_mask(&out).iter().any(|&r| r), "no red pixel on the plate");
        let centre = out.get_pixel(size / 2, 20);
        assert!(centre[3] > 200);
        // light mode: a white plate behind a near-black glyph
        p.backdrop = [255, 255, 255, 255];
        let light = render(&src, &src, (20, 20, 76, 76), size, &p).image;
        assert!(red_mask(&light).iter().any(|&r| r));
    }

    #[test]
    fn same_input_gives_the_same_output() {
        let mut g = RgbaImage::new(16, 16);
        paint(&mut g, 0, 0, 8, 16, [0xD0, 0x20, 0x25]);
        paint(&mut g, 8, 0, 8, 16, [128, 128, 128]);
        assert_eq!(tone(&g, true), tone(&g, true));
    }
}
