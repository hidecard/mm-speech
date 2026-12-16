//! freecoco ASR engine: ONNX Runtime **in-process** (no sidecar
//! executable — the Mm Cut Android lesson), VAD-chunked at ≤10 s,
//! greedy CTC decode. The `ort` dependency is behind the `asr-ort`
//! cargo feature so plain `cargo test` never downloads native
//! binaries; app builds enable it via `rust_core/cargokit.yaml`.
//! Without the feature every entry point fails honestly instead of
//! faking a transcript.

use crate::asr::{Segment, VadConfig};

/// Model input rate (log-mel front-end is inside the ONNX graph).
pub const SAMPLE_RATE: u32 = 16_000;

/// A finished transcription: timestamped segments + joined text.
#[derive(Clone, Debug)]
pub struct Transcript {
    pub segments: Vec<Segment>,
    pub text: String,
    pub duration_ms: i64,
}

/// True when this build contains the ONNX engine.
pub fn asr_available() -> bool {
    cfg!(feature = "asr-ort")
}

#[cfg(not(feature = "asr-ort"))]
mod imp {
    use super::{Transcript, VadConfig};

    pub fn transcribe_samples(
        _model_path: &str,
        _vocab_path: &str,
        _samples: &[f32],
        _sample_rate: u32,
        _cfg: &VadConfig,
    ) -> Result<Transcript, String> {
        Err(
            "This build has no ONNX ASR engine (built without the asr-ort \
             feature). Dictate/Transcribe cannot run."
                .to_string(),
        )
    }
}

#[cfg(feature = "asr-ort")]
mod imp {
    use super::{Transcript, SAMPLE_RATE};
    use crate::asr::{self, Segment, VadConfig, Vocab};
    use crate::wav;
    use std::path::Path;
    use std::sync::{Mutex, OnceLock};

    /// Process-wide ORT environment (init once, telemetry off).
    fn environment() -> Result<&'static ort::environment::Environment, String> {
        static ENV: OnceLock<Result<ort::environment::Environment, String>> = OnceLock::new();
        ENV.get_or_init(|| {
            ort::init()
                .with_name("mm-speech-asr")
                .with_telemetry(false)
                .build()
                .map_err(|e| format!("ONNX Runtime init failed: {e}"))
        })
        .as_ref()
        .map_err(|e| e.clone())
    }

    /// Cached session keyed by model path — model load is ~1 s, dictation
    /// chunks must not pay it per chunk. `Session::run` needs `&mut`, so
    /// inference is serialized through this mutex (one ASR job at a time
    /// is also the right phone thermal behaviour).
    struct CachedSession {
        model_path: String,
        session: ort::session::Session,
        input_name: String,
    }

    fn session_slot() -> &'static Mutex<Option<CachedSession>> {
        static SLOT: OnceLock<Mutex<Option<CachedSession>>> = OnceLock::new();
        SLOT.get_or_init(|| Mutex::new(None))
    }

    /// Run the model over one chunk (≤10 s, 16 kHz mono) and return the
    /// raw per-frame token ids. The freecoco graph argmaxes internally
    /// and emits ids; f32-logits output is also accepted (argmax here)
    /// so a future export variant does not silently break decoding.
    fn run_chunk(model_path: &str, chunk: &[f32]) -> Result<Vec<i64>, String> {
        let env = environment()?;
        let mut guard = session_slot()
            .lock()
            .map_err(|_| "ASR session lock poisoned".to_string())?;
        let needs_load = guard
            .as_ref()
            .map(|c| c.model_path != model_path)
            .unwrap_or(true);
        if needs_load {
            if !Path::new(model_path).exists() {
                return Err(format!(
                    "ASR model file not found: {model_path}. \
                     Download the model pack in Models first."
                ));
            }
            let threads = std::thread::available_parallelism()
                .map(|n| n.get().min(4))
                .unwrap_or(2);
            let load_err = |e: ort::Error| format!("cannot load ASR model {model_path}: {e}");
            let builder = ort::session::Session::builder(env).map_err(load_err)?;
            let builder = builder
                .with_intra_threads(threads)
                .map_err(|e| load_err(e.into()))?;
            let builder = builder
                .with_inter_threads(1)
                .map_err(|e| load_err(e.into()))?;
            let mut builder = builder;
            let session = builder.commit_from_file(model_path).map_err(load_err)?;
            let input_name = session
                .inputs()
                .first()
                .map(|i| i.name().to_owned())
                .ok_or_else(|| "ASR model has no inputs".to_string())?;
            *guard = Some(CachedSession {
                model_path: model_path.to_string(),
                session,
                input_name,
            });
        }
        let cached = guard.as_mut().expect("session just loaded");
        let tensor = ort::value::Tensor::from_array((
            [1usize, chunk.len()],
            chunk.to_vec().into_boxed_slice(),
        ))
        .map_err(|e| format!("tensor creation failed: {e}"))?;
        let outputs = cached
            .session
            .run(ort::inputs![cached.input_name.as_str() => tensor])
            .map_err(|e| format!("ASR inference failed: {e}"))?;
        let output = &outputs[0];
        if let Ok((_shape, ids)) = output.try_extract_tensor::<i64>() {
            return Ok(ids.to_vec());
        }
        if let Ok((_shape, ids)) = output.try_extract_tensor::<i32>() {
            return Ok(ids.iter().map(|&i| i as i64).collect());
        }
        if let Ok((shape, logits)) = output.try_extract_tensor::<f32>() {
            // [1, frames, vocab] or [frames, vocab] logits.
            let dims: Vec<i64> = shape.iter().copied().collect();
            let vocab = *dims.last().unwrap_or(&0);
            if vocab <= 1 || logits.len() % (vocab as usize) != 0 {
                return Err(format!("unexpected ASR output shape {dims:?}"));
            }
            let vocab = vocab as usize;
            return Ok(logits
                .chunks_exact(vocab)
                .map(|row| {
                    row.iter()
                        .enumerate()
                        .max_by(|a, b| a.1.partial_cmp(b.1).unwrap_or(std::cmp::Ordering::Equal))
                        .map(|(i, _)| i as i64)
                        .unwrap_or(0)
                })
                .collect());
        }
        Err("ASR model output is not i64/i32 ids or f32 logits".to_string())
    }

    fn load_vocab(vocab_path: &str) -> Result<Vocab, String> {
        let json = std::fs::read_to_string(vocab_path).map_err(|e| {
            format!(
                "cannot read ASR vocabulary {vocab_path}: {e}. \
                 Download the model pack in Models first."
            )
        })?;
        asr::parse_vocab(&json)
    }

    pub fn transcribe_samples(
        model_path: &str,
        vocab_path: &str,
        samples: &[f32],
        sample_rate: u32,
        cfg: &VadConfig,
    ) -> Result<Transcript, String> {
        if samples.is_empty() {
            return Err("no audio samples to transcribe".to_string());
        }
        let vocab = load_vocab(vocab_path)?;
        let audio16k;
        let samples16k: &[f32] = if sample_rate == SAMPLE_RATE {
            samples
        } else {
            audio16k = wav::resample_linear(samples, sample_rate, SAMPLE_RATE);
            &audio16k
        };
        let duration_ms = (samples16k.len() as i64 * 1000) / SAMPLE_RATE as i64;
        let chunks = asr::vad_chunks(samples16k, SAMPLE_RATE, cfg);
        let mut segments = Vec::new();
        for (start, end) in chunks {
            let ids = run_chunk(model_path, &samples16k[start..end])?;
            let text = asr::detokenize(&asr::ctc_collapse(&ids), &vocab);
            if text.is_empty() {
                continue;
            }
            segments.push(Segment {
                start_ms: (start as i64 * 1000) / SAMPLE_RATE as i64,
                end_ms: (end as i64 * 1000) / SAMPLE_RATE as i64,
                text,
            });
        }
        let text = asr::join_segments(&segments);
        Ok(Transcript {
            segments,
            text,
            duration_ms,
        })
    }
}

/// Transcribe mono samples at any rate (resampled to 16 kHz inside).
/// VAD-chunked at ≤10 s per model pass; segment timestamps are media
/// times of each chunk.
pub fn transcribe_samples(
    model_path: &str,
    vocab_path: &str,
    samples: &[f32],
    sample_rate: u32,
) -> Result<Transcript, String> {
    imp::transcribe_samples(
        model_path,
        vocab_path,
        samples,
        sample_rate,
        &VadConfig::default(),
    )
}

/// Same as `transcribe_samples` with explicit VAD config. Used by the
/// smoke example to measure chunked vs unchunked CER on long clips;
/// the app always uses the ≤10 s defaults.
pub fn transcribe_samples_with_config(
    model_path: &str,
    vocab_path: &str,
    samples: &[f32],
    sample_rate: u32,
    cfg: &VadConfig,
) -> Result<Transcript, String> {
    imp::transcribe_samples(model_path, vocab_path, samples, sample_rate, cfg)
}

/// Transcribe a WAV file (any rate/channels; see `wav.rs`).
pub fn transcribe_wav_file(
    model_path: &str,
    vocab_path: &str,
    wav_path: &str,
) -> Result<Transcript, String> {
    let bytes =
        std::fs::read(wav_path).map_err(|e| format!("cannot read audio file {wav_path}: {e}"))?;
    let audio = crate::wav::decode_wav(&bytes)?;
    transcribe_samples(model_path, vocab_path, &audio.samples, audio.sample_rate)
}

/// Segment type re-export for the bridge layer.
pub type AsrSegment = Segment;

/// VadConfig re-export (dictate chunking uses the same defaults).
pub fn default_vad_config() -> VadConfig {
    VadConfig::default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn availability_matches_feature() {
        assert_eq!(asr_available(), cfg!(feature = "asr-ort"));
    }

    #[cfg(not(feature = "asr-ort"))]
    #[test]
    fn without_feature_fails_honestly() {
        let err = transcribe_samples("m.onnx", "v.json", &[0.0; 1600], 16000).unwrap_err();
        assert!(err.contains("no ONNX ASR engine"), "{err}");
    }
}
