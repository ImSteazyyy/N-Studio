//! Regression & diagnostic tests for "Crea dall'app" excessive auto-zoom on
//! Drive-like triangle, ShizuWall-like shield+antennae, and Krylo-like shield icons.
//! Synthetic fixtures only (no third-party artwork in the repo).
use icon_core::batch::{self, BatchConfig, Job, Source};
use icon_core::compose::Placement;
use icon_core::lucent::{GlyphStrategy, LucentParams, PlateShape};
use icon_core::segment::{SegmentMode, SegmentOptions};
use image::{Rgba, RgbaImage};
use std::path::PathBuf;
use std::sync::Arc;

fn fill_triangle(img: &mut RgbaImage, p0: (f32, f32), p1: (f32, f32), p2: (f32, f32), col: [u8; 4]) {
    let sign = |ax: f32, ay: f32, bx: f32, by: f32, cx: f32, cy: f32| {
        (ax - cx) * (by - cy) - (bx - cx) * (ay - cy)
    };
    let (w, h) = img.dimensions();
    for y in 0..h {
        for x in 0..w {
            let (px, py) = (x as f32 + 0.5, y as f32 + 0.5);
            let d1 = sign(px, py, p0.0, p0.1, p1.0, p1.1);
            let d2 = sign(px, py, p1.0, p1.1, p2.0, p2.1);
            let d3 = sign(px, py, p2.0, p2.1, p0.0, p0.1);
            let has_neg = d1 < 0.0 || d2 < 0.0 || d3 < 0.0;
            let has_pos = d1 > 0.0 || d2 > 0.0 || d3 > 0.0;
            if !(has_neg && has_pos) {
                img.put_pixel(x, y, Rgba(col));
            }
        }
    }
}

fn fill_rect(img: &mut RgbaImage, x0: u32, y0: u32, x1: u32, y1: u32, col: [u8; 4]) {
    for y in y0..y1.min(img.height()) {
        for x in x0..x1.min(img.width()) {
            img.put_pixel(x, y, Rgba(col));
        }
    }
}

fn fill_circle(img: &mut RgbaImage, cx: f32, cy: f32, r: f32, col: [u8; 4]) {
    let (w, h) = img.dimensions();
    for y in 0..h {
        for x in 0..w {
            let dx = x as f32 + 0.5 - cx;
            let dy = y as f32 + 0.5 - cy;
            if dx * dx + dy * dy <= r * r {
                img.put_pixel(x, y, Rgba(col));
            }
        }
    }
}

/// Drive-like triangle emblem: adaptive foreground (transparent surround) or on white circle/canvas.
fn fixture_drive_like(transparent: bool) -> RgbaImage {
    let n = 256u32;
    let mut img = if transparent {
        RgbaImage::new(n, n)
    } else {
        RgbaImage::from_pixel(n, n, Rgba([252, 252, 254, 255]))
    };
    // Big colourful triangle occupying ~64% of the 256px adaptive frame (like Android 66/108dp safe zone)
    fill_triangle(&mut img, (128.0, 44.0), (42.0, 202.0), (214.0, 202.0), [34, 154, 88, 255]);
    fill_triangle(&mut img, (128.0, 44.0), (170.0, 126.0), (214.0, 202.0), [245, 190, 32, 255]);
    fill_triangle(&mut img, (42.0, 202.0), (214.0, 202.0), (128.0, 152.0), [56, 128, 240, 255]);
    // Inner cutout triangle
    let hole = if transparent { [0, 0, 0, 0] } else { [252, 252, 254, 255] };
    fill_triangle(&mut img, (128.0, 108.0), (96.0, 162.0), (160.0, 162.0), hole);
    img
}

/// ShizuWall-like emblem: shield + top antennae (transparent adaptive foreground or on dark circle).
fn fixture_shizuwall_like(transparent: bool) -> RgbaImage {
    let n = 256u32;
    let mut img = if transparent {
        RgbaImage::new(n, n)
    } else {
        RgbaImage::from_pixel(n, n, Rgba([24, 26, 30, 255]))
    };
    // Antennae at top
    fill_rect(&mut img, 92, 34, 102, 74, [90, 210, 120, 255]);
    fill_rect(&mut img, 154, 34, 164, 74, [90, 210, 120, 255]);
    // Shield body + pointed tip at bottom
    fill_rect(&mut img, 64, 68, 192, 162, [58, 196, 104, 255]);
    fill_triangle(&mut img, (64.0, 162.0), (192.0, 162.0), (128.0, 222.0), [58, 196, 104, 255]);
    // Eyes
    fill_circle(&mut img, 104.0, 114.0, 10.0, [245, 248, 250, 255]);
    fill_circle(&mut img, 152.0, 114.0, 10.0, [245, 248, 250, 255]);
    img
}

/// Krylo Manager-like emblem: blue shield with bright inner glyph (transparent or opaque circular bg).
fn fixture_krylo_like(transparent: bool) -> RgbaImage {
    let n = 256u32;
    let mut img = if transparent {
        RgbaImage::new(n, n)
    } else {
        let mut bg = RgbaImage::from_pixel(n, n, Rgba([248, 248, 250, 255]));
        fill_circle(&mut bg, 128.0, 128.0, 120.0, [242, 244, 248, 255]);
        bg
    };
    // Tall blue shield (~64% width, ~74% height)
    fill_rect(&mut img, 54, 36, 202, 158, [38, 112, 232, 255]);
    fill_triangle(&mut img, (54.0, 158.0), (202.0, 158.0), (128.0, 222.0), [38, 112, 232, 255]);
    // Inner white wing mark
    fill_rect(&mut img, 96, 78, 160, 146, [248, 250, 255, 255]);
    img
}

/// Opaque icon whose subject occupies ~88% of the canvas after background removal.
fn fixture_opaque_large_subject() -> RgbaImage {
    let n = 256u32;
    let mut img = RgbaImage::from_pixel(n, n, Rgba([250, 250, 252, 255]));
    // Shield filling 86% height (y=18..238, x=24..232) on white background
    fill_rect(&mut img, 24, 18, 232, 168, [40, 118, 235, 255]);
    fill_triangle(&mut img, (24.0, 168.0), (232.0, 168.0), (128.0, 238.0), [40, 118, 235, 255]);
    img
}

fn run_pipeline(
    img: &RgbaImage,
    lp: LucentParams,
    skip_isolation: bool,
    size: u32,
) -> (RgbaImage, batch::JobResult) {
    let cfg = BatchConfig {
        size,
        background: Arc::new(RgbaImage::new(0, 0)),
        placement: Placement::default(),
        segment: if skip_isolation {
            SegmentOptions { mode: SegmentMode::KeepAlpha, ..SegmentOptions::default() }
        } else {
            SegmentOptions::default()
        },
        threads: 1,
        lucent: Some(lp),
        ai: None,
        effects: Default::default(),
        cut_cache: None,
    };
    let job = Job {
        id: "zoom".into(),
        name: "zoom".into(),
        source: Source::Bytes(Arc::new(Vec::new())),
        output: PathBuf::new(),
        segment: None,
        placement: None,
        shape: None,
        backdrop: None,
        skip_isolation,
    };
    batch::process_one(img, &cfg, &job)
}

fn subject_bbox(out: &RgbaImage, bd: [u8; 3]) -> (u32, u32, u32, u32) {
    let (w, h) = out.dimensions();
    let (mut x0, mut y0, mut x1, mut y1) = (w, h, 0u32, 0u32);
    for (x, y, p) in out.enumerate_pixels() {
        if p[3] < 24 {
            continue;
        }
        let dr = (p[0] as i32 - bd[0] as i32).abs();
        let dg = (p[1] as i32 - bd[1] as i32).abs();
        let db = (p[2] as i32 - bd[2] as i32).abs();
        if dr.max(dg).max(db) > 14 {
            x0 = x0.min(x);
            y0 = y0.min(y);
            x1 = x1.max(x + 1);
            y1 = y1.max(y + 1);
        }
    }
    (x0, y0, x1, y1)
}

fn metrics(out: &RgbaImage, bd: [u8; 3]) -> (f32, f32, f32) {
    let n = out.width() as f32;
    let (x0, y0, x1, y1) = subject_bbox(out, bd);
    let w_pct = (x1.saturating_sub(x0)) as f32 / n;
    let h_pct = (y1.saturating_sub(y0)) as f32 / n;
    let min_pad = [x0, y0, out.width().saturating_sub(x1), out.height().saturating_sub(y1)]
        .into_iter()
        .min()
        .unwrap_or(0) as f32
        / n;
    (w_pct, h_pct, min_pad)
}

fn dark_squircle() -> LucentParams {
    LucentParams {
        backdrop: [24, 24, 28, 255],
        shape: PlateShape::Squircle(Default::default()),
        keep_composition: true,
        rim: 0.0,
        ..LucentParams::dark()
    }
}

fn light_squircle() -> LucentParams {
    LucentParams {
        backdrop: [242, 242, 247, 255],
        shape: PlateShape::Squircle(Default::default()),
        keep_composition: true,
        rim: 0.0,
        ..LucentParams::light()
    }
}

#[test]
fn crea_dall_app_auto_scale_has_balanced_margin_and_matches_studio() {
    let cases = [
        ("drive_adaptive", fixture_drive_like(true), true),
        ("drive_opaque", fixture_drive_like(false), false),
        ("shizuwall_adaptive", fixture_shizuwall_like(true), true),
        ("shizuwall_opaque", fixture_shizuwall_like(false), false),
        ("krylo_adaptive", fixture_krylo_like(true), true),
        ("krylo_opaque", fixture_krylo_like(false), false),
        ("opaque_large_subject", fixture_opaque_large_subject(), false),
    ];

    let save_dir = std::env::var("ZOOM_SHOT_DIR").ok().map(PathBuf::from);
    if let Some(d) = &save_dir {
        let _ = std::fs::create_dir_all(d);
    }

    let mut failures = Vec::new();
    for (name, img, alpha_fg) in &cases {
        for (theme, lp) in [("dark", dark_squircle()), ("light", light_squircle())] {
            let bd = [lp.backdrop[0], lp.backdrop[1], lp.backdrop[2]];
            let (out, res) = run_pipeline(img, lp.clone(), *alpha_fg, 192);
            assert!(res.ok, "{name}/{theme} failed");
            if let Some(d) = &save_dir {
                let _ = out.save(d.join(format!("{name}_{theme}.png")));
            }
            let (w_pct, h_pct, min_pad) = metrics(&out, bd);
            let max_side = w_pct.max(h_pct);
            println!(
                "{name:22} [{theme:5}] max_side={:.1}% (w={:.1}%, h={:.1}%) min_pad={:.1}% notes={:?}",
                max_side * 100.0,
                w_pct * 100.0,
                h_pct * 100.0,
                min_pad * 100.0,
                res.notes
            );
            // Balanced automatic framing on squircle: neither bloated near edges (> 76%)
            // nor tiny (< 52%), with clear visible padding (>= 11.5% per side).
            if max_side > 0.76 {
                failures.push(format!(
                    "{name}/{theme}: excessive auto zoom! max_side={:.1}% > 76%, min_pad={:.1}%",
                    max_side * 100.0,
                    min_pad * 100.0
                ));
            }
            if min_pad < 0.115 {
                failures.push(format!(
                    "{name}/{theme}: padding too tight ({:.1}% < 11.5%), max_side={:.1}%",
                    min_pad * 100.0,
                    max_side * 100.0
                ));
            }
            if max_side < 0.52 {
                failures.push(format!(
                    "{name}/{theme}: subject too small ({:.1}% < 52%)",
                    max_side * 100.0
                ));
            }
        }
    }
    assert!(failures.is_empty(), "{}", failures.join("\n"));

    // Consistency between Crea dall'app (alpha_fg=true) and Studio (opaque or skip_isolation=false)
    // for the same icon artwork under identical pack settings:
    for (name, adaptive, opaque) in [
        ("drive", fixture_drive_like(true), fixture_drive_like(false)),
        ("shizuwall", fixture_shizuwall_like(true), fixture_shizuwall_like(false)),
        ("krylo", fixture_krylo_like(true), fixture_krylo_like(false)),
    ] {
        let lp = dark_squircle();
        let bd = [lp.backdrop[0], lp.backdrop[1], lp.backdrop[2]];
        let (out_app, _) = run_pipeline(&adaptive, lp.clone(), true, 192);
        let (out_studio, _) = run_pipeline(&opaque, lp, false, 192);
        let (aw, ah, _) = metrics(&out_app, bd);
        let (sw, sh, _) = metrics(&out_studio, bd);
        let diff = (aw.max(ah) - sw.max(sh)).abs();
        assert!(
            diff <= 0.08,
            "{name}: Crea dall'app ({:.1}%) diverges from Studio ({:.1}%) by {:.1}%",
            aw.max(ah) * 100.0,
            sw.max(sh) * 100.0,
            diff * 100.0
        );
    }
}

#[test]
fn explicit_manual_zoom_and_full_bleed_remain_unrestricted() {
    let drive = fixture_drive_like(true);
    let lp_def = dark_squircle();
    let bd = [lp_def.backdrop[0], lp_def.backdrop[1], lp_def.backdrop[2]];
    let (out_def, _) = run_pipeline(&drive, lp_def.clone(), true, 192);
    let (dw, dh, _) = metrics(&out_def, bd);
    let def_max = dw.max(dh);

    // 1) Explicit manual zoom (glyph_scale = 1.35) MUST actually enlarge past the default auto cap
    let mut lp_zoom = lp_def.clone();
    lp_zoom.glyph_scale = 1.35;
    let (out_zoom, _) = run_pipeline(&drive, lp_zoom, true, 192);
    let (zw, zh, _) = metrics(&out_zoom, bd);
    assert!(
        zw.max(zh) >= def_max + 0.14,
        "explicit manual glyph_scale=1.35 was suppressed: def={:.1}%, zoom={:.1}%",
        def_max * 100.0,
        zw.max(zh) * 100.0
    );

    // 2) Explicit FullBleed strategy MUST remain unrestricted
    let mut lp_fb = lp_def;
    lp_fb.strategy = GlyphStrategy::FullBleed;
    let (out_fb, _) = run_pipeline(&drive, lp_fb, true, 192);
    let (fw, fh, _) = metrics(&out_fb, bd);
    assert!(
        fw.max(fh) > def_max + 0.10,
        "explicit FullBleed was suppressed: def={:.1}%, full_bleed={:.1}%",
        def_max * 100.0,
        fw.max(fh) * 100.0
    );
}
