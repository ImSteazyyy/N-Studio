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

/// Non-calendar neutral tile: its background is a plain neutral grey (the plate,
/// seed_spread = 0 < 45), and a white bar runs off the top and bottom edges as artwork.
fn plain_tile(n: u32) -> RgbaImage {
    rounded_with_art(n, |x, _| if (n * 2 / 5..n * 3 / 5).contains(&x) { [250, 250, 250] } else { [130, 130, 130] })
}

/// Chromatic tile: its background is saturated blue-grey ([120, 150, 180], seed_spread = 60 >= 45),
/// which production intentionally preserves (like saturated frames/tiles such as Getir) instead of
/// stripping it as a neutral plate.
fn chromatic_tile(n: u32) -> RgbaImage {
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

#[test]
fn calendar_dark_day_stays_readable_on_uniform_dark_plate() {
    let cal = plate_alpha(&calendar_page(128), 256);
    // 1) Plate outside the day/header stays the uniform dark plate [0,0,0,0x66] (alpha ~102)
    let plate_px = cal.get_pixel(52, 160);
    assert!(
        (plate_px[3] as i32 - 0x66).abs() <= 1 && plate_px[0] <= 2 && plate_px[1] <= 2 && plate_px[2] <= 2,
        "calendar plate must match uniform dark 0x66 plate, got {:?}",
        plate_px
    );
    // 2) Dark neutral day glyph in the centre is lifted to a readable neutral grey
    let day_px = cal.get_pixel(128, 150);
    let day_lum = (day_px[0] as f32 + day_px[1] as f32 + day_px[2] as f32) / 3.0;
    let day_spread = day_px[0].max(day_px[1]).max(day_px[2]) - day_px[0].min(day_px[1]).min(day_px[2]);
    assert!(day_px[3] >= 240, "day glyph alpha lost: {:?}", day_px);
    assert!(day_lum >= 140.0, "dark day glyph too dim on dark plate: {:?} (lum {day_lum:.1})", day_px);
    assert!(day_spread <= 12, "day glyph should remain neutral grey: {:?}", day_px);
    // 3) Saturated red header band keeps its red hue without desaturation
    let red_px = cal.get_pixel(128, 36);
    assert!(
        red_px[3] >= 240 && red_px[0] >= 180 && red_px[0] > red_px[1] + 100 && red_px[0] > red_px[2] + 100,
        "red header colour altered: {:?}",
        red_px
    );
}

#[test]
fn chromatic_tile_preserves_saturated_background() {
    let cal = plate_alpha(&calendar_page(128), 192);
    let chrom = plate_alpha(&chromatic_tile(128), 192);
    // 1) Inside the chromatic tile body (left of the white bar), the saturated blue-grey
    // background (seed_spread = 60 >= 45) must stay opaque and keep its blue hue.
    let body_px = chrom.get_pixel(40, 96);
    assert!(
        body_px[3] >= 240 && body_px[2] > body_px[0] + 25,
        "chromatic tile background was stripped or desaturated: {:?}",
        body_px
    );
    // 2) Outside the rounded corners (where the tile does not cover), the uniform 0x66 dark
    // plate still appears and matches the calendar plate within 1/255 (excluding the 1-2 px
    // anti-aliased edge of the blue tile itself).
    let mut plate_px = 0usize;
    let mut worst = 0i32;
    for (a, b) in cal.pixels().zip(chrom.pixels()) {
        if (99..=105).contains(&a[3])
            && (99..=105).contains(&b[3])
            && b[0] <= 2
            && b[1] <= 2
            && b[2] <= 2
        {
            plate_px += 1;
            for k in 0..4 {
                worst = worst.max((a[k] as i32 - b[k] as i32).abs());
            }
        }
    }
    assert!(plate_px >= 500, "expected uniform 0x66 plate in outer corners, got {plate_px} px");
    assert!(worst <= 1, "outer corner plate differs from calendar plate by {worst}/255");
}
