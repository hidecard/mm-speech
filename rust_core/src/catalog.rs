//! Model catalog: the single source of truth for downloadable model packs.
//!
//! M0 decision (docs/M0-SPIKE.md, approved by Smith 2026-12-16): freecoco
//! `myanmar_asr` fp16 ONNX is the sole ASR engine for Dictate and
//! Transcribe/subtitles; Whisper is dropped from Mm Speech v1.
//!
//! Honesty rule: a pack is only `installable` when its download URL has
//! been verified to resolve. The URLs below are final (deterministic
//! GitHub release-asset URLs for the `models-v1` pre-release, staged in
//! M2), but the release upload itself is a separate step: until the
//! assets are live, `MODELS_HOSTED` stays false and the app honestly
//! reports the packs as not hosted yet. Flip that one constant (and its
//! Dart mirror) after verifying the assets resolve — nothing else
//! changes.

/// One downloadable model pack.
pub struct ModelPack {
    pub id: &'static str,
    pub name: &'static str,
    pub purpose: &'static str,
    pub size_bytes: u64,
    pub sha256: &'static str,
    pub license: &'static str,
    pub attribution: &'static str,
    /// Final download URL (models-v1 release asset). Only treated as
    /// installable once `MODELS_HOSTED` is flipped after upload.
    pub download_url: &'static str,
}

impl ModelPack {
    pub fn installable(&self) -> bool {
        MODELS_HOSTED && !self.download_url.is_empty() && self.sha256.len() == 64
    }
}

/// Whether the `models-v1` release assets are actually live. Uploaded
/// and verified 2026-12-16 (release page shows both assets with
/// matching SHA-256 digests). The Dart mirror is `modelsHosted` in
/// lib/core/model_catalog.dart.
pub const MODELS_HOSTED: bool = true;

/// Base URL of the model-pack release (deterministic asset URLs).
pub const MODELS_RELEASE_BASE: &str =
    "https://github.com/hidecard/mm-speech/releases/download/models-v1";

/// freecoco ASR fp16 pack produced in the M0 spike
/// (tools/spike/quantize_int8.py fp16 conversion of the thura2 ONNX export).
/// 39,336,215 bytes; SHA-256 verified from the spike file on 2026-12-16.
pub const FREECOCO_ASR_FP16: ModelPack = ModelPack {
    id: "freecoco-asr-fp16",
    name: "Burmese speech recognition (freecoco, fp16)",
    purpose: "Dictate + Transcribe/subtitles ASR engine",
    size_bytes: 39_336_215,
    sha256: "0c0a365e07eac0939c0a4f996fd6e9dcdbe456e48bdee13b6c213d5f9ae22e40",
    license: "Apache-2.0",
    attribution:
        "Model by freococo (myanmar_asr), ONNX export by thura2, fp16 conversion by Mm Speech",
    download_url:
        "https://github.com/hidecard/mm-speech/releases/download/models-v1/freecoco-asr-fp16.onnx",
};

/// Syllable vocabulary that ships with the ASR pack (61 KB, from the same
/// upstream export; checksum verified in the spike).
pub const FREECOCO_VOCAB: ModelPack = ModelPack {
    id: "freecoco-vocab",
    name: "Burmese syllable vocabulary",
    purpose: "CTC decoding vocabulary for the ASR engine",
    size_bytes: 60_989,
    sha256: "5154e188dec1e665f0d6411f003ba91bbdf62757f45c5188f39d018e058a4e8e",
    license: "Apache-2.0",
    attribution: "Vocabulary by freococo (myanmar_asr)",
    download_url:
        "https://github.com/hidecard/mm-speech/releases/download/models-v1/freecoco-vocab.json",
};

/// Nara Mini v1 voice — Shoon (M3 Speak). Pinned from Mm Cut's
/// verified catalog; size/SHA-256 match upstream SHA256SUMS and the
/// local package; HF resolve URL verified 2026-12-16.
pub const NARA_SHOON: ModelPack = ModelPack {
    id: "nara-mini-shoon",
    name: "Burmese AI voice — Shoon (Nara Mini v1)",
    purpose: "Speak text-to-speech voice",
    size_bytes: 173_121_142,
    sha256: "e31d74e809b4129d976c261105a8f9faa7c4cf772738c66f34d0e9cd0e978ce4",
    license: "Apache-2.0",
    attribution:
        "Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2",
    download_url:
        "https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/main/packages/nara-mini-1-shoon.nara",
};

/// Nara Mini v1 voice — Thazin (M3 Speak). Pinned from Mm Cut's
/// verified catalog; size/SHA-256 match upstream SHA256SUMS and the
/// local package; HF resolve URL verified 2026-12-16.
pub const NARA_THAZIN: ModelPack = ModelPack {
    id: "nara-mini-thazin",
    name: "Burmese AI voice — Thazin (Nara Mini v1)",
    purpose: "Speak text-to-speech voice",
    size_bytes: 173_128_771,
    sha256: "7a5ebd0fada86a1c603d644a1964b41602593a59d337ab2b5380fc26225854ea",
    license: "Apache-2.0",
    attribution:
        "Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2",
    download_url:
        "https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/main/packages/nara-mini-1-thazin.nara",
};

/// Nara Mini v1 voice — Ko Banyar (M3 Speak). Pinned from Mm Cut's
/// verified catalog; size/SHA-256 match upstream SHA256SUMS and the
/// local package; HF resolve URL verified 2026-12-16.
pub const NARA_KO_BANYAR: ModelPack = ModelPack {
    id: "nara-mini-ko-banyar",
    name: "Burmese AI voice — Ko Banyar (Nara Mini v1)",
    purpose: "Speak text-to-speech voice",
    size_bytes: 173_125_747,
    sha256: "dbddc4d0f17787ac4f29806d0c0a05317bc1560acaaf23f5fd56a25e65b31f73",
    license: "Apache-2.0",
    attribution:
        "Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2",
    download_url:
        "https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/main/packages/nara-mini-1-ko-banyar.nara",
};

/// Nara Mini v1 voice — Htet Myat (M3 Speak). Pinned from Mm Cut's
/// verified catalog; size/SHA-256 match upstream SHA256SUMS and the
/// local package; HF resolve URL verified 2026-12-16.
pub const NARA_HTET_MYAT: ModelPack = ModelPack {
    id: "nara-mini-htet-myat",
    name: "Burmese AI voice — Htet Myat (Nara Mini v1)",
    purpose: "Speak text-to-speech voice",
    size_bytes: 173_127_303,
    sha256: "e8eb76f4f08e5f5863ecb0153e7bde346e54b3eb5478c37c08ce4eb0a773a919",
    license: "Apache-2.0",
    attribution:
        "Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2",
    download_url:
        "https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/main/packages/nara-mini-1-htet-myat.nara",
};

pub const CATALOG: &[ModelPack] = &[
    FREECOCO_ASR_FP16,
    FREECOCO_VOCAB,
    NARA_SHOON,
    NARA_THAZIN,
    NARA_KO_BANYAR,
    NARA_HTET_MYAT,
];

fn escape_json(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            c if (c as u32) < 0x20 => out.push_str(&format!("\\u{:04x}", c as u32)),
            c => out.push(c),
        }
    }
    out
}

/// Catalog as JSON for the Dart model manager. Hand-rolled to keep the
/// core pure-std (no serde); pinned by tests below.
pub fn catalog_json() -> String {
    let mut out = String::from("[");
    for (i, p) in CATALOG.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        out.push_str(&format!(
            "{{\"id\":\"{}\",\"name\":\"{}\",\"purpose\":\"{}\",\"sizeBytes\":{},\"sha256\":\"{}\",\"license\":\"{}\",\"attribution\":\"{}\",\"downloadUrl\":\"{}\",\"installable\":{}}}",
            escape_json(p.id),
            escape_json(p.name),
            escape_json(p.purpose),
            p.size_bytes,
            escape_json(p.sha256),
            escape_json(p.license),
            escape_json(p.attribution),
            escape_json(p.download_url),
            p.installable(),
        ));
    }
    out.push(']');
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn catalog_has_freecoco_fp16_with_final_urls() {
        assert_eq!(CATALOG.len(), 6);
        let asr = &CATALOG[0];
        assert_eq!(asr.id, "freecoco-asr-fp16");
        assert_eq!(asr.size_bytes, 39_336_215);
        assert_eq!(asr.sha256.len(), 64);
        // Final deterministic release URLs; installable only once the
        // upload is verified live (MODELS_HOSTED flip).
        assert_eq!(
            asr.download_url,
            "https://github.com/hidecard/mm-speech/releases/download/models-v1/freecoco-asr-fp16.onnx"
        );
        assert_eq!(asr.installable(), MODELS_HOSTED);
        let vocab = &CATALOG[1];
        assert!(vocab.download_url.ends_with("/freecoco-vocab.json"));
        assert_eq!(vocab.installable(), MODELS_HOSTED);
        // Nara voices: upstream HF URLs verified resolving 2026-12-16,
        // sizes/hashes pinned from Mm Cut's verified catalog.
        for voice in &CATALOG[2..] {
            assert!(voice.id.starts_with("nara-mini-"));
            assert!(voice.size_bytes > 173_000_000);
            assert_eq!(voice.sha256.len(), 64);
            assert!(voice.download_url.starts_with(
                "https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/main/packages/"
            ));
            assert!(voice.installable());
        }
        assert_eq!(CATALOG[2].id, "nara-mini-shoon");
    }

    #[test]
    fn catalog_json_is_well_formed() {
        let json = catalog_json();
        assert!(json.starts_with("[{"));
        assert!(json.ends_with("}]"));
        assert!(json.contains(&format!("\"installable\":{}", MODELS_HOSTED)));
        assert!(json.contains("0c0a365e07eac0939c0a4f996fd6e9dcdbe456e48bdee13b6c213d5f9ae22e40"));
    }
}
