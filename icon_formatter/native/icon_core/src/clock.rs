//! Dynamic clock icon of an icon pack.
//!
//! The pack gets one drawable `ic_clock.xml` (a layer-list: face, then the
//! hour, minute and second hands as RotateDrawables) and, for every clock app,
//! two appfilter entries: a plain `<item>` showing `ic_clock_static` (10:10,
//! for launchers that ignore dynamic clocks) and a `<dynamic-clock>` that
//! names the layers of `ic_clock.xml`. Layout and angles follow the Lawnchair
//! icon-pack docs and the Kvaesitso clock-icon section (see docs/CLOCK.md).
//! Every density is rendered directly at its own size, no nodpi.

use crate::error::Result;
use crate::iconpack::DENSITIES;
use crate::imageops::write_png;
use crate::pack::open_pack;
use image::{Rgba, RgbaImage};
use std::fs;
use std::path::Path;

/// Layer-list drawable (`res/drawable/ic_clock.xml`) named by `<dynamic-clock drawable=..>`.
pub const CLOCK_DRAWABLE: &str = "ic_clock";
/// Fixed 10:10 icon for launchers without dynamic clocks.
pub const CLOCK_STATIC: &str = "ic_clock_static";
/// Reference time of the static icon and of the `<dynamic-clock>` defaults.
pub const REF_HOUR: u32 = 10;
pub const REF_MINUTE: u32 = 10;
pub const REF_SECOND: u32 = 30;

/// Plate and glyph colours. The glyph colour paints the hands and the ring.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ClockColors {
    pub plate: [u8; 3],
    pub glyph: [u8; 3],
}

/// Placeholder until the pack's current plate and glyph colours are wired in.
pub const DEFAULT_COLORS: ClockColors = ClockColors {
    plate: [0x1B, 0x1B, 0x1B],
    glyph: [0xFF, 0xFF, 0xFF],
};

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Hand {
    Hour,
    Minute,
    Second,
}

impl Hand {
    /// Length, tail behind the pivot and half width, as fractions of the side.
    fn geometry(self) -> (f32, f32, f32) {
        match self {
            Hand::Hour => (0.26, 0.05, 0.035),
            Hand::Minute => (0.38, 0.06, 0.025),
            Hand::Second => (0.40, 0.10, 0.012),
        }
    }
    fn name(self) -> &'static str {
        match self {
            Hand::Hour => "hour",
            Hand::Minute => "minute",
            Hand::Second => "second",
        }
    }
}

/// Supersampling grid per side: 4x4 samples per pixel, averaged to coverage.
const SS: u32 = 4;
const RING_RADIUS: f32 = 0.36;
const RING_HALF: f32 = 0.018;
const PLATE_HALF: f32 = 0.5;
const PLATE_CORNER: f32 = 0.22;

/// Is `(u, v)` (pivot at the origin, units of the side) inside the bar that
/// starts `t0` and ends `t1` along the direction of `deg` (0 = 12 o'clock,
/// clockwise) with half width `hw`?
fn in_bar(u: f32, v: f32, deg: f32, t0: f32, t1: f32, hw: f32) -> bool {
    let (s, c) = deg.to_radians().sin_cos();
    let along = u * s - v * c;
    let across = u * c + v * s;
    along >= t0 && along <= t1 && across.abs() <= hw
}

fn in_plate(u: f32, v: f32) -> bool {
    let inner = PLATE_HALF - PLATE_CORNER;
    let qx = (u.abs() - inner).max(0.0);
    let qy = (v.abs() - inner).max(0.0);
    u.abs() <= PLATE_HALF
        && v.abs() <= PLATE_HALF
        && qx * qx + qy * qy <= PLATE_CORNER * PLATE_CORNER
}

fn in_face_glyph(u: f32, v: f32) -> bool {
    let r = (u * u + v * v).sqrt();
    if (r - RING_RADIUS).abs() <= RING_HALF {
        return true;
    }
    (0..12).any(|k| {
        let deg = k as f32 * 30.0;
        let (t0, hw) = if k % 3 == 0 {
            (0.27, 0.022)
        } else {
            (0.31, 0.012)
        };
        in_bar(u, v, deg, t0, RING_RADIUS - RING_HALF, hw)
    })
}

/// Per-pixel coverage of `shape` (1 inside, 0 outside), averaged over SS x SS samples.
fn coverage(size: u32, shape: impl Fn(f32, f32) -> bool) -> Vec<f32> {
    let n = size as f32;
    let mut out = vec![0.0; (size * size) as usize];
    for y in 0..size {
        for x in 0..size {
            let mut hits = 0u32;
            for j in 0..SS {
                for i in 0..SS {
                    let px = x as f32 + (i as f32 + 0.5) / SS as f32;
                    let py = y as f32 + (j as f32 + 0.5) / SS as f32;
                    if shape(px / n - 0.5, py / n - 0.5) {
                        hits += 1;
                    }
                }
            }
            out[(y * size + x) as usize] = hits as f32 / (SS * SS) as f32;
        }
    }
    out
}

/// Plate with the face (ring and ticks) on it. The glyph colour covers the
/// ticks and the ring; the plate colour fills the rest of the plate.
pub fn render_face(size: u32, c: ClockColors) -> RgbaImage {
    let plate = coverage(size, in_plate);
    let glyph = coverage(size, |u, v| in_plate(u, v) && in_face_glyph(u, v));
    let mut img = RgbaImage::new(size, size);
    for (i, px) in img.pixels_mut().enumerate() {
        let (p, g) = (plate[i], glyph[i]);
        if p <= 0.0 {
            continue;
        }
        let mix = (g / p).min(1.0);
        let ch = |pl: u8, gl: u8| (pl as f32 * (1.0 - mix) + gl as f32 * mix).round() as u8;
        *px = Rgba([
            ch(c.plate[0], c.glyph[0]),
            ch(c.plate[1], c.glyph[1]),
            ch(c.plate[2], c.glyph[2]),
            (p * 255.0).round() as u8,
        ]);
    }
    img
}

/// One hand on a transparent full-size canvas, pointing at `deg`
/// (0 = 12 o'clock) around the centre pivot.
pub fn render_hand(size: u32, c: ClockColors, hand: Hand, deg: f32) -> RgbaImage {
    let (len, tail, hw) = hand.geometry();
    let cov = coverage(size, |u, v| in_bar(u, v, deg, -tail, len, hw));
    let mut img = RgbaImage::new(size, size);
    for (i, px) in img.pixels_mut().enumerate() {
        *px = Rgba([
            c.glyph[0],
            c.glyph[1],
            c.glyph[2],
            (cov[i] * 255.0).round() as u8,
        ]);
    }
    img
}

/// Source-over composite of `top` onto `dst`, both the same size.
fn over(dst: &mut RgbaImage, top: &RgbaImage) {
    for (d, t) in dst.pixels_mut().zip(top.pixels()) {
        let ta = t[3] as f32 / 255.0;
        let da = d[3] as f32 / 255.0;
        let oa = ta + da * (1.0 - ta);
        if oa <= 0.0 {
            continue;
        }
        for k in 0..3 {
            let v = (t[k] as f32 * ta + d[k] as f32 * da * (1.0 - ta)) / oa;
            d[k] = v.round() as u8;
        }
        d[3] = (oa * 255.0).round() as u8;
    }
}

/// Static icon at `hour:minute`: face, then hour and minute hands at their angles.
pub fn render_static(size: u32, c: ClockColors, hour: u32, minute: u32) -> RgbaImage {
    let mut img = render_face(size, c);
    let h_deg = (hour % 12) as f32 * 30.0 + minute as f32 * 0.5;
    let m_deg = minute as f32 * 6.0;
    over(&mut img, &render_hand(size, c, Hand::Hour, h_deg));
    over(&mut img, &render_hand(size, c, Hand::Minute, m_deg));
    img
}

/// Layer-list drawable: face (layer 0), hour (1), minute (2), second (3).
/// Each hand is a RotateDrawable from the Lawnchair/Kvaesitso offsets, so the
/// launcher turns it by its level; the offsets give the 10:10:30 default.
pub fn layer_list_xml() -> String {
    let hand = |h: Hand, from: &str, to: &str| {
        format!(
            "    <item>\n        <rotate android:drawable=\"@drawable/ic_clock_{}\" android:fromDegrees=\"{from}\" android:toDegrees=\"{to}\" android:pivotX=\"50.0%\" android:pivotY=\"50.0%\" />\n    </item>\n",
            h.name()
        )
    };
    let mut s = String::from("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<layer-list xmlns:android=\"http://schemas.android.com/apk/res/android\">\n");
    s.push_str("    <item android:drawable=\"@drawable/ic_clock_face\" />\n");
    s.push_str(&hand(Hand::Hour, "300.0", "5300.0"));
    s.push_str(&hand(Hand::Minute, "60.0", "60060.0"));
    s.push_str(&hand(Hand::Second, "180.0", "6180.0"));
    s.push_str("</layer-list>\n");
    s
}

/// The two appfilter lines of one clock app. `comp` is the XML-escaped
/// `pkg/activity` (without `ComponentInfo{}`).
pub fn appfilter_lines(comp: &str) -> String {
    format!(
        "    <item component=\"ComponentInfo{{{comp}}}\" drawable=\"{CLOCK_STATIC}\" />\n    <dynamic-clock drawable=\"{CLOCK_DRAWABLE}\" hourLayerIndex=\"1\" minuteLayerIndex=\"2\" secondLayerIndex=\"3\" defaultHour=\"{REF_HOUR}\" defaultMinute=\"{REF_MINUTE}\" defaultSecond=\"{REF_SECOND}\" />\n"
    )
}

/// Writes every clock PNG into all five densities and the layer-list XML.
pub fn write_assets(out_dir: &Path, c: ClockColors) -> Result<()> {
    fs::create_dir_all(out_dir.join("res/drawable"))?;
    fs::write(
        out_dir
            .join("res/drawable")
            .join(format!("{CLOCK_DRAWABLE}.xml")),
        layer_list_xml(),
    )?;
    for (q, px) in DENSITIES {
        let dir = out_dir.join(format!("res/drawable-{q}"));
        fs::create_dir_all(&dir)?;
        write_png(&render_face(px, c), &dir.join("ic_clock_face.png"))?;
        write_png(
            &render_hand(px, c, Hand::Hour, 0.0),
            &dir.join("ic_clock_hour.png"),
        )?;
        write_png(
            &render_hand(px, c, Hand::Minute, 0.0),
            &dir.join("ic_clock_minute.png"),
        )?;
        write_png(
            &render_hand(px, c, Hand::Second, 0.0),
            &dir.join("ic_clock_second.png"),
        )?;
        write_png(
            &render_static(px, c, REF_HOUR, REF_MINUTE),
            &dir.join(format!("{CLOCK_STATIC}.png")),
        )?;
    }
    Ok(())
}

/// What a pack says about clocks: `<dynamic-clock>` elements and `<item>`
/// entries whose component names a clock app.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct ClockReport {
    pub dynamic: u32,
    pub clock_items: u32,
    /// `pkg/activity` of each clock `<item>`, as the launcher names them.
    pub components: Vec<String>,
}

/// Counts clock entries in a text appfilter.xml.
pub fn parse_clock_report(xml: &str) -> ClockReport {
    let mut r = quick_xml::Reader::from_str(xml);
    let mut rep = ClockReport::default();
    loop {
        match r.read_event() {
            Ok(quick_xml::events::Event::Empty(e)) | Ok(quick_xml::events::Event::Start(e)) => {
                let name = e.name().as_ref().to_vec();
                if name == b"dynamic-clock" {
                    rep.dynamic += 1;
                } else if name == b"item" {
                    let comp = e
                        .attributes()
                        .flatten()
                        .find(|a| a.key.as_ref() == b"component")
                        .and_then(|a| a.unescape_value().ok().map(|v| v.to_string()));
                    if let Some(c) = comp.filter(|c| c.to_ascii_lowercase().contains("clock")) {
                        rep.clock_items += 1;
                        rep.components.push(component_key(&c));
                    }
                }
            }
            Ok(quick_xml::events::Event::Eof) | Err(_) => break,
            _ => {}
        }
    }
    rep
}

/// `pkg/activity` of a `ComponentInfo{pkg/activity}` string.
fn component_key(c: &str) -> String {
    let (pkg, act) = crate::calendar::split_component(c);
    format!("{pkg}/{act}")
}

/// Clock report of an icon pack (APK, ZIP or folder). Reads the text
/// appfilter.xml, or the binary one inside an APK (decoded with `axml`).
pub fn find_clock_report(input: &Path, work_dir: &Path) -> Result<ClockReport> {
    let scan = open_pack(input, work_dir)?;
    if let Some(p) = &scan.appfilter {
        return Ok(parse_clock_report(
            fs::read_to_string(p)?.trim_start_matches('\u{feff}'),
        ));
    }
    for o in &scan.others {
        if o.rel.to_ascii_lowercase().ends_with("appfilter.xml") {
            if let Some((dynamic, items)) = crate::axml::clock_report(&fs::read(&o.abs)?) {
                return Ok(ClockReport {
                    dynamic,
                    clock_items: items.len() as u32,
                    components: items.iter().map(|e| component_key(&e.component)).collect(),
                });
            }
        }
    }
    Ok(ClockReport::default())
}

#[cfg(test)]
mod tests {
    use super::*;

    const C: ClockColors = DEFAULT_COLORS;

    fn at(img: &RgbaImage, x: f32, y: f32) -> [u8; 4] {
        let s = img.width() as f32;
        img.get_pixel(
            ((x * s) as u32).min(img.width() - 1),
            ((y * s) as u32).min(img.height() - 1),
        )
        .0
    }

    fn is_glyph(p: [u8; 4]) -> bool {
        p[3] == 255 && p[0] > 240 && p[1] > 240 && p[2] > 240
    }

    #[test]
    fn static_3_oclock_hour_hand_points_right() {
        // 3:00: hour hand at 90 degrees (right), minute hand at 0 (up)
        let img = render_static(192, C, 3, 0);
        assert!(
            is_glyph(at(&img, 0.5 + 0.18, 0.5)),
            "hour hand missing to the right"
        );
        assert!(
            !is_glyph(at(&img, 0.5 - 0.18, 0.5)),
            "hour hand drawn on the left"
        );
        assert!(
            is_glyph(at(&img, 0.5, 0.5 - 0.30)),
            "minute hand missing up"
        );
    }

    #[test]
    fn static_6_oclock_hour_hand_points_down() {
        let img = render_static(192, C, 6, 0);
        assert!(
            is_glyph(at(&img, 0.5, 0.5 + 0.18)),
            "hour hand missing down"
        );
        assert!(
            !is_glyph(at(&img, 0.5 - 0.18, 0.5)),
            "hour hand drawn on the left"
        );
        assert!(
            is_glyph(at(&img, 0.5, 0.5 - 0.30)),
            "minute hand missing up"
        );
    }

    #[test]
    fn reference_time_points_at_10_10() {
        // 10:10 -> hour at 305 degrees (upper left), minute at 60 degrees (upper right, toward 2)
        let img = render_static(192, C, REF_HOUR, REF_MINUTE);
        assert!(
            is_glyph(at(
                &img,
                0.5 + 0.30 * (60f32.to_radians().sin()),
                0.5 - 0.30 * (60f32.to_radians().cos())
            )),
            "minute hand not at 60 degrees"
        );
        assert!(
            is_glyph(at(
                &img,
                0.5 - 0.18 * (55f32.to_radians().sin()),
                0.5 - 0.18 * (55f32.to_radians().cos())
            )),
            "hour hand not at 305 degrees"
        );
    }

    #[test]
    fn plate_and_face_are_drawn() {
        let img = render_face(96, C);
        assert_eq!(
            img.get_pixel(0, 0).0[3],
            0,
            "corner should be outside the plate"
        );
        assert_eq!(
            img.get_pixel(48, 48).0[3],
            255,
            "centre should be on the plate"
        );
        // the ring at 12 o'clock is glyph coloured
        assert!(is_glyph(at(&img, 0.5, 0.5 - RING_RADIUS)));
    }

    #[test]
    fn every_density_has_all_layers_at_its_size() {
        let dir = std::env::temp_dir().join(format!("ifclock_{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        write_assets(&dir, C).unwrap();
        for (q, px) in DENSITIES {
            for n in [
                "ic_clock_face",
                "ic_clock_hour",
                "ic_clock_minute",
                "ic_clock_second",
                CLOCK_STATIC,
            ] {
                let p = dir.join(format!("res/drawable-{q}/{n}.png"));
                let img = image::open(&p)
                    .unwrap_or_else(|e| panic!("{}: {e}", p.display()))
                    .to_rgba8();
                assert_eq!((img.width(), img.height()), (px, px), "{n} in {q}");
            }
        }
        let xml = fs::read_to_string(dir.join("res/drawable/ic_clock.xml")).unwrap();
        assert!(xml.contains("<layer-list") && xml.matches("<rotate ").count() == 3);
        assert!(
            xml.contains("fromDegrees=\"300.0\"")
                && xml.contains("toDegrees=\"60060.0\"")
                && xml.contains("toDegrees=\"6180.0\"")
        );
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn appfilter_has_dynamic_clock_and_static_item() {
        let lines = appfilter_lines("com.google.android.deskclock/com.android.deskclock.DeskClock");
        assert!(lines.contains("<item component=\"ComponentInfo{com.google.android.deskclock/com.android.deskclock.DeskClock}\" drawable=\"ic_clock_static\""));
        assert!(lines.contains("<dynamic-clock drawable=\"ic_clock\" hourLayerIndex=\"1\" minuteLayerIndex=\"2\" secondLayerIndex=\"3\" defaultHour=\"10\" defaultMinute=\"10\" defaultSecond=\"30\""));
    }

    #[test]
    fn clock_report_counts_dynamic_and_clock_items() {
        let xml = r#"<resources>
<item component="ComponentInfo{com.google.android.deskclock/com.android.deskclock.DeskClock}" drawable="ic_clock_static"/>
<dynamic-clock drawable="ic_clock" hourLayerIndex="1" minuteLayerIndex="2" secondLayerIndex="3"/>
<item component="ComponentInfo{com.android.chrome/com.google.android.apps.chrome.Main}" drawable="chrome"/>
</resources>"#;
        assert_eq!(
            parse_clock_report(xml),
            ClockReport {
                dynamic: 1,
                clock_items: 1,
                components: vec![
                    "com.google.android.deskclock/com.android.deskclock.DeskClock".into()
                ]
            }
        );
    }
}
