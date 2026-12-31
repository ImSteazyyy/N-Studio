//! Phase 2 verification tests:
//! 1. Reliable detection of already-transparent PNGs (floating, touching 1-2
//!    borders, soft semi-transparencies) vs opaque RGBA (alpha == 255) and
//!    pre-plated containers with transparent corners.
//! 2. Full-subject containment inside the inscribed safe area of the actual
//!    plate shape (circle, squircle, custom, translucent), preserving
//!    proportions and explicit editor overrides (scale, offset, full-bleed).

use icon_core::ai;
use icon_core::batch::{self, BatchConfig, Job, Source};
use icon_core::compose::{self, Placement};
use icon_core::imageops::alpha_bbox;
use icon_core::lucent::{self, GlyphStrategy, LucentParams, PlateShape};
use icon_core::plate_shape::{ShapeKind, ShapeSpec};
use icon_core::segment::{self, SegmentMode, SegmentOptions, NOTE_TRANSPARENT_PRESERVED};
use image::{Rgba, RgbaImage};
use std::sync::Arc;

fn put_blend(img: &mut RgbaImage, x: i32, y: i32, c: [u8; 4]) {
    if x < 0 || y < 0 || x >= img.width() as i32 || y >= img.height() as i32 {
        return;
    }
    let dst = img.get_pixel(x as u32, y as u32).0;
    let sa = c[3] as f32 / 255.0;
    let da = dst[3] as f32 / 255.0;
    let out_a = sa + da * (1.0 - sa);
    if out_a <= 0.0 {
        return;
    }
    let blend = |sc: u8, dc: u8| -> u8 {
        ((sc as f32 * sa + dc as f32 * da * (1.0 - sa)) / out_a)
            .round()
            .clamp(0.0, 255.0) as u8
    };
    img.put_pixel(
        x as u32,
        y as u32,
        Rgba([blend(c[0], dst[0]), blend(c[1], dst[1]), blend(c[2], dst[2]), (out_a * 255.0).round() as u8]),
    );
}

fn fill_ellipse(img: &mut RgbaImage, cx: f32, cy: f32, rx: f32, ry: f32, c: [u8; 4]) {
    let (w, h) = img.dimensions();
    for y in 0..h {
        for x in 0..w {
            let dx = (x as f32 + 0.5 - cx) / rx;
            let dy = (y as f32 + 0.5 - cy) / ry;
            if dx * dx + dy * dy <= 1.0 {
                img.put_pixel(x, y, Rgba(c));
            }
        }
    }
}

fn fill_rect(img: &mut RgbaImage, x0: u32, y0: u32, x1: u32, y1: u32, c: [u8; 4]) {
    let (w, h) = img.dimensions();
    for y in y0.min(h)..y1.min(h) {
        for x in x0.min(w)..x1.min(w) {
            img.put_pixel(x, y, Rgba(c));
        }
    }
}

/// Fixture 1: Floating transparent character/emblem with horns at top and a tail at bottom.
fn fixture_floating_character() -> RgbaImage {
    let mut img = RgbaImage::new(256, 256);
    // Head + body
    fill_ellipse(&mut img, 128.0, 128.0, 46.0, 52.0, [215, 42, 52, 255]);
    // Left and right horns sticking up-left and up-right
    for t in 0..48 {
        let f = t as f32 / 47.0;
        fill_ellipse(&mut img, 96.0 - f * 32.0, 86.0 - f * 44.0, 9.0 * (1.0 - f * 0.55), 9.0 * (1.0 - f * 0.55), [245, 220, 130, 255]);
        fill_ellipse(&mut img, 160.0 + f * 32.0, 86.0 - f * 44.0, 9.0 * (1.0 - f * 0.55), 9.0 * (1.0 - f * 0.55), [245, 220, 130, 255]);
    }
    // Tail curving down-right
    for t in 0..56 {
        let f = t as f32 / 55.0;
        fill_ellipse(&mut img, 140.0 + f * 52.0, 172.0 + (f * 36.0) - (f * f * 12.0), 7.0, 7.0, [245, 220, 130, 255]);
    }
    // Eyes
    fill_ellipse(&mut img, 112.0, 118.0, 7.0, 7.0, [250, 250, 250, 255]);
    fill_ellipse(&mut img, 144.0, 118.0, 7.0, 7.0, [250, 250, 250, 255]);
    img
}

/// Fixture 2: Transparent bust touching the bottom edge (1 border touched),
/// with tall hair/horns reaching near the top.
fn fixture_touching_1_border_bust() -> RgbaImage {
    let mut img = RgbaImage::new(256, 256);
    // Shoulders reaching y = 255 (bottom border)
    for y in 164..256u32 {
        let t = (y - 164) as f32 / 92.0;
        let half_w = (44.0 + t * 62.0) as u32;
        fill_rect(&mut img, 128 - half_w, y, 128 + half_w, y + 1, [60, 72, 135, 255]);
    }
    // Head + hair tufts reaching y = 18
    fill_ellipse(&mut img, 128.0, 118.0, 44.0, 50.0, [235, 196, 172, 255]);
    fill_ellipse(&mut img, 128.0, 80.0, 54.0, 34.0, [195, 36, 62, 255]);
    // Hair tips / horns up top
    for t in 0..42 {
        let f = t as f32 / 41.0;
        fill_ellipse(&mut img, 94.0 - f * 20.0, 62.0 - f * 38.0, 7.0 * (1.0 - f * 0.45), 7.0, [240, 210, 120, 255]);
        fill_ellipse(&mut img, 162.0 + f * 20.0, 62.0 - f * 38.0, 7.0 * (1.0 - f * 0.45), 7.0, [240, 210, 120, 255]);
    }
    img
}

/// Fixture 3: Transparent character touching 2 borders (bottom + right edge).
fn fixture_touching_2_borders() -> RgbaImage {
    let mut img = RgbaImage::new(256, 256);
    // Body in bottom-right touching both y = 255 and x = 255
    for y in 140..256u32 {
        let t = (y - 140) as f32 / 116.0;
        let x0 = (120.0 - t * 30.0) as u32;
        fill_rect(&mut img, x0, y, 256, y + 1, [48, 155, 118, 255]);
    }
    fill_ellipse(&mut img, 162.0, 108.0, 46.0, 46.0, [235, 180, 70, 255]);
    // Ear/crest sticking up-left
    for t in 0..38 {
        let f = t as f32 / 37.0;
        fill_ellipse(&mut img, 130.0 - f * 28.0, 76.0 - f * 36.0, 8.0, 8.0, [220, 50, 60, 255]);
    }
    img
}

/// Fixture 4: Transparent PNG with soft semi-transparent glow/halo (alpha 10..220),
/// extending into the outer 5% band of the image.
fn fixture_semitransparent_halo() -> RgbaImage {
    let mut img = RgbaImage::new(256, 256);
    let c = 128.0f32;
    for y in 0..256u32 {
        for x in 0..256u32 {
            let d = ((x as f32 + 0.5 - c).powi(2) + (y as f32 + 0.5 - c).powi(2)).sqrt();
            if d <= 62.0 {
                img.put_pixel(x, y, Rgba([225, 45, 55, 255]));
            } else if d <= 122.0 {
                // Smooth glow down to alpha ~12 reaching within 6px of canvas edge (< 5% band)
                let t = 1.0 - (d - 62.0) / 60.0;
                let a = (t * t * 210.0).round().clamp(0.0, 255.0) as u8;
                if a >= 8 {
                    img.put_pixel(x, y, Rgba([245, 110, 120, a]));
                }
            }
        }
    }
    img
}

/// Fixture 5: Opaque RGBA PNG (every pixel alpha == 255) with solid background and central emblem.
fn fixture_opaque_alpha255() -> RgbaImage {
    let mut img = RgbaImage::from_pixel(256, 256, Rgba([242, 242, 245, 255]));
    fill_ellipse(&mut img, 128.0, 128.0, 62.0, 62.0, [215, 25, 33, 255]);
    fill_rect(&mut img, 108, 108, 148, 148, [255, 255, 255, 255]);
    img
}

/// Fixture 6: Pre-plated icon with transparent outer corners, closed uniform
/// rounded dark plate inside, and distinct inner red symbol.
fn fixture_preplated_transparent_corners() -> RgbaImage {
    let mut img = RgbaImage::new(256, 256);
    let m = 16.0f32;
    let r = 46.0f32;
    let x0 = m;
    let y0 = m;
    let x1 = 256.0 - m;
    let y1 = 256.0 - m;
    for y in 0..256u32 {
        for x in 0..256u32 {
            let px = x as f32 + 0.5;
            let py = y as f32 + 0.5;
            if px < x0 || px > x1 || py < y0 || py > y1 {
                continue;
            }
            let cx = px.clamp(x0 + r, x1 - r);
            let cy = py.clamp(y0 + r, y1 - r);
            let d = ((px - cx).powi(2) + (py - cy).powi(2)).sqrt();
            if d <= r {
                img.put_pixel(x, y, Rgba([28, 30, 36, 255]));
            }
        }
    }
    // Distinct inner symbol
    fill_ellipse(&mut img, 128.0, 128.0, 48.0, 48.0, [230, 52, 58, 255]);
    fill_ellipse(&mut img, 128.0, 128.0, 22.0, 22.0, [250, 250, 250, 255]);
    img
}

/// Fixture 7: Wide 2.5:1 transparent subject (230 x 92).
fn fixture_wide_2_5_to_1() -> RgbaImage {
    let mut img = RgbaImage::new(256, 256);
    fill_rect(&mut img, 13, 82, 243, 174, [45, 130, 235, 255]);
    // End markers at extreme left and right so any clipping is immediately visible
    fill_rect(&mut img, 13, 82, 25, 174, [240, 210, 45, 255]);
    fill_rect(&mut img, 231, 82, 243, 174, [240, 210, 45, 255]);
    img
}

/// Fixture 8: Tall 1:2.5 transparent subject (92 x 230).
fn fixture_tall_1_to_2_5() -> RgbaImage {
    let mut img = RgbaImage::new(256, 256);
    fill_rect(&mut img, 82, 13, 174, 243, [40, 185, 120, 255]);
    // Top and bottom tip markers so any clipping is immediately visible
    fill_rect(&mut img, 82, 13, 174, 25, [240, 210, 45, 255]);
    fill_rect(&mut img, 82, 231, 174, 243, [240, 210, 45, 255]);
    img
}

/// Fixture 9: Square transparent subject (180 x 180) to compare dynamic scaling vs wide/tall.
fn fixture_square_transparent() -> RgbaImage {
    let mut img = RgbaImage::new(256, 256);
    fill_rect(&mut img, 38, 38, 218, 218, [160, 80, 220, 255]);
    // Corner markers
    fill_rect(&mut img, 38, 38, 52, 52, [255, 230, 60, 255]);
    fill_rect(&mut img, 204, 38, 218, 52, [255, 230, 60, 255]);
    fill_rect(&mut img, 38, 204, 52, 218, [255, 230, 60, 255]);
    fill_rect(&mut img, 204, 204, 218, 218, [255, 230, 60, 255]);
    img
}

fn dark_plate_params(shape: PlateShape) -> LucentParams {
    LucentParams {
        shape,
        backdrop: [24, 24, 28, 255],
        keep_composition: true,
        rim: 0.0,
        ..LucentParams::dark()
    }
}

fn light_plate_params(shape: PlateShape) -> LucentParams {
    LucentParams {
        shape,
        backdrop: [242, 242, 247, 255],
        keep_composition: true,
        rim: 0.0,
        ..LucentParams::light()
    }
}

fn run_batch_with_lucent(img: &RgbaImage, lp: LucentParams, size: u32) -> (RgbaImage, batch::JobResult) {
    let cfg = BatchConfig {
        size,
        background: Arc::new(RgbaImage::new(0, 0)),
        placement: Placement::default(),
        segment: SegmentOptions::default(),
        threads: 1,
        lucent: Some(lp),
        ai: None,
        effects: Default::default(),
        cut_cache: None,
    };
    let job = Job {
        id: "t".into(),
        name: "t".into(),
        source: Source::Bytes(Arc::new(Vec::new())),
        output: std::path::PathBuf::new(),
        segment: None,
        placement: None,
        shape: None,
        backdrop: None,
        skip_isolation: false,
    };
    batch::process_one(img, &cfg, &job)
}

/// Measures the bounding box of pixels in `out` that differ from the flat
/// plate colour `bd` (i.e. where the rendered subject sits on the plate).
fn subject_bbox_on_plate(out: &RgbaImage, bd: [u8; 3]) -> Option<(u32, u32, u32, u32)> {
    let (w, h) = out.dimensions();
    let (mut x0, mut y0, mut x1, mut y1) = (w, h, 0u32, 0u32);
    for (x, y, p) in out.enumerate_pixels() {
        if p[3] < 24 {
            continue;
        }
        let dr = (p[0] as i32 - bd[0] as i32).abs();
        let dg = (p[1] as i32 - bd[1] as i32).abs();
        let db = (p[2] as i32 - bd[2] as i32).abs();
        if dr.max(dg).max(db) > 12 {
            x0 = x0.min(x);
            y0 = y0.min(y);
            x1 = x1.max(x + 1);
            y1 = y1.max(y + 1);
        }
    }
    (x1 > x0 && y1 > y0).then_some((x0, y0, x1, y1))
}

/// Asserts that every subject pixel on `out` sits strictly inside the plate
/// silhouette with a positive inner margin (zero clipping at the plate edge).
fn assert_inside_plate_with_margin(out: &RgbaImage, shape: PlateShape, bd: [u8; 3], label: &str) {
    let size = out.width();
    let plate = lucent::render(&RgbaImage::new(64, 64), &RgbaImage::new(64, 64), (0, 0, 64, 64), size, &LucentParams {
        shape,
        backdrop: [bd[0], bd[1], bd[2], 255],
        rim: 0.0,
        ..LucentParams::dark()
    })
    .image;
    let mask: Vec<f32> = plate.pixels().map(|p| p[3] as f32 / 255.0).collect();
    let dist = compose::plate_inner_distance(&mask, size);
    let mut min_clearance = f32::MAX;
    let mut subject_px = 0usize;
    for y in 0..size {
        for x in 0..size {
            let p = out.get_pixel(x, y);
            if p[3] < 24 {
                continue;
            }
            let dr = (p[0] as i32 - bd[0] as i32).abs();
            let dg = (p[1] as i32 - bd[1] as i32).abs();
            let db = (p[2] as i32 - bd[2] as i32).abs();
            if dr.max(dg).max(db) > 18 {
                subject_px += 1;
                min_clearance = min_clearance.min(dist[(y * size + x) as usize]);
            }
        }
    }
    assert!(subject_px > 40, "{label}: subject missing on plate ({subject_px} px)");
    // Expected uniform margin is 6% of 192 = 11.52 px (allow ~2.5 px for resize filtering/rounding)
    assert!(
        min_clearance >= 7.0,
        "{label}: subject too close to or clipped by plate edge (min_clearance={min_clearance:.2} px)"
    );
}

#[test]
fn transparent_detection_classifies_all_required_cases() {
    let floating = fixture_floating_character();
    let touch1 = fixture_touching_1_border_bust();
    let touch2 = fixture_touching_2_borders();
    let halo = fixture_semitransparent_halo();
    let opaque = fixture_opaque_alpha255();
    let preplated = fixture_preplated_transparent_corners();
    let wide = fixture_wide_2_5_to_1();
    let tall = fixture_tall_1_to_2_5();

    for (name, img) in [
        ("floating", &floating),
        ("touch1", &touch1),
        ("touch2", &touch2),
        ("halo", &halo),
        ("wide", &wide),
        ("tall", &tall),
    ] {
        assert!(
            segment::has_real_transparent_background(img),
            "{name} must be detected as already transparent"
        );
        assert!(
            !ai::removal_needed(img),
            "{name} must skip AI background removal"
        );
    }

    assert!(
        !segment::has_real_transparent_background(&opaque),
        "opaque RGBA (alpha=255) must NOT be treated as transparent"
    );
    assert!(
        ai::removal_needed(&opaque),
        "opaque RGBA (alpha=255) must still allow background removal"
    );

    assert!(
        segment::is_preplated_container(&preplated),
        "pre-plated icon with transparent corners must be recognized as pre-plated"
    );
    assert!(
        !segment::has_real_transparent_background(&preplated),
        "pre-plated icon must NOT bypass plate stripping"
    );
}

#[test]
fn transparent_sources_skip_cutout_and_preserve_pixels_and_semitransparency() {
    for (name, img) in [
        ("floating", fixture_floating_character()),
        ("touch1", fixture_touching_1_border_bust()),
        ("touch2", fixture_touching_2_borders()),
        ("halo", fixture_semitransparent_halo()),
    ] {
        // Test both Auto and RemoveBackground modes, plus batch::isolate_base
        for mode in [SegmentMode::Auto, SegmentMode::RemoveBackground] {
            let opt = SegmentOptions { mode, ..Default::default() };
            let r = segment::isolate(&img, &opt);
            assert_eq!(r.method, "ready", "{name} ({mode:?}) should pass through without re-cutting");
            assert!(
                r.notes.iter().any(|n| n == NOTE_TRANSPARENT_PRESERVED),
                "{name} ({mode:?}) missing preservation note: {:?}",
                r.notes
            );
            let expected_bbox = alpha_bbox(&img, 1).unwrap();
            assert_eq!(r.bbox, expected_bbox, "{name} ({mode:?}) bbox altered");
            for y in 0..r.glyph.height() {
                for x in 0..r.glyph.width() {
                    assert_eq!(
                        r.glyph.get_pixel(x, y),
                        img.get_pixel(r.bbox.0 + x, r.bbox.1 + y),
                        "{name} ({mode:?}) pixel altered at ({x},{y})"
                    );
                }
            }
        }

        let (br, _) = batch::isolate_base(&img, None, &SegmentOptions::default(), None, false).unwrap();
        assert_eq!(br.method, "ready", "{name} batch::isolate_base must skip cutout");
        assert!(br.notes.iter().any(|n| n == NOTE_TRANSPARENT_PRESERVED));
        let expected_bbox = alpha_bbox(&img, 1).unwrap();
        assert_eq!(br.bbox, expected_bbox, "{name} batch bbox altered");
        for y in 0..br.glyph.height() {
            for x in 0..br.glyph.width() {
                assert_eq!(
                    br.glyph.get_pixel(x, y),
                    img.get_pixel(br.bbox.0 + x, br.bbox.1 + y),
                    "{name} batch pixel altered at ({x},{y})"
                );
            }
        }
    }

    // Extra check specifically on soft halo: outer 5% semi-transparent pixels (< 60 alpha) survive intact
    let halo = fixture_semitransparent_halo();
    let r = segment::isolate(&halo, &SegmentOptions::default());
    let soft_px = r.glyph.pixels().filter(|p| (8..=59).contains(&p[3])).count();
    let orig_soft_px = halo.pixels().filter(|p| (8..=59).contains(&p[3])).count();
    assert_eq!(soft_px, orig_soft_px, "soft halo pixels (alpha 8..59) must be preserved bit-for-bit");
}

#[test]
fn opaque_and_preplated_still_run_cutout_and_plate_removal() {
    let opaque = fixture_opaque_alpha255();
    let r_op = segment::isolate(&opaque, &SegmentOptions::default());
    assert!(
        r_op.method.contains("background"),
        "opaque RGBA must run background removal, got {}",
        r_op.method
    );
    assert!(
        r_op.glyph.width() <= 132 && r_op.glyph.height() <= 132,
        "opaque background should be stripped leaving the 124px emblem, got {}x{}",
        r_op.glyph.width(),
        r_op.glyph.height()
    );

    let preplated = fixture_preplated_transparent_corners();
    let (r_pre, _) = batch::isolate_base(&preplated, None, &SegmentOptions::default(), None, false).unwrap();
    assert!(
        r_pre.method.contains("preplated") || r_pre.method.contains("plate"),
        "pre-plated icon must run plate removal, got {}",
        r_pre.method
    );
    assert!(
        r_pre.glyph.width() <= 112 && r_pre.glyph.height() <= 112,
        "pre-plated container should be stripped leaving the ~96px inner symbol, got {}x{}",
        r_pre.glyph.width(),
        r_pre.glyph.height()
    );
}

#[test]
fn full_subject_contained_on_light_and_dark_circle_squircle_and_custom_plates() {
    let custom_oct = PlateShape::Custom(ShapeSpec {
        kind: ShapeKind::Polygon,
        exponent: 4.0,
        sides: 8,
        corner: 0.12,
        depth: 0.0,
        inner: 0.5,
        smoothing: 0.0,
        rotation: 22.5,
        size_ratio: 1.0,
    });
    let shapes = [
        ("circle", PlateShape::Circle),
        ("squircle", PlateShape::Squircle(Default::default())),
        ("custom_oct", custom_oct),
    ];
    let fixtures = [
        ("floating", fixture_floating_character()),
        ("touch1_bust", fixture_touching_1_border_bust()),
        ("touch2", fixture_touching_2_borders()),
        ("halo", fixture_semitransparent_halo()),
        ("wide_2_5", fixture_wide_2_5_to_1()),
        ("tall_2_5", fixture_tall_1_to_2_5()),
        ("square", fixture_square_transparent()),
    ];

    for (fname, img) in &fixtures {
        for (sname, shape) in &shapes {
            for (theme, lp) in [
                ("dark", dark_plate_params(*shape)),
                ("light", light_plate_params(*shape)),
            ] {
                let bd = [lp.backdrop[0], lp.backdrop[1], lp.backdrop[2]];
                let (out, res) = run_batch_with_lucent(img, lp, 192);
                assert!(res.ok, "{fname}/{sname}/{theme} failed");
                assert_inside_plate_with_margin(&out, *shape, bd, &format!("{fname}/{sname}/{theme}"));

                // Check centring coherence (within ~4 px of 96,96)
                let bb = subject_bbox_on_plate(&out, bd).expect("subject visible");
                let cx = (bb.0 + bb.2) as f32 * 0.5;
                let cy = (bb.1 + bb.3) as f32 * 0.5;
                assert!(
                    (cx - 96.0).abs() <= 5.0 && (cy - 96.0).abs() <= 5.0,
                    "{fname}/{sname}/{theme}: off-centre ({cx:.1}, {cy:.1}), bbox={bb:?}"
                );
            }
        }
    }
}

#[test]
fn aspect_ratio_preserved_and_scale_adapts_dynamically_to_shape_and_bbox() {
    let wide = fixture_wide_2_5_to_1();
    let tall = fixture_tall_1_to_2_5();
    let sq = fixture_square_transparent();

    let circle_lp = dark_plate_params(PlateShape::Circle);
    let squircle_lp = dark_plate_params(PlateShape::Squircle(Default::default()));
    let bd = [24, 24, 28];

    let (w_circ, _) = run_batch_with_lucent(&wide, circle_lp.clone(), 192);
    let (t_circ, _) = run_batch_with_lucent(&tall, circle_lp.clone(), 192);
    let (s_circ, _) = run_batch_with_lucent(&sq, circle_lp, 192);
    let (s_sq, _) = run_batch_with_lucent(&sq, squircle_lp, 192);

    let wb = subject_bbox_on_plate(&w_circ, bd).unwrap();
    let tb = subject_bbox_on_plate(&t_circ, bd).unwrap();
    let scb = subject_bbox_on_plate(&s_circ, bd).unwrap();
    let ssb = subject_bbox_on_plate(&s_sq, bd).unwrap();

    let w_aspect = (wb.2 - wb.0) as f32 / (wb.3 - wb.1) as f32;
    let t_aspect = (tb.2 - tb.0) as f32 / (tb.3 - tb.1) as f32;
    assert!((w_aspect - 2.5).abs() <= 0.15, "wide 2.5:1 distorted: {w_aspect:.2} ({wb:?})");
    assert!((t_aspect - 0.4).abs() <= 0.05, "tall 1:2.5 distorted: {t_aspect:.2} ({tb:?})");

    // Dynamic scale (NOT a fixed 72-78% for every case):
    // 1) A wide 2.5:1 bar inside a circle spans noticeably wider than a square inside the same circle.
    let wide_w = (wb.2 - wb.0) as f32;
    let sq_circ_w = (scb.2 - scb.0) as f32;
    assert!(
        wide_w > sq_circ_w + 20.0,
        "wide bar ({wide_w}) should span noticeably wider than inscribed square ({sq_circ_w}) on circle"
    );
    // 2) A square fits noticeably larger inside a squircle than inside a circle.
    let sq_squircle_w = (ssb.2 - ssb.0) as f32;
    assert!(
        sq_squircle_w > sq_circ_w + 15.0,
        "square on squircle ({sq_squircle_w}) should be larger than on circle ({sq_circ_w})"
    );
}

#[test]
fn explicit_editor_scale_offset_fullbleed_and_placeonly_are_respected() {
    let bust = fixture_touching_1_border_bust();
    let bd = [24, 24, 28];

    // 1) Default safe contain
    let (def_out, _) = run_batch_with_lucent(&bust, dark_plate_params(PlateShape::Circle), 192);
    let def_bb = subject_bbox_on_plate(&def_out, bd).unwrap();

    // 2) Explicit manual scale > 1.0 must enlarge (not silently clamped back)
    let mut zoomed_lp = dark_plate_params(PlateShape::Circle);
    zoomed_lp.glyph_scale = 1.45;
    let (zoom_out, _) = run_batch_with_lucent(&bust, zoomed_lp, 192);
    let zoom_bb = subject_bbox_on_plate(&zoom_out, bd).unwrap();
    assert!(
        (zoom_bb.2 - zoom_bb.0) > (def_bb.2 - def_bb.0) + 16,
        "manual glyph_scale=1.45 was silently overridden: default={def_bb:?}, zoomed={zoom_bb:?}"
    );

    // 3) Explicit manual offset must shift the subject centre
    let mut shifted_lp = dark_plate_params(PlateShape::Circle);
    shifted_lp.offset_x = 0.14;
    let (shift_out, _) = run_batch_with_lucent(&bust, shifted_lp, 192);
    let shift_bb = subject_bbox_on_plate(&shift_out, bd).unwrap();
    let def_cx = (def_bb.0 + def_bb.2) as f32 * 0.5;
    let shift_cx = (shift_bb.0 + shift_bb.2) as f32 * 0.5;
    assert!(
        shift_cx > def_cx + 15.0,
        "manual offset_x=0.14 was silently overridden: def_cx={def_cx:.1}, shift_cx={shift_cx:.1}"
    );

    // 4) Explicit FullBleed must expand beyond the safe margin
    let mut fb_lp = dark_plate_params(PlateShape::Squircle(Default::default()));
    fb_lp.strategy = GlyphStrategy::FullBleed;
    let (fb_out, _) = run_batch_with_lucent(&bust, fb_lp, 192);
    let fb_bb = subject_bbox_on_plate(&fb_out, bd).unwrap();
    assert!(
        (fb_bb.3 - fb_bb.1) > (def_bb.3 - def_bb.1) + 12,
        "explicit FullBleed should expand beyond safe contain: def={def_bb:?}, fb={fb_bb:?}"
    );

    // 5) EditTreatment.placeOnly (GlyphStrategy::Tile on transparent PNG) stays intact & contained
    let mut place_lp = dark_plate_params(PlateShape::Circle);
    place_lp.strategy = GlyphStrategy::Tile;
    let (place_out, _) = run_batch_with_lucent(&bust, place_lp, 192);
    assert_inside_plate_with_margin(&place_out, PlateShape::Circle, bd, "placeOnly/circle/dark");
}

#[test]
fn non_lucent_translucent_plate_contains_transparent_subject_without_cover_clip() {
    let bust = fixture_touching_1_border_bust();
    let bg = icon_core::translucent::render(192, &icon_core::translucent::TranslucentParams::default());
    let res = segment::isolate(&bust, &SegmentOptions::default());
    let mut canvas = bg.clone();
    compose::place_on_plate(&mut canvas, &bust, &res, &Placement::default());
    // Must not touch the extreme top/bottom rows of the 192x192 plate
    let mut min_y = 192u32;
    let mut max_y = 0u32;
    for y in 0..192u32 {
        for x in 0..192u32 {
            let p = canvas.get_pixel(x, y);
            let b = bg.get_pixel(x, y);
            let diff = (p[0] as i32 - b[0] as i32)
                .abs()
                .max((p[1] as i32 - b[1] as i32).abs())
                .max((p[2] as i32 - b[2] as i32).abs());
            if diff > 25 {
                min_y = min_y.min(y);
                max_y = max_y.max(y);
            }
        }
    }
    assert!(min_y >= 8 && max_y <= 183, "bust clipped on translucent plate: y={min_y}..{max_y}");
}

#[test]
fn generate_phase2_contact_sheet_when_requested() {
    let Ok(out_path) = std::env::var("PHASE2_CONTACT_SHEET") else {
        return;
    };
    let rows: Vec<(&str, RgbaImage)> = vec![
        ("1_floating", fixture_floating_character()),
        ("2_touch1_bust", fixture_touching_1_border_bust()),
        ("3_touch2_edges", fixture_touching_2_borders()),
        ("4_soft_halo", fixture_semitransparent_halo()),
        ("5_opaque_a255", fixture_opaque_alpha255()),
        ("6_preplated", fixture_preplated_transparent_corners()),
        ("7_wide_2_5", fixture_wide_2_5_to_1()),
        ("8_tall_1_2_5", fixture_tall_1_to_2_5()),
    ];
    let cell = 192u32;
    let gap = 16u32;
    let cols = 5u32; // Original(checker), Dark Circle, Dark Squircle, Light Circle, Light Squircle
    let w = gap + cols * (cell + gap);
    let h = gap + rows.len() as u32 * (cell + gap);
    let mut sheet = RgbaImage::from_pixel(w, h, Rgba([18, 18, 20, 255]));

    for (ri, (_, src)) in rows.iter().enumerate() {
        let y0 = gap + ri as u32 * (cell + gap);
        let variants = [
            icon_core::imageops::resize(src, cell, cell),
            run_batch_with_lucent(src, dark_plate_params(PlateShape::Circle), cell).0,
            run_batch_with_lucent(src, dark_plate_params(PlateShape::Squircle(Default::default())), cell).0,
            run_batch_with_lucent(src, light_plate_params(PlateShape::Circle), cell).0,
            run_batch_with_lucent(src, light_plate_params(PlateShape::Squircle(Default::default())), cell).0,
        ];
        for (ci, tile) in variants.iter().enumerate() {
            let x0 = gap + ci as u32 * (cell + gap);
            // Draw subtle backdrop behind each cell: checkerboard for col 0, neutral dark/mid for plates
            for y in 0..cell {
                for x in 0..cell {
                    let bg = if ci == 0 {
                        if ((x / 12) + (y / 12)) % 2 == 0 {
                            [52, 52, 56, 255]
                        } else {
                            [34, 34, 38, 255]
                        }
                    } else if ci <= 2 {
                        [0, 0, 0, 255] // AMOLED dark backdrop
                    } else {
                        [210, 212, 218, 255] // light backdrop so light plates & edges read clearly
                    };
                    sheet.put_pixel(x0 + x, y0 + y, Rgba(bg));
                    let p = tile.get_pixel(x, y).0;
                    if p[3] > 0 {
                        put_blend(&mut sheet, (x0 + x) as i32, (y0 + y) as i32, p);
                    }
                }
            }
        }
    }
    if let Some(parent) = std::path::Path::new(&out_path).parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    sheet.save(&out_path).expect("save contact sheet png");
}
