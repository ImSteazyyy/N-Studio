//! Real-file check, local sample only (ignored by default). Needs the local sample path in REAL_SAMPLE_PATH;
//! the sample is never copied into the repo.
//! run: REAL_SAMPLE_PATH=... cargo test --release --test real_sample_body -- --ignored --nocapture
use icon_core::imageops::decode_file;
use icon_core::lucent::{render, LucentParams};
use icon_core::segment::{isolate, SegmentOptions};

fn dark_mean(img: &image::RgbaImage) -> ([f32; 3], usize) {
    let mut s = [0f32; 3];
    let mut n = 0usize;
    for p in img.pixels().filter(|p| p[3] >= 250) {
        let lum = 0.3 * p[0] as f32 + 0.59 * p[1] as f32 + 0.11 * p[2] as f32;
        // dark body colour, away from the black outline and the bright accents
        if (25.0..110.0).contains(&lum) && p[2] > p[0] {
            for k in 0..3 {
                s[k] += p[k] as f32;
            }
            n += 1;
        }
    }
    let m = n.max(1) as f32;
    ([s[0] / m, s[1] / m, s[2] / m], n)
}

#[test]
#[ignore]
fn real_sample_body_colour_is_kept() {
    let Ok(path) = std::env::var("REAL_SAMPLE_PATH") else {
        eprintln!("REAL_SAMPLE_PATH not set, skipping");
        return;
    };
    let src = decode_file(std::path::Path::new(&path)).unwrap();
    let res = isolate(&src, &SegmentOptions::default());
    for size in [192u32, 256, 512] {
        let out = render(&src, &res.glyph, res.bbox, size, &LucentParams::dark()).image;
        let (src_mean, src_n) = dark_mean(&src);
        let (out_mean, out_n) = dark_mean(&out);
        eprintln!("size {size}: source body {:?} ({src_n} px), canvas body {:?} ({out_n} px)", src_mean.map(|v| v.round()), out_mean.map(|v| v.round()));
        for k in 0..3 {
            assert!((out_mean[k] - src_mean[k]).abs() <= 12.0, "size {size}: channel {k} source {:.0} canvas {:.0}", src_mean[k], out_mean[k]);
        }
    }
}
