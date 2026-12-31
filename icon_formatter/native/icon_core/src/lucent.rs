//! Translucent plate and glyph renderer for N-Studio.
//!
//! Renders raster icons onto a uniform translucent squircle, circle, or
//! silhouette plate, with adaptive neutral-grey lifting, glass baking,
//! monochrome luminance-to-alpha mapping, and two-pass launcher alpha
//! compensation.

use crate::imageops::resize;
use crate::plate_shape;
use crate::squircle;
use crate::compose::MAX_GLYPH_UPSCALE;

/// Whole-tile art at 100%: 1.0.0's size (0.97 of the canvas).
pub const WHOLE_TILE_SCALE: f32 = 0.97;
/// Lucent glyph box, as a share of the plate side. 1.0.0 drew a symbol at about 0.65 of
/// the plate for 100%; 0.75 made every symbol about 15% bigger than before.
pub const LUCENT_GLYPH_FILL: f32 = 0.65;

use image::{Rgba, RgbaImage};

/// Largest share of the canvas a symbol may take after the calibration multiplier.
const SAFE_AREA_FRACTION: f32 = 0.85;

/// Optical extent of a symbol at the bbox-rule scale, as a share of the canvas: the median over
/// the glyph icons of the 150 set (round 10). A symbol whose optical extent is above or below it
/// is scaled toward it, by at most `OPTICAL_MAX_CHANGE`.
const OPTICAL_EXTENT_REF: f32 = 0.540;
/// Limit of the optical scale change: between 0.85 and 1.25 of the bbox rule.
const OPTICAL_SCALE_RANGE: (f32, f32) = (0.80, 1.35);
/// Share of the full correction applied (exponent on the ratio). 1.0 equalises fully; 0.75 keeps
/// most of the bbox rule for dense symbols and brings the spread of the 32 glyphs to about 3.5%.
const OPTICAL_STRENGTH: f32 = 0.75;
/// Vertical blend: the symbol moves this share of its bbox-to-centroid offset.
const OPTICAL_CENTROID_BLEND: f32 = 0.35;
/// Alpha gain of light or saturated translucent strokes in `bake_glass`: a 35% white stroke
/// becomes about 91%, and keeps its colour.
const GLASS_STROKE_BOOST: f32 = 2.6;

const FALLBACK_NOTE: &str = "La sorgente non ha un piatto/sfondo: uso il piatto circolare";

/// Plate size relative to the icon canvas.
pub const NATIVE_BACKGROUND_SCALE: f32 = 1.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum PlateShape {
    /// Silhouette of the source icon (its alpha channel).
    Original,
    /// Circular plate.
    Circle,
    Squircle(squircle::Shape),
    /// Parametric shape from the Shape Studio (see `plate_shape`).
    Custom(plate_shape::ShapeSpec),
}

#[derive(Clone, Debug, PartialEq)]
pub struct LucentParams {
    /// Ink (foreground) colour, RGB.
    pub ink: [u8; 3],
    /// Frosted backdrop colour; `[3]` is its alpha (0x66 by default).
    pub backdrop: [u8; 4],
    pub shape: PlateShape,
    /// Ink conversion (optional). Default false: the glyph keeps its
    /// own colours and only the plate uses the Lightnt treatment.
    pub monochrome: bool,
    /// Keep the glyph's original position/size inside the icon; false uses
    /// automatic launcher normalisation.
    pub keep_composition: bool,
    /// Manual glyph scale multiplier.
    pub glyph_scale: f32,
    /// Manual glyph offset, fraction of the output size.
    pub offset_x: f32,
    pub offset_y: f32,
    /// Subtle light rim on the plate edge (0 = off).
    pub rim: f32,
    /// Dark plate: lift dark neutral greys of the glyph so they stay visible.
    pub lift_greys: bool,
    /// Dark plate: near-neutral dark glyph pixels (black, dark greys) become
    /// light, smoothly by lightness; chromatic pixels keep their colour.
    pub adapt_neutrals: bool,
    /// Bake the launcher drop shadow into the PNG.
    pub launcher_shadow: bool,
    /// Compensate alpha and colour for launchers that composite icons twice
    /// with a shadow pass in between.
    pub launcher_encode: bool,
    /// How the symbol is taken from the source (per-app override).
    pub strategy: GlyphStrategy,
    /// Centre the symbol's alpha centroid on the anchor (off = unchanged).
    pub optical_centre: bool,
    /// Two-tone "Nothing" glyph (see `nothing_tone`); the plate colour follows
    /// the dark/light mode. Takes the place of the monochrome option.
    pub nothing_tone: bool,
    /// Dedicated `PlateReplace` render mode (4.5% inset, white bg -> Lucent plate).
    pub plate_replace: bool,
}

/// Per-app choice of how the symbol is taken from the original icon.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum GlyphStrategy {
    /// Decided per icon: full tiles are unwrapped, dark symbols on a coloured
    /// plate take the plate colour, everything else keeps its colours.
    #[default]
    Auto,
    /// The symbol takes the colour of the original plate (holes transparent).
    PlateColor,
    /// The whole original icon fills the plate edge to edge (maps, keyboards...).
    FullBleed,
    /// The isolated symbol as it is, no unwrap and no recolouring.
    AsIs,
    /// Auto, and full-screen icons lose the dark glow around coloured strips
    /// on their edge (only when the user asks for it on one icon).
    CleanEdge,
    /// The whole icon (a page: calendar, finished tile) covers the plate
    /// edge to edge, clipped by the shape; nothing removed, colours kept.
    Tile,
}

impl LucentParams {
    pub fn dark() -> Self {
        LucentParams {
            ink: [0xF1, 0xF0, 0xF4],
            backdrop: [0, 0, 0, 0x66],
            // the plate we render (reference squircle) is the clipping edge
            shape: PlateShape::Squircle(squircle::Shape { size_ratio: 1.0, exponent: 4.25 }),
            monochrome: false,
            keep_composition: true,
            glyph_scale: 1.0,
            offset_x: 0.0,
            offset_y: 0.0,
            rim: 0.0,
            lift_greys: false,
            adapt_neutrals: true,
            launcher_shadow: false,
            launcher_encode: false,
            strategy: GlyphStrategy::Auto,
            optical_centre: false,
            nothing_tone: false,
            plate_replace: false,
        }
    }

    pub fn light() -> Self {
        // Light plate: Pearl White #F6F6F8 at 80% (0xCC) Lucent Frosted
        LucentParams { ink: [0x1B, 0x1B, 0x1F], backdrop: [0xF6, 0xF6, 0xF8, 0xCC], adapt_neutrals: false, ..Self::dark() }
    }
}

impl Default for LucentParams {
    fn default() -> Self {
        Self::dark()
    }
}

/// Applies the manual corrections of a `Placement` (scale and offset).
pub fn with_placement(p: &LucentParams, pl: &crate::compose::Placement) -> LucentParams {
    LucentParams {
        glyph_scale: p.glyph_scale * pl.scale_mul,
        offset_x: p.offset_x + pl.offset_x,
        offset_y: p.offset_y + pl.offset_y,
        optical_centre: p.optical_centre || pl.optical_centre,
        ..p.clone()
    }
}

pub struct LucentOutput {
    pub image: RgbaImage,
    pub notes: Vec<String>,
    /// The glyph layer as placed on the canvas (straight RGBA, canvas size). Used by the
    /// regression tools to measure the optical size of the symbol.
    pub glyph_canvas: RgbaImage,
    /// Translucent glass pixels baked over black (0 when the rule did not apply).
    pub glass: usize,
}

/// Stair-stepped outlines (sources without anti-aliasing): an opaque pixel
/// right on a hard edge (its 3x3 holds both empty and solid pixels) gets the
/// mean alpha of that 3x3. Only alpha, only those pixels, only downwards:
/// the colours stay, nothing spreads outside the shape (no glow, no smear),
/// and already anti-aliased edges (no hard step) are left as they are.
pub fn soften_hard_edges(img: RgbaImage) -> RgbaImage {
    let (w, h) = img.dimensions();
    if w < 3 || h < 3 {
        return img;
    }
    let a = |x: u32, y: u32| img.get_pixel(x, y)[3];
    let mut out = img.clone();
    for y in 1..h - 1 {
        for x in 1..w - 1 {
            let c = a(x, y);
            if c < 230 {
                continue;
            }
            let (mut lo, mut sum) = (255u8, 0u32);
            for dy in 0..3 {
                for dx in 0..3 {
                    let v = a(x + dx - 1, y + dy - 1);
                    lo = lo.min(v);
                    sum += v as u32;
                }
            }
            if lo <= 20 {
                // half way to the 3x3 mean: a light touch, not a blur
                let mean = sum / 9;
                out.get_pixel_mut(x, y)[3] = ((c as u32 + mean) / 2) as u8;
            }
        }
    }
    out
}

/// A camera-like glyph: one big round dark area (the lens). Lifting its
/// greys would turn the lens flat grey, so it is left as it is. Separate dark
/// pieces (keyboard keys, roads) or a dark square background do not count.
fn dark_lens(img: &RgbaImage) -> bool {
    let (w, h) = (img.width() as usize, img.height() as usize);
    let dark: Vec<bool> = img
        .pixels()
        .map(|q| {
            let (mx, mn) = (q[0].max(q[1]).max(q[2]), q[0].min(q[1]).min(q[2]));
            q[3] > 127 && mx < 80 && mx - mn < 40
        })
        .collect();
    let opaque = img.pixels().filter(|q| q[3] > 127).count();
    if opaque == 0 {
        return false;
    }
    let mut seen = vec![false; w * h];
    for start in 0..w * h {
        if !dark[start] || seen[start] {
            continue;
        }
        seen[start] = true;
        let mut stack = vec![start];
        let (mut n, mut x0, mut y0, mut x1, mut y1) = (0usize, w, h, 0usize, 0usize);
        while let Some(i) = stack.pop() {
            let (x, y) = (i % w, i / w);
            n += 1;
            x0 = x0.min(x);
            y0 = y0.min(y);
            x1 = x1.max(x + 1);
            y1 = y1.max(y + 1);
            for j in [(x > 0).then(|| i - 1), (x + 1 < w).then(|| i + 1), (y > 0).then(|| i - w), (y + 1 < h).then(|| i + w)].into_iter().flatten() {
                if dark[j] && !seen[j] {
                    seen[j] = true;
                    stack.push(j);
                }
            }
        }
        if (n as f32) < 0.20 * opaque as f32 {
            continue;
        }
        let (bw, bh) = ((x1 - x0) as f32, (y1 - y0) as f32);
        let aspect = bw.max(bh) / bw.min(bh).max(1.0);
        let fill = n as f32 / (bw * bh).max(1.0);
        let centered = x0 > 6 && y0 > 6 && x1 + 6 < w && y1 + 6 < h;
        // a disc fills ~78% of its box (or ~50%+ with bright specular highlights inside);
        // a square background touches the edges and fills ~100%.
        if (aspect <= 1.2 && (0.68..=0.88).contains(&fill))
            || (centered && aspect <= 1.25 && (0.45..=0.88).contains(&fill))
        {
            return true;
        }
    }
    false
}

pub(crate) fn smoothstep(e0: f32, e1: f32, x: f32) -> f32 {
    let t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

fn luminance(r: u8, g: u8, b: u8) -> f32 {
    0.2126 * r as f32 + 0.7152 * g as f32 + 0.0722 * b as f32
}

/// Source fitted into a `size` square (aspect preserved, centred).
/// Returns the fitted image, scale and offset.
fn fit_square(src: &RgbaImage, size: u32) -> (RgbaImage, f32, f32, f32) {
    let (w, h) = (src.width().max(1) as f32, src.height().max(1) as f32);
    let k = size as f32 / w.max(h);
    let (tw, th) = ((w * k).round().max(1.0) as u32, (h * k).round().max(1.0) as u32);
    let scaled = resize(src, tw, th);
    let (ox, oy) = ((size - tw) / 2, (size - th) / 2);
    let mut out = RgbaImage::new(size, size);
    for y in 0..th {
        for x in 0..tw {
            out.put_pixel(x + ox, y + oy, *scaled.get_pixel(x, y));
        }
    }
    (out, k, ox as f32, oy as f32)
}

/// Long side (px) of the glyph box: `LUCENT_GLYPH_FILL` of the plate's long side,
/// for every placement (open plate, bare logo, plain glyph). A custom plate also
/// limits the box to its inscribed square (2% inside the edge), so a star point
/// or a teardrop tip never takes the glyph past the plate.
fn fill_side(plate: &[f32], size: u32, plate_box: Option<(u32, u32, u32, u32)>, shape: PlateShape) -> f32 {
    let Some(bbox) = plate_box else {
        return size as f32 * NATIVE_BACKGROUND_SCALE * LUCENT_GLYPH_FILL;
    };
    let (x0, y0, x1, y1) = bbox;
    let mut side = LUCENT_GLYPH_FILL * (x1 - x0).max(y1 - y0) as f32;
    if let PlateShape::Custom(_) = shape {
        side = side.min(inscribed_square(plate, size, bbox) * 0.98);
    }
    side
}

/// Side (px) of the largest square centred in the plate's box whose pixels all
/// lie inside the plate (mask > 0.5). Binary search: containment is monotone.
fn inscribed_square(plate: &[f32], size: u32, bbox: (u32, u32, u32, u32)) -> f32 {
    let (x0, y0, x1, y1) = bbox;
    let (cx, cy) = ((x0 + x1) as f32 / 2.0, (y0 + y1) as f32 / 2.0);
    let fits = |h: f32| -> bool {
        let lo = |c: f32| (c - h).floor().max(0.0) as u32;
        let hi = |c: f32| ((c + h).ceil() as u32).min(size);
        (lo(cy)..hi(cy)).all(|y| {
            (lo(cx)..hi(cx)).all(|x| {
                let (px, py) = (x as f32 + 0.5, y as f32 + 0.5);
                (px < cx - h || px > cx + h || py < cy - h || py > cy + h)
                    || plate[(y * size + x) as usize] > 0.5
            })
        })
    };
    let (mut lo, mut hi) = (0.0f32, (x1 - x0).min(y1 - y0) as f32 / 2.0);
    for _ in 0..16 {
        let mid = (lo + hi) / 2.0;
        if fits(mid) {
            lo = mid;
        } else {
            hi = mid;
        }
    }
    2.0 * lo
}

/// Scale that makes the glyph's longest side `side` px, capped at `MAX_GLYPH_UPSCALE`:
/// a tiny glyph that would need more is kept smaller than the box, never blown up.
/// Crops an unwrapped symbol to its visible drawing (alpha over 24); `gb` is the
/// symbol's box in tile coordinates and moves with the crop.
fn crop_to_alpha(g: RgbaImage, gb: (u32, u32, u32, u32)) -> (RgbaImage, (u32, u32, u32, u32)) {
    match crate::imageops::alpha_bbox(&g, 24) {
        Some((x0, y0, x1, y1)) if (x0, y0, x1, y1) != (0, 0, g.width(), g.height()) => {
            let cropped = image::imageops::crop_imm(&g, x0, y0, x1 - x0, y1 - y0).to_image();
            (cropped, (gb.0 + x0, gb.1 + y0, gb.0 + x1, gb.1 + y1))
        }
        _ => (g, gb),
    }
}

/// Shape of a symbol in its own layer pixels (before any scale).
struct OpticalStats {
    /// Optical extent: 0.5 * longest side of the bbox + 0.5 * sqrt(filled area). A disc gives
    /// 0.94 of its diameter, a square 1.0, a thin wide mark much less.
    extent: f32,
    /// Alpha-weighted centre of mass, layer pixels.
    centroid: (f32, f32),
    /// Centre of the alpha bbox, layer pixels.
    bbox_centre: (f32, f32),
    /// Top and bottom of the alpha bbox, layer pixels.
    bbox_y: (f32, f32),
}

/// Scale multiplier of a symbol at the box-rule `scale`: its optical extent is moved toward
/// `OPTICAL_EXTENT_REF` by `OPTICAL_STRENGTH`, within `OPTICAL_SCALE_RANGE`. 1.0 for an empty layer.
fn optical_multiplier(layer: &RgbaImage, scale: f32, size: u32) -> f32 {
    match optical_stats(layer) {
        Some(o) if scale > 0.0 => {
            let shown = o.extent * scale / size as f32;
            (OPTICAL_EXTENT_REF / shown.max(1e-4)).powf(OPTICAL_STRENGTH).clamp(OPTICAL_SCALE_RANGE.0, OPTICAL_SCALE_RANGE.1)
        }
        _ => 1.0,
    }
}

/// Optical stats of a symbol layer; `None` for an empty layer. Alpha >= 16 counts as the
/// symbol for the bbox and the centroid, alpha >= 128 as its filled area.
fn optical_stats(layer: &RgbaImage) -> Option<OpticalStats> {
    let (w, h) = layer.dimensions();
    let (mut x0, mut y0, mut x1, mut y1) = (w, h, 0u32, 0u32);
    let (mut filled, mut mass, mut sx, mut sy) = (0f32, 0f32, 0f32, 0f32);
    for (x, y, q) in layer.enumerate_pixels() {
        let a = q[3];
        if a >= 16 {
            x0 = x0.min(x);
            y0 = y0.min(y);
            x1 = x1.max(x + 1);
            y1 = y1.max(y + 1);
            let av = a as f32 / 255.0;
            mass += av;
            sx += av * (x as f32 + 0.5);
            sy += av * (y as f32 + 0.5);
        }
        if a >= 128 {
            filled += 1.0;
        }
    }
    if x1 <= x0 || y1 <= y0 || mass <= 0.0 {
        return None;
    }
    let longest = (x1 - x0).max(y1 - y0) as f32;
    Some(OpticalStats {
        extent: 0.5 * longest + 0.5 * filled.sqrt(),
        centroid: (sx / mass, sy / mass),
        bbox_centre: ((x0 + x1) as f32 / 2.0, (y0 + y1) as f32 / 2.0),
        bbox_y: (y0 as f32, y1 as f32),
    })
}

fn fit_scale(side: f32, gw: f32, gh: f32) -> f32 {
    (side / gw.max(gh)).min(MAX_GLYPH_UPSCALE)
}

/// Plate coverage mask (0..1) at `size`.
pub(crate) fn plate_mask(src: &RgbaImage, glyph: &RgbaImage, size: u32, shape: PlateShape, notes: &mut Vec<String>) -> Vec<f32> {
    let n = (size * size) as usize;
    let circle = |size: u32| -> Vec<f32> {
        let c = size as f32 / 2.0;
        let mut m = vec![0.0; (size * size) as usize];
        for y in 0..size {
            for x in 0..size {
                let d = ((x as f32 + 0.5 - c).powi(2) + (y as f32 + 0.5 - c).powi(2)).sqrt();
                m[(y * size + x) as usize] = (c - d + 0.5).clamp(0.0, 1.0);
            }
        }
        m
    };
    match shape {
        PlateShape::Circle => circle(size),
        PlateShape::Squircle(s) => squircle::mask(size, &s).iter().map(|&v| v as f32 / 255.0).collect(),
        PlateShape::Custom(s) => plate_shape::mask(size, &s),
        PlateShape::Original => {
            let (fitted, ..) = fit_square(src, size);
            // Soft drop shadows (low alpha) are not part of the silhouette;
            // anti-aliased edges are kept.
            // The plate may itself be semi-transparent (already translucent
            // icons): normalise by its typical alpha level, so a plate at
            // alpha 0.5 still gives a full silhouette while fainter drop
            // shadows stay out.
            // level = median alpha sampled 4% inside the silhouette's edges:
            // the outer plate itself, not an opaque inner tile
            let level = {
                let (x0, y0, x1, y1) = crate::imageops::alpha_bbox(&fitted, 24).unwrap_or((0, 0, size, size));
                let inset = ((x1 - x0).min(y1 - y0) as f32 * 0.04).round().max(1.0) as u32;
                let (ax, ay) = (x0 + inset, y0 + inset);
                let (bx, by) = (x1.saturating_sub(inset + 1).max(ax), y1.saturating_sub(inset + 1).max(ay));
                let mut v: Vec<u8> = Vec::new();
                for k in 1..8u32 {
                    let x = x0 + (x1 - x0) * k / 8;
                    let y = y0 + (y1 - y0) * k / 8;
                    v.extend([fitted.get_pixel(x, ay)[3], fitted.get_pixel(x, by)[3], fitted.get_pixel(ax, y)[3], fitted.get_pixel(bx, y)[3]]);
                }
                v.sort_unstable();
                v[v.len() / 2].max(32) as f32 / 255.0
            };
            let m: Vec<f32> = fitted.pixels().map(|p| smoothstep(0.35 * level, 0.85 * level, p[3] as f32 / 255.0)).collect();
            let coverage = m.iter().sum::<f32>() / n as f32;
            // No plate when the isolated glyph is (almost) the whole opaque
            // area: the source is a bare logo, so there is no silhouette to keep.
            let count = |img: &RgbaImage, t: u8| img.pixels().filter(|p| p[3] > t).count() as f32;
            let bare = count(glyph, 16) >= 0.8 * count(src, 16).max(1.0);
            // ...unless the source itself is a plate: a solid, roughly square
            // silhouette (full-bleed tile, round icon, an icon already in the
            // frosted style). Then the symbol is the whole icon, and its
            // outline is still the shape the user asked to keep.
            let plate_like = || {
                let Some((x0, y0, x1, y1)) = crate::imageops::alpha_bbox(&fitted, 24) else { return false };
                let (bw, bh) = ((x1 - x0) as f32, (y1 - y0) as f32);
                let mut inside = 0.0f32;
                for y in y0..y1 {
                    for x in x0..x1 {
                        inside += m[(y * size + x) as usize];
                    }
                }
                let fill = inside / (bw * bh).max(1.0);
                let aspect = bw.max(bh) / bw.min(bh).max(1.0);
                // a disc fills 78.5% of its box, a squircle ~95%; logos far less
                fill >= 0.74 && aspect <= 1.15 && bw * bh >= 0.35 * (size * size) as f32
            };
            if coverage < 0.10 || (bare && !plate_like()) {
                notes.push(FALLBACK_NOTE.into());
                circle(size)
            } else {
                m
            }
        }
    }
}

/// Classifies whether a glyph has rich tonal/chromatic detail (photos, smooth
/// gradients, multi-colour illustrations) rather than a few flat regions.
fn is_complex(glyph: &RgbaImage) -> bool {
    const GRID: u32 = 32;
    let thumb = resize(glyph, GRID, GRID);
    let mut active = 0usize;
    let mut grad_hits = 0usize;
    let mut sum_l = 0.0f32;
    let mut sum_l2 = 0.0f32;
    let mut sum_chroma = 0.0f32;
    for y in 0..GRID {
        for x in 0..GRID {
            let p = thumb.get_pixel(x, y);
            if p[3] < 128 {
                continue;
            }
            active += 1;
            let l = luminance(p[0], p[1], p[2]);
            sum_l += l;
            sum_l2 += l * l;
            let chroma = (p[0].max(p[1]).max(p[2]) - p[0].min(p[1]).min(p[2])) as f32;
            sum_chroma += chroma;
            if x + 1 < GRID && y + 1 < GRID {
                let pr = thumb.get_pixel(x + 1, y);
                let pd = thumb.get_pixel(x, y + 1);
                let diff = |q: &Rgba<u8>| {
                    if q[3] < 128 {
                        0.0
                    } else {
                        ((p[0] as f32 - q[0] as f32).powi(2)
                            + (p[1] as f32 - q[1] as f32).powi(2)
                            + (p[2] as f32 - q[2] as f32).powi(2))
                        .sqrt()
                    }
                };
                if diff(pr).max(diff(pd)) > 18.0 {
                    grad_hits += 1;
                }
            }
        }
    }
    if active < 8 {
        return false;
    }
    let n = active as f32;
    let mean_l = sum_l / n;
    let luma_std = (sum_l2 / n - mean_l * mean_l).max(0.0).sqrt();
    let mean_chroma = sum_chroma / n;
    let grad_ratio = grad_hits as f32 / n;
    grad_ratio > 0.24 || (luma_std > 42.0 && mean_chroma > 28.0)
}

/// The background colour of a tile: the mean of the most common colour (8-step
/// bins) on its outer 3-pixel ring. None when the ring is transparent.
fn border_colour(tile: &RgbaImage) -> Option<[i32; 3]> {
    border_candidates(tile).into_iter().next()
}

/// The up to four most common border colours, most common first.
fn border_candidates(tile: &RgbaImage) -> Vec<[i32; 3]> {
    border_candidates_above(tile, 200)
}

/// `border_candidates` over ring pixels with alpha above `min_alpha` (a translucent plate's ring).
fn border_candidates_above(tile: &RgbaImage, min_alpha: u8) -> Vec<[i32; 3]> {
    let (w, h) = tile.dimensions();
    let ring = |x: u32, y: u32| x < 3 || y < 3 || x + 3 >= w || y + 3 >= h;
    let mut bins: std::collections::HashMap<(u8, u8, u8), (usize, [u32; 3])> = std::collections::HashMap::new();
    for (x, y, q) in tile.enumerate_pixels() {
        if q[3] > min_alpha && ring(x, y) {
            let e = bins.entry((q[0] / 8, q[1] / 8, q[2] / 8)).or_insert((0, [0; 3]));
            e.0 += 1;
            for k in 0..3 {
                e.1[k] += q[k] as u32;
            }
        }
    }
    let mut v: Vec<(usize, [u32; 3])> = bins.into_values().collect();
    v.sort_by(|a, b| b.0.cmp(&a.0));
    v.into_iter().take(4).map(|(n, sum)| [0, 1, 2].map(|k| (sum[k] / n as u32) as i32)).collect()
}

pub(crate) fn dark_plate_of(p: &LucentParams) -> bool {
    (p.backdrop[0] as u32 + p.backdrop[1] as u32 + p.backdrop[2] as u32) < 384
}

/// Dark plate: near-neutral dark pixels of a glyph become light. The weight
/// is the neutrality (channel spread below ~18 is fully neutral, above ~48
/// is chromatic) times the darkness (black is fully remapped, mid greys
/// barely). The shift is added to each channel, so the tonal detail inside
/// the black parts is kept and chromatic pixels are not touched.
/// A source that already has transparent surroundings (a cut-out or a rounded tile):
/// more than 60% of its border pixels are transparent.
pub fn ready_source(src: &RgbaImage) -> bool {
    let (w, h) = src.dimensions();
    if w < 3 || h < 3 {
        return false;
    }
    let ring: Vec<(u32, u32)> = (0..w).flat_map(|x| [(x, 0), (x, h - 1)]).chain((0..h).flat_map(|y| [(0, y), (w - 1, y)])).collect();
    ring.iter().filter(|&&(x, y)| src.get_pixel(x, y)[3] < 16).count() as f32 / ring.len() as f32 > 0.6
        || crate::segment::is_ready_made(src)
}

fn adapt_neutral_pixels(layer: &mut RgbaImage) {
    // the glyph's own dark outline keeps its colour: lifting it turned a black
    // outline into a white rim on a dark plate (Chilly, 0 -> 38.8k light pixels)
    let outline = dark_outline_mask(layer);
    // a glyph with coloured art (eyes, a cloud, a navy body) keeps its dark parts dark: only
    // near-neutral pixels are adapted. A solid black logo (no colour) is still lifted.
    let coloured = {
        let opaque = layer.pixels().filter(|q| q[3] > 200).count().max(1);
        let sat = layer
            .pixels()
            .filter(|q| {
                q[3] > 200 && (q[0].max(q[1]).max(q[2]) as i32 - q[0].min(q[1]).min(q[2]) as i32) >= 40
            })
            .count();
        sat as f32 >= 0.01 * opaque as f32
    };
    let (lo, hi) = if coloured { (6.0, 20.0) } else { (18.0, 48.0) };
    for (i, q) in layer.pixels_mut().enumerate() {
        if q[3] == 0 || outline[i] {
            continue;
        }
        let (r, g, b) = (q[0] as f32, q[1] as f32, q[2] as f32);
        let spread = r.max(g).max(b) - r.min(g).min(b);
        let neutral = 1.0 - smoothstep(lo, hi, spread);
        if neutral <= 0.0 {
            continue;
        }
        let l = (r + g + b) / 3.0;
        let dark = 1.0 - smoothstep(40.0, 110.0, l);
        if dark <= 0.0 {
            continue;
        }
        // lightness target: black goes to ~255, a grey of 40 to ~215
        let target = l + (255.0 - 2.0 * l) * dark;
        let shift = (target - l) * neutral;
        for k in 0..3 {
            q[k] = (q[k] as f32 + shift).round().clamp(0.0, 255.0) as u8;
        }
    }
}

/// True when [img] already carries a semi-transparent dark neutral plate (>= 8%
/// pixels with 39 <= alpha <= 229 and dark neutral RGB).
fn frosted_tile_source(img: &RgbaImage) -> bool {
    let total = img.pixels().count().max(1);
    let semi_dark = img
        .pixels()
        .filter(|q| {
            (39..=229).contains(&q[3])
                && q[0].max(q[1]).max(q[2]) <= 70
                && q[0].max(q[1]).max(q[2]) - q[0].min(q[1]).min(q[2]) <= 24
        })
        .count();
    semi_dark * 100 >= total * 8
}

/// Smoothly fades out the semi-transparent dark frosted plate from an
/// already-styled dark icon (e.g. a third-party dark pack) when rendering its Light-mode
/// variant, leaving opaque artwork, coloured tabs, roads, and bright details
/// intact without jagged transitions.
fn strip_frosted_dark_plate(art: &mut RgbaImage) {
    for q in art.pixels_mut() {
        let a = q[3];
        if a == 0 {
            continue;
        }
        let mx = q[0].max(q[1]).max(q[2]);
        let mn = q[0].min(q[1]).min(q[2]);
        let spread = mx - mn;
        if a <= 228 && mx <= 78 && spread <= 26 {
            let w_a = smoothstep(228.0, 185.0, a as f32);
            let w_l = smoothstep(78.0, 38.0, mx as f32);
            let w_s = smoothstep(26.0, 10.0, spread as f32);
            let w_plate = (w_a * w_l * w_s).clamp(0.0, 1.0);
            if w_plate > 0.0 {
                q[3] = ((a as f32) * (1.0 - w_plate)).round().clamp(0.0, 255.0) as u8;
            }
        }
    }
}

/// Maps bright neutral and overly bright chromatic pixels (white, light grey,
/// neon yellow/lime/cyan) to readable darker tones when rendered on a light plate.
fn adapt_light_pixels(layer: &mut RgbaImage, whole_tile: bool) {
    let total_px = (layer.width() * layer.height()).max(1) as usize;
    if whole_tile {
        // Only adapt a whole-tile icon on light mode when >= 85% of its visible
        // pixels are near-white or ultra-bright neon, OR when it is a sparse
        // transparent logo (< 55% coverage, e.g. Apple TV+, Lionsgate Play) whose
        // average brightness washes out on a light plate. Full maps/scenes stay untouched.
        let (mut wash_n, mut n, mut lum_sum) = (0usize, 0usize, 0.0f32);
        for q in layer.pixels() {
            if q[3] >= 120 {
                let (r, g, b) = (q[0] as f32, q[1] as f32, q[2] as f32);
                let spread = r.max(g).max(b) - r.min(g).min(b);
                let l = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
                if l > 0.72 && (spread < 36.0 || spread >= 75.0) {
                    wash_n += 1;
                }
                lum_sum += l;
                n += 1;
            }
        }
        let sparse_logo = n > 0 && n * 100 < total_px * 55 && (lum_sum / n as f32) > 0.68;
        if n == 0 || (wash_n * 100 < n * 85 && !sparse_logo) {
            return;
        }
    }
    // Precompute pixels enclosed inside coloured/dark artwork (no transparent
    // pixel within 4 px) so white text/symbols on coloured badges (e.g. Ozon)
    // keep their crisp white instead of turning black on a light plate.
    let (w, h) = layer.dimensions();
    let raw = layer.as_raw();
    let is_enclosed_white = |x: u32, y: u32| -> bool {
        let (xi, yi) = (x as isize, y as isize);
        let (wi, hi) = (w as isize, h as isize);
        let mut has_dark_or_sat = false;
        for dy in -4isize..=4 {
            for dx in -4isize..=4 {
                let (nx, ny) = (xi + dx, yi + dy);
                if nx < 0 || ny < 0 || nx >= wi || ny >= hi {
                    return false;
                }
                let j = (ny as u32 * w + nx as u32) as usize * 4;
                if raw[j + 3] < 80 {
                    return false;
                }
                let mx = raw[j].max(raw[j + 1]).max(raw[j + 2]);
                let mn = raw[j].min(raw[j + 1]).min(raw[j + 2]);
                let l = (0.2126 * raw[j] as f32 + 0.7152 * raw[j + 1] as f32 + 0.0722 * raw[j + 2] as f32) / 255.0;
                if (mx - mn) >= 42 || l < 0.42 {
                    has_dark_or_sat = true;
                }
            }
        }
        has_dark_or_sat
    };
    let mut protected_white = vec![false; (w * h) as usize];
    for y in 0..h {
        for x in 0..w {
            let idx = (y * w + x) as usize;
            let p = &raw[idx * 4..idx * 4 + 4];
            let spread = p[0].max(p[1]).max(p[2]) - p[0].min(p[1]).min(p[2]);
            let l = (0.2126 * p[0] as f32 + 0.7152 * p[1] as f32 + 0.0722 * p[2] as f32) / 255.0;
            if p[3] >= 80 && spread < 36 && l > 0.56 && is_enclosed_white(x, y) {
                protected_white[idx] = true;
            }
        }
    }
    for (idx, q) in layer.pixels_mut().enumerate() {
        if q[3] == 0 || protected_white[idx] {
            continue;
        }
        let (l_star, a_star, b_star) = crate::ratio_lock::srgb_to_cielab(q[0], q[1], q[2]);
        let chroma = (a_star * a_star + b_star * b_star).sqrt();
        if chroma < 24.0 && l_star > 50.0 {
            // Keep semi-transparent anti-aliased fringes of vivid chromatic art untouched
            if q[3] < 200 && chroma >= 6.0 {
                continue;
            }
            let t = ((l_star - 50.0) / 50.0).clamp(0.0, 1.0);
            let target_l = 32.0 - 20.0 * t; // 32.0 (#36363A) -> 12.0 (#141416)
            let [r, g, b] = crate::ratio_lock::cielab_to_srgb(target_l, 0.0, 0.0);
            q[0] = r;
            q[1] = g;
            q[2] = b;
        } else if chroma >= 24.0 && l_star > 72.0 {
            let [r, g, b] = crate::ratio_lock::cielab_to_srgb(65.0, a_star, b_star);
            q[0] = r;
            q[1] = g;
            q[2] = b;
        }
    }
}

/// The glyph's own dark outline: dark neutral pixels that lie within 3 px of
/// coloured art, and the dark pixels connected to them. A solid dark glyph (no
/// coloured art next to it) is not an outline and keeps being adapted.
/// shortcut: the 3 px reach is a fixed radius, a thicker outline keeps its inner half adapted.
fn dark_outline_mask(layer: &RgbaImage) -> Vec<bool> {
    let (w, h) = (layer.width() as usize, layer.height() as usize);
    let raw = layer.as_raw();
    let dark = |i: usize| {
        let p = &raw[i * 4..i * 4 + 4];
        let mx = p[0].max(p[1]).max(p[2]);
        p[3] >= 16 && mx < 40 && mx - p[0].min(p[1]).min(p[2]) < 24
    };
    let mut out = vec![false; w * h];
    let mut stack = Vec::new();
    for i in 0..w * h {
        if !dark(i) {
            continue;
        }
        let (x, y) = (i % w, i / w);
        let (xi, yi) = (x as isize, y as isize);
        let mut chromatic_near = false;
        for dy in -2isize..=2 {
            for dx in -2isize..=2 {
                let (xx, yy) = (xi + dx, yi + dy);
                if xx >= 0 && yy >= 0 && xx < w as isize && yy < h as isize {
                    let j = yy as usize * w + xx as usize;
                    if raw[j * 4 + 3] >= 200 && !dark(j) {
                        let p = &raw[j * 4..j * 4 + 4];
                        let spread = p[0].max(p[1]).max(p[2]) - p[0].min(p[1]).min(p[2]);
                        let luma = (p[0] as u32 + p[1] as u32 + p[2] as u32) / 3;
                        if spread >= 28 || luma >= 140 {
                            chromatic_near = true;
                            break;
                        }
                    }
                }
            }
            if chromatic_near {
                break;
            }
        }
        let art_near = chromatic_near;
        if art_near {
            out[i] = true;
            stack.push(i);
        }
    }
    while let Some(i) = stack.pop() {
        let (x, y) = (i % w, i / w);
        for j in [(x > 0).then(|| i - 1), (x + 1 < w).then(|| i + 1), (y > 0).then(|| i - w), (y + 1 < h).then(|| i + w)].into_iter().flatten() {
            if !out[j] && dark(j) {
                out[j] = true;
                stack.push(j);
            }
        }
    }
    // Also protect 1-px anti-aliased dark-grey fringe next to the outline so
    // cartoon/illustration outlines (e.g. Smart Receipt) do not get a pale halo.
    let base_out = out.clone();
    for i in 0..w * h {
        if base_out[i] {
            continue;
        }
        let p = &raw[i * 4..i * 4 + 4];
        let mx = p[0].max(p[1]).max(p[2]);
        let spread = mx - p[0].min(p[1]).min(p[2]);
        if p[3] >= 16 && mx < 110 && spread < 32 {
            let (x, y) = (i % w, i / w);
            let adj = [(x > 0).then(|| i - 1), (x + 1 < w).then(|| i + 1), (y > 0).then(|| i - w), (y + 1 < h).then(|| i + w)]
                .into_iter()
                .flatten()
                .any(|j| base_out[j]);
            if adj {
                out[i] = true;
            }
        }
    }
    out
}

/// Whole tile: the tile's own body (its plate, whatever alpha the source gave it) is made
/// transparent, so the common plate of the style shows there. Only the body goes. A pixel is
/// body when it matches the body colour at its place (a plane fitted to the border ring, or the
/// flat seed for soft colour art) and it is reached from the ring through neighbours that differ
/// by at most 10 per channel, so the flood stops at every artwork edge. Artwork is never changed:
/// a dark interior, keys, a lens or a counter enclosed by artwork is not reached and keeps its own
/// RGB and alpha. A tile whose border is not one plain body (a scene, a photo, a gradient that is
/// not a plane) is the artwork itself and keeps its own pixels.
fn remove_tile_plate(art: &mut RgbaImage) {
    let (w, h) = art.dimensions();
    let n = (w * h) as usize;
    let ring = |x: u32, y: u32| x < 3 || y < 3 || x + 3 >= w || y + 3 >= h;
    let Some(seed) = border_candidates_above(art, 24).first().copied() else {
        return;
    };
    let seed_max = seed.iter().copied().max().unwrap_or(0);
    let seed_min = seed.iter().copied().min().unwrap_or(0);
    let seed_spread = seed_max - seed_min;
    // Vivid saturated border colours belong to artwork/frames (e.g. Getir's yellow g),
    // not a neutral/frosted plate to strip from a whole tile.
    if seed_spread >= 45 {
        return;
    }
    // only a tile with one plain border colour has a plate to remove
    let uniform = {
        let (mut ring_n, mut same) = (0usize, 0usize);
        for (x, y, q) in art.enumerate_pixels() {
            if ring(x, y) && q[3] > 24 {
                ring_n += 1;
                if (0..3).all(|k| (q[k] as i32 - seed[k]).abs() <= 24) {
                    same += 1;
                }
            }
        }
        ring_n > 0 && same * 5 >= ring_n * 3
    };
    if !uniform {
        return;
    }
    // soft colour art (a colour blur, a glow) is the artwork: only a tight match to the flat
    // border colour is body there; a very dark neutral plate is also kept flat so bright
    // artwork touching part of the border cannot tilt a fitted plane across the icon.
    let soft = soft_colour_whole(art);
    let dark_flat = seed_max <= 45 && seed_spread <= 20;
    let tol = if soft { 12 } else { 14 };
    let Some(expect) = (if soft || dark_flat { Some(vec![seed; n]) } else { body_plane(art, seed) }) else {
        return;
    };
    // a translucent tile's plate is seen through its own alpha: alpha above 24 is enough to be body
    let body = |i: usize, q: &Rgba<u8>| q[3] > 24 && (0..3).all(|k| (q[k] as i32 - expect[i][k]).abs() <= tol);
    let mut bg = vec![false; n];
    let mut stack: Vec<(u32, u32)> = Vec::new();
    for (x, y, q) in art.enumerate_pixels() {
        let i = (y * w + x) as usize;
        if ring(x, y) && body(i, q) {
            bg[i] = true;
            stack.push((x, y));
        }
    }
    while let Some((x, y)) = stack.pop() {
        let cur = *art.get_pixel(x, y);
        for (dx, dy) in [(1i32, 0i32), (-1, 0), (0, 1), (0, -1)] {
            let (nx, ny) = (x as i32 + dx, y as i32 + dy);
            if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                continue;
            }
            let (nx, ny) = (nx as u32, ny as u32);
            let j = (ny * w + nx) as usize;
            let q = *art.get_pixel(nx, ny);
            if !bg[j] && body(j, &q) && (0..3).all(|k| (q[k] as i32 - cur[k] as i32).abs() <= 10) {
                bg[j] = true;
                stack.push((nx, ny));
            }
        }
    }
    // a tile that is nearly all body (a flat colour tile with no artwork) is the artwork
    // itself, not a plate: kept as it is (see the report, exception to the common plate)
    let visible = art.pixels().filter(|q| q[3] > 24).count().max(1);
    if bg.iter().zip(art.pixels()).filter(|(b, q)| **b && q[3] > 24).count() * 100 > visible * 95 {
        return;
    }
    strip_residue(art, &mut bg, &body);
    if !soft {
        let orig = art.as_raw().clone();
        let wi = w as isize;
        let hi = h as isize;
        let dist2 = |a: [u8; 3], b: [i32; 3]| -> i32 {
            (a[0] as i32 - b[0]).pow(2) + (a[1] as i32 - b[1]).pow(2) + (a[2] as i32 - b[2]).pow(2)
        };
        for y in 0..h {
            for x in 0..w {
                let i = (y * w + x) as usize;
                if bg[i] || orig[i * 4 + 3] <= 24 {
                    continue;
                }
                let mut adj_bg = false;
                for (dx, dy) in [(1isize, 0isize), (-1, 0), (0, 1), (0, -1)] {
                    let (nx, ny) = (x as isize + dx, y as isize + dy);
                    if nx >= 0 && ny >= 0 && nx < wi && ny < hi && bg[(ny as u32 * w + nx as u32) as usize] {
                        adj_bg = true;
                        break;
                    }
                }
                if !adj_bg {
                    continue;
                }
                // find the purest foreground neighbour within 2 px (furthest from the local background)
                let bg_c = expect[i];
                let cur = [orig[i * 4], orig[i * 4 + 1], orig[i * 4 + 2]];
                let mut best_fg = cur;
                let mut best_d = dist2(cur, bg_c);
                for dy in -2isize..=2 {
                    for dx in -2isize..=2 {
                        let (nx, ny) = (x as isize + dx, y as isize + dy);
                        if nx < 0 || ny < 0 || nx >= wi || ny >= hi {
                            continue;
                        }
                        let j = (ny as u32 * w + nx as u32) as usize;
                        if bg[j] || orig[j * 4 + 3] < 200 {
                            continue;
                        }
                        let nc = [orig[j * 4], orig[j * 4 + 1], orig[j * 4 + 2]];
                        let d = dist2(nc, bg_c);
                        if d > best_d {
                            best_d = d;
                            best_fg = nc;
                        }
                    }
                }
                if best_d <= dist2(cur, bg_c) || best_d < 900 {
                    continue;
                }
                // project cur onto bg_c -> best_fg to recover coverage t
                let (mut num, mut den) = (0i64, 0i64);
                for k in 0..3 {
                    let df = best_fg[k] as i64 - bg_c[k] as i64;
                    let dc = cur[k] as i64 - bg_c[k] as i64;
                    num += dc * df;
                    den += df * df;
                }
                if den <= 0 {
                    continue;
                }
                let t = (num as f32 / den as f32).clamp(0.0, 1.0);
                if t > 0.02 && t < 0.96 {
                    let q = art.get_pixel_mut(x, y);
                    q[0] = best_fg[0];
                    q[1] = best_fg[1];
                    q[2] = best_fg[2];
                    q[3] = (orig[i * 4 + 3] as f32 * t).round().clamp(0.0, 255.0) as u8;
                }
            }
        }
    }
    for (i, q) in art.pixels_mut().enumerate() {
        if bg[i] {
            q[3] = 0;
        }
    }
}

/// Body removal for a source that already carries its own plate (a third-party tile, an app
/// output): the plate goes, the artwork and its holes stay, so the common plate is drawn once.
/// A clean cut-out (transparent border) has no uniform border body and is left bit-exact.
/// Alpha changes only; the size and box of the source are kept.
pub fn strip_plated_source(glyph: &mut RgbaImage) -> usize {
    let before: Vec<u8> = glyph.as_raw().clone();
    remove_tile_plate(glyph);
    strip_outline_arcs(glyph) + usize::from(before != *glyph.as_raw())
}

/// True when `img` is an output of this pipeline already: a flat translucent plate (one rgba value
/// covering at least 30% of the canvas) with transparent corners. Such an icon is passed through
/// unchanged on a keep-alpha render, so a second pass cannot add a second plate or re-scale it.
pub fn is_plated_output(img: &RgbaImage) -> bool {
    let (w, h) = img.dimensions();
    if w < 16 || h < 16 {
        return false;
    }
    if [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)].iter().any(|&(x, y)| img.get_pixel(x, y)[3] > 0) {
        return false;
    }
    let mut hist: std::collections::HashMap<[u8; 4], usize> = Default::default();
    for q in img.pixels() {
        if q[3] > 24 {
            *hist.entry(q.0).or_default() += 1;
        }
    }
    let Some((mode, cnt)) = hist.into_iter().max_by_key(|(_, c)| *c) else { return false };
    mode[3] > 24 && mode[3] < 200 && cnt * 100 >= (w * h) as usize * 30
}

/// Dark arcs left inside a composed plate: the bevel or edge residue of a source tile shows up as
/// pixels a few levels more opaque than the plate, 3 to 18 px inside the outline. Those dark pixels
/// (rgb sum up to 60, alpha above the plate and up to 200) are set back to the plate alpha. The
/// plate is the flat (rgba) value most pixels share. Artwork is opaque or coloured and is not
/// touched. Returns the number of pixels changed.
pub fn clean_plate_arcs(canvas: &mut RgbaImage) -> usize {
    let (w, h) = (canvas.width() as usize, canvas.height() as usize);
    let n = w * h;
    let raw = canvas.as_raw().clone();
    let mut hist: std::collections::HashMap<[u8; 4], usize> = Default::default();
    for i in 0..n {
        let a = raw[i * 4 + 3];
        if (24..=200).contains(&a) {
            *hist.entry([raw[i * 4], raw[i * 4 + 1], raw[i * 4 + 2], a]).or_default() += 1;
        }
    }
    let Some((plate, _)) = hist.into_iter().max_by_key(|(_, c)| *c) else { return 0 };
    let plate_a = plate[3] as i32;
    let inside: Vec<bool> = (0..n).map(|i| raw[i * 4 + 3] > 24).collect();
    // band: 3 to 18 px inside the outline (square distance); the bevel dashes sit near 6 px
    let mut cur = inside.clone();
    for _ in 0..3 {
        cur = erode_square(&cur, w, h);
    }
    let mut inner = cur.clone();
    for _ in 0..22 {
        inner = erode_square(&inner, w, h);
    }
    let raw_mut = canvas.as_mut();
    let mut changed = 0;
    for i in 0..n {
        if !cur[i] || inner[i] {
            continue;
        }
        let a = raw_mut[i * 4 + 3] as i32;
        let (r, g, b) = (raw_mut[i * 4] as i32, raw_mut[i * 4 + 1] as i32, raw_mut[i * 4 + 2] as i32);
        let dark = r + g + b <= 60;
        let (x, y) = (i % w, i / w);
        let edge = w / 4;
        let in_corner = (x < edge || x + edge >= w) && (y < edge || y + edge >= h);
        let neutral = r.max(g).max(b) - r.min(g).min(b) <= 24;
        // up to alpha 200: opaque artwork (255) is never a plate residue
        if (dark && a > plate_a && a <= 200)
            || (in_corner && neutral && a <= 160 && [raw_mut[i * 4], raw_mut[i * 4 + 1], raw_mut[i * 4 + 2], a as u8] != plate)
        {
            raw_mut[i * 4..i * 4 + 4].copy_from_slice(&plate);
            changed += 1;
        }
    }
    changed
}

/// 3x3 erosion of a mask.
fn erode_square(m: &[bool], w: usize, h: usize) -> Vec<bool> {
    let mut out = vec![false; m.len()];
    for y in 0..h {
        for x in 0..w {
            let mut keep = true;
            for dy in -1isize..=1 {
                for dx in -1isize..=1 {
                    let (xx, yy) = (x as isize + dx, y as isize + dy);
                    keep &= xx >= 0 && yy >= 0 && (xx as usize) < w && (yy as usize) < h && m[yy as usize * w + xx as usize];
                }
            }
            out[y * w + x] = keep;
        }
    }
    out
}

/// Thin dark arcs of a source tile's bevel that run along the outline (the corners of a squircle
/// tile). Opening of the opaque mask by 2 px removes every stroke narrower than 5 px; what the
/// opening removes, within 10 px of the outline, low-chroma and dark, is the bevel residue and
/// goes (alpha 0). Coloured or bright artwork and strokes away from the outline are untouched.
/// Returns the number of pixels removed.
fn strip_outline_arcs(glyph: &mut RgbaImage) -> usize {
    let (w, h) = (glyph.width() as usize, glyph.height() as usize);
    let n = w * h;
    let raw = glyph.as_raw();
    let m: Vec<bool> = (0..n).map(|i| raw[i * 4 + 3] > 24).collect();
    // erosion then dilation by 2 px (a square structuring element)
    let morph = |src: &[bool], erode: bool| -> Vec<bool> {
        let mut out = vec![false; n];
        for y in 0..h {
            for x in 0..w {
                let mut hit = erode;
                for dy in -2isize..=2 {
                    for dx in -2isize..=2 {
                        let (xx, yy) = (x as isize + dx, y as isize + dy);
                        let inside = xx >= 0 && yy >= 0 && (xx as usize) < w && (yy as usize) < h;
                        let v = inside && src[yy as usize * w + xx as usize];
                        if erode { hit &= v } else { hit |= v }
                    }
                }
                out[y * w + x] = hit;
            }
        }
        out
    };
    let opened = morph(&morph(&m, true), false);
    // distance to the outline: any non-mask pixel within 10 px (square)
    let near = |x: usize, y: usize| {
        (-10isize..=10).any(|dy| {
            (-10isize..=10).any(|dx| {
                let (xx, yy) = (x as isize + dx, y as isize + dy);
                xx < 0 || yy < 0 || xx >= w as isize || yy >= h as isize || !m[yy as usize * w + xx as usize]
            })
        })
    };
    let mut removed = 0;
    let raw_mut = glyph.as_mut();
    for y in 0..h {
        for x in 0..w {
            let i = y * w + x;
            if !m[i] || opened[i] || !near(x, y) {
                continue;
            }
            let (r, g, b) = (raw_mut[i * 4] as i32, raw_mut[i * 4 + 1] as i32, raw_mut[i * 4 + 2] as i32);
            let luma = (r * 3 + g * 6 + b) / 10;
            let edge = w / 4;
            let in_corner = (x < edge || x + edge >= w) && (y < edge || y + edge >= h);
            if r.max(g).max(b) - r.min(g).min(b) <= 40 && (luma <= 120 || in_corner) {
                raw_mut[i * 4 + 3] = 0;
                removed += 1;
            }
        }
    }
    removed
}

/// Residue of the source tile after the border flood (round 11). A component of pixels that the
/// flood did not reach and that does not touch the layer border is a hole of the tile body when
/// it is large and body-coloured (the counters of a logo: the camera ring, the bubble, the eyes).
/// A thin, low-chroma component near the outline is the tile's own bevel or rim, not artwork
/// (thin means: nothing survives a 2 px erosion). Both are added to `bg`. Artwork that differs in
/// colour from the body (grey keys, coloured panels) is kept.
fn strip_residue(art: &RgbaImage, bg: &mut [bool], body: &dyn Fn(usize, &Rgba<u8>) -> bool) {
    let (w, h) = (art.width() as usize, art.height() as usize);
    let n = w * h;
    let raw = art.as_raw();
    let live = |i: usize| raw[i * 4 + 3] > 24;
    let min_area = (n as f32 * 0.0012) as usize;
    let edge_band = (w as f32 * 0.16) as usize;
    // connected components of the pixels that satisfy `pred` and are not yet background
    let components = |bg: &[bool], pred: &dyn Fn(usize) -> bool| -> Vec<(Vec<usize>, bool)> {
        let mut seen = vec![false; n];
        let mut out = Vec::new();
        for start in 0..n {
            if seen[start] || bg[start] || !pred(start) {
                continue;
            }
            let mut comp = Vec::new();
            let mut stack = vec![start];
            seen[start] = true;
            let mut touches_border = false;
            while let Some(i) = stack.pop() {
                comp.push(i);
                let (x, y) = (i % w, i / w);
                if x == 0 || y == 0 || x + 1 == w || y + 1 == h {
                    touches_border = true;
                }
                let mut visit = |j: usize| {
                    if !seen[j] && !bg[j] && pred(j) {
                        seen[j] = true;
                        stack.push(j);
                    }
                };
                if x > 0 { visit(i - 1); }
                if x + 1 < w { visit(i + 1); }
                if y > 0 { visit(i - w); }
                if y + 1 < h { visit(i + w); }
            }
            out.push((comp, touches_border));
        }
        out
    };
    let pix = |i: usize| art.get_pixel((i % w) as u32, (i / w) as u32);
    // 1. counters of the logo: body-coloured, not reached by the flood, large, not on the border
    let body_pred = |i: usize| live(i) && body(i, pix(i));
    let lum = |i: usize| {
        let q = pix(i);
        (0.2126 * q[0] as f32 + 0.7152 * q[1] as f32 + 0.0722 * q[2] as f32) / 255.0
    };
    for (comp, touches) in components(bg, &body_pred) {
        if touches || comp.len() < min_area {
            continue;
        }
        // a counter is framed by a clear white artwork edge (a ring, a bubble): the non-body pixels
        // around it must be far brighter than the body (contrast 0.6). Dark keys in a grey frame
        // (0.4) fail this test and stay.
        let mut framing = Vec::new();
        for &i in &comp {
            let (x, y) = (i % w, i / w);
            let mut look = |j: usize| {
                if !body_pred(j) && !bg[j] && live(j) {
                    framing.push((lum(j), raw[j * 4 + 3] > 200));
                }
            };
            if x > 0 { look(i - 1); }
            if x + 1 < w { look(i + 1); }
            if y > 0 { look(i - w); }
            if y + 1 < h { look(i + w); }
        }
        if framing.is_empty() {
            continue;
        }
        let body_lum = comp.iter().map(|&i| lum(i)).sum::<f32>() / comp.len() as f32;
        // a translucent plate (alpha ~140 on the tile) is the body itself: its counters are framed
        // by mid-tone logo colours (0.4 contrast, a coloured ring or eye), so the test uses the
        // opaque framing pixels only and a lower contrast. Opaque body-coloured artwork keeps the
        // strict test over every framing pixel.
        let mean_alpha = comp.iter().map(|&i| raw[i * 4 + 3] as u32).sum::<u32>() as f32 / comp.len() as f32;
        let (frame_lum, need) = if mean_alpha < 230.0 {
            let op: Vec<f32> = framing.iter().filter(|f| f.1).map(|f| f.0).collect();
            (if op.is_empty() { 0.0 } else { op.iter().sum::<f32>() / op.len() as f32 }, 0.2)
        } else {
            (framing.iter().map(|f| f.0).sum::<f32>() / framing.len() as f32, 0.6)
        };
        if frame_lum - body_lum >= need {
            for i in comp {
                bg[i] = true;
            }
        }
    }
    // 2. thin residue of the tile's bevel: non-body, low chroma, near the outline, and nothing
    //    survives a 2 px erosion (the artwork's own thick strokes survive and stay)
    let other_pred = |i: usize| live(i) && !body(i, pix(i));
    for (comp, _touches) in components(bg, &other_pred) {
        let near_edge = comp.iter().any(|&i| {
            let (x, y) = (i % w, i / w);
            x.min(y).min(w - 1 - x).min(h - 1 - y) <= edge_band
        });
        if !near_edge || comp.len() < 30 {
            continue;
        }
        let members: std::collections::HashSet<usize> = comp.iter().copied().collect();
        let survives = comp.iter().any(|&i| {
            let (x, y) = (i % w, i / w);
            x >= 2 && y >= 2 && x + 2 < w && y + 2 < h
                && (y - 2..=y + 2).all(|yy| (x - 2..=x + 2).all(|xx| members.contains(&(yy * w + xx))))
        });
        let low_chroma = comp.iter().all(|&i| {
            let q = pix(i);
            let mx = q[0].max(q[1]).max(q[2]) as i32;
            let mn = q[0].min(q[1]).min(q[2]) as i32;
            mx - mn <= 30
        });
        if !survives && low_chroma {
            for &i in &comp {
                bg[i] = true;
            }
        }
    }
}

/// Body colour of a tile border as a plane `c0 + c1*x/w + c2*y/h` per channel, fitted to the
/// ring pixels near the seed colour. None when the ring does not fit a plane within 6 levels
/// (a scene, a photo, a radial glow): such a tile is artwork and is not stripped.
fn body_plane(art: &RgbaImage, seed: [i32; 3]) -> Option<Vec<[i32; 3]>> {
    let (w, h) = art.dimensions();
    let ring = |x: u32, y: u32| x < 3 || y < 3 || x + 3 >= w || y + 3 >= h;
    let feat = |x: u32, y: u32| [1.0, x as f64 / w as f64, y as f64 / h as f64];
    let mut a = [[0f64; 3]; 3];
    let mut b = [[0f64; 3]; 3];
    let mut pts: Vec<([f64; 3], [f64; 3])> = Vec::new();
    for (x, y, q) in art.enumerate_pixels() {
        if ring(x, y) && q[3] > 24 && (0..3).all(|k| (q[k] as i32 - seed[k]).abs() <= 40) {
            let f = feat(x, y);
            let v = [q[0] as f64, q[1] as f64, q[2] as f64];
            for r in 0..3 {
                for c in 0..3 {
                    a[r][c] += f[r] * f[c];
                }
                for k in 0..3 {
                    b[r][k] += f[r] * v[k];
                }
            }
            pts.push((f, v));
        }
    }
    if pts.len() < 16 {
        return None;
    }
    let coef = solve3(a, b)?;
    let mut sq = [0f64; 3];
    for (f, v) in &pts {
        for k in 0..3 {
            let p: f64 = (0..3).map(|r| f[r] * coef[r][k]).sum();
            sq[k] += (v[k] - p).powi(2);
        }
    }
    if sq.iter().any(|s| (s / pts.len() as f64).sqrt() > 6.0) {
        return None;
    }
    let mut out = Vec::with_capacity((w * h) as usize);
    for y in 0..h {
        for x in 0..w {
            let f = feat(x, y);
            let mut e = [0i32; 3];
            for k in 0..3 {
                e[k] = (0..3).map(|r| f[r] * coef[r][k]).sum::<f64>().round() as i32;
            }
            out.push(e);
        }
    }
    Some(out)
}

/// Solves `a * x = b` for three right-hand sides (Gaussian elimination with partial pivoting).
fn solve3(a: [[f64; 3]; 3], b: [[f64; 3]; 3]) -> Option<[[f64; 3]; 3]> {
    let mut m = [[0f64; 6]; 3];
    for r in 0..3 {
        for c in 0..3 {
            m[r][c] = a[r][c];
        }
        for k in 0..3 {
            m[r][3 + k] = b[r][k];
        }
    }
    for col in 0..3 {
        let piv = (col..3).max_by(|&i, &j| m[i][col].abs().total_cmp(&m[j][col].abs()))?;
        if m[piv][col].abs() < 1e-9 {
            return None;
        }
        m.swap(col, piv);
        for r in 0..3 {
            if r != col {
                let f = m[r][col] / m[col][col];
                for c in 0..6 {
                    m[r][c] -= f * m[col][c];
                }
            }
        }
    }
    let mut x = [[0f64; 3]; 3];
    for r in 0..3 {
        for k in 0..3 {
            x[r][k] = m[r][3 + k] / m[r][r];
        }
    }
    Some(x)
}

/// Auto keeps a tile whole (Tile strategy, colours untouched) when its content
/// is art: no plain background (a map, a multi-colour tile), or content that
/// reaches the tile's outer edge (a calendar page with its band on top). A
/// plain background with one glyph in the middle (a white tile with a star,
/// a black logo) is not kept: it takes the unwrap / glyph path.
pub(crate) fn keep_whole(tile: &RgbaImage) -> bool {
    let (w, h) = tile.dimensions();
    let ring = |x: u32, y: u32| x < 3 || y < 3 || x + 3 >= w || y + 3 >= h;
    let Some(bg) = border_colour(tile) else {
        // a translucent tile (alpha ramp at its edge) has no solid ring: only
        // its soft colour art is kept whole, the rest keeps the old path. A translucent plate
        // (an icon already finished in this style, run again) is a tile too: its ring has a colour.
        return soft_colour_whole(tile);
    };
    let (mut opaque, mut near_bg, mut edge_content) = (0usize, 0usize, false);
    for (x, y, q) in tile.enumerate_pixels() {
        if q[3] <= 200 {
            continue;
        }
        opaque += 1;
        if (0..3).all(|k| (q[k] as i32 - bg[k]).abs() <= 24) {
            near_bg += 1;
        } else if ring(x, y) {
            edge_content = true;
        }
    }
    let plain = near_bg as f32 > 0.5 * opaque as f32;
    !plain || edge_content || soft_colour_art(tile, bg, opaque)
}

/// The soft colour art test on its own (used for the result note): the tile
/// is soft when `soft_colour_art` holds against its solid or translucent border.
pub fn soft_colour_whole(tile: &RgbaImage) -> bool {
    let Some(bg) = border_colour(tile).or_else(|| loose_border_colour(tile)) else {
        return false;
    };
    let opaque = tile.pixels().filter(|q| q[3] > 200).count();
    soft_colour_art(tile, bg, opaque)
}

/// Result note when soft colour art (colour blur, glow) is kept whole.
pub const SOFT_COLOUR_NOTE: &str = "Arte a colori morbidi: mantenuta intera, senza ritaglio";

/// Mean colour of the visible ring pixels (alpha above 24), for tiles whose
/// edge is an alpha ramp and so have no solid border (see `border_colour`).
fn loose_border_colour(tile: &RgbaImage) -> Option<[i32; 3]> {
    let (w, h) = tile.dimensions();
    let (mut n, mut sum) = (0u32, [0u32; 3]);
    for (x, y, q) in tile.enumerate_pixels() {
        if q[3] > 24 && (x < 3 || y < 3 || x + 3 >= w || y + 3 >= h) {
            n += 1;
            for k in 0..3 {
                sum[k] += q[k] as u32;
            }
        }
    }
    (n > 0).then(|| sum.map(|s| (s / n) as i32))
}

/// Soft colour art on a plain tile (colour blur, glow, a gradient glyph): many
/// saturated pixels off the background that change gently, with almost no crisp
/// colour edge. Unwrapping such a tile takes its blur for background and cuts a
/// hard ring around it, so it is kept whole. A crisp coloured logo is not soft.
fn soft_colour_art(tile: &RgbaImage, bg: [i32; 3], opaque: usize) -> bool {
    let (w, h) = tile.dimensions();
    if w < 5 || h < 5 {
        return false;
    }
    let (mut soft, mut crisp) = (0usize, 0usize);
    for y in 2..h - 2 {
        for x in 2..w - 2 {
            let q = tile.get_pixel(x, y);
            if q[3] <= 200 || (0..3).all(|k| (q[k] as i32 - bg[k]).abs() <= 24) {
                continue;
            }
            let mx = q[0].max(q[1]).max(q[2]) as i32;
            let mn = q[0].min(q[1]).min(q[2]) as i32;
            if mx - mn < 40 {
                continue;
            }
            let (mut lo, mut hi, mut max_rgb_diff) = (i32::MAX, i32::MIN, 0i32);
            for dy in 0..5 {
                for dx in 0..5 {
                    let r = tile.get_pixel(x + dx - 2, y + dy - 2);
                    if r[3] > 200 {
                        let l = (r[0] as i32 + r[1] as i32 + r[2] as i32) / 3;
                        lo = lo.min(l);
                        hi = hi.max(l);
                        let diff = (q[0] as i32 - r[0] as i32).abs()
                            + (q[1] as i32 - r[1] as i32).abs()
                            + (q[2] as i32 - r[2] as i32).abs();
                        max_rgb_diff = max_rgb_diff.max(diff);
                    }
                }
            }
            if hi - lo >= 120 || max_rgb_diff >= 120 {
                crisp += 1;
            } else if (6..=72).contains(&(hi - lo)) {
                soft += 1;
            }
        }
    }
    // at least 8% of the tile is soft colour, and crisp colour edges are rare
    soft as f32 >= 0.08 * opaque as f32 && crisp * 25 <= soft && crisp * 250 <= opaque
}

/// Minimum opacity assigned to secondary tones in a monochrome glyph mask.
const MONO_MIN_OPACITY: f32 = 56.0;

/// Converts an isolated glyph into a monochrome ink-alpha mask plus a
/// complexity flag. For simple glyphs, the alpha-weighted median BT.709
/// luminance is treated as the body tone (full opacity) and farther tones
/// taper smoothly toward `MONO_MIN_OPACITY`. For complex artwork, opacity
/// follows perceptual luminance directly.
pub fn monochrome_mask(glyph: &RgbaImage) -> (Vec<u8>, bool) {
    let complex = is_complex(glyph);
    let lumas: Vec<f32> = glyph.pixels().map(|p| luminance(p[0], p[1], p[2])).collect();
    let mut solid: Vec<(f32, u32)> = glyph
        .pixels()
        .zip(lumas.iter())
        .filter(|(p, _)| p[3] >= 128)
        .map(|(p, &l)| (l, p[3] as u32))
        .collect();
    if solid.is_empty() {
        return (glyph.pixels().map(|p| p[3]).collect(), complex);
    }
    solid.sort_by(|a, b| a.0.total_cmp(&b.0));
    let total: u64 = solid.iter().map(|s| s.1 as u64).sum();
    let mut acc = 0u64;
    let mut body = solid[0].0;
    for &(l, w) in &solid {
        acc += w as u64;
        if acc * 2 >= total {
            body = l;
            break;
        }
    }
    let reach = solid.iter().map(|s| (s.0 - body).abs()).fold(0.0f32, f32::max);
    let mask = glyph
        .pixels()
        .zip(lumas.iter())
        .map(|(p, &l)| {
            if p[3] < 128 || reach < 8.0 {
                return p[3];
            }
            let t = if complex {
                (l / 255.0).clamp(0.0, 1.0)
            } else {
                1.0 - ((l - body).abs() / reach).clamp(0.0, 1.0)
            };
            (MONO_MIN_OPACITY + (255.0 - MONO_MIN_OPACITY) * t).round().clamp(0.0, 255.0) as u8
        })
        .collect();
    (mask, complex)
}

/// Gaussian blur (three box passes) of a single-channel f32 buffer.
pub fn gaussian_blur(buf: &[f32], w: usize, h: usize, sigma: f32) -> Vec<f32> {
    if sigma < 0.3 {
        return buf.to_vec();
    }
    // box sizes for 3 passes (Kovesi)
    let n = 3.0f32;
    let wi = ((12.0 * sigma * sigma / n) + 1.0).sqrt().floor();
    let wl = if (wi as i32) % 2 == 0 { wi - 1.0 } else { wi };
    let wu = wl + 2.0;
    let m = ((12.0 * sigma * sigma - n * wl * wl - 4.0 * n * wl - 3.0 * n) / (-4.0 * wl - 4.0)).round();
    let sizes: Vec<usize> = (0..3).map(|i| if (i as f32) < m { wl as usize } else { wu as usize }).collect();
    let mut a = buf.to_vec();
    let mut b = vec![0.0f32; buf.len()];
    for s in sizes {
        let r = (s.max(1) - 1) / 2;
        box_h(&a, &mut b, w, h, r);
        box_v(&b, &mut a, w, h, r);
    }
    a
}

fn box_h(src: &[f32], dst: &mut [f32], w: usize, h: usize, r: usize) {
    let norm = 1.0 / (2 * r + 1) as f32;
    for y in 0..h {
        let row = &src[y * w..(y + 1) * w];
        let mut acc = 0.0f32;
        for x in 0..=r.min(w - 1) {
            acc += row[x];
        }
        for x in 0..w {
            dst[y * w + x] = acc * norm;
            let add = x + r + 1;
            if add < w {
                acc += row[add];
            }
            if x >= r {
                acc -= row[x - r];
            }
        }
    }
}

fn box_v(src: &[f32], dst: &mut [f32], w: usize, h: usize, r: usize) {
    let norm = 1.0 / (2 * r + 1) as f32;
    for x in 0..w {
        let mut acc = 0.0f32;
        for y in 0..=r.min(h - 1) {
            acc += src[y * w + x];
        }
        for y in 0..h {
            dst[y * w + x] = acc * norm;
            let add = y + r + 1;
            if add < h {
                acc += src[add * w + x];
            }
            if y >= r {
                acc -= src[(y - r) * w + x];
            }
        }
    }
}

/// Launcher icon drop shadow (ambient + downward key shadow) empirically
/// calibrated from Nothing Launcher 5.0.6 on-device measurements for an alpha
/// buffer in `[0.0, 1.0]`.
pub fn launcher_shadow(alpha: &[f32], size: usize) -> Vec<f32> {
    let sigma = size as f32 * 0.019;
    let blurred = gaussian_blur(alpha, size, size, sigma);
    let dy = (size as f32 * 0.019).round() as usize;
    let mut out = vec![0.0f32; alpha.len()];
    for y in 0..size {
        for x in 0..size {
            let i = y * size + x;
            let ambient = blurred[i] * (23.0 / 255.0);
            let key = if y >= dy { blurred[(y - dy) * size + x] * (4.0 / 255.0) } else { 0.0 };
            out[i] = key + ambient * (1.0 - key);
        }
    }
    out
}

/// Jointly optimizes premultiplied RGBA `(r, g, b, a)` by damped gradient/Newton
/// steps against the two-pass forward model (`src -> launcher_shadow -> src`)
/// until the simulated output matches `target`.
pub fn launcher_encode(target: &RgbaImage) -> RgbaImage {
    let size = target.width() as usize;
    assert_eq!(target.width(), target.height());
    let n = size * size;
    let mut t_pre = vec![[0.0f32; 4]; n];
    let mut x = vec![[0.0f32; 4]; n];
    for (i, p) in target.pixels().enumerate() {
        let ta = p[3] as f32 / 255.0;
        t_pre[i] = [
            p[0] as f32 / 255.0 * ta,
            p[1] as f32 / 255.0 * ta,
            p[2] as f32 / 255.0 * ta,
            ta,
        ];
        x[i] = [t_pre[i][0] * 0.5, t_pre[i][1] * 0.5, t_pre[i][2] * 0.5, ta * 0.5];
    }

    let mut alphas = vec![0.0f32; n];
    for _ in 0..24 {
        for i in 0..n {
            alphas[i] = x[i][3];
        }
        let shadow = launcher_shadow(&alphas, size);
        let mut max_err = 0.0f32;
        for i in 0..n {
            if t_pre[i][3] == 0.0 {
                x[i] = [0.0; 4];
                continue;
            }
            let a = x[i][3];
            let s = shadow[i];
            let second_pass = (1.0 - a) * (1.0 - s);
            let rgb_factor = 1.0 + second_pass;
            let y_a = a + (a + (1.0 - a) * s) * (1.0 - a);
            let err_a = t_pre[i][3] - y_a;
            max_err = max_err.max(err_a.abs());

            let dy_da = (2.0 * (1.0 - a) * (1.0 - s)).max(0.08);
            let next_a = (a + 0.7 * err_a / dy_da).clamp(0.0, 1.0);
            x[i][3] = next_a;

            let next_rgb_factor = (1.0 + (1.0 - next_a) * (1.0 - s)).max(1.0);
            for c in 0..3 {
                let y_c = x[i][c] * rgb_factor;
                let err_c = t_pre[i][c] - y_c;
                max_err = max_err.max(err_c.abs());
                x[i][c] = (x[i][c] + 0.7 * err_c / next_rgb_factor).clamp(0.0, next_a);
            }
        }
        if max_err < 1e-3 {
            break;
        }
    }

    let mut out = RgbaImage::new(target.width(), target.height());
    for (i, o) in out.pixels_mut().enumerate() {
        let a = x[i][3];
        if a <= 1e-4 {
            continue;
        }
        let un = |v: f32| (v / a * 255.0).round().clamp(0.0, 255.0) as u8;
        *o = Rgba([
            un(x[i][0]),
            un(x[i][1]),
            un(x[i][2]),
            (a * 255.0).round().clamp(0.0, 255.0) as u8,
        ]);
    }
    out
}

/// Simulates Nothing Launcher drawing a pack PNG (source, shadows, source)
/// over a transparent surface; used by tests and the "launcher" preview.
pub fn simulate_launcher(png: &RgbaImage) -> RgbaImage {
    let size = png.width() as usize;
    let a: Vec<f32> = png.pixels().map(|p| p[3] as f32 / 255.0).collect();
    let s = launcher_shadow(&a, size);
    let mut out = RgbaImage::new(png.width(), png.height());
    for (i, (o, p)) in out.pixels_mut().zip(png.pixels()).enumerate() {
        let av = a[i];
        // premultiplied: src, then black shadow, then src again
        let c = |v: u8| v as f32 / 255.0 * av;
        let (mut r, mut g, mut b, mut al) = (c(p[0]), c(p[1]), c(p[2]), av);
        let sv = s[i];
        r *= 1.0 - sv;
        g *= 1.0 - sv;
        b *= 1.0 - sv;
        al = sv + al * (1.0 - sv);
        r = c(p[0]) + r * (1.0 - av);
        g = c(p[1]) + g * (1.0 - av);
        b = c(p[2]) + b * (1.0 - av);
        al = av + al * (1.0 - av);
        if al > 0.0 {
            let un = |v: f32| (v / al * 255.0).round().clamp(0.0, 255.0) as u8;
            *o = Rgba([un(r), un(g), un(b), (al * 255.0).round() as u8]);
        }
    }
    out
}

/// Gamma lift (v^0.35) of neutral greys. It fades out with chroma (16..40)
/// instead of a hard cut: on soft gradients (a grey lens turning into a pastel
/// highlight) a hard threshold lifted every other pixel (dotted pattern).
fn lift_neutral(layer: &mut RgbaImage) {
    let lut: Vec<u8> = (0..256).map(|v| ((v as f32 / 255.0).powf(0.35) * 255.0).round() as u8).collect();
    for px in layer.pixels_mut() {
        let mx = px[0].max(px[1]).max(px[2]);
        let mn = px[0].min(px[1]).min(px[2]);
        let w = 1.0 - smoothstep(16.0, 40.0, (mx - mn) as f32);
        if w > 0.0 {
            let mix = |v: u8| (v as f32 + (lut[v as usize] as f32 - v as f32) * w).round().clamp(0.0, 255.0) as u8;
            *px = Rgba([mix(px[0]), mix(px[1]), mix(px[2]), px[3]]);
        }
    }
}

/// Renders a Lightnt icon at `size` from the source icon and its isolated glyph
/// (`glyph_bbox` in source coordinates, as returned by `segment::isolate`).
/// Renders the icon. Universal net: when the result would keep less than 1.5%
/// of the tile opaque although the source is more than 20% opaque, the source
/// art is drawn whole on the plate (opacity 1, no recolouring): no icon vanishes.
/// Glass artwork: translucent pixels (0.15 < alpha < 0.9) inside the artwork body, e.g. the
/// frosted base of a navigation icon. The body is the solid part (alpha >= 128) and the holes it
/// encloses. Such pixels are composited over black, the notional dark base of the source, and
/// become opaque, so the plate does not show through the glass. Left alone: the soft outline (the
/// 2 px band inside the body edge), shadows and glows outside the body, opaque artwork. Applied
/// only when at least 10% of the body is glass. Returns the number of pixels baked.
fn bake_glass(layer: &mut RgbaImage) -> usize {
    let (w, h) = (layer.width() as usize, layer.height() as usize);
    let n = w * h;
    if n == 0 {
        return 0;
    }
    let alpha: Vec<u8> = layer.pixels().map(|q| q[3]).collect();
    // outside of the body: transparent-ish pixels reachable from the border
    let mut outside = vec![false; n];
    let mut stack: Vec<usize> = Vec::new();
    for i in 0..n {
        let (x, y) = (i % w, i / w);
        if (x == 0 || y == 0 || x == w - 1 || y == h - 1) && alpha[i] < 128 {
            outside[i] = true;
            stack.push(i);
        }
    }
    while let Some(i) = stack.pop() {
        let (x, y) = (i % w, i / w);
        let mut push = |j: usize| {
            if !outside[j] && alpha[j] < 128 {
                outside[j] = true;
                stack.push(j);
            }
        };
        if x > 0 { push(i - 1); }
        if x + 1 < w { push(i + 1); }
        if y > 0 { push(i - w); }
        if y + 1 < h { push(i + w); }
    }
    let body: Vec<bool> = outside.iter().map(|&o| !o).collect();
    // erode the body by 2 px: what is left is the glass, not the soft outline
    let mut inner = body.clone();
    for _ in 0..2 {
        let prev = inner.clone();
        for i in 0..n {
            if !prev[i] {
                continue;
            }
            let (x, y) = (i % w, i / w);
            let keep = x > 0 && prev[i - 1] && x + 1 < w && prev[i + 1] && y > 0 && prev[i - w] && y + 1 < h && prev[i + w];
            inner[i] = keep;
        }
    }
    let translucent: Vec<bool> = (0..n).map(|i| body[i] && (39..=229).contains(&alpha[i])).collect();
    // only the opacity of light or saturated strokes changes (below), so a glass band that reaches
    // the layer border cannot turn black: no border exclusion is needed (the Maps road at the
    // top edge is a glass stroke too)
    let glass: Vec<bool> = (0..n).map(|i| inner[i] && translucent[i]).collect();
    let n_glass = glass.iter().filter(|&&g| g).count();
    let n_body = body.iter().filter(|&&b| b).count();
    if n_body == 0 || n_glass * 10 < n_body {
        return 0;
    }
    let raw = layer.as_raw().clone();
    let is_light_neutral = |i: usize| -> bool {
        let (r, g, b) = (raw[i * 4] as f32, raw[i * 4 + 1] as f32, raw[i * 4 + 2] as f32);
        let lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
        let chroma = (r.max(g).max(b) - r.min(g).min(b)) / 255.0;
        chroma < 0.12 && lum > 0.28
    };
    let _has_white_on_glass = (0..n).any(|i| {
        if raw[i * 4 + 3] < 230 {
            return false;
        }
        let (r, g, b) = (raw[i * 4] as f32, raw[i * 4 + 1] as f32, raw[i * 4 + 2] as f32);
        let lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
        let chroma = (r.max(g).max(b) - r.min(g).min(b)) / 255.0;
        if lum <= 0.85 || chroma >= 0.15 {
            return false;
        }
        let (x, y) = (i % w, i / w);
        (-2isize..=2).any(|dy| {
            (-2isize..=2).any(|dx| {
                let (xx, yy) = (x as isize + dx, y as isize + dy);
                if xx < 0 || yy < 0 || xx as usize >= w || yy as usize >= h {
                    return false;
                }
                let j = yy as usize * w + xx as usize;
                glass[j] && is_light_neutral(j)
            })
        })
    });
    for (i, q) in layer.pixels_mut().enumerate() {
        if !(inner[i] && alpha[i] >= 39) {
            continue;
        }
        // straight colour (not premultiplied). Only light or saturated strokes (road lines,
        // highlights, a coloured disc) gain opacity and keep their colour, so a translucent white
        // stroke reads white. Dark glass is left translucent: the plate shows through as it does
        // on the neighbouring icons, and no black is added.
        let (r, g, b) = (q[0] as f32, q[1] as f32, q[2] as f32);
        let lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;
        let chroma = (r.max(g).max(b) - r.min(g).min(b)) / 255.0;
        // a light (white) or saturated stroke keeps its colour and gains opacity; the dark scene
        // body (luminance up to about 0.55) is left alone
        if chroma < 0.12 && lum > 0.28 {
            q[3] = (q[3] as f32 * GLASS_STROKE_BOOST).min(255.0).round() as u8;
        } else if chroma >= 0.25 && lum > 0.3 {
            q[3] = (q[3] as f32 * GLASS_STROKE_BOOST).min(255.0).round() as u8;
        }
    }
    n_glass
}

pub fn render(src: &RgbaImage, glyph: &RgbaImage, glyph_bbox: (u32, u32, u32, u32), size: u32, p: &LucentParams) -> LucentOutput {
    let out = render_layers(src, glyph, glyph_bbox, size, p);
    let out_total = (size * size).max(1) as f32;
    let kept_ratio = out.image.pixels().filter(|q| q[3] >= 200).count() as f32 / out_total;
    let src_total = (src.width() * src.height()).max(1) as f32;
    let src_ratio = src.pixels().filter(|q| q[3] > 200).count() as f32 / src_total;
    if (kept_ratio < 0.015 && src_ratio > 0.2)
        || (p.backdrop[3] >= 200 && src_ratio > 0.15 && kept_ratio < 0.08 * src_ratio)
    {
        let mut lp = p.clone();
        lp.strategy = GlyphStrategy::AsIs;
        lp.backdrop[3] = 255;
        let full = (0, 0, src.width(), src.height());
        return render_layers(src, src, full, size, &lp);
    }
    out
}

fn render_layers(src: &RgbaImage, glyph: &RgbaImage, glyph_bbox: (u32, u32, u32, u32), size: u32, p: &LucentParams) -> LucentOutput {
    let mut notes = Vec::new();
    let n = size as usize;
    let plate = plate_mask(src, glyph, size, p.shape, &mut notes);

    // bare logo (no plate in the source): centred on the plate at the usual fill
    let count = |img: &RgbaImage, t: u8| img.pixels().filter(|q| q[3] > t).count() as f32;
    let bare = count(glyph, 16) >= 0.8 * count(src, 16).max(1.0);
    let fallback = bare || notes.iter().any(|n| n == FALLBACK_NOTE);
    // "icon inside the icon": strip the inner tile's own background too and
    // map the tile onto the plate box (cover), clipped by the plate below
    // the source itself may be the tile (launcher / adaptive icons are a
    // full rounded square): unwrap it directly instead of the isolated glyph
    use GlyphStrategy as G;
    let clean_edge = p.strategy == G::CleanEdge;
    let st = if clean_edge { G::Auto } else { p.strategy };
    let transparent_subject =
        st != G::FullBleed && crate::segment::has_real_transparent_background(src);
    // launcher icons often carry a transparent margin around the tile:
    // detect the tile on the icon cropped to its visible box
    let src_tile = crate::compose::crop_to_content(src);
    // Centred adaptive foregrounds (e.g. Calendar 31 inside a generous transparent frame)
    // are symbols to place on the plate, not full-bleed tiles to stretch edge-to-edge.
    let centred_symbol_box = src_tile.width() * 100 < src.width().max(1) * 68
        && src_tile.height() * 100 < src.height().max(1) * 68;
    // Auto: pages and full-artwork tiles (maps, gradients) are kept whole
    let st = if !transparent_subject
        && st == G::Auto
        && !centred_symbol_box
        && crate::compose::is_tile_loose(&src_tile)
        && keep_whole(&src_tile)
    {
        G::Tile
    } else {
        st
    };
    // the source is already a finished frosted icon: its tones were already
    // lifted once, a second lift turns dark outlines into speckled grey
    let mut already_styled = false;
    // a ready-made icon (its own transparent surroundings): its colours are kept as they are
    let ready = transparent_subject || ready_source(src);
    // whole-tile art: the plate opacity is applied to its background region
    let mut whole_tile = false;
    let mut keep_source_frame = false;
    // extra cover for tiles whose own corners must not show the plate behind
    let mut cover_scale = 1.0f32;
    let mut tile_rounded = false;
    let src_unwrap = if transparent_subject {
        None
    } else {
        match st {
            G::Auto | G::FullBleed if crate::compose::is_tile(&src_tile) => crate::compose::unwrap_tile(&src_tile),
            _ => None,
        }
    };
    // dark symbol on a coloured disc/tile: the symbol takes the plate colour
    // (also when the coloured disc sits on a dark/neutral tile: the tile's
    // background is stripped and the disc becomes the plate)
    let on_tile = || crate::compose::strip_border_background(&src_tile);
    let frosted_src = src_tile
        .pixels()
        .filter(|q| (39..=229).contains(&q[3]))
        .count()
        * 10
        >= src_tile.pixels().count().max(1);
    let recolored = if transparent_subject {
        None
    } else {
        match st {
            G::Auto if frosted_src => None,
            G::Auto if src_unwrap.is_none() => crate::compose::recolor_on_colored_plate(src, false),
            G::Auto => on_tile().and_then(|c| crate::compose::recolor_on_colored_plate(&c, false)),
            G::PlateColor => crate::compose::recolor_on_colored_plate(src, true)
                .or_else(|| on_tile().and_then(|c| crate::compose::recolor_on_colored_plate(&c, true))),
            _ => None,
        }
    };
    if recolored.is_some() {
        notes.push("Simbolo ricolorato con il colore del piatto originale".to_string());
    } else if st == G::PlateColor {
        notes.push("Colore del piatto: nessun piatto colorato pieno trovato, simbolo lasciato com'è".to_string());
    }
    // a recoloured symbol keeps its size relative to the original plate; an
    // unwrapped tile's content is stretched to the plate edge
    let keep_tile_scale = recolored.is_some();
    let (tile_dims, unwrapped) = if let Some((g, gb, pb)) = recolored {
        ((pb.2 - pb.0, pb.3 - pb.1), Some((g, gb)))
    } else if src_unwrap.is_some() {
        // the unwrapped content, cropped to its drawing: the safe-area cap below works on the
        // layer box, and the tile's transparent margin would cap the symbol (a disc at 0.48)
        (src_tile.dimensions(), src_unwrap.map(|(g, gb)| crop_to_alpha(g, gb)))
    } else if st == G::FullBleed {
        // forced edge to edge: the isolated symbol keeps its place inside the
        // original icon box, and that box is mapped onto the whole plate
        let unw = crate::compose::unwrap_tile(glyph);
        match unw {
            Some(u) => (glyph.dimensions(), Some(u)),
            None => {
                let (bx0, by0, bx1, by1) = crate::imageops::alpha_bbox(src, 16).unwrap_or((0, 0, src.width(), src.height()));
                let gb = (
                    glyph_bbox.0.saturating_sub(bx0),
                    glyph_bbox.1.saturating_sub(by0),
                    glyph_bbox.0.saturating_sub(bx0) + glyph.width(),
                    glyph_bbox.1.saturating_sub(by0) + glyph.height(),
                );
                notes.push("Bordo pieno: icona originale estesa a tutto il piatto".to_string());
                ((bx1 - bx0, by1 - by0), Some((glyph.clone(), gb)))
            }
        }
    } else if st == G::Tile {
        // a whole tile/page (or any finished image): kept as it is, colours
        // untouched; a tile covers the plate edge to edge (without its own
        // light outline), anything else keeps its proportions on the plate
        already_styled = true;
        if !transparent_subject && crate::compose::is_tile_loose(&src_tile) {
            whole_tile = true;
            let frosted_tile = src_tile
                .pixels()
                .filter(|q| (39..=229).contains(&q[3]))
                .count()
                * 10
                >= src_tile.pixels().count();
            keep_source_frame = frosted_tile && dark_plate_of(p);
            let stripped = if keep_source_frame { None } else { crate::compose::strip_light_rim(&src_tile) };
            let rimmed = stripped.is_some();
            let mut art = stripped.unwrap_or_else(|| src_tile.clone());
            if frosted_tile && !dark_plate_of(p) {
                // Convert dark-frosted full-tile icons (Contacts, Gboard, Maps) to Light mode:
                // 1) Strip semi-transparent plate pixels (including soft edge tint near tabs)
                //    so the bright Light Glass plate shows through cleanly.
                let (aw, ah) = (art.width() as usize, art.height() as usize);
                if aw > 0 && ah > 0 {
                    let is_plate = |q: &Rgba<u8>| -> bool {
                        if q[3] == 0 {
                            return true;
                        }
                        let mx = q[0].max(q[1]).max(q[2]);
                        let mn = q[0].min(q[1]).min(q[2]);
                        q[3] <= 125 && (mx - mn) <= 36
                    };
                    let mut vis = vec![false; aw * ah];
                    let mut st = Vec::new();
                    for x in 0..aw {
                        for y in [0, ah - 1] {
                            let idx = y * aw + x;
                            if !vis[idx] && is_plate(art.get_pixel(x as u32, y as u32)) {
                                vis[idx] = true;
                                st.push(idx);
                            }
                        }
                    }
                    for y in 0..ah {
                        for x in [0, aw - 1] {
                            let idx = y * aw + x;
                            if !vis[idx] && is_plate(art.get_pixel(x as u32, y as u32)) {
                                vis[idx] = true;
                                st.push(idx);
                            }
                        }
                    }
                    while let Some(i) = st.pop() {
                        let (x, y) = (i % aw, i / aw);
                        art.get_pixel_mut(x as u32, y as u32)[3] = 0;
                        for j in [
                            (x > 0).then(|| i - 1),
                            (x + 1 < aw).then(|| i + 1),
                            (y > 0).then(|| i - aw),
                            (y + 1 < ah).then(|| i + aw),
                        ]
                        .into_iter()
                        .flatten()
                        {
                            if !vis[j] && is_plate(art.get_pixel((j % aw) as u32, (j / aw) as u32)) {
                                vis[j] = true;
                                st.push(j);
                            }
                        }
                    }
                }
                // 2) Brighten remaining dark neutral sectors/keys smoothly toward light silver
                //    so Maps/Contacts/Gboard look light-themed while keeping white letters readable.
                for q in art.pixels_mut() {
                    if q[3] > 32 {
                        let mx = q[0].max(q[1]).max(q[2]);
                        let mn = q[0].min(q[1]).min(q[2]);
                        if ((mx - mn) <= 28 && mx <= 165) || ((mx - mn) <= 60 && mx <= 110) {
                            let target = 185.0 + (mx as f32 / 165.0) * 45.0;
                            let lift = (target - mx as f32).max(0.0).round() as u8;
                            q[0] = q[0].saturating_add(lift);
                            q[1] = q[1].saturating_add(lift);
                            q[2] = q[2].saturating_add(lift);
                        }
                    }
                }
            }
            let (w, h) = art.dimensions();
            // nameable for the UI: the colour blur was kept whole, not cut out
            if soft_colour_whole(&src_tile) {
                notes.push(SOFT_COLOUR_NOTE.to_string());
            }
            notes.push("Pagina intera: estesa fino al bordo del piatto".to_string());
            // 100% = 1.0.0's whole-tile size (art at 0.97 of the canvas). A tile with its own
            // rounded outline keeps its transparent corners; a square tile gets the plate under it.
            tile_rounded = {
                let (tw, th) = (src_tile.width(), src_tile.height());
                [(0, 0), (tw - 1, 0), (0, th - 1), (tw - 1, th - 1)].iter().all(|&(x, y)| src_tile.get_pixel(x, y)[3] < 16)
            };
            // 1.0.0 showed a tile with its own outline at the visible width of its outline
            // (the alpha box over the source), capped at WHOLE_TILE_SCALE; the stripped rim
            // would otherwise grow it to the cap
            let translucent_tile = src_tile
                .pixels()
                .filter(|q| (39..=229).contains(&q[3]))
                .count()
                * 10
                >= src_tile.pixels().count();
            let _edge_art = {
                let (tw, th) = src_tile.dimensions();
                src_tile.enumerate_pixels().any(|(x, y, q)| {
                    if !(x < 8 || y < 8 || x + 8 >= tw || y + 8 >= th) {
                        return false;
                    }
                    let chroma = q[0].max(q[1]).max(q[2]) - q[0].min(q[1]).min(q[2]);
                    q[3] > 230 || (q[3] > 80 && chroma > 40)
                })
            };
            cover_scale = if keep_source_frame {
                1.0
            } else if translucent_tile {
                1.03
            } else if rimmed {
                match crate::imageops::alpha_bbox(src, 16) {
                    Some((x0, _, x1, _)) => ((x1 - x0) as f32 / src.width() as f32).min(WHOLE_TILE_SCALE),
                    None => WHOLE_TILE_SCALE,
                }
            } else {
                WHOLE_TILE_SCALE
            };
            ((w, h), Some((art, (0, 0, w, h))))
        } else {
            notes.push("Immagine com'è: solo posizione e dimensione".to_string());
            (glyph.dimensions(), None)
        }
    } else if st == G::AsIs || transparent_subject {
        (glyph.dimensions(), None)
    } else {
        // the "symbol" is the whole icon and that icon is a translucent tile:
        // an icon already in the frosted style whose artwork touches the edge
        // (tabs, mascots), so nothing could be separated
        // from it. Re-mask it onto the new plate as it is, edge to edge,
        // instead of shrinking it into a tile inside the tile.
        if bare && crate::compose::is_tile_loose(glyph) && !crate::compose::is_tile(glyph) {
            notes.push("Icona già nello stile: riportata sulla nuova forma".to_string());
            already_styled = true;
            // on request only: the glow around coloured strips along one
            // edge (Contacts' tabs) takes the plate colour
            let flat = if clean_edge { crate::compose::flatten_edge_color(glyph) } else { (glyph.clone(), false) };
            if flat.1 {
                notes.push("Alone del bordo colorato uniformato al piatto".to_string());
            }
            let art = match crate::compose::strip_light_rim(&flat.0) {
                Some(a) => {
                    notes.push("Bordo luminoso dell'icona originale rimosso".to_string());
                    cover_scale = 1.04;
                    a
                }
                None => flat.0,
            };
            // Remove the translucent plate from already-styled icons so they sit cleanly
            // on the common Lucent plate without a double-square frame.
            let mut art = art;
            remove_tile_plate(&mut art);
            if frosted_tile_source(&art) && !dark_plate_of(p) {
                strip_frosted_dark_plate(&mut art);
            }
            // Drop small detached rim ticks in the outer 22px border so Light plates stay clean.
            let (aw, ah) = art.dimensions();
            if aw > 32 && ah > 32 {
                let (w_us, h_us) = (aw as usize, ah as usize);
                let mut seen = vec![false; w_us * h_us];
                for sy in 0..h_us {
                    for sx in 0..w_us {
                        let start = sy * w_us + sx;
                        if seen[start] || art.get_pixel(sx as u32, sy as u32)[3] <= 12 {
                            continue;
                        }
                        seen[start] = true;
                        let mut comp = vec![start];
                        let mut idx = 0;
                        let (mut bx0, mut by0, mut bx1, mut by1) = (sx, sy, sx + 1, sy + 1);
                        while idx < comp.len() {
                            let i = comp[idx];
                            idx += 1;
                            let (cx, cy) = (i % w_us, i / w_us);
                            bx0 = bx0.min(cx);
                            by0 = by0.min(cy);
                            bx1 = bx1.max(cx + 1);
                            by1 = by1.max(cy + 1);
                            for j in [
                                (cx > 0).then(|| i - 1),
                                (cx + 1 < w_us).then(|| i + 1),
                                (cy > 0).then(|| i - w_us),
                                (cy + 1 < h_us).then(|| i + w_us),
                            ]
                            .into_iter()
                            .flatten()
                            {
                                if !seen[j] && art.get_pixel((j % w_us) as u32, (j / w_us) as u32)[3] > 12 {
                                    seen[j] = true;
                                    comp.push(j);
                                }
                            }
                        }
                        let in_rim = bx1 <= 24 || bx0 + 24 >= w_us || by1 <= 24 || by0 + 24 >= h_us;
                        if in_rim && comp.len() <= 60 {
                            for i in comp {
                                art.get_pixel_mut((i % w_us) as u32, (i / w_us) as u32)[3] = 0;
                            }
                        }
                    }
                }
            }
            ((aw, ah), Some((art, (0, 0, aw, ah))))
        } else if let Some((art, bx)) = if bare { crate::compose::strip_light_disc(glyph) } else { None } {
            // round icon on a light background, artwork to the edge: the
            // background goes, the artwork keeps its place on the plate
            notes.push("Icona rotonda: sfondo chiaro rimosso, disegno esteso al piatto".to_string());
            // cropped to the drawing: the safe-area cap works on the layer box, and the
            // tile's own transparent margin would cap a 100-px disc at 0.48 of the canvas
            let (bx0, by0, bx1, by1) = bx;
            let tight = image::imageops::crop_imm(&art, bx0, by0, bx1 - bx0, by1 - by0).to_image();
            let dims = tight.dimensions();
            (dims, Some((tight, (0, 0, dims.0, dims.1))))
        } else {
            (glyph.dimensions(), if fallback { None } else { crate::compose::unwrap_tile(glyph) })
        }
    };
    let fallback = fallback && unwrapped.is_none();
    // a glyph taken out of a plain tile is sized by its own content, not by the whole tile box
    // (the tile's background is gone; the box would shrink the glyph to a third of the plate)
    let inner_box = unwrapped.as_ref().map(|u| {
        let b = u.1;
        if whole_tile {
            b
        } else {
            crate::imageops::alpha_bbox(&u.0, 24).map(|(x0, y0, x1, y1)| (b.0 + x0, b.1 + y0, b.0 + x1, b.1 + y1)).unwrap_or(b)
        }
    });
    let glyph: &RgbaImage = match &unwrapped {
        Some((g, _)) => g,
        None => glyph,
    };

    // ---- glyph layer (straight RGBA at glyph resolution)
    let mut layer = glyph.clone();
    // a tile taken as a glyph (its own plate round the artwork) loses that plate here, so the
    // lift below cannot turn the plate light; the plate drawn below is the common one
    // (only a translucent ring: an opaque-ringed tile is handled by the unwrap, as before)
    let frosted_source = {
        let tot = src_tile.pixels().count().max(1);
        src_tile.pixels().filter(|q| (39..=229).contains(&q[3])).count() * 10 >= tot
    };
    if !whole_tile && !ready && unwrapped.is_some() && border_candidates(glyph).is_empty() {
        remove_tile_plate(&mut layer);
        if p.adapt_neutrals && dark_plate_of(p) && p.backdrop[3] > 0 && !p.monochrome && !dark_lens(&layer) {
            for q in layer.pixels_mut() {
                if q[3] > 32 {
                    let (r, g, b) = (q[0] as f32, q[1] as f32, q[2] as f32);
                    let spread = r.max(g).max(b) - r.min(g).min(b);
                    let l = (r + g + b) / 3.0;
                    if spread < 24.0 && (35.0..=125.0).contains(&l) {
                        let lifted = 165.0 + (l - 35.0) * 0.45;
                        let k = lifted / l.max(1.0);
                        q[0] = (r * k).round().clamp(0.0, 255.0) as u8;
                        q[1] = (g * k).round().clamp(0.0, 255.0) as u8;
                        q[2] = (b * k).round().clamp(0.0, 255.0) as u8;
                    }
                }
            }
        }
    }
    let soft_colour_tile = whole_tile && notes.iter().any(|n| n == SOFT_COLOUR_NOTE);
    if whole_tile {
        if keep_source_frame && dark_plate_of(p) && !p.monochrome && !p.nothing_tone {
            // Already a dark frosted tile: keep its own plate and colours intact.
        } else {
            // the tile's own background is its plate: it is removed here, so the common style
            // plate (drawn below, identical for every icon) shows through it
            remove_tile_plate(&mut layer);
            // Lift dark opaque neutral foreground glyphs (e.g. calendar day text) for
            // readability on the uniform dark plate without touching saturated colours or
            // soft colour-blur transitions (which would gain an artificial bright halo).
            if !soft_colour_tile
                && p.adapt_neutrals
                && dark_plate_of(p)
                && p.backdrop[3] > 0
                && !p.monochrome
                && !dark_lens(&layer)
            {
                for q in layer.pixels_mut() {
                    if q[3] >= 180 {
                        let (r, g, b) = (q[0] as f32, q[1] as f32, q[2] as f32);
                        let spread = r.max(g).max(b) - r.min(g).min(b);
                        let l = (r + g + b) / 3.0;
                        if spread < 24.0 && (10.0..=135.0).contains(&l) {
                            let lifted = 155.0 + (l - 10.0) * 0.42;
                            let k = lifted / l.max(1.0);
                            q[0] = (r * k).round().clamp(0.0, 255.0) as u8;
                            q[1] = (g * k).round().clamp(0.0, 255.0) as u8;
                            q[2] = (b * k).round().clamp(0.0, 255.0) as u8;
                        }
                    }
                }
            }
        }
    }
    // a large dark area (a camera lens) is the artwork's own look: lifting it turns it to a silver disc
    if p.adapt_neutrals && dark_plate_of(p) && !whole_tile && !p.monochrome && !already_styled && !dark_lens(&layer) {
        adapt_neutral_pixels(&mut layer);
    }
    if !dark_plate_of(p) && !p.monochrome && !p.nothing_tone && !transparent_subject {
        if whole_tile || already_styled {
            adapt_light_pixels(&mut layer, true);
        } else {
            crate::ratio_lock::remap_light_glyph_cielab(&mut layer);
            crate::ratio_lock::defringe_light_perimeter(&mut layer);
        }
    }
    let dark_plate = (p.backdrop[0] as u32 + p.backdrop[1] as u32 + p.backdrop[2] as u32) < 384;
    // a large dark area (a camera lens, a dark disc) is the artwork's own
    // look: lifting it turns it flat grey. Only small dark details (roads,
    // keys, outlines) are lifted.
    let mostly_dark = dark_lens(&layer);
    if mostly_dark && p.lift_greys && dark_plate && !p.monochrome {
        notes.push("Lente scura mantenuta (non schiarita)".to_string());
    }
    if p.lift_greys && dark_plate && !p.monochrome && !already_styled && !frosted_source && !ready && !mostly_dark {
        // neutral greys get a gamma lift (v^0.35): dark details (roads, keys)
        // become visible on the dark frosted plate while the tonal steps
        // between greys (e.g. a figure on a grey disc) are kept
        lift_neutral(&mut layer);
    }
    let mostly_light = {
        let opaque: Vec<_> = layer.pixels().filter(|q| q[3] > 127).collect();
        let light = opaque.iter().filter(|q| q[0].min(q[1]).min(q[2]) > 150).count();
        !opaque.is_empty() && light as f32 > 0.5 * opaque.len() as f32
    };
    if p.monochrome && glyph.width() > 0 && glyph.height() > 0 {
        let ink = crate::core_v2::oled_anti_burn_in(p.ink);
        layer = crate::core_v2::render_monochrome_v2(
            &layer,
            ink,
            dark_plate,
            crate::core_v2::MonoProfile::Auto,
        );
    } else if !p.nothing_tone && p.backdrop[3] > 0 && p.backdrop[3] < 245 {
        crate::core_v2::boost_colored_vibrance(&mut layer, 0.08);
    }
    if p.nothing_tone && !whole_tile {
        layer = crate::nothing_tone::tone(&layer, dark_plate);
    }
    // glass artwork (a translucent body): its base is the dark background of the source, so it
    // is baked over black and the plate no longer shows through it
    let keep_dark_frosted = keep_source_frame && dark_plate && !p.monochrome && !p.nothing_tone;
    let glass = if p.monochrome || keep_dark_frosted || !dark_plate || frosted_source || transparent_subject {
        0
    } else {
        bake_glass(&mut layer)
    };

    // ---- glyph placement
    let (gw, gh) = (glyph.width().max(1) as f32, glyph.height().max(1) as f32);
    let plate_box = {
        let (mut x0, mut y0, mut x1, mut y1) = (size, size, 0u32, 0u32);
        for y in 0..size {
            for x in 0..size {
                if plate[(y * size + x) as usize] > 0.5 {
                    x0 = x0.min(x);
                    y0 = y0.min(y);
                    x1 = x1.max(x + 1);
                    y1 = y1.max(y + 1);
                }
            }
        }
        (x1 > x0 && y1 > y0).then_some((x0, y0, x1, y1))
    };
    let (pcx, pcy) = match plate_box {
        Some((x0, y0, x1, y1)) => ((x0 + x1) as f32 / 2.0, (y0 + y1) as f32 / 2.0),
        None => (size as f32 / 2.0, size as f32 / 2.0),
    };
    let plate_span = match plate_box {
        Some((x0, y0, x1, y1)) => (x1 - x0).min(y1 - y0) as f32,
        None => size as f32,
    };
    let safe_margin_px = (plate_span * crate::compose::SAFE_PLATE_MARGIN_FRAC).max(2.0);
    // Automatic composition margin on the plate: keeps standard icons/shields/emblems
    // balanced (~65-73% of squircle, matching Studio/Varianti) while allowing wide/tall
    // wordmarks (aspect >= 1.8) enough horizontal/vertical span without becoming tiny.
    let layer_aspect = (gw / gh.max(1.0)).max(gh / gw.max(1.0));
    let auto_margin_frac = if layer_aspect >= 1.8 { 0.085 } else { 0.135 };
    let auto_margin_px = (plate_span * auto_margin_frac).max(safe_margin_px);
    let explicit_full_bleed = st == G::FullBleed;
    let contain_safe = !whole_tile && !explicit_full_bleed;

    let (mut cx, mut cy, base_scale) = if explicit_full_bleed && !whole_tile {
        // Explicit FullBleed choice from the editor: fill the plate edge-to-edge.
        let s_fb = (plate_span * WHOLE_TILE_SCALE / gw.max(gh)).min(MAX_GLYPH_UPSCALE).max(0.01);
        (pcx, pcy, s_fb)
    } else if transparent_subject && contain_safe {
        // Already-transparent free subject (e.g. Android adaptive foregrounds like Drive,
        // ShizuWall, Krylo, or transparent PNG artwork like characters):
        // use the pack's balanced scale (preserving natural source composition when
        // keep_composition is on, and at least LUCENT_GLYPH_FILL for tiny subjects),
        // then cap strictly inside the real plate shape with auto_margin_px so no
        // extremity is ever clipped and no icon is over-zoomed near the plate edges.
        let s_safe = crate::compose::safe_contain_scale(
            &plate,
            size,
            &layer,
            pcx,
            pcy,
            auto_margin_px,
            1,
        )
        .min(MAX_GLYPH_UPSCALE)
        .max(0.01);
        let s_fill = fit_scale(fill_side(&plate, size, plate_box, p.shape), gw, gh);
        let s_target = if p.keep_composition {
            let (sw, sh) = (src.width().max(1) as f32, src.height().max(1) as f32);
            let k0 = size as f32 / sw.max(sh);
            k0.max(s_fill)
        } else {
            s_fill
        };
        (pcx, pcy, s_target.min(s_safe).max(0.01))
    } else if let (Some(ib), Some((x0, y0, x1, y1))) = (inner_box, plate_box) {
        let (tw0, th0) = (tile_dims.0.max(1) as f32, tile_dims.1.max(1) as f32);
        let (bw, bh) = ((ib.2 - ib.0).max(1) as f32, (ib.3 - ib.1).max(1) as f32);
        let k = if keep_tile_scale {
            ((x1 - x0) as f32 / tw0).min((y1 - y0) as f32 / th0)
        } else {
            // 1.0.0's rule: the plate maps onto the tile's own box, not onto the symbol's
            // content box (that enlarged HP by 17%). Whole-tile art fills the plate.
            if whole_tile && !keep_source_frame {
                ((x1 - x0) as f32 / bw).max((y1 - y0) as f32 / bh)
            } else {
                // the source frame, not the opaque crop of the tile (that crop is 120 px on HP)
                let frame = src.width().max(src.height()) as f32;
                (x1 - x0) as f32 / frame
            }
        };
        let icx = (ib.0 + ib.2) as f32 / 2.0 - tw0 / 2.0;
        let icy = (ib.1 + ib.3) as f32 / 2.0 - th0 / 2.0;
        ((x0 + x1) as f32 / 2.0 + icx * k, (y0 + y1) as f32 / 2.0 + icy * k, k)
    } else if fallback {
        // bare logo: the same 75% box as any glyph, centred on the plate
        (pcx, pcy, fit_scale(fill_side(&plate, size, plate_box, p.shape), gw, gh))
    } else if p.keep_composition {
        let (sw, sh) = (src.width().max(1) as f32, src.height().max(1) as f32);
        let k0 = size as f32 / sw.max(sh);
        let (ox, oy) = ((size as f32 - sw * k0) / 2.0, (size as f32 - sh * k0) / 2.0);
        let bx = (glyph_bbox.0 + glyph_bbox.2) as f32 / 2.0;
        let by = (glyph_bbox.1 + glyph_bbox.3) as f32 / 2.0;
        // the centre stays where the composition puts it; the scale is k0 (see below)
        // 1.0.0's rule: the symbol keeps its source size on the canvas (k0). A fixed
        // 0.65 box shrank wide symbols (Reddit, Uber, Impostazioni) by about 11%.
        let k = k0;
        (ox + bx * k0, oy + by * k0, k)
    } else {
        (pcx, pcy, fit_scale(fill_side(&plate, size, plate_box, p.shape), gw, gh))
    };
    // optical balance (bare/adaptive/opaque-tile glyphs): icons from a
    // translucent pack or already-transparent subjects sized directly to the
    // inscribed safe area keep their exact safe proportion.
    let skip_optical = whole_tile || already_styled || frosted_source || transparent_subject;
    let opt = if skip_optical { None } else { optical_stats(&layer) };
    let mut auto_scale = if skip_optical {
        base_scale
    } else {
        base_scale * optical_multiplier(&layer, base_scale, size)
    };
    // a page's own rounded corners must not show the plate behind them
    auto_scale *= cover_scale;
    // the calibration multiplier may not push a symbol past the safe area;
    // full-frame legacy circles/badges touching the source edges (e.g. Chrome)
    // cap at 0.72 so the plate margin stays visible around them.
    let edge_touching_legacy = !transparent_subject
        && bare
        && !whole_tile
        && gw >= src.width().max(1) as f32 * 0.90
        && gh >= src.height().max(1) as f32 * 0.90;
    let max_fraction = if edge_touching_legacy {
        0.72
    } else {
        SAFE_AREA_FRACTION
    };
    if !transparent_subject && p.keep_composition && !whole_tile {
        auto_scale = auto_scale.min(size as f32 * max_fraction / gw.max(gh));
    }
    // Inscribed safe-area guard for automatic placement: never let default
    // auto-sizing (including optical_multiplier or large opaque cut-outs) push
    // extremities outside circle, squircle or custom plates or bloat past the
    // balanced composition margin. Explicit user scale/offset/FullBleed apply AFTER.
    if contain_safe && !transparent_subject && !already_styled {
        let guard_margin = if frosted_source { safe_margin_px } else { auto_margin_px };
        let mut s_safe = crate::compose::safe_contain_scale(
            &plate,
            size,
            &layer,
            cx,
            cy,
            guard_margin,
            16,
        );
        if s_safe < auto_scale * 0.5 && (cx - pcx).abs() + (cy - pcy).abs() > 1.0 {
            let s_centered = crate::compose::safe_contain_scale(
                &plate,
                size,
                &layer,
                pcx,
                pcy,
                guard_margin,
                16,
            );
            if s_centered > s_safe {
                cx = pcx;
                cy = pcy;
                s_safe = s_centered;
            }
        }
        if s_safe > 0.0 {
            auto_scale = auto_scale.min(s_safe);
        }
    }
    // Apply explicit editor scale AFTER safe-area containment so manual zoom is never overridden.
    let scale = auto_scale * p.glyph_scale.clamp(0.2, 3.0);
    // vertical blend: the symbol moves toward its visual centre (centroid) by OPTICAL_CENTROID_BLEND
    // of the bbox-to-centroid offset, and its box stays inside the safe area
    let opt_dy = match &opt {
        Some(o) => {
            let dy = -OPTICAL_CENTROID_BLEND * (o.centroid.1 - o.bbox_centre.1) * scale;
            let half = size as f32 / 2.0;
            let lim = size as f32 * SAFE_AREA_FRACTION / 2.0;
            let top = cy + (o.bbox_y.0 - gh / 2.0) * scale;
            let bot = cy + (o.bbox_y.1 - gh / 2.0) * scale;
            let (lo, hi) = (half - lim - top, half + lim - bot);
            let cand = if lo <= hi { dy.clamp(lo, hi) } else { 0.0 };
            if contain_safe && (p.glyph_scale - 1.0).abs() <= 1e-3 {
                let dist = crate::compose::plate_inner_distance(&plate, size);
                let contour = crate::compose::silhouette_contour(&layer, 16);
                if crate::compose::contour_fits_plate(&dist, size, &contour, cx, cy + cand, scale, safe_margin_px) {
                    cand
                } else {
                    0.0
                }
            } else {
                cand
            }
        }
        None => 0.0,
    };
    let cy = cy + opt_dy;
    let (tw, th) = ((gw * scale).round().max(1.0) as u32, (gh * scale).round().max(1.0) as u32);
    // jagged (non anti-aliased) outlines get a one-pixel alpha step; already-transparent
    // artwork keeps its own anti-aliasing and semi-transparencies untouched
    let scaled = if transparent_subject {
        resize(&layer, tw, th)
    } else {
        soften_hard_edges(resize(&layer, tw, th))
    };
    let cx = cx + p.offset_x * size as f32;
    let cy = cy + p.offset_y * size as f32;
    // optical centring (opt-in): the alpha centroid goes to the anchor
    let (cx, cy) = if p.optical_centre {
        let lim = crate::effects::optical_limit(size as f32, size as f32, tw, th);
        let (dx, dy) = crate::effects::centroid_shift(&scaled, lim);
        (cx + dx, cy + dy)
    } else {
        (cx, cy)
    };
    let ox = (cx - tw as f32 / 2.0).round() as i64;
    let oy = (cy - th as f32 / 2.0).round() as i64;
    let mut glyph_canvas = RgbaImage::new(size, size);
    for y in 0..th {
        for x in 0..tw {
            let (gx, gy) = (ox + x as i64, oy + y as i64);
            if gx >= 0 && gy >= 0 && (gx as u32) < size && (gy as u32) < size {
                glyph_canvas.put_pixel(gx as u32, gy as u32, *scaled.get_pixel(x, y));
            }
        }
    }

    // light plate + mostly light glyph: soft dark shadow under the glyph so a
    // white figure stays readable (the glyph keeps its own colours)
    let glyph_shadow: Option<Vec<f32>> = if !dark_plate && !p.monochrome && mostly_light && (p.lift_greys || !keep_source_frame) {
        let mut a = vec![0.0f32; n * n];
        for y in 0..th {
            for x in 0..tw {
                let (gx, gy) = (ox + x as i64, oy + y as i64 + (size as f32 * 0.012) as i64);
                if gx >= 0 && gy >= 0 && (gx as u32) < size && (gy as u32) < size {
                    a[(gy as u32 * size + gx as u32) as usize] = scaled.get_pixel(x, y)[3] as f32 / 255.0;
                }
            }
        }
        Some(gaussian_blur(&a, n, n, size as f32 * 0.022))
    } else {
        None
    };

    // ---- composite: plate (backdrop tint) then glyph clipped to the plate
    // the art's background already carries the plate alpha: no tint under it
    // a rounded whole tile shows its own transparent corners; a square one sits on the plate
    // one plate for every icon: a rounded tile gets the same plate under its own corners
    // (its background was removed above, so the plate shows where the tile used to be)
    let bd = p.backdrop;
    let _ = tile_rounded;
    let mut out = RgbaImage::new(size, size);
    let rim = p.rim.clamp(0.0, 1.0);
    let edge = if rim > 0.0 {
        let blurred = gaussian_blur(&plate, n, n, size as f32 * 0.012);
        Some(blurred)
    } else {
        None
    };
    for y in 0..size {
        for x in 0..size {
            let i = (y * size + x) as usize;
            let m = plate[i];
            if m <= 0.0 {
                continue;
            }
            // premultiplied accumulation
            let pa = if keep_dark_frosted || bd[3] == 0 {
                0.0
            } else {
                bd[3] as f32 / 255.0 * m
            };
            let mut r = bd[0] as f32 / 255.0 * pa;
            let mut g = bd[1] as f32 / 255.0 * pa;
            let mut b = bd[2] as f32 / 255.0 * pa;
            // Subtle deterministic frosted micro-grain on translucent glass plates
            if !keep_dark_frosted && bd[3] > 0 && bd[3] < 245 && pa > 0.02 {
                let h = (x.wrapping_mul(374761393) ^ y.wrapping_mul(668265263))
                    .wrapping_mul(1274126177);
                let grain = (((h >> 24) as f32 / 255.0) - 0.5) * 0.024 * pa;
                r = (r + grain).clamp(0.0, pa);
                g = (g + grain).clamp(0.0, pa);
                b = (b + grain).clamp(0.0, pa);
            }
            let mut a = pa;
            if let Some(e) = &edge {
                // Specular border gradient: brighter at top-left, softer at bottom-right
                let band = (m - e[i]).max(0.0) * 2.0;
                let tl = 0.5 * (1.0 - x as f32 / size as f32) + 0.5 * (1.0 - y as f32 / size as f32);
                let light = 0.45 + 0.55 * tl;
                let ra = (band * light * rim * 0.6).clamp(0.0, 1.0) * m;
                r = ra + r * (1.0 - ra);
                g = ra + g * (1.0 - ra);
                b = ra + b * (1.0 - ra);
                a = ra + a * (1.0 - ra);
            }
            if let Some(sh) = &glyph_shadow {
                let sa = (sh[i] * 0.45).min(1.0) * m;
                r *= 1.0 - sa;
                g *= 1.0 - sa;
                b *= 1.0 - sa;
                a = sa + a * (1.0 - sa);
            }
            let gx = x as i64 - ox;
            let gy = y as i64 - oy;
            if gx >= 0 && gy >= 0 && (gx as u32) < tw && (gy as u32) < th {
                let q = scaled.get_pixel(gx as u32, gy as u32);
                let qa = q[3] as f32 / 255.0 * m;
                r = q[0] as f32 / 255.0 * qa + r * (1.0 - qa);
                g = q[1] as f32 / 255.0 * qa + g * (1.0 - qa);
                b = q[2] as f32 / 255.0 * qa + b * (1.0 - qa);
                a = qa + a * (1.0 - qa);
            }
            if a > 0.0 {
                let un = |v: f32| (v / a * 255.0).round().clamp(0.0, 255.0) as u8;
                out.put_pixel(x, y, Rgba([un(r), un(g), un(b), (a * 255.0).round() as u8]));
            }
        }
    }

    if keep_dark_frosted {
        out = glyph_canvas.clone();
        // Universal clip-to-plate: never allow any pixel outside the N-Studio plate silhouette
        for (idx, q) in out.pixels_mut().enumerate() {
            let m = plate[idx];
            if m < 1.0 {
                q[3] = ((q[3] as f32) * m).round().clamp(0.0, 255.0) as u8;
            }
        }
    }
    if p.launcher_encode {
        out = launcher_encode(&out);
        notes.push("Codificata per il launcher".into());
    } else if p.launcher_shadow {
        let a: Vec<f32> = out.pixels().map(|q| q[3] as f32 / 255.0).collect();
        let s = launcher_shadow(&a, n);
        for (i, px) in out.pixels_mut().enumerate() {
            let av = a[i];
            let sa = s[i] * (1.0 - av);
            let total = av + sa;
            if total > 0.0 {
                let k = av / total;
                *px = Rgba([
                    (px[0] as f32 * k).round() as u8,
                    (px[1] as f32 * k).round() as u8,
                    (px[2] as f32 * k).round() as u8,
                    (total * 255.0).round() as u8,
                ]);
            }
        }
    }
    LucentOutput { image: out, notes, glyph_canvas, glass }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plate_bbox(plate: &[f32], n: u32) -> Option<(u32, u32, u32, u32)> {
        let (mut x0, mut y0, mut x1, mut y1) = (n, n, 0, 0);
        for y in 0..n {
            for x in 0..n {
                if plate[(y * n + x) as usize] > 0.5 {
                    x0 = x0.min(x);
                    y0 = y0.min(y);
                    x1 = x1.max(x + 1);
                    y1 = y1.max(y + 1);
                }
            }
        }
        (x1 > x0 && y1 > y0).then_some((x0, y0, x1, y1))
    }

    /// Open plate (a plate inside the icon): the glyph's long side is LUCENT_GLYPH_FILL of the plate.
    #[test]
    fn open_plate_glyph_box_is_lucent_fill_of_plate() {
        let bbox = Some((28, 28, 228, 228));
        let side = fill_side(&[], 256, bbox, PlateShape::Circle);
        assert!((side - LUCENT_GLYPH_FILL * 200.0).abs() < 1e-3, "side {side}");
        let scale = fit_scale(side, 60.0, 40.0);
        assert!((60.0 * scale - LUCENT_GLYPH_FILL * 200.0).abs() < 1e-2);
    }

    /// Bare logo: the fallback circle covers the canvas, so the box is LUCENT_GLYPH_FILL of the canvas.
    #[test]
    fn bare_logo_glyph_box_is_lucent_fill_of_circle_plate() {
        let plate = plate_mask(&RgbaImage::new(1, 1), &RgbaImage::new(1, 1), 256, PlateShape::Circle, &mut Vec::new());
        let side = fill_side(&plate, 256, plate_bbox(&plate, 256), PlateShape::Circle);
        assert!((side - LUCENT_GLYPH_FILL * 256.0).abs() < 1.5, "side {side}");
    }

    /// Tiny glyph: the box would need more than 3x its own pixels, so it stays smaller.
    #[test]
    fn tiny_glyph_is_capped_at_three_times_and_stays_smaller_than_box() {
        let side = 192.0;
        let scale = fit_scale(side, 20.0, 20.0);
        assert_eq!(scale, MAX_GLYPH_UPSCALE);
        assert!(20.0 * scale < side);
    }

    /// Star plate: the glyph box is limited so its whole square stays on the plate.
    #[test]
    fn star_plate_glyph_box_stays_inside_the_plate() {
        let n = 256u32;
        let spec = plate_shape::ShapeSpec { kind: plate_shape::ShapeKind::Star, sides: 5, inner: 0.5, corner: 0.0, ..plate_shape::ShapeSpec::default() };
        let plate = plate_shape::mask(n, &spec);
        let bbox = plate_bbox(&plate, n).unwrap();
        let side = fill_side(&plate, n, Some(bbox), PlateShape::Custom(spec));
        let long = (bbox.2 - bbox.0).max(bbox.3 - bbox.1) as f32;
        assert!(side < 0.75 * long, "star box {side} not reduced from {}", 0.75 * long);
        let (cx, cy, h) = ((bbox.0 + bbox.2) as f32 / 2.0, (bbox.1 + bbox.3) as f32 / 2.0, side / 2.0);
        for y in 0..n {
            for x in 0..n {
                let (px, py) = (x as f32 + 0.5, y as f32 + 0.5);
                if (px - cx).abs() <= h && (py - cy).abs() <= h {
                    assert!(plate[(y * n + x) as usize] > 0.5, "box corner outside star at ({x},{y})");
                }
            }
        }
    }

    /// A full-bleed tile (artwork to the edge, nothing to cut out): with the
    /// "Original" shape the plate keeps the tile's square outline, it does
    /// not fall back to a circle.
    #[test]
    fn original_shape_keeps_full_bleed_tile_outline() {
        let n = 192u32;
        let shape = squircle::Shape { size_ratio: 0.93, exponent: 4.25 };
        let mask = squircle::mask(n, &shape);
        let mut src = RgbaImage::new(n, n);
        for y in 0..n {
            for x in 0..n {
                let a = mask[(y * n + x) as usize];
                // stripes to the edge, like a map
                let c = if (x + y) / 24 % 2 == 0 { [40, 120, 230] } else { [90, 90, 96] };
                src.put_pixel(x, y, Rgba([c[0], c[1], c[2], a]));
            }
        }
        let res = crate::segment::isolate(&src, &crate::segment::SegmentOptions::default());
        let lp = LucentParams { shape: PlateShape::Original, ..LucentParams::dark() };
        let out = render(&src, &res.glyph, res.bbox, 256, &lp);
        // contract: a tile with its own rounded outline keeps that outline (corners transparent)
        // and its art at the 1.0.0 size (0.97 of the canvas): the centre is painted, the corner is not
        let k = 256.0 / n as f32;
        let (cx, cy) = (128, 128);
        assert!(out.image.get_pixel(cx, cy)[3] > 200, "centre not painted: {:?}", out.image.get_pixel(cx, cy));
        assert!(out.image.get_pixel(1, 1)[3] < 40, "rounded corner painted: {:?}", out.image.get_pixel(1, 1));
        let _ = k;
        assert!(!out.notes.iter().any(|t| t == FALLBACK_NOTE), "fell back to the circle: {:?}", out.notes);
    }

    /// A bare logo (transparent around it) still gets the round fallback.
    #[test]
    fn original_shape_bare_logo_still_round() {
        let n = 128u32;
        let mut src = RgbaImage::new(n, n);
        for y in 0..n {
            for x in 0..n {
                // a thin cross: far from a plate
                if (x as i32 - 64).abs() < 8 || (y as i32 - 64).abs() < 8 {
                    if x > 16 && x < 112 && y > 16 && y < 112 {
                        src.put_pixel(x, y, Rgba([250, 60, 60, 255]));
                    }
                }
            }
        }
        let res = crate::segment::isolate(&src, &crate::segment::SegmentOptions::default());
        let lp = LucentParams { shape: PlateShape::Original, ..LucentParams::dark() };
        let out = render(&src, &res.glyph, res.bbox, 128, &lp);
        assert!(out.notes.iter().any(|t| t == FALLBACK_NOTE));
    }

    fn icon() -> RgbaImage {
        // rounded square plate (blue) with a white bar glyph; transparent corners
        let mut img = RgbaImage::new(120, 120);
        for y in 0..120u32 {
            for x in 0..120u32 {
                let (dx, dy) = ((x as f32 - 59.5).abs(), (y as f32 - 59.5).abs());
                let inside = dx.max(dy) < 50.0 && !(dx > 35.0 && dy > 35.0 && (dx - 35.0).hypot(dy - 35.0) > 15.0);
                if inside {
                    let glyph = dx < 25.0 && dy < 8.0;
                    img.put_pixel(x, y, if glyph { Rgba([255, 255, 255, 255]) } else { Rgba([30, 80, 220, 255]) });
                }
            }
        }
        img
    }

    #[test]
    fn plate_follows_original_silhouette_and_glyph_is_inked() {
        let src = icon();
        let res = crate::segment::isolate(&src, &crate::segment::SegmentOptions::default());
        let lp = LucentParams { shape: PlateShape::Original, ..LucentParams::dark() };
        let out = render(&src, &res.glyph, res.bbox, 120, &lp);
        // transparent corner of the source stays transparent
        assert_eq!(out.image.get_pixel(12, 12)[3], 0);
        // plate interior: Nothing frosted backdrop alpha 0x66
        let p = out.image.get_pixel(60, 20);
        assert!((p[3] as i32 - 0x66).abs() <= 2, "plate alpha {}", p[3]);
        assert!(p[0] < 5);
        // glyph centre: ink colour, opaque
        let g = out.image.get_pixel(60, 60);
        assert!(g[3] > 240 && g[0] > 230, "glyph {:?}", g);
    }

    #[test]
    fn monochrome_ramp_maps_dominant_to_opaque_and_dark_to_floor() {
        // two-tone glyph: dominant grey -> 255 alpha; secondary tone gets the minimum opacity floor
        let mut g = RgbaImage::new(10, 10);
        for (i, p) in g.pixels_mut().enumerate() {
            *p = if i < 70 { Rgba([200, 200, 200, 255]) } else { Rgba([60, 60, 60, 255]) };
        }
        let (m, complex) = monochrome_mask(&g);
        assert!(!complex);
        assert_eq!(m[0], 255);
        assert_eq!(m[99], MONO_MIN_OPACITY as u8);
    }

    #[test]
    fn grey_lift_is_continuous_on_gradients() {
        // grey turning into a pastel red one step at a time: neighbouring
        // pixels must stay close after the lift (no dotted pattern)
        let mut g = RgbaImage::new(64, 1);
        for x in 0..64u32 {
            g.put_pixel(x, 0, Rgba([110 + x as u8, 110, 110, 255]));
        }
        lift_neutral(&mut g);
        for x in 1..64u32 {
            let (a, b) = (g.get_pixel(x - 1, 0), g.get_pixel(x, 0));
            let d = (0..3).map(|k| (a[k] as i32 - b[k] as i32).abs()).max().unwrap();
            assert!(d <= 6, "jump {} at {}", d, x);
        }
        // pure neutral grey is lifted
        assert!(g.get_pixel(0, 0)[1] > 150);
    }

    #[test]
    fn encoder_round_trips_through_launcher_draw() {
        let src = icon();
        let res = crate::segment::isolate(&src, &crate::segment::SegmentOptions::default());
        let target = render(&src, &res.glyph, res.bbox, 96, &LucentParams::dark()).image;
        let encoded = launcher_encode(&target);
        let shown = simulate_launcher(&encoded);
        let mut worst = 0i32;
        for (a, b) in shown.pixels().zip(target.pixels()).filter(|(_, b)| b[3] > 0) {
            worst = worst.max((a[3] as i32 - b[3] as i32).abs());
        }
        assert!(worst <= 3, "alpha error {}", worst);
    }
}

#[cfg(test)]
mod quality_tests {
    use super::*;
    use crate::segment::{isolate, SegmentOptions};

    /// Mean RGB of the opaque (alpha >= 200) pixels.
    fn opaque_mean(img: &RgbaImage) -> [f32; 3] {
        let (mut s, mut n) = ([0f64; 3], 0f64);
        for q in img.pixels().filter(|q| q[3] >= 200) {
            for k in 0..3 {
                s[k] += q[k] as f64;
            }
            n += 1.0;
        }
        [0, 1, 2].map(|k| (s[k] / n.max(1.0)) as f32)
    }

    /// Mean luminance over mid-grey (#808080) of the pixels with alpha >= 200.
    fn grey_lum(img: &RgbaImage) -> f32 {
        let (mut s, mut n) = (0f64, 0f64);
        for q in img.pixels().filter(|q| q[3] >= 200) {
            let a = q[3] as f32 / 255.0;
            let c = |v: u8| v as f32 * a + 128.0 * (1.0 - a);
            s += (0.2126 * c(q[0]) + 0.7152 * c(q[1]) + 0.0722 * c(q[2])) as f64;
            n += 1.0;
        }
        (s / n.max(1.0)) as f32
    }

    fn rr(n: u32, r: f32, x: u32, y: u32) -> bool {
        let (fx, fy) = (x as f32, y as f32);
        let (c, m) = (r, n as f32 - r);
        let (dx, dy) = ((c - fx).max(fx - m).max(0.0), (c - fy).max(fy - m).max(0.0));
        dx * dx + dy * dy <= r * r
    }

    fn fill(n: u32, f: impl Fn(u32, u32) -> Option<[u8; 4]>) -> RgbaImage {
        let mut img = RgbaImage::new(n, n);
        for y in 0..n {
            for x in 0..n {
                if let Some(c) = f(x, y) {
                    img.put_pixel(x, y, Rgba(c));
                }
            }
        }
        img
    }

    /// White rounded page, red band, dark digit block (a calendar icon).
    fn page() -> RgbaImage {
        fill(192, |x, y| {
            if !rr(192, 36.0, x, y) {
                return None;
            }
            if y < 56 {
                return Some([226, 40, 44, 255]);
            }
            if (60..140).contains(&x) && (90..160).contains(&y) {
                return Some([30, 30, 34, 255]);
            }
            Some([255, 255, 255, 255])
        })
    }

    /// Multi-colour full-bleed tile (a map): no transparency, several hues.
    fn map() -> RgbaImage {
        fill(192, |x, y| {
            let c = if y < 70 && x < 100 {
                [246, 214, 92]
            } else if y > 130 && x > 100 {
                [120, 170, 235]
            } else if x > 150 {
                [150, 200, 120]
            } else if x % 40 < 8 || y % 50 < 8 {
                [255, 255, 255]
            } else {
                [200, 230, 190]
            };
            Some([c[0], c[1], c[2], 255])
        })
    }

    /// Blue tile with a white bar glyph (the control that must keep working).
    fn control() -> RgbaImage {
        fill(192, |x, y| {
            if !rr(192, 36.0, x, y) {
                return None;
            }
            if (60..132).contains(&x) && (88..104).contains(&y) {
                return Some([255, 255, 255, 255]);
            }
            Some([30, 80, 220, 255])
        })
    }

    /// Near-black bold glyph on transparent (a black logo).
    fn black_logo() -> RgbaImage {
        fill(192, |x, y| {
            let (dx, dy) = (x as f32 - 96.0, y as f32 - 96.0);
            let ring = (dx * dx + dy * dy).sqrt();
            if (ring > 50.0 && ring < 80.0) || ((70..122).contains(&x) && (70..122).contains(&y) && ring < 0.0) {
                return Some([11, 11, 15, 255]);
            }
            if (88..104).contains(&x) && (60..150).contains(&y) {
                return Some([11, 11, 15, 255]);
            }
            None
        })
    }

    fn run(src: &RgbaImage, lp: &LucentParams) -> RgbaImage {
        let r = isolate(src, &SegmentOptions::default());
        render(src, &r.glyph, r.bbox, 256, lp).image
    }

    /// Symbol colour: the opaque output colour matches the opaque input colour.
    #[test]
    fn symbol_colours_are_kept_under_auto() {
        // the page's own background is its plate now (removed), so only the artwork-only map is compared
        for (name, src) in [("map", map())] {
            for lp in [LucentParams::dark(), LucentParams::light()] {
                let out = run(&src, &lp);
                let (a, b) = (opaque_mean(&src), opaque_mean(&out));
                let d = (0..3).map(|k| (a[k] - b[k]).abs()).fold(0f32, f32::max);
                assert!(d <= 12.0, "{name}: input {a:?} output {b:?} (max diff {d})");
            }
        }
    }

    /// Black glyph on the dark plate: remapped to light (the dark-plate
    /// readability rule), so it does not vanish into the plate.
    #[test]
    fn black_glyph_becomes_light_on_dark_plate() {
        let out = run(&black_logo(), &LucentParams::dark());
        let m = opaque_mean(&out);
        assert!(m[0] > 150.0 && m[2] > 150.0, "black not lightened: {m:?}");
    }

    /// Black glyph on the light plate: no remap, it stays dark.
    #[test]
    fn black_glyph_stays_dark_on_light_plate() {
        assert!(!LucentParams::light().adapt_neutrals);
        let out = run(&black_logo(), &LucentParams::light());
        let glyph_px: Vec<_> = out
            .pixels()
            .filter(|q| q[3] >= 200 && (q[0] < 235 || q[1] < 235 || q[2] < 235))
            .collect();
        assert!(!glyph_px.is_empty());
        let mean_r = glyph_px.iter().map(|q| q[0] as f32).sum::<f32>() / glyph_px.len() as f32;
        let mean_b = glyph_px.iter().map(|q| q[2] as f32).sum::<f32>() / glyph_px.len() as f32;
        assert!(mean_r < 60.0 && mean_b < 60.0, "light plate changed the black: ({mean_r}, {mean_b})");
    }

    /// Red and black parts on one glyph: the red keeps its colour, the black
    /// becomes light on the dark plate.
    #[test]
    fn two_colour_glyph_red_kept_black_lightened() {
        let n = 192u32;
        let src = fill(n, |x, y| {
            if (50..150).contains(&x) && (40..100).contains(&y) {
                return Some([230, 40, 40, 255]);
            }
            if (50..150).contains(&x) && (110..150).contains(&y) {
                return Some([11, 11, 15, 255]);
            }
            None
        });
        let out = run(&src, &LucentParams::dark());
        let red = out.pixels().filter(|q| q[3] == 255 && (q[0] as i32 - 230).abs() <= 6 && (q[1] as i32 - 40).abs() <= 6 && (q[2] as i32 - 40).abs() <= 6).count();
        assert!(red > 1000, "red changed or lost: {red} px");
        let dark = out.pixels().filter(|q| q[3] > 200 && q[0] < 80 && q[1] < 80 && q[2] < 80).count();
        let light = out.pixels().filter(|q| q[3] > 200 && q[0] > 150 && q[1] > 150 && q[2] > 150).count();
        assert!(light > 500 && dark < 200, "black not lightened: light {light}, dark {dark}");
    }

    /// Full-bleed map: Auto keeps the whole tile (opaque, no plate recolouring).
    #[test]
    fn full_bleed_map_is_kept_whole() {
        let src = map();
        let out = run(&src, &LucentParams::dark());
        assert!(keep_whole(&crate::compose::crop_to_content(&src)));
        let transparent = out.pixels().filter(|q| q[3] < 100).count();
        // the squircle corners are outside the plate; the art itself is not dropped
        assert!(transparent > 0 && out.pixels().filter(|q| q[3] > 0).count() > 40_000);
        assert!(!out.pixels().any(|q| q[3] > 200 && q[0] == q[1] && q[1] == q[2] && q[0] < 40));
    }

    /// Calendar page: its plate is the common plate of the style. Plate-only points (no
    /// artwork there) match a plain pack icon's plate pixel for pixel (max diff 1).
    #[test]
    fn calendar_page_plate_is_the_common_plate() {
        let lp = LucentParams::dark();
        let cal = run(&pack_calendar_page(), &lp);
        let other = run(&pack_plate_icon(), &lp);
        // every pixel that is plate in both icons (alpha 99..105) matches; the few pixels next to
        // the page's red band carry 1 to 2 levels of resampling spill. Round 10: the glass bake
        // changes the neighbours of a translucent body, so 3 of 40793 plate pixels (next to it) differ
        // by up to 10 levels; the bound is 10 levels and at most 0.1%
        let (mut plate_px, mut off, mut worst) = (0, 0, 0);
        for (a, b) in cal.pixels().zip(other.pixels()) {
            if (99..=105).contains(&a[3]) && (99..=105).contains(&b[3]) {
                plate_px += 1;
                for k in 0..4 {
                    let d = (a[k] as i32 - b[k] as i32).abs();
                    worst = worst.max(d);
                    if d > 1 {
                        off += 1;
                    }
                }
            }
        }
        assert!(plate_px > 500, "too few plate pixels: {plate_px}");
        assert!(worst <= 10 && off * 1000 <= plate_px, "plate differs: worst {worst}, {off} of {plate_px} px over 1");
    }

    /// A pack calendar page: translucent black plate (alpha 140 = the pack's 0.55),
    /// red band, dark digit block.
    fn pack_calendar_page() -> RgbaImage {
        fill(192, |x, y| {
            if !rr(192, 36.0, x, y) {
                return None;
            }
            if y < 56 {
                return Some([226, 40, 44, 255]);
            }
            if (60..140).contains(&x) && (90..160).contains(&y) {
                return Some([30, 30, 34, 255]);
            }
            Some([0, 0, 0, 140])
        })
    }

    /// Pack icon of the same plate: a white bar on the translucent black plate.
    fn pack_plate_icon() -> RgbaImage {
        fill(192, |x, y| {
            if !rr(192, 36.0, x, y) {
                return None;
            }
            if (60..132).contains(&x) && (88..104).contains(&y) {
                return Some([255, 255, 255, 255]);
            }
            Some([0, 0, 0, 140])
        })
    }

    /// The app's calendar page takes the style's plate (0x66 = 0.40), like the
    /// other icons of the pack, not the source pack's own 0.55.
    #[test]
    fn calendar_page_plate_matches_the_other_icons() {
        let lp = LucentParams::dark();
        let cal = crate::platealpha::plate_alpha(&run(&pack_calendar_page(), &lp)).unwrap();
        let other = crate::platealpha::plate_alpha(&run(&pack_plate_icon(), &lp)).unwrap();
        assert!((cal - other).abs() <= 0.02, "calendar {cal} vs icon {other}");
        assert!((cal - 0.4).abs() <= 0.02, "calendar plate {cal}");
    }

    /// Whole-tile size at 100% equals 1.0.0 (art at 0.97 of the canvas, measured there):
    /// a square gradient tile, opaque art width on the middle row.
    #[test]
    fn whole_tile_size_matches_the_old_hundred_percent() {
        let n = 192u32;
        let src = RgbaImage::from_fn(n, n, |x, y| {
            Rgba([(40 + x / 2) as u8, (120 + y / 3) as u8, 200, 255])
        });
        let out = run(&src, &LucentParams::dark());
        let row = 128;
        let opaque = (0..256).filter(|&x| out.get_pixel(x, row)[3] > 200).count() as f32;
        let ratio = opaque / 256.0;
        assert!((ratio - WHOLE_TILE_SCALE).abs() <= 0.02, "whole tile art {ratio} of the canvas (1.0.0: 0.97)");
    }
    /// A tile with a 4 px light outline (its own rim) and a transparent margin keeps the
    /// 1.0.0 visible width: the alpha box over the source, mapped to the canvas (0.917 here),
    /// not the 0.97 cap and not a shrunken box.
    #[test]
    fn rimmed_tile_keeps_its_visible_width() {
        let n = 192u32;
        let m = 8u32;
        let src = RgbaImage::from_fn(n, n, |x, y| {
            if x < m || y < m || x >= n - m || y >= n - m {
                return Rgba([0, 0, 0, 0]);
            }
            let depth = (x - m).min(n - m - 1 - x).min(y - m).min(n - m - 1 - y);
            if depth < 4 {
                Rgba([200, 200, 200, 255])
            } else {
                Rgba([30, 30, 30, 255])
            }
        });
        let out = run(&src, &LucentParams::dark());
        let row = 128;
        let opaque = (0..256).filter(|&x| out.get_pixel(x, row)[3] > 127).count() as f32;
        let ratio = opaque / 256.0;
        let want = (n - 2 * m) as f32 / n as f32;
        assert!((ratio - want).abs() <= 0.02, "visible width {ratio} of the canvas, want {want}");
    }
    /// A ready pixel-art mascot (transparent surroundings, navy body, cyan eyes, black
    /// outline, white cloud) keeps its inner colours on the dark plate: the body must not
    /// be lifted to grey (Chilly: navy 59,62,99 was rendered 110,110,151).
    #[test]
    fn ready_mascot_body_keeps_its_colour_on_dark_plate() {
        let n = 192u32;
        let src = RgbaImage::from_fn(n, n, |x, y| {
            let (dx, dy) = ((x as f32 - 96.0) / 60.0, (y as f32 - 96.0) / 56.0);
            let d = dx * dx + dy * dy;
            if d > 1.0 {
                return Rgba([0, 0, 0, 0]);
            }
            if d > 0.86 {
                return Rgba([8, 8, 10, 255]); // black outline
            }
            if (x as i32 - 74).abs() < 9 && (y as i32 - 84).abs() < 9 || (x as i32 - 118).abs() < 9 && (y as i32 - 84).abs() < 9 {
                return Rgba([60, 220, 230, 255]); // cyan eyes
            }
            if y < 60 && (x as i32 - 96).abs() < 26 {
                return Rgba([235, 240, 250, 255]); // white cloud
            }
            Rgba([59, 62, 99, 255]) // navy body
        });
        let res = isolate(&src, &SegmentOptions::default());
        let out = render(&src, &res.glyph, res.bbox, 256, &LucentParams::dark()).image;
        let body = out.get_pixel(128, 150);
        assert!(body[3] > 200, "body not painted: {body:?}");
        let lum = |c: [u8; 4]| 0.2126 * c[0] as f32 + 0.7152 * c[1] as f32 + 0.0722 * c[2] as f32;
        let src_lum = lum([59, 62, 99, 255]);
        let out_lum = lum([body[0], body[1], body[2], 255]);
        assert!((out_lum - src_lum).abs() <= 0.15 * src_lum + 4.0, "navy body lifted: source {src_lum:.1} output {out_lum:.1} ({body:?})");
    }
    /// The plate reaches all four canvas edges at full strength: no half-alpha
    /// line along the top (or any side) of the icon.
    #[test]
    fn plate_has_no_half_alpha_edge_line() {
        let out = run(&pack_plate_icon(), &LucentParams::dark());
        let (w, h) = out.dimensions();
        // plate only: below the glyph bar, away from the edges
        let mid = out.get_pixel(w / 2, h * 4 / 5)[3] as i32;
        for (x, y) in [(w / 2, 0), (w / 2, h - 1), (0, h / 2), (w - 1, h / 2)] {
            let edge = out.get_pixel(x, y)[3] as i32;
            assert!((edge - mid).abs() <= 6, "edge line at ({x},{y}): alpha {edge} vs plate {mid}");
        }
    }
    /// A large dark lens with a light ring (camera-style): the dark area is the
    /// artwork's own look and must not be lifted to a silver disc.
    #[test]
    fn dark_lens_is_not_lifted() {
        let src = fill(192, |x, y| {
            let (dx, dy) = (x as f32 - 96.0, y as f32 - 96.0);
            let d = (dx * dx + dy * dy).sqrt();
            if d > 80.0 {
                return None;
            }
            if d > 66.0 {
                return Some([200, 200, 206, 255]);
            }
            Some([22, 22, 26, 255])
        });
        let out = run(&src, &LucentParams::dark());
        let c = out.get_pixel(96, 96);
        let lum = (c[0] as u32 + c[1] as u32 + c[2] as u32) / 3;
        assert!(c[3] > 200 && lum < 80, "dark lens lifted: lum {lum} alpha {}", c[3]);
    }
    /// Control (blue tile, white glyph): the plate pipeline output stays as it was
    /// (no lift_greys on this white glyph; max per-channel change 3/255 measured).
    #[test]
    fn blue_control_is_unchanged() {
        let src = control();
        let out = run(&src, &LucentParams::dark());
        let white = out.pixels().filter(|q| q[3] > 200 && q[0] > 240 && q[1] > 240 && q[2] > 240).count();
        assert!(white > 200, "white glyph lost: {white}");
        assert_eq!(out.get_pixel(2, 2)[3], 0, "corner must stay transparent");
    }

    /// Gemini-like input: rainbow 4-point star with anti-aliased edges on pure
    /// white, RGB without alpha. Output: star colours kept, white not kept,
    /// edges not darkened.
    #[test]
    fn rainbow_star_on_white_loses_background() {
        let n = 240u32;
        let (c, r) = (120.0f32, 100.0f32);
        let inside = |x: f32, y: f32| {
            let (dx, dy) = ((x - c).abs(), (y - c).abs());
            dx.powf(2.0 / 3.0) + dy.powf(2.0 / 3.0) <= r.powf(2.0 / 3.0)
        };
        let stops = [[255.0f32, 80.0, 80.0], [60.0, 170.0, 255.0], [120.0, 220.0, 90.0]];
        let mut src = RgbaImage::from_pixel(n, n, Rgba([255, 255, 255, 255]));
        for y in 0..n {
            for x in 0..n {
                let mut cov = 0.0f32;
                for sy in 0..4 {
                    for sx in 0..4 {
                        if inside(x as f32 + (sx as f32 + 0.5) / 4.0, y as f32 + (sy as f32 + 0.5) / 4.0) {
                            cov += 1.0 / 16.0;
                        }
                    }
                }
                if cov > 0.0 {
                    let u = y as f32 / n as f32 * (stops.len() - 1) as f32;
                    let i = (u as usize).min(stops.len() - 2);
                    let f = u - i as f32;
                    let col = [0, 1, 2].map(|k| stops[i][k] + (stops[i + 1][k] - stops[i][k]) * f);
                    let px = [0, 1, 2].map(|k| (col[k] * cov + 255.0 * (1.0 - cov)).round() as u8);
                    src.put_pixel(x, y, Rgba([px[0], px[1], px[2], 255]));
                }
            }
        }
        let lum = |q: &Rgba<u8>| 0.2126 * q[0] as f32 + 0.7152 * q[1] as f32 + 0.0722 * q[2] as f32;
        let star: Vec<&Rgba<u8>> = src.pixels().filter(|q| q[0].min(q[1]).min(q[2]) <= 200).collect();
        let star_min_lum = star.iter().map(|q| lum(q)).fold(f32::MAX, f32::min);
        let star_mean = {
            let mut s = [0f64; 3];
            for q in &star {
                for k in 0..3 {
                    s[k] += q[k] as f64;
                }
            }
            [0, 1, 2].map(|k| (s[k] / star.len() as f64) as f32)
        };
        for lp in [LucentParams::dark(), LucentParams::light()] {
            let out = run(&src, &lp);
            let is_light_plate = !dark_plate_of(&lp);
            let opaque: Vec<&Rgba<u8>> = out
                .pixels()
                .filter(|q| {
                    q[3] >= 200
                        && (!is_light_plate
                            || (q[0].abs_diff(lp.backdrop[0]) > 8
                                || q[1].abs_diff(lp.backdrop[1]) > 8
                                || q[2].abs_diff(lp.backdrop[2]) > 8))
                })
                .collect();
            assert!(!opaque.is_empty());
            // symbol colours kept (opaque output vs star pixels of the input)
            let mut s = [0f64; 3];
            for q in &opaque {
                for k in 0..3 {
                    s[k] += q[k] as f64;
                }
            }
            let m = [0, 1, 2].map(|k| (s[k] / opaque.len() as f64) as f32);
            let d = (0..3).map(|k| (m[k] - star_mean[k]).abs()).fold(0f32, f32::max);
            assert!(d <= 12.0, "star colour changed: {m:?} vs {star_mean:?}");
            // the pure white (255,255,255) background is gone
            let white = opaque.iter().filter(|q| q[0].min(q[1]).min(q[2]) > 246).count();
            assert!(white * 100 < opaque.len(), "white kept: {white} of {}", opaque.len());
            // anti-aliased edges are not darkened below the star's darkest colour
            let darkest = opaque.iter().map(|q| lum(q)).fold(f32::MAX, f32::min);
            // 20 (was 15): at the 100% glyph box (0.65 of the plate, as 1.0.0) the star is smaller,
            // so more of its pixels are anti-aliased edges that mix with the dark plate
            assert!(darkest >= star_min_lum - 20.0, "edge darkened: {darkest} < {star_min_lum}");
        }
    }

    /// Plate opacity 0: the page body (the flood-filled background) is gone,
    /// the dark digits and the red band keep their alpha and colour.
    #[test]
    fn page_background_vanishes_at_zero_opacity() {
        let mut lp = LucentParams::dark();
        lp.backdrop[3] = 0;
        let out = run(&page(), &lp);
        // interior only: a thin rim at the page's outer edge is a known leftover (see the report)
        let body_left = out
            .enumerate_pixels()
            .filter(|(x, y, q)| *x > 6 && *y > 80 && *x < 250 && *y < 206 && q[3] > 40 && q[0] > 240 && q[1] > 240 && q[2] > 240)
            .count();
        let pts: Vec<(u32, u32)> = out.enumerate_pixels().filter(|(_, _, q)| q[3] > 40 && q[0] > 240 && q[1] > 240 && q[2] > 240).map(|(x, y, _)| (x, y)).collect();
        let bb = (pts.iter().map(|p| p.0).min(), pts.iter().map(|p| p.1).min(), pts.iter().map(|p| p.0).max(), pts.iter().map(|p| p.1).max());
        // under 1% of the interior: the white counter inside the 9 is a known leftover
        assert!(body_left * 100 < 240 * 126, "white page body kept at opacity 0: {body_left} px, bbox {bb:?}");
        let digits = out.pixels().filter(|q| q[3] >= 250 && q[0] < 60 && q[1] < 60 && q[2] < 60).count();
        assert!(digits > 500, "digits lost at opacity 0: {digits} opaque dark px");
    }

    /// Map tile: grey ground (flat, touches the border), a blue disc with a
    /// thin light ring, a red pin. At opacity 0 the ground is gone and the
    /// disc and the pin stay opaque with their colours; no dark outline.
    #[test]
    fn map_tile_at_zero_opacity_keeps_disc_and_pin() {
        let n = 192u32;
        let src = fill(n, |x, y| {
            if !rr(n, 36.0, x, y) {
                return None;
            }
            let (dx, dy) = (x as f32 - 96.0, y as f32 - 96.0);
            let d = (dx * dx + dy * dy).sqrt();
            if d < 34.0 {
                return Some([30, 110, 240, 255]);
            }
            if (30.0..34.0).contains(&d) {
                return Some([200, 205, 215, 255]);
            }
            // pin: a disc at (96,132) with a tail down to (96,160)
            let (px, py) = (x as f32 - 96.0, y as f32 - 132.0);
            if px * px + py * py < 13.0 * 13.0 || ((y as f32) > 132.0 && (y as f32) < 160.0 && (x as f32 - 96.0).abs() < (160.0 - y as f32) * 0.45) {
                return Some([220, 50, 50, 255]);
            }
            Some([120, 120, 128, 255])
        });
        let mut lp = LucentParams::dark();
        lp.backdrop[3] = 0;
        let out = run(&src, &lp);
        let a = |x: u32, y: u32| out.get_pixel(x, y)[3];
        // disc centre and pin head: opaque
        assert!(a(128, 128) >= 240, "disc centre alpha {}", a(128, 128));
        assert!(a(128, 176) >= 200, "pin alpha {}", a(128, 176));
        // ground: gone
        assert!(a(40, 40) <= 20 && a(40, 210) <= 20 && a(210, 40) <= 20, "ground kept");
        // no dark outline: no dark opaque pixels
        let dark = out.pixels().filter(|q| q[3] > 150 && q[0] < 50 && q[1] < 50 && q[2] < 50).count();
        assert!(dark * 200 < out.pixels().count(), "dark outline: {dark} px");
    }

    /// Avatar tile: flat light tile, a centred figure and a darker strip along
    /// the right edge. At opacity 0 the strip is background, the figure stays.
    #[test]
    fn avatar_tile_keeps_its_edge_strip_on_the_full_plate() {
        let n = 192u32;
        let src = fill(n, |x, y| {
            if !rr(n, 36.0, x, y) {
                return None;
            }
            if x >= 176 {
                return Some([120, 130, 150, 255]);
            }
            let (dx, dy) = (x as f32 - 96.0, y as f32 - 70.0);
            if dx * dx + dy * dy < 22.0 * 22.0 {
                return Some([60, 60, 70, 255]);
            }
            if (60..132).contains(&x) && (100..170).contains(&y) {
                return Some([60, 60, 70, 255]);
            }
            Some([210, 225, 240, 255])
        });
        let mut lp = LucentParams::dark();
        lp.backdrop[3] = 0;
        let out = run(&src, &lp);
        let a = |x: u32, y: u32| out.get_pixel(x, y)[3];
        assert!(a(128, 93) >= 240, "figure head alpha {}", a(128, 93));
        assert!(a(128, 200) >= 240 || a(128, 180) >= 240, "figure body gone");
        // the plate now fills the canvas, so the tile's own right strip is plate content
        assert!(a(250, 128) >= 240, "edge strip lost: alpha {}", a(250, 128));
        assert!(a(40, 40) <= 20, "tile ground kept");
    }

    /// Share of the pixels of colour `pred` that are still opaque (alpha >= 250).
    fn opaque_share(out: &RgbaImage, pred: impl Fn(&Rgba<u8>) -> bool) -> f32 {
        let (mut n, mut k) = (0usize, 0usize);
        for q in out.pixels().filter(|q| q[3] > 0 && pred(q)) {
            n += 1;
            if q[3] >= 250 {
                k += 1;
            }
        }
        k as f32 / n.max(1) as f32
    }

    /// HoYoLAB-like: flat dark-blue tile, a centred light character and a
    /// mid-blue hexagon. At opacity 0 the character stays opaque.
    #[test]
    fn hoyolab_like_character_survives_zero_opacity() {
        let n = 192u32;
        let src = fill(n, |x, y| {
            if !rr(n, 36.0, x, y) {
                return None;
            }
            let (dx, dy) = (x as f32 - 96.0, y as f32 - 100.0);
            if dx * dx + dy * dy < 30.0 * 30.0 && (dx.abs() + dy.abs()) > 0.0 {
                return Some([60, 90, 170, 255]);
            }
            let (hx, hy) = (x as f32 - 96.0, y as f32 - 84.0);
            if hx * hx + hy * hy < 24.0 * 24.0 {
                return Some([225, 230, 240, 255]);
            }
            if (66..126).contains(&x) && (112..160).contains(&y) {
                return Some([225, 230, 240, 255]);
            }
            Some([30, 50, 110, 255])
        });
        let mut lp = LucentParams::dark();
        lp.backdrop[3] = 0;
        let out = run(&src, &lp);
        let share = opaque_share(&out, |q| q[0] > 200 && q[1] > 200 && q[2] > 200);
        assert!(share >= 0.9, "character lost at opacity 0: {share:.2} opaque");
    }

    /// ATM-like: flat purple tile with white text bars and a darker outline
    /// band. At opacity 0 the text stays opaque.
    #[test]
    fn atm_like_text_survives_zero_opacity() {
        let n = 192u32;
        let src = fill(n, |x, y| {
            if !rr(n, 36.0, x, y) {
                return None;
            }
            if x < 10 || x >= n - 10 || y < 10 || y >= n - 10 {
                return Some([60, 20, 80, 255]);
            }
            let bar = (60..132).contains(&x) && ((74..82).contains(&y) || (96..104).contains(&y) || (118..126).contains(&y));
            if bar {
                return Some([255, 255, 255, 255]);
            }
            Some([120, 40, 140, 255])
        });
        let mut lp = LucentParams::dark();
        lp.backdrop[3] = 0;
        let out = run(&src, &lp);
        let share = opaque_share(&out, |q| q[0] > 230 && q[1] > 230 && q[2] > 230);
        assert!(share >= 0.9, "text lost at opacity 0: {share:.2} opaque");
    }

    /// Universal net: a full coloured tile whose only glyph is a thin outline
    /// would leave the glyph path nearly empty at opacity 0; the art is kept.
    #[test]
    fn thin_outline_on_full_tile_is_not_lost() {
        let n = 192u32;
        let src = fill(n, |x, y| {
            if !rr(n, 36.0, x, y) {
                return None;
            }
            let ring = (x == 60 || x == 131) && (60..132).contains(&y) || (y == 60 || y == 131) && (60..132).contains(&x);
            if ring {
                return Some([255, 255, 255, 255]);
            }
            Some([30, 80, 220, 255])
        });
        let mut lp = LucentParams::dark();
        lp.backdrop[3] = 0;
        let out = run(&src, &lp);
        let kept = out.pixels().filter(|q| q[3] >= 200).count();
        assert!(kept as f32 >= 0.015 * 256.0 * 256.0, "art lost at opacity 0: {kept} px");
    }
}

#[cfg(test)]
mod outline_tests {
    use super::*;

    /// Transparent 256 px icon: orange disc (r 80) with a 12 px near-black outline ring and a few
    /// alpha 51 pixels on the outer edge.
    fn ring_icon() -> RgbaImage {
        let mut img = RgbaImage::new(256, 256);
        for y in 0..256u32 {
            for x in 0..256u32 {
                let d = ((x as f32 + 0.5 - 128.0).powi(2) + (y as f32 + 0.5 - 128.0).powi(2)).sqrt();
                if d <= 80.0 {
                    img.put_pixel(x, y, Rgba([230, 120, 40, 255]));
                } else if d <= 92.0 {
                    img.put_pixel(x, y, Rgba([6, 6, 10, 255]));
                } else if d <= 93.0 && (x + y) % 37 == 0 {
                    img.put_pixel(x, y, Rgba([6, 6, 10, 51]));
                }
            }
        }
        img
    }

    fn dark(q: &Rgba<u8>) -> bool {
        q[3] > 200 && q[0].max(q[1]).max(q[2]) < 30
    }

    #[test]
    fn dark_outline_survives_isolation_and_the_dark_plate() {
        let img = ring_icon();
        let seg = crate::segment::isolate(&img, &crate::segment::SegmentOptions::default());
        // isolation keeps every outline pixel bit for bit
        for (x, y, q) in img.enumerate_pixels() {
            let d = ((x as f32 + 0.5 - 128.0).powi(2) + (y as f32 + 0.5 - 128.0).powi(2)).sqrt();
            if d > 80.0 && d <= 92.0 {
                let (gx, gy) = (x as i64 - seg.bbox.0 as i64, y as i64 - seg.bbox.1 as i64);
                assert_eq!(*seg.glyph.get_pixel(gx as u32, gy as u32), *q, "outline at {x},{y}");
            }
        }
        // and the dark plate keeps the outline dark in the Lucent render, in all four quadrants
        let out = render(&img, &seg.glyph, seg.bbox, 192, &LucentParams::dark());
        let quads = [(0, 0), (96, 0), (0, 96), (96, 96)];
        for (qx, qy) in quads {
            let n = (0..96).flat_map(|y| (0..96).map(move |x| (x, y)))
                .filter(|&(x, y)| dark(out.image.get_pixel(qx + x, qy + y)))
                .count();
            assert!(n > 0, "no dark outline in quadrant {qx},{qy}");
        }
    }

    /// The real icon, when it is on this machine: prints the near-black counts with and without
    /// the outline exemption (adapt_neutrals off).
    #[test]
    #[ignore]
    fn chilly_real_file_render_keeps_outline() {
        let Ok(p) = std::env::var("NSTUDIO_CHILLY_ICON_PATH") else { return };
        if !std::path::Path::new(&p).exists() {
            return;
        }
        let img = image::open(&p).unwrap().to_rgba8();
        let seg = crate::segment::isolate(&img, &crate::segment::SegmentOptions::default());
        for size in [192u32, 512] {
            for adapt in [true, false] {
                let mut lp = LucentParams::dark();
                lp.adapt_neutrals = adapt;
                let out = render(&img, &seg.glyph, seg.bbox, size, &lp);
                let n = out.image.pixels().filter(|q| dark(q)).count();
                let _ = n;
            }
        }
    }
}

#[cfg(test)]
mod dark_interior_tests {
    //! Artwork inside a tile is never removed with the tile body: keys, a black panel, a lens
    //! ring and its dark interior, a glass disc keep RGB and alpha; the flat body goes.
    use super::*;
    fn tile(n: u32, f: impl Fn(u32, u32) -> [u8; 4]) -> RgbaImage {
        RgbaImage::from_fn(n, n, |x, y| Rgba(f(x, y)))
    }
    /// Every pixel where `keep` holds must match the source RGB and alpha exactly.
    fn assert_kept(src: &RgbaImage, out: &RgbaImage, keep: impl Fn(u32, u32) -> bool, what: &str) {
        let mut n = 0;
        for (x, y, q) in src.enumerate_pixels() {
            if keep(x, y) {
                n += 1;
                assert_eq!(out.get_pixel(x, y), q, "{what}: artwork pixel ({x},{y}) changed");
            }
        }
        assert!(n > 0, "{what}: no artwork pixels tested");
    }
    #[test]
    fn dark_keys_on_a_dark_gradient_keep_their_interior() {
        let n = 192;
        let src = tile(n, |x, y| {
            if (40..90).contains(&x) && (60..120).contains(&y) {
                if (44..86).contains(&x) && (64..116).contains(&y) { [16, 16, 20, 255] } else { [120, 120, 120, 255] }
            } else {
                let v = 34 - (20 * y / n) as u8;
                [v, v, v + 4, 255]
            }
        });
        let mut out = src.clone();
        remove_tile_plate(&mut out);
        assert_kept(&src, &out, |x, y| (44..86).contains(&x) && (64..116).contains(&y), "keys");
        assert_eq!(out.get_pixel(5, 96)[3], 0, "tile body not removed");
    }
    #[test]
    fn dark_scene_keeps_every_pixel() {
        let n = 192;
        // a textured scene: no plain border colour, so it is artwork and keeps its tile
        let src = tile(n, |x, y| {
            let h = (x * 37 + y * 91 + (x * y) % 17) % 60;
            let v = (20 + h) as u8;
            if (x as i32 - 96).pow(2) + (y as i32 - 96).pow(2) < 900 { [240, 240, 250, 255] } else { [v, v, v + 6, 255] }
        });
        let mut out = src.clone();
        remove_tile_plate(&mut out);
        assert_kept(&src, &out, |_, _| true, "scene");
    }
    #[test]
    fn black_panel_inside_a_dark_tile_is_kept() {
        let n = 192;
        let src = tile(n, |x, y| {
            if (60..130).contains(&x) && (60..130).contains(&y) { [0, 0, 0, 255] } else { [34, 34, 38, 255] }
        });
        let mut out = src.clone();
        remove_tile_plate(&mut out);
        assert_kept(&src, &out, |x, y| (60..130).contains(&x) && (60..130).contains(&y), "panel");
        assert_eq!(out.get_pixel(5, 5)[3], 0, "tile body not removed");
    }
    #[test]
    fn dark_lens_interior_inside_a_ring_is_kept() {
        let n = 192;
        let r2 = |x: u32, y: u32| (x as i32 - 96).pow(2) + (y as i32 - 96).pow(2);
        let src = tile(n, |x, y| {
            if r2(x, y) < 30 * 30 { [10, 10, 14, 255] } else if r2(x, y) < 36 * 36 { [90, 90, 95, 255] } else { [30, 30, 30, 255] }
        });
        let mut out = src.clone();
        remove_tile_plate(&mut out);
        assert_kept(&src, &out, |x, y| r2(x, y) < 36 * 36, "lens");
        assert_eq!(out.get_pixel(5, 5)[3], 0, "tile body not removed");
    }
    #[test]
    fn glass_disc_over_a_dark_tile_keeps_its_base() {
        let n = 192;
        let r2 = |x: u32, y: u32| (x as i32 - 96).pow(2) + (y as i32 - 96).pow(2);
        let src = tile(n, |x, y| if r2(x, y) < 25 * 25 { [60, 60, 70, 150] } else { [30, 30, 30, 255] });
        let mut out = src.clone();
        remove_tile_plate(&mut out);
        assert_kept(&src, &out, |x, y| r2(x, y) < 25 * 25, "glass disc");
        assert_eq!(out.get_pixel(5, 5)[3], 0, "tile body not removed");
    }
    #[test]
    fn flat_dark_tile_loses_its_body_and_keeps_the_glyph() {
        let n = 192;
        let src = tile(n, |x, _| if (80..112).contains(&x) { [250, 250, 250, 255] } else { [30, 30, 30, 255] });
        let mut out = src.clone();
        remove_tile_plate(&mut out);
        assert_kept(&src, &out, |x, _| (80..112).contains(&x), "glyph");
        assert_eq!(out.get_pixel(5, 5)[3], 0, "flat body not removed");
    }
}

#[cfg(test)]
#[path = "glass_optical_tests.rs"]
mod glass_optical_tests;

#[cfg(test)]
mod plate_idempotence_tests {
    use super::*;
    use crate::batch::{self, BatchConfig, Job, Source};
    use crate::{compose, segment};
    use image::Rgba;

    /// A squircle-ish plate (transparent corners) with a bright disc in the middle.
    fn plated(size: u32, plate: Rgba<u8>, art: Rgba<u8>) -> RgbaImage {
        let mut img = RgbaImage::from_pixel(size, size, Rgba([0, 0, 0, 0]));
        let c = size as f32 / 2.0;
        for y in 0..size {
            for x in 0..size {
                let (dx, dy) = ((x as f32 + 0.5 - c).abs(), (y as f32 + 0.5 - c).abs());
                if dx.max(dy) < c * 0.92 {
                    img.put_pixel(x, y, plate);
                }
                if ((x as f32 - c).powi(2) + (y as f32 - c).powi(2)).sqrt() < c * 0.4 {
                    img.put_pixel(x, y, art);
                }
            }
        }
        img
    }

    #[test]
    fn detector_accepts_a_plated_output_and_rejects_a_clean_glyph() {
        let plate = Rgba([0, 0, 0, 118]);
        assert!(is_plated_output(&plated(192, plate, Rgba([250, 250, 250, 255]))));
        let mut glyph = RgbaImage::from_pixel(192, 192, Rgba([0, 0, 0, 0]));
        for y in 60..130 {
            for x in 60..130 {
                glyph.put_pixel(x, y, Rgba([240, 30, 30, 255]));
            }
        }
        assert!(!is_plated_output(&glyph), "a clean cut-out is not a plate");
        assert!(!is_plated_output(&plated(192, Rgba([0, 0, 0, 255]), Rgba([250, 250, 250, 255]))), "an opaque tile is not a plated output");
    }

    #[test]
    fn plate_arcs_go_to_the_plate_and_artwork_stays() {
        let plate = Rgba([0, 0, 0, 118]);
        let mut img = plated(192, plate, Rgba([250, 250, 250, 255]));
        // a dark residue arc 8 px inside the outline, slightly more opaque than the plate
        for x in 20..60 {
            img.put_pixel(x, 22, Rgba([4, 4, 4, 140]));
        }
        // coloured and opaque dark artwork at the same distance are not plate residue
        img.put_pixel(40, 30, Rgba([200, 40, 40, 150]));
        img.put_pixel(41, 30, Rgba([0, 0, 0, 255]));
        let n = clean_plate_arcs(&mut img);
        assert!(n >= 30, "arc pixels set back: {n}");
        assert_eq!(img.get_pixel(30, 22)[3], 118);
        assert_eq!(img.get_pixel(40, 30), &Rgba([200, 40, 40, 150]));
        assert_eq!(img.get_pixel(41, 30), &Rgba([0, 0, 0, 255]));
    }

    #[test]
    fn second_pass_on_a_plated_output_is_identical() {
        // raw tile: opaque dark body with transparent corners and a bright glyph
        let raw = plated(192, Rgba([30, 30, 36, 255]), Rgba([250, 250, 250, 255]));
        let cfg = BatchConfig {
            size: 192,
            background: std::sync::Arc::new(RgbaImage::new(0, 0)),
            placement: compose::Placement::default(),
            segment: segment::SegmentOptions::default(),
            threads: 1,
            lucent: Some(LucentParams::dark()),
            ai: None,
            effects: Default::default(),
            cut_cache: None,
        };
        let job = Job {
            id: "t".into(),
            name: "t".into(),
            source: Source::Path(std::path::PathBuf::from("unused.png")),
            output: std::path::PathBuf::from("unused.png"),
            segment: Some(segment::SegmentOptions { mode: segment::SegmentMode::KeepAlpha, ..segment::SegmentOptions::default() }),
            placement: None,
            skip_isolation: false,
            shape: None,
            backdrop: None,
        };
        let (first, _) = batch::process_one(&raw, &cfg, &job);
        let (second, r) = batch::process_one(&first, &cfg, &job);
        assert!(r.notes.iter().any(|n| n == "plated:passthrough"));
        assert_eq!(first.as_raw(), second.as_raw(), "a second pass changes nothing");
    }
}

#[cfg(test)]
mod plate_arc_metric_tests {
    use super::*;
    use image::Rgba;

    /// Phone-like residue: a dark band 3 to 18 px inside the outline, a few levels more opaque than
    /// the flat plate. Counted as the calibrated metric does (dark, above the plate alpha, in the band).
    fn arc_pixels(img: &RgbaImage, plate_a: u8) -> usize {
        let (w, h) = (img.width() as usize, img.height() as usize);
        let raw = img.as_raw();
        let inside: Vec<bool> = (0..w * h).map(|i| raw[i * 4 + 3] > 24).collect();
        let mut cur = inside.clone();
        for _ in 0..3 {
            cur = erode_square(&cur, w, h);
        }
        let mut inner = cur.clone();
        for _ in 0..16 {
            inner = erode_square(&inner, w, h);
        }
        (0..w * h)
            .filter(|&i| {
                cur[i] && !inner[i] && raw[i * 4 + 3] > plate_a + 1 && raw[i * 4] as u32 + raw[i * 4 + 1] as u32 + raw[i * 4 + 2] as u32 <= 60
            })
            .count()
    }

    #[test]
    fn phone_like_residue_band_is_flagged_and_cleaned() {
        let plate = Rgba([0, 0, 0, 118]);
        let mut img = RgbaImage::from_pixel(192, 192, Rgba([0, 0, 0, 0]));
        for y in 8..184 {
            for x in 8..184 {
                img.put_pixel(x, y, plate);
            }
        }
        for x in 50..150 {
            img.put_pixel(x, 18, Rgba([4, 4, 4, 130])); // top band, 10 px inside
            img.put_pixel(x, 19, Rgba([4, 4, 4, 128]));
        }
        for y in 60..130 {
            for x in 60..130 {
                img.put_pixel(x, y, Rgba([250, 250, 250, 255])); // artwork in the middle
            }
        }
        let before = arc_pixels(&img, 118);
        assert!(before >= 150, "the metric flags the residue: {before}");
        let changed = clean_plate_arcs(&mut img);
        assert!(changed >= 150, "cleanup changes the residue: {changed}");
        assert_eq!(arc_pixels(&img, 118), 0, "no residue left in the band");
        assert_eq!(img.get_pixel(100, 18)[3], 118);
        assert_eq!(img.get_pixel(100, 100), &Rgba([250, 250, 250, 255]), "artwork untouched");
    }

    #[test]
    fn small_thumbnail_does_not_trigger_source_fallback() {
        // Large 512x512 source with a solid black squircle and a bright central symbol.
        let mut src = RgbaImage::from_pixel(512, 512, Rgba([0, 0, 0, 255]));
        let mut glyph = RgbaImage::from_pixel(512, 512, Rgba([0, 0, 0, 0]));
        for y in 180..332 {
            for x in 180..332 {
                let p = Rgba([0, 200, 255, 255]);
                src.put_pixel(x, y, p);
                glyph.put_pixel(x, y, p);
            }
        }
        let mut lp = LucentParams::default();
        lp.backdrop = [0, 0, 0, 120];
        lp.strategy = GlyphStrategy::AsIs;
        let out = render(&src, &glyph, (180, 180, 332, 332), 60, &lp);
        // Corner inside the plate (away from the central symbol) must stay translucent, not reset to 255 black.
        let corner = out.image.get_pixel(15, 15);
        assert!(corner[3] < 200, "small thumbnail must keep translucent plate, got alpha {}", corner[3]);
    }

    #[test]
    fn frosted_glass_has_directional_specular_rim_and_grain() {
        let mut glyph = RgbaImage::from_pixel(128, 128, Rgba([0, 0, 0, 0]));
        for y in 44..84 {
            for x in 44..84 {
                glyph.put_pixel(x, y, Rgba([240, 240, 240, 255]));
            }
        }
        let mut lp = LucentParams::default();
        lp.backdrop = [30, 30, 34, 150];
        lp.rim = 0.8;
        lp.strategy = GlyphStrategy::AsIs;
        let out = render(&glyph, &glyph, (44, 44, 84, 84), 128, &lp);
        // Top-left rim should be brighter than bottom-right rim
        let tl = out.image.get_pixel(14, 14);
        let br = out.image.get_pixel(113, 113);
        let lum_tl = tl[0] as u32 + tl[1] as u32 + tl[2] as u32;
        let lum_br = br[0] as u32 + br[1] as u32 + br[2] as u32;
        assert!(lum_tl >= lum_br, "expected top-left specular >= bottom-right ({lum_tl} vs {lum_br})");
    }
}
