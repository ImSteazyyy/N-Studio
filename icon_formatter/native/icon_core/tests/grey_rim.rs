//! A light 1-2 px rim along the top of a source tile must not survive as a grey line
//! in the output. Synthetic icons only.
use icon_core::lucent::{render, LucentParams};
use icon_core::segment::{isolate, SegmentOptions};
use image::{Rgba, RgbaImage};

/// Rounded dark tile with a 2 px light rim along the top edge and a white centre bar.
fn tile_with_top_rim(n: u32) -> RgbaImage {
    let mut img = RgbaImage::new(n, n);
    let r = n as f32 * 0.22;
    let m = n as f32;
    for y in 0..n {
        for x in 0..n {
            let (fx, fy) = (x as f32 + 0.5, y as f32 + 0.5);
            let (dx, dy) = ((r - fx).max(fx - (m - r)).max(0.0), (r - fy).max(fy - (m - r)).max(0.0));
            if dx * dx + dy * dy > r * r {
                continue;
            }
            let bar = (m * 0.42..m * 0.58).contains(&fx);
            let c = if y < 2 {
                [228, 228, 228]
            } else if bar {
                [250, 250, 250]
            } else {
                [60, 64, 80]
            };
            img.put_pixel(x, y, Rgba([c[0], c[1], c[2], 255]));
        }
    }
    img
}

/// Luminance of the opaque part of a canvas row, compared with rows well inside the tile.
fn row_lum(img: &RgbaImage, y: u32) -> Option<f32> {
    let (w, _) = img.dimensions();
    let px: Vec<_> = (w / 4..w - w / 4).map(|x| *img.get_pixel(x, y)).filter(|p| p[3] >= 250).collect();
    if px.len() < (w / 2) as usize / 2 {
        return None;
    }
    let sum: f32 = px.iter().map(|p| 0.3 * p[0] as f32 + 0.59 * p[1] as f32 + 0.11 * p[2] as f32).sum();
    Some(sum / px.len() as f32)
}

#[test]
fn light_top_rim_leaves_no_grey_line() {
    for size in [192u32, 256, 512] {
        let src = tile_with_top_rim(128);
        let res = isolate(&src, &SegmentOptions::default());
        let out = render(&src, &res.glyph, res.bbox, size, &LucentParams::dark()).image;
        let inner = (4..7).filter_map(|y| row_lum(&out, y)).sum::<f32>() / 3.0;
        for y in 0..3 {
            if let Some(l) = row_lum(&out, y) {
                assert!((l - inner).abs() <= 20.0, "size {size}: row {y} lum {l:.0} vs inside {inner:.0}");
            }
        }
    }
}
