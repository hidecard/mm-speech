//! Translation into Myanmar with SMaLL-100 (MIT), ONNX Runtime
//! in-process behind the `asr-ort` feature — same shared environment
//! as the other engines (see `ort_env.rs`).
//!
//! Why SMaLL-100: it is the best permissively-licensed pure-ONNX
//! option that translates directly into Burmese (`my`) from
//! English/Chinese/Japanese/Korean/Thai. NLLB-200 is CC BY-NC
//! (rejected), Opus-MT into Burmese is effectively unusable
//! (eng-mya BLEU ~0.2), MADLAD-400 is Apache-2.0 but ~4.7 GB int8
//! ONNX, and Tencent Hy-MT (Apache-2.0, better quality) is
//! GGUF/llama.cpp — a second runtime, left as an owner decision.
//! SMaLL-100 int8 packs: encoder 287 MB + merged decoder 322 MB +
//! tokenizer 5.8 MB, pinned revision in catalog.rs. Expect
//! gist-level Burmese; the UI labels it as such. Beam search (4)
//! with a no-repeat-trigram guard measurably beats greedy on
//! subtitle lines in local tests.
//!
//! Tokenizer: SentencePiece-BPE from the pack's `tokenizer.json`
//! (vocab + merges), parsed with a small hand-rolled JSON reader —
//! no native tokenizer binding. Target-language token is prepended
//! to the source (SMaLL-100 convention); `</s>` ends the source.

use std::collections::HashMap;

/// Target language token for Myanmar (`__my__`).
pub const MY_TOKEN: i64 = 128065;
#[cfg(feature = "asr-ort")]
const EOS: i64 = 2;
const UNK: i64 = 3;
const METASPACE: char = '▁';

/// SentencePiece-BPE tokenizer (encode + decode).
pub struct BpeTokenizer {
    vocab: HashMap<String, i64>,
    id_to_token: Vec<String>,
    merge_rank: HashMap<(String, String), u32>,
    special_ids: std::collections::HashSet<i64>,
}

// ---- Minimal JSON reader (objects/arrays/strings/numbers/bools) ---

#[derive(Debug, Clone)]
enum MtJson {
    Null,
    Bool(bool),
    Num(f64),
    Str(String),
    Arr(Vec<MtJson>),
    Obj(Vec<(String, MtJson)>),
}

impl MtJson {
    fn get(&self, key: &str) -> Option<&MtJson> {
        match self {
            MtJson::Obj(pairs) => pairs.iter().find(|(k, _)| k == key).map(|(_, v)| v),
            _ => None,
        }
    }
    fn as_str(&self) -> Option<&str> {
        match self {
            MtJson::Str(s) => Some(s),
            _ => None,
        }
    }
    fn as_i64(&self) -> Option<i64> {
        match self {
            MtJson::Num(n) => Some(*n as i64),
            _ => None,
        }
    }
    fn as_arr(&self) -> Option<&[MtJson]> {
        match self {
            MtJson::Arr(a) => Some(a),
            _ => None,
        }
    }
}

fn parse_json(text: &str) -> Result<MtJson, String> {
    let chars: Vec<char> = text.chars().collect();
    let mut pos = 0usize;
    fn skip_ws(chars: &[char], pos: &mut usize) {
        while *pos < chars.len() && chars[*pos].is_whitespace() {
            *pos += 1;
        }
    }
    fn parse_string(chars: &[char], pos: &mut usize) -> Result<String, String> {
        if *pos >= chars.len() || chars[*pos] != '"' {
            return Err(format!("tokenizer JSON: expected string at {pos}"));
        }
        *pos += 1;
        let mut out = String::new();
        loop {
            if *pos >= chars.len() {
                return Err("tokenizer JSON: unterminated string".to_string());
            }
            let c = chars[*pos];
            *pos += 1;
            match c {
                '"' => return Ok(out),
                '\\' => {
                    if *pos >= chars.len() {
                        return Err("tokenizer JSON: bad escape".to_string());
                    }
                    let e = chars[*pos];
                    *pos += 1;
                    match e {
                        '"' => out.push('"'),
                        '\\' => out.push('\\'),
                        '/' => out.push('/'),
                        'b' => out.push('\u{0008}'),
                        'f' => out.push('\u{000c}'),
                        'n' => out.push('\n'),
                        'r' => out.push('\r'),
                        't' => out.push('\t'),
                        'u' => {
                            let hex = |chars: &[char], pos: &mut usize| -> Result<u32, String> {
                                if *pos + 4 > chars.len() {
                                    return Err("tokenizer JSON: bad \\u".to_string());
                                }
                                let s: String = chars[*pos..*pos + 4].iter().collect();
                                *pos += 4;
                                u32::from_str_radix(&s, 16)
                                    .map_err(|_| "tokenizer JSON: bad \\u".to_string())
                            };
                            let mut cp = hex(chars, pos)?;
                            if (0xd800..0xdc00).contains(&cp)
                                && *pos + 1 < chars.len()
                                && chars[*pos] == '\\'
                                && chars[*pos + 1] == 'u'
                            {
                                *pos += 2;
                                let lo = hex(chars, pos)?;
                                if (0xdc00..0xe000).contains(&lo) {
                                    cp = 0x10000 + ((cp - 0xd800) << 10) + (lo - 0xdc00);
                                } else {
                                    // Lone high surrogate: replacement
                                    // char below (lo - 0xdc00 underflowed).
                                    cp = 0xfffd;
                                }
                            }
                            out.push(char::from_u32(cp).unwrap_or('\u{fffd}'));
                        }
                        _ => return Err("tokenizer JSON: unknown escape".to_string()),
                    }
                }
                _ => out.push(c),
            }
        }
    }
    fn parse_value(chars: &[char], pos: &mut usize, depth: usize) -> Result<MtJson, String> {
        // Depth cap: deeply nested corrupt JSON must error, not
        // overflow the stack and abort the app.
        if depth > 128 {
            return Err("tokenizer JSON: nested too deeply".to_string());
        }
        skip_ws(chars, pos);
        if *pos >= chars.len() {
            return Err("tokenizer JSON: unexpected end".to_string());
        }
        match chars[*pos] {
            '{' => {
                *pos += 1;
                let mut pairs = Vec::new();
                skip_ws(chars, pos);
                if *pos < chars.len() && chars[*pos] == '}' {
                    *pos += 1;
                    return Ok(MtJson::Obj(pairs));
                }
                loop {
                    skip_ws(chars, pos);
                    let key = parse_string(chars, pos)?;
                    skip_ws(chars, pos);
                    if *pos >= chars.len() || chars[*pos] != ':' {
                        return Err("tokenizer JSON: expected ':'".to_string());
                    }
                    *pos += 1;
                    let value = parse_value(chars, pos, depth + 1)?;
                    pairs.push((key, value));
                    skip_ws(chars, pos);
                    match chars.get(*pos) {
                        Some(',') => *pos += 1,
                        Some('}') => {
                            *pos += 1;
                            return Ok(MtJson::Obj(pairs));
                        }
                        _ => return Err("tokenizer JSON: expected ',' or '}'".to_string()),
                    }
                }
            }
            '[' => {
                *pos += 1;
                let mut items = Vec::new();
                skip_ws(chars, pos);
                if *pos < chars.len() && chars[*pos] == ']' {
                    *pos += 1;
                    return Ok(MtJson::Arr(items));
                }
                loop {
                    items.push(parse_value(chars, pos, depth + 1)?);
                    skip_ws(chars, pos);
                    match chars.get(*pos) {
                        Some(',') => *pos += 1,
                        Some(']') => {
                            *pos += 1;
                            return Ok(MtJson::Arr(items));
                        }
                        _ => return Err("tokenizer JSON: expected ',' or ']'".to_string()),
                    }
                }
            }
            '"' => Ok(MtJson::Str(parse_string(chars, pos)?)),
            't' | 'f' | 'n' => {
                let (lit, value) = match chars[*pos] {
                    't' => ("true", MtJson::Bool(true)),
                    'f' => ("false", MtJson::Bool(false)),
                    _ => ("null", MtJson::Null),
                };
                if chars[*pos..].iter().take(lit.len()).collect::<String>() != lit {
                    return Err(format!("tokenizer JSON: bad literal, expected {lit}"));
                }
                *pos += lit.len();
                Ok(value)
            }
            _ => {
                let start = *pos;
                while *pos < chars.len()
                    && (chars[*pos].is_ascii_digit()
                        || matches!(chars[*pos], '-' | '+' | '.' | 'e' | 'E'))
                {
                    *pos += 1;
                }
                let s: String = chars[start..*pos].iter().collect();
                s.parse::<f64>()
                    .map(MtJson::Num)
                    .map_err(|_| format!("tokenizer JSON: bad number {s}"))
            }
        }
    }
    let value = parse_value(&chars, &mut pos, 0)?;
    skip_ws(&chars, &mut pos);
    if pos != chars.len() {
        return Err("tokenizer JSON: trailing data after root value".to_string());
    }
    Ok(value)
}

impl BpeTokenizer {
    /// Parse the pack's `tokenizer.json` (model.vocab + model.merges
    /// + added_tokens specials).
    pub fn from_json(text: &str) -> Result<BpeTokenizer, String> {
        let root = parse_json(text)?;
        let model = root
            .get("model")
            .ok_or_else(|| "tokenizer JSON: no model".to_string())?;
        let vocab_obj = model
            .get("vocab")
            .ok_or_else(|| "tokenizer JSON: no model.vocab".to_string())?;
        let mut vocab: HashMap<String, i64> = HashMap::new();
        let mut max_id = 0i64;
        if let MtJson::Obj(pairs) = vocab_obj {
            for (piece, id) in pairs {
                match id {
                    MtJson::Num(n) if n.is_finite() && *n >= 0.0 && n.fract() == 0.0 => {
                        let id = *n as i64;
                        vocab.insert(piece.clone(), id);
                        max_id = max_id.max(id);
                    }
                    _ => {
                        return Err(format!(
                            "tokenizer JSON: vocab id for {piece:?} is not a \
                             non-negative integer"
                        ))
                    }
                }
            }
        }
        if vocab.is_empty() || max_id > 1_000_000 {
            return Err("tokenizer JSON: empty or oversized vocab".to_string());
        }
        let mut id_to_token = vec![String::new(); (max_id + 1) as usize];
        for (piece, id) in &vocab {
            if *id >= 0 {
                id_to_token[*id as usize] = piece.clone();
            }
        }
        let mut merge_rank: HashMap<(String, String), u32> = HashMap::new();
        if let Some(merges) = model.get("merges").and_then(|m| m.as_arr()) {
            for (i, m) in merges.iter().enumerate() {
                let pair = match m {
                    MtJson::Str(s) => {
                        let mut parts = s.splitn(2, ' ');
                        match (parts.next(), parts.next()) {
                            (Some(a), Some(b)) => Some((a.to_string(), b.to_string())),
                            _ => None,
                        }
                    }
                    MtJson::Arr(pair) if pair.len() == 2 => {
                        match (pair[0].as_str(), pair[1].as_str()) {
                            (Some(a), Some(b)) => Some((a.to_string(), b.to_string())),
                            _ => None,
                        }
                    }
                    _ => None,
                };
                if let Some(pair) = pair {
                    merge_rank.insert(pair, i as u32);
                }
            }
        }
        let mut special_ids = std::collections::HashSet::new();
        if let Some(added) = root.get("added_tokens").and_then(|a| a.as_arr()) {
            for token in added {
                let special = matches!(token.get("special"), Some(MtJson::Bool(true)));
                if special {
                    if let Some(id) = token.get("id").and_then(|v| v.as_i64()) {
                        special_ids.insert(id);
                    }
                }
            }
        }
        Ok(BpeTokenizer {
            vocab,
            id_to_token,
            merge_rank,
            special_ids,
        })
    }

    fn normalize(text: &str) -> String {
        // Fullwidth forms the SentencePiece nmt_nfkc normalizer folds
        // to ASCII (subset that matters for subtitle text).
        text.chars()
            .map(|c| match c {
                '，' => ',',
                '？' => '?',
                '！' => '!',
                '：' => ':',
                '；' => ';',
                '（' => '(',
                '）' => ')',
                '％' => '%',
                '　' => ' ',
                _ => c,
            })
            .collect()
    }

    fn bpe(&self, word: &str) -> Vec<String> {
        let mut symbols: Vec<String> = word.chars().map(|c| c.to_string()).collect();
        while symbols.len() > 1 {
            let mut best_rank = u32::MAX;
            let mut best_i: Option<usize> = None;
            for i in 0..symbols.len() - 1 {
                if let Some(&rank) = self
                    .merge_rank
                    .get(&(symbols[i].clone(), symbols[i + 1].clone()))
                {
                    if rank < best_rank {
                        best_rank = rank;
                        best_i = Some(i);
                    }
                }
            }
            let Some(i) = best_i else { break };
            let merged = format!("{}{}", symbols[i], symbols[i + 1]);
            symbols[i] = merged;
            symbols.remove(i + 1);
        }
        symbols
    }

    /// Text → subword ids (no language token, no `</s>`; caller adds).
    pub fn encode(&self, text: &str) -> Vec<i64> {
        let normalized = Self::normalize(text);
        let mut ids = Vec::new();
        let mut prev_unk = false;
        for piece in normalized.split_whitespace() {
            let word = format!("{METASPACE}{piece}");
            for symbol in self.bpe(&word) {
                match self.vocab.get(&symbol) {
                    Some(&id) => {
                        ids.push(id);
                        prev_unk = false;
                    }
                    None => {
                        if !prev_unk {
                            ids.push(UNK);
                        }
                        prev_unk = true;
                    }
                }
            }
        }
        ids
    }

    /// Content ids → text (specials skipped, `▁` → space).
    pub fn decode(&self, ids: &[i64]) -> String {
        let mut out = String::new();
        for &id in ids {
            if self.special_ids.contains(&id) {
                continue;
            }
            if id >= 0 && (id as usize) < self.id_to_token.len() {
                out.push_str(&self.id_to_token[id as usize]);
            }
        }
        out.replace(METASPACE, " ").trim().to_string()
    }
}

/// Split text into translation chunks at sentence boundaries so a
/// long transcript never exceeds the model's comfortable length.
/// Each chunk ≤ `max_chars` where possible.
pub fn split_chunks(text: &str, max_chars: usize) -> Vec<String> {
    let mut chunks = Vec::new();
    let mut current = String::new();
    for sentence in split_sentences(text)
        .into_iter()
        .flat_map(|s| hard_split(&s, max_chars.max(50)))
    {
        if !current.is_empty() && current.chars().count() + sentence.chars().count() > max_chars {
            chunks.push(current.trim().to_string());
            current = String::new();
        }
        if !current.is_empty() {
            current.push(' ');
        }
        current.push_str(sentence.trim());
    }
    if !current.trim().is_empty() {
        chunks.push(current.trim().to_string());
    }
    chunks
}

fn hard_split(text: &str, max_chars: usize) -> Vec<String> {
    let mut out = Vec::new();
    let mut rest = text.trim();
    while rest.chars().count() > max_chars {
        let byte_cut = rest
            .char_indices()
            .nth(max_chars)
            .map(|(i, _)| i)
            .unwrap_or(rest.len());
        let cut = rest[..byte_cut]
            .rfind(' ')
            .filter(|&i| i > byte_cut / 2)
            .unwrap_or(byte_cut);
        out.push(rest[..cut].trim().to_string());
        rest = rest[cut..].trim();
    }
    if !rest.is_empty() {
        out.push(rest.to_string());
    }
    out
}

fn split_sentences(text: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut current = String::new();
    for c in text.chars() {
        current.push(c);
        if matches!(c, '.' | '!' | '?' | '。' | '！' | '？' | '\n') {
            out.push(std::mem::take(&mut current));
        }
    }
    if !current.trim().is_empty() {
        out.push(current);
    }
    out.into_iter().filter(|s| !s.trim().is_empty()).collect()
}

/// No-repeat-trigram guard: token ids that would repeat an earlier
/// trigram in `out` (M2M-family models loop without this).
pub fn banned_trigram_tokens(out: &[i64]) -> Vec<i64> {
    if out.len() < 2 {
        return Vec::new();
    }
    let (a, b) = (out[out.len() - 2], out[out.len() - 1]);
    let mut banned = Vec::new();
    for i in 0..out.len().saturating_sub(2) {
        if out[i] == a && out[i + 1] == b {
            banned.push(out[i + 2]);
        }
    }
    banned
}

/// True when this build contains the ONNX engine.
pub fn mt_available() -> bool {
    cfg!(feature = "asr-ort")
}

#[cfg(not(feature = "asr-ort"))]
mod imp {
    pub fn translate_to_myanmar(
        _encoder_path: &str,
        _decoder_path: &str,
        _tokenizer_path: &str,
        _text: &str,
    ) -> Result<String, String> {
        Err("This build has no ONNX engine (built without the asr-ort \
             feature). Translation cannot run."
            .to_string())
    }
}

#[cfg(feature = "asr-ort")]
mod imp {
    use super::{banned_trigram_tokens, split_chunks, BpeTokenizer, EOS, MY_TOKEN};
    use crate::ort_env::environment;
    use std::path::Path;
    use std::sync::{Mutex, OnceLock};

    /// SMaLL-100 decoder shape: 3 layers, 16 heads, head_dim 64.
    const LAYERS: usize = 3;
    const HEADS: usize = 16;
    const HEAD_DIM: usize = 64;
    const BEAM: usize = 5;
    const MAX_TOKENS: usize = 256;

    struct Cached {
        encoder_path: String,
        decoder_path: String,
        tokenizer_path: String,
        encoder: ort::session::Session,
        decoder: ort::session::Session,
        tokenizer: BpeTokenizer,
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

    /// KV tensors as owned (shape, data) so beams can clone them.
    type Kv = Vec<(Vec<usize>, Vec<f32>)>;

    fn empty_kv() -> Kv {
        (0..LAYERS * 4)
            .map(|_| (vec![1, HEADS, 0, HEAD_DIM], Vec::new()))
            .collect()
    }

    fn tensor_i64(shape: [usize; 2], data: Vec<i64>) -> Result<ort::value::Tensor<i64>, String> {
        ort::value::Tensor::from_array((shape, data.into_boxed_slice()))
            .map_err(|e| format!("tensor creation failed: {e}"))
    }

    /// One decoder step for one beam. Returns (logits, new KV with
    /// encoder entries frozen from `past` after the first step).
    fn decode_step(
        decoder: &mut ort::session::Session,
        cur: i64,
        hidden: &ort::value::DynValue,
        mask: &[i64],
        past: &Kv,
        first: bool,
    ) -> Result<(Vec<f32>, Kv), String> {
        let mut inputs: Vec<(String, ort::session::SessionInputValue)> = vec![
            (
                "input_ids".to_string(),
                tensor_i64([1, 1], vec![cur])?.into(),
            ),
            ("encoder_hidden_states".to_string(), hidden.into()),
            (
                "encoder_attention_mask".to_string(),
                tensor_i64([1, mask.len()], mask.to_vec())?.into(),
            ),
            (
                "use_cache_branch".to_string(),
                ort::value::Tensor::from_array(([1usize], vec![!first].into_boxed_slice()))
                    .map_err(|e| format!("tensor creation failed: {e}"))?
                    .into(),
            ),
        ];
        let mut idx = 0;
        for layer in 0..LAYERS {
            for kind in ["decoder", "encoder"] {
                for kv in ["key", "value"] {
                    let (shape, data) = &past[idx];
                    idx += 1;
                    let tensor = ort::value::Tensor::from_array((
                        shape.clone(),
                        data.clone().into_boxed_slice(),
                    ))
                    .map_err(|e| format!("tensor creation failed: {e}"))?;
                    inputs.push((
                        format!("past_key_values.{layer}.{kind}.{kv}"),
                        tensor.into(),
                    ));
                }
            }
        }
        let outputs = decoder
            .run(inputs)
            .map_err(|e| format!("translation decoder failed: {e}"))?;
        let logits = {
            let out = &outputs["logits"];
            let (shape, data) = out
                .try_extract_tensor::<f32>()
                .map_err(|e| format!("translation logits unreadable: {e}"))?;
            let vocab = *shape.last().unwrap_or(&0) as usize;
            if vocab == 0 || data.len() < vocab {
                return Err(format!("unexpected translation logits shape {shape:?}"));
            }
            data[data.len() - vocab..].to_vec()
        };
        let mut new_kv: Kv = Vec::with_capacity(LAYERS * 4);
        let mut idx = 0;
        for layer in 0..LAYERS {
            for kind in ["decoder", "encoder"] {
                for kv in ["key", "value"] {
                    if !first && kind == "encoder" {
                        // Present encoder KV is a placeholder after
                        // step 1; keep the frozen copy.
                        new_kv.push(past[idx].clone());
                    } else {
                        let name = format!("present.{layer}.{kind}.{kv}");
                        let out = &outputs[name.as_str()];
                        let (shape, data) = out
                            .try_extract_tensor::<f32>()
                            .map_err(|e| format!("translation KV unreadable: {e}"))?;
                        new_kv.push((shape.iter().map(|&d| d as usize).collect(), data.to_vec()));
                    }
                    idx += 1;
                }
            }
        }
        Ok((logits, new_kv))
    }

    struct Beam {
        score: f64,
        out: Vec<i64>,
        kv: Kv,
        cur: i64,
        done: bool,
    }

    fn translate_chunk(cached: &mut Cached, text: &str) -> Result<String, String> {
        let mut ids = vec![MY_TOKEN];
        ids.extend(cached.tokenizer.encode(text));
        ids.push(EOS);
        let mask = vec![1i64; ids.len()];
        let mut enc_out = cached
            .encoder
            .run(ort::inputs![
                "input_ids" => tensor_i64([1, ids.len()], ids)?,
                "attention_mask" => tensor_i64([1, mask.len()], mask.clone())?,
            ])
            .map_err(|e| format!("translation encoder failed: {e}"))?;
        let hidden = enc_out
            .remove("last_hidden_state")
            .ok_or_else(|| "translation encoder missing last_hidden_state".to_string())?;

        let mut beams = vec![Beam {
            score: 0.0,
            out: Vec::new(),
            kv: empty_kv(),
            cur: EOS,
            done: false,
        }];
        for step in 0..MAX_TOKENS {
            let mut candidates: Vec<Beam> = Vec::new();
            for beam in beams.into_iter() {
                if beam.done {
                    candidates.push(beam);
                    continue;
                }
                let (logits, kv) = decode_step(
                    &mut cached.decoder,
                    beam.cur,
                    &hidden,
                    &mask,
                    &beam.kv,
                    step == 0,
                )?;
                // Log-softmax.
                let max = logits.iter().copied().fold(f32::NEG_INFINITY, f32::max);
                let sum: f64 = logits.iter().map(|&v| ((v - max) as f64).exp()).sum();
                let log_norm = max as f64 + sum.ln();
                let banned = banned_trigram_tokens(&beam.out);
                let mut scored: Vec<(f64, i64)> = logits
                    .iter()
                    .enumerate()
                    .filter(|(id, _)| !banned.contains(&(*id as i64)))
                    .map(|(id, &v)| (v as f64 - log_norm, id as i64))
                    .collect();
                scored.sort_by(|a, b| b.0.partial_cmp(&a.0).unwrap_or(std::cmp::Ordering::Equal));
                for (logp, next) in scored.into_iter().take(BEAM) {
                    candidates.push(Beam {
                        score: beam.score + logp,
                        out: if next == EOS {
                            beam.out.clone()
                        } else {
                            let mut o = beam.out.clone();
                            o.push(next);
                            o
                        },
                        kv: kv.clone(),
                        cur: next,
                        done: next == EOS,
                    });
                }
            }
            // Prune by raw score during search; length-normalising
            // every step biases toward long, drifting hypotheses.
            // Length norm (alpha 0.6) is applied once at the end.
            candidates.sort_by(|a, b| {
                b.score
                    .partial_cmp(&a.score)
                    .unwrap_or(std::cmp::Ordering::Equal)
            });
            candidates.truncate(BEAM);
            beams = candidates;
            if beams.iter().all(|b| b.done) {
                break;
            }
        }
        let best = beams
            .into_iter()
            .max_by(|a, b| {
                let sa = a.score / (a.out.len().max(1) as f64).powf(0.6);
                let sb = b.score / (b.out.len().max(1) as f64).powf(0.6);
                sa.partial_cmp(&sb).unwrap_or(std::cmp::Ordering::Equal)
            })
            .expect("at least one beam");
        Ok(cached.tokenizer.decode(&best.out))
    }

    pub fn translate_to_myanmar(
        encoder_path: &str,
        decoder_path: &str,
        tokenizer_path: &str,
        text: &str,
    ) -> Result<String, String> {
        let text = text.trim();
        if text.is_empty() {
            return Ok(String::new());
        }
        let mut guard = slot().lock().unwrap_or_else(|e| e.into_inner());
        let needs_load = guard
            .as_ref()
            .map(|c| {
                c.encoder_path != encoder_path
                    || c.decoder_path != decoder_path
                    || c.tokenizer_path != tokenizer_path
            })
            .unwrap_or(true);
        if needs_load {
            let tokenizer_json = std::fs::read_to_string(tokenizer_path).map_err(|e| {
                format!(
                    "cannot read translation tokenizer {tokenizer_path}: {e}. \
                     Download the model pack in Models first."
                )
            })?;
            *guard = Some(Cached {
                encoder_path: encoder_path.to_string(),
                decoder_path: decoder_path.to_string(),
                tokenizer_path: tokenizer_path.to_string(),
                encoder: load_session(encoder_path, "translation encoder")?,
                decoder: load_session(decoder_path, "translation decoder")?,
                tokenizer: BpeTokenizer::from_json(&tokenizer_json)?,
            });
        }
        let cached = guard.as_mut().expect("sessions just loaded");
        let mut parts = Vec::new();
        for chunk in split_chunks(text, 220) {
            let translated = translate_chunk(cached, &chunk)?;
            if !translated.is_empty() {
                parts.push(translated);
            }
        }
        Ok(parts.join(" "))
    }
}

/// Translate `text` (any SMaLL-100 source language) into Myanmar.
pub fn translate_to_myanmar(
    encoder_path: &str,
    decoder_path: &str,
    tokenizer_path: &str,
    text: &str,
) -> Result<String, String> {
    if text.trim().is_empty() {
        return Ok(String::new());
    }
    if encoder_path.trim().is_empty()
        || decoder_path.trim().is_empty()
        || tokenizer_path.trim().is_empty()
    {
        return Err(
            "translation model path is empty. Download the model packs in Models first.".into(),
        );
    }
    imp::translate_to_myanmar(encoder_path, decoder_path, tokenizer_path, text)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tiny_tokenizer() -> BpeTokenizer {
        BpeTokenizer::from_json(
            r#"{
              "added_tokens": [
                {"id": 2, "content": "</s>", "special": true},
                {"id": 128065, "content": "__my__", "special": true}
              ],
              "model": {
                "type": "BPE",
                "vocab": {"<unk>": 3, "▁": 10, "▁H": 11, "i": 12, "▁Hi": 13, "▁မ": 14, "င်": 15, "္": 16, "ဂ": 17, "လာ": 18, "ပါ": 19},
                "merges": ["▁ H", "▁H i"]
              }
            }"#,
        )
        .unwrap()
    }

    #[test]
    fn bpe_encode_decode_round_trip() {
        let tok = tiny_tokenizer();
        assert_eq!(tok.encode("Hi"), vec![13]);
        assert_eq!(tok.decode(&[13]), "Hi");
        // Unknown chars fuse into a single <unk> (metaspace stays).
        assert_eq!(tok.encode("xyz"), vec![10, UNK]);
        // Specials are skipped on decode.
        assert_eq!(tok.decode(&[128065, 13, 2]), "Hi");
    }

    #[test]
    fn chunks_split_on_sentences() {
        let chunks = split_chunks("One. Two! Three? Four", 12);
        assert_eq!(chunks, vec!["One. Two!", "Three? Four"]);
        assert!(split_chunks("   ", 10).is_empty());
    }

    #[test]
    fn trigram_guard_bans_repeat() {
        assert_eq!(banned_trigram_tokens(&[1, 2, 3, 1, 2]), vec![3]);
        assert!(banned_trigram_tokens(&[1, 2]).is_empty());
    }

    /// Real-model smoke (manual):
    /// MM_SPEECH_SMALL100_DIR=~/workspace/mm-speech-models/small100 \
    /// cargo test --features asr-ort mt_en_my -- --ignored --nocapture
    #[test]
    #[ignore]
    fn mt_en_my_smoke() {
        let dir = std::env::var("MM_SPEECH_SMALL100_DIR").expect("set MM_SPEECH_SMALL100_DIR");
        let out = translate_to_myanmar(
            &format!("{dir}/encoder_model.onnx"),
            &format!("{dir}/decoder_model_merged.onnx"),
            &format!("{dir}/tokenizer.json"),
            "Hello, how are you today?",
        )
        .expect("translation must succeed");
        println!("mt en->my: {out}");
        assert!(out.chars().any(|c| ('\u{1000}'..='\u{109f}').contains(&c)));
    }
}
