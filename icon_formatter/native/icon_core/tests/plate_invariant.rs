//! One plate per style: every icon of a style shows the same plate pixels wherever its artwork
//! does not cover them. Synthetic icons only: a glyph, a flat tile, a translucent pack tile and
//! a tile with a light rim, dark and light.
use icon_core::lucent::{render, LucentParams};
use icon_core::segment::{isolate, SegmentOptions};
use image::{Rgba, RgbaImage};

fn rounded(n: u32, art: impl Fn(u32, u32) -> Option<[u8; 4]>) -> RgbaImage {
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
            if let Some(c) = art(x, y) {
                img.put_pixel(x, y, Rgba(c));
            }
        }
    }
    img
}

fn bar(n: u32, x: u32, y: u32) -> bool {
    (n * 42 / 100..n * 58 / 100).contains(&x) && (n * 40 / 100..n * 60 / 100).contains(&y)
}

/// Glyph on transparent (a white bar, a rounded mark).
fn glyph_icon(n: u32) -> RgbaImage {
    RgbaImage::from_fn(n, n, |x, y| if bar(n, x, y) { Rgba([250, 250, 250, 255]) } else { Rgba([0, 0, 0, 0]) })
}

/// Flat opaque-background tile with a white bar running off the top and bottom edges.
fn flat_tile(n: u32) -> RgbaImage {
    rounded(n, |x, _| Some(if (n * 42 / 100..n * 58 / 100).contains(&x) { [250, 250, 250, 255] } else { [120, 120, 120, 255] }))
}

/// Pack-style tile: translucent black plate (alpha 140) with a white bar.
fn pack_tile(n: u32) -> RgbaImage {
    rounded(n, |x, y| Some(if bar(n, x, y) { [250, 250, 250, 255] } else { [0, 0, 0, 140] }))
}

/// Flat tile with a light rim along its edge.
fn rimmed_tile(n: u32) -> RgbaImage {
    let m = n as f32;
    rounded(n, |x, y| {
        let edge = (x as f32) < 3.0 || (y as f32) < 3.0 || x as f32 > m - 4.0 || y as f32 > m - 4.0;
        Some(if edge { [235, 235, 240, 255] } else if bar(n, x, y) { [250, 250, 250, 255] } else { [40, 90, 160, 255] })
    })
}

fn render_icon(src: &RgbaImage, lp: &LucentParams) -> RgbaImage {
    let r = isolate(src, &SegmentOptions::default());
    render(src, &r.glyph, r.bbox, 256, lp).image
}

/// Pixels that are plate in `img` (alpha within 2 of `plate_a`, the style's plate).
fn plate_only(img: &RgbaImage, plate_a: u8) -> Vec<(u32, u32)> {
    img.enumerate_pixels().filter(|(_, _, q)| (q[3] as i32 - plate_a as i32).abs() <= 2).map(|(x, y, _)| (x, y)).collect()
}

fn check(lp: &LucentParams, plate_a: u8, exclude_glyph_shadow_band: bool) {
    let n = 192;
    let icons = [
        ("glyph", glyph_icon(n)),
        ("flat tile", flat_tile(n)),
        ("pack tile", pack_tile(n)),
        ("rimmed tile", rimmed_tile(n)),
    ];
    let outs: Vec<(&str, RgbaImage)> = icons.iter().map(|(name, src)| (*name, render_icon(src, lp))).collect();
    // reference: the glyph's plate, where no artwork is (and, on light plates, outside the
    // intentional local glyph_shadow band around the opaque white glyph bbox + blur radius)
    let (ref_name, reference) = &outs[0];
    let (mut gx0, mut gy0, mut gx1, mut gy1) = (reference.width(), reference.height(), 0u32, 0u32);
    for (x, y, q) in reference.enumerate_pixels() {
        if q[3] >= 245 {
            gx0 = gx0.min(x);
            gy0 = gy0.min(y);
            gx1 = gx1.max(x + 1);
            gy1 = gy1.max(y + 1);
        }
    }
    // glyph_shadow uses gaussian_blur with sigma = 0.022 * 256 ≈ 5.6 px (~18 px 3-sigma reach)
    // and +3 px downward offset; 24 px padding cleanly excludes the local shadow halo.
    let pad = 24u32;
    let in_shadow_band = |x: u32, y: u32| {
        gx1 > gx0
            && x >= gx0.saturating_sub(pad)
            && x < (gx1 + pad)
            && y >= gy0.saturating_sub(pad)
            && y < (gy1 + pad + 4)
    };
    let spots: Vec<(u32, u32)> = plate_only(reference, plate_a)
        .into_iter()
        .filter(|&(x, y)| !exclude_glyph_shadow_band || !in_shadow_band(x, y))
        .collect();
    assert!(spots.len() > 1000, "{ref_name}: plate too small ({})", spots.len());
    for (name, out) in &outs[1..] {
        let mut worst = 0i32;
        let mut counted = 0usize;
        for &(x, y) in &spots {
            let (a, b) = (reference.get_pixel(x, y).0, out.get_pixel(x, y).0);
            if (out.get_pixel(x, y)[3] as i32 - plate_a as i32).abs() <= 2 {
                counted += 1;
                for k in 0..4 {
                    worst = worst.max((a[k] as i32 - b[k] as i32).abs());
                }
            }
        }
        assert!(counted > 1000, "{name}: plate too small ({counted})");
        assert!(worst <= 1, "{name} plate differs from {ref_name}: worst {worst}/255");
    }
}

#[test]
fn every_icon_shows_the_same_dark_plate() {
    check(&LucentParams::dark(), 0x66, false);
}

#[test]
fn every_icon_shows_the_same_light_plate() {
    // LucentParams::light() intentionally uses 80% Pearl White (0xCC) for clean contrast on light
    // wallpapers; sample plate pixels outside the local glyph_shadow band around the white bar.
    check(&LucentParams::light(), 0xCC, true);
}

#[test]
fn light_glyph_shadow_stays_local_and_leaves_plate_corners_uniform() {
    let lp = LucentParams::light();
    let glyph_out = render_icon(&glyph_icon(192), &lp);
    let flat_out = render_icon(&flat_tile(192), &lp);

    // 1) Plate corners far from the white glyph are completely untouched by glyph_shadow
    // and match flat_tile's pure 0xCC light plate within 1/255.
    let corners = [(44u32, 44u32), (212, 44), (44, 212), (212, 212)];
    for &(x, y) in &corners {
        let gp = glyph_out.get_pixel(x, y).0;
        let fp = flat_out.get_pixel(x, y).0;
        assert!(
            (gp[3] as i32 - 0xCC).abs() <= 2,
            "corner ({x},{y}) alpha drifted from 0xCC: {:?}",
            gp
        );
        for k in 0..4 {
            assert!(
                (gp[k] as i32 - fp[k] as i32).abs() <= 1,
                "corner ({x},{y}) differs between glyph ({gp:?}) and flat_tile ({fp:?})"
            );
        }
    }

    // 2) Immediately around the white centre bar (local shadow band), glyph_shadow intentionally
    // darkens the light plate relative to the corner baseline for contrast.
    let corner_lum = glyph_out.get_pixel(44, 44)[0] as i32;
    let mut shadow_px = 0usize;
    let mut max_drop = 0i32;
    for y in 72..192 {
        for x in 72..184 {
            let p = glyph_out.get_pixel(x, y).0;
            // Plate-alpha pixels darkened by the soft shadow (not the opaque white bar itself)
            if p[3] >= 200 && p[3] <= 228 {
                let drop = corner_lum - p[0] as i32;
                if drop >= 6 {
                    shadow_px += 1;
                    max_drop = max_drop.max(drop);
                }
            }
        }
    }
    assert!(
        shadow_px >= 40 && max_drop >= 8,
        "expected intentional local glyph_shadow near white bar on light plate (shadow_px={shadow_px}, max_drop={max_drop})"
    );
}

#[test]
fn zero_plate_opacity_leaves_no_tile_background() {
    let mut lp = LucentParams::dark();
    lp.backdrop[3] = 0;
    for src in [flat_tile(192), pack_tile(192)] {
        let out = render_icon(&src, &lp);
        // the tile's grey/black background is gone; only the bar is opaque
        assert!(out.get_pixel(20, 96)[3] <= 3 && out.get_pixel(96, 20)[3] <= 3, "background kept");
        assert!(out.get_pixel(128, 128)[3] >= 250, "bar lost");
    }
}
