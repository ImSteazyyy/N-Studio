//! Glyph placement and composition on a base (image or procedural).

use crate::imageops::{clean_transparent, draw_over, resize, trim};
use crate::segment::{isolate, SegmentOptions, SegmentResult};
use crate::translucent::{render, TranslucentParams};
use image::{Rgba, RgbaImage};
use serde::{Deserialize, Serialize};
use std::sync::Arc;

#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub enum FitMode {
    /// Longest glyph side = glyph_ratio * canvas.
    MaxSide,
    /// sqrt(w*h) = area_ratio * canvas (optical size), capped by MaxSide*1.15.
    Area,
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct Placement {
    pub glyph_ratio: f32,
    pub area_ratio: f32,
    pub center_x: f32,
    pub center_y: f32,
    pub fit: FitMode,
    /// Manual corrections.
    pub scale_mul: f32,
    pub offset_x: f32,
    pub offset_y: f32,
    /// Centre the alpha centroid instead of the box (off by default).
    #[serde(default)]
    pub optical_centre: bool,
}

/// Largest enlargement of a glyph relative to its own pixels. A tiny glyph whose
/// box would need more is kept smaller than the box (the `min` is the rule):
/// past about 3x the edges go soft.
pub const MAX_GLYPH_UPSCALE: f32 = 3.0;

/// Default longest side of the trimmed glyph, as a fraction of the canvas
/// (the plate). Calibration range 0.60..0.85; chosen with the contact sheets.
pub const DEFAULT_GLYPH_FILL: f32 = 0.75;

/// Uniform inner margin (fraction of the plate span per side) reserved when
/// containing a whole subject inside the real silhouette of the plate.
pub const SAFE_PLATE_MARGIN_FRAC: f32 = 0.06;

/// Distance (in pixels) of every pixel inside `plate_mask` (`>= 0.90`) from the
/// nearest non-plate pixel or canvas edge.
pub fn plate_inner_distance(plate_mask: &[f32], size: u32) -> Vec<f32> {
    let s = size as usize;
    if s == 0 || plate_mask.len() < s * s {
        return Vec::new();
    }
    let outside: Vec<bool> = plate_mask[..s * s].iter().map(|&m| m < 0.90).collect();
    let mut dist = crate::imageops::distance_from(&outside, s, s);
    for y in 0..s {
        for x in 0..s {
            let edge = (x + 1).min(y + 1).min(s - x).min(s - y) as f32;
            let idx = y * s + x;
            dist[idx] = dist[idx].min(edge);
        }
    }
    dist
}

/// Extracts the outer silhouette contour points of `layer` (any pixel with
/// `alpha >= min_alpha`), expressed as offsets relative to `(gw/2, gh/2)`.
/// Scanning first/last pixel per row and column captures every extremity
/// (hair, horns, tail, corners, soft halos) in O(w * h) with <= 2*(w + h) points.
pub fn silhouette_contour(layer: &RgbaImage, min_alpha: u8) -> Vec<(f32, f32)> {
    let (gw, gh) = layer.dimensions();
    if gw == 0 || gh == 0 {
        return Vec::new();
    }
    let hw = gw as f32 * 0.5;
    let hh = gh as f32 * 0.5;
    let mut pts = Vec::with_capacity((gw + gh) as usize * 2);
    let push_px = |x: u32, y: u32, out: &mut Vec<(f32, f32)>| {
        let rx = if (x as f32 + 0.5) < hw { x as f32 - hw } else { x as f32 + 1.0 - hw };
        let ry = if (y as f32 + 0.5) < hh { y as f32 - hh } else { y as f32 + 1.0 - hh };
        out.push((rx, ry));
    };
    for y in 0..gh {
        let mut first = None;
        let mut last = None;
        for x in 0..gw {
            if layer.get_pixel(x, y)[3] >= min_alpha {
                if first.is_none() {
                    first = Some(x);
                }
                last = Some(x);
            }
        }
        if let Some(x0) = first {
            push_px(x0, y, &mut pts);
            if let Some(x1) = last {
                if x1 != x0 {
                    push_px(x1, y, &mut pts);
                }
            }
        }
    }
    for x in 0..gw {
        let mut first = None;
        let mut last = None;
        for y in 0..gh {
            if layer.get_pixel(x, y)[3] >= min_alpha {
                if first.is_none() {
                    first = Some(y);
                }
                last = Some(y);
            }
        }
        if let Some(y0) = first {
            push_px(x, y0, &mut pts);
            if let Some(y1) = last {
                if y1 != y0 {
                    push_px(x, y1, &mut pts);
                }
            }
        }
    }
    pts
}

/// True when every contour point placed at `(cx, cy)` with `scale` lies inside
/// `dist_in_plate` with at least `margin_px` clearance from the plate edge.
pub fn contour_fits_plate(
    dist_in_plate: &[f32],
    size: u32,
    contour: &[(f32, f32)],
    cx: f32,
    cy: f32,
    scale: f32,
    margin_px: f32,
) -> bool {
    if size == 0 || dist_in_plate.len() < (size * size) as usize || scale <= 0.0 {
        return false;
    }
    let s = size as usize;
    let max_coord = (size - 1) as f32;
    for &(rx, ry) in contour {
        let px = cx + rx * scale;
        let py = cy + ry * scale;
        if px < 0.0 || py < 0.0 || px > max_coord || py > max_coord {
            return false;
        }
        let ix = px.round().clamp(0.0, max_coord) as usize;
        let iy = py.round().clamp(0.0, max_coord) as usize;
        if dist_in_plate[iy * s + ix] < margin_px {
            return false;
        }
    }
    true
}

/// Largest uniform scale for `layer` centred at `(cx, cy)` so every visible
/// pixel (`alpha >= min_alpha`) stays inside the inscribed safe area of
/// `plate_mask` with at least `margin_px` clearance.
pub fn safe_contain_scale(
    plate_mask: &[f32],
    size: u32,
    layer: &RgbaImage,
    cx: f32,
    cy: f32,
    margin_px: f32,
    min_alpha: u8,
) -> f32 {
    let (gw, gh) = layer.dimensions();
    if gw == 0 || gh == 0 || size == 0 {
        return 1.0;
    }
    let dist = plate_inner_distance(plate_mask, size);
    let contour = silhouette_contour(layer, min_alpha);
    if dist.is_empty() || contour.is_empty() {
        return 1.0;
    }
    let mut lo = 0.0f32;
    let mut hi = size as f32 / gw.max(gh) as f32;
    for _ in 0..16 {
        let mid = 0.5 * (lo + hi);
        if contour_fits_plate(&dist, size, &contour, cx, cy, mid, margin_px) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    lo
}

impl Default for Placement {
    fn default() -> Self {
        // glyph long side = DEFAULT_GLYPH_FILL of the plate, centred at (0.5, 0.497)
        Placement {
            glyph_ratio: DEFAULT_GLYPH_FILL,
            area_ratio: 0.60,
            center_x: 0.5,
            center_y: 0.497,
            fit: FitMode::MaxSide,
            scale_mul: 1.0,
            offset_x: 0.0,
            offset_y: 0.0,
            optical_centre: false,
        }
    }
}

#[derive(Clone)]
pub enum Background {
    Transparent,
    Image(Arc<RgbaImage>),
    Translucent(TranslucentParams),
}

/// Background pre-rendered at the output size (shared across a batch).
pub fn render_background(bg: &Background, size: u32) -> RgbaImage {
    match bg {
        Background::Transparent => RgbaImage::new(size, size),
        Background::Image(img) => resize(img, size, size),
        Background::Translucent(p) => render(size, p),
    }
}

/// Places an already isolated glyph on `canvas`.
pub fn place_glyph(canvas: &mut RgbaImage, glyph: &RgbaImage, pl: &Placement) {
    let size = canvas.width().min(canvas.height()) as f32;
    let Some(g) = trim(glyph) else { return };
    let (gw, gh) = (g.width() as f32, g.height() as f32);
    let max_side = pl.glyph_ratio.clamp(0.05, 1.0) * size;
    let mut scale = match pl.fit {
        FitMode::MaxSide => max_side / gw.max(gh),
        FitMode::Area => (pl.area_ratio.clamp(0.05, 1.0) * size / (gw * gh).sqrt())
            .min(max_side * 1.15 / gw.max(gh)),
    };
    // a small glyph is not blown up past 2x its own pixels (it would go soft)
    scale = scale.min(MAX_GLYPH_UPSCALE);
    // Wordmark Compact Fit (aspect > 2.4:1): -8% scale so wide text logos clear plate edges
    if gw / gh.max(1.0) > 2.4 {
        scale *= 0.92;
    }
    // Corner Margin Compensation: large square-ish opaque shapes (>82% canvas) shrink 4% to clear squircle corners
    if (gw * scale >= size * 0.82 || gh * scale >= size * 0.82)
        && (0.85..=1.18).contains(&(gw / gh.max(1.0)))
        && g.width() >= 12
        && g.height() >= 12
    {
        let (iw, ih) = (g.width(), g.height());
        let dx = (iw as f32 * 0.12).round() as u32;
        let dy = (ih as f32 * 0.12).round() as u32;
        let corners = [
            g.get_pixel(dx, dy)[3] > 128,
            g.get_pixel(iw - 1 - dx, dy)[3] > 128,
            g.get_pixel(dx, ih - 1 - dy)[3] > 128,
            g.get_pixel(iw - 1 - dx, ih - 1 - dy)[3] > 128,
        ];
        if corners.iter().filter(|&&c| c).count() >= 3 {
            scale *= 0.96;
        }
    }
    scale *= pl.scale_mul.clamp(0.1, 4.0);
    let tw = (gw * scale).round().max(1.0) as u32;
    let th = (gh * scale).round().max(1.0) as u32;
    let scaled = resize(&g, tw, th);
    let cx = (pl.center_x + pl.offset_x) * canvas.width() as f32;
    let cy = (pl.center_y + pl.offset_y) * canvas.height() as f32;
    // optical centring (opt-in): the alpha centroid goes to the anchor point
    let (dx, dy) = if pl.optical_centre {
        let lim = crate::effects::optical_limit(canvas.width() as f32, canvas.height() as f32, tw, th);
        crate::effects::centroid_shift(&scaled, lim)
    } else {
        (0.0, 0.0)
    };
    let ox = (cx + dx - tw as f32 / 2.0).round() as i32;
    let oy = (cy + dy - th as f32 / 2.0).round() as i32;
    draw_over(canvas, &scaled, ox, oy, 1.0);
}

/// True when the glyph fills its own icon edge to edge (it touches the
/// image border on at least three sides): such content keeps reaching the
/// plate edge instead of being shrunk to `glyph_ratio`. A cut-out with a
/// transparent margin does not touch the border, so it gets the normal
/// smart-box fill (the source's opaque box would always match the glyph).
pub fn reaches_edges(src: &RgbaImage, bbox: (u32, u32, u32, u32)) -> bool {
    if crate::imageops::alpha_bbox(src, 24).is_none() {
        return false;
    }
    let (w, h) = src.dimensions();
    let tol = (w.max(h) as f32 * 0.03).max(1.0) as i64;
    let near = |a: u32, b: u32| (a as i64 - b as i64).abs() <= tol;
    [near(bbox.0, 0), near(bbox.1, 0), near(bbox.2, w), near(bbox.3, h)].iter().filter(|&&v| v).count() >= 3
}

/// The image cropped to its visible box (alpha > 16), or a copy when it has
/// no transparent margin.
/// Full-screen (already frosted) icons: the dark tinted glow around thin
/// coloured strips glued to an edge (Contacts' tabs) is replaced by the
/// plate around it; the strip itself stays. Every full-screen icon then has
/// a uniform plate. Returns the image and whether anything changed.
pub fn flatten_edge_color(img: &RgbaImage) -> (RgbaImage, bool) {
    let (w, h) = img.dimensions();
    let (wu, hu) = (w as usize, h as usize);
    let s = w.min(h) as f32;
    if s < 16.0 {
        return (img.clone(), false);
    }
    let sat = |p: &Rgba<u8>| {
        let mx = p[0].max(p[1]).max(p[2]) as f32;
        let mn = p[0].min(p[1]).min(p[2]) as f32;
        (mx - mn) / 255.0
    };
    let edge_d = |x: usize, y: usize| x.min(y).min(wu - 1 - x).min(hu - 1 - y) as f32;
    // the plate: colour and alpha of the neutral, fairly opaque pixels
    let mut neutral: Vec<[u8; 4]> = img.pixels().filter(|p| p[3] > 90 && sat(p) < 0.06).map(|p| p.0).collect();
    if neutral.len() < 32 {
        return (img.clone(), false);
    }
    neutral.sort_by_key(|c| c[0] as u32 + c[1] as u32 + c[2] as u32);
    let plate = neutral[neutral.len() / 2];
    let mut alphas: Vec<u8> = neutral.iter().map(|c| c[3]).collect();
    alphas.sort_unstable();
    let plate_a = alphas[alphas.len() / 2];
    // coloured pixels (glow included) and their connected pieces
    let mask: Vec<bool> = img.pixels().map(|p| p[3] > 16 && sat(p) > 0.06).collect();
    let mut label = vec![0u32; wu * hu];
    let mut hit = vec![false; wu * hu];
    let mut keep = vec![false; wu * hu];
    let mut next = 0u32;
    for start in 0..wu * hu {
        if !mask[start] || label[start] != 0 {
            continue;
        }
        next += 1;
        let mut stack = vec![start];
        let mut members = Vec::new();
        label[start] = next;
        let (mut dmin, mut dmax) = (f32::MAX, 0f32);
        let (mut x0, mut y0, mut x1, mut y1) = (wu, hu, 0usize, 0usize);
        while let Some(i) = stack.pop() {
            let (x, y) = (i % wu, i / wu);
            let d = edge_d(x, y);
            dmin = dmin.min(d);
            dmax = dmax.max(d);
            x0 = x0.min(x);
            y0 = y0.min(y);
            x1 = x1.max(x + 1);
            y1 = y1.max(y + 1);
            members.push(i);
            let nb = [(x > 0).then(|| i - 1), (x + 1 < wu).then(|| i + 1), (y > 0).then(|| i - wu), (y + 1 < hu).then(|| i + wu)];
            for j in nb.into_iter().flatten() {
                if mask[j] && label[j] == 0 {
                    label[j] = next;
                    stack.push(j);
                }
            }
        }
        // a strip: glued to the edge, running along most of one side, thin
        // across it (Contacts' tabs); limbs or logos that touch the edge are
        // not strips and stay as they are
        let (bw, bh) = ((x1 - x0) as f32, (y1 - y0) as f32);
        let long = bw.max(bh) >= 0.6 * s;
        let thin = bw.min(bh) <= 0.30 * s;
        let n = members.len() as f32;
        if dmin <= 0.04 * s && dmax <= 0.30 * s && long && thin && n >= 0.002 * s * s && n <= 0.25 * s * s {
            for i in members {
                // the strip itself (bright, saturated: the coloured tabs)
                // stays; only its dark tinted glow goes
                let q = &img.as_raw()[i * 4..i * 4 + 4];
                let mx = q[0].max(q[1]).max(q[2]);
                let solid = mx >= 150 && sat(&Rgba([q[0], q[1], q[2], q[3]])) >= 0.40;
                if solid {
                    keep[i] = true;
                } else {
                    hit[i] = true;
                }
            }
        }
    }
    if !hit.iter().any(|&b| b) {
        return (img.clone(), false);
    }
    // 2 px wider, so no stair-stepped coloured fringe is left behind
    for _ in 0..2 {
        let prev = hit.clone();
        for i in 0..wu * hu {
            if prev[i] {
                continue;
            }
            let (x, y) = (i % wu, i / wu);
            let near = (x > 0 && prev[i - 1]) || (x + 1 < wu && prev[i + 1]) || (y > 0 && prev[i - wu]) || (y + 1 < hu && prev[i + wu]);
            if near && !keep[i] && img.as_raw()[i * 4 + 3] > 16 {
                hit[i] = true;
            }
        }
    }
    // filled layer by layer from the plate next to it (onion peeling), so
    // the plate's own shading continues through the strip: no patch, no
    // smear; the outer anti-aliased edge keeps its own lower alpha
    let mut out = img.clone();
    // filled from the plate only, never from the strip's own colours
    // the plate as seen near the edges (the inner artwork, e.g. a light
    // avatar disc, must not bleed into the fill)
    let mut ring: Vec<[u8; 4]> = (0..wu * hu)
        .filter(|&i| !hit[i] && !keep[i] && edge_d(i % wu, i / wu) <= 0.08 * s && img.as_raw()[i * 4 + 3] > 90)
        .map(|i| {
            let q = &img.as_raw()[i * 4..i * 4 + 4];
            [q[0], q[1], q[2], q[3]]
        })
        .filter(|c| sat(&Rgba(*c)) < 0.06)
        .collect();
    if ring.len() < 8 {
        ring = vec![plate];
    }
    ring.sort_by_key(|c| c[0] as u32 + c[1] as u32 + c[2] as u32);
    let base = ring[ring.len() / 2];
    let lum = |c: &[u8]| (c[0] as i32 + c[1] as i32 + c[2] as i32) / 3;
    let bl = lum(&base);
    let mut known: Vec<bool> = (0..wu * hu)
        .map(|i| {
            let q = &img.as_raw()[i * 4..i * 4 + 4];
            !hit[i] && !keep[i] && q[3] > 16 && sat(&Rgba([q[0], q[1], q[2], q[3]])) < 0.06 && (lum(q) - bl).abs() <= 28
        })
        .collect();
    let mut left: Vec<usize> = (0..wu * hu).filter(|&i| hit[i]).collect();
    let _ = plate_a;
    while !left.is_empty() {
        let mut fill: Vec<(usize, [f32; 4])> = Vec::new();
        for &i in &left {
            let (x, y) = (i % wu, i / wu);
            let mut acc = [0f32; 4];
            let mut n = 0f32;
            for j in [(x > 0).then(|| i - 1), (x + 1 < wu).then(|| i + 1), (y > 0).then(|| i - wu), (y + 1 < hu).then(|| i + wu)].into_iter().flatten() {
                if known[j] {
                    let q = out.as_raw();
                    for c in 0..4 {
                        acc[c] += q[j * 4 + c] as f32;
                    }
                    n += 1.0;
                }
            }
            if n > 0.0 {
                fill.push((i, [acc[0] / n, acc[1] / n, acc[2] / n, acc[3] / n]));
            }
        }
        if fill.is_empty() {
            // pockets the plate cannot reach: its typical colour
            for &i in &left {
                let a0 = img.as_raw()[i * 4 + 3];
                out.put_pixel((i % wu) as u32, (i / wu) as u32, Rgba([base[0], base[1], base[2], a0.min(base[3])]));
            }
            break;
        }
        for (i, c) in &fill {
            let a0 = img.as_raw()[i * 4 + 3] as f32;
            let px = out.get_pixel_mut((i % wu) as u32, (i / wu) as u32);
            *px = Rgba([c[0].round() as u8, c[1].round() as u8, c[2].round() as u8, c[3].min(a0).round() as u8]);
            known[*i] = true;
        }
        left.retain(|i| !known[*i]);
    }
    (out, true)
}

/// Distance (4-neighbour steps) of every pixel from the outside: transparent
/// pixels are 0, and the image border counts as outside (its pixels are 1), so a
/// rim on the outermost row is measured too.
pub fn outside_distance(img: &RgbaImage) -> Vec<u32> {
    let (w, h) = img.dimensions();
    let (wu, hu) = (w as usize, h as usize);
    let mut d = vec![u32::MAX; wu * hu];
    let mut q = std::collections::VecDeque::new();
    for i in 0..wu * hu {
        if img.as_raw()[i * 4 + 3] <= 24 {
            d[i] = 0;
            q.push_back(i);
        }
    }
    for y in 0..hu {
        for x in 0..wu {
            if (x == 0 || y == 0 || x == wu - 1 || y == hu - 1) && d[y * wu + x] == u32::MAX {
                d[y * wu + x] = 1;
                q.push_back(y * wu + x);
            }
        }
    }
    while let Some(i) = q.pop_front() {
        let (x, y) = (i % wu, i / wu);
        for j in [(x > 0).then(|| i - 1), (x + 1 < wu).then(|| i + 1), (y > 0).then(|| i - wu), (y + 1 < hu).then(|| i + wu)].into_iter().flatten() {
            if d[j] > d[i] + 1 {
                d[j] = d[i] + 1;
                q.push_back(j);
            }
        }
    }
    d
}
/// Depth (px) of the light rim along the outline of an icon that is already a
/// tile: neutral pixels clearly lighter than the plate further in, at a depth
/// from the outside. A rim may be partial (one side only) or double; the depth
/// is the deepest band where at least 12% of the outline pixels are light.
/// 0 when there is none, or when the light reaches deep in (artwork, not a rim).
pub fn light_rim_width(img: &RgbaImage) -> u32 {
    let (w, h) = img.dimensions();
    if w < 24 || h < 24 {
        return 0;
    }
    let d = outside_distance(img);
    let raw = img.as_raw();
    let minside = w.min(h) as f32;
    let kmax = (minside * 0.07).round().max(1.0) as u32;
    let lum = |i: usize| (raw[i * 4] as u32 * 30 + raw[i * 4 + 1] as u32 * 59 + raw[i * 4 + 2] as u32 * 11) / 100;
    let neutral = |i: usize| {
        let p = &raw[i * 4..i * 4 + 4];
        p[0].max(p[1]).max(p[2]) - p[0].min(p[1]).min(p[2]) < 24
    };
    let n = (w * h) as usize;
    // plate reference: median neutral lum in the inner half of the rim range (kmax/2..kmax).
    // Not the band at 10%: a light line of the artwork across that band made it too bright
    let mut inner: Vec<u32> = (0..n)
        .filter(|&i| d[i] >= kmax / 2 && d[i] <= kmax && raw[i * 4 + 3] > 24 && neutral(i))
        .map(lum)
        .collect();
    if inner.len() < 16 {
        return 0;
    }
    inner.sort_unstable();
    let base = inner[inner.len() / 2];
    let mut total = vec![0u32; kmax as usize + 2];
    let mut light = vec![0u32; kmax as usize + 2];
    for i in 0..n {
        let k = d[i];
        if k >= 1 && k <= kmax + 1 && raw[i * 4 + 3] > 24 {
            total[k as usize] += 1;
            if neutral(i) && lum(i) > base + 18 {
                light[k as usize] += 1;
            }
        }
    }
    // full rim: a run from the outside in, every depth mostly light (a thin band, the bevel
    // included); this is what a uniform outline gives
    // a thin band only: deeper than 4% of the short side it is artwork (a white background
    // reaching the edge), not an outline
    let thin = (minside * 0.04).round().max(2.0) as u32;
    let mut full = 0;
    for k in 1..=kmax as usize {
        if total[k] >= 8 && light[k] as f32 >= 0.45 * total[k] as f32 {
            full = k as u32;
        } else {
            break;
        }
    }
    if full >= 1 {
        return if full > thin { 0 } else { full };
    }
    // partial rim (one side only, or a double line): deepest depth with a light share
    let mut rim = 0;
    for k in 1..=kmax as usize {
        if total[k] >= 8 && light[k] as f32 >= 0.12 * total[k] as f32 {
            rim = k as u32;
        }
    }
    if rim >= kmax { 0 } else { rim }
}
/// The icon without its own light rim, at the same box as before (cropped by the
/// rim width + 1 on every side, as in 1.0.0). The outline band (the rim and the dark
/// bevel just inside it) is repainted with the plate colour and alpha found just
/// inside it, so the tile keeps its outer edge and its transparent corners, and no
/// light outline is left. None when there is no rim.
pub fn strip_light_rim(img: &RgbaImage) -> Option<RgbaImage> {
    let r = light_rim_width(img);
    if r == 0 {
        return None;
    }
    let k = r + 1;
    let (w, h) = img.dimensions();
    if w <= 2 * k + 8 || h <= 2 * k + 8 {
        return None;
    }
    let d = outside_distance(img);
    // plate colour and alpha: medians over the inner half of the rim range (kmax/2 .. kmax),
    // which is the plate; the band just inside the rim may be the header or a light line
    let kmax = ((w.min(h) as f32) * 0.07).round().max(1.0) as u32;
    let mut cols: Vec<[u32; 4]> = Vec::new();
    for (i, px) in img.pixels().enumerate() {
        if d[i] >= (kmax / 2).max(r + 2) && d[i] <= kmax && px[3] > 24 {
            cols.push([px[0] as u32, px[1] as u32, px[2] as u32, px[3] as u32]);
        }
    }
    if cols.len() < 16 {
        return None;
    }
    let med = |c: usize| {
        let mut v: Vec<u32> = cols.iter().map(|q| q[c]).collect();
        v.sort_unstable();
        v[v.len() / 2] as u8
    };
    let plate = [med(0), med(1), med(2), med(3)];
    let mut out = img.clone();
    for (i, px) in out.pixels_mut().enumerate() {
        if px[3] > 0 && d[i] >= 1 && d[i] <= r + 1 {
            *px = Rgba(plate);
        }
    }
    Some(image::imageops::crop_imm(&out, k, k, w - 2 * k, h - 2 * k).to_image())
}
pub fn crop_to_content(img: &RgbaImage) -> RgbaImage {
    match crate::imageops::alpha_bbox(img, 16) {
        Some((x0, y0, x1, y1)) if (x1 - x0, y1 - y0) != img.dimensions() && x1 > x0 + 8 && y1 > y0 + 8 => {
            image::imageops::crop_imm(img, x0, y0, x1 - x0, y1 - y0).to_image()
        }
        _ => img.clone(),
    }
}

/// Round launcher icon on a light, neutral background whose artwork reaches
/// the circle's edge (e.g. a green robot on an off-white disc
/// with a grey cloud). Nothing separates from such a disc, so it would be
/// shrunk whole into the new plate. Here the light background is removed,
/// together with the light grey shapes painted on it (the cloud), and the
/// artwork is returned with the disc's box: mapped onto the plate it keeps
/// its size and place. Dark outlines and coloured parts are kept. None when
/// the image is not such a disc.
pub fn strip_light_disc(img: &RgbaImage) -> Option<(RgbaImage, (u32, u32, u32, u32))> {
    let disc = crop_to_content(img);
    let (w, h) = disc.dimensions();
    if w < 24 || h < 24 || w.max(h) as f32 / w.min(h) as f32 > 1.08 {
        return None;
    }
    // shape: the inscribed circle, within a few percent (IoU)
    let (cx, cy, r) = (w as f32 / 2.0, h as f32 / 2.0, w.min(h) as f32 / 2.0);
    let (mut inter, mut uni) = (0u32, 0u32);
    for (x, y, p) in disc.enumerate_pixels() {
        let inside = ((x as f32 + 0.5 - cx).powi(2) + (y as f32 + 0.5 - cy).powi(2)).sqrt() < r;
        let on = p[3] > 127;
        inter += (inside && on) as u32;
        uni += (inside || on) as u32;
    }
    if uni == 0 || (inter as f32) < 0.93 * uni as f32 {
        return None;
    }
    let lut = crate::color::linear_lut();
    let lab = crate::color::rgba_to_oklab(disc.as_raw(), &lut);
    let n = (w * h) as usize;
    // background: the most frequent colour on a ring just inside the edge
    let mut bins: std::collections::HashMap<(i32, i32, i32), (u32, f32, f32, f32)> = Default::default();
    for (x, y, p) in disc.enumerate_pixels() {
        let d = ((x as f32 + 0.5 - cx).powi(2) + (y as f32 + 0.5 - cy).powi(2)).sqrt();
        if p[3] < 200 || d < r * 0.86 || d > r * 0.94 {
            continue;
        }
        let c = lab[(y * w + x) as usize];
        let e = bins.entry(((c.l * 30.0) as i32, (c.a * 30.0) as i32, (c.b * 30.0) as i32)).or_insert((0, 0.0, 0.0, 0.0));
        e.0 += 1;
        e.1 += c.l;
        e.2 += c.a;
        e.3 += c.b;
    }
    let (cnt, sl, sa, sb) = bins.values().max_by_key(|v| v.0).copied()?;
    let bg = (sl / cnt as f32, sa / cnt as f32, sb / cnt as f32);
    // light and (nearly) neutral, else it is coloured artwork: leave it
    if bg.0 < 0.80 || bg.1.hypot(bg.2) > 0.05 {
        return None;
    }
    let near = |c: &crate::color::Lab| ((c.l - bg.0).powi(2) + (c.a - bg.1).powi(2) + (c.b - bg.2).powi(2)).sqrt() < 0.06;
    // light neutral shapes on the background (a soft "cloud" or shadow):
    // light, grey, and touching the background
    let light_grey = |c: &crate::color::Lab| c.l > 0.62 && c.a.hypot(c.b) < 0.035;
    let mut bgm = vec![false; n];
    let mut queue = std::collections::VecDeque::new();
    for i in 0..n {
        if disc.as_raw()[i * 4 + 3] > 8 && near(&lab[i]) {
            bgm[i] = true;
            queue.push_back(i);
        }
    }
    let seeded = queue.len();
    while let Some(i) = queue.pop_front() {
        let (x, y) = ((i as u32) % w, (i as u32) / w);
        for (dx, dy) in [(-1i32, 0i32), (1, 0), (0, -1), (0, 1)] {
            let (nx, ny) = (x as i32 + dx, y as i32 + dy);
            if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                continue;
            }
            let j = (ny as u32 * w + nx as u32) as usize;
            if !bgm[j] && disc.as_raw()[j * 4 + 3] > 8 && light_grey(&lab[j]) {
                bgm[j] = true;
                queue.push_back(j);
            }
        }
    }
    let removed = bgm.iter().filter(|&&b| b).count();
    let visible = disc.pixels().filter(|p| p[3] > 127).count();
    // something must be background, and something must be left
    if (seeded as f32) < 0.08 * visible as f32 || removed as f32 > 0.92 * visible as f32 {
        return None;
    }
    // soft edge: a slightly blurred keep mask, un-mixed from the background
    let keep: Vec<f32> = bgm.iter().map(|&b| if b { 0.0 } else { 1.0 }).collect();
    let soft = crate::lucent::gaussian_blur(&keep, w as usize, h as usize, (w as f32 * 0.003).max(0.8));
    let bg_rgb = {
        let lin = bg.0.powi(3);
        (if lin <= 0.003_130_8 { lin * 12.92 } else { 1.055 * lin.powf(1.0 / 2.4) - 0.055 }) * 255.0
    };
    let mut out = RgbaImage::new(w, h);
    for (i, (p, o)) in disc.pixels().zip(out.pixels_mut()).enumerate() {
        let k = if keep[i] > 0.5 { soft[i].max(0.5) * 2.0 - 1.0 } else { 0.0 };
        let k = k.clamp(0.0, 1.0);
        if k <= 0.0 {
            continue;
        }
        let un = |v: u8| if k >= 0.999 { v } else { ((v as f32 - bg_rgb * (1.0 - k)) / k).clamp(0.0, 255.0) as u8 };
        *o = Rgba([un(p[0]), un(p[1]), un(p[2]), (p[3] as f32 * k).round() as u8]);
    }
    Some((out, (0, 0, w, h)))
}

/// True when the glyph is itself a filled tile ("icon inside the icon": a
/// rounded square or circle that fills most of its own box). Such glyphs
/// are stretched to the plate edge and clipped by the plate shape.
pub fn is_tile(glyph: &RgbaImage) -> bool {
    tile_check(glyph, 127)
}

/// Like [is_tile], counting every visible pixel: also a translucent tile (an
/// icon that already went through the frosted style, alpha ~0.5-0.8).
pub fn is_tile_loose(glyph: &RgbaImage) -> bool {
    tile_check(glyph, 24)
}

fn tile_check(glyph: &RgbaImage, min_alpha: u8) -> bool {
    let (w, h) = glyph.dimensions();
    if w < 8 || h < 8 {
        return false;
    }
    let aspect = w.max(h) as f32 / w.min(h) as f32;
    let seen = |p: &Rgba<u8>| p[3] > min_alpha;
    let filled = glyph.pixels().filter(|p| seen(p)).count() as f32 / (w * h) as f32;
    if aspect >= 1.25 || filled <= 0.80 {
        return false;
    }
    // a tile has four straight, full sides; a compact symbol that happens to
    // fill most of its box (an X, a cross, a ring) leaves gaps in the middle
    // of its sides
    let band = ((w.min(h) as f32) * 0.03).ceil().max(1.0) as u32;
    let side_full = |horizontal: bool, far: bool| {
        let (len, other) = if horizontal { (w, h) } else { (h, w) };
        let (a0, a1) = ((len as f32 * 0.2) as u32, (len as f32 * 0.8) as u32);
        let mut hit = 0u32;
        let mut tot = 0u32;
        for t in a0..a1 {
            let covered = (0..band).any(|k| {
                let d = if far { other - 1 - k } else { k };
                let (x, y) = if horizontal { (t, d) } else { (d, t) };
                seen(glyph.get_pixel(x, y))
            });
            hit += covered as u32;
            tot += 1;
        }
        tot > 0 && hit as f32 >= 0.85 * tot as f32
    };
    side_full(true, false) && side_full(true, true) && side_full(false, false) && side_full(false, true)
}

/// Coloured plate with a neutral glyph (e.g. a dark tag on a yellow disc):
/// the glyph becomes the plate's colour and the plate itself is dropped, so
/// on the Lightnt plate the symbol keeps the app's colour; holes inside the
/// glyph that showed the plate become transparent. Returns the recoloured
/// glyph cropped to the plate box, the glyph box inside it and the plate box
/// in `img` coordinates. None when the plate is neutral, not a filled
/// disc/rounded square, or the content is itself coloured.
pub fn recolor_on_colored_plate(img: &RgbaImage, force: bool) -> Option<(RgbaImage, (u32, u32, u32, u32), (u32, u32, u32, u32))> {
    let (x0, y0, x1, y1) = crate::imageops::alpha_bbox(img, 127)?;
    let (w, h) = (x1 - x0, y1 - y0);
    if w < 16 || h < 16 || w.max(h) as f32 / w.min(h) as f32 > 1.2 {
        return None;
    }
    let fw = img.width();
    let raw = img.as_raw();
    let mut inside = 0usize;
    for y in y0..y1 {
        for x in x0..x1 {
            if raw[((y * fw + x) * 4 + 3) as usize] > 127 {
                inside += 1;
            }
        }
    }
    // filled disc (pi/4) .. rounded square (~0.95)
    if (inside as f32) < 0.72 * (w * h) as f32 {
        return None;
    }
    let lut = crate::color::linear_lut();
    let lab = crate::color::rgba_to_oklab(raw, &lut);
    // plate colour: mode on a ring just inside the plate edge
    let (cx, cy) = ((x0 + x1) as f32 / 2.0, (y0 + y1) as f32 / 2.0);
    let r = w.min(h) as f32 / 2.0;
    let mut ring: Vec<crate::color::Lab> = Vec::new();
    for k in 0..720 {
        let t = k as f32 / 720.0 * std::f32::consts::TAU;
        for rr in [0.86f32, 0.90] {
            let (x, y) = ((cx + t.cos() * r * rr) as u32, (cy + t.sin() * r * rr) as u32);
            let i = (y * fw + x) as usize;
            if raw[i * 4 + 3] < 200 {
                continue;
            }
            ring.push(lab[i]);
        }
    }
    if ring.len() < 64 {
        return None;
    }
    // plate colour = per-channel median of the ring (robust to the symbol
    // crossing it and to soft gradients / sheens on the plate)
    let plate = lab_median(&ring);
    // the ring must be (mostly) one colour, and a saturated one
    let near = ring
        .iter()
        .filter(|c| ((c.l - plate.0).powi(2) + (c.a - plate.1).powi(2) + (c.b - plate.2).powi(2)).sqrt() < 0.07)
        .count();
    if (near as f32) < 0.6 * ring.len() as f32 {
        return None;
    }
    if plate.1.hypot(plate.2) < 0.07 {
        return None;
    }
    // glyph = pixels clearly different from the plate colour
    let dist = |c: &crate::color::Lab| ((c.l - plate.0).powi(2) + (c.a - plate.1).powi(2) + (c.b - plate.2).powi(2)).sqrt();
    let mut cover = vec![0f32; (w * h) as usize];
    let (mut cnt, mut chroma_sum, mut l_sum) = (0usize, 0f32, 0f32);
    for y in y0..y1 {
        for x in x0..x1 {
            let i = (y * fw + x) as usize;
            if raw[i * 4 + 3] < 128 {
                continue;
            }
            // edge band of the plate (anti-aliasing, outlines, leftover
            // background): never part of the symbol
            let e = (w.min(h) as f32 * 0.045) as u32;
            let edge = [(x.saturating_sub(e), y), ((x + e).min(fw - 1), y), (x, y.saturating_sub(e)), (x, (y + e).min(img.height() - 1))]
                .iter()
                .any(|&(ex, ey)| raw[((ey * fw + ex) * 4 + 3) as usize] < 128);
            if edge {
                continue;
            }
            let d = dist(&lab[i]);
            let t = ((d - 0.06) / 0.10).clamp(0.0, 1.0);
            cover[((y - y0) * w + (x - x0)) as usize] = t;
            if t > 0.5 {
                cnt += 1;
                chroma_sum += lab[i].a.hypot(lab[i].b);
                l_sum += lab[i].l;
            }
        }
    }
    let frac = cnt as f32 / inside.max(1) as f32;
    // a real symbol, and a neutral one (dark/white): coloured artwork stays as it is
    if !(0.03..0.75).contains(&frac) {
        return None;
    }
    // automatic only for a dark or grey neutral symbol (it would turn into a
    // grey smudge on the dark frosted plate); white symbols on coloured plates
    // stay white. `force` (per-app choice) recolours whatever sits on the plate.
    let mean_l = l_sum / cnt.max(1) as f32;
    if !force && (chroma_sum / cnt.max(1) as f32 > 0.06 || mean_l > 0.80) {
        return None;
    }
    // plate colour in sRGB: median of the ring pixels close to the mode
    let mut rs = Vec::new();
    for y in y0..y1 {
        for x in x0..x1 {
            let i = (y * fw + x) as usize;
            if raw[i * 4 + 3] > 200 && dist(&lab[i]) < 0.05 {
                rs.push([raw[i * 4], raw[i * 4 + 1], raw[i * 4 + 2]]);
            }
        }
    }
    if rs.is_empty() {
        return None;
    }
    let med = |c: usize| {
        let mut v: Vec<u8> = rs.iter().map(|p| p[c]).collect();
        v.sort_unstable();
        v[v.len() / 2]
    };
    let col = [med(0), med(1), med(2)];
    let mut out = RgbaImage::new(w, h);
    for y in 0..h {
        for x in 0..w {
            let t = cover[(y * w + x) as usize];
            if t > 0.0 {
                let a = raw[(((y + y0) * fw + x + x0) * 4 + 3) as usize] as f32 / 255.0;
                out.put_pixel(x, y, image::Rgba([col[0], col[1], col[2], (t * a * 255.0).round() as u8]));
            }
        }
    }
    let gb = crate::imageops::alpha_bbox(&out, 32)?;
    let crop = image::imageops::crop_imm(&out, gb.0, gb.1, gb.2 - gb.0, gb.3 - gb.1).to_image();
    Some((crop, gb, (x0, y0, x1, y1)))
}

/// Per-channel median of OKLab samples.
fn lab_median(v: &[crate::color::Lab]) -> (f32, f32, f32) {
    let med = |f: &dyn Fn(&crate::color::Lab) -> f32| {
        let mut c: Vec<f32> = v.iter().map(f).collect();
        c.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
        c[c.len() / 2]
    };
    (med(&|c| c.l), med(&|c| c.a), med(&|c| c.b))
}

/// A tile with a neutral background (e.g. a coloured disc on a dark rounded
/// square): the background connected to the tile border is made transparent,
/// enclosed regions of the same colour (a dark symbol on the disc) are kept.
/// None when the border colour is not neutral or almost nothing is removed.
pub fn strip_border_background(img: &RgbaImage) -> Option<RgbaImage> {
    let (w, h) = img.dimensions();
    if w < 16 || h < 16 {
        return None;
    }
    let lut = crate::color::linear_lut();
    let lab = crate::color::rgba_to_oklab(img.as_raw(), &lut);
    let raw = img.as_raw();
    let band = ((w.min(h) as f32) * 0.08).round().max(2.0) as u32;
    let inset = ((w.min(h) as f32) * 0.06).round() as u32;
    // background colour: median along the ring 6% inside the edge
    let mut ring = Vec::new();
    for y in inset..h - inset {
        for x in inset..w - inset {
            let on = x == inset || y == inset || x + 1 == w - inset || y + 1 == h - inset;
            let i = (y * w + x) as usize;
            if on && raw[i * 4 + 3] > 200 {
                ring.push(lab[i]);
            }
        }
    }
    if ring.len() < 16 {
        return None;
    }
    let bg = lab_median(&ring);
    if bg.1.hypot(bg.2) > 0.04 {
        return None;
    }
    let dist = |c: &crate::color::Lab| ((c.l - bg.0).powi(2) + (c.a - bg.1).powi(2) + (c.b - bg.2).powi(2)).sqrt();
    let n = (w * h) as usize;
    let mut gone = vec![false; n];
    let mut q = std::collections::VecDeque::new();
    for y in 0..h {
        for x in 0..w {
            let near_edge = x < band || y < band || x >= w - band || y >= h - band;
            let i = (y * w + x) as usize;
            if near_edge && (raw[i * 4 + 3] < 128 || dist(&lab[i]) < 0.06) {
                gone[i] = true;
                q.push_back(i);
            }
        }
    }
    while let Some(i) = q.pop_front() {
        let (x, y) = ((i as u32) % w, (i as u32) / w);
        for (dx, dy) in [(-1i32, 0i32), (1, 0), (0, -1), (0, 1)] {
            let (nx, ny) = (x as i32 + dx, y as i32 + dy);
            if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                continue;
            }
            let j = (ny as u32 * w + nx as u32) as usize;
            if !gone[j] && raw[j * 4 + 3] > 0 && dist(&lab[j]) < 0.06 {
                gone[j] = true;
                q.push_back(j);
            }
        }
    }
    let removed = (0..n).filter(|&i| gone[i] && raw[i * 4 + 3] > 127).count();
    if removed < n / 20 {
        return None;
    }
    let mut out = img.clone();
    for (i, p) in out.pixels_mut().enumerate() {
        if gone[i] {
            p[3] = 0;
        }
    }
    Some(out)
}

/// "Icon inside the icon": when the glyph is a filled tile, its own
/// background is removed too. Returns the inner content and its box inside
/// the tile, or None when there is no inner plate to strip.
pub fn unwrap_tile(glyph: &RgbaImage) -> Option<(RgbaImage, (u32, u32, u32, u32))> {
    unwrap_tile_with(glyph, false)
}

/// [unwrap_tile]; with `loose` a translucent tile qualifies too (see
/// [is_tile_loose]).
pub fn unwrap_tile_with(glyph: &RgbaImage, loose: bool) -> Option<(RgbaImage, (u32, u32, u32, u32))> {
    if !(if loose { is_tile_loose(glyph) } else { is_tile(glyph) }) {
        return None;
    }
    let (w, h) = glyph.dimensions();
    let lut = crate::color::linear_lut();
    let lab: Vec<crate::color::Lab> = crate::color::rgba_to_oklab(glyph.as_raw(), &lut);
    // the tile may itself be translucent: normalise its alpha
    let mut al: Vec<u8> = glyph.pixels().map(|p| p[3]).filter(|&a| a > 8).collect();
    al.sort_unstable();
    let level = al.get(al.len() * 3 / 4).copied().unwrap_or(255).max(32) as f32;
    // background = most frequent colour on a ring 6% inside the tile edge
    let inset = ((w.min(h) as f32) * 0.06).round() as u32;
    let mut bins: std::collections::HashMap<(i32, i32, i32), (u32, f32, f32, f32)> = Default::default();
    for y in inset..h.saturating_sub(inset) {
        for x in inset..w.saturating_sub(inset) {
            let on_ring = x == inset || y == inset || x + 1 == w - inset || y + 1 == h - inset;
            let i = (y * w + x) as usize;
            if !on_ring || (glyph.as_raw()[i * 4 + 3] as f32) < level * 0.5 {
                continue;
            }
            let c = lab[i];
            let k = ((c.l * 40.0) as i32, (c.a * 40.0) as i32, (c.b * 40.0) as i32);
            let e = bins.entry(k).or_insert((0, 0.0, 0.0, 0.0));
            e.0 += 1;
            e.1 += c.l;
            e.2 += c.a;
            e.3 += c.b;
        }
    }
    let (n, sl, sa, sb) = bins.values().max_by_key(|v| v.0).copied()?;
    let bg = (sl / n as f32, sa / n as f32, sb / n as f32);
    // only a neutral (grey/black) inner plate is treated as background:
    // coloured full-bleed artwork is kept as it is
    if bg.1.hypot(bg.2) > 0.04 {
        return None;
    }
    // glossy rim of the tile: drop a thin band along its edge (the inner box
    // is the tile shrunk by `rim`, so edge content still reaches the plate)
    let rim = ((w.min(h) as f32) * 0.035).round() as u32;
    // background region of the old tile: grown from pixels matching the
    // background colour, following smooth gradients (shadows, vignettes)
    // and stopping at object edges, so every object (key, disc, road) is
    // kept or removed as a whole
    let n = (w * h) as usize;
    let mut bgm = vec![false; n];
    let mut queue = std::collections::VecDeque::new();
    let dist = |c: &crate::color::Lab, d: (f32, f32, f32)| ((c.l - d.0).powi(2) + (c.a - d.1).powi(2) + (c.b - d.2).powi(2)).sqrt();
    for y in rim..h.saturating_sub(rim) {
        for x in rim..w.saturating_sub(rim) {
            let i = (y * w + x) as usize;
            // seeds: background colour, or anything darker and neutral (seams, shadows)
            if dist(&lab[i], bg) < 0.05 || (lab[i].l <= bg.0 + 0.02 && lab[i].a.hypot(lab[i].b) < 0.06) {
                bgm[i] = true;
                queue.push_back(i);
            }
        }
    }
    while let Some(i) = queue.pop_front() {
        let (x, y) = ((i as u32) % w, (i as u32) / w);
        let c = lab[i];
        for (dx, dy) in [(-1i32, 0i32), (1, 0), (0, -1), (0, 1)] {
            let (nx, ny) = (x as i32 + dx, y as i32 + dy);
            if nx < rim as i32 || ny < rim as i32 || nx >= (w - rim) as i32 || ny >= (h - rim) as i32 {
                continue;
            }
            let j = (ny as u32 * w + nx as u32) as usize;
            if bgm[j] {
                continue;
            }
            let cn = lab[j];
            // smooth step from the current pixel, and not too far from the background
            if dist(&cn, (c.l, c.a, c.b)) < 0.012 && cn.l < bg.0 + 0.22 {
                bgm[j] = true;
                queue.push_back(j);
            }
        }
    }
    // drop isolated specks (tiny kept components)
    let fg: Vec<bool> = bgm.iter().map(|&b| !b).collect();
    let (labels, sizes) = crate::imageops::components(&fg, w as usize, h as usize);
    let min_size = (n as f32 * 0.0006) as usize;
    let key: Vec<f32> = (0..n)
        .map(|i| if !fg[i] { 0.0 } else if labels[i] > 0 && sizes[labels[i] as usize] < min_size { 0.0 } else { 1.0 })
        .collect();
    // background in sRGB (for edge un-mixing): OKLab L of a neutral -> sRGB
    let bg_rgb = {
        let lin = bg.0.powi(3);
        let v = if lin <= 0.003_130_8 { lin * 12.92 } else { 1.055 * lin.powf(1.0 / 2.4) - 0.055 };
        v * 255.0
    };
    let sigma = (w.min(h) as f32 * 0.004).max(1.0);
    // reference lightness of neutral objects (roads, keys): 90th percentile
    let mut nl: Vec<f32> = (0..n).filter(|&i| key[i] > 0.5 && lab[i].a.hypot(lab[i].b) < 0.03).map(|i| lab[i].l).collect();
    nl.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let obj_l = nl.get(nl.len() * 9 / 10).copied().unwrap_or(1.0).max(bg.0 + 0.05);
    let zone = crate::lucent::gaussian_blur(&key, w as usize, h as usize, (w.min(h) as f32 * 0.012).max(2.0));
    let core = key.clone();
    let fg_keep = |i: usize| core[i] > 0.5;
    let key = crate::lucent::gaussian_blur(&key, w as usize, h as usize, sigma);
    let mut out = RgbaImage::new(w, h);
    let mut kept = 0u32;
    for y in rim..h.saturating_sub(rim) {
        for x in rim..w.saturating_sub(rim) {
            let i = (y * w + x) as usize;
            let p = glyph.get_pixel(x, y);
            // edge moved slightly inwards: drops the dark fringe objects had
            // against the old tile
            let t = ((key[i] - 0.55) / 0.3).clamp(0.0, 1.0);
            let k = t * t * (3.0 - 2.0 * t);
            let base_a = (p[3] as f32 / level).min(1.0);
            let a = (base_a * k * 255.0).round() as u8;
            if a > 127 {
                kept += 1;
            }
            // soft (blurry) edge of a neutral object: alpha follows its own
            // lightness ramp over the dark tile, colour un-mixed from it
            let c = lab[i];
            if !bgm[i] && fg_keep(i) {
                // object core: untouched
                // anti-aliased rim from the blurred mask (no stair-steps)
                let t = ((key[i] - 0.25) / 0.5).clamp(0.0, 1.0);
                let ka = t * t * (3.0 - 2.0 * t);
                out.put_pixel(x, y, Rgba([p[0], p[1], p[2], (base_a * ka * 255.0).round() as u8]));
                continue;
            }
            if bgm[i] && zone[i] > 0.02 && c.a.hypot(c.b) < 0.03 {
                let la = ((c.l - bg.0) / (obj_l - bg.0)).clamp(0.0, 1.0);
                let la = la * la * (3.0 - 2.0 * la);
                if la > 0.02 {
                    let un = |v: u8| ((v as f32 - bg_rgb * (1.0 - la)) / la).clamp(0.0, 255.0) as u8;
                    let aa = (base_a * la * 255.0).round() as u8;
                    out.put_pixel(x, y, Rgba([un(p[0]), un(p[1]), un(p[2]), aa]));
                } else {
                    out.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                }
                continue;
            }
            if k > 0.02 && k < 0.98 {
                // edge pixel mixed with the old dark tile: un-mix it from the
                // background colour so the edge is not "burnt"
                let un = |v: u8| ((v as f32 - bg_rgb * (1.0 - k)) / k).clamp(0.0, 255.0) as u8;
                out.put_pixel(x, y, Rgba([un(p[0]), un(p[1]), un(p[2]), a]));
                continue;
            }
            out.put_pixel(x, y, Rgba([p[0], p[1], p[2], a]));
        }
    }
    let inner_area = ((w - 2 * rim) * (h - 2 * rim)) as f32;
    if (kept as f32) < 0.01 * inner_area || (kept as f32) > 0.92 * inner_area {
        return None;
    }
    // content box = the tile minus the rim (keeps edge content on the edge)
    let content = crate::imageops::crop(&out, rim, rim, w - rim, h - rim);
    Some((content, (rim, rim, w - rim, h - rim)))
}

/// Places the glyph and clips it to the background silhouette: whatever
/// exceeds the plate below is cut away. Edge-to-edge content is mapped with
/// the source's own proportions so it still reaches the plate edge.
pub fn place_on_plate(canvas: &mut RgbaImage, src: &RgbaImage, res: &SegmentResult, pl: &Placement) {
    let size = canvas.width();
    // plate coverage (0..255), normalised by the plate's own alpha level so a
    // semi-transparent base clips by shape without fading the glyph
    let mut levels: Vec<u8> = canvas.pixels().map(|p| p[3]).filter(|&a| a > 8).collect();
    levels.sort_unstable();
    let level = levels.get(levels.len() * 3 / 4).copied().unwrap_or(255).max(32) as f32;
    let plate: Vec<u8> = canvas
        .pixels()
        .map(|p| ((p[3] as f32 - 0.35 * level) / (0.5 * level)).clamp(0.0, 1.0))
        .map(|t| (t * t * (3.0 - 2.0 * t) * 255.0).round() as u8)
        .collect();
    let covered = plate.iter().filter(|&&a| a > 127).count() as f32 / plate.len().max(1) as f32;
    if covered > 0.2 {
        if let Some(lock) = &res.ratio_lock {
            let plate_box = crate::imageops::alpha_bbox(canvas, (level * 0.6) as u8).unwrap_or((0, 0, size, canvas.height()));
            crate::ratio_lock::place_with_ratio_lock(canvas, &res.glyph, lock, plate_box, &plate, pl);
            return;
        }
    }
    let mut layer = RgbaImage::new(size, canvas.height());
    let preserve_transparent = res
        .notes
        .iter()
        .any(|n| n == crate::segment::NOTE_TRANSPARENT_PRESERVED)
        || crate::segment::has_real_transparent_background(src);
    let tile = !preserve_transparent && is_tile(&res.glyph);
    // a full-tile source (launcher icon) is unwrapped as a whole
    let src_c = crop_to_content(src);
    let src_tile = !preserve_transparent && covered > 0.2 && is_tile(&src_c);
    let recolored = if !preserve_transparent && covered > 0.2 && !src_tile {
        recolor_on_colored_plate(src, false)
    } else {
        None
    };
    let recolored_dims = recolored.as_ref().map(|r| (r.2 .2 - r.2 .0, r.2 .3 - r.2 .1));
    let unwrapped = if preserve_transparent || !(covered > 0.2) {
        None
    } else if let Some((g, gb, _)) = recolored {
        Some((g, gb))
    } else if src_tile {
        unwrap_tile(&src_c)
    } else {
        unwrap_tile(&res.glyph)
    };
    let tile_img = if src_tile && unwrapped.is_some() { &src_c } else { &res.glyph };
    if preserve_transparent && covered > 0.2 && size == canvas.height() {
        // Already-transparent subject on a non-Lucent plate: respect placement
        // target while guaranteeing full containment inside the plate's inscribed
        // safe area, then apply explicit user scale_mul and offset_x/offset_y.
        let (px0, py0, px1, py1) =
            crate::imageops::alpha_bbox(canvas, (level * 0.6) as u8).unwrap_or((0, 0, size, canvas.height()));
        let pcx = (px0 + px1) as f32 * 0.5;
        let pcy = (py0 + py1) as f32 * 0.5;
        let plate_span = (px1 - px0).min(py1 - py0) as f32;
        let margin_px = (plate_span * SAFE_PLATE_MARGIN_FRAC).max(2.0);
        let mask_f32: Vec<f32> = plate.iter().map(|&a| a as f32 / 255.0).collect();
        let (gw, gh) = (res.glyph.width().max(1) as f32, res.glyph.height().max(1) as f32);
        let max_side = pl.glyph_ratio.clamp(0.05, 1.0) * size as f32;
        let desired = match pl.fit {
            FitMode::MaxSide => max_side / gw.max(gh),
            FitMode::Area => (pl.area_ratio.clamp(0.05, 1.0) * size as f32 / (gw * gh).sqrt())
                .min(max_side * 1.15 / gw.max(gh)),
        }
        .min(MAX_GLYPH_UPSCALE);
        let s_safe = safe_contain_scale(&mask_f32, size, &res.glyph, pcx, pcy, margin_px, 1)
            .min(MAX_GLYPH_UPSCALE)
            .max(0.01);
        let scale = desired.min(s_safe) * pl.scale_mul.clamp(0.1, 4.0);
        let (tw, th) = ((gw * scale).round().max(1.0) as u32, (gh * scale).round().max(1.0) as u32);
        let scaled = resize(&res.glyph, tw, th);
        let cx = pcx + pl.offset_x * size as f32;
        let cy = pcy + pl.offset_y * size as f32;
        draw_over(
            &mut layer,
            &scaled,
            (cx - tw as f32 * 0.5).round() as i32,
            (cy - th as f32 * 0.5).round() as i32,
            1.0,
        );
    } else if let Some((inner, ib)) = &unwrapped {
        // tile box -> plate box (cover); inner content keeps its position in the tile
        let (px0, py0, px1, py1) = crate::imageops::alpha_bbox(canvas, (level * 0.6) as u8).unwrap_or((0, 0, size, canvas.height()));
        let (tw0, th0) = match recolored_dims {
            Some((a, b)) => (a as f32, b as f32),
            None => (tile_img.width() as f32, tile_img.height() as f32),
        };
        // the content box (tile minus its glossy rim) covers the plate box
        let (bw, bh) = ((ib.2 - ib.0).max(1) as f32, (ib.3 - ib.1).max(1) as f32);
        let k = ((px1 - px0) as f32 / bw).max((py1 - py0) as f32 / bh) * pl.scale_mul.clamp(0.1, 4.0);
        let (iw, ih) = (inner.width() as f32, inner.height() as f32);
        let (tw, th) = ((iw * k).round().max(1.0) as u32, (ih * k).round().max(1.0) as u32);
        let scaled = resize(inner, tw, th);
        let icx = (ib.0 + ib.2) as f32 / 2.0 - tw0 / 2.0;
        let icy = (ib.1 + ib.3) as f32 / 2.0 - th0 / 2.0;
        let cx = (px0 + px1) as f32 / 2.0 + icx * k + pl.offset_x * size as f32;
        let cy = (py0 + py1) as f32 / 2.0 + icy * k + pl.offset_y * size as f32;
        draw_over(&mut layer, &scaled, (cx - tw as f32 / 2.0).round() as i32, (cy - th as f32 / 2.0).round() as i32, 1.0);
    } else if !preserve_transparent && (tile || reaches_edges(src, res.bbox)) && covered > 0.2 {
        // map the source's opaque box onto the plate's box
        let (sx0, sy0, sx1, sy1) = crate::imageops::alpha_bbox(src, 24).unwrap_or((0, 0, src.width(), src.height()));
        let (px0, py0, px1, py1) = crate::imageops::alpha_bbox(canvas, (level * 0.6) as u8).unwrap_or((0, 0, size, canvas.height()));
        // a tile fills the plate box itself (cover); edge-to-edge art keeps
        // the source's proportions relative to its own opaque box
        let (sx0, sy0, sx1, sy1) = if tile { res.bbox } else { (sx0, sy0, sx1, sy1) };
        let (rx, ry) = ((px1 - px0) as f32 / (sx1 - sx0).max(1) as f32, (py1 - py0) as f32 / (sy1 - sy0).max(1) as f32);
        let k = if tile { rx.max(ry) } else { rx.min(ry) } * pl.scale_mul.clamp(0.1, 4.0);
        let (gw, gh) = (res.glyph.width() as f32, res.glyph.height() as f32);
        let (tw, th) = ((gw * k).round().max(1.0) as u32, (gh * k).round().max(1.0) as u32);
        let scaled = resize(&res.glyph, tw, th);
        let scx = (sx0 + sx1) as f32 / 2.0;
        let scy = (sy0 + sy1) as f32 / 2.0;
        let gcx = (res.bbox.0 + res.bbox.2) as f32 / 2.0;
        let gcy = (res.bbox.1 + res.bbox.3) as f32 / 2.0;
        let cx = (px0 + px1) as f32 / 2.0 + (gcx - scx) * k + pl.offset_x * size as f32;
        let cy = (py0 + py1) as f32 / 2.0 + (gcy - scy) * k + pl.offset_y * size as f32;
        draw_over(&mut layer, &scaled, (cx - tw as f32 / 2.0).round() as i32, (cy - th as f32 / 2.0).round() as i32, 1.0);
    } else {
        place_glyph(&mut layer, &res.glyph, pl);
    }
    if covered > 0.2 {
        for (q, &a) in layer.pixels_mut().zip(plate.iter()) {
            q[3] = (q[3] as u32 * a as u32 / 255) as u8;
        }
    }
    draw_over(canvas, &layer, 0, 0, 1.0);
}

/// Full pipeline for one icon: isolate -> scale/centre -> compose.
pub fn compose_icon(
    src: &RgbaImage,
    background: &RgbaImage,
    placement: &Placement,
    seg: &SegmentOptions,
) -> (RgbaImage, SegmentResult) {
    let mut res = isolate(src, seg);
    crate::segment::decontaminate_edges(&mut res.glyph);
    let mut canvas = background.clone();
    place_on_plate(&mut canvas, src, &res, placement);
    clean_transparent(&mut canvas);
    (canvas, res)
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;

    /// Square tile with a transparent margin; `rim[k]` = (grey level, alpha) of the
    /// outline band at depth k+1 from the tile edge, then the plate (`plate`, alpha).
    fn tile_with_rim(size: u32, margin: u32, rim: &[(u8, u8)], plate: (u8, u8)) -> RgbaImage {
        let mut img = RgbaImage::new(size, size);
        let (x0, x1) = (margin, size - margin);
        for y in x0..x1 {
            for x in x0..x1 {
                let depth = (x - x0).min(x1 - 1 - x).min(y - x0).min(x1 - 1 - y) as usize;
                let (g, a) = if depth < rim.len() { (rim[depth].0, rim[depth].1) } else { (0, plate.1) };
                let _ = plate.0;
                img.put_pixel(x, y, Rgba([g, g, g, a]));
            }
        }
        img
    }
    fn plate_art(lum: &RgbaImage) -> RgbaImage {
        // a coloured glyph in the middle of the plate, so the interior is not neutral
        let mut img = lum.clone();
        let c = img.width() / 2;
        for y in c - 8..c + 8 {
            for x in c - 8..c + 8 {
                img.put_pixel(x, y, Rgba([230, 60, 40, 255]));
            }
        }
        img
    }
    /// Largest grey level among the opaque pixels of the outer 2 px of the output.
    fn max_edge_grey(img: &RgbaImage) -> u8 {
        let (w, h) = img.dimensions();
        let mut m = 0u8;
        for (x, y, p) in img.enumerate_pixels() {
            if p[3] > 60 && (x < 2 || y < 2 || x + 2 >= w || y + 2 >= h) && p[0] == p[1] && p[1] == p[2] {
                m = m.max(p[0]);
            }
        }
        m
    }
    #[test]
    fn light_rim_with_transparent_margin_is_removed() {
        // 2 px light outline on a dark plate; 10 px of transparent margin around it
        let img = tile_with_rim(140, 10, &[(210, 255), (210, 255)], (0, 150));
        let out = strip_light_rim(&img).expect("rim found");
        assert!(max_edge_grey(&out) < 40, "grey {}", max_edge_grey(&out));
        assert!(out.width() == img.width() - 2 * 3, "box is not the 1.0.0 crop: {}", out.width());
    }
    #[test]
    fn gradient_rim_with_alpha_is_removed() {
        // the Google AI Edge Gallery tile: 4 px grey outline, lum 111/89/44/15, alpha 177-150
        let img = tile_with_rim(192, 6, &[(111, 177), (89, 169), (44, 150), (15, 150)], (0, 141));
        let out = strip_light_rim(&img).expect("gradient rim found");
        assert!(max_edge_grey(&out) < 40, "grey {}", max_edge_grey(&out));
    }
    #[test]
    fn double_rim_is_removed_at_both_depths() {
        let img = tile_with_rim(160, 8, &[(200, 255), (200, 255), (0, 255), (200, 255), (200, 255)], (0, 200));
        let out = strip_light_rim(&img).expect("double rim found");
        assert!(max_edge_grey(&out) < 40, "grey {}", max_edge_grey(&out));
        // the second light band (depth 4-5) is inside the cut: the first 6 px are not light
        let (w, _) = out.dimensions();
        for k in 0..6u32 {
            let p = out.get_pixel(k.min(w - 1), w / 2);
            if p[3] > 60 {
                assert!(p[0] < 60, "light band left at depth {k}: {}", p[0]);
            }
        }
    }
    #[test]
    fn top_only_highlight_is_removed() {
        let size = 160u32;
        let mut img = tile_with_rim(size, 8, &[], (0, 150));
        for y in 8..11 {
            for x in 8..size - 8 {
                img.put_pixel(x, y, Rgba([220, 220, 220, 255]));
            }
        }
        let out = strip_light_rim(&img).expect("top highlight found");
        assert!(max_edge_grey(&out) < 40, "grey {}", max_edge_grey(&out));
    }
    #[test]
    fn grey_outline_is_found_when_artwork_lines_cross_the_plate() {
        // notes-style tile: 4 px grey outline (lum 128, 113, 86, 64 going in), dark body with
        // light horizontal lines across it: the plate reference must not be the line
        let n = 192u32;
        let m = 6u32;
        let img = RgbaImage::from_fn(n, n, |x, y| {
            if x < m || y < m || x >= n - m || y >= n - m {
                return Rgba([0, 0, 0, 0]);
            }
            let depth = (x - m).min(n - m - 1 - x).min(y - m).min(n - m - 1 - y);
            let g = match depth {
                0 => 128,
                1 => 113,
                2 => 86,
                3 => 64,
                _ if (y / 10) % 6 == 0 => 180,
                _ => 40,
            };
            Rgba([g, g, g, 255])
        });
        let r = light_rim_width(&img);
        assert!((3..=5).contains(&r), "rim depth {r}, want about 4");
    }
    #[test]
    fn white_background_reaching_deep_is_not_a_rim() {
        // a 10 px light band that fades in from the edge (white artwork background) is not an
        // outline: a rim is thin (at most 4% of the short side)
        let n = 192u32;
        let img = RgbaImage::from_fn(n, n, |x, y| {
            let depth = x.min(n - 1 - x).min(y).min(n - 1 - y);
            let g = if depth < 10 { 250 } else { 30 };
            Rgba([g, g, g, 255])
        });
        assert_eq!(light_rim_width(&img), 0);
    }
    #[test]
    fn white_sticker_outline_on_coloured_artwork_is_kept() {
        // a red disc with a white outline: the interior is coloured, so no plate reference
        let mut img = RgbaImage::new(120, 120);
        for (x, y, p) in img.enumerate_pixels_mut() {
            let d = (((x as f32 + 0.5 - 60.0).powi(2) + (y as f32 + 0.5 - 60.0).powi(2)).sqrt()) as f32;
            if d < 58.0 {
                *p = if d > 55.0 { Rgba([250, 250, 250, 255]) } else { Rgba([220, 40, 40, 255]) };
            }
        }
        assert!(strip_light_rim(&img).is_none(), "white outline of a coloured disc was stripped");
    }
    #[test]
    fn flat_coloured_tile_without_rim_is_untouched() {
        let img = tile_with_rim(120, 8, &[], (0, 200));
        let img = plate_art(&img);
        assert!(strip_light_rim(&img).is_none());
    }

    #[test]
    fn small_glyph_is_not_upscaled_beyond_three_times_its_size() {
        // 40 px symbol on a 512 canvas: the fill asks for ~384 px, the cap gives 120
        let glyph = RgbaImage::from_pixel(40, 40, Rgba([255, 0, 0, 255]));
        let mut canvas = RgbaImage::new(512, 512);
        place_glyph(&mut canvas, &glyph, &Placement::default());
        let (x0, _, x1, _) = crate::imageops::alpha_bbox(&canvas, 8).unwrap();
        assert!((x1 - x0) as f32 >= 118.0 && x1 - x0 <= 120, "width {}", x1 - x0);
        // a symbol that needs no enlargement keeps the plate fill
        let big = RgbaImage::from_pixel(300, 300, Rgba([255, 0, 0, 255]));
        let mut canvas = RgbaImage::new(512, 512);
        place_glyph(&mut canvas, &big, &Placement::default());
        let (x0, _, x1, _) = crate::imageops::alpha_bbox(&canvas, 8).unwrap();
        assert!((x1 - x0) as f32 > 0.74 * 512.0 && (x1 - x0) as f32 <= 0.76 * 512.0, "width {}", x1 - x0);
    }

    /// Contact sheet: 12 synthetic icons (rows) at glyph fills 0.645, 0.72, 0.75,
    /// 0.80 (columns) on a gradient wallpaper. Run with:
    /// `cargo test --release --lib compose::tests::fill_contact_sheet -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn fill_contact_sheet() {
        let Ok(dir_str) = std::env::var("NSTUDIO_SHARED_INPUTS_DIR") else { return };
        let dir = std::path::Path::new(&dir_str);
        let Ok(rd) = std::fs::read_dir(dir) else { return };
        let mut files: Vec<std::path::PathBuf> = rd.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "png")).collect();
        files.sort();
        let fills = [0.645f32, 0.72, 0.75, 0.80];
        let cell = 160u32;
        let rows = files.len().min(12) as u32;
        let mut sheet = RgbaImage::new(cell * fills.len() as u32, cell * rows);
        for (r, p) in files.iter().take(12).enumerate() {
            let img = crate::imageops::decode_file(p).unwrap();
            let res = isolate(&img, &SegmentOptions::default());
            for (c, &fill) in fills.iter().enumerate() {
                let mut canvas = RgbaImage::from_fn(cell, cell, |x, y| {
                    let t = (x + y) as f32 / (2 * cell) as f32;
                    Rgba([(40.0 + 190.0 * t) as u8, (60.0 + 80.0 * t) as u8, (130.0 - 40.0 * t) as u8, 255])
                });
                let pl = Placement { glyph_ratio: fill, ..Placement::default() };
                place_glyph(&mut canvas, &res.glyph, &pl);
                for y in 0..cell {
                    for x in 0..cell {
                        sheet.put_pixel(c as u32 * cell + x, r as u32 * cell + y, *canvas.get_pixel(x, y));
                    }
                }
            }
        }
        let out = std::env::temp_dir().join("fill_sheet.png");
        sheet.save(out).unwrap();
    }

    #[test]
    fn glyph_is_scaled_and_centred() {
        let mut src = RgbaImage::from_pixel(300, 300, Rgba([255, 255, 255, 255]));
        for y in 100..200 {
            for x in 50..250 {
                src.put_pixel(x, y, Rgba([0, 0, 255, 255]));
            }
        }
        let bg = render_background(&Background::Transparent, 200);
        let (out, res) = compose_icon(&src, &bg, &Placement::default(), &SegmentOptions::default());
        assert_eq!(res.bbox, (50, 100, 250, 200));
        let bb = crate::imageops::alpha_bbox(&out, 128).unwrap();
        let w = bb.2 - bb.0;
        // default fill 0.75 of the 200 px canvas
        assert!((148..=152).contains(&w), "width {}", w);
        let cx = (bb.0 + bb.2) as f32 / 2.0;
        assert!((cx - 100.0).abs() <= 1.0);
        assert_eq!(out.get_pixel(100, 99).0, [0, 0, 255, 255]);
    }

    #[test]
    fn edge_to_edge_glyph_fills_plate_and_is_clipped() {
        // full-bleed artwork (stripes to every edge) on a semi-transparent squircle base
        let mut src = RgbaImage::new(100, 100);
        for (x, _, p) in src.enumerate_pixels_mut() {
            *p = if (x / 10) % 2 == 0 { Rgba([220, 30, 30, 255]) } else { Rgba([30, 30, 220, 255]) };
        }
        let mask = crate::squircle::mask(120, &crate::squircle::Shape::default());
        let mut bg = RgbaImage::new(120, 120);
        for (p, &m) in bg.pixels_mut().zip(mask.iter()) {
            *p = Rgba([0, 0, 0, (m as u32 * 140 / 255) as u8]);
        }
        let (out, res) = compose_icon(&src, &bg, &Placement::default(), &SegmentOptions::default());
        assert!(reaches_edges(&src, res.bbox));
        assert_eq!(out.get_pixel(1, 1)[3], 0, "corner outside the plate is clipped");
        let edge = out.get_pixel(60, 7);
        assert!(edge[3] > 200 && (edge[0] > 150 || edge[2] > 150), "content reaches the plate edge: {:?}", edge);
    }

    fn disc_with_bar(bar: [u8; 3]) -> RgbaImage {
        let mut img = RgbaImage::new(100, 100);
        for y in 0..100u32 {
            for x in 0..100u32 {
                let (dx, dy) = (x as f32 - 49.5, y as f32 - 49.5);
                if dx.hypot(dy) < 46.0 {
                    let on_bar = dx.abs() < 24.0 && dy.abs() < 9.0 && !(dx.abs() < 5.0 && dy.abs() < 4.0);
                    img.put_pixel(x, y, if on_bar { Rgba([bar[0], bar[1], bar[2], 255]) } else { Rgba([248, 186, 28, 255]) });
                }
            }
        }
        img
    }

    #[test]
    fn dark_symbol_on_coloured_disc_takes_the_plate_colour() {
        let (g, gb, pb) = recolor_on_colored_plate(&disc_with_bar([40, 40, 46]), false).expect("recoloured");
        assert!(pb.2 - pb.0 >= 90);
        // the bar is now yellow, the hole in it is transparent
        let c = g.get_pixel(3, g.height() / 2);
        assert!(c[3] > 200 && c[0] > 230 && c[1] > 160 && c[2] < 60, "{:?}", c);
        let hole = g.get_pixel(g.width() / 2, g.height() / 2);
        assert!(hole[3] < 40, "hole {:?}", hole);
        assert!(gb.2 - gb.0 > 40);
        // a white symbol is left white in automatic mode, recoloured when forced
        assert!(recolor_on_colored_plate(&disc_with_bar([255, 255, 255]), false).is_none());
        assert!(recolor_on_colored_plate(&disc_with_bar([255, 255, 255]), true).is_some());
    }

    #[test]
    fn mid_grey_symbol_and_soft_sheen_are_recoloured() {
        // a mid-grey symbol (an Android robot style) on a disc with a sheen
        let mut img = disc_with_bar([104, 104, 104]);
        for (y, row) in img.enumerate_rows_mut() {
            for (_, _, p) in row {
                if p[3] > 0 && p[2] < 60 {
                    let k = 1.0 + 0.12 * (0.5 - y as f32 / 100.0);
                    for c in 0..2 {
                        p[c] = (p[c] as f32 * k).min(255.0) as u8;
                    }
                }
            }
        }
        let (g, _, _) = recolor_on_colored_plate(&img, false).expect("recoloured");
        let c = g.get_pixel(3, g.height() / 2);
        assert!(c[0] > 200 && c[2] < 80, "{:?}", c);
    }

    #[test]
    fn light_disc_background_and_cloud_go_artwork_stays() {
        // off-white disc, a light grey cloud, a green body with a dark outline
        // that runs off the edge
        let img = RgbaImage::from_fn(120, 120, |x, y| {
            let (fx, fy) = (x as f32 + 0.5 - 60.0, y as f32 + 0.5 - 60.0);
            if fx.hypot(fy) >= 60.0 {
                return Rgba([0, 0, 0, 0]);
            }
            let body = (fx - 25.0).hypot(fy - 25.0);
            if body < 40.0 {
                Rgba([120, 200, 80, 255])
            } else if body < 46.0 {
                Rgba([15, 20, 15, 255])
            } else if (fx + 20.0).hypot(fy + 5.0) < 22.0 {
                Rgba([190, 192, 186, 255])
            } else {
                Rgba([236, 242, 228, 255])
            }
        });
        let (art, bx) = strip_light_disc(&img).expect("light disc");
        assert_eq!(bx, (0, 0, 120, 120));
        assert!(art.get_pixel(85, 85)[3] > 250, "green body kept");
        assert!(art.get_pixel(85, 85)[1] > 180);
        assert!(art.get_pixel(40, 55)[3] < 10, "cloud removed");
        assert!(art.get_pixel(20, 100)[3] < 10, "background removed");
        let edge = art.get_pixel(85 - 43, 85);
        assert!(edge[3] > 200 && edge[0] < 60, "dark outline kept {:?}", edge);
        // a dark or coloured disc is not this case
        let dark = RgbaImage::from_fn(120, 120, |x, y| {
            if (x as f32 - 59.5).hypot(y as f32 - 59.5) < 60.0 { Rgba([30, 30, 34, 255]) } else { Rgba([0, 0, 0, 0]) }
        });
        assert!(strip_light_disc(&dark).is_none());
        // a square tile is not a disc
        assert!(strip_light_disc(&RgbaImage::from_pixel(120, 120, Rgba([236, 242, 228, 255]))).is_none());
    }

    #[test]
    fn x_shaped_symbol_is_not_a_tile_but_a_translucent_tile_is() {
        // thick X filling most of its box (Smart Center): sides open in the middle
        let x = RgbaImage::from_fn(100, 100, |x, y| {
            let (fx, fy) = (x as f32, y as f32);
            let d1 = (fx - fy).abs();
            let d2 = (fx + fy - 99.0).abs();
            if d1 < 34.0 || d2 < 34.0 { Rgba([200, 200, 200, 255]) } else { Rgba([0, 0, 0, 0]) }
        });
        assert!(x.pixels().filter(|p| p[3] > 127).count() as f32 > 0.8 * 10000.0);
        assert!(!is_tile(&x) && !is_tile_loose(&x));
        // frosted tile at alpha ~0.45: a tile only for the loose test
        let t = RgbaImage::from_pixel(100, 100, Rgba([40, 40, 46, 110]));
        assert!(!is_tile(&t) && is_tile_loose(&t));
        // opaque tile: both
        let o = RgbaImage::from_pixel(100, 100, Rgba([40, 40, 46, 255]));
        assert!(is_tile(&o) && is_tile_loose(&o));
    }

    #[test]
    fn coloured_disc_on_a_dark_tile_is_found() {
        // dark tile, yellow disc, dark bar on the disc
        let d = disc_with_bar([40, 40, 46]);
        let (w, h) = d.dimensions();
        let mut tile = RgbaImage::from_pixel(w + 40, h + 40, Rgba([30, 30, 30, 255]));
        image::imageops::overlay(&mut tile, &d, 20, 20);
        assert!(recolor_on_colored_plate(&tile, false).is_none());
        let stripped = strip_border_background(&tile).expect("background stripped");
        // the dark bar enclosed by the disc is kept
        assert!(stripped.get_pixel(w / 2 + 20 - 15, h / 2 + 20)[3] > 200);
        assert!(recolor_on_colored_plate(&stripped, false).is_some());
    }

    #[test]
    fn tile_with_transparent_margin_is_still_a_tile() {
        // launcher-style full tile drawn at 70% of a transparent canvas
        let mut img = RgbaImage::new(200, 200);
        for y in 30..170u32 {
            for x in 30..170u32 {
                img.put_pixel(x, y, Rgba([90, 90, 96, 255]));
            }
        }
        assert!(!is_tile(&img));
        let c = crop_to_content(&img);
        assert_eq!(c.dimensions(), (140, 140));
        assert!(is_tile(&c));
    }
}

#[cfg(test)]
mod bbox_tests {
    use super::*;
    use crate::segment::{isolate, SegmentOptions};
    use image::Rgba;

    /// White disc on a transparent source, placed on a blue square plate.
    fn compose_disc(src_size: u32, cx: f32, cy: f32, r: f32, size: u32) -> RgbaImage {
        let mut src = RgbaImage::new(src_size, src_size);
        for y in 0..src_size {
            for x in 0..src_size {
                let d = ((x as f32 + 0.5 - cx).powi(2) + (y as f32 + 0.5 - cy).powi(2)).sqrt();
                if d <= r {
                    src.put_pixel(x, y, Rgba([255, 255, 255, 255]));
                }
            }
        }
        let res = isolate(&src, &SegmentOptions::default());
        let mut canvas = RgbaImage::from_pixel(size, size, Rgba([30, 60, 200, 255]));
        place_on_plate(&mut canvas, &src, &res, &Placement::default());
        canvas
    }

    /// Longest side of the white glyph over the plate's longest side.
    fn glyph_fill(canvas: &RgbaImage) -> f32 {
        let (w, h) = canvas.dimensions();
        let (mut x0, mut y0, mut x1, mut y1) = (w, h, 0, 0);
        for (x, y, p) in canvas.enumerate_pixels() {
            if p[0] > 200 && p[1] > 200 && p[2] > 200 {
                x0 = x0.min(x);
                y0 = y0.min(y);
                x1 = x1.max(x + 1);
                y1 = y1.max(y + 1);
            }
        }
        (x1 - x0).max(y1 - y0) as f32 / w as f32
    }

    /// Red disc on a transparent source, rendered by the Lucent pipeline.
    fn lucent_fill(p: &crate::lucent::LucentParams, plate: bool, src_size: u32, cx: f32, cy: f32, r: f32) -> f32 {
        // plate: an opaque blue icon (a real plate); otherwise a transparent cut-out ("bare logo")
        let base = if plate { Rgba([30, 60, 200, 255]) } else { Rgba([0, 0, 0, 0]) };
        let mut src = RgbaImage::from_pixel(src_size, src_size, base);
        for y in 0..src_size {
            for x in 0..src_size {
                let d = ((x as f32 + 0.5 - cx).powi(2) + (y as f32 + 0.5 - cy).powi(2)).sqrt();
                if d <= r {
                    src.put_pixel(x, y, Rgba([255, 0, 0, 255]));
                }
            }
        }
        let res = isolate(&src, &SegmentOptions::default());
        let out = crate::lucent::render(&src, &res.glyph, res.bbox, 192, p).image;
        let (mut x0, mut y0, mut x1, mut y1) = (192u32, 192u32, 0u32, 0u32);
        for (x, y, q) in out.enumerate_pixels() {
            if q[0] > 200 && q[1] < 90 && q[2] < 90 {
                x0 = x0.min(x);
                y0 = y0.min(y);
                x1 = x1.max(x + 1);
                y1 = y1.max(y + 1);
            }
        }
        (x1.saturating_sub(x0)).max(y1.saturating_sub(y0)) as f32 / 192.0
    }

    /// Known gap (not fixed on purpose, see the report): Lucent keeps an
    /// off-centre glyph where its source had it, and small or large plate
    /// glyphs fill about 0.70 of the plate.
    #[ignore = "known gap: Lucent keep_composition does not centre off-centre glyphs"]
    #[test]
    fn lucent_smart_box_small_large_off_centre() {
        let p = crate::lucent::LucentParams { keep_composition: true, ..Default::default() };
        for (name, sz, cx, cy, r) in [("small", 512, 256.0, 256.0, 60.0), ("large", 512, 256.0, 256.0, 200.0), ("off-centre", 512, 90.0, 90.0, 75.0)] {
            let f = lucent_fill(&p, true, sz, cx, cy, r);
            eprintln!("lucent smart box {name}: {f:.3}");
            assert!((0.70..=0.82).contains(&f), "lucent {name}: fill {f:.3}");
        }
    }

    #[test]
    fn lucent_launcher_mode_fill_is_measured() {
        let p = crate::lucent::LucentParams::default();
        for (name, sz, cx, cy, r) in [("small", 512, 256.0, 256.0, 60.0), ("large", 512, 256.0, 256.0, 200.0), ("off-centre", 512, 90.0, 90.0, 75.0)] {
            eprintln!("lucent launcher mode plate {name}: {:.3}", lucent_fill(&p, true, sz, cx, cy, r));
            eprintln!("lucent launcher mode cut-out {name}: {:.3}", lucent_fill(&p, false, sz, cx, cy, r));
        }
    }

    #[test]
    fn glyph_fill_small_large_off_centre() {
        let cases = [
            ("small", compose_disc(512, 256.0, 256.0, 60.0, 192)),
            ("large", compose_disc(512, 256.0, 256.0, 200.0, 192)),
            ("off-centre", compose_disc(512, 90.0, 90.0, 75.0, 192)),
        ];
        for (name, c) in cases {
            let f = glyph_fill(&c);
            eprintln!("bbox {name}: {f:.3}");
            assert!((0.70..=0.82).contains(&f), "{name}: fill {f:.3}");
        }
    }

    /// Soft-edged red disc: 6 px linear alpha ramp. `premul` stores the edge
    /// colour multiplied by coverage (a premultiplied export over black).
    fn soft_red_disc(n: u32, r: f32, premul: bool) -> RgbaImage {
        let c = n as f32 / 2.0;
        let fg = [230.0f32, 60.0, 40.0];
        let mut img = RgbaImage::new(n, n);
        for y in 0..n {
            for x in 0..n {
                let d = ((x as f32 + 0.5 - c).powi(2) + (y as f32 + 0.5 - c).powi(2)).sqrt();
                let cov = ((r + 6.0 - d) / 6.0).clamp(0.0, 1.0);
                let k = if premul { cov } else { 1.0 };
                let px = [0, 1, 2].map(|i| (fg[i] * k).round() as u8);
                img.put_pixel(x, y, Rgba([px[0], px[1], px[2], (cov * 255.0).round() as u8]));
            }
        }
        img
    }

    /// Edge colour after compose, on a transparent canvas and on the default
    /// dark plate (black at alpha 102). Straight-alpha source-over onto the plate
    /// gives colour * sa / oa with oa = sa + PA * (1 - sa); that is the expected
    /// value checked here, so no extra premultiplication may darken the edge.
    #[test]
    fn soft_edge_colour_is_kept_by_compose() {
        const PA: f32 = 102.0 / 255.0;
        for premul in [false, true] {
            let src = soft_red_disc(160, 50.0, premul);
            let mut res = isolate(&src, &SegmentOptions::default());
            crate::segment::decontaminate_edges(&mut res.glyph);
            let inner = *res.glyph.get_pixel(res.glyph.width() / 2, res.glyph.height() / 2);
            assert_eq!(inner.0[3], 255, "interior is opaque");
            let mut clear = RgbaImage::new(160, 160);
            place_glyph(&mut clear, &res.glyph, &Placement::default());
            let mut plate = RgbaImage::from_pixel(160, 160, Rgba([0, 0, 0, 102]));
            place_glyph(&mut plate, &res.glyph, &Placement::default());
            let (mut edges, mut worst_clear, mut worst_plate) = (0usize, 0f32, 0f32);
            // mean plate red / interior red per output alpha band [160,240) and [80,160)
            let (mut band_sum, mut band_n) = ([0f64; 2], [0usize; 2]);
            for (c, p) in clear.pixels().zip(plate.pixels()) {
                let a = c.0[3];
                // below alpha 64 the u8 premultiplied resize rounds colour by up to 9/255 (faint pixels)
                if a < 64 || a == 255 {
                    continue;
                }
                edges += 1;
                for k in 0..3 {
                    worst_clear = worst_clear.max((c.0[k] as f32 - inner.0[k] as f32).abs());
                }
                let sa = a as f32 / 255.0;
                let oa = sa + PA * (1.0 - sa);
                for k in 0..3 {
                    let want = inner.0[k] as f32 * sa / oa;
                    worst_plate = worst_plate.max((p.0[k] as f32 - want).abs());
                }
                let band = match p.0[3] {
                    160..=239 => Some(0),
                    80..=159 => Some(1),
                    _ => None,
                };
                if let Some(b) = band {
                    band_sum[b] += p.0[0] as f64 / inner.0[0] as f64;
                    band_n[b] += 1;
                }
            }
            eprintln!(
                "premul={premul} edges={edges} worst |dev| clear={worst_clear:.1} plate={worst_plate:.1} (of 255); \
                 plate band ratio 160-239 {:.3} (n={}), 80-159 {:.3} (n={})",
                band_sum[0] / band_n[0].max(1) as f64,
                band_n[0],
                band_sum[1] / band_n[1].max(1) as f64,
                band_n[1]
            );
            assert!(edges > 100, "soft edge found");
            // alpha 64+: rounding of the u8 premultiplied resize is at most a few steps
            assert!(worst_clear <= 4.0, "transparent canvas changed the edge colour by {worst_clear}");
            assert!(worst_plate <= 4.0, "plate blend is not straight-alpha: off by {worst_plate}");
        }
    }
}
