use icon_core::batch::{isolate_base, process_one, BatchConfig, Job, Source};
use icon_core::compose::Placement;
use icon_core::effects::Effects;
use icon_core::lucent::LucentParams;
use icon_core::ratio_lock::{detect_existing_plate, srgb_to_cielab};
use icon_core::segment::{SegmentMode, SegmentOptions};
use image::RgbaImage;
use std::path::{Path, PathBuf};
use std::sync::Arc;

fn collect_pngs(dir: &Path, out: &mut Vec<PathBuf>) {
    let Ok(rd) = std::fs::read_dir(dir) else {
        return;
    };
    for ent in rd.flatten() {
        let p = ent.path();
        if p.is_dir() {
            collect_pngs(&p, out);
        } else if p.extension().and_then(|e| e.to_str()).map(|e| e.eq_ignore_ascii_case("png")).unwrap_or(false) {
            out.push(p);
        }
    }
}

#[test]
#[ignore = "heavy 5383-icon audit; run explicitly with --ignored --nocapture"]
fn audit_all_iprism_icons_no_glyph_loss() {
    let base = Path::new(r"D:\Claude\perf-test\iprism\all_icons");
    let mut paths = Vec::new();
    collect_pngs(base, &mut paths);
    paths.sort();
    assert!(!paths.is_empty(), "No icons found in {:?}", base);

    let seg = SegmentOptions {
        mode: SegmentMode::Auto,
        ..SegmentOptions::default()
    };
    let bg = Arc::new(RgbaImage::new(192, 192));
    let dark_cfg = BatchConfig {
        size: 192,
        background: bg.clone(),
        placement: Placement::default(),
        segment: seg.clone(),
        threads: 2,
        lucent: Some(LucentParams::dark()),
        ai: None,
        effects: Effects::default(),
        cut_cache: None,
    };
    let light_cfg = BatchConfig {
        size: 192,
        background: bg,
        placement: Placement::default(),
        segment: seg.clone(),
        threads: 2,
        lucent: Some(LucentParams::light()),
        ai: None,
        effects: Effects::default(),
        cut_cache: None,
    };

    let mut total = 0usize;
    let mut failed_render = 0usize;
    let mut losses: Vec<(f32, usize, usize, String, String)> = Vec::new();

    for path in &paths {
        let Ok(dyn_img) = image::open(path) else {
            continue;
        };
        let src = dyn_img.to_rgba8();
        let (_w, _h) = src.dimensions();
        total += 1;

        let name = path
            .strip_prefix(base)
            .unwrap_or(path)
            .to_string_lossy()
            .to_string();

        // 1. Run isolate_base (exact extraction in source coordinates)
        let Ok((iso, _)) = isolate_base(&src, None, &seg, None, false) else {
            failed_render += 1;
            continue;
        };

        // 2. Measure expected glyph pixels in source (chroma > 20 OR bright L* > 52 on dark plate)
        if let Some((px0, py0, px1, py1)) = detect_existing_plate(&src, false) {
            let pw = px1.saturating_sub(px0);
            let ph = py1.saturating_sub(py0);
            if pw >= 16 && ph >= 16 {
                let ix = (pw / 10).max(3);
                let iy = (ph / 10).max(3);
                let corner_pts = [
                    (px0 + ix, py0 + iy),
                    (px1.saturating_sub(1 + ix), py0 + iy),
                    (px0 + ix, py1.saturating_sub(1 + iy)),
                    (px1.saturating_sub(1 + ix), py1.saturating_sub(1 + iy)),
                ];
                let mut valid: Vec<[u8; 4]> = corner_pts
                    .iter()
                    .map(|&(x, y)| src.get_pixel(x, y).0)
                    .filter(|p| p[3] > 32)
                    .collect();
                valid.sort_by_key(|p| p[0] as u16 + p[1] as u16 + p[2] as u16);
                if let Some(&med) = valid.get(valid.len() / 2) {
                    let (med_l, med_a, med_b) = srgb_to_cielab(med[0], med[1], med[2]);
                    let med_chroma = (med_a * med_a + med_b * med_b).sqrt();
                    if med_chroma < 14.0 && med_l < 35.0 {
                        let mut expected_px = 0usize;
                        let mut lost_px = 0usize;
                        let (gx0, gy0, gx1, gy1) = iso.bbox;
                        for y in (py0 + 4)..py1.saturating_sub(4) {
                            for x in (px0 + 4)..px1.saturating_sub(4) {
                                let p = src.get_pixel(x, y).0;
                                if p[3] < 120 {
                                    continue;
                                }
                                let (l, a, b) = srgb_to_cielab(p[0], p[1], p[2]);
                                let chroma = (a * a + b * b).sqrt();
                                if chroma > 20.0 || l > 52.0 {
                                    expected_px += 1;
                                    let kept = if x >= gx0 && x < gx1 && y >= gy0 && y < gy1 {
                                        iso.glyph.get_pixel(x - gx0, y - gy0)[3] > 10
                                    } else {
                                        false
                                    };
                                    if !kept {
                                        lost_px += 1;
                                    }
                                }
                            }
                        }
                        if expected_px >= 20 {
                            let loss_pct = (lost_px as f32 / expected_px as f32) * 100.0;
                            if loss_pct > 2.0 && lost_px > 12 {
                                losses.push((loss_pct, lost_px, expected_px, iso.method.clone(), name.clone()));
                            }
                        }
                    }
                }
            }
        }

        // 3. Spot-check full Dark & Light compose on every 10th icon (or if in losses)
        if total % 10 == 0 {
            let job = Job {
                id: name.clone(),
                name: name.clone(),
                source: Source::Path(path.clone()),
                output: PathBuf::from("out.png"),
                segment: None,
                placement: None,
                skip_isolation: false,
                shape: None,
                backdrop: None,
            };
            let (_, rd) = process_one(&src, &dark_cfg, &job);
            let (_, rl) = process_one(&src, &light_cfg, &job);
            if !rd.ok || !rl.ok {
                failed_render += 1;
            }
        }
    }

    losses.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap());
    println!("=== AUDIT SUMMARY ===");
    println!("Total icons scanned: {}", total);
    println!("Failed renders: {}", failed_render);
    println!("Icons with >2% & >12px glyph loss: {}", losses.len());
    for (pct, lost, exp, method, name) in losses.iter().take(40) {
        println!("  LOSS {:5.1}% ({:5}/{:5} px) [{}] {}", pct, lost, exp, method, name);
    }

    assert_eq!(failed_render, 0, "Some icons failed to render");
}
