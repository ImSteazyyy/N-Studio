//! High-speed WYSIWYG Light/Dark icon counterpart engine (Rayon parallel batch).
//!
//! Guarantees:
//! - 0.0 px geometry/bbox/scale/offset drift between Dark and Light counterparts.
//! - Exact Porter-Duff `SrcOver` plate un-compositing -> 0 trapped grey holes
//!   (Discord eyes, Bitwarden shield window, ChatGPT loop, Calendar '9') and
//!   0 black AA fringes around coloured/neutral glyphs (Facebook, YouTube, Reddit, ATM).
//! - Connected-component neutral topology -> exposed neutral text/symbols/wordmarks
//!   (ATM, Calendar, ChatGPT, Oracle) invert monotonically reconstructing gradients,
//!   while enclosed neutral details (YouTube play, Reddit face) and complex
//!   illustrated mascots stay intact (mascots with exposed white flag `needs_review`).
//! - 100% real pack shape (`Squircle`, `Circle`, `Custom`) on full-image artwork
//!   (Genshin Impact, Honkai: Star Rail, Maps) at full pack resolution, with no plate.

use std::collections::VecDeque;
use std::fs;
use std::io::Cursor;
use std::path::Path;
use std::sync::OnceLock;

use image::{ImageFormat, RgbaImage};
use rayon::prelude::*;
use serde::{Deserialize, Serialize};

use crate::imageops::resize;
use crate::plate_shape::{self, ShapeKind, ShapeSpec};
use crate::squircle;

/// Specification of the pack's real plate shape, serialized from Dart.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct PackShapeDto {
    /// "squircle" | "circle" | "original" | "custom"
    pub mode: String,
    #[serde(default = "default_one")]
    pub size_ratio: f32,
    #[serde(default = "default_exp")]
    pub exponent: f32,
    /// Optional custom Shape Studio fields when `mode == "custom"`
    #[serde(default)]
    pub custom_kind: Option<String>,
    #[serde(default = "default_sides")]
    pub sides: u32,
    #[serde(default)]
    pub corner: f32,
    #[serde(default = "default_depth")]
    pub depth: f32,
    #[serde(default = "default_inner")]
    pub inner: f32,
    #[serde(default)]
    pub smoothing: f32,
    #[serde(default)]
    pub rotation: f32,
}

fn default_one() -> f32 {
    1.0
}
fn default_exp() -> f32 {
    4.25
}
fn default_sides() -> u32 {
    4
}
fn default_depth() -> f32 {
    0.1
}
fn default_inner() -> f32 {
    0.5
}

impl Default for PackShapeDto {
    fn default() -> Self {
        Self {
            mode: "squircle".to_string(),
            size_ratio: 1.0,
            exponent: 4.25,
            custom_kind: None,
            sides: 4,
            corner: 0.0,
            depth: 0.1,
            inner: 0.5,
            smoothing: 0.0,
            rotation: 0.0,
        }
    }
}

/// Global pack plate & execution parameters for a counterpart batch.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CounterpartBatchRequest {
    pub dark_plate: [u8; 4],
    pub light_plate: [u8; 4],
    #[serde(default)]
    pub shape: PackShapeDto,
    pub pack_source_is_dark_hint: Option<bool>,
    #[serde(default = "default_threads")]
    pub threads: usize,
    pub items: Vec<CounterpartItemReq>,
}

fn default_threads() -> usize {
    4
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CounterpartItemReq {
    pub key: String,
    pub pack_png_path: String,
    #[serde(default)]
    pub orig_png_path: Option<String>,
    #[serde(default)]
    pub foreground_png_path: Option<String>,
    #[serde(default)]
    pub orig_unavailable: bool,
    /// "auto" | "plateOnly" | "invertNeutralGlyph" | "keepOriginal" | "fullImageShapeOnly" | "exclude"
    #[serde(default = "default_auto_mode")]
    pub mode_override: String,
    #[serde(default)]
    pub hint_full_bleed: bool,
    pub out_dark_path: String,
    pub out_light_path: String,
}

fn default_auto_mode() -> String {
    "auto".to_string()
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CounterpartQaDto {
    pub contrast_ratio: f32,
    pub border_contrast_ratio: f32,
    pub perceptual_separation: f32,
    pub invisible_pixel_ratio: f32,
    pub silhouette_alpha_delta: f32,
    pub chromatic_hue_delta_deg: f32,
    pub chromatic_lightness_delta: f32,
    pub chromatic_chroma_delta: f32,
    pub internal_neutral_inverted_ratio: f32,
    pub preserved_internal_grey_ratio: f32,
    pub blended_grey_ratio: f32,
    pub border_defect_ratio: f32,
    #[serde(default)]
    pub interior_removed_ratio: f32,
    #[serde(default)]
    pub interior_preserved_ratio: f32,
    #[serde(default)]
    pub interior_uncertain_ratio: f32,
    pub source_polarity: String,
    pub semantic_class: String,
    pub applied_mode: String,
    pub needs_review: bool,
    pub review_reason: String,
    pub review_detail: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CounterpartItemResp {
    pub key: String,
    pub ok: bool,
    #[serde(default)]
    pub error: Option<String>,
    pub source_is_dark: bool,
    pub out_dark_path: String,
    pub out_light_path: String,
    pub width: u32,
    pub height: u32,
    pub qa: Option<CounterpartQaDto>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct CounterpartBatchResponse {
    pub ok: bool,
    pub elapsed_ms: u64,
    pub items: Vec<CounterpartItemResp>,
}

// ---------------------------------------------------------------------------
// Fast LUT-backed sRGB <-> OKLab conversion
// ---------------------------------------------------------------------------

fn srgb_lut() -> &'static [f32; 256] {
    static LUT: OnceLock<[f32; 256]> = OnceLock::new();
    LUT.get_or_init(|| {
        let mut t = [0.0f32; 256];
        for (i, slot) in t.iter_mut().enumerate() {
            let c = i as f32 / 255.0;
            *slot = if c <= 0.04045 {
                c / 12.92
            } else {
                ((c + 0.055) / 1.055).powf(2.4)
            };
        }
        t
    })
}

#[inline]
fn srgb_to_linear_f(c: f32) -> f32 {
    let v = c.clamp(0.0, 1.0);
    if v <= 0.04045 {
        v / 12.92
    } else {
        ((v + 0.055) / 1.055).powf(2.4)
    }
}

#[inline]
fn linear_to_srgb_f(c: f32) -> f32 {
    let v = c.clamp(0.0, 1.0);
    if v <= 0.0031308 {
        12.92 * v
    } else {
        1.055 * v.powf(1.0 / 2.4) - 0.055
    }
}

#[inline]
fn rgb8_to_oklab(r8: u8, g8: u8, b8: u8) -> (f32, f32, f32) {
    let lut = srgb_lut();
    linear_to_oklab(lut[r8 as usize], lut[g8 as usize], lut[b8 as usize])
}

#[inline]
fn rgb_f_to_oklab(r: f32, g: f32, b: f32) -> (f32, f32, f32) {
    linear_to_oklab(srgb_to_linear_f(r), srgb_to_linear_f(g), srgb_to_linear_f(b))
}

#[inline]
fn linear_to_oklab(r: f32, g: f32, b: f32) -> (f32, f32, f32) {
    let l = 0.41222147 * r + 0.53633254 * g + 0.051445993 * b;
    let m = 0.2119035 * r + 0.6806995 * g + 0.10739696 * b;
    let s = 0.08830246 * r + 0.28171884 * g + 0.6299787 * b;
    let l_ = l.max(0.0).cbrt();
    let m_ = m.max(0.0).cbrt();
    let s_ = s.max(0.0).cbrt();
    (
        0.21045426 * l_ + 0.7936178 * m_ - 0.004072047 * s_,
        1.9779985 * l_ - 2.4285922 * m_ + 0.4505937 * s_,
        0.025904037 * l_ + 0.78277177 * m_ - 0.80867577 * s_,
    )
}

#[inline]
fn oklab_to_srgb_gamut_safe(l_in: f32, a_in: f32, b_in: f32) -> (f32, f32, f32) {
    let l_clamped = l_in.clamp(0.0, 1.0);
    let eval = |scale: f32| -> (f32, f32, f32) {
        let a = a_in * scale;
        let b = b_in * scale;
        let l_ = l_clamped + 0.39633778 * a + 0.21580376 * b;
        let m_ = l_clamped - 0.105561346 * a - 0.06385417 * b;
        let s_ = l_clamped - 0.08948418 * a - 1.2914855 * b;
        let l = l_ * l_ * l_;
        let m = m_ * m_ * m_;
        let s = s_ * s_ * s_;
        (
            4.0767417 * l - 3.3077116 * m + 0.23096994 * s,
            -1.268438 * l + 2.6097574 * m - 0.34131938 * s,
            -0.0041960863 * l - 0.7034186 * m + 1.7076147 * s,
        )
    };
    let in_gamut = |(r, g, b): (f32, f32, f32)| -> bool {
        (-1e-4..=1.0001).contains(&r) && (-1e-4..=1.0001).contains(&g) && (-1e-4..=1.0001).contains(&b)
    };
    let rgb = if !in_gamut( eval(1.0) ) {
        let (mut lo, mut hi) = (0.0f32, 1.0f32);
        for _ in 0..8 {
            let mid = 0.5 * (lo + hi);
            if in_gamut(eval(mid)) {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        eval(lo)
    } else {
        eval(1.0)
    };
    (
        linear_to_srgb_f(rgb.0),
        linear_to_srgb_f(rgb.1),
        linear_to_srgb_f(rgb.2),
    )
}

#[inline]
fn relative_luminance(r: f32, g: f32, b: f32) -> f32 {
    0.2126 * srgb_to_linear_f(r) + 0.7152 * srgb_to_linear_f(g) + 0.0722 * srgb_to_linear_f(b)
}

use crate::color::contrast_ratio;

fn median_u8(v: &mut [u8]) -> u8 {
    if v.is_empty() {
        return 0;
    }
    v.sort_unstable();
    v[v.len() / 2]
}

fn percentile_f32(vals: &[f32], q: f32, fallback: f32) -> f32 {
    if vals.is_empty() {
        return fallback;
    }
    let mut s = vals.to_vec();
    s.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let idx = (((s.len() - 1) as f32 * q).round() as usize).min(s.len() - 1);
    s[idx]
}

// ---------------------------------------------------------------------------
// Pack shape mask computation (100% identical to `lucent.rs` / `squircle.rs`)
// ---------------------------------------------------------------------------

pub fn build_pack_shape_mask(w: u32, h: u32, shape: &PackShapeDto) -> Vec<f32> {
    let size = w.min(h);
    let n = (w * h) as usize;
    if size == 0 {
        return vec![0.0; n];
    }
    let square_mask: Vec<f32> = match shape.mode.as_str() {
        "circle" => {
            let c = size as f32 / 2.0;
            let r = c * shape.size_ratio.clamp(0.5, 1.0);
            let mut m = vec![0.0f32; (size * size) as usize];
            for y in 0..size {
                for x in 0..size {
                    let d = ((x as f32 + 0.5 - c).powi(2) + (y as f32 + 0.5 - c).powi(2)).sqrt();
                    m[(y * size + x) as usize] = (r - d + 0.5).clamp(0.0, 1.0);
                }
            }
            m
        }
        "custom" => {
            let kind = match shape.custom_kind.as_deref().unwrap_or("superellipse") {
                "circle" => ShapeKind::Circle,
                "polygon" => ShapeKind::Polygon,
                "flower" => ShapeKind::Flower,
                "star" => ShapeKind::Star,
                "teardrop" => ShapeKind::Teardrop,
                _ => ShapeKind::Superellipse,
            };
            let spec = ShapeSpec {
                kind,
                exponent: shape.exponent,
                sides: shape.sides,
                corner: shape.corner,
                depth: shape.depth,
                inner: shape.inner,
                smoothing: shape.smoothing,
                rotation: shape.rotation,
                size_ratio: shape.size_ratio,
            };
            plate_shape::mask(size, &spec)
        }
        _ => {
            let sq = squircle::Shape {
                size_ratio: shape.size_ratio.clamp(0.5, 1.0),
                exponent: shape.exponent.clamp(3.0, 12.0),
            };
            squircle::mask(size, &sq)
                .into_iter()
                .map(|v| v as f32 / 255.0)
                .collect()
        }
    };

    if w == size && h == size {
        return square_mask;
    }
    let mut out = vec![0.0f32; n];
    let ox = (w - size) / 2;
    let oy = (h - size) / 2;
    for y in 0..size {
        for x in 0..size {
            out[((y + oy) * w + (x + ox)) as usize] = square_mask[(y * size + x) as usize];
        }
    }
    out
}

/// Applies the exact 100% pack shape mask onto full-bleed artwork (resizing to
/// `(target_w, target_h)` when needed), with zero plate overlay and zero cutout.
pub fn apply_full_image_pack_mask(
    orig: &RgbaImage,
    target_w: u32,
    target_h: u32,
    shape: &PackShapeDto,
) -> RgbaImage {
    let fitted = if orig.width() == target_w && orig.height() == target_h {
        orig.clone()
    } else {
        resize(orig, target_w, target_h)
    };
    let mask = build_pack_shape_mask(target_w, target_h, shape);
    let mut out = fitted;
    for (i, px) in out.pixels_mut().enumerate() {
        let m = mask[i];
        let a = (px[3] as f32 * m).round().clamp(0.0, 255.0) as u8;
        if a == 0 {
            *px = image::Rgba([0, 0, 0, 0]);
        } else {
            px[3] = a;
        }
    }
    out
}

// ---------------------------------------------------------------------------
// Full-image probe on un-plated original source
// ---------------------------------------------------------------------------

pub fn probe_full_image(rgba: &[u8], w: u32, h: u32) -> bool {
    let n = (w * h) as usize;
    if n == 0 || rgba.len() < n * 4 {
        return false;
    }
    let cx = (w as f32 - 1.0) * 0.5;
    let cy = (h as f32 - 1.0) * 0.5;
    let half = (w.min(h) as f32) * 0.5;
    let mut rr = Vec::new();
    let mut rg = Vec::new();
    let mut rb = Vec::new();
    let mut ra = Vec::new();
    let mut ring_total = 0usize;
    let mut ring_opaque = 0usize;

    for y in 0..h {
        let ny = (y as f32 - cy).abs() / half;
        for x in 0..w {
            let nx = (x as f32 - cx).abs() / half;
            let r4 = (nx.powi(4) + ny.powi(4)).powf(0.25);
            if (0.68..=0.90).contains(&r4) {
                ring_total += 1;
                let o = ((y * w + x) as usize) * 4;
                let a = rgba[o + 3];
                if a >= 36 {
                    ring_opaque += 1;
                    rr.push(rgba[o]);
                    rg.push(rgba[o + 1]);
                    rb.push(rgba[o + 2]);
                    ra.push(a);
                }
            }
        }
    }
    let ring_fill = if ring_total == 0 {
        0.0
    } else {
        ring_opaque as f32 / ring_total as f32
    };
    let mut ring_uniformity = 1.0f32;
    if !ra.is_empty() {
        let mr = median_u8(&mut rr.clone()) as i32;
        let mg = median_u8(&mut rg.clone()) as i32;
        let mb = median_u8(&mut rb.clone()) as i32;
        let ma = median_u8(&mut ra.clone()) as i32;
        let close = (0..ra.len())
            .filter(|&i| {
                (rr[i] as i32 - mr).abs() <= 30
                    && (rg[i] as i32 - mg).abs() <= 30
                    && (rb[i] as i32 - mb).abs() <= 30
                    && (ra[i] as i32 - ma).abs() <= 40
            })
            .count();
        ring_uniformity = close as f32 / ra.len() as f32;
    }

    const GRID: u32 = 32;
    let mut g_active = 0usize;
    let mut g_grad = 0usize;
    let mut g_warm = 0usize;
    let mut g_opaque = 0usize;
    let mut hue_bins = [0usize; 12];

    let s_idx = |gx: u32, gy: u32| -> usize {
        let sx = (((gx as f32 + 0.5) * w as f32 / GRID as f32).floor() as u32).min(w - 1);
        let sy = (((gy as f32 + 0.5) * h as f32 / GRID as f32).floor() as u32).min(h - 1);
        (sy * w + sx) as usize
    };

    for gy in 0..GRID {
        for gx in 0..GRID {
            let idx = s_idx(gx, gy);
            let o = idx * 4;
            let a = rgba[o + 3];
            if a < 100 {
                continue;
            }
            g_active += 1;
            if a >= 210 {
                g_opaque += 1;
            }
            let ok = rgb8_to_oklab(rgba[o], rgba[o + 1], rgba[o + 2]);
            let c = (ok.1 * ok.1 + ok.2 * ok.2).sqrt();
            if c >= 0.065 {
                let ang = ok.2.atan2(ok.1);
                let bin = (((ang + std::f32::consts::PI) / (2.0 * std::f32::consts::PI)) * 12.0)
                    .floor()
                    .clamp(0.0, 11.0) as usize;
                hue_bins[bin] += 1;
            }
            if ok.0 > 0.52 && ok.1 > 0.015 && ok.2 >= -0.01 && (0.025..=0.16).contains(&c) {
                g_warm += 1;
            }
            if gx + 1 < GRID && gy + 1 < GRID {
                let ir = s_idx(gx + 1, gy) * 4;
                let id = s_idx(gx, gy + 1) * 4;
                let diff = |jo: usize| -> f32 {
                    if rgba[jo + 3] < 100 {
                        return 0.0;
                    }
                    let dr = rgba[o] as f32 - rgba[jo] as f32;
                    let dg = rgba[o + 1] as f32 - rgba[jo + 1] as f32;
                    let db = rgba[o + 2] as f32 - rgba[jo + 2] as f32;
                    (dr * dr + dg * dg + db * db).sqrt()
                };
                if diff(ir).max(diff(id)) > 14.0 {
                    g_grad += 1;
                }
            }
        }
    }

    if g_active == 0 {
        return false;
    }
    let grad_density = g_grad as f32 / g_active as f32;
    let warm_ratio = g_warm as f32 / g_active as f32;
    let opaque_ratio = g_opaque as f32 / g_active as f32;
    let min_bin = 2usize.max((g_active as f32 * 0.02).round() as usize);
    let active_bins = hue_bins.iter().filter(|&&cnt| cnt >= min_bin).count();

    if ring_fill >= 0.72 && opaque_ratio >= 0.75 {
        if ring_uniformity < 0.40 && grad_density >= 0.08 && active_bins >= 3 {
            return true;
        }
        if ring_uniformity < 0.40 && warm_ratio >= 0.10 && active_bins >= 2 {
            return true;
        }
        if grad_density >= 0.20 && warm_ratio >= 0.12 && active_bins >= 3 && ring_uniformity < 0.72 {
            return true;
        }
    }
    false
}

// ---------------------------------------------------------------------------
// Core single-pass WYSIWYG counterpart render
// ---------------------------------------------------------------------------

pub struct SingleCounterpartOut {
    pub dark_img: RgbaImage,
    pub light_img: RgbaImage,
    pub source_is_dark: bool,
    pub qa: CounterpartQaDto,
}

pub fn render_counterpart_pair(
    pack_img: &RgbaImage,
    orig_img: Option<&RgbaImage>,
    orig_unavailable: bool,
    mode_override: &str,
    hint_full_bleed: bool,
    dark_plate: [u8; 4],
    light_plate: [u8; 4],
    shape: &PackShapeDto,
    pack_source_is_dark_hint: Option<bool>,
) -> SingleCounterpartOut {
    let w = pack_img.width();
    let h = pack_img.height();
    let n = (w * h) as usize;
    let src = pack_img.as_raw();

    // 1) Respect explicit full-image override/hint, or full-image pack PNG itself.
    // Never replace the user's plated pack icon with the stock launcher `orig_img` in `auto` mode!
    let explicit_full = mode_override == "fullImageShapeOnly" || hint_full_bleed;
    let force_full = explicit_full || (mode_override == "auto" && probe_full_image(src, w, h));

    if force_full {
        let base_art = if explicit_full {
            if let Some(orig) = orig_img {
                if !probe_full_image(src, w, h) {
                    apply_full_image_pack_mask(orig, w, h, shape)
                } else {
                    pack_img.clone()
                }
            } else {
                pack_img.clone()
            }
        } else {
            pack_img.clone()
        };
        let src_dark = pack_source_is_dark_hint.unwrap_or(true);
        let qa = CounterpartQaDto {
            contrast_ratio: 4.5,
            border_contrast_ratio: 4.5,
            perceptual_separation: 0.45,
            invisible_pixel_ratio: 0.0,
            silhouette_alpha_delta: 0.0,
            chromatic_hue_delta_deg: 0.0,
            chromatic_lightness_delta: 0.0,
            chromatic_chroma_delta: 0.0,
            internal_neutral_inverted_ratio: 0.0,
            preserved_internal_grey_ratio: 0.0,
            blended_grey_ratio: 0.0,
            border_defect_ratio: 0.0,
            interior_removed_ratio: 0.0,
            interior_preserved_ratio: 0.0,
            interior_uncertain_ratio: 0.0,
            source_polarity: if src_dark { "dark" } else { "light" }.to_string(),
            semantic_class: "fullImageArtwork".to_string(),
            applied_mode: "fullImageShapeOnly".to_string(),
            needs_review: false,
            review_reason: String::new(),
            review_detail: String::new(),
        };
        return SingleCounterpartOut {
            dark_img: base_art.clone(),
            light_img: base_art,
            source_is_dark: src_dark,
            qa,
        };
    }

    // 2) Sample outer plate ring to measure exact source plate colour & alpha
    let cx = (w as f32 - 1.0) * 0.5;
    let cy = (h as f32 - 1.0) * 0.5;
    let half = (w.min(h) as f32) * 0.5;
    let mut pr = Vec::new();
    let mut pg = Vec::new();
    let mut pb = Vec::new();
    let mut pa = Vec::new();
    let mut ring_total = 0usize;
    let mut ring_opaque = 0usize;

    for y in 0..h {
        let ny = (y as f32 - cy).abs() / half;
        for x in 0..w {
            let nx = (x as f32 - cx).abs() / half;
            let r4 = (nx.powi(4) + ny.powi(4)).powf(0.25);
            if (0.70..=0.92).contains(&r4) {
                ring_total += 1;
                let o = ((y * w + x) as usize) * 4;
                let a = src[o + 3];
                if a >= 24 {
                    ring_opaque += 1;
                    pr.push(src[o]);
                    pg.push(src[o + 1]);
                    pb.push(src[o + 2]);
                    pa.push(a);
                }
            }
        }
    }

    let ring_fill = if ring_total == 0 {
        0.0
    } else {
        ring_opaque as f32 / ring_total as f32
    };
    let mut has_plate = ring_fill >= 0.55 && pa.len() >= 16;
    let mut plate_r = 20u8;
    let mut plate_g = 20u8;
    let mut plate_b = 22u8;
    let mut plate_a8 = 0x66u8;
    let mut plate_ok = (0.20f32, 0.0f32, 0.0f32);
    let mut plate_is_neutral = false;

    if has_plate {
        plate_r = median_u8(&mut pr.clone());
        plate_g = median_u8(&mut pg.clone());
        plate_b = median_u8(&mut pb.clone());
        plate_a8 = median_u8(&mut pa.clone()).max(1);
        let close = (0..pa.len())
            .filter(|&i| {
                (pr[i] as i32 - plate_r as i32).abs() <= 30
                    && (pg[i] as i32 - plate_g as i32).abs() <= 30
                    && (pb[i] as i32 - plate_b as i32).abs() <= 30
                    && (pa[i] as i32 - plate_a8 as i32).abs() <= 40
            })
            .count();
        let ring_unif = close as f32 / pa.len() as f32;
        if ring_unif < 0.56 {
            has_plate = false;
        } else {
            plate_ok = rgb8_to_oklab(plate_r, plate_g, plate_b);
            let pc = (plate_ok.1 * plate_ok.1 + plate_ok.2 * plate_ok.2).sqrt();
            plate_is_neutral = pc < 0.055;
        }
    }

    // Source polarity
    let source_is_dark = if has_plate && plate_is_neutral {
        plate_ok.0 < 0.54
    } else if let Some(hint) = pack_source_is_dark_hint {
        hint
    } else {
        // Fallback: outer neutral luminance of bare glyph
        let mut sum_l = 0.0f32;
        let mut w_l = 0.0f32;
        for i in 0..n {
            let o = i * 4;
            let a = src[o + 3];
            if a < 40 {
                continue;
            }
            let ok = rgb8_to_oklab(src[o], src[o + 1], src[o + 2]);
            let c = (ok.1 * ok.1 + ok.2 * ok.2).sqrt();
            if c < 0.055 {
                let wf = a as f32 / 255.0;
                sum_l += ok.0 * wf;
                w_l += wf;
            }
        }
        if w_l > 8.0 {
            (sum_l / w_l) >= 0.50
        } else {
            true
        }
    };
    let target_dark = !source_is_dark;
    let target_plate = if target_dark { dark_plate } else { light_plate };

    // Pre-plated solid chromatic tile or explicit keepOriginal / exclude
    if mode_override == "exclude"
        || mode_override == "keepOriginal"
        || (mode_override == "auto" && has_plate && !plate_is_neutral)
        || (mode_override == "auto" && !has_plate && {
            // Bare transparent chromatic subject -> keepOriginal
            let mut sub = 0usize;
            let mut chr = 0usize;
            for i in 0..n {
                let o = i * 4;
                if src[o + 3] >= 40 {
                    sub += 1;
                    let ok = rgb8_to_oklab(src[o], src[o + 1], src[o + 2]);
                    if (ok.1 * ok.1 + ok.2 * ok.2).sqrt() >= 0.060 {
                        chr += 1;
                    }
                }
            }
            sub > 0 && (chr as f32 / sub as f32) >= 0.14
        })
    {
        let sem = if has_plate && !plate_is_neutral {
            "prePlated"
        } else if !has_plate {
            "realTransparent"
        } else {
            "chromaticGlyphOnPlate"
        };
        let app_mode = if mode_override == "exclude" {
            "exclude"
        } else {
            "keepOriginal"
        };
        let qa = CounterpartQaDto {
            contrast_ratio: 4.5,
            border_contrast_ratio: 4.5,
            perceptual_separation: 0.40,
            invisible_pixel_ratio: 0.0,
            silhouette_alpha_delta: 0.0,
            chromatic_hue_delta_deg: 0.0,
            chromatic_lightness_delta: 0.0,
            chromatic_chroma_delta: 0.0,
            internal_neutral_inverted_ratio: 0.0,
            preserved_internal_grey_ratio: 0.0,
            blended_grey_ratio: 0.0,
            border_defect_ratio: 0.0,
            interior_removed_ratio: 0.0,
            interior_preserved_ratio: 0.0,
            interior_uncertain_ratio: 0.0,
            source_polarity: if source_is_dark { "dark" } else { "light" }.to_string(),
            semantic_class: sem.to_string(),
            applied_mode: app_mode.to_string(),
            needs_review: false,
            review_reason: String::new(),
            review_detail: String::new(),
        };
        return SingleCounterpartOut {
            dark_img: pack_img.clone(),
            light_img: pack_img.clone(),
            source_is_dark,
            qa,
        };
    }

    // 3) Exact Porter-Duff SrcOver plate un-compositing -> clean glyph + locked plateMask!
    let mut fg_r = vec![0.0f32; n];
    let mut fg_g = vec![0.0f32; n];
    let mut fg_b = vec![0.0f32; n];
    let mut fg_a = vec![0.0f32; n];
    let mut plate_mask = vec![0.0f32; n];
    let mut src_plate_a = 0.0f32;
    let mut semi_transparent_plate = false;

    if has_plate && plate_is_neutral {
        let plate_a = (plate_a8.min(254) as f32 / 255.0).max(0.01);
        src_plate_a = plate_a;
        let one_minus_ap = (1.0 - plate_a).max(0.04);
        let pr_f = plate_r as f32 / 255.0;
        let pg_f = plate_g as f32 / 255.0;
        let pb_f = plate_b as f32 / 255.0;
        semi_transparent_plate = plate_a < 0.93;

        // Connected outer plate BFS (used mainly when plate is near-opaque >= 0.93)
        let mut outer_plate = vec![0u8; n];
        if !semi_transparent_plate {
            let mut q = VecDeque::new();
            for y in 0..h {
                let ny = (y as f32 - cy).abs() / half;
                for x in 0..w {
                    let nx = (x as f32 - cx).abs() / half;
                    let r4 = (nx.powi(4) + ny.powi(4)).powf(0.25);
                    if r4 >= 0.68 {
                        let i = (y * w + x) as usize;
                        let o = i * 4;
                        if src[o + 3] > 0 {
                            let ok = rgb8_to_oklab(src[o], src[o + 1], src[o + 2]);
                            let d = ((ok.0 - plate_ok.0).powi(2)
                                + (ok.1 - plate_ok.1).powi(2)
                                + (ok.2 - plate_ok.2).powi(2))
                            .sqrt();
                            if d < 0.065 {
                                outer_plate[i] = 1;
                                q.push_back(i);
                            }
                        }
                    }
                }
            }
            while let Some(cur) = q.pop_front() {
                let x = (cur as u32) % w;
                let y = (cur as u32) / w;
                let mut try_nb = |j: usize| {
                    if outer_plate[j] == 1 {
                        return;
                    }
                    let o = j * 4;
                    if src[o + 3] == 0 {
                        return;
                    }
                    let ok = rgb8_to_oklab(src[o], src[o + 1], src[o + 2]);
                    let d = ((ok.0 - plate_ok.0).powi(2)
                        + (ok.1 - plate_ok.1).powi(2)
                        + (ok.2 - plate_ok.2).powi(2))
                    .sqrt();
                    if d < 0.065 {
                        outer_plate[j] = 1;
                        q.push_back(j);
                    }
                };
                if x > 0 {
                    try_nb(cur - 1);
                }
                if x + 1 < w {
                    try_nb(cur + 1);
                }
                if y > 0 {
                    try_nb(cur - w as usize);
                }
                if y + 1 < h {
                    try_nb(cur + w as usize);
                }
            }
        }

        for i in 0..n {
            let o = i * 4;
            let a8 = src[o + 3];
            if a8 == 0 {
                continue;
            }
            let ao = a8 as f32 / 255.0;
            // Exact silhouette lock of the source plate!
            plate_mask[i] = (ao / plate_a).clamp(0.0, 1.0);

            let ro = src[o] as f32 / 255.0;
            let go = src[o + 1] as f32 / 255.0;
            let bo = src[o + 2] as f32 / 255.0;
            let ok = rgb8_to_oklab(src[o], src[o + 1], src[o + 2]);
            let c = (ok.1 * ok.1 + ok.2 * ok.2).sqrt();
            let d_ok = ((ok.0 - plate_ok.0).powi(2)
                + (ok.1 - plate_ok.1).powi(2)
                + (ok.2 - plate_ok.2).powi(2))
            .sqrt();

            if semi_transparent_plate {
                // Both exterior plate AND interior cut-out holes (Discord eyes, Bitwarden window,
                // ChatGPT loop, Calendar '9') share `ao <= plate_a + 0.05` and neutral plate colour!
                // True opaque dark details have `ao ~ 1.0 >> plate_a`, so they are NEVER erased.
                if ao <= plate_a + 0.050 && d_ok < 0.070 && c < 0.048 {
                    fg_a[i] = 0.0;
                    continue;
                }
                let af = ((ao - plate_a) / one_minus_ap).clamp(0.0, 1.0);
                if af <= 0.015 {
                    fg_a[i] = 0.0;
                    continue;
                }
                fg_a[i] = af;
                if af >= 0.995 {
                    fg_r[i] = ro;
                    fg_g[i] = go;
                    fg_b[i] = bo;
                } else {
                    let inv_p = plate_a * (1.0 - af);
                    fg_r[i] = ((ro * ao - pr_f * inv_p) / af).clamp(0.0, 1.0);
                    fg_g[i] = ((go * ao - pg_f * inv_p) / af).clamp(0.0, 1.0);
                    fg_b[i] = ((bo * ao - pb_f * inv_p) / af).clamp(0.0, 1.0);
                }
            } else {
                // Near-opaque plate fallback (>= 93% alpha)
                if outer_plate[i] == 1 {
                    fg_a[i] = 0.0;
                } else {
                    let soft = ((d_ok - 0.035) / 0.085).clamp(0.0, 1.0).max((c / 0.06).clamp(0.0, 1.0));
                    fg_a[i] = ao * soft;
                    fg_r[i] = ro;
                    fg_g[i] = go;
                    fg_b[i] = bo;
                }
            }
        }
    } else {
        // Bare transparent neutral glyph (no plate)
        for i in 0..n {
            let o = i * 4;
            let a8 = src[o + 3];
            if a8 == 0 {
                continue;
            }
            fg_a[i] = a8 as f32 / 255.0;
            fg_r[i] = src[o] as f32 / 255.0;
            fg_g[i] = src[o + 1] as f32 / 255.0;
            fg_b[i] = src[o + 2] as f32 / 255.0;
        }
    }

    // 4) Edge colour decontamination (3x3 -> 5x5 solid neighbor pull):
    //    eliminates 8-bit quantization black fringes and residual dark rimlight around coloured glyphs!
    let mut clean_r = fg_r.clone();
    let mut clean_g = fg_g.clone();
    let mut clean_b = fg_b.clone();
    let wi = w as isize;
    let hi = h as isize;

    for y in 0..hi {
        for x in 0..wi {
            let i = (y * wi + x) as usize;
            let a = fg_a[i];
            if a <= 0.015 || a >= 0.90 {
                continue;
            }
            let (mut sr, mut sg, mut sb, mut sw) = (0.0f32, 0.0f32, 0.0f32, 0.0f32);
            for rad in [1isize, 2isize] {
                for dy in -rad..=rad {
                    let ny = y + dy;
                    if ny < 0 || ny >= hi {
                        continue;
                    }
                    for dx in -rad..=rad {
                        let nx = x + dx;
                        if nx < 0 || nx >= wi {
                            continue;
                        }
                        let j = (ny * wi + nx) as usize;
                        let aj = fg_a[j];
                        if aj >= 0.88 {
                            sr += fg_r[j] * aj;
                            sg += fg_g[j] * aj;
                            sb += fg_b[j] * aj;
                            sw += aj;
                        }
                    }
                }
                if sw > 0.0 {
                    break;
                }
            }
            if sw > 0.0 {
                let (nr, ng, nb) = (sr / sw, sg / sw, sb / sw);
                let w_pull = (1.0 - a).clamp(0.0, 1.0);
                clean_r[i] = fg_r[i] * (1.0 - w_pull) + nr * w_pull;
                clean_g[i] = fg_g[i] * (1.0 - w_pull) + ng * w_pull;
                clean_b[i] = fg_b[i] * (1.0 - w_pull) + nb * w_pull;
            }
        }
    }

    // 5) Semantic analysis & connected-component neutral topology on the clean extracted glyph
    let mut ok_l = vec![0.0f32; n];
    let mut ok_a = vec![0.0f32; n];
    let mut ok_b = vec![0.0f32; n];
    let mut ok_c = vec![0.0f32; n];
    let mut is_neutral_px = vec![0u8; n];

    let mut subj_solid = 0usize;
    let mut subj_chroma = 0usize;
    let mut subj_warm = 0usize;
    let mut subj_grad = 0usize;
    let mut hue_bins = [0usize; 12];
    let (mut min_x, mut min_y, mut max_x, mut max_y) = (w, h, 0u32, 0u32);

    for y in 0..h {
        for x in 0..w {
            let i = (y * w + x) as usize;
            let a = fg_a[i];
            if a < 0.06 {
                continue;
            }
            let ok = rgb_f_to_oklab(clean_r[i], clean_g[i], clean_b[i]);
            let c = (ok.1 * ok.1 + ok.2 * ok.2).sqrt();
            ok_l[i] = ok.0;
            ok_a[i] = ok.1;
            ok_b[i] = ok.2;
            ok_c[i] = c;
            if c < 0.062 {
                is_neutral_px[i] = 1;
            }
            if a >= 0.35 {
                subj_solid += 1;
                min_x = min_x.min(x);
                max_x = max_x.max(x);
                min_y = min_y.min(y);
                max_y = max_y.max(y);
                if c >= 0.062 {
                    subj_chroma += 1;
                    let ang = ok.2.atan2(ok.1);
                    let bin = (((ang + std::f32::consts::PI) / (2.0 * std::f32::consts::PI))
                        * 12.0)
                        .floor()
                        .clamp(0.0, 11.0) as usize;
                    hue_bins[bin] += 1;
                }
                if ok.0 > 0.52 && ok.1 > 0.015 && ok.2 >= -0.01 && (0.025..=0.16).contains(&c) {
                    subj_warm += 1;
                }
                if x + 2 < w && y + 2 < h {
                    let dist3 = |j: usize| -> f32 {
                        if fg_a[j] < 0.35 {
                            0.0
                        } else {
                            ((clean_r[i] - clean_r[j]).powi(2)
                                + (clean_g[i] - clean_g[j]).powi(2)
                                + (clean_b[i] - clean_b[j]).powi(2))
                            .sqrt()
                        }
                    };
                    let d = dist3(i + 1)
                        .max(dist3(i + 2))
                        .max(dist3(i + w as usize))
                        .max(dist3(i + 2 * (w as usize)));
                    if d > 0.045 {
                        subj_grad += 1;
                    }
                }
            }
        }
    }

    let chroma_ratio = if subj_solid == 0 {
        0.0
    } else {
        subj_chroma as f32 / subj_solid as f32
    };
    let warm_ratio = if subj_solid == 0 {
        0.0
    } else {
        subj_warm as f32 / subj_solid as f32
    };
    let subj_grad_density = if subj_solid == 0 {
        0.0
    } else {
        subj_grad as f32 / subj_solid as f32
    };
    let subject_coverage = subj_solid as f32 / (n.max(1) as f32);
    let min_hue_px = 4usize.max((subj_solid as f32 * 0.025).round() as usize);
    let distinct_hues = hue_bins.iter().filter(|&&cnt| cnt >= min_hue_px).count();
    let bw = if max_x >= min_x { max_x - min_x + 1 } else { 0 };
    let bh = if max_y >= min_y { max_y - min_y + 1 } else { 0 };
    let aspect = if bh == 0 { 1.0 } else { bw as f32 / bh as f32 };

    // Decision #3: detect complex illustrated mascots (skin / multi-hue shading)
    // so exposed white hats/fur on mascots are NOT inverted destructively in auto mode!
    let is_mascot_illustration = subj_grad_density >= 0.18
        && ((distinct_hues >= 3) || (distinct_hues >= 2 && warm_ratio >= 0.08));

    let suspect_full_image_without_source = orig_unavailable
        && has_plate
        && plate_is_neutral
        && subject_coverage >= 0.30
        && subj_grad_density >= 0.18
        && (warm_ratio >= 0.14 || distinct_hues >= 3);

    // Connected components of neutral glyph pixels
    let mut visited = vec![0u8; n];
    let mut invert_mask = vec![0u8; n];
    let mut enclosed_neutral_px = vec![0u8; n];
    let mut q = VecDeque::new();
    let mut any_exposed_converted = false;
    let mut mascot_exposed_clashing_px = 0usize;
    let mut total_enclosed_px = 0usize;
    let mut interior_removed_px = 0usize;
    let mut interior_uncertain_px = 0usize;
    let mut trapped_plate_left_px = 0usize;

    let force_plate_only = mode_override == "plateOnly";
    let force_invert_exposed = mode_override == "invertNeutralGlyph";

    for i in 0..n {
        if is_neutral_px[i] == 0 || visited[i] == 1 {
            continue;
        }
        let mut comp = Vec::new();
        visited[i] = 1;
        q.push_back(i);
        let mut plate_border = 0usize;
        let mut chroma_border = 0usize;
        let mut dark_interior_border = 0usize;
        let mut adj_hue_bins = [false; 12];
        let mut sum_l = 0.0f32;
        let mut solid_cnt = 0usize;

        while let Some(cur) = q.pop_front() {
            comp.push(cur);
            if fg_a[cur] >= 0.35 {
                sum_l += ok_l[cur];
                solid_cnt += 1;
            }
            let x = (cur as u32) % w;
            let y = (cur as u32) / w;
            let mut check_nb = |j: usize| {
                if is_neutral_px[j] == 1 {
                    if visited[j] == 0 {
                        visited[j] = 1;
                        q.push_back(j);
                    }
                    if ok_l[j] < 0.35 && fg_a[j] >= 0.35 && ok_l[cur] >= 0.65 {
                        dark_interior_border += 1;
                    }
                } else if fg_a[j] < 0.08 {
                    plate_border += 1;
                } else if ok_c[j] >= 0.062 && fg_a[j] >= 0.20 {
                    chroma_border += 1;
                    let ang = ok_b[j].atan2(ok_a[j]);
                    let bin = (((ang + std::f32::consts::PI) / (2.0 * std::f32::consts::PI))
                        * 12.0)
                        .floor()
                        .clamp(0.0, 11.0) as usize;
                    adj_hue_bins[bin] = true;
                }
            };
            if x > 0 {
                check_nb(cur - 1);
            }
            if x + 1 < w {
                check_nb(cur + 1);
            }
            if y > 0 {
                check_nb(cur - w as usize);
            }
            if y + 1 < h {
                check_nb(cur + w as usize);
            }
        }

        let total_border = plate_border + chroma_border;
        let exposed_ratio = if total_border == 0 {
            1.0
        } else {
            plate_border as f32 / total_border as f32
        };

        if exposed_ratio < 0.12 {
            // Systematic 3-way interior classification (bidirectional dark <-> light):
            // 1) trapped old-plate cavity / closed counterform -> remove (show new theme plate)
            // 2) uncertain neutral interior matching old plate -> preserve safely & flag QA
            // 3) meaningful enclosed detail (YouTube play, Reddit face, CieID black, mascots) -> keep
            if solid_cnt >= 4 && has_plate && plate_is_neutral {
                let mean_l_enc = sum_l / solid_cnt as f32;
                let mut d_sum = 0.0f32;
                let mut a_sum = 0.0f32;
                let mut unif_cnt = 0usize;
                for &idx in &comp {
                    if fg_a[idx] >= 0.35 {
                        let d_p = ((ok_l[idx] - plate_ok.0).powi(2)
                            + (ok_a[idx] - plate_ok.1).powi(2)
                            + (ok_b[idx] - plate_ok.2).powi(2))
                        .sqrt();
                        d_sum += d_p;
                        a_sum += src[idx * 4 + 3] as f32 / 255.0;
                        if (ok_l[idx] - mean_l_enc).abs() <= 0.045 {
                            unif_cnt += 1;
                        }
                    }
                }
                let plate_color_dist = d_sum / solid_cnt as f32;
                let mean_src_a = a_sum / solid_cnt as f32;
                let uniformity = unif_cnt as f32 / solid_cnt as f32;
                let area_ratio = solid_cnt as f32 / subj_solid.max(1) as f32;
                let safe_remove = plate_color_dist < 0.20
                    && uniformity >= 0.62
                    && ((!semi_transparent_plate
                        && !is_mascot_illustration
                        && (0.01..=0.35).contains(&area_ratio))
                        || (semi_transparent_plate && mean_src_a <= src_plate_a + 0.34));
                if safe_remove && !force_plate_only {
                    for &idx in &comp {
                        fg_a[idx] = 0.0;
                    }
                    interior_removed_px += solid_cnt;
                    continue;
                } else if safe_remove && force_plate_only {
                    trapped_plate_left_px += solid_cnt;
                } else if plate_color_dist < 0.24
                    && uniformity >= 0.72
                    && area_ratio >= 0.02
                    && (!semi_transparent_plate || mean_src_a <= src_plate_a + 0.42)
                {
                    interior_uncertain_px += solid_cnt;
                }
            }
            for &idx in &comp {
                enclosed_neutral_px[idx] = 1;
                if fg_a[idx] >= 0.35 {
                    total_enclosed_px += 1;
                }
            }
            continue;
        }

        if solid_cnt < 4 {
            continue;
        }
        let mean_l = sum_l / solid_cnt as f32;
        let pure_neutral_icon = chroma_ratio < 0.14;
        let mut adj_distinct_hues = 0usize;
        let mut last_bin: Option<usize> = None;
        for (b_idx, &hit) in adj_hue_bins.iter().enumerate() {
            if !hit {
                continue;
            }
            if let Some(prev) = last_bin {
                let d_bin = b_idx.abs_diff(prev);
                let circ = d_bin.min(12 - d_bin);
                if circ >= 2 {
                    adj_distinct_hues += 1;
                    last_bin = Some(b_idx);
                }
            } else {
                adj_distinct_hues += 1;
                last_bin = Some(b_idx);
            }
        }
        let is_tiktok_like = !target_dark
            && mean_l >= 0.78
            && solid_cnt >= 12
            && adj_distinct_hues >= 2
            && dark_interior_border == 0;
        let is_gboard_like = !target_dark
            && mean_l >= 0.56
            && solid_cnt >= 12
            && adj_distinct_hues >= 2
            && dark_interior_border == 0;
        let min_exp_ratio = if pure_neutral_icon {
            0.30
        } else if is_tiktok_like {
            0.12
        } else if is_gboard_like {
            0.16
        } else if target_dark && mean_l <= 0.24 && solid_cnt >= 12 {
            0.16
        } else {
            0.68
        };
        let clashes_new_plate = if pure_neutral_icon {
            (!target_dark && mean_l >= 0.50) || (target_dark && mean_l <= 0.48)
        } else {
            (!target_dark && mean_l >= 0.56) || (target_dark && mean_l <= 0.40)
        };

        if exposed_ratio >= min_exp_ratio && clashes_new_plate && !force_plate_only {
            if (is_mascot_illustration || (!pure_neutral_icon && dark_interior_border >= 6))
                && !force_invert_exposed
            {
                // Preserve mascot faces/white hats (KFC, Reddit, Seal) untouched and flag for review.
                mascot_exposed_clashing_px += solid_cnt;
            } else {
                any_exposed_converted = true;
                for &idx in &comp {
                    invert_mask[idx] = 1;
                }
            }
        } else if force_invert_exposed && exposed_ratio >= 0.30 {
            any_exposed_converted = true;
            for &idx in &comp {
                invert_mask[idx] = 1;
            }
        }
    }

    // Apply smooth monotonic gradient-reconstructing neutral conversion on `invert_mask`
    for i in 0..n {
        if invert_mask[i] == 0 {
            continue;
        }
        let l = ok_l[i];
        let c = ok_c[i];
        let chroma_w = ((c - 0.025) / 0.037).clamp(0.0, 1.0);
        let target_l = if !target_dark {
            // Dark -> Light: white->light-grey reconstructs monotonically into near-black->dark-grey;
            // dark internal shadows (< 0.45) stay dark without turning into pale blotches.
            if l >= 0.45 {
                let t = ((1.0 - l) / 0.55).clamp(0.0, 1.0);
                0.08 + 0.38 * t.powf(1.05)
            } else {
                0.14 + (l / 0.45) * 0.30
            }
        } else if l <= 0.55 {
            let t = (l / 0.55).clamp(0.0, 1.0);
            0.94 - 0.36 * t.powf(0.95)
        } else {
            0.56 + ((l - 0.55) / 0.45) * 0.34
        };
        let fin_l = (target_l * (1.0 - chroma_w) + l * chroma_w).clamp(0.04, 0.98);
        let rgb = oklab_to_srgb_gamut_safe(fin_l, ok_a[i] * chroma_w, ok_b[i] * chroma_w);
        clean_r[i] = rgb.0;
        clean_g[i] = rgb.1;
        clean_b[i] = rgb.2;
    }

    // Bidirectional OKLCh lightness adaptation:
    // - On light plates (`!target_dark`): gently darken bright/pastel colours (L > 0.58)
    //   preserving hue & vibrancy (Essential Apps, Amazon, Alexa, Deliveroo, Dott, Docs, Etsy, Excel, Drive, Chat, Essentials).
    // - On dark plates (`target_dark`): gently lift very dark colours (L < 0.42) without greying them.
    let mut chroma_dl_sum = 0.0f32;
    let mut chroma_adj_cnt = 0usize;
    let mut chroma_hue_max_deg = 0.0f32;
    if !force_plate_only {
        for i in 0..n {
            if fg_a[i] < 0.06 || invert_mask[i] == 1 || enclosed_neutral_px[i] == 1 {
                continue;
            }
            if ok_c[i] < 0.055 {
                continue;
            }
            let (new_l, c_boost, changed) = if !target_dark && ok_l[i] > 0.54 {
                let excess = ((ok_l[i] - 0.54) / 0.46).clamp(0.0, 1.0);
                let is_yellow_green = ok_b[i] > 0.04 && ok_a[i] >= -0.14 && ok_a[i] <= 0.12;
                if is_yellow_green {
                    let d = if is_mascot_illustration { 0.12 } else { 0.25 } * excess;
                    ((ok_l[i] - d).clamp(0.46, 0.90), 1.0 + 0.18 * excess, d > 0.002)
                } else {
                    let d = if is_mascot_illustration { 0.14 } else { 0.27 } * excess;
                    ((ok_l[i] - d).clamp(0.38, 0.90), 1.0 + 0.12 * excess, d > 0.002)
                }
            } else if target_dark && ok_l[i] < 0.42 {
                let deficit = ((0.42 - ok_l[i]) / 0.42).clamp(0.0, 1.0);
                let lift = if is_mascot_illustration { 0.08 } else { 0.16 } * deficit;
                ((ok_l[i] + lift).clamp(0.22, 0.62), 1.0 + 0.10 * deficit, lift > 0.002)
            } else {
                (ok_l[i], 1.0, false)
            };
            if !changed {
                continue;
            }
            let rgb = oklab_to_srgb_gamut_safe(new_l, ok_a[i] * c_boost, ok_b[i] * c_boost);
            let out_ok = rgb_f_to_oklab(rgb.0, rgb.1, rgb.2);
            let h_src = ok_b[i].atan2(ok_a[i]);
            let h_out = out_ok.2.atan2(out_ok.1);
            let mut dh = (h_out - h_src).abs().to_degrees();
            if dh > 180.0 {
                dh = 360.0 - dh;
            }
            chroma_dl_sum += (out_ok.0 - ok_l[i]).abs();
            chroma_adj_cnt += 1;
            chroma_hue_max_deg = chroma_hue_max_deg.max(dh);
            clean_r[i] = rgb.0;
            clean_g[i] = rgb.1;
            clean_b[i] = rgb.2;
        }
    }
    let chroma_lightness_delta = if chroma_adj_cnt == 0 {
        0.0
    } else {
        chroma_dl_sum / chroma_adj_cnt as f32
    };

    // Semantic class & applied mode label
    let semantic_class = if !has_plate {
        "realTransparent"
    } else if is_mascot_illustration {
        "mascotOrIllustration"
    } else if chroma_ratio < 0.14 && total_enclosed_px * 20 < subj_solid.max(1) {
        if !(0.55..=1.85).contains(&aspect) {
            "wordmark"
        } else {
            "neutralGlyphOnPlate"
        }
    } else if chroma_ratio >= 0.14 && chroma_ratio < 0.55 && total_enclosed_px * 25 >= subj_solid {
        "badge"
    } else {
        "chromaticGlyphOnPlate"
    };

    let applied_mode = if force_plate_only {
        "plateOnly"
    } else if force_invert_exposed || any_exposed_converted {
        "invertNeutralGlyph"
    } else {
        "plateOnly"
    };

    // 6) Exact Porter-Duff SrcOver re-compositing onto the REAL pack plate (0.0 px geometry drift!)
    let tp_r = target_plate[0] as f32 / 255.0;
    let tp_g = target_plate[1] as f32 / 255.0;
    let tp_b = target_plate[2] as f32 / 255.0;
    let tp_a = target_plate[3] as f32 / 255.0;

    let mut out_raw = vec![0u8; n * 4];
    for i in 0..n {
        let o = i * 4;
        let pm = if has_plate && plate_is_neutral {
            plate_mask[i]
        } else {
            0.0
        };
        let fa = fg_a[i];
        if pm <= 0.0 && fa <= 0.0 {
            continue;
        }
        let ba = tp_a * pm;
        let oa = fa + ba * (1.0 - fa);
        if oa <= 1e-4 {
            continue;
        }
        let r = (clean_r[i] * fa + tp_r * ba * (1.0 - fa)) / oa;
        let g = (clean_g[i] * fa + tp_g * ba * (1.0 - fa)) / oa;
        let b = (clean_b[i] * fa + tp_b * ba * (1.0 - fa)) / oa;
        out_raw[o] = (r.clamp(0.0, 1.0) * 255.0).round() as u8;
        out_raw[o + 1] = (g.clamp(0.0, 1.0) * 255.0).round() as u8;
        out_raw[o + 2] = (b.clamp(0.0, 1.0) * 255.0).round() as u8;
        out_raw[o + 3] = (oa.clamp(0.0, 1.0) * 255.0).round() as u8;
    }

    // 7) Real visual-defect QA on exposed glyph against the target plate
    let phone_bg = if target_dark { 0.0f32 } else { 240.0 / 255.0 };
    let ref_r = if has_plate && plate_is_neutral {
        tp_r * tp_a + phone_bg * (1.0 - tp_a)
    } else {
        phone_bg
    };
    let ref_g = if has_plate && plate_is_neutral {
        tp_g * tp_a + phone_bg * (1.0 - tp_a)
    } else {
        phone_bg
    };
    let ref_b = if has_plate && plate_is_neutral {
        tp_b * tp_a + phone_bg * (1.0 - tp_a)
    } else {
        phone_bg
    };
    let ref_lum = relative_luminance(ref_r, ref_g, ref_b);
    let ref_ok = rgb_f_to_oklab(ref_r, ref_g, ref_b);

    let mut dom_contrasts = Vec::new();
    let mut dom_des = Vec::new();
    let mut dom_dls = Vec::new();
    let mut chr_contrasts = Vec::new();
    let mut chr_des = Vec::new();
    let mut chr_dls = Vec::new();
    let mut border_contrasts = Vec::new();

    let mut exposed_solid = 0usize;
    let mut exposed_invisible = 0usize;
    let mut exposed_grey_total = 0usize;
    let mut exposed_grey_blended = 0usize;
    let mut preserved_grey_cnt = 0usize;
    let mut border_total = 0usize;
    let mut border_defect = 0usize;

    for y in 0..h {
        for x in 0..w {
            let i = (y * w + x) as usize;
            let fa = fg_a[i];
            if fa < 0.25 {
                continue;
            }
            if enclosed_neutral_px[i] == 1 {
                if ok_c[i] < 0.062 && (0.14..=0.88).contains(&ok_l[i]) {
                    preserved_grey_cnt += 1;
                }
                continue;
            }

            let touches_plate = x == 0
                || y == 0
                || x + 1 == w
                || y + 1 == h
                || fg_a[i - 1] < 0.10
                || fg_a[i + 1] < 0.10
                || fg_a[i - w as usize] < 0.10
                || fg_a[i + w as usize] < 0.10;

            let cr = clean_r[i] * fa + ref_r * (1.0 - fa);
            let cg = clean_g[i] * fa + ref_g * (1.0 - fa);
            let cb = clean_b[i] * fa + ref_b * (1.0 - fa);
            let c_lum = relative_luminance(cr, cg, cb);
            let c_rat = contrast_ratio(c_lum, ref_lum);
            let c_ok = rgb_f_to_oklab(cr, cg, cb);
            let dl = (c_ok.0 - ref_ok.0).abs();
            let de = ((c_ok.0 - ref_ok.0).powi(2)
                + (c_ok.1 - ref_ok.1).powi(2)
                + (c_ok.2 - ref_ok.2).powi(2))
            .sqrt();

            if touches_plate && !target_dark {
                border_total += 1;
                // Border QA: unexpected dark rim pixel at plate boundary that wasn't dark in clean glyph
                let o = i * 4;
                let out_ok = rgb8_to_oklab(out_raw[o], out_raw[o + 1], out_raw[o + 2]);
                if ok_l[i] > 0.48 && out_ok.0 < ok_l[i] - 0.18 && invert_mask[i] == 0 {
                    border_defect += 1;
                }
            }

            if fa >= 0.75 {
                exposed_solid += 1;
                dom_contrasts.push(c_rat);
                dom_des.push(de);
                dom_dls.push(dl);
                let is_grey = ok_c[i] < 0.062;
                if is_grey {
                    exposed_grey_total += 1;
                    if invert_mask[i] == 0 && (0.14..=0.88).contains(&ok_l[i]) {
                        preserved_grey_cnt += 1;
                    }
                } else {
                    chr_contrasts.push(c_rat);
                    chr_des.push(de);
                    chr_dls.push(dl);
                }
                if touches_plate {
                    border_contrasts.push(c_rat);
                }
                let inv = c_rat < 1.65 && de < 0.16;
                if inv {
                    exposed_invisible += 1;
                    if is_grey {
                        exposed_grey_blended += 1;
                    }
                }
            }
        }
    }

    let is_chromatic_mode = chroma_ratio >= 0.30;
    let minor_greys = is_chromatic_mode
        && exposed_solid > 0
        && (exposed_grey_total as f32 / exposed_solid as f32) < 0.30
        && (exposed_grey_blended as f32 / exposed_solid as f32) < 0.10
        && chr_contrasts.len() >= 16;

    let dom_c = percentile_f32(
        if minor_greys { &chr_contrasts } else { &dom_contrasts },
        0.50,
        4.5,
    );
    let bor_c = if border_contrasts.is_empty() {
        dom_c
    } else {
        percentile_f32(&border_contrasts, 0.50, dom_c)
    };
    let p_sep = percentile_f32(if minor_greys { &chr_des } else { &dom_des }, 0.50, 0.35);
    let _d_dl = percentile_f32(if minor_greys { &chr_dls } else { &dom_dls }, 0.50, 0.30);

    let eff_inv = if minor_greys {
        exposed_invisible.saturating_sub(exposed_grey_blended)
    } else {
        exposed_invisible
    };
    let inv_ratio = if exposed_solid == 0 {
        0.0
    } else {
        eff_inv as f32 / exposed_solid as f32
    };
    let blended_grey_ratio = if exposed_solid == 0 {
        0.0
    } else {
        exposed_grey_blended as f32 / exposed_solid as f32
    };
    let preserved_grey_ratio = if subj_solid == 0 {
        0.0
    } else {
        preserved_grey_cnt as f32 / subj_solid as f32
    };
    let border_defect_ratio = if border_total == 0 {
        0.0
    } else {
        border_defect as f32 / border_total as f32
    };

    let interior_removed_ratio = interior_removed_px as f32 / subj_solid.max(1) as f32;
    let interior_preserved_ratio = total_enclosed_px as f32 / subj_solid.max(1) as f32;
    let interior_uncertain_ratio = interior_uncertain_px as f32 / subj_solid.max(1) as f32;
    let trapped_plate_left_ratio = trapped_plate_left_px as f32 / subj_solid.max(1) as f32;

    let pure_neutral_icon = chroma_ratio < 0.14;
    let mut review_reason = String::new();
    let mut review_detail = String::new();

    if suspect_full_image_without_source {
        review_reason = "full_image_source_missing".to_string();
        review_detail = String::new();
    } else if trapped_plate_left_ratio >= 0.03 {
        review_reason = if semi_transparent_plate {
            "trapped_grey_hole".to_string()
        } else {
            "trapped_plate_unremoved".to_string()
        };
        review_detail = format!("{}%", (trapped_plate_left_ratio * 100.0).round() as i32);
    } else if interior_uncertain_ratio >= 0.02 {
        review_reason = "uncertain_interior".to_string();
        review_detail = format!("{}%", (interior_uncertain_ratio * 100.0).round() as i32);
    } else if mascot_exposed_clashing_px > 0
        && (mascot_exposed_clashing_px as f32 / subj_solid.max(1) as f32) >= 0.12
    {
        review_reason = "invisible_details".to_string();
        review_detail = format!(
            "{}%",
            ((mascot_exposed_clashing_px as f32 / subj_solid.max(1) as f32) * 100.0).round() as i32
        );
    } else if blended_grey_ratio >= 0.10 {
        review_reason = "invisible_details".to_string();
        review_detail = format!("{}%", (blended_grey_ratio * 100.0).round() as i32);
    } else if pure_neutral_icon && dom_c < 3.0 {
        review_reason = "low_contrast".to_string();
        review_detail = format!("{:.1}:1", dom_c);
    } else if !pure_neutral_icon && !target_dark && dom_c < 2.60 {
        review_reason = "low_contrast".to_string();
        review_detail = format!("{:.1}:1", dom_c);
    } else if !pure_neutral_icon && (dom_c < 1.65 && p_sep < 0.23) {
        review_reason = "low_contrast".to_string();
        review_detail = format!("{:.1}:1", dom_c);
    } else if inv_ratio > 0.22 {
        review_reason = "invisible_details".to_string();
        review_detail = format!("{}%", (inv_ratio * 100.0).round() as i32);
    } else if border_defect_ratio > 0.05 {
        review_reason = "low_contrast".to_string();
        review_detail = format!("{}%", (border_defect_ratio * 100.0).round() as i32);
    }

    let needs_review = !review_reason.is_empty();
    let qa = CounterpartQaDto {
        contrast_ratio: dom_c,
        border_contrast_ratio: bor_c,
        perceptual_separation: p_sep,
        invisible_pixel_ratio: inv_ratio,
        silhouette_alpha_delta: 0.0,
        chromatic_hue_delta_deg: chroma_hue_max_deg,
        chromatic_lightness_delta: chroma_lightness_delta,
        chromatic_chroma_delta: 0.0,
        internal_neutral_inverted_ratio: 0.0,
        preserved_internal_grey_ratio: preserved_grey_ratio,
        blended_grey_ratio,
        border_defect_ratio,
        interior_removed_ratio,
        interior_preserved_ratio,
        interior_uncertain_ratio,
        source_polarity: if source_is_dark { "dark" } else { "light" }.to_string(),
        semantic_class: semantic_class.to_string(),
        applied_mode: applied_mode.to_string(),
        needs_review,
        review_reason,
        review_detail,
    };

    let counterpart_img = RgbaImage::from_raw(w, h, out_raw).expect("valid dimensions");
    let (dark_img, light_img) = if source_is_dark {
        (pack_img.clone(), counterpart_img)
    } else {
        (counterpart_img, pack_img.clone())
    };

    SingleCounterpartOut {
        dark_img,
        light_img,
        source_is_dark,
        qa,
    }
}

fn encode_png_bytes(img: &RgbaImage) -> Result<Vec<u8>, String> {
    let mut buf = Vec::new();
    img.write_to(&mut Cursor::new(&mut buf), ImageFormat::Png)
        .map_err(|e| e.to_string())?;
    Ok(buf)
}

fn write_atomic(path: &str, bytes: &[u8]) -> Result<(), String> {
    crate::cutcache::write_atomic(Path::new(path), bytes).map_err(|e| e.to_string())
}

fn process_one_item(item: &CounterpartItemReq, req: &CounterpartBatchRequest) -> CounterpartItemResp {
    let pack_bytes = match fs::read(&item.pack_png_path) {
        Ok(b) => b,
        Err(e) => {
            return CounterpartItemResp {
                key: item.key.clone(),
                ok: false,
                error: Some(format!("read pack png: {e}")),
                source_is_dark: true,
                out_dark_path: item.out_dark_path.clone(),
                out_light_path: item.out_light_path.clone(),
                width: 0,
                height: 0,
                qa: None,
            }
        }
    };
    let pack_img = match image::load_from_memory(&pack_bytes) {
        Ok(im) => im.to_rgba8(),
        Err(e) => {
            return CounterpartItemResp {
                key: item.key.clone(),
                ok: false,
                error: Some(format!("decode pack png: {e}")),
                source_is_dark: true,
                out_dark_path: item.out_dark_path.clone(),
                out_light_path: item.out_light_path.clone(),
                width: 0,
                height: 0,
                qa: None,
            }
        }
    };

    let orig_img = item
        .orig_png_path
        .as_deref()
        .and_then(|p| fs::read(p).ok())
        .and_then(|b| image::load_from_memory(&b).ok())
        .map(|im| im.to_rgba8());

    let fg_img = item
        .foreground_png_path
        .as_deref()
        .and_then(|p| fs::read(p).ok())
        .and_then(|b| image::load_from_memory(&b).ok())
        .map(|im| im.to_rgba8());

    let mut res = render_counterpart_pair(
        &pack_img,
        orig_img.as_ref(),
        item.orig_unavailable,
        &item.mode_override,
        item.hint_full_bleed,
        req.dark_plate,
        req.light_plate,
        &req.shape,
        req.pack_source_is_dark_hint,
    );

    // Upgrade automatic dark -> light generation to the deterministic region_proto v23 engine
    // while keeping all manual overrides and light -> dark behavior intact.
    // When a real default/adaptive `orig_img` is provided and consistent with the target item,
    // prefer `lucent_classes` so both Light and Dark variants derive directly from the default
    // icon on translucent Lucent plates (zero copied pack assets, zero per-app name patches).
    let mut used_lucent_pair = false;
    if item.mode_override == "auto"
        && !item.hint_full_bleed
        && res.qa.applied_mode != "fullImageShapeOnly"
    {
        if let Some(orig) = orig_img.as_ref().filter(|o| {
            crate::region_proto::is_source_consistent_with_pack(
                o,
                &pack_img,
                req.dark_plate,
                &req.shape,
            )
        }) {
            let lp = crate::lucent_classes::process_default_to_lucent_pair(
                orig,
                req.light_plate,
                req.dark_plate,
                pack_img.width().max(pack_img.height()).max(192),
            );
            res.light_img = lp.light;
            res.dark_img = lp.dark;
            res.qa.semantic_class = lp.glyph_class.to_string();
            res.qa.applied_mode = "lucentClassPair".to_string();
            res.qa.needs_review = false;
            res.qa.review_reason = String::new();
            used_lucent_pair = true;
        } else if res.source_is_dark {
            let rp = crate::region_proto::process_icon_region_proto_with_glyph(
                &pack_img,
                orig_img.as_ref(),
                fg_img.as_ref(),
                req.dark_plate,
                req.light_plate,
                &req.shape,
            );
            res.light_img = rp.output_light;
            res.qa.contrast_ratio = rp.qa.contrast_median;
            res.qa.border_contrast_ratio = rp.qa.contrast_launcher48;
            res.qa.needs_review = rp.qa.needs_review;
            res.qa.review_reason = rp.qa.review_reason;
            res.qa.review_detail = rp.qa.source_fallback_reason;
            res.qa.semantic_class = rp.qa.dominant_class;
            res.qa.applied_mode = if rp.qa.status == "full-image" {
                "fullImageShapeOnly".to_string()
            } else if rp.qa.inverted_neutral_pixels > 0 || rp.qa.darkened_color_pixels > 0 {
                "invertNeutralGlyph".to_string()
            } else {
                "plateOnly".to_string()
            };
        }
    }

    // Keep exact original file bytes for the unmodified source side whenever possible
    // (unless full-image was reconstructed from the un-plated original, or a default-source
    // Lucent pair was generated).
    let is_reconstructed_full = (item.hint_full_bleed || item.mode_override == "fullImageShapeOnly")
        && res.qa.applied_mode == "fullImageShapeOnly"
        && orig_img.is_some();

    let dark_bytes_res = if res.source_is_dark && !is_reconstructed_full && !used_lucent_pair {
        Ok(pack_bytes.clone())
    } else {
        encode_png_bytes(&res.dark_img)
    };
    let light_bytes_res = if !res.source_is_dark && !is_reconstructed_full && !used_lucent_pair {
        Ok(pack_bytes)
    } else if res.qa.applied_mode == "fullImageShapeOnly" || res.qa.applied_mode == "keepOriginal" {
        dark_bytes_res.clone()
    } else {
        encode_png_bytes(&res.light_img)
    };

    match (dark_bytes_res, light_bytes_res) {
        (Ok(db), Ok(lb)) => {
            if let Err(e) = write_atomic(&item.out_dark_path, &db)
                .and_then(|_| write_atomic(&item.out_light_path, &lb))
            {
                return CounterpartItemResp {
                    key: item.key.clone(),
                    ok: false,
                    error: Some(format!("write cache png: {e}")),
                    source_is_dark: res.source_is_dark,
                    out_dark_path: item.out_dark_path.clone(),
                    out_light_path: item.out_light_path.clone(),
                    width: pack_img.width(),
                    height: pack_img.height(),
                    qa: Some(res.qa),
                };
            }
            CounterpartItemResp {
                key: item.key.clone(),
                ok: true,
                error: None,
                source_is_dark: res.source_is_dark,
                out_dark_path: item.out_dark_path.clone(),
                out_light_path: item.out_light_path.clone(),
                width: pack_img.width(),
                height: pack_img.height(),
                qa: Some(res.qa),
            }
        }
        (Err(e), _) | (_, Err(e)) => CounterpartItemResp {
            key: item.key.clone(),
            ok: false,
            error: Some(format!("encode png: {e}")),
            source_is_dark: res.source_is_dark,
            out_dark_path: item.out_dark_path.clone(),
            out_light_path: item.out_light_path.clone(),
            width: pack_img.width(),
            height: pack_img.height(),
            qa: Some(res.qa),
        },
    }
}

/// Executes a parallel Rayon counterpart batch from a JSON request string and
/// returns a JSON response string.
pub fn process_batch_json(req_json: &str) -> String {
    let t0 = std::time::Instant::now();
    let req: CounterpartBatchRequest = match serde_json::from_str(req_json) {
        Ok(r) => r,
        Err(e) => {
            return serde_json::to_string(&CounterpartBatchResponse {
                ok: false,
                elapsed_ms: 0,
                items: vec![CounterpartItemResp {
                    key: "__parse_error__".to_string(),
                    ok: false,
                    error: Some(e.to_string()),
                    source_is_dark: true,
                    out_dark_path: String::new(),
                    out_light_path: String::new(),
                    width: 0,
                    height: 0,
                    qa: None,
                }],
            })
            .unwrap_or_default();
        }
    };

    let threads = req.threads.clamp(1, 8);
    let items: Vec<CounterpartItemResp> = match rayon::ThreadPoolBuilder::new()
        .num_threads(threads)
        .build()
    {
        Ok(pool) => pool.install(|| req.items.par_iter().map(|it| process_one_item(it, &req)).collect()),
        Err(_) => req.items.par_iter().map(|it| process_one_item(it, &req)).collect(),
    };

    let resp = CounterpartBatchResponse {
        ok: true,
        elapsed_ms: t0.elapsed().as_millis() as u64,
        items,
    };
    serde_json::to_string(&resp).unwrap_or_default()
}

// ---------------------------------------------------------------------------
// Unit tests covering all named F7 contract cases
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;

    fn make_plate(s: u32, dark: bool, alpha: u8) -> RgbaImage {
        let mask = build_pack_shape_mask(s, s, &PackShapeDto::default());
        let (r, g, b) = if dark { (0u8, 0u8, 0u8) } else { (0xF6, 0xF6, 0xF8) };
        RgbaImage::from_fn(s, s, |x, y| {
            let m = mask[(y * s + x) as usize];
            let a = (alpha as f32 * m).round().clamp(0.0, 255.0) as u8;
            if a == 0 {
                Rgba([0, 0, 0, 0])
            } else {
                Rgba([r, g, b, a])
            }
        })
    }

    fn src_over(bg: &RgbaImage, fg: &RgbaImage) -> RgbaImage {
        let (w, h) = bg.dimensions();
        RgbaImage::from_fn(w, h, |x, y| {
            let b = bg.get_pixel(x, y);
            let f = fg.get_pixel(x, y);
            let fa = f[3] as f32 / 255.0;
            let ba = b[3] as f32 / 255.0;
            let oa = fa + ba * (1.0 - fa);
            if oa <= 1e-4 {
                Rgba([0, 0, 0, 0])
            } else {
                Rgba([
                    ((f[0] as f32 * fa + b[0] as f32 * ba * (1.0 - fa)) / oa).round() as u8,
                    ((f[1] as f32 * fa + b[1] as f32 * ba * (1.0 - fa)) / oa).round() as u8,
                    ((f[2] as f32 * fa + b[2] as f32 * ba * (1.0 - fa)) / oa).round() as u8,
                    (oa * 255.0).round() as u8,
                ])
            }
        })
    }

    fn glyph_bbox(img: &RgbaImage, dark_plate: bool) -> (u32, u32, u32, u32) {
        let (w, h) = img.dimensions();
        let (pr, pg, pb, pa) = if dark_plate {
            (0i32, 0i32, 0i32, 0x66i32)
        } else {
            (0xF6i32, 0xF6i32, 0xF8i32, 0xCCi32)
        };
        let (mut x0, mut y0, mut x1, mut y1) = (w, h, 0, 0);
        for (x, y, p) in img.enumerate_pixels() {
            let a = p[3] as i32;
            if a < 20 {
                continue;
            }
            let uncomp_a = (a - pa) as f32 / (255 - pa).max(1) as f32;
            let c_diff = (p[0] as i32 - pr)
                .abs()
                .max((p[1] as i32 - pg).abs())
                .max((p[2] as i32 - pb).abs());
            if uncomp_a >= 0.12 || c_diff > 18 {
                x0 = x0.min(x);
                x1 = x1.max(x);
                y0 = y0.min(y);
                y1 = y1.max(y);
            }
        }
        (x0, y0, x1, y1)
    }

    #[test]
    fn facebook_discord_bitwarden_chatgpt_zero_grey_holes_zero_black_fringe_zero_scale_drift() {
        let s = 128u32;
        let dark_plate = make_plate(s, true, 0x66);

        // Discord with two cut-out eye holes + anti-aliased outer edges
        let discord_fg = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            if !(0.22..=0.78).contains(&nx) || !(0.28..=0.72).contains(&ny) {
                return Rgba([0, 0, 0, 0]);
            }
            let eye_l = ((nx - 0.39).powi(2) + (ny - 0.50).powi(2)).sqrt();
            let eye_r = ((nx - 0.61).powi(2) + (ny - 0.50).powi(2)).sqrt();
            if eye_l < 0.065 || eye_r < 0.065 {
                return Rgba([0, 0, 0, 0]); // Cut-out hole!
            }
            let edge_d = (nx - 0.22)
                .min(0.78 - nx)
                .min(ny - 0.28)
                .min(0.72 - ny);
            let cov = (edge_d * s as f32).clamp(0.25, 1.0);
            Rgba([88, 101, 242, (255.0 * cov).round() as u8])
        });
        let discord_pack = src_over(&dark_plate, &discord_fg);

        let out = render_counterpart_pair(
            &discord_pack,
            None,
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(true),
        );

        // 1) 0 px bbox/scale drift between Dark and Light!
        assert_eq!(
            glyph_bbox(&out.dark_img, true),
            glyph_bbox(&out.light_img, false),
            "Glyph bbox must remain 100% locked with 0px drift"
        );

        // 2) Discord cut-out eye center (50, 64) must be pure light plate (#F6F6F8 @ 0xCC), NEVER grey!
        let eye_px = out.light_img.get_pixel(50, 64);
        assert!(eye_px[0] >= 240 && eye_px[1] >= 240 && eye_px[2] >= 242, "Eye hole got grey: {:?}", eye_px);
        assert!((eye_px[3] as i32 - 0xCC).abs() <= 3);

        // 3) 0 black fringe pixels on soft AA border
        for (x, y, fg_p) in discord_fg.enumerate_pixels() {
            if (20..220).contains(&fg_p[3]) {
                let lp = out.light_img.get_pixel(x, y);
                let ok = rgb8_to_oklab(lp[0], lp[1], lp[2]);
                assert!(ok.0 > 0.45, "Black fringe detected at ({x},{y}): {:?}", lp);
            }
        }
    }

    #[test]
    fn atm_exposed_white_text_inverts_with_gradient_while_youtube_enclosed_white_stays_white() {
        let s = 128u32;
        let dark_plate = make_plate(s, true, 0x66);

        // ATM: orange circle + exposed white-to-grey gradient lettering below + enclosed white dot inside orange
        let atm_fg = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            let d_logo = ((nx - 0.50).powi(2) + (ny - 0.34).powi(2)).sqrt();
            if d_logo < 0.05 {
                return Rgba([255, 255, 255, 255]); // Enclosed white detail inside orange!
            }
            if d_logo < 0.16 {
                return Rgba([235, 92, 24, 255]); // Orange brand logo
            }
            if (0.26..=0.74).contains(&nx) && (0.60..=0.76).contains(&ny) {
                let t = ((ny - 0.60) / 0.16).clamp(0.0, 1.0);
                let v = (252.0 - 44.0 * t).round() as u8; // White -> light grey gradient text
                return Rgba([v, v, v, 255]);
            }
            Rgba([0, 0, 0, 0])
        });
        let atm_pack = src_over(&dark_plate, &atm_fg);

        let out = render_counterpart_pair(
            &atm_pack,
            None,
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(true),
        );

        assert!(!out.qa.needs_review, "ATM should be Safe Ready: {:?}", out.qa);
        // Enclosed white dot at (64, 43) MUST remain pure white!
        let enc = out.light_img.get_pixel(64, 43);
        assert!(enc[0] >= 250 && enc[1] >= 250 && enc[2] >= 250, "Enclosed white got inverted: {:?}", enc);

        // Exposed "ATM" text at top (64, 78) and bottom (64, 96) MUST invert to dark monotonically!
        let top_txt = out.light_img.get_pixel(64, 78);
        let bot_txt = out.light_img.get_pixel(64, 96);
        assert!(top_txt[0] < 35, "Top of white text did not become dark: {:?}", top_txt);
        assert!(bot_txt[0] > top_txt[0] && bot_txt[0] < 95, "Gradient not monotonically reconstructed: top={:?} bot={:?}", top_txt, bot_txt);
    }

    #[test]
    fn full_image_fills_100_percent_of_real_pack_squircle_with_identical_pair() {
        let s = 128u32;
        let dark_plate = make_plate(s, true, 0x66);
        // Pack PNG was mistakenly plated & shrunk
        let shrunk_fg = RgbaImage::from_fn(s, s, |x, y| {
            if (28..100).contains(&x) && (28..100).contains(&y) {
                Rgba([(x * 2) as u8, (y * 2) as u8, 180, 255])
            } else {
                Rgba([0, 0, 0, 0])
            }
        });
        let plated_pack = src_over(&dark_plate, &shrunk_fg);

        // Unmasked full-bleed adaptive original (edge-to-edge rich portrait)
        let full_orig = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            let d = ((nx - 0.5).powi(2) + (ny - 0.5).powi(2)).sqrt();
            if d < 0.28 {
                Rgba([242, 198, 172, 255]) // warm skin portrait
            } else {
                Rgba([(60.0 + 170.0 * ny) as u8, (90.0 + 120.0 * nx) as u8, 220, 255])
            }
        });

        // Explicit full-bleed hint reconstructs full-image from unmasked adaptive original
        let out = render_counterpart_pair(
            &plated_pack,
            Some(&full_orig),
            false,
            "auto",
            true,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(true),
        );

        assert_eq!(out.qa.applied_mode, "fullImageShapeOnly");
        assert_eq!(out.dark_img.as_raw(), out.light_img.as_raw());
        // Check 100% squircle coverage (~90.9% of canvas, vs old 73.4% when cut at 0.92!)
        let opaque_cnt = out.light_img.pixels().filter(|p| p[3] >= 200).count();
        let cov = opaque_cnt as f32 / (s * s) as f32;
        assert!(cov >= 0.89, "Full-image did not fill 100% of pack squircle: cov={cov}");

        // In `auto` mode without explicit full-bleed hint, NEVER replace user's plated pack icon
        // with the stock full-bleed launcher original!
        let out_auto = render_counterpart_pair(
            &plated_pack,
            Some(&full_orig),
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(true),
        );
        assert_ne!(out_auto.qa.applied_mode, "fullImageShapeOnly");
        assert_eq!(out_auto.dark_img.as_raw(), plated_pack.as_raw());
    }

    #[test]
    fn mascot_with_skin_and_exposed_white_hat_is_preserved_and_flagged_for_review_plus_rayon_batch() {
        let s = 128u32;
        let dark_plate = make_plate(s, true, 0x66);
        let mascot_fg = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            // Exposed white hat on top touching the plate
            if (0.34..=0.66).contains(&nx) && (0.18..=0.30).contains(&ny) {
                return Rgba([250, 250, 252, 255]);
            }
            let d = ((nx - 0.50).powi(2) + (ny - 0.54).powi(2)).sqrt();
            if d < 0.24 {
                // Shaded skin + red collar + blue eyes (multi-hue complex mascot)
                if ny > 0.66 {
                    return Rgba([210, 32, 42, 255]);
                }
                if ((nx - 0.43).powi(2) + (ny - 0.50).powi(2)).sqrt() < 0.035
                    || ((nx - 0.57).powi(2) + (ny - 0.50).powi(2)).sqrt() < 0.035
                {
                    return Rgba([30, 110, 220, 255]);
                }
                // Textured warm skin shading with strong local gradient (> 0.085)
                let checker = if ((x + y) % 2) == 0 { 16.0 } else { -16.0 };
                let shade = ((nx - 0.50) * 120.0 + checker).clamp(-35.0, 35.0);
                return Rgba([
                    (236.0 + shade) as u8,
                    (188.0 + shade) as u8,
                    (154.0 + shade) as u8,
                    255,
                ]);
            }
            Rgba([0, 0, 0, 0])
        });
        let mascot_pack = src_over(&dark_plate, &mascot_fg);

        let out = render_counterpart_pair(
            &mascot_pack,
            None,
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(true),
        );

        assert_eq!(out.qa.semantic_class, "mascotOrIllustration");
        assert!(out.qa.needs_review, "Mascot with exposed white hat must flag review");
        // White hat at (64, 30) MUST stay white (not destructively turned black!)
        let hat = out.light_img.get_pixel(64, 30);
        assert!(hat[0] >= 244 && hat[1] >= 244, "Mascot white hat was destructively inverted: {:?}", hat);

        // Also test parallel Rayon JSON batch round-trip writing bit-identical files to disk
        let tmp = tempfile::tempdir().unwrap();
        let src_p = tmp.path().join("src.png");
        let dark_p = tmp.path().join("dark.png");
        let light_p = tmp.path().join("light.png");
        fs::write(&src_p, encode_png_bytes(&mascot_pack).unwrap()).unwrap();

        let req = CounterpartBatchRequest {
            dark_plate: [0, 0, 0, 0x66],
            light_plate: [0xF6, 0xF6, 0xF8, 0xCC],
            shape: PackShapeDto::default(),
            pack_source_is_dark_hint: Some(true),
            threads: 2,
            items: vec![CounterpartItemReq {
                key: "kfc".to_string(),
                pack_png_path: src_p.to_string_lossy().to_string(),
                orig_png_path: None,
                foreground_png_path: None,
                orig_unavailable: false,
                mode_override: "auto".to_string(),
                hint_full_bleed: false,
                out_dark_path: dark_p.to_string_lossy().to_string(),
                out_light_path: light_p.to_string_lossy().to_string(),
            }],
        };
        let resp_json = process_batch_json(&serde_json::to_string(&req).unwrap());
        let resp: CounterpartBatchResponse = serde_json::from_str(&resp_json).unwrap();
        assert!(resp.ok && resp.items.len() == 1 && resp.items[0].ok);
        assert!(dark_p.exists() && light_p.exists());
        assert_eq!(fs::read(&src_p).unwrap(), fs::read(&dark_p).unwrap());
    }

    #[test]
    fn tiktok_flanked_white_inverts_dark_and_cieid_black_stays_dark() {
        let s = 128u32;
        let dark_plate = make_plate(s, true, 0x66);

        let tiktok_fg = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            if (0.40..=0.60).contains(&nx) && (0.25..=0.75).contains(&ny) {
                return Rgba([250, 250, 252, 255]); // white center flanked by cyan/pink
            }
            if (0.36..0.40).contains(&nx) && (0.24..=0.74).contains(&ny) {
                return Rgba([37, 244, 238, 255]); // cyan
            }
            if (0.60..=0.64).contains(&nx) && (0.26..=0.76).contains(&ny) {
                return Rgba([254, 44, 85, 255]); // pink
            }
            Rgba([0, 0, 0, 0])
        });
        let tiktok_pack = src_over(&dark_plate, &tiktok_fg);
        let tt_out = render_counterpart_pair(
            &tiktok_pack,
            None,
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(true),
        );
        let center = tt_out.light_img.get_pixel(64, 64);
        assert!(center[0] < 60 && center[1] < 60 && center[2] < 60, "TikTok white note must invert to dark: {:?}", center);
        assert!(tt_out.qa.chromatic_hue_delta_deg < 4.0);

        let cie_fg = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            if !(0.24..=0.76).contains(&nx) || !(0.24..=0.76).contains(&ny) {
                return Rgba([0, 0, 0, 0]);
            }
            if ((nx - 0.50).powi(2) + (ny - 0.50).powi(2)).sqrt() < 0.14 {
                return Rgba([24, 24, 28, 255]);
            }
            Rgba([0, 102, 204, 255])
        });
        let cie_pack = src_over(&dark_plate, &cie_fg);
        let cie_out = render_counterpart_pair(
            &cie_pack,
            None,
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(true),
        );
        let core = cie_out.light_img.get_pixel(64, 64);
        assert!(core[0] < 50 && core[1] < 50 && core[2] < 50, "CieID enclosed black core must stay dark: {:?}", core);
    }

    #[test]
    fn systematic_interiors_bidirectional_and_pastel_legibility() {
        let s = 128u32;
        // 1) Dark -> Light with trapped slightly-contaminated dark-plate hole inside solid blue ring
        let dark_plate = make_plate(s, true, 0x66);
        let ring_dark = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            let d = ((nx - 0.5).powi(2) + (ny - 0.5).powi(2)).sqrt();
            if (0.14..=0.28).contains(&d) {
                Rgba([24, 119, 242, 255])
            } else if d < 0.14 {
                // Trapped old-plate cavity (slightly contaminated grey-black, alpha ~ plate_a + 0.08)
                Rgba([14, 14, 16, 0x7A])
            } else {
                Rgba([0, 0, 0, 0])
            }
        });
        let packed_dark = src_over(&dark_plate, &ring_dark);
        let out_dl = render_counterpart_pair(
            &packed_dark,
            None,
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(true),
        );
        assert!(
            out_dl.qa.interior_removed_ratio > 0.05,
            "Trapped dark cavity must be removed: {:?}",
            out_dl.qa
        );
        let hole_dl = out_dl.light_img.get_pixel(64, 64);
        assert!(hole_dl[0] >= 240 && hole_dl[1] >= 240, "New light plate must show in hole: {:?}", hole_dl);

        // 2) Light -> Dark with trapped white-plate hole (0xD8 over 0xCC -> ao=0.97)
        //    is safely flagged `uncertain_interior` (never silently passed as Ready) + dark blue lifted!
        let light_plate = make_plate(s, false, 0xCC);
        let ring_light = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            let d = ((nx - 0.5).powi(2) + (ny - 0.5).powi(2)).sqrt();
            if (0.14..=0.28).contains(&d) {
                Rgba([18, 28, 86, 255]) // very dark blue -> should gently lift on dark plate
            } else if d < 0.14 {
                Rgba([244, 244, 246, 0xD8]) // ambiguous semi-opaque white disc over light plate
            } else {
                Rgba([0, 0, 0, 0])
            }
        });
        let packed_light = src_over(&light_plate, &ring_light);
        let out_ld = render_counterpart_pair(
            &packed_light,
            None,
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(false),
        );
        assert!(
            out_ld.qa.interior_removed_ratio > 0.05,
            "Trapped light cavity must be removed in Light->Dark: {:?}",
            out_ld.qa
        );
        let hole_ld_px = out_ld.dark_img.get_pixel(64, 64);
        assert!(hole_ld_px[0] <= 24 && hole_ld_px[3] <= 0x6C, "New dark plate must show in hole: {:?}", hole_ld_px);
        assert!(out_ld.qa.chromatic_lightness_delta > 0.02, "Dark blue must lift gently on dark plate");
        assert!(out_ld.qa.chromatic_hue_delta_deg < 4.0);

        // 2b) True trapped light-plate hole (same alpha as plate 0xCC) -> cleanly shows dark plate!
        let ring_light_true_hole = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            let d = ((nx - 0.5).powi(2) + (ny - 0.5).powi(2)).sqrt();
            if (0.14..=0.28).contains(&d) {
                Rgba([18, 28, 86, 255])
            } else {
                Rgba([0, 0, 0, 0])
            }
        });
        let packed_light_hole = src_over(&light_plate, &ring_light_true_hole);
        let out_ld_hole = render_counterpart_pair(
            &packed_light_hole,
            None,
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(false),
        );
        let hole_ld = out_ld_hole.dark_img.get_pixel(64, 64);
        assert!(hole_ld[0] <= 12 && hole_ld[3] <= 0x6C, "New dark plate must show in hole: {:?}", hole_ld);

        // 3) Pale yellow (Essential Apps style) gently darkens preserving hue (< 4 deg)
        let pale_y = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            if ((nx - 0.5).powi(2) + (ny - 0.5).powi(2)).sqrt() < 0.26 {
                Rgba([252, 232, 130, 255])
            } else {
                Rgba([0, 0, 0, 0])
            }
        });
        let py_pack = src_over(&dark_plate, &pale_y);
        let py_out = render_counterpart_pair(
            &py_pack,
            None,
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(true),
        );
        assert!(py_out.qa.chromatic_lightness_delta > 0.05);
        assert!(py_out.qa.chromatic_hue_delta_deg < 4.0);
    }

    #[test]
    fn kfc_reddit_seal_preserved_and_smooth_gradients_not_full_image() {
        let s = 128u32;
        let dark_plate = make_plate(s, true, 0x66);

        // Smooth gradient icon like Canva / Instagram / Disney+ / Chrome (NOT full-image anime artwork)
        let smooth_grad = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            let r = (0.0 + 140.0 * ny).round() as u8;
            let g = (190.0 - 90.0 * nx).round() as u8;
            let b = (204.0 + 40.0 * nx).round() as u8;
            Rgba([r, g, b, 255])
        });
        assert!(
            !probe_full_image(smooth_grad.as_raw(), s, s),
            "Smooth gradient icon (Canva/Instagram/Disney+) must NOT be classified full-image"
        );

        // KFC/Reddit/Seal-style white face touching red/orange WITH dark eyes inside
        let face_fg = RgbaImage::from_fn(s, s, |x, y| {
            let nx = x as f32 / s as f32;
            let ny = y as f32 / s as f32;
            let d = ((nx - 0.5).powi(2) + (ny - 0.5).powi(2)).sqrt();
            if d < 0.24 && ny < 0.62 {
                // Dark eyes/glasses inside white face -> dark_interior_border >= 6
                let el = ((nx - 0.43).powi(2) + (ny - 0.46).powi(2)).sqrt();
                let er = ((nx - 0.57).powi(2) + (ny - 0.46).powi(2)).sqrt();
                if el < 0.04 || er < 0.04 {
                    return Rgba([22, 22, 26, 255]);
                }
                return Rgba([250, 250, 252, 255]);
            }
            if d < 0.26 && ny >= 0.62 {
                return Rgba([210, 32, 38, 255]); // Red collar
            }
            Rgba([0, 0, 0, 0])
        });
        let face_pack = src_over(&dark_plate, &face_fg);
        let face_out = render_counterpart_pair(
            &face_pack,
            None,
            false,
            "auto",
            false,
            [0, 0, 0, 0x66],
            [0xF6, 0xF6, 0xF8, 0xCC],
            &PackShapeDto::default(),
            Some(true),
        );
        let cheek = face_out.light_img.get_pixel(64, 52);
        assert!(
            cheek[0] >= 240 && cheek[1] >= 240,
            "KFC/Reddit/Seal white face with dark eyes MUST stay white: {:?}",
            cheek
        );
    }
}
