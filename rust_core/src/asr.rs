//! Pure-std ASR text/audio logic for the freecoco Burmese engine:
//! vocabulary parsing, greedy CTC collapse, syllable detokenization,
//! energy VAD chunking (≤10 s segments — the M0 spike's key M2 design
//! point) and CER scoring for tests. No ONNX here; `engine.rs` runs the
//! model and feeds token ids into this module.

/// Syllable vocabulary: token id → token text. Id 0 is `<blank>`,
/// id 1 is `<unk>` in the freecoco export.
#[derive(Clone, Debug)]
pub struct Vocab {
    id_to_token: Vec<String>,
}

impl Vocab {
    pub fn len(&self) -> usize {
        self.id_to_token.len()
    }

    pub fn is_empty(&self) -> bool {
        self.id_to_token.is_empty()
    }

    pub fn token(&self, id: i64) -> Option<&str> {
        if id < 0 {
            return None;
        }
        self.id_to_token.get(id as usize).map(String::as_str)
    }
}

/// Parse the freecoco `vocab.json` shape: a flat JSON object mapping
/// token text → integer id (`{"<blank>": 0, "<unk>": 1, "က": 2, …}`).
/// Hand-rolled to keep the core dependency-free; handles JSON string
/// escapes including `\uXXXX` surrogate pairs.
pub fn parse_vocab(json: &str) -> Result<Vocab, String> {
    let chars: Vec<char> = json.chars().collect();
    let mut pos = 0usize;
    let mut pairs: Vec<(String, i64)> = Vec::new();

    fn skip_ws(chars: &[char], pos: &mut usize) {
        while *pos < chars.len() && chars[*pos].is_whitespace() {
            *pos += 1;
        }
    }

    fn parse_string(chars: &[char], pos: &mut usize) -> Result<String, String> {
        if *pos >= chars.len() || chars[*pos] != '"' {
            return Err(format!("vocab JSON: expected string at char {pos}"));
        }
        *pos += 1;
        let mut out = String::new();
        loop {
            if *pos >= chars.len() {
                return Err("vocab JSON: unterminated string".to_string());
            }
            let c = chars[*pos];
            *pos += 1;
            match c {
                '"' => return Ok(out),
                '\\' => {
                    if *pos >= chars.len() {
                        return Err("vocab JSON: dangling escape".to_string());
                    }
                    let esc = chars[*pos];
                    *pos += 1;
                    match esc {
                        '"' => out.push('"'),
                        '\\' => out.push('\\'),
                        '/' => out.push('/'),
                        'b' => out.push('\u{0008}'),
                        'f' => out.push('\u{000C}'),
                        'n' => out.push('\n'),
                        'r' => out.push('\r'),
                        't' => out.push('\t'),
                        'u' => {
                            let hex = |chars: &[char], pos: &mut usize| -> Result<u32, String> {
                                if *pos + 4 > chars.len() {
                                    return Err("vocab JSON: short \\u escape".to_string());
                                }
                                let s: String = chars[*pos..*pos + 4].iter().collect();
                                *pos += 4;
                                u32::from_str_radix(&s, 16)
                                    .map_err(|_| "vocab JSON: bad \\u escape".to_string())
                            };
                            let mut code = hex(chars, pos)?;
                            // Surrogate pair → single scalar.
                            if (0xD800..0xDC00).contains(&code)
                                && *pos + 6 <= chars.len()
                                && chars[*pos] == '\\'
                                && chars[*pos + 1] == 'u'
                            {
                                *pos += 2;
                                let low = hex(chars, pos)?;
                                if (0xDC00..0xE000).contains(&low) {
                                    code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
                                }
                            }
                            out.push(
                                char::from_u32(code).ok_or("vocab JSON: invalid \\u code point")?,
                            );
                        }
                        other => return Err(format!("vocab JSON: bad escape \\{other}")),
                    }
                }
                other => out.push(other),
            }
        }
    }

    skip_ws(&chars, &mut pos);
    if pos >= chars.len() || chars[pos] != '{' {
        return Err("vocab JSON: expected '{'".to_string());
    }
    pos += 1;
    loop {
        skip_ws(&chars, &mut pos);
        if pos < chars.len() && chars[pos] == '}' {
            break;
        }
        let token = parse_string(&chars, &mut pos)?;
        skip_ws(&chars, &mut pos);
        if pos >= chars.len() || chars[pos] != ':' {
            return Err("vocab JSON: expected ':'".to_string());
        }
        pos += 1;
        skip_ws(&chars, &mut pos);
        let start = pos;
        if pos < chars.len() && chars[pos] == '-' {
            pos += 1;
        }
        while pos < chars.len() && chars[pos].is_ascii_digit() {
            pos += 1;
        }
        let id: i64 = chars[start..pos]
            .iter()
            .collect::<String>()
            .parse()
            .map_err(|_| "vocab JSON: expected integer id".to_string())?;
        pairs.push((token, id));
        skip_ws(&chars, &mut pos);
        if pos < chars.len() && chars[pos] == ',' {
            pos += 1;
        } else if pos < chars.len() && chars[pos] == '}' {
            break;
        } else {
            return Err("vocab JSON: expected ',' or '}'".to_string());
        }
    }
    skip_ws(&chars, &mut pos);
    if pos < chars.len() && chars[pos] == '}' {
        pos += 1;
        skip_ws(&chars, &mut pos);
    }
    if pos != chars.len() {
        return Err("vocab JSON: trailing data after closing '}'".to_string());
    }
    if pairs.is_empty() {
        return Err("vocab JSON: empty vocabulary".to_string());
    }
    {
        let mut seen_ids = std::collections::HashSet::new();
        let mut seen_tokens = std::collections::HashSet::new();
        for (token, id) in &pairs {
            if !seen_ids.insert(*id) {
                return Err(format!("vocab JSON: duplicate id {id}"));
            }
            if !seen_tokens.insert(token) {
                return Err(format!("vocab JSON: duplicate token {token:?}"));
            }
        }
    }
    let max_id = pairs.iter().map(|(_, id)| *id).max().unwrap_or(-1);
    if !(0..=1_000_000).contains(&max_id) {
        return Err(format!("vocab JSON: implausible max id {max_id}"));
    }
    let mut id_to_token = vec![String::new(); (max_id + 1) as usize];
    for (token, id) in pairs {
        if id < 0 {
            return Err(format!("vocab JSON: negative id {id}"));
        }
        id_to_token[id as usize] = token;
    }
    Ok(Vocab { id_to_token })
}

/// Greedy CTC collapse: drop blanks (id 0) and merge repeated ids.
/// This is exactly the decode the M0 spike measured (CER 1.50%).
pub fn ctc_collapse(ids: &[i64]) -> Vec<i64> {
    let mut out = Vec::new();
    let mut prev: Option<i64> = None;
    for &id in ids {
        if Some(id) != prev && id != 0 {
            out.push(id);
        }
        prev = Some(id);
    }
    out
}

/// Turn decoded token ids into Burmese text. Syllable tokens join
/// directly (Burmese has no inter-syllable spaces); a space follows the
/// phrase/sentence punctuation tokens `၊` and `။` when the model emits
/// them. `<blank>`/`<unk>` never reach the user. The result is an
/// editable draft — the model emits no other punctuation or spacing.
pub fn detokenize(ids: &[i64], vocab: &Vocab) -> String {
    let mut out = String::new();
    for &id in ids {
        let Some(token) = vocab.token(id) else {
            continue;
        };
        if token.is_empty() || token == "<blank>" || token == "<unk>" {
            continue;
        }
        out.push_str(token);
        if token == "၊" || token == "။" {
            out.push(' ');
        }
    }
    out.trim().to_string()
}

/// One transcribed segment with media timestamps.
#[derive(Clone, Debug, PartialEq)]
pub struct Segment {
    pub start_ms: i64,
    pub end_ms: i64,
    pub text: String,
}

/// Join segment texts into one transcript (single spaces, no doubles).
pub fn join_segments(segments: &[Segment]) -> String {
    let mut out = String::new();
    for seg in segments {
        let text = seg.text.trim();
        if text.is_empty() {
            continue;
        }
        if !out.is_empty() && !out.ends_with(' ') {
            out.push(' ');
        }
        out.push_str(text);
    }
    out.trim().to_string()
}

/// VAD chunking configuration. Defaults target the M0 finding: single
/// passes over ~12 s degrade sharply (CER 11.86% vs 1.50%), naive fixed
/// cuts land mid-word and are worse — so cuts go at silence, and any
/// region still longer than `max_chunk_s` is split at its quietest
/// frame inside the allowed window.
#[derive(Clone, Copy, Debug)]
pub struct VadConfig {
    pub max_chunk_s: f32,
    /// Shortest chunk we will emit from a forced split.
    pub min_chunk_s: f32,
    /// Silence gaps shorter than this are bridged (same utterance).
    pub merge_gap_s: f32,
    /// Padding kept around speech so onsets/offsets are not clipped.
    pub pad_s: f32,
}

impl Default for VadConfig {
    fn default() -> Self {
        // Tuned on the 40-clip M0 set (2026-12-16, Rust engine):
        // pad 0.3 / gap 0.6 / max 10 s → CER 9.55% all clips,
        // 12.36% on >12 s clips, vs 9.91% / 12.72% single-pass and
        // 10.40% / 13.32% with tighter pad/gap. Wider context around
        // cuts matters more than cut placement alone.
        VadConfig {
            max_chunk_s: 10.0,
            min_chunk_s: 2.0,
            merge_gap_s: 0.6,
            pad_s: 0.3,
        }
    }
}

/// Split 16 kHz mono samples into speech chunks `(start, end)` sample
/// ranges, each ≤ `max_chunk_s`. Energy VAD: 20 ms frames, adaptive
/// threshold from the noise floor. If no frame passes the threshold
/// (very quiet recording), the whole input is chunked by quietest-frame
/// splits instead of returning nothing — the user still gets a
/// transcript attempt, never a silent empty result.
pub fn vad_chunks(samples: &[f32], sample_rate: u32, cfg: &VadConfig) -> Vec<(usize, usize)> {
    if samples.is_empty() || sample_rate == 0 {
        return Vec::new();
    }
    let sr = sample_rate as f32;
    let frame = ((sr * 0.02) as usize).max(1); // 20 ms
    let n_frames = samples.len().div_ceil(frame);
    let mut rms = vec![0f32; n_frames];
    for (i, slot) in rms.iter_mut().enumerate() {
        let start = i * frame;
        let end = (start + frame).min(samples.len());
        let mut sum = 0f64;
        for &s in &samples[start..end] {
            sum += (s as f64) * (s as f64);
        }
        *slot = (sum / (end - start) as f64).sqrt() as f32;
    }

    // Noise floor: 20th percentile frame energy. Threshold is the
    // higher of an absolute floor (avoid amplifying pure silence) and
    // a multiple of the noise floor.
    let mut sorted = rms.clone();
    sorted.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let floor = sorted[(sorted.len() as f32 * 0.2) as usize % sorted.len()];
    let peak = sorted[sorted.len() - 1];
    let threshold = (floor * 3.0).max(0.008).min(peak * 0.5);

    let speech: Vec<bool> = rms.iter().map(|&r| r > threshold).collect();
    // Sanitize config: NaN/negative/huge values must not panic or
    // hang the chunker (min > max used to underflow end - cursor).
    fn frames_of(seconds: f32, fallback: f32) -> usize {
        let s = if seconds.is_finite() && seconds >= 0.0 {
            seconds
        } else {
            fallback
        };
        ((s / 0.02) as usize).min(4 * 3600 * 50)
    }
    let merge_gap_frames = frames_of(cfg.merge_gap_s, 0.6);
    let pad_frames = frames_of(cfg.pad_s, 0.3);

    // Speech regions in frames, bridging short silences.
    let mut regions: Vec<(usize, usize)> = Vec::new();
    let mut i = 0;
    while i < n_frames {
        if !speech[i] {
            i += 1;
            continue;
        }
        let start = i;
        let mut last_speech = i;
        i += 1;
        while i < n_frames {
            if speech[i] {
                last_speech = i;
            } else if i - last_speech > merge_gap_frames {
                break;
            }
            i += 1;
        }
        regions.push((start, last_speech + 1));
    }

    if regions.is_empty() {
        // No detectable speech: chunk the whole input at quiet frames.
        regions.push((0, n_frames));
    }

    let min_frames = frames_of(cfg.min_chunk_s, 2.0).max(1);
    let max_frames = frames_of(cfg.max_chunk_s, 10.0).max(min_frames);
    let mut chunks: Vec<(usize, usize)> = Vec::new();
    for (start, end) in regions {
        let start = start.saturating_sub(pad_frames);
        let end = (end + pad_frames).min(n_frames);
        let mut cursor = start;
        while end.saturating_sub(cursor) > max_frames {
            // Split at the quietest frame in [cursor+min, cursor+max].
            let lo = (cursor + min_frames).min(end);
            let hi = (cursor + max_frames).min(end);
            let mut best = lo;
            let mut best_rms = f32::MAX;
            for (f, &r) in rms.iter().enumerate().take(hi).skip(lo) {
                if r < best_rms {
                    best_rms = r;
                    best = f;
                }
            }
            chunks.push((cursor, best));
            cursor = best;
        }
        if end > cursor {
            chunks.push((cursor, end));
        }
    }

    // Frames → samples, clamped, dropping empties. Adjacent chunks from
    // padding overlap are kept as-is (the model tolerates the small
    // overlap better than clipped onsets); timestamps stay monotonic
    // because region starts increase.
    chunks
        .into_iter()
        .map(|(s, e)| (s * frame, (e * frame).min(samples.len())))
        .filter(|(s, e)| e > s)
        .collect()
}

/// Character error rate with the M0 spike normalization (strip
/// whitespace + punctuation, lowercase), for tests and smoke checks.
pub fn cer(reference: &str, hypothesis: &str) -> f64 {
    fn normalize(text: &str) -> Vec<char> {
        text.chars()
            .filter(|c| !c.is_whitespace() && !is_punctuation(*c))
            .flat_map(|c| c.to_lowercase())
            .collect()
    }
    fn is_punctuation(c: char) -> bool {
        // ASCII punctuation + Burmese ၊ ။ (the spike stripped Unicode P*).
        c.is_ascii_punctuation() || c == '၊' || c == '။'
    }
    let r = normalize(reference);
    let h = normalize(hypothesis);
    if r.is_empty() {
        return if h.is_empty() { 0.0 } else { 1.0 };
    }
    // Levenshtein, two rows.
    let mut prev: Vec<usize> = (0..=h.len()).collect();
    let mut cur = vec![0usize; h.len() + 1];
    for (i, rc) in r.iter().enumerate() {
        cur[0] = i + 1;
        for (j, hc) in h.iter().enumerate() {
            let cost = if rc == hc { 0 } else { 1 };
            cur[j + 1] = (prev[j + 1] + 1).min(cur[j] + 1).min(prev[j] + cost);
        }
        std::mem::swap(&mut prev, &mut cur);
    }
    prev[h.len()] as f64 / r.len() as f64
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_vocab() -> Vocab {
        parse_vocab(r#"{"<blank>":0,"<unk>":1,"က":2,"ခ":3,"၊":4,"။":5,"ဂ":6}"#).unwrap()
    }

    #[test]
    fn vocab_parses_and_indexes() {
        let v = test_vocab();
        assert_eq!(v.len(), 7);
        assert_eq!(v.token(0), Some("<blank>"));
        assert_eq!(v.token(2), Some("က"));
        assert_eq!(v.token(99), None);
        assert_eq!(v.token(-1), None);
    }

    #[test]
    fn vocab_rejects_garbage() {
        assert!(parse_vocab("").is_err());
        assert!(parse_vocab("{}").is_err());
        assert!(parse_vocab(r#"{"a":"x"}"#).is_err());
        assert!(parse_vocab(r#"{"a":1"#).is_err());
    }

    #[test]
    fn vocab_unicode_escapes() {
        let v = parse_vocab(r#"{"<blank>":0,"က":1}"#).unwrap();
        assert_eq!(v.token(1), Some("က"));
    }

    #[test]
    fn ctc_collapse_drops_blanks_and_repeats() {
        assert_eq!(ctc_collapse(&[0, 2, 2, 2, 0, 3, 3, 0, 2]), vec![2, 3, 2]);
        assert_eq!(ctc_collapse(&[]), Vec::<i64>::new());
        assert_eq!(ctc_collapse(&[0, 0, 0]), Vec::<i64>::new());
        // Same id separated by blank is a genuine repeat (kept twice).
        assert_eq!(ctc_collapse(&[2, 0, 2]), vec![2, 2]);
    }

    #[test]
    fn detokenize_joins_syllables_and_spaces_punctuation() {
        let v = test_vocab();
        assert_eq!(detokenize(&[2, 3, 4, 6, 5], &v), "ကခ၊ ဂ။");
        assert_eq!(detokenize(&[1, 2, 99], &v), "က");
        assert_eq!(detokenize(&[], &v), "");
    }

    #[test]
    fn join_segments_single_spaces() {
        let segs = vec![
            Segment {
                start_ms: 0,
                end_ms: 1000,
                text: "ကခ".into(),
            },
            Segment {
                start_ms: 1000,
                end_ms: 2000,
                text: "  ".into(),
            },
            Segment {
                start_ms: 2000,
                end_ms: 3000,
                text: "ဂ။".into(),
            },
        ];
        assert_eq!(join_segments(&segs), "ကခ ဂ။");
    }

    /// Synthetic audio: tone bursts separated by silence.
    fn burst_audio(bursts: &[(f32, f32)], total_s: f32) -> Vec<f32> {
        let sr = 16000usize;
        let mut out = vec![0f32; (total_s * sr as f32) as usize];
        for &(start, dur) in bursts {
            let s = (start * sr as f32) as usize;
            let e = ((start + dur) * sr as f32) as usize;
            for (i, slot) in out.iter_mut().enumerate().take(e).skip(s) {
                *slot = 0.4 * ((i as f32) * 0.11).sin();
            }
        }
        out
    }

    #[test]
    fn vad_splits_at_silence() {
        // Two 3 s bursts with a 2 s silence between.
        let audio = burst_audio(&[(0.5, 3.0), (5.5, 3.0)], 9.0);
        let chunks = vad_chunks(&audio, 16000, &VadConfig::default());
        assert_eq!(chunks.len(), 2, "chunks: {chunks:?}");
        for (s, e) in &chunks {
            assert!(e - s <= 160_000, "chunk over 10 s");
            assert!(e > s);
        }
        // First chunk ends before the second burst starts (5.5 s).
        assert!(chunks[0].1 <= (5.5 * 16000.0) as usize);
        assert!(chunks[1].0 >= (3.5 * 16000.0) as usize);
    }

    #[test]
    fn vad_forced_split_long_speech_at_quiet_frame() {
        // 25 s continuous burst with a quiet dip at 9 s.
        let mut audio = burst_audio(&[(0.0, 25.0)], 25.0);
        for slot in audio.iter_mut().take(9 * 16000 + 8000).skip(9 * 16000) {
            *slot *= 0.02;
        }
        let chunks = vad_chunks(&audio, 16000, &VadConfig::default());
        assert!(chunks.len() >= 3, "chunks: {chunks:?}");
        for (s, e) in &chunks {
            assert!(
                (e - s) as f32 / 16000.0 <= 10.05,
                "chunk {} s",
                (e - s) / 16000
            );
        }
        // First cut lands near the 9 s dip, not mid-loud-speech.
        let cut_s = chunks[0].1 as f32 / 16000.0;
        assert!((8.5..=10.0).contains(&cut_s), "cut at {cut_s} s");
    }

    #[test]
    fn vad_silence_and_empty() {
        assert!(vad_chunks(&[], 16000, &VadConfig::default()).is_empty());
        // Pure silence: one whole-input chunk (honest attempt), not zero.
        let silence = vec![0f32; 16000 * 3];
        let chunks = vad_chunks(&silence, 16000, &VadConfig::default());
        assert_eq!(chunks.len(), 1);
    }

    #[test]
    fn cer_basics() {
        assert_eq!(cer("ကခ ဂ။", "ကခဂ"), 0.0);
        assert!(cer("ကခဂ", "ကခ") > 0.3);
        assert_eq!(cer("", ""), 0.0);
        assert_eq!(cer("", "က"), 1.0);
    }
}
