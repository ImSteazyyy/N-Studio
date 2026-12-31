//! Android icon pack export (resources layout used by launcher icon packs).
//!
//! Produces:
//!   res/drawable-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/<drawable>.png  (48..192 px)
//!   res/xml/appfilter.xml, assets/appfilter.xml
//!   res/xml/drawable.xml,  assets/drawable.xml
//!   icons/<Label> (<package>).png      (plain PNGs, human readable)
//!   mapping.json                         (label/package/activity/drawable)
//! The layout matches what common icon-pack templates and
//! launchers that read appfilter.xml expect. Building the final APK requires
//! an Android build of that template; this module does not sign APKs.

use crate::error::Result;
use crate::pack::zip_dir;
use serde::{Deserialize, Serialize};
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct IconPackEntry {
    pub label: String,
    pub package: String,
    /// Fully qualified launcher activity, may be empty.
    pub activity: String,
    pub png: PathBuf,
    /// 1..31: one day of a dynamic calendar icon (`<calendar>`), 0 otherwise.
    #[serde(default)]
    pub calendar_day: u32,
    /// A clock app: gets the dynamic clock (see `clock`); `png` is not used.
    #[serde(default)]
    pub clock: bool,
    /// Dark-plate version of `png`, written to the `drawable-night-*` folders.
    /// Empty: no night version, the day PNG serves in the night too.
    #[serde(default)]
    pub night_png: PathBuf,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct IconPackReport {
    pub out_dir: String,
    pub zip: Option<String>,
    pub icons: u32,
    pub notes: Vec<String>,
}

/// Valid Android resource name from a package name.
pub fn sanitize_drawable(s: &str) -> String {
    let mut o: String = s
        .to_lowercase()
        .chars()
        .map(|c| if c.is_ascii_lowercase() || c.is_ascii_digit() { c } else { '_' })
        .collect();
    while o.contains("__") {
        o = o.replace("__", "_");
    }
    let o = o.trim_matches('_').to_string();
    if o.is_empty() || !o.chars().next().unwrap().is_ascii_lowercase() {
        format!("ic_{o}")
    } else {
        o
    }
}

fn xml_escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('"', "&quot;").replace('<', "&lt;").replace('>', "&gt;")
}

fn file_safe(s: &str) -> String {
    s.chars()
        .map(|c| if "<>:\"/\\|?*".contains(c) || c.is_control() { '_' } else { c })
        .collect::<String>()
        .trim()
        .to_string()
}

/// Standard launcher densities (qualifier, side in px of a 48 dp icon).
pub const DENSITIES: [(&str, u32); 5] = [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)];

/// Writes `name` into every density folder, scaled from the processed icon
/// (premultiplied Lanczos3). Launchers pick the folder matching their density,
/// so an icon never shows at 512 px on a settings screen that does not scale.
pub fn write_densities(src: &Path, out_dir: &Path, name: &str) -> Result<()> {
    write_densities_in(src, out_dir, name, "")
}

/// The dark-plate version of an icon: `res/drawable-night-<density>/<name>.png`.
/// Android picks these in night mode (the base APK has night slots for them).
pub fn write_densities_night(src: &Path, out_dir: &Path, name: &str) -> Result<()> {
    write_densities_in(src, out_dir, name, "night-")
}

fn write_densities_in(src: &Path, out_dir: &Path, name: &str, qualifier: &str) -> Result<()> {
    let img = crate::imageops::decode_file(src)?;
    for (q, px) in DENSITIES {
        let dir = out_dir.join(format!("res/drawable-{qualifier}{q}"));
        let scaled = crate::imageops::resize(&img, px, px);
        crate::imageops::write_png(&scaled, &dir.join(format!("{name}.png")))?;
    }
    Ok(())
}

/// Launcher fallback for apps the pack does not map: `<iconback>`,
/// `<iconmask>`, `<iconupon>` and `<scale>` in appfilter.xml. The names are
/// drawables that must exist in the density folders of res/.
#[derive(Clone, Debug, Default)]
pub struct FallbackPlate {
    pub backs: Vec<String>,
    pub mask: Option<String>,
    pub upon: Option<String>,
    pub scale: Option<f32>,
}

pub fn build(entries: &[IconPackEntry], out_dir: &Path, pack_name: &str, zip_path: Option<&Path>) -> Result<IconPackReport> {
    build_with_fallback(entries, out_dir, pack_name, zip_path, None)
}

pub fn build_with_fallback(
    entries: &[IconPackEntry],
    out_dir: &Path,
    pack_name: &str,
    zip_path: Option<&Path>,
    fallback: Option<&FallbackPlate>,
) -> Result<IconPackReport> {
    let mut notes = Vec::new();
    for (q, _) in DENSITIES {
        fs::create_dir_all(out_dir.join(format!("res/drawable-{q}")))?;
    }
    fs::create_dir_all(out_dir.join("res/xml"))?;
    fs::create_dir_all(out_dir.join("assets"))?;
    fs::create_dir_all(out_dir.join("icons"))?;
    let mut used = HashSet::new();
    let mut appfilter = String::from("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<resources>\n");
    appfilter.push_str(&format!("    <!-- {} -->\n", xml_escape(pack_name)));
    let mut drawable = String::from(
        "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<resources>\n    <version>1</version>\n    <category title=\"All\" />\n",
    );
    let mut mapping = Vec::new();
    let mut count = 0;
    // dynamic calendar icons: drawables prefix1..prefix31 and one
    // <calendar component prefix/> per app; the launcher picks today's day
    let mut calendars: std::collections::BTreeMap<(String, String), String> = Default::default();
    for e in entries.iter().filter(|e| e.calendar_day >= 1 && e.calendar_day <= 31 && !e.package.is_empty()) {
        if !e.png.exists() {
            continue;
        }
        let prefix = calendars
            .entry((e.package.clone(), e.activity.clone()))
            .or_insert_with(|| format!("calendar_{}_", sanitize_drawable(&e.package)))
            .clone();
        let name = format!("{prefix}{}", e.calendar_day);
        if used.insert(name.clone()) {
            write_densities(&e.png, out_dir, &name)?;
            if e.night_png.exists() {
                write_densities_night(&e.night_png, out_dir, &name)?;
            }
            count += 1;
        }
    }
    // A calendar app gets both: <calendar> (the launcher picks today's day)
    // and a plain <item> with today's day, the way real packs do: a launcher
    // without dynamic calendars shows the <item> instead of the app's own
    // icon. The installed app's own component (from its plain entry) gets
    // the <calendar> too, in case the source pack named another activity.
    let cal_prefix: std::collections::HashMap<String, String> =
        calendars.iter().map(|((pkg, _), prefix)| (pkg.clone(), prefix.clone())).collect();
    let mut cal_components: std::collections::BTreeMap<(String, String), String> = calendars.clone();
    for e in entries.iter().filter(|e| e.calendar_day == 0 && !e.clock && !e.activity.is_empty()) {
        if let Some(prefix) = cal_prefix.get(&e.package) {
            cal_components.entry((e.package.clone(), e.activity.clone())).or_insert_with(|| prefix.clone());
        }
    }
    for ((pkg, act), prefix) in &cal_components {
        let comp = if act.is_empty() { xml_escape(pkg) } else { format!("{}/{}", xml_escape(pkg), xml_escape(act)) };
        appfilter.push_str(&format!("    <calendar component=\"ComponentInfo{{{comp}}}\" prefix=\"{prefix}\" />
"));
        mapping.push(serde_json::json!({ "package": pkg, "activity": act, "calendar": prefix }));
    }
    for e in entries.iter().filter(|e| e.calendar_day == 0 && !e.clock) {
        if !e.png.exists() {
            notes.push(format!("{}: processed icon missing, skipped", e.package));
            continue;
        }
        // drawable named after the package, or after the app/file name when
        // the package is unknown (folder/ZIP sources without appfilter.xml)
        let key = if e.package.is_empty() { e.label.as_str() } else { e.package.as_str() };
        let mut name = sanitize_drawable(key);
        let base = name.clone();
        let mut k = 2;
        while !used.insert(name.clone()) {
            name = format!("{base}_{k}");
            k += 1;
        }
        write_densities(&e.png, out_dir, &name)?;
        if e.night_png.exists() {
            write_densities_night(&e.night_png, out_dir, &name)?;
        }
        // icons/ keeps the full-resolution processed icon
        let human = if e.package.is_empty() { format!("icons/{}.png", file_safe(&e.label)) } else { format!("icons/{} ({}).png", file_safe(&e.label), file_safe(&e.package)) };
        fs::copy(&e.png, out_dir.join(human))?;
        if e.package.is_empty() {
            notes.push(format!("{}: package sconosciuto, PNG incluso senza voce in appfilter.xml", e.label));
        } else if e.activity.is_empty() {
            appfilter.push_str(&format!(
                "    <item component=\"ComponentInfo{{{}}}\" drawable=\"{}\" />\n",
                xml_escape(&e.package),
                name
            ));
            notes.push(format!("{}: no launcher activity known, package-only mapping", e.package));
        } else {
            appfilter.push_str(&format!(
                "    <item component=\"ComponentInfo{{{}/{}}}\" drawable=\"{}\" />\n",
                xml_escape(&e.package),
                xml_escape(&e.activity),
                name
            ));
        }
        drawable.push_str(&format!("    <item drawable=\"{name}\" />\n"));
        mapping.push(serde_json::json!({
            "label": e.label, "package": e.package, "activity": e.activity, "drawable": name
        }));
        count += 1;
    }
    // the day icons of the first calendar app form one picker group; the other
    // calendar apps keep their own days only through their <calendar> entry
    if let Some(prefix) = calendars.values().next() {
        let days: Vec<String> = (1..=31).map(|d| format!("{prefix}{d}")).filter(|n| used.contains(n)).collect();
        if !days.is_empty() {
            drawable.push_str("    <category title=\"Calendar\" />\n");
            for n in days {
                drawable.push_str(&format!("    <item drawable=\"{n}\" />\n"));
            }
        }
    }
    // clock apps: a static 10:10 <item> plus a <dynamic-clock> per app; the
    // layer-list and the PNG layers are written once for the whole pack
    let mut clock_apps: std::collections::BTreeSet<(String, String)> = Default::default();
    for e in entries.iter().filter(|e| e.clock && !e.package.is_empty() && !e.activity.is_empty()) {
        clock_apps.insert((e.package.clone(), e.activity.clone()));
    }
    if !clock_apps.is_empty() {
        crate::clock::write_assets(out_dir, crate::clock::DEFAULT_COLORS)?;
        drawable.push_str("    <category title=\"Clock\" />\n");
        drawable.push_str(&format!("    <item drawable=\"{}\" />\n", crate::clock::CLOCK_STATIC));
        for (pkg, act) in &clock_apps {
            appfilter.push_str(&crate::clock::appfilter_lines(&format!("{}/{}", xml_escape(pkg), xml_escape(act))));
            mapping.push(serde_json::json!({ "package": pkg, "activity": act, "clock": crate::clock::CLOCK_DRAWABLE }));
        }
    }
    if let Some(fb) = fallback {
        if !fb.backs.is_empty() {
            let imgs: String = fb
                .backs
                .iter()
                .enumerate()
                .map(|(i, n)| format!(" img{}=\"{}\"", i + 1, sanitize_drawable(n)))
                .collect();
            appfilter.push_str(&format!("    <iconback{imgs} />\n"));
        }
        if let Some(m) = &fb.mask {
            appfilter.push_str(&format!("    <iconmask img1=\"{}\" />\n", sanitize_drawable(m)));
        }
        if let Some(u) = &fb.upon {
            appfilter.push_str(&format!("    <iconupon img1=\"{}\" />\n", sanitize_drawable(u)));
        }
        if let Some(s) = fb.scale {
            appfilter.push_str(&format!("    <scale factor=\"{s}\" />\n"));
        }
    }
    appfilter.push_str("</resources>\n");
    drawable.push_str("</resources>\n");
    fs::write(out_dir.join("res/xml/appfilter.xml"), &appfilter)?;
    fs::write(out_dir.join("assets/appfilter.xml"), &appfilter)?;
    fs::write(out_dir.join("res/xml/drawable.xml"), &drawable)?;
    fs::write(out_dir.join("assets/drawable.xml"), &drawable)?;
    // Multi-launcher compatibility: theme_resources.xml & icon_pack.xml
    let mut theme_res = String::from("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<Theme version=\"1\">\n");
    let mut icon_pack_xml = String::from("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<resources>\n");
    for m in &mapping {
        let pkg = m["package"].as_str().unwrap_or("");
        let act = m["activity"].as_str().unwrap_or("");
        let drw = m["drawable"].as_str().unwrap_or("");
        if pkg.is_empty() || drw.is_empty() {
            continue;
        }
        let cmp = if act.is_empty() {
            format!("{pkg}/{pkg}")
        } else {
            format!("{pkg}/{act}")
        };
        theme_res.push_str(&format!(
            "    <AppIcon name=\"{}\" image=\"{}\" />\n",
            xml_escape(&cmp),
            xml_escape(drw)
        ));
        icon_pack_xml.push_str(&format!("    <item>{}</item>\n", xml_escape(drw)));
    }
    theme_res.push_str("</Theme>\n");
    icon_pack_xml.push_str("</resources>\n");
    fs::write(out_dir.join("res/xml/theme_resources.xml"), &theme_res)?;
    fs::write(out_dir.join("assets/theme_resources.xml"), &theme_res)?;
    fs::write(out_dir.join("res/xml/icon_pack.xml"), &icon_pack_xml)?;
    fs::write(out_dir.join("assets/icon_pack.xml"), &icon_pack_xml)?;
    fs::write(
        out_dir.join("mapping.json"),
        serde_json::to_string_pretty(&mapping).unwrap_or_default(),
    )?;
    fs::write(
        out_dir.join("README.txt"),
        format!(
            "{pack_name}\n\nGenerated by N-Studio.\n\n\
             res/ and assets/ follow the standard Android icon pack layout (appfilter.xml + drawable-mdpi..xxxhdpi).\n\
             Copy them into an icon pack template project and build the APK,\n\
             then apply the pack from a launcher that supports icon packs.\n\
             icons/ contains the same icons as plain PNG files named after the apps.\n\
             Compatibility depends on the launcher; system launchers without icon pack support cannot use it.\n"
        ),
    )?;
    let zip = if let Some(z) = zip_path {
        zip_dir(out_dir, z)?;
        Some(z.to_string_lossy().to_string())
    } else {
        None
    };
    Ok(IconPackReport { out_dir: out_dir.to_string_lossy().to_string(), zip, icons: count, notes })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sanitize() {
        assert_eq!(sanitize_drawable("com.Example"), "com_example");
        assert_eq!(sanitize_drawable("9gag.app"), "ic_9gag_app");
    }

    #[test]
    fn build_pack() {
        let t = tempfile::tempdir().unwrap();
        let png = t.path().join("x.png");
        image::RgbaImage::new(4, 4).save(&png).unwrap();
        let entries = vec![
            IconPackEntry { label: "A".into(), package: "com.a".into(), activity: "com.a.Main".into(), png: png.clone(), calendar_day: 0, clock: false, night_png: PathBuf::new() },
            IconPackEntry { label: "A2".into(), package: "com.a".into(), activity: "com.a.Other".into(), png, calendar_day: 0, clock: false, night_png: PathBuf::new() },
        ];
        let out = t.path().join("pack");
        let r = build(&entries, &out, "Test", Some(&t.path().join("pack.zip"))).unwrap();
        assert_eq!(r.icons, 2);
        let xml = fs::read_to_string(out.join("res/xml/appfilter.xml")).unwrap();
        assert!(xml.contains("ComponentInfo{com.a/com.a.Main}"));
        assert!(xml.contains("drawable=\"com_a_2\""));
        let parsed = crate::pack::parse_appfilter(&xml).unwrap();
        assert_eq!(parsed.len(), 2);
    }

    #[test]
    fn every_density_has_the_drawable_at_its_size() {
        let t = tempfile::tempdir().unwrap();
        let png = t.path().join("x.png");
        image::RgbaImage::from_pixel(512, 512, image::Rgba([200, 30, 30, 255])).save(&png).unwrap();
        let entries = vec![
            IconPackEntry { label: "A".into(), package: "com.a".into(), activity: "com.a.Main".into(), png: png.clone(), calendar_day: 0, clock: false, night_png: PathBuf::new() },
            IconPackEntry { label: "Cal".into(), package: "com.cal".into(), activity: "".into(), png: png.clone(), calendar_day: 3, clock: false, night_png: PathBuf::new() },
        ];
        let out = t.path().join("pack");
        build(&entries, &out, "Test", None).unwrap();
        for (q, px) in DENSITIES {
            for n in ["com_a", "calendar_com_cal_3"] {
                let p = out.join(format!("res/drawable-{q}/{n}.png"));
                let img = image::open(&p).unwrap_or_else(|e| panic!("{}: {e}", p.display()));
                assert_eq!((img.width(), img.height()), (px, px), "{}", p.display());
            }
        }
        assert!(!out.join("res/drawable-nodpi").exists(), "no nodpi duplicates");
        // the full-resolution icon stays in icons/
        assert_eq!(image::open(out.join("icons/A (com.a).png")).unwrap().width(), 512);
    }

    /// Size of a 200-icon pack: old scheme (one 512 px nodpi PNG per icon) against
    /// the density scheme, folder bytes and zipped bytes. Run with:
    /// `cargo test --release --lib iconpack::tests::bench_pack_sizes -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn bench_pack_sizes() {
        let Ok(inputs_str) = std::env::var("NSTUDIO_SHARED_INPUTS_DIR") else { return };
        let inputs = Path::new(&inputs_str);
        let Ok(rd) = fs::read_dir(inputs) else { return };
        let mut files: Vec<PathBuf> = rd.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "png")).collect();
        files.sort();
        let t = tempfile::tempdir().unwrap();
        let src = t.path().join("src");
        fs::create_dir_all(&src).unwrap();
        let mut entries = Vec::new();
        for i in 0..200usize {
            let img = crate::imageops::decode_file(&files[i % files.len()]).unwrap();
            let mut big = crate::imageops::resize(&img, 512, 512);
            // procedural variation: rotate channels and shift brightness per icon
            for p in big.pixels_mut() {
                let (r, g, b) = (p[0], p[1], p[2]);
                let (a, c, d) = match i % 3 {
                    0 => (r, g, b),
                    1 => (g, b, r),
                    _ => (b, r, g),
                };
                let s = ((i * 7) % 40) as i32 - 20;
                p[0] = (a as i32 + s).clamp(0, 255) as u8;
                p[1] = (c as i32 + s).clamp(0, 255) as u8;
                p[2] = (d as i32 + s).clamp(0, 255) as u8;
            }
            let png = src.join(format!("i{i}.png"));
            crate::imageops::write_png(&big, &png).unwrap();
            entries.push(IconPackEntry { label: format!("App {i}"), package: format!("com.bench.app{i}"), activity: format!("com.bench.app{i}.Main"), png, calendar_day: 0, clock: false, night_png: PathBuf::new() });
        }
        // old scheme: one 512 px nodpi file per icon
        let old = t.path().join("old");
        fs::create_dir_all(old.join("res/drawable-nodpi")).unwrap();
        for (i, e) in entries.iter().enumerate() {
            fs::copy(&e.png, old.join(format!("res/drawable-nodpi/app{i}.png"))).unwrap();
        }
        let old_bytes: u64 = fs::read_dir(old.join("res/drawable-nodpi")).unwrap().flatten().map(|e| e.metadata().unwrap().len()).sum();
        let new = t.path().join("new");
        let zip = t.path().join("new.zip");
        build(&entries, &new, "Bench", Some(&zip)).unwrap();
        let mut new_res: u64 = 0;
        for (q, _) in DENSITIES {
            new_res += fs::read_dir(new.join(format!("res/drawable-{q}"))).unwrap().flatten().map(|e| e.metadata().unwrap().len()).sum::<u64>();
        }
        println!("200 icons | old nodpi 512 px: {old_bytes} B | new 5 densities: {new_res} B | new zip: {} B", fs::metadata(&zip).unwrap().len());
    }

    #[test]
    fn fallback_plate_xml() {
        let t = tempfile::tempdir().unwrap();
        let png = t.path().join("x.png");
        image::RgbaImage::new(4, 4).save(&png).unwrap();
        let entries = vec![IconPackEntry { label: "A".into(), package: "com.a".into(), activity: "com.a.Main".into(), png, calendar_day: 0, clock: false, night_png: PathBuf::new() }];
        let fb = FallbackPlate {
            backs: vec!["ic_back_1".into(), "Ic Back 2".into()],
            mask: Some("ic_mask".into()),
            upon: Some("ic_upon".into()),
            scale: Some(1.0),
        };
        let out = t.path().join("pack");
        build_with_fallback(&entries, &out, "Test", None, Some(&fb)).unwrap();
        let xml = fs::read_to_string(out.join("res/xml/appfilter.xml")).unwrap();
        assert!(xml.contains("<iconback img1=\"ic_back_1\" img2=\"ic_back_2\" />"), "{xml}");
        assert!(xml.contains("<iconmask img1=\"ic_mask\" />"));
        assert!(xml.contains("<iconupon img1=\"ic_upon\" />"));
        assert!(xml.contains("<scale factor=\"1\" />"));
        // the mapped app is still there and the parser still reads the items
        assert_eq!(crate::pack::parse_appfilter(&xml).unwrap().len(), 1);
        // no fallback: no plate tags at all
        let out2 = t.path().join("pack2");
        build(&entries, &out2, "Test", None).unwrap();
        let xml2 = fs::read_to_string(out2.join("res/xml/appfilter.xml")).unwrap();
        assert!(!xml2.contains("iconback") && !xml2.contains("<scale"));
    }

    #[test]
    fn calendar_app_has_item_and_calendar() {
        let t = tempfile::tempdir().unwrap();
        let png = t.path().join("x.png");
        image::RgbaImage::new(4, 4).save(&png).unwrap();
        let cal = |day| IconPackEntry { label: "Cal".into(), package: "com.cal".into(), activity: "com.cal.Old".into(), png: png.clone(), calendar_day: day, clock: false, night_png: PathBuf::new() };
        let entries = vec![
            cal(1),
            cal(2),
            // today's day as the row icon, matched to the installed activity
            IconPackEntry { label: "Cal".into(), package: "com.cal".into(), activity: "com.cal.Main".into(), png: png.clone(), calendar_day: 0, clock: false, night_png: PathBuf::new() },
        ];
        let out = t.path().join("pack");
        build(&entries, &out, "Test", None).unwrap();
        let xml = fs::read_to_string(out.join("res/xml/appfilter.xml")).unwrap();
        // the plain <item> of the installed activity stays, as the fallback
        assert!(xml.contains("<item component=\"ComponentInfo{com.cal/com.cal.Main}\""), "{xml}");
        assert!(xml.contains("<calendar component=\"ComponentInfo{com.cal/com.cal.Old}\" prefix=\"calendar_com_cal_\""));
        assert!(xml.contains("<calendar component=\"ComponentInfo{com.cal/com.cal.Main}\" prefix=\"calendar_com_cal_\""));
        // the picker lists the days once, in one group (not per app)
        let dx = fs::read_to_string(out.join("res/xml/drawable.xml")).unwrap();
        assert_eq!(dx.matches("drawable=\"calendar_").count(), 2, "{dx}");
        assert_eq!(dx.matches("<category title=\"Calendar\" />").count(), 1);
    }

    #[test]
    fn clock_app_gets_static_item_and_dynamic_clock_in_every_density() {
        let t = tempfile::tempdir().unwrap();
        let png = t.path().join("x.png");
        image::RgbaImage::new(4, 4).save(&png).unwrap();
        let entries = vec![
            IconPackEntry { label: "Clock".into(), package: "com.google.android.deskclock".into(), activity: "com.android.deskclock.DeskClock".into(), png: PathBuf::new(), calendar_day: 0, clock: true, night_png: PathBuf::new() },
            IconPackEntry { label: "A".into(), package: "com.a".into(), activity: "com.a.Main".into(), png: png.clone(), calendar_day: 0, clock: false, night_png: PathBuf::new() },
        ];
        let out = t.path().join("pack");
        build(&entries, &out, "Test", None).unwrap();
        let xml = fs::read_to_string(out.join("res/xml/appfilter.xml")).unwrap();
        assert!(xml.contains("<item component=\"ComponentInfo{com.google.android.deskclock/com.android.deskclock.DeskClock}\" drawable=\"ic_clock_static\""), "{xml}");
        assert!(xml.contains("<dynamic-clock drawable=\"ic_clock\" hourLayerIndex=\"1\" minuteLayerIndex=\"2\" secondLayerIndex=\"3\""), "{xml}");
        assert_eq!(xml.matches("<dynamic-clock").count(), 1);
        // the clock app is not also written as a plain drawable named after the package
        assert!(!out.join("res/drawable-mdpi/com_google_android_deskclock.png").exists());
        for (q, px) in DENSITIES {
            let p = out.join(format!("res/drawable-{q}/ic_clock_static.png"));
            let img = image::open(&p).unwrap().to_rgba8();
            assert_eq!(img.width(), px, "{q}");
        }
        let rl = fs::read_to_string(out.join("res/drawable/ic_clock.xml")).unwrap();
        assert!(rl.contains("<layer-list"), "{rl}");
        assert_eq!(fs::read_to_string(out.join("res/xml/drawable.xml")).unwrap().matches("ic_clock_static").count(), 1);
    }

    #[test]
    fn night_png_fills_the_night_folders_of_its_own_icon_only() {
        let t = tempfile::tempdir().unwrap();
        let day = t.path().join("day.png");
        let night = t.path().join("night.png");
        image::RgbaImage::from_pixel(64, 64, image::Rgba([255, 255, 255, 255])).save(&day).unwrap();
        image::RgbaImage::from_pixel(64, 64, image::Rgba([0, 0, 0, 255])).save(&night).unwrap();
        let entries = vec![
            IconPackEntry { label: "A".into(), package: "com.a".into(), activity: "com.a.Main".into(), png: day.clone(), calendar_day: 0, clock: false, night_png: night },
            IconPackEntry { label: "B".into(), package: "com.b".into(), activity: "com.b.Main".into(), png: day, calendar_day: 0, clock: false, night_png: PathBuf::new() },
        ];
        let out = t.path().join("pack");
        build(&entries, &out, "Test", None).unwrap();
        for (q, px) in DENSITIES {
            let p = out.join(format!("res/drawable-night-{q}/com_a.png"));
            let img = image::open(&p).unwrap_or_else(|e| panic!("{}: {e}", p.display())).to_rgba8();
            assert_eq!(img.width(), px, "{q}");
            assert_eq!(img.get_pixel(px / 2, px / 2).0[0], 0, "dark plate in {q}");
            // the day PNG of the same icon stays light
            let d = image::open(out.join(format!("res/drawable-{q}/com_a.png"))).unwrap().to_rgba8();
            assert_eq!(d.get_pixel(px / 2, px / 2).0[0], 255, "light plate in {q}");
            // an icon without a night version has no night file
            assert!(!out.join(format!("res/drawable-night-{q}/com_b.png")).exists());
        }
    }
}
