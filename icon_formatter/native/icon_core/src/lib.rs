//! N-Studio core.
//!
//! Pure Rust, platform independent. The Flutter bridge crate (`rust/`) exposes a
//! thin FFI layer over these modules; everything here can be unit-tested with
//! `cargo test` without Flutter.

pub mod ai;
pub mod axml;
pub mod batch;
pub mod calendar;
pub mod calibrate;
pub mod clock;
pub mod color;
pub mod compose;
pub mod counterpart;
pub mod core_v2;
pub mod cutcache;
pub mod effects;
pub mod enhancer;
pub mod error;
pub mod iconpack;
pub mod lucent;
pub mod lucent_classes;
pub mod matching;
pub mod maskedit;
pub mod imageops;
pub mod pack;
pub mod nothing_tone;
pub mod plate_replace;
pub mod platealpha;
pub mod plate_shape;
pub mod ratio_lock;
pub mod region_proto;
pub mod segment;
pub mod squircle;
pub mod translucent;

pub use error::{CoreError, Result};
