//! Persistent cache of isolated glyphs ("cutouts").
//!
//! Isolation (background removal) is the slow step of a run. Plate, shape,
//! opacity, colour and placement settings only act after it, so a cached glyph
//! can be reused whenever the source pixels and every isolation input match.
//!
//! The key is FNV-1a (stable across runs, unlike `DefaultHasher`) over the
//! decoded RGBA pixels and size of the source, the isolation options and the
//! AI model identity, plus `CACHE_VERSION`. Entries are `<key>.png` (the glyph)
//! and `<key>.json` (bbox, source size, confidence, flags, notes). Writes go to
//! a temp file that is renamed into place. Any unreadable or inconsistent entry
//! is a miss.
use crate::ai::AiOptions;
use crate::maskedit;
use crate::segment::{SegmentMode, SegmentOptions, SegmentResult};
use image::{ExtendedColorType, ImageEncoder, RgbaImage};
use serde::{Deserialize, Serialize};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

/// Bump when an isolation algorithm changes its output: old entries then miss.
/// 2: edge colour decontamination is applied before storing.
/// 3: decontamination reaches 8 steps (was 3), so soft edges change.
/// 4: pixel-art exact cut-out, no edge un-mixing on cut-out input, outline kept on dark plates.
/// Bumped whenever the isolation or the render rules change: an entry made by an older build
/// holds the old glyph (a tile body inside the holes, the source bevel at the corners).
pub const CACHE_VERSION: u32 = 17;

/// Bump with any render or isolation rule change that `CACHE_VERSION` does not already cover
/// (write the reason next to the bump). It is a second switch in the key: every key changes
/// when it moves, and hand edits saved under an earlier value are still found, because
/// `batch::isolate_cached` tries the earlier (version, pipeline) pairs. 0 keeps the keys of
/// `CACHE_VERSION` alone, so entries made before this constant existed stay valid.
// 1 removes the old translucent plate from neutral edge-to-edge glyphs.
pub const PIPELINE_VERSION: u32 = 1;

/// Default size budget of the cut-out cache, in bytes (see `prune`).
pub const DEFAULT_MAX_BYTES: u64 = 256 * 1024 * 1024;
/// Default number of cut-outs kept in the cache (see `prune_with`).
pub const DEFAULT_MAX_ENTRIES: usize = 5000;

const FNV_OFFSET: u64 = 0xcbf2_9ce4_8422_2325;
const FNV_PRIME: u64 = 0x0000_0100_0000_01b3;

/// FNV-1a over `bytes`, continuing from `h`.
#[inline]
pub fn fnv1a(mut h: u64, bytes: &[u8]) -> u64 {
    for &b in bytes {
        h ^= b as u64;
        h = h.wrapping_mul(FNV_PRIME);
    }
    h
}

/// Hash of the decoded source: dimensions, then the RGBA bytes in one pass.
pub fn image_hash(img: &RgbaImage) -> u64 {
    let h = fnv1a(FNV_OFFSET, &img.width().to_le_bytes());
    let h = fnv1a(h, &img.height().to_le_bytes());
    fnv1a(h, img.as_raw())
}

/// Identity of a model file: path, size and modification time. Replacing the
/// file in place therefore changes the key.
pub fn model_stamp(path: &str) -> u64 {
    let mut h = fnv1a(FNV_OFFSET, path.as_bytes());
    if let Ok(m) = fs::metadata(path) {
        h = fnv1a(h, &m.len().to_le_bytes());
        let t = m
            .modified()
            .ok()
            .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
            .map_or(0, |d| d.as_nanos() as u64);
        h = fnv1a(h, &t.to_le_bytes());
    }
    h
}

/// The AI part of a key (only when the AI model isolates the glyph).
pub struct AiKey<'a> {
    /// `ModelKind::id()`.
    pub model: &'a str,
    /// `model_stamp` of the model file.
    pub stamp: u64,
    pub opt: AiOptions,
}

/// Everything that decides the isolation result. Placement, plate, shape,
/// colour and effects are deliberately absent: they act after isolation.
/// `segment` must be the options actually used (after per-icon overrides, and
/// with `mode: KeepAlpha` for the keep-alpha path).
pub struct Key<'a> {
    pub image: u64,
    pub segment: &'a SegmentOptions,
    pub ai: Option<AiKey<'a>>,
}

/// Cache key: 16 hex digits.
pub fn key(k: &Key) -> String {
    key_for_version(k, CACHE_VERSION)
}
/// The key of `k` as an earlier `version` computed it: manual edits saved under an
/// older `CACHE_VERSION` stay reachable (see `batch::isolate_cached`).
pub fn key_for_version(k: &Key, version: u32) -> String {
    key_for_pipeline(k, version, PIPELINE_VERSION)
}
/// The key under an explicit (cache `version`, `pipeline`) pair. A zero pipeline adds no bytes.
pub fn key_for_pipeline(k: &Key, version: u32, pipeline: u32) -> String {
    let s = k.segment;
    let mut h = fnv1a(FNV_OFFSET, &version.to_le_bytes());
    if pipeline != 0 {
        h = fnv1a(h, b"pipeline");
        h = fnv1a(h, &pipeline.to_le_bytes());
    }
    h = fnv1a(h, &k.image.to_le_bytes());
    let mode: u8 = match s.mode {
        SegmentMode::Auto => 0,
        SegmentMode::KeepAlpha => 1,
        SegmentMode::RemoveBackground => 2,
        SegmentMode::None => 3,
    };
    h = fnv1a(h, &[mode, s.remove_holes as u8, s.refine_edges as u8]);
    h = fnv1a(h, &s.tolerance.to_bits().to_le_bytes());
    h = fnv1a(h, &s.min_component.to_bits().to_le_bytes());
    match &k.ai {
        None => h = fnv1a(h, &[0]),
        Some(a) => {
            h = fnv1a(h, &[1]);
            h = fnv1a(h, a.model.as_bytes());
            h = fnv1a(h, &[0]);
            h = fnv1a(h, &a.stamp.to_le_bytes());
            h = fnv1a(h, &a.opt.low.to_bits().to_le_bytes());
            h = fnv1a(h, &a.opt.high.to_bits().to_le_bytes());
        }
    }
    format!("{h:016x}")
}

#[derive(Serialize, Deserialize)]
struct Meta {
    v: u32,
    bbox: (u32, u32, u32, u32),
    source_size: (u32, u32),
    confidence: f32,
    ambiguous: bool,
    method: String,
    notes: Vec<String>,
    #[serde(default)]
    ratio_lock: Option<crate::ratio_lock::OriginalRatioLock>,
}

/// Marks the entry as used now, so `prune` evicts the least recently used one.
/// Best effort: an entry that cannot be touched keeps its old time.
fn touch(dir: &Path, key: &str) {
    if let Ok(f) = fs::OpenOptions::new().write(true).open(dir.join(format!("{key}.png"))) {
        let _ = f.set_modified(SystemTime::now());
    }
}

/// Returns the stored isolation for `key`, or None on a miss or a bad entry.
/// A hit refreshes the entry's time (see `prune`).
pub fn load(dir: &Path, key: &str) -> Option<SegmentResult> {
    let meta: Meta = serde_json::from_slice(&fs::read(dir.join(format!("{key}.json"))).ok()?).ok()?;
    if meta.v != CACHE_VERSION {
        return None;
    }
    let png = fs::read(dir.join(format!("{key}.png"))).ok()?;
    let glyph = image::load_from_memory_with_format(&png, image::ImageFormat::Png).ok()?.into_rgba8();
    let (x0, y0, x1, y1) = meta.bbox;
    let (sw, sh) = meta.source_size;
    let consistent = x0 <= x1
        && y0 <= y1
        && x1 <= sw
        && y1 <= sh
        && glyph.width() == x1 - x0
        && glyph.height() == y1 - y0
        && meta.confidence.is_finite();
    if !consistent {
        return None;
    }
    touch(dir, key);
    Some(SegmentResult {
        glyph,
        bbox: meta.bbox,
        source_size: meta.source_size,
        confidence: meta.confidence,
        ambiguous: meta.ambiguous,
        method: meta.method,
        notes: meta.notes,
        ratio_lock: meta.ratio_lock,
    })
}

static SEQ: AtomicU64 = AtomicU64::new(0);

/// Writes `bytes` to a unique temp file next to `path`, then renames it over
/// `path`. Two writers of the same key never share a temp name.
pub(crate) fn write_atomic(path: &Path, bytes: &[u8]) -> io::Result<()> {
    if let Some(parent) = path.parent() {
        if !parent.as_os_str().is_empty() {
            fs::create_dir_all(parent)?;
        }
    }
    let tmp = PathBuf::from(format!(
        "{}.{}-{}.tmp",
        path.display(),
        std::process::id(),
        SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    fs::write(&tmp, bytes)?;
    #[cfg(windows)]
    if path.exists() {
        let _ = fs::remove_file(path);
    }
    fs::rename(&tmp, path).inspect_err(|_| {
        let _ = fs::remove_file(&tmp);
    })
}

/// Stores the isolation for `key`. Errors are returned, but callers may ignore
/// them: a missing entry only costs a future isolation.
pub fn store(dir: &Path, key: &str, r: &SegmentResult) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let mut png = Vec::new();
    // fast compression: the cache write sits on the miss path of every item
    image::codecs::png::PngEncoder::new_with_quality(
        &mut png,
        image::codecs::png::CompressionType::Fast,
        image::codecs::png::FilterType::Sub,
    )
    .write_image(r.glyph.as_raw(), r.glyph.width(), r.glyph.height(), ExtendedColorType::Rgba8)
    .map_err(io::Error::other)?;
    let meta = Meta {
        v: CACHE_VERSION,
        bbox: r.bbox,
        source_size: r.source_size,
        confidence: r.confidence,
        ambiguous: r.ambiguous,
        method: r.method.clone(),
        notes: r.notes.clone(),
        ratio_lock: r.ratio_lock,
    };
    let json = serde_json::to_vec(&meta).map_err(io::Error::other)?;
    // glyph first: `load` needs both files, so a half-written pair is a miss
    write_atomic(&dir.join(format!("{key}.png")), &png)?;
    write_atomic(&dir.join(format!("{key}.json")), &json)
}

/// Saved manual edit of a cut-out: the mask (one alpha byte per glyph pixel,
/// glyph size) and the feather setting. Stored beside the cache entry of `key`.
pub struct EditFile {
    pub w: u32,
    pub h: u32,
    pub alpha: Vec<u8>,
    pub feather: f32,
}

#[derive(Serialize, Deserialize)]
struct EditMeta {
    v: u32,
    feather: f32,
}

/// Returns the saved edit of `key`, or None when there is none or it is unreadable.
pub fn load_edit(dir: &Path, key: &str) -> Option<EditFile> {
    let (w, h, alpha) = maskedit::mask_from_png(&fs::read(dir.join(format!("{key}.edit.png"))).ok()?)?;
    let feather = serde_json::from_slice::<EditMeta>(&fs::read(dir.join(format!("{key}.edit.json"))).ok()?)
        .ok()
        // any version: a manual edit is user work and is never discarded by a cache bump
        .filter(|m| m.feather.is_finite())
        .map_or(0.0, |m| m.feather.clamp(0.0, 1.0));
    Some(EditFile { w, h, alpha, feather })
}

/// Stores the manual edit of `key` (replaces an earlier one).
pub fn store_edit(dir: &Path, key: &str, e: &EditFile) -> io::Result<()> {
    fs::create_dir_all(dir)?;
    let png = maskedit::mask_png(&e.alpha, e.w, e.h).map_err(io::Error::other)?;
    let json = serde_json::to_vec(&EditMeta { v: CACHE_VERSION, feather: e.feather }).map_err(io::Error::other)?;
    write_atomic(&dir.join(format!("{key}.edit.png")), &png)?;
    write_atomic(&dir.join(format!("{key}.edit.json")), &json)
}

/// Removes the manual edit of `key`, so the automatic cut-out shows again.
pub fn clear_edit(dir: &Path, key: &str) -> io::Result<()> {
    for name in [format!("{key}.edit.png"), format!("{key}.edit.json")] {
        match fs::remove_file(dir.join(name)) {
            Ok(()) => {}
            Err(e) if e.kind() == io::ErrorKind::NotFound => {}
            Err(e) => return Err(e),
        }
    }
    Ok(())
}

/// True when a saved manual edit exists for `key`.
pub fn has_edit(dir: &Path, key: &str) -> bool {
    dir.join(format!("{key}.edit.png")).is_file()
}

/// One cache key in the folder: its files, total bytes and newest mtime.
struct Group {
    bytes: u64,
    mtime: SystemTime,
    files: Vec<PathBuf>,
    /// A saved hand edit lives under this key: never evicted.
    pinned: bool,
}

/// Cache files of `dir` grouped by key. Only names that start with a 16-digit
/// hex key and end in png, json or tmp are considered, so unrelated files in
/// the folder are never touched.
fn groups(dir: &Path) -> Vec<Group> {
    let mut by_key: Vec<(String, Group)> = Vec::new();
    let Ok(rd) = fs::read_dir(dir) else { return Vec::new() };
    for e in rd.flatten() {
        let name = e.file_name().to_string_lossy().to_string();
        let Some((key, rest)) = name.split_once('.') else { continue };
        let ext = rest.rsplit('.').next().unwrap_or("");
        let valid = key.len() == 16 && key.bytes().all(|b| b.is_ascii_hexdigit()) && matches!(ext, "png" | "json" | "tmp");
        let Ok(md) = e.metadata() else { continue };
        if !valid || !md.is_file() {
            continue;
        }
        let mtime = md.modified().unwrap_or(UNIX_EPOCH);
        let edit = rest.starts_with("edit.");
        match by_key.iter_mut().find(|(k, _)| k == key) {
            Some((_, g)) => {
                g.bytes += md.len();
                g.mtime = g.mtime.max(mtime);
                g.files.push(e.path());
                g.pinned |= edit;
            }
            None => by_key.push((key.to_string(), Group { bytes: md.len(), mtime, files: vec![e.path()], pinned: edit })),
        }
    }
    by_key.into_iter().map(|(_, g)| g).collect()
}

/// Total bytes of the cache in `dir` (0 when the folder does not exist).
pub fn size(dir: &Path) -> u64 {
    groups(dir).iter().map(|g| g.bytes).sum()
}

/// Deletes every cache file in `dir`.
pub fn clear(dir: &Path) -> io::Result<()> {
    for g in groups(dir) {
        for p in &g.files {
            fs::remove_file(p)?;
        }
    }
    Ok(())
}

/// Deletes the least recently used entries (by last store or hit, see `load`) until the
/// cache holds at most `max_bytes` and `DEFAULT_MAX_ENTRIES` keys. Returns the remaining size.
pub fn prune(dir: &Path, max_bytes: u64) -> io::Result<u64> {
    prune_with(dir, max_bytes, DEFAULT_MAX_ENTRIES)
}

/// `prune` with an explicit entry cap. Entries with a saved hand edit are never deleted, so
/// the caps can stay unmet when only pinned entries are left.
pub fn prune_with(dir: &Path, max_bytes: u64, max_entries: usize) -> io::Result<u64> {
    let mut gs = groups(dir);
    let mut total: u64 = gs.iter().map(|g| g.bytes).sum();
    let mut count = gs.len();
    gs.sort_by_key(|g| g.mtime);
    for g in gs {
        if total <= max_bytes && count <= max_entries {
            break;
        }
        if g.pinned {
            continue;
        }
        // a file in use (a worker reading it) is skipped, not fatal
        for p in &g.files {
            let _ = fs::remove_file(p);
        }
        total -= g.bytes;
        count -= 1;
    }
    Ok(total)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::segment::isolate;
    use image::Rgba;
    use std::time::{Duration, Instant};

    fn sample(seed: u8) -> RgbaImage {
        let mut img = RgbaImage::from_pixel(64, 64, Rgba([240, 240, 240, 255]));
        for y in 16..48 {
            for x in 16..48 {
                img.put_pixel(x, y, Rgba([200, seed, 0, 255]));
            }
        }
        img
    }

    fn plain(img: &RgbaImage, seg: &SegmentOptions) -> String {
        key(&Key { image: image_hash(img), segment: seg, ai: None })
    }

    #[test]
    fn key_follows_pixels_and_isolation_settings() {
        let a = sample(10);
        let base = SegmentOptions::default();
        let k = plain(&a, &base);
        assert_eq!(k, plain(&sample(10), &base), "same pixels must hit");
        assert_ne!(k, plain(&sample(11), &base), "other pixels must miss");
        let mut s = base.clone();
        s.tolerance = 0.2;
        assert_ne!(k, plain(&a, &s), "tolerance");
        let mut s = base.clone();
        s.mode = SegmentMode::KeepAlpha;
        assert_ne!(k, plain(&a, &s), "mode");
        let mut s = base.clone();
        s.remove_holes = !s.remove_holes;
        assert_ne!(k, plain(&a, &s), "remove_holes");
        let mut s = base.clone();
        s.refine_edges = !s.refine_edges;
        assert_ne!(k, plain(&a, &s), "refine_edges");
        let mut s = base.clone();
        s.min_component = 0.001;
        assert_ne!(k, plain(&a, &s), "min_component");
        let ai = |model: &str, stamp: u64, low: f32| {
            key(&Key { image: image_hash(&a), segment: &base, ai: Some(AiKey { model, stamp, opt: AiOptions { low, high: 0.85 } }) })
        };
        let on = ai("u2netp", 1, 0.15);
        assert_ne!(k, on, "AI on vs classic");
        assert_ne!(on, ai("silueta", 1, 0.15), "model kind");
        assert_ne!(on, ai("u2netp", 2, 0.15), "model file changed");
        assert_ne!(on, ai("u2netp", 1, 0.2), "AI thresholds");
        assert_eq!(on, ai("u2netp", 1, 0.15), "AI key stable");
    }

    #[test]
    fn image_hash_depends_on_shape_not_only_bytes() {
        assert_ne!(image_hash(&RgbaImage::new(4, 8)), image_hash(&RgbaImage::new(8, 4)));
    }

    #[test]
    fn store_load_round_trip() {
        let dir = tempfile::tempdir().unwrap();
        let r = isolate(&sample(10), &SegmentOptions::default());
        store(dir.path(), "0123456789abcdef", &r).unwrap();
        let l = load(dir.path(), "0123456789abcdef").expect("hit");
        assert_eq!(l.glyph.as_raw(), r.glyph.as_raw());
        assert_eq!(l.bbox, r.bbox);
        assert_eq!(l.source_size, r.source_size);
        assert_eq!(l.confidence.to_bits(), r.confidence.to_bits());
        assert_eq!(l.ambiguous, r.ambiguous);
        assert_eq!(l.method, r.method);
        assert_eq!(l.notes, r.notes);
        assert!(load(dir.path(), "fedcba9876543210").is_none());
        assert!(load(&dir.path().join("missing"), "0123456789abcdef").is_none());
    }

    #[test]
    fn corrupt_entries_are_misses() {
        let dir = tempfile::tempdir().unwrap();
        let key = "0123456789abcdef";
        let r = isolate(&sample(10), &SegmentOptions::default());
        store(dir.path(), key, &r).unwrap();
        fs::write(dir.path().join(format!("{key}.png")), b"not a png").unwrap();
        assert!(load(dir.path(), key).is_none(), "bad png");
        store(dir.path(), key, &r).unwrap();
        fs::write(dir.path().join(format!("{key}.json")), b"{ broken").unwrap();
        assert!(load(dir.path(), key).is_none(), "bad json");
        store(dir.path(), key, &r).unwrap();
        fs::remove_file(dir.path().join(format!("{key}.png"))).unwrap();
        assert!(load(dir.path(), key).is_none(), "missing png");
    }

    #[test]
    fn concurrent_stores_of_one_key_stay_readable() {
        let dir = tempfile::tempdir().unwrap();
        let r = isolate(&sample(10), &SegmentOptions::default());
        std::thread::scope(|s| {
            for _ in 0..8 {
                s.spawn(|| store(dir.path(), "0123456789abcdef", &r).unwrap());
            }
        });
        let l = load(dir.path(), "0123456789abcdef").expect("hit after races");
        assert_eq!(l.glyph.as_raw(), r.glyph.as_raw());
        assert_eq!(groups(dir.path()).len(), 1);
    }

    #[test]
    fn prune_keeps_the_newest_and_clear_leaves_other_files() {
        let dir = tempfile::tempdir().unwrap();
        let r = isolate(&sample(10), &SegmentOptions::default());
        let keys = ["0000000000000001", "0000000000000002", "0000000000000003"];
        for k in keys {
            store(dir.path(), k, &r).unwrap();
            std::thread::sleep(Duration::from_millis(30));
        }
        fs::write(dir.path().join("notes.txt"), b"keep me").unwrap();
        let total = size(dir.path());
        assert!(total > 0);
        let left = prune(dir.path(), total - 1).unwrap();
        assert!(left < total && left > 0);
        assert!(load(dir.path(), keys[0]).is_none(), "oldest removed");
        assert!(load(dir.path(), keys[1]).is_some());
        assert!(load(dir.path(), keys[2]).is_some());
        assert_eq!(prune(dir.path(), 0).unwrap(), 0);
        for k in keys {
            store(dir.path(), k, &r).unwrap();
        }
        clear(dir.path()).unwrap();
        assert_eq!(size(dir.path()), 0);
        assert!(dir.path().join("notes.txt").exists());
    }

    #[test]
    fn prune_evicts_least_recently_used_not_first_stored() {
        let dir = tempfile::tempdir().unwrap();
        let r = isolate(&sample(10), &SegmentOptions::default());
        let keys = ["0000000000000001", "0000000000000002", "0000000000000003"];
        for k in keys {
            store(dir.path(), k, &r).unwrap();
            std::thread::sleep(Duration::from_millis(30));
        }
        // a hit on the oldest entry makes it the most recent one
        assert!(load(dir.path(), keys[0]).is_some());
        std::thread::sleep(Duration::from_millis(30));
        let total = size(dir.path());
        prune(dir.path(), total - 1).unwrap();
        assert!(load(dir.path(), keys[0]).is_some(), "hit entry kept");
        assert!(load(dir.path(), keys[1]).is_none(), "least recently used evicted");
        assert!(load(dir.path(), keys[2]).is_some());
    }

    #[test]
    fn hand_edits_survive_prune_and_the_entry_cap_evicts_the_oldest() {
        let dir = tempfile::tempdir().unwrap();
        let r = isolate(&sample(10), &SegmentOptions::default());
        let keys = ["0000000000000011", "0000000000000012", "0000000000000013", "0000000000000014"];
        for k in keys {
            store(dir.path(), k, &r).unwrap();
            std::thread::sleep(Duration::from_millis(20));
        }
        // the oldest entry holds a hand edit: it must stay through any budget
        let (w, h) = (r.glyph.width(), r.glyph.height());
        let e = EditFile { w, h, alpha: vec![255; (w * h) as usize], feather: 0.0 };
        store_edit(dir.path(), keys[0], &e).unwrap();
        prune(dir.path(), 0).unwrap();
        assert!(load_edit(dir.path(), keys[0]).is_some(), "edit kept");
        assert!(load(dir.path(), keys[0]).is_some(), "entry of an edit kept");
        assert!(keys[1..].iter().all(|k| load(dir.path(), k).is_none()), "others evicted");
        // count cap of 2 counts the pinned edit too: the edit and the newest entry remain
        for k in ["0000000000000021", "0000000000000022", "0000000000000023", "0000000000000024"] {
            store(dir.path(), k, &r).unwrap();
            std::thread::sleep(Duration::from_millis(20));
        }
        prune_with(dir.path(), u64::MAX, 2).unwrap();
        assert_eq!(groups(dir.path()).len(), 2, "pinned edit and the newest entry");
        assert!(load(dir.path(), "0000000000000024").is_some());
        assert!(load(dir.path(), "0000000000000023").is_none());
        assert!(load_edit(dir.path(), keys[0]).is_some());
    }

    #[test]
    fn pipeline_version_changes_keys_only_when_nonzero() {
        let a = sample(10);
        let seg = SegmentOptions::default();
        let k = Key { image: image_hash(&a), segment: &seg, ai: None };
        let base = key_for_pipeline(&k, CACHE_VERSION, 0);
        assert_eq!(key(&k), key_for_pipeline(&k, CACHE_VERSION, PIPELINE_VERSION));
        assert_ne!(base, key_for_pipeline(&k, CACHE_VERSION, 1), "a pipeline bump changes every key");
    }

    #[test]
    fn compact_entry_round_trip_is_pixel_exact_and_cropped() {
        let dir = tempfile::tempdir().unwrap();
        let r = isolate(&sample(10), &SegmentOptions::default());
        store(dir.path(), "0123456789abcdef", &r).unwrap();
        let l = load(dir.path(), "0123456789abcdef").unwrap();
        assert_eq!(l.glyph.dimensions(), r.glyph.dimensions());
        assert_eq!(l.glyph.as_raw(), r.glyph.as_raw());
        assert_eq!(l.glyph.width(), l.bbox.2 - l.bbox.0, "stored glyph is cropped to its bbox");
    }

    /// Hit against miss on the sample icons. Run with:
    /// `cargo test --release --lib cutcache::tests::bench_hit_vs_miss -- --ignored --nocapture`
    #[test]
    #[ignore]
    fn bench_hit_vs_miss() {
        let Ok(inputs_str) = std::env::var("NSTUDIO_SHARED_INPUTS_DIR") else { return };
        let inputs = Path::new(&inputs_str);
        let Ok(rd) = fs::read_dir(inputs) else { return };
        let mut files: Vec<PathBuf> = rd.flatten().map(|e| e.path()).filter(|p| p.extension().is_some_and(|x| x == "png")).collect();
        files.sort();
        let cache = tempfile::tempdir().unwrap();
        let seg = SegmentOptions::default();
        let (mut hash, mut iso, mut store_t, mut load_t) = (0f64, 0f64, 0f64, 0f64);
        for p in &files {
            let img = crate::imageops::decode_file(p).unwrap();
            let t = Instant::now();
            let k = plain(&img, &seg);
            hash += t.elapsed().as_secs_f64();
            let t = Instant::now();
            let r = isolate(&img, &seg);
            iso += t.elapsed().as_secs_f64();
            let t = Instant::now();
            store(cache.path(), &k, &r).unwrap();
            store_t += t.elapsed().as_secs_f64();
            let t = Instant::now();
            let l = load(cache.path(), &k).expect("hit");
            load_t += t.elapsed().as_secs_f64();
            assert_eq!(l.glyph.as_raw(), r.glyph.as_raw());
        }
        let n = files.len().max(1) as f64;
        let ms = |s: f64| s * 1000.0 / n;
        println!(
            "{} icons | isolate (miss) {:.2} ms | store (miss extra) {:.2} ms | hash {:.3} ms | load (hit) {:.2} ms | hit total {:.2} ms",
            files.len(),
            ms(iso),
            ms(store_t),
            ms(hash),
            ms(load_t),
            ms(hash + load_t)
        );
    }
}
