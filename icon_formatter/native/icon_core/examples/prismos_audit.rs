//! Audits a directory of icons through the N-Studio Lucent pipeline in both
//! dark and light modes, reporting anomalies (empty foregrounds, dark/light
//! low-contrast icons, border artifacts, and dark-mode drift vs reference).
//!
//! Usage: cargo run --release --example prismos_audit -- <IN_DIR> <OUT_DIR> [auto|keep]
use icon_core::{batch, compose, imageops, lucent, segment};
use image::{Rgba, RgbaImage};
use rayon::prelude::*;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::Arc;

#[derive(Clone)]
struct IconMetrics {
    stem: String,
    path: PathBuf,
    dark_img: RgbaImage,
    light_img: RgbaImage,
    src_img: RgbaImage,
    dark_fg_pct: f32,
    light_fg_pct: f32,
    dark_contrast: f32,
    light_contrast: f32,
    dark_drift: f32,
    corner_max_a: u8,
    score_bad: f32,
}

fn lum(r: u8, g: u8, b: u8) -> f32 {
    (0.2126 * r as f32 + 0.7152 * g as f32 + 0.0722 * b as f32) / 255.0
}

fn over_bg(p: Rgba<u8>, bg: [f32; 3]) -> [f32; 3] {
    let a = p[3] as f32 / 255.0;
    [
        (p[0] as f32 / 255.0) * a + bg[0] * (1.0 - a),
        (p[1] as f32 / 255.0) * a + bg[1] * (1.0 - a),
        (p[2] as f32 / 255.0) * a + bg[2] * (1.0 - a),
    ]
}

fn analyze_one(p: &Path, seg_mode: segment::SegmentMode) -> Option<IconMetrics> {
    let src = imageops::decode_file(p).ok()?;
    let stem = p.file_stem()?.to_string_lossy().to_string();
    let size = 192u32;

    let mk_cfg = |lp: lucent::LucentParams| batch::BatchConfig {
        size,
        background: Arc::new(RgbaImage::new(0, 0)),
        placement: compose::Placement::default(),
        segment: segment::SegmentOptions {
            mode: seg_mode,
            ..segment::SegmentOptions::default()
        },
        threads: 1,
        lucent: Some(lp),
        ai: None,
        effects: Default::default(),
        cut_cache: None,
    };

    let job = batch::Job {
        id: stem.clone(),
        name: stem.clone(),
        source: batch::Source::Path(p.to_path_buf()),
        output: PathBuf::new(),
        segment: Some(segment::SegmentOptions {
            mode: seg_mode,
            ..segment::SegmentOptions::default()
        }),
        placement: None,
        skip_isolation: false,
        shape: None,
        backdrop: None,
    };

    let mut lp_dark = lucent::LucentParams::dark();
    lp_dark.backdrop[3] = 0; // inspect pure foreground on dark
    let mut lp_light = lucent::LucentParams::light();
    lp_light.backdrop[3] = 0; // inspect pure foreground on light

    let (fg_dark, _) = batch::process_one(&src, &mk_cfg(lp_dark), &job);
    let (fg_light, _) = batch::process_one(&src, &mk_cfg(lp_light), &job);

    let (full_dark, _) = batch::process_one(&src, &mk_cfg(lucent::LucentParams::dark()), &job);
    let (full_light, _) = batch::process_one(&src, &mk_cfg(lucent::LucentParams::light()), &job);

    let total = (size * size) as f32;
    let dark_fg_cnt = fg_dark.pixels().filter(|q| q[3] >= 180).count();
    let light_fg_cnt = fg_light.pixels().filter(|q| q[3] >= 180).count();
    let dark_fg_pct = dark_fg_cnt as f32 / total;
    let light_fg_pct = light_fg_cnt as f32 / total;

    // Contrast of visible foreground against dark/light plate
    let mut dc_sum = 0.0f32;
    let mut dc_n = 0usize;
    let mut lc_sum = 0.0f32;
    let mut lc_n = 0usize;
    let bg_d = [0.10, 0.10, 0.11];
    let bg_l = [0.92, 0.92, 0.94];
    for (pd, pl) in fg_dark.pixels().zip(fg_light.pixels()) {
        if pd[3] >= 120 {
            let c = over_bg(*pd, bg_d);
            let l = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
            dc_sum += (l - 0.10).abs();
            dc_n += 1;
        }
        if pl[3] >= 120 {
            let c = over_bg(*pl, bg_l);
            let l = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2];
            lc_sum += (0.92 - l).abs();
            lc_n += 1;
        }
    }
    let dark_contrast = if dc_n > 0 { dc_sum / dc_n as f32 } else { 0.0 };
    let light_contrast = if lc_n > 0 { lc_sum / lc_n as f32 } else { 0.0 };

    // Drift between resized source and dark render (for Prismos-like reference packs)
    let src_res = imageops::resize(&src, size, size);
    let mut drift_sum = 0.0f32;
    let mut drift_n = 0usize;
    for (s, d) in src_res.pixels().zip(fg_dark.pixels()) {
        if s[3] >= 200 && d[3] >= 200 {
            let dr = (s[0] as f32 - d[0] as f32).abs()
                + (s[1] as f32 - d[1] as f32).abs()
                + (s[2] as f32 - d[2] as f32).abs();
            drift_sum += dr / (3.0 * 255.0);
            drift_n += 1;
        }
    }
    let dark_drift = if drift_n > 0 { drift_sum / drift_n as f32 } else { 0.0 };

    let corner_max_a = [
        full_dark.get_pixel(2, 2)[3],
        full_dark.get_pixel(size - 3, 2)[3],
        full_dark.get_pixel(2, size - 3)[3],
        full_dark.get_pixel(size - 3, size - 3)[3],
    ]
    .into_iter()
    .max()
    .unwrap_or(0);

    let mut score_bad = 0.0f32;
    if dark_fg_pct < 0.015 {
        score_bad += 5.0;
    }
    if light_fg_pct < 0.015 {
        score_bad += 5.0;
    }
    if dark_contrast < 0.15 {
        score_bad += (0.15 - dark_contrast) * 10.0;
    }
    if light_contrast < 0.15 {
        score_bad += (0.15 - light_contrast) * 10.0;
    }
    if dark_drift > 0.18 {
        score_bad += (dark_drift - 0.18) * 5.0;
    }
    if corner_max_a > 20 {
        score_bad += 1.0;
    }

    Some(IconMetrics {
        stem,
        path: p.to_path_buf(),
        dark_img: full_dark,
        light_img: full_light,
        src_img: src_res,
        dark_fg_pct,
        light_fg_pct,
        dark_contrast,
        light_contrast,
        dark_drift,
        corner_max_a,
        score_bad,
    })
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.len() < 2 {
        eprintln!("Usage: prismos_audit <IN_DIR> <OUT_DIR> [auto|keep]");
        std::process::exit(1);
    }
    let in_dir = PathBuf::from(&args[0]);
    let out_dir = PathBuf::from(&args[1]);
    std::fs::create_dir_all(&out_dir).unwrap();
    let seg_mode = if args.get(2).map(|s| s.as_str()) == Some("auto") {
        segment::SegmentMode::Auto
    } else {
        segment::SegmentMode::KeepAlpha
    };

    let mut files: Vec<PathBuf> = std::fs::read_dir(&in_dir)
        .unwrap()
        .filter_map(|e| e.ok().map(|e| e.path()))
        .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("png"))
        .collect();
    files.sort();
    // Cap thread pool to 2 to stay within low-resource constraints.
    let pool = rayon::ThreadPoolBuilder::new()
        .num_threads(2)
        .build()
        .unwrap();
    let mut results: Vec<IconMetrics> = pool.install(|| {
        files
            .par_iter()
            .filter_map(|p| analyze_one(p, seg_mode))
            .collect()
    });
    results.sort_by(|a, b| {
        b.score_bad
            .partial_cmp(&a.score_bad)
            .unwrap_or(std::cmp::Ordering::Equal)
    });

    let empty_dark = results.iter().filter(|r| r.dark_fg_pct < 0.015).count();
    let empty_light = results.iter().filter(|r| r.light_fg_pct < 0.015).count();
    let low_dark_c = results.iter().filter(|r| r.dark_contrast < 0.15).count();
    let low_light_c = results.iter().filter(|r| r.light_contrast < 0.15).count();
    let high_drift = results.iter().filter(|r| r.dark_drift > 0.18).count();
    let bad_corner = results.iter().filter(|r| r.corner_max_a > 20).count();

    println!(
        "TOTAL={} empty_dark={} empty_light={} low_dark_c={} low_light_c={} high_drift={} bad_corner={}",
        results.len(),
        empty_dark,
        empty_light,
        low_dark_c,
        low_light_c,
        high_drift,
        bad_corner
    );

    let mut tsv = std::fs::File::create(out_dir.join("report.tsv")).unwrap();
    writeln!(tsv, "stem\tscore_bad\tdark_fg\tlight_fg\tdark_c\tlight_c\tdark_drift\tcorner_a").unwrap();
    for r in &results {
        writeln!(
            tsv,
            "{}\t{:.3}\t{:.4}\t{:.4}\t{:.3}\t{:.3}\t{:.3}\t{}",
            r.stem,
            r.score_bad,
            r.dark_fg_pct,
            r.light_fg_pct,
            r.dark_contrast,
            r.light_contrast,
            r.dark_drift,
            r.corner_max_a
        )
        .unwrap();
    }

    println!("Top 25 worst icons:");
    for r in results.iter().take(25) {
        println!(
            "  {:32} bad={:.2} dfg={:.3} lfg={:.3} dc={:.2} lc={:.2} drift={:.2} corner={}",
            r.stem,
            r.score_bad,
            r.dark_fg_pct,
            r.light_fg_pct,
            r.dark_contrast,
            r.light_contrast,
            r.dark_drift,
            r.corner_max_a
        );
    }

    // Contact sheet of top 24 worst icons: [orig | dark | light]
    let top: Vec<&IconMetrics> = results.iter().take(24).collect();
    if !top.is_empty() {
        let cell = 192u32;
        let mut sheet = RgbaImage::new(cell * 3, cell * top.len() as u32);
        for (row, r) in top.iter().enumerate() {
            let imgs = [&r.src_img, &r.dark_img, &r.light_img];
            for (col, im) in imgs.iter().enumerate() {
                let bg = if col == 2 {
                    [0.92f32, 0.92, 0.94]
                } else {
                    [0.09f32, 0.09, 0.11]
                };
                let x0 = col as u32 * cell;
                let y0 = row as u32 * cell;
                for y in 0..cell {
                    for x in 0..cell {
                        let c = over_bg(*im.get_pixel(x, y), bg);
                        sheet.put_pixel(
                            x0 + x,
                            y0 + y,
                            Rgba([
                                (c[0] * 255.0) as u8,
                                (c[1] * 255.0) as u8,
                                (c[2] * 255.0) as u8,
                                255,
                            ]),
                        );
                    }
                }
            }
        }
        imageops::write_png(&sheet, &out_dir.join("worst_24.png")).unwrap();
    }
}
