//! Parallel batch engine with progress reporting and cooperative cancellation.

use crate::compose::Placement;
use crate::color::{linear_lut, rgba_to_oklab, Lab};
use crate::cutcache;
use crate::effects::{self, Effects};
use crate::error::{CoreError, Result};
use crate::imageops::{clean_transparent, components, decode, decode_file, resize, write_png};
use crate::lucent::{GlyphStrategy, PlateShape};
use crate::segment::{isolate, SegmentMode, SegmentOptions, SegmentResult};
use image::RgbaImage;
use rayon::prelude::*;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;

#[derive(Clone)]
pub enum Source {
    Path(PathBuf),
    Bytes(Arc<Vec<u8>>),
}

#[derive(Clone)]
pub struct Job {
    pub id: String,
    pub name: String,
    pub source: Source,
    pub output: PathBuf,
    /// Per-item manual overrides.
    pub segment: Option<SegmentOptions>,
    pub placement: Option<Placement>,
    /// When set, the glyph is placed without isolation (already a glyph).
    pub skip_isolation: bool,
    /// Plate overrides for this icon (Lightnt only; ignored otherwise).
    pub shape: Option<PlateShape>,
    /// Plate colour and alpha, RGBA (Lightnt only).
    pub backdrop: Option<[u8; 4]>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct JobResult {
    pub id: String,
    pub name: String,
    pub ok: bool,
    pub error: Option<String>,
    pub output: Option<String>,
    pub ambiguous: bool,
    pub confidence: f32,
    pub method: String,
    pub notes: Vec<String>,
}

/// Automatic cut-out: the AI model is loaded on first use, only for icons
/// whose background is busy (see `isolate_auto`).
#[derive(Clone, Debug)]
pub struct AutoAi {
    pub path: String,
    pub kind: crate::ai::ModelKind,
    pub opt: crate::ai::AiOptions,
}

/// What the cut-out uses the AI model for.
#[derive(Clone)]
pub enum AiUse {
    /// Explicit "local AI": the model removes the background of every icon that needs it.
    Explicit(Arc<crate::ai::Model>, crate::ai::AiOptions),
    /// Automatic: flat backgrounds stay on the classic path.
    Auto(AutoAi),
}

pub const NOTE_AUTO_ALPHA: &str = "auto: already cut out, alpha kept";
pub const NOTE_AUTO_FLAT: &str = "auto: flat background, flood fill";
pub const NOTE_AUTO_CLASSIC: &str = "auto: busy background, classic cut-out looks sound";
pub const NOTE_AUTO_AI: &str = "auto: complex background, AI model";
pub const NOTE_AUTO_AI_KEPT: &str = "auto: AI checked, classic cut-out kept";
pub const NOTE_AUTO_AI_MISSING: &str = "auto: complex background, AI model not available: classic";

/// Light-on-light test: the mask edge is closer than this (OKLab) to the border colour.
pub const LOW_CONTRAST: f32 = 0.10;

/// Quality of a cut-out's foreground mask, judged without the AI.
#[derive(Clone, Copy, Debug)]
pub struct MaskQuality {
    /// No foreground at all.
    pub empty: bool,
    /// Share of the image covered by the mask.
    pub cover: f32,
    /// Image sides (0..=4) the mask touches.
    pub sides: u8,
    /// Most mask pixels lie on its edge: thin strokes.
    pub thin: bool,
    /// Mean OKLab distance of the mask edge from the border colour.
    pub contrast: f32,
    /// Several pieces and no dominant one.
    pub fragmented: bool,
}

impl MaskQuality {
    /// Unusable as it is: nothing, almost all of the image, or background left around it.
    pub fn degenerate(&self) -> bool {
        self.empty || self.cover < 0.03 || self.cover > 0.85 || self.sides >= 3
    }

    /// Worth a second opinion from the AI model.
    pub fn doubtful(&self) -> bool {
        self.degenerate() || self.contrast < LOW_CONTRAST || self.fragmented
    }
}

/// Foreground of `res` as a mask over the whole source image.
pub fn full_mask(res: &SegmentResult) -> Vec<bool> {
    let (w, h) = (res.source_size.0 as usize, res.source_size.1 as usize);
    let (x0, y0) = (res.bbox.0 as usize, res.bbox.1 as usize);
    let mut mask = vec![false; w * h];
    for (x, y, p) in res.glyph.enumerate_pixels() {
        let (gx, gy) = (x0 + x as usize, y0 + y as usize);
        if gx < w && gy < h && p[3] > 127 {
            mask[gy * w + gx] = true;
        }
    }
    mask
}

/// Median OKLab colour of the image border.
fn border_colour(lab: &[Lab], w: usize, h: usize) -> Lab {
    let mut idx: Vec<usize> = (0..w).flat_map(|x| [x, (h - 1) * w + x]).collect();
    idx.extend((1..h - 1).flat_map(|y| [y * w, y * w + w - 1]));
    let med = |f: fn(&Lab) -> f32| {
        let mut v: Vec<f32> = idx.iter().map(|&i| f(&lab[i])).collect();
        v.sort_by(f32::total_cmp);
        v[v.len() / 2]
    };
    Lab { l: med(|c| c.l), a: med(|c| c.a), b: med(|c| c.b) }
}

/// Quality of the foreground of `res` (a cut-out of `img`), and that mask.
pub fn mask_quality(img: &RgbaImage, res: &SegmentResult) -> (MaskQuality, Vec<bool>) {
    let (w, h) = (img.width() as usize, img.height() as usize);
    let mask = full_mask(res);
    let count = mask.iter().filter(|&&b| b).count();
    if count == 0 {
        return (MaskQuality { empty: true, cover: 0.0, sides: 0, thin: false, contrast: 0.0, fragmented: false }, mask);
    }
    let at = |x: usize, y: usize| mask[y * w + x];
    let sides = [
        (0..w).any(|x| at(x, 0)),
        (0..w).any(|x| at(x, h - 1)),
        (0..h).any(|y| at(0, y)),
        (0..h).any(|y| at(w - 1, y)),
    ]
    .iter()
    .filter(|&&s| s)
    .count() as u8;
    let lab = rgba_to_oklab(img.as_raw(), &linear_lut());
    let mut edge = Vec::new();
    for y in 0..h {
        for x in 0..w {
            let i = y * w + x;
            let open = x == 0 || y == 0 || x + 1 == w || y + 1 == h || !mask[i - 1] || !mask[i + 1] || !mask[i - w] || !mask[i + w];
            if mask[i] && open {
                edge.push(i);
            }
        }
    }
    let border = border_colour(&lab, w, h);
    let contrast = edge.iter().map(|&i| lab[i].dist(&border)).sum::<f32>() / edge.len() as f32;
    let (_, sizes) = components(&mask, w, h);
    let pieces = sizes.iter().skip(1).filter(|&&s| s > 0).count();
    let largest = sizes.iter().skip(1).copied().max().unwrap_or(0);
    let q = MaskQuality {
        empty: false,
        cover: count as f32 / (w * h) as f32,
        sides,
        thin: edge.len() as f32 > 0.15 * count as f32,
        contrast,
        fragmented: pieces >= 4 && (largest as f32) < 0.5 * count as f32,
    };
    (q, mask)
}

/// Keep the AI mask over the classic one, once the classic cut-out was doubtful
/// and the AI ran. An unusable AI result never wins.
fn prefer_ai(c: &MaskQuality, cm: &[bool], a: &MaskQuality, am: &[bool]) -> bool {
    if a.degenerate() {
        return false;
    }
    if c.degenerate() {
        return true;
    }
    let both = cm.iter().zip(am).filter(|(x, y)| **x && **y).count() as f32;
    let (cn, an) = (cm.iter().filter(|&&b| b).count() as f32, am.iter().filter(|&&b| b).count() as f32);
    // the AI lost the thin strokes the classic found
    if c.thin && both / cn < 0.5 {
        return false;
    }
    let iou = both / (cn + an - both);
    iou < 0.5 && (c.contrast < LOW_CONTRAST || c.fragmented)
}

/// Automatic cut-out of one icon. The classic cut-out is always computed first;
/// `ai` runs only when its mask looks doubtful (see `MaskQuality`), and the AI
/// mask is used only when `prefer_ai` picks it. Failures keep the classic
/// result with a note. Transparent icons keep their alpha.
/// Opaque pixels (alpha > 127) of `img`.
fn opaque_count(img: &RgbaImage) -> usize {
    img.pixels().filter(|q| q[3] > 127).count()
}
/// Safety nets of the automatic cut-out: a cut that keeps less than 15% of the source's
/// opaque area of an already clean alpha icon is undone (the source is kept whole), and so
/// is a cut that removes more than 40% of a mostly opaque icon whose background was not flat.
/// Returns the source as it is (KeepAlpha) when a net fires.
fn safety_net(img: &RgbaImage, res: &SegmentResult) -> bool {
    if res.method.contains("plate") {
        return false;
    }
    let src = opaque_count(img).max(1) as f32;
    let kept = opaque_count(&res.glyph) as f32;
    let transparent_border = {
        let (w, h) = img.dimensions();
        let ring: Vec<_> = (0..w).flat_map(|x| [(x, 0), (x, h - 1)]).chain((0..h).flat_map(|y| [(0, y), (w - 1, y)])).collect();
        ring.iter().filter(|(x, y)| img.get_pixel(*x, *y)[3] < 16).count() as f32 / ring.len().max(1) as f32
    };
    if transparent_border > 0.6 && kept < 0.15 * src {
        return true;
    }
    let mostly_opaque = src / (img.width() * img.height()).max(1) as f32 > 0.85;
    mostly_opaque && kept < 0.6 * src && !res.method.contains("background")
}

pub fn isolate_auto(img: &RgbaImage, seg: &SegmentOptions, ai: &dyn Fn() -> std::result::Result<SegmentResult, String>) -> SegmentResult {
    let mut res = isolate(img, seg);
    let kept_whole = res.method.contains("alpha") || res.method == "ready";
    if !kept_whole && safety_net(img, &res) {
        let keep = SegmentOptions { mode: SegmentMode::KeepAlpha, ..seg.clone() };
        res = isolate(img, &keep);
        res.notes.push("auto: cut undone (safety net), source kept whole".into());
        return res;
    }
    if kept_whole {
        res.notes.push(NOTE_AUTO_ALPHA.into());
        return res;
    }
    if img.width() < 3 || img.height() < 3 {
        return res;
    }
    let (cq, cmask) = mask_quality(img, &res);
    // hard-edged pixel art on a flat background with a usable glyph: the exact-colour cut-out
    // is final; the AI model would eat the dark outline as well
    if res.notes.iter().any(|n| n.starts_with(crate::segment::NOTE_PIXEL_ART)) && !cq.degenerate() {
        res.notes.push(NOTE_AUTO_FLAT.into());
        return res;
    }
    if !cq.doubtful() {
        let busy = res.notes.iter().any(|n| n.starts_with(crate::segment::NOTE_BUSY_BACKGROUND));
        res.notes.push(if busy { NOTE_AUTO_CLASSIC } else { NOTE_AUTO_FLAT }.into());
        return res;
    }
    match ai() {
        Ok(mut r) => {
            let (aq, amask) = mask_quality(img, &r);
            if prefer_ai(&cq, &cmask, &aq, &amask) {
                r.notes.push(NOTE_AUTO_AI.into());
                r
            } else {
                res.notes.push(NOTE_AUTO_AI_KEPT.into());
                res
            }
        }
        Err(e) => {
            res.notes.push(format!("{NOTE_AUTO_AI_MISSING} ({e})"));
            res
        }
    }
}

pub struct BatchConfig {
    pub size: u32,
    /// Background pre-rendered at `size`.
    pub background: Arc<RgbaImage>,
    pub placement: Placement,
    pub segment: SegmentOptions,
    /// Max worker threads (0 = all cores).
    pub threads: usize,
    /// Lightnt rendering: the plate is built per icon from its silhouette,
    /// so `background` is ignored.
    pub lucent: Option<crate::lucent::LucentParams>,
    /// Local AI background removal: explicit, or automatic per icon.
    pub ai: Option<AiUse>,
    /// Global look options; `Effects::default()` changes nothing.
    pub effects: Effects,
    /// Folder of the cutout cache (`cutcache`); None = isolate every time.
    pub cut_cache: Option<PathBuf>,
}

/// Isolates the glyph, or reuses it from the cutout cache when the source
/// pixels and every isolation input match (see `cutcache::key`). `keep_alpha`
/// is the skip-isolation path (the glyph is already cut out). Errors come only
/// from the AI model; nothing is stored for them.
/// Notes added to an item's result when a cut-out cache is in use: the
/// Flutter side counts them ("N re-composed from cache, M re-cut") and hides them.
pub const NOTE_CACHE_HIT: &str = "cut:cache-hit";
pub const NOTE_CACHE_MISS: &str = "cut:cache-miss";
/// Note added when a saved hand edit was applied to the cut-out (the Flutter side
/// shows it as "Hand edit applied").
pub const NOTE_EDIT_APPLIED: &str = "cut:edit-applied";

/// Cache key of the cut-out of `img` under `seg` and `ai`. `keep_alpha` is the
/// skip-isolation path. Shared by the isolation and the manual-edit lookups.
pub fn cut_key(img: &RgbaImage, seg: &SegmentOptions, ai: Option<&AiUse>, keep_alpha: bool) -> String {
    cut_key_v(img, seg, ai, keep_alpha, cutcache::CACHE_VERSION)
}
/// `cut_key` as computed under an earlier cache `version` (manual edits saved then).
pub fn cut_key_v(img: &RgbaImage, seg: &SegmentOptions, ai: Option<&AiUse>, keep_alpha: bool, version: u32) -> String {
    cut_key_vp(img, seg, ai, keep_alpha, version, cutcache::PIPELINE_VERSION)
}
/// `cut_key_v` under an explicit (cache version, pipeline version) pair.
pub fn cut_key_vp(img: &RgbaImage, seg: &SegmentOptions, ai: Option<&AiUse>, keep_alpha: bool, version: u32, pipeline: u32) -> String {
    let eff = if keep_alpha { SegmentOptions { mode: SegmentMode::KeepAlpha, ..seg.clone() } } else { seg.clone() };
    let ai = ai.filter(|_| !keep_alpha);
    let ai_key = ai.map(|u| match u {
        AiUse::Explicit(m, opt) => cutcache::AiKey { model: m.kind.id(), stamp: cutcache::model_stamp(&m.path), opt: *opt },
        // the decision depends on the model file too: a new model gives new keys
        AiUse::Auto(a) => cutcache::AiKey { model: a.kind.auto_id(), stamp: cutcache::model_stamp(&a.path), opt: a.opt },
    });
    cutcache::key_for_pipeline(&cutcache::Key { image: cutcache::image_hash(img), segment: &eff, ai: ai_key }, version, pipeline)
}

pub fn isolate_cached(
    img: &RgbaImage,
    cut_cache: Option<&Path>,
    seg: &SegmentOptions,
    ai: Option<&AiUse>,
    keep_alpha: bool,
) -> std::result::Result<SegmentResult, String> {
    let (mut res, key) = isolate_base(img, cut_cache, seg, ai, keep_alpha)?;
    if let Some(dir) = cut_cache {
        // an edit saved under an earlier cache version is still applied (and never discarded)
        // earlier (pipeline, version) pairs, newest first: a hand edit is user work and survives a bump
        let applied = apply_saved_edit(&mut res, img, dir, &key)
            || (0..=cutcache::PIPELINE_VERSION).rev().any(|p| {
                (1..=cutcache::CACHE_VERSION).rev().any(|v| {
                    (v, p) != (cutcache::CACHE_VERSION, cutcache::PIPELINE_VERSION)
                        && apply_saved_edit(&mut res, img, dir, &cut_key_vp(img, seg, ai, keep_alpha, v, p))
                })
            });
        if applied {
            res.notes.push(NOTE_EDIT_APPLIED.to_string());
        }
    }
    Ok(res)
}

/// The automatic cut-out of `img` (a saved manual edit is not applied), with
/// its cache key. The key is empty when there is no cache folder.
pub fn isolate_base(
    img: &RgbaImage,
    cut_cache: Option<&Path>,
    seg: &SegmentOptions,
    ai: Option<&AiUse>,
    keep_alpha: bool,
) -> std::result::Result<(SegmentResult, String), String> {
    let already_transparent =
        seg.mode != SegmentMode::None && crate::segment::has_real_transparent_background(img);

    // Pre-plated containers (transparent corners + closed uniform inner plate)
    // still run plate detection & extraction; genuinely transparent subjects skip it.
    let pre_plate_bbox = if already_transparent {
        None
    } else {
        crate::ratio_lock::detect_existing_plate(img, false)
    };

    let eff_keep_alpha = keep_alpha || already_transparent;
    let eff = if eff_keep_alpha { SegmentOptions { mode: SegmentMode::KeepAlpha, ..seg.clone() } } else { seg.clone() };
    let ai = ai.filter(|_| !eff_keep_alpha);
    let key = cut_cache.map(|_| cut_key(img, seg, ai, eff_keep_alpha));
    if let (Some(dir), Some(k)) = (cut_cache, &key) {
        if let Some(mut r) = cutcache::load(dir, k) {
            r.notes.push(NOTE_CACHE_HIT.to_string());
            return Ok((r, key.unwrap_or_default()));
        }
    }

    // Passaggio 2 & 3: Layer 1 transparent symbol extraction (NO forced full-bleed zoom bypass!)
    let mut handled_special = false;
    let mut res = if already_transparent {
        handled_special = true;
        let (w32, h32) = img.dimensions();
        let bbox = crate::imageops::alpha_bbox(img, 1).unwrap_or((0, 0, w32, h32));
        let mut notes = vec![
            crate::segment::NOTE_READY.to_string(),
            crate::segment::NOTE_TRANSPARENT_PRESERVED.to_string(),
        ];
        if seg.mode == SegmentMode::RemoveBackground {
            notes.push("sfondo già trasparente: rimozione saltata".to_string());
        }
        SegmentResult {
            glyph: crate::imageops::crop(img, bbox.0, bbox.1, bbox.2, bbox.3),
            bbox,
            source_size: (w32, h32),
            confidence: 1.0,
            ambiguous: false,
            method: if keep_alpha || seg.mode == SegmentMode::KeepAlpha {
                "alpha".into()
            } else {
                "ready".into()
            },
            notes,
            ratio_lock: None,
        }
    } else if !keep_alpha && seg.mode == SegmentMode::Auto {
        let preplated_res = pre_plate_bbox.and_then(|pbox| {
            crate::ratio_lock::extract_preplated_1_to_1(img, pbox).map(|(glyph_1to1, gbox, lock)| {
                handled_special = true;
                SegmentResult {
                    glyph: glyph_1to1,
                    bbox: gbox,
                    source_size: img.dimensions(),
                    confidence: 1.0,
                    ambiguous: false,
                    method: "preplated:1_to_1".into(),
                    notes: vec!["ratio_lock:1_to_1".into()],
                    ratio_lock: Some(lock),
                }
            })
        });
        if let Some(r) = preplated_res {
            r
        } else {
            let mut r = match ai {
                None => isolate(img, &eff),
                Some(AiUse::Explicit(model, opt)) => crate::ai::isolate_ai(img, model, *opt)?.seg,
                Some(AiUse::Auto(a)) => isolate_auto(img, &eff, &|| {
                    let m = crate::ai::model(&a.path, a.kind)?;
                    crate::ai::isolate_ai(img, &m, a.opt).map(|r| r.seg)
                }),
            };
            // Always try to strip opaque black/colored/gradient backgrounds from the 4 corners
            // (Calendar 1-31, Copilot, ATM Milano, KFC, Flow) before falling back to full-bleed artwork.
            let kept_all = r.method == "alpha"
                || r.notes.iter().any(|n| n.contains("safety net"))
                || crate::ratio_lock::detect_full_bleed_100(&r.glyph);
            if kept_all {
                if let Some((g_edge, gbox)) = crate::core_v2::gradient_edge_stop_cutout(img) {
                    r = SegmentResult {
                        glyph: g_edge,
                        bbox: gbox,
                        source_size: img.dimensions(),
                        confidence: 0.92,
                        ambiguous: false,
                        method: "edge_stop:gradient".into(),
                        notes: vec!["edge_stop:cutout".into()],
                        ratio_lock: None,
                    };
                } else if crate::ratio_lock::is_full_bleed_artwork(img) {
                    handled_special = true;
                    let (w32, h32) = img.dimensions();
                    r = SegmentResult {
                        glyph: img.clone(),
                        bbox: (0, 0, w32, h32),
                        source_size: (w32, h32),
                        confidence: 1.0,
                        ambiguous: false,
                        method: "full_bleed:100".into(),
                        notes: vec!["full_bleed:clip_to_plate".into()],
                        ratio_lock: Some(crate::ratio_lock::OriginalRatioLock {
                            ratio_x: 1.0,
                            ratio_y: 1.0,
                            offset_x: 0.0,
                            offset_y: 0.0,
                            plate_bbox: (0, 0, w32, h32),
                            is_full_bleed: true,
                        }),
                    };
                }
            }
            r
        }
    } else {
        match ai {
            None => isolate(img, &eff),
            Some(AiUse::Explicit(model, opt)) => crate::ai::isolate_ai(img, model, *opt)?.seg,
            Some(AiUse::Auto(a)) => isolate_auto(img, &eff, &|| {
                let m = crate::ai::model(&a.path, a.kind)?;
                crate::ai::isolate_ai(img, &m, a.opt).map(|r| r.seg)
            }),
        }
    };
    if !handled_special {
        crate::ratio_lock::remove_noise_islands(&mut res.glyph, crate::ratio_lock::MIN_NOISE_ISLAND_PX);
        // before the store, so cached glyphs are already decontaminated (opaque sources only)
        crate::segment::decontaminate_edges(&mut res.glyph);
    }
    if let Some(pbox) = pre_plate_bbox.filter(|_| res.ratio_lock.is_none()) {
        if let Some((gx0, gy0, gx1, gy1)) = crate::imageops::alpha_bbox(&res.glyph, crate::ratio_lock::ALPHA_TRIM_THRESHOLD) {
            let glyph_in_src = (
                res.bbox.0 + gx0,
                res.bbox.1 + gy0,
                res.bbox.0 + gx1,
                res.bbox.1 + gy1,
            );
            res.ratio_lock = Some(crate::ratio_lock::measure_ratio_lock(pbox, glyph_in_src));
        }
    }
    let miss = key.is_some();
    if let (Some(dir), Some(k)) = (cut_cache, &key) {
        // a failed store only costs a future isolation
        let _ = cutcache::store(dir, k, &res);
    }
    // added after the store, so the saved entry stays clean
    if miss {
        res.notes.push(NOTE_CACHE_MISS.to_string());
    }
    Ok((res, key.unwrap_or_default()))
}

/// Applies the saved manual edit of `key`, if there is one: the glyph becomes
/// the composite of the cut-out, the source pixels and the mask (see
/// `maskedit::compose`). Glyphs without a matching edit are left as they are.
/// Returns true when an edit was applied.
pub fn apply_saved_edit(res: &mut SegmentResult, img: &RgbaImage, dir: &Path, key: &str) -> bool {
    let Some(e) = cutcache::load_edit(dir, key) else { return false };
    let (x0, y0, x1, y1) = res.bbox;
    if e.w != res.glyph.width() || e.h != res.glyph.height() || x1 > img.width() || y1 > img.height() || x0 > x1 || y0 > y1 {
        return false;
    }
    let src = image::imageops::crop_imm(img, x0, y0, x1 - x0, y1 - y0).to_image();
    let mut glyph = crate::maskedit::compose(&res.glyph, &src, &e.alpha, e.feather);
    crate::segment::decontaminate_edges(&mut glyph);
    res.glyph = glyph;
    true
}

pub fn process_one(img: &RgbaImage, cfg: &BatchConfig, job: &Job) -> (RgbaImage, JobResult) {
    let seg = job.segment.as_ref().unwrap_or(&cfg.segment);
    let pl = job.placement.as_ref().unwrap_or(&cfg.placement);
    let mut res = match isolate_cached(img, cfg.cut_cache.as_deref(), seg, cfg.ai.as_ref(), job.skip_isolation) {
        Ok(r) => r,
        Err(e) => {
            let mut r = isolate(img, seg);
            crate::segment::decontaminate_edges(&mut r.glyph);
            r.notes.push(format!("AI non disponibile ({e}): segmentazione classica"));
            r.ambiguous = true;
            r
        }
    };
    // a raw source taken as it is (KeepAlpha) may carry its own tile plate: it goes here, once,
    // before the common plate is composed (clean cut-outs are unchanged)
    // a genuine clean cut-out (transparent border, no tile body) keeps its own pixels; a finished
    // tile has its body stripped here like any other plated source, so the common plate is drawn once
    if seg.mode == SegmentMode::KeepAlpha && !crate::segment::is_clean_cut_out(img) {
        let pbox = crate::ratio_lock::detect_existing_plate(img, false);
        let _ = crate::lucent::strip_plated_source(&mut res.glyph);
        if let Some(pb) = pbox {
            if let Some((gx0, gy0, gx1, gy1)) = crate::imageops::alpha_bbox(&res.glyph, crate::ratio_lock::ALPHA_TRIM_THRESHOLD) {
                let glyph_in_src = (
                    res.bbox.0 + gx0,
                    res.bbox.1 + gy0,
                    res.bbox.0 + gx1,
                    res.bbox.1 + gy1,
                );
                res.ratio_lock = Some(crate::ratio_lock::measure_ratio_lock(pb, glyph_in_src));
            }
        }
    }
    // an output of this pipeline (already one plate) on a keep-alpha render is passed through,
    // except for 100% full-bleed icons which must always be clipped to the N-Studio plate.
    let plated = seg.mode == SegmentMode::KeepAlpha
        && !crate::ratio_lock::detect_full_bleed_100(img)
        && cfg.lucent.is_some()
        && img.dimensions() == (cfg.size, cfg.size)
        && crate::lucent::is_plated_output(img);
    let (mut canvas, extra) = if plated {
        (img.clone(), vec!["plated:passthrough".to_string()])
    } else {
        compose_canvas(img, &mut res, cfg, pl, job.shape, job.backdrop)
    };
    if cfg.lucent.is_some() && !plated {
        crate::lucent::clean_plate_arcs(&mut canvas);
    }
    // Universal clip-to-plate guard: never allow any pixel outside the N-Studio plate silhouette
    if !plated {
        if let Some(lp) = &cfg.lucent {
            let eff_shape = job.shape.unwrap_or(lp.shape);
            if !matches!(eff_shape, PlateShape::Original) && canvas.dimensions() == (cfg.size, cfg.size) {
                let mut dummy_notes = Vec::new();
                let mask = crate::lucent::plate_mask(img, &res.glyph, cfg.size, eff_shape, &mut dummy_notes);
                for (idx, p) in canvas.pixels_mut().enumerate() {
                    let m = mask[idx];
                    if m < 1.0 {
                        p[3] = ((p[3] as f32) * m).round().clamp(0.0, 255.0) as u8;
                    }
                }
            }
        }
    }
    clean_transparent(&mut canvas);
    let dark_plate = cfg.lucent.as_ref().map_or(true, |lp| lp.backdrop[0].max(lp.backdrop[1]).max(lp.backdrop[2]) < 128);
    let qa = crate::core_v2::auto_qa_score(&canvas, dark_plate);
    if qa < 75 {
        res.ambiguous = true;
        res.notes.push(format!("qa:{qa}"));
    }
    let r = JobResult {
        id: job.id.clone(),
        name: job.name.clone(),
        ok: true,
        error: None,
        output: None,
        ambiguous: res.ambiguous,
        confidence: res.confidence,
        method: res.method,
        notes: res.notes.into_iter().chain(extra).collect(),
    };
    (canvas, r)
}

/// Builds the icon from an isolated symbol, with the effects of `cfg`.
/// Shared by the batch and the preview, so the preview shows the export.
/// Returns the canvas and the notes the renderer added.
pub fn compose_canvas(
    img: &RgbaImage,
    res: &mut SegmentResult,
    cfg: &BatchConfig,
    pl: &Placement,
    shape: Option<PlateShape>,
    backdrop: Option<[u8; 4]>,
) -> (RgbaImage, Vec<String>) {
    let fx = &cfg.effects;
    let preserve_transparent = res
        .notes
        .iter()
        .any(|n| n == crate::segment::NOTE_TRANSPARENT_PRESERVED)
        || crate::segment::has_real_transparent_background(img);
    if res.ratio_lock.is_none() && !preserve_transparent {
        let _ = crate::core_v2::strip_sticker_outline(&mut res.glyph);
        let _ = crate::enhancer::strip_corner_badge(&mut res.glyph);
        let _ = crate::enhancer::strip_drop_shadow(&mut res.glyph);
        let _ = crate::enhancer::rescue_hairlines(&mut res.glyph);
        if let Some(lp) = &cfg.lucent {
            if !lp.nothing_tone && !lp.monochrome {
                let dark_plate = lp.backdrop[0].max(lp.backdrop[1]).max(lp.backdrop[2]) < 128;
                let _ = crate::enhancer::rescue_extreme_polarity(&mut res.glyph, dark_plate);
            }
        }
    }
    // Run the in-app edge-aware upscaler AFTER cut-out (including 1:1 ratio-locked cut-outs,
    // where ratio_lock keeps exact 1:1 target dimensions). Avoid double-resampling medium icons
    // unless the user enabled the enhancer or the cut-out glyph is very low-res (< 96px).
    let is_full_bleed = res.ratio_lock.as_ref().is_some_and(|l| l.is_full_bleed);
    let was_cut_out =
        res.method != "alpha" && res.method != "ready" && !preserve_transparent && !is_full_bleed;
    let user_mode = crate::enhancer::EnhanceMode::from_sharpen(fx.sharpen);
    let enhance_mode = if user_mode != crate::enhancer::EnhanceMode::Off {
        user_mode
    } else if was_cut_out && cfg.size >= 256 && res.glyph.width() < 96 && res.glyph.height() < 96 {
        crate::enhancer::EnhanceMode::Subtle
    } else {
        crate::enhancer::EnhanceMode::Off
    };
    if enhance_mode != crate::enhancer::EnhanceMode::Off && !is_full_bleed {
        res.glyph = crate::enhancer::enhance_glyph(&res.glyph, enhance_mode);
    }
    if let Some(rgb) = fx.recolor {
        effects::recolor(&mut res.glyph, rgb);
    }
    let (mut canvas, extra) = if let Some(lp) = &cfg.lucent {
        let mut lp = crate::lucent::with_placement(lp, pl);
        if let Some(s) = shape {
            lp.shape = s;
        }
        if let Some(b) = backdrop {
            lp.backdrop = b;
        }
        if fx.plate_tint > 0.0 {
            if let Some(mean) = effects::mean_color(&res.glyph) {
                lp.backdrop = effects::tint_backdrop(lp.backdrop, mean, fx.plate_tint);
            }
        }
        if fx.recolor.is_some() {
            // a recoloured symbol is drawn as it is, not re-tinted from the source
            lp.strategy = GlyphStrategy::AsIs;
            lp.lift_greys = false;
        }
        if lp.plate_replace {
            crate::plate_replace::render(img, cfg.size, &lp, pl)
        } else if let Some(lock) = &res.ratio_lock {
            crate::ratio_lock::render_lucent_ratio_locked(img, &res.glyph, lock, cfg.size, &lp, pl)
        } else {
            let o = crate::lucent::render(img, &res.glyph, res.bbox, cfg.size, &lp);
            (o.image, o.notes)
        }
    } else {
        let mut c = if cfg.background.width() == cfg.size {
            (*cfg.background).clone()
        } else {
            resize(&cfg.background, cfg.size, cfg.size)
        };
        crate::compose::place_on_plate(&mut c, img, res, pl);
        (c, Vec::new())
    };
    // symbol scaled up more than 2x (output size over its longest side)
    let (x0, y0, x1, y1) = res.bbox;
    let up = cfg.size as f32 / (x1 - x0).max(y1 - y0).max(1) as f32;
    if fx.sharpen > 0.0 && up > 2.0 {
        effects::unsharp(&mut canvas, fx.sharpen);
    }
    effects::adjust_color(&mut canvas, &fx.adjust);
    (canvas, extra)
}

fn run_job(job: &Job, cfg: &BatchConfig) -> Result<JobResult> {
    let img = match &job.source {
        Source::Path(p) => decode_file(p)?,
        Source::Bytes(b) => decode(b)?,
    };
    let (out, mut r) = process_one(&img, cfg, job);
    write_png(&out, &job.output)?;
    r.output = Some(job.output.to_string_lossy().to_string());
    Ok(r)
}

/// Runs all jobs in parallel. `progress(result, done, total)` is called from
/// worker threads after each item. Cancellation is checked before each item;
/// items not started are reported as cancelled.
pub fn run(
    jobs: &[Job],
    cfg: &BatchConfig,
    cancel: &AtomicBool,
    progress: &(dyn Fn(&JobResult, usize, usize) + Sync),
) -> Vec<JobResult> {
    let total = jobs.len();
    let done = AtomicUsize::new(0);
    in_pool(cfg.threads, || {
        run_jobs(jobs, cfg, cancel, &|r| {
            let d = done.fetch_add(1, Ordering::SeqCst) + 1;
            progress(r, d, total);
        })
    })
}

/// Jobs per parallel step of `run_chunked`.
pub const CHUNK: usize = 64;

/// Same output as `run`, but the jobs go through in chunks of `CHUNK`: the
/// results of a finished chunk are dropped before the next one starts, so the
/// memory held here does not grow with the number of icons. Nothing is
/// returned: every result is reported through `progress`.
pub fn run_chunked(jobs: &[Job], cfg: &BatchConfig, cancel: &AtomicBool, progress: &(dyn Fn(&JobResult, usize, usize) + Sync)) {
    let total = jobs.len();
    let done = AtomicUsize::new(0);
    in_pool(cfg.threads, || {
        for chunk in jobs.chunks(CHUNK) {
            let _ = run_jobs(chunk, cfg, cancel, &|r| {
                let d = done.fetch_add(1, Ordering::SeqCst) + 1;
                progress(r, d, total);
            });
        }
    })
}

/// Runs `work` in a pool of `threads` workers (0 = the shared pool).
fn in_pool<T: Send>(threads: usize, work: impl FnOnce() -> T + Send) -> T {
    if threads > 0 {
        match worker_pool(threads).build() {
            Ok(pool) => pool.install(work),
            Err(_) => work(),
        }
    } else {
        work()
    }
}

fn run_jobs(jobs: &[Job], cfg: &BatchConfig, cancel: &AtomicBool, progress: &(dyn Fn(&JobResult) + Sync)) -> Vec<JobResult> {
    jobs.par_iter()
        .map(|job| {
            let r = if cancel.load(Ordering::Relaxed) {
                JobResult {
                    id: job.id.clone(),
                    name: job.name.clone(),
                    ok: false,
                    error: Some(CoreError::Cancelled.to_string()),
                    output: None,
                    ambiguous: false,
                    confidence: 0.0,
                    method: String::new(),
                    notes: vec![],
                }
            } else {
                match std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| run_job(job, cfg))) {
                    Ok(Ok(r)) => r,
                    Ok(Err(e)) => failed(job, e.to_string()),
                    Err(_) => failed(job, "internal error while processing".into()),
                }
            };
            progress(&r);
            r
        })
        .collect::<Vec<_>>()
}

fn failed(job: &Job, e: String) -> JobResult {
    JobResult {
        id: job.id.clone(),
        name: job.name.clone(),
        ok: false,
        error: Some(e),
        output: None,
        ambiguous: true,
        confidence: 0.0,
        method: String::new(),
        notes: vec![],
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn batch_runs_and_cancels() {
        let t = tempfile::tempdir().unwrap();
        let mut img = RgbaImage::from_pixel(64, 64, image::Rgba([255, 255, 255, 255]));
        for y in 20..44 {
            for x in 20..44 {
                img.put_pixel(x, y, image::Rgba([200, 0, 0, 255]));
            }
        }
        let bytes = Arc::new(crate::imageops::encode_png(&img).unwrap());
        let jobs: Vec<Job> = (0..8)
            .map(|i| Job {
                id: i.to_string(),
                name: format!("i{i}"),
                source: Source::Bytes(bytes.clone()),
                output: t.path().join(format!("o{i}.png")),
                segment: None,
                placement: None,
                skip_isolation: false,
                shape: None,
                backdrop: None,
            })
            .collect();
        let cfg = BatchConfig {
            size: 96,
            background: Arc::new(RgbaImage::new(96, 96)),
            placement: Placement::default(),
            segment: SegmentOptions::default(),
            threads: 2,
            lucent: None,
            ai: None,
            effects: Effects::default(),
            cut_cache: None,
        };
        let cancel = AtomicBool::new(false);
        let r = run(&jobs, &cfg, &cancel, &|_, _, _| {});
        assert!(r.iter().all(|r| r.ok));
        assert!(t.path().join("o3.png").exists());
        let cancel = AtomicBool::new(true);
        let r = run(&jobs, &cfg, &cancel, &|_, _, _| {});
        assert!(r.iter().all(|r| !r.ok));
    }

    #[test]
    fn chunked_run_writes_the_same_pixels_as_one_shot() {
        let t = tempfile::tempdir().unwrap();
        let mut img = RgbaImage::from_pixel(48, 48, image::Rgba([255, 255, 255, 255]));
        for y in 12..36 {
            for x in 12..36 {
                img.put_pixel(x, y, image::Rgba([30, 90, 200, 255]));
            }
        }
        let bytes = Arc::new(crate::imageops::encode_png(&img).unwrap());
        // more than one chunk, so the chunk boundary is crossed
        let n = CHUNK + 5;
        let mk = |dir: &str| -> Vec<Job> {
            (0..n)
                .map(|i| Job {
                    id: i.to_string(),
                    name: format!("i{i}"),
                    source: Source::Bytes(bytes.clone()),
                    output: t.path().join(dir).join(format!("o{i}.png")),
                    segment: None,
                    placement: None,
                    skip_isolation: false,
                    shape: None,
                    backdrop: None,
                })
                .collect()
        };
        std::fs::create_dir_all(t.path().join("a")).unwrap();
        std::fs::create_dir_all(t.path().join("b")).unwrap();
        let cfg = BatchConfig {
            size: 64,
            background: Arc::new(RgbaImage::new(64, 64)),
            placement: Placement::default(),
            segment: SegmentOptions::default(),
            threads: 2,
            lucent: None,
            ai: None,
            effects: Effects::default(),
            cut_cache: None,
        };
        let cancel = AtomicBool::new(false);
        let one = run(&mk("a"), &cfg, &cancel, &|_, _, _| {});
        let seen = AtomicUsize::new(0);
        let last = AtomicUsize::new(0);
        run_chunked(&mk("b"), &cfg, &cancel, &|_, d, tot| {
            seen.fetch_add(1, Ordering::SeqCst);
            assert_eq!(tot, n);
            last.fetch_max(d, Ordering::SeqCst);
        });
        assert_eq!(seen.load(Ordering::SeqCst), n);
        assert_eq!(last.load(Ordering::SeqCst), n);
        assert!(one.iter().all(|r| r.ok));
        for i in 0..n {
            let a = std::fs::read(t.path().join("a").join(format!("o{i}.png"))).unwrap();
            let b = std::fs::read(t.path().join("b").join(format!("o{i}.png"))).unwrap();
            assert_eq!(a, b, "item {i} differs between one-shot and chunked");
        }
    }

    #[test]
    fn recolor_and_plate_override_reach_the_lucent_render() {
        let mut img = RgbaImage::from_pixel(64, 64, image::Rgba([255, 255, 255, 255]));
        for y in 20..44 {
            for x in 20..44 {
                img.put_pixel(x, y, image::Rgba([200, 0, 0, 255]));
            }
        }
        let cfg = BatchConfig {
            size: 96,
            background: Arc::new(RgbaImage::new(0, 0)),
            placement: Placement::default(),
            segment: SegmentOptions::default(),
            threads: 1,
            lucent: Some(crate::lucent::LucentParams::dark()),
            ai: None,
            effects: Effects { recolor: Some([0, 255, 0]), ..Effects::default() },
            cut_cache: None,
        };
        let job = Job {
            id: "a".into(),
            name: "a".into(),
            source: Source::Bytes(Arc::new(Vec::new())),
            output: PathBuf::new(),
            segment: None,
            placement: None,
            skip_isolation: false,
            shape: Some(PlateShape::Circle),
            backdrop: Some([255, 0, 0, 0x66]),
        };
        let (out, _) = process_one(&img, &cfg, &job);
        // the recoloured symbol keeps its alpha and gets the flat colour
        assert!(out.pixels().any(|p| p.0 == [0, 255, 0, 255]), "no recoloured pixel");
        assert!(!out.pixels().any(|p| p[0] > 150 && p[1] < 50 && p[3] > 200), "source colour left");
    }
    #[test]
    fn cutout_cache_hits_skip_isolation_and_keep_output_identical() {
        let t = tempfile::tempdir().unwrap();
        let mut img = RgbaImage::from_pixel(64, 64, image::Rgba([255, 255, 255, 255]));
        for y in 20..44 {
            for x in 20..44 {
                img.put_pixel(x, y, image::Rgba([200, 0, 0, 255]));
            }
        }
        let cfg_for = |cache: Option<PathBuf>, size: u32| BatchConfig {
            size,
            background: Arc::new(RgbaImage::from_pixel(size, size, image::Rgba([0, 0, 255, 255]))),
            placement: Placement::default(),
            segment: SegmentOptions::default(),
            threads: 1,
            lucent: None,
            ai: None,
            effects: Effects::default(),
            cut_cache: cache,
        };
        let job = Job {
            id: "a".into(),
            name: "a".into(),
            source: Source::Bytes(Arc::new(Vec::new())),
            output: PathBuf::new(),
            segment: None,
            placement: None,
            skip_isolation: false,
            shape: None,
            backdrop: None,
        };
        let count = |d: &Path| std::fs::read_dir(d).map(|rd| rd.count()).unwrap_or(0);
        let dir = t.path().join("cutouts");
        let (plain, _) = process_one(&img, &cfg_for(None, 96), &job);
        let (miss, r_miss) = process_one(&img, &cfg_for(Some(dir.clone()), 96), &job);
        assert_eq!(count(&dir), 2, "one entry: png + json");
        assert_eq!(miss.as_raw(), plain.as_raw(), "miss output differs from uncached");
        let (hit, r_hit) = process_one(&img, &cfg_for(Some(dir.clone()), 96), &job);
        assert_eq!(hit.as_raw(), plain.as_raw(), "hit output differs from uncached");
        assert_eq!(r_hit.method, r_miss.method);
        // a marked entry proves the next run reads the cache instead of isolating
        let key = cutcache::key(&cutcache::Key { image: cutcache::image_hash(&img), segment: &SegmentOptions::default(), ai: None });
        let mut marked = isolate(&img, &SegmentOptions::default());
        marked.method = "marker".into();
        cutcache::store(&dir, &key, &marked).unwrap();
        // a size change is not an isolation input: same key, cache hit
        let (_, r) = process_one(&img, &cfg_for(Some(dir.clone()), 128), &job);
        assert_eq!(r.method, "marker", "size change must reuse the cutout");
        // a tolerance change is an isolation input: new key, isolation runs
        let mut j2 = job.clone();
        j2.segment = Some(SegmentOptions { tolerance: 0.2, ..SegmentOptions::default() });
        let (_, r) = process_one(&img, &cfg_for(Some(dir.clone()), 96), &j2);
        assert_ne!(r.method, "marker", "tolerance change must not reuse the cutout");
        assert_eq!(count(&dir), 4, "second key adds png + json");
    }
}

/// Sizes the shared worker pool (matching, batches with `threads == 0`).
/// Must run before the first parallel job; later calls return false.
pub fn set_global_threads(n: usize) -> bool {
    n > 0 && worker_pool(n).build_global().is_ok()
}

/// Worker pool with named, background-priority threads.
///
/// On Android the workers are spawned from a thread of the app's top-app
/// group and inherit its nice -10, above Flutter's raster thread (-5): during
/// a batch they won the CPU over drawing and scrolling stuttered (p90 190 ms
/// on the test phone). At nice 10 they still use every idle cycle but
/// yield to the UI.
fn worker_pool(n: usize) -> rayon::ThreadPoolBuilder {
    rayon::ThreadPoolBuilder::new()
        .num_threads(n)
        .thread_name(|i| format!("icon-worker-{i}"))
        .start_handler(|_| lower_thread_priority())
}

#[cfg(target_os = "android")]
fn lower_thread_priority() {
    // who = 0 is the calling thread on Linux (nice is per thread)
    unsafe {
        libc::setpriority(libc::PRIO_PROCESS, 0, 10);
    }
    // Keep the workers off the fastest cores. On big.LITTLE phones (Phone
    // (2a) Plus: six 2.0 GHz + two 3.0 GHz cores) a niced worker still sits
    // on a big core and Flutter's UI/raster threads end up on a little one,
    // where a 120 Hz frame (8.3 ms) no longer fits. Phones with one cluster
    // keep every core.
    let slow = slow_cores();
    if slow.is_empty() {
        return;
    }
    unsafe {
        let mut set: libc::cpu_set_t = std::mem::zeroed();
        libc::CPU_ZERO(&mut set);
        for c in slow {
            libc::CPU_SET(c, &mut set);
        }
        libc::sched_setaffinity(0, std::mem::size_of::<libc::cpu_set_t>(), &set);
    }
}

/// Cores whose top frequency is below the fastest one (empty when all match
/// or the frequencies can't be read).
#[cfg(target_os = "android")]
fn slow_cores() -> Vec<usize> {
    let freqs: Vec<(usize, u64)> = (0..64)
        .map_while(|c| {
            std::fs::read_to_string(format!("/sys/devices/system/cpu/cpu{c}/cpufreq/cpuinfo_max_freq"))
                .ok()
                .map(|f| (c, f.trim().parse().unwrap_or(0)))
        })
        .collect();
    let max = freqs.iter().map(|f| f.1).max().unwrap_or(0);
    let slow: Vec<usize> = freqs.iter().filter(|f| f.1 > 0 && f.1 < max).map(|f| f.0).collect();
    // at least two cores for the workers, else don't restrict
    if slow.len() >= 2 { slow } else { Vec::new() }
}

#[cfg(not(target_os = "android"))]
fn lower_thread_priority() {}

#[cfg(test)]
mod cache_hit_tests {
    use super::*;
    use image::Rgba;
    use std::time::Instant;

    fn icon() -> RgbaImage {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([240, 240, 240, 255]));
        for y in 24..72 {
            for x in 24..72 {
                img.put_pixel(x, y, Rgba([200, 40, 30, 255]));
            }
        }
        img
    }

    fn cfg(backdrop: [u8; 4], cache: Option<PathBuf>) -> BatchConfig {
        BatchConfig {
            size: 96,
            background: Arc::new(RgbaImage::from_pixel(96, 96, Rgba(backdrop))),
            placement: Placement::default(),
            segment: SegmentOptions::default(),
            threads: 1,
            lucent: None,
            ai: None,
            effects: Effects::default(),
            cut_cache: cache,
        }
    }

    fn job() -> Job {
        Job {
            id: "a".into(),
            name: "a".into(),
            source: Source::Bytes(Arc::new(Vec::new())),
            output: PathBuf::from("a.png"),
            segment: None,
            placement: None,
            skip_isolation: false,
            shape: None,
            backdrop: None,
        }
    }

    #[test]
    fn cache_hit_is_marked_and_writes_the_same_pixels() {
        let t = tempfile::tempdir().unwrap();
        let img = icon();
        let fresh = process_one(&img, &cfg([255, 255, 255, 255], None), &job()).0;
        let (c1, r1) = process_one(&img, &cfg([255, 255, 255, 255], Some(t.path().into())), &job());
        let (c2, r2) = process_one(&img, &cfg([255, 255, 255, 255], Some(t.path().into())), &job());
        assert!(r1.notes.iter().any(|n| n == NOTE_CACHE_MISS));
        assert!(r2.notes.iter().any(|n| n == NOTE_CACHE_HIT));
        assert_eq!(c1.as_raw(), fresh.as_raw());
        assert_eq!(c2.as_raw(), fresh.as_raw());
    }

    #[test]
    fn plate_only_change_reuses_the_cut_and_matches_a_fresh_run() {
        let t = tempfile::tempdir().unwrap();
        let img = icon();
        // first processing fills the cache
        process_one(&img, &cfg([255, 255, 255, 255], Some(t.path().into())), &job());
        let t0 = Instant::now();
        let fresh = process_one(&img, &cfg([20, 20, 60, 255], None), &job()).0;
        let full = t0.elapsed();
        let t1 = Instant::now();
        let (hit, r) = process_one(&img, &cfg([20, 20, 60, 255], Some(t.path().into())), &job());
        let recomposed = t1.elapsed();
        assert!(r.notes.iter().any(|n| n == NOTE_CACHE_HIT), "plate-only change must hit the cut cache");
        assert_eq!(hit.as_raw(), fresh.as_raw(), "re-composed output must equal a fresh run");
        eprintln!("bench: full processing {full:?}, re-compose from cache {recomposed:?}");
    }

    #[test]
    fn one_run_caches_every_item_and_the_next_plate_run_has_no_misses() {
        let t = tempfile::tempdir().unwrap();
        let mut other = icon();
        other.put_pixel(0, 0, Rgba([1, 2, 3, 255]));
        let seg_override = SegmentOptions { tolerance: 0.2, ..SegmentOptions::default() };
        // a normal icon, a second source, a per-item override and an already cut
        // glyph (imported pack icon, keep-alpha path): all share one cache folder
        let jobs = [
            (icon(), job()),
            (other, job()),
            (icon(), Job { segment: Some(seg_override), ..job() }),
            (icon(), Job { skip_isolation: true, ..job() }),
        ];
        let cache = Some(t.path().to_path_buf());
        let mut misses = 0;
        for (img, j) in &jobs {
            let (_, r) = process_one(img, &cfg([255, 255, 255, 255], cache.clone()), j);
            misses += r.notes.iter().filter(|n| *n == NOTE_CACHE_MISS).count();
        }
        assert_eq!(misses, jobs.len(), "first run cuts every item once");
        let entries = std::fs::read_dir(t.path()).unwrap().flatten().filter(|e| e.path().extension().is_some_and(|x| x == "json")).count();
        assert_eq!(entries, jobs.len(), "one cache entry per item");
        // a background change now only composites
        for (img, j) in &jobs {
            let (_, r) = process_one(img, &cfg([20, 20, 60, 255], cache.clone()), j);
            assert!(r.notes.iter().any(|n| n == NOTE_CACHE_HIT), "item {}", j.name);
            assert!(!r.notes.iter().any(|n| n == NOTE_CACHE_MISS), "item {}", j.name);
        }
    }
}

#[cfg(test)]
mod auto_tests {
    use super::*;
    use crate::ai::with_ai_slot;
    use crate::imageops::crop;
    use image::Rgba;
    use std::sync::atomic::{AtomicUsize, Ordering::SeqCst};
    use std::time::Duration;

    /// Flat background of one colour with a dark square in the middle.
    fn flat_icon(seed: u8) -> RgbaImage {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([seed, 240, 240, 255]));
        for y in 30..66 {
            for x in 30..66 {
                img.put_pixel(x, y, Rgba([20, 20, 20, 255]));
            }
        }
        img
    }

    /// White square on a light yellow background: the classic cut-out finds no glyph.
    fn light_icon(seed: u8) -> RgbaImage {
        let mut img = RgbaImage::new(96, 96);
        for y in 0..96 {
            for x in 0..96 {
                let inside = (30..66).contains(&x) && (30..66).contains(&y);
                let p = if inside { [255, 255, 255] } else { [245 - seed % 5, 235, 190 + (y * 8 / 96) as u8] };
                img.put_pixel(x, y, Rgba([p[0], p[1], p[2], 255]));
            }
        }
        img
    }

    /// Hashed noise (+-40) over a diagonal colour gradient, with a white square.
    fn noisy_icon(seed: u32) -> RgbaImage {
        let mut img = RgbaImage::new(96, 96);
        for y in 0..96u32 {
            for x in 0..96u32 {
                let t = (x + y) as f32 / 192.0;
                let h = (x.wrapping_mul(73_856_093) ^ y.wrapping_mul(19_349_663) ^ seed.wrapping_mul(83_492_791)) % 81;
                let noise = h as f32 - 40.0;
                let base = [60.0 + 170.0 * t, 90.0 + 30.0 * t, 200.0 - 140.0 * t];
                let inside = (30..66).contains(&x) && (30..66).contains(&y);
                let p = if inside {
                    [250, 250, 250]
                } else {
                    [0, 1, 2].map(|c| (base[c] + noise).clamp(0.0, 255.0) as u8)
                };
                img.put_pixel(x, y, Rgba([p[0], p[1], p[2], 255]));
            }
        }
        img
    }

    /// A 6 px dark plus over diagonal red and yellow stripes.
    fn thin_stripes_icon() -> RgbaImage {
        let mut img = RgbaImage::new(96, 96);
        for y in 0..96u32 {
            for x in 0..96u32 {
                let stroke = ((45..51).contains(&x) && (20..76).contains(&y)) || ((45..51).contains(&y) && (20..76).contains(&x));
                let p = if stroke {
                    [20, 20, 40]
                } else if ((x + y) / 18) % 2 == 0 {
                    [200, 50, 50]
                } else {
                    [240, 200, 60]
                };
                img.put_pixel(x, y, Rgba([p[0], p[1], p[2], 255]));
            }
        }
        img
    }

    /// The exact glyph of `light_icon` (the white square), as an AI result would give it.
    fn square_ai(img: &RgbaImage) -> std::result::Result<SegmentResult, String> {
        let mut glyph = crop(img, 30, 30, 66, 66);
        for p in glyph.pixels_mut() {
            p[3] = 255;
        }
        Ok(SegmentResult { glyph, bbox: (30, 30, 66, 66), source_size: (96, 96), confidence: 1.0, ambiguous: false, method: "ai".into(), notes: vec![], ratio_lock: None })
    }

    fn transparent_icon() -> RgbaImage {
        let mut img = RgbaImage::new(96, 96);
        for y in 30..66 {
            for x in 30..66 {
                img.put_pixel(x, y, Rgba([20, 20, 20, 255]));
            }
        }
        img
    }

    /// Runs `isolate_auto` with an AI closure that counts its calls and answers `answer`.
    fn run_auto(img: &RgbaImage, answer: &dyn Fn(&RgbaImage) -> std::result::Result<SegmentResult, String>) -> (SegmentResult, usize) {
        let calls = AtomicUsize::new(0);
        let r = isolate_auto(img, &SegmentOptions::default(), &|| {
            calls.fetch_add(1, SeqCst);
            answer(img)
        });
        (r, calls.load(SeqCst))
    }

    #[test]
    fn fixtures_are_what_their_names_say() {
        let seg = SegmentOptions::default();
        let (flat, _) = mask_quality(&flat_icon(40), &isolate(&flat_icon(40), &seg));
        assert!(!flat.doubtful(), "{flat:?}");
        let (light, _) = mask_quality(&light_icon(0), &isolate(&light_icon(0), &seg));
        assert!(light.doubtful(), "{light:?}");
        assert!(light.degenerate(), "{light:?}");
        let (thin, _) = mask_quality(&thin_stripes_icon(), &isolate(&thin_stripes_icon(), &seg));
        assert!(thin.thin && !thin.doubtful(), "{thin:?}");
    }

    #[test]
    fn light_on_light_calls_ai_and_uses_its_mask() {
        let (r, calls) = run_auto(&light_icon(0), &square_ai);
        assert_eq!(calls, 1);
        assert!(r.notes.iter().any(|n| n == NOTE_AUTO_AI), "{:?}", r.notes);
        assert_eq!(r.bbox, (30, 30, 66, 66));
    }

    #[test]
    fn degenerate_classic_uses_ai() {
        // no glyph at all: the classic result is the whole image
        let solid = RgbaImage::from_pixel(96, 96, Rgba([200, 200, 200, 255]));
        let (r, calls) = run_auto(&solid, &square_ai);
        assert_eq!(calls, 1);
        assert!(r.notes.iter().any(|n| n == NOTE_AUTO_AI), "{:?}", r.notes);
    }

    #[test]
    fn unusable_ai_result_keeps_classic() {
        let empty = SegmentResult { glyph: RgbaImage::new(0, 0), bbox: (0, 0, 0, 0), source_size: (96, 96), confidence: 0.0, ambiguous: true, method: "ai".into(), notes: vec![], ratio_lock: None };
        let (r, calls) = run_auto(&light_icon(0), &|_| Ok(empty.clone()));
        assert_eq!(calls, 1);
        assert!(r.notes.iter().any(|n| n == NOTE_AUTO_AI_KEPT), "{:?}", r.notes);
        assert!(r.glyph.width() > 0);
    }

    #[test]
    fn noisy_gradient_keeps_classic() {
        let (r, calls) = run_auto(&noisy_icon(7), &square_ai);
        assert_eq!(calls, 0, "{:?}", r.notes);
        assert!(r.notes.iter().any(|n| n == NOTE_AUTO_FLAT || n == NOTE_AUTO_CLASSIC), "{:?}", r.notes);
    }

    #[test]
    fn thin_stripes_keep_classic() {
        let (r, calls) = run_auto(&thin_stripes_icon(), &square_ai);
        assert_eq!(calls, 0, "{:?}", r.notes);
        assert_eq!(r.glyph.width(), 56, "thin plus lost or cut short");
    }

    #[test]
    fn no_model_keeps_classic_with_note() {
        let r = isolate_auto(&light_icon(0), &SegmentOptions::default(), &|| Err("no model".to_string()));
        assert!(r.notes.iter().any(|n| n.starts_with(NOTE_AUTO_AI_MISSING)), "{:?}", r.notes);
        assert!(r.glyph.width() > 0);
    }

    #[test]
    fn flat_icons_never_call_ai() {
        let calls = AtomicUsize::new(0);
        let seg = SegmentOptions::default();
        (0..20u8).into_par_iter().for_each(|i| {
            let r = isolate_auto(&flat_icon(i * 12), &seg, &|| {
                calls.fetch_add(1, SeqCst);
                Err("must not run".to_string())
            });
            assert!(r.notes.iter().any(|n| n == NOTE_AUTO_FLAT), "{:?}", r.notes);
        });
        assert_eq!(calls.load(SeqCst), 0);
    }

    #[test]
    fn transparent_icons_keep_alpha_without_ai() {
        let calls = AtomicUsize::new(0);
        let r = isolate_auto(&transparent_icon(), &SegmentOptions::default(), &|| {
            calls.fetch_add(1, SeqCst);
            Err("must not run".to_string())
        });
        assert_eq!(calls.load(SeqCst), 0);
        assert!(r.notes.iter().any(|n| n == NOTE_AUTO_ALPHA), "{:?}", r.notes);
    }

    #[test]
    fn busy_icons_never_exceed_the_ai_slots() {
        let seg = SegmentOptions::default();
        let (now, peak, calls) = (AtomicUsize::new(0), AtomicUsize::new(0), AtomicUsize::new(0));
        let slow_ai = |img: &RgbaImage| -> std::result::Result<SegmentResult, String> {
            with_ai_slot(|| {
                calls.fetch_add(1, SeqCst);
                let n = now.fetch_add(1, SeqCst) + 1;
                peak.fetch_max(n, SeqCst);
                std::thread::sleep(Duration::from_millis(25));
                now.fetch_sub(1, SeqCst);
                square_ai(img)
            })
        };
        // more doubtful icons than the rayon pool has threads, so the slots are the limit
        (0..20u8).into_par_iter().for_each(|i| {
            let img = light_icon(i);
            let r = isolate_auto(&img, &seg, &|| slow_ai(&img));
            assert!(r.notes.iter().any(|n| n == NOTE_AUTO_AI), "{:?}", r.notes);
        });
        assert_eq!(calls.load(SeqCst), 20);
        let limit = crate::ai::ai_slot_limit();
        assert!(peak.load(SeqCst) <= limit, "peak {} > limit {}", peak.load(SeqCst), limit);
        assert!(peak.load(SeqCst) >= 1);
        assert!(limit == 2 || limit == 3);
    }

    /// Reruns the 24-icon measurement (`examples/measure_cutout.rs`) when MODEL is set.
    #[test]
    #[ignore = "reruns the measurement; needs MODEL=<path to u2netp.onnx>"]
    fn measurement_rerun_when_model_is_set() {
        let Ok(model) = std::env::var("MODEL") else { return };
        let cargo = std::env::var("CARGO").unwrap_or_else(|_| "cargo".into());
        let status = std::process::Command::new(cargo)
            .args(["run", "--release", "-j", "6", "--example", "measure_cutout"])
            .current_dir(env!("CARGO_MANIFEST_DIR"))
            .env("MODEL", model)
            .status()
            .expect("start cargo run");
        assert!(status.success());
    }
}

#[cfg(test)]
mod safety_net_regression {
    use super::*;
    use image::Rgba;

    fn result(glyph: RgbaImage, method: &str) -> SegmentResult {
        let (w, h) = glyph.dimensions();
        SegmentResult {
            glyph,
            bbox: (0, 0, w, h),
            source_size: (w, h),
            confidence: 1.0,
            ambiguous: false,
            method: method.into(),
            notes: Vec::new(),
            ratio_lock: None,
        }
    }

    /// Transparent margin, opaque light glyph covering most of the source: a cut to a
    /// small fraction of the source's opaque area is undone.
    #[test]
    fn a_cut_that_keeps_under_15_percent_of_a_clean_alpha_icon_is_undone() {
        let mut src = RgbaImage::from_pixel(100, 100, Rgba([0, 0, 0, 0]));
        for y in 10..90 {
            for x in 10..90 {
                src.put_pixel(x, y, Rgba([240, 240, 240, 255]));
            }
        }
        let tiny = RgbaImage::from_pixel(8, 8, Rgba([240, 240, 240, 255]));
        assert!(safety_net(&src, &result(tiny, "classico")));
        let half = RgbaImage::from_pixel(60, 80, Rgba([240, 240, 240, 255]));
        assert!(!safety_net(&src, &result(half, "classico")), "a 50% cut is not undone");
    }

    /// A mostly opaque tile whose cut removes over 40% is undone, unless the background
    /// was a flat colour the cut was meant to remove.
    #[test]
    fn a_mostly_opaque_tile_is_not_cut_by_more_than_40_percent() {
        let src = RgbaImage::from_pixel(100, 100, Rgba([30, 110, 216, 255]));
        let half = RgbaImage::from_pixel(60, 80, Rgba([255, 255, 255, 255]));
        assert!(safety_net(&src, &result(half.clone(), "classico")));
        assert!(!safety_net(&src, &result(half, "sfondo piatto (background)")));
    }
}

#[cfg(test)]
mod hand_edit_regression {
    use super::*;
    use image::Rgba;

    /// A hand edit saved under an earlier CACHE_VERSION (its key hashes that version) is
    /// still applied after the cache version changed: user edits are never discarded.
    #[test]
    fn hand_edit_saved_under_an_earlier_cache_version_is_applied() {
        let mut src = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 8..56 {
            for x in 8..56 {
                src.put_pixel(x, y, Rgba([200, 40, 40, 255]));
            }
        }
        let seg = SegmentOptions::default();
        let base = isolate(&src, &seg);
        let (w, h) = base.glyph.dimensions();
        let dir = tempfile::tempdir().unwrap();
        let old_key = cut_key_v(&src, &seg, None, false, cutcache::CACHE_VERSION - 1);
        assert_ne!(old_key, cut_key(&src, &seg, None, false), "legacy key must differ from the current key");
        let edit = cutcache::EditFile { w, h, alpha: vec![255; (w * h) as usize], feather: 0.0 };
        cutcache::store_edit(dir.path(), &old_key, &edit).unwrap();
        let res = isolate_cached(&src, Some(dir.path()), &seg, None, false).unwrap();
        assert!(res.notes.iter().any(|n| n == NOTE_EDIT_APPLIED), "saved edit not applied: {:?}", res.notes);
    }
}

