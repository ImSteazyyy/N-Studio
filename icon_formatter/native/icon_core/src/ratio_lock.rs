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
    // A tall or wide hairline alone is not full-bleed artwork: scaling it to
    // cover the entire plate stretches a single line into a solid rectangle.
    let is_full_bleed = (ratio_x >= 0.94 && ratio_y >= 0.50)
        || (ratio_y >= 0.94 && ratio_x >= 0.50);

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
        // Tiny neutral bright strokes may be separate letters in a caption.
        // Do not discard them merely because they lie outside the main word.
        if comp.len() >= 2 && comp.iter().any(|&idx| {
            raw[idx * 4] >= 180 && raw[idx * 4 + 1] >= 180 && raw[idx * 4 + 2] >= 180
        }) {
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
    ls.sort_by(f32::total_cmp);
    as_.sort_by(f32::total_cmp);
    bs.sort_by(f32::total_cmp);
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

/// 1:1 non-destructive extraction for Pre-Plated icon packs (e.g. third-party dark packs).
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
        let mut glyph = crop(img, gbox.0, gbox.1, gbox.2, gbox.3);
        // A neutral keyboard can extend to every edge and still sit on a
        // separate translucent black plate. Remove the plate without flooding
        // into the grey keys or the opaque lettering.
        if med_a < 220 && med[0].max(med[1]).max(med[2]) <= 8 {
            let coloured = glyph.pixels().any(|p| {
                p[3] >= 160 && p[0].max(p[1]).max(p[2]) - p[0].min(p[1]).min(p[2]) >= 35
            });
            if !coloured {
                for p in glyph.pixels_mut() {
                    if p[3] < 220 && p[0].max(p[1]).max(p[2]) <= 8 {
                        *p = image::Rgba([0, 0, 0, 0]);
                    }
                }
            }
        }
        let mut lock = measure_ratio_lock(plate_bbox, gbox);
        lock.is_full_bleed = true;
        return Some((glyph, gbox, lock));
    }

    // Measure the plate's natural neutral alpha span (10th..90th percentile) so translucent plates
    // with a top-to-bottom alpha gradient (e.g. alpha 106 at top -> 177 at bottom) never clip off
    // at the bottom rim when `med_a` sits around 130..140.
    let mut neutral_alphas: Vec<i32> = valid_samples
        .iter()
        .filter(|p| {
            let (_, a_s, b_s) = srgb_to_cielab(p[0], p[1], p[2]);
            (a_s * a_s + b_s * b_s).sqrt() < 18.0
        })
        .map(|p| p[3] as i32)
        .collect();
    neutral_alphas.sort_unstable();
    let (plate_a_lo, plate_a_hi) = if !neutral_alphas.is_empty() {
        let lo = neutral_alphas[neutral_alphas.len() / 10] - 24;
        let hi = neutral_alphas[(neutral_alphas.len() * 9) / 10] + 24;
        (lo.min(med_a - 42), hi.max(med_a + 42))
    } else {
        (med_a - 42, med_a + 42)
    };
    let pcx = ((px0 + px1) / 2) as i32;
    let pcy = ((py0 + py1) / 2) as i32;
    let is_saturated_dark = |r: u8, g: u8, b: u8| -> bool {
        let mx = r.max(g).max(b);
        let mn = r.min(g).min(b);
        mx.saturating_sub(mn) >= 18 && (mx as u16) >= 2 * (mn as u16)
    };

    let mut visited = vec![false; n];
    let mut is_bg = vec![false; n];
    let mut queue: Vec<usize> = Vec::with_capacity(n / 4);

    let is_core_plate = |idx: usize| -> bool {
        let a = img.as_raw()[idx * 4 + 3] as i32;
        if a <= ALPHA_TRIM_THRESHOLD as i32 {
            return true;
        }
        let r = img.as_raw()[idx * 4];
        let g = img.as_raw()[idx * 4 + 1];
        let b = img.as_raw()[idx * 4 + 2];
        let (l_star, a_star, b_star) = srgb_to_cielab(r, g, b);
        let chroma_cie = (a_star * a_star + b_star * b_star).sqrt();
        if chroma_cie > 18.0 || (med_chroma_cie < 8.0 && chroma_cie > 11.0) {
            return false;
        }
        if med_a < 220 {
            if a < plate_a_lo || a > plate_a_hi.min(215) {
                return false;
            }
        } else {
            let da = (a - med_a).abs();
            let max_da = if med_chroma_cie < 10.0 && chroma_cie < 10.0 { 115 } else { 64 };
            if da > max_da {
                return false;
            }
        }
        let de_cie = ((l_star - med_lab_cie.0).powi(2)
            + (a_star - med_lab_cie.1).powi(2)
            + (b_star - med_lab_cie.2).powi(2))
        .sqrt();
        de_cie <= 17.5
    };

    let matches_plate = |idx: usize| -> bool {
        if is_core_plate(idx) {
            return true;
        }
        let a = img.as_raw()[idx * 4 + 3] as i32;
        let r = img.as_raw()[idx * 4];
        let g = img.as_raw()[idx * 4 + 1];
        let b = img.as_raw()[idx * 4 + 2];
        let (l_star, a_star, b_star) = srgb_to_cielab(r, g, b);
        let chroma_cie = (a_star * a_star + b_star * b_star).sqrt();
        let da = (a - med_a).abs();
        let de_cie = ((l_star - med_lab_cie.0).powi(2)
            + (a_star - med_lab_cie.1).powi(2)
            + (b_star - med_lab_cie.2).powi(2))
        .sqrt();
        // Smooth translucent dark plate glows (e.g. TouchTunes violet haze, Siri warm halo,
        // Contacts tab glow). Sharp-edged dark shapes (SayIt circle, Verizon V, RecForge2 wings,
        // Planet of Lana grey band) are protected by the multi-pixel flood-fill gradient gate below.
        let max_c = r.max(g).max(b);
        if med_a < 230
            && med_chroma_cie < 18.0
            && med_lab_cie.0 < 35.0
            && a <= 192
            && a >= plate_a_lo - 12
            && a <= (plate_a_hi + 14).min(200)
            && l_star <= 34.0
            && max_c <= 105
        {
            return true;
        }
        if chroma_cie > 22.0 {
            return false;
        }
        if med_a < 220 {
            if a < plate_a_lo - 6 || a > (plate_a_hi + 6).min(218) {
                return false;
            }
        } else {
            let max_da = if med_chroma_cie < 10.0 && chroma_cie < 10.0 { 115 } else { 64 };
            if da > max_da {
                return false;
            }
        }
        // Smooth vertical luminance gradient on neutral dark plates (e.g. Notion, dark packs)
        if med_chroma_cie < 8.0 && chroma_cie < 8.0 && med_lab_cie.0 < 52.0 && l_star <= 58.0 && de_cie <= 32.0 {
            return true;
        }
        med_a < 235
            && med_chroma_cie < 18.0
            && med_lab.l < 0.28
            && max_c <= 48
            && l_star <= 30.0
            && a <= 215
    };

    // 1. Outer-to-Inner Peel from outer transparent perimeter:
    // Strips 100% of the container specular rim + soft outer shadow on all 4 sides and 4 corners,
    // following the inward luminance decay all the way to the dark plate while stopping cleanly at
    // flat interior bands (Planet of Lana L* ~ 26), opaque glyphs, and saturated edge art.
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
    let decays_to_plate_inward = |nx: i32, ny: i32| -> bool {
        let dx_c = (pcx - nx).signum();
        let dy_c = (pcy - ny).signum();
        let mut dirs = [(0i32, 0i32); 2];
        let mut d_len = 0usize;
        if (pcx - nx).abs() >= (pcy - ny).abs() && dx_c != 0 {
            dirs[d_len] = (dx_c, 0);
            d_len += 1;
        } else if dy_c != 0 {
            dirs[d_len] = (0, dy_c);
            d_len += 1;
        }
        if dx_c != 0 && dy_c != 0 {
            dirs[d_len] = (dx_c, dy_c);
            d_len += 1;
        }
        for &(ix, iy) in &dirs[..d_len] {
            for k in 1..=4 {
                let tx = nx + k * ix;
                let ty = ny + k * iy;
                if tx >= 0 && ty >= 0 && tx < w as i32 && ty < h as i32 {
                    let tidx = ty as usize * w + tx as usize;
                    if is_core_plate(tidx) {
                        return true;
                    }
                    let tr = img.as_raw()[tidx * 4];
                    let tg = img.as_raw()[tidx * 4 + 1];
                    let tb = img.as_raw()[tidx * 4 + 2];
                    let ta = img.as_raw()[tidx * 4 + 3];
                    if med_a < 230 && ta > ALPHA_TRIM_THRESHOLD && ta <= 205 && !is_saturated_dark(tr, tg, tb) {
                        let (tl, taa, tbb) = srgb_to_cielab(tr, tg, tb);
                        let tch = (taa * taa + tbb * tbb).sqrt();
                        if tl <= 18.0 && tch <= 18.0 {
                            return true;
                        }
                    }
                }
            }
        }
        false
    };
    let peel_px = ((pw.min(ph) as f32) * 0.036).round().clamp(6.0, 20.0) as i32;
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
                    let nr = img.as_raw()[nb * 4];
                    let ng = img.as_raw()[nb * 4 + 1];
                    let nb_c = img.as_raw()[nb * 4 + 2];
                    let nb_a = img.as_raw()[nb * 4 + 3];
                    let (nl, na, nb_b) = srgb_to_cielab(nr, ng, nb_c);
                    let nb_chroma_cie = (na * na + nb_b * nb_b).sqrt();
                    let sat_dark = is_saturated_dark(nr, ng, nb_c);
                    let is_thin_rim = if med_a >= 235 {
                        !sat_dark
                            && nb_chroma_cie <= 14.0
                            && ((d + 1 == 1 && nb_a <= 160)
                                || is_core_plate(nb)
                                || (nl > med_lab_cie.0 + 2.5
                                    && nl <= med_lab_cie.0 + 36.0
                                    && decays_to_plate_inward(nx, ny)))
                    } else {
                        nb_a <= 215
                            && !sat_dark
                            && ((d + 1 == 1 && nb_a <= 96 && nb_chroma_cie <= 24.0)
                                || (nb_chroma_cie <= 16.0
                                    && (nl > 31.0 || is_core_plate(nb) || decays_to_plate_inward(nx, ny))))
                    };
                    if is_thin_rim && med_chroma_cie < 18.0 {
                        visited[nb] = true;
                        is_bg[nb] = true;
                        peel_q.push(nb);
                    }
                }
            }
        }
    }

    // Seed flood-fill strictly from core plate pixels adjacent to the outer background / peeled rim.
    // Never seed inside grey bands (Planet of Lana) or dark coloured tips (Verizon V) touching the edge.
    for idx in 0..n {
        if !visited[idx] && is_core_plate(idx) {
            let x = idx % w;
            let y = idx / w;
            let adj_peel = (x > 0 && is_bg[idx - 1])
                || (x + 1 < w && is_bg[idx + 1])
                || (y > 0 && is_bg[idx - w])
                || (y + 1 < h && is_bg[idx + w]);
            let on_border = x == 0 || y == 0 || x + 1 == w || y + 1 == h;
            if adj_peel || on_border {
                visited[idx] = true;
                is_bg[idx] = true;
                queue.push(idx);
            }
        }
    }

    let raw_in = img.as_raw();
    let max_rgb_diff = |i1: usize, i2: usize| -> i16 {
        let dr = (raw_in[i1 * 4] as i16 - raw_in[i2 * 4] as i16).abs();
        let dg = (raw_in[i1 * 4 + 1] as i16 - raw_in[i2 * 4 + 1] as i16).abs();
        let db = (raw_in[i1 * 4 + 2] as i16 - raw_in[i2 * 4 + 2] as i16).abs();
        dr.max(dg).max(db)
    };
    // 2D isotropic translucent-shape gradient barrier across 4 orientations (H, V, Diag1, Diag2):
    // Prevents flood-fill from sneaking tangentially along diagonal edges (Verizon V, RecForge2 wings,
    // SayIt circle, Planet of Lana grey band: local 5px translucent span >= 48) while passing smoothly
    // across wide/posterized plate glows (TouchTunes violet haze, Siri warm halo, Contacts tab glow: <= 28).
    let has_sharp_2d_translucent_edge = |idx: usize| -> bool {
        let nx = (idx % w) as i32;
        let ny = (idx / w) as i32;
        for (ax, ay) in [(1i32, 0i32), (0, 1), (1, 1), (1, -1)] {
            let mut pts = [0usize; 5];
            let mut len = 0usize;
            for s in -2i32..=2 {
                let tx = nx + s * ax;
                let ty = ny + s * ay;
                if tx >= 0 && ty >= 0 && tx < w as i32 && ty < h as i32 {
                    let ti = ty as usize * w + tx as usize;
                    let pa = raw_in[ti * 4 + 3];
                    if pa > ALPHA_TRIM_THRESHOLD && pa < 205 && peel_dist[ti] <= 0 {
                        pts[len] = ti;
                        len += 1;
                    }
                }
            }
            for i in 0..len {
                for j in (i + 1)..len {
                    if max_rgb_diff(pts[i], pts[j]) >= 36 {
                        return true;
                    }
                }
            }
        }
        false
    };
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
                if p_a > ALPHA_TRIM_THRESHOLD && raw_in[nb * 4 + 3] > ALPHA_TRIM_THRESHOLD {
                    let step1 = max_rgb_diff(nb, p);
                    if is_core_plate(nb) {
                        if step1 > 24 {
                            continue;
                        }
                    } else if step1 > 28 || has_sharp_2d_translucent_edge(nb) {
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
    // CapCut ribbons, Siri inner rings) when the source plate is translucent (med_a < 235).
    // Strictly seeds ONLY from core plate pixels (dE <= 17.5) and expands smoothly so discrete
    // translucent shapes (SayIt circle, Planet of Lana band, Verizon V, RecForge2) are never touched.
    if med_a < 235 {
        let mut p_vis = vec![false; n];
        let mut p_comp = Vec::with_capacity(512);
        let mut p_q = Vec::with_capacity(512);
        for start in 0..n {
            if is_bg[start] || p_vis[start] {
                continue;
            }
            let sa = raw_in[start * 4 + 3] as i32;
            if sa < plate_a_lo - 8 || sa > (plate_a_hi + 8).min(218) || !is_core_plate(start) {
                continue;
            }
            p_comp.clear();
            p_q.clear();
            p_vis[start] = true;
            p_q.push(start);
            let mut ph_i = 0;
            let mut de_sum = 0.0f32;
            while ph_i < p_q.len() {
                let p = p_q[ph_i];
                ph_i += 1;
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
                        if na >= plate_a_lo - 12 && na <= (plate_a_hi + 14).min(218) && matches_plate(nb) {
                            let step1 = max_rgb_diff(nb, p);
                            let ok = if is_core_plate(nb) {
                                step1 <= 24
                            } else {
                                step1 <= 28 && !has_sharp_2d_translucent_edge(nb)
                            };
                            if ok {
                                p_vis[nb] = true;
                                p_q.push(nb);
                            }
                        }
                    }
                }
            }
            let mean_de = de_sum / p_comp.len().max(1) as f32;
            if p_comp.len() >= 12 && mean_de <= 30.0 {
                for &idx in &p_comp {
                    is_bg[idx] = true;
                }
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
            // Estimate local removed background RGB from adjacent `is_bg` neighbors (falling back
            // to `med_rgb`) so warm/violet/amber plate glows unmix without leaving a coloured cast.
            let mut bg_acc = [0.0f32; 3];
            let mut bg_cnt = 0.0f32;
            for dy in -1i32..=1 {
                for dx in -1i32..=1 {
                    if dx == 0 && dy == 0 {
                        continue;
                    }
                    let nx = x as i32 + dx;
                    let ny = y as i32 + dy;
                    if nx >= 0 && ny >= 0 && nx < w as i32 && ny < h as i32 {
                        let nb = ny as usize * w + nx as usize;
                        if is_bg[nb] && orig_raw[nb * 4 + 3] > ALPHA_TRIM_THRESHOLD && peel_dist[nb] <= 0 {
                            bg_acc[0] += orig_raw[nb * 4] as f32;
                            bg_acc[1] += orig_raw[nb * 4 + 1] as f32;
                            bg_acc[2] += orig_raw[nb * 4 + 2] as f32;
                            bg_cnt += 1.0;
                        }
                    }
                }
            }
            let local_bg = if bg_cnt > 0.0 {
                [bg_acc[0] / bg_cnt, bg_acc[1] / bg_cnt, bg_acc[2] / bg_cnt]
            } else {
                med_rgb
            };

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
                    let dr = orig_raw[nb * 4] as f32 - local_bg[0];
                    let dg = orig_raw[nb * 4 + 1] as f32 - local_bg[1];
                    let db = orig_raw[nb * 4 + 2] as f32 - local_bg[2];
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
            let vx = best_fg[0] - local_bg[0];
            let vy = best_fg[1] - local_bg[1];
            let vz = best_fg[2] - local_bg[2];
            let v2 = vx * vx + vy * vy + vz * vz;
            let oa = orig_raw[idx * 4 + 3];
            let (_, pa, pb) = srgb_to_cielab(orig_raw[idx * 4], orig_raw[idx * 4 + 1], orig_raw[idx * 4 + 2]);
            let p_chroma = (pa * pa + pb * pb).sqrt();
            let rr = orig_raw[idx * 4] as u16;
            let gg = orig_raw[idx * 4 + 1] as u16;
            let bb = orig_raw[idx * 4 + 2] as u16;
            let dark_red_art = rr >= gg + 20 && rr >= bb + 20 && rr > 2 * gg && 2 * rr > 3 * bb;
            if v2 > 144.0 {
                let px = orig_raw[idx * 4] as f32 - local_bg[0];
                let py = orig_raw[idx * 4 + 1] as f32 - local_bg[1];
                let pz = orig_raw[idx * 4 + 2] as f32 - local_bg[2];
                let t = (px * vx + py * vy + pz * vz) / v2;
                let tc = t.clamp(0.0, 1.0);
                let perp2 = (px - tc * vx).powi(2) + (py - tc * vy).powi(2) + (pz - tc * vz).powi(2);
                // Protect solid dark-red or saturated opaque interior pixels, while still unmixing
                // genuine edge anti-aliasing pixels blended with the dark plate (`t < 0.88`).
                if dark_red_art && t >= 0.72 {
                    continue;
                }
                if oa >= 180 && p_chroma > 16.0 && t >= 0.88 {
                    continue;
                }
                if perp2 < 42.0 * 42.0 && t < 0.96 {
                    if tc <= 0.06 || (boundary_dist[idx] == 1 && oa < 80) {
                        raw[idx * 4] = 0;
                        raw[idx * 4 + 1] = 0;
                        raw[idx * 4 + 2] = 0;
                        raw[idx * 4 + 3] = 0;
                    } else {
                        let edge_trim = if boundary_dist[idx] == 1 && oa < 220 { 0.82 } else { 1.0 };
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
    let glyph_w = gbox.2.saturating_sub(gbox.0);
    let glyph_h = gbox.3.saturating_sub(gbox.1);
    if glyph_w * 100 < pw * 6 && glyph_h * 100 > ph * 90 {
        // A single edge-to-edge stripe can be only one element of a grid.
        // Keep the source composition instead of silently discarding the rest.
        let source_box = alpha_bbox(img, ALPHA_TRIM_THRESHOLD)?;
        let mut lock = measure_ratio_lock(plate_bbox, source_box);
        lock.is_full_bleed = true;
        return Some((crop(img, source_box.0, source_box.1, source_box.2, source_box.3), source_box, lock));
    }
    let glyph = crop(&isolated, gbox.0, gbox.1, gbox.2, gbox.3);
    let mut lock = measure_ratio_lock(plate_bbox, gbox);
    let opaque = glyph.pixels().filter(|p| p[3] >= 120).count();
    let area = (glyph.width() as usize) * (glyph.height() as usize);
    if lock.is_full_bleed && lock.ratio_y < 0.85 && opaque * 2 < area && art_sides >= 2 {
        // A sparse wide extraction whose original top/bottom sides actually carried neutral keycaps
        // may have lost background tiles; keep the whole source rather than stretching fragments.
        // Wide horizontal swirls on dark plates (`art_sides < 2`, e.g. Magic Fluids) keep their clean cutout.
        let source_box = alpha_bbox(img, ALPHA_TRIM_THRESHOLD)?;
        let mut whole_lock = measure_ratio_lock(plate_bbox, source_box);
        whole_lock.is_full_bleed = true;
        return Some((crop(img, source_box.0, source_box.1, source_box.2, source_box.3), source_box, whole_lock));
    }
    // Any cut-out symbol whose plate was stripped (e.g. Siri ring, circles, badges) MUST keep its
    // exact 1:1 original ratio instead of being expanded + cropped by the full-bleed path.
    if opaque * 100 < area * 80 || lock.ratio_x < 0.98 || lock.ratio_y < 0.98 {
        lock.is_full_bleed = false;
    }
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
        // Layer 1 (transparent glyph) placed at original ratio & offset over Layer 0,
        // capped inside the destination plate's balanced safe area BEFORE explicit user
        // scale (`mul`) so oversized opaque-plate subjects never bloat near plate edges.
        let gbox = alpha_bbox(&art_source, ALPHA_TRIM_THRESHOLD)
            .unwrap_or((0, 0, art_source.width(), art_source.height()));
        let trimmed = crop(&art_source, gbox.0, gbox.1, gbox.2, gbox.3);
        let (gw, gh) = (trimmed.width().max(1) as f32, trimmed.height().max(1) as f32);
        let pcx = (plate_box.0 + plate_box.2) as f32 * 0.5;
        let pcy = (plate_box.1 + plate_box.3) as f32 * 0.5;
        let base_cx = pcx + lock.offset_x * pw;
        let base_cy = pcy + lock.offset_y * ph;
        let mut k_auto = ((pw * lock.ratio_x) / gw).min((ph * lock.ratio_y) / gh);
        let plate_span = pw.min(ph);
        let aspect = (gw / gh).max(gh / gw);
        let auto_margin_frac = if aspect >= 1.8 { 0.085 } else { 0.135 };
        let auto_margin_px = (plate_span * auto_margin_frac).max(2.0);
        let s_safe = crate::compose::safe_contain_scale(
            &plate,
            size,
            &trimmed,
            base_cx,
            base_cy,
            auto_margin_px,
            ALPHA_TRIM_THRESHOLD,
        );
        if s_safe > 0.0 {
            k_auto = k_auto.min(s_safe);
        }
        let k = k_auto * mul;
        (
            trimmed,
            (gw * k).round().max(1.0) as u32,
            (gh * k).round().max(1.0) as u32,
            base_cx + pl.offset_x * size as f32,
            base_cy + pl.offset_y * size as f32,
        )
    };

    let mut scaled = resize_premultiplied(&trimmed, target_w, target_h);
    if !lock.is_full_bleed && target_w > trimmed.width() * 5 / 4 {
        crate::effects::unsharp(&mut scaled, 0.24);
    }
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
                        // Keep the original alpha and interpolate the tonal curve.
                        // Abrupt thresholds flatten keycap shading and turn the
                        // anti-aliased edges of letters into opaque stair steps.
                        let target_l = if l_s < 65.0 {
                            96.0 - l_s * (30.0 / 65.0)
                        } else {
                            66.0 - ((l_s - 65.0) / 35.0).clamp(0.0, 1.0) * 54.0
                        };
                        let [r, g, b] = cielab_to_srgb(target_l, 0.0, 0.0);
                        px[0] = r;
                        px[1] = g;
                        px[2] = b;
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
    let (sw, sh) = img.dimensions();
    if sw == target_w && sh == target_h {
        return img.clone();
    }
    if sw == 0 || sh == 0 || target_w == 0 || target_h == 0 {
        return RgbaImage::new(target_w.max(1), target_h.max(1));
    }
    // Single-pass Lanczos3 with internal premultiplied alpha (`use_alpha(true)`):
    // avoids double 8-bit premultiply quantization and soft CatmullRom blur.
    let src = fast_image_resize::images::Image::from_vec_u8(
        sw,
        sh,
        img.as_raw().clone(),
        fast_image_resize::PixelType::U8x4,
    )
    .expect("valid source buffer");
    let mut dst = fast_image_resize::images::Image::new(
        target_w,
        target_h,
        fast_image_resize::PixelType::U8x4,
    );
    let mut resizer = fast_image_resize::Resizer::new();
    let opts = fast_image_resize::ResizeOptions::new()
        .resize_alg(fast_image_resize::ResizeAlg::Convolution(
            fast_image_resize::FilterType::Lanczos3,
        ))
        .use_alpha(true);
    resizer
        .resize(&src, &mut dst, &opts)
        .expect("resize with matching pixel types");
    RgbaImage::from_raw(target_w, target_h, dst.into_vec()).expect("buffer size matches")
}

/// Global 1-2px perimeter decontamination before placing a light-mode glyph onto #F6F6F8:
/// Trims only residual pale/grey halo crumbs (`L* > 58`) clinging to darker opaque artwork without
/// ever halving the anti-aliased alpha of thin lines or already-dark glyph strokes.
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
            let (l_s, a_s, b_s) = srgb_to_cielab(src[idx * 4], src[idx * 4 + 1], src[idx * 4 + 2]);
            let ch = (a_s * a_s + b_s * b_s).sqrt();
            if ch >= 14.0 {
                continue;
            }
            let mut dist1_transparent = false;
            let mut best_rgb = [src[idx * 4], src[idx * 4 + 1], src[idx * 4 + 2]];
            let mut best_a = 0u8;
            let mut best_l = 100.0f32;
            for dy in -1i32..=1 {
                for dx in -1i32..=1 {
                    if dx == 0 && dy == 0 {
                        continue;
                    }
                    let nx = x as i32 + dx;
                    let ny = y as i32 + dy;
                    if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                        dist1_transparent = true;
                        continue;
                    }
                    let nb = ny as usize * w + nx as usize;
                    let na = src[nb * 4 + 3];
                    if na == 0 {
                        dist1_transparent = true;
                    } else if na >= 210 {
                        let (nl, _, _) = srgb_to_cielab(src[nb * 4], src[nb * 4 + 1], src[nb * 4 + 2]);
                        if na > best_a || (na == best_a && nl < best_l) {
                            best_a = na;
                            best_l = nl;
                            best_rgb = [src[nb * 4], src[nb * 4 + 1], src[nb * 4 + 2]];
                        }
                    }
                }
            }
            if !dist1_transparent {
                continue;
            }
            if (a < 28 && l_s > 55.0) || (a < 160 && l_s > 68.0 && best_a >= 210 && best_l < 44.0) {
                if a < 36 {
                    dst[idx * 4] = 0;
                    dst[idx * 4 + 1] = 0;
                    dst[idx * 4 + 2] = 0;
                    dst[idx * 4 + 3] = 0;
                } else {
                    dst[idx * 4] = best_rgb[0];
                    dst[idx * 4 + 1] = best_rgb[1];
                    dst[idx * 4 + 2] = best_rgb[2];
                    dst[idx * 4 + 3] = ((a as f32) * 0.65).round().clamp(0.0, 255.0) as u8;
                }
            } else if l_s > 58.0 && best_a >= 220 && best_l < 42.0 {
                dst[idx * 4] = best_rgb[0];
                dst[idx * 4 + 1] = best_rgb[1];
                dst[idx * 4 + 2] = best_rgb[2];
                dst[idx * 4 + 3] = ((a as f32) * 0.80).round().clamp(0.0, 255.0) as u8;
            }
        }
    }
}

use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};

static LIGHT_STRENGTH_BPS: AtomicU32 = AtomicU32::new(100);
static LIGHT_CONTACT_SHADOW: AtomicBool = AtomicBool::new(false);

/// Configures the runtime light-plate glyph protection strength (`0.4..=1.6`)
/// and optional 1px contact shadow used by [remap_light_glyph_cielab].
pub fn set_light_tuning(strength: f32, contact_shadow: bool) {
    let bps = (strength.clamp(0.4, 1.6) * 100.0).round() as u32;
    LIGHT_STRENGTH_BPS.store(bps, Ordering::Relaxed);
    LIGHT_CONTACT_SHADOW.store(contact_shadow, Ordering::Relaxed);
}

/// Global Light-mode CIELAB Dark-Glyph remapping (#F6F6F8 plate):
/// Converts neutral/metallic/iridescent dark-plate glyphs smoothly in CIELAB while preserving
/// topologically enclosed interior whites (e.g. Contacts white silhouette inside dark grey disc,
/// white glyphs inside coloured badges, camera lens reflections).
pub fn remap_light_glyph_cielab(img: &mut RgbaImage) {
    let strength = LIGHT_STRENGTH_BPS.load(Ordering::Relaxed) as f32 / 100.0;
    let shadow = LIGHT_CONTACT_SHADOW.load(Ordering::Relaxed);
    remap_light_glyph_cielab_tuned(img, strength, shadow);
}

/// Tunable light-plate glyph remapping:
/// - `strength` in `0.4..=1.6` scales luminance compression & rim defringing.
/// - `contact_shadow` adds a 1px soft neutral separation shadow under very bright
///   exposed foregrounds (`L* >= 75`) on `#F6F6F8`.
pub fn remap_light_glyph_cielab_tuned(
    img: &mut RgbaImage,
    strength: f32,
    contact_shadow: bool,
) {
    let strength = strength.clamp(0.4, 1.6);
    let (w, h) = (img.width() as usize, img.height() as usize);
    let n = w * h;
    if n == 0 {
        return;
    }
    let samples = img.as_flat_samples_mut().samples;

    // Precompute CIELAB `(L*, a*, b*, C*)` and topological sub-region properties for bright neutral regions.
    let mut lab_cache = vec![(0.0f32, 0.0f32, 0.0f32, 0.0f32); n];
    for idx in 0..n {
        let a = samples[idx * 4 + 3];
        if a > 0 {
            let (ls, as_, bs_) = srgb_to_cielab(samples[idx * 4], samples[idx * 4 + 1], samples[idx * 4 + 2]);
            let cs = (as_ * as_ + bs_ * bs_).sqrt();
            lab_cache[idx] = (ls, as_, bs_, cs);
        }
    }

    // Topological classification of bright low-chroma sub-regions (`L* >= 74, C* < 16, alpha >= 140`):
    // - `enclosed_bright[idx]`: surrounded (>= 85% of outer perimeter) by an opaque dark/chromatic host body
    //   (e.g. Contacts white person inside dark grey circle, Translate white G inside blue card).
    // - `exposed_pure_white[idx]`: exposed to transparent background AND sub-region 90th-percentile L* >= 92.5
    //   (e.g. Clock white hands touching yellow second hand, vs Translate pale-grey 212 sheet at L* ~ 85).
    let is_bright_seed = |i: usize| -> bool {
        samples[i * 4 + 3] >= 140 && lab_cache[i].0 >= 74.0 && lab_cache[i].3 < 16.0
    };
    let mut b_vis = vec![false; n];
    let mut enclosed_bright = vec![false; n];
    let mut exposed_pure_white = vec![false; n];
    let mut b_comp = Vec::with_capacity(256);
    let mut b_q = Vec::with_capacity(256);
    let mut b_ls = Vec::with_capacity(256);
    for start in 0..n {
        if b_vis[start] || !is_bright_seed(start) {
            continue;
        }
        b_comp.clear();
        b_q.clear();
        b_ls.clear();
        b_vis[start] = true;
        b_q.push(start);
        let mut bh = 0;
        let mut open_border = 0usize;
        let mut host_border = 0usize;
        while bh < b_q.len() {
            let p = b_q[bh];
            bh += 1;
            b_comp.push(p);
            b_ls.push(lab_cache[p].0);
            let x = p % w;
            let y = p / w;
            let dirs = [
                (x > 0).then(|| p - 1),
                (x + 1 < w).then(|| p + 1),
                (y > 0).then(|| p - w),
                (y + 1 < h).then(|| p + w),
            ];
            for opt_nb in dirs {
                match opt_nb {
                    None => open_border += 1,
                    Some(nb) => {
                        if is_bright_seed(nb) {
                            if !b_vis[nb] {
                                b_vis[nb] = true;
                                b_q.push(nb);
                            }
                        } else {
                            let na = samples[nb * 4 + 3];
                            let (nl, _, _, nc) = lab_cache[nb];
                            if na < 90 {
                                open_border += 1;
                            } else if na >= 165 && (nl < 65.0 || nc >= 18.0) {
                                host_border += 1;
                            }
                        }
                    }
                }
            }
        }
        b_ls.sort_by(f32::total_cmp);
        let l_p90 = b_ls[(b_ls.len() * 9) / 10];
        let total_border = open_border + host_border;
        if host_border > 0 && open_border * 100 <= total_border.max(1) * 15 {
            for &idx in &b_comp {
                enclosed_bright[idx] = true;
                // Also protect immediate 1px anti-aliased transition pixels against the opaque host
                let x = idx % w;
                let y = idx / w;
                for dy in -1i32..=1 {
                    for dx in -1i32..=1 {
                        let (nx, ny) = (x as i32 + dx, y as i32 + dy);
                        if nx >= 0 && ny >= 0 && nx < w as i32 && ny < h as i32 {
                            let nb = ny as usize * w + nx as usize;
                            if samples[nb * 4 + 3] >= 165 && lab_cache[nb].3 < 16.0 && lab_cache[nb].0 >= 45.0 {
                                enclosed_bright[nb] = true;
                            }
                        }
                    }
                }
            }
        } else if l_p90 >= 92.5 {
            for &idx in &b_comp {
                exposed_pure_white[idx] = true;
                // Include 1px neutral anti-aliased shoulder pixels so white hands darken without a light halo
                let x = idx % w;
                let y = idx / w;
                for dy in -1i32..=1 {
                    for dx in -1i32..=1 {
                        let (nx, ny) = (x as i32 + dx, y as i32 + dy);
                        if nx >= 0 && ny >= 0 && nx < w as i32 && ny < h as i32 {
                            let nb = ny as usize * w + nx as usize;
                            if !enclosed_bright[nb]
                                && samples[nb * 4 + 3] > 0
                                && lab_cache[nb].3 < 16.0
                                && lab_cache[nb].0 >= 48.0
                            {
                                exposed_pure_white[nb] = true;
                            }
                        }
                    }
                }
            }
        }
    }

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
        let mut strong_chrom_n = 0usize;
        let mut bright_pastel_n = 0usize;
        let mut translucent_tile_n = 0usize;
        let mut opaque_top_glyph_n = 0usize;
        let mut bright_white_n = 0usize;
        let mut dark_border_n = 0usize;
        let mut opaque_n = 0usize;
        let mut solid_opaque_n = 0usize;
        let mut solid_light_unenc_n = 0usize;
        let mut enclosed_bright_n = 0usize;
        let mut neutral_mid_3d_n = 0usize;
        let mut neutral_bright_unenc_n = 0usize;
        let mut translucent_dark_band_n = 0usize;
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
                let (l_s, _, _, c_s) = lab_cache[p];
                if enclosed_bright[p] {
                    enclosed_bright_n += 1;
                }
                if a >= 180 && c_s < 16.0 && !enclosed_bright[p] {
                    if (42.0..74.0).contains(&l_s) {
                        neutral_mid_3d_n += 1;
                    } else if l_s >= 74.0 {
                        neutral_bright_unenc_n += 1;
                    }
                }
                if a >= 215 {
                    solid_opaque_n += 1;
                    if l_s > 45.0 && !enclosed_bright[p] {
                        solid_light_unenc_n += 1;
                    }
                } else if c_s < 10.0 && l_s < 42.0 {
                    translucent_dark_band_n += 1;
                }
                if (115..=215).contains(&a) && c_s < 14.0 && (28.0..76.0).contains(&l_s) {
                    translucent_tile_n += 1;
                }
                if a >= 225 && (l_s >= 80.0 || c_s >= 24.0) {
                    opaque_top_glyph_n += 1;
                }
                if l_s >= 68.0 && c_s < 34.0 {
                    bright_pastel_n += 1;
                }
                if c_s >= 34.0 {
                    strong_chrom_n += 1;
                }
                if l_s > 45.0 {
                    light_n += 1;
                }
                if c_s >= 24.0 {
                    chrom_n += 1;
                } else if l_s >= 84.0 {
                    bright_white_n += 1;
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

        // Pearlescent / iridescent bright glyphs (e.g. Siri ring: mostly L* >= 68 with soft pastel
        // chroma C* < 34 and almost no saturated primary blocks C* >= 34) belong on the continuous
        // CIELAB iridescent-metallic curve rather than primary-chromatic branching.
        let is_iridescent_pastel = strong_chrom_n * 100 < opaque_n.max(1) * 8
            && bright_pastel_n * 100 >= opaque_n.max(1) * 55;
        let is_chromatic_comp = !is_iridescent_pastel && chrom_n * 100 >= comp.len().max(1) * 8;
        // Opaque dark lenses & dark discs/badges (including dark badges enclosing white silhouettes
        // like Contacts, since `solid_light_unenc_n` excludes topologically enclosed white cutouts!).
        let is_mostly_dark_lens = solid_opaque_n > 0
            && solid_opaque_n * 100 >= opaque_n.max(1) * 40
            && solid_light_unenc_n * 100 < solid_opaque_n * 45;
        let has_translucent_dark_band = !is_chromatic_comp
            && !is_mostly_dark_lens
            && translucent_dark_band_n * 100 >= opaque_n.max(1) * 35
            && light_n > 0;
        // Genuine frosted keycap grids (Gboard, Keys Cafe): >= 35% translucent mid-grey tile body
        // (`115 <= alpha <= 215`) carrying opaque bright/chromatic letters (`alpha >= 225`).
        // Never matches opaque 3D metallic rings or sculptures (`translucent_tile_n < 10%`).
        let has_keycap_contrast = !is_chromatic_comp
            && !is_mostly_dark_lens
            && !has_translucent_dark_band
            && translucent_tile_n * 100 >= opaque_n.max(1) * 35
            && opaque_top_glyph_n > 0;
        // Native white+dark-outlined cube/badge (e.g. Notion) where white art is EXPOSED (not enclosed inside a dark disc).
        let is_white_outlined_cube = !is_chromatic_comp
            && !is_mostly_dark_lens
            && !has_translucent_dark_band
            && !has_keycap_contrast
            && enclosed_bright_n * 100 < opaque_n.max(1) * 15
            && dark_border_n * 100 >= opaque_n.max(1) * 14
            && bright_white_n * 100 >= opaque_n.max(1) * 35;

        let has_3d_neutral_volume = neutral_mid_3d_n * 100
            >= (neutral_mid_3d_n + neutral_bright_unenc_n).max(1) * 24;

        let mut border_px = 0usize;
        for &idx in &comp {
            if samples[idx * 4 + 3] < 40 {
                continue;
            }
            let x = idx % w;
            let y = idx / w;
            let nt = (x == 0 || samples[(idx - 1) * 4 + 3] < 40)
                || (x + 1 == w || samples[(idx + 1) * 4 + 3] < 40)
                || (y == 0 || samples[(idx - w) * 4 + 3] < 40)
                || (y + 1 == h || samples[(idx + w) * 4 + 3] < 40);
            if nt {
                border_px += 1;
            }
        }
        // Thin line-art glyphs have a high perimeter-to-area ratio and need slightly
        // deeper ink on light plates so strokes do not look washed out.
        let is_thin_line_art = border_px * 100 >= opaque_n.max(1) * 45 && opaque_n < n / 4;
        let line_ink_boost = if is_thin_line_art { 5.0 * strength } else { 0.0 };

        for &idx in &comp {
            let cur_a = samples[idx * 4 + 3];
            if cur_a == 0 {
                continue;
            }
            let x = idx % w;
            let y = idx / w;
            let near_transparent = (x == 0 || samples[(idx - 1) * 4 + 3] < 40)
                || (x + 1 == w || samples[(idx + 1) * 4 + 3] < 40)
                || (y == 0 || samples[(idx - w) * 4 + 3] < 40)
                || (y + 1 == h || samples[(idx + w) * 4 + 3] < 40);
            let px = &mut samples[idx * 4..idx * 4 + 4];
            let (l_star, a_star, b_star, chroma) = lab_cache[idx];
            if is_chromatic_comp || is_mostly_dark_lens {
                if enclosed_bright[idx] {
                    // Enclosed white cutouts/highlights inside dark discs or chromatic badges stay crisp 1:1 white.
                    continue;
                }
                if is_chromatic_comp && chroma < 8.0 && l_star < 18.0 && px[3] <= 145 {
                    // Strip translucent dark plate backdrop on full-bleed chromatic icons (e.g. Maps).
                    px[3] = 0;
                } else if is_chromatic_comp && !is_mostly_dark_lens && chroma < 18.0 && l_star >= 78.0 && px[3] >= 10 && px[3] <= 199 && near_transparent {
                    // Alpha-weighted defringing on translucent bright edges (10..199): removes milky halo
                    // smoothly proportional to edge transparency.
                    let alpha_ratio = ((px[3] as f32 - 10.0) / 189.0).clamp(0.0, 1.0);
                    let keep = (0.18 + 0.27 * alpha_ratio) / strength.max(0.7);
                    px[3] = (px[3] as f32 * keep.clamp(0.12, 0.55)).round() as u8;
                    continue;
                } else if is_chromatic_comp && !is_mostly_dark_lens && has_3d_neutral_volume && chroma < 24.0 && l_star > 50.0 {
                    // 3D shaded neutral volumes attached to chromatic accents (e.g. Weather silver-white cloud
                    // in front of yellow moon): gently compress top highlights into [50..84] so the 3D silver
                    // shading stays upright, seamless, and clearly visible on #F6F6F8.
                    let w_neu = ((24.0 - chroma) / 16.0).clamp(0.0, 1.0);
                    let vol_l = 50.0 + (l_star - 50.0) * (0.68 / strength.clamp(0.85, 1.25));
                    let target_l = l_star * (1.0 - w_neu) + vol_l * w_neu;
                    let [gr, gg, gb] = cielab_to_srgb(target_l, a_star, b_star);
                    px[0] = gr;
                    px[1] = gg;
                    px[2] = gb;
                } else if is_chromatic_comp && !is_mostly_dark_lens && exposed_pure_white[idx] && bright_white_n > chrom_n / 2 {
                    // Exposed flat pure-white strokes touching chromatic accents (e.g. Clock hands):
                    // darken smoothly across the stroke & its anti-aliased shoulder with zero halo ring.
                    let u_c = ((16.0 - chroma) / 16.0).clamp(0.0, 1.0);
                    let dark_l = (18.0 - line_ink_boost * 0.4).max(12.0) + 14.0 * ((100.0 - l_star) / 52.0).clamp(0.0, 1.0);
                    let target_l = l_star * (1.0 - u_c) + dark_l * u_c;
                    let [gr, gg, gb] = cielab_to_srgb(target_l, a_star * (1.0 - u_c), b_star * (1.0 - u_c));
                    px[0] = gr;
                    px[1] = gg;
                    px[2] = gb;
                } else if is_chromatic_comp && !is_mostly_dark_lens && chroma < 10.0 && l_star > 90.0 && px[3] >= 180 {
                    // Pure exposed white (C* < 10, L* > 90) vs mid neutral grey: deepen more decisively
                    // so pure white separates cleanly from #F6F6F8 without graying out neutral greys.
                    let target_l = (75.0 - 4.0 * (strength - 1.0)).clamp(66.0, 77.0);
                    let [gr, gg, gb] = cielab_to_srgb(target_l, 0.0, 0.0);
                    px[0] = gr;
                    px[1] = gg;
                    px[2] = gb;
                } else if is_chromatic_comp && !is_mostly_dark_lens && chroma < 8.0 && l_star > 82.0 && px[3] >= 180 {
                    // Exposed pale-grey cards (e.g. Google Translate right sheet at L* ~ 85): subtle separation from #F6F6F8.
                    let [gr, gg, gb] = cielab_to_srgb(79.0, 0.0, 0.0);
                    px[0] = gr;
                    px[1] = gg;
                    px[2] = gb;
                } else if is_chromatic_comp && !is_mostly_dark_lens && chroma >= 16.0 && l_star > 70.0 {
                    // High-luminance chromatic hues (bright yellow, cyan, mint) lose contrast on #F6F6F8;
                    // apply stronger compression + subtle chroma preservation in yellow/green/cyan hues (65..210 deg).
                    let mut hue = b_star.atan2(a_star).to_degrees();
                    if hue < 0.0 {
                        hue += 360.0;
                    }
                    let is_yellow_cyan = (65.0..=210.0).contains(&hue);
                    let base_l = if is_yellow_cyan { 60.0 } else { 64.0 };
                    let cap_l = if is_yellow_cyan { 67.5 } else { 71.0 };
                    let comp_factor = (0.22 / strength.clamp(0.75, 1.35)).clamp(0.14, 0.30);
                    let target_l = (base_l + (l_star - base_l) * comp_factor).clamp(56.0, cap_l);
                    let chroma_gain = if is_yellow_cyan { 1.03 } else { 0.94 };
                    let [gr, gg, gb] = cielab_to_srgb(target_l, a_star * chroma_gain, b_star * chroma_gain);
                    px[0] = gr;
                    px[1] = gg;
                    px[2] = gb;
                }
                continue;
            } else if is_white_outlined_cube {
                let value = 255u8.saturating_sub(px[0]);
                px[0] = value;
                px[1] = value;
                px[2] = value;
                continue;
            } else if has_translucent_dark_band {
                // Planet of Lana: preserve the horizontal grey backdrop band as a distinct soft-grey
                // band on light plates while rendering the white title & subtitle in crisp dark ink.
                if l_star < 46.0 && px[3] < 210 {
                    px[0] = 166;
                    px[1] = 166;
                    px[2] = 174;
                    px[3] = (px[3] as f32 * 0.78).round().clamp(48.0, 156.0) as u8;
                } else {
                    let u = ((l_star - 46.0) / 34.0).clamp(0.0, 1.0);
                    let target_l = 74.0 * (1.0 - u) + 16.0 * u;
                    let [dr, dg, db] = cielab_to_srgb(target_l, 0.0, 0.0);
                    px[0] = dr;
                    px[1] = dg;
                    px[2] = db;
                    if u > 0.35 && px[3] >= 70 && px[3] < 238 {
                        px[3] = 238;
                    }
                }
            } else if has_keycap_contrast {
                // Gboard / Keys Cafe: map ALL neutral keycap luminances (including shaded bottom bevels L* <= 32)
                // into clean light-grey keycaps while keeping letters crisp dark (#18181B) and blending
                // chromatic letters (Keys Cafe 'K') smoothly without a grey border.
                if chroma < 25.0 {
                    let u_letter = ((l_star - 74.0) / 16.0).clamp(0.0, 1.0);
                    let w_letter = u_letter * u_letter * (3.0 - 2.0 * u_letter);
                    let cap_l = 85.0 - ((l_star - 20.0) / 54.0).clamp(0.0, 1.0) * 7.0;
                    let dark_l = 14.0;
                    let neu_l = cap_l * (1.0 - w_letter) + dark_l * w_letter;
                    let u_chr = ((chroma - 10.0) / 15.0).clamp(0.0, 1.0);
                    let w_chr = u_chr * u_chr * (3.0 - 2.0 * u_chr);
                    let target_l = neu_l * (1.0 - w_chr) + l_star.min(68.0) * w_chr;
                    let [dr, dg, db] = cielab_to_srgb(target_l, a_star * w_chr, b_star * w_chr);
                    px[0] = dr;
                    px[1] = dg;
                    px[2] = db;
                    if w_letter < 0.15 && w_chr < 0.25 && px[3] < 215 {
                        px[3] = (px[3] as f32 * 0.55).round().clamp(28.0, 128.0) as u8;
                    }
                }
            } else if comp.len() <= 250 && chroma <= 18.0 && l_star >= 55.0 {
                // Small isolated bright details (e.g. thin subtitles) need strong dark ink on light plates.
                px[0] = 28;
                px[1] = 28;
                px[2] = 32;
                if px[3] >= 70 && px[3] < 235 {
                    px[3] = 235;
                }
            } else if chroma <= 42.0 {
                // Single C^1-continuous CIELAB surface for metallic & iridescent glyphs (CapCut, Grok,
                // GitHub, Roblox, Seal, Siri): zero luminance cliffs, zero salt-and-pepper noise,
                // and preserves smooth Lanczos3 anti-aliased alpha.
                let t_l = (l_star / 100.0).clamp(0.0, 1.0);
                let l_neu = (15.0 + 24.0 * t_l - line_ink_boost).clamp(10.0, 39.0);
                let l_irid = ((24.0 + 0.42 * l_star) - line_ink_boost * 0.7).clamp(18.0, 56.0);
                let u_c = ((chroma - 4.0) / 28.0).clamp(0.0, 1.0);
                let w_irid = u_c * u_c * (3.0 - 2.0 * u_c);
                let target_l = l_neu * (1.0 - w_irid) + l_irid * w_irid;
                let c_scale = 0.25 + 0.88 * w_irid;
                let [r, g, b] = cielab_to_srgb(target_l, a_star * c_scale, b_star * c_scale);
                px[0] = r;
                px[1] = g;
                px[2] = if w_irid < 0.25 { b.saturating_add(1) } else { b };
            } else {
                // High-chroma accents (C* > 42) inside an iridescent component: keep hue, ensure contrast on #F6F6F8.
                if l_star > 66.0 {
                    let [r, g, b] = cielab_to_srgb((66.0 / strength.clamp(0.85, 1.15)).clamp(56.0, 68.0), a_star, b_star);
                    px[0] = r;
                    px[1] = g;
                    px[2] = b;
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
        if contact_shadow && !is_white_outlined_cube {
            let snap_shadow = samples.to_vec();
            for y in 0..h {
                for x in 0..w {
                    let i = y * w + x;
                    if snap_shadow[i * 4 + 3] >= 24 {
                        continue;
                    }
                    let mut near_bright = false;
                    for dy in -1i32..=1 {
                        for dx in -1i32..=1 {
                            if dx == 0 && dy == 0 {
                                continue;
                            }
                            let (nx, ny) = (x as i32 + dx, y as i32 + dy);
                            if nx >= 0 && ny >= 0 && nx < w as i32 && ny < h as i32 {
                                let nb = ny as usize * w + nx as usize;
                                if snap_shadow[nb * 4 + 3] >= 180 {
                                    let (nl, _, _) = srgb_to_cielab(
                                        snap_shadow[nb * 4],
                                        snap_shadow[nb * 4 + 1],
                                        snap_shadow[nb * 4 + 2],
                                    );
                                    if nl >= 75.0 {
                                        near_bright = true;
                                        break;
                                    }
                                }
                            }
                        }
                        if near_bright {
                            break;
                        }
                    }
                    if near_bright {
                        samples[i * 4] = 24;
                        samples[i * 4 + 1] = 24;
                        samples[i * 4 + 2] = 28;
                        samples[i * 4 + 3] = 34;
                    }
                }
            }
        }
    }
}

/// Computes the minimum WCAG contrast ratio across the four quadrants (NW, NE, SW, SE)
/// against the light plate `#F6F6F8` (`rel_lum ~= 0.925`) so bicolour icons (e.g. half-dark,
/// half-white) are caught even when the overall mean looks acceptable.
pub fn light_quadrant_min_contrast(img: &RgbaImage) -> f32 {
    let (w, h) = (img.width(), img.height());
    if w < 2 || h < 2 {
        return 21.0;
    }
    let (mx, my) = (w / 2, h / 2);
    let mut min_cr = 21.0f32;
    let lin = |c: u8| -> f32 {
        let v = c as f32 / 255.0;
        if v <= 0.04045 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) }
    };
    for (x0, x1, y0, y1) in [
        (0, mx, 0, my),
        (mx, w, 0, my),
        (0, mx, my, h),
        (mx, w, my, h),
    ] {
        let mut sum_lum = 0.0f32;
        let mut sum_w = 0.0f32;
        for y in y0..y1 {
            for x in x0..x1 {
                let p = img.get_pixel(x, y);
                if p[3] >= 64 {
                    let wt = p[3] as f32 / 255.0;
                    let lum = 0.2126 * lin(p[0]) + 0.7152 * lin(p[1]) + 0.0722 * lin(p[2]);
                    sum_lum += lum * wt;
                    sum_w += wt;
                }
            }
        }
        if sum_w >= 8.0 {
            let avg_lum = sum_lum / sum_w;
            let plate_lum = 0.925f32;
            let (hi, lo) = if plate_lum > avg_lum { (plate_lum, avg_lum) } else { (avg_lum, plate_lum) };
            let cr = (hi + 0.05) / (lo + 0.05);
            if cr < min_cr {
                min_cr = cr;
            }
        }
    }
    min_cr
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

    #[test]
    fn light_mode_inverts_connected_white_art_and_dark_inset() {
        let mut icon = RgbaImage::from_pixel(20, 20, Rgba([245, 245, 245, 255]));
        for y in 0..20 {
            for x in 0..8 {
                icon.put_pixel(x, y, Rgba([35, 35, 35, 255]));
            }
        }
        remap_light_glyph_cielab(&mut icon);
        assert!(icon.get_pixel(15, 10)[0] < 30, "light lettering must become dark");
        assert!(icon.get_pixel(3, 10)[0] > 200, "dark inset must become light");
        assert_eq!(icon.get_pixel(3, 10)[3], 255);
    }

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
        let thin_line = measure_ratio_lock((0, 0, 100, 100), (25, 0, 27, 100));
        assert!(!thin_line.is_full_bleed, "a thin line must never be expanded to cover the plate");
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

    #[test]
    fn full_bleed_neutral_keys_keep_their_shape_without_the_original_plate() {
        let mut img = RgbaImage::new(128, 128);
        for y in 8..120 {
            for x in 8..120 {
                let key = ((40..88).contains(&x) && !(26..101).contains(&y))
                    || (x < 27 && (44..94).contains(&y));
                let pixel = if key {
                    Rgba([94, 94, 94, 220])
                } else {
                    Rgba([0, 0, 0, 104 + (y / 2) as u8])
                };
                img.put_pixel(x, y, pixel);
            }
        }
        img.put_pixel(104, 64, Rgba([3, 3, 3, 255]));

        let (glyph, bbox, lock) = extract_preplated_1_to_1(&img, (8, 8, 120, 120))
            .expect("neutral edge-to-edge glyph");
        assert!(lock.is_full_bleed);
        assert_eq!(bbox, (8, 8, 120, 120));
        assert_eq!(*glyph.get_pixel(32, 8), Rgba([94, 94, 94, 220]));
        assert_eq!(*glyph.get_pixel(56, 56), Rgba([0, 0, 0, 0]));
        assert_eq!(*glyph.get_pixel(96, 56), Rgba([3, 3, 3, 255]));
    }

    #[test]
    fn extract_preplated_strips_translucent_dark_plate_glow_and_keeps_opaque_dots() {
        let mut img = RgbaImage::new(128, 128);
        for y in 8..120 {
            for x in 8..120 {
                // Smooth radial violet plate glow (TouchTunes-like) fading gently from center
                let dx = (x as f32 - 64.0).abs();
                let dy = (y as f32 - 64.0).abs();
                let d = (dx.max(dy) / 36.0).clamp(0.0, 1.0);
                let g_t = 1.0 - d;
                let r = (26.0 * g_t).round() as u8;
                let g = (6.0 * g_t).round() as u8;
                let b = (40.0 * g_t).round() as u8;
                let a = (144.0 + 9.0 * g_t).round() as u8;
                img.put_pixel(x, y, Rgba([r, g, b, a]));
            }
        }
        // Opaque purple foreground dot
        for y in 54..74 {
            for x in 54..74 {
                img.put_pixel(x, y, Rgba([181, 49, 255, 255]));
            }
        }
        let info = detect_existing_plate(&img, false).expect("plate detected");
        let (glyph, glyph_bbox, lock) = extract_preplated_1_to_1(&img, info).expect("extracted");
        assert!(!lock.is_full_bleed, "cut-out dot must stay 1:1, never full_bleed");
        assert_eq!(glyph_bbox, (54, 54, 74, 74));
        assert_eq!(glyph.dimensions(), (20, 20));
        assert_eq!(glyph.get_pixel(10, 10)[3], 255);

        // Discrete sharp-edged translucent circle (SayIt-like) MUST be preserved intact
        let mut sayit_like = RgbaImage::new(128, 128);
        for y in 8..120 {
            for x in 8..120 {
                sayit_like.put_pixel(x, y, Rgba([0, 0, 0, 140]));
            }
        }
        for y in 30..98 {
            for x in 30..98 {
                sayit_like.put_pixel(x, y, Rgba([53, 16, 28, 155]));
            }
        }
        for y in 48..80 {
            for x in 48..80 {
                sayit_like.put_pixel(x, y, Rgba([206, 11, 78, 255]));
            }
        }
        let info2 = detect_existing_plate(&sayit_like, false).expect("plate detected");
        let (_, bbox2, lock2) = extract_preplated_1_to_1(&sayit_like, info2).expect("extracted");
        assert!(!lock2.is_full_bleed);
        assert_eq!(bbox2, (30, 30, 98, 98), "sharp-edged translucent circle must not be clipped");
    }

    #[test]
    fn remap_light_glyph_darkens_white_hands_touching_accent_and_small_subtitles() {
        let mut img = RgbaImage::new(64, 64);
        // White stroke touching a yellow accent (clock hands)
        for y in 20..40 {
            for x in 20..26 {
                img.put_pixel(x, y, Rgba([248, 248, 248, 255]));
            }
        }
        for y in 36..44 {
            for x in 24..34 {
                img.put_pixel(x, y, Rgba([255, 210, 0, 255]));
            }
        }
        // Small isolated bright subtitle component
        for y in 52..55 {
            for x in 10..20 {
                img.put_pixel(x, y, Rgba([230, 230, 230, 160]));
            }
        }
        remap_light_glyph_cielab(&mut img);
        let hand_px = img.get_pixel(22, 24);
        assert!(hand_px[0] < 80 && hand_px[1] < 80, "expected dark hand, got {:?}", hand_px);
        let accent_px = img.get_pixel(30, 40);
        assert!(accent_px[0] > 180, "expected preserved yellow accent, got {:?}", accent_px);
        let sub_px = img.get_pixel(15, 53);
        assert!(sub_px[0] < 60 && sub_px[3] >= 235, "expected crisp dark subtitle, got {:?}", sub_px);
    }

    #[test]
    fn remap_light_glyph_keeps_gboard_keycap_backdrop_light_and_letters_dark() {
        let mut img = RgbaImage::new(64, 64);
        // Translucent mid-grey keycap backdrop (Gboard-like)
        for y in 4..60 {
            for x in 4..60 {
                img.put_pixel(x, y, Rgba([149, 149, 149, 180]));
            }
        }
        // Bright white letter on top
        for y in 20..44 {
            for x in 24..40 {
                img.put_pixel(x, y, Rgba([250, 250, 250, 255]));
            }
        }
        remap_light_glyph_cielab(&mut img);
        let backdrop_px = img.get_pixel(10, 10);
        assert!(
            backdrop_px[0] >= 185 && backdrop_px[3] <= 128,
            "expected light translucent keycap backdrop, got {:?}",
            backdrop_px
        );
        let letter_px = img.get_pixel(32, 32);
        assert!(letter_px[0] < 60, "expected dark keycap letter, got {:?}", letter_px);
    }

    #[test]
    fn remap_light_glyph_strips_translucent_dark_backdrop_on_chromatic_maps() {
        let mut img = RgbaImage::new(64, 64);
        // Translucent dark plate backdrop (Maps-like)
        for y in 0..64 {
            for x in 0..64 {
                img.put_pixel(x, y, Rgba([0, 0, 0, 116]));
            }
        }
        // Grey road
        for y in 20..44 {
            for x in 0..64 {
                img.put_pixel(x, y, Rgba([97, 97, 97, 154]));
            }
        }
        // Blue highway
        for y in 0..64 {
            for x in 28..36 {
                img.put_pixel(x, y, Rgba([20, 115, 255, 255]));
            }
        }
        remap_light_glyph_cielab(&mut img);
        assert_eq!(img.get_pixel(10, 10)[3], 0, "expected translucent dark backdrop stripped");
        assert_eq!(img.get_pixel(10, 32)[3], 154, "expected road kept");
        assert_eq!(img.get_pixel(32, 10)[2], 255, "expected blue highway kept");
    }

    #[test]
    fn remap_light_glyph_preserves_enclosed_white_silhouette_inside_dark_disc() {
        let mut img = RgbaImage::new(96, 96);
        // Opaque dark-grey disc (Contacts-like)
        for y in 12..84 {
            for x in 12..68 {
                img.put_pixel(x, y, Rgba([71, 71, 68, 255]));
            }
        }
        // Enclosed pure-white person silhouette inside the dark disc
        for y in 28..68 {
            for x in 28..52 {
                img.put_pixel(x, y, Rgba([255, 255, 255, 255]));
            }
        }
        // Vivid chromatic side tab (even if touching via 1px bridge)
        for y in 16..80 {
            for x in 68..84 {
                img.put_pixel(x, y, Rgba([224, 129, 7, 255]));
            }
        }
        remap_light_glyph_cielab(&mut img);
        let disc = img.get_pixel(18, 48);
        assert!(disc[0] < 95 && disc[3] == 255, "dark disc must remain dark, got {:?}", disc);
        let silhouette = img.get_pixel(40, 48);
        assert!(
            silhouette[0] >= 245 && silhouette[1] >= 245 && silhouette[2] >= 245,
            "enclosed white silhouette must stay crisp white, got {:?}",
            silhouette
        );
    }

    #[test]
    fn remap_light_glyph_renders_iridescent_ring_smoothly_without_keycap_split() {
        let mut img = RgbaImage::new(80, 80);
        // Opaque iridescent ribbon grading from bright silver (L* 94) through mid-pearl (L* 73) to cyan (C* 29)
        for x in 8..72 {
            let t = (x - 8) as f32 / 63.0;
            let r = (232.0 * (1.0 - t) + 112.0 * t).round() as u8;
            let g = (240.0 * (1.0 - t) + 195.0 * t).round() as u8;
            let b = (244.0 * (1.0 - t) + 213.0 * t).round() as u8;
            for y in 24..40 {
                img.put_pixel(x, y, Rgba([r, g, b, 255]));
            }
        }
        remap_light_glyph_cielab(&mut img);
        let mut prev_l = srgb_to_cielab(img.get_pixel(8, 32)[0], img.get_pixel(8, 32)[1], img.get_pixel(8, 32)[2]).0;
        for x in 9..72 {
            let p = img.get_pixel(x, 32);
            let cur_l = srgb_to_cielab(p[0], p[1], p[2]).0;
            assert!(
                (cur_l - prev_l).abs() < 4.0,
                "iridescent ring had discontinuous L* jump at x={x}: {prev_l} -> {cur_l}"
            );
            prev_l = cur_l;
        }
        assert!(prev_l < 65.0, "ring must maintain contrast against #F6F6F8");
    }

    #[test]
    fn extract_preplated_strips_full_specular_rim_slope_and_keeps_flat_band() {
        let mut img = RgbaImage::new(128, 128);
        for y in 7..121 {
            for x in 7..121 {
                let d_edge = (x - 7).min(120 - x).min(y - 7).min(120 - y);
                let px = match d_edge {
                    0 => Rgba([133, 133, 133, 151]),
                    1 => Rgba([103, 103, 103, 138]),
                    2 => Rgba([50, 50, 50, 118]),
                    3 => Rgba([16, 16, 16, 110]),
                    _ => Rgba([8, 8, 8, 110]),
                };
                img.put_pixel(x, y, px);
            }
        }
        // Flat interior translucent grey band (Planet of Lana-like)
        for y in 48..80 {
            for x in 10..118 {
                img.put_pixel(x, y, Rgba([61, 61, 61, 158]));
            }
        }
        let pbox = detect_existing_plate(&img, false).expect("plate detected");
        let (_, gbox, lock) = extract_preplated_1_to_1(&img, pbox).expect("extracted");
        assert!(!lock.is_full_bleed);
        assert_eq!(gbox.1, 48, "top container rim slope must be 100% removed, got {:?}", gbox);
        assert_eq!(gbox.3, 80, "bottom container rim slope must be 100% removed, got {:?}", gbox);
    }

    #[test]
    fn remap_light_glyph_deepens_bright_yellow_cyan_for_light_plate_contrast() {
        let mut img = RgbaImage::new(64, 64);
        // Bright yellow-amber glyph (L* ~ 89, C* ~ 82) that would wash out on #F6F6F8 without compression
        for y in 16..48 {
            for x in 16..48 {
                img.put_pixel(x, y, Rgba([255, 224, 50, 255]));
            }
        }
        remap_light_glyph_cielab(&mut img);
        let p = img.get_pixel(32, 32);
        let (l_out, _, b_out) = srgb_to_cielab(p[0], p[1], p[2]);
        assert!(l_out <= 72.0, "bright yellow L* should compress for light plate contrast, got {l_out}");
        assert!(b_out > 35.0, "yellow hue/chroma should remain vibrant, got b*={b_out}");
    }

    #[test]
    fn remap_light_glyph_attenuates_bright_outer_rim_light() {
        let mut img = RgbaImage::new(64, 64);
        for y in 16..48 {
            for x in 16..48 {
                img.put_pixel(x, y, Rgba([30, 120, 220, 255]));
            }
        }
        // Translucent bright rim light on outer perimeter (1px)
        for x in 16..48 {
            img.put_pixel(x, 15, Rgba([245, 245, 250, 150]));
        }
        remap_light_glyph_cielab(&mut img);
        assert!(img.get_pixel(32, 15)[3] < 80, "bright translucent outer rim should be attenuated");
        assert_eq!(img.get_pixel(32, 32)[3], 255);
    }

    #[test]
    fn remap_light_glyph_tuned_adds_contact_shadow_and_quadrant_contrast() {
        let mut half_img = RgbaImage::new(64, 64);
        for y in 16..48 {
            for x in 16..32 {
                half_img.put_pixel(x, y, Rgba([20, 20, 24, 255]));
            }
            for x in 32..48 {
                half_img.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
        }
        assert!(light_quadrant_min_contrast(&half_img) < 1.2);

        // Exposed pale-silver chromatic+neutral icon (L* ~ 87, not pure white) gets 1px contact shadow (alpha 34).
        let mut bright_img = RgbaImage::new(64, 64);
        for y in 16..48 {
            for x in 16..24 {
                bright_img.put_pixel(x, y, Rgba([220, 50, 50, 255]));
            }
            for x in 24..48 {
                bright_img.put_pixel(x, y, Rgba([218, 218, 222, 255]));
            }
        }
        remap_light_glyph_cielab_tuned(&mut bright_img, 1.0, true);
        assert_eq!(bright_img.get_pixel(48, 32)[3], 34);
    }
}
