//! Round 10 tests: glass artwork is baked over black, and symbols share one optical size.
//! Child module of `lucent`, so it reaches the private helpers directly.

use super::*;

fn blank(n: u32) -> RgbaImage {
    RgbaImage::new(n, n)
}

fn sat(q: [u8; 4]) -> f32 {
    let mx = q[0].max(q[1]).max(q[2]) as f32;
    let mn = q[0].min(q[1]).min(q[2]) as f32;
    if mx <= 0.0 {
        0.0
    } else {
        (mx - mn) / mx
    }
}

/// A dark glass body (alpha 140, 8..88), a translucent blue road (x 44..52) and a glass disc.
fn glass_scene() -> RgbaImage {
    let mut img = blank(96);
    for y in 8..88 {
        for x in 8..88 {
            img.put_pixel(x, y, Rgba([40, 40, 40, 140]));
        }
    }
    for y in 12..84 {
        for x in 44..52 {
            img.put_pixel(x, y, Rgba([20, 120, 255, 170]));
        }
    }
    for y in 30..66 {
        for x in 30..66 {
            let d2 = (x as i32 - 48).pow(2) + (y as i32 - 48).pow(2);
            if d2 <= 18 * 18 && !(44..52).contains(&x) {
                img.put_pixel(x, y, Rgba([240, 240, 240, 150]));
            }
        }
    }
    img
}

#[test]
fn light_glass_gains_opacity_and_dark_glass_stays_translucent() {
    let mut img = glass_scene();
    assert!(bake_glass(&mut img) > 0, "glass not found");
    // the light disc (240, alpha 150) is a light stroke: its colour is kept and its alpha rises
    assert_eq!(img.get_pixel(40, 48).0, [240, 240, 240, 255]);
    // the dark body is not composited over black: it stays translucent, the plate shows through
    assert_eq!(img.get_pixel(20, 20).0, [40, 40, 40, 140]);
}

#[test]
fn opaque_artwork_is_bit_exact() {
    let mut img = glass_scene();
    for y in 40..60 {
        for x in 20..30 {
            img.put_pixel(x, y, Rgba([240, 240, 240, 255]));
        }
    }
    let before = img.clone();
    bake_glass(&mut img);
    for y in 40..60 {
        for x in 20..30 {
            assert_eq!(img.get_pixel(x, y), before.get_pixel(x, y));
        }
    }
    // the light glass disc at (40, 48) keeps its colour and becomes opaque
    assert_eq!(img.get_pixel(40, 48).0, [240, 240, 240, 255]);
}

#[test]
fn translucent_shadow_outside_the_artwork_is_kept() {
    let mut img = glass_scene();
    // a translucent shadow ring beyond the body edge (the body spans 8..88)
    for y in 0..96 {
        for x in 0..96 {
            let d2 = (x as i32 - 48).pow(2) + (y as i32 - 48).pow(2);
            if d2 >= 42 * 42 && d2 <= 46 * 46 && img.get_pixel(x, y)[3] == 0 {
                img.put_pixel(x, y, Rgba([0, 0, 0, 60]));
            }
        }
    }
    // the shadow lies outside the body: it must fade to the plate, not turn opaque
    assert_eq!(img.get_pixel(2, 2)[3], 0);
    let shadow_px = (92u32, 48u32);
    assert_eq!(img.get_pixel(shadow_px.0, shadow_px.1)[3], 60);
    bake_glass(&mut img);
    assert_eq!(img.get_pixel(shadow_px.0, shadow_px.1)[3], 60, "shadow outside the body turned opaque");
}

#[test]
fn soft_outline_is_kept() {
    let mut img = blank(96);
    for y in 8..88 {
        for x in 8..88 {
            img.put_pixel(x, y, Rgba([60, 60, 60, 140]));
        }
    }
    // a one-pixel anti-aliased outline on the body edge (inside the 2 px soft band)
    for y in 8..88 {
        img.put_pixel(8, y, Rgba([200, 200, 200, 128]));
    }
    for y in 30..66 {
        for x in 30..66 {
            img.put_pixel(x, y, Rgba([240, 240, 240, 255]));
        }
    }
    bake_glass(&mut img);
    assert_eq!(img.get_pixel(8, 40).0, [200, 200, 200, 128], "outline pixel changed");
    // the dark body interior is not baked over black: it stays translucent
    assert_eq!(img.get_pixel(12, 40).0, [60, 60, 60, 140]);
}

#[test]
fn glass_road_keeps_its_saturation() {
    let mut img = glass_scene();
    let (x, y) = (46u32, 40u32);
    let s0 = sat(img.get_pixel(x, y).0);
    bake_glass(&mut img);
    let s1 = sat(img.get_pixel(x, y).0);
    assert!((s0 - s1).abs() < 0.02, "saturation {s0} -> {s1}");
}

/// Shapes at one bbox-rule scale: longest side 120 px in a 200 px layer, 0.65 of a 256 canvas.
fn shown_extent(layer: &RgbaImage, size: u32) -> f32 {
    let k = 0.65 * size as f32 / 120.0;
    let o = optical_stats(layer).unwrap().extent;
    o * k * optical_multiplier(layer, k, size) / size as f32
}

fn fill_with(n: u32, f: impl Fn(f32, f32) -> bool) -> RgbaImage {
    let mut img = blank(n);
    for y in 0..n {
        for x in 0..n {
            if f(x as f32 + 0.5, y as f32 + 0.5) {
                img.put_pixel(x, y, Rgba([240, 240, 240, 255]));
            }
        }
    }
    img
}

#[test]
fn optical_extent_of_different_shapes_is_close() {
    let c = 100.0;
    let bar = fill_with(200, |x, y| (x - c).abs() <= 60.0 && (y - c).abs() <= 5.0);
    let disc = fill_with(200, |x, y| (x - c).powi(2) + (y - c).powi(2) <= 60.0 * 60.0);
    let ring = fill_with(200, |x, y| {
        let d2 = (x - c).powi(2) + (y - c).powi(2);
        d2 <= 60.0 * 60.0 && d2 >= 45.0 * 45.0
    });
    let tall = fill_with(200, |x, y| (x - c).abs() <= 8.0 && (y - c).abs() <= 60.0);
    let dots = fill_with(200, |x, y| {
        [(-50.0f32, -40.0f32), (0.0, 0.0), (50.0, 40.0), (-45.0, 45.0), (45.0, -45.0)]
            .iter()
            .any(|&(dx, dy)| (x - c - dx).powi(2) + (y - c - dy).powi(2) <= 8.0 * 8.0)
    });
    let vals = [
        ("bar", shown_extent(&bar, 256)),
        ("disc", shown_extent(&disc, 256)),
        ("ring", shown_extent(&ring, 256)),
        ("tall", shown_extent(&tall, 256)),
        ("dots", shown_extent(&dots, 256)),
    ];
    let max = vals.iter().map(|v| v.1).fold(f32::MIN, f32::max);
    let min = vals.iter().map(|v| v.1).fold(f32::MAX, f32::min);
    assert!(max / min <= 1.12, "optical extents differ: {vals:?}");
}

#[test]
fn optical_multiplier_stays_in_range() {
    let thin = fill_with(200, |x, y| (x - 100.0).abs() <= 60.0 && (y - 100.0).abs() <= 2.0);
    for k in [0.2f32, 0.6, 1.0, 2.0] {
        let m = optical_multiplier(&thin, k, 256);
        assert!((OPTICAL_SCALE_RANGE.0..=OPTICAL_SCALE_RANGE.1).contains(&m), "m {m} at k {k}");
    }
}

#[test]
fn low_arc_centroid_lies_below_its_box_centre() {
    // a smile: a thin arc hanging low in its box
    let smile = fill_with(200, |x, y| {
        let d = ((x - 100.0).powi(2) + (y - 60.0).powi(2)).sqrt();
        (d - 80.0).abs() <= 4.0 && y >= 60.0 && (x - 100.0).abs() <= 70.0
    });
    let st = optical_stats(&smile).unwrap();
    assert!(st.centroid.1 > st.bbox_centre.1, "centroid {:?} box {:?}", st.centroid, st.bbox_centre);
}

#[test]
fn placed_symbol_stays_inside_the_safe_area() {
    let smile = fill_with(200, |x, y| {
        let d = ((x - 100.0).powi(2) + (y - 60.0).powi(2)).sqrt();
        (d - 80.0).abs() <= 4.0 && y >= 60.0 && (x - 100.0).abs() <= 70.0
    });
    let out = render(&smile, &smile, (0, 0, 200, 200), 256, &LucentParams::dark());
    let (mut lo, mut hi) = (256u32, 0u32);
    let (mut l, mut r) = (256u32, 0u32);
    for (x, y, q) in out.glyph_canvas.enumerate_pixels() {
        if q[3] >= 128 {
            lo = lo.min(y);
            hi = hi.max(y + 1);
            l = l.min(x);
            r = r.max(x + 1);
        }
    }
    let margin = 256 * 7 / 100;
    assert!(lo >= margin && hi <= 256 - margin, "vertical {lo}..{hi}");
    assert!(l >= margin && r <= 256 - margin, "horizontal {l}..{r}");
}

/// Opaque dark tile ring (6 px) around a translucent dark glass interior (alpha 120).
fn tile_with_glass(n: u32) -> RgbaImage {
    let mut img = blank(n);
    for y in 0..n {
        for x in 0..n {
            let ring = x < 6 || y < 6 || x >= n - 6 || y >= n - 6;
            img.put_pixel(x, y, if ring { Rgba([30, 30, 30, 255]) } else { Rgba([20, 30, 40, 120]) });
        }
    }
    img
}

#[test]
fn white_translucent_stroke_over_dark_glass_reads_white() {
    let mut img = tile_with_glass(96);
    // 35% white stroke (alpha 90) across the glass interior
    for y in 20..76 {
        for x in 44..52 {
            img.put_pixel(x, y, Rgba([255, 255, 255, 90]));
        }
    }
    let n = bake_glass(&mut img);
    assert!(n > 0, "glass must bake");
    let q = img.get_pixel(48, 48).0;
    assert!(q[3] as f32 >= 0.85 * 255.0, "stroke alpha {} below 85%", q[3]);
    assert!(q[0] >= 250 && q[1] >= 250 && q[2] >= 250, "stroke colour {q:?} is not white");
}

#[test]
fn dark_glass_body_stays_dark_when_baked() {
    let mut img = tile_with_glass(96);
    bake_glass(&mut img);
    // dark translucent glass is not baked over black: it stays as it was (alpha 120, not black)
    assert_eq!(img.get_pixel(48, 48).0, [20, 30, 40, 120]);
}

#[test]
fn coloured_translucent_stroke_keeps_hue() {
    let mut img = tile_with_glass(96);
    for y in 20..76 {
        for x in 44..52 {
            img.put_pixel(x, y, Rgba([40, 140, 255, 90]));
        }
    }
    bake_glass(&mut img);
    let q = img.get_pixel(48, 48).0;
    assert!(q[2] > q[1] && q[1] > q[0], "hue lost: {q:?}");
    assert!(sat(q) > 0.75, "saturation lost: {q:?}");
}

#[test]
fn saturated_band_on_the_border_keeps_colour_and_is_not_black() {
    // a translucent band (alpha 150) along the right edge reaches the layer border: an edge band,
    // not glass, so it keeps its alpha exactly (the Contacts smear)
    let n = 96;
    let mut img = tile_with_glass(n);
    for y in 0..n {
        // an opaque column separates the band from the glass interior, as on the real tile
        img.put_pixel(n - 15, y, Rgba([30, 30, 30, 255]));
        for x in n - 14..n {
            img.put_pixel(x, y, Rgba([60, 90, 200, 150]));
        }
    }
    // an enclosed glass disc still bakes
    for y in 40..56 {
        for x in 40..56 {
            if (x as i32 - 48).pow(2) + (y as i32 - 48).pow(2) <= 49 {
                img.put_pixel(x, y, Rgba([200, 200, 200, 150]));
            }
        }
    }
    bake_glass(&mut img);
    for y in 0..n {
        for x in n - 14..n {
            // a saturated band keeps its colour and gains opacity; it never turns black
            let q = img.get_pixel(x, y).0;
            assert_eq!(&q[..3], &[60, 90, 200], "edge band colour changed at ({x},{y})");
            assert!(q[3] >= 150, "edge band lost opacity at ({x},{y})");
        }
    }
    assert_eq!(img.get_pixel(48, 48).0[3], 255, "enclosed glass disc was not baked");
}

/// Opaque body-coloured tile (40, 40, 45) of `n` px, the artwork is drawn on it by the caller.
fn dark_tile(n: u32) -> RgbaImage {
    let mut img = blank(n);
    for p in img.pixels_mut() {
        *p = Rgba([40, 40, 45, 255]);
    }
    img
}

#[test]
fn enclosed_body_coloured_counter_of_a_ring_logo_becomes_transparent() {
    let mut img = dark_tile(96);
    // a white ring (radius 18..22) around a counter of the tile body colour
    for y in 0..96 {
        for x in 0..96 {
            let d2 = (x as i32 - 48).pow(2) + (y as i32 - 48).pow(2);
            if (30 * 30..=36 * 36).contains(&d2) {
                img.put_pixel(x, y, Rgba([250, 250, 250, 255]));
            }
        }
    }
    // a distinct grey block so the tile is not all body (a plain tile is kept whole)
    for y in 8..20 {
        for x in 8..20 {
            img.put_pixel(x, y, Rgba([90, 90, 95, 255]));
        }
    }
    remove_tile_plate(&mut img);
    assert_eq!(img.get_pixel(48, 48)[3], 0, "counter of the logo must show the plate");
    assert_eq!(img.get_pixel(48, 15)[3], 255, "the white ring is artwork and stays");
}

#[test]
fn thin_dark_bevel_arc_inside_the_corner_is_removed() {
    let mut img = dark_tile(96);
    // a 2 px dark arc, about 12 px inside the top-left corner
    for x in 12..40 {
        for y in 12..14 {
            img.put_pixel(x, y, Rgba([20, 20, 20, 255]));
        }
    }
    // distinct grey artwork so the tile is not all body
    for y in 40..70 {
        for x in 40..70 {
            img.put_pixel(x, y, Rgba([90, 90, 95, 255]));
        }
    }
    remove_tile_plate(&mut img);
    assert_eq!(img.get_pixel(20, 12)[3], 0, "thin bevel residue must go");
}

#[test]
fn distinct_grey_keys_on_a_dark_tile_stay_opaque() {
    let mut img = dark_tile(96);
    // 12x12 grey key (90, 90, 95): enclosed, large, but not the body colour
    for y in 40..52 {
        for x in 40..52 {
            img.put_pixel(x, y, Rgba([90, 90, 95, 255]));
        }
    }
    remove_tile_plate(&mut img);
    assert_eq!(img.get_pixel(45, 45), &Rgba([90, 90, 95, 255]), "distinct key must stay");
}

#[test]
fn grey_roads_on_dark_glass_keep_shading_without_burning_white() {
    let mut img = blank(96);
    for y in 8..88 {
        for x in 8..88 {
            img.put_pixel(x, y, Rgba([1, 1, 1, 143]));
        }
    }
    for y in 36..60 {
        for x in 8..88 {
            img.put_pixel(x, y, Rgba([100, 100, 99, 150]));
        }
    }
    for y in 32..64 {
        for x in 32..64 {
            if (x as i32 - 48).pow(2) + (y as i32 - 48).pow(2) < 16 * 16 {
                img.put_pixel(x, y, Rgba([14, 126, 255, 255]));
            }
        }
    }
    assert!(bake_glass(&mut img) > 0, "glass not found");
    assert_eq!(img.get_pixel(20, 48).0, [100, 100, 99, 255]);
    assert_eq!(img.get_pixel(20, 20).0, [1, 1, 1, 143]);
}

#[test]
fn translucent_gradient_has_no_mid_band_dip() {
    let mut img = blank(96);
    for y in 16..80 {
        // alpha transitions smoothly from 255 down to 160 across the 229/230 threshold
        let a = if y < 40 {
            255u8
        } else if y < 56 {
            (255 - (y - 40) * 6) as u8
        } else {
            160u8
        };
        for x in 16..80 {
            img.put_pixel(x, y, Rgba([0, 214, 84, a]));
        }
    }
    assert!(bake_glass(&mut img) > 0, "glass not found");
    for y in 20..76 {
        assert_eq!(img.get_pixel(48, y)[3], 255, "mid-band dip at y={y}");
    }
}
