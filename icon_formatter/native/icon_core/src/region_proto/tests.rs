    use super::*;

    fn test_shape() -> PackShapeDto {
        PackShapeDto::default()
    }

    #[test]
    fn r5_golden_pixel_hash_baseline() {
        fn fnv1a(bytes: &[u8]) -> u64 {
            let mut h: u64 = 0xcbf29ce484222325;
            for &b in bytes {
                h ^= b as u64;
                h = h.wrapping_mul(0x100000001b3);
            }
            h
        }
        let shape = test_shape();
        let dark_plate = [24, 24, 26, 204];
        let light_plate = [245, 245, 247, 255];

        // 1. Dark plate + white glyph with trapped hole
        let mut f1 = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        for y in 24..72 {
            for x in 24..72 {
                let hole = x >= 40 && x < 56 && y >= 40 && y < 56;
                if !hole {
                    f1.put_pixel(x, y, Rgba([240, 240, 242, 255]));
                }
            }
        }
        let r1 = process_icon_region_proto(&f1, None, dark_plate, light_plate, &shape);

        // 2. Full-bleed edge-to-edge synthetic gradient artwork
        let mut f2 = RgbaImage::new(96, 96);
        for y in 0..96u32 {
            for x in 0..96u32 {
                let r = ((x * 255) / 95) as u8;
                let g = ((y * 255) / 95) as u8;
                let b = (((x + y) * 127) / 95) as u8;
                f2.put_pixel(x, y, Rgba([r, g, b, 255]));
            }
        }
        let r2 = process_icon_region_proto(&f2, Some(&f2), dark_plate, light_plate, &shape);

        // 3. Chromatic red glyph on dark translucent plate
        let mut f3 = RgbaImage::from_pixel(96, 96, Rgba([22, 22, 24, 180]));
        for y in 28..68 {
            for x in 28..68 {
                let dx = x as i32 - 48;
                let dy = y as i32 - 48;
                if dx * dx + dy * dy <= 20 * 20 {
                    f3.put_pixel(x, y, Rgba([220, 45, 50, 255]));
                }
            }
        }
        let r3 = process_icon_region_proto(&f3, None, dark_plate, light_plate, &shape);

        let h1 = (fnv1a(r1.output_light.as_raw()), fnv1a(r1.overlay.as_raw()));
        let h2 = (fnv1a(r2.output_light.as_raw()), fnv1a(r2.overlay.as_raw()));
        let h3 = (fnv1a(r3.output_light.as_raw()), fnv1a(r3.overlay.as_raw()));
        assert_eq!(h1, (0xd618b9fe4eba1ebd, 0x6de2553e296a9325), "f1 pixel hash changed");
        assert_eq!(h2, (0xdceaa8a3af2026c7, 0xb24d2a0c9ee71108), "f2 pixel hash changed");
        assert_eq!(h3, (0xa6a5cbcecc9fbdfb, 0x6d3cdbae107a476b), "f3 pixel hash changed");
    }

    #[test]
    fn tiktok_like_white_note_with_thin_chroma_edges_inverts_note() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([28, 28, 30, 220]));
        // White note stem + head touching dark plate
        for y in 24..72 {
            for x in 42..56 {
                img.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
        }
        // Thin cyan accent on left, thin magenta accent on right
        for y in 26..68 {
            img.put_pixel(40, y, Rgba([30, 235, 240, 255]));
            img.put_pixel(41, y, Rgba([30, 235, 240, 255]));
            img.put_pixel(56, y, Rgba([250, 45, 95, 255]));
            img.put_pixel(57, y, Rgba([250, 45, 95, 255]));
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [28, 28, 30, 220],
            [244, 244, 246, 230],
            &test_shape(),
        );
        assert!(res.qa.inverted_neutral_pixels > 100, "white note must invert");
        let center = res.output_light.get_pixel(48, 48);
        assert!(center[0] < 130, "center note should be dark on light plate, got {:?}", center);
    }

    #[test]
    fn reddit_like_white_mascot_inside_orange_circle_stays_white() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([28, 28, 30, 220]));
        for y in 0..96 {
            for x in 0..96 {
                let dx = x as f32 - 48.0;
                let dy = y as f32 - 48.0;
                let d = (dx * dx + dy * dy).sqrt();
                if d < 32.0 {
                    img.put_pixel(x, y, Rgba([255, 69, 0, 255]));
                }
                if d < 18.0 {
                    img.put_pixel(x, y, Rgba([252, 252, 252, 255]));
                }
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [28, 28, 30, 220],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let face = res.output_light.get_pixel(48, 48);
        assert!(face[0] > 200 && face[1] > 200 && face[2] > 200, "enclosed mascot face must stay white, got {:?}", face);
        assert!(res.qa.preserved_detail_pixels > 200);
    }

    #[test]
    fn pale_yellow_glyph_darkens_in_oklch_for_contrast() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([28, 28, 30, 220]));
        for y in 26..70 {
            for x in 26..70 {
                img.put_pixel(x, y, Rgba([255, 240, 120, 255]));
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [28, 28, 30, 220],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let c = res.output_light.get_pixel(48, 48);
        assert!(c[0] >= 225 && c[1] >= 200, "pale yellow should stay pure sunny yellow (zero dark veil), got {:?}", c);
        assert!(res.qa.contrast_median >= 1.10, "got {}", res.qa.contrast_median);
    }

    #[test]
    fn chatgpt_like_white_glyph_with_trapped_hole_inverts_to_dark() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        for y in 0..96 {
            for x in 0..96 {
                let dx = x as f32 - 48.0;
                let dy = y as f32 - 48.0;
                let d = (dx * dx + dy * dy).sqrt();
                if (16.0..=30.0).contains(&d) {
                    img.put_pixel(x, y, Rgba([250, 250, 252, 255]));
                }
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [24, 24, 26, 204],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let ring = res.output_light.get_pixel(48, 25);
        assert!(ring[0] < 130, "white ring with trapped hole must invert to dark, got {:?}", ring);
        assert_eq!(res.qa.dominant_class, "glyph-neutral");
    }

    #[test]
    fn cieid_like_chromatic_d_with_trapped_dark_hole_clears_hole() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        for y in 20..76 {
            for x in 24..72 {
                img.put_pixel(x, y, Rgba([20, 120, 245, 255]));
            }
        }
        for y in 34..62 {
            for x in 38..58 {
                img.put_pixel(x, y, Rgba([24, 24, 26, 204]));
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [24, 24, 26, 204],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let hole = res.output_light.get_pixel(48, 48);
        let plate_sample = res.output_light.get_pixel(48, 12);
        assert!(
            (hole[0] as i32 - plate_sample[0] as i32).abs() <= 34
                && (hole[1] as i32 - plate_sample[1] as i32).abs() <= 34
                && (hole[2] as i32 - plate_sample[2] as i32).abs() <= 34,
            "trapped dark hole must clear to match rendered plate, hole={:?} plate={:?}",
            hole,
            plate_sample
        );
    }

    #[test]
    fn gboard_like_grey_keys_with_white_letters_produce_light_keyboard() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        for y in 20..76 {
            for x in 24..72 {
                img.put_pixel(x, y, Rgba([95, 95, 102, 255]));
            }
        }
        for y in 38..58 {
            for x in 42..54 {
                img.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [24, 24, 26, 204],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let keycap = res.output_light.get_pixel(30, 30);
        let letter = res.output_light.get_pixel(48, 48);
        assert!(keycap[0] > 165, "grey keycap must become light, got {:?}", keycap);
        assert!(letter[0] < 130, "letter inside grey keycap must become dark, got {:?}", letter);
    }

    #[test]
    fn calendar_shaded_9_inverts_dark_and_keeps_red_mon() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        // Red 'Mon' bar at top
        for y in 20..30 {
            for x in 32..64 {
                img.put_pixel(x, y, Rgba([235, 65, 65, 255]));
            }
        }
        // Shaded '9' ring: white top half, mid-grey bottom half, dark hole in middle
        for y in 36..78 {
            for x in 30..66 {
                let dx = x as f32 - 48.0;
                let dy = y as f32 - 57.0;
                let d = (dx * dx + dy * dy).sqrt();
                if (8.0..=17.0).contains(&d) {
                    if y < 58 {
                        img.put_pixel(x, y, Rgba([245, 245, 248, 255]));
                    } else {
                        img.put_pixel(x, y, Rgba([150, 150, 155, 255]));
                    }
                }
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [24, 24, 26, 204],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let top_9 = res.output_light.get_pixel(48, 43);
        let bot_9 = res.output_light.get_pixel(48, 70);
        let red_mon = res.output_light.get_pixel(48, 25);
        assert!(top_9[0] < 130, "top of Calendar 9 must invert dark, got {:?}", top_9);
        assert!(bot_9[0] < 140, "shaded bottom of Calendar 9 must invert dark, got {:?}", bot_9);
        assert!(red_mon[0] > red_mon[1] + 50, "red Mon must stay red, got {:?}", red_mon);
    }

    #[test]
    fn kfc_like_white_face_with_small_dark_features_and_red_bands_stays_mascot() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        // White bucket/face touching outer plate
        for y in 24..72 {
            for x in 26..70 {
                img.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
        }
        // Left/right red bands
        for y in 28..64 {
            for x in 27..33 {
                img.put_pixel(x, y, Rgba([225, 25, 45, 255]));
            }
            for x in 63..69 {
                img.put_pixel(x, y, Rgba([225, 25, 45, 255]));
            }
        }
        // 4 small dark facial features (glasses L/R, mustache, goatee)
        for &(fx, fy, fw, fh) in &[(40u32, 38u32, 5u32, 4u32), (51, 38, 5, 4), (41, 48, 14, 3), (45, 55, 6, 4)] {
            for y in fy..fy + fh {
                for x in fx..fx + fw {
                    img.put_pixel(x, y, Rgba([18, 18, 20, 255]));
                }
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [24, 24, 26, 204],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let cheek = res.output_light.get_pixel(48, 44);
        assert!(cheek[0] > 200 && cheek[1] > 200 && cheek[2] > 200, "KFC face must stay white, got {:?}", cheek);
        assert_eq!(res.qa.dominant_class, "mascot");
    }

    #[test]
    fn fringe_decontamination_removes_dark_halo_around_red_glyph() {
        let mut fg = RgbaImage::from_pixel(16, 16, Rgba([0, 0, 0, 0]));
        let mut outer = vec![true; 16 * 16];
        // Clean red interior (6..10, 6..10)
        for y in 6..10 {
            for x in 6..10 {
                fg.put_pixel(x, y, Rgba([230, 30, 40, 255]));
                outer[(y * 16 + x) as usize] = false;
            }
        }
        // Contaminated border pixel (50% blend of dark plate [24,24,26] and red [230,30,40])
        fg.put_pixel(5, 7, Rgba([127, 27, 33, 255]));
        outer[(7 * 16 + 5) as usize] = false;

        decontaminate_fringe(&mut fg, &outer, [24, 24, 26, 204]);
        let cleaned = fg.get_pixel(5, 7);
        assert!(cleaned[0] > 200, "fringe pixel should recover pure red, got {:?}", cleaned);
        assert!(cleaned[3] < 200 && cleaned[3] > 60, "fringe pixel should keep smooth AA alpha, got {:?}", cleaned);
    }

    #[test]
    fn copilot_small_white_badge_with_dark_text_stays_white_badge() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        // Large colorful Copilot body
        for y in 18..76 {
            for x in 18..78 {
                img.put_pixel(x, y, Rgba([60, 150, 250, 255]));
            }
        }
        // Small white '365' badge at bottom-right (area ~3.7% of canvas)
        for y in 58..76 {
            for x in 56..76 {
                img.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
        }
        // Dark '365' glyph dot inside badge
        for y in 65..70 {
            for x in 63..69 {
                img.put_pixel(x, y, Rgba([20, 20, 24, 255]));
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [24, 24, 26, 204],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let badge = res.output_light.get_pixel(60, 62);
        assert!(badge[0] > 200 && badge[1] > 200 && badge[2] > 200, "small white badge must stay white, got {:?}", badge);
    }

    #[test]
    fn maps_white_arrow_inside_blue_circle_stays_white_even_with_grey_roads() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        // Grey road background covering a big chunk
        for y in 16..80 {
            for x in 16..80 {
                img.put_pixel(x, y, Rgba([92, 92, 98, 255]));
            }
        }
        // Blue pin circle
        for y in 30..70 {
            for x in 28..68 {
                let dx = x as f32 - 48.0;
                let dy = y as f32 - 50.0;
                if dx * dx + dy * dy <= 256.0 {
                    img.put_pixel(x, y, Rgba([18, 120, 248, 255]));
                }
            }
        }
        // White arrow inside blue circle
        for y in 42..58 {
            for x in 42..54 {
                img.put_pixel(x, y, Rgba([252, 252, 254, 255]));
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [24, 24, 26, 204],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let arrow = res.output_light.get_pixel(48, 50);
        assert!(arrow[0] > 200 && arrow[1] > 200 && arrow[2] > 200, "white arrow inside blue circle must stay white, got {:?}", arrow);
    }

    #[test]
    fn squircle_outer_rim_dark_slivers_are_stripped_clean() {
        let shape = test_shape();
        let mask = build_pack_shape_mask(96, 96, &shape);
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        // Inject a dark bevel sliver right on the outer squircle rim (mask < 0.98)
        let mut rim_xy = None;
        for y in 0..96 {
            for x in 0..96 {
                let m = mask[(y * 96 + x) as usize];
                if m > 0.55 && m < 0.92 {
                    img.put_pixel(x, y, Rgba([40, 40, 44, 255]));
                    rim_xy = Some((x, y));
                }
            }
        }
        let (fg, is_plate) = uncomposite_plate(&img, &mask, [24, 24, 26, 204]);
        let (rx, ry) = rim_xy.expect("must have squircle rim pixel");
        assert!(is_plate[(ry * 96 + rx) as usize], "rim dark sliver must be marked plate");
        assert_eq!(fg.get_pixel(rx, ry)[3], 0, "rim dark sliver must have alpha 0");
    }

    #[test]
    fn transparent_glyph_source_skips_uncomposite_and_has_zero_rim_slivers() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        // Clean transparent blue shield glyph
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 8..56 {
            for x in 12..52 {
                glyph.put_pixel(x, y, Rgba([16, 118, 224, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        // Rim must be spotless (matches interior plate sheen with zero dark bevel slivers!)
        let rim = res.output_light.get_pixel(48, 4);
        let plate_in = res.output_light.get_pixel(48, 7);
        assert!(
            (rim[0] as i32 - plate_in[0] as i32).abs() <= 16
                && (rim[1] as i32 - plate_in[1] as i32).abs() <= 16
                && (rim[2] as i32 - plate_in[2] as i32).abs() <= 16,
            "plate rim must be spotless without dark slivers, rim={:?} plate={:?}",
            rim,
            plate_in
        );
        assert_eq!(res.qa.status, "ready");
    }

    #[test]
    fn reddit_exposed_white_head_with_internal_orange_eyes_stays_white() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([28, 28, 30, 220]));
        // White mascot head directly touching the outer dark plate
        for y in 26..70 {
            for x in 20..76 {
                let dx = (x as f32 - 48.0) / 26.0;
                let dy = (y as f32 - 48.0) / 20.0;
                if dx * dx + dy * dy <= 1.0 {
                    img.put_pixel(x, y, Rgba([252, 252, 252, 255]));
                }
            }
        }
        // Two internal orange eyes NOT touching the outer plate
        for &(ex, ey) in &[(38.0f32, 46.0f32), (58.0f32, 46.0f32)] {
            for y in 36..56 {
                for x in 28..68 {
                    let dx = x as f32 - ex;
                    let dy = y as f32 - ey;
                    if dx * dx + dy * dy <= 25.0 {
                        img.put_pixel(x, y, Rgba([255, 69, 0, 255]));
                    }
                }
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [28, 28, 30, 220],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let cheek = res.output_light.get_pixel(48, 58);
        assert!(
            cheek[0] > 200 && cheek[1] > 200 && cheek[2] > 200,
            "exposed Reddit white head with internal orange eyes must stay white, got {:?}",
            cheek
        );
        assert_eq!(res.qa.dominant_class, "mascot");
    }

    #[test]
    fn tiktok_high_chroma_edge_white_note_still_inverts() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([28, 28, 30, 220]));
        // White note stem + head touching outer dark plate, NO internal enclosed eyes
        for y in 24..72 {
            for x in 42..54 {
                img.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
        }
        // Thick cyan & magenta accents (>45% of subject area) also touching the outer dark plate
        for y in 24..72 {
            for x in 34..42 {
                img.put_pixel(x, y, Rgba([30, 235, 240, 255]));
            }
            for x in 54..62 {
                img.put_pixel(x, y, Rgba([250, 45, 95, 255]));
            }
        }
        let res = process_icon_region_proto(
            &img,
            None,
            [28, 28, 30, 220],
            [244, 244, 246, 230],
            &test_shape(),
        );
        let center = res.output_light.get_pixel(48, 48);
        assert!(
            center[0] < 130,
            "TikTok-like white note with thick outer chroma edges must invert to dark, got {:?}",
            center
        );
    }

    #[test]
    fn flat_background_icon_is_not_classified_full_image() {
        let mut img = RgbaImage::from_pixel(96, 96, Rgba([20, 120, 230, 255]));
        for y in 28..68 {
            for x in 28..68 {
                img.put_pixel(x, y, Rgba([255, 255, 255, 255]));
            }
        }
        assert!(!is_strict_full_image(&img), "flat colored square must NOT be full-image");
    }

    #[test]
    fn complex_edge_to_edge_artwork_is_classified_full_image() {
        let mut img = RgbaImage::new(96, 96);
        for y in 0..96 {
            for x in 0..96 {
                let r = ((x * 17 + y * 31) ^ (x * y)) as u8;
                let g = ((x * 43 + y * 13) ^ (x + y * 7)) as u8;
                let b = ((x * 11 + y * 59) ^ (x * 5u32).wrapping_sub(y)) as u8;
                img.put_pixel(x, y, Rgba([r, g, b, 255]));
            }
        }
        assert!(is_strict_full_image(&img), "textured edge-to-edge art must be full-image");
    }

    #[test]
    fn c1_stale_mismatched_foreground_is_rejected() {
        let shape = test_shape();
        let mut pack = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        // Pack shows a wide green triangle-like mass
        for y in 20..76 {
            for x in 20..76 {
                pack.put_pixel(x, y, Rgba([30, 200, 90, 255]));
            }
        }
        // Stale foreground shows a completely different orange small circle on top-left
        let mut stale_fg = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 0]));
        for y in 18..50 {
            for x in 18..50 {
                let dx = x as f32 - 34.0;
                let dy = y as f32 - 34.0;
                if dx * dx + dy * dy <= 196.0 {
                    stale_fg.put_pixel(x, y, Rgba([245, 70, 20, 255]));
                }
            }
        }
        assert!(
            !is_source_consistent_with_pack(&stale_fg, &pack, [24, 24, 26, 204], &shape),
            "mismatched stale foreground must be rejected"
        );
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&stale_fg),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert!(res.qa.source_fallback_reason.contains("fg_mismatch_discarded"));
    }

    #[test]
    fn c2_opaque_dark_plate_flood_fill_removes_box_without_foreground() {
        let shape = test_shape();
        // Fully opaque (alpha=255) dark neutral plate with a centered white ring
        let mut pack = RgbaImage::from_pixel(96, 96, Rgba([32, 32, 35, 255]));
        for y in 0..96 {
            for x in 0..96 {
                let dx = x as f32 - 48.0;
                let dy = y as f32 - 48.0;
                let d = (dx * dx + dy * dy).sqrt();
                if (14.0..=26.0).contains(&d) {
                    pack.put_pixel(x, y, Rgba([248, 248, 250, 255]));
                }
            }
        }
        let res = process_icon_region_proto(
            &pack,
            None,
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let bg_sample = res.output_light.get_pixel(48, 12);
        assert!(
            bg_sample[0] > 205 && bg_sample[1] > 205 && bg_sample[2] > 205,
            "opaque dark plate box must be removed to reveal clean light plate, got {:?}",
            bg_sample
        );
        let stroke = res.output_light.get_pixel(48, 28);
        assert!(
            stroke[0] < 130,
            "white glyph on opaque dark plate must invert to crisp dark, got {:?}",
            stroke
        );
    }

    #[test]
    fn c3_clean_glyph_dark_opaque_object_stays_dark() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        // Clean transparent glyph of a dark grey pill/cloud (l ~ 0.35 -> bucket 2, not inverted white)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 16..48 {
            for x in 12..52 {
                glyph.put_pixel(x, y, Rgba([65, 65, 70, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let center = res.output_light.get_pixel(48, 48);
        assert!(
            center[0] < 120,
            "dark opaque object must stay dark on light plate, got {:?}",
            center
        );
    }

    #[test]
    fn c4_thin_pale_chromatic_glyph_darkens_for_launcher48() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        // Thin pale cyan wordmark-like stroke (opaque_ratio > 0.06, bbox fill < 0.38)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for x in 8..56 {
            for y in 20..24 {
                glyph.put_pixel(x, y, Rgba([95, 205, 225, 255]));
            }
            for y in 40..44 {
                glyph.put_pixel(x, y, Rgba([95, 205, 225, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert!(
            res.qa.darkened_color_pixels > 0
                || res.qa.chosen_candidate == "brand_tinted_plate_white_glyph",
            "thin pale glyph must darken or invert onto brand plate"
        );
        assert!(
            res.qa.contrast_launcher48 >= 1.55,
            "thin pale glyph must maintain launcher48 contrast on luminous plate, got {}",
            res.qa.contrast_launcher48
        );
    }

    #[test]
    fn c5_tiny_neutral_aa_does_not_trigger_uncertain_review() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 204]));
        // Crisp dark glyph with tiny enclosed mid-grey AA pocket (< 80 px)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 12..52 {
                glyph.put_pixel(x, y, Rgba([20, 20, 22, 255]));
            }
        }
        for y in 30..34 {
            for x in 30..34 {
                glyph.put_pixel(x, y, Rgba([115, 115, 120, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert_eq!(res.qa.regions_uncertain, 0, "tiny neutral AA must not trigger uncertain");
    }

    #[test]
    fn c2_translucent_dark_plate_alpha57_is_stripped_clean() {
        let shape = test_shape();
        // Real N-Studio glass plate: R=0, G=0, B=0, A=57 with a centered white ring (A=255)
        let mut pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        for y in 0..96 {
            for x in 0..96 {
                let dx = x as f32 - 48.0;
                let dy = y as f32 - 48.0;
                let d = (dx * dx + dy * dy).sqrt();
                if (14.0..=26.0).contains(&d) {
                    pack.put_pixel(x, y, Rgba([248, 248, 250, 255]));
                }
            }
        }
        let res = process_icon_region_proto(
            &pack,
            None,
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let bg_sample = res.output_light.get_pixel(48, 12);
        assert!(
            bg_sample[0] > 205 && bg_sample[1] > 205 && bg_sample[2] > 205,
            "translucent A=57 dark plate must be stripped to reveal clean light plate, got {:?}",
            bg_sample
        );
        let stroke = res.output_light.get_pixel(48, 28);
        assert!(
            stroke[0] < 130,
            "white glyph on A=57 dark plate must invert to crisp dark, got {:?}",
            stroke
        );
    }

    #[test]
    fn c1_translucent_plate_alpha57_accepts_valid_cropped_foreground() {
        let shape = test_shape();
        // Pack 96x96 with real A=57 dark plate and centered blue bar (A=255)
        let mut pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        for y in 20..76 {
            for x in 36..60 {
                pack.put_pixel(x, y, Rgba([0, 138, 255, 255]));
            }
        }
        // Cropped 32x56 transparent blue bar foreground (like real Facebook master)
        let fg = RgbaImage::from_pixel(32, 56, Rgba([0, 129, 255, 255]));
        assert!(
            is_source_consistent_with_pack(&fg, &pack, [24, 24, 26, 204], &shape),
            "valid cropped foreground on A=57 translucent plate must be accepted"
        );
    }

    #[test]
    fn c1_hue_histogram_rejects_drive_cloud_vs_three_color_triangle() {
        let shape = test_shape();
        // Pack shows 3-color Drive-like triangle (green + yellow + blue)
        let mut pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        for y in 20..76 {
            for x in 20..76 {
                let color = if y < 40 {
                    Rgba([250, 190, 20, 255]) // yellow
                } else if x < 48 {
                    Rgba([30, 170, 90, 255]) // green
                } else {
                    Rgba([30, 120, 240, 255]) // blue
                };
                pack.put_pixel(x, y, color);
            }
        }
        // Stale foreground shows a monochrome blue cloud on a transparent canvas
        let mut cloud_fg = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 16..48 {
            for x in 10..54 {
                cloud_fg.put_pixel(x, y, Rgba([0, 135, 235, 255]));
            }
        }
        assert!(
            !is_source_consistent_with_pack(&cloud_fg, &pack, [24, 24, 26, 204], &shape),
            "monochrome blue cloud must be rejected against 3-color triangle via hue histogram"
        );
    }

    #[test]
    fn c3_calculator_dark_body_with_orange_buttons_stays_dark() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Clean glyph: mid-dark grey calculator body enclosing 3 orange buttons
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 8..56 {
            for x in 14..50 {
                glyph.put_pixel(x, y, Rgba([115, 115, 122, 255]));
            }
        }
        for &(bx, by) in &[(38u32, 20u32), (38, 32), (38, 44)] {
            for y in by..by + 6 {
                for x in bx..bx + 6 {
                    glyph.put_pixel(x, y, Rgba([245, 140, 25, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let body = res.output_light.get_pixel(32, 36);
        assert!(
            body[0] < 165,
            "calculator body enclosing orange buttons must NOT invert to pale light grey, got {:?}",
            body
        );
    }

    #[test]
    fn c1_gold_pack_rejects_achromatic_original_even_at_high_iou() {
        let shape = test_shape();
        // Pack shows a gold Brawl Stars-like circle/skull on A=57 translucent plate
        let mut pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        let mut orig = RgbaImage::from_pixel(96, 96, Rgba([24, 24, 26, 255]));
        for y in 20..76 {
            for x in 20..76 {
                pack.put_pixel(x, y, Rgba([255, 197, 38, 255]));
                orig.put_pixel(x, y, Rgba([240, 240, 242, 255]));
            }
        }
        assert!(
            !is_source_consistent_with_pack(&orig, &pack, [24, 24, 26, 204], &shape),
            "achromatic original must be rejected against strongly chromatic gold pack even at IoU=1.0"
        );
    }

    #[test]
    fn c4_pale_sky_blue_and_cream_yellow_stay_chromatic_and_darken() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Cream-yellow Overcast-like scalloped shape [255, 255, 201]
        let mut cream_fg = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 12..52 {
                cream_fg.put_pixel(x, y, Rgba([255, 255, 201, 255]));
            }
        }
        let res_cream = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&cream_fg),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let cc = res_cream.output_light.get_pixel(48, 48);
        assert!(
            cc[0] > 120 && cc[1] > 110 && cc[0] > cc[2] + 30,
            "cream-yellow Overcast rim must stay warm chromatic (never black), got {:?}",
            cc
        );

        // Pale sky-blue WallpaperExport-like glyph [148, 211, 247]
        let mut sky_fg = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 12..52 {
                sky_fg.put_pixel(x, y, Rgba([148, 211, 247, 255]));
            }
        }
        let res_sky = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&sky_fg),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let sk = res_sky.output_light.get_pixel(48, 48);
        assert!(sk[2] >= 180, "pale sky blue must stay luminous chromatic, got {:?}", sk);
        assert!(res_sky.qa.contrast_median >= 1.45, "luminous sky blue contrast too low: {}", res_sky.qa.contrast_median);
    }

    #[test]
    fn c5_unwrapped_white_wordmark_below_chromatic_logo_inverts_dark() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        // Blue '3B' logo on top
        for y in 10..34 {
            for x in 14..50 {
                glyph.put_pixel(x, y, Rgba([8, 123, 245, 255]));
            }
        }
        // White 'meteo' wordmark below (NOT enclosed in blue bbox)
        for y in 42..52 {
            for x in 16..48 {
                glyph.put_pixel(x, y, Rgba([235, 235, 238, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let wordmark = res.output_light.get_pixel(48, 68);
        assert!(
            wordmark[0] < 130,
            "unwrapped white wordmark below logo must invert dark, got {:?}",
            wordmark
        );
    }

    #[test]
    fn procedural_preserves_pack_bbox_zoom_ratio_near_one() {
        let shape = test_shape();
        // Pack 96x96 with A=57 translucent plate and a large zoomed blue glyph (8..88 = ~83% box)
        let mut pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        for y in 8..88 {
            for x in 14..82 {
                pack.put_pixel(x, y, Rgba([20, 120, 240, 255]));
            }
        }
        // Cropped glyph representing the exact same aspect ratio
        let fg = RgbaImage::from_pixel(40, 48, Rgba([20, 120, 240, 255]));
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&fg),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert!(
            (0.85..=1.15).contains(&res.qa.bbox_scale_ratio),
            "glyph must preserve pack zoom without shrinking, got bbox_scale_ratio={}",
            res.qa.bbox_scale_ratio
        );
        assert!(!res.qa.chosen_candidate.is_empty());
    }

    #[test]
    fn procedural_brawl_stars_translucent_plate_is_not_full_image() {
        // Textured gold skull sitting on an A=57 translucent dark glass plate must NOT be full-image
        let mut pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        for y in 18..78 {
            for x in 18..78 {
                let r = 250u8;
                let g = (140 + ((x * 7 + y * 13) % 90)) as u8;
                let b = ((x * 5 + y * 11) % 60) as u8;
                pack.put_pixel(x, y, Rgba([r, g, b, 255]));
            }
        }
        assert!(
            !is_strict_full_image(&pack),
            "A=57 translucent plated icon must never be classified as full-image"
        );
    }

    #[test]
    fn c3_achromatic_seal_inverts_body_slate_and_eyes_light() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Pure achromatic white seal with 3 dark eyes/nose features
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 14..50 {
                glyph.put_pixel(x, y, Rgba([248, 248, 250, 255]));
            }
        }
        for &(ex, ey) in &[(24u32, 24u32), (38, 24), (31, 32)] {
            for y in ey..ey + 4 {
                for x in ex..ex + 4 {
                    glyph.put_pixel(x, y, Rgba([18, 18, 20, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let body = res.output_light.get_pixel(48, 60);
        let eye = res.output_light.get_pixel(36, 36);
        assert!(
            body[0] > 200 && body[1] > 200 && body[2] > 200,
            "achromatic white seal body must stay white mascot with dark AA outline, got {:?}",
            body
        );
        assert!(
            eye[0] < 90,
            "seal eye inside white mascot body must stay dark, got {:?}",
            eye
        );
        assert_eq!(res.qa.dominant_class, "mascot");
    }

    #[test]
    fn c3_kfc_shaded_white_face_pml_084_stays_white_mascot() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Shaded white face (l ~ 0.84 -> RGB 208) between red bands with dark facial features
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 14..50 {
                glyph.put_pixel(x, y, Rgba([208, 208, 210, 255]));
            }
        }
        for y in 14..48 {
            for x in 15..20 {
                glyph.put_pixel(x, y, Rgba([225, 25, 45, 255]));
            }
            for x in 44..49 {
                glyph.put_pixel(x, y, Rgba([225, 25, 45, 255]));
            }
        }
        for &(fx, fy) in &[(26u32, 24u32), (34, 24), (29, 34)] {
            for y in fy..fy + 4 {
                for x in fx..fx + 4 {
                    glyph.put_pixel(x, y, Rgba([18, 18, 20, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let cheek = res.output_light.get_pixel(48, 46);
        assert!(
            cheek[0] > 180 && cheek[1] > 180 && cheek[2] > 180,
            "KFC shaded white face must stay white mascot (never black face), got {:?}",
            cheek
        );
    }

    #[test]
    fn c3_reddit_low_global_chroma_004_with_two_orange_eyes_stays_white_mascot() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Big white Reddit head with 2 small orange eyes (total chroma ratio ~ 0.04 < 0.08)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 10..54 {
                glyph.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
        }
        // Two 5x5 orange eyes = 50px out of ~1760px (~2.8% global chroma!)
        for &(ex, ey) in &[(22u32, 28u32), (37, 28)] {
            for y in ey..ey + 5 {
                for x in ex..ex + 5 {
                    glyph.put_pixel(x, y, Rgba([255, 69, 0, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let cheek = res.output_light.get_pixel(48, 56);
        assert!(
            cheek[0] > 200 && cheek[1] > 200 && cheek[2] > 200,
            "Reddit white head with 2 small orange eyes must stay WHITE (never black), got {:?}",
            cheek
        );
        assert_eq!(res.qa.dominant_class, "mascot");
    }

    #[test]
    fn c4_bright_yellow_stays_golden_not_muddy_brown() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 12..52 {
                glyph.put_pixel(x, y, Rgba([255, 210, 30, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let center = res.output_light.get_pixel(48, 48);
        assert!(
            center[0] >= 175 && center[1] >= 120 && center[2] < 40,
            "bright yellow (Keep/Brawl Stars) must stay golden-amber, never muddy brown, got {:?}",
            center
        );
        assert!(
            res.qa.contrast_median >= 1.35,
            "sunny yellow should stay luminous and legible on white plate, got {}",
            res.qa.contrast_median
        );
    }

    #[test]
    fn ref_system_single_hue_brand_synthesizes_brand_plate_with_white_glyph() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Vivid teal brand wordmark-like glyph with cutout (Disney+ / Alexa / Canva style)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 16..48 {
            for x in 10..54 {
                if !(y >= 26 && y <= 38 && x >= 22 && x <= 42) {
                    glyph.put_pixel(x, y, Rgba([0, 148, 168, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert_ne!(res.qa.chosen_candidate, "brand_tinted_plate_white_glyph");
        let corner_plate = res.output_light.get_pixel(48, 8);
        assert!(
            corner_plate[0] > 230 && corner_plate[1] > 230 && corner_plate[2] > 230,
            "plate should stay luminous white, got {:?}",
            corner_plate
        );
        let center_glyph = res.output_light.get_pixel(28, 48);
        assert!(
            center_glyph[2] > center_glyph[0] + 20,
            "glyph on white plate should preserve chromatic identity, got {:?}",
            center_glyph
        );
    }

    #[test]
    fn ref_system_white_mascot_with_orange_eyes_gets_orange_brand_plate() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 10..54 {
                glyph.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
        }
        for &(ex, ey) in &[(22u32, 28u32), (37, 28)] {
            for y in ey..ey + 5 {
                for x in ex..ex + 5 {
                    glyph.put_pixel(x, y, Rgba([255, 69, 0, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert_ne!(res.qa.chosen_candidate, "brand_plate_mascot");
        let plate_px = res.output_light.get_pixel(48, 6);
        assert!(
            plate_px[0] > 230 && plate_px[1] > 230 && plate_px[2] > 230,
            "plate must stay luminous white (zero colored plates), got {:?}",
            plate_px
        );
        let cheek = res.output_light.get_pixel(48, 56);
        assert!(cheek[0] > 225 && cheek[1] > 225 && cheek[2] > 225, "face must stay white, got {:?}", cheek);
    }

    #[test]
    fn ref_system_gold_icon_with_dark_features_gets_luminous_gold_plate() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 10..54 {
            for x in 10..54 {
                glyph.put_pixel(x, y, Rgba([254, 195, 34, 255]));
            }
        }
        // Keep substantial vivid red text (>=10% of fg) inside gold plate (MyFRITZ!).
        for &(ex, ey) in &[(18u32, 22u32), (35, 22)] {
            for y in ey..ey + 11 {
                for x in ex..ex + 11 {
                    glyph.put_pixel(x, y, Rgba([225, 30, 45, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert_ne!(res.qa.chosen_candidate, "brand_tinted_plate_gold");
        let plate_px = res.output_light.get_pixel(48, 6);
        assert!(
            plate_px[0] > 230 && plate_px[1] > 230 && plate_px[2] > 230,
            "MyFRITZ!-like plate must stay luminous white (zero colored plates), got {:?}",
            plate_px
        );
    }

    #[test]
    fn ref_system_3d_shaded_single_hue_crystal_stays_on_white_plate() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Obsidian-like multi-faceted purple crystal with strong lightness shading (no cutout)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 8..56 {
            for x in 14..50 {
                let color = if x < 32 {
                    Rgba([70, 42, 130, 255]) // dark facet
                } else {
                    Rgba([165, 130, 245, 255]) // bright facet
                };
                glyph.put_pixel(x, y, color);
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert_eq!(res.qa.chosen_candidate, "plate_only_oklch");
    }

    #[test]
    fn ref_system_yellow_with_brown_eyes_stays_on_white_plate_full_mass() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Brawl Stars-like gold skull with brown-orange eyes (NOT vivid red >=10%)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 12..52 {
                glyph.put_pixel(x, y, Rgba([255, 202, 24, 255]));
            }
        }
        for &(ex, ey) in &[(22u32, 24u32), (36, 24)] {
            for y in ey..ey + 6 {
                for x in ex..ex + 6 {
                    glyph.put_pixel(x, y, Rgba([120, 72, 18, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert_eq!(res.qa.chosen_candidate, "plate_only_oklch");
        let mass = res.output_light.get_pixel(48, 60);
        assert!(mass[0] > 170 && mass[1] > 110, "yellow skull mass must stay golden on white plate, got {:?}", mass);
    }

    #[test]
    fn ref_system_mixed_red_and_black_stays_on_white_plate() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // N-Studio-like 50% red + 50% dark charcoal brackets (icon_chroma_ratio ~ 0.50 < 0.72)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 12..32 {
                glyph.put_pixel(x, y, Rgba([220, 25, 35, 255]));
            }
            for x in 32..52 {
                glyph.put_pixel(x, y, Rgba([28, 28, 32, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert_ne!(res.qa.chosen_candidate, "brand_tinted_plate_white_glyph");
        let plate_px = res.output_light.get_pixel(48, 6);
        assert!(plate_px[0] > 210 && plate_px[1] > 210 && plate_px[2] > 210, "plate must stay white, got {:?}", plate_px);
    }

    #[test]
    fn contatti_large_white_silhouette_in_grey_circle_stays_white() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Large grey circle with big centered white person silhouette (>25% of circle area)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 8..56 {
            for x in 8..56 {
                let dx = x as f32 - 32.0;
                let dy = y as f32 - 32.0;
                let d2 = dx * dx + dy * dy;
                if d2 <= 22.0 * 22.0 {
                    glyph.put_pixel(x, y, Rgba([105, 105, 112, 255]));
                }
                if d2 <= 13.0 * 13.0 {
                    glyph.put_pixel(x, y, Rgba([248, 248, 250, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let center = res.output_light.get_pixel(48, 48);
        assert!(center[0] > 200 && center[1] > 200 && center[2] > 200, "large white silhouette in grey circle must stay white, got {:?}", center);
    }

    #[test]
    fn c1_cropped_foreground_aspect_mismatch_is_rejected() {
        let shape = test_shape();
        // Pack shows tall Epic-like shield + STORE text below (aspect ~ 0.6)
        let mut pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        for y in 12..84 {
            for x in 28..68 {
                pack.put_pixel(x, y, Rgba([240, 240, 242, 255]));
            }
        }
        // Cropped foreground missing bottom STORE text (aspect ~ 1.25 -> ratio > 1.30, IoU < 0.68)
        let mut cropped_fg = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 0]));
        for y in 20..52 {
            for x in 28..68 {
                cropped_fg.put_pixel(x, y, Rgba([240, 240, 242, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&cropped_fg),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert!(res.qa.source_fallback_reason.contains("fg_mismatch_discarded"));
    }

    #[test]
    fn ref_system_quadrant_gradient_preserves_instagram_style_multicolor_plate() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Instagram-like gradient frame with white inner cutout: purple/violet TL -> warm orange/pink BR
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 8..56 {
            for x in 8..56 {
                if y >= 20 && y <= 44 && x >= 20 && x <= 44 {
                    continue; // inner cutout
                }
                let t = ((x - 8) as f32 + (y - 8) as f32) / 96.0;
                let r = (130.0 * (1.0 - t) + 250.0 * t).round() as u8;
                let g = (45.0 * (1.0 - t) + 115.0 * t).round() as u8;
                let b = (210.0 * (1.0 - t) + 35.0 * t).round() as u8;
                glyph.put_pixel(x, y, Rgba([r, g, b, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert_ne!(res.qa.chosen_candidate, "brand_tinted_plate_white_glyph");
        let plate_px = res.output_light.get_pixel(48, 5);
        assert!(
            plate_px[0] > 230 && plate_px[1] > 230 && plate_px[2] > 230,
            "plate should stay luminous white, got {:?}",
            plate_px
        );
    }

    #[test]
    fn hp_printer_with_wide_horizontal_tray_stays_dark_slate_not_mascot() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // White printer body with 2 wide horizontal dark tray/slot bars (aspect > 2.4)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 12..52 {
            for x in 10..54 {
                glyph.put_pixel(x, y, Rgba([248, 248, 250, 255]));
            }
        }
        // Wide horizontal dark paper slot and output tray
        for y in 20..24 {
            for x in 16..48 {
                glyph.put_pixel(x, y, Rgba([20, 20, 22, 255]));
            }
        }
        for y in 34..38 {
            for x in 16..48 {
                glyph.put_pixel(x, y, Rgba([20, 20, 22, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let body = res.output_light.get_pixel(48, 22);
        assert!(
            body[0] < 130,
            "HP-like printer with wide horizontal trays must invert to dark slate, got {:?}",
            body
        );
        assert_ne!(res.qa.dominant_class, "mascot");
    }

    #[test]
    fn fotocamera_dark_lens_with_specular_glints_stays_dark_lens() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Grey outer lens ring enclosing a large dark lens core with blue glint
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 6..58 {
            for x in 6..58 {
                let dx = x as f32 - 32.0;
                let dy = y as f32 - 32.0;
                let d2 = dx * dx + dy * dy;
                if d2 <= 24.0 * 24.0 {
                    glyph.put_pixel(x, y, Rgba([108, 108, 114, 255]));
                }
                if d2 <= 17.0 * 17.0 {
                    glyph.put_pixel(x, y, Rgba([34, 34, 38, 255]));
                }
                if (x >= 26 && x <= 34) && (y >= 24 && y <= 30) {
                    glyph.put_pixel(x, y, Rgba([95, 165, 240, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let lens = res.output_light.get_pixel(48, 60);
        assert!(
            lens[0] < 130,
            "Fotocamera dark lens core must stay dark, never emptied/lightened, got {:?}",
            lens
        );
    }

    #[test]
    fn epic_games_white_shield_with_text_letters_stays_dark_slate_not_mascot() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // White shield enclosing 6 small dark letters (like "EPIC GAMES" -> total_dark_children > 3)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for y in 10..54 {
            for x in 14..50 {
                glyph.put_pixel(x, y, Rgba([248, 248, 250, 255]));
            }
        }
        for &(lx, ly) in &[(18u32, 18u32), (26, 18), (34, 18), (42, 18), (22, 30), (34, 30)] {
            for y in ly..ly + 5 {
                for x in lx..lx + 4 {
                    glyph.put_pixel(x, y, Rgba([18, 18, 20, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        let shield = res.output_light.get_pixel(48, 62);
        assert!(
            shield[0] < 130,
            "Epic-like white shield with 6 letters must invert to dark slate, got {:?}",
            shield
        );
        assert_ne!(res.qa.dominant_class, "mascot");
    }

    #[test]
    fn canva_gradient_plate_uses_local_plate_luminance_for_l48_qa() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // Thin teal-to-purple script-like glyph with realistic spacing (fill < 0.50)
        let mut glyph = RgbaImage::from_pixel(64, 64, Rgba([0, 0, 0, 0]));
        for x in 8..56 {
            if (x / 6) % 2 == 1 {
                continue;
            }
            let t = (x - 8) as f32 / 48.0;
            let r = (10.0 * (1.0 - t) + 125.0 * t).round() as u8;
            let g = (175.0 * (1.0 - t) + 45.0 * t).round() as u8;
            let b = (195.0 * (1.0 - t) + 215.0 * t).round() as u8;
            for y in 20..44 {
                if y < 25 || y >= 39 || x % 6 < 2 {
                    glyph.put_pixel(x, y, Rgba([r, g, b, 255]));
                }
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert_ne!(res.qa.chosen_candidate, "brand_tinted_plate_white_glyph");
        assert_eq!(res.qa.status, "ready", "Canva-like gradient script should be ready, got reason={}", res.qa.review_reason);
    }

    #[test]
    fn c3_achromatic_mascot_with_detached_flippers_and_transparent_face_stays_white_outline() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        let mut glyph = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 0]));
        // Rounded organic white body (sol < 0.86)
        for y in 18..78 {
            for x in 24..72 {
                let dx = (x as f32 - 48.0) / 24.0;
                let dy = (y as f32 - 48.0) / 30.0;
                if dx * dx + dy * dy <= 1.0 {
                    glyph.put_pixel(x, y, Rgba([250, 250, 252, 255]));
                }
            }
        }
        // Two detached white flippers on bottom left and bottom right
        for y in 64..78 {
            for x in 10..23 {
                glyph.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
            for x in 73..86 {
                glyph.put_pixel(x, y, Rgba([250, 250, 252, 255]));
            }
        }
        // 3 transparent facial cutouts (2 eyes + nose)
        for &(cx, cy, rw, rh) in &[(40i32, 34i32, 3i32, 3i32), (56, 34, 3, 3), (48, 43, 4, 3)] {
            for y in (cy - rh)..=(cy + rh) {
                for x in (cx - rw)..=(cx + rw) {
                    glyph.put_pixel(x as u32, y as u32, Rgba([0, 0, 0, 0]));
                }
            }
        }
        // 2 dark eyebrows
        for y in 26..29 {
            for x in 38..42 {
                glyph.put_pixel(x, y, Rgba([80, 80, 84, 255]));
            }
            for x in 54..58 {
                glyph.put_pixel(x, y, Rgba([80, 80, 84, 255]));
            }
        }
        let res = process_icon_region_proto_with_glyph(
            &pack,
            None,
            Some(&glyph),
            [24, 24, 26, 204],
            [248, 248, 250, 242],
            &shape,
        );
        assert_eq!(res.qa.chosen_candidate, "mascot_outline_aa");
        assert_eq!(res.qa.dominant_class, "mascot");
        assert_eq!(res.qa.status, "ready", "outlined white mascot should pass l48 QA, got reason={}", res.qa.review_reason);
        let body = res.output_light.get_pixel(48, 60);
        let flipper_l = res.output_light.get_pixel(17, 71);
        let eye_l = res.output_light.get_pixel(40, 34);
        assert!(body[0] > 200 && body[1] > 200 && body[2] > 200, "body must stay white, got {:?}", body);
        assert!(flipper_l[0] > 180 && flipper_l[1] > 180 && flipper_l[2] > 180, "detached flipper must stay white, got {:?}", flipper_l);
        assert!(eye_l[0] < 90, "transparent eye cutout must render dark, got {:?}", eye_l);
    }

    #[test]
    fn bilateral_eye_cutouts_stay_brand_while_asymmetric_cutouts_stay_white_plate() {
        let shape = test_shape();
        let pack = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 57]));
        // 1) Monochromatic solid blue silhouette with 2 symmetric horizontal eye cutouts -> brand plate
        let mut mascot = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 0]));
        for y in 24..72 {
            for x in 18..78 {
                mascot.put_pixel(x, y, Rgba([88, 101, 242, 255]));
            }
        }
        for &(cx, cy) in &[(36u32, 48u32), (60, 48)] {
            for y in cy - 4..cy + 4 {
                for x in cx - 4..cx + 4 {
                    mascot.put_pixel(x, y, Rgba([0, 0, 0, 0]));
                }
            }
        }
        let res_m = process_icon_region_proto_with_glyph(
            &pack, None, Some(&mascot), [24, 24, 26, 204], [248, 248, 250, 242], &shape,
        );
        assert_ne!(res_m.qa.chosen_candidate, "brand_tinted_plate_white_glyph");
        let plate_m = res_m.output_light.get_pixel(48, 6);
        assert!(
            plate_m[0] > 230 && plate_m[1] > 230 && plate_m[2] > 230,
            "plate should stay luminous white, got {:?}",
            plate_m
        );

        // 2) Monochromatic solid blue container with 2 vertically offset asymmetric cutouts -> white plate
        let mut cont = RgbaImage::from_pixel(96, 96, Rgba([0, 0, 0, 0]));
        for y in 22..74 {
            for x in 20..76 {
                cont.put_pixel(x, y, Rgba([15, 43, 70, 255]));
            }
        }
        for y in 29..39 {
            for x in 42..56 {
                cont.put_pixel(x, y, Rgba([0, 0, 0, 0]));
            }
        }
        for y in 52..60 {
            for x in 32..40 {
                cont.put_pixel(x, y, Rgba([0, 0, 0, 0]));
            }
        }
        let res_c = process_icon_region_proto_with_glyph(
            &pack, None, Some(&cont), [24, 24, 26, 204], [248, 248, 250, 242], &shape,
        );
        assert_eq!(res_c.qa.chosen_candidate, "plate_only_oklch");
    }
