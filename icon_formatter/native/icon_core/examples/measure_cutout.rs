//! Measures the cut-out on 24 synthetic hard icons: classic flood fill, local AI
//! (U2-Net-p through tract) and Automatic (classic on flat backgrounds, AI only on
//! busy ones). Every icon is generated in code, so its glyph mask is known exactly.
//!
//! Run (release, needs the model file):
//!   MODEL=D:/Claude/perf-test/onnx/u2netp.onnx cargo run --release --example measure_cutout
//! Output (outside the repo): contact_sheet.png and results.csv in OUT_DIR
//! (default D:/Claude/perf-test/ai-measure).

use icon_core::ai::{self, AiOptions, Model, ModelKind};
use icon_core::batch::{isolate_auto, mask_quality, MaskQuality};
use icon_core::segment::{decontaminate_edges, isolate, SegmentMode, SegmentOptions, SegmentResult};
use image::imageops::{self, FilterType};
use image::{Rgba, RgbaImage};
use std::cell::Cell;
use std::path::Path;
use std::time::Instant;

const S: u32 = 256;
const CELL: u32 = 192;
const SS: u32 = 4; // supersampling per axis

#[derive(Clone, Copy, Debug)]
enum Shape {
    Disc,
    Ring,
    Star,
    Bolt,
    Thin,
    Bars,
}

#[derive(Clone, Copy, Debug)]
enum Bg {
    NoiseGradient,
    Stripes,
    Checker,
    LightOnLight,
}

struct Case {
    id: usize,
    shape: Shape,
    bg: Bg,
    shadow: bool,
    tile: bool,
    ink: [u8; 3],
}

impl Case {
    fn label(&self) -> String {
        format!("{:02}-{:?}-{:?}{}{}", self.id, self.shape, self.bg, if self.shadow { "-shadow" } else { "" }, if self.tile { "-tile" } else { "" })
    }
}

const SHAPES: [Shape; 6] = [Shape::Disc, Shape::Ring, Shape::Star, Shape::Bolt, Shape::Thin, Shape::Bars];
const BGS: [Bg; 4] = [Bg::NoiseGradient, Bg::Stripes, Bg::Checker, Bg::LightOnLight];

fn cases() -> Vec<Case> {
    (0..24)
        .map(|i| {
            let bg = BGS[i / 6];
            let ink = match bg {
                Bg::NoiseGradient => [250, 250, 250],
                Bg::Stripes => [20, 20, 40],
                Bg::Checker => [255, 235, 40],
                Bg::LightOnLight => [255, 255, 255],
            };
            Case { id: i, shape: SHAPES[i % 6], bg, shadow: i % 2 == 1, tile: i % 3 == 2, ink }
        })
        .collect()
}

const STAR_RATIO: f32 = 0.13;
const BOLT: [(f32, f32); 7] = [(-0.05, -0.30), (0.18, -0.30), (0.04, -0.04), (0.20, -0.04), (-0.08, 0.30), (-0.02, 0.05), (-0.20, 0.05)];

fn point_in_poly(u: f32, v: f32, poly: &[(f32, f32)]) -> bool {
    let mut inside = false;
    let mut j = poly.len() - 1;
    for i in 0..poly.len() {
        let (xi, yi) = poly[i];
        let (xj, yj) = poly[j];
        if (yi > v) != (yj > v) && u < (xj - xi) * (v - yi) / (yj - yi) + xi {
            inside = !inside;
        }
        j = i;
    }
    inside
}

fn star_poly() -> Vec<(f32, f32)> {
    (0..10)
        .map(|k| {
            let a = -std::f32::consts::FRAC_PI_2 + k as f32 * std::f32::consts::PI / 5.0;
            let r = if k % 2 == 0 { 0.31 } else { STAR_RATIO };
            (r * a.cos(), r * a.sin())
        })
        .collect()
}

fn seg_dist(u: f32, v: f32, a: (f32, f32), b: (f32, f32)) -> f32 {
    let (dx, dy) = (b.0 - a.0, b.1 - a.1);
    let t = (((u - a.0) * dx + (v - a.1) * dy) / (dx * dx + dy * dy)).clamp(0.0, 1.0);
    let (px, py) = (a.0 + t * dx - u, a.1 + t * dy - v);
    (px * px + py * py).sqrt()
}

fn glyph_inside(shape: Shape, u: f32, v: f32, star: &[(f32, f32)]) -> bool {
    match shape {
        Shape::Disc => u * u + v * v < 0.30 * 0.30,
        Shape::Ring => {
            let r2 = u * u + v * v;
            r2 > 0.20 * 0.20 && r2 < 0.30 * 0.30
        }
        Shape::Star => point_in_poly(u, v, star),
        Shape::Bolt => point_in_poly(u, v, &BOLT),
        // a polyline stroke about 6 px wide on a 256 canvas
        Shape::Thin => {
            let p = [(-0.25, -0.25), (0.25, -0.25), (-0.25, 0.25), (0.25, 0.25)];
            p.windows(2).any(|w| seg_dist(u, v, w[0], w[1]) < 0.012)
        }
        Shape::Bars => (u.abs() < 0.07 && v.abs() < 0.30) || (v.abs() < 0.07 && u.abs() < 0.30),
    }
}

fn tile_inside(u: f32, v: f32) -> bool {
    let (qx, qy) = ((u.abs() - 0.30).max(0.0), (v.abs() - 0.30).max(0.0));
    u.abs() <= 0.46 && v.abs() <= 0.46 && (qx * qx + qy * qy).sqrt() <= 0.16
}

/// Supersampled coverage of `inside` at pixel (x, y), in 0..1.
fn coverage(x: u32, y: u32, inside: impl Fn(f32, f32) -> bool) -> f32 {
    let mut hit = 0u32;
    for j in 0..SS {
        for i in 0..SS {
            let sx = x as f32 + (i as f32 + 0.5) / SS as f32;
            let sy = y as f32 + (j as f32 + 0.5) / SS as f32;
            hit += inside((sx - S as f32 / 2.0) / S as f32, (sy - S as f32 / 2.0) / S as f32) as u32;
        }
    }
    hit as f32 / (SS * SS) as f32
}

fn hash01(x: u32, y: u32, c: u32) -> f32 {
    let mut h = x.wrapping_mul(0x9E37_79B1) ^ y.wrapping_mul(0x85EB_CA77) ^ c.wrapping_mul(0xC2B2_AE3D);
    h ^= h >> 15;
    h = h.wrapping_mul(0x2C1B_3C6D);
    h ^= h >> 12;
    h = h.wrapping_mul(0x297A_2D39);
    h ^= h >> 15;
    h as f32 / u32::MAX as f32
}

fn background(bg: Bg, x: u32, y: u32) -> [f32; 3] {
    let noise = |c: u32, amp: f32| (hash01(x, y, c) - 0.5) * 2.0 * amp;
    match bg {
        Bg::NoiseGradient => {
            let t = (x + y) as f32 / (2.0 * S as f32);
            let a = [60.0, 90.0, 200.0];
            let b = [230.0, 120.0, 60.0];
            [0, 1, 2].map(|c| a[c] + (b[c] - a[c]) * t + noise(c as u32, 40.0))
        }
        Bg::Stripes => {
            let base = if ((x + y) / 18) % 2 == 0 { [200.0, 50.0, 50.0] } else { [240.0, 200.0, 60.0] };
            [0, 1, 2].map(|c| base[c] + noise(c as u32, 12.0))
        }
        Bg::Checker => {
            let base = if (x / 24 + y / 24) % 2 == 0 { [25.0, 25.0, 25.0] } else { [140.0, 140.0, 150.0] };
            [0, 1, 2].map(|c| base[c] + noise(c as u32, 6.0))
        }
        Bg::LightOnLight => {
            let g = y as f32 / S as f32 * 8.0;
            [0, 1, 2].map(|c| [245.0, 235.0, 190.0][c] + g + noise(c as u32, 6.0))
        }
    }
}

fn blur(src: &[f32], r: i32) -> Vec<f32> {
    let n = S as i32;
    let pass = |input: &[f32], horizontal: bool| -> Vec<f32> {
        let mut out = vec![0f32; input.len()];
        for y in 0..n {
            for x in 0..n {
                let (mut sum, mut cnt) = (0f32, 0f32);
                for k in -r..=r {
                    let (xx, yy) = if horizontal { (x + k, y) } else { (x, y + k) };
                    if xx >= 0 && xx < n && yy >= 0 && yy < n {
                        sum += input[(yy * n + xx) as usize];
                        cnt += 1.0;
                    }
                }
                out[(y * n + x) as usize] = sum / cnt;
            }
        }
        out
    };
    pass(&pass(src, true), false)
}

fn shift(src: &[f32], dx: i32, dy: i32) -> Vec<f32> {
    let n = S as i32;
    let mut out = vec![0f32; src.len()];
    for y in 0..n {
        for x in 0..n {
            let (sx, sy) = (x - dx, y - dy);
            if sx >= 0 && sx < n && sy >= 0 && sy < n {
                out[(y * n + x) as usize] = src[(sy * n + sx) as usize];
            }
        }
    }
    out
}

/// Renders the icon. Returns the input image and the glyph's ground-truth mask.
fn render(c: &Case, star: &[(f32, f32)]) -> (RgbaImage, Vec<bool>) {
    let n = (S * S) as usize;
    let mut glyph = vec![0f32; n];
    for y in 0..S {
        for x in 0..S {
            glyph[(y * S + x) as usize] = coverage(x, y, |u, v| glyph_inside(c.shape, u, v, star));
        }
    }
    let shadow = if c.shadow { blur(&shift(&glyph, 6, 8), 5) } else { vec![0f32; n] };
    let mut img = RgbaImage::new(S, S);
    for y in 0..S {
        for x in 0..S {
            let i = (y * S + x) as usize;
            let tile = if c.tile { coverage(x, y, tile_inside) } else { 1.0 };
            let bg = background(c.bg, x, y);
            let g = glyph[i];
            let sh = 0.5 * shadow[i];
            let px = [0, 1, 2].map(|k| {
                let base = bg[k] * (1.0 - sh);
                base + (c.ink[k] as f32 - base) * g
            });
            let a = (tile * 255.0).round() as u8;
            img.put_pixel(
                x,
                y,
                Rgba([px[0].clamp(0.0, 255.0) as u8, px[1].clamp(0.0, 255.0) as u8, px[2].clamp(0.0, 255.0) as u8, a]),
            );
        }
    }
    let gt = glyph.iter().map(|&g| g >= 0.5).collect();
    (img, gt)
}

struct Score {
    iou: f32,
    edge_err: f32,
    /// glyph pixels that land on the true edge band (for the edge error)
    edge_px: u32,
}

fn score(res: &SegmentResult, gt: &[bool], ink: [u8; 3]) -> (Score, RgbaImage) {
    let sz = res.source_size.0;
    let mut glyph = res.glyph.clone();
    decontaminate_edges(&mut glyph);
    let (x0, y0, _, _) = res.bbox;
    let mut pred = vec![false; (sz * sz) as usize];
    let mut full = RgbaImage::new(sz, sz);
    for (x, y, p) in glyph.enumerate_pixels() {
        let (gx, gy) = (x0 + x, y0 + y);
        if gx < sz && gy < sz {
            pred[(gy * sz + gx) as usize] = p[3] > 127;
            full.put_pixel(gx, gy, *p);
        }
    }
    let (mut inter, mut uni) = (0u32, 0u32);
    for i in 0..gt.len() {
        inter += (gt[i] && pred[i]) as u32;
        uni += (gt[i] || pred[i]) as u32;
    }
    let iou = if uni == 0 { 0.0 } else { inter as f32 / uni as f32 };
    // edge band: ground-truth pixels with a background neighbour, kept by the prediction
    let (mut err, mut cnt) = (0f32, 0u32);
    for y in 1..sz - 1 {
        for x in 1..sz - 1 {
            let i = (y * sz + x) as usize;
            if !(gt[i] && pred[i]) {
                continue;
            }
            let edge = !gt[i - 1] || !gt[i + 1] || !gt[i - sz as usize] || !gt[i + sz as usize];
            if edge {
                let p = full.get_pixel(x, y);
                let e: f32 = (0..3).map(|k| (p[k] as f32 - ink[k] as f32).abs() / 255.0).sum::<f32>() / 3.0;
                err += e;
                cnt += 1;
            }
        }
    }
    let edge_err = if cnt == 0 { f32::NAN } else { err / cnt as f32 };
    (Score { iou, edge_err, edge_px: cnt }, full)
}

fn over_checker(img: &RgbaImage) -> RgbaImage {
    let mut out = RgbaImage::new(S, S);
    for (x, y, p) in out.enumerate_pixels_mut() {
        let g = if (x / 16 + y / 16) % 2 == 0 { 200u8 } else { 235u8 };
        let src = img.get_pixel(x, y);
        let t = src[3] as f32 / 255.0;
        let mix = |c: u8| (c as f32 * t + g as f32 * (1.0 - t)).round() as u8;
        *p = Rgba([mix(src[0]), mix(src[1]), mix(src[2]), 255]);
    }
    out
}

fn thumb(img: &RgbaImage) -> RgbaImage {
    imageops::resize(img, CELL, CELL, FilterType::Triangle)
}


// ---- pixel-art cases (synthetic, hard edges; copy of the crate's test generator) ----
pub const OUTLINE: [u8; 3] = [8, 8, 14];
const BODY: [u8; 3] = [60, 30, 90];
const CYAN: [u8; 3] = [60, 220, 230];
const PINK: [u8; 3] = [250, 120, 190];
const WHITE: [u8; 3] = [255, 255, 255];
const CLOUD: [u8; 3] = [225, 232, 242];

/// Synthetic pixel-art mascot (dark body, 2-cell near-black outline, cyan and pink ears with
/// white top-left highlights, a cloud and sparks), drawn on `logical` cells of `scale` px each,
/// hard edges only. Returns the image, the glyph mask and the outline mask, per output pixel.
pub fn pixel_sprite(bg: [u8; 3], logical: u32, scale: u32) -> (RgbaImage, Vec<bool>, Vec<bool>) {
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


/// Pixel-art stand-ins on three flat backgrounds: (label, image, glyph mask, outline mask, ink).
fn pixel_cases() -> Vec<(String, RgbaImage, Vec<bool>, Vec<bool>, [u8; 3])> {
    let mut v = Vec::new();
    for (name, bg) in [("pixel-black", [0u8, 0, 0]), ("pixel-nearblack", [14, 14, 20]), ("pixel-white", [255, 255, 255])] {
        let (img, gt, outline) = pixel_sprite(bg, 96, 4);
        v.push((name.to_string(), img, gt, outline, [8, 8, 14]));
    }
    v
}

/// Outline pixels of a cut-out that are opaque (the outline kept count).
fn outline_kept(res: &SegmentResult, outline: &[bool]) -> (usize, usize) {
    let mask = icon_core::batch::full_mask(res);
    let kept = outline.iter().zip(&mask).filter(|(o, m)| **o && **m).count();
    (kept, outline.iter().filter(|o| **o).count())
}

fn main() {
    let model_path = std::env::var("MODEL").expect("set MODEL to the u2netp.onnx path");
    let out_dir = std::env::var("OUT_DIR").unwrap_or_else(|_| "D:/Claude/perf-test/ai-measure".to_string());
    std::fs::create_dir_all(&out_dir).expect("create OUT_DIR");
    let model: Model = Model::load(Path::new(&model_path), ModelKind::U2netp).expect("load model");
    let star = star_poly();
    let list = cases();
    let mut sheet = RgbaImage::new(5 * CELL, list.len() as u32 * CELL);
    let mut csv = String::from("case,shape,background,shadow,tile,method,iou,edge_error,edge_px,ms,method_note,ai_called\n");
    let mut signals = String::from("case,shape,background,cover,sides,thin,contrast,fragmented,degenerate,doubtful\n");
    // [method][case] -> (iou, edge, ms)
    let mut rows: Vec<[(f32, f32, f64); 3]> = Vec::new();
    // per case: did Automatic call the AI, and the Automatic decision note
    let mut auto_called: Vec<(bool, String)> = Vec::new();
    let names = ["classic", "ai", "automatic"];

    for (row, c) in list.iter().enumerate() {
        let (img, gt) = render(c, &star);
        let gt_img = RgbaImage::from_fn(S, S, |x, y| {
            let v = if gt[(y * S + x) as usize] { 255 } else { 0 };
            Rgba([v, v, v, 255])
        });
        let mut results: Vec<(SegmentResult, f64)> = Vec::new();

        let t = Instant::now();
        let classic = isolate(&img, &SegmentOptions { mode: SegmentMode::RemoveBackground, ..SegmentOptions::default() });
        results.push((classic, t.elapsed().as_secs_f64() * 1000.0));

        // the classic cut-out that Automatic judges (default mode), for the signals
        let judged = isolate(&img, &SegmentOptions::default());
        let (q, _): (MaskQuality, Vec<bool>) = mask_quality(&img, &judged);
        signals += &format!(
            "{},{:?},{:?},{:.4},{},{},{:.4},{},{},{}\n",
            c.label(),
            c.shape,
            c.bg,
            q.cover,
            q.sides,
            q.thin,
            q.contrast,
            q.fragmented,
            q.degenerate(),
            q.doubtful()
        );

        let t = Instant::now();
        let ai_seg = ai::isolate_ai(&img, &model, AiOptions::default()).expect("ai").seg;
        results.push((ai_seg, t.elapsed().as_secs_f64() * 1000.0));

        let t = Instant::now();
        let called = Cell::new(false);
        let auto = isolate_auto(&img, &SegmentOptions::default(), &|| {
            called.set(true);
            ai::isolate_ai(&img, &model, AiOptions::default()).map(|r| r.seg)
        });
        auto_called.push((called.get(), auto.notes.last().cloned().unwrap_or_default()));
        results.push((auto, t.elapsed().as_secs_f64() * 1000.0));

        let mut cells = vec![thumb(&over_checker(&img)), thumb(&gt_img)];
        let mut scores = [(0f32, 0f32, 0f64); 3];
        for (m, (res, ms)) in results.iter().enumerate() {
            let (s, full) = score(res, &gt, c.ink);
            scores[m] = (s.iou, s.edge_err, *ms);
            let note = res.notes.last().cloned().unwrap_or_default().replace(',', ";");
            let ai_called = match m {
                0 => false,
                1 => true,
                _ => auto_called[auto_called.len() - 1].0,
            };
            csv += &format!(
                "{},{:?},{:?},{},{},{},{:.4},{:.4},{},{:.1},{},{}\n",
                c.label(),
                c.shape,
                c.bg,
                c.shadow,
                c.tile,
                names[m],
                s.iou,
                s.edge_err,
                s.edge_px,
                ms,
                note,
                ai_called
            );
            cells.push(thumb(&over_checker(&full)));
        }
        for (col, cell) in cells.iter().enumerate() {
            imageops::overlay(&mut sheet, cell, (col as u32 * CELL) as i64, (row as u32 * CELL) as i64);
        }
        rows.push([(scores[0].0, scores[0].1, scores[0].2), (scores[1].0, scores[1].1, scores[1].2), (scores[2].0, scores[2].1, scores[2].2)]);
        println!("{:<34} classic {:.3}  ai {:.3}  auto {:.3}", c.label(), scores[0].0, scores[1].0, scores[2].0);
    }

    // pixel-art stand-ins: same three methods, scored separately below
    let main_rows = rows.len();
    let mut pixel_outline: Vec<(String, (usize, usize), (usize, usize))> = Vec::new();
    for (name, img, gt, outline, ink) in pixel_cases() {
        let classic = isolate(&img, &SegmentOptions { mode: SegmentMode::RemoveBackground, ..SegmentOptions::default() });
        let ai_seg = ai::isolate_ai(&img, &model, AiOptions::default()).expect("ai").seg;
        let called = Cell::new(false);
        let auto = isolate_auto(&img, &SegmentOptions::default(), &|| {
            called.set(true);
            ai::isolate_ai(&img, &model, AiOptions::default()).map(|r| r.seg)
        });
        let mut scores = [(0f32, 0f32, 0f64); 3];
        for (m, res) in [&classic, &ai_seg, &auto].iter().enumerate() {
            let (s, _) = score(*res, &gt, ink);
            scores[m] = (s.iou, s.edge_err, 0.0);
            let note = res.notes.last().cloned().unwrap_or_default().replace(',', ";");
            csv += &format!("{name},Pixel,{},false,false,{},{:.4},{:.4},{},{:.1},{},{}\n", "Flat", names[m], s.iou, s.edge_err, s.edge_px, 0.0, note, m == 2 && called.get());
        }
        pixel_outline.push((name.clone(), outline_kept(&classic, &outline), outline_kept(&auto, &outline)));
        auto_called.push((called.get(), auto.notes.last().cloned().unwrap_or_default()));
        rows.push([(scores[0].0, scores[0].1, 0.0), (scores[1].0, scores[1].1, 0.0), (scores[2].0, scores[2].1, 0.0)]);
        println!("{name:<34} classic {:.3}  ai {:.3}  auto {:.3}  outline classic {:?} auto {:?}", scores[0].0, scores[1].0, scores[2].0, outline_kept(&classic, &outline), outline_kept(&auto, &outline));
    }
    let mean = |slice: &[[(f32, f32, f64); 3]], m: usize| slice.iter().map(|r| r[m].0).sum::<f32>() / slice.len() as f32;
    println!("mean IoU over the 24 original icons: classic {:.3} ai {:.3} automatic {:.3}", mean(&rows[..main_rows], 0), mean(&rows[..main_rows], 1), mean(&rows[..main_rows], 2));
    println!("mean IoU over all {} icons: classic {:.3} ai {:.3} automatic {:.3}", rows.len(), mean(&rows, 0), mean(&rows, 1), mean(&rows, 2));
    for (name, c, a) in &pixel_outline {
        println!("outline kept {name}: classic {}/{}  automatic {}/{}", c.0, c.1, a.0, a.1);
    }

    std::fs::write(format!("{out_dir}/results.csv"), csv).expect("write csv");
    std::fs::write(format!("{out_dir}/signals.csv"), signals).expect("write signals");
    sheet.save(format!("{out_dir}/contact_sheet.png")).expect("write sheet");

    println!("\nmethod     mean IoU  mean edge err  mean ms/icon");
    for m in 0..3 {
        let n = rows.len() as f32;
        let iou = rows.iter().map(|r| r[m].0).sum::<f32>() / n;
        let edge: Vec<f32> = rows.iter().map(|r| r[m].1).filter(|e| !e.is_nan()).collect();
        let edge_mean = edge.iter().sum::<f32>() / edge.len().max(1) as f32;
        let ms = rows.iter().map(|r| r[m].2).sum::<f64>() / rows.len() as f64;
        println!("{:<10} {:.3}     {:.3}          {:.0}", names[m], iou, edge_mean, ms);
    }
    let oracle = rows.iter().map(|r| r[0].0.max(r[1].0)).sum::<f32>() / rows.len() as f32;
    let ai_calls = auto_called.iter().filter(|(c, _)| *c).count();
    println!("best of classic/ai per icon (oracle): {oracle:.3}");
    println!("automatic called the AI on {ai_calls} of {} icons", auto_called.len());

    println!("\nper background (IoU classic / ai / automatic; AI calls; mean ms automatic):");
    for bg in BGS {
        let idx: Vec<usize> = (0..list.len()).filter(|&i| list[i].bg.is_same(&bg)).collect();
        let mean = |m: usize| idx.iter().map(|&i| rows[i][m].0).sum::<f32>() / idx.len() as f32;
        let calls = idx.iter().filter(|&&i| auto_called[i].0).count();
        let ms = idx.iter().map(|&i| rows[i][2].2).sum::<f64>() / idx.len() as f64;
        println!(
            "{:<14} {:.3} / {:.3} / {:.3}   AI {}/{}   {:.0} ms",
            format!("{:?}", bg),
            mean(0),
            mean(1),
            mean(2),
            calls,
            idx.len(),
            ms
        );
    }
    println!("\nper icon Automatic decision:");
    for (c, (called, note)) in list.iter().zip(&auto_called) {
        println!("{:<34} AI {:<5} {}", c.label(), called, note);
    }
    println!("\nwritten: {out_dir}/results.csv, signals.csv and contact_sheet.png");
}

impl Bg {
    fn is_same(&self, other: &Bg) -> bool {
        std::mem::discriminant(self) == std::mem::discriminant(other)
    }
}
