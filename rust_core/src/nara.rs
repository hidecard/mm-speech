//! Nara Mini voice-package metadata (`voice.json`) parsing and the
//! pure text/tensor math for TTS. Pure std, unit-tested offline.
//!
//! Package layout (verified firsthand 2026-12-15 from the pinned
//! Shoon `.nara`): a zip with `encoder.onnx`, `decoder.onnx`,
//! `voice.json`, `manifest.json`. `voice.json` carries the 178-symbol
//! phoneme vocab, 7 length-bucketed 256-dim style vectors with their
//! token-length centers, and the 24 kHz sample rate.
//!
//! The vocab is *phoneme symbols*, not Burmese script. Raw text is
//! converted by the ported Nara frontend in `crate::g2p` before
//! tokenization; this module only maps symbols to ids.

use std::collections::HashMap;

#[derive(Debug, Clone)]
pub struct VoiceMeta {
    pub voice: String,
    pub sample_rate: u32,
    pub centers: Vec<usize>,
    pub styles: Vec<Vec<f32>>,
    pub vocab: HashMap<char, i64>,
}

// ---- minimal JSON parser (objects/arrays/strings/numbers/bool/null)
#[derive(Debug, Clone, PartialEq)]
enum Json {
    Null,
    Bool(bool),
    Num(f64),
    Str(String),
    Arr(Vec<Json>),
    Obj(Vec<(String, Json)>),
}

struct P<'a> {
    b: &'a [u8],
    i: usize,
    depth: usize,
}
impl<'a> P<'a> {
    fn ws(&mut self) {
        while self.i < self.b.len() && self.b[self.i].is_ascii_whitespace() {
            self.i += 1;
        }
    }
    fn peek(&mut self) -> Result<u8, String> {
        self.ws();
        self.b
            .get(self.i)
            .copied()
            .ok_or("unexpected end of JSON".into())
    }
    fn value(&mut self) -> Result<Json, String> {
        // Depth cap: deeply nested corrupt JSON must error, not
        // overflow the stack and abort the app.
        self.depth += 1;
        if self.depth > 128 {
            self.depth -= 1;
            return Err("JSON nested too deeply".into());
        }
        let result = self.value_inner();
        self.depth -= 1;
        result
    }
    fn value_inner(&mut self) -> Result<Json, String> {
        match self.peek()? {
            b'{' => {
                self.i += 1;
                let mut out = Vec::new();
                if self.peek()? == b'}' {
                    self.i += 1;
                    return Ok(Json::Obj(out));
                }
                loop {
                    let k = match self.value()? {
                        Json::Str(s) => s,
                        _ => return Err("object key must be a string".into()),
                    };
                    if self.peek()? != b':' {
                        return Err("expected ':' in JSON object".into());
                    }
                    self.i += 1;
                    let v = self.value()?;
                    out.push((k, v));
                    match self.peek()? {
                        b',' => self.i += 1,
                        b'}' => {
                            self.i += 1;
                            return Ok(Json::Obj(out));
                        }
                        c => return Err(format!("unexpected '{}' in JSON object", c as char)),
                    }
                }
            }
            b'[' => {
                self.i += 1;
                let mut out = Vec::new();
                if self.peek()? == b']' {
                    self.i += 1;
                    return Ok(Json::Arr(out));
                }
                loop {
                    out.push(self.value()?);
                    match self.peek()? {
                        b',' => self.i += 1,
                        b']' => {
                            self.i += 1;
                            return Ok(Json::Arr(out));
                        }
                        c => return Err(format!("unexpected '{}' in JSON array", c as char)),
                    }
                }
            }
            b'"' => Ok(Json::Str(self.string()?)),
            b't' => self.lit("true", Json::Bool(true)),
            b'f' => self.lit("false", Json::Bool(false)),
            b'n' => self.lit("null", Json::Null),
            _ => self.number(),
        }
    }
    fn lit(&mut self, s: &str, v: Json) -> Result<Json, String> {
        if self.b[self.i..].starts_with(s.as_bytes()) {
            self.i += s.len();
            Ok(v)
        } else {
            Err(format!("invalid JSON literal, expected {s}"))
        }
    }
    fn number(&mut self) -> Result<Json, String> {
        let start = self.i;
        while self.i < self.b.len()
            && matches!(
                self.b[self.i],
                b'-' | b'+' | b'.' | b'e' | b'E' | b'0'..=b'9'
            )
        {
            self.i += 1;
        }
        std::str::from_utf8(&self.b[start..self.i])
            .ok()
            .and_then(|s| s.parse::<f64>().ok())
            .map(Json::Num)
            .ok_or_else(|| "invalid JSON number".into())
    }
    fn hex4(&mut self) -> Result<u32, String> {
        let s = self
            .b
            .get(self.i..self.i + 4)
            .ok_or("truncated \\u escape")?;
        let v = u32::from_str_radix(std::str::from_utf8(s).map_err(|_| "bad \\u escape")?, 16)
            .map_err(|_| "bad \\u escape")?;
        self.i += 4;
        Ok(v)
    }
    fn string(&mut self) -> Result<String, String> {
        self.i += 1; // opening quote
        let mut out = String::new();
        loop {
            let c = *self.b.get(self.i).ok_or("unterminated JSON string")?;
            self.i += 1;
            match c {
                b'"' => return Ok(out),
                b'\\' => {
                    let e = *self.b.get(self.i).ok_or("unterminated escape")?;
                    self.i += 1;
                    match e {
                        b'"' => out.push('"'),
                        b'\\' => out.push('\\'),
                        b'/' => out.push('/'),
                        b'b' => out.push('\u{8}'),
                        b'f' => out.push('\u{c}'),
                        b'n' => out.push('\n'),
                        b'r' => out.push('\r'),
                        b't' => out.push('\t'),
                        b'u' => {
                            let mut cp = self.hex4()?;
                            if (0xD800..0xDC00).contains(&cp)
                                && self.b.get(self.i) == Some(&b'\\')
                                && self.b.get(self.i + 1) == Some(&b'u')
                            {
                                self.i += 2;
                                let lo = self.hex4()?;
                                cp = 0x10000
                                    + ((cp - 0xD800) << 10)
                                    + (lo.wrapping_sub(0xDC00) & 0x3FF);
                            }
                            out.push(char::from_u32(cp).ok_or("invalid \\u codepoint")?);
                        }
                        _ => return Err("invalid JSON escape".into()),
                    }
                }
                _ => {
                    // copy one UTF-8 char
                    let start = self.i - 1;
                    let len = if c < 0x80 {
                        1
                    } else if c >> 5 == 0b110 {
                        2
                    } else if c >> 4 == 0b1110 {
                        3
                    } else {
                        4
                    };
                    let end = (start + len).min(self.b.len());
                    out.push_str(
                        std::str::from_utf8(&self.b[start..end])
                            .map_err(|_| "invalid UTF-8 in JSON string")?,
                    );
                    self.i = end;
                }
            }
        }
    }
}

fn get<'a>(obj: &'a [(String, Json)], key: &str) -> Option<&'a Json> {
    obj.iter().find(|(k, _)| k == key).map(|(_, v)| v)
}

/// Parse `voice.json` from a `.nara` package.
pub fn parse_voice_json(text: &str) -> Result<VoiceMeta, String> {
    let mut p = P {
        b: text.as_bytes(),
        i: 0,
        depth: 0,
    };
    let root = p.value()?;
    p.ws();
    if p.i != p.b.len() {
        return Err("voice.json has trailing data after the root object".into());
    }
    let obj = match &root {
        Json::Obj(o) => o,
        _ => return Err("voice.json root is not an object".into()),
    };
    let voice = match get(obj, "voice") {
        Some(Json::Str(s)) => s.clone(),
        _ => return Err("voice.json missing string field 'voice'".into()),
    };
    let sample_rate = match get(obj, "sample_rate") {
        Some(Json::Num(n))
            if n.is_finite() && *n >= 4000.0 && *n <= 192000.0 && n.fract() == 0.0 =>
        {
            *n as u32
        }
        _ => return Err("voice.json missing valid 'sample_rate'".into()),
    };
    let centers = match get(obj, "centers") {
        Some(Json::Arr(a)) => a
            .iter()
            .map(|v| match v {
                Json::Num(n)
                    if n.is_finite() && *n >= 0.0 && *n <= 1_000_000.0 && n.fract() == 0.0 =>
                {
                    Ok::<usize, String>(*n as usize)
                }
                _ => Err("voice.json 'centers' must be non-negative integers".into()),
            })
            .collect::<Result<Vec<_>, _>>()?,
        _ => return Err("voice.json missing array field 'centers'".into()),
    };
    let styles = match get(obj, "styles") {
        Some(Json::Arr(rows)) => rows
            .iter()
            .map(|r| match r {
                Json::Arr(vals) => vals
                    .iter()
                    .map(|v| match v {
                        Json::Num(n) if n.is_finite() => Ok::<f32, String>(*n as f32),
                        _ => Err("voice.json 'styles' must be finite numbers".into()),
                    })
                    .collect::<Result<Vec<f32>, _>>(),
                _ => Err("voice.json 'styles' must be an array of arrays".into()),
            })
            .collect::<Result<Vec<_>, _>>()?,
        _ => return Err("voice.json missing array field 'styles'".into()),
    };
    if styles.is_empty() || styles.len() != centers.len() {
        return Err(format!(
            "voice.json styles/centers mismatch: {} styles, {} centers",
            styles.len(),
            centers.len()
        ));
    }
    if styles.iter().any(|s| s.len() != 256) {
        return Err("voice.json style vectors must be 256-dim".into());
    }
    let vocab = match get(obj, "vocab") {
        Some(Json::Obj(entries)) => {
            let mut map = HashMap::new();
            for (k, v) in entries {
                let mut chars = k.chars();
                let (Some(c), None) = (chars.next(), chars.next()) else {
                    return Err(format!("voice.json vocab key {k:?} is not one symbol"));
                };
                match v {
                    Json::Num(n)
                        if n.is_finite() && *n >= 0.0 && *n <= 1_000_000.0 && n.fract() == 0.0 =>
                    {
                        map.insert(c, *n as i64);
                    }
                    _ => return Err("voice.json vocab values must be non-negative integers".into()),
                }
            }
            map
        }
        _ => return Err("voice.json missing object field 'vocab'".into()),
    };
    if vocab.is_empty() {
        return Err("voice.json vocab is empty".into());
    }
    Ok(VoiceMeta {
        voice,
        sample_rate,
        centers,
        styles,
        vocab,
    })
}

/// Pick the style vector whose token-length center is nearest.
pub fn style_for_length(meta: &VoiceMeta, token_len: usize) -> &[f32] {
    let mut best = 0usize;
    let mut best_dist = usize::MAX;
    for (i, c) in meta.centers.iter().enumerate() {
        let d = c.abs_diff(token_len);
        if d < best_dist {
            best_dist = d;
            best = i;
        }
    }
    &meta.styles[best]
}

/// Map phoneme-symbol text to vocab ids, wrapped in the Kokoro-style
/// 0 padding on both ends. Symbols outside the vocab are an honest
/// error (raw text must go through `crate::g2p` first).
pub fn tokenize_phonemes(meta: &VoiceMeta, text: &str) -> Result<Vec<i64>, String> {
    let mut ids = vec![0i64];
    let mut unknown: Vec<char> = Vec::new();
    for c in text.chars() {
        match meta.vocab.get(&c) {
            Some(id) => ids.push(*id),
            None => {
                if !unknown.contains(&c) {
                    unknown.push(c);
                }
            }
        }
    }
    if !unknown.is_empty() {
        let shown: String = unknown.iter().take(12).collect();
        return Err(format!(
            "text contains symbols outside the Nara phoneme vocab ({shown:?}); \
             refusing to guess a pronunciation"
        ));
    }
    if ids.len() == 1 {
        return Err("text produced no phoneme tokens".into());
    }
    ids.push(0);
    Ok(ids)
}

/// Convert the encoder `durations` output (int64 repeat counts,
/// one per token) to the f32 durations `expand_frames` takes.
/// Negative counts are clamped to 0 (expand_frames then applies
/// its min-1 repeat), never wrapped or fabricated.
pub fn durations_i64_to_f32(durations: &[i64]) -> Vec<f32> {
    durations.iter().map(|d| (*d).max(0) as f32).collect()
}

/// Expand a `[channels, T]` frame tensor to `[channels, F]` by
/// repeating each frame `round(duration)` times (min 1), the
/// Kokoro duration-expansion step between encoder and decoder.
pub fn expand_frames(
    frames: &[f32],
    channels: usize,
    durations: &[f32],
) -> Result<Vec<f32>, String> {
    if channels == 0 || !frames.len().is_multiple_of(channels) {
        return Err("frame tensor size does not match channels".into());
    }
    let t = frames.len() / channels;
    if durations.len() != t {
        return Err(format!(
            "durations length {} does not match frame count {t}",
            durations.len()
        ));
    }
    // Cap each repeat and sum with checked arithmetic BEFORE
    // allocating: absurd durations overflowed the sum and bypassed
    // the total cap (panic in debug, wrap in release).
    let mut total: usize = 0;
    let mut repeats: Vec<usize> = Vec::with_capacity(durations.len());
    for d in durations {
        let rep = if d.is_finite() {
            d.round().clamp(1.0, (24_000 * 600) as f32) as usize
        } else {
            1
        };
        total = total
            .checked_add(rep)
            .ok_or("TTS duration output too large (corrupt model?)")?;
        if total > 24_000 * 600 {
            return Err("TTS duration output too large (corrupt model?)".into());
        }
        repeats.push(rep);
    }
    let mut out = vec![0f32; channels * total];
    for ch in 0..channels {
        let mut dst = ch * total;
        for (frame, rep) in repeats.iter().enumerate() {
            let v = frames[ch * t + frame];
            for _ in 0..*rep {
                out[dst] = v;
                dst += 1;
            }
        }
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample() -> VoiceMeta {
        let style = vec!["0.5"; 256].join(",");
        let json = format!(
            r#"{{"voice":"shoon","sample_rate":24000,"centers":[82,202],
            "styles":[[{style}],[{style}]],
            "vocab":{{"$":0," ":16,"a":43,"ŋ":112,"\ue000":7}}}}"#
        );
        parse_voice_json(&json).unwrap()
    }

    #[test]
    fn parses_voice_json() {
        let m = sample();
        assert_eq!(m.voice, "shoon");
        assert_eq!(m.sample_rate, 24000);
        assert_eq!(m.styles[0].len(), 256);
        assert_eq!(m.vocab[&'\u{e000}'], 7);
        assert!(parse_voice_json("{}").is_err());
        assert!(parse_voice_json("not json").is_err());
    }

    #[test]
    fn style_bucket_and_tokenize() {
        let m = sample();
        assert_eq!(style_for_length(&m, 90).len(), 256);
        assert_eq!(
            tokenize_phonemes(&m, "aŋ a").unwrap(),
            vec![0, 43, 112, 16, 43, 0]
        );
        let err = tokenize_phonemes(&m, "မင်္ဂလာပါ").unwrap_err();
        assert!(err.contains("vocab"), "{err}");
    }

    #[test]
    fn expands_frames_by_duration() {
        // 2 channels x 3 frames, durations 1,2,1 -> 4 frames out.
        let frames = vec![1.0, 2.0, 3.0, 10.0, 20.0, 30.0];
        let out = expand_frames(&frames, 2, &[1.0, 2.4, 0.2]).unwrap();
        assert_eq!(out, vec![1.0, 2.0, 2.0, 3.0, 10.0, 20.0, 20.0, 30.0]);
        assert!(expand_frames(&frames, 2, &[1.0]).is_err());
    }

    #[test]
    fn converts_i64_durations() {
        // Encoder durations are int64 repeat counts (verified graph:
        // durations tensor(int64) [1,tokens]); negatives clamp to 0.
        assert_eq!(
            durations_i64_to_f32(&[1, 3, 0, -2, 12]),
            vec![1.0, 3.0, 0.0, 0.0, 12.0]
        );
        assert!(durations_i64_to_f32(&[]).is_empty());
    }
}
