//! Whisper base/small multilingual ASR for other-language uploads
//! (English/Chinese/Japanese/Korean/Thai + auto-detect), ONNX
//! Runtime in-process behind the `asr-ort` feature — same shared
//! environment as freecoco/Nara (see `ort_env.rs`).
//!
//! Model: OpenAI Whisper base/small (Apache-2.0 weights card), int8 ONNX export by
//! onnx-community (Apache-2.0 repo), pinned revision in catalog.rs.
//! Base: encoder 23.2 MB + merged decoder 53.7 MB + vocab.json
//! 1.0 MB. Small (v0.11.0 quality pack): encoder 92.3 MB + decoder
//! 156.8 MB, same shared vocab; the decoder shape (layers/heads) is
//! derived from the loaded model, never assumed to be base.
//! Burmese stays on freecoco (Whisper Burmese failed the M0 spike);
//! this engine is only for other languages, whose transcripts can
//! then be translated to Myanmar by `mt.rs` (SMaLL-100).
//!
//! Pure-std parts (log-mel frontend, GPT-2 byte decoding, prompt /
//! suppression logic) are unit-tested offline. The frontend matches
//! the reference Whisper feature extractor: 16 kHz mono, n_fft=400,
//! hop=160, periodic Hann, reflect centre padding, 80 Slaney mel
//! filters, log10 with 1e-10 floor, clamp to max−8, `(x+4)/4`,
//! 3000 frames per 30 s window. Verified against the real int8
//! graphs locally (JFK clip → exact transcript) before shipping.

use crate::asr::Segment;

/// Whisper input rate.
pub const SAMPLE_RATE: u32 = 16_000;
/// Samples per 30 s encoder window.
pub const WINDOW_SAMPLES: usize = 30 * SAMPLE_RATE as usize;
/// Mel frames per window.
pub const MEL_FRAMES: usize = 3000;
/// Mel bins (base/small/tiny all use 80).
pub const MEL_BINS: usize = 80;

const N_FFT: usize = 400;
const HOP: usize = 160;

/// Special token ids (multilingual vocab 51865).
pub const TOKEN_EOT: i64 = 50257;
pub const TOKEN_SOT: i64 = 50258;
pub const TOKEN_TRANSCRIBE: i64 = 50359;
pub const TOKEN_NO_TIMESTAMPS: i64 = 50363;
/// First/last language token ids (`<|en|>` ..= `<|su|>` in this vocab).
pub const LANG_TOKEN_MIN: i64 = 50259;
pub const LANG_TOKEN_MAX: i64 = 50358;

/// Language token for a picker code, `None` for auto-detect/unknown.
pub fn language_token(code: &str) -> Option<i64> {
    Some(match code {
        "en" => 50259,
        "zh" => 50260,
        "ja" => 50266,
        "ko" => 50264,
        "th" => 50289,
        _ => return None,
    })
}

/// Reverse map for the auto-detect result (picker languages only;
/// anything else reports its raw code as `other`).
pub fn language_code(token: i64) -> &'static str {
    match token {
        50259 => "en",
        50260 => "zh",
        50266 => "ja",
        50264 => "ko",
        50289 => "th",
        _ => "other",
    }
}

/// Tokens suppressed during greedy decoding (config.json
/// `suppress_tokens` of the pinned export) plus every special token
/// at/after SOT except EOT, which must stay reachable to stop.
pub fn is_suppressed(token: i64) -> bool {
    const SUPPRESS: &[i64] = &[
        1, 2, 7, 8, 9, 10, 14, 25, 26, 27, 28, 29, 31, 58, 59, 60, 61, 62, 63, 90, 91, 92, 93, 359,
        503, 522, 542, 873, 893, 902, 918, 922, 931, 1350, 1853, 1982, 2460, 2627, 3246, 3253,
        3268, 3536, 3846, 3961, 4183, 4667, 6585, 6647, 7273, 9061, 9383, 10428, 10929, 11938,
        12033, 12331, 12562, 13793, 14157, 14635, 15265, 15618, 16553, 16604, 18362, 18956, 20075,
        21675, 22520, 26130, 26161, 26435, 28279, 29464, 31650, 32302, 32470, 36865, 42863, 47425,
        49870, 50254, 50258, 50358, 50359, 50360, 50361, 50362,
    ];
    token >= TOKEN_SOT || SUPPRESS.contains(&token)
}

/// Argmax over logits with suppression. `first` also suppresses the
/// blank/space token 220 and EOT (`begin_suppress_tokens`), so a
/// window cannot stop before producing any text.
pub fn greedy_next(logits: &[f32], first: bool) -> i64 {
    let mut best = TOKEN_EOT;
    let mut best_val = f32::NEG_INFINITY;
    for (i, &v) in logits.iter().enumerate() {
        let id = i as i64;
        if is_suppressed(id) || (first && (id == 220 || id == TOKEN_EOT)) {
            continue;
        }
        if v > best_val {
            best_val = v;
            best = id;
        }
    }
    best
}

/// GPT-2 byte-unicode map inverted: vocab pieces encode raw bytes as
/// printable unicode chars; decoding maps each char back to its byte.
fn byte_of_char(c: char) -> Option<u8> {
    // Printable ranges map to themselves; the remaining 68 bytes map
    // to U+0100.. in order. This mirrors GPT-2 `bytes_to_unicode`.
    let cp = c as u32;
    if (0x21..=0x7e).contains(&cp) || (0xa1..=0xac).contains(&cp) || (0xae..=0xff).contains(&cp) {
        return Some(cp as u8);
    }
    if (0x100..0x100 + 68).contains(&cp) {
        // Rebuild the shifted list: bytes not in the printable ranges,
        // in increasing order, assigned U+0100, U+0101, ...
        let mut n = 0u32;
        for b in 0u32..256 {
            let printable = (0x21..=0x7e).contains(&b)
                || (0xa1..=0xac).contains(&b)
                || (0xae..=0xff).contains(&b);
            if !printable {
                if 0x100 + n == cp {
                    return Some(b as u8);
                }
                n += 1;
            }
        }
    }
    None
}

/// Decode generated token ids to text via the vocab pieces.
/// Special tokens (>= EOT) are skipped.
pub fn decode_tokens(ids: &[i64], vocab: &crate::asr::Vocab) -> String {
    let mut bytes: Vec<u8> = Vec::new();
    for &id in ids {
        if id >= TOKEN_EOT {
            continue;
        }
        if let Some(piece) = vocab.token(id) {
            for c in piece.chars() {
                if let Some(b) = byte_of_char(c) {
                    bytes.push(b);
                }
            }
        }
    }
    String::from_utf8_lossy(&bytes).trim().to_string()
}

// ---- Log-mel frontend (pure std) -----------------------------------

fn hz_to_mel(f: f64) -> f64 {
    if f < 1000.0 {
        f / (200.0 / 3.0)
    } else {
        15.0 + (f / 1000.0).ln() / ((6.4f64).ln() / 27.0)
    }
}

fn mel_to_hz(m: f64) -> f64 {
    if m < 15.0 {
        m * (200.0 / 3.0)
    } else {
        1000.0 * (((6.4f64).ln() / 27.0) * (m - 15.0)).exp()
    }
}

/// 80 Slaney mel filters over 201 FFT bins (librosa construction,
/// area-normalised), row-major [80][201].
pub fn mel_filterbank() -> Vec<f32> {
    let mel_min = hz_to_mel(0.0);
    let mel_max = hz_to_mel(8000.0);
    let points: Vec<f64> = (0..MEL_BINS + 2)
        .map(|i| mel_to_hz(mel_min + (mel_max - mel_min) * i as f64 / (MEL_BINS + 1) as f64))
        .collect();
    let mut fb = vec![0f32; MEL_BINS * (N_FFT / 2 + 1)];
    for i in 0..MEL_BINS {
        let (l, c, r) = (points[i], points[i + 1], points[i + 2]);
        let enorm = 2.0 / (r - l);
        for bin in 0..=N_FFT / 2 {
            let f = bin as f64 * (SAMPLE_RATE as f64 / N_FFT as f64);
            let w = ((f - l) / (c - l)).min((r - f) / (r - c)).max(0.0) * enorm;
            fb[i * (N_FFT / 2 + 1) + bin] = w as f32;
        }
    }
    fb
}

/// In-place iterative radix-2 FFT (forward, unnormalised).
fn fft_radix2(re: &mut [f64], im: &mut [f64]) {
    let n = re.len();
    debug_assert!(n.is_power_of_two());
    let mut j = 0usize;
    for i in 1..n {
        let mut bit = n >> 1;
        while j & bit != 0 {
            j ^= bit;
            bit >>= 1;
        }
        j ^= bit;
        if i < j {
            re.swap(i, j);
            im.swap(i, j);
        }
    }
    let mut len = 2;
    while len <= n {
        let ang = -2.0 * std::f64::consts::PI / len as f64;
        let (wr, wi) = (ang.cos(), ang.sin());
        for chunk in (0..n).step_by(len) {
            let (mut cwr, mut cwi) = (1.0f64, 0.0f64);
            for k in 0..len / 2 {
                let (ur, ui) = (re[chunk + k], im[chunk + k]);
                let (vr, vi) = (re[chunk + k + len / 2], im[chunk + k + len / 2]);
                let (tr, ti) = (vr * cwr - vi * cwi, vr * cwi + vi * cwr);
                re[chunk + k] = ur + tr;
                im[chunk + k] = ui + ti;
                re[chunk + k + len / 2] = ur - tr;
                im[chunk + k + len / 2] = ui - ti;
                let next_wr = cwr * wr - cwi * wi;
                cwi = cwr * wi + cwi * wr;
                cwr = next_wr;
            }
        }
        len <<= 1;
    }
}

/// Power spectrum |DFT400|² of one windowed frame, 201 bins, via
/// Bluestein's algorithm (400 is not a power of two; the reference
/// frontend uses an exact 400-point DFT, not a 512 zero-pad).
fn power_spectrum_400(frame: &[f64]) -> [f64; N_FFT / 2 + 1] {
    debug_assert_eq!(frame.len(), N_FFT);
    // Bluestein: n=400, convolution size 1024.
    const M: usize = 1024;
    let mut are = vec![0f64; M];
    let mut aim = vec![0f64; M];
    let mut bre = vec![0f64; M];
    let mut bim = vec![0f64; M];
    let chirp = |k: usize| -> (f64, f64) {
        // exp(-i*pi*k^2/n), k^2 taken mod 2n to keep the angle small.
        let kk = ((k as u64 * k as u64) % (2 * N_FFT as u64)) as f64;
        let ang = -std::f64::consts::PI * kk / N_FFT as f64;
        (ang.cos(), ang.sin())
    };
    for k in 0..N_FFT {
        let (cr, ci) = chirp(k);
        are[k] = frame[k] * cr;
        aim[k] = frame[k] * ci;
        // b[k] = exp(+i*pi*k^2/n); b[-k] = b[k].
        bre[k] = cr;
        bim[k] = -ci;
        if k > 0 {
            bre[M - k] = cr;
            bim[M - k] = -ci;
        }
    }
    fft_radix2(&mut are, &mut aim);
    fft_radix2(&mut bre, &mut bim);
    for i in 0..M {
        let (r, im) = (
            are[i] * bre[i] - aim[i] * bim[i],
            are[i] * bim[i] + aim[i] * bre[i],
        );
        are[i] = r;
        aim[i] = im;
    }
    // Inverse FFT via conjugate trick.
    for v in aim.iter_mut() {
        *v = -*v;
    }
    fft_radix2(&mut are, &mut aim);
    let mut out = [0f64; N_FFT / 2 + 1];
    for (k, slot) in out.iter_mut().enumerate() {
        let (cr, ci) = chirp(k);
        let (cr2, ci2) = (are[k] / M as f64, -aim[k] / M as f64);
        let re = cr2 * cr - ci2 * ci;
        let im = cr2 * ci + ci2 * cr;
        *slot = re * re + im * im;
    }
    out
}

/// Log-mel spectrogram of one ≤30 s window: `[80 * 3000]` row-major
/// (mel-major), exactly the encoder's `input_features` layout.
/// Shorter audio is zero-padded to 30 s, as the reference does.
pub fn log_mel(samples: &[f32]) -> Vec<f32> {
    let mut audio = vec![0f32; WINDOW_SAMPLES];
    let take = samples.len().min(WINDOW_SAMPLES);
    audio[..take].copy_from_slice(&samples[..take]);

    // Reflect centre padding of n_fft/2 on both sides.
    let pad = N_FFT / 2;
    let mut padded = vec![0f32; WINDOW_SAMPLES + 2 * pad];
    for i in 0..pad {
        padded[i] = audio[pad - i];
        padded[pad + WINDOW_SAMPLES + i] = audio[WINDOW_SAMPLES - 2 - i];
    }
    padded[pad..pad + WINDOW_SAMPLES].copy_from_slice(&audio);

    let fb = mel_filterbank();
    let mut mel = vec![0f32; MEL_BINS * MEL_FRAMES];
    let mut frame = [0f64; N_FFT];
    for t in 0..MEL_FRAMES {
        let start = t * HOP;
        for (k, slot) in frame.iter_mut().enumerate() {
            // Periodic Hann window.
            let w = 0.5 - 0.5 * (2.0 * std::f64::consts::PI * k as f64 / N_FFT as f64).cos();
            *slot = padded[start + k] as f64 * w;
        }
        let power = power_spectrum_400(&frame);
        for bin in 0..MEL_BINS {
            let row = &fb[bin * (N_FFT / 2 + 1)..(bin + 1) * (N_FFT / 2 + 1)];
            let mut sum = 0f64;
            for (i, &w) in row.iter().enumerate() {
                if w != 0.0 {
                    sum += w as f64 * power[i];
                }
            }
            mel[bin * MEL_FRAMES + t] = sum.max(1e-10).log10() as f32;
        }
    }
    let max = mel.iter().copied().fold(f32::NEG_INFINITY, f32::max);
    for v in mel.iter_mut() {
        *v = (v.max(max - 8.0) + 4.0) / 4.0;
    }
    mel
}

/// Group VAD speech chunks into ≤28 s Whisper windows (Whisper wants
/// long context; the freecoco ≤10 s chunks would starve it). Gaps
/// inside a window stay as audio — the model handles pauses — but a
/// window never starts/ends in long silence, which is where Whisper
/// hallucinates. Returns (start, end) sample ranges.
pub fn group_windows(chunks: &[(usize, usize)], max_window: usize) -> Vec<(usize, usize)> {
    let mut windows: Vec<(usize, usize)> = Vec::new();
    for &(start, end) in chunks {
        match windows.last_mut() {
            Some(last) if end - last.0 <= max_window => last.1 = end,
            _ => windows.push((start, end)),
        }
    }
    windows
}

/// A finished other-language transcription.
#[derive(Clone, Debug)]
pub struct WhisperTranscript {
    pub segments: Vec<Segment>,
    pub text: String,
    pub duration_ms: i64,
    /// Detected/forced language code (`en`, `zh`, …, `other`).
    pub language: String,
}

/// True when this build contains the ONNX engine.
pub fn whisper_available() -> bool {
    cfg!(feature = "asr-ort")
}

/// Decoder shape (layers, heads, head_dim) derived from a Whisper
/// decoder's input names and the shape of
/// `past_key_values.0.decoder.key` (`[batch, heads, seq, head_dim]`,
/// dynamic dims are -1). Base is 6 layers / 8 heads / 64, small is
/// 12 / 12 / 64; deriving it keeps one engine path for both sizes.
/// When the KV shape leaves heads/head_dim dynamic, the known
/// layer-count table is the fallback; anything else is `None` and
/// the caller fails honestly instead of guessing.
pub fn decoder_shape_from_inputs(
    input_names: &[String],
    kv_shape: Option<&[i64]>,
) -> Option<(usize, usize, usize)> {
    let mut layers = 0usize;
    for name in input_names {
        if let Some(rest) = name.strip_prefix("past_key_values.") {
            if let Some((layer, _)) = rest.split_once('.') {
                if let Ok(layer) = layer.parse::<usize>() {
                    layers = layers.max(layer + 1);
                }
            }
        }
    }
    if layers == 0 {
        return None;
    }
    if let Some(shape) = kv_shape {
        if shape.len() == 4 && shape[1] > 0 && shape[3] > 0 {
            return Some((layers, shape[1] as usize, shape[3] as usize));
        }
    }
    match layers {
        4 => Some((4, 6, 64)),    // whisper-tiny
        6 => Some((6, 8, 64)),    // whisper-base
        12 => Some((12, 12, 64)), // whisper-small
        _ => None,
    }
}

#[cfg(not(feature = "asr-ort"))]
mod imp {
    use super::WhisperTranscript;

    pub fn transcribe_samples(
        _encoder_path: &str,
        _decoder_path: &str,
        _vocab_path: &str,
        _samples: &[f32],
        _sample_rate: u32,
        _language: &str,
    ) -> Result<WhisperTranscript, String> {
        Err("This build has no ONNX engine (built without the asr-ort \
             feature). Other-language transcription cannot run."
            .to_string())
    }
}

#[cfg(feature = "asr-ort")]
mod imp {
    use super::{
        decode_tokens, greedy_next, group_windows, language_code, language_token, log_mel,
        WhisperTranscript, LANG_TOKEN_MAX, LANG_TOKEN_MIN, MEL_BINS, MEL_FRAMES, SAMPLE_RATE,
        TOKEN_EOT, TOKEN_NO_TIMESTAMPS, TOKEN_SOT, TOKEN_TRANSCRIBE,
    };
    use crate::asr::{self, Segment, VadConfig};
    use crate::ort_env::environment;
    use std::path::Path;
    use std::sync::{Mutex, OnceLock};

    /// Decoder shape derived from the loaded model (base 6/8/64,
    /// small 12/12/64) — see `decoder_shape_from_inputs`.
    #[derive(Clone, Copy)]
    struct DecoderShape {
        layers: usize,
        heads: usize,
        head_dim: usize,
    }
    /// Greedy decode cap per window (30 s of speech is far below this;
    /// the cap only stops hallucination loops on music/noise).
    const MAX_TOKENS: usize = 224;

    struct Cached {
        encoder_path: String,
        decoder_path: String,
        encoder: ort::session::Session,
        decoder: ort::session::Session,
        shape: DecoderShape,
    }

    fn derive_shape(decoder: &ort::session::Session) -> Result<DecoderShape, String> {
        let names: Vec<String> = decoder
            .inputs()
            .iter()
            .map(|i| i.name().to_owned())
            .collect();
        let kv_shape: Option<Vec<i64>> = decoder
            .inputs()
            .iter()
            .find(|i| i.name() == "past_key_values.0.decoder.key")
            .and_then(|i| match i.dtype() {
                ort::value::ValueType::Tensor { shape, .. } => {
                    Some(shape.iter().copied().collect())
                }
                _ => None,
            });
        let (layers, heads, head_dim) =
            super::decoder_shape_from_inputs(&names, kv_shape.as_deref()).ok_or_else(|| {
                "cannot derive Whisper decoder shape (layers/heads) from                  the model inputs; this pack is not a supported Whisper                  tiny/base/small export"
                    .to_string()
            })?;
        Ok(DecoderShape {
            layers,
            heads,
            head_dim,
        })
    }

    fn slot() -> &'static Mutex<Option<Cached>> {
        static SLOT: OnceLock<Mutex<Option<Cached>>> = OnceLock::new();
        SLOT.get_or_init(|| Mutex::new(None))
    }

    fn load_session(path: &str, what: &str) -> Result<ort::session::Session, String> {
        if !Path::new(path).exists() {
            return Err(format!(
                "{what} model file not found: {path}. Download the model pack in Models first."
            ));
        }
        let env = environment()?;
        let threads = std::thread::available_parallelism()
            .map(|n| n.get().min(4))
            .unwrap_or(2);
        let err = |e: ort::Error| format!("cannot load {what} model {path}: {e}");
        let builder = ort::session::Session::builder(env).map_err(err)?;
        let builder = builder
            .with_intra_threads(threads)
            .map_err(|e| err(e.into()))?;
        let builder = builder.with_inter_threads(1).map_err(|e| err(e.into()))?;
        let mut builder = builder;
        builder.commit_from_file(path).map_err(err)
    }

    /// One decoder step. KV is fed by view (zero-copy): decoder KV
    /// rolls every step; encoder KV is computed on the first step
    /// and frozen — later `present.*.encoder.*` outputs are
    /// placeholders with a garbage shape, so they are discarded.
    /// Returns (logits, decoder KV, encoder KV present).
    fn decode_step(
        decoder: &mut ort::session::Session,
        shape: DecoderShape,
        input_ids: &[i64],
        hidden: &ort::value::DynValue,
        past_decoder: Option<&[ort::value::DynValue]>,
        frozen_encoder: Option<&[ort::value::DynValue]>,
    ) -> Result<
        (
            Vec<f32>,
            Vec<ort::value::DynValue>,
            Vec<ort::value::DynValue>,
        ),
        String,
    > {
        let ids = ort::value::Tensor::from_array((
            [1usize, input_ids.len()],
            input_ids.to_vec().into_boxed_slice(),
        ))
        .map_err(|e| format!("tensor creation failed: {e}"))?;
        let use_cache = ort::value::Tensor::from_array((
            [1usize],
            vec![past_decoder.is_some()].into_boxed_slice(),
        ))
        .map_err(|e| format!("tensor creation failed: {e}"))?;
        let mut inputs: Vec<(String, ort::session::SessionInputValue)> = vec![
            ("input_ids".to_string(), ids.into()),
            ("encoder_hidden_states".to_string(), hidden.into()),
            ("use_cache_branch".to_string(), use_cache.into()),
        ];
        // Owned empty tensors for the first step; views afterwards.
        let mut empties: Vec<ort::value::DynValue> = Vec::new();
        if past_decoder.is_none() {
            for _ in 0..shape.layers * 4 {
                empties.push(
                    ort::value::Tensor::from_array((
                        [1usize, shape.heads, 0, shape.head_dim],
                        Vec::<f32>::new().into_boxed_slice(),
                    ))
                    .map_err(|e| format!("tensor creation failed: {e}"))?
                    .into_dyn(),
                );
            }
        }
        let mut dec_idx = 0;
        let mut enc_idx = 0;
        for layer in 0..shape.layers {
            for kind in ["decoder", "encoder"] {
                for kv in ["key", "value"] {
                    let name = format!("past_key_values.{layer}.{kind}.{kv}");
                    let value: ort::session::SessionInputValue = match (kind, past_decoder) {
                        ("decoder", Some(past)) => {
                            let v = &past[dec_idx];
                            dec_idx += 1;
                            v.into()
                        }
                        ("encoder", Some(_)) => {
                            let v = &frozen_encoder.expect("encoder KV frozen")[enc_idx];
                            enc_idx += 1;
                            v.into()
                        }
                        _ => {
                            let v = &empties[dec_idx + enc_idx];
                            if kind == "decoder" {
                                dec_idx += 1;
                            } else {
                                enc_idx += 1;
                            }
                            v.into()
                        }
                    };
                    inputs.push((name, value));
                }
            }
        }
        let mut outputs = decoder
            .run(inputs)
            .map_err(|e| format!("Whisper decoder failed: {e}"))?;
        let logits = {
            let out = &outputs["logits"];
            let (shape, data) = out
                .try_extract_tensor::<f32>()
                .map_err(|e| format!("Whisper logits unreadable: {e}"))?;
            let vocab = *shape.last().unwrap_or(&0) as usize;
            if vocab == 0 || data.len() < vocab {
                return Err(format!("unexpected Whisper logits shape {shape:?}"));
            }
            data[data.len() - vocab..].to_vec()
        };
        let mut decoder_kv = Vec::with_capacity(shape.layers * 2);
        let mut encoder_kv = Vec::with_capacity(shape.layers * 2);
        for layer in 0..shape.layers {
            for kind in ["decoder", "encoder"] {
                for kv in ["key", "value"] {
                    let name = format!("present.{layer}.{kind}.{kv}");
                    let value = outputs
                        .remove(&name)
                        .ok_or_else(|| format!("Whisper decoder missing {name}"))?;
                    if kind == "decoder" {
                        decoder_kv.push(value);
                    } else {
                        encoder_kv.push(value);
                    }
                }
            }
        }
        Ok((logits, decoder_kv, encoder_kv))
    }

    /// Transcribe one ≤28 s window. Returns (text, language token).
    fn transcribe_window(
        cached: &mut Cached,
        vocab: &asr::Vocab,
        samples: &[f32],
        forced_language: Option<i64>,
    ) -> Result<(String, i64), String> {
        let mel = log_mel(samples);
        let features = ort::value::Tensor::from_array((
            [1usize, MEL_BINS, MEL_FRAMES],
            mel.into_boxed_slice(),
        ))
        .map_err(|e| format!("tensor creation failed: {e}"))?;
        let mut enc_out = cached
            .encoder
            .run(ort::inputs!["input_features" => features])
            .map_err(|e| format!("Whisper encoder failed: {e}"))?;
        let hidden = enc_out
            .remove("last_hidden_state")
            .ok_or_else(|| "Whisper encoder missing last_hidden_state".to_string())?;

        // Prompt: SOT, language, transcribe, no-timestamps. For
        // auto-detect, run one step on SOT alone and take the best
        // language token, then restart with the full prompt (the
        // probe step's KV is discarded).
        let lang = match forced_language {
            Some(t) => t,
            None => {
                let (logits, _, _) = decode_step(
                    &mut cached.decoder,
                    cached.shape,
                    &[TOKEN_SOT],
                    &hidden,
                    None,
                    None,
                )?;
                (LANG_TOKEN_MIN..=LANG_TOKEN_MAX)
                    .filter(|&t| (t as usize) < logits.len())
                    .max_by(|&a, &b| {
                        logits[a as usize]
                            .partial_cmp(&logits[b as usize])
                            .unwrap_or(std::cmp::Ordering::Equal)
                    })
                    .unwrap_or(50259)
            }
        };
        let prompt = [TOKEN_SOT, lang, TOKEN_TRANSCRIBE, TOKEN_NO_TIMESTAMPS];
        let (mut logits, mut decoder_kv, frozen_encoder) = decode_step(
            &mut cached.decoder,
            cached.shape,
            &prompt,
            &hidden,
            None,
            None,
        )?;
        let mut generated: Vec<i64> = Vec::new();
        for step in 0..MAX_TOKENS {
            let next = greedy_next(&logits, step == 0);
            if next == TOKEN_EOT {
                break;
            }
            generated.push(next);
            let (new_logits, new_decoder_kv, _placeholder_encoder) = decode_step(
                &mut cached.decoder,
                cached.shape,
                &[next],
                &hidden,
                Some(&decoder_kv),
                Some(&frozen_encoder),
            )?;
            logits = new_logits;
            decoder_kv = new_decoder_kv;
        }
        Ok((decode_tokens(&generated, vocab), lang))
    }

    pub fn transcribe_samples(
        encoder_path: &str,
        decoder_path: &str,
        vocab_path: &str,
        samples: &[f32],
        sample_rate: u32,
        language: &str,
    ) -> Result<WhisperTranscript, String> {
        if samples.is_empty() {
            return Err("no audio samples to transcribe".to_string());
        }
        let vocab_json = std::fs::read_to_string(vocab_path).map_err(|e| {
            format!(
                "cannot read Whisper vocabulary {vocab_path}: {e}. \
                 Download the model pack in Models first."
            )
        })?;
        let vocab = asr::parse_vocab(&vocab_json)?;
        let audio16k;
        let samples16k: &[f32] = if sample_rate == SAMPLE_RATE {
            samples
        } else {
            audio16k = crate::wav::resample_linear(samples, sample_rate, SAMPLE_RATE);
            &audio16k
        };
        let duration_ms = (samples16k.len() as i64 * 1000) / SAMPLE_RATE as i64;
        // VAD-gate (hallucination guard), then group into windows.
        let chunks = asr::vad_chunks(samples16k, SAMPLE_RATE, &VadConfig::default());
        let windows = group_windows(&chunks, 28 * SAMPLE_RATE as usize);
        let forced = language_token(language);

        let mut guard = slot().lock().unwrap_or_else(|e| e.into_inner());
        let needs_load = guard
            .as_ref()
            .map(|c| c.encoder_path != encoder_path || c.decoder_path != decoder_path)
            .unwrap_or(true);
        if needs_load {
            let encoder = load_session(encoder_path, "Whisper encoder")?;
            let decoder = load_session(decoder_path, "Whisper decoder")?;
            let shape = derive_shape(&decoder)?;
            *guard = Some(Cached {
                encoder_path: encoder_path.to_string(),
                decoder_path: decoder_path.to_string(),
                encoder,
                decoder,
                shape,
            });
        }
        let cached = guard.as_mut().expect("sessions just loaded");
        let mut segments = Vec::new();
        let mut detected = forced;
        for (start, end) in windows {
            let (text, lang) = transcribe_window(cached, &vocab, &samples16k[start..end], forced)?;
            if detected.is_none() {
                detected = Some(lang);
            }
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
        Ok(WhisperTranscript {
            segments,
            text,
            duration_ms,
            language: language_code(detected.unwrap_or(50259)).to_string(),
        })
    }
}

/// Transcribe mono samples in another language (`language` is a
/// picker code: en/zh/ja/ko/th, or `auto` for detection).
pub fn transcribe_samples(
    encoder_path: &str,
    decoder_path: &str,
    vocab_path: &str,
    samples: &[f32],
    sample_rate: u32,
    language: &str,
) -> Result<WhisperTranscript, String> {
    imp::transcribe_samples(
        encoder_path,
        decoder_path,
        vocab_path,
        samples,
        sample_rate,
        language,
    )
}

/// Transcribe a WAV file in another language.
pub fn transcribe_wav_file(
    encoder_path: &str,
    decoder_path: &str,
    vocab_path: &str,
    wav_path: &str,
    language: &str,
) -> Result<WhisperTranscript, String> {
    let bytes =
        std::fs::read(wav_path).map_err(|e| format!("cannot read audio file {wav_path}: {e}"))?;
    let audio = crate::wav::decode_wav(&bytes)?;
    transcribe_samples(
        encoder_path,
        decoder_path,
        vocab_path,
        &audio.samples,
        audio.sample_rate,
        language,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn decoder_shape_derives_tiny_base_and_small() {
        let names = |layers: usize| {
            let mut v = vec!["input_ids".to_string()];
            for layer in 0..layers {
                for kind in ["decoder", "encoder"] {
                    for kv in ["key", "value"] {
                        v.push(format!("past_key_values.{layer}.{kind}.{kv}"));
                    }
                }
            }
            v
        };
        // Static heads/head_dim in the KV shape win.
        assert_eq!(
            decoder_shape_from_inputs(&names(6), Some(&[-1, 8, -1, 64])),
            Some((6, 8, 64))
        );
        assert_eq!(
            decoder_shape_from_inputs(&names(12), Some(&[-1, 12, -1, 64])),
            Some((12, 12, 64))
        );
        // Fully dynamic KV shape falls back to the known table.
        assert_eq!(
            decoder_shape_from_inputs(&names(12), Some(&[-1, -1, -1, -1])),
            Some((12, 12, 64))
        );
        assert_eq!(decoder_shape_from_inputs(&names(4), None), Some((4, 6, 64)));
        assert_eq!(decoder_shape_from_inputs(&names(6), None), Some((6, 8, 64)));
        // Unknown sizes are not guessed.
        assert_eq!(decoder_shape_from_inputs(&names(24), None), None);
        assert_eq!(decoder_shape_from_inputs(&[], None), None);
    }

    #[test]
    fn language_tokens_match_generation_config() {
        assert_eq!(language_token("en"), Some(50259));
        assert_eq!(language_token("zh"), Some(50260));
        assert_eq!(language_token("ja"), Some(50266));
        assert_eq!(language_token("ko"), Some(50264));
        assert_eq!(language_token("th"), Some(50289));
        assert_eq!(language_token("auto"), None);
        assert_eq!(language_code(50289), "th");
    }

    #[test]
    fn greedy_suppresses_specials_and_begin_tokens() {
        let mut logits = vec![0f32; 51865];
        logits[TOKEN_SOT as usize] = 100.0; // suppressed always
        logits[220] = 90.0; // begin-suppressed only
        logits[TOKEN_EOT as usize] = 80.0; // begin-suppressed only
        logits[400] = 10.0;
        assert_eq!(greedy_next(&logits, true), 400);
        assert_eq!(greedy_next(&logits, false), 220);
        logits[220] = 0.0;
        assert_eq!(greedy_next(&logits, false), TOKEN_EOT);
    }

    #[test]
    fn byte_decode_round_trips_pieces() {
        // Vocab pieces for " And" style GPT-2 encoding: Ġ = space.
        let vocab = crate::asr::parse_vocab(r#"{"ĠAnd": 400, "Ġso": 370, ",": 11}"#).unwrap();
        assert_eq!(decode_tokens(&[400, 370, 11], &vocab), "And so,");
        assert_eq!(byte_of_char('Ġ'), Some(b' '));
        assert_eq!(byte_of_char('!'), Some(b'!'));
    }

    #[test]
    fn mel_filterbank_shape_and_peaks() {
        let fb = mel_filterbank();
        assert_eq!(fb.len(), MEL_BINS * 201);
        // Every filter has a positive peak; peaks move right with bin.
        let peak_at = |bin: usize| {
            fb[bin * 201..(bin + 1) * 201]
                .iter()
                .enumerate()
                .max_by(|a, b| a.1.partial_cmp(b.1).unwrap())
                .map(|(i, _)| i)
                .unwrap()
        };
        assert!(peak_at(0) < peak_at(40));
        assert!(peak_at(40) < peak_at(79));
        assert!(fb.iter().all(|v| *v >= 0.0));
    }

    #[test]
    fn power_spectrum_matches_naive_dft() {
        // Deterministic pseudo-random frame.
        let mut frame = [0f64; N_FFT];
        let mut state = 0x12345678u32;
        for slot in frame.iter_mut() {
            state = state.wrapping_mul(1664525).wrapping_add(1013904223);
            *slot = (state >> 8) as f64 / 16_777_216.0 - 0.5;
        }
        let fast = power_spectrum_400(&frame);
        for k in [0usize, 1, 17, 100, 200] {
            let (mut re, mut im) = (0f64, 0f64);
            for (n, &x) in frame.iter().enumerate() {
                let ang = -2.0 * std::f64::consts::PI * (k * n) as f64 / N_FFT as f64;
                re += x * ang.cos();
                im += x * ang.sin();
            }
            let naive = re * re + im * im;
            assert!(
                (fast[k] - naive).abs() <= 1e-6 * naive.max(1.0),
                "bin {k}: bluestein {} vs naive {naive}",
                fast[k]
            );
        }
    }

    #[test]
    fn log_mel_silence_and_tone() {
        let silence = log_mel(&vec![0f32; SAMPLE_RATE as usize]);
        assert_eq!(silence.len(), MEL_BINS * MEL_FRAMES);
        // Silence: log10(1e-10) = -10, clamped to max-8 = -18.. then
        // (x+4)/4 — every value identical.
        assert!(silence.iter().all(|v| (*v - silence[0]).abs() < 1e-6));
        // 1 kHz tone: energy concentrates near the 1 kHz mel bin.
        let tone: Vec<f32> = (0..SAMPLE_RATE as usize)
            .map(|i| {
                (2.0 * std::f32::consts::PI * 1000.0 * i as f32 / SAMPLE_RATE as f32).sin() * 0.5
            })
            .collect();
        let mel = log_mel(&tone);
        let bin_energy: Vec<f32> = (0..MEL_BINS).map(|b| mel[b * MEL_FRAMES + 50]).collect();
        let peak = bin_energy
            .iter()
            .enumerate()
            .max_by(|a, b| a.1.partial_cmp(b.1).unwrap())
            .map(|(i, _)| i)
            .unwrap();
        // 1 kHz is mel 15 of 45.2 → bin ~26 of 80.
        assert!((20..=32).contains(&peak), "peak bin {peak}");
    }

    #[test]
    fn windows_group_under_cap() {
        let chunks = vec![(0, 100), (200, 300), (10_000, 10_100)];
        assert_eq!(
            group_windows(&chunks, 1000),
            vec![(0, 300), (10_000, 10_100)]
        );
        assert!(group_windows(&[], 1000).is_empty());
    }

    /// Real-model smoke (manual): JFK clip must transcribe near-exact.
    /// MM_SPEECH_WHISPER_DIR=~/workspace/mm-speech-models/whisper-base \
    /// cargo test --features asr-ort whisper_jfk -- --ignored --nocapture
    #[test]
    #[ignore]
    fn whisper_jfk_smoke() {
        let dir = std::env::var("MM_SPEECH_WHISPER_DIR").expect("set MM_SPEECH_WHISPER_DIR");
        let wav = std::env::var("MM_SPEECH_JFK_WAV")
            .unwrap_or_else(|_| "/home/hatch/workspace/mm-cut-models/jfk16k.wav".to_string());
        let t = transcribe_wav_file(
            &format!("{dir}/encoder_model_quantized.onnx"),
            &format!("{dir}/decoder_model_merged_quantized.onnx"),
            &format!("{dir}/vocab.json"),
            &wav,
            "en",
        )
        .expect("whisper transcription must succeed");
        println!("whisper jfk: lang={} text={:?}", t.language, t.text);
        assert!(t.text.contains("my fellow Americans"), "{}", t.text);
        assert!(t.text.contains("ask not what your country"), "{}", t.text);
    }
}
