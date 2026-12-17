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
    /// Per-pack version, bumped only when the pack's bytes change.
    pub version: u32,
    /// Human version label shown in the Models screen.
    pub version_label: &'static str,
    /// App feature that can run this pack.
    pub engine: &'static str,
    /// Minimum app version that can run this pack.
    pub min_app_version: &'static str,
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
    version: 1,
    version_label: "models-v1",
    engine: "freecoco",
    min_app_version: "0.2.0",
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
    version: 1,
    version_label: "models-v1",
    engine: "freecoco",
    min_app_version: "0.2.0",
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
    version: 1,
    version_label: "Nara Mini v1",
    engine: "nara",
    min_app_version: "0.3.0",
    name: "Burmese AI voice — Shoon (Nara Mini v1)",
    purpose: "Speak text-to-speech voice",
    size_bytes: 173_121_142,
    sha256: "e31d74e809b4129d976c261105a8f9faa7c4cf772738c66f34d0e9cd0e978ce4",
    license: "Apache-2.0",
    attribution:
        "Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2",
    download_url:
        "https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/nara-mini-1-shoon.nara",
};

/// Nara Mini v1 voice — Thazin (M3 Speak). Pinned from Mm Cut's
/// verified catalog; size/SHA-256 match upstream SHA256SUMS and the
/// local package; HF resolve URL verified 2026-12-16.
pub const NARA_THAZIN: ModelPack = ModelPack {
    id: "nara-mini-thazin",
    version: 1,
    version_label: "Nara Mini v1",
    engine: "nara",
    min_app_version: "0.3.0",
    name: "Burmese AI voice — Thazin (Nara Mini v1)",
    purpose: "Speak text-to-speech voice",
    size_bytes: 173_128_771,
    sha256: "7a5ebd0fada86a1c603d644a1964b41602593a59d337ab2b5380fc26225854ea",
    license: "Apache-2.0",
    attribution:
        "Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2",
    download_url:
        "https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/nara-mini-1-thazin.nara",
};

/// Nara Mini v1 voice — Ko Banyar (M3 Speak). Pinned from Mm Cut's
/// verified catalog; size/SHA-256 match upstream SHA256SUMS and the
/// local package; HF resolve URL verified 2026-12-16.
pub const NARA_KO_BANYAR: ModelPack = ModelPack {
    id: "nara-mini-ko-banyar",
    version: 1,
    version_label: "Nara Mini v1",
    engine: "nara",
    min_app_version: "0.3.0",
    name: "Burmese AI voice — Ko Banyar (Nara Mini v1)",
    purpose: "Speak text-to-speech voice",
    size_bytes: 173_125_747,
    sha256: "dbddc4d0f17787ac4f29806d0c0a05317bc1560acaaf23f5fd56a25e65b31f73",
    license: "Apache-2.0",
    attribution:
        "Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2",
    download_url:
        "https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/nara-mini-1-ko-banyar.nara",
};

/// Nara Mini v1 voice — Htet Myat (M3 Speak). Pinned from Mm Cut's
/// verified catalog; size/SHA-256 match upstream SHA256SUMS and the
/// local package; HF resolve URL verified 2026-12-16.
pub const NARA_HTET_MYAT: ModelPack = ModelPack {
    id: "nara-mini-htet-myat",
    version: 1,
    version_label: "Nara Mini v1",
    engine: "nara",
    min_app_version: "0.3.0",
    name: "Burmese AI voice — Htet Myat (Nara Mini v1)",
    purpose: "Speak text-to-speech voice",
    size_bytes: 173_127_303,
    sha256: "e8eb76f4f08e5f5863ecb0153e7bde346e54b3eb5478c37c08ce4eb0a773a919",
    license: "Apache-2.0",
    attribution:
        "Nara Mini v1 by Nara contributors (YeeNyunn/nara-mini-v1), Apache-2.0; adapted from Kokoro, voices developed using VoxCPM2",
    download_url:
        "https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/nara-mini-1-htet-myat.nara",
};

/// Whisper-base int8 encoder (other-language Transcribe, v0.6.0).
/// Licence verified 2026-12-17 (docs/MODEL-UPDATES.md section 1):
/// both the openai/whisper-base card and the onnx-community export
/// card declare Apache-2.0; the earlier MIT claim was not verified
/// from any card and is removed. Pinned revision 27a07b4b;
/// size/SHA-256 verified from the downloaded file 2026-12-17.
pub const WHISPER_BASE_ENCODER: ModelPack = ModelPack {
    id: "whisper-base-encoder",
    version: 1,
    version_label: "Whisper base int8 · pinned revision",
    engine: "whisper",
    min_app_version: "0.6.0",
    name: "Other-language speech recognition — Whisper base encoder (int8)",
    purpose: "Transcribe English/Chinese/Japanese/Korean/Thai audio/video",
    size_bytes: 23_201_314,
    sha256: "5862993336bf33acd23736071aae2b32261d3b1b2f37780194460d4ef974dd46",
    license: "Apache-2.0 (weights and ONNX export, both cards verified)",
    attribution:
        "Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community (Apache-2.0 card)",
    download_url:
        "https://huggingface.co/onnx-community/whisper-base/resolve/27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c/onnx/encoder_model_quantized.onnx",
};

/// Whisper-base int8 merged decoder (KV cache), same pin as encoder.
pub const WHISPER_BASE_DECODER: ModelPack = ModelPack {
    id: "whisper-base-decoder",
    version: 1,
    version_label: "Whisper base int8 · pinned revision",
    engine: "whisper",
    min_app_version: "0.6.0",
    name: "Other-language speech recognition — Whisper base decoder (int8)",
    purpose: "Transcribe English/Chinese/Japanese/Korean/Thai audio/video",
    size_bytes: 53_693_315,
    sha256: "fa3ef9902734ce5ae6f9ef2bdb2ba9a6c4b5785b09f4f420ce036573dc9d090b",
    license: "Apache-2.0 (weights and ONNX export, both cards verified)",
    attribution:
        "Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community (Apache-2.0 card)",
    download_url:
        "https://huggingface.co/onnx-community/whisper-base/resolve/27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c/onnx/decoder_model_merged_quantized.onnx",
};

/// Whisper multilingual vocabulary (GPT-2 BPE pieces), same pin.
pub const WHISPER_VOCAB: ModelPack = ModelPack {
    id: "whisper-vocab",
    version: 1,
    version_label: "Whisper vocabulary · shared by tiny, base and small",
    engine: "whisper",
    min_app_version: "0.6.0",
    name: "Whisper multilingual vocabulary",
    purpose: "Decoding vocabulary for other-language transcription",
    size_bytes: 1_036_584,
    sha256: "50d6a919f0a0601d56a04eb583c780d18553aa388254ba3158eb6a00f13e2c1a",
    license: "Apache-2.0 (weights and ONNX export, both cards verified)",
    attribution:
        "Whisper by OpenAI (Apache-2.0 model card), ONNX export by onnx-community (Apache-2.0 card)",
    download_url:
        "https://huggingface.co/onnx-community/whisper-base/resolve/27a07b4b52b3a4c5886134bb4320e93e1a4bbc7c/vocab.json",
};

/// Whisper-small int8 encoder (quality pack, v0.11.0). Pinned HF
/// revision 36050c46d777d46dc4b5f43f6d90574fc38f8732; size/SHA-256
/// verified 2026-12-17 via HF LFS metadata (docs/MODEL-UPDATES.md
/// section 1). Shares WHISPER_VOCAB (byte-identical vocab.json).
/// Licence stated exactly: openai/whisper-small card is Apache-2.0;
/// the onnx-community export repo states no licence of its own.
/// Phone speed/RAM and accuracy gain unverified; not for Burmese.
pub const WHISPER_SMALL_ENCODER: ModelPack = ModelPack {
    id: "whisper-small-encoder",
    version: 1,
    version_label: "Whisper small int8 · pinned revision",
    engine: "whisper",
    min_app_version: "0.11.0",
    name: "Other-language speech recognition, quality — Whisper small encoder (int8)",
    purpose: "Transcribe English/Chinese/Japanese/Korean/Thai audio/video, higher accuracy than base (expected, not yet measured)",
    size_bytes: 92_326_160,
    sha256: "a43a83f3c5361cd591cfa7c36f14b43cf7cb22f47a415cc14a8d557be800fa92",
    license: "Apache-2.0 (weights; ONNX export repo states no licence)",
    attribution:
        "Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community (export repo states no licence of its own)",
    download_url:
        "https://huggingface.co/onnx-community/whisper-small/resolve/36050c46d777d46dc4b5f43f6d90574fc38f8732/onnx/encoder_model_quantized.onnx",
};

/// Whisper-small int8 merged decoder (KV cache), same pin as encoder.
pub const WHISPER_SMALL_DECODER: ModelPack = ModelPack {
    id: "whisper-small-decoder",
    version: 1,
    version_label: "Whisper small int8 · pinned revision",
    engine: "whisper",
    min_app_version: "0.11.0",
    name: "Other-language speech recognition, quality — Whisper small decoder (int8)",
    purpose: "Transcribe English/Chinese/Japanese/Korean/Thai audio/video, higher accuracy than base (expected, not yet measured)",
    size_bytes: 156_750_845,
    sha256: "ec07c3cbb64172c39791e26ee870a65ac22b458c36722bfe2776b3dbf741e0c9",
    license: "Apache-2.0 (weights; ONNX export repo states no licence)",
    attribution:
        "Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community (export repo states no licence of its own)",
    download_url:
        "https://huggingface.co/onnx-community/whisper-small/resolve/36050c46d777d46dc4b5f43f6d90574fc38f8732/onnx/decoder_model_merged_quantized.onnx",
};

/// Whisper-tiny int8 encoder (fast pack, v1.0.1). Pinned HF revision
/// ff4177021cc41f7db950912b73ea4fdf7d01d8e7; size/SHA-256 verified
/// 2026-12-17 (docs/MODEL-UPDATES.md section 4). Shares WHISPER_VOCAB.
/// Fastest/smallest, lower accuracy than base; not for Burmese.
/// Licence stated exactly as small.
pub const WHISPER_TINY_ENCODER: ModelPack = ModelPack {
    id: "whisper-tiny-encoder",
    version: 1,
    version_label: "Whisper tiny int8 · pinned revision",
    engine: "whisper",
    min_app_version: "1.0.1",
    name: "Other-language speech recognition, fast — Whisper tiny encoder (int8)",
    purpose: "Transcribe English/Chinese/Japanese/Korean/Thai audio/video, fastest, lower accuracy than base",
    size_bytes: 10_124_990,
    sha256: "2af4a414ca47aa30f61246017e5fe82b0a8d229281d1255ba666a2a7f6b84d19",
    license: "Apache-2.0 (weights; ONNX export repo states no licence)",
    attribution:
        "Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community (export repo states no licence of its own)",
    download_url:
        "https://huggingface.co/onnx-community/whisper-tiny/resolve/ff4177021cc41f7db950912b73ea4fdf7d01d8e7/onnx/encoder_model_quantized.onnx",
};

/// Whisper-tiny int8 merged decoder (KV cache), same pin as encoder.
pub const WHISPER_TINY_DECODER: ModelPack = ModelPack {
    id: "whisper-tiny-decoder",
    version: 1,
    version_label: "Whisper tiny int8 · pinned revision",
    engine: "whisper",
    min_app_version: "1.0.1",
    name: "Other-language speech recognition, fast — Whisper tiny decoder (int8)",
    purpose: "Transcribe English/Chinese/Japanese/Korean/Thai audio/video, fastest, lower accuracy than base",
    size_bytes: 30_719_241,
    sha256: "25e807a962b6349356d0ea5d0dfe530b7e5bf0e2a484aeca0359d03143faddd3",
    license: "Apache-2.0 (weights; ONNX export repo states no licence)",
    attribution:
        "Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community (export repo states no licence of its own)",
    download_url:
        "https://huggingface.co/onnx-community/whisper-tiny/resolve/ff4177021cc41f7db950912b73ea4fdf7d01d8e7/onnx/decoder_model_merged_quantized.onnx",
};

/// SMaLL-100 int8 encoder (translate into Myanmar, v0.6.0). MIT
/// upstream (alirezamsh/small100) and MIT ONNX export
/// (casawolice/small100-onnx), pinned revision 5c2c73ac; size/SHA-256
/// verified from the downloaded file 2026-12-17. NLLB was rejected
/// (CC BY-NC); expect gist-level Burmese.
pub const SMALL100_ENCODER: ModelPack = ModelPack {
    id: "small100-encoder",
    version: 1,
    version_label: "SMaLL-100 int8 · pinned revision",
    engine: "small100",
    min_app_version: "0.6.0",
    name: "Translate to Myanmar — SMaLL-100 encoder (int8)",
    purpose: "Translate other-language transcripts/subtitles into Myanmar",
    size_bytes: 287_317_499,
    sha256: "a130f553106646e56c1908094074f354353c45d86b3e8d222b037784035e6dcd",
    license: "MIT",
    attribution:
        "SMaLL-100 by Alireza Mohammadshahi et al. (MIT), int8 ONNX export by casawolice (MIT)",
    download_url:
        "https://huggingface.co/casawolice/small100-onnx/resolve/5c2c73ac70bee9c58f5a7ac5e84a36bee25db8ee/onnx/encoder_model.onnx",
};

/// SMaLL-100 int8 merged decoder (KV cache), same pin as encoder.
pub const SMALL100_DECODER: ModelPack = ModelPack {
    id: "small100-decoder",
    version: 1,
    version_label: "SMaLL-100 int8 · pinned revision",
    engine: "small100",
    min_app_version: "0.6.0",
    name: "Translate to Myanmar — SMaLL-100 decoder (int8)",
    purpose: "Translate other-language transcripts/subtitles into Myanmar",
    size_bytes: 321_741_340,
    sha256: "f966ce4f1f484c2307dc007ef0beadc3a1651220c1ff9b33ea8dddbce468a4b0",
    license: "MIT",
    attribution:
        "SMaLL-100 by Alireza Mohammadshahi et al. (MIT), int8 ONNX export by casawolice (MIT)",
    download_url:
        "https://huggingface.co/casawolice/small100-onnx/resolve/5c2c73ac70bee9c58f5a7ac5e84a36bee25db8ee/onnx/decoder_model_merged.onnx",
};

/// SMaLL-100 SentencePiece-BPE tokenizer, same pin.
pub const SMALL100_TOKENIZER: ModelPack = ModelPack {
    id: "small100-tokenizer",
    version: 1,
    version_label: "SMaLL-100 int8 · pinned revision",
    engine: "small100",
    min_app_version: "0.6.0",
    name: "SMaLL-100 tokenizer",
    purpose: "Tokenization for translation into Myanmar",
    size_bytes: 5_807_639,
    sha256: "e4fb8024a6278640a0e4a2f813e4ed4e0b531cadb12a54e10283a2ed5faf6bf3",
    license: "MIT",
    attribution:
        "SMaLL-100 by Alireza Mohammadshahi et al. (MIT), ONNX export by casawolice (MIT)",
    download_url:
        "https://huggingface.co/casawolice/small100-onnx/resolve/5c2c73ac70bee9c58f5a7ac5e84a36bee25db8ee/tokenizer.json",
};

pub const CATALOG: &[ModelPack] = &[
    FREECOCO_ASR_FP16,
    FREECOCO_VOCAB,
    NARA_SHOON,
    NARA_THAZIN,
    NARA_KO_BANYAR,
    NARA_HTET_MYAT,
    WHISPER_BASE_ENCODER,
    WHISPER_BASE_DECODER,
    WHISPER_VOCAB,
    WHISPER_SMALL_ENCODER,
    WHISPER_SMALL_DECODER,
    WHISPER_TINY_ENCODER,
    WHISPER_TINY_DECODER,
    SMALL100_ENCODER,
    SMALL100_DECODER,
    SMALL100_TOKENIZER,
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
            "{{\"id\":\"{}\",\"version\":{},\"versionLabel\":\"{}\",\"engine\":\"{}\",\"minAppVersion\":\"{}\",\"name\":\"{}\",\"purpose\":\"{}\",\"sizeBytes\":{},\"sha256\":\"{}\",\"license\":\"{}\",\"attribution\":\"{}\",\"downloadUrl\":\"{}\",\"installable\":{}}}",
            escape_json(p.id),
            p.version,
            escape_json(p.version_label),
            escape_json(p.engine),
            escape_json(p.min_app_version),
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
        assert_eq!(CATALOG.len(), 16);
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
        for voice in &CATALOG[2..6] {
            assert!(voice.id.starts_with("nara-mini-"));
            assert!(voice.size_bytes > 173_000_000);
            assert_eq!(voice.sha256.len(), 64);
            assert!(voice.download_url.starts_with(
                "https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/"
            ));
            assert!(voice.installable());
        }
        assert_eq!(CATALOG[2].id, "nara-mini-shoon");
        // Whisper-base + SMaLL-100 packs (v0.6.0): pinned HF
        // revisions, sizes/hashes verified from downloaded files
        // 2026-12-17. Totals: Whisper base 77.9 MB, SMaLL-100
        // 614.9 MB. Whisper-small quality packs (v0.11.0) verified
        // via HF LFS metadata: 249,077,005 B new download, sharing
        // whisper-vocab (250,113,589 B with vocab).
        let whisper_total: u64 = CATALOG[6..9].iter().map(|p| p.size_bytes).sum();
        assert_eq!(whisper_total, 77_931_213);
        let small_new: u64 = CATALOG[9..11].iter().map(|p| p.size_bytes).sum();
        assert_eq!(small_new, 249_077_005);
        assert_eq!(small_new + CATALOG[8].size_bytes, 250_113_589);
        let tiny_new: u64 = CATALOG[11..13].iter().map(|p| p.size_bytes).sum();
        assert_eq!(tiny_new, 40_844_231);
        assert_eq!(tiny_new + CATALOG[8].size_bytes, 41_880_815);
        let small100_total: u64 = CATALOG[13..16].iter().map(|p| p.size_bytes).sum();
        assert_eq!(small100_total, 614_866_478);
        for pack in &CATALOG[6..] {
            assert_eq!(pack.sha256.len(), 64, "{}", pack.id);
            assert!(pack.download_url.starts_with("https://huggingface.co/"));
            assert!(pack.installable(), "{}", pack.id);
            assert_eq!(pack.version, 1, "{}", pack.id);
            assert!(!pack.engine.is_empty(), "{}", pack.id);
            assert!(!pack.min_app_version.is_empty(), "{}", pack.id);
        }
        assert_eq!(CATALOG[6].id, "whisper-base-encoder");
        assert_eq!(CATALOG[9].id, "whisper-small-encoder");
        assert_eq!(CATALOG[9].min_app_version, "0.11.0");
        assert!(CATALOG[9].license.contains("states no licence"));
        assert!(CATALOG[6].license.starts_with("Apache-2.0"));
        assert_eq!(CATALOG[11].id, "whisper-tiny-encoder");
        assert_eq!(CATALOG[11].min_app_version, "1.0.1");
        assert_eq!(CATALOG[13].id, "small100-encoder");
        assert_eq!(CATALOG[13].license, "MIT");
    }

    #[test]
    fn catalog_json_is_well_formed() {
        let json = catalog_json();
        assert!(json.starts_with("[{"));
        assert!(json.ends_with("}]"));
        assert!(json.contains(&format!("\"installable\":{}", MODELS_HOSTED)));
        assert!(json.contains("0c0a365e07eac0939c0a4f996fd6e9dcdbe456e48bdee13b6c213d5f9ae22e40"));
        assert!(json.contains("\"version\":1"));
        assert!(json.contains("\"engine\":\"whisper\""));
        assert!(json.contains("\"minAppVersion\":\"0.11.0\""));
        assert!(json.contains("whisper-small-encoder"));
        assert!(json.contains("whisper-tiny-encoder"));
    }
}
