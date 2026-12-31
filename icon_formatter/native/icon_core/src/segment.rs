//! Glyph / logo isolation.
//!
//! Strategy (no ML model required, deterministic and fast):
//! 1. Initial background:
//!    * transparent surround -> transparent pixels;
//!    * opaque image -> flood fill from the border using colour clusters of
//!      the border (k-means in OKLab + alpha) with a strict tolerance and a
//!      "drift" tolerance that only follows smooth gradients.
//! 2. Plate stripping: if what remains is a large shape whose rim has a
//!    uniform colour (a rounded square / squircle / circle "plate", also
//!    semi-transparent ones like the reference pack), it is flood-filled away
//!    from its rim, once (inner discs that belong to the logo are kept).
//! 3. Enclosed background-coloured regions (holes in "O", "A", ...) are
//!    optionally removed; large removals are flagged as ambiguous.
//! 4. Tiny specks are removed, small pinholes filled.
//! 5. Edge refinement: boundary pixels are un-mixed in premultiplied RGBA
//!    space against the local background so anti-aliasing survives without
//!    colour halos.
//!
//! The flood fill only follows *connected* similar pixels, so glyph parts
//! whose colour is close to the background survive whenever they are
//! separated by an edge; risky cases are reported via `ambiguous`.

use crate::color::{linear_lut, rgba_to_oklab, Lab};
use crate::imageops::{alpha_bbox, components, crop, distance_from};
use image::RgbaImage;
use serde::{Deserialize, Serialize};
use std::collections::VecDeque;

/// Note prefix of a busy (non-flat) border; Automatic cut-out uses it to pick the AI model.
pub const NOTE_BUSY_BACKGROUND: &str = "busy background";

/// Note tagging an icon whose source already had a real transparent background
/// (not a pre-plated container), so downstream passes skip destructive clean-ups.
pub const NOTE_TRANSPARENT_PRESERVED: &str = "transparent_source:preserved";

#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub enum SegmentMode {
    /// Detect transparency / plates / opaque backgrounds automatically.
    Auto,
    /// Trust the alpha channel as is (only trims).
    KeepAlpha,
    /// Always remove the background by border flood fill, even with alpha.
    RemoveBackground,
    /// No isolation: the whole image is the glyph.
    None,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct SegmentOptions {
    pub mode: SegmentMode,
    /// Colour tolerance in OKLab units (0.02 .. 0.35). Default 0.10.
    pub tolerance: f32,
    /// Remove enclosed background-coloured regions (holes).
    pub remove_holes: bool,
    /// Components smaller than this fraction of the image are discarded.
    pub min_component: f32,
    /// Un-mix anti-aliased boundary pixels.
    pub refine_edges: bool,
}

impl Default for SegmentOptions {
    fn default() -> Self {
        SegmentOptions {
            mode: SegmentMode::Auto,
            tolerance: 0.10,
            remove_holes: true,
            min_component: 0.0004,
            refine_edges: true,
        }
    }
}

#[derive(Clone, Debug)]
pub struct SegmentResult {
    /// Cropped glyph with real alpha.
    pub glyph: RgbaImage,
    /// Glyph bbox in source coordinates (x0, y0, x1, y1), exclusive end.
    pub bbox: (u32, u32, u32, u32),
    pub source_size: (u32, u32),
    /// 0..1, heuristic quality estimate.
    pub confidence: f32,
    /// True when a manual check is recommended.
    pub ambiguous: bool,
    pub method: String,
    pub notes: Vec<String>,
    pub ratio_lock: Option<crate::ratio_lock::OriginalRatioLock>,
}

#[derive(Clone, Copy, Debug)]
struct Model {
    lab: Lab,
    alpha: f32, // 0..1
}

#[inline]
fn dist(lab: &[Lab], alpha: &[u8], i: usize, m: &Model) -> f32 {
    let a = alpha[i] as f32 / 255.0;
    if a < 0.06 && m.alpha < 0.06 {
        return 0.0;
    }
    lab[i].dist(&m.lab) + (a - m.alpha).abs() * 0.5
}

#[inline]
fn dist_px(lab: &[Lab], alpha: &[u8], i: usize, j: usize) -> f32 {
    let (ai, aj) = (alpha[i] as f32 / 255.0, alpha[j] as f32 / 255.0);
    if ai < 0.06 && aj < 0.06 {
        return 0.0;
    }
    lab[i].dist(&lab[j]) + (ai - aj).abs() * 0.5
}

fn nearest(lab: &[Lab], alpha: &[u8], i: usize, models: &[Model]) -> f32 {
    models.iter().map(|m| dist(lab, alpha, i, m)).fold(f32::MAX, f32::min)
}

fn border_indices(w: usize, h: usize) -> Vec<usize> {
    let mut v = Vec::with_capacity(2 * (w + h));
    for x in 0..w {
        v.push(x);
        v.push((h - 1) * w + x);
    }
    for y in 1..h.saturating_sub(1) {
        v.push(y * w);
        v.push(y * w + w - 1);
    }
    v
}

/// k-means (k <= 3) over OKLab + alpha of the given pixels.
fn clusters(lab: &[Lab], alpha: &[u8], idx: &[usize], k: usize) -> Vec<(Model, f32)> {
    if idx.is_empty() {
        return vec![];
    }
    let pts: Vec<[f32; 4]> = idx
        .iter()
        .map(|&i| [lab[i].l, lab[i].a, lab[i].b, alpha[i] as f32 / 255.0 * 0.5])
        .collect();
    let d2 = |a: &[f32; 4], b: &[f32; 4]| {
        (0..4).map(|c| (a[c] - b[c]) * (a[c] - b[c])).sum::<f32>()
    };
    // farthest-point init
    let mut cents: Vec<[f32; 4]> = vec![pts[0]];
    while cents.len() < k {
        let far = pts
            .iter()
            .max_by(|a, b| {
                let da = cents.iter().map(|c| d2(a, c)).fold(f32::MAX, f32::min);
                let db = cents.iter().map(|c| d2(b, c)).fold(f32::MAX, f32::min);
                da.total_cmp(&db)
            })
            .copied()
            .unwrap_or(pts[0]);
        cents.push(far);
    }
    let mut assign = vec![0usize; pts.len()];
    for _ in 0..10 {
        for (pi, p) in pts.iter().enumerate() {
            assign[pi] = (0..cents.len())
                .min_by(|&a, &b| d2(p, &cents[a]).total_cmp(&d2(p, &cents[b])))
                .unwrap_or(0);
        }
        let mut sums = vec![[0f32; 5]; cents.len()];
        for (pi, p) in pts.iter().enumerate() {
            let s = &mut sums[assign[pi]];
            for c in 0..4 {
                s[c] += p[c];
            }
            s[4] += 1.0;
        }
        for (ci, s) in sums.iter().enumerate() {
            if s[4] > 0.0 {
                cents[ci] = [s[0] / s[4], s[1] / s[4], s[2] / s[4], s[3] / s[4]];
            }
        }
    }
    let mut counts = vec![0usize; cents.len()];
    for a in &assign {
        counts[*a] += 1;
    }
    cents
        .iter()
        .zip(counts)
        .map(|(c, n)| {
            (
                Model { lab: Lab { l: c[0], a: c[1], b: c[2] }, alpha: (c[3] * 2.0).clamp(0.0, 1.0) },
                n as f32 / pts.len() as f32,
            )
        })
        .collect()
}

/// Median model of the given pixels (robust to a few glyph pixels).
fn median_model(lab: &[Lab], alpha: &[u8], idx: &[usize]) -> Model {
    let med = |mut v: Vec<f32>| {
        v.sort_by(f32::total_cmp);
        v[v.len() / 2]
    };
    Model {
        lab: Lab {
            l: med(idx.iter().map(|&i| lab[i].l).collect()),
            a: med(idx.iter().map(|&i| lab[i].a).collect()),
            b: med(idx.iter().map(|&i| lab[i].b).collect()),
        },
        alpha: med(idx.iter().map(|&i| alpha[i] as f32 / 255.0).collect()),
    }
}

/// Turns background small foreground pieces that touch the top or bottom edge
/// (the grey arc or line along a rim) into background. Only 4-connected
/// pieces smaller than 2% of the foreground and smaller than the main glyph.
fn drop_border_specks(bg: &mut [bool], w: usize, h: usize) {
    let mut label = vec![usize::MAX; bg.len()];
    let mut comps: Vec<(Vec<usize>, bool)> = Vec::new();
    for s in 0..bg.len() {
        if bg[s] || label[s] != usize::MAX {
            continue;
        }
        let id = comps.len();
        let (mut px, mut edge, mut stack) = (Vec::new(), false, vec![s]);
        label[s] = id;
        while let Some(i) = stack.pop() {
            px.push(i);
            let (x, y) = (i % w, i / w);
            edge |= y == 0 || y + 1 == h;
            let mut nb = [usize::MAX; 4];
            if x > 0 {
                nb[0] = i - 1;
            }
            if x + 1 < w {
                nb[1] = i + 1;
            }
            if y > 0 {
                nb[2] = i - w;
            }
            if y + 1 < h {
                nb[3] = i + w;
            }
            for j in nb.into_iter().filter(|&j| j != usize::MAX) {
                if !bg[j] && label[j] == usize::MAX {
                    label[j] = id;
                    stack.push(j);
                }
            }
        }
        comps.push((px, edge));
    }
    let fg: usize = comps.iter().map(|c| c.0.len()).sum();
    let main = comps.iter().map(|c| c.0.len()).max().unwrap_or(0);
    for (px, edge) in comps {
        if edge && px.len() < main && (px.len() as f32) < 0.02 * fg as f32 {
            for i in px {
                bg[i] = true;
            }
            continue;
        }
        // Thin horizontal rim/highlight strips detached near the top/bottom of a
        // rounded plate (e.g. Canva / ReVanced top plate bevel after plate removal).
        if px.len() * 4 < fg {
            let (mut x0, mut x1, mut y0, mut y1) = (w, 0usize, h, 0usize);
            for &i in &px {
                let (x, y) = (i % w, i / w);
                x0 = x0.min(x);
                x1 = x1.max(x);
                y0 = y0.min(y);
                y1 = y1.max(y);
            }
            let cw = x1 - x0 + 1;
            let ch = y1 - y0 + 1;
            let near_tb = y1 < h / 5 || y0 > h * 4 / 5;
            if near_tb && ch <= (h / 14).max(10) && cw >= ch * 4 {
                for i in px {
                    bg[i] = true;
                }
            }
        }
    }
}

/// Flood fill from `seeds`, restricted to `allowed`, marking `bg`.
#[allow(clippy::too_many_arguments)]
fn flood(
    lab: &[Lab],
    alpha: &[u8],
    w: usize,
    h: usize,
    seeds: &[usize],
    allowed: &dyn Fn(usize) -> bool,
    models: &[Model],
    tol: f32,
    bg: &mut [bool],
) {
    let strict = tol;
    let drift = tol * 2.5;
    let step = tol * 0.35;
    let mut q: VecDeque<usize> = VecDeque::new();
    for &s in seeds {
        if !bg[s] && allowed(s) && nearest(lab, alpha, s, models) <= strict {
            bg[s] = true;
            q.push_back(s);
        }
    }
    while let Some(i) = q.pop_front() {
        let (x, y) = (i % w, i / w);
        let mut nb = [usize::MAX; 4];
        if x > 0 {
            nb[0] = i - 1;
        }
        if x + 1 < w {
            nb[1] = i + 1;
        }
        if y > 0 {
            nb[2] = i - w;
        }
        if y + 1 < h {
            nb[3] = i + w;
        }
        for &j in nb.iter() {
            if j == usize::MAX || bg[j] || !allowed(j) {
                continue;
            }
            let dm = nearest(lab, alpha, j, models);
            // Stop perimeter flood-fill at saturated foreground pixels (C* > ~16 on neutral bg)
            // or sharp luminance jumps between opaque pixels (protects Excel green & inner white X).
            let chroma_j = (lab[j].a * lab[j].a + lab[j].b * lab[j].b).sqrt();
            let neutral_bg = models
                .iter()
                .all(|m| (m.lab.a * m.lab.a + m.lab.b * m.lab.b).sqrt() <= 0.045);
            if neutral_bg && chroma_j > 0.055 && alpha[j] >= 120 {
                continue;
            }
            if alpha[i] >= 120 && alpha[j] >= 120 && (lab[j].l - lab[i].l).abs() > 0.22 {
                continue;
            }
            // drift follows shading (lightness) of a background, never into
            // another hue: a light colour next to white (a yellow segment of a multicolour logo)
            // is reached through the soft edge in small steps otherwise
            let same_hue = || {
                models.iter().any(|m| {
                    let (da, db) = (lab[j].a - m.lab.a, lab[j].b - m.lab.b);
                    (da * da + db * db).sqrt() <= strict
                })
            };
            if dm <= strict || (dm <= drift && dist_px(lab, alpha, i, j) <= step && same_hue()) {
                bg[j] = true;
                q.push_back(j);
            }
        }
    }
}

/// Note of a pixel-art cut-out (opaque, flat border, few colours): exact-colour background.
pub const NOTE_PIXEL_ART: &str = "pixel art: flat hard background, exact colour cut-out";
/// Pixel art: the border is one colour when every border pixel is within this many levels of its median.
const FLAT_SPREAD: u8 = 2;
/// Pixel art: pixels within this many levels (max channel) of the background colour are background.
const EXACT_GAP: u8 = 3;

/// Largest per-channel difference between pixel `i` and colour `c`.
#[inline]
fn rgb_gap(buf: &[u8], i: usize, c: [u8; 3]) -> u8 {
    (0..3).map(|k| buf[i * 4 + k].abs_diff(c[k])).max().unwrap_or(0)
}

/// Background colour of a hard-edged pixel-art image: opaque, at most 256 colours, and a border
/// flat to `FLAT_SPREAD` (the median border colour). None for anything else (photos, gradients).
fn flat_hard_background(buf: &[u8], border: &[usize]) -> Option<[u8; 3]> {
    let mut c = [0u8; 3];
    for (k, out) in c.iter_mut().enumerate() {
        let mut v: Vec<u8> = border.iter().map(|&i| buf[i * 4 + k]).collect();
        v.sort_unstable();
        *out = v[v.len() / 2];
    }
    if border.iter().any(|&i| rgb_gap(buf, i, c) > FLAT_SPREAD) || buf.chunks_exact(4).any(|p| p[3] != 255) {
        return None;
    }
    let mut seen = std::collections::HashSet::new();
    for p in buf.chunks_exact(4) {
        seen.insert([p[0], p[1], p[2]]);
        if seen.len() > 256 {
            return None;
        }
    }
    Some(c)
}

/// Pixel art: flood fill of the background colour `c` from the border, 4-connected, no drift.
fn flood_exact(buf: &[u8], w: usize, h: usize, border: &[usize], c: [u8; 3], bg: &mut [bool]) {
    let mut q: VecDeque<usize> = VecDeque::new();
    for &s in border {
        if !bg[s] && rgb_gap(buf, s, c) <= EXACT_GAP {
            bg[s] = true;
            q.push_back(s);
        }
    }
    while let Some(i) = q.pop_front() {
        let (x, y) = (i % w, i / w);
        let mut nb = [usize::MAX; 4];
        if x > 0 {
            nb[0] = i - 1;
        }
        if x + 1 < w {
            nb[1] = i + 1;
        }
        if y > 0 {
            nb[2] = i - w;
        }
        if y + 1 < h {
            nb[3] = i + w;
        }
        for j in nb.into_iter().filter(|&j| j != usize::MAX) {
            if !bg[j] && rgb_gap(buf, j, c) <= EXACT_GAP {
                bg[j] = true;
                q.push_back(j);
            }
        }
    }
}

pub const NOTE_READY: &str = "Ready-made icon: used as it is";

/// A finished rounded tile: all four corners transparent and mostly opaque inside.
/// Its own pixels are the icon, so nothing is cut out of it (see `isolate`).
fn is_rounded_tile(img: &RgbaImage) -> bool {
    let (w, h) = img.dimensions();
    if w < 16 || h < 16 {
        return false;
    }
    let corners = [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)];
    if !corners.iter().all(|&(x, y)| img.get_pixel(x, y)[3] < 16) {
        return false;
    }
    // translucent frosted tiles are finished too: any visible alpha counts as filled
    let filled = img.pixels().filter(|p| p[3] >= 16).count();
    filled * 2 > (w * h) as usize
}

/// True when `img` contains a closed, uniform pre-plated container (circle,
/// squircle or rounded tile) with a distinct inner symbol, even if its outer
/// corners are transparent. Free transparent subjects (characters, logos,
/// wordmarks, busts touching 1-2 borders) return false.
pub fn is_preplated_container(img: &RgbaImage) -> bool {
    let Some(pbox) = crate::ratio_lock::detect_existing_plate(img, false) else {
        return false;
    };
    let (w32, h32) = img.dimensions();
    let (w, h) = (w32 as usize, h32 as usize);
    let (x0, y0, x1, y1) = pbox;
    let bw = (x1 - x0).max(1);
    let bh = (y1 - y0).max(1);
    let min_side = bw.min(bh) as f32;

    // A closed plate must cover all 4 cardinal midpoints inside its bbox.
    let cx = (x0 + x1) / 2;
    let cy = (y0 + y1) / 2;
    let inset = (bw.min(bh) / 16).max(2);
    let cardinals = [
        (cx, (y0 + inset).min(y1 - 1)),
        (cx, y1.saturating_sub(1 + inset).max(y0)),
        ((x0 + inset).min(x1 - 1), cy),
        (x1.saturating_sub(1 + inset).max(x0), cy),
    ];
    if cardinals.iter().any(|&(px, py)| img.get_pixel(px, py)[3] <= 48) {
        return false;
    }

    // Balance across the 4 quadrants of pbox: circles/squircles/tiles are
    // symmetric (~0.95..1.0), whereas busts/characters are top-bottom skewed.
    let mut quad_hits = [0usize; 4];
    let mut quad_tot = [0usize; 4];
    let step = (bw.min(bh) / 32).max(1);
    let mut yy = y0;
    while yy < y1 {
        let mut xx = x0;
        while xx < x1 {
            let qi = usize::from(xx >= cx) + 2 * usize::from(yy >= cy);
            quad_tot[qi] += 1;
            if img.get_pixel(xx, yy)[3] > 48 {
                quad_hits[qi] += 1;
            }
            xx += step;
        }
        yy += step;
    }
    let mut q_min = 1.0f32;
    let mut q_max = 0.0f32;
    for qi in 0..4 {
        let f = quad_hits[qi] as f32 / quad_tot[qi].max(1) as f32;
        q_min = q_min.min(f);
        q_max = q_max.max(f);
    }
    if q_max <= 0.0 || (q_min / q_max) < 0.72 {
        return false;
    }

    // Sample the outer edge rim (0..2.5%) and inner perimeter ring (2%..7.5%)
    // of the silhouette to distinguish genuine closed plates/rimmed tiles from
    // square-ish transparent artwork (e.g. a square emblem with distinct corners).
    let buf = img.as_raw();
    let lut = linear_lut();
    let lab = rgba_to_oklab(buf, &lut);
    let alpha: Vec<u8> = buf.chunks_exact(4).map(|p| p[3]).collect();
    let bg_mask: Vec<bool> = alpha.iter().map(|&a| a <= 48).collect();
    let dist_bg = distance_from(&bg_mask, w, h);

    let outer_hi = (min_side * 0.025).max(2.0);
    let r_lo = (min_side * 0.02).max(1.5);
    let r_hi = (min_side * 0.075).max(r_lo + 2.0);
    let inner_min = (min_side * 0.095).max(r_hi + 1.0);
    let mut outer_rim = Vec::new();
    let mut ring = Vec::new();
    let mut inner = Vec::new();
    for y in y0 as usize..y1 as usize {
        for x in x0 as usize..x1 as usize {
            let i = y * w + x;
            if alpha[i] <= 48 {
                continue;
            }
            let d_box = (x - x0 as usize + 1)
                .min(y - y0 as usize + 1)
                .min(x1 as usize - x)
                .min(y1 as usize - y) as f32;
            let d_eff = dist_bg[i].min(d_box);
            if d_eff <= outer_hi {
                outer_rim.push(i);
            }
            if d_eff >= r_lo && d_eff <= r_hi {
                ring.push(i);
            } else if d_eff >= inner_min {
                inner.push(i);
            }
        }
    }
    if ring.len() < 16 || inner.len() < 16 {
        return false;
    }

    // A full four-sided tile (e.g. launcher tile or rimmed rounded tile) occupying
    // >= 80% of the canvas with a uniform outer rim is a finished tile, not a free glyph.
    let is_tile = crate::compose::is_tile_loose(&crate::compose::crop_to_content(img));
    let span_frac = (bw as f32 / w32 as f32).min(bh as f32 / h32 as f32);
    if is_tile && (q_min / q_max) >= 0.85 && span_frac >= 0.80 && outer_rim.len() >= 16 {
        let rim_model = median_model(&lab, &alpha, &outer_rim);
        let rim_uniform = outer_rim
            .iter()
            .filter(|&&i| dist(&lab, &alpha, i, &rim_model) <= 0.11)
            .count() as f32
            / outer_rim.len() as f32;
        if rim_uniform >= 0.70 {
            return true;
        }
    }

    let model = median_model(&lab, &alpha, &ring);
    let ring_uniform = ring.iter().filter(|&&i| dist(&lab, &alpha, i, &model) <= 0.11).count() as f32
        / ring.len() as f32;
    if ring_uniform < 0.65 {
        return false;
    }

    // Require an actual inner symbol distinct from the uniform plate body.
    let plate_translucent = model.alpha < 0.85;
    let distinct = inner
        .iter()
        .filter(|&&i| {
            dist(&lab, &alpha, i, &model) > 0.08
                || (plate_translucent && alpha[i] >= 220)
        })
        .count() as f32
        / inner.len() as f32;
    distinct >= 0.015
}

/// True when `img` already has a real transparent background (not an opaque
/// RGBA image with alpha==255 and not a pre-plated container with transparent
/// corners). Handles floating subjects, subjects touching 1 or 2 borders, and
/// semi-transparent edges/halos.
pub fn has_real_transparent_background(img: &RgbaImage) -> bool {
    let (w32, h32) = img.dimensions();
    if w32 < 8 || h32 < 8 {
        return false;
    }
    let (w, h) = (w32 as usize, h32 as usize);
    let n = w * h;
    let buf = img.as_raw();
    let mut fg_count = 0usize;
    for px in buf.chunks_exact(4) {
        if px[3] >= 16 {
            fg_count += 1;
        }
    }
    if fg_count < 4 {
        return false;
    }

    // Count transparent pixels on the perimeter (alpha < 16) and flood-fill
    // the transparent background connected to the outer border.
    let mut vis = vec![false; n];
    let mut queue = VecDeque::new();
    let mut border_total = 0usize;
    let mut border_clear = 0usize;
    let mut visit_border = |x: usize, y: usize, vis: &mut [bool], q: &mut VecDeque<usize>| {
        let i = y * w + x;
        if vis[i] {
            return;
        }
        border_total += 1;
        if buf[i * 4 + 3] < 16 {
            border_clear += 1;
            vis[i] = true;
            q.push_back(i);
        }
    };
    for x in 0..w {
        visit_border(x, 0, &mut vis, &mut queue);
        if h > 1 {
            visit_border(x, h - 1, &mut vis, &mut queue);
        }
    }
    for y in 1..h.saturating_sub(1) {
        visit_border(0, y, &mut vis, &mut queue);
        if w > 1 {
            visit_border(w - 1, y, &mut vis, &mut queue);
        }
    }
    let border_clear_frac = border_clear as f32 / border_total.max(1) as f32;
    if border_clear_frac < 0.20 {
        return false;
    }

    let mut connected_clear = 0usize;
    while let Some(i) = queue.pop_front() {
        connected_clear += 1;
        let (x, y) = (i % w, i / w);
        let neighbors = [
            (x > 0).then(|| i - 1),
            (x + 1 < w).then(|| i + 1),
            (y > 0).then(|| i - w),
            (y + 1 < h).then(|| i + w),
        ];
        for j in neighbors.into_iter().flatten() {
            if !vis[j] && buf[j * 4 + 3] < 16 {
                vis[j] = true;
                queue.push_back(j);
            }
        }
    }
    let connected_clear_frac = connected_clear as f32 / n as f32;
    if connected_clear_frac < 0.08 {
        return false;
    }

    !is_preplated_container(img)
}

/// A glyph already cut out (real transparent background, not a pre-plated
/// container): nothing to strip, so its pixels pass through as they are.
pub fn is_clean_cut_out(img: &RgbaImage) -> bool {
    has_real_transparent_background(img)
}

/// Ready-made: a finished rounded tile that the renderer already keeps whole (its
/// colours are not touched). Glyph-path icons, including cut-outs whose plate is
/// stripped, are not ready: a transparent margin alone does not make an icon ready.
pub fn is_ready_made(img: &RgbaImage) -> bool {
    if !is_rounded_tile(img) {
        return false;
    }
    let tile = crate::compose::crop_to_content(img);
    crate::compose::is_tile_loose(&tile) && crate::lucent::keep_whole(&tile)
}

pub fn isolate(img: &RgbaImage, opt: &SegmentOptions) -> SegmentResult {
    let (w32, h32) = img.dimensions();
    let (w, h) = (w32 as usize, h32 as usize);
    let n = w * h;
    let mut notes = Vec::new();
    let tol = opt.tolerance.clamp(0.02, 0.35);
    // a clean cut-out may become "ready" once the plate step has found nothing to strip
    let cut_out_src = is_clean_cut_out(img);

    let passthrough = |method: &str, min_alpha: u8, notes: Vec<String>| -> SegmentResult {
        let bbox = alpha_bbox(img, min_alpha).unwrap_or((0, 0, w32, h32));
        SegmentResult {
            glyph: crop(img, bbox.0, bbox.1, bbox.2, bbox.3),
            bbox,
            source_size: (w32, h32),
            confidence: 1.0,
            ambiguous: false,
            method: method.into(),
            notes,
            ratio_lock: None,
        }
    };

    if w < 3 || h < 3 {
        return passthrough("none", 8, vec!["image too small to segment".into()]);
    }
    match opt.mode {
        SegmentMode::None => return passthrough("none", 8, notes),
        SegmentMode::KeepAlpha => {
            if cut_out_src {
                notes.push(NOTE_TRANSPARENT_PRESERVED.into());
                return passthrough("alpha", 1, notes);
            }
            return passthrough("alpha", 8, notes);
        }
        _ => {}
    }

    // Real transparent background (not opaque alpha==255, not a pre-plated
    // container): skip outer-band alpha clearing, flood-fill, plate-stripping,
    // hole/speck removal and edge un-mixing completely, preserving soft edges
    // and semi-transparencies bit-for-bit.
    if cut_out_src {
        notes.push(NOTE_READY.into());
        notes.push(NOTE_TRANSPARENT_PRESERVED.into());
        if opt.mode == SegmentMode::RemoveBackground {
            notes.push("sfondo già trasparente: rimozione saltata".into());
        }
        return passthrough("ready", 1, notes);
    }

    let buf = img.as_raw();
    let lut = linear_lut();
    let lab = rgba_to_oklab(buf, &lut);
    let mut alpha: Vec<u8> = buf.chunks_exact(4).map(|p| p[3]).collect();
    // semi-transparent grey fringe of legacy icons: cleared on the outer 5%, so
    // the flood below treats it as background
    let band = (w.min(h) as f32 * 0.05).ceil() as usize;
    for y in 0..h {
        for x in 0..w {
            if x.min(y).min(w - 1 - x).min(h - 1 - y) < band && alpha[y * w + x] < 60 {
                alpha[y * w + x] = 0;
            }
        }
    }
    let border = border_indices(w, h);
    let transparent_border =
        border.iter().filter(|&&i| alpha[i] < 16).count() as f32 / border.len() as f32;

    let mut bg = vec![false; n];
    let mut models: Vec<Model> = Vec::new();
    let mut border_uniform = 1.0f32;
    let mut method = String::new();
    // edge un-mixing only where an opaque background was mixed into the edge
    let mut refine_on = opt.refine_edges;
    let mut pixel_bg: Option<[u8; 3]> = None;

    // already cut out (transparent surroundings): there is no background to
    // remove, also with "always remove background" — removing colours similar
    // to a guessed background would erase white/coloured glyphs (camera, multicolour logos).
    // Its edges are kept as they are: un-mixing against the near-transparent fringe moved them by 1-2 levels.
    if transparent_border > 0.6 {
        if opt.mode == SegmentMode::RemoveBackground {
            notes.push("sfondo già trasparente: rimozione saltata".into());
        }
        for i in 0..n {
            bg[i] = alpha[i] < 16;
        }
        models.push(Model { lab: Lab::default(), alpha: 0.0 });
        method.push_str("alpha");
        refine_on = false;
    } else {
        let cl = clusters(&lab, &alpha, &border, 3);
        models = cl.iter().filter(|(_, share)| *share >= 0.08).map(|(m, _)| *m).collect();
        if models.is_empty() {
            models = cl.iter().map(|(m, _)| *m).collect();
        }
        border_uniform = border
            .iter()
            .filter(|&&i| nearest(&lab, &alpha, i, &models) <= tol)
            .count() as f32
            / border.len() as f32;
        if let Some(c) = flat_hard_background(buf, &border) {
            // pixel art: hard edges and a flat border colour, so the background is that colour
            // exactly; the slider tolerance would also eat a near-black outline next to it
            flood_exact(buf, w, h, &border, c, &mut bg);
            models = vec![Model { lab: lab[border[0]], alpha: 1.0 }];
            pixel_bg = Some(c);
            refine_on = false;
            method.push_str("background");
            notes.push(NOTE_PIXEL_ART.into());
        } else {
            flood(&lab, &alpha, w, h, &border, &|_| true, &models, tol, &mut bg);
            method.push_str("background");
            if border_uniform < 0.7 {
                notes.push(format!(
                    "{NOTE_BUSY_BACKGROUND}: only {:.0}% of the border matches the background colours",
                    border_uniform * 100.0
                ));
            }
        }
    }

    drop_border_specks(&mut bg, w, h);

    // Plate stripping: a single plate. Outer margins of opaque images are
    // already removed by the border flood above; stripping a second plate
    // would eat inner logo parts (e.g. a clock face inside a coloured disc).
    let mut plate_removed = false;
    let plates = if pixel_bg.is_some() { 0 } else { 1 };
    for _ in 0..plates {
        let fg_count = bg.iter().filter(|b| !**b).count();
        if (fg_count as f32) < 0.35 * n as f32 {
            break;
        }
        let d = distance_from(&bg, w, h);
        let ring_w = (w.min(h) as f32 * 0.04).max(2.0);
        // sample past the rim (highlights / borders of the plate)
        let ring_start = (w.min(h) as f32 * 0.03).max(1.5);
        let ring: Vec<usize> = (0..n)
            .filter(|&i| !bg[i] && d[i] >= ring_start && d[i] <= ring_start + ring_w)
            .collect();
        if ring.len() < 16 {
            break;
        }
        let model = median_model(&lab, &alpha, &ring);
        // a plate is one flat colour: judged with a strict tolerance, not the
        // (possibly high) background sensitivity, or a multicolour logo ring
        // (a multicolour ring) passes as "uniform" and the whole logo is erased
        let ptol = tol.min(0.10);
        let uniform = ring.iter().filter(|&&i| dist(&lab, &alpha, i, &model) <= ptol).count() as f32
            / ring.len().max(1) as f32;
        // The plate must span most of the canvas, or be a very uniform rounded plate (>= 60% span).
        let fg_mask: Vec<bool> = bg.iter().map(|b| !b).collect();
        let (mut x0, mut y0, mut x1, mut y1) = (w, h, 0usize, 0usize);
        for i in 0..n {
            if fg_mask[i] {
                let (x, y) = (i % w, i / w);
                x0 = x0.min(x);
                y0 = y0.min(y);
                x1 = x1.max(x + 1);
                y1 = y1.max(y + 1);
            }
        }
        let span = ((x1 - x0) as f32 / w as f32).min((y1 - y0) as f32 / h as f32);
        let is_plate = (span >= 0.72 && uniform >= 0.65) || (span >= 0.60 && uniform >= 0.88);
        if !is_plate {
            break;
        }
        let band = (w.min(h) as f32 * 0.035).max(1.5);
        let before = bg.clone();
        let seeds: Vec<usize> = ring
            .iter()
            .copied()
            .filter(|&i| dist(&lab, &alpha, i, &model) <= ptol)
            .collect();
        let pm = [model];
        let plate_is_translucent = model.alpha < 0.85;
        flood(
            &lab,
            &alpha,
            w,
            h,
            &seeds,
            &|i| {
                !before[i]
                    && (!plate_is_translucent
                        || (alpha[i] < 220
                            && (alpha[i] as f32 / 255.0 - model.alpha).abs() <= 0.14))
            },
            &pm,
            ptol,
            &mut bg,
        );
        // On already-cut-out translucent plates (e.g. third-party dark packs), strip semi-transparent
        // dark neutral drop-shadows baked onto the plate so they don't leave a black staircase.
        if cut_out_src && plate_is_translucent {
            let mut sh_stack: Vec<usize> = (0..n).filter(|&i| bg[i] && !before[i]).collect();
            while let Some(i) = sh_stack.pop() {
                let (x, y) = (i % w, i / w);
                for j in [
                    (x > 0).then(|| i - 1),
                    (x + 1 < w).then(|| i + 1),
                    (y > 0).then(|| i - w),
                    (y + 1 < h).then(|| i + w),
                ]
                .into_iter()
                .flatten()
                {
                    if !bg[j] && alpha[j] <= 195 {
                        let (r, g, b) = (buf[j * 4], buf[j * 4 + 1], buf[j * 4 + 2]);
                        let mx = r.max(g).max(b);
                        let mn = r.min(g).min(b);
                        if mx <= 48 && (mx - mn) <= 18 {
                            bg[j] = true;
                            sh_stack.push(j);
                        }
                    }
                }
            }
        }
        // the plate rim (highlights, borders) is never part of the glyph;
        // on translucent plates (e.g. third-party dark packs), never erase coloured or opaque artwork wings.
        let is_neutral_rim = |i: usize| -> bool {
            if !plate_is_translucent {
                return true;
            }
            let r = buf[i * 4];
            let g = buf[i * 4 + 1];
            let b = buf[i * 4 + 2];
            let spread = r.max(g).max(b) - r.min(g).min(b);
            alpha[i] < 220 && spread <= 28
        };
        for i in 0..n {
            if !before[i] && d[i] < band && is_neutral_rim(i) {
                bg[i] = true;
            }
        }
        // what is left of the rim lighting just past the band (a thin light
        // line along the top of frosted icons): pieces that never get deeper
        // than twice the band into the plate are rim, not symbol
        {
            let fgm: Vec<bool> = bg.iter().map(|b| !b).collect();
            let (labels, sizes) = components(&fgm, w, h);
            let mut deepest = vec![0f32; sizes.len()];
            for i in 0..n {
                let l = labels[i] as usize;
                if l != 0 {
                    deepest[l] = deepest[l].max(d[i]);
                }
            }
            for i in 0..n {
                let l = labels[i] as usize;
                let mx = buf[i * 4].max(buf[i * 4 + 1]).max(buf[i * 4 + 2]);
                let keep_dark_shadow = plate_is_translucent && alpha[i] >= 145 && mx < 90;
                if l != 0 && deepest[l] < band * 2.2 && is_neutral_rim(i) && !keep_dark_shadow {
                    bg[i] = true;
                }
            }
        }
        // safety net: a "plate" that took almost everything was the logo
        let left = bg.iter().filter(|b| !**b).count();
        if (left as f32) < 0.03 * fg_count as f32 {
            bg = before;
            notes.push("piatto non rimosso: avrebbe cancellato il simbolo".into());
            break;
        }
        models.push(model);
        plate_removed = true;
        method.push_str("+plate");
    }
    if plate_removed {
        drop_border_specks(&mut bg, w, h);
        notes.push("background plate removed".into());
    }

    // ready-made: already cut out and no plate was there to strip. Its pixels then pass
    // through: no holes, no specks, no edge clean-up.
    let ready = cut_out_src && !plate_removed && pixel_bg.is_none();
    if ready {
        method = "ready".into();
        notes.push(NOTE_READY.into());
    }

    // ERRORE 2: never run a global interior-white/background-colour pass on opaque
    // artwork (protects Excel's white "X" inside green). Only strip enclosed
    // translucent plate pockets (alpha < 145) on cut-out translucent plates (e.g. Maps).
    let mut hole_area = 0usize;
    let mut hole_dist = 0f32;
    let mut glyph_area = bg.iter().filter(|b| !**b).count();
    let translucent_plate = plate_removed && models.iter().any(|m| m.alpha < 0.85);
    if opt.remove_holes && !models.is_empty() && !ready && (!(cut_out_src && plate_removed) || translucent_plate) {
        let near_bg = |i: usize| {
            // ERRORE 2: never erase opaque interior pixels (e.g. Excel's white "X" inside green).
            if alpha[i] >= 145 {
                return false;
            }
            match pixel_bg {
                Some(c) => rgb_gap(buf, i, c) <= EXACT_GAP,
                None => nearest(&lab, &alpha, i, &models) <= if translucent_plate { tol.min(0.09) } else { tol * 0.8 },
            }
        };
        let cand: Vec<bool> = (0..n).map(|i| !bg[i] && alpha[i] >= 16 && near_bg(i)).collect();
        let (labels, sizes) = components(&cand, w, h);
        let min_hole = ((n as f32 * 0.0005) as usize).max(12);
        for i in 0..n {
            let l = labels[i] as usize;
            if l != 0 && sizes[l] >= min_hole {
                bg[i] = true;
                hole_area += 1;
                hole_dist += nearest(&lab, &alpha, i, &models);
            }
        }
        if hole_area > 0 {
            hole_dist /= hole_area as f32;
            notes.push(format!("{} enclosed background pixels removed", hole_area));
        }
    }

    // Remove specks, fill pinholes (not for a ready-made tile: its pixels are kept).
    if !ready {
        let fg: Vec<bool> = bg.iter().map(|b| !b).collect();
        let (labels, sizes) = components(&fg, w, h);
        let min = ((n as f32 * opt.min_component.clamp(0.0, 0.05)) as usize).max(4);
        let largest = sizes.iter().skip(1).copied().max().unwrap_or(0);
        for i in 0..n {
            let l = labels[i] as usize;
            if l != 0 && sizes[l] < min && sizes[l] != largest {
                bg[i] = true;
            }
        }
        let (blabels, bsizes) = components(&bg, w, h);
        let border_lab: std::collections::HashSet<u32> =
            border.iter().map(|&i| blabels[i]).filter(|&l| l != 0).collect();
        let pin = ((n as f32 * 0.00015) as usize).max(3);
        for i in 0..n {
            let l = blabels[i];
            if l != 0 && !border_lab.contains(&l) && bsizes[l as usize] <= pin && alpha[i] >= 16 {
                bg[i] = false;
            }
        }
    }
    let new_glyph_area = bg.iter().filter(|b| !**b).count();
    // Holes that match the background exactly are safe; loose matches covering
    // a visible part of the glyph need a manual check.
    if hole_area > 0
        && glyph_area > 0
        && hole_area as f32 > glyph_area as f32 * 0.02
        && hole_dist > tol * 0.3
    {
        notes.push("large enclosed regions matched the background colour: check the glyph".into());
    }
    glyph_area = new_glyph_area;

    if glyph_area == 0 {
        let mut r = passthrough(&format!("{method}->fallback"), 8, notes);
        r.ambiguous = true;
        r.confidence = 0.1;
        r.notes.push("no glyph found after background removal; using the whole image".into());
        return r;
    }

    // Build output with refined edges.
    let mut out = RgbaImage::new(w32, h32);
    {
        let o: &mut [u8] = &mut out;
        let pm = |i: usize| -> [f32; 4] {
            let a = buf[i * 4 + 3] as f32 / 255.0;
            [
                buf[i * 4] as f32 / 255.0 * a,
                buf[i * 4 + 1] as f32 / 255.0 * a,
                buf[i * 4 + 2] as f32 / 255.0 * a,
                a,
            ]
        };
        for i in 0..n {
            let (x, y) = (i % w, i / w);
            let mut bnb: Vec<usize> = Vec::new();
            let mut fnb: Vec<usize> = Vec::new();
            if refine_on {
                for dy in -1i32..=1 {
                    for dx in -1i32..=1 {
                        if dx == 0 && dy == 0 {
                            continue;
                        }
                        let (nx, ny) = (x as i32 + dx, y as i32 + dy);
                        if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                            continue;
                        }
                        let j = ny as usize * w + nx as usize;
                        if bg[j] {
                            bnb.push(j)
                        } else {
                            fnb.push(j)
                        }
                    }
                }
            }
            let boundary = refine_on && ((!bg[i] && !bnb.is_empty()) || (bg[i] && !fnb.is_empty()));
            if !boundary {
                if !bg[i] {
                    o[i * 4..i * 4 + 4].copy_from_slice(&buf[i * 4..i * 4 + 4]);
                }
                continue;
            }
            // local background (premultiplied) = mean of bg neighbours (or itself)
            let bsrc: Vec<usize> = if bg[i] { vec![i] } else { bnb.clone() };
            let mut b = [0f32; 4];
            for &j in &bsrc {
                let p = pm(j);
                for c in 0..4 {
                    b[c] += p[c] / bsrc.len() as f32;
                }
            }
            let v = pm(i);
            // foreground reference: glyph neighbour farthest from B
            let fsrc: Vec<usize> = if bg[i] { fnb.clone() } else { std::iter::once(i).chain(fnb.iter().copied()).collect() };
            let mut f = v;
            let mut best = -1.0f32;
            for &j in &fsrc {
                let p = pm(j);
                let d: f32 = (0..4).map(|c| (p[c] - b[c]) * (p[c] - b[c])).sum();
                if d > best {
                    best = d;
                    f = p;
                }
            }
            let fb: [f32; 4] = [f[0] - b[0], f[1] - b[1], f[2] - b[2], f[3] - b[3]];
            let fb2: f32 = fb.iter().map(|c| c * c).sum();
            let mix = if fb2 < 0.004 {
                if bg[i] { 0.0 } else { 1.0 }
            } else {
                let dot: f32 = (0..4).map(|c| (v[c] - b[c]) * fb[c]).sum();
                (dot / fb2).clamp(0.0, 1.0)
            };
            if bg[i] && mix < 0.2 {
                continue;
            }
            // remove background contribution
            let mut r = [0f32; 4];
            for c in 0..4 {
                r[c] = (v[c] - (1.0 - mix) * b[c]).max(0.0);
            }
            let a = r[3].min(v[3]).max(0.0);
            if a <= 0.004 {
                continue;
            }
            // colour: un-premultiply, fall back to F colour when unstable
            let fa = f[3].max(1e-4);
            for c in 0..3 {
                let col = if a > 0.05 { r[c] / a } else { f[c] / fa };
                o[i * 4 + c] = (col * 255.0).round().clamp(0.0, 255.0) as u8;
            }
            o[i * 4 + 3] = (a * 255.0).round().clamp(0.0, 255.0) as u8;
        }
    }

    // Quality metrics.
    let glyph_frac = glyph_area as f32 / n as f32;
    let low_contrast = if models.iter().all(|m| m.alpha < 0.06) {
        0.0
    } else {
        let close = (0..n)
            .filter(|&i| !bg[i] && nearest(&lab, &alpha, i, &models) <= tol * 2.0)
            .count();
        close as f32 / glyph_area as f32
    };
    let size_factor = if (0.003..=0.92).contains(&glyph_frac) { 1.0 } else { 0.4 };
    let confidence = (border_uniform * size_factor * (1.0 - low_contrast * 0.8)).clamp(0.0, 1.0);
    if low_contrast > 0.3 {
        notes.push(format!(
            "{:.0}% of the glyph is close to the background colour",
            low_contrast * 100.0
        ));
    }
    if size_factor < 1.0 {
        notes.push(format!("unusual glyph coverage ({:.1}% of the image)", glyph_frac * 100.0));
    }
    let ambiguous = confidence < 0.6
        || notes.iter().any(|n| n.starts_with("large enclosed"))
        || (plate_removed && glyph_frac > 0.6);

    let bbox = alpha_bbox(&out, 8).unwrap_or((0, 0, w32, h32));
    let glyph = crop(&out, bbox.0, bbox.1, bbox.2, bbox.3);
    SegmentResult {
        glyph,
        bbox,
        source_size: (w32, h32),
        confidence,
        ambiguous,
        method,
        notes,
        ratio_lock: None,
    }
}

/// How much of the colour of a semi-transparent edge pixel is replaced (0 = off, 1 = full).
pub const DECONTAMINATE_STRENGTH: f32 = 1.0;
/// Edge pixels farther than this many steps from an opaque pixel keep their colour.
/// 8 covers a 6 px soft edge: at 3, the outer pixels of such an edge kept the dark
/// colour of a premultiplied export (edge colour 0.64 of the interior, measured).
pub const DECONTAMINATE_RADIUS: u32 = 8;

/// Removes the old background's colour from semi-transparent edge pixels (0 < alpha < 255).
/// Each such pixel takes the colour of the nearest opaque pixel, found by a breadth-first
/// walk over the 4-neighbourhood, so halos over white or grey leave brand colours intact.
/// Opaque and fully transparent pixels are never changed. Cost is O(pixels); the walk
/// is deterministic (fixed scan and neighbour order).
pub fn decontaminate_edges(glyph: &mut RgbaImage) {
    let (w, h) = (glyph.width() as usize, glyph.height() as usize);
    let n = w * h;
    if n == 0 {
        return;
    }
    let raw = glyph.as_flat_samples_mut().samples;
    // only the soft edge of the silhouette is un-mixed: a semi-transparent area far from
    // the transparent outside (a translucent face, a mouth) keeps its colour, otherwise the
    // colours of the opaque details spread across it (red halos around the eyes, stripes)
    let mut near_clear = vec![false; n];
    let mut clear_q: Vec<u32> = Vec::new();
    // the outside of the image counts as transparent too (a glyph cropped to its bounds)
    for i in 0..n {
        let (x, y) = (i % w, i / w);
        if raw[i * 4 + 3] == 0 || x == 0 || y == 0 || x + 1 == w || y + 1 == h {
            near_clear[i] = true;
            clear_q.push(i as u32);
        }
    }
    let mut ch = 0;
    for _ in 0..DECONTAMINATE_RADIUS {
        let end = clear_q.len();
        if ch == end {
            break;
        }
        while ch < end {
            let p = clear_q[ch] as usize;
            ch += 1;
            let (x, y) = (p % w, p / w);
            let mut nb = |q: usize| {
                if !near_clear[q] {
                    near_clear[q] = true;
                    clear_q.push(q as u32);
                }
            };
            if x > 0 {
                nb(p - 1);
            }
            if x + 1 < w {
                nb(p + 1);
            }
            if y > 0 {
                nb(p - w);
            }
            if y + 1 < h {
                nb(p + w);
            }
        }
    }
    // owner[i] = index of the opaque pixel the walk reached i from (u32::MAX = not reached)
    let mut owner = vec![u32::MAX; n];
    let mut queue: Vec<u32> = Vec::new();
    for i in 0..n {
        if raw[i * 4 + 3] == 255 {
            owner[i] = i as u32;
            queue.push(i as u32);
        }
    }
    let mut head = 0;
    for _ in 0..DECONTAMINATE_RADIUS {
        let end = queue.len();
        if head == end {
            break;
        }
        while head < end {
            let p = queue[head] as usize;
            head += 1;
            let (x, y) = (p % w, p / w);
            let mut visit = |q: usize| {
                if owner[q] == u32::MAX {
                    owner[q] = owner[p];
                    queue.push(q as u32);
                }
            };
            if x > 0 {
                visit(p - 1);
            }
            if x + 1 < w {
                visit(p + 1);
            }
            if y > 0 {
                visit(p - w);
            }
            if y + 1 < h {
                visit(p + w);
            }
        }
    }
    let t = DECONTAMINATE_STRENGTH;
    for i in 0..n {
        let a = raw[i * 4 + 3];
        if a == 0 || a == 255 || owner[i] == u32::MAX || !near_clear[i] {
            continue;
        }
        let o = owner[i] as usize * 4;
        for c in 0..3 {
            let cur = raw[i * 4 + c] as f32;
            let fg = raw[o + c] as f32;
            raw[i * 4 + c] = (cur + (fg - cur) * t).round().clamp(0.0, 255.0) as u8;
        }
    }
}

#[cfg(test)]
mod decontaminate_tests {
    use super::*;
    use image::Rgba;

    const RED: [f32; 3] = [220.0, 30.0, 30.0];
    const WHITE: [f32; 3] = [255.0, 255.0, 255.0];
    const WHITE_GLYPH: [f32; 3] = [255.0, 255.0, 255.0];

    /// Synthetic disc with a 3 px soft edge, stored the way a cut-out keeps it:
    /// alpha = coverage, colour = coverage * fg + (1 - coverage) * old background.
    fn soft_disc(n: u32, r: f32, fg: [f32; 3], bg: [f32; 3]) -> RgbaImage {
        let c = n as f32 / 2.0;
        let mut img = RgbaImage::new(n, n);
        for y in 0..n {
            for x in 0..n {
                let d = ((x as f32 + 0.5 - c).powi(2) + (y as f32 + 0.5 - c).powi(2)).sqrt();
                let cov = ((r + 2.0 - d) / 3.0).clamp(0.0, 1.0);
                let a = (cov * 255.0).round() as u8;
                let px = [0, 1, 2].map(|k| (cov * fg[k] + (1.0 - cov) * bg[k]).round() as u8);
                img.put_pixel(x, y, Rgba([px[0], px[1], px[2], a]));
            }
        }
        img
    }

    fn dist(c: [u8; 3], t: [f32; 3]) -> f32 {
        (0..3).map(|k| (c[k] as f32 - t[k]).abs()).fold(0.0, f32::max)
    }

    /// Checks halo pixels near the edge: colour must be close to `want`, and the
    /// opaque interior and transparent pixels must be bit-identical.
    fn check(before: &RgbaImage, after: &RgbaImage, centre: f32, r: f32, want: [f32; 3]) {
        let mut halo = 0;
        let mut worst_before = 0.0f32;
        for (x, y, p) in before.enumerate_pixels() {
            let q = after.get_pixel(x, y);
            let a = p.0[3];
            if a == 0 || a == 255 {
                assert_eq!(p, q, "pixel ({x},{y}) with alpha {a} changed");
                continue;
            }
            let d = ((x as f32 + 0.5 - centre).powi(2) + (y as f32 + 0.5 - centre).powi(2)).sqrt();
            if d > r + 1.0 {
                continue;
            }
            halo += 1;
            worst_before = worst_before.max(dist([p.0[0], p.0[1], p.0[2]], want));
            assert_eq!(q.0[3], a, "alpha changed at ({x},{y})");
            let got = [q.0[0], q.0[1], q.0[2]];
            assert!(dist(got, want) <= 2.0, "halo at ({x},{y}) is {:?}, want ~{:?}", got, want);
        }
        assert!(halo > 10, "too few halo pixels: {halo}");
        assert!(worst_before > 40.0, "input was not contaminated: {worst_before}");
    }

    #[test]
    fn red_disc_on_white_halo_turns_red() {
        let before = soft_disc(64, 20.0, RED, WHITE);
        let mut after = before.clone();
        decontaminate_edges(&mut after);
        check(&before, &after, 32.0, 20.0, RED);
    }

    #[test]
    fn red_disc_on_grey_halo_turns_red() {
        let grey = [128.0; 3];
        let before = soft_disc(64, 20.0, RED, grey);
        let mut after = before.clone();
        decontaminate_edges(&mut after);
        check(&before, &after, 32.0, 20.0, RED);
    }

    #[test]
    fn white_glyph_on_dark_stays_white() {
        let dark = [30.0, 30.0, 30.0];
        let before = soft_disc(64, 20.0, WHITE_GLYPH, dark);
        let mut after = before.clone();
        decontaminate_edges(&mut after);
        check(&before, &after, 32.0, 20.0, WHITE_GLYPH);
    }

    #[test]
    fn deterministic_and_opaque_untouched() {
        let before = soft_disc(48, 14.0, RED, WHITE);
        let mut a = before.clone();
        let mut b = before.clone();
        decontaminate_edges(&mut a);
        decontaminate_edges(&mut b);
        assert_eq!(a, b);
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;

    /// Frosted icons light the top edge of their plate: that light line is
    /// rim, never part of the symbol (no white bar on top of the result).
    #[test]
    fn rim_arc_on_the_top_edge_is_dropped_but_the_glyph_stays() {
        let (w, h) = (64usize, 64usize);
        // glyph: a disc in the middle; rim: a thin arc along the top edge
        let mut bg = vec![true; w * h];
        for y in 0..h {
            for x in 0..w {
                let (dx, dy) = (x as f32 - 32.0, y as f32 - 32.0);
                if dx * dx + dy * dy < 26.0 * 26.0 {
                    bg[y * w + x] = false;
                }
                if y == 0 && (20..44).contains(&x) {
                    bg[y * w + x] = false;
                }
            }
        }
        super::drop_border_specks(&mut bg, w, h);
        assert!(bg[30], "rim arc removed");
        assert!(!bg[32 * w + 32], "glyph centre kept");
        assert!(!bg[7 * w + 32], "glyph top kept");
    }

    #[test]
    fn plate_top_highlight_is_not_glyph() {
        let n = 192u32;
        let shape = crate::squircle::Shape { size_ratio: 0.93, exponent: 4.25 };
        let mask = crate::squircle::mask(n, &shape);
        let mut img = RgbaImage::new(n, n);
        let top = (0..n).find(|&y| mask[(y * n + n / 2) as usize] > 0).unwrap();
        for y in 0..n {
            for x in 0..n {
                let a = mask[(y * n + x) as usize];
                if a == 0 {
                    continue;
                }
                // dark plate, a light band fading out over the first 9 rows
                let t = y.saturating_sub(top);
                let l = if t < 9 { 170 - t * 18 } else { 14 };
                img.put_pixel(x, y, Rgba([l as u8, l as u8, l as u8, (a as u32 * 150 / 255) as u8]));
            }
        }
        disc(&mut img, 96.0, 104.0, 40.0, [240, 70, 70, 255]);
        let r = isolate(&img, &SegmentOptions::default());
        assert!(r.bbox.1 >= 60, "glyph starts at y={} (rim kept): {:?}", r.bbox.1, r.notes);
    }

    fn disc(img: &mut RgbaImage, cx: f32, cy: f32, r: f32, c: [u8; 4]) {
        for y in 0..img.height() {
            for x in 0..img.width() {
                let d = ((x as f32 + 0.5 - cx).powi(2) + (y as f32 + 0.5 - cy).powi(2)).sqrt();
                if d <= r {
                    img.put_pixel(x, y, Rgba(c));
                }
            }
        }
    }

    #[test]
    fn opaque_background_removed() {
        let mut img = RgbaImage::from_pixel(100, 100, Rgba([30, 90, 200, 255]));
        disc(&mut img, 50.0, 50.0, 20.0, [255, 255, 255, 255]);
        let r = isolate(&img, &SegmentOptions::default());
        assert!(r.method.starts_with("background"));
        let (x0, y0, x1, y1) = r.bbox;
        assert!((29..=31).contains(&x0) && (69..=71).contains(&x1), "{:?}", r.bbox);
        assert!((29..=31).contains(&y0) && (69..=71).contains(&y1));
        assert_eq!(r.glyph.get_pixel(20, 20).0[3], 255);
        assert_eq!(r.glyph.get_pixel(0, 0).0[3], 0);
    }

    #[test]
    fn similar_colour_glyph_part_survives_when_separated_by_edge() {
        // blue bg, white ring, inside the ring a slightly different blue disc
        let mut img = RgbaImage::from_pixel(120, 120, Rgba([30, 90, 200, 255]));
        disc(&mut img, 60.0, 60.0, 30.0, [255, 255, 255, 255]);
        disc(&mut img, 60.0, 60.0, 18.0, [40, 110, 235, 255]);
        let opts = SegmentOptions { remove_holes: false, ..Default::default() };
        let r = isolate(&img, &opts);
        let c = r.glyph.get_pixel(r.glyph.width() / 2, r.glyph.height() / 2).0;
        assert_eq!(c[3], 255, "inner part removed: {:?}", c);
    }

    #[test]
    fn hole_of_background_colour_removed() {
        // Enclosed white detail inside a saturated logo must NEVER be punched out.
        let mut img = RgbaImage::from_pixel(120, 120, Rgba([250, 250, 250, 255]));
        disc(&mut img, 60.0, 60.0, 35.0, [20, 140, 60, 255]);
        disc(&mut img, 60.0, 60.0, 15.0, [250, 250, 250, 255]);
        let r = isolate(&img, &SegmentOptions::default());
        let c = r.glyph.get_pixel(r.glyph.width() / 2, r.glyph.height() / 2).0;
        assert_eq!(c[3], 255);
    }

    #[test]
    fn transparent_logo_kept() {
        let mut img = RgbaImage::new(100, 100);
        disc(&mut img, 50.0, 50.0, 25.0, [10, 200, 10, 255]);
        let r = isolate(&img, &SegmentOptions::default());
        assert_eq!(r.method, "ready");
        assert!(!r.method.contains("plate"));
        assert_eq!(r.glyph.width(), 50);
    }

    #[test]
    fn plate_on_transparent_removed() {
        // white rounded plate filling the canvas with a red glyph
        let mut img = RgbaImage::new(100, 100);
        for y in 4..96 {
            for x in 4..96 {
                img.put_pixel(x, y, Rgba([245, 245, 245, 255]));
            }
        }
        disc(&mut img, 50.0, 50.0, 20.0, [220, 30, 30, 255]);
        let r = isolate(&img, &SegmentOptions::default());
        assert!(r.method.contains("plate"), "{}", r.method);
        assert!(r.glyph.width() <= 42 && r.glyph.width() >= 38, "{}", r.glyph.width());
    }
}

#[cfg(test)]
mod transparent_source_tests {
    use super::*;
    use image::Rgba;

    #[test]
    fn remove_background_keeps_an_already_cut_out_white_glyph() {
        // white rounded glyph on a transparent canvas (an adaptive foreground)
        let mut img = RgbaImage::new(100, 100);
        for y in 25..75u32 {
            for x in 20..80u32 {
                img.put_pixel(x, y, Rgba([250, 250, 250, 255]));
            }
        }
        let opt = SegmentOptions { mode: SegmentMode::RemoveBackground, tolerance: 0.25, ..Default::default() };
        let r = isolate(&img, &opt);
        let kept = r.glyph.pixels().filter(|p| p[3] > 200).count();
        assert!(kept > 2500, "glyph erased: {kept} px left");
    }
}

#[cfg(test)]
pub(crate) mod pixel_art_tests {
    use super::*;
    use image::Rgba;

    pub const OUTLINE: [u8; 3] = [8, 8, 14];
    const BODY: [u8; 3] = [60, 30, 90];
    const CYAN: [u8; 3] = [60, 220, 230];
    const PINK: [u8; 3] = [250, 120, 190];
    const WHITE: [u8; 3] = [255, 255, 255];
    const CLOUD: [u8; 3] = [225, 232, 242];

    /// Synthetic pixel-art mascot (dark body, 2-cell near-black outline, cyan and pink ears with
    /// white top-left highlights, a cloud and sparks), drawn on `logical` cells of `scale` px each,
    /// hard edges only. Returns the image, the glyph mask and the outline mask, per output pixel.
    pub fn sprite(bg: [u8; 3], logical: u32, scale: u32) -> (RgbaImage, Vec<bool>, Vec<bool>) {
        let n = logical as usize;
        let ell = |x: f32, y: f32, cx: f32, cy: f32, rx: f32, ry: f32| {
            ((x - cx) / rx).powi(2) + ((y - cy) / ry).powi(2) <= 1.0
        };
        let mut canvas: Vec<Option<([u8; 3], bool)>> = vec![None; n * n];
        let mut paint = |x: usize, y: usize, c: [u8; 3], outline: bool| canvas[y * n + x] = Some((c, outline));
        // logical scale: the mascot is designed on a 96 cell grid, scaled to `logical`
        let k = logical as f32 / 96.0;
        for y in 0..n {
            for x in 0..n {
                let (px, py) = ((x as f32 + 0.5) / k, (y as f32 + 0.5) / k);
                if ell(px, py, 48.0, 52.0, 30.0, 26.0) && !ell(px, py, 48.0, 52.0, 28.0, 24.0) {
                    paint(x, y, OUTLINE, true);
                } else if ell(px, py, 48.0, 52.0, 28.0, 24.0) {
                    let top_left = (px - 48.0) + (py - 52.0) < -20.0 && !ell(px, py, 48.0, 52.0, 27.0, 23.0);
                    paint(x, y, if top_left { WHITE } else { BODY }, false);
                }
            }
        }
        for (cx, col) in [(22.0f32, CYAN), (74.0, PINK)] {
            for y in 0..n {
                for x in 0..n {
                    let (px, py) = ((x as f32 + 0.5) / k, (y as f32 + 0.5) / k);
                    if ell(px, py, cx, 28.0, 12.0, 12.0) && !ell(px, py, cx, 28.0, 10.0, 10.0) {
                        paint(x, y, OUTLINE, true);
                    } else if ell(px, py, cx, 28.0, 10.0, 10.0) {
                        let top_left = (px - cx) + (py - 28.0) < -7.0 && !ell(px, py, cx, 28.0, 8.0, 8.0);
                        paint(x, y, if top_left { WHITE } else { col }, false);
                    }
                }
            }
        }
        for y in 0..n {
            for x in 0..n {
                let (px, py) = ((x as f32 + 0.5) / k, (y as f32 + 0.5) / k);
                if ell(px, py, 76.0, 82.0, 9.0, 5.0) {
                    paint(x, y, CLOUD, false);
                }
            }
        }
        for (x0, y0, col) in [(12usize, 70usize, CYAN), (84, 12, PINK)] {
            let s = (2.0 * k).round().max(1.0) as usize;
            for y in 0..s {
                for x in 0..s {
                    paint(((x0 as f32 * k) as usize) + x, ((y0 as f32 * k) as usize) + y, col, false);
                }
            }
        }
        let m = scale as usize;
        let (w, h) = (n * m, n * m);
        let mut img = RgbaImage::from_pixel(w as u32, h as u32, Rgba([bg[0], bg[1], bg[2], 255]));
        let mut glyph = vec![false; w * h];
        let mut outline = vec![false; w * h];
        for y in 0..n {
            for x in 0..n {
                if let Some((c, o)) = canvas[y * n + x] {
                    for dy in 0..m {
                        for dx in 0..m {
                            let (ox, oy) = (x * m + dx, y * m + dy);
                            img.put_pixel(ox as u32, oy as u32, Rgba([c[0], c[1], c[2], 255]));
                            glyph[oy * w + ox] = true;
                            outline[oy * w + ox] = o;
                        }
                    }
                }
            }
        }
        (img, glyph, outline)
    }

    /// IoU of the cut-out mask against the ground truth, and outline pixels kept / total.
    pub fn score(res: &SegmentResult, gt: &[bool], outline: &[bool]) -> (f32, usize, usize) {
        let mask = crate::batch::full_mask(res);
        let (mut both, mut any, mut kept, mut total) = (0usize, 0usize, 0usize, 0usize);
        for i in 0..gt.len() {
            if mask[i] && gt[i] {
                both += 1;
            }
            if mask[i] || gt[i] {
                any += 1;
            }
            if outline[i] {
                total += 1;
                if mask[i] {
                    kept += 1;
                }
            }
        }
        (both as f32 / any as f32, kept, total)
    }

    /// Deterministic +-6 levels on every pixel of the background colour (not a flat border).
    fn noisy(img: &mut RgbaImage, bg: [u8; 3]) {
        for (x, y, p) in img.enumerate_pixels_mut() {
            if p[0] == bg[0] && p[1] == bg[1] && p[2] == bg[2] {
                let h = (x.wrapping_mul(73_856_093) ^ y.wrapping_mul(19_349_663)).wrapping_mul(2_654_435_761) >> 13;
                let d = (h % 13) as i32 - 6;
                for k in 0..3 {
                    p[k] = (p[k] as i32 + d).clamp(0, 255) as u8;
                }
            }
        }
    }

    #[test]
    fn pixel_outline_kept_on_flat_backgrounds() {
        for bg in [[0u8, 0, 0], [14, 14, 20], [255, 255, 255]] {
            let (img, gt, outline) = sprite(bg, 96, 4);
            let r = isolate(&img, &SegmentOptions::default());
            let (iou, kept, total) = score(&r, &gt, &outline);
            assert!(r.notes.iter().any(|n| n.starts_with(NOTE_PIXEL_ART)), "bg {bg:?}: {:?}", r.notes);
            assert_eq!(kept, total, "outline pixels kept on bg {bg:?}");
            assert!(iou >= 0.95, "iou {iou} on bg {bg:?}");
        }
    }

    #[test]
    fn pixel_hard_edges_identical_inside_mask() {
        for bg in [[0u8, 0, 0], [14, 14, 20]] {
            let (img, _, _) = sprite(bg, 96, 4);
            let r = isolate(&img, &SegmentOptions::default());
            let (bx, by) = (r.bbox.0, r.bbox.1);
            let mask = crate::batch::full_mask(&r);
            let w = img.width() as usize;
            for (x, y, p) in r.glyph.enumerate_pixels() {
                if mask[(y + by) as usize * w + (x + bx) as usize] {
                    assert_eq!(p, img.get_pixel(x + bx, y + by), "bg {bg:?} at {x},{y}");
                }
            }
        }
    }

    #[test]
    fn noisy_background_keeps_the_tolerance_path() {
        let (mut img, _, _) = sprite([14, 14, 20], 96, 4);
        noisy(&mut img, [14, 14, 20]);
        let r = isolate(&img, &SegmentOptions::default());
        assert_eq!(r.method, "background");
        assert!(!r.notes.iter().any(|n| n.starts_with(NOTE_PIXEL_ART)));
    }

    #[test]
    fn automatic_does_not_call_the_ai_on_pixel_art() {
        let (img, gt, outline) = sprite([14, 14, 20], 96, 4);
        let called = std::cell::Cell::new(false);
        let r = crate::batch::isolate_auto(&img, &SegmentOptions::default(), &|| {
            called.set(true);
            Err("ai must not run".into())
        });
        assert!(!called.get());
        let (_, kept, total) = score(&r, &gt, &outline);
        assert_eq!(kept, total);
    }

    /// The real icon, when it is on this machine: prints outline counts per stage.
    #[test]
    #[ignore]
    fn chilly_real_file_keeps_its_outline() {
        let Ok(p) = std::env::var("NSTUDIO_CHILLY_ICON_PATH") else { return };
        if !std::path::Path::new(&p).exists() {
            return;
        }
        let img = image::open(&p).unwrap().to_rgba8();
        let dark = |q: &image::Rgba<u8>| q[3] > 200 && q[0].max(q[1]).max(q[2]) < 30;
        let input = img.pixels().filter(|q| dark(q)).count();
        let r = isolate(&img, &SegmentOptions::default());
        let kept = crate::batch::full_mask(&r).iter().filter(|&&b| b).count();
        let glyph_dark = r.glyph.pixels().filter(|q| dark(q)).count();
        println!("CHILLY input dark {input}, isolate glyph dark {glyph_dark}, mask pixels {kept}, method {}", r.method);
        assert_eq!(glyph_dark, input);
    }

    #[test]
    fn dark_pack_kfc_maps_reddit_diag() {
        let Ok(base) = std::env::var("NSTUDIO_TEST_PACK_DIR") else {
            return;
        };
        for (name, rel) in [
            ("kfc", "kfc.png"),
            ("maps", "maps_google.png"),
            ("reddit", "reddit_alt_01.png"),
        ] {
            let path = std::path::Path::new(&base).join(rel);
            if !path.exists() {
                continue;
            }
            let img = image::open(&path).unwrap().to_rgba8();
            let r = isolate(&img, &SegmentOptions::default());
            let (gw, gh) = r.glyph.dimensions();
            let cx = r.glyph.get_pixel(gw / 2, gh / 2).0;
            if name == "maps" {
                assert_eq!(cx[3], 0, "maps center hole must be transparent");
            }
            if name == "kfc" {
                assert!(cx[3] > 200, "kfc center face must stay opaque");
            }
        }
    }
}

#[cfg(test)]
mod decontaminate_regression {
    use super::*;
    use image::Rgba;

    /// A translucent white face (alpha 200) with an opaque red eye, inside a transparent
    /// margin. The pixels next to the eye are far from the outside, so they keep their
    /// white: the red of the eye must not spread over the translucent face.
    #[test]
    fn translucent_face_keeps_colour_next_to_opaque_detail() {
        let mut g = RgbaImage::from_pixel(80, 80, Rgba([0, 0, 0, 0]));
        for y in 8..72 {
            for x in 8..72 {
                g.put_pixel(x, y, Rgba([240, 240, 240, 200]));
            }
        }
        for y in 36..44 {
            for x in 36..44 {
                g.put_pixel(x, y, Rgba([230, 40, 20, 255]));
            }
        }
        decontaminate_edges(&mut g);
        let beside = g.get_pixel(33, 40).0;
        assert!(beside[0] > 200 && beside[1] > 200 && beside[2] > 200, "face colour changed to {beside:?}");
    }
}

