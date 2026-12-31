use std::f32::consts::PI;

// ---------------------------------------------------------------------------
// Color math: sRGB <-> Linear <-> OKLab <-> OKLCh + WCAG relative luminance
// ---------------------------------------------------------------------------

pub(crate) use crate::color::srgb_u8_to_linear as srgb_to_lin;

#[inline]
pub(crate) fn srgb_f_to_lin(c: f32) -> f32 {
    let c = c.clamp(0.0, 1.0);
    if c <= 0.04045 {
        c / 12.92
    } else {
        ((c + 0.055) / 1.055).powf(2.4)
    }
}

#[inline]
pub(crate) fn lin_to_srgb_f(c: f32) -> f32 {
    let c = c.clamp(0.0, 1.0);
    if c <= 0.0031308 {
        12.92 * c
    } else {
        1.055 * c.powf(1.0 / 2.4) - 0.055
    }
}

#[inline]
pub fn rel_lum_u8(r: u8, g: u8, b: u8) -> f32 {
    0.2126 * srgb_to_lin(r) + 0.7152 * srgb_to_lin(g) + 0.0722 * srgb_to_lin(b)
}

pub use crate::color::contrast_ratio;

#[inline]
pub(crate) fn rgb_to_oklab(r: f32, g: f32, b: f32) -> (f32, f32, f32) {
    let rl = srgb_f_to_lin(r);
    let gl = srgb_f_to_lin(g);
    let bl = srgb_f_to_lin(b);
    let l = 0.41222147 * rl + 0.53633254 * gl + 0.051445993 * bl;
    let m = 0.2119035 * rl + 0.6806995 * gl + 0.10739696 * bl;
    let s = 0.08830246 * rl + 0.28171884 * gl + 0.6299787 * bl;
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
pub(crate) fn oklab_to_oklch(l: f32, a: f32, b: f32) -> (f32, f32, f32) {
    let c = (a * a + b * b).sqrt();
    let mut h = b.atan2(a) * 180.0 / PI;
    if h < 0.0 {
        h += 360.0;
    }
    (l, c, h)
}

#[inline]
pub(crate) fn oklch_to_rgb_gamut_safe(l_in: f32, c_in: f32, h_deg: f32) -> [u8; 3] {
    let l = l_in.clamp(0.0, 1.0);
    let hr = h_deg.to_radians();
    let (sh, ch) = hr.sin_cos();

    let eval = |c_scale: f32| -> (f32, f32, f32) {
        let a = c_in * c_scale * ch;
        let b = c_in * c_scale * sh;
        let l_ = l + 0.39633778 * a + 0.21580376 * b;
        let m_ = l - 0.105561346 * a - 0.06385417 * b;
        let s_ = l - 0.08948418 * a - 1.2914855 * b;
        let ll = l_ * l_ * l_;
        let mm = m_ * m_ * m_;
        let ss = s_ * s_ * s_;
        (
            4.0767417 * ll - 3.3077116 * mm + 0.23096994 * ss,
            -1.268438 * ll + 2.6097574 * mm - 0.34131938 * ss,
            -0.0041960863 * ll - 0.7034186 * mm + 1.7076147 * ss,
        )
    };

    let in_gamut = |(r, g, b): (f32, f32, f32)| -> bool {
        (-1e-4..=1.0001).contains(&r)
            && (-1e-4..=1.0001).contains(&g)
            && (-1e-4..=1.0001).contains(&b)
    };

    let mut rgb = eval(1.0);
    if !in_gamut(rgb) {
        let mut lo = 0.0f32;
        let mut hi = 1.0f32;
        for _ in 0..10 {
            let mid = 0.5 * (lo + hi);
            let test = eval(mid);
            if in_gamut(test) {
                lo = mid;
                rgb = test;
            } else {
                hi = mid;
            }
        }
    }

    [
        (lin_to_srgb_f(rgb.0) * 255.0).round().clamp(0.0, 255.0) as u8,
        (lin_to_srgb_f(rgb.1) * 255.0).round().clamp(0.0, 255.0) as u8,
        (lin_to_srgb_f(rgb.2) * 255.0).round().clamp(0.0, 255.0) as u8,
    ]
}

#[inline]
pub(crate) fn oklab_to_rgb_gamut_safe(l_in: f32, a_in: f32, b_in: f32) -> [u8; 3] {
    let l = l_in.clamp(0.0, 1.0);
    let eval = |s: f32| -> (f32, f32, f32) {
        let a = a_in * s;
        let b = b_in * s;
        let l_ = l + 0.39633778 * a + 0.21580376 * b;
        let m_ = l - 0.105561346 * a - 0.06385417 * b;
        let s_ = l - 0.08948418 * a - 1.2914855 * b;
        let ll = l_ * l_ * l_;
        let mm = m_ * m_ * m_;
        let ss = s_ * s_ * s_;
        (
            4.0767417 * ll - 3.3077116 * mm + 0.23096994 * ss,
            -1.268438 * ll + 2.6097574 * mm - 0.34131938 * ss,
            -0.0041960863 * ll - 0.7034186 * mm + 1.7076147 * ss,
        )
    };
    let in_gamut = |(r, g, b): (f32, f32, f32)| -> bool {
        (-1e-4..=1.0001).contains(&r)
            && (-1e-4..=1.0001).contains(&g)
            && (-1e-4..=1.0001).contains(&b)
    };
    let mut rgb = eval(1.0);
    if !in_gamut(rgb) {
        let mut lo = 0.0f32;
        let mut hi = 1.0f32;
        for _ in 0..8 {
            let mid = 0.5 * (lo + hi);
            let test = eval(mid);
            if in_gamut(test) {
                lo = mid;
                rgb = test;
            } else {
                hi = mid;
            }
        }
    }
    [
        (lin_to_srgb_f(rgb.0) * 255.0).round().clamp(0.0, 255.0) as u8,
        (lin_to_srgb_f(rgb.1) * 255.0).round().clamp(0.0, 255.0) as u8,
        (lin_to_srgb_f(rgb.2) * 255.0).round().clamp(0.0, 255.0) as u8,
    ]
}

#[inline]
pub(crate) fn oklab_dist(a: (f32, f32, f32), b: (f32, f32, f32)) -> f32 {
    let dl = a.0 - b.0;
    let da = a.1 - b.1;
    let db = a.2 - b.2;
    (dl * dl + da * da + db * db).sqrt()
}

/// Approximate CIE L* / HCT tone from OKLab lightness (0..100).
#[inline]
pub(crate) fn ok_l_to_tone_approx(l_ok: f32) -> f32 {
    (l_ok * 100.0).clamp(0.0, 100.0)
}

/// Composite a foreground RGBA pixel over an opaque backdrop RGB.
#[inline]
pub(crate) fn composite_over(fg: [u8; 4], bg: [u8; 3]) -> [u8; 3] {
    let a = fg[3] as f32 / 255.0;
    let inv = 1.0 - a;
    [
        (fg[0] as f32 * a + bg[0] as f32 * inv).round().clamp(0.0, 255.0) as u8,
        (fg[1] as f32 * a + bg[1] as f32 * inv).round().clamp(0.0, 255.0) as u8,
        (fg[2] as f32 * a + bg[2] as f32 * inv).round().clamp(0.0, 255.0) as u8,
    ]
}

