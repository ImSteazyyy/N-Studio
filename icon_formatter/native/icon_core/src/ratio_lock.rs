//! Core proportions, `MasterSymbol` (512x512), `ExistingPlateDetector` and
//! `Plate-to-Plate Ratio Lock` for N-Studio.

use crate::compose::Placement;
use crate::imageops::{alpha_bbox, crop, draw_over, resize};
use crate::segment::SegmentResult;
use image::RgbaImage;
use serde::{Deserialize, Serialize};

pub const MASTER_SYMBOL_SIZE: u32 = 512;
pub const ALPHA_TRIM_THRESHOLD: u8 = 20;
pub const MIN_NOISE_ISLAND_PX: usize = 5;

/// Exact geometric relationship between a Pre-Plated symbol and its original container.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct OriginalRatioLock {
    pub ratio_x: f32,
    pub ratio_y: f32,
    pub offset_x: f32,
    pub offset_y: f32,
    pub plate_bbox: (u32, u32, u32, u32),
    pub is_full_bleed: bool,
}

/// Immutable 512x512 normalized symbol extracted once from `raw_source.png`.
#[derive(Clone, Debug)]
pub struct MasterSymbol {
    pub image: RgbaImage,
    pub glyph_bbox: (u32, u32, u32, u32),
    pub opaque_source: bool,
    pub ratio_lock: Option<OriginalRatioLock>,
}

impl MasterSymbol {
    /// Normalizes an isolated glyph onto an immutable 512x512 canvas without
    /// altering its aspect ratio, trimming bounding boxes with `alpha > 20`.
    pub fn from_isolated(
        res: &SegmentResult,
        opaque_source: bool,
        ratio_lock: Option<OriginalRatioLock>,
    ) -> Self {
        let mut canvas = RgbaImage::new(MASTER_SYMBOL_SIZE, MASTER_SYMBOL_SIZE);
        let (gw, gh) = res.glyph.dimensions();
        if gw > 0 && gh > 0 {
            let max_dim = gw.max(gh) as f32;
            let target = MASTER_SYMBOL_SIZE as f32;
            let k = target / max_dim;
            let nw = ((gw as f32 * k).round() as u32).clamp(1, MASTER_SYMBOL_SIZE);
            let nh = ((gh as f32 * k).round() as u32).clamp(1, MASTER_SYMBOL_SIZE);
            let scaled = resize(&res.glyph, nw, nh);
            let dx = (MASTER_SYMBOL_SIZE as i32 - nw as i32) / 2;
            let dy = (MASTER_SYMBOL_SIZE as i32 - nh as i32) / 2;
            draw_over(&mut canvas, &scaled, dx, dy, 1.0);
        }
        let glyph_bbox =
            alpha_bbox(&canvas, ALPHA_TRIM_THRESHOLD).unwrap_or((0, 0, MASTER_SYMBOL_SIZE, MASTER_SYMBOL_SIZE));
        Self {
            image: canvas,
            glyph_bbox,
            opaque_source,
            ratio_lock,
        }
    }
}

/// Returns true if at least 15% of the perimeter pixels have `alpha == 0` AND
/// the icon does not appear to carry a solid Pre-Plated container to replace.
pub fn has_real_alpha_margin(img: &RgbaImage) -> bool {
    let (w, h) = img.dimensions();
    if w < 16 || h < 16 {
        return false;
    }
    let band = 2u32;
    let mut total = 0usize;
    let mut clear = 0usize;
    for y in 0..h {
        for x in 0..w {
            if x < band || x + band >= w || y < band || y + band >= h {
                total += 1;
                if img.get_pixel(x, y)[3] == 0 {
                    clear += 1;
                }
            }
        }
    }
    if total == 0 {
        return false;
    }
    let frac = clear as f32 / total as f32;
    frac >= 0.15 && detect_existing_plate(img, false).is_none()
}

/// Detects whether `img` is a Pre-Plated icon (circle, squircle, rounded rect or
/// full-bleed square container) and returns the container bounding box `(x0, y0, x1, y1)`.
pub fn detect_existing_plate(img: &RgbaImage, force_pre_plated: bool) -> Option<(u32, u32, u32, u32)> {
    let (w, h) = img.dimensions();
    if w < 16 || h < 16 {
        return None;
    }
    let bbox = alpha_bbox(img, ALPHA_TRIM_THRESHOLD)?;
    let bw = (bbox.2 - bbox.0).max(1);
    let bh = (bbox.3 - bbox.1).max(1);
    let aspect = bw as f32 / bh as f32;
    if !(0.82..=1.22).contains(&aspect) {
        return None;
    }

    // Measure solid fill density inside `bbox` and perimeter continuity.
    let mut inside = 0usize;
    let mut opaque = 0usize;
    let step = (bw.min(bh) / 32).max(1);
    let mut y = bbox.1;
    while y < bbox.3 {
        let mut x = bbox.0;
        while x < bbox.2 {
            inside += 1;
            if img.get_pixel(x, y)[3] > 48 {
                opaque += 1;
            }
            x += step;
        }
        y += step;
    }
    let fill = opaque as f32 / inside.max(1) as f32;

    // A circle covers ~78.5% of its bounding box; a squircle/rounded rect ~85-98%;
    // a full square 100%. Sparse glyphs without a plate typically cover < 58%.
    let min_fill = if force_pre_plated { 0.62 } else { 0.72 };
    if fill < min_fill {
        return None;
    }

    // Check that the cardinal edge midpoints of the bounding box are opaque
    // (a closed plate touches top, bottom, left and right midpoints).
    let cx = (bbox.0 + bbox.2) / 2;
    let cy = (bbox.1 + bbox.3) / 2;
    let inset = (bw.min(bh) / 16).max(2);
    let probes = [
        (cx, (bbox.1 + inset).min(bbox.3 - 1)),
        (cx, bbox.3.saturating_sub(1 + inset).max(bbox.1)),
        ((bbox.0 + inset).min(bbox.2 - 1), cy),
        (bbox.2.saturating_sub(1 + inset).max(bbox.0), cy),
    ];
    let hits = probes.iter().filter(|&&(px, py)| img.get_pixel(px, py)[3] > 48).count();
    if hits < 3 {
        return None;
    }

    // Also require that the container occupies at least 55% of the image dimension
    // so tiny centered square glyphs are not misclassified as full plates.
    if (bw as f32 / w as f32) < 0.55 || (bh as f32 / h as f32) < 0.55 {
        return None;
    }

    Some(bbox)
}

/// Computes `OriginalRatioLock` from the original plate bbox and the isolated glyph bbox
/// (both in the same source coordinate space, measured at `alpha > 20`).
pub fn measure_ratio_lock(
    plate_bbox: (u32, u32, u32, u32),
    glyph_bbox: (u32, u32, u32, u32),
) -> OriginalRatioLock {
    let pw = (plate_bbox.2.saturating_sub(plate_bbox.0)).max(1) as f32;
    let ph = (plate_bbox.3.saturating_sub(plate_bbox.1)).max(1) as f32;
    let gw = (glyph_bbox.2.saturating_sub(glyph_bbox.0)).max(1) as f32;
    let gh = (glyph_bbox.3.saturating_sub(glyph_bbox.1)).max(1) as f32;

    let pcx = (plate_bbox.0 + plate_bbox.2) as f32 * 0.5;
    let pcy = (plate_bbox.1 + plate_bbox.3) as f32 * 0.5;
    let gcx = (glyph_bbox.0 + glyph_bbox.2) as f32 * 0.5;
    let gcy = (glyph_bbox.1 + glyph_bbox.3) as f32 * 0.5;

    let ratio_x = (gw / pw).clamp(0.05, 1.25);
    let ratio_y = (gh / ph).clamp(0.05, 1.25);
    let offset_x = ((gcx - pcx) / pw).clamp(-0.45, 0.45);
    let offset_y = ((gcy - pcy) / ph).clamp(-0.45, 0.45);
    let is_full_bleed = ratio_x >= 0.94 || ratio_y >= 0.94;

    OriginalRatioLock {
        ratio_x,
        ratio_y,
        offset_x,
        offset_y,
        plate_bbox,
        is_full_bleed,
    }
}

/// Morphological noise filter: removes isolated foreground clusters smaller than
/// `min_cluster_px` pixels left floating outside the main symbol, while preserving
/// `2-5 px` high-contrast interior details (eyes, dots on "i", accents) inside the
/// main symbol's bounding box.
pub fn remove_noise_islands(glyph: &mut RgbaImage, min_cluster_px: usize) {
    let (w, h) = (glyph.width() as usize, glyph.height() as usize);
    let n = w * h;
    if n == 0 || min_cluster_px <= 1 {
        return;
    }
    let raw = glyph.as_flat_samples_mut().samples;
    let mut visited = vec![false; n];
    let mut queue = Vec::with_capacity(64);
    let mut comps: Vec<Vec<usize>> = Vec::new();

    for start in 0..n {
        if visited[start] || raw[start * 4 + 3] <= 8 {
            continue;
        }
        visited[start] = true;
        queue.clear();
        let mut comp = Vec::with_capacity(64);
        queue.push(start);
        let mut head = 0;
        while head < queue.len() {
            let p = queue[head];
            head += 1;
            comp.push(p);
            let x = p % w;
            let y = p / w;
            let neighbors = [
                (x > 0).then(|| p - 1),
                (x + 1 < w).then(|| p + 1),
                (y > 0).then(|| p - w),
                (y + 1 < h).then(|| p + w),
            ];
            for nb in neighbors.into_iter().flatten() {
                if !visited[nb] && raw[nb * 4 + 3] > 8 {
                    visited[nb] = true;
                    queue.push(nb);
                }
            }
        }
        comps.push(comp);
    }

    if comps.is_empty() {
        return;
    }
    // Bounding box of major components (>= min_cluster_px)
    let (mut mx0, mut my0, mut mx1, mut my1) = (w, h, 0usize, 0usize);
    let mut has_major = false;
    for comp in &comps {
        if comp.len() >= min_cluster_px {
            has_major = true;
            for &idx in comp {
                let x = idx % w;
                let y = idx / w;
                mx0 = mx0.min(x);
                my0 = my0.min(y);
                mx1 = mx1.max(x);
                my1 = my1.max(y);
            }
        }
    }

    for comp in comps {
        if comp.len() >= min_cluster_px {
            continue;
        }
        // Preserve 2..5 px details located inside the main symbol bounding box
        if has_major && comp.len() >= 2 {
            let inside = comp.iter().all(|&idx| {
                let x = idx % w;
                let y = idx / w;
                x >= mx0 && x <= mx1 && y >= my0 && y <= my1
            });
            if inside {
                continue;
            }
        }
        for idx in comp {
            raw[idx * 4] = 0;
            raw[idx * 4 + 1] = 0;
            raw[idx * 4 + 2] = 0;
            raw[idx * 4 + 3] = 0;
        }
    }
}

/// Places an isolated glyph onto the new N-Studio plate while strictly preserving
/// `OriginalRatioLock` proportions (`Plate-to-Plate Ratio Lock`), then clips to
/// `plate_alpha`.
pub fn place_with_ratio_lock(
    canvas: &mut RgbaImage,
    glyph: &RgbaImage,
    lock: &OriginalRatioLock,
    plate_box: (u32, u32, u32, u32),
    plate_alpha: &[u8],
    pl: &Placement,
) {
    let size = canvas.width();
    let trimmed_bbox = alpha_bbox(glyph, ALPHA_TRIM_THRESHOLD).unwrap_or((0, 0, glyph.width(), glyph.height()));
    let trimmed = crop(glyph, trimmed_bbox.0, trimmed_bbox.1, trimmed_bbox.2, trimmed_bbox.3);
    let (gw, gh) = (trimmed.width().max(1) as f32, trimmed.height().max(1) as f32);

    let pw = (plate_box.2.saturating_sub(plate_box.0)).max(1) as f32;
    let ph = (plate_box.3.saturating_sub(plate_box.1)).max(1) as f32;

    let mul = pl.scale_mul.clamp(0.1, 4.0);
    let target_w = pw * lock.ratio_x * mul;
    let target_h = ph * lock.ratio_y * mul;
    let k = if lock.is_full_bleed {
        (target_w / gw).max(target_h / gh)
    } else {
        (target_w / gw).min(target_h / gh)
    };

    let tw = (gw * k).round().max(1.0) as u32;
    let th = (gh * k).round().max(1.0) as u32;
    let scaled = resize(&trimmed, tw, th);

    let cx = (plate_box.0 + plate_box.2) as f32 * 0.5 + lock.offset_x * pw + pl.offset_x * size as f32;
    let cy = (plate_box.1 + plate_box.3) as f32 * 0.5 + lock.offset_y * ph + pl.offset_y * size as f32;

    let mut layer = RgbaImage::new(size, canvas.height());
    draw_over(
        &mut layer,
        &scaled,
        (cx - tw as f32 * 0.5).round() as i32,
        (cy - th as f32 * 0.5).round() as i32,
        1.0,
    );
    if plate_alpha.len() == (size * canvas.height()) as usize {
        for (q, &a) in layer.pixels_mut().zip(plate_alpha.iter()) {
            q[3] = ((q[3] as u32 * a as u32) / 255) as u8;
        }
    }
    draw_over(canvas, &layer, 0, 0, 1.0);
}

/// Returns true ONLY when the icon is a true full-bleed artwork (e.g. Google Maps,
/// Gboard, Clock face) where pixels reach all 4 edges & corners AND the perimeter
/// is NOT a uniform/smooth-gradient background that can be cleanly cut out
/// (unlike ATM Milano, KFC, Copilot, Calendar 1-31, or Flow).
pub fn is_full_bleed_artwork(img: &RgbaImage) -> bool {
    let (w, h) = img.dimensions();
    if w < 16 || h < 16 {
        return false;
    }
    let Some(bbox) = alpha_bbox(img, ALPHA_TRIM_THRESHOLD) else {
        return false;
    };
    let tol_x = ((w as f32 * 0.04).round() as u32).max(2);
    let tol_y = ((h as f32 * 0.04).round() as u32).max(2);
    if !(bbox.0 <= tol_x && bbox.1 <= tol_y && bbox.2 + tol_x >= w && bbox.3 + tol_y >= h) {
        return false;
    }
    let corners = [
        img.get_pixel(1, 1)[3] > ALPHA_TRIM_THRESHOLD,
        img.get_pixel(w - 2, 1)[3] > ALPHA_TRIM_THRESHOLD,
        img.get_pixel(1, h - 2)[3] > ALPHA_TRIM_THRESHOLD,
        img.get_pixel(w - 2, h - 2)[3] > ALPHA_TRIM_THRESHOLD,
    ];
    if corners.iter().filter(|&&c| c).count() < 3 {
        return false;
    }

    // Check perimeter smoothness / uniformity in OKLab
    let lut = crate::color::linear_lut();
    let mut ring: Vec<crate::color::Lab> = Vec::new();
    let inset = 2u32;
    for x in (inset..w - inset).step_by(2) {
        ring.push(crate::color::rgba_to_oklab(&img.get_pixel(x, inset).0, &lut)[0]);
        ring.push(crate::color::rgba_to_oklab(&img.get_pixel(x, h - 1 - inset).0, &lut)[0]);
    }
    for y in (inset..h - inset).step_by(2) {
        ring.push(crate::color::rgba_to_oklab(&img.get_pixel(inset, y).0, &lut)[0]);
        ring.push(crate::color::rgba_to_oklab(&img.get_pixel(w - 1 - inset, y).0, &lut)[0]);
    }
    if ring.len() < 8 {
        return false;
    }
    let mut ls: Vec<f32> = ring.iter().map(|c| c.l).collect();
    let mut as_: Vec<f32> = ring.iter().map(|c| c.a).collect();
    let mut bs: Vec<f32> = ring.iter().map(|c| c.b).collect();
    ls.sort_by(|a, b| a.partial_cmp(b).unwrap());
    as_.sort_by(|a, b| a.partial_cmp(b).unwrap());
    bs.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let med = crate::color::Lab {
        l: ls[ls.len() / 2],
        a: as_[as_.len() / 2],
        b: bs[bs.len() / 2],
    };
    let near_med = ring.iter().filter(|c| c.dist(&med) <= 0.14).count();
    let uniform_frac = near_med as f32 / ring.len() as f32;
    // Uniform or gentle-gradient backgrounds (<72% varied) are NOT full-bleed artwork:
    // they must have their background removed!
    uniform_frac < 0.72
}

/// Kept for compatibility with tests/callers: checks 4 sides + 3 corners opaque.
pub fn detect_full_bleed_100(img: &RgbaImage) -> bool {
    let (w, h) = img.dimensions();
    if w < 16 || h < 16 {
        return false;
    }
    let Some(bbox) = alpha_bbox(img, ALPHA_TRIM_THRESHOLD) else {
        return false;
    };
    let tol_x = ((w as f32 * 0.04).round() as u32).max(2);
    let tol_y = ((h as f32 * 0.04).round() as u32).max(2);
    if !(bbox.0 <= tol_x && bbox.1 <= tol_y && bbox.2 + tol_x >= w && bbox.3 + tol_y >= h) {
        return false;
    }
    let corners = [
        img.get_pixel(1, 1)[3] > ALPHA_TRIM_THRESHOLD,
        img.get_pixel(w - 2, 1)[3] > ALPHA_TRIM_THRESHOLD,
        img.get_pixel(1, h - 2)[3] > ALPHA_TRIM_THRESHOLD,
        img.get_pixel(w - 2, h - 2)[3] > ALPHA_TRIM_THRESHOLD,
    ];
    corners.iter().filter(|&&c| c).count() >= 3
}

/// 1:1 non-destructive extraction for Pre-Plated icon packs (e.g. iPrismos Dark).
/// Removes ONLY the connected original plate background via conservative OKLab +
/// alpha-level flood-fill without eroding, feathering, noise-stripping or
/// resizing the inner symbol.
pub fn extract_preplated_1_to_1(
    img: &RgbaImage,
    plate_bbox: (u32, u32, u32, u32),
) -> Option<(RgbaImage, (u32, u32, u32, u32), OriginalRatioLock)> {
    let (w, h) = (img.width() as usize, img.height() as usize);
    let n = w * h;
    if n == 0 {
        return None;
    }
    let (px0, py0, px1, py1) = plate_bbox;
    let pw = px1.saturating_sub(px0);
    let ph = py1.saturating_sub(py0);
    if pw < 12 || ph < 12 {
        return None;
    }

    // Sample plate reference colour & alpha along the inner perimeter of `plate_bbox`
    let inset_x = (pw / 14).max(2);
    let inset_y = (ph / 14).max(2);
    let mut seeds: Vec<(u32, u32)> = Vec::new();
    for x in (px0 + inset_x)..(px1.saturating_sub(inset_x)) {
        seeds.push((x, (py0 + inset_y).min(py1 - 1)));
        seeds.push((x, py1.saturating_sub(1 + inset_y).max(py0)));
    }
    for y in (py0 + inset_y)..(py1.saturating_sub(inset_y)) {
        seeds.push(((px0 + inset_x).min(px1 - 1), y));
        seeds.push((px1.saturating_sub(1 + inset_x).max(px0), y));
    }
    let mut valid_samples: Vec<[u8; 4]> = seeds
        .iter()
        .map(|&(x, y)| img.get_pixel(x, y).0)
        .filter(|p| p[3] > 32)
        .collect();
    if valid_samples.is_empty() {
        return None;
    }
    valid_samples.sort_by_key(|p| (p[3] as u32) * 1024 + p[0] as u32 + p[1] as u32 + p[2] as u32);
    let med = valid_samples[valid_samples.len() / 2];

    let lut = crate::color::linear_lut();
    let labs = crate::color::rgba_to_oklab(img.as_raw(), &lut);
    let med_lab = crate::color::rgba_to_oklab(&med, &lut)[0];
    let med_a = med[3] as i32;
    let med_lab_cie = srgb_to_cielab(med[0], med[1], med[2]);
    let med_chroma_cie = (med_lab_cie.1 * med_lab_cie.1 + med_lab_cie.2 * med_lab_cie.2).sqrt();
    // An opaque saturated border (e.g. a solid coloured square glyph) is not a neutral/translucent plate.
    if med_chroma_cie > 18.0 && med_a >= 245 {
        return None;
    }
    // If the inner perimeter of `plate_bbox` already contains varied full-bleed artwork
    // across multiple sides (e.g. Maps roads, full-bleed scenes), keep it intact as full-bleed
    // instead of flood-filling into the map background.
    let mut edge_distinct = 0usize;
    for p in &valid_samples {
        let (pl, pa, pb) = srgb_to_cielab(p[0], p[1], p[2]);
        let de = ((pl - med_lab_cie.0).powi(2)
            + (pa - med_lab_cie.1).powi(2)
            + (pb - med_lab_cie.2).powi(2))
        .sqrt();
        if de > 24.0 {
            edge_distinct += 1;
        }
    }
    if edge_distinct * 100 >= valid_samples.len().max(1) * 60 {
        return None;
    }

    // Maps / Gboard guard: if >= 3 of the 4 plate sides carry neutral/low-chroma artwork
    // (e.g. Maps grey roads or Gboard dark keys reaching the perimeter, unlike Contacts which
    // only has its colour bar on 1 side or HoYoLAB which has vivid chromatic edges), stop at the
    // outer plate border and never flood-fill into the internal roads/keys.
    let side_has_neutral_art = |pts: &[(u32, u32)]| -> bool {
        let mut vis = 0usize;
        let mut art = 0usize;
        for &(x, y) in pts {
            let p = img.get_pixel(x, y).0;
            if p[3] <= 32 {
                continue;
            }
            vis += 1;
            let (pl, pa, pb) = srgb_to_cielab(p[0], p[1], p[2]);
            let pch = (pa * pa + pb * pb).sqrt();
            let de = ((pl - med_lab_cie.0).powi(2) + (pa - med_lab_cie.1).powi(2) + (pb - med_lab_cie.2).powi(2)).sqrt();
            let da = (p[3] as i32 - med_a).abs();
            if pch <= 24.0 && (de > 26.0 || da > 40) {
                art += 1;
            }
        }
        vis > 0 && art * 100 >= vis * 45
    };
    let top_pts: Vec<(u32, u32)> = ((px0 + inset_x)..(px1.saturating_sub(inset_x)))
        .map(|x| (x, (py0 + inset_y).min(py1 - 1)))
        .collect();
    let bot_pts: Vec<(u32, u32)> = ((px0 + inset_x)..(px1.saturating_sub(inset_x)))
        .map(|x| (x, py1.saturating_sub(1 + inset_y).max(py0)))
        .collect();
    let left_pts: Vec<(u32, u32)> = ((py0 + inset_y)..(py1.saturating_sub(inset_y)))
        .map(|y| ((px0 + inset_x).min(px1 - 1), y))
        .collect();
    let right_pts: Vec<(u32, u32)> = ((py0 + inset_y)..(py1.saturating_sub(inset_y)))
        .map(|y| (px1.saturating_sub(1 + inset_x).max(px0), y))
        .collect();
    let art_sides = [
        side_has_neutral_art(&top_pts),
        side_has_neutral_art(&bot_pts),
        side_has_neutral_art(&left_pts),
        side_has_neutral_art(&right_pts),
    ]
    .into_iter()
    .filter(|&b| b)
    .count();
    if art_sides >= 3 {
        let gbox = alpha_bbox(img, ALPHA_TRIM_THRESHOLD)?;
        let glyph = crop(img, gbox.0, gbox.1, gbox.2, gbox.3);
        let mut lock = measure_ratio_lock(plate_bbox, gbox);
        lock.is_full_bleed = true;
        return Some((glyph, gbox, lock));
    }

    let mut visited = vec![false; n];
    let mut is_bg = vec![false; n];
    let mut queue: Vec<usize> = Vec::with_capacity(n / 4);

    let matches_plate = |idx: usize| -> bool {
        let a = img.as_raw()[idx * 4 + 3] as i32;
        if a <= ALPHA_TRIM_THRESHOLD as i32 {
            return true;
        }
        let r = img.as_raw()[idx * 4];
        let g = img.as_raw()[idx * 4 + 1];
        let b = img.as_raw()[idx * 4 + 2];
        let (l_star, a_star, b_star) = srgb_to_cielab(r, g, b);
        let chroma_cie = (a_star * a_star + b_star * b_star).sqrt();
        // Translucent dark plate / corner shadow fringes (e.g. Contacts top-right blotch)
        if a <= 175 && l_star <= 38.0 && chroma_cie <= 24.0 {
            return true;
        }
        // BUG 1: Protect saturated and dark-tinted logo colours (e.g. Excel greens) from perimeter flood-fill.
        if chroma_cie > 18.0 || (med_chroma_cie < 8.0 && chroma_cie > 10.0) {
            return false;
        }
        let da = (a - med_a).abs();
        let max_da = if med_a < 220 {
            42
        } else if med_chroma_cie < 10.0 && chroma_cie < 10.0 {
            115
        } else {
            64
        };
        if da > max_da {
            return false;
        }
        let de_cie = ((l_star - med_lab_cie.0).powi(2)
            + (a_star - med_lab_cie.1).powi(2)
            + (b_star - med_lab_cie.2).powi(2))
        .sqrt();
        if de_cie <= 22.0 || (med_chroma_cie < 8.0 && chroma_cie < 10.0 && l_star <= 42.0 && de_cie <= 28.0) {
            return true;
        }
        // Smooth vertical luminance gradient on neutral dark plates (e.g. Notion, iPrismos)
        if med_chroma_cie < 8.0 && chroma_cie < 8.0 && med_lab_cie.0 < 52.0 && l_star <= 60.0 && de_cie <= 34.0 {
            return true;
        }
        // Translucent dark plate outer shadow fringes (low chroma, strictly dark).
        let max_c = r.max(g).max(b);
        med_a < 235
            && med_chroma_cie < 12.0
            && med_lab.l < 0.28
            && max_c <= 48
            && l_star <= 30.0
            && a <= 215
    };

    // 1. Outer-to-Inner Peel (Rim Removal 4 px) from outer transparent perimeter
    // to destroy the 2-4px specular/light rim of pre-plated packs (e.g. iPrismos Dark).
    let mut outer_bg = vec![false; n];
    let mut ext_q: Vec<usize> = Vec::with_capacity(n / 4);
    for y in 0..h {
        for x in 0..w {
            if x == 0 || y == 0 || x + 1 == w || y + 1 == h {
                let idx = y * w + x;
                if img.as_raw()[idx * 4 + 3] <= ALPHA_TRIM_THRESHOLD {
                    outer_bg[idx] = true;
                    ext_q.push(idx);
                }
            }
        }
    }
    let mut ext_head = 0;
    while ext_head < ext_q.len() {
        let p = ext_q[ext_head];
        ext_head += 1;
        let x = p % w;
        let y = p / w;
        let nbs = [
            (x > 0).then(|| p - 1),
            (x + 1 < w).then(|| p + 1),
            (y > 0).then(|| p - w),
            (y + 1 < h).then(|| p + w),
        ];
        for nb in nbs.into_iter().flatten() {
            if !outer_bg[nb] && img.as_raw()[nb * 4 + 3] <= ALPHA_TRIM_THRESHOLD {
                outer_bg[nb] = true;
                ext_q.push(nb);
            }
        }
    }
    let peel_px = ((pw.min(ph) as f32) * 0.028).round().clamp(4.0, 18.0) as i32;
    let mut peel_dist = vec![-1i32; n];
    let mut peel_q: Vec<usize> = Vec::with_capacity(n / 8);
    for (idx, &is_ext) in outer_bg.iter().enumerate() {
        if is_ext {
            peel_dist[idx] = 0;
            visited[idx] = true;
            is_bg[idx] = true;
            peel_q.push(idx);
        }
    }
    let mut peel_head = 0;
    while peel_head < peel_q.len() {
        let p = peel_q[peel_head];
        peel_head += 1;
        let d = peel_dist[p];
        if d >= peel_px {
            continue;
        }
        let x = p % w;
        let y = p / w;
        for dy in -1i32..=1 {
            for dx in -1i32..=1 {
                if dx == 0 && dy == 0 {
                    continue;
                }
                let nx = x as i32 + dx;
                let ny = y as i32 + dy;
                if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                    continue;
                }
                let nb = ny as usize * w + nx as usize;
                if peel_dist[nb] == -1 {
                    peel_dist[nb] = d + 1;
                    let (nl, na, nb_b) = srgb_to_cielab(
                        img.as_raw()[nb * 4],
                        img.as_raw()[nb * 4 + 1],
                        img.as_raw()[nb * 4 + 2],
                    );
                    let nb_chroma_cie = (na * na + nb_b * nb_b).sqrt();
                    let is_specular_rim = d + 1 <= 6 && nb_chroma_cie <= 12.0 && nl > med_lab_cie.0 + 10.0;
                    let is_glyph_art = nb_chroma_cie > 12.0 || (d + 1 > 4 && !is_specular_rim);
                    if !is_glyph_art && med_chroma_cie < 12.0 {
                        visited[nb] = true;
                        is_bg[nb] = true;
                        peel_q.push(nb);
                    }
                }
            }
        }
    }

    // Seed flood-fill strictly from components connected to the 4 outer image borders
    // (image perimeter and outer-border-connected peel rim). Never seed or punch
    // enclosed interior pockets inside the logo silhouette (e.g. Excel X, Camera lens).
    for idx in 0..n {
        if !visited[idx] {
            let x = idx % w;
            let y = idx / w;
            let near_peel = (x > 0 && peel_dist[idx - 1] == peel_px)
                || (x + 1 < w && peel_dist[idx + 1] == peel_px)
                || (y > 0 && peel_dist[idx - w] == peel_px)
                || (y + 1 < h && peel_dist[idx + w] == peel_px);
            if near_peel && matches_plate(idx) {
                visited[idx] = true;
                is_bg[idx] = true;
                queue.push(idx);
            }
        }
    }
    for y in 0..h {
        for x in 0..w {
            let on_border = x == 0 || y == 0 || x + 1 == w || y + 1 == h;
            if on_border {
                let idx = y * w + x;
                if !visited[idx] && matches_plate(idx) {
                    visited[idx] = true;
                    is_bg[idx] = true;
                    queue.push(idx);
                }
            }
        }
    }

    let raw_in = img.as_raw();
    let mut head = 0;
    while head < queue.len() {
        let p = queue[head];
        head += 1;
        let x = p % w;
        let y = p / w;
        let p_a = raw_in[p * 4 + 3];
        let nbs = [
            (x > 0).then(|| p - 1),
            (x + 1 < w).then(|| p + 1),
            (y > 0).then(|| p - w),
            (y + 1 < h).then(|| p + w),
        ];
        for nb in nbs.into_iter().flatten() {
            if !visited[nb] && matches_plate(nb) {
                // Block crossing sharp high-gradient edges when expanding from plate pixels
                // (never block stepping off the outer specular peel rim into the plate itself).
                if peel_dist[p] < 0 && p_a > ALPHA_TRIM_THRESHOLD && raw_in[nb * 4 + 3] > ALPHA_TRIM_THRESHOLD {
                    let dr = (raw_in[nb * 4] as i16 - raw_in[p * 4] as i16).abs();
                    let dg = (raw_in[nb * 4 + 1] as i16 - raw_in[p * 4 + 1] as i16).abs();
                    let db = (raw_in[nb * 4 + 2] as i16 - raw_in[p * 4 + 2] as i16).abs();
                    if dr.max(dg).max(db) > 36 {
                        continue;
                    }
                }
                visited[nb] = true;
                is_bg[nb] = true;
                queue.push(nb);
            }
        }
    }

    // Interior closed-pocket plate removal (e.g. Roblox center hole, Seal body, ChatGPT loops,
    // CapCut ribbons, Notion enclosed pockets) when the source plate is translucent (med_a < 235).
    // Strictly requires matching both plate colour (dE <= 18) and translucent alpha (|a - med_a| <= 42)
    // so opaque artwork (Excel white X, Camera opaque dark lens a=255) is NEVER touched.
    if med_a < 235 {
        let mut p_vis = vec![false; n];
        let mut p_comp = Vec::with_capacity(512);
        let mut p_q = Vec::with_capacity(512);
        for start in 0..n {
            if is_bg[start] || p_vis[start] {
                continue;
            }
            let sa = raw_in[start * 4 + 3] as i32;
            if (sa - med_a).abs() > 42 || !matches_plate(start) {
                continue;
            }
            p_comp.clear();
            p_q.clear();
            p_vis[start] = true;
            p_q.push(start);
            let mut ph = 0;
            let mut de_sum = 0.0f32;
            while ph < p_q.len() {
                let p = p_q[ph];
                ph += 1;
                p_comp.push(p);
                let (ls, as_, bs_) = srgb_to_cielab(raw_in[p * 4], raw_in[p * 4 + 1], raw_in[p * 4 + 2]);
                let de = ((ls - med_lab_cie.0).powi(2) + (as_ - med_lab_cie.1).powi(2) + (bs_ - med_lab_cie.2).powi(2)).sqrt();
                de_sum += de;
                let x = p % w;
                let y = p / w;
                let nbs = [
                    (x > 0).then(|| p - 1),
                    (x + 1 < w).then(|| p + 1),
                    (y > 0).then(|| p - w),
                    (y + 1 < h).then(|| p + w),
                ];
                for nb in nbs.into_iter().flatten() {
                    if !is_bg[nb] && !p_vis[nb] {
                        let na = raw_in[nb * 4 + 3] as i32;
                        if (na - med_a).abs() <= 42 && matches_plate(nb) {
                            p_vis[nb] = true;
                            p_q.push(nb);
                        }
                    }
                }
            }
            let mean_de = de_sum / p_comp.len().max(1) as f32;
            if p_comp.len() >= 12 && mean_de <= 26.0 {
                for &idx in &p_comp {
                    is_bg[idx] = true;
                }
            }
        }
    }

    // Peel up to 14px of dark semi-transparent drop-shadow fringes hugging removed
    // plates (e.g. Contacts tab shadow between central glyph and right colour bar)
    // without ever touching opaque artwork or vivid colours.
    if med_lab.l < 0.45 {
        for _ in 0..14 {
            let mut to_mark = Vec::new();
            for idx in 0..n {
                if is_bg[idx] {
                    continue;
                }
                let r = img.as_raw()[idx * 4];
                let g = img.as_raw()[idx * 4 + 1];
                let b = img.as_raw()[idx * 4 + 2];
                let a = img.as_raw()[idx * 4 + 3];
                if a > 220 {
                    continue;
                }
                let (l_star, a_star, b_star) = srgb_to_cielab(r, g, b);
                let chroma_cie = (a_star * a_star + b_star * b_star).sqrt();
                let is_dark_shadow = chroma_cie <= 28.0 && l_star <= 38.0;
                if !is_dark_shadow {
                    continue;
                }
                let x = idx % w;
                let y = idx / w;
                let adj_bg = (x > 0 && is_bg[idx - 1])
                    || (x + 1 < w && is_bg[idx + 1])
                    || (y > 0 && is_bg[idx - w])
                    || (y + 1 < h && is_bg[idx + w]);
                if adj_bg {
                    to_mark.push(idx);
                }
            }
            if to_mark.is_empty() {
                break;
            }
            for idx in to_mark {
                is_bg[idx] = true;
            }
        }
    }

    let mut isolated = img.clone();
    {
        let orig_raw = img.as_raw();
        let raw = isolated.as_flat_samples_mut().samples;
        for (idx, &bg) in is_bg.iter().enumerate() {
            if bg {
                raw[idx * 4] = 0;
                raw[idx * 4 + 1] = 0;
                raw[idx * 4 + 2] = 0;
                raw[idx * 4 + 3] = 0;
            }
        }
        // Linear projection alpha unmixing within 2px of any removed plate boundary
        // (outer edges and interior holes) so both monochrome and vivid color icons
        // (Roblox, Copilot, Settings) lose every dark anti-aliasing fringe cleanly.
        let mut boundary_dist = vec![u8::MAX; n];
        let mut bq = Vec::with_capacity(n / 8);
        for (idx, &bg) in is_bg.iter().enumerate() {
            if bg {
                boundary_dist[idx] = 0;
                bq.push(idx);
            }
        }
        let mut bh = 0;
        while bh < bq.len() {
            let p = bq[bh];
            bh += 1;
            let d = boundary_dist[p];
            if d >= 2 {
                continue;
            }
            let x = p % w;
            let y = p / w;
            for dy in -1i32..=1 {
                for dx in -1i32..=1 {
                    if dx == 0 && dy == 0 {
                        continue;
                    }
                    let nx = x as i32 + dx;
                    let ny = y as i32 + dy;
                    if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                        continue;
                    }
                    let nb = ny as usize * w + nx as usize;
                    if boundary_dist[nb] > d + 1 {
                        boundary_dist[nb] = d + 1;
                        bq.push(nb);
                    }
                }
            }
        }
        let med_rgb = [med[0] as f32, med[1] as f32, med[2] as f32];
        for idx in 0..n {
            if is_bg[idx] || boundary_dist[idx] > 2 {
                continue;
            }
            let oa = orig_raw[idx * 4 + 3];
            if oa == 0 {
                continue;
            }
            let x = idx % w;
            let y = idx / w;
            let px_lab = labs[idx];
            let px_chroma = (px_lab.a * px_lab.a + px_lab.b * px_lab.b).sqrt();
            // For boundary_dist == 2, only soften neutral dark outlines (Gboard key edges), never chromatic teeth (Settings)
            if boundary_dist[idx] == 2 {
                if px_chroma < 0.025
                    && orig_raw[idx * 4] <= 60
                    && orig_raw[idx * 4 + 1] <= 60
                    && orig_raw[idx * 4 + 2] <= 60
                {
                    let mut light_nb: Option<[f32; 3]> = None;
                    for dy in -1i32..=1 {
                        for dx in -1i32..=1 {
                            let nx = x as i32 + dx;
                            let ny = y as i32 + dy;
                            if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                                continue;
                            }
                            let nb = ny as usize * w + nx as usize;
                            if !is_bg[nb] && boundary_dist[nb] > 2 && labs[nb].l > 0.36 && orig_raw[nb * 4 + 3] >= 200 {
                                light_nb = Some([
                                    orig_raw[nb * 4] as f32,
                                    orig_raw[nb * 4 + 1] as f32,
                                    orig_raw[nb * 4 + 2] as f32,
                                ]);
                                break;
                            }
                        }
                        if light_nb.is_some() {
                            break;
                        }
                    }
                    if let Some(fg) = light_nb {
                        raw[idx * 4] = fg[0].round().clamp(0.0, 255.0) as u8;
                        raw[idx * 4 + 1] = fg[1].round().clamp(0.0, 255.0) as u8;
                        raw[idx * 4 + 2] = fg[2].round().clamp(0.0, 255.0) as u8;
                        raw[idx * 4 + 3] = ((oa as f32) * 0.55).round().clamp(0.0, 255.0) as u8;
                    }
                }
                continue;
            }
            // Find the nearest immediate interior pixel (3x3 only) with greater boundary depth
            let mut best_fg = [orig_raw[idx * 4] as f32, orig_raw[idx * 4 + 1] as f32, orig_raw[idx * 4 + 2] as f32];
            let mut best_score = 0.0f32;
            let mut best_l = 0.0f32;
            for dy in -1i32..=1 {
                for dx in -1i32..=1 {
                    let nx = x as i32 + dx;
                    let ny = y as i32 + dy;
                    if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                        continue;
                    }
                    let nb = ny as usize * w + nx as usize;
                    if is_bg[nb] || boundary_dist[nb] <= boundary_dist[idx] || orig_raw[nb * 4 + 3] < 200 {
                        continue;
                    }
                    let dr = orig_raw[nb * 4] as f32 - med_rgb[0];
                    let dg = orig_raw[nb * 4 + 1] as f32 - med_rgb[1];
                    let db = orig_raw[nb * 4 + 2] as f32 - med_rgb[2];
                    let dist2 = dr * dr + dg * dg + db * db;
                    if dist2 > best_score {
                        best_score = dist2;
                        best_l = labs[nb].l;
                        best_fg = [
                            orig_raw[nb * 4] as f32,
                            orig_raw[nb * 4 + 1] as f32,
                            orig_raw[nb * 4 + 2] as f32,
                        ];
                    }
                }
            }
            if best_score <= 144.0 {
                continue;
            }
            let vx = best_fg[0] - med_rgb[0];
            let vy = best_fg[1] - med_rgb[1];
            let vz = best_fg[2] - med_rgb[2];
            let v2 = vx * vx + vy * vy + vz * vz;
            let oa = orig_raw[idx * 4 + 3];
            let (_, pa, pb) = srgb_to_cielab(orig_raw[idx * 4], orig_raw[idx * 4 + 1], orig_raw[idx * 4 + 2]);
            let p_chroma = (pa * pa + pb * pb).sqrt();
            if oa >= 180 && p_chroma > 16.0 {
                continue;
            }
            if v2 > 144.0 {
                let px = orig_raw[idx * 4] as f32 - med_rgb[0];
                let py = orig_raw[idx * 4 + 1] as f32 - med_rgb[1];
                let pz = orig_raw[idx * 4 + 2] as f32 - med_rgb[2];
                let t = (px * vx + py * vy + pz * vz) / v2;
                let tc = t.clamp(0.0, 1.0);
                let perp2 = (px - tc * vx).powi(2) + (py - tc * vy).powi(2) + (pz - tc * vz).powi(2);
                if perp2 < 42.0 * 42.0 && t < 0.98 {
                    if tc <= 0.06 || (boundary_dist[idx] == 1 && oa < 85) {
                        raw[idx * 4] = 0;
                        raw[idx * 4 + 1] = 0;
                        raw[idx * 4 + 2] = 0;
                        raw[idx * 4 + 3] = 0;
                    } else {
                        let edge_trim = if boundary_dist[idx] == 1 && oa < 235 { 0.55 } else { 1.0 };
                        let new_a = (oa as f32 * tc * edge_trim).round().clamp(0.0, 255.0) as u8;
                        if new_a == 0 {
                            raw[idx * 4] = 0;
                            raw[idx * 4 + 1] = 0;
                            raw[idx * 4 + 2] = 0;
                            raw[idx * 4 + 3] = 0;
                        } else {
                            raw[idx * 4] = best_fg[0].round().clamp(0.0, 255.0) as u8;
                            raw[idx * 4 + 1] = best_fg[1].round().clamp(0.0, 255.0) as u8;
                            raw[idx * 4 + 2] = best_fg[2].round().clamp(0.0, 255.0) as u8;
                            raw[idx * 4 + 3] = new_a;
                        }
                    }
                } else if t <= 0.08 && best_l > 0.36 && orig_raw[idx * 4] <= 60 && orig_raw[idx * 4 + 1] <= 60 && orig_raw[idx * 4 + 2] <= 60 {
                    // Dark outline/shadow pixel hugging a removed translucent plate (e.g. Gboard keys)
                    raw[idx * 4] = best_fg[0].round().clamp(0.0, 255.0) as u8;
                    raw[idx * 4 + 1] = best_fg[1].round().clamp(0.0, 255.0) as u8;
                    raw[idx * 4 + 2] = best_fg[2].round().clamp(0.0, 255.0) as u8;
                    raw[idx * 4 + 3] = ((oa as f32) * 0.22).round().clamp(0.0, 255.0) as u8;
                }
            }
        }
    }

    remove_noise_islands(&mut isolated, 16);
    // Strip 1px dark/brown protruding specks (e.g. Contacts edge dot) without touching coloured artwork
    {
        let snap = isolated.clone();
        let (iw, ih) = (snap.width() as i32, snap.height() as i32);
        for y in 0..ih {
            for x in 0..iw {
                let p = snap.get_pixel(x as u32, y as u32).0;
                if p[3] == 0 {
                    continue;
                }
                let max_c = p[0].max(p[1]).max(p[2]);
                let min_c = p[0].min(p[1]).min(p[2]);
                let sum_c = p[0] as u16 + p[1] as u16 + p[2] as u16;
                if max_c - min_c > 24 || sum_c > 260 {
                    continue;
                }
                let mut clear_nbs = 0u8;
                for dy in -1..=1 {
                    for dx in -1..=1 {
                        if dx == 0 && dy == 0 {
                            continue;
                        }
                        let (nx, ny) = (x + dx, y + dy);
                        if nx < 0 || ny < 0 || nx >= iw || ny >= ih || snap.get_pixel(nx as u32, ny as u32)[3] <= 55 {
                            clear_nbs += 1;
                        }
                    }
                }
                if clear_nbs >= 6 {
                    isolated.put_pixel(x as u32, y as u32, image::Rgba([0, 0, 0, 0]));
                }
            }
        }
    }
    let gbox = alpha_bbox(&isolated, ALPHA_TRIM_THRESHOLD)?;
    let glyph = crop(&isolated, gbox.0, gbox.1, gbox.2, gbox.3);
    let mut lock = measure_ratio_lock(plate_bbox, gbox);
    // If an asymmetric icon has an edge tab hugging the right plate edge (e.g. Contacts),
    // anchor its right edge flush to `plate_bbox.2` so no thin white gap appears on Light plates.
    let pw_f = (plate_bbox.2.saturating_sub(plate_bbox.0)).max(1) as f32;
    if plate_bbox.2.saturating_sub(gbox.2) <= 6 && gbox.0.saturating_sub(plate_bbox.0) > 12 {
        let gap = plate_bbox.2.saturating_sub(gbox.2) as f32;
        lock.offset_x = (lock.offset_x + gap / pw_f).clamp(-0.45, 0.45);
    }
    Some((glyph, gbox, lock))
}

/// Renders a `Ratio-Locked` or `Full-Bleed 100%` icon directly onto the N-Studio
/// Lucent/Nothing plate, bypassing destructive legacy re-scaling or pass-throughs.
pub fn render_lucent_ratio_locked(
    src: &RgbaImage,
    glyph: &RgbaImage,
    lock: &OriginalRatioLock,
    size: u32,
    lp: &crate::lucent::LucentParams,
    pl: &Placement,
) -> (RgbaImage, Vec<String>) {
    let mut notes = Vec::new();
    let plate = crate::lucent::plate_mask(src, glyph, size, lp.shape, &mut notes);
    let dark_plate = crate::lucent::dark_plate_of(lp);
    let n = size as usize;

    let mut plate_box = (size, size, 0u32, 0u32);
    for y in 0..size {
        for x in 0..size {
            if plate[(y * size + x) as usize] > 0.5 {
                plate_box.0 = plate_box.0.min(x);
                plate_box.1 = plate_box.1.min(y);
                plate_box.2 = plate_box.2.max(x + 1);
                plate_box.3 = plate_box.3.max(y + 1);
            }
        }
    }
    if plate_box.2 <= plate_box.0 || plate_box.3 <= plate_box.1 {
        plate_box = (0, 0, size, size);
    }

    let mut art_source = glyph.clone();

    if lp.monochrome && art_source.width() > 0 && art_source.height() > 0 {
        let ink = crate::core_v2::oled_anti_burn_in(lp.ink);
        art_source = crate::core_v2::render_monochrome_v2(
            &art_source,
            ink,
            dark_plate,
            crate::core_v2::MonoProfile::Auto,
        );
    } else if lp.nothing_tone && !lock.is_full_bleed {
        art_source = crate::nothing_tone::tone(&art_source, dark_plate);
    } else if !dark_plate && !lp.nothing_tone && lp.backdrop[3] > 0 && lp.backdrop[3] < 245 {
        // Only apply a gentle vibrance/luminance lift on genuinely multicolour icons (e.g. Gallery,
        // >= 4 hue buckets with C* > 30), keeping 1-2 colour icons like Google Translate 100% intact.
        let mut hue_buckets = 0u16;
        for px in art_source.pixels() {
            if px[3] >= 120 {
                let (l_s, a_s, b_s) = srgb_to_cielab(px[0], px[1], px[2]);
                let ch = (a_s * a_s + b_s * b_s).sqrt();
                if ch > 30.0 && l_s > 15.0 {
                    let angle = b_s.atan2(a_s).to_degrees().rem_euclid(360.0);
                    let bucket = (angle / 45.0).floor() as u16;
                    hue_buckets |= 1 << (bucket & 7);
                }
            }
        }
        if hue_buckets.count_ones() >= 4 {
            crate::core_v2::boost_colored_vibrance(&mut art_source, 0.08);
            for px in art_source.pixels_mut() {
                if px[3] == 0 {
                    continue;
                }
                let (l_s, a_s, b_s) = srgb_to_cielab(px[0], px[1], px[2]);
                let ch = (a_s * a_s + b_s * b_s).sqrt();
                if ch > 30.0 && l_s < 84.0 {
                    let target_l = (l_s + 6.0).min(84.0);
                    let [r, g, b] = cielab_to_srgb(target_l, a_s, b_s);
                    px[0] = r;
                    px[1] = g;
                    px[2] = b;
                }
            }
        }
    }

    let pw = (plate_box.2 - plate_box.0).max(1) as f32;
    let ph = (plate_box.3 - plate_box.1).max(1) as f32;
    let mul = pl.scale_mul.clamp(0.1, 4.0);

    // Detect whether a full-bleed artwork is a vivid mascot (e.g. HoYoLAB) rather than a map/keyboard.
    let is_vivid_mascot_full_bleed = if lock.is_full_bleed {
        let mut dark_neutral = 0usize;
        let mut vivid_chrom = 0usize;
        let mut total_vis = 0usize;
        for px in art_source.pixels() {
            if px[3] >= 120 {
                total_vis += 1;
                let (l_s, a_s, b_s) = srgb_to_cielab(px[0], px[1], px[2]);
                let ch = (a_s * a_s + b_s * b_s).sqrt();
                if ch >= 24.0 {
                    vivid_chrom += 1;
                } else if ch < 14.0 && l_s < 46.0 {
                    dark_neutral += 1;
                }
            }
        }
        total_vis > 0 && vivid_chrom * 100 >= total_vis * 20 && dark_neutral * 100 < total_vis * 25
    } else {
        false
    };

    let (trimmed, target_w, target_h, cx, cy) = if lock.is_full_bleed && is_vivid_mascot_full_bleed {
        // HoYoLAB / vivid full-bleed mascot: keep 1.0x full-bleed silhouette anchored to bottom & sides.
        let (sw, sh) = (art_source.width().max(1) as f32, art_source.height().max(1) as f32);
        let k = (pw / sw).max(ph / sh) * mul;
        (
            art_source,
            (sw * k).round().max(1.0) as u32,
            (sh * k).round().max(1.0) as u32,
            (plate_box.0 + plate_box.2) as f32 * 0.5 + pl.offset_x * size as f32,
            (plate_box.1 + plate_box.3) as f32 * 0.5 + pl.offset_y * size as f32,
        )
    } else if lock.is_full_bleed {
        // Maps / Gboard: crop 3% inner inset (~6px on 192px) to physically remove
        // original pack rimlight / rounded bezel without clipping edge letters like Gboard's "P".
        let (sw, sh) = (art_source.width().max(1), art_source.height().max(1));
        let inset_x = ((sw as f32 * 0.03).round() as u32).min(sw / 10);
        let inset_y = ((sh as f32 * 0.03).round() as u32).min(sh / 10);
        let cw = sw.saturating_sub(inset_x * 2).max(1);
        let ch = sh.saturating_sub(inset_y * 2).max(1);
        let inner = crop(&art_source, inset_x, inset_y, cw, ch);
        let (iw, ih) = (inner.width().max(1) as f32, inner.height().max(1) as f32);
        let k = (pw / iw).max(ph / ih) * mul;
        (
            inner,
            (iw * k).round().max(1.0) as u32,
            (ih * k).round().max(1.0) as u32,
            (plate_box.0 + plate_box.2) as f32 * 0.5 + pl.offset_x * size as f32,
            (plate_box.1 + plate_box.3) as f32 * 0.5 + pl.offset_y * size as f32,
        )
    } else {
        // Layer 1 (transparent glyph) placed 1:1 at exact original ratio & offset over Layer 0
        let gbox = alpha_bbox(&art_source, ALPHA_TRIM_THRESHOLD)
            .unwrap_or((0, 0, art_source.width(), art_source.height()));
        let trimmed = crop(&art_source, gbox.0, gbox.1, gbox.2, gbox.3);
        let (gw, gh) = (trimmed.width().max(1) as f32, trimmed.height().max(1) as f32);
        let tw_target = pw * lock.ratio_x * mul;
        let th_target = ph * lock.ratio_y * mul;
        let k = (tw_target / gw).min(th_target / gh);
        (
            trimmed,
            (gw * k).round().max(1.0) as u32,
            (gh * k).round().max(1.0) as u32,
            (plate_box.0 + plate_box.2) as f32 * 0.5 + lock.offset_x * pw + pl.offset_x * size as f32,
            (plate_box.1 + plate_box.3) as f32 * 0.5 + lock.offset_y * ph + pl.offset_y * size as f32,
        )
    };

    let mut scaled = resize_premultiplied(&trimmed, target_w, target_h);
    // Maps Dark mode: despeckle isolated dark compression noise pixels (L* < 18, C* < 8)
    // near the translucent circle so they blend cleanly onto #141416 without spots.
    if dark_plate && lock.is_full_bleed && !lp.monochrome {
        let mut dark_neutral = 0usize;
        let mut vivid_chrom = 0usize;
        let mut total_vis = 0usize;
        for px in scaled.pixels() {
            if px[3] >= 120 {
                total_vis += 1;
                let (l_s, a_s, b_s) = srgb_to_cielab(px[0], px[1], px[2]);
                let ch = (a_s * a_s + b_s * b_s).sqrt();
                if ch >= 24.0 {
                    vivid_chrom += 1;
                } else if ch < 14.0 && l_s < 46.0 {
                    dark_neutral += 1;
                }
            }
        }
        if total_vis > 0 && dark_neutral * 100 >= total_vis * 25 && vivid_chrom * 100 >= total_vis * 5 {
            let snap = scaled.clone();
            let (mw, mh) = (snap.width() as i32, snap.height() as i32);
            for y in 0..mh {
                for x in 0..mw {
                    let p = snap.get_pixel(x as u32, y as u32).0;
                    if p[3] == 0 {
                        continue;
                    }
                    let (l_s, a_s, b_s) = srgb_to_cielab(p[0], p[1], p[2]);
                    let ch = (a_s * a_s + b_s * b_s).sqrt();
                    if l_s < 18.0 && ch < 8.0 {
                        let mut road_nbs = 0u8;
                        for dy in -1i32..=1 {
                            for dx in -1i32..=1 {
                                if dx == 0 && dy == 0 {
                                    continue;
                                }
                                let (nx, ny) = (x + dx, y + dy);
                                if nx >= 0 && ny >= 0 && nx < mw && ny < mh {
                                    let np = snap.get_pixel(nx as u32, ny as u32).0;
                                    if np[3] >= 120 {
                                        let (nl, _, _) = srgb_to_cielab(np[0], np[1], np[2]);
                                        if nl >= 22.0 {
                                            road_nbs += 1;
                                        }
                                    }
                                }
                            }
                        }
                        if road_nbs <= 4 {
                            scaled.put_pixel(x as u32, y as u32, image::Rgba([0, 0, 0, 0]));
                        }
                    }
                }
            }
        }
    }
    // BUG 2: Light mode Dark-Glyph engine (CIELAB):
    // For full-bleed dark neutral maps (e.g. Maps, where dark roads/ground sit on a dark plate),
    // gently lift dark neutral background into a clean light-map palette while keeping blue pins intact,
    // and keep translucent shadow rings transparent so they blend into #F6F6F8 without white blotches.
    if !dark_plate && !lp.monochrome {
        if lock.is_full_bleed {
            let mut dark_neutral = 0usize;
            let mut vivid_chrom = 0usize;
            let mut total_vis = 0usize;
            for px in scaled.pixels() {
                if px[3] >= 120 {
                    total_vis += 1;
                    let (l_s, a_s, b_s) = srgb_to_cielab(px[0], px[1], px[2]);
                    let ch = (a_s * a_s + b_s * b_s).sqrt();
                    if ch >= 24.0 {
                        vivid_chrom += 1;
                    } else if ch < 14.0 && l_s < 46.0 {
                        dark_neutral += 1;
                    }
                }
            }
            if total_vis > 0 && dark_neutral * 100 >= total_vis * 25 && vivid_chrom * 100 >= total_vis * 5 {
                // Maps Light mode: BFS from borders over non-blue pixels so everything enclosed
                // inside the blue pin (including the entire white arrow) is copied 1:1 untouched.
                // External neutral pixels (C* < 15) get a clean linear luminance inversion:
                // dark ground -> #E4E4E7 (L* 91), roads -> #71717A (L* 48).
                let (mw, mh) = (scaled.width() as usize, scaled.height() as usize);
                let orig_maps = scaled.clone();
                let is_blue = |p: [u8; 4]| p[3] > 20 && p[2] > p[0].saturating_add(18);
                let mut exterior = vec![false; mw * mh];
                let mut q = Vec::with_capacity(mw * mh / 2);
                for y in 0..mh {
                    for x in 0..mw {
                        if x == 0 || y == 0 || x + 1 == mw || y + 1 == mh {
                            let idx = y * mw + x;
                            if !is_blue(orig_maps.get_pixel(x as u32, y as u32).0) {
                                exterior[idx] = true;
                                q.push(idx);
                            }
                        }
                    }
                }
                let mut head = 0;
                while head < q.len() {
                    let p = q[head];
                    head += 1;
                    let x = p % mw;
                    let y = p / mw;
                    let nbs = [
                        (x > 0).then(|| p - 1),
                        (x + 1 < mw).then(|| p + 1),
                        (y > 0).then(|| p - mw),
                        (y + 1 < mh).then(|| p + mw),
                    ];
                    for nb in nbs.into_iter().flatten() {
                        if !exterior[nb] && !is_blue(orig_maps.get_pixel((nb % mw) as u32, (nb / mw) as u32).0) {
                            exterior[nb] = true;
                            q.push(nb);
                        }
                    }
                }
                for y in 0..mh {
                    for x in 0..mw {
                        let idx = y * mw + x;
                        let px = scaled.get_pixel_mut(x as u32, y as u32);
                        if px[3] == 0 {
                            continue;
                        }
                        if !exterior[idx] || is_blue(px.0) {
                            // Inside the blue pin silhouette (including the white arrow): 1:1 from original
                            *px = *orig_maps.get_pixel(x as u32, y as u32);
                            continue;
                        }
                        let (l_s, a_s, b_s) = srgb_to_cielab(px[0], px[1], px[2]);
                        let ch = (a_s * a_s + b_s * b_s).sqrt();
                        if ch < 15.0 {
                            let t = ((l_s - 20.0) / 25.0).clamp(0.0, 1.0);
                            let target_l = 91.0 - t * 43.0; // #E4E4E7 (91) -> #71717A (48)
                            let [lr, lg, lb] = cielab_to_srgb(target_l, 0.0, 0.0);
                            px[0] = lr;
                            px[1] = lg;
                            px[2] = lb;
                            px[3] = px[3].max(242);
                        }
                    }
                }
                render_maps_light_isolated(&orig_maps, &mut scaled);
            } else if vivid_chrom * 100 >= total_vis * 20 {
                // Vivid chromatic full-bleed mascot (e.g. HoYoLAB): keep face/colours intact.
            } else {
                // Gboard Light mode: clean #F6F6F8 plate behind keys, uniform #E4E4E7 keycaps,
                // crisp #18181B letters, zero dirty border halos.
                for px in scaled.pixels_mut() {
                    if px[3] == 0 {
                        continue;
                    }
                    let (l_s, a_s, b_s) = srgb_to_cielab(px[0], px[1], px[2]);
                    let ch = (a_s * a_s + b_s * b_s).sqrt();
                    let rgb_spread = px[0].max(px[1]).max(px[2]) - px[0].min(px[1]).min(px[2]);
                    if ch <= 22.0 && rgb_spread <= 28 {
                        if l_s <= 28.0 {
                            px[0] = 0;
                            px[1] = 0;
                            px[2] = 0;
                            px[3] = 0;
                        } else if l_s >= 76.0 {
                            px[0] = 24;
                            px[1] = 24;
                            px[2] = 27;
                            px[3] = 255;
                        } else {
                            px[0] = 228;
                            px[1] = 228;
                            px[2] = 231;
                            px[3] = 255;
                        }
                    }
                }
            }
        } else {
            remap_light_glyph_cielab(&mut scaled);
            defringe_light_perimeter(&mut scaled);
        }
    }
    let ox = (cx - target_w as f32 * 0.5).round() as i64;
    let oy = (cy - target_h as f32 * 0.5).round() as i64;

    let bd = if !dark_plate && lp.backdrop[0] >= 240 && lp.backdrop[1] >= 240 && lp.backdrop[2] >= 240 {
        [0xF6, 0xF6, 0xF8, 0xCC]
    } else {
        lp.backdrop
    };
    let rim = lp.rim.clamp(0.0, 1.0);
    let mut out = RgbaImage::new(size, size);
    for y in 0..size {
        for x in 0..size {
            let i = (y * size + x) as usize;
            let m = plate[i];
            if m <= 0.0 {
                continue;
            }
            let pa = bd[3] as f32 / 255.0 * m;
            let mut r = bd[0] as f32 / 255.0 * pa;
            let mut g = bd[1] as f32 / 255.0 * pa;
            let mut b = bd[2] as f32 / 255.0 * pa;
            // Frosted 3% micro-grain on translucent Lucent plates
            if bd[3] < 245 && pa > 0.02 {
                let h = (x.wrapping_mul(374761393) ^ y.wrapping_mul(668265263))
                    .wrapping_mul(1274126177);
                let grain = (((h >> 24) as f32 / 255.0) - 0.5) * 0.030 * pa;
                r = (r + grain).clamp(0.0, pa);
                g = (g + grain).clamp(0.0, pa);
                b = (b + grain).clamp(0.0, pa);
            }
            let mut a = pa;
            let gx = x as i64 - ox;
            let gy = y as i64 - oy;
            if gx >= 0 && gy >= 0 && (gx as u32) < target_w && (gy as u32) < target_h {
                let q = scaled.get_pixel(gx as u32, gy as u32);
                let qa = q[3] as f32 / 255.0 * m;
                r = q[0] as f32 / 255.0 * qa + r * (1.0 - qa);
                g = q[1] as f32 / 255.0 * qa + g * (1.0 - qa);
                b = q[2] as f32 / 255.0 * qa + b * (1.0 - qa);
                a = qa + a * (1.0 - qa);
            }
            // Light mode: 1px specular light border around Lucent Frosted plate
            if !dark_plate {
                let on_plate_edge = x == 0
                    || y == 0
                    || x + 1 == size
                    || y + 1 == size
                    || plate[((y * size) + x - 1) as usize] <= 0.5
                    || plate[((y * size) + x + 1) as usize] <= 0.5
                    || plate[(((y - 1) * size) + x) as usize] <= 0.5
                    || plate[(((y + 1) * size) + x) as usize] <= 0.5;
                if on_plate_edge {
                    let tl = 0.5 * (1.0 - x as f32 / n as f32) + 0.5 * (1.0 - y as f32 / n as f32);
                    let spec = (0.35 + 0.45 * tl) * m;
                    r = spec + r * (1.0 - spec);
                    g = spec + g * (1.0 - spec);
                    b = spec + b * (1.0 - spec);
                    a = spec.max(a);
                }
            }
            if rim > 0.0 {
                let edge_dist = (x as i32 - plate_box.0 as i32)
                    .min(plate_box.2 as i32 - 1 - x as i32)
                    .min(y as i32 - plate_box.1 as i32)
                    .min(plate_box.3 as i32 - 1 - y as i32);
                if edge_dist <= 2 {
                    let tl = 0.5 * (1.0 - x as f32 / n as f32) + 0.5 * (1.0 - y as f32 / n as f32);
                    let ra = ((0.22 + 0.35 * tl) * rim * m).clamp(0.0, 1.0);
                    r = ra + r * (1.0 - ra);
                    g = ra + g * (1.0 - ra);
                    b = ra + b * (1.0 - ra);
                    a = ra + a * (1.0 - ra);
                }
            }
            // Un-premultiply straight RGBA before writing PNG/RgbaImage so translucent
            // plates (e.g. #F4F4F6 at 68%) are never double-premultiplied by the UI.
            let enc = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
            if a > 1e-4 {
                out.put_pixel(
                    x,
                    y,
                    image::Rgba([enc(r / a), enc(g / a), enc(b / a), enc(a)]),
                );
            } else {
                out.put_pixel(x, y, image::Rgba([0, 0, 0, 0]));
            }
        }
    }
    notes.push(if lock.is_full_bleed {
        "full_bleed:clip_to_plate".into()
    } else {
        "ratio_lock:1_to_1".into()
    });
    (out, notes)
}

pub fn cielab_to_srgb(l_star: f32, a_star: f32, b_star: f32) -> [u8; 3] {
    let fy = (l_star + 16.0) / 116.0;
    let fx = a_star / 500.0 + fy;
    let fz = fy - b_star / 200.0;
    let inv = |t: f32| -> f32 {
        if t.powi(3) > 0.008856 {
            t.powi(3)
        } else {
            (t - 16.0 / 116.0) / 7.787
        }
    };
    let x = inv(fx) * 0.95047;
    let y = inv(fy) * 1.00000;
    let z = inv(fz) * 1.08883;
    let rl = x * 3.2404542 - y * 1.5371385 - z * 0.4985314;
    let gl = -x * 0.9692660 + y * 1.8760108 + z * 0.0415560;
    let bl = x * 0.0556434 - y * 0.2040259 + z * 1.0572252;
    let gamma = |c: f32| -> u8 {
        let c = c.clamp(0.0, 1.0);
        let s = if c <= 0.0031308 {
            12.92 * c
        } else {
            1.055 * c.powf(1.0 / 2.4) - 0.055
        };
        (s * 255.0).round().clamp(0.0, 255.0) as u8
    };
    [gamma(rl), gamma(gl), gamma(bl)]
}

/// Linear luminance tonal curve for Light mode neutral/metallic glyphs (CapCut, Grok, GitHub):
/// preserves metallic/silver dynamic range between lights (88) and shadows (20).
pub fn apply_multiply_tint_light(glyph: &mut RgbaImage, _ink: [u8; 3]) {
    for pixel in glyph.pixels_mut() {
        if pixel[3] > 0 {
            let rgb_spread = pixel[0].max(pixel[1]).max(pixel[2]) - pixel[0].min(pixel[1]).min(pixel[2]);
            if rgb_spread > 28 {
                continue;
            }
            let lum = (0.299 * pixel[0] as f32 + 0.587 * pixel[1] as f32 + 0.114 * pixel[2] as f32) / 255.0;
            let out_val = (20.0 + lum * 68.0).clamp(18.0, 95.0) as u8;
            pixel[0] = out_val;
            pixel[1] = out_val;
            pixel[2] = out_val.saturating_add(2);
        }
    }
}

/// Restores the blue location pin and its translucent glass aura on Light-mode Maps.
pub fn render_maps_light_isolated(original: &RgbaImage, processed_roads: &mut RgbaImage) {
    let (w, h) = original.dimensions();
    for y in 0..h {
        for x in 0..w {
            let orig_px = original.get_pixel(x, y);
            let is_blue_pin =
                orig_px[2] > orig_px[0].saturating_add(25) && orig_px[2] > orig_px[1].saturating_add(15);
            if is_blue_pin {
                processed_roads.put_pixel(x, y, *orig_px);
            }
        }
    }
}

fn resize_premultiplied(img: &RgbaImage, target_w: u32, target_h: u32) -> RgbaImage {
    if img.width() == target_w && img.height() == target_h {
        return img.clone();
    }
    let mut premul = img.clone();
    for px in premul.pixels_mut() {
        let a = px[3] as f32 / 255.0;
        px[0] = (px[0] as f32 * a).round().clamp(0.0, 255.0) as u8;
        px[1] = (px[1] as f32 * a).round().clamp(0.0, 255.0) as u8;
        px[2] = (px[2] as f32 * a).round().clamp(0.0, 255.0) as u8;
    }
    let mut out = resize(&premul, target_w, target_h);
    for px in out.pixels_mut() {
        let a = px[3];
        if a == 0 {
            px[0] = 0;
            px[1] = 0;
            px[2] = 0;
        } else if a < 255 {
            let inv = 255.0 / a as f32;
            px[0] = (px[0] as f32 * inv).round().clamp(0.0, 255.0) as u8;
            px[1] = (px[1] as f32 * inv).round().clamp(0.0, 255.0) as u8;
            px[2] = (px[2] as f32 * inv).round().clamp(0.0, 255.0) as u8;
        }
    }
    out
}

/// Global 1-2px perimeter fringe-trim and RGB decontamination before placing any cutout glyph onto #F6F6F8.
pub(crate) fn defringe_light_perimeter(img: &mut RgbaImage) {
    let (w, h) = (img.width() as usize, img.height() as usize);
    if w == 0 || h == 0 {
        return;
    }
    let snap = img.clone();
    let src = snap.as_raw();
    let dst = img.as_flat_samples_mut().samples;
    for y in 0..h {
        for x in 0..w {
            let idx = y * w + x;
            let a = src[idx * 4 + 3];
            if a == 0 {
                continue;
            }
            let mut dist1_transparent = false;
            let mut dist2_transparent = false;
            let mut best_rgb = [src[idx * 4], src[idx * 4 + 1], src[idx * 4 + 2]];
            let mut best_a = 0u8;
            for dy in -2i32..=2 {
                for dx in -2i32..=2 {
                    if dx == 0 && dy == 0 {
                        continue;
                    }
                    let nx = x as i32 + dx;
                    let ny = y as i32 + dy;
                    if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                        if dx.abs() <= 1 && dy.abs() <= 1 {
                            dist1_transparent = true;
                        } else {
                            dist2_transparent = true;
                        }
                        continue;
                    }
                    let nb = ny as usize * w + nx as usize;
                    let na = src[nb * 4 + 3];
                    if na == 0 {
                        if dx.abs() <= 1 && dy.abs() <= 1 {
                            dist1_transparent = true;
                        } else {
                            dist2_transparent = true;
                        }
                    } else if na > best_a && na >= 220 {
                        best_a = na;
                        best_rgb = [src[nb * 4], src[nb * 4 + 1], src[nb * 4 + 2]];
                    }
                }
            }
            if !dist1_transparent && !dist2_transparent {
                continue;
            }
            let (l_s, a_s, b_s) = srgb_to_cielab(src[idx * 4], src[idx * 4 + 1], src[idx * 4 + 2]);
            let ch = (a_s * a_s + b_s * b_s).sqrt();
            if dist1_transparent {
                if a < 64 || (a < 180 && ch < 16.0 && l_s > 60.0) {
                    dst[idx * 4] = 0;
                    dst[idx * 4 + 1] = 0;
                    dst[idx * 4 + 2] = 0;
                    dst[idx * 4 + 3] = 0;
                } else if a < 245 || (ch < 20.0 && l_s > 55.0) {
                    if best_a >= 220 {
                        dst[idx * 4] = best_rgb[0];
                        dst[idx * 4 + 1] = best_rgb[1];
                        dst[idx * 4 + 2] = best_rgb[2];
                    }
                    dst[idx * 4 + 3] = ((a as f32) * 0.50).round().clamp(0.0, 255.0) as u8;
                }
            } else if dist2_transparent && a < 210 {
                if best_a >= 220 {
                    dst[idx * 4] = best_rgb[0];
                    dst[idx * 4 + 1] = best_rgb[1];
                    dst[idx * 4 + 2] = best_rgb[2];
                }
                dst[idx * 4 + 3] = ((a as f32) * 0.78).round().clamp(0.0, 255.0) as u8;
            }
        }
    }
}

/// Global Light-mode CIELAB Dark-Glyph remapping (#F6F6F8 plate):
/// Forces every neutral / low-chroma (C* < 25) and mid-high luminance (L* > 45) pixel
/// into the Charcoal / Anthracite spectrum (#141416 -> #36363A) in CIELAB space,
/// preserving only enclosed interior whites (e.g. white text/highlights inside vivid badges or dark lenses).
pub fn remap_light_glyph_cielab(img: &mut RgbaImage) {
    let (w, h) = (img.width() as usize, img.height() as usize);
    let n = w * h;
    if n == 0 {
        return;
    }
    let samples = img.as_flat_samples_mut().samples;
    let mut visited = vec![false; n];
    let mut comp = Vec::with_capacity(1024);
    let mut queue = Vec::with_capacity(1024);

    for start in 0..n {
        if visited[start] || samples[start * 4 + 3] == 0 {
            continue;
        }
        comp.clear();
        queue.clear();
        visited[start] = true;
        queue.push(start);
        let mut head = 0;
        let mut chrom_n = 0usize;
        let mut mid_grey_n = 0usize;
        let mut bright_white_n = 0usize;
        let mut dark_border_n = 0usize;
        let mut opaque_n = 0usize;
        let mut light_n = 0usize;
        while head < queue.len() {
            let p = queue[head];
            head += 1;
            comp.push(p);
            let a = samples[p * 4 + 3];
            let x = p % w;
            let y = p / w;
            if a >= 80 {
                opaque_n += 1;
                let (l_s, a_s, b_s) = srgb_to_cielab(samples[p * 4], samples[p * 4 + 1], samples[p * 4 + 2]);
                let c_s = (a_s * a_s + b_s * b_s).sqrt();
                if l_s > 45.0 {
                    light_n += 1;
                }
                if c_s >= 24.0 {
                    chrom_n += 1;
                } else if l_s >= 84.0 {
                    bright_white_n += 1;
                } else if (42.0..76.0).contains(&l_s) {
                    mid_grey_n += 1;
                } else if l_s < 34.0 {
                    dark_border_n += 1;
                }
            }
            let nbs = [
                (x > 0).then(|| p - 1),
                (x + 1 < w).then(|| p + 1),
                (y > 0).then(|| p - w),
                (y + 1 < h).then(|| p + w),
            ];
            for nb in nbs.into_iter().flatten() {
                if !visited[nb] && samples[nb * 4 + 3] > 0 {
                    visited[nb] = true;
                    queue.push(nb);
                }
            }
        }

        let is_chromatic_comp = chrom_n * 100 >= comp.len().max(1) * 8;
        let is_mostly_dark_lens = opaque_n > 0 && light_n * 100 < opaque_n * 45;
        let has_keycap_contrast =
            !is_chromatic_comp && !is_mostly_dark_lens && mid_grey_n * 100 >= comp.len().max(1) * 20 && bright_white_n > 0;
        // Native white+dark-outlined cube/badge (e.g. Notion): keep white front face #FFFFFF and
        // dark edges & enclosed "N" in #18181B without inverting the white cube into a black block.
        let is_white_outlined_cube = !is_chromatic_comp
            && !is_mostly_dark_lens
            && !has_keycap_contrast
            && dark_border_n * 100 >= opaque_n.max(1) * 14
            && bright_white_n * 100 >= opaque_n.max(1) * 35;

        for &idx in &comp {
            let px = &mut samples[idx * 4..idx * 4 + 4];
            if px[3] == 0 {
                continue;
            }
            let (l_star, a_star, b_star) = srgb_to_cielab(px[0], px[1], px[2]);
            let chroma = (a_star * a_star + b_star * b_star).sqrt();
            if is_chromatic_comp || is_mostly_dark_lens {
                // Keep chromatic icons & dark camera lenses intact, while giving exposed pale-grey
                // outer sheets (e.g. Google Translate right paper) gentle contrast against #F6F6F8.
                if is_chromatic_comp && !is_mostly_dark_lens && chroma < 8.0 && l_star > 82.0 && px[3] >= 200 {
                    let [gr, gg, gb] = cielab_to_srgb(79.0, 0.0, 0.0);
                    px[0] = gr;
                    px[1] = gg;
                    px[2] = gb;
                }
                continue;
            } else if is_white_outlined_cube {
                // Notion: skip any glyph colour remapping/inversion (keep original white cube & light grey faces intact)
                continue;
            } else if has_keycap_contrast {
                // Gboard: keep keycaps soft grey (#A2A2A8) and letters crisp dark (#141416).
                if chroma < 25.0 && l_star > 32.0 {
                    let u_letter = ((l_star - 68.0) / 20.0).clamp(0.0, 1.0);
                    let w_letter = u_letter * u_letter * (3.0 - 2.0 * u_letter);
                    let cap_l = 66.0 - ((l_star - 32.0) / 36.0).clamp(0.0, 1.0) * 14.0;
                    let dark_l = 12.0;
                    let target_l = cap_l * (1.0 - w_letter) + dark_l * w_letter;
                    let [dr, dg, db] = cielab_to_srgb(target_l, 0.0, 0.0);
                    px[0] = dr;
                    px[1] = dg;
                    px[2] = db;
                }
            } else if chroma <= 22.0 && (px[0].max(px[1]).max(px[2]) - px[0].min(px[1]).min(px[2])) <= 28 {
                // Linear luminance tonal curve (20..88) preserving metallic gradients on CapCut, Grok, GitHub
                let lum = (0.299 * px[0] as f32 + 0.587 * px[1] as f32 + 0.114 * px[2] as f32) / 255.0;
                let out_val = (20.0 + lum * 68.0).clamp(18.0, 95.0) as u8;
                px[0] = out_val;
                px[1] = out_val;
                px[2] = out_val.saturating_add(2);
                if px[3] >= 120 && px[3] < 245 {
                    px[3] = 245;
                }
            }
        }
        if is_white_outlined_cube {
            // Subtle 1px outer stroke/shadow (#D4D4D8 at 60% alpha = 153) around the white cube silhouette
            // so it stands out cleanly on #F6F6F8 without altering the cube's native faces.
            let snap_cube = samples.to_vec();
            for y in 0..h {
                for x in 0..w {
                    let i = y * w + x;
                    if snap_cube[i * 4 + 3] >= 40 {
                        continue;
                    }
                    let mut near_opaque = false;
                    for dy in -1i32..=1 {
                        for dx in -1i32..=1 {
                            if dx == 0 && dy == 0 {
                                continue;
                            }
                            let (nx, ny) = (x as i32 + dx, y as i32 + dy);
                            if nx >= 0 && ny >= 0 && nx < w as i32 && ny < h as i32 {
                                let nb = ny as usize * w + nx as usize;
                                if snap_cube[nb * 4 + 3] >= 180 {
                                    near_opaque = true;
                                    break;
                                }
                            }
                        }
                        if near_opaque {
                            break;
                        }
                    }
                    if near_opaque {
                        samples[i * 4] = 212;
                        samples[i * 4 + 1] = 212;
                        samples[i * 4 + 2] = 216;
                        samples[i * 4 + 3] = 153;
                    }
                }
            }
        }
    }
}

pub fn srgb_to_cielab(r: u8, g: u8, b: u8) -> (f32, f32, f32) {
    let lin = |c: u8| -> f32 {
        let v = c as f32 / 255.0;
        if v <= 0.04045 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) }
    };
    let rl = lin(r);
    let gl = lin(g);
    let bl = lin(b);
    let x = (rl * 0.4124564 + gl * 0.3575761 + bl * 0.1804375) / 0.95047;
    let y = (rl * 0.2126729 + gl * 0.7151522 + bl * 0.0721750) / 1.00000;
    let z = (rl * 0.0193339 + gl * 0.1191920 + bl * 0.9503041) / 1.08883;
    let f = |t: f32| -> f32 {
        if t > 0.008856 { t.cbrt() } else { 7.787 * t + 16.0 / 116.0 }
    };
    let fx = f(x);
    let fy = f(y);
    let fz = f(z);
    (116.0 * fy - 16.0, 500.0 * (fx - fy), 200.0 * (fy - fz))
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;

    fn make_plated_icon(size: u32, plate_margin: u32, symbol_ratio: f32) -> RgbaImage {
        let mut img = RgbaImage::new(size, size);
        let p0 = plate_margin;
        let p1 = size - plate_margin;
        let pw = (p1 - p0) as f32;
        for y in p0..p1 {
            for x in p0..p1 {
                img.put_pixel(x, y, Rgba([28, 28, 32, 255]));
            }
        }
        let sw = (pw * symbol_ratio).round() as u32;
        let s0 = p0 + ((p1 - p0).saturating_sub(sw)) / 2;
        let s1 = s0 + sw;
        for y in s0..s1 {
            for x in s0..s1 {
                img.put_pixel(x, y, Rgba([245, 245, 245, 255]));
            }
        }
        img
    }

    #[test]
    fn real_alpha_margin_skips_clean_transparent_glyphs_not_plates() {
        // Clean glyph with transparent margin (>15%) and small footprint
        let mut glyph = RgbaImage::new(128, 128);
        for y in 44..84 {
            for x in 44..84 {
                glyph.put_pixel(x, y, Rgba([220, 40, 40, 255]));
            }
        }
        assert!(has_real_alpha_margin(&glyph));

        // Pre-plated icon with rounded/padded margin (>15% perimeter alpha == 0) must NOT skip
        let plated = make_plated_icon(128, 12, 0.80);
        assert!(!has_real_alpha_margin(&plated));
        assert!(detect_existing_plate(&plated, false).is_some());
    }

    #[test]
    fn ratio_lock_preserves_80_percent_and_100_percent_packs() {
        let plate_box = (40u32, 40u32, 472u32, 472u32); // 432x432 N-Studio plate on 512x512 canvas
        let mut plate_alpha = vec![0u8; 512 * 512];
        for y in plate_box.1..plate_box.3 {
            for x in plate_box.0..plate_box.2 {
                plate_alpha[(y * 512 + x) as usize] = 255;
            }
        }

        // 80% pack
        let lock_80 = measure_ratio_lock((10, 10, 110, 110), (20, 20, 100, 100));
        assert!((lock_80.ratio_x - 0.80).abs() < 0.001);
        assert!(!lock_80.is_full_bleed);

        let mut glyph = RgbaImage::new(80, 80);
        for p in glyph.pixels_mut() {
            *p = Rgba([255, 255, 255, 255]);
        }
        let mut canvas = RgbaImage::new(512, 512);
        place_with_ratio_lock(&mut canvas, &glyph, &lock_80, plate_box, &plate_alpha, &Placement::default());
        let out_bbox = alpha_bbox(&canvas, ALPHA_TRIM_THRESHOLD).unwrap();
        let out_ratio = (out_bbox.2 - out_bbox.0) as f32 / (plate_box.2 - plate_box.0) as f32;
        assert!((out_ratio - 0.80).abs() < 0.01, "expected 0.80, got {out_ratio}");

        // 100% full-bleed pack
        let lock_100 = measure_ratio_lock((10, 10, 110, 110), (10, 10, 110, 110));
        assert!(lock_100.is_full_bleed);
        let mut canvas_100 = RgbaImage::new(512, 512);
        place_with_ratio_lock(&mut canvas_100, &glyph, &lock_100, plate_box, &plate_alpha, &Placement::default());
        let out_bbox_100 = alpha_bbox(&canvas_100, ALPHA_TRIM_THRESHOLD).unwrap();
        assert_eq!(out_bbox_100, plate_box);
    }

    #[test]
    fn remove_noise_islands_strips_tiny_specks_and_keeps_symbol() {
        let mut img = RgbaImage::new(64, 64);
        for y in 16..48 {
            for x in 16..48 {
                img.put_pixel(x, y, Rgba([255, 255, 255, 255]));
            }
        }
        // 3-pixel isolated noise speck
        img.put_pixel(2, 2, Rgba([255, 0, 0, 255]));
        img.put_pixel(3, 2, Rgba([255, 0, 0, 255]));
        img.put_pixel(2, 3, Rgba([255, 0, 0, 255]));
        remove_noise_islands(&mut img, MIN_NOISE_ISLAND_PX);
        assert_eq!(img.get_pixel(2, 2)[3], 0);
        assert_eq!(img.get_pixel(32, 32)[3], 255);
    }
}
