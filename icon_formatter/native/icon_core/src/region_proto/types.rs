use image::RgbaImage;
use serde::{Deserialize, Serialize};

/// Semantic class assigned deterministically to each segmented region.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "kebab-case")]
pub enum RegionClass {
    Plate,
    InnerPlate,
    TrappedHole,
    GlyphNeutral,
    GlyphColor,
    EnclosedDetail,
    Mascot,
    FullImage,
}

impl RegionClass {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Plate => "plate",
            Self::InnerPlate => "inner-plate",
            Self::TrappedHole => "trapped-hole",
            Self::GlyphNeutral => "glyph-neutral",
            Self::GlyphColor => "glyph-color",
            Self::EnclosedDetail => "enclosed-detail",
            Self::Mascot => "mascot",
            Self::FullImage => "full-image",
        }
    }

    pub fn overlay_rgb(self) -> [u8; 3] {
        match self {
            Self::Plate => [40, 40, 44],
            Self::InnerPlate | Self::TrappedHole => [225, 45, 195], // magenta = removed
            Self::GlyphNeutral => [30, 190, 230],                   // cyan = inverted neutral
            Self::GlyphColor => [45, 200, 105],                     // green = identity color
            Self::EnclosedDetail => [245, 205, 45],                 // yellow = preserved detail
            Self::Mascot => [245, 130, 35],                         // orange = preserved mascot
            Self::FullImage => [60, 120, 245],                      // blue = full-image shape only
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RegionNode {
    pub id: u32,
    pub area: u32,
    pub bbox: [u32; 4], // [min_x, min_y, max_x, max_y]
    pub mean_oklch: [f32; 3],
    pub hct_tone_approx: f32,
    pub touches_outer_plate: bool,
    pub touches_canvas_edge: bool,
    pub is_closed_hole: bool,
    pub internal_variance: f32,
    pub neutral_ratio: f32,
    pub adjacent_chromatic: bool,
    pub adjacent_dark_neutral: bool,
    pub adjacent_light_neutral: bool,
    pub semantic_class: RegionClass,
    pub uncertain: bool,
    pub confidence: f32,
    pub reason: String,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RegionQaReport {
    pub dominant_class: String,
    pub status: String, // "ready" | "review" | "full-image"
    pub needs_review: bool,
    pub contrast_median: f32,
    pub contrast_p25: f32,
    pub contrast_launcher48: f32,
    pub darkened_color_pixels: u32,
    pub inverted_neutral_pixels: u32,
    pub removed_hole_pixels: u32,
    pub preserved_detail_pixels: u32,
    pub residual_halo_ratio: f32,
    pub review_reason: String,
    #[serde(default)]
    pub source_fallback_reason: String,
    #[serde(default)]
    pub chosen_candidate: String,
    #[serde(default)]
    pub bbox_scale_ratio: f32,
    pub regions_total: usize,
    pub regions_uncertain: usize,
}

pub struct RegionProtoResult {
    pub output_light: RgbaImage,
    pub overlay: RgbaImage,
    pub regions: Vec<RegionNode>,
    pub qa: RegionQaReport,
}

