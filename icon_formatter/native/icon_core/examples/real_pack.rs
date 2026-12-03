//! Candidate-source probe for the Pack generate path (investigation only, not a test).
//! For each input PNG: renders it through `process_one` exactly as the Pack path does for a
//! foreground source (KeepAlpha, dark plate, 192 px) and prints centre alpha, alpha histogram
//! and the alpha of the four corner arcs. usage: real_pack OUT_DIR in1.png in2.png ...
//! env: LIGHT=1 for the light style, OPACITY=<0..1> for the plate opacity (default 0.4).
use icon_core::{batch, compose, imageops, lucent, segment};
use std::sync::Arc;

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let out = std::path::Path::new(&args[0]);
    std::fs::create_dir_all(out).unwrap();
    let mut lp = if std::env::var("LIGHT").is_ok() { lucent::LucentParams::light() } else { lucent::LucentParams::dark() };
    if let Ok(o) = std::env::var("OPACITY") {
        let o: f32 = o.parse().unwrap();
        lp.backdrop[3] = (o * 255.0).round() as u8;
    }
    let seg_mode = if std::env::var("AUTO").is_ok() { segment::SegmentMode::Auto } else { segment::SegmentMode::KeepAlpha };
    let paths: Vec<std::path::PathBuf> = if args.get(1).map(|s| s.as_str()) == Some("--dir") {
        let mut v: Vec<_> = std::fs::read_dir(&args[2])
            .unwrap()
            .filter_map(|e| e.ok().map(|e| e.path()))
            .filter(|p| p.extension().and_then(|s| s.to_str()) == Some("png"))
            .collect();
        v.sort();
        v
    } else {
        args[1..].iter().map(std::path::PathBuf::from).collect()
    };
    let jobs: Vec<batch::Job> = paths
        .iter()
        .map(|p| {
            let stem = p.file_stem().unwrap().to_string_lossy().to_string();
            batch::Job {
                id: stem.clone(),
                name: stem.clone(),
                source: batch::Source::Path(p.clone()),
                output: out.join(format!("{stem}.png")),
                segment: Some(segment::SegmentOptions { mode: seg_mode, ..segment::SegmentOptions::default() }),
                placement: None,
                skip_isolation: false,
                shape: None,
                backdrop: None,
            }
        })
        .collect();
    if paths.len() > 20 {
        let cfg = batch::BatchConfig {
            size: 192,
            background: Arc::new(image::RgbaImage::new(0, 0)),
            placement: compose::Placement::default(),
            segment: segment::SegmentOptions::default(),
            threads: 2,
            lucent: Some(lp),
            ai: None,
            effects: Default::default(),
            cut_cache: None,
        };
        let cancel = std::sync::atomic::AtomicBool::new(false);
        let res = batch::run(&jobs, &cfg, &cancel, &|_, _, _| {});
        println!("Batch done: {} items, ok={}", res.len(), res.iter().filter(|r| r.ok).count());
        return;
    }
    for (p, job) in paths.iter().zip(jobs.iter()) {
        let src = imageops::decode_file(p).unwrap();
        let cfg = batch::BatchConfig {
            size: 192,
            background: Arc::new(image::RgbaImage::new(0, 0)),
            placement: compose::Placement::default(),
            segment: segment::SegmentOptions::default(),
            threads: 1,
            lucent: Some(lp.clone()),
            ai: None,
            effects: Default::default(),
            cut_cache: None,
        };
        let stem = &job.name;
        let mut stripped = src.clone();
        let _ = icon_core::lucent::strip_plated_source(&mut stripped);
        let fired = stripped != src;
        let (canvas, _r) = batch::process_one(&src, &cfg, job);
        imageops::write_png(&canvas, &job.output).unwrap();
        let (w, h) = canvas.dimensions();
        let c = canvas.get_pixel(w / 2, h / 2);
        let a = canvas.pixels().filter(|p| p[3] == 0).count();
        let full = canvas.pixels().filter(|p| p[3] == 255).count();
        let corner = canvas.get_pixel(3, 3);
        println!("{stem}\tfired={}\tsrc={}x{}\tcentre={:?}\ttransparent={a}\topaque={full}\tcorner={:?}\tnotes={:?}", fired as u8, src.width(), src.height(), c.0, corner.0, _r.notes);
    }
}
