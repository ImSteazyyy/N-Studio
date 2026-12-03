//! Generic regression renderer (new tree).
//! Default: the raw icon goes through `isolate_cached` + `compose_canvas` (round 10 behaviour).
//! APP=1: the app path. The look reads the stored master (the cut-out glyph PNG that
//! `preview_image` keeps, made by Automatic isolation with AI) and renders it with KeepAlpha
//! through `process_one`, exactly as `run_batch` does for an icon with a master.
//! usage: regress_sheet OUT_DIR in1.png in2.png ...   env: SIZE (default 256), AI (model path), LIGHT, APP
//! args: `@list.txt` expands to one input path per line.
use icon_core::{ai, batch, compose, imageops, lucent, segment};
use std::sync::Arc;

fn main() {
    let mut args: Vec<String> = std::env::args().skip(1).collect();
    // `@list.txt` expands to one input path per line (avoids the Windows command-line limit)
    if let Some(l) = args.get(1).and_then(|a| a.strip_prefix('@')).map(|s| s.to_string()) {
        let txt = std::fs::read_to_string(&l).unwrap();
        args.truncate(1);
        args.extend(txt.lines().filter(|s| !s.is_empty()).map(|s| s.to_string()));
    }
    let out = std::path::Path::new(&args[0]);
    std::fs::create_dir_all(out).unwrap();
    let size: u32 = std::env::var("SIZE").ok().and_then(|s| s.parse().ok()).unwrap_or(256);
    let ai_path = std::env::var("AI").ok();
    let app = std::env::var("APP").is_ok();
    for p in &args[1..] {
        let src = imageops::decode_file(std::path::Path::new(p)).unwrap();
        let seg = segment::SegmentOptions::default();
        let ai_use = ai_path.as_ref().map(|path| batch::AiUse::Auto(batch::AutoAi {
            path: path.clone(),
            kind: ai::ModelKind::U2netp,
            opt: ai::AiOptions::default(),
        }));
        let placement = compose::Placement::default();
        let cfg = batch::BatchConfig {
            size,
            background: Arc::new(image::RgbaImage::new(0, 0)),
            placement: placement.clone(),
            segment: seg.clone(),
            threads: 1,
            lucent: Some(if std::env::var("LIGHT").is_ok() { lucent::LucentParams::light() } else { lucent::LucentParams::dark() }),
            ai: None,
            effects: Default::default(),
            cut_cache: None,
        };
        let stem = std::path::Path::new(p).file_stem().unwrap().to_string_lossy().to_string();
        if app {
            // 1. the master: the preview's cut-out glyph, stored as PNG and read back
            let res0 = batch::isolate_cached(&src, None, &seg, ai_use.as_ref(), false).unwrap();
            let master = imageops::decode(&imageops::encode_png(&res0.glyph).unwrap()).unwrap();
            // 2. the render: KeepAlpha on the master, through the batch's own job code
            let job = batch::Job {
                id: stem.clone(),
                name: stem.clone(),
                source: batch::Source::Path(std::path::PathBuf::from(p)),
                output: out.join(format!("{stem}.png")),
                segment: Some(segment::SegmentOptions { mode: segment::SegmentMode::KeepAlpha, ..seg.clone() }),
                placement: None,
                skip_isolation: false,
                shape: None,
                backdrop: None,
            };
            let (canvas, r) = batch::process_one(&master, &cfg, &job);
            imageops::write_png(&canvas, &out.join(format!("{stem}.png"))).unwrap();
            imageops::write_png(&master, &out.join(format!("{stem}_master.png"))).unwrap();
            // the placed glyph layer and the glass count, as the raw branch does (same bbox rule)
            let keep_res = batch::isolate_cached(&master, None, &job.segment.clone().unwrap(), None, false).unwrap();
            let lp = lucent::with_placement(cfg.lucent.as_ref().unwrap(), &placement);
            let o = lucent::render(&master, &keep_res.glyph, keep_res.bbox, size, &lp);
            imageops::write_png(&o.glyph_canvas, &out.join(format!("{stem}_placed.png"))).unwrap();
            let whole = r.notes.iter().any(|n| n.contains("Pagina intera"));
            println!("{stem}\tAPP\tmethod={}\tconf={:.2}\twhole={}\tglass={}\tnotes={:?}", r.method, r.confidence, whole, o.glass, r.notes);
            continue;
        }
        let ai_use_raw = ai_use.as_ref();
        let mut res = batch::isolate_cached(&src, None, &seg, ai_use_raw, false).unwrap();
        imageops::write_png(&res.glyph, &out.join(format!("{stem}_raw.png"))).unwrap();
        let (mut canvas, notes) = batch::compose_canvas(&src, &mut res, &cfg, &placement, None, None);
        imageops::clean_transparent(&mut canvas);
        imageops::write_png(&canvas, &out.join(format!("{stem}.png"))).unwrap();
        imageops::write_png(&res.glyph, &out.join(format!("{stem}_glyph.png"))).unwrap();
        // the glyph as placed on the canvas and the glass pixel count (same parameters as compose_canvas)
        let mut glass = 0;
        if let Some(lp) = &cfg.lucent {
            let lp = lucent::with_placement(lp, &placement);
            let o = lucent::render(&src, &res.glyph, res.bbox, size, &lp);
            imageops::write_png(&o.glyph_canvas, &out.join(format!("{stem}_placed.png"))).unwrap();
            glass = o.glass;
        }
        println!("{stem}\tmethod={}\tconf={:.2}\tambig={}\tnotes={:?}\t{:?}\tglass={}", res.method, res.confidence, res.ambiguous, res.notes, notes, glass);
    }
}
