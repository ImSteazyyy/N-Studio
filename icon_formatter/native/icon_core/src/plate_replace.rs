//! Dedicated `PlateReplace` rendering pipeline:
//! - Exact 1:1 scale and original canvas position (zero zoom, zero glyph shifting).
//! - Selectively removes bright outer rimlights (<= 3px inside the opaque edge) without
//!   distorting or leaving white fringes around dark icons (Netflix, Spotify, GitHub).
//! - Preserves rich-detail / illustrated full-bleed icons (e.g. Honkai: Star Rail) intact.
//! - Smoothly replaces flat white / near-white regions (backgrounds, WhatsApp logo/ring,
//!   Maps white roads, Settings Gear, GitHub disc) with the Nothing Lucent plate
//!   (`#141416` Dark / `#F6F6F8` Light) using C1-continuous alpha blending.

use crate::compose::Placement;
use crate::imageops::resize;
use crate::lucent::{dark_plate_of, plate_mask, LucentParams};
use crate::ratio_lock::srgb_to_cielab;
use image::{GrayImage, Luma, RgbaImage};

fn smoothstep(e0: f32, e1: f32, x: f32) -> f32 {
    let t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// Returns true when the icon is a full-bleed illustration/photo (e.g. Honkai: Star Rail)
/// rather than a flat-region icon or map: high edge-gradient density across a 32x32 thumbnail
/// combined with warm skin/pastel tones, so internal highlights/hair are never punched out.
fn is_illustrated_full_bleed(img: &RgbaImage) -> bool {
    const GRID: u32 = 32;
    let thumb = resize(img, GRID, GRID);
    let mut active = 0usize;
    let mut grad_hits = 0usize;
    let mut warm_skin_pastel = 0usize;
    for y in 0..GRID {
        for x in 0..GRID {
            let p = thumb.get_pixel(x, y);
            if p[3] < 128 {
                continue;
            }
            active += 1;
            let (l, a, b) = srgb_to_cielab(p[0], p[1], p[2]);
            let c = (a * a + b * b).sqrt();
            if l > 50.0 && a > 2.5 && b >= -2.0 && (4.0..=42.0).contains(&c) {
                warm_skin_pastel += 1;
            }
            if x + 1 < GRID && y + 1 < GRID {
                let pr = thumb.get_pixel(x + 1, y);
                let pd = thumb.get_pixel(x, y + 1);
                let diff = |q: &image::Rgba<u8>| {
                    if q[3] < 128 {
                        0.0
                    } else {
                        ((p[0] as f32 - q[0] as f32).powi(2)
                            + (p[1] as f32 - q[1] as f32).powi(2)
                            + (p[2] as f32 - q[2] as f32).powi(2))
                        .sqrt()
                    }
                };
                if diff(pr).max(diff(pd)) > 18.0 {
                    grad_hits += 1;
                }
            }
        }
    }
    if active < 16 {
        return false;
    }
    grad_hits * 100 >= active * 20 && warm_skin_pastel * 100 >= active * 15
}

/// Renders an icon in the isolated `RenderMode::PlateReplace` pipeline.
pub fn render(
    src: &RgbaImage,
    size: u32,
    lp: &LucentParams,
    pl: &Placement,
) -> (RgbaImage, Vec<String>) {
    let mut notes = vec!["render_mode:plate_replace".to_string()];
    let dark_plate = dark_plate_of(lp);

    // Exact 1:1 scale on the target canvas size (no crop-and-zoom, no glyph shifting).
    let mul = pl.scale_mul.clamp(0.1, 4.0);
    let target_w = ((size as f32) * mul).round().max(1.0) as u32;
    let target_h = ((size as f32) * mul).round().max(1.0) as u32;
    let mut work = resize(src, target_w, target_h);
    let (w, h) = (work.width() as usize, work.height() as usize);
    let n = w * h;

    let raw_plate = plate_mask(src, &work, size, lp.shape, &mut notes);
    let (bx0, by0, bx1, by1) =
        crate::imageops::alpha_bbox(&work, 24).unwrap_or((0, 0, w as u32, h as u32));
    let bw = bx1.saturating_sub(bx0).max(1) as f32;
    let bh = by1.saturating_sub(by0).max(1) as f32;

    // Keep exact 1:1 plate size of the base pack when the source icon already sits on a padded plate
    let plate = if bw < size as f32 * 0.965 && bh < size as f32 * 0.965 {
        let mut p_img = GrayImage::new(size, size);
        for y in 0..size {
            for x in 0..size {
                p_img.put_pixel(
                    x,
                    y,
                    Luma([(raw_plate[(y * size + x) as usize] * 255.0).round() as u8]),
                );
            }
        }
        let pw = bw.round().max(1.0) as u32;
        let ph = bh.round().max(1.0) as u32;
        let resized_p = image::imageops::resize(&p_img, pw, ph, image::imageops::FilterType::Triangle);
        let mut scaled_plate = vec![0.0f32; (size * size) as usize];
        let ox_p = bx0 as i32;
        let oy_p = by0 as i32;
        for py in 0..ph {
            for px in 0..pw {
                let tx = ox_p + px as i32;
                let ty = oy_p + py as i32;
                if tx >= 0 && ty >= 0 && (tx as u32) < size && (ty as u32) < size {
                    scaled_plate[(ty as u32 * size + tx as u32) as usize] =
                        resized_p.get_pixel(px, py)[0] as f32 / 255.0;
                }
            }
        }
        scaled_plate
    } else {
        raw_plate
    };

    // Sample perimeter 4px inside the visible box to detect white-bg vs dark/coloured plate vs illustration
    let mut perim_samples: Vec<[u8; 4]> = Vec::new();
    let sample_x0 = (bx0 + 4).min(bx1.saturating_sub(1));
    let sample_y0 = (by0 + 4).min(by1.saturating_sub(1));
    let sample_x1 = bx1.saturating_sub(5).max(sample_x0);
    let sample_y1 = by1.saturating_sub(5).max(sample_y0);
    {
        let raw = work.as_flat_samples().samples;
        for x in sample_x0..=sample_x1 {
            for y in [sample_y0, sample_y1] {
                let i = y as usize * w + x as usize;
                if raw[i * 4 + 3] > 120 {
                    perim_samples.push([raw[i * 4], raw[i * 4 + 1], raw[i * 4 + 2], raw[i * 4 + 3]]);
                }
            }
        }
        for y in sample_y0..=sample_y1 {
            for x in [sample_x0, sample_x1] {
                let i = y as usize * w + x as usize;
                if raw[i * 4 + 3] > 120 {
                    perim_samples.push([raw[i * 4], raw[i * 4 + 1], raw[i * 4 + 2], raw[i * 4 + 3]]);
                }
            }
        }
    }

    let illustrated = is_illustrated_full_bleed(&work);
    let mut white_perim = false;
    if !perim_samples.is_empty() {
        perim_samples.sort_by_key(|p| (p[3] as u32) * 1024 + p[0] as u32 + p[1] as u32 + p[2] as u32);
        let med = perim_samples[perim_samples.len() / 2];
        let (med_l, med_a_s, med_b_s) = srgb_to_cielab(med[0], med[1], med[2]);
        let med_c = (med_a_s * med_a_s + med_b_s * med_b_s).sqrt();
        white_perim = med_l > 78.0 && med_c < 12.0;
    }

    // Keep original source alpha mask before any white-to-lucent replacement, so the Lucent
    // backdrop never leaks outside the original rounded corners of dark/coloured plates.
    let orig_alpha: Vec<f32> = work
        .as_flat_samples()
        .samples
        .chunks_exact(4)
        .map(|p| p[3] as f32 / 255.0)
        .collect();

    // Step 1: Selectively remove bright outer rimlight (<= 2px inside the opaque edge)
    // without stretching inner details or smearing top highlights on Maps.
    {
        let snap = work.as_flat_samples().samples.to_vec();
        let raw = work.as_flat_samples_mut().samples;
        let cx = (bx0 + bx1) as f32 * 0.5;
        let cy = (by0 + by1) as f32 * 0.5;
        let rim_px = ((bw.min(bh) * 0.014).round() as i32).clamp(2, 3);

        for y in 0..h {
            for x in 0..w {
                let idx = y * w + x;
                let pa = snap[idx * 4 + 3];
                if pa < 20 {
                    continue;
                }
                let mut near_edge = false;
                'edge_scan: for dy in -rim_px..=rim_px {
                    for dx in -rim_px..=rim_px {
                        let nx = x as i32 + dx;
                        let ny = y as i32 + dy;
                        if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                            near_edge = true;
                            break 'edge_scan;
                        }
                        if snap[(ny as usize * w + nx as usize) * 4 + 3] < 40 {
                            near_edge = true;
                            break 'edge_scan;
                        }
                    }
                }
                if !near_edge {
                    continue;
                }
                // Sample strictly inward along the nearest edge normal (purely vertical on top/bottom
                // edges, purely horizontal on left/right edges, radial only in rounded corners) so
                // vertical roads/stripes (like Maps) never smear sideways.
                let step = (rim_px as f32) + 1.0;
                let rx = ((x as f32 + 0.5) - cx).abs() / (bw * 0.5);
                let ry = ((y as f32 + 0.5) - cy).abs() / (bh * 0.5);
                let (nx_dir, ny_dir) = if rx > 0.72 && ry > 0.72 {
                    let vx = cx - (x as f32 + 0.5);
                    let vy = cy - (y as f32 + 0.5);
                    let vlen = (vx * vx + vy * vy).sqrt().max(1.0);
                    (vx / vlen, vy / vlen)
                } else if ry >= rx {
                    (0.0, if (y as f32 + 0.5) < cy { 1.0 } else { -1.0 })
                } else {
                    (if (x as f32 + 0.5) < cx { 1.0 } else { -1.0 }, 0.0)
                };
                let sx = ((x as f32 + 0.5) + nx_dir * step)
                    .round()
                    .clamp(0.0, (w - 1) as f32) as usize;
                let sy = ((y as f32 + 0.5) + ny_dir * step)
                    .round()
                    .clamp(0.0, (h - 1) as f32) as usize;
                let si = sy * w + sx;
                if snap[si * 4 + 3] < 220 {
                    continue;
                }
                let (l_edge, a_edge, b_edge) =
                    srgb_to_cielab(snap[idx * 4], snap[idx * 4 + 1], snap[idx * 4 + 2]);
                let (l_in, a_in, b_in) =
                    srgb_to_cielab(snap[si * 4], snap[si * 4 + 1], snap[si * 4 + 2]);
                let c_edge = (a_edge * a_edge + b_edge * b_edge).sqrt();
                let c_in = (a_in * a_in + b_in * b_in).sqrt();
                if l_edge > 78.0
                    && c_edge < 18.0
                    && (l_edge > l_in + 10.0 || (l_edge > l_in + 5.0 && c_edge + 6.0 < c_in))
                {
                    let t = smoothstep(5.0, 14.0, l_edge - l_in);
                    raw[idx * 4] = ((snap[idx * 4] as f32) * (1.0 - t) + (snap[si * 4] as f32) * t).round() as u8;
                    raw[idx * 4 + 1] = ((snap[idx * 4 + 1] as f32) * (1.0 - t) + (snap[si * 4 + 1] as f32) * t).round() as u8;
                    raw[idx * 4 + 2] = ((snap[idx * 4 + 2] as f32) * (1.0 - t) + (snap[si * 4 + 2] as f32) * t).round() as u8;
                }
            }
        }
    }

    // Step 2: Smooth C1 replacement of white / near-white regions with the Nothing Lucent plate
    // underneath, skipped for illustrated full-bleed artwork (e.g. Honkai: Star Rail).
    if !illustrated {
        let snap = work.as_flat_samples().samples.to_vec();
        let raw = work.as_flat_samples_mut().samples;
        if white_perim {
            for idx in 0..n {
                let a_orig = raw[idx * 4 + 3];
                if a_orig == 0 {
                    continue;
                }
                let (l_s, a_s, b_s) = srgb_to_cielab(raw[idx * 4], raw[idx * 4 + 1], raw[idx * 4 + 2]);
                let c_s = (a_s * a_s + b_s * b_s).sqrt();
                let w_neutral = 1.0 - smoothstep(5.0, 16.0, c_s);
                let w_light = smoothstep(72.0, 88.0, l_s);
                let t = w_neutral * w_light;
                if t > 0.0 {
                    raw[idx * 4 + 3] = ((a_orig as f32) * (1.0 - t)).round().clamp(0.0, 255.0) as u8;
                }
            }
        } else {
            // Non-white plates (WhatsApp, Maps, Settings, GitHub, Discord):
            // Seed from clear white/highlight pixels (L* > 84, C* < 18) and flood-fill through
            // connected light/silver/pastel glyph pixels (L* > 63, C* < 28) so gradient-shaded
            // light glyphs (WhatsApp ring, GitHub silver disc, Discord logo) become uniformly Lucent.
            let mut in_light_glyph = vec![false; n];
            let mut queue = Vec::with_capacity(n / 8);
            let mut labs = vec![(0.0f32, 0.0f32, 0.0f32, 0.0f32); n];
            let mut is_seed_candidate = vec![false; n];
            for idx in 0..n {
                if snap[idx * 4 + 3] < 40 {
                    continue;
                }
                let (l_s, a_s, b_s) = srgb_to_cielab(snap[idx * 4], snap[idx * 4 + 1], snap[idx * 4 + 2]);
                let c_s = (a_s * a_s + b_s * b_s).sqrt();
                labs[idx] = (l_s, a_s, b_s, c_s);
                if l_s > 84.0 && c_s < 18.0 {
                    is_seed_candidate[idx] = true;
                }
            }
            // Only seed from >= 3x3 white cores so thin 1-2px specular glass rings (like Maps)
            // are not seeded directly. Detect if seeds touch the icon's outer perimeter (Maps roads)
            // vs interior-only light glyphs (WhatsApp, Discord, GitHub, Settings).
            let mut touches_perim = false;
            let margin = 6u32;
            for y in 1..h.saturating_sub(1) {
                for x in 1..w.saturating_sub(1) {
                    let idx = y * w + x;
                    if !is_seed_candidate[idx] {
                        continue;
                    }
                    let mut all_white = true;
                    'core_check: for dy in -1i32..=1 {
                        for dx in -1i32..=1 {
                            if !is_seed_candidate[(y as i32 + dy) as usize * w + (x as i32 + dx) as usize] {
                                all_white = false;
                                break 'core_check;
                            }
                        }
                    }
                    if all_white {
                        in_light_glyph[idx] = true;
                        queue.push(idx);
                        if (x as u32) <= bx0 + margin
                            || (x as u32) + margin >= bx1
                            || (y as u32) <= by0 + margin
                            || (y as u32) + margin >= by1
                        {
                            touches_perim = true;
                        }
                    }
                }
            }
            let bw = bx1.saturating_sub(bx0);
            let bh = by1.saturating_sub(by0);
            let inset11 = ((bw.min(bh) as f32) * 0.11).round() as u32;
            let (min_l, max_c, max_step) = if touches_perim {
                // Maps roads: stay strictly on neutral flat roads (L* > 85, C* < 10)
                // so the translucent liquid-glass ring around the pin stays intact.
                (85.0f32, 10.0f32, 3.0f32)
            } else {
                // Interior light/gradient glyphs (WhatsApp, Discord, GitHub, Settings)
                (70.0f32, 56.0f32, 6.5f32)
            };
            let mut head = 0;
            while head < queue.len() {
                let p = queue[head];
                head += 1;
                let (pl, pa_s, pb_s, _) = labs[p];
                let x = p % w;
                let y = p / w;
                for dy in -1i32..=1 {
                    for dx in -1i32..=1 {
                        if dx == 0 && dy == 0 {
                            continue;
                        }
                        let (nx, ny) = (x as i32 + dx, y as i32 + dy);
                        if nx < 0 || ny < 0 || nx >= w as i32 || ny >= h as i32 {
                            continue;
                        }
                        let nb = ny as usize * w + nx as usize;
                        if in_light_glyph[nb] || snap[nb * 4 + 3] < 40 {
                            continue;
                        }
                        let (nl, na_s, nb_s, nc) = labs[nb];
                        let step_de = ((nl - pl).powi(2) + (na_s - pa_s).powi(2) + (nb_s - pb_s).powi(2)).sqrt();
                        let in_inner = (nx as u32) >= bx0 + inset11
                            && (nx as u32) + inset11 < bx1
                            && (ny as u32) >= by0 + inset11
                            && (ny as u32) + inset11 < by1;
                        let eff_min_l = if !touches_perim && in_inner { 56.0f32 } else { min_l };
                        let eff_max_step = if !touches_perim && nl <= 70.0 { 3.2f32 } else { max_step };
                        if nl > eff_min_l && nc < max_c && step_de <= eff_max_step {
                            in_light_glyph[nb] = true;
                            queue.push(nb);
                        }
                    }
                }
            }
            // Absorb isolated 1px light-grey specks surrounded by >= 6/8 light-glyph neighbors
            let copy_mask = in_light_glyph.clone();
            for y in 1..h.saturating_sub(1) {
                for x in 1..w.saturating_sub(1) {
                    let idx = y * w + x;
                    if copy_mask[idx] || labs[idx].0 <= 65.0 {
                        continue;
                    }
                    let mut cnt = 0u8;
                    for dy in -1i32..=1 {
                        for dx in -1i32..=1 {
                            if (dx != 0 || dy != 0)
                                && copy_mask[(y as i32 + dy) as usize * w + (x as i32 + dx) as usize]
                            {
                                cnt += 1;
                            }
                        }
                    }
                    if cnt >= 6 {
                        in_light_glyph[idx] = true;
                    }
                }
            }
            for y in 0..h {
                for x in 0..w {
                    let idx = y * w + x;
                    if in_light_glyph[idx] {
                        raw[idx * 4 + 3] = 0;
                    } else if raw[idx * 4 + 3] > 0 {
                        // Soft 1px anti-aliased edge on pixels directly touching the punched light glyph
                        let mut touches_hole = false;
                        for (dx, dy) in [(-1i32, 0), (1, 0), (0, -1), (0, 1)] {
                            let (nx, ny) = (x as i32 + dx, y as i32 + dy);
                            if nx >= 0
                                && ny >= 0
                                && (nx as usize) < w
                                && (ny as usize) < h
                                && in_light_glyph[ny as usize * w + nx as usize]
                            {
                                touches_hole = true;
                                break;
                            }
                        }
                        if touches_hole {
                            let (l_s, _, _, c_s) = labs[idx];
                            if c_s < 46.0 && l_s > 60.0 {
                                let fade = 1.0 - smoothstep(60.0, 74.0, l_s) * 0.7;
                                raw[idx * 4 + 3] = (raw[idx * 4 + 3] as f32 * fade).round() as u8;
                            }
                        }
                    }
                }
            }
            // In dark mode on Maps-like icons (neutral dark roads on a punched white base),
            // turn the dark neutral roads into crisp light/white roads while leaving the
            // coloured highway/pin and the translucent glass halo around the dot untouched.
            if touches_perim && dark_plate {
                for idx in 0..n {
                    if raw[idx * 4 + 3] == 0 {
                        continue;
                    }
                    let (l_s, _, _, c_s) = labs[idx];
                    if c_s < 14.0 && l_s < 62.0 {
                        let w_c = 1.0 - smoothstep(8.0, 14.0, c_s);
                        let w_l = 1.0 - smoothstep(50.0, 62.0, l_s);
                        let mix = w_c * w_l;
                        // Map dark road tones (L* ~20..50) to clean off-white / light grey
                        let target_v = (246.0 - (l_s - 22.0).max(0.0) * 0.9).clamp(216.0, 248.0);
                        raw[idx * 4] = ((raw[idx * 4] as f32) * (1.0 - mix) + target_v * mix).round() as u8;
                        raw[idx * 4 + 1] = ((raw[idx * 4 + 1] as f32) * (1.0 - mix) + target_v * mix).round() as u8;
                        raw[idx * 4 + 2] = ((raw[idx * 4 + 2] as f32) * (1.0 - mix) + (target_v + 2.0).min(255.0) * mix).round() as u8;
                    }
                }
            }
        }
    } else {
        notes.push("illustrated_full_bleed:preserved".to_string());
    }

    // Step 3: Compose centered 1:1 onto the Nothing Lucent plate (#141416 Dark / #F6F6F8 Light).
    // On non-white plates, gate the backdrop alpha by `orig_alpha` so Light-mode #F6F6F8 never
    // leaks out as a white fringe around dark icons (Netflix, Spotify, GitHub).
    let ox = ((size as f32 - target_w as f32) * 0.5 + pl.offset_x * size as f32).round() as i64;
    let oy = ((size as f32 - target_h as f32) * 0.5 + pl.offset_y * size as f32).round() as i64;

    let bd = if dark_plate {
        [0x32, 0x32, 0x38, lp.backdrop[3]]
    } else {
        [0xF6, 0xF6, 0xF8, lp.backdrop[3]]
    };

    let mut out = RgbaImage::new(size, size);
    for y in 0..size {
        for x in 0..size {
            let i = (y * size + x) as usize;
            let m = plate[i];
            if m <= 0.0 {
                continue;
            }
            let gx = x as i64 - ox;
            let gy = y as i64 - oy;
            let in_work = gx >= 0 && gy >= 0 && (gx as u32) < target_w && (gy as u32) < target_h;
            let plate_gate = if white_perim || !in_work {
                1.0
            } else {
                orig_alpha[gy as usize * w + gx as usize]
            };
            let pa = bd[3] as f32 / 255.0 * m * plate_gate;
            let mut r = bd[0] as f32 / 255.0 * pa;
            let mut g = bd[1] as f32 / 255.0 * pa;
            let mut b = bd[2] as f32 / 255.0 * pa;
            let mut a = pa;
            if in_work {
                let q = work.get_pixel(gx as u32, gy as u32);
                let qa = q[3] as f32 / 255.0 * m;
                r = q[0] as f32 / 255.0 * qa + r * (1.0 - qa);
                g = q[1] as f32 / 255.0 * qa + g * (1.0 - qa);
                b = q[2] as f32 / 255.0 * qa + b * (1.0 - qa);
                a = qa + a * (1.0 - qa);
            }
            let enc = |v: f32| (v.clamp(0.0, 1.0) * 255.0).round() as u8;
            if a > 1e-4 {
                out.put_pixel(x, y, image::Rgba([enc(r / a), enc(g / a), enc(b / a), enc(a)]));
            } else {
                out.put_pixel(x, y, image::Rgba([0, 0, 0, 0]));
            }
        }
    }
    (out, notes)
}
