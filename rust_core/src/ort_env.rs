//! The single process-wide ONNX Runtime environment.
//!
//! ONNX Runtime allows exactly ONE environment per process: a second
//! `ort::init()...build()` fails with "only one environment is
//! allowed per process". ASR (`engine.rs`) and TTS (`tts.rs`) each
//! used to own a private `OnceLock` environment, so whichever engine
//! ran second in a session (e.g. Speak, then Dictate) died on init.
//! Both engines now share this one environment; per-engine session
//! builders/caches stay per-engine, which ORT allows.

use std::sync::OnceLock;

/// The shared ORT environment, initialized once (telemetry off).
/// Every engine in this crate must build its sessions on this
/// environment — never call `ort::init()` anywhere else.
pub fn environment() -> Result<&'static ort::environment::Environment, String> {
    static ENV: OnceLock<Result<ort::environment::Environment, String>> = OnceLock::new();
    ENV.get_or_init(|| {
        ort::init()
            .with_name("mm-speech")
            .with_telemetry(false)
            .build()
            .map_err(|e| format!("ONNX Runtime init failed: {e}"))
    })
    .as_ref()
    .map_err(|e| e.clone())
}

#[cfg(test)]
mod tests {
    use super::environment;

    /// Regression for the v0.3.1 phone bug: Speak (TTS) worked, then
    /// Dictate (ASR) failed with "only one environment is allowed per
    /// process" because each engine built its own ORT environment.
    /// The shared accessor must hand back the SAME environment on
    /// every call, so both engines can init in one process. Needs no
    /// model files — environment init only.
    #[test]
    fn environment_is_singleton_across_calls() {
        let first = environment().expect("first environment() call must succeed");
        let second = environment().expect("second environment() call must succeed");
        assert!(
            std::ptr::eq(first, second),
            "environment() must return the same process-wide environment"
        );
    }

    /// Both engines in one process, real models — the exact phone
    /// sequence that failed (Speak first, then Dictate), plus the
    /// reverse order. Run manually:
    /// MM_SPEECH_NARA_PACKAGE=~/workspace/mm-cut-models/nara-mini-1-shoon.nara \
    /// MM_SPEECH_ASR_MODEL=~/workspace/mm-speech-models/freecoco-asr-fp16.onnx \
    /// MM_SPEECH_ASR_VOCAB=~/workspace/mm-speech-models/freecoco-vocab.json \
    /// cargo test --features asr-ort both_engines -- --ignored --nocapture
    #[test]
    #[ignore]
    fn both_engines_one_process_smoke() {
        let package = std::env::var("MM_SPEECH_NARA_PACKAGE")
            .expect("set MM_SPEECH_NARA_PACKAGE to a .nara file");
        let model =
            std::env::var("MM_SPEECH_ASR_MODEL").expect("set MM_SPEECH_ASR_MODEL to the ASR .onnx");
        let vocab = std::env::var("MM_SPEECH_ASR_VOCAB")
            .expect("set MM_SPEECH_ASR_VOCAB to the ASR vocab .json");

        // 1) Speak first (this order failed on the phone).
        let out = std::env::temp_dir().join("mm-speech-both-engines-smoke.wav");
        let synth = crate::tts::synthesize_to_wav(
            &package,
            "မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။",
            1.0,
            out.to_str().unwrap(),
        )
        .expect("TTS synthesis must succeed");
        assert!(synth.duration_ms > 0, "TTS produced no audio");

        // 2) Then Dictate on the synthesized WAV: the ASR engine must
        //    init in the same process (shared environment) and
        //    transcribe without the double-environment error.
        let bytes = std::fs::read(&out).unwrap();
        let audio = crate::wav::decode_wav(&bytes).unwrap();
        let transcript =
            crate::engine::transcribe_samples(&model, &vocab, &audio.samples, audio.sample_rate)
                .expect("ASR after TTS in one process must succeed");
        println!(
            "both-engines smoke: TTS {} ms @ {} Hz, ASR {} ms text={:?}",
            synth.duration_ms, synth.sample_rate, transcript.duration_ms, transcript.text
        );
        assert!(transcript.duration_ms > 0);

        // 3) And Speak again after ASR (cached sessions both ways).
        let synth2 =
            crate::tts::synthesize_to_wav(&package, "ကျေးဇူးတင်ပါတယ်။", 1.0, out.to_str().unwrap())
                .expect("TTS after ASR in one process must succeed");
        assert!(synth2.duration_ms > 0, "second TTS produced no audio");
    }
}
