//! Local ASR smoke: transcribe a real WAV with the real model and
//! score CER against a reference. Not shipped in the app; models and
//! test audio never enter git.
//!
//! Usage:
//!   cargo run --features asr-ort --example asr_smoke -- \
//!     <model.onnx> <vocab.json> <clip.wav> [reference text]
//!   ... --unchunked   (single model pass, for chunking comparison)

use mm_speech_core::asr::{cer, VadConfig};
use mm_speech_core::engine;
use mm_speech_core::wav;
use std::time::Instant;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let unchunked = args.iter().any(|a| a == "--unchunked");
    let positional: Vec<&String> = args
        .iter()
        .skip(1)
        .filter(|a| !a.starts_with("--"))
        .collect();
    if positional.len() < 3 {
        eprintln!(
            "usage: asr_smoke <model.onnx> <vocab.json> <clip.wav> [reference] [--unchunked]"
        );
        std::process::exit(2);
    }
    let (model, vocab, clip) = (positional[0], positional[1], positional[2]);
    let reference = positional.get(3).map(|s| s.as_str()).unwrap_or("");

    let bytes = std::fs::read(clip).expect("read clip");
    let audio = wav::decode_wav(&bytes).expect("decode wav");
    let seconds = audio.samples.len() as f32 / audio.sample_rate as f32;
    let cfg = if unchunked {
        // True single pass: bridge every silence, never split.
        VadConfig {
            max_chunk_s: 3600.0,
            merge_gap_s: 3600.0,
            pad_s: 0.0,
            ..VadConfig::default()
        }
    } else {
        // Optional tuning knobs for chunking experiments.
        let env_f32 = |name: &str, default: f32| {
            std::env::var(name)
                .ok()
                .and_then(|v| v.parse().ok())
                .unwrap_or(default)
        };
        let d = VadConfig::default();
        VadConfig {
            max_chunk_s: env_f32("MM_VAD_MAX", d.max_chunk_s),
            merge_gap_s: env_f32("MM_VAD_GAP", d.merge_gap_s),
            pad_s: env_f32("MM_VAD_PAD", d.pad_s),
            ..d
        }
    };
    let t0 = Instant::now();
    let transcript = engine::transcribe_samples_with_config(
        model,
        vocab,
        &audio.samples,
        audio.sample_rate,
        &cfg,
    )
    .expect("transcribe");
    let elapsed = t0.elapsed().as_secs_f32();
    println!(
        "clip={clip} seconds={seconds:.2} mode={} segments={} infer_s={elapsed:.2} rtf={:.3}",
        if unchunked {
            "unchunked"
        } else {
            "vad-chunked"
        },
        transcript.segments.len(),
        elapsed / seconds
    );
    for seg in &transcript.segments {
        println!("[{:>6}..{:>6} ms] {}", seg.start_ms, seg.end_ms, seg.text);
    }
    println!("hyp: {}", transcript.text);
    if !reference.is_empty() {
        println!("ref: {reference}");
        println!("CER: {:.4}", cer(reference, &transcript.text));
    }
}
