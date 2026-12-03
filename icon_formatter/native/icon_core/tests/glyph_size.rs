//! Glyph size on a dark tile (synthetic only): a wide symbol keeps 1.0.0's size, i.e. its
//! longest side on the canvas is the source size times 256 / 192 (the source frame), not a
//! fixed share of the plate. Wide wordmarks (Uber, Reddit class) were 11% too small before.
use icon_core::lucent::{render, LucentParams};
use icon_core::segment::{isolate, SegmentOptions};
use image::{Rgba, RgbaImage};

const N: u32 = 192;

/// Rounded dark tile with a white wide bar of `w` x `h` in the middle.
fn wide_mark_tile(w: u32, h: u32) -> RgbaImage {
    let mut img = RgbaImage::new(N, N);
    let r = N as f32 * 0.22;
    let m = N as f32;
    for y in 0..N {
        for x in 0..N {
            let (fx, fy) = (x as f32 + 0.5, y as f32 + 0.5);
            let (dx, dy) = ((r - fx).max(fx - (m - r)).max(0.0), (r - fy).max(fy - (m - r)).max(0.0));
            if dx * dx + dy * dy > r * r {
                continue;
            }
            let inside = x >= (N - w) / 2 && x < (N + w) / 2 && y >= (N - h) / 2 && y < (N + h) / 2;
            let c = if inside { [255, 255, 255, 255] } else { [40, 40, 44, 255] };
            img.put_pixel(x, y, Rgba(c));
        }
    }
    img
}

/// Longest side of the opaque drawing (alpha over 200) as a share of the canvas.
fn longest_share(img: &RgbaImage) -> f32 {
    let (mut x0, mut y0, mut x1, mut y1) = (u32::MAX, u32::MAX, 0u32, 0u32);
    for (x, y, q) in img.enumerate_pixels() {
        if q[3] > 200 && q[0] > 200 && q[1] > 200 {
            x0 = x0.min(x);
            y0 = y0.min(y);
            x1 = x1.max(x + 1);
            y1 = y1.max(y + 1);
        }
    }
    (x1 - x0).max(y1 - y0) as f32 / img.width() as f32
}

#[test]
fn wide_mark_keeps_the_source_frame_size() {
    let src = wide_mark_tile(140, 40);
    let res = isolate(&src, &SegmentOptions::default());
    let out = render(&src, &res.glyph, res.bbox, 256, &LucentParams::dark()).image;
    let share = longest_share(&out);
    // 1.0.0: 140 px of the 192 source frame, scaled to 256 px -> 0.729 of the canvas (the 0.65 box would give 0.65)
    let want = 140.0 * 256.0 / 192.0 / 256.0;
    assert!((share - want).abs() <= 0.03 * want, "wide mark longest side {share:.3}, want {want:.3} (1.0.0 rule)");
}
