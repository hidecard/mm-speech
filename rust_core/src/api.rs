//! flutter_rust_bridge surface. Everything Dart can call lives here;
//! keep it small and real — no placeholder AI results.

use crate::catalog;
use crate::sha256;
use crate::srt::{self, SrtCue};

/// Rust core version, for the About/status line and bridge round-trip check.
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

/// Model catalog JSON (see catalog.rs). Packs without a verified download
/// URL report `installable: false`.
pub fn model_catalog_json() -> String {
    catalog::catalog_json()
}

/// SHA-256 of `data` as lowercase hex — model pack verification.
pub fn sha256_hex(data: Vec<u8>) -> String {
    sha256::sha256_hex(&data)
}

/// One subtitle cue crossing the bridge.
pub struct BridgeSrtCue {
    pub start_ms: i64,
    pub end_ms: i64,
    pub text: String,
}

/// Render subtitle cues as an SRT document (empty string = no usable cues).
pub fn make_srt(cues: Vec<BridgeSrtCue>) -> String {
    let cues: Vec<SrtCue> = cues
        .into_iter()
        .map(|c| SrtCue {
            start_ms: c.start_ms,
            end_ms: c.end_ms,
            text: c.text,
        })
        .collect();
    srt::make_srt(&cues)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn version_is_crate_version() {
        assert_eq!(core_version(), "0.1.0");
    }

    #[test]
    fn sha256_known_answer() {
        // FIPS 180-4 example: SHA-256("abc").
        assert_eq!(
            sha256_hex(b"abc".to_vec()),
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        );
    }
}
