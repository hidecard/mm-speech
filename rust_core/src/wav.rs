//! Pure-std WAV decode/encode + resampling. WAV is the format every
//! platform can transcribe with no FFmpeg and no extra crates: PCM
//! 8/16/24/32-bit and IEEE float 32/64, mono or multi-channel (downmixed
//! to mono), any sample rate (linear-resampled to the model's 16 kHz).
//! Compressed formats (mp3/m4a/ogg/video) go through FFmpeg extraction
//! into WAV first — see `ffmpeg.rs`.

/// Decoded mono audio.
pub struct Audio {
    pub samples: Vec<f32>,
    pub sample_rate: u32,
}

fn u16le(b: &[u8]) -> u16 {
    u16::from_le_bytes([b[0], b[1]])
}
fn u32le(b: &[u8]) -> u32 {
    u32::from_le_bytes([b[0], b[1], b[2], b[3]])
}

/// Decode a WAV file's bytes to mono f32 samples in [-1, 1].
pub fn decode_wav(bytes: &[u8]) -> Result<Audio, String> {
    if bytes.len() < 44 || &bytes[0..4] != b"RIFF" || &bytes[8..12] != b"WAVE" {
        return Err("not a WAV file (missing RIFF/WAVE header)".to_string());
    }
    let mut fmt: Option<(u16, u16, u32, u16)> = None; // format, channels, rate, bits
    let mut data: Option<&[u8]> = None;
    let mut pos = 12usize;
    while pos + 8 <= bytes.len() {
        let chunk = &bytes[pos..pos + 4];
        let size = u32le(&bytes[pos + 4..pos + 8]) as usize;
        let body_start = pos + 8;
        let body_end = (body_start + size).min(bytes.len());
        let body = &bytes[body_start..body_end];
        match chunk {
            b"fmt " => {
                if body.len() < 16 {
                    return Err("WAV fmt chunk too short".to_string());
                }
                let mut format = u16le(&body[0..2]);
                // WAVE_FORMAT_EXTENSIBLE: real format is the first two
                // bytes of the SubFormat GUID at offset 24.
                if format == 0xFFFE && body.len() >= 26 {
                    format = u16le(&body[24..26]);
                }
                fmt = Some((
                    format,
                    u16le(&body[2..4]),
                    u32le(&body[4..8]),
                    u16le(&body[14..16]),
                ));
            }
            b"data" => data = Some(body),
            _ => {}
        }
        // Saturating: a corrupt chunk size near u32::MAX must not
        // overflow usize on 32-bit targets.
        pos = body_start.saturating_add(size).saturating_add(size % 2);
    }
    let (format, channels, sample_rate, bits) = fmt.ok_or("WAV missing fmt chunk")?;
    let data = data.ok_or("WAV missing data chunk")?;
    if channels == 0 || channels > 8 {
        return Err(format!("unsupported WAV channel count {channels}"));
    }
    if !(4_000..=192_000).contains(&sample_rate) {
        return Err(format!("unsupported WAV sample rate {sample_rate}"));
    }
    // v1.0 long-audio guard: cap decoded duration at 4 hours so a
    // corrupt/huge file cannot OOM the phone.
    let max_frames = sample_rate as u64 * 4 * 3600;
    if (data.len() as u64) > max_frames * (bits as u64 / 8).max(1) * channels as u64 {
        return Err("audio is longer than 4 hours; split it first".to_string());
    }
    // Validate the encoding up front: an unsupported format with an
    // empty data chunk used to slip through as Ok(empty samples),
    // and empty audio must error here, not as a silent transcript.
    if !matches!(
        (format, bits),
        (1, 8) | (1, 16) | (1, 24) | (1, 32) | (3, 32) | (3, 64)
    ) {
        return Err(format!(
            "unsupported WAV encoding: format {format}, {bits} bits \
             (need PCM 8/16/24/32 or float 32/64)"
        ));
    }
    if data.is_empty() {
        return Err("WAV file contains no audio data".to_string());
    }
    let width = (bits / 8) as usize;
    let frame_bytes = width * channels as usize;
    let frames = data.len() / frame_bytes;
    let mut samples = Vec::with_capacity(frames);
    for f in 0..frames {
        let mut sum = 0f32;
        for ch in 0..channels as usize {
            let off = f * frame_bytes + ch * width;
            let raw = &data[off..off + width];
            let value = match (format, bits) {
                (1, 8) => (raw[0] as f32 - 128.0) / 128.0,
                (1, 16) => i16::from_le_bytes([raw[0], raw[1]]) as f32 / 32768.0,
                (1, 24) => {
                    let v = (raw[0] as i32) | ((raw[1] as i32) << 8) | ((raw[2] as i32) << 16);
                    let v = if v & 0x80_0000 != 0 {
                        v - 0x100_0000
                    } else {
                        v
                    };
                    v as f32 / 8_388_608.0
                }
                (1, 32) => {
                    i32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]]) as f32 / 2_147_483_648.0
                }
                (3, 32) => f32::from_le_bytes([raw[0], raw[1], raw[2], raw[3]]),
                (3, 64) => f64::from_le_bytes([
                    raw[0], raw[1], raw[2], raw[3], raw[4], raw[5], raw[6], raw[7],
                ]) as f32,
                _ => {
                    return Err(format!(
                        "unsupported WAV encoding: format {format}, {bits} bits \
                         (need PCM 8/16/24/32 or float 32/64)"
                    ))
                }
            };
            // Float WAVs can carry NaN/inf (corrupt file): sanitize
            // to silence instead of poisoning VAD/model input.
            sum += if value.is_finite() { value } else { 0.0 };
        }
        samples.push((sum / channels as f32).clamp(-1.0, 1.0));
    }
    Ok(Audio {
        samples,
        sample_rate,
    })
}

/// Linear-interpolation resample. Adequate for speech ASR input (the
/// model front-end is a log-mel filterbank); FFmpeg extraction already
/// delivers true 16 kHz for compressed sources.
pub fn resample_linear(samples: &[f32], from_rate: u32, to_rate: u32) -> Vec<f32> {
    if samples.is_empty() || from_rate == 0 || to_rate == 0 || from_rate == to_rate {
        return samples.to_vec();
    }
    let ratio = from_rate as f64 / to_rate as f64;
    let out_len = (((samples.len() as f64) / ratio).floor() as usize).min(16_000 * 4 * 3600);
    let mut out = Vec::with_capacity(out_len);
    for i in 0..out_len {
        let pos = i as f64 * ratio;
        let idx = pos.floor() as usize;
        let frac = (pos - idx as f64) as f32;
        let a = samples[idx.min(samples.len() - 1)];
        let b = samples[(idx + 1).min(samples.len() - 1)];
        out.push(a + (b - a) * frac);
    }
    out
}

/// Encode mono f32 samples as a 16-bit PCM WAV (dictation saves,
/// FFmpeg inputs, tests).
pub fn encode_wav16(samples: &[f32], sample_rate: u32) -> Vec<u8> {
    let sample_rate = sample_rate.clamp(1, 384_000);
    let data_len = (samples.len().saturating_mul(2)).min(u32::MAX as usize) as u32;
    let mut out = Vec::with_capacity(44 + data_len as usize);
    out.extend_from_slice(b"RIFF");
    out.extend_from_slice(&36u32.saturating_add(data_len).to_le_bytes());
    out.extend_from_slice(b"WAVE");
    out.extend_from_slice(b"fmt ");
    out.extend_from_slice(&16u32.to_le_bytes());
    out.extend_from_slice(&1u16.to_le_bytes()); // PCM
    out.extend_from_slice(&1u16.to_le_bytes()); // mono
    out.extend_from_slice(&sample_rate.to_le_bytes());
    out.extend_from_slice(&sample_rate.saturating_mul(2).to_le_bytes());
    out.extend_from_slice(&2u16.to_le_bytes()); // block align
    out.extend_from_slice(&16u16.to_le_bytes()); // bits
    out.extend_from_slice(b"data");
    out.extend_from_slice(&data_len.to_le_bytes());
    for &s in samples {
        let v = (s.clamp(-1.0, 1.0) * 32767.0) as i16;
        out.extend_from_slice(&v.to_le_bytes());
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip_pcm16() {
        let samples: Vec<f32> = (0..1600).map(|i| (i as f32 * 0.01).sin() * 0.5).collect();
        let bytes = encode_wav16(&samples, 16000);
        let audio = decode_wav(&bytes).unwrap();
        assert_eq!(audio.sample_rate, 16000);
        assert_eq!(audio.samples.len(), samples.len());
        for (a, b) in audio.samples.iter().zip(samples.iter()) {
            assert!((a - b).abs() < 0.001, "{a} vs {b}");
        }
    }

    #[test]
    fn decode_float32_stereo_downmix() {
        // Hand-build a float32 stereo WAV: L=0.5, R=-0.5 → mono 0.
        let mut bytes = Vec::new();
        let frames = 100usize;
        let data_len = (frames * 2 * 4) as u32;
        bytes.extend_from_slice(b"RIFF");
        bytes.extend_from_slice(&(36 + data_len).to_le_bytes());
        bytes.extend_from_slice(b"WAVEfmt ");
        bytes.extend_from_slice(&16u32.to_le_bytes());
        bytes.extend_from_slice(&3u16.to_le_bytes());
        bytes.extend_from_slice(&2u16.to_le_bytes());
        bytes.extend_from_slice(&44100u32.to_le_bytes());
        bytes.extend_from_slice(&(44100u32 * 8).to_le_bytes());
        bytes.extend_from_slice(&8u16.to_le_bytes());
        bytes.extend_from_slice(&32u16.to_le_bytes());
        bytes.extend_from_slice(b"data");
        bytes.extend_from_slice(&data_len.to_le_bytes());
        for _ in 0..frames {
            bytes.extend_from_slice(&0.5f32.to_le_bytes());
            bytes.extend_from_slice(&(-0.5f32).to_le_bytes());
        }
        let audio = decode_wav(&bytes).unwrap();
        assert_eq!(audio.sample_rate, 44100);
        assert_eq!(audio.samples.len(), frames);
        assert!(audio.samples.iter().all(|s| s.abs() < 1e-6));
    }

    #[test]
    fn decode_rejects_non_wav() {
        assert!(decode_wav(b"ID3\x03\x00mp3 data here......").is_err());
        assert!(decode_wav(&[]).is_err());
    }

    #[test]
    fn resample_halves_and_doubles() {
        let samples = vec![0.0, 1.0, 0.0, -1.0];
        let down = resample_linear(&samples, 32000, 16000);
        assert_eq!(down.len(), 2);
        let up = resample_linear(&samples, 8000, 16000);
        assert_eq!(up.len(), 8);
        assert_eq!(resample_linear(&samples, 16000, 16000), samples);
    }
}
