//! Nara Mini v1 Burmese TTS, in-process (M3 Speak).
//!
//! Ported from Mm Cut's proven sidecar runner
//! (`tools/mm-cut-onnx-runner/src/tts.rs`, itself adapted from
//! YeeNyunn/nara-mini-v1, Apache-2.0 — see `g2p.rs` header for the
//! full attribution chain). Mm Speech links it in-process behind the
//! `asr-ort` feature instead of spawning a sidecar: read a `.nara`
//! voice package (zip: encoder.onnx, decoder.onnx, voice.json), run
//! raw text through the Burmese frontend (`crate::g2p`), tokenize
//! phonemes against the package vocab, encoder(tokens, style) ->
//! durations (int64!)/prosody/text, expand frames by duration,
//! decoder(prosody, text, style) -> 24 kHz audio, write PCM16 WAV.
//! Any mismatch is an honest error, never fabricated audio.
//!
//! Speed control scales the encoder durations by 1/speed before frame
//! expansion (the model has no native speed input; duration scaling
//! is the honest equivalent and is labelled as such in the UI).
//! Long text: the UI splits into sentence chunks and calls once per
//! chunk (real progress + cancel); a single call still splits
//! internally at <=200 chars like upstream `synthesize.py`.

/// Result of one synthesis call.
#[derive(Clone, Debug)]
pub struct SynthResult {
    pub duration_ms: i64,
    pub sample_rate: u32,
    pub pieces: u32,
}

/// True when this build contains the in-process TTS engine.
pub fn tts_available() -> bool {
    cfg!(feature = "asr-ort")
}

/// Clamp a UI speed multiplier to the supported range.
pub fn clamp_speed(speed: f32) -> f32 {
    if speed.is_finite() {
        speed.clamp(0.5, 2.0)
    } else {
        1.0
    }
}

/// Scale encoder durations for a speed multiplier (faster = fewer
/// frames). Pure math, unit-tested without the model.
pub fn scale_durations(durations: &[f32], speed: f32) -> Vec<f32> {
    let s = clamp_speed(speed);
    durations.iter().map(|d| d / s).collect()
}

#[cfg(not(feature = "asr-ort"))]
mod imp {
    use super::SynthResult;

    pub fn synthesize_to_wav(
        _package_path: &str,
        _text: &str,
        _speed: f32,
        _output_wav: &str,
    ) -> Result<SynthResult, String> {
        Err(
            "This build has no ONNX TTS engine (built without the asr-ort \
             feature). Speak cannot run."
                .to_string(),
        )
    }
}

#[cfg(feature = "asr-ort")]
mod imp {
    use super::{scale_durations, SynthResult};
    use crate::g2p::{needs_frontend, phonemize_text, split_speech};
    use crate::nara::{
        durations_i64_to_f32, expand_frames, parse_voice_json, style_for_length, tokenize_phonemes,
        VoiceMeta,
    };
    use crate::wav::encode_wav16;
    use std::io::Read;
    use std::path::{Path, PathBuf};
    use std::sync::{Mutex, OnceLock};

    fn environment() -> Result<&'static ort::environment::Environment, String> {
        static ENV: OnceLock<Result<ort::environment::Environment, String>> = OnceLock::new();
        ENV.get_or_init(|| {
            ort::init()
                .with_name("mm-speech-tts")
                .with_telemetry(false)
                .build()
                .map_err(|e| format!("ONNX Runtime init failed: {e}"))
        })
        .as_ref()
        .map_err(|e| e.clone())
    }

    /// Cached encoder+decoder sessions keyed by package path — loading
    /// a 173 MB voice per sentence chunk would dominate synthesis.
    struct CachedVoice {
        package_path: String,
        meta: VoiceMeta,
        encoder: ort::session::Session,
        decoder: ort::session::Session,
        enc_inputs: Vec<String>,
        enc_outputs: Vec<String>,
        dec_inputs: Vec<String>,
    }

    fn voice_slot() -> &'static Mutex<Option<CachedVoice>> {
        static SLOT: OnceLock<Mutex<Option<CachedVoice>>> = OnceLock::new();
        SLOT.get_or_init(|| Mutex::new(None))
    }

    /// Extract encoder/decoder from the .nara zip next to the package
    /// (app files dir, writable) once; reuse when sizes match the zip
    /// entries. Returns (dir, voice.json text).
    fn extract_package(model: &str) -> Result<(PathBuf, String), String> {
        let file = std::fs::File::open(model).map_err(|e| {
            format!("cannot open voice package {model}: {e}. Download the voice in Models first.")
        })?;
        let mut zip = zip::ZipArchive::new(file)
            .map_err(|e| format!("{model} is not a readable .nara zip package: {e}"))?;
        let dir = PathBuf::from(format!("{model}.extracted"));
        std::fs::create_dir_all(&dir)
            .map_err(|e| format!("cannot create {}: {e}", dir.display()))?;
        let mut voice_json = None;
        for name in ["encoder.onnx", "decoder.onnx", "voice.json"] {
            let mut entry = zip
                .by_name(name)
                .map_err(|_| format!("voice package {model} is missing {name}"))?;
            let entry_size = entry.size();
            if name == "voice.json" {
                let mut bytes = Vec::with_capacity(entry_size as usize);
                entry
                    .read_to_end(&mut bytes)
                    .map_err(|e| format!("cannot read {name} from {model}: {e}"))?;
                voice_json = Some(
                    String::from_utf8(bytes)
                        .map_err(|_| "voice.json is not valid UTF-8".to_string())?,
                );
            } else {
                let target = dir.join(name);
                let fresh = std::fs::metadata(&target)
                    .map(|m| m.len() == entry_size)
                    .unwrap_or(false);
                if !fresh {
                    let mut bytes = Vec::with_capacity(entry_size as usize);
                    entry
                        .read_to_end(&mut bytes)
                        .map_err(|e| format!("cannot read {name} from {model}: {e}"))?;
                    let tmp = dir.join(format!("{name}.tmp"));
                    std::fs::write(&tmp, &bytes)
                        .map_err(|e| format!("cannot extract {name}: {e}"))?;
                    std::fs::rename(&tmp, &target)
                        .map_err(|e| format!("cannot extract {name}: {e}"))?;
                }
            }
        }
        Ok((dir, voice_json.expect("voice.json read above")))
    }

    fn tensor_f32(shape: Vec<usize>, data: Vec<f32>) -> Result<ort::value::Tensor<f32>, String> {
        ort::value::Tensor::from_array((shape, data.into_boxed_slice()))
            .map_err(|e| format!("tensor creation failed: {e}"))
    }

    fn load_voice(package_path: &str) -> Result<CachedVoice, String> {
        let (dir, voice_json) = extract_package(package_path)?;
        let meta = parse_voice_json(&voice_json)?;
        let env = environment()?;
        let threads = std::thread::available_parallelism()
            .map(|n| n.get().min(4))
            .unwrap_or(2);
        let make_session = |file: &str| -> Result<ort::session::Session, String> {
            let builder = ort::session::Session::builder(env)
                .map_err(|e| format!("cannot load {file}: {e}"))?;
            let builder = builder
                .with_intra_threads(threads)
                .map_err(|e| format!("cannot load {file}: {e}"))?;
            let mut builder = builder
                .with_inter_threads(1)
                .map_err(|e| format!("cannot load {file}: {e}"))?;
            builder
                .commit_from_file(dir.join(file))
                .map_err(|e| format!("cannot load {file}: {e}"))
        };
        let encoder = make_session("encoder.onnx")?;
        let decoder = make_session("decoder.onnx")?;
        let enc_inputs: Vec<String> = encoder
            .inputs()
            .iter()
            .map(|i| i.name().to_owned())
            .collect();
        let enc_outputs: Vec<String> = encoder
            .outputs()
            .iter()
            .map(|o| o.name().to_owned())
            .collect();
        let dec_inputs: Vec<String> = decoder
            .inputs()
            .iter()
            .map(|i| i.name().to_owned())
            .collect();
        if enc_inputs.len() < 2 {
            return Err(format!(
                "encoder.onnx has {} inputs, expected tokens + style",
                enc_inputs.len()
            ));
        }
        if dec_inputs.len() < 3 {
            return Err(format!(
                "decoder.onnx has {} inputs, expected prosody + text + style",
                dec_inputs.len()
            ));
        }
        Ok(CachedVoice {
            package_path: package_path.to_string(),
            meta,
            encoder,
            decoder,
            enc_inputs,
            enc_outputs,
            dec_inputs,
        })
    }

    pub fn synthesize_to_wav(
        package_path: &str,
        text: &str,
        speed: f32,
        output_wav: &str,
    ) -> Result<SynthResult, String> {
        if text.trim().is_empty() {
            return Err("text is empty".into());
        }
        let pieces: Vec<String> = if needs_frontend(text) {
            split_speech(text, 200)
                .into_iter()
                .map(|piece| phonemize_text(&piece))
                .collect()
        } else {
            vec![text.to_string()]
        };
        if pieces.is_empty() || pieces.iter().all(|p| p.trim().is_empty()) {
            return Err("text produced no phonemes".into());
        }

        let mut guard = voice_slot()
            .lock()
            .map_err(|_| "TTS session lock poisoned".to_string())?;
        let needs_load = guard
            .as_ref()
            .map(|c| c.package_path != package_path)
            .unwrap_or(true);
        if needs_load {
            *guard = Some(load_voice(package_path)?);
        }
        let voice = guard.as_mut().expect("voice just loaded");
        let sample_rate = voice.meta.sample_rate;

        let mut audio: Vec<f32> = Vec::new();
        let mut done_pieces = 0u32;
        for piece in &pieces {
            if piece.trim().is_empty() {
                continue;
            }
            let tokens = tokenize_phonemes(&voice.meta, piece)?;
            if tokens.len() > 510 {
                return Err("a passage exceeds the 508-token phoneme context limit".into());
            }
            let style: Vec<f32> = style_for_length(&voice.meta, tokens.len() - 2).to_vec();
            let token_tensor = ort::value::Tensor::from_array((
                vec![1usize, tokens.len()],
                tokens.clone().into_boxed_slice(),
            ))
            .map_err(|e| format!("tensor creation failed: {e}"))?;
            let style_tensor = tensor_f32(vec![1, 256], style.clone())?;
            let enc_out = voice
                .encoder
                .run(ort::inputs![
                    voice.enc_inputs[0].as_str() => token_tensor,
                    voice.enc_inputs[1].as_str() => style_tensor
                ])
                .map_err(|e| format!("encoder inference failed: {e}"))?;

            // Encoder outputs by name (verified graph: durations
            // tensor(int64) [1,T] — NOT f32, that was Mm Cut's
            // v0.1.26 bug — prosody float [1,640,T], text [1,512,T]).
            let t = tokens.len();
            let (mut durations, mut prosody, mut text_frames) = (None, None, None);
            for (i, name) in voice.enc_outputs.iter().enumerate() {
                match name.as_str() {
                    "durations" => {
                        let (shape, data) = enc_out[i]
                            .try_extract_tensor::<i64>()
                            .map_err(|e| format!("cannot read encoder durations output: {e}"))?;
                        let dims: Vec<i64> = shape.iter().copied().collect();
                        if dims != [1, t as i64] && dims != [t as i64] {
                            return Err(format!(
                                "unexpected durations shape {dims:?} for {t} tokens"
                            ));
                        }
                        durations = Some(scale_durations(&durations_i64_to_f32(data), speed));
                    }
                    "prosody" | "text" => {
                        let channels = if name == "prosody" { 640 } else { 512 };
                        let (shape, data) = enc_out[i]
                            .try_extract_tensor::<f32>()
                            .map_err(|e| format!("cannot read encoder {name} output: {e}"))?;
                        let dims: Vec<i64> = shape.iter().copied().collect();
                        if dims != [1, channels, t as i64] {
                            return Err(format!("unexpected {name} shape {dims:?} for {t} tokens"));
                        }
                        if name == "prosody" {
                            prosody = Some(data.to_vec());
                        } else {
                            text_frames = Some(data.to_vec());
                        }
                    }
                    _ => {
                        return Err(format!(
                            "unexpected encoder output '{name}' (expected durations/prosody/text)"
                        ))
                    }
                }
            }
            let durations = durations.ok_or("encoder produced no durations output")?;
            let prosody = prosody.ok_or("encoder produced no prosody [1,640,T] output")?;
            let text_frames = text_frames.ok_or("encoder produced no text [1,512,T] output")?;
            let prosody_exp = expand_frames(&prosody, 640, &durations)?;
            let text_exp = expand_frames(&text_frames, 512, &durations)?;
            let frames = prosody_exp.len() / 640;

            let dec_out = voice
                .decoder
                .run(ort::inputs![
                    voice.dec_inputs[0].as_str() => tensor_f32(vec![1, 640, frames], prosody_exp)?,
                    voice.dec_inputs[1].as_str() => tensor_f32(vec![1, 512, frames], text_exp)?,
                    voice.dec_inputs[2].as_str() => tensor_f32(vec![1, 256], style)?
                ])
                .map_err(|e| format!("decoder inference failed: {e}"))?;
            let (_shape, samples) = dec_out[0]
                .try_extract_tensor::<f32>()
                .map_err(|e| format!("cannot read decoder audio output: {e}"))?;
            if samples.is_empty() || samples.iter().any(|s| !s.is_finite()) {
                return Err("decoder produced empty or non-finite audio".into());
            }
            if !audio.is_empty() {
                // 0.2 s gap between pieces (upstream synthesize.py).
                audio.extend(std::iter::repeat_n(0.0f32, (sample_rate / 5) as usize));
            }
            audio.extend_from_slice(samples);
            done_pieces += 1;
        }
        if audio.is_empty() {
            return Err("text produced no phonemes".into());
        }
        let wav = encode_wav16(&audio, sample_rate);
        if let Some(parent) = Path::new(output_wav).parent() {
            if !parent.as_os_str().is_empty() {
                std::fs::create_dir_all(parent)
                    .map_err(|e| format!("cannot create {}: {e}", parent.display()))?;
            }
        }
        std::fs::write(output_wav, &wav).map_err(|e| format!("cannot write {output_wav}: {e}"))?;
        Ok(SynthResult {
            duration_ms: (audio.len() as i64 * 1000) / i64::from(sample_rate),
            sample_rate,
            pieces: done_pieces,
        })
    }
}

pub fn synthesize_to_wav(
    package_path: &str,
    text: &str,
    speed: f32,
    output_wav: &str,
) -> Result<SynthResult, String> {
    imp::synthesize_to_wav(package_path, text, speed, output_wav)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn speed_clamps_and_scales() {
        assert_eq!(clamp_speed(1.0), 1.0);
        assert_eq!(clamp_speed(10.0), 2.0);
        assert_eq!(clamp_speed(0.1), 0.5);
        assert_eq!(clamp_speed(f32::NAN), 1.0);
        assert_eq!(scale_durations(&[2.0, 4.0], 2.0), vec![1.0, 2.0]);
        assert_eq!(scale_durations(&[2.0, 4.0], 0.5), vec![4.0, 8.0]);
        assert_eq!(scale_durations(&[3.0], 1.0), vec![3.0]);
    }

    /// Real-model smoke, run manually with the local Shoon package:
    /// MM_SPEECH_NARA_PACKAGE=~/workspace/mm-cut-models/nara-mini-1-shoon.nara
    /// cargo test --features asr-ort tts_smoke -- --ignored --nocapture
    #[cfg(feature = "asr-ort")]
    #[test]
    #[ignore]
    fn tts_smoke_real_voice() {
        let package = std::env::var("MM_SPEECH_NARA_PACKAGE")
            .expect("set MM_SPEECH_NARA_PACKAGE to a .nara file");
        let out = std::env::temp_dir().join("mm-speech-tts-smoke.wav");
        let started = std::time::Instant::now();
        let result = synthesize_to_wav(
            &package,
            "မင်္ဂလာပါ။ ဒီနေ့ နေကောင်းလား။",
            1.0,
            out.to_str().unwrap(),
        )
        .unwrap();
        let elapsed = started.elapsed();
        let bytes = std::fs::read(&out).unwrap();
        let audio = crate::wav::decode_wav(&bytes).unwrap();
        let peak = audio.samples.iter().fold(0.0f32, |m, s| m.max(s.abs()));
        let rms =
            (audio.samples.iter().map(|s| s * s).sum::<f32>() / audio.samples.len() as f32).sqrt();
        println!(
            "TTS smoke: {} ms audio @ {} Hz, {} pieces, peak {peak:.3}, rms {rms:.4}, synth {:?}, wav {}",
            result.duration_ms,
            result.sample_rate,
            result.pieces,
            elapsed,
            out.display()
        );
        assert_eq!(result.sample_rate, 24_000);
        assert!(result.duration_ms > 800 && result.duration_ms < 6_000);
        assert!(peak > 0.05, "audio must not be silent (peak {peak})");
        assert!(rms > 0.005, "audio must not be near-silent (rms {rms})");
    }
}
