//! Non-destructive alpha-mask edits of a cut-out glyph (Icon Studio).
//!
//! An edit only changes a mask: one alpha byte per glyph pixel. The automatic
//! cut-out and the source file are never written. The composite takes colour
//! from the cut-out where it exists and from the source where the mask brings
//! pixels back, so "restore" recovers the original pixels.
use crate::color::{linear_lut, oklab_from_linear, Lab};
use image::codecs::png::PngEncoder;
use image::{ExtendedColorType, GrayImage, ImageEncoder, RgbaImage};

/// Pixel rectangle, end exclusive.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Rect {
    pub x0: u32,
    pub y0: u32,
    pub x1: u32,
    pub y1: u32,
}

impl Rect {
    pub fn full(w: u32, h: u32) -> Rect {
        Rect { x0: 0, y0: 0, x1: w, y1: h }
    }

    pub fn is_empty(&self) -> bool {
        self.x0 >= self.x1 || self.y0 >= self.y1
    }

    pub fn union(self, o: Rect) -> Rect {
        if self.is_empty() {
            return o;
        }
        if o.is_empty() {
            return self;
        }
        Rect { x0: self.x0.min(o.x0), y0: self.y0.min(o.y0), x1: self.x1.max(o.x1), y1: self.y1.max(o.y1) }
    }

    fn clamp(self, w: u32, h: u32) -> Rect {
        Rect { x0: self.x0.min(w), y0: self.y0.min(h), x1: self.x1.min(w), y1: self.y1.min(h) }
    }
}

/// The alpha of a rectangle before an edit. Swapping it with the live mask
/// undoes an edit, and swapping again redoes it, so history stores only the
/// touched rectangles.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Patch {
    pub rect: Rect,
    pub alpha: Vec<u8>,
}

pub fn take_patch(alpha: &[u8], w: u32, rect: Rect) -> Patch {
    let mut out = Vec::with_capacity(((rect.x1 - rect.x0) * (rect.y1 - rect.y0)) as usize);
    for y in rect.y0..rect.y1 {
        let row = (y * w) as usize;
        out.extend_from_slice(&alpha[row + rect.x0 as usize..row + rect.x1 as usize]);
    }
    Patch { rect, alpha: out }
}

/// Writes `p` into `alpha`; `p` then holds the values that were replaced.
pub fn swap_patch(alpha: &mut [u8], w: u32, p: &mut Patch) {
    let pw = (p.rect.x1 - p.rect.x0) as usize;
    for (i, y) in (p.rect.y0..p.rect.y1).enumerate() {
        let row = (y * w) as usize + p.rect.x0 as usize;
        let src = &mut p.alpha[i * pw..(i + 1) * pw];
        alpha[row..row + pw].swap_with_slice(src);
    }
}

fn lab_at(src: &RgbaImage, lut: &[f32; 256], x: u32, y: u32) -> Lab {
    let p = src.get_pixel(x, y).0;
    oklab_from_linear(lut[p[0] as usize], lut[p[1] as usize], lut[p[2] as usize])
}

/// Erases the connected region around `seed` whose colour (from `src`, the
/// source pixels) is within `tolerance` (OKLab, as in the segmenter) of the
/// seed colour. Only pixels still opaque in `alpha` are visited. Returns the
/// changed rectangle, or None when nothing changed.
pub fn flood_erase(alpha: &mut [u8], src: &RgbaImage, seed: (u32, u32), tolerance: f32) -> Option<Rect> {
    let (w, h) = src.dimensions();
    let (sx, sy) = seed;
    if sx >= w || sy >= h || alpha.len() != (w * h) as usize || alpha[(sy * w + sx) as usize] == 0 {
        return None;
    }
    let lut = linear_lut();
    let seed_lab = lab_at(src, &lut, sx, sy);
    let mut seen = vec![false; (w * h) as usize];
    let mut stack = vec![(sx, sy)];
    seen[(sy * w + sx) as usize] = true;
    let mut hit: Vec<(u32, u32)> = Vec::new();
    while let Some((x, y)) = stack.pop() {
        if lab_at(src, &lut, x, y).dist(&seed_lab) > tolerance {
            continue;
        }
        hit.push((x, y));
        let nbrs = [(x.wrapping_sub(1), y), (x + 1, y), (x, y.wrapping_sub(1)), (x, y + 1)];
        for (nx, ny) in nbrs {
            if nx >= w || ny >= h {
                continue;
            }
            let i = (ny * w + nx) as usize;
            if !seen[i] && alpha[i] > 0 {
                seen[i] = true;
                stack.push((nx, ny));
            }
        }
    }
    if hit.is_empty() {
        return None;
    }
    let mut rect = Rect { x0: u32::MAX, y0: u32::MAX, x1: 0, y1: 0 };
    for (x, y) in hit {
        alpha[(y * w + x) as usize] = 0;
        rect = rect.union(Rect { x0: x, y0: y, x1: x + 1, y1: y + 1 });
    }
    Some(rect)
}

/// Brush stroke through `points` (pixel coordinates, glyph space). `restore`
/// brings the source alpha back; otherwise the brush erases. The brush is
/// solid up to 70 % of `radius` and fades to zero at the edge. Overlapping
/// stamps take the strongest value, so a stroke never darkens twice.
pub fn stroke(alpha: &mut [u8], src: &RgbaImage, points: &[(f32, f32)], radius: f32, restore: bool) -> Option<Rect> {
    let (w, h) = src.dimensions();
    if points.is_empty() || alpha.len() != (w * h) as usize {
        return None;
    }
    let r = radius.max(0.5);
    let (mut minx, mut miny, mut maxx, mut maxy) = (f32::MAX, f32::MAX, f32::MIN, f32::MIN);
    for &(x, y) in points {
        minx = minx.min(x);
        miny = miny.min(y);
        maxx = maxx.max(x);
        maxy = maxy.max(y);
    }
    let rect = Rect {
        x0: (minx - r).floor().max(0.0) as u32,
        y0: (miny - r).floor().max(0.0) as u32,
        x1: ((maxx + r).ceil() + 1.0).max(0.0) as u32,
        y1: ((maxy + r).ceil() + 1.0).max(0.0) as u32,
    }
    .clamp(w, h);
    if rect.is_empty() {
        return None;
    }
    let rw = (rect.x1 - rect.x0) as usize;
    let mut strength = vec![0f32; rw * (rect.y1 - rect.y0) as usize];
    let step = (r * 0.25).max(0.5);
    let mut stamp = |cx: f32, cy: f32| {
        let (x0, x1) = ((cx - r).floor().max(rect.x0 as f32) as u32, (cx + r).ceil().min(rect.x1 as f32) as u32);
        let (y0, y1) = ((cy - r).floor().max(rect.y0 as f32) as u32, (cy + r).ceil().min(rect.y1 as f32) as u32);
        for y in y0..y1 {
            for x in x0..x1 {
                let d = ((x as f32 + 0.5 - cx).powi(2) + (y as f32 + 0.5 - cy).powi(2)).sqrt();
                if d > r {
                    continue;
                }
                let s = if d <= 0.7 * r { 1.0 } else { (r - d) / (0.3 * r) };
                let i = (y - rect.y0) as usize * rw + (x - rect.x0) as usize;
                if s > strength[i] {
                    strength[i] = s;
                }
            }
        }
    };
    let mut prev = points[0];
    stamp(prev.0, prev.1);
    for &p in &points[1..] {
        let (dx, dy) = (p.0 - prev.0, p.1 - prev.1);
        let n = ((dx * dx + dy * dy).sqrt() / step).ceil().max(1.0) as u32;
        for k in 1..=n {
            let t = k as f32 / n as f32;
            stamp(prev.0 + dx * t, prev.1 + dy * t);
        }
        prev = p;
    }
    for y in rect.y0..rect.y1 {
        for x in rect.x0..rect.x1 {
            let s = strength[(y - rect.y0) as usize * rw + (x - rect.x0) as usize];
            if s <= 0.0 {
                continue;
            }
            let i = (y * w + x) as usize;
            let a = alpha[i] as f32;
            let v = if restore {
                let target = src.get_pixel(x, y).0[3] as f32;
                a + (target - a) * s
            } else {
                a * (1.0 - s)
            };
            alpha[i] = v.round().clamp(0.0, 255.0) as u8;
        }
    }
    Some(rect)
}

/// Box-blur radius of a feather setting in 0..=1 (about 5 % of the glyph's
/// longest side at 1.0).
pub fn feather_radius(w: u32, h: u32, feather: f32) -> u32 {
    (feather.clamp(0.0, 1.0) * 0.05 * w.max(h) as f32).round() as u32
}

/// One separable box-blur pass with edge replication.
fn box_blur(src: &[u8], w: usize, h: usize, r: usize) -> Vec<u8> {
    let n = (2 * r + 1) as u32;
    let mut tmp = vec![0u8; w * h];
    let mut out = vec![0u8; w * h];
    let at = |row: &[u8], i: isize| row[i.clamp(0, w as isize - 1) as usize] as u32;
    for y in 0..h {
        let row = &src[y * w..(y + 1) * w];
        let mut sum: u32 = (-(r as isize)..=r as isize).map(|k| at(row, k)).sum();
        for x in 0..w {
            tmp[y * w + x] = ((sum + n / 2) / n) as u8;
            // add before subtract: the leaving sample is inside the window sum
            sum = sum + at(row, x as isize + r as isize + 1) - at(row, x as isize - r as isize);
        }
    }
    let column = |t: &[u8], x: usize, y: isize| t[y.clamp(0, h as isize - 1) as usize * w + x] as u32;
    for x in 0..w {
        let mut sum: u32 = (-(r as isize)..=r as isize).map(|k| column(&tmp, x, k)).sum();
        for y in 0..h {
            out[y * w + x] = ((sum + n / 2) / n) as u8;
            sum = sum + column(&tmp, x, y as isize + r as isize + 1) - column(&tmp, x, y as isize - r as isize);
        }
    }
    out
}

/// Alpha after the feather setting: two box passes approximate a Gaussian.
pub fn feather_alpha(alpha: &[u8], w: u32, h: u32, feather: f32) -> Vec<u8> {
    let r = feather_radius(w, h, feather) as usize;
    if r == 0 {
        return alpha.to_vec();
    }
    let once = box_blur(alpha, w as usize, h as usize, r);
    box_blur(&once, w as usize, h as usize, r)
}

/// The edited glyph: cut-out colour where the cut-out has pixels, source
/// colour where the mask brings them back, and the (feathered) mask as alpha.
/// `auto` and `src` must have the same size as `alpha`'s glyph.
pub fn compose(auto: &RgbaImage, src: &RgbaImage, alpha: &[u8], feather: f32) -> RgbaImage {
    let (w, h) = auto.dimensions();
    let eff = feather_alpha(alpha, w, h, feather);
    let mut out = RgbaImage::new(w, h);
    for (i, px) in out.pixels_mut().enumerate() {
        let (x, y) = (i as u32 % w, i as u32 / w);
        let ap = auto.get_pixel(x, y).0;
        let sp = src.get_pixel(x, y).0;
        let base = if ap[3] > 0 { ap } else if sp[3] > 0 { sp } else { ap };
        *px = image::Rgba([base[0], base[1], base[2], eff[i]]);
    }
    out
}

pub fn mask_png(alpha: &[u8], w: u32, h: u32) -> Result<Vec<u8>, String> {
    let mut png = Vec::new();
    PngEncoder::new(&mut png)
        .write_image(alpha, w, h, ExtendedColorType::L8)
        .map_err(|e| e.to_string())?;
    Ok(png)
}

/// Decodes a mask written by [`mask_png`]; None for anything else.
pub fn mask_from_png(bytes: &[u8]) -> Option<(u32, u32, Vec<u8>)> {
    let g: GrayImage = image::load_from_memory_with_format(bytes, image::ImageFormat::Png).ok()?.into_luma8();
    let (w, h) = g.dimensions();
    Some((w, h, g.into_raw()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::Rgba;

    /// White 64x64 with a red 20x20 square at (10,10) and a blue 6x6 dot at (50,50).
    fn scene() -> RgbaImage {
        let mut img = RgbaImage::from_pixel(64, 64, Rgba([255, 255, 255, 255]));
        for y in 10..30 {
            for x in 10..30 {
                img.put_pixel(x, y, Rgba([220, 30, 30, 255]));
            }
        }
        for y in 50..56 {
            for x in 50..56 {
                img.put_pixel(x, y, Rgba([30, 30, 220, 255]));
            }
        }
        img
    }

    fn opaque(img: &RgbaImage) -> Vec<u8> {
        img.pixels().map(|p| p.0[3]).collect()
    }

    fn at(a: &[u8], x: u32, y: u32) -> u8 {
        a[(y * 64 + x) as usize]
    }

    #[test]
    fn flood_erases_the_connected_background_only() {
        let src = scene();
        let mut a = opaque(&src);
        let r = flood_erase(&mut a, &src, (0, 0), 0.10).expect("background changed");
        assert_eq!(at(&a, 0, 0), 0);
        assert_eq!(at(&a, 63, 0), 0, "white reaches the far corner");
        assert_eq!(at(&a, 15, 15), 255, "red square is not white");
        assert_eq!(at(&a, 53, 53), 255, "blue dot is far from white, not reached");
        assert!(r.x1 == 64 && r.y1 == 64);
    }

    #[test]
    fn flood_tolerance_zero_takes_one_colour_only() {
        let src = scene();
        let mut a = opaque(&src);
        flood_erase(&mut a, &src, (53, 53), 0.0).expect("blue changed");
        assert_eq!(at(&a, 52, 52), 0, "same colour erased");
        assert_eq!(at(&a, 0, 0), 255, "white kept");
        assert!(flood_erase(&mut a, &src, (0, 0), 0.0).is_some());
        assert_eq!(at(&a, 0, 0), 0);
        assert_eq!(at(&a, 15, 15), 255, "square kept with zero tolerance on white");
    }

    #[test]
    fn flood_ignores_transparent_seed_and_bad_input() {
        let src = scene();
        let mut a = opaque(&src);
        a[0] = 0;
        assert!(flood_erase(&mut a, &src, (0, 0), 0.1).is_none(), "seed already transparent");
        assert!(flood_erase(&mut a, &src, (64, 0), 0.1).is_none(), "seed outside");
        assert!(flood_erase(&mut a[..10], &src, (5, 5), 0.1).is_none(), "wrong mask size");
    }

    #[test]
    fn stroke_erases_inside_radius_and_restore_brings_source_back() {
        let src = scene();
        let mut a = opaque(&src);
        let r = stroke(&mut a, &src, &[(12.0, 12.0)], 4.0, false).expect("erase");
        assert_eq!(at(&a, 12, 12), 0, "centre erased");
        assert_eq!(at(&a, 30, 30), 255, "far pixel untouched");
        assert!(r.x0 <= 8 && r.x1 >= 17);
        // erase the whole square, then restore the middle of it
        stroke(&mut a, &src, &[(20.0, 20.0)], 30.0, false).unwrap();
        assert_eq!(at(&a, 15, 15), 0);
        let before_restore = a.clone();
        let rect = stroke(&mut a, &src, &[(20.0, 20.0)], 3.0, true).unwrap();
        assert_eq!(at(&a, 20, 20), 255, "restored from source alpha");
        assert_eq!(at(&a, 15, 15), 0, "outside the small brush nothing comes back");
        for y in 0..64u32 {
            for x in 0..64u32 {
                let inside = x >= rect.x0 && x < rect.x1 && y >= rect.y0 && y < rect.y1;
                if !inside {
                    assert_eq!(at(&a, x, y), at(&before_restore, x, y), "pixel outside the reported rect changed");
                }
            }
        }
    }

    #[test]
    fn stroke_is_not_darker_on_overlap() {
        let src = scene();
        let mut one = opaque(&src);
        let mut two = opaque(&src);
        stroke(&mut one, &src, &[(20.0, 20.0)], 5.0, false).unwrap();
        stroke(&mut two, &src, &[(20.0, 20.0), (20.0, 20.0)], 5.0, false).unwrap();
        assert_eq!(one, two, "a stamp repeated at one point changes nothing more");
    }

    #[test]
    fn patch_round_trip_undo_and_redo() {
        let src = scene();
        let mut a = opaque(&src);
        let before = a.clone();
        let r = flood_erase(&mut a, &src, (0, 0), 0.1).unwrap();
        let after = a.clone();
        let mut p = take_patch(&before, 64, r);
        swap_patch(&mut a, 64, &mut p); // undo
        assert_eq!(a, before);
        swap_patch(&mut a, 64, &mut p); // redo
        assert_eq!(a, after);
    }

    #[test]
    fn feather_softens_edges_and_keeps_the_interior() {
        let src = scene();
        let mut a = opaque(&src);
        flood_erase(&mut a, &src, (0, 0), 0.1).unwrap();
        assert_eq!(feather_alpha(&a, 64, 64, 0.0), a, "zero feather is identity");
        let f = feather_alpha(&a, 64, 64, 1.0);
        assert!(f.iter().any(|&v| v > 0 && v < 255), "edge pixels become partial");
        assert_eq!(at(&f, 20, 20), 255, "deep interior of the square stays opaque");
        assert_eq!(at(&f, 0, 0), 0, "background stays transparent");
    }

    #[test]
    fn compose_takes_source_colour_where_cutout_is_empty() {
        let src = scene();
        let mut auto = src.clone();
        for y in 0..64 {
            for x in 0..64 {
                if x < 32 {
                    auto.get_pixel_mut(x, y).0[3] = 0; // left half cut out
                }
            }
        }
        let alpha = vec![255u8; 64 * 64];
        let out = compose(&auto, &src, &alpha, 0.0);
        assert_eq!(out.get_pixel(0, 0).0, [255, 255, 255, 255], "restored from source");
        assert_eq!(out.get_pixel(15, 15).0, [220, 30, 30, 255]);
    }

    #[test]
    fn mask_png_round_trip() {
        let a: Vec<u8> = (0..64 * 64).map(|i| (i % 251) as u8).collect();
        let png = mask_png(&a, 64, 64).unwrap();
        let (w, h, back) = mask_from_png(&png).expect("decodes");
        assert_eq!((w, h), (64, 64));
        assert_eq!(back, a);
        assert!(mask_from_png(b"not png").is_none());
    }

    #[test]
    fn saved_edit_flows_through_the_cut_out_cache() {
        use crate::batch::{isolate_base, isolate_cached};
        use crate::cutcache;
        use crate::segment::SegmentOptions;
        let dir = tempfile::tempdir().unwrap();
        let src = scene();
        let seg = SegmentOptions::default();
        let (auto, key) = isolate_base(&src, Some(dir.path()), &seg, None, false).unwrap();
        let (w, h) = auto.glyph.dimensions();
        assert!(w > 4 && h > 4, "glyph found");
        let before: Vec<u8> = auto.glyph.pixels().map(|p| p.0[3]).collect();
        // erase the left half of the glyph in the mask
        let mut alpha = before.clone();
        for y in 0..h {
            for x in 0..w / 2 {
                alpha[(y * w + x) as usize] = 0;
            }
        }
        cutcache::store_edit(dir.path(), &key, &cutcache::EditFile { w, h, alpha: alpha.clone(), feather: 0.0 }).unwrap();
        // the pipeline's cut-out (what compose and batch read) carries the edit
        let edited = isolate_cached(&src, Some(dir.path()), &seg, None, false).unwrap();
        assert_eq!(edited.glyph.pixels().map(|p| p.0[3]).collect::<Vec<_>>(), alpha);
        assert!(edited.notes.iter().any(|n| n == crate::batch::NOTE_EDIT_APPLIED), "applied edit is noted");
        assert_eq!(crate::batch::cut_key(&src, &seg, None, false), key, "lookup key matches the cache key");
        assert!(cutcache::has_edit(dir.path(), &key));
        // the automatic cut-out underneath is unchanged
        let (again, _) = isolate_base(&src, Some(dir.path()), &seg, None, false).unwrap();
        assert_eq!(again.glyph.pixels().map(|p| p.0[3]).collect::<Vec<_>>(), before);
        // clearing the edit gives the automatic cut-out back
        cutcache::clear_edit(dir.path(), &key).unwrap();
        let back = isolate_cached(&src, Some(dir.path()), &seg, None, false).unwrap();
        assert_eq!(back.glyph.pixels().map(|p| p.0[3]).collect::<Vec<_>>(), before);
        assert!(!back.notes.iter().any(|n| n == crate::batch::NOTE_EDIT_APPLIED), "no note after clear");
        assert!(!cutcache::has_edit(dir.path(), &key));
        assert!(cutcache::load_edit(dir.path(), &key).is_none());
    }
}
