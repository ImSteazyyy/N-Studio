//! Calendar-like tile: the plate (canvas alpha) must not depend on the page's art. A calendar
//! page and a plain tile of the same shape get the same alpha within 5/255. Synthetic only.
use icon_core::lucent::{render, LucentParams};
use icon_core::segment::{isolate, SegmentOptions};
use image::{Rgba, RgbaImage};

/// Rounded tile of the given shape; `art` paints the content inside it.
fn rounded_with_art(n: u32, art: impl Fn(u32, u32) -> [u8; 3]) -> RgbaImage {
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
            let c = art(x, y);
            img.put_pixel(x, y, Rgba([c[0], c[1], c[2], 255]));
        }
    }
    img
}

/// Calendar page: white sheet, red header band across the top, a dark day block in the middle.
fn calendar_page(n: u32) -> RgbaImage {
    rounded_with_art(n, |x, y| {
        if y < n / 4 {
            [220, 40, 40]
        } else if (n * 2 / 5..n * 3 / 5).contains(&x) && (n * 9 / 20..n * 3 / 4).contains(&y) {
            [30, 30, 30]
        } else {
            [250, 250, 250]
        }
    })
}

/// Non-calendar tile: its background is a plain colour (the plate), and a white bar runs off
/// the top and bottom edges as artwork.
fn plain_tile(n: u32) -> RgbaImage {
    rounded_with_art(n, |x, _| if (n * 2 / 5..n * 3 / 5).contains(&x) { [250, 250, 250] } else { [120, 150, 180] })
}

fn plate_alpha(src: &RgbaImage, size: u32) -> RgbaImage {
    let res = isolate(src, &SegmentOptions::default());
    render(src, &res.glyph, res.bbox, size, &LucentParams::dark()).image
}

#[test]
fn calendar_plate_matches_plain_tile_plate() {
    for size in [192u32, 256] {
        let cal = plate_alpha(&calendar_page(128), size);
        let plain = plate_alpha(&plain_tile(128), size);
        assert_eq!(cal.dimensions(), plain.dimensions());
        // plate-only pixels (no artwork): the same RGBA in both icons, within 1 level
        let mut worst = 0i32;
        let mut plate_px = 0usize;
        for (a, b) in cal.pixels().zip(plain.pixels()) {
            if (99..=105).contains(&a[3]) && (99..=105).contains(&b[3]) {
                plate_px += 1;
                for k in 0..4 {
                    worst = worst.max((a[k] as i32 - b[k] as i32).abs());
                }
            }
        }
        assert!(plate_px > size as usize * 10, "size {size}: too few plate pixels ({plate_px})");
        assert!(worst <= 1, "size {size}: calendar plate differs from plain tile by {worst}/255");
    }
}
