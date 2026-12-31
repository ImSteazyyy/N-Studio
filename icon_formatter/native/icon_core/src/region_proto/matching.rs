use image::RgbaImage;
use crate::counterpart::{build_pack_shape_mask, PackShapeDto};
use crate::imageops::resize;
use super::color_math::*;
use super::plate_analysis::*;
use super::process_icon_region_proto_with_glyph;
use super::types::RegionProtoResult;

pub(crate) fn subject_bbox_of_pack(
    img: &RgbaImage,
    shape_mask: &[f32],
    plate: [u8; 4],
    plate_tol: f32,
) -> Option<[u32; 4]> {
    let (w, h) = img.dimensions();
    let is_trans = plate[3] < 210;
    let p_lab = rgb_to_oklab(
        plate[0] as f32 / 255.0,
        plate[1] as f32 / 255.0,
        plate[2] as f32 / 255.0,
    );
    let mut x0 = w;
    let mut y0 = h;
    let mut x1 = 0u32;
    let mut y1 = 0u32;
    let mut cnt = 0usize;
    for y in 0..h {
        for x in 0..w {
            let idx = (y * w + x) as usize;
            if shape_mask[idx] < 0.85 {
                continue;
            }
            let p = img.get_pixel(x, y);
            let active = if is_trans {
                p[3] > plate[3].saturating_add(36)
            } else {
                p[3] >= 40
                    && oklab_dist(
                        rgb_to_oklab(p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0),
                        p_lab,
                    ) > plate_tol.max(0.07)
            };
            if active {
                cnt += 1;
                x0 = x0.min(x);
                y0 = y0.min(y);
                x1 = x1.max(x);
                y1 = y1.max(y);
            }
        }
    }
    if cnt >= 16 && x1 > x0 && y1 > y0 {
        Some([x0, y0, x1, y1])
    } else {
        None
    }
}

/// Validate a pre-separated transparent `_glyph.png` source and place it matching
/// `pack_img`'s real subject bbox (zero zoom loss!) when coherent, else centered at
/// `0.78` (`0.82` for wide/tall). Returns `None` if sparse or clipped.
pub(crate) fn prepare_clean_glyph_matching_pack(
    glyph: &RgbaImage,
    w: u32,
    h: u32,
    pack_bbox: Option<[u32; 4]>,
) -> Option<(RgbaImage, Vec<bool>)> {
    let (gw, gh) = glyph.dimensions();
    if gw < 16 || gh < 16 {
        return None;
    }
    let mut min_x = gw;
    let mut min_y = gh;
    let mut max_x = 0u32;
    let mut max_y = 0u32;
    let mut opaque = 0usize;
    let mut bright_near_cut = 0usize;
    for y in 0..gh {
        for x in 0..gw {
            let p = glyph.get_pixel(x, y);
            if p[3] >= 120 {
                opaque += 1;
                min_x = min_x.min(x);
                min_y = min_y.min(y);
                max_x = max_x.max(x);
                max_y = max_y.max(y);
            } else if p[3] < 40 && y > gh / 4 && y < (gh * 3) / 4 && x > gw / 4 && x < (gw * 3) / 4 {
                bright_near_cut += 1;
            }
        }
    }
    let opaque_ratio = opaque as f32 / (gw * gh).max(1) as f32;
    if opaque_ratio < 0.06 || max_x <= min_x || max_y <= min_y {
        return None;
    }
    // Reject glyphs with suspicious huge interior white-cut gap (like clipped Calendar '9').
    let bw = max_x - min_x + 1;
    let bh = max_y - min_y + 1;
    let fill = opaque as f32 / (bw * bh).max(1) as f32;
    if fill < 0.14 && bright_near_cut > (gw * gh) as usize / 6 {
        return None;
    }
    let cropped = image::imageops::crop_imm(glyph, min_x, min_y, bw, bh).to_image();
    let g_aspect = bw as f32 / bh.max(1) as f32;

    // Exact zoom preservation: match `pack_img`'s real subject bbox when valid and aspect-compatible.
    let (nw, nh, ox, oy) = if let Some([px0, py0, px1, py1]) = pack_bbox {
        let pw = (px1 - px0 + 1).max(1);
        let ph = (py1 - py0 + 1).max(1);
        let p_aspect = pw as f32 / ph as f32;
        let aspect_ratio = (g_aspect / p_aspect).max(p_aspect / g_aspect);
        if pw >= w / 6 && ph >= h / 6 && aspect_ratio <= 1.75 {
            let max_dim = if pw >= w.saturating_sub(8) {
                w
            } else {
                w.saturating_sub(4).max(1)
            };
            let max_h = if ph >= h.saturating_sub(8) {
                h
            } else {
                h.saturating_sub(4).max(1)
            };
            let sx = pw as f32 / bw as f32;
            let sy = ph as f32 / bh as f32;
            let max_fit = (max_dim as f32 / bw as f32)
                .min(max_h as f32 / bh as f32)
                .min(4.0);
            let scale = (sx * sy).sqrt().min(max_fit);
            let nw = ((bw as f32 * scale).round() as u32).max(1).min(max_dim);
            let nh = ((bh as f32 * scale).round() as u32).max(1).min(max_h);
            let area_ratio = (nw * nh) as f32 / (pw * ph).max(1) as f32;
            if area_ratio < 0.85 {
                return None;
            }
            let cx = (px0 + px1) / 2;
            let cy = (py0 + py1) / 2;
            let ox = cx.saturating_sub(nw / 2).min(w - nw);
            let oy = cy.saturating_sub(nh / 2).min(h - nh);
            (nw, nh, ox, oy)
        } else {
            let target_box = if g_aspect > 1.30 || g_aspect < 0.77 {
                ((w.min(h)) as f32 * 0.82).round() as u32
            } else {
                ((w.min(h)) as f32 * 0.78).round() as u32
            };
            let scale = (target_box as f32 / bw.max(bh).max(1) as f32).min(4.0);
            let nw = ((bw as f32 * scale).round() as u32).max(1).min(w);
            let nh = ((bh as f32 * scale).round() as u32).max(1).min(h);
            (nw, nh, (w - nw) / 2, (h - nh) / 2)
        }
    } else {
        let target_box = if g_aspect > 1.30 || g_aspect < 0.77 {
            ((w.min(h)) as f32 * 0.82).round() as u32
        } else {
            ((w.min(h)) as f32 * 0.78).round() as u32
        };
        let scale = (target_box as f32 / bw.max(bh).max(1) as f32).min(4.0);
        let nw = ((bw as f32 * scale).round() as u32).max(1).min(w);
        let nh = ((bh as f32 * scale).round() as u32).max(1).min(h);
        (nw, nh, (w - nw) / 2, (h - nh) / 2)
    };
    let scaled = resize(&cropped, nw, nh);

    let mut fg = RgbaImage::new(w, h);
    for y in 0..nh {
        for x in 0..nw {
            fg.put_pixel(ox + x, oy + y, *scaled.get_pixel(x, y));
        }
    }
    let mut is_plate = vec![false; (w * h) as usize];
    for y in 0..h {
        for x in 0..w {
            if fg.get_pixel(x, y)[3] < 12 {
                is_plate[(y * w + x) as usize] = true;
            }
        }
    }
    Some((fg, is_plate))
}

/// Run the full 5-stage deterministic region-based prototype on one icon (no pre-separated glyph).
pub fn process_icon_region_proto(
    pack_img: &RgbaImage,
    orig_img: Option<&RgbaImage>,
    dark_plate: [u8; 4],
    light_plate: [u8; 4],
    shape: &PackShapeDto,
) -> RegionProtoResult {
    process_icon_region_proto_with_glyph(pack_img, orig_img, None, dark_plate, light_plate, shape)
}

/// C1: Checks whether a candidate `foreground` or `original` image matches the
/// rendered `pack_img` in silhouette (IoU) and dominant chromaticity so stale or
/// mismatched masters (e.g. Brawl Stars, Drive, FMC Companion, third-party dark packs,
/// N-Studio Beta) are safely discarded before processing.
pub fn is_source_consistent_with_pack(
    candidate: &RgbaImage,
    pack_img: &RgbaImage,
    dark_plate: [u8; 4],
    shape: &PackShapeDto,
) -> bool {
    const N: u32 = 48;
    let pack_s = if pack_img.dimensions() == (N, N) {
        pack_img.clone()
    } else {
        resize(pack_img, N, N)
    };
    let cand_s = if candidate.dimensions() == (N, N) {
        candidate.clone()
    } else {
        resize(candidate, N, N)
    };
    let shape_mask = build_pack_shape_mask(N, N, shape);
    let (est_plate, plate_tol) = estimate_outer_plate_stats(&pack_s, &shape_mask, dark_plate);
    let p_lab = rgb_to_oklab(
        est_plate[0] as f32 / 255.0,
        est_plate[1] as f32 / 255.0,
        est_plate[2] as f32 / 255.0,
    );

    // Build pack subject mask (handles both translucent plates like A=57 and opaque plates).
    let pack_is_translucent = est_plate[3] < 210;
    let mut pack_mask = vec![false; (N * N) as usize];
    let mut pack_cnt = 0usize;
    let mut pack_lab_sum = (0.0f32, 0.0f32, 0.0f32);
    let mut pack_c_sum = 0.0f32;
    for y in 0..N {
        for x in 0..N {
            let idx = (y * N + x) as usize;
            if shape_mask[idx] < 0.85 {
                continue;
            }
            let p = pack_s.get_pixel(x, y);
            let is_subj = if pack_is_translucent {
                p[3] > est_plate[3].saturating_add(36)
            } else {
                p[3] >= 40
                    && oklab_dist(
                        rgb_to_oklab(p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0),
                        p_lab,
                    ) > plate_tol.max(0.07)
            };
            if is_subj {
                let lab = rgb_to_oklab(p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0);
                pack_mask[idx] = true;
                pack_cnt += 1;
                let (_, c, _) = oklab_to_oklch(lab.0, lab.1, lab.2);
                pack_lab_sum.0 += lab.0;
                pack_lab_sum.1 += lab.1;
                pack_lab_sum.2 += lab.2;
                pack_c_sum += c;
            }
        }
    }

    // Check if candidate has transparency (foreground master) or is opaque (original).
    let mut cand_trans = 0usize;
    for y in 0..N {
        for x in 0..N {
            if cand_s.get_pixel(x, y)[3] < 64 {
                cand_trans += 1;
            }
        }
    }
    let cand_is_glyph = cand_trans > ((N * N) as usize) / 12;

    let mut cand_mask = vec![false; (N * N) as usize];
    let mut cand_cnt = 0usize;
    let mut cand_lab_sum = (0.0f32, 0.0f32, 0.0f32);
    let mut cand_c_sum = 0.0f32;
    let mut cand_bg_lab = p_lab;
    if !cand_is_glyph {
        let (cb, _) = estimate_outer_plate_stats(&cand_s, &shape_mask, dark_plate);
        cand_bg_lab = rgb_to_oklab(cb[0] as f32 / 255.0, cb[1] as f32 / 255.0, cb[2] as f32 / 255.0);
    }
    for y in 0..N {
        for x in 0..N {
            let idx = (y * N + x) as usize;
            let p = cand_s.get_pixel(x, y);
            let active = if cand_is_glyph {
                p[3] >= 64
            } else {
                p[3] >= 64
                    && shape_mask[idx] >= 0.85
                    && oklab_dist(
                        rgb_to_oklab(p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0),
                        cand_bg_lab,
                    ) > 0.07
            };
            if active {
                cand_mask[idx] = true;
                cand_cnt += 1;
                let lab = rgb_to_oklab(p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0);
                let (_, c, _) = oklab_to_oklch(lab.0, lab.1, lab.2);
                cand_lab_sum.0 += lab.0;
                cand_lab_sum.1 += lab.1;
                cand_lab_sum.2 += lab.2;
                cand_c_sum += c;
            }
        }
    }

    if pack_cnt < 16 || cand_cnt < 16 {
        return true; // insufficient signal to reject safely
    }

    // Compute normalized bbox-aligned IoU so slightly different scaling doesn't false-reject.
    let bbox_of = |mask: &[bool]| -> Option<(u32, u32, u32, u32)> {
        let mut x0 = N;
        let mut y0 = N;
        let mut x1 = 0u32;
        let mut y1 = 0u32;
        for y in 0..N {
            for x in 0..N {
                if mask[(y * N + x) as usize] {
                    x0 = x0.min(x);
                    y0 = y0.min(y);
                    x1 = x1.max(x);
                    y1 = y1.max(y);
                }
            }
        }
        if x1 > x0 && y1 > y0 {
            Some((x0, y0, x1, y1))
        } else {
            None
        }
    };

    let (Some(pb), Some(cb)) = (bbox_of(&pack_mask), bbox_of(&cand_mask)) else {
        return true;
    };
    const G: usize = 24;
    let mut inter = 0usize;
    let mut union = 0usize;
    for gy in 0..G {
        let py = (pb.1 + ((gy as u32) * (pb.3 - pb.1 + 1)) / G as u32).min(N - 1);
        let cy = (cb.1 + ((gy as u32) * (cb.3 - cb.1 + 1)) / G as u32).min(N - 1);
        for gx in 0..G {
            let px = (pb.0 + ((gx as u32) * (pb.2 - pb.0 + 1)) / G as u32).min(N - 1);
            let cx = (cb.0 + ((gx as u32) * (cb.2 - cb.0 + 1)) / G as u32).min(N - 1);
            let a = pack_mask[(py * N + px) as usize];
            let b = cand_mask[(cy * N + cx) as usize];
            if a && b {
                inter += 1;
            }
            if a || b {
                union += 1;
            }
        }
    }
    let iou = if union > 0 {
        inter as f32 / union as f32
    } else {
        1.0
    };

    // Compare chromaticity when both sources have meaningful color.
    let pack_c = pack_c_sum / pack_cnt as f32;
    let cand_c = cand_c_sum / cand_cnt as f32;
    let chroma_dist = if pack_c > 0.06 || cand_c > 0.06 {
        let p_mean = (
            pack_lab_sum.0 / pack_cnt as f32,
            pack_lab_sum.1 / pack_cnt as f32,
            pack_lab_sum.2 / pack_cnt as f32,
        );
        let c_mean = (
            cand_lab_sum.0 / cand_cnt as f32,
            cand_lab_sum.1 / cand_cnt as f32,
            cand_lab_sum.2 / cand_cnt as f32,
        );
        ((p_mean.1 - c_mean.1).powi(2) + (p_mean.2 - c_mean.2).powi(2)).sqrt()
    } else {
        0.0
    };

    // Only reject truly mismatched/stale masters (different silhouette AND/OR different identity hue),
    // never valid glyphs whose pack render has slightly different padding or a translucent rim.
    if iou < 0.28 {
        return false;
    }
    let p_ar = (pb.2 - pb.0 + 1) as f32 / (pb.3 - pb.1 + 1).max(1) as f32;
    let c_ar = (cb.2 - cb.0 + 1) as f32 / (cb.3 - cb.1 + 1).max(1) as f32;
    let ar_ratio = (p_ar / c_ar).max(c_ar / p_ar);
    if ar_ratio > 1.38 || (ar_ratio > 1.30 && iou < 0.68) {
        return false;
    }
    if iou < 0.50 && chroma_dist > 0.16 {
        return false;
    }
    if pack_c > 0.10 && cand_c > 0.10 && chroma_dist > 0.26 {
        return false;
    }
    // C1 hue-histogram guard: catches 3-color Drive triangle vs monochrome blue cloud,
    // and gold Brawl Stars skull vs blue/white/black original even at high silhouette IoU.
    if (pack_c > 0.12 && cand_c < 0.08) || (cand_c > 0.12 && pack_c < 0.08) {
        return false;
    }
    if pack_c > 0.06 && cand_c > 0.06 {
        let mut p_hist = [0.0f32; 6];
        let mut c_hist = [0.0f32; 6];
        let mut p_htot = 0.0f32;
        let mut c_htot = 0.0f32;
        for y in 0..N {
            for x in 0..N {
                let idx = (y * N + x) as usize;
                if pack_mask[idx] {
                    let p = pack_s.get_pixel(x, y);
                    let (l, aa, bb) = rgb_to_oklab(p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0);
                    let (_, c, h) = oklab_to_oklch(l, aa, bb);
                    if c > 0.08 {
                        let s = ((h / 60.0).floor() as usize) % 6;
                        p_hist[s] += 1.0;
                        p_htot += 1.0;
                    }
                }
                if cand_mask[idx] {
                    let p = cand_s.get_pixel(x, y);
                    let (l, aa, bb) = rgb_to_oklab(p[0] as f32 / 255.0, p[1] as f32 / 255.0, p[2] as f32 / 255.0);
                    let (_, c, h) = oklab_to_oklch(l, aa, bb);
                    if c > 0.08 {
                        let s = ((h / 60.0).floor() as usize) % 6;
                        c_hist[s] += 1.0;
                        c_htot += 1.0;
                    }
                }
            }
        }
        if p_htot >= 12.0 && c_htot >= 12.0 {
            let mut l1 = 0.0f32;
            for i in 0..6 {
                l1 += (p_hist[i] / p_htot - c_hist[i] / c_htot).abs();
            }
            if l1 > 0.85 {
                return false;
            }
        }
    }

    true
}
