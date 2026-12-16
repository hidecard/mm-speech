//! Mm Speech core engine.
//!
//! Pure-std Rust: model catalog, SHA-256 verification, subtitle writing.
//! The freecoco ONNX ASR engine (M0 decision) lands behind `api` in M2.
//! No network, no API keys — models run on the user's device.

pub mod api;
pub mod catalog;
pub mod sha256;
pub mod srt;

mod frb_generated; /* AUTO INJECTED BY flutter_rust_bridge. This line may not be accurate, and you can change it according to your needs. */
