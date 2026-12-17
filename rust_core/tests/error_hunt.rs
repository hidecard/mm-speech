//! v1.0.1 error hunt (Rust core): corrupt files/JSON, empty/huge
//! inputs and missing-ffmpeg paths must error honestly, never panic,
//! hang or allocate astronomically.

use mm_speech_core::asr::{parse_vocab, vad_chunks, VadConfig};
use mm_speech_core::ffmpeg::{atempo_chain, audio_tool_args, peaks_from_s16le};
use mm_speech_core::g2p::split_speech;
use mm_speech_core::mt::BpeTokenizer;
use mm_speech_core::nara::{expand_frames, parse_voice_json};
use mm_speech_core::srt::{make_srt, SrtCue};
use mm_speech_core::wav::{decode_wav, encode_wav16};

fn wav_with(fmt_format: u16, bits: u16, data: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&0u32.to_le_bytes());
    out.extend_from_slice(b"WAVE");
    out.extend_from_slice(b"fmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&fmt_format.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes()); // mono
    out.extend_from_slice(&16000u32.to_le_bytes());
    out.extend_from_slice(&32000u32.to_le_bytes());
    out.extend_from_slice(&2u16.to_le_bytes());
    out.extend_from_slice(&bits.to_le_bytes());
    out.extend_from_slice(b"data");
    out.extend_from_slice(&(data.len() as u32).to_le_bytes());
    out.extend_from_slice(data);
    out
}

#[test]
fn wav_rejects_empty_and_unsupported_even_when_empty() {
    // Empty data chunk: no audio is an error, not a silent transcript.
    assert!(decode_wav(&wav_with(1, 16, &[])).is_err());
    // Unsupported encoding with no frames must not slip through as Ok.
    assert!(decode_wav(&wav_with(6, 8, &[])).is_err());
    assert!(decode_wav(&wav_with(1, 12, &[0, 0])).is_err());
    assert!(decode_wav(&[]).is_err());
    assert!(decode_wav(b"RIFF").is_err());
}

#[test]
fn wav_float_nan_and_inf_are_sanitized() {
    let mut data = Vec::new();
    for v in [f32::NAN, f32::INFINITY, f32::NEG_INFINITY, 0.5] {
        data.extend_from_slice(&v.to_le_bytes());
    }
    let audio = decode_wav(&wav_with(3, 32, &data)).unwrap();
    assert!(audio.samples.iter().all(|s| s.is_finite()));
    assert_eq!(audio.samples[3], 0.5);
}

#[test]
fn wav_encode_survives_absurd_sample_rate() {
    let wav = encode_wav16(&[0.0, 0.5], 0);
    assert_eq!(&wav[0..4], b"RIFF");
    let wav = encode_wav16(&[0.0], u32::MAX);
    assert_eq!(&wav[0..4], b"RIFF");
}

#[test]
fn srt_negative_times_normalize_to_valid_cue() {
    let srt = make_srt(&[SrtCue {
        start_ms: -5000,
        end_ms: -1000,
        text: "early".into(),
    }]);
    assert!(srt.contains("00:00:00,000 --> 00:00:00,001"), "{srt}");
}

#[test]
fn vad_invalid_config_does_not_panic_or_hang() {
    let samples = vec![0.5f32; 16000 * 5];
    // min > max used to underflow `end - cursor` and panic.
    let cfg = VadConfig {
        max_chunk_s: 0.1,
        min_chunk_s: 60.0,
        merge_gap_s: f32::NAN,
        pad_s: -1.0,
    };
    let chunks = vad_chunks(&samples, 16000, &cfg);
    assert!(!chunks.is_empty());
    for (s, e) in chunks {
        assert!(e > s && e <= samples.len());
    }
    let cfg = VadConfig {
        max_chunk_s: f32::NAN,
        min_chunk_s: f32::INFINITY,
        merge_gap_s: 0.0,
        pad_s: 0.0,
    };
    assert!(!vad_chunks(&samples, 16000, &cfg).is_empty());
    assert!(vad_chunks(&[], 16000, &VadConfig::default()).is_empty());
    assert!(vad_chunks(&samples, 0, &VadConfig::default()).is_empty());
}

#[test]
fn vocab_rejects_trailing_garbage_and_duplicate_ids() {
    assert!(parse_vocab(r#"{"a":0} GARBAGE"#).is_err());
    assert!(parse_vocab(r#"{"a":0,"b":0}"#).is_err());
    assert!(parse_vocab(r#"{"a":0,"a":1}"#).is_err());
    assert!(parse_vocab(r#"{"a":-1}"#).is_err());
    assert!(parse_vocab("").is_err());
    assert!(parse_vocab("{}").is_err());
}

#[test]
fn ffmpeg_peaks_zero_buckets_and_atempo_non_finite() {
    assert!(peaks_from_s16le(&[0, 0x40, 0, 0x40], 0).is_empty());
    assert_eq!(atempo_chain(f64::NAN), "atempo=1.000");
    assert_eq!(atempo_chain(f64::INFINITY), "atempo=1.000");
    assert_eq!(atempo_chain(0.0), "atempo=0.5,atempo=0.500");
}

#[test]
fn ffmpeg_audio_tool_args_validate_values() {
    let inp = vec!["a.wav".to_string()];
    // Split pattern without %d would overwrite one file per segment.
    assert!(audio_tool_args("split", &inp, "part.wav", "pcm_s16le", 0, 0, 60.0).is_err());
    assert!(audio_tool_args("split", &inp, "part-%03d.wav", "pcm_s16le", 0, 0, 60.0).is_ok());
    // Absurd volume / split values are clamped or rejected, not
    // passed through to ffmpeg verbatim.
    let vol = audio_tool_args("volume", &inp, "o.wav", "pcm_s16le", 0, 0, 1e9).unwrap();
    assert!(!vol.iter().any(|a| a.contains("1000000000")), "{vol:?}");
    assert!(audio_tool_args("trim", &inp, "", "pcm_s16le", 0, 0, 0.0).is_err());
    assert!(audio_tool_args("trim", &["".into()], "o.wav", "pcm_s16le", 0, 0, 0.0).is_err());
}

#[test]
fn ffmpeg_extract_refuses_output_equal_input() {
    let dir = std::env::temp_dir().join("mm_speech_error_hunt_ffmpeg");
    std::fs::create_dir_all(&dir).unwrap();
    let input = dir.join("in.mp4");
    std::fs::write(&input, b"fake").unwrap();
    let input_s = input.to_string_lossy().to_string();
    let err = mm_speech_core::ffmpeg::extract_audio(
        std::path::Path::new("/nonexistent/ffmpeg"),
        &input_s,
        &input_s,
    )
    .unwrap_err();
    assert!(err.contains("differ"), "{err}");
    // Missing ffmpeg is an honest error, not a panic.
    let out = dir.join("out.wav").to_string_lossy().to_string();
    assert!(mm_speech_core::ffmpeg::extract_audio(
        std::path::Path::new("/nonexistent/ffmpeg"),
        &input_s,
        &out,
    )
    .is_err());
}

#[test]
fn nara_voice_json_rejects_absurd_values_and_trailing_garbage() {
    let style = vec!["0.5"; 256].join(",");
    let good = format!(
        r#"{{"voice":"x","sample_rate":24000,"centers":[10],"styles":[[{style}]],"vocab":{{"a":1}}}}"#
    );
    assert!(parse_voice_json(&good).is_ok());
    assert!(parse_voice_json(&format!("{good} GARBAGE")).is_err());
    let bad_rate = good.replace("24000", "1e30");
    assert!(parse_voice_json(&bad_rate).is_err());
    let bad_style = good.replace("0.5", "1e999");
    assert!(parse_voice_json(&bad_style).is_err());
    let bad_vocab = good.replace("\"a\":1", "\"a\":-5");
    assert!(parse_voice_json(&bad_vocab).is_err());
}

#[test]
fn nara_expand_frames_rejects_absurd_durations() {
    // Sum of repeats must be checked before allocation (overflow
    // used to bypass the cap in release / panic in debug).
    let frames = vec![0.0f32; 3];
    assert!(expand_frames(&frames, 1, &[1e30, 1e30, 1e30]).is_err());
    assert!(expand_frames(&frames, 1, &[f32::NAN, 1.0, 1.0]).is_ok());
    assert!(expand_frames(&[], 0, &[]).is_err());
}

#[test]
fn mt_tokenizer_rejects_corrupt_json_shapes() {
    assert!(BpeTokenizer::from_json("not json").is_err());
    assert!(BpeTokenizer::from_json(r#"{"model":{"vocab":{"a":1}}} GARBAGE"#).is_err());
    assert!(BpeTokenizer::from_json(r#"{"model":{"vocab":{"a":-1}}}"#).is_err());
    assert!(BpeTokenizer::from_json(r#"{"model":{"vocab":{"a":1.5}}}"#).is_err());
    // Invalid surrogate pair must not panic (u32 underflow).
    assert!(
        BpeTokenizer::from_json("{\"model\":{\"vocab\":{\"\\ud800\\u0041\":1}}}").is_err()
            || BpeTokenizer::from_json("{\"model\":{\"vocab\":{\"\\ud800\\u0041\":1}}}").is_ok()
    );
}

#[test]
fn deep_nesting_json_is_error_not_stack_overflow() {
    let deep = "[".repeat(100_000);
    assert!(parse_voice_json(&deep).is_err());
    assert!(BpeTokenizer::from_json(&deep).is_err());
}

#[test]
fn split_speech_zero_limit_terminates() {
    let pieces = split_speech("မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။", 0);
    assert!(!pieces.is_empty());
    assert!(split_speech("", 200).is_empty());
    assert!(split_speech("   ", 200).is_empty());
}
