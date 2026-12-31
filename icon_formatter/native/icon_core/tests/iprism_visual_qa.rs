use icon_core::batch::{process_one, BatchConfig, Job, Source};
use icon_core::compose::Placement;
use icon_core::effects::Effects;
use icon_core::lucent::LucentParams;
use icon_core::segment::{SegmentMode, SegmentOptions};
use image::{imageops, Rgba, RgbaImage};
use std::path::{Path, PathBuf};
use std::sync::Arc;

fn blend_over(dst: &mut RgbaImage, src: &RgbaImage, ox: u32, oy: u32) {
    for y in 0..src.height() {
        for x in 0..src.width() {
            let p = src.get_pixel(x, y);
            if p[3] == 0 {
                continue;
            }
            let bg = dst.get_pixel(ox + x, oy + y);
            let a = p[3] as f32 / 255.0;
            let r = (p[0] as f32 * a + bg[0] as f32 * (1.0 - a)).round() as u8;
            let g = (p[1] as f32 * a + bg[1] as f32 * (1.0 - a)).round() as u8;
            let b = (p[2] as f32 * a + bg[2] as f32 * (1.0 - a)).round() as u8;
            dst.put_pixel(ox + x, oy + y, Rgba([r, g, b, 255]));
        }
    }
}

fn resolve_iprism_fixture_dir() -> Option<PathBuf> {
    if let Ok(env_dir) = std::env::var("IPRISM_FIXTURE_DIR") {
        let p = PathBuf::from(env_dir);
        if p.exists() {
            return Some(p);
        }
    }
    let rel = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../../perf-test/iprism/all_icons");
    if rel.exists() {
        return Some(rel);
    }
    None
}

fn resolve_out_dir() -> PathBuf {
    let dir = std::env::var("IPRISM_OUT_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|_| std::env::temp_dir().join("nstudio_iprism_qa"));
    let _ = std::fs::create_dir_all(&dir);
    dir
}

#[test]
fn generate_iprism_dark_and_light_comparison_pngs() {
    let Some(base) = resolve_iprism_fixture_dir() else {
        eprintln!("SKIPPED: iPrism fixture dir not found (set IPRISM_FIXTURE_DIR or place fixtures under ../../../../perf-test/iprism/all_icons)");
        return;
    };
    let out_dir = resolve_out_dir();
    for fname in ["iprism_dark_test.png", "iprism_light_test.png", "iprism_light_enhanced.png"] {
        let p = out_dir.join(fname);
        if p.exists() {
            let _ = std::fs::remove_file(&p);
        }
    }
    let files = [
        ("roblox", base.join(r"main\roblox.png")),
        ("seal", base.join(r"main\seal_downloader.png")),
        ("settings", base.join(r"main\settings_alt_01.png")),
        ("chatgpt", base.join(r"main\chatgpt.png")),
        ("capcut", base.join(r"main\capcut.png")),
        ("gboard", base.join(r"main\gboard.png")),
        ("github", base.join(r"main\github.png")),
        ("grok", base.join(r"main\grok.png")),
        ("calendar_1", base.join(r"calclock\calendar_1.png")),
        ("copilot", base.join(r"main\copilot.png")),
        ("contacts", base.join(r"main\contacts.png")),
        ("contacts_google", base.join(r"main\contacts_google.png")),
        ("excel", base.join(r"main\excel.png")),
        ("camera", base.join(r"main\camera.png")),
        ("camera_google", base.join(r"main\camera_google.png")),
        ("gallery", base.join(r"main\gallery.png")),
        ("notion", base.join(r"main\notion.png")),
        ("translate_google", base.join(r"main\translate_google.png")),
        ("maps", base.join(r"main\maps.png")),
        ("hoyolab", base.join(r"main\hoyolab.png")),
    ];

    let cell = 192u32;
    let pad = 20u32;
    let cols = 2u32;
    let pairs_per_row = 2u32;
    let rows = ((files.len() as u32) + pairs_per_row - 1) / pairs_per_row;
    let w = pad + pairs_per_row * (cols * cell + pad * 2);
    let h = pad + rows * (cell + pad);

    let mut dark_sheet = RgbaImage::from_pixel(w, h, Rgba([14, 14, 17, 255]));
    let mut light_sheet = RgbaImage::from_pixel(w, h, Rgba([226, 226, 232, 255]));
    let mut light_enh_sheet = RgbaImage::from_pixel(w, h, Rgba([226, 226, 232, 255]));

    let bg = Arc::new(RgbaImage::new(cell, cell));
    let dark_cfg = BatchConfig {
        size: cell,
        background: bg.clone(),
        placement: Placement::default(),
        segment: SegmentOptions {
            mode: SegmentMode::Auto,
            ..SegmentOptions::default()
        },
        threads: 2,
        lucent: Some(LucentParams::dark()),
        ai: None,
        effects: Effects::default(),
        cut_cache: None,
    };
    let light_cfg = BatchConfig {
        size: cell,
        background: bg.clone(),
        placement: Placement::default(),
        segment: SegmentOptions {
            mode: SegmentMode::Auto,
            ..SegmentOptions::default()
        },
        threads: 2,
        lucent: Some(LucentParams::light()),
        ai: None,
        effects: Effects::default(),
        cut_cache: None,
    };
    let light_enh_cfg = BatchConfig {
        size: cell,
        background: bg,
        placement: Placement::default(),
        segment: SegmentOptions {
            mode: SegmentMode::Auto,
            ..SegmentOptions::default()
        },
        threads: 2,
        lucent: Some(LucentParams::light()),
        ai: None,
        effects: Effects { sharpen: 0.50, ..Effects::default() },
        cut_cache: None,
    };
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

    for (idx, (name, path)) in files.iter().enumerate() {
        let img = image::open(path).expect("open iprism icon").to_rgba8();
        let orig_resized = imageops::resize(&img, cell, cell, imageops::FilterType::Lanczos3);
        let (dark_out, dark_res) = process_one(&img, &dark_cfg, &job);
        let (light_out, light_res) = process_one(&img, &light_cfg, &job);
        let (light_enh_out, _) = process_one(&img, &light_enh_cfg, &job);

        println!(
            "{name}: dark(method={}, ok={}, notes={:?}) | light(method={}, ok={}, notes={:?})",
            dark_res.method, dark_res.ok, dark_res.notes, light_res.method, light_res.ok, light_res.notes
        );

        let r = (idx as u32) / pairs_per_row;
        let c = (idx as u32) % pairs_per_row;
        let ox = pad + c * (cols * cell + pad * 2);
        let oy = pad + r * (cell + pad);

        blend_over(&mut dark_sheet, &orig_resized, ox, oy);
        blend_over(&mut dark_sheet, &dark_out, ox + cell + 8, oy);

        blend_over(&mut light_sheet, &orig_resized, ox, oy);
        blend_over(&mut light_sheet, &light_out, ox + cell + 8, oy);

        blend_over(&mut light_enh_sheet, &orig_resized, ox, oy);
        blend_over(&mut light_enh_sheet, &light_enh_out, ox + cell + 8, oy);
    }

    dark_sheet
        .save(out_dir.join("iprism_dark_test.png"))
        .expect("save dark sheet");
    light_sheet
        .save(out_dir.join("iprism_light_test.png"))
        .expect("save light sheet");
    light_enh_sheet
        .save(out_dir.join("iprism_light_enhanced.png"))
        .expect("save light enhanced sheet");
}

#[test]
fn generate_plate_replace_comparison_pngs() {
    let Some(base) = resolve_iprism_fixture_dir() else {
        eprintln!("SKIPPED: iPrism fixture dir not found (set IPRISM_FIXTURE_DIR or place fixtures under ../../../../perf-test/iprism/all_icons)");
        return;
    };
    let out_dir = resolve_out_dir();
    for fname in ["_plate_replace_dark.png", "_plate_replace_light.png"] {
        let p = out_dir.join(fname);
        if p.exists() {
            let _ = std::fs::remove_file(&p);
        }
    }

    let cell = 192u32;
    // Mixed test set:
    // 1. White symbol inside vivid blue container + glossy rim
    let mut white_on_blue = RgbaImage::new(cell, cell);
    // 2. Light-grey/white glyph on pure white background + glossy rim
    let mut light_on_white = RgbaImage::new(cell, cell);
    for y in 0..cell {
        for x in 0..cell {
            let edge = x < 6 || y < 6 || x + 6 >= cell || y + 6 >= cell;
            // 1: blue container + glossy rim + white cross
            let in_cross = (x >= 76 && x < 116 && y >= 48 && y < 144) || (y >= 76 && y < 116 && x >= 48 && x < 144);
            let px1 = if edge {
                Rgba([245, 245, 250, 255])
            } else if in_cross {
                Rgba([255, 255, 255, 255])
            } else {
                Rgba([20, 110, 235, 255])
            };
            white_on_blue.put_pixel(x, y, px1);

            // 2: white background + glossy rim + light-grey circle logo
            let dx = x as f32 - 96.0;
            let dy = y as f32 - 96.0;
            let r = (dx * dx + dy * dy).sqrt();
            let px2 = if edge {
                Rgba([215, 215, 222, 255])
            } else if (28.0..=52.0).contains(&r) {
                Rgba([218, 220, 226, 255])
            } else {
                Rgba([252, 252, 254, 255])
            };
            light_on_white.put_pixel(x, y, px2);
        }
    }

    let items: Vec<(&str, RgbaImage)> = vec![
        ("white_on_blue_rim", white_on_blue),
        ("light_on_white_rim", light_on_white),
        ("excel_full_color", image::open(base.join(r"main\excel.png")).expect("excel").to_rgba8()),
        ("translate_mixed", image::open(base.join(r"main\translate_google.png")).expect("translate").to_rgba8()),
        ("gallery_full_color", image::open(base.join(r"main\gallery.png")).expect("gallery").to_rgba8()),
        ("notion_white", image::open(base.join(r"main\notion.png")).expect("notion").to_rgba8()),
    ];

    let pad = 20u32;
    let w = pad + 2 * cell + 8 + pad;
    let h = pad + (items.len() as u32) * (cell + pad);
    let mut dark_sheet = RgbaImage::from_pixel(w, h, Rgba([14, 14, 17, 255]));
    let mut light_sheet = RgbaImage::from_pixel(w, h, Rgba([226, 226, 232, 255]));

    let bg = Arc::new(RgbaImage::new(cell, cell));
    let mut lp_dark = LucentParams::dark();
    lp_dark.plate_replace = true;
    let mut lp_light = LucentParams::light();
    lp_light.plate_replace = true;

    let dark_cfg = BatchConfig {
        size: cell,
        background: bg.clone(),
        placement: Placement::default(),
        segment: SegmentOptions { mode: SegmentMode::Auto, ..SegmentOptions::default() },
        threads: 2,
        lucent: Some(lp_dark),
        ai: None,
        effects: Effects::default(),
        cut_cache: None,
    };
    let light_cfg = BatchConfig {
        size: cell,
        background: bg,
        placement: Placement::default(),
        segment: SegmentOptions { mode: SegmentMode::Auto, ..SegmentOptions::default() },
        threads: 2,
        lucent: Some(lp_light),
        ai: None,
        effects: Effects::default(),
        cut_cache: None,
    };
    let job = Job {
        id: "pr".into(),
        name: "pr".into(),
        source: Source::Bytes(Default::default()),
        output: PathBuf::from("unused.png"),
        segment: None,
        placement: None,
        skip_isolation: false,
        shape: None,
        backdrop: None,
    };

    for (idx, (_name, src)) in items.iter().enumerate() {
        let orig_resized = imageops::resize(src, cell, cell, imageops::FilterType::Lanczos3);
        let (dark_out, dark_res) = process_one(src, &dark_cfg, &job);
        let (light_out, light_res) = process_one(src, &light_cfg, &job);
        println!("{_name}: dark={:?} | light={:?}", dark_res.notes, light_res.notes);
        let oy = pad + (idx as u32) * (cell + pad);
        blend_over(&mut dark_sheet, &orig_resized, pad, oy);
        blend_over(&mut dark_sheet, &dark_out, pad + cell + 8, oy);
        blend_over(&mut light_sheet, &orig_resized, pad, oy);
        blend_over(&mut light_sheet, &light_out, pad + cell + 8, oy);
    }

    dark_sheet.save(out_dir.join("_plate_replace_dark.png")).expect("save plate replace dark");
    light_sheet.save(out_dir.join("_plate_replace_light.png")).expect("save plate replace light");
}

#[test]
fn generate_iliquidos_plate_replace_pngs() {
    let Some(base) = std::env::var("ILIQUIDOS_FIXTURE_DIR")
        .ok()
        .map(PathBuf::from)
        .filter(|p| p.exists())
    else {
        eprintln!("SKIPPED: iliquidos fixture dir not configured (set ILIQUIDOS_FIXTURE_DIR)");
        return;
    };
    let out_dir = resolve_out_dir();
    let cell = 192u32;
    let names = ["notion.png", "excel.png", "gallery.png", "gmail.png", "chrome.png", "chatgpt.png", "whatsapp.png", "maps.png", "settings.png", "github.png", "star_rail.png", "netflix.png", "spotify.png", "discord.png"];
    let mut items = Vec::new();
    for fn_name in names {
        let p = base.join(fn_name);
        if p.exists() {
            items.push((fn_name, image::open(&p).expect(fn_name).to_rgba8()));
        }
    }
    let pad = 20u32;
    let w = pad + 2 * cell + 8 + pad;
    let h = pad + (items.len() as u32) * (cell + pad);
    let mut dark_sheet = RgbaImage::from_pixel(w, h, Rgba([14, 14, 17, 255]));
    let mut light_sheet = RgbaImage::from_pixel(w, h, Rgba([226, 226, 232, 255]));

    let bg = Arc::new(RgbaImage::new(cell, cell));
    let mut lp_dark = LucentParams::dark();
    lp_dark.plate_replace = true;
    let mut lp_light = LucentParams::light();
    lp_light.plate_replace = true;

    let dark_cfg = BatchConfig {
        size: cell,
        background: bg.clone(),
        placement: Placement::default(),
        segment: SegmentOptions { mode: SegmentMode::Auto, ..SegmentOptions::default() },
        threads: 2,
        lucent: Some(lp_dark),
        ai: None,
        effects: Effects::default(),
        cut_cache: None,
    };
    let light_cfg = BatchConfig {
        size: cell,
        background: bg,
        placement: Placement::default(),
        segment: SegmentOptions { mode: SegmentMode::Auto, ..SegmentOptions::default() },
        threads: 2,
        lucent: Some(lp_light),
        ai: None,
        effects: Effects::default(),
        cut_cache: None,
    };
    let job = Job {
        id: "iliq".into(),
        name: "iliq".into(),
        source: Source::Bytes(Default::default()),
        output: PathBuf::from("unused.png"),
        segment: None,
        placement: None,
        skip_isolation: false,
        shape: None,
        backdrop: None,
    };

    for (idx, (_name, src)) in items.iter().enumerate() {
        let orig_resized = imageops::resize(src, cell, cell, imageops::FilterType::Lanczos3);
        let (dark_out, _) = process_one(src, &dark_cfg, &job);
        let (light_out, _) = process_one(src, &light_cfg, &job);
        let oy = pad + (idx as u32) * (cell + pad);
        blend_over(&mut dark_sheet, &orig_resized, pad, oy);
        blend_over(&mut dark_sheet, &dark_out, pad + cell + 8, oy);
        blend_over(&mut light_sheet, &orig_resized, pad, oy);
        blend_over(&mut light_sheet, &light_out, pad + cell + 8, oy);
    }

    dark_sheet.save(out_dir.join("_iliquidos_plate_replace_dark.png")).expect("save iliq dark");
    light_sheet.save(out_dir.join("_iliquidos_plate_replace_light.png")).expect("save iliq light");
}
