//! Step 5 end-to-end verification suite:
//! - iPrismos Dark real batch (when `IPRISM_DIR` env var is provided)
//! - 100% full-bleed pack under Plate-to-Plate Ratio Lock (Dark & Light)
//! - 80% pack under Plate-to-Plate Ratio Lock (Dark & Light)
//! - Base system apps (real alpha skip, <256px enhancer, dual-app badge removal)
//! - 6-app partial pack simulation via `iconpack::build`

use icon_core::batch::{process_one, BatchConfig, Job, Source};
use icon_core::compose::Placement;
use icon_core::effects::Effects;
use icon_core::enhancer::{enhance_glyph, strip_corner_badge, EnhanceMode};
use icon_core::iconpack::{build, IconPackEntry};
use icon_core::imageops::{alpha_bbox, write_png};
use icon_core::lucent::LucentParams;
use icon_core::ratio_lock::{detect_existing_plate, has_real_alpha_margin, MasterSymbol};
use icon_core::segment::{isolate, SegmentMode, SegmentOptions};
use image::{Rgba, RgbaImage};
use std::path::PathBuf;
use std::sync::Arc;

fn make_plate_source(size: u32, margin: u32, symbol_ratio: f32) -> RgbaImage {
    let mut img = RgbaImage::new(size, size);
    let p0 = margin;
    let p1 = size - margin;
    for y in p0..p1 {
        for x in p0..p1 {
            img.put_pixel(x, y, Rgba([22, 22, 26, 255]));
        }
    }
    let pw = (p1 - p0) as f32;
    let sw = (pw * symbol_ratio).round() as u32;
    let s0 = p0 + ((p1 - p0).saturating_sub(sw)) / 2;
    let s1 = s0 + sw;
    for y in s0..s1 {
        for x in s0..s1 {
            img.put_pixel(x, y, Rgba([245, 245, 245, 255]));
        }
    }
    img
}

fn dark_and_light_configs() -> (BatchConfig, BatchConfig) {
    let mut dark_lp = LucentParams::default();
    dark_lp.backdrop = [0, 0, 0, 255];
    dark_lp.ink = [242, 242, 242];
    dark_lp.nothing_tone = true;

    let mut light_lp = LucentParams::default();
    light_lp.backdrop = [255, 255, 255, 255];
    light_lp.ink = [28, 28, 28];
    light_lp.nothing_tone = true;

    let bg = Arc::new(RgbaImage::new(512, 512));
    let dark_cfg = BatchConfig {
        size: 512,
        background: bg.clone(),
        placement: Placement::default(),
        segment: SegmentOptions::default(),
        threads: 2,
        lucent: Some(dark_lp),
        ai: None,
        effects: Effects::default(),
        cut_cache: None,
    };
    let light_cfg = BatchConfig {
        size: 512,
        background: bg,
        placement: Placement::default(),
        segment: SegmentOptions::default(),
        threads: 2,
        lucent: Some(light_lp),
        ai: None,
        effects: Effects::default(),
        cut_cache: None,
    };
    (dark_cfg, light_cfg)
}

#[test]
fn step5_full_bleed_100_and_80_packs_sync_dark_light() {
    let (dark_cfg, light_cfg) = dark_and_light_configs();
    let job = Job {
        id: "test".into(),
        name: "test".into(),
        source: Source::Bytes(Default::default()),
        output: PathBuf::from("unused.png"),
        segment: None,
        placement: None,
        skip_isolation: false,
        shape: None,
        backdrop: None,
    };

    // 100% full-bleed artwork (heterogeneous perimeter like Maps/Gboard/Clock)
    let mut src_100 = RgbaImage::new(256, 256);
    for y in 0..256 {
        for x in 0..256 {
            let c = if (x / 24 + y / 24) % 2 == 0 {
                Rgba([34, 140, 230, 255])
            } else {
                Rgba([240, 185, 45, 255])
            };
            src_100.put_pixel(x, y, c);
        }
    }
    assert!(icon_core::ratio_lock::is_full_bleed_artwork(&src_100));
    let (dark_100, res_d100) = process_one(&src_100, &dark_cfg, &job);
    let (light_100, res_l100) = process_one(&src_100, &light_cfg, &job);
    assert!(res_d100.ok && res_l100.ok);
    assert_eq!(dark_100.dimensions(), (512, 512));
    assert_eq!(light_100.dimensions(), (512, 512));
    // Corners outside the N-Studio squircle must be cleanly clipped (`alpha == 0`)
    assert_eq!(dark_100.get_pixel(2, 2)[3], 0, "full-bleed 100% must clip to squircle plate");
    assert_eq!(light_100.get_pixel(2, 2)[3], 0, "full-bleed 100% light must clip to squircle plate");
    assert!(dark_100.get_pixel(256, 256)[3] > 200, "full-bleed center must remain opaque");

    // Bug 2: Solid black square background (Calendar 1-31 / Copilot) & solid orange (ATM)
    // must be 100% transparent around the symbol so Layer 0 (N-Studio Dark vs Light plate) shows!
    let mut atm_bg = RgbaImage::from_pixel(192, 192, Rgba([235, 95, 20, 255]));
    for y in 72..120 {
        for x in 72..120 {
            atm_bg.put_pixel(x, y, Rgba([255, 255, 255, 255]));
        }
    }
    let (atm_dark, _) = process_one(&atm_bg, &dark_cfg, &job);
    let (atm_light, _) = process_one(&atm_bg, &light_cfg, &job);
    // Layer 0 pixel at (64, 64) outside central symbol must be black in Dark and white in Light (never orange!)
    assert!(atm_dark.get_pixel(64, 64)[0] < 30, "ATM dark plate must replace orange bg");
    assert!(atm_light.get_pixel(64, 64)[0] > 225, "ATM light plate must replace orange bg");

    let mut black_bg = RgbaImage::from_pixel(192, 192, Rgba([0, 0, 0, 255]));
    for y in 72..120 {
        for x in 72..120 {
            black_bg.put_pixel(x, y, Rgba([242, 242, 242, 255]));
        }
    }
    assert!(!icon_core::ratio_lock::is_full_bleed_artwork(&black_bg));
    let (cal_out, cal_res) = process_one(&black_bg, &light_cfg, &job);
    assert!(cal_res.ok);
    assert_ne!(cal_res.method, "full_bleed:100");
    // On Light plate, the removed black background must reveal the white plate, not a black square!
    assert!(cal_out.get_pixel(64, 64)[0] > 225, "black background must be stripped on Light plate");

    // Bug 2: Smooth gradient background (Flow-style) must be stripped cleanly by edge-stop cutout
    let mut grad_bg = RgbaImage::new(192, 192);
    for y in 0..192 {
        for x in 0..192 {
            let t = (x + y) as f32 / 384.0;
            grad_bg.put_pixel(
                x,
                y,
                Rgba([(240.0 * (1.0 - t) + 40.0 * t) as u8, 120, (40.0 * (1.0 - t) + 220.0 * t) as u8, 255]),
            );
        }
    }
    for y in 70..122 {
        for x in 70..122 {
            grad_bg.put_pixel(x, y, Rgba([255, 255, 255, 255]));
        }
    }
    let grad_cut = icon_core::core_v2::gradient_edge_stop_cutout(&grad_bg);
    assert!(grad_cut.is_some(), "gradient background must be stripped by edge-stop cutout");

    // 80% pack
    let src_80 = make_plate_source(256, 16, 0.80);
    assert!(detect_existing_plate(&src_80, false).is_some());
    let (dark_80, res_d80) = process_one(&src_80, &dark_cfg, &job);
    let (light_80, res_l80) = process_one(&src_80, &light_cfg, &job);
    assert!(res_d80.ok && res_l80.ok);
    assert_eq!(
        alpha_bbox(&dark_80, 20),
        alpha_bbox(&light_80, 20),
        "Dark and Light plates must share identical coordinates"
    );
}

#[test]
fn step5_base_system_apps_alpha_skip_upscale_and_badge_removal() {
    // 1. Clean transparent adaptive foreground (>15% perimeter alpha == 0) skips cutout
    let mut fg = RgbaImage::new(192, 192);
    for y in 64..128 {
        for x in 64..128 {
            fg.put_pixel(x, y, Rgba([30, 150, 250, 255]));
        }
    }
    assert!(has_real_alpha_margin(&fg));
    let seg = isolate(&fg, &SegmentOptions { mode: SegmentMode::KeepAlpha, ..Default::default() });
    let master = MasterSymbol::from_isolated(&seg, false, None);
    assert_eq!(master.image.dimensions(), (512, 512));
    assert!(!master.opaque_source);

    // 2. Small source (<256px) upscaled cleanly by Enhancer
    let enhanced = enhance_glyph(&fg, EnhanceMode::Crisp);
    assert_eq!(enhanced.dimensions(), (384, 384));

    // 3. Dual-app corner badge removal
    let mut badged = fg.clone();
    for y in 154..176 {
        for x in 154..176 {
            badged.put_pixel(x, y, Rgba([215, 25, 33, 255]));
        }
    }
    assert!(strip_corner_badge(&mut badged));
    assert_eq!(badged.get_pixel(160, 160)[3], 0);
    assert_eq!(badged.get_pixel(96, 96)[3], 255);
}

#[test]
fn step5_partial_pack_6_apps_simulation() {
    let tmp = std::env::temp_dir().join(format!("nstudio_step5_pack6_{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&tmp);
    std::fs::create_dir_all(&tmp).unwrap();

    let icon_png = tmp.join("icon.png");
    let sample = make_plate_source(192, 12, 0.80);
    write_png(&sample, &icon_png).unwrap();

    let apps: Vec<IconPackEntry> = (1..=6)
        .map(|i| IconPackEntry {
            label: format!("App {i}"),
            package: format!("com.example.app{i}"),
            activity: format!("com.example.app{i}.MainActivity"),
            png: icon_png.clone(),
            calendar_day: 0,
            clock: false,
            night_png: PathBuf::new(),
        })
        .collect();

    let out_dir = tmp.join("out_pack");
    let res = build(&apps, &out_dir, "Beta Partial 6", None).unwrap();
    assert_eq!(res.icons, 6);
    let appfilter = std::fs::read_to_string(out_dir.join("res/xml/appfilter.xml")).unwrap();
    for i in 1..=6 {
        assert!(appfilter.contains(&format!("com.example.app{i}")));
    }
    let _ = std::fs::remove_dir_all(&tmp);
}

#[test]
fn step5_real_iprismos_dark_sample_if_present() {
    let Ok(dir) = std::env::var("IPRISM_DIR") else {
        return;
    };
    let root = PathBuf::from(dir);
    if !root.exists() {
        return;
    }
    let mut files = Vec::new();
    fn collect(d: &std::path::Path, out: &mut Vec<PathBuf>, limit: usize) {
        if out.len() >= limit {
            return;
        }
        if let Ok(entries) = std::fs::read_dir(d) {
            for e in entries.flatten() {
                let p = e.path();
                if p.is_dir() {
                    collect(&p, out, limit);
                } else if p.extension().and_then(|s| s.to_str()) == Some("png") {
                    out.push(p);
                    if out.len() >= limit {
                        return;
                    }
                }
            }
        }
    }
    collect(&root, &mut files, 15);
    assert!(!files.is_empty(), "IPRISM_DIR contained no PNGs");

    let (dark_cfg, light_cfg) = dark_and_light_configs();
    let job = Job {
        id: "iprism".into(),
        name: "iprism".into(),
        source: Source::Bytes(Default::default()),
        output: PathBuf::from("unused.png"),
        segment: None,
        placement: None,
        skip_isolation: false,
        shape: None,
        backdrop: None,
    };

    let mut pre_plated = 0usize;
    let mut exact_1_to_1 = 0usize;
    for p in &files {
        let img = icon_core::imageops::decode_file(p).unwrap();
        if let Some(pbox) = detect_existing_plate(&img, false) {
            pre_plated += 1;
            if let Some((glyph, _, _)) = icon_core::ratio_lock::extract_preplated_1_to_1(&img, pbox) {
                if glyph.width() > 0 && glyph.height() > 0 {
                    exact_1_to_1 += 1;
                }
            }
        }
        let (d_out, dr) = process_one(&img, &dark_cfg, &job);
        let (l_out, lr) = process_one(&img, &light_cfg, &job);
        assert!(dr.ok && lr.ok);
        assert_eq!(d_out.dimensions(), (512, 512));
        assert_eq!(l_out.dimensions(), (512, 512));
        assert_eq!(
            alpha_bbox(&d_out, 20),
            alpha_bbox(&l_out, 20),
            "Dark and Light iPrismos output must match 1:1 in geometry"
        );
    }
    println!(
        "iPrismos Dark real sample: {} icons processed, {} Pre-Plated detected, {} 1:1 extracted",
        files.len(),
        pre_plated,
        exact_1_to_1
    );
    assert!(pre_plated > 0 && exact_1_to_1 > 0, "expected 1:1 Pre-Plated icons in iPrismos sample");
}
