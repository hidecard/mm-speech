//! Mm Speech core engine.
//!
//! Pure-std Rust by default: model catalog, SHA-256 verification, WAV
//! decode, energy VAD chunking, greedy CTC decode + Burmese
//! detokenization, SRT/VTT writing, FFmpeg command building. The
//! freecoco ONNX ASR engine (M0 decision, Smith-approved) links
//! in-process behind the `asr-ort` feature — no sidecar executables,
//! no network, no API keys; models run on the user's device.

pub mod api;
pub mod asr;
pub mod catalog;
pub mod engine;
pub mod ffmpeg;
pub mod g2p;
mod g2p_data;
pub mod mt;
pub mod nara;
#[cfg(feature = "asr-ort")]
pub mod ort_env;
pub mod sha256;
pub mod srt;
pub mod tts;
pub mod wav;
pub mod whisper;

mod frb_generated; /* AUTO INJECTED BY flutter_rust_bridge. This line may not be accurate, and you can change it according to your needs. */
