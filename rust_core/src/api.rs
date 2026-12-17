//! flutter_rust_bridge surface. Everything Dart can call lives here;
//! keep it small and real — no placeholder AI results.

use crate::catalog;
use crate::engine;
use crate::ffmpeg;
use crate::mt;
use crate::sha256;
use crate::srt::{self, SrtCue};
use crate::tts;
use crate::whisper;

/// Rust core version, for the About/status line and bridge round-trip check.
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

/// Model catalog JSON (see catalog.rs). Packs report
/// `installable: false` until the models-v1 assets are verified live.
pub fn model_catalog_json() -> String {
    catalog::catalog_json()
}

/// SHA-256 of `data` as lowercase hex — model pack verification.
pub fn sha256_hex(data: Vec<u8>) -> String {
    sha256::sha256_hex(&data)
}

/// True when this build contains the in-process ONNX ASR engine.
pub fn asr_available() -> bool {
    engine::asr_available()
}

/// One transcribed segment crossing the bridge.
pub struct BridgeSegment {
    pub start_ms: i64,
    pub end_ms: i64,
    pub text: String,
}

/// A finished transcription crossing the bridge.
pub struct BridgeTranscript {
    pub segments: Vec<BridgeSegment>,
    pub text: String,
    pub duration_ms: i64,
}

fn bridge_transcript(t: engine::Transcript) -> BridgeTranscript {
    BridgeTranscript {
        segments: t
            .segments
            .into_iter()
            .map(|s| BridgeSegment {
                start_ms: s.start_ms,
                end_ms: s.end_ms,
                text: s.text,
            })
            .collect(),
        text: t.text,
        duration_ms: t.duration_ms,
    }
}

/// Transcribe mono samples (Dictate mic chunks / decoded audio).
/// `model_path`/`vocab_path` are absolute paths in the app files dir.
pub fn transcribe_samples(
    model_path: String,
    vocab_path: String,
    samples: Vec<f32>,
    sample_rate: u32,
) -> Result<BridgeTranscript, String> {
    engine::transcribe_samples(&model_path, &vocab_path, &samples, sample_rate)
        .map(bridge_transcript)
}

/// Transcribe a WAV file (any rate/channels). Compressed audio/video
/// goes through `extract_audio` first.
pub fn transcribe_wav_file(
    model_path: String,
    vocab_path: String,
    wav_path: String,
) -> Result<BridgeTranscript, String> {
    engine::transcribe_wav_file(&model_path, &vocab_path, &wav_path).map(bridge_transcript)
}

/// A finished other-language transcription crossing the bridge.
pub struct BridgeWhisperTranscript {
    pub segments: Vec<BridgeSegment>,
    pub text: String,
    pub duration_ms: i64,
    /// Detected/forced language code (en/zh/ja/ko/th/other).
    pub language: String,
}

/// Transcribe a WAV file in another language with Whisper-base
/// (`language`: en/zh/ja/ko/th or `auto`). Burmese stays on
/// `transcribe_wav_file` (freecoco).
pub fn transcribe_whisper_wav_file(
    encoder_path: String,
    decoder_path: String,
    vocab_path: String,
    wav_path: String,
    language: String,
) -> Result<BridgeWhisperTranscript, String> {
    let t = whisper::transcribe_wav_file(
        &encoder_path,
        &decoder_path,
        &vocab_path,
        &wav_path,
        &language,
    )?;
    Ok(BridgeWhisperTranscript {
        segments: t
            .segments
            .into_iter()
            .map(|s| BridgeSegment {
                start_ms: s.start_ms,
                end_ms: s.end_ms,
                text: s.text,
            })
            .collect(),
        text: t.text,
        duration_ms: t.duration_ms,
        language: t.language,
    })
}

/// Translate `text` into Myanmar with SMaLL-100 (gist-level; the UI
/// labels it as such).
pub fn translate_to_myanmar(
    encoder_path: String,
    decoder_path: String,
    tokenizer_path: String,
    text: String,
) -> Result<String, String> {
    mt::translate_to_myanmar(&encoder_path, &decoder_path, &tokenizer_path, &text)
}

/// Locate FFmpeg for compressed-format extraction / burn-in.
/// Returns the absolute path, or an empty string when none is found
/// (the UI must say so honestly). `app_dir` is where a bundled build
/// will live.
pub fn ffmpeg_path(app_dir: String) -> String {
    ffmpeg::locate_ffmpeg(&app_dir)
        .map(|p| p.to_string_lossy().to_string())
        .unwrap_or_default()
}

/// Extract the audio track of `input_path` (audio or video) to a
/// 16 kHz mono WAV at `output_wav_path` using FFmpeg.
pub fn extract_audio(
    ffmpeg: String,
    input_path: String,
    output_wav_path: String,
) -> Result<(), String> {
    ffmpeg::extract_audio(std::path::Path::new(&ffmpeg), &input_path, &output_wav_path)
}

/// Burn the SRT at `srt_path` into `input_video`, writing
/// `output_video`. `fonts_dir` holds the bundled Burmese font
/// (empty = device fonts). Returns the encoder that succeeded.
pub fn burn_in_subtitles(
    ffmpeg: String,
    input_video: String,
    srt_path: String,
    output_video: String,
    fonts_dir: String,
) -> Result<String, String> {
    ffmpeg::burn_in_subtitles(
        std::path::Path::new(&ffmpeg),
        &input_video,
        &srt_path,
        &output_video,
        &fonts_dir,
    )
}

/// One subtitle cue crossing the bridge.
pub struct BridgeSrtCue {
    pub start_ms: i64,
    pub end_ms: i64,
    pub text: String,
}

fn to_cues(cues: Vec<BridgeSrtCue>) -> Vec<SrtCue> {
    cues.into_iter()
        .map(|c| SrtCue {
            start_ms: c.start_ms,
            end_ms: c.end_ms,
            text: c.text,
        })
        .collect()
}

/// Render subtitle cues as an SRT document (empty string = no usable cues).
pub fn make_srt(cues: Vec<BridgeSrtCue>) -> String {
    srt::make_srt(&to_cues(cues))
}

/// Render subtitle cues as a WebVTT document (empty = no usable cues).
pub fn make_vtt(cues: Vec<BridgeSrtCue>) -> String {
    srt::make_vtt(&to_cues(cues))
}

/// True when this build contains the in-process Nara TTS engine.
pub fn tts_available() -> bool {
    tts::tts_available()
}

/// A finished synthesis crossing the bridge.
pub struct BridgeSynth {
    pub duration_ms: i64,
    pub sample_rate: u32,
    pub pieces: u32,
}

/// Synthesize Burmese `text` with the Nara voice package at
/// `package_path` (absolute, app files dir), writing 24 kHz PCM16 WAV
/// to `output_wav_path`. `speed` 0.5–2.0 scales encoder durations.
pub fn synthesize_to_wav(
    package_path: String,
    text: String,
    speed: f32,
    output_wav_path: String,
) -> Result<BridgeSynth, String> {
    tts::synthesize_to_wav(&package_path, &text, speed, &output_wav_path).map(|r| BridgeSynth {
        duration_ms: r.duration_ms,
        sample_rate: r.sample_rate,
        pieces: r.pieces,
    })
}

/// Run one Audio Tools operation (trim/merge/split/volume/speed/
/// silence/normalize/convert) through FFmpeg. Returns encoder used;
/// missing encoders error honestly (see ffmpeg::pick_encoder).
pub fn audio_tool(
    ffmpeg: String,
    operation: String,
    inputs: Vec<String>,
    output: String,
    start_ms: i64,
    end_ms: i64,
    value: f64,
) -> Result<String, String> {
    ffmpeg::audio_tool(
        std::path::Path::new(&ffmpeg),
        &operation,
        &inputs,
        &output,
        start_ms,
        end_ms,
        value,
    )
}

/// Waveform peaks 0.0–1.0 in `buckets` columns for `input`.
pub fn waveform_peaks(ffmpeg: String, input: String, buckets: u32) -> Result<Vec<f32>, String> {
    ffmpeg::waveform_peaks(std::path::Path::new(&ffmpeg), &input, buckets)
}

/// Encoder names present in this FFmpeg build (honest format UI).
pub fn ffmpeg_encoders(ffmpeg: String) -> Vec<String> {
    ffmpeg::available_encoders(std::path::Path::new(&ffmpeg))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn version_is_crate_version() {
        assert_eq!(core_version(), "0.11.1");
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
