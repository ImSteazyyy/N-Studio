//! FFI surface used by Flutter. Thin conversion layer over `icon_core`.
//! Heavy work runs on FRB worker threads (non-`sync` functions), batches use
//! rayon internally and report progress through a stream; images move as
//! file paths whenever possible to avoid copies across the FFI boundary.

use crate::frb_generated::StreamSink;
use anyhow::{anyhow, Result};
use icon_core::{
    ai, batch, calibrate, compose, cutcache, effects, iconpack, imageops, lucent, maskedit, matching, pack, plate_shape, platealpha, segment,
    squircle, translucent,
};
use std::collections::{HashMap, VecDeque};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, OnceLock};

// ---------------------------------------------------------------- settings

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum SegMode {
    Auto,
    KeepAlpha,
    RemoveBackground,
    None,
}

#[derive(Clone, Debug)]
pub struct SegmentSettings {
    pub mode: SegMode,
    pub tolerance: f32,
    pub remove_holes: bool,
    pub refine_edges: bool,
}

#[derive(Clone, Debug)]
pub struct PlacementSettings {
    pub glyph_ratio: f32,
    pub area_ratio: f32,
    pub center_x: f32,
    pub center_y: f32,
    pub area_fit: bool,
    pub scale_mul: f32,
    pub offset_x: f32,
    pub offset_y: f32,
    /// Centre the symbol's alpha centroid instead of its box (default off).
    pub optical_centre: Option<bool>,
}

/// Global look options, applied to every icon (see icon_core effects.rs).
/// Neutral values: brightness, saturation, hue, plate_tint, sharpen 0, recolor null.
#[derive(Clone, Debug)]
pub struct EffectSettings {
    /// -1..1
    pub brightness: f32,
    /// -1..1 (-1 greyscale)
    pub saturation: f32,
    /// Hue rotation in degrees.
    pub hue: f32,
    /// Monochrome symbol colour (ARGB). None keeps the colours.
    pub recolor: Option<u32>,
    /// 0..1: plate colour pulled towards the symbol's mean colour (Lightnt).
    pub plate_tint: f32,
    /// 0..1: unsharp strength for symbols scaled up more than 2x.
    pub sharpen: f32,
}

#[flutter_rust_bridge::frb(sync)]
pub fn default_effect_settings() -> EffectSettings {
    EffectSettings { brightness: 0.0, saturation: 0.0, hue: 0.0, recolor: None, plate_tint: 0.0, sharpen: 0.0 }
}

#[derive(Clone, Debug)]
pub struct TranslucentSettings {
    pub brightness: f32,
    pub frost: f32,
    pub transparency: f32,
    pub tint: f32,
    pub contrast: f32,
    pub border: f32,
    pub reflection: f32,
    pub depth: f32,
    pub shape_ratio: f32,
    pub exponent: f32,
    pub seed: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LucentShape {
    /// Silhouette of the source icon.
    Original,
    /// Circular plate.
    Circle,
    /// Reference squircle (0.93, n 4.25).
    Squircle,
}

/// Shape Studio kinds (see native/icon_core/src/plate_shape.rs).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PlateKind {
    Circle,
    Superellipse,
    Polygon,
    Flower,
    Star,
    Teardrop,
}

/// Parametric plate shape from the Shape Studio. Flat scalars only; out-of-range
/// values are clamped in Rust. `sides` is the polygon sides (3..8), the flower
/// lobes or the star points (4..12); `corner` rounds polygon and star corners.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PlateShapeSettings {
    pub kind: PlateKind,
    pub exponent: f32,
    pub sides: u32,
    pub corner: f32,
    pub depth: f32,
    pub inner: f32,
    pub smoothing: f32,
    pub rotation: f32,
    pub size_ratio: f32,
}

impl From<&PlateShapeSettings> for lucent::PlateShape {
    fn from(c: &PlateShapeSettings) -> Self {
        use plate_shape::{ShapeKind as K, ShapeSpec};
        let kind = match c.kind {
            PlateKind::Circle => K::Circle,
            PlateKind::Superellipse => K::Superellipse,
            PlateKind::Polygon => K::Polygon,
            PlateKind::Flower => K::Flower,
            PlateKind::Star => K::Star,
            PlateKind::Teardrop => K::Teardrop,
        };
        let spec = ShapeSpec {
            kind,
            exponent: c.exponent,
            sides: c.sides,
            corner: c.corner,
            depth: c.depth,
            inner: c.inner,
            smoothing: c.smoothing,
            rotation: c.rotation,
            size_ratio: c.size_ratio,
        }
        .sanitized();
        // a plain full-size circle keeps the circle path (IconGen placement)
        if spec.kind == K::Circle && spec.size_ratio >= 0.999 && spec.rotation == 0.0 {
            lucent::PlateShape::Circle
        } else {
            lucent::PlateShape::Custom(spec)
        }
    }
}

/// Lightnt plate (see native/icon_core/src/lucent.rs).
#[derive(Clone, Debug)]
pub struct LucentSettings {
    /// Ink colour (ARGB) for the optional monochrome glyph.
    pub ink: u32,
    /// Frosted backdrop (ARGB, alpha 0x66 by default).
    pub backdrop: u32,
    pub shape: LucentShape,
    /// Shape Studio shape; when set it replaces `shape` on the plate.
    pub custom_shape: Option<PlateShapeSettings>,
    pub monochrome: bool,
    /// Two-tone "Nothing" glyph (neutral ink + accent red); plate follows the mode.
    pub nothing_tone: bool,
    /// Dedicated `PlateReplace` render mode (4.5% inset, white bg -> Lucent plate).
    pub plate_replace: bool,
    pub keep_composition: bool,
    pub glyph_scale: f32,
    pub rim: f32,
    pub launcher_shadow: bool,
    pub launcher_encode: bool,
    /// How the symbol is taken from the original (per-app override).
    pub strategy: LucentStrategy,
}

/// Per-app choice in "Regenerate" (Automatic / Plate colour / Full edge / Normal).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LucentStrategy {
    Auto,
    PlateColor,
    FullBleed,
    AsIs,
    /// Like Auto, plus: the dark tinted glow around coloured strips on the
    /// edge of a full-screen icon (Contacts' tabs) takes the plate colour.
    CleanEdge,
    /// The whole icon (a page: calendar, finished tile) covers the plate edge
    /// to edge, clipped by the shape; nothing removed, colours untouched.
    Tile,
}

#[derive(Clone, Debug)]
pub enum BackgroundSettings {
    Transparent,
    BaseImage { path: String },
    Translucent { params: TranslucentSettings },
    Lucent { params: LucentSettings },
}

impl From<&LucentSettings> for lucent::LucentParams {
    fn from(l: &LucentSettings) -> Self {
        let c = |v: u32| [((v >> 16) & 255) as u8, ((v >> 8) & 255) as u8, (v & 255) as u8];
        let b = c(l.backdrop);
        lucent::LucentParams {
            ink: c(l.ink),
            backdrop: [b[0], b[1], b[2], (l.backdrop >> 24) as u8],
            shape: match (&l.custom_shape, l.shape) {
                (Some(c), _) => c.into(),
                (None, LucentShape::Original) => lucent::PlateShape::Original,
                (None, LucentShape::Circle) => lucent::PlateShape::Circle,
                (None, LucentShape::Squircle) => lucent::PlateShape::Squircle(squircle::Shape::default()),
            },
            monochrome: l.monochrome && !l.nothing_tone,
            nothing_tone: l.nothing_tone,
            plate_replace: l.plate_replace,
            keep_composition: l.keep_composition,
            glyph_scale: l.glyph_scale,
            offset_x: 0.0,
            offset_y: 0.0,
            rim: l.rim,
            lift_greys: false,
            // dark plates only: near-neutral dark glyph pixels become light
            adapt_neutrals: !l.nothing_tone && (b[0] as u32 + b[1] as u32 + b[2] as u32) < 384,
            launcher_shadow: l.launcher_shadow,
            launcher_encode: l.launcher_encode,
            strategy: match l.strategy {
                LucentStrategy::Auto => lucent::GlyphStrategy::Auto,
                LucentStrategy::PlateColor => lucent::GlyphStrategy::PlateColor,
                LucentStrategy::FullBleed => lucent::GlyphStrategy::FullBleed,
                LucentStrategy::AsIs => lucent::GlyphStrategy::AsIs,
                LucentStrategy::CleanEdge => lucent::GlyphStrategy::CleanEdge,
                LucentStrategy::Tile => lucent::GlyphStrategy::Tile,
            },
            optical_centre: false,
        }
    }
}

fn plate_shape(s: LucentShape) -> lucent::PlateShape {
    match s {
        LucentShape::Original => lucent::PlateShape::Original,
        LucentShape::Circle => lucent::PlateShape::Circle,
        LucentShape::Squircle => lucent::PlateShape::Squircle(squircle::Shape::default()),
    }
}

/// ARGB to RGBA bytes.
fn argb_bytes(v: u32) -> [u8; 4] {
    [((v >> 16) & 255) as u8, ((v >> 8) & 255) as u8, (v & 255) as u8, (v >> 24) as u8]
}

fn effects_of(e: &Option<EffectSettings>) -> effects::Effects {
    match e {
        None => effects::Effects::default(),
        Some(e) => {
            let c = argb_bytes(e.recolor.unwrap_or(0));
            effects::Effects {
                adjust: effects::Adjust { brightness: e.brightness, saturation: e.saturation, hue: e.hue },
                recolor: e.recolor.map(|_| [c[0], c[1], c[2]]),
                plate_tint: e.plate_tint,
                sharpen: e.sharpen,
            }
        }
    }
}

fn lucent_of(b: &BackgroundSettings) -> Option<lucent::LucentParams> {
    match b {
        BackgroundSettings::Lucent { params } => Some(params.into()),
        _ => None,
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AiModelKind {
    U2netp,
    Silueta,
    IsnetGeneral,
}

/// Local AI background removal (ONNX model on disk).
#[derive(Clone, Debug)]
pub struct AiSettings {
    pub model_path: String,
    pub model: AiModelKind,
    /// Mask remap thresholds (0..1).
    pub low: f32,
    pub high: f32,
    /// Automatic: the model runs only on icons with a busy background.
    pub auto: bool,
}

#[derive(Clone, Debug)]
pub struct ProcessSettings {
    pub size: u32,
    pub background: BackgroundSettings,
    pub placement: PlacementSettings,
    pub segment: SegmentSettings,
    /// When set, the glyph is isolated by the local AI model.
    pub ai: Option<AiSettings>,
    /// Global look options (brightness, recolour, ...); None = off.
    pub effects: Option<EffectSettings>,
    /// Folder of the saved cutouts; None = isolate every time.
    pub cut_cache_dir: Option<String>,
}

fn ai_kind(k: AiModelKind) -> ai::ModelKind {
    match k {
        AiModelKind::U2netp => ai::ModelKind::U2netp,
        AiModelKind::Silueta => ai::ModelKind::Silueta,
        AiModelKind::IsnetGeneral => ai::ModelKind::IsnetGeneral,
    }
}

/// Automatic loads the model lazily (only when a busy icon needs it), so a
/// missing model is not an error here.
fn ai_of(s: &Option<AiSettings>) -> Result<Option<batch::AiUse>> {
    Ok(match s {
        None => None,
        Some(a) if a.auto => Some(batch::AiUse::Auto(batch::AutoAi {
            path: a.model_path.clone(),
            kind: ai_kind(a.model),
            opt: ai::AiOptions { low: a.low, high: a.high },
        })),
        Some(a) => Some(batch::AiUse::Explicit(
            ai::model(&a.model_path, ai_kind(a.model)).map_err(|e| anyhow!(e))?,
            ai::AiOptions { low: a.low, high: a.high },
        )),
    })
}

fn isolate_with(img: &image::RgbaImage, s: &ProcessSettings, cache: Option<&Path>) -> Result<segment::SegmentResult> {
    let ai = ai_of(&s.ai)?;
    batch::isolate_cached(img, cache, &(&s.segment).into(), ai.as_ref(), false).map_err(|e| anyhow!(e))
}

impl From<&SegmentSettings> for segment::SegmentOptions {
    fn from(s: &SegmentSettings) -> Self {
        segment::SegmentOptions {
            mode: match s.mode {
                SegMode::Auto => segment::SegmentMode::Auto,
                SegMode::KeepAlpha => segment::SegmentMode::KeepAlpha,
                SegMode::RemoveBackground => segment::SegmentMode::RemoveBackground,
                SegMode::None => segment::SegmentMode::None,
            },
            tolerance: s.tolerance,
            remove_holes: s.remove_holes,
            min_component: 0.0004,
            refine_edges: s.refine_edges,
        }
    }
}

impl From<&PlacementSettings> for compose::Placement {
    fn from(p: &PlacementSettings) -> Self {
        compose::Placement {
            glyph_ratio: p.glyph_ratio,
            area_ratio: p.area_ratio,
            center_x: p.center_x,
            center_y: p.center_y,
            fit: if p.area_fit { compose::FitMode::Area } else { compose::FitMode::MaxSide },
            scale_mul: p.scale_mul,
            offset_x: p.offset_x,
            offset_y: p.offset_y,
            optical_centre: p.optical_centre.unwrap_or(false),
        }
    }
}

fn placement_dto(p: &compose::Placement) -> PlacementSettings {
    PlacementSettings {
        glyph_ratio: p.glyph_ratio,
        area_ratio: p.area_ratio,
        center_x: p.center_x,
        center_y: p.center_y,
        area_fit: p.fit == compose::FitMode::Area,
        scale_mul: p.scale_mul,
        offset_x: p.offset_x,
        offset_y: p.offset_y,
        optical_centre: Some(p.optical_centre),
    }
}

impl From<&TranslucentSettings> for translucent::TranslucentParams {
    fn from(t: &TranslucentSettings) -> Self {
        translucent::TranslucentParams {
            brightness: t.brightness,
            frost: t.frost,
            transparency: t.transparency,
            tint: t.tint,
            contrast: t.contrast,
            border: t.border,
            reflection: t.reflection,
            depth: t.depth,
            shape: squircle::Shape { size_ratio: t.shape_ratio, exponent: t.exponent },
            seed: t.seed,
        }
    }
}

fn background_image(b: &BackgroundSettings, size: u32) -> Result<image::RgbaImage> {
    Ok(match b {
        BackgroundSettings::Transparent => compose::render_background(&compose::Background::Transparent, size),
        BackgroundSettings::BaseImage { path } => {
            let img = imageops::decode_file(Path::new(path))?;
            compose::render_background(&compose::Background::Image(Arc::new(img)), size)
        }
        BackgroundSettings::Translucent { params } => {
            compose::render_background(&compose::Background::Translucent(params.into()), size)
        }
        BackgroundSettings::Lucent { params } => {
            // plate alone, on the reference squircle silhouette
            let sq = squircle::mask(size, &squircle::Shape::default());
            let mut src = image::RgbaImage::new(size, size);
            for (p, &m) in src.pixels_mut().zip(sq.iter()) {
                *p = image::Rgba([128, 128, 128, m]);
            }
            let p: lucent::LucentParams = params.into();
            lucent::render(&src, &image::RgbaImage::new(1, 1), (0, 0, 1, 1), size, &p).image
        }
    })
}

fn check_size(size: u32) -> Result<u32> {
    if !(16..=4096).contains(&size) {
        return Err(anyhow!("output size must be between 16 and 4096 px (got {size})"));
    }
    Ok(size)
}

// ---------------------------------------------------------------- defaults

#[flutter_rust_bridge::frb(sync)]
pub fn default_segment_settings() -> SegmentSettings {
    SegmentSettings { mode: SegMode::Auto, tolerance: 0.10, remove_holes: true, refine_edges: true }
}

#[flutter_rust_bridge::frb(sync)]
pub fn default_placement_settings() -> PlacementSettings {
    placement_dto(&compose::Placement::default())
}

#[flutter_rust_bridge::frb(sync)]
pub fn default_translucent_settings() -> TranslucentSettings {
    let d = translucent::TranslucentParams::default();
    TranslucentSettings {
        brightness: d.brightness,
        frost: d.frost,
        transparency: d.transparency,
        tint: d.tint,
        contrast: d.contrast,
        border: d.border,
        reflection: d.reflection,
        depth: d.depth,
        shape_ratio: d.shape.size_ratio,
        exponent: d.shape.exponent,
        seed: d.seed,
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn default_lucent_settings(dark: bool) -> LucentSettings {
    let d = if dark { lucent::LucentParams::dark() } else { lucent::LucentParams::light() };
    let argb = |a: u8, c: [u8; 3]| ((a as u32) << 24) | ((c[0] as u32) << 16) | ((c[1] as u32) << 8) | c[2] as u32;
    LucentSettings {
        ink: argb(255, d.ink),
        backdrop: argb(d.backdrop[3], [d.backdrop[0], d.backdrop[1], d.backdrop[2]]),
        shape: LucentShape::Squircle,
        custom_shape: None,
        monochrome: d.monochrome,
        nothing_tone: false,
        plate_replace: false,
        keep_composition: d.keep_composition,
        glyph_scale: d.glyph_scale,
        rim: d.rim,
        launcher_shadow: d.launcher_shadow,
        launcher_encode: d.launcher_encode,
        strategy: LucentStrategy::Auto,
    }
}

/// Caps the shared Rust worker pool (phones: fewer threads, less heat and
/// battery). Call once at start-up, before any processing.
#[flutter_rust_bridge::frb(sync)]
pub fn set_worker_threads(n: u32) -> bool {
    icon_core::batch::set_global_threads(n as usize)
}

#[flutter_rust_bridge::frb(sync)]
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

// ---------------------------------------------------------------- preview

pub struct PreviewResult {
    pub png: Vec<u8>,
    pub glyph_png: Vec<u8>,
    pub size: u32,
    pub bbox: Vec<u32>,
    pub source_width: u32,
    pub source_height: u32,
    pub confidence: f32,
    pub ambiguous: bool,
    pub method: String,
    pub notes: Vec<String>,
}

fn preview_image(img: &image::RgbaImage, s: &ProcessSettings) -> Result<PreviewResult> {
    let size = check_size(s.size)?;
    let placement: compose::Placement = (&s.placement).into();
    let lucent = lucent_of(&s.background);
    // the batch's own canvas code: preview == export
    let background = Arc::new(if lucent.is_some() { image::RgbaImage::new(0, 0) } else { background_image(&s.background, size)? });
    let cfg = batch::BatchConfig {
        size,
        background,
        placement: placement.clone(),
        segment: segment::SegmentOptions::default(),
        threads: 1,
        lucent,
        ai: None,
        effects: effects_of(&s.effects),
        cut_cache: None,
    };
    let cache = s.cut_cache_dir.as_ref().map(PathBuf::from);
    let mut res = isolate_with(img, s, cache.as_deref())?;
    let (mut out, notes) = batch::compose_canvas(img, &mut res, &cfg, &placement, None, None);
    imageops::clean_transparent(&mut out);
    res.notes.extend(notes);
    Ok(PreviewResult {
        png: imageops::encode_png(&out)?,
        glyph_png: imageops::encode_png(&res.glyph)?,
        size,
        bbox: vec![res.bbox.0, res.bbox.1, res.bbox.2, res.bbox.3],
        source_width: res.source_size.0,
        source_height: res.source_size.1,
        confidence: res.confidence,
        ambiguous: res.ambiguous,
        method: res.method,
        notes: res.notes,
    })
}

/// Composes one icon from a file and returns PNG bytes (preview / single export).
pub fn preview_file(path: String, settings: ProcessSettings) -> Result<PreviewResult> {
    let img = imageops::decode_file(Path::new(&path))?;
    preview_image(&img, &settings)
}

pub fn preview_bytes(bytes: Vec<u8>, settings: ProcessSettings) -> Result<PreviewResult> {
    let img = imageops::decode(&bytes)?;
    preview_image(&img, &settings)
}

/// Renders only the background (live preview of Translucent / base).
pub fn render_background_png(background: BackgroundSettings, size: u32) -> Result<Vec<u8>> {
    let size = check_size(size)?;
    Ok(imageops::encode_png(&background_image(&background, size)?)?)
}

/// Renders a glyph PNG (already isolated) on the given background.
pub fn compose_glyph_png(glyph_png: Vec<u8>, settings: ProcessSettings) -> Result<Vec<u8>> {
    let size = check_size(settings.size)?;
    let decoded = imageops::decode(&glyph_png)?;
    let already_transparent = segment::has_real_transparent_background(&decoded);
    // Preserve soft semi-transparent halos (alpha >= 1) when the source already
    // has a transparent background; otherwise trim invisible margins as before.
    let (bbox, glyph) = if already_transparent {
        let (w, h) = decoded.dimensions();
        let b = imageops::alpha_bbox(&decoded, 1).unwrap_or((0, 0, w, h));
        (b, imageops::crop(&decoded, b.0, b.1, b.2, b.3))
    } else {
        let g = compose::crop_to_content(&decoded);
        ((0, 0, g.width(), g.height()), g)
    };
    let pl: compose::Placement = (&settings.placement).into();
    if let Some(lp) = lucent_of(&settings.background) {
        let src_ref = if already_transparent { &decoded } else { &glyph };
        let mut o = lucent::render(src_ref, &glyph, bbox, size, &lucent::with_placement(&lp, &pl)).image;
        imageops::clean_transparent(&mut o);
        return Ok(imageops::encode_png(&o)?);
    }
    let mut bg = background_image(&settings.background, size)?;
    if already_transparent {
        let res = segment::SegmentResult {
            glyph,
            bbox,
            source_size: decoded.dimensions(),
            confidence: 1.0,
            ambiguous: false,
            method: "ready".into(),
            notes: vec![
                segment::NOTE_READY.to_string(),
                segment::NOTE_TRANSPARENT_PRESERVED.to_string(),
            ],
            ratio_lock: None,
        };
        compose::place_on_plate(&mut bg, &decoded, &res, &pl);
    } else {
        compose::place_glyph(&mut bg, &glyph, &pl);
    }
    imageops::clean_transparent(&mut bg);
    Ok(imageops::encode_png(&bg)?)
}

/// Writes PNG bytes to a file (creates parent folders). Refuses to overwrite
/// unless `overwrite` is true.
pub fn write_file(path: String, bytes: Vec<u8>, overwrite: bool) -> Result<()> {
    let p = PathBuf::from(&path);
    if p.exists() && !overwrite {
        return Err(anyhow!("{path} already exists"));
    }
    if let Some(parent) = p.parent() {
        std::fs::create_dir_all(parent)?;
    }
    std::fs::write(p, bytes)?;
    Ok(())
}

/// Width/height of an image file (header decode only).
pub fn image_dimensions(path: String) -> Result<Vec<u32>> {
    let (w, h) = image::image_dimensions(&path)?;
    Ok(vec![w, h])
}

/// Resizes an image to a square PNG thumbnail.
pub fn thumbnail_png(path: String, size: u32) -> Result<Vec<u8>> {
    let img = imageops::decode_file(Path::new(&path))?;
    let (w, h) = img.dimensions();
    let s = size as f32 / w.max(h) as f32;
    let t = imageops::resize(&img, ((w as f32 * s).round() as u32).max(1), ((h as f32 * s).round() as u32).max(1));
    Ok(imageops::encode_png(&t)?)
}

/// Copies an image into `dest` as PNG RGBA (used to import base icons).
pub fn import_as_png(src: String, dest: String) -> Result<Vec<u32>> {
    let img = imageops::decode_file(Path::new(&src))?;
    imageops::write_png(&img, Path::new(&dest))?;
    Ok(vec![img.width(), img.height()])
}

/// Result of [`match_plate_alpha`].
#[derive(Clone, Debug)]
pub struct PlateMatch {
    /// Plate alpha (0..1) the targets were brought to.
    pub reference: f32,
    /// Targets rewritten.
    pub changed: u32,
    /// Targets left as they were (already equal, or a fully opaque plate).
    pub unchanged: u32,
}

/// Brings the plate of every `targets` icon (PNG files, rewritten in place) to
/// the transparency of the pack. `style` (0..1, 0 included) is the plate
/// alpha the pack's icons are drawn with and wins when given; with a negative
/// `style` the median plate alpha of the `references` icons is used instead.
pub fn match_plate_alpha(targets: Vec<String>, references: Vec<String>, style: f32) -> Result<PlateMatch> {
    let reference = if style >= 0.0 {
        style.min(1.0)
    } else {
        let mut measured: Vec<f32> = references
            .iter()
            .filter_map(|r| imageops::decode_file(Path::new(r)).ok())
            .filter_map(|img| platealpha::plate_alpha(&img))
            .collect();
        platealpha::median(&mut measured).ok_or_else(|| anyhow!("no reference icon to measure"))?
    };
    let (mut changed, mut unchanged) = (0u32, 0u32);
    for t in &targets {
        let path = Path::new(t);
        let mut img = imageops::decode_file(path)?;
        let own = platealpha::plate_alpha(&img);
        match own {
            Some(own) if platealpha::remap_plate_alpha(&mut img, own, reference) => {
                imageops::write_png(&img, path)?;
                changed += 1;
            }
            _ => unchanged += 1,
        }
    }
    Ok(PlateMatch { reference, changed, unchanged })
}

/// [`match_plate_alpha`] for one PNG in memory (the Studio preview): its plate
/// is brought to `reference` (0..1); the same bytes come back when there is
/// nothing to change.
pub fn match_plate_alpha_png(png: Vec<u8>, reference: f32) -> Result<Vec<u8>> {
    let mut img = imageops::decode(&png)?;
    match platealpha::plate_alpha(&img) {
        Some(own) if platealpha::remap_plate_alpha(&mut img, own, reference.clamp(0.0, 1.0)) => Ok(imageops::encode_png(&img)?),
        _ => Ok(png),
    }
}

// ---------------------------------------------------------------- batch

#[flutter_rust_bridge::frb(opaque)]
pub struct CancelToken {
    flag: Arc<AtomicBool>,
}

impl CancelToken {
    #[flutter_rust_bridge::frb(sync)]
    pub fn new() -> CancelToken {
        CancelToken { flag: Arc::new(AtomicBool::new(false)) }
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn cancel(&self) {
        self.flag.store(true, Ordering::SeqCst);
    }

    #[flutter_rust_bridge::frb(sync)]
    pub fn is_cancelled(&self) -> bool {
        self.flag.load(Ordering::SeqCst)
    }

    #[flutter_rust_bridge::frb(ignore)]
    fn handle(&self) -> Arc<AtomicBool> {
        self.flag.clone()
    }
}

pub struct BatchItem {
    pub id: String,
    pub name: String,
    pub path: Option<String>,
    pub bytes: Option<Vec<u8>>,
    pub output: String,
    pub segment: Option<SegmentSettings>,
    pub placement: Option<PlacementSettings>,
    pub skip_isolation: bool,
    /// Per-icon plate shape (Lightnt only); None = the global shape.
    pub shape: Option<LucentShape>,
    /// Per-icon plate colour, ARGB (Lightnt only); None = the global colour.
    pub backdrop: Option<u32>,
}

#[derive(Clone, Debug)]
pub struct ItemResult {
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

pub struct BatchProgress {
    pub result: ItemResult,
    pub done: u32,
    pub total: u32,
}

fn item_result(r: &batch::JobResult) -> ItemResult {
    ItemResult {
        id: r.id.clone(),
        name: r.name.clone(),
        ok: r.ok,
        error: r.error.clone(),
        output: r.output.clone(),
        ambiguous: r.ambiguous,
        confidence: r.confidence,
        method: r.method.clone(),
        notes: r.notes.clone(),
    }
}

/// Processes all items in parallel, streaming one progress event per item.
/// Never overwrites the source: an output path equal to the input is rejected.
pub fn run_batch(
    items: Vec<BatchItem>,
    settings: ProcessSettings,
    threads: u32,
    cancel: &CancelToken,
    sink: StreamSink<BatchProgress>,
) -> Result<()> {
    let size = check_size(settings.size)?;
    let bg = Arc::new(background_image(&settings.background, size)?);
    let mut jobs = Vec::with_capacity(items.len());
    for it in items {
        let source = match (it.path, it.bytes) {
            (Some(p), _) => {
                if Path::new(&p) == Path::new(&it.output) {
                    return Err(anyhow!("output would overwrite the original: {p}"));
                }
                batch::Source::Path(PathBuf::from(p))
            }
            (None, Some(b)) => batch::Source::Bytes(Arc::new(b)),
            _ => return Err(anyhow!("item {} has neither path nor bytes", it.name)),
        };
        jobs.push(batch::Job {
            id: it.id,
            name: it.name,
            source,
            output: PathBuf::from(it.output),
            segment: it.segment.as_ref().map(Into::into),
            placement: it.placement.as_ref().map(Into::into),
            skip_isolation: it.skip_isolation,
            shape: it.shape.map(plate_shape),
            backdrop: it.backdrop.map(argb_bytes),
        });
    }
    let cfg = batch::BatchConfig {
        size,
        background: bg,
        placement: (&settings.placement).into(),
        segment: (&settings.segment).into(),
        threads: threads as usize,
        lucent: lucent_of(&settings.background),
        ai: ai_of(&settings.ai)?,
        effects: effects_of(&settings.effects),
        cut_cache: settings.cut_cache_dir.as_ref().map(PathBuf::from),
    };
    let flag = cancel.handle();
    let sink = std::sync::Mutex::new(sink);
    batch::run_chunked(&jobs, &cfg, &flag, &|r, done, total| {
        if let Ok(s) = sink.lock() {
            let _ = s.add(BatchProgress { result: item_result(r), done: done as u32, total: total as u32 });
        }
    });
    Ok(())
}

// ---------------------------------------------------------------- calibration

pub struct CalibrationSample {
    pub name: String,
    pub bbox: Vec<f32>,
    pub max_side_ratio: f32,
    pub area_ratio: f32,
    pub center_x: f32,
    pub center_y: f32,
    pub method: String,
    pub outlier: bool,
    pub error: Option<String>,
}

pub struct CalibrationOutput {
    pub placement: PlacementSettings,
    pub max_side_mad: f32,
    pub center_mad: f32,
    /// left, top, right, bottom (fractions of the canvas)
    pub margins: Vec<f32>,
    /// x0, y0, x1, y1 (fractions)
    pub useful_area: Vec<f32>,
    pub median_aspect: f32,
    pub inliers: u32,
    pub samples: Vec<CalibrationSample>,
}

/// Robust calibration from correctly composed examples. `base_path` is the
/// base icon the examples were composed on (optional).
pub fn calibrate_base(base_path: Option<String>, sample_paths: Vec<String>) -> Result<CalibrationOutput> {
    if sample_paths.is_empty() {
        return Err(anyhow!("no calibration samples"));
    }
    let base = match base_path {
        Some(p) => Some(imageops::decode_file(Path::new(&p))?),
        None => None,
    };
    let mut measures = Vec::new();
    for p in &sample_paths {
        let name = Path::new(p).file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default();
        match imageops::decode_file(Path::new(p)) {
            Ok(img) => measures.push(calibrate::measure_sample(&name, base.as_ref(), &img)),
            Err(e) => measures.push(calibrate::SampleMeasure {
                name,
                bbox: [0.0; 4],
                max_side_ratio: 0.0,
                area_ratio: 0.0,
                width_ratio: 0.0,
                height_ratio: 0.0,
                center_x: 0.0,
                center_y: 0.0,
                method: String::new(),
                outlier: true,
                error: Some(e.to_string()),
            }),
        }
    }
    let c = calibrate::aggregate(&mut measures);
    if c.inliers == 0 {
        return Err(anyhow!("no usable calibration sample"));
    }
    Ok(CalibrationOutput {
        placement: placement_dto(&c.placement),
        max_side_mad: c.max_side_mad,
        center_mad: c.center_mad,
        margins: vec![c.margin_left, c.margin_top, c.margin_right, c.margin_bottom],
        useful_area: c.useful_area.to_vec(),
        median_aspect: c.median_aspect,
        inliers: c.inliers,
        samples: c
            .samples
            .iter()
            .map(|s| CalibrationSample {
                name: s.name.clone(),
                bbox: s.bbox.to_vec(),
                max_side_ratio: s.max_side_ratio,
                area_ratio: s.area_ratio,
                center_x: s.center_x,
                center_y: s.center_y,
                method: s.method.clone(),
                outlier: s.outlier,
                error: s.error.clone(),
            })
            .collect(),
    })
}

// ---------------------------------------------------------------- packs / files

pub struct PackImage {
    pub rel: String,
    pub abs: String,
    pub output_rel: String,
    /// Decoded size in pixels (the chosen density copy); 0 when unreadable.
    pub width: u32,
    pub height: u32,
}

pub struct AppfilterItem {
    pub component: String,
    pub drawable: String,
}

pub struct PackInfo {
    pub root: String,
    pub images: Vec<PackImage>,
    pub appfilter: Option<String>,
    pub appfilter_items: Vec<AppfilterItem>,
    pub missing_drawables: Vec<String>,
    pub unmapped_icons: Vec<String>,
    pub other_files: u32,
    pub notes: Vec<String>,
}

fn pack_info(s: pack::PackScan) -> PackInfo {
    PackInfo {
        root: s.root.to_string_lossy().to_string(),
        images: s
            .images
            .iter()
            .map(|i| PackImage {
                rel: i.rel.clone(),
                abs: i.abs.to_string_lossy().to_string(),
                output_rel: pack::output_rel(&i.rel),
                width: i.px.0,
                height: i.px.1,
            })
            .collect(),
        appfilter: s.appfilter.map(|p| p.to_string_lossy().to_string()),
        appfilter_items: s
            .appfilter_entries
            .iter()
            .map(|e| AppfilterItem { component: e.component.clone(), drawable: e.drawable.clone() })
            .collect(),
        missing_drawables: s.missing_drawables,
        unmapped_icons: s.unmapped_icons,
        other_files: s.others.len() as u32,
        notes: s.notes,
    }
}

/// Opens an icon pack from a folder or ZIP. ZIPs are extracted in `work_dir`.
pub fn open_pack(input: String, work_dir: String) -> Result<PackInfo> {
    Ok(pack_info(pack::open_pack(Path::new(&input), Path::new(&work_dir))?))
}

/// Copies appfilter/metadata into `out_dir`, optionally zipping the result.
pub fn finalize_pack(root: String, out_dir: String, zip_path: Option<String>) -> Result<Vec<String>> {
    let scan = pack::open_pack(Path::new(&root), Path::new(&out_dir))?;
    let mut notes = pack::copy_pack_metadata(&scan, Path::new(&out_dir))?;
    if let Some(z) = zip_path {
        let n = pack::zip_dir(Path::new(&out_dir), Path::new(&z))?;
        notes.push(format!("{n} files written to {z}"));
    }
    Ok(notes)
}

pub fn zip_directory(dir: String, zip_path: String) -> Result<u32> {
    Ok(pack::zip_dir(Path::new(&dir), Path::new(&zip_path))?)
}

/// Expands files, folders and ZIPs into a flat list of importable images.
/// ZIPs are extracted under `work_dir/<n>`.
pub fn collect_images(inputs: Vec<String>, work_dir: String) -> Result<Vec<PackImage>> {
    let mut out = Vec::new();
    for (k, input) in inputs.iter().enumerate() {
        let p = Path::new(input);
        if p.is_file() && pack::is_image(p) {
            let Some(fname) = p.file_name() else {
                continue;
            };
            let name = fname.to_string_lossy().to_string();
            let (width, height) = pack::header_px(p);
            out.push(PackImage { output_rel: pack::output_rel(&name), rel: name, abs: input.clone(), width, height });
            continue;
        }
        let ext = p.extension().and_then(|e| e.to_str()).unwrap_or("").to_ascii_lowercase();
        if p.is_dir() || ext == "zip" || ext == "apk" {
            let scan = pack::open_pack(p, &Path::new(&work_dir).join(format!("import_{k}")))?;
            for i in scan.images {
                out.push(PackImage {
                    output_rel: pack::output_rel(&i.rel),
                    width: i.px.0,
                    height: i.px.1,
                    rel: i.rel,
                    abs: i.abs.to_string_lossy().to_string(),
                });
            }
        }
    }
    Ok(out)
}

// ---------------------------------------------------------------- android icon pack

#[flutter_rust_bridge::frb]
pub struct IconPackApp {
    pub label: String,
    pub package: String,
    pub activity: String,
    pub png: String,
    /// 1..31: one day of a dynamic calendar icon, 0 for a normal icon.
    #[frb(default = 0)]
    pub calendar_day: u32,
    /// True for a clock app: dynamic clock plus static 10:10 item (`png` unused).
    #[frb(default = false)]
    pub clock: bool,
    /// Clock plate and glyph colours as 0xRRGGBB; 0 keeps the default colours.
    #[frb(default = 0)]
    pub clock_plate: u32,
    #[frb(default = 0)]
    pub clock_glyph: u32,
    /// Dark-plate PNG of this icon (night resources); empty: the day PNG serves at night.
    #[frb(default = "")]
    pub night_png: String,
}

/// Clock entries of an icon pack: `<dynamic-clock>` elements and clock `<item>`s.
pub struct ClockReportInfo {
    pub dynamic: u32,
    pub clock_items: u32,
    /// `pkg/activity` of each clock item.
    pub components: Vec<String>,
}

/// Studio / Pack Inspector: how many clock entries an icon pack declares.
pub fn find_clock_report(input: String, work_dir: String) -> Result<ClockReportInfo> {
    let r = icon_core::clock::find_clock_report(Path::new(&input), Path::new(&work_dir))?;
    Ok(ClockReportInfo { dynamic: r.dynamic, clock_items: r.clock_items, components: r.components })
}

fn rgb_of(v: u32) -> [u8; 3] {
    [(v >> 16) as u8, (v >> 8) as u8, v as u8]
}

/// One day of a dynamic calendar icon found in an icon pack.
pub struct CalendarIconInfo {
    pub component: String,
    pub package: String,
    pub activity: String,
    pub prefix: String,
    pub day: u32,
    pub path: String,
}

/// Studio › "Calendario da un icon pack": only the calendar icons of a pack
/// (APK, ZIP or folder), every day it has, highest density.
pub fn find_calendar_icons(input: String, work_dir: String) -> Result<Vec<CalendarIconInfo>> {
    let v = icon_core::calendar::find_calendar_icons(Path::new(&input), Path::new(&work_dir))?;
    Ok(v.into_iter()
        .map(|c| CalendarIconInfo { component: c.component, package: c.package, activity: c.activity, prefix: c.prefix, day: c.day, path: c.path.to_string_lossy().to_string() })
        .collect())
}

pub struct IconPackResult {
    pub out_dir: String,
    pub zip: Option<String>,
    pub icons: u32,
    pub notes: Vec<String>,
}

pub fn build_icon_pack(apps: Vec<IconPackApp>, out_dir: String, pack_name: String, zip_path: Option<String>) -> Result<IconPackResult> {
    // the clock colours come from the app's current look (first clock app that sets them)
    let clock_colors = apps.iter().find(|a| a.clock && (a.clock_plate != 0 || a.clock_glyph != 0)).map(|a| icon_core::clock::ClockColors {
        plate: if a.clock_plate != 0 { rgb_of(a.clock_plate) } else { icon_core::clock::DEFAULT_COLORS.plate },
        glyph: if a.clock_glyph != 0 { rgb_of(a.clock_glyph) } else { icon_core::clock::DEFAULT_COLORS.glyph },
    });
    let has_clock = apps.iter().any(|a| a.clock);
    let entries: Vec<iconpack::IconPackEntry> = apps
        .into_iter()
        .map(|a| iconpack::IconPackEntry { label: a.label, package: a.package, activity: a.activity, png: PathBuf::from(a.png), calendar_day: a.calendar_day, clock: a.clock, night_png: PathBuf::from(a.night_png) })
        .collect();
    let r = iconpack::build(&entries, Path::new(&out_dir), &pack_name, zip_path.as_deref().map(Path::new))?;
    // the builder wrote the default colours; the PNGs and layers are rewritten in the current look
    if has_clock {
        if let Some(c) = clock_colors {
            icon_core::clock::write_assets(Path::new(&out_dir), c)?;
        }
    }
    Ok(IconPackResult { out_dir: r.out_dir, zip: r.zip, icons: r.icons, notes: r.notes })
}

#[flutter_rust_bridge::frb(sync)]
pub fn sanitize_drawable_name(name: String) -> String {
    iconpack::sanitize_drawable(&name)
}

#[flutter_rust_bridge::frb(init)]
pub fn init_app() {
    flutter_rust_bridge::setup_default_user_utils();
}

// ---------------------------------------------------------------- local AI

pub struct AiPreview {
    /// Alpha mask (white = kept) at source resolution.
    pub mask_png: Vec<u8>,
    pub glyph_png: Vec<u8>,
    /// False when the source already has a transparent background.
    pub needed: bool,
    pub uncertain: bool,
    pub confidence: f32,
    pub notes: Vec<String>,
    pub millis: u32,
}

/// Runs the local model on one image (model loaded once and cached).
pub fn ai_preview(path: String, settings: AiSettings) -> Result<AiPreview> {
    let img = imageops::decode_file(Path::new(&path))?;
    let t = std::time::Instant::now();
    let m = ai::model(&settings.model_path, ai_kind(settings.model)).map_err(|e| anyhow!(e))?;
    let r = ai::isolate_ai(&img, &m, ai::AiOptions { low: settings.low, high: settings.high }).map_err(|e| anyhow!(e))?;
    Ok(AiPreview {
        mask_png: imageops::encode_png(&r.mask)?,
        glyph_png: imageops::encode_png(&r.seg.glyph)?,
        needed: r.needed,
        uncertain: r.uncertain,
        confidence: r.seg.confidence,
        notes: r.seg.notes,
        millis: t.elapsed().as_millis() as u32,
    })
}

/// Frees the cached model.
pub fn ai_unload_model() {
    ai::unload();
}

// ---------------------------------------------------------------- cutout cache
/// Bytes used by the saved cutouts in `dir` (0 when there are none).
pub fn cutout_cache_size(dir: String) -> u64 {
    cutcache::size(Path::new(&dir))
}

/// Deletes the saved cutouts in `dir`. Other files in the folder are kept.
pub fn cutout_cache_clear(dir: String) -> Result<()> {
    Ok(cutcache::clear(Path::new(&dir))?)
}

/// Deletes the oldest saved cutouts until the folder holds at most
/// `max_bytes`. Returns the size left.
pub fn cutout_cache_prune(dir: String, max_bytes: u64) -> Result<u64> {
    Ok(cutcache::prune(Path::new(&dir), max_bytes)?)
}

// ---------------------------------------------------------------- pack builder matching

pub struct MatchInput {
    pub id: String,
    pub label: String,
    pub package: String,
    pub file: String,
    pub path: Option<String>,
    pub png: Option<Vec<u8>>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MatchState {
    Confident,
    Doubtful,
    /// Name/package match but the drawing differs: to be checked.
    Review,
    Missing,
}

pub struct MatchOutput {
    pub original: String,
    pub generated: Option<String>,
    pub score: f32,
    pub text: f32,
    pub visual: f32,
    pub state: MatchState,
    pub reason: String,
}

fn candidates(v: Vec<MatchInput>) -> Vec<matching::Candidate> {
    v.into_iter()
        .map(|m| matching::Candidate {
            id: m.id,
            label: m.label,
            package: m.package,
            file: m.file,
            path: m.path,
            image: None,
            // decoded lazily, only when its signature is not cached yet
            png: m.png,
        })
        .collect()
}

/// Associates originals with generated icons (name, package, file, visual).
/// File where the matching signatures are kept between launches.
pub fn set_match_cache_file(path: String) {
    matching::set_signature_cache_file(std::path::Path::new(&path));
}

pub fn match_icons(originals: Vec<MatchInput>, generated: Vec<MatchInput>) -> Result<Vec<MatchOutput>> {
    let r = matching::match_icons(&candidates(originals), &candidates(generated));
    Ok(r.into_iter()
        .map(|m| MatchOutput {
            original: m.original,
            generated: m.generated,
            score: m.score,
            text: m.text,
            visual: m.visual,
            state: match m.status {
                matching::MatchStatus::Confident => MatchState::Confident,
                matching::MatchStatus::Doubtful => MatchState::Doubtful,
                matching::MatchStatus::Review => MatchState::Review,
                matching::MatchStatus::Missing => MatchState::Missing,
            },
            reason: m.reason,
        })
        .collect())
}

/// Visual similarity 0..1 between two images (manual verification).
pub fn visual_similarity(a: String, b: String) -> Result<f32> {
    let ia = imageops::decode_file(Path::new(&a))?;
    let ib = imageops::decode_file(Path::new(&b))?;
    Ok(matching::similarity(&matching::signature(&ia), &matching::signature(&ib)))
}

// ---------------------------------------------------------------- icon editor (mask edits)
//
// The editor keeps one session per open screen: the automatic cut-out, the
// source pixels of its box and the mask. Edits change only the mask; the
// saved edit sits beside the cut-out cache entry (see `cutcache::store_edit`),
// so every pipeline that reads the cut-out sees it.

/// Largest side of the frames sent to Dart (the brush preview works on this copy).
const EDIT_VIEW_PX: u32 = 1024;
/// Undo steps kept per session.
const EDIT_UNDO_LIMIT: usize = 30;

struct EditBase {
    glyph: image::RgbaImage,
    bbox: (u32, u32, u32, u32),
    src: image::RgbaImage,
    key: String,
    cache: Option<PathBuf>,
    source_size: (u32, u32),
}

struct EditSession {
    path: String,
    settings: ProcessSettings,
    cache: Option<PathBuf>,
    key: String,
    auto: image::RgbaImage,
    src: image::RgbaImage,
    bbox: (u32, u32, u32, u32),
    base_alpha: Vec<u8>,
    alpha: Vec<u8>,
    feather: f32,
    /// Patches of the touched rectangles only: undo swaps a patch in, redo swaps it back.
    undo: VecDeque<maskedit::Patch>,
    redo: VecDeque<maskedit::Patch>,
}

static EDIT_SESSIONS: OnceLock<Mutex<HashMap<u64, EditSession>>> = OnceLock::new();
static EDIT_NEXT_ID: AtomicU64 = AtomicU64::new(1);

/// The edited cut-out as shown in the editor.
pub struct EditFrame {
    /// The composite (plate-free glyph), at most 1024 px on its longest side.
    pub png: Vec<u8>,
    /// Glyph size in source pixels (the mask grid).
    pub width: u32,
    pub height: u32,
    /// Glyph box in source coordinates: x0, y0, x1, y1 (end exclusive).
    pub bbox: Vec<u32>,
    /// Cut-out cache key the edit is saved under ("" without a cache folder).
    pub key: String,
    pub edited: bool,
    pub can_undo: bool,
    pub can_redo: bool,
}

pub struct EditOpen {
    pub id: u64,
    pub frame: EditFrame,
    /// The original pixels of the glyph box, at most 1024 px.
    pub source_png: Vec<u8>,
    pub source_width: u32,
    pub source_height: u32,
    /// Tolerance and feather of the saved state (defaults when nothing is saved).
    pub tolerance: f32,
    pub feather: f32,
}

fn edit_base(path: &str, settings: &ProcessSettings) -> Result<EditBase> {
    let img = imageops::decode_file(Path::new(path))?;
    let cache = settings.cut_cache_dir.as_ref().map(PathBuf::from);
    let ai = ai_of(&settings.ai)?;
    let (res, key) = batch::isolate_base(&img, cache.as_deref(), &(&settings.segment).into(), ai.as_ref(), false).map_err(|e| anyhow!(e))?;
    let (x0, y0, x1, y1) = res.bbox;
    if x1 > img.width() || y1 > img.height() || x0 > x1 || y0 > y1 || res.glyph.dimensions() != (x1 - x0, y1 - y0) {
        return Err(anyhow!("cut-out box does not match the source"));
    }
    let src = image::imageops::crop_imm(&img, x0, y0, x1 - x0, y1 - y0).to_image();
    Ok(EditBase { glyph: res.glyph, bbox: res.bbox, src, key, cache, source_size: img.dimensions() })
}

fn base_alpha(glyph: &image::RgbaImage) -> Vec<u8> {
    glyph.pixels().map(|p| p.0[3]).collect()
}

/// Scales `img` down to the editor size when it is larger.
fn fit_view(img: image::RgbaImage) -> image::RgbaImage {
    let m = img.width().max(img.height());
    if m <= EDIT_VIEW_PX {
        return img;
    }
    let f = EDIT_VIEW_PX as f32 / m as f32;
    let (w, h) = (((img.width() as f32 * f).round() as u32).max(1), ((img.height() as f32 * f).round() as u32).max(1));
    image::imageops::resize(&img, w, h, image::imageops::FilterType::Lanczos3)
}

fn frame_of(s: &EditSession) -> Result<EditFrame> {
    let (w, h) = s.auto.dimensions();
    let edited = s.alpha != s.base_alpha || s.feather != 0.0;
    let mut full = maskedit::compose(&s.auto, &s.src, &s.alpha, s.feather);
    if edited {
        segment::decontaminate_edges(&mut full);
    }
    Ok(EditFrame {
        png: imageops::encode_png(&fit_view(full))?,
        width: w,
        height: h,
        bbox: vec![s.bbox.0, s.bbox.1, s.bbox.2, s.bbox.3],
        key: s.key.clone(),
        edited: s.alpha != s.base_alpha || s.feather != 0.0,
        can_undo: !s.undo.is_empty(),
        can_redo: !s.redo.is_empty(),
    })
}

fn with_session<T>(id: u64, f: impl FnOnce(&mut EditSession) -> Result<T>) -> Result<T> {
    let mut table = EDIT_SESSIONS.get_or_init(Default::default).lock().unwrap_or_else(|e| e.into_inner());
    let s = table.get_mut(&id).ok_or_else(|| anyhow!("the editor session {id} is closed"))?;
    f(s)
}

/// Runs one undoable mask operation. `op` returns the changed rectangle, or
/// None when nothing changed (then history is untouched).
fn apply_op(s: &mut EditSession, op: impl FnOnce(&mut [u8], &image::RgbaImage) -> Option<maskedit::Rect>) {
    let (w, _) = s.auto.dimensions();
    let before = s.alpha.clone();
    let Some(rect) = op(&mut s.alpha, &s.src) else { return };
    s.undo.push_back(maskedit::take_patch(&before, w, rect));
    if s.undo.len() > EDIT_UNDO_LIMIT {
        s.undo.pop_front();
    }
    s.redo.clear();
}

fn step_history(s: &mut EditSession, undo: bool) {
    let (w, _) = s.auto.dimensions();
    let (from, to) = if undo { (&mut s.undo, &mut s.redo) } else { (&mut s.redo, &mut s.undo) };
    if let Some(mut p) = from.pop_back() {
        maskedit::swap_patch(&mut s.alpha, w, &mut p);
        to.push_back(p);
    }
}

/// Opens an editor session for the cut-out of `path` under `settings`. A saved
/// edit of the same cut-out is loaded.
pub fn edit_open(path: String, settings: ProcessSettings) -> Result<EditOpen> {
    let base = edit_base(&path, &settings)?;
    let auto_alpha = base_alpha(&base.glyph);
    let saved = base
        .cache
        .as_deref()
        .and_then(|d| cutcache::load_edit(d, &base.key))
        .filter(|e| (e.w, e.h) == base.glyph.dimensions() && e.alpha.len() == auto_alpha.len());
    let (alpha, feather) = match saved {
        Some(e) => (e.alpha, e.feather),
        None => (auto_alpha.clone(), 0.0),
    };
    let tolerance = settings.segment.tolerance;
    let (sw, sh) = base.source_size;
    let source_png = imageops::encode_png(&fit_view(base.src.clone()))?;
    let s = EditSession {
        path,
        settings,
        cache: base.cache,
        key: base.key,
        auto: base.glyph,
        src: base.src,
        bbox: base.bbox,
        base_alpha: auto_alpha,
        alpha,
        feather,
        undo: VecDeque::new(),
        redo: VecDeque::new(),
    };
    let frame = frame_of(&s)?;
    let id = EDIT_NEXT_ID.fetch_add(1, Ordering::Relaxed);
    EDIT_SESSIONS.get_or_init(Default::default).lock().unwrap_or_else(|e| e.into_inner()).insert(id, s);
    Ok(EditOpen { id, frame, source_png, source_width: sw, source_height: sh, tolerance, feather })
}

/// Brush stroke erasing (or restoring) along `points`, given as x,y pairs in
/// 0..1 of the glyph box. `radius` is a fraction of the glyph's longest side.
pub fn edit_stroke(id: u64, points: Vec<f32>, radius: f32, restore: bool) -> Result<EditFrame> {
    with_session(id, |s| {
        let (w, h) = s.auto.dimensions();
        let pts: Vec<(f32, f32)> = points.chunks_exact(2).map(|c| (c[0] * w as f32, c[1] * h as f32)).collect();
        let r = radius.max(0.0) * w.max(h) as f32;
        apply_op(s, |alpha, src| maskedit::stroke(alpha, src, &pts, r, restore));
        frame_of(s)
    })
}

/// Erases the region of same-looking pixels around (x, y) (0..1 of the glyph box).
pub fn edit_flood(id: u64, x: f32, y: f32, tolerance: f32) -> Result<EditFrame> {
    with_session(id, |s| {
        let (w, h) = s.auto.dimensions();
        let px = (x * w as f32).floor().clamp(0.0, w.max(1) as f32 - 1.0) as u32;
        let py = (y * h as f32).floor().clamp(0.0, h.max(1) as f32 - 1.0) as u32;
        apply_op(s, |alpha, src| maskedit::flood_erase(alpha, src, (px, py), tolerance.clamp(0.0, 0.5)));
        frame_of(s)
    })
}

/// Re-runs the automatic cut-out with `tolerance`. It starts from the automatic
/// result again, so manual edits of that cut-out are dropped and history resets.
pub fn edit_auto(id: u64, tolerance: f32) -> Result<EditFrame> {
    with_session(id, |s| {
        let mut settings = s.settings.clone();
        settings.segment.tolerance = tolerance.clamp(0.02, 0.35);
        let base = edit_base(&s.path, &settings)?;
        if let Some(dir) = &s.cache {
            let _ = cutcache::clear_edit(dir, &s.key);
        }
        if let Some(dir) = &base.cache {
            cutcache::clear_edit(dir, &base.key)?;
        }
        let alpha = base_alpha(&base.glyph);
        s.alpha = alpha.clone();
        s.base_alpha = alpha;
        s.auto = base.glyph;
        s.src = base.src;
        s.bbox = base.bbox;
        s.key = base.key;
        s.cache = base.cache;
        s.settings = settings;
        s.feather = 0.0;
        s.undo.clear();
        s.redo.clear();
        frame_of(s)
    })
}

/// Edge softness of the mask (0..1). Not part of the undo history.
pub fn edit_feather(id: u64, feather: f32) -> Result<EditFrame> {
    with_session(id, |s| {
        s.feather = feather.clamp(0.0, 1.0);
        frame_of(s)
    })
}

pub fn edit_undo(id: u64) -> Result<EditFrame> {
    with_session(id, |s| {
        step_history(s, true);
        frame_of(s)
    })
}

pub fn edit_redo(id: u64) -> Result<EditFrame> {
    with_session(id, |s| {
        step_history(s, false);
        frame_of(s)
    })
}

/// Back to the automatic result (undoable; feather goes back to 0).
pub fn edit_reset(id: u64) -> Result<EditFrame> {
    with_session(id, |s| {
        let (w, h) = s.auto.dimensions();
        let base = s.base_alpha.clone();
        apply_op(s, |alpha, _| {
            if alpha[..] == base[..] {
                return None;
            }
            alpha.copy_from_slice(&base);
            Some(maskedit::Rect::full(w, h))
        });
        s.feather = 0.0;
        frame_of(s)
    })
}

/// Saves the edit beside the cut-out cache entry. An edit equal to the
/// automatic result removes the saved one. Without a cache folder nothing is saved.
pub fn edit_commit(id: u64) -> Result<()> {
    with_session(id, |s| {
        let Some(dir) = s.cache.clone() else { return Ok(()) };
        if s.alpha == s.base_alpha && s.feather == 0.0 {
            cutcache::clear_edit(&dir, &s.key)?;
        } else {
            let (w, h) = s.auto.dimensions();
            cutcache::store_edit(&dir, &s.key, &cutcache::EditFile { w, h, alpha: s.alpha.clone(), feather: s.feather })?;
        }
        Ok(())
    })
}

pub fn edit_close(id: u64) {
    EDIT_SESSIONS.get_or_init(Default::default).lock().unwrap_or_else(|e| e.into_inner()).remove(&id);
}

/// Key of the cut-out of `path` under `settings`, and its cache folder.
fn edit_key(path: &str, settings: &ProcessSettings) -> Result<Option<(PathBuf, String)>> {
    let Some(dir) = settings.cut_cache_dir.as_ref().map(PathBuf::from) else { return Ok(None) };
    let img = imageops::decode_file(Path::new(path))?;
    let ai = ai_of(&settings.ai)?;
    let key = batch::cut_key(&img, &(&settings.segment).into(), ai.as_ref(), false);
    Ok(Some((dir, key)))
}

/// True when a saved hand edit applies to the cut-out of `path` under `settings`.
pub fn edit_saved(path: String, settings: ProcessSettings) -> Result<bool> {
    Ok(edit_key(&path, &settings)?.is_some_and(|(dir, key)| cutcache::has_edit(&dir, &key)))
}

/// Removes the saved hand edit of the cut-out of `path`, so the automatic one shows again.
pub fn edit_clear(path: String, settings: ProcessSettings) -> Result<()> {
    if let Some((dir, key)) = edit_key(&path, &settings)? {
        cutcache::clear_edit(&dir, &key)?;
    }
    Ok(())
}
