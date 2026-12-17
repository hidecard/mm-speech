//! Nara Mini v1 Burmese text frontend (G2P), ported to pure-std Rust.
//!
//! Source: YeeNyunn/nara-mini-v1 `frontend/` + `synthesize.py`
//! (fetched 2026-12-15), Apache License 2.0.
//! Nara Mini v1, Copyright 2026 Nara contributors,
//! https://naraaudio.app — adapted from Kokoro (hexgrad, Apache-2.0);
//! voices developed using VoxCPM2 (OpenBMB, Apache-2.0).
//! Modified for Mm Cut (Apache-2.0 §4b): Python regexes rewritten as
//! hand-rolled scanners, TSV tables embedded as static arrays
//! (see `g2p_data.rs`), and two documented deviations:
//! 1. English words: upstream delegates to Misaki/eSpeak, which is
//!    not available in a self-contained sidecar. A small built-in
//!    lexicon covers common words; unknown Latin words are spelled
//!    letter-by-letter instead of being silently dropped.
//! 2. Burmese names from upstream `nara_names.py` are emitted as
//!    final phoneme tokens directly (upstream feeds them through
//!    eSpeak, which mangles them; the direct form is the intended
//!    pronunciation).
//!
//! Everything else — normalization, syllable splitting/parsing,
//! exceptions lexicon, mined voicing/schwa rules, number
//! verbalization, char mapping, speech splitting — follows upstream
//! behavior, verified against upstream outputs in the tests below.

use crate::g2p_data::{LEXICON, MINED_SCHWA, MINED_VOICING};

// ---------------------------------------------------------------------
// normalize (g2p_my.normalize)
// ---------------------------------------------------------------------

const INDEP_TO_A: &[(&str, &str)] = &[
    ("ဣ", "အိ"),
    ("ဤ", "အီ"),
    ("ဥ", "အု"),
    ("ဦ", "အူ"),
    ("ဧ", "အေ"),
    ("ဩ", "အော"),
    ("ဪ", "အော်"),
];

pub fn normalize(text: &str) -> String {
    let mut text = text.replace(['\u{200b}', '\u{feff}'], "");
    text = text.replace("့်", "့်");
    text = text.replace("သြော်", "ဪ");
    text = text.replace("သြ", "ဩ");
    for (a, b) in INDEP_TO_A {
        text = text.replace(a, b);
    }
    text = text.replace("င်္", "င်");
    // STACK: ([က-အ])္  ->  \1်
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::with_capacity(text.len());
    for (i, c) in chars.iter().enumerate() {
        if *c == '\u{1039}' && i > 0 && is_cons(chars[i - 1]) {
            out.push('်');
        } else {
            out.push(*c);
        }
    }
    text = out;
    text = text.replace("ဿ", "သ်သ");
    text = text.replace("၎င်း", "လည်းကောင်း");
    text = text.replace('၌', "နှိုက်").replace('၍', "ရွေ့").replace('၏', "အိ");
    text
}

fn is_cons(c: char) -> bool {
    ('\u{1000}'..='\u{1021}').contains(&c)
}
fn is_indep(c: char) -> bool {
    ('\u{1023}'..='\u{1027}').contains(&c) || c == '\u{1029}' || c == '\u{102a}'
}
const ASAT: char = '်';

// ---------------------------------------------------------------------
// split_syllables (g2p_my.split_syllables)
// ---------------------------------------------------------------------

pub fn split_syllables(text: &str) -> Vec<String> {
    let chars: Vec<char> = text.chars().collect();
    let (mut out, mut cur) = (Vec::new(), String::new());
    let mut i = 0;
    while i < chars.len() {
        let ch = chars[i];
        if is_cons(ch) || is_indep(ch) {
            let is_final = i + 1 < chars.len() && chars[i + 1] == ASAT;
            if !cur.is_empty() && !is_final {
                out.push(std::mem::take(&mut cur));
                cur.push(ch);
            } else {
                cur.push(ch);
            }
            i += 1;
        } else if "ါာိီုူေဲံ့း်ျြွှ\u{e001}".contains(ch) {
            cur.push(ch);
            i += 1;
        } else {
            if !cur.is_empty() {
                out.push(std::mem::take(&mut cur));
            }
            if ch.is_ascii_alphabetic() {
                // _LATIN_RUN: [A-Za-z][A-Za-z']*
                let start = i;
                i += 1;
                while i < chars.len() && (chars[i].is_ascii_alphabetic() || chars[i] == '\'') {
                    i += 1;
                }
                out.push(chars[start..i].iter().collect());
                continue;
            }
            out.push(ch.to_string());
            i += 1;
        }
    }
    if !cur.is_empty() {
        out.push(cur);
    }
    out
}

// ---------------------------------------------------------------------
// parse_syllable (g2p_my.parse_syllable)
// ---------------------------------------------------------------------

fn onset_of(base: char) -> Option<&'static str> {
    Some(match base {
        'က' => "k",
        'ခ' => "kʰ",
        'ဂ' | 'ဃ' => "g",
        'င' => "ŋ",
        'စ' => "s",
        'ဆ' => "sʰ",
        'ဇ' | 'ဈ' => "z",
        'ည' | 'ဉ' => "ɲ",
        'ဋ' | 'တ' => "t",
        'ဌ' | 'ထ' => "tʰ",
        'ဍ' | 'ဎ' | 'ဒ' | 'ဓ' => "d",
        'ဏ' | 'န' => "n",
        'ပ' => "p",
        'ဖ' => "pʰ",
        'ဗ' | 'ဘ' => "b",
        'မ' => "m",
        'ယ' | 'ရ' => "j",
        'လ' | 'ဠ' => "l",
        'ဝ' => "w",
        'သ' => "θ",
        'ဟ' => "h",
        'အ' => "ʔ",
        _ => return None,
    })
}

fn velar_pal(onset: &str) -> Option<&'static str> {
    match onset {
        "k" => Some("tɕ"),
        "kʰ" => Some("tɕʰ"),
        "g" => Some("dʑ"),
        _ => None,
    }
}
fn aspirate(onset: &str) -> Option<&'static str> {
    match onset {
        "m" => Some("m̥"),
        "n" => Some("n̥"),
        "ɲ" => Some("ɲ̥"),
        "ŋ" => Some("ŋ̊"),
        "l" => Some("l̥"),
        "j" => Some("ʃ"),
        "w" => Some("w̥"),
        _ => None,
    }
}

fn indep_syl(s: &str) -> Option<(&'static str, &'static str, &'static str)> {
    Some(match s {
        "ဣ" => ("ʔ", "i", "ˀ"),
        "ဤ" => ("ʔ", "i", "˧"),
        "ဥ" => ("ʔ", "u", "ˀ"),
        "ဦ" => ("ʔ", "u", "˧"),
        "ဧ" => ("ʔ", "e", "˧"),
        "ဩ" => ("ʔ", "ɔ", "˥"),
        "ဪ" => ("ʔ", "ɔ", "˧"),
        _ => return None,
    })
}

fn vowel_rhyme(vkey: &str) -> Option<(&'static str, &'static str)> {
    Some(match vkey {
        "" => ("a", "ˀ"),
        "ာ" => ("a", "˧"),
        "ိ" => ("i", "ˀ"),
        "ီ" => ("i", "˧"),
        "ု" => ("u", "ˀ"),
        "ူ" => ("u", "˧"),
        "ေ" => ("e", "˧"),
        "ဲ" => ("ɛ", "˥"),
        "ော" => ("ɔ", "˥"),
        "ို" => ("o", "˧"),
        _ => return None,
    })
}

fn final_class(c: char) -> Option<&'static str> {
    if "ကဂ".contains(c) {
        Some("F_K")
    } else if "စဇ".contains(c) {
        Some("F_S")
    } else if "တဒပဗဋဍသ".contains(c) {
        Some("F_T")
    } else if "နမဏ".contains(c) {
        Some("F_N")
    } else if c == 'င' {
        Some("F_NG")
    } else if c == 'ဉ' {
        Some("F_NY")
    } else {
        None
    }
}

fn rhyme_closed(vkey: &str, fc: &str) -> Option<&'static str> {
    Some(match (vkey, fc) {
        ("", "F_K") => "ɛʔ",
        ("", "F_S") | ("ွ", "F_S") | ("ိ", "F_S") | ("ေ", "F_T") => "ɪʔ",
        ("", "F_T") | ("ာ", "F_T") => "aʔ",
        ("ိ", "F_T") | ("ိ", "F_K") => "eɪʔ",
        ("ု", "F_T") | ("ု", "F_K") => "oʊʔ",
        ("ွ", "F_T") | ("ု", "F_S") => "ʊʔ",
        ("ို", "F_K") => "aɪʔ",
        ("ော", "F_K") => "aʊʔ",
        ("", "F_NG") | ("", "F_NY") | ("ာ", "F_NY") => "ɪɴ",
        ("", "F_N") | ("ာ", "F_N") => "aɴ",
        ("ိ", "F_NG") | ("ိ", "F_N") => "eɪɴ",
        ("ို", "F_N") | ("ို", "F_NG") => "aɪɴ",
        ("ု", "F_N") => "oʊɴ",
        ("ွ", "F_N") => "ʊɴ",
        ("ော", "F_NG") => "aʊɴ",
        _ => return None,
    })
}

/// Parse one Burmese syllable to `onset[-medial]-rhyme[-tone]`.
pub fn parse_syllable(s: &str) -> Result<String, String> {
    if let Some((o, r, t)) = indep_syl(s) {
        return Ok(format!("{o}-{r}-{t}"));
    }
    // ^([က-အ])([ျြွှ]*)([ါာိီုူေဲ]*)(?:([က-အ])်)?(ံ?)(့?)(း?)(့?)$
    let chars: Vec<char> = s.chars().collect();
    let err = || s.to_string();
    if chars.is_empty() || !is_cons(chars[0]) {
        return Err(err());
    }
    let base = chars[0];
    let mut i = 1;
    let mut meds = String::new();
    while i < chars.len() && "ျြွှ".contains(chars[i]) {
        meds.push(chars[i]);
        i += 1;
    }
    let mut vows = String::new();
    while i < chars.len() && "ါာိီုူေဲ".contains(chars[i]) {
        vows.push(chars[i]);
        i += 1;
    }
    let mut fin = None;
    if i + 1 < chars.len() && is_cons(chars[i]) && chars[i + 1] == ASAT {
        fin = Some(chars[i]);
        i += 2;
    }
    let mut take = |c: char| -> bool {
        if i < chars.len() && chars[i] == c {
            i += 1;
            true
        } else {
            false
        }
    };
    let anusvara = take('ံ');
    let dot1 = take('့');
    let visarga = take('း');
    let dot2 = take('့');
    if i != chars.len() {
        return Err(err());
    }
    let dot = dot1 || dot2;

    let mut onset = onset_of(base).ok_or_else(err)?.to_string();
    let mut medial = String::new();
    if meds.contains('ှ') {
        if let Some(a) = aspirate(&onset) {
            onset = a.to_string();
        }
    }
    if meds.contains('ျ') || meds.contains('ြ') {
        if let Some(p) = velar_pal(&onset) {
            onset = p.to_string();
        } else if onset == "ŋ" {
            onset = "ɲ".into();
        } else if onset == "ʃ" || onset == "j" {
            // unchanged
        } else {
            medial = "j".into();
        }
    }
    let mut has_w = meds.contains('ွ');
    let vows = vows.replace('ါ', "ာ");
    let mut vchars: Vec<char> = vows.chars().collect();
    vchars.sort_by_key(|c| "ေိီုူာဲ".chars().position(|x| x == *c).unwrap_or(usize::MAX));
    let vkey: String = vchars.into_iter().collect();

    let (rhyme, mut tone): (String, Option<&str>);
    if fin.is_some() || anusvara {
        let fc = if anusvara {
            Some("F_N")
        } else {
            final_class(fin.unwrap())
        };
        if fin == Some('ယ') {
            let (r, t) = if vkey == "ို" {
                ("o", "˧")
            } else {
                ("ɛ", "˧")
            };
            rhyme = r.into();
            tone = Some(t);
        } else if matches!(fin, Some('လ') | Some('ဟ')) {
            let (r, _) = vowel_rhyme(&vkey).ok_or_else(err)?;
            rhyme = r.into();
            tone = Some("˧");
        } else if fin == Some('ည') {
            rhyme = if vkey == "ေ" { "ɛ" } else { "e" }.into();
            tone = Some("˧");
        } else if let Some(fc) = fc {
            let wkey = if has_w && vkey.is_empty() && rhyme_closed("ွ", fc).is_some() {
                "ွ"
            } else {
                vkey.as_str()
            };
            if wkey == "ွ" {
                has_w = false;
            }
            let mut r = rhyme_closed(wkey, fc).ok_or_else(err)?.to_string();
            if base == 'ဝ' && vkey.is_empty() {
                r = match r.as_str() {
                    "aʔ" => "ʊʔ".into(),
                    "aɴ" => "ʊɴ".into(),
                    _ => r,
                };
            }
            tone = if r.ends_with('ʔ') { None } else { Some("˧") };
            rhyme = r;
        } else {
            return Err(err());
        }
    } else {
        let (r, t) = vowel_rhyme(&vkey).ok_or_else(err)?;
        rhyme = r.into();
        tone = Some(t);
    }
    if tone.is_some() {
        if visarga {
            tone = Some("˥");
        } else if dot {
            tone = Some("ˀ");
        }
    }
    let mut parts = vec![onset];
    if has_w {
        medial = if medial.is_empty() {
            "w".into()
        } else {
            format!("{medial}w")
        };
    }
    if !medial.is_empty() {
        parts.push(medial);
    }
    parts.push(rhyme);
    if let Some(t) = tone {
        parts.push(t.into());
    }
    Ok(parts.join("-"))
}

// ---------------------------------------------------------------------
// mined rules (g2p_my._apply_mined)
// ---------------------------------------------------------------------

fn voice_map(onset: &str) -> Option<&'static str> {
    Some(match onset {
        "k" | "kʰ" => "g",
        "s" | "sʰ" => "z",
        "t" | "tʰ" => "d",
        "p" | "pʰ" => "b",
        "tɕ" | "tɕʰ" => "dʑ",
        "θ" => "ð",
        _ => return None,
    })
}

const CLASSIFIERS: &[&str] = &[
    "ယောက်",
    "ခု",
    "ခါ",
    "နေ့",
    "ချက်",
    "ချောင်း",
    "လုံး",
    "ဖက်",
    "ကောင်",
    "ရက်",
    "မျိုး",
    "ပတ်",
    "ခေါက်",
    "စု",
    "ပါး",
    "စီး",
    "ဆူ",
    "ရွက်",
    "စောင်",
    "လက်",
    "ပင်",
    "အုပ်",
    "ထည်",
    "ခွန်း",
    "လှမ်း",
    "ဝိုင်း",
    "သျှူး",
    "ချောင်",
    "နာရီ",
    "မိနစ်",
    "လ",
    "နှစ်",
    "ကြိမ်",
    "ဦး",
    "ပုဒ်",
    "ခန်း",
    "တန်း",
];

fn tit_reduces(chunk: &[String], i: usize) -> bool {
    let nxt = &chunk[i + 1];
    if CLASSIFIERS.contains(&nxt.as_str()) {
        return true;
    }
    if i > 0 {
        let big = (&chunk[i - 1], &chunk[i]);
        if i + 2 < chunk.len() && (&chunk[i + 1], &chunk[i + 2]) == big {
            return false;
        }
        if i >= 3 && (&chunk[i - 3], &chunk[i - 2]) == big {
            return false;
        }
        if &chunk[i - 1] == nxt {
            return false;
        }
    }
    true
}

fn mined_contains(table: &[(&str, &str)], a: &str, b: &str) -> bool {
    table
        .binary_search_by(|(x, y)| (*x, *y).cmp(&(a, b)))
        .is_ok()
}

fn apply_mined(chunk: &[String], parses: Vec<Option<String>>) -> Vec<Option<String>> {
    let mut out = parses;
    for i in 0..chunk.len() {
        let Some(p) = out[i].clone() else { continue };
        let syl = &chunk[i];
        if syl == "တစ်" && i + 1 < chunk.len() && tit_reduces(chunk, i) {
            out[i] = Some("t-ə".into());
            continue;
        }
        let mut parts: Vec<String> = p.split('-').map(str::to_string).collect();
        if i > 0
            && mined_contains(MINED_VOICING, &chunk[i - 1], syl)
            && voice_map(&parts[0]).is_some()
        {
            parts[0] = voice_map(&parts[0]).unwrap().into();
            out[i] = Some(parts.join("-"));
        }
        if i + 1 < chunk.len() && mined_contains(MINED_SCHWA, &chunk[i + 1], syl) {
            out[i] = Some(format!("{}-ə", parts[0]));
        }
    }
    out
}

// ---------------------------------------------------------------------
// g2p (g2p_my.g2p)
// ---------------------------------------------------------------------

fn punct_map(s: &str) -> Option<&'static str> {
    Some(match s {
        "၊" | "," => ",",
        "။" | "." => ".",
        "?" => "?",
        "!" => "!",
        " " => " ",
        _ => return None,
    })
}

fn is_en_token(tok: &str) -> bool {
    !tok.contains('-')
        && tok.chars().any(|c| {
            c.is_ascii_alphabetic()
                || "æðθŋʒᵻˈˌː".contains(c)
                || ('\u{250}'..='\u{2af}').contains(&c)
        })
}

/// Burmese text -> space-separated phoneme syllables
/// (`onset-rhyme-tone`), punctuation, and passthrough tokens.
/// Returns (phonemes, unparseable syllables).
pub fn g2p(text: &str) -> (String, Vec<String>) {
    let text = normalize(text)
        .replace("ော်", "\u{e001}")
        .replace("ေါ်", "\u{e001}");
    let mut out: Vec<String> = Vec::new();
    let mut errors: Vec<String> = Vec::new();
    // Longest lexicon keys first (upstream sorts by length desc).
    let mut keys: Vec<&(&str, &str)> = LEXICON.iter().collect();
    keys.sort_by_key(|(k, _)| std::cmp::Reverse(k.chars().count()));
    const MIDSYL: &str = "ါာိီုူေဲံ့း်ျြွှ";

    enum Chunk {
        Phon(String),
        Raw(char),
    }
    let chars: Vec<char> = text.chars().collect();
    let mut chunks: Vec<Chunk> = Vec::new();
    let mut i = 0;
    while i < chars.len() {
        let rest: String = chars[i..].iter().collect();
        let mut hit = None;
        for (k, v) in &keys {
            if rest.starts_with(k) {
                let j = i + k.chars().count();
                if j < chars.len() && MIDSYL.contains(chars[j]) {
                    continue;
                }
                hit = Some((k.chars().count(), v.to_string()));
                break;
            }
        }
        if let Some((len, v)) = hit {
            chunks.push(Chunk::Phon(v));
            i += len;
        } else {
            chunks.push(Chunk::Raw(chars[i]));
            i += 1;
        }
    }

    fn flush(buf: &str, out: &mut Vec<String>, errors: &mut Vec<String>) {
        let syls = split_syllables(buf);
        let mut runsyl: Vec<String> = Vec::new();
        fn close_run(runsyl: &mut Vec<String>, out: &mut Vec<String>, errors: &mut Vec<String>) {
            if runsyl.is_empty() {
                return;
            }
            let mut parses = Vec::new();
            for s in runsyl.iter() {
                let parsed = if s == "\u{e001}" {
                    Ok("ʔ-ɔ-˧".to_string())
                } else if s.contains('\u{e001}') {
                    parse_syllable(&s.replace('\u{e001}', "ော")).map(|p| {
                        p.strip_suffix("ɔ-˥")
                            .map(|x| format!("{x}ɔ-˧"))
                            .unwrap_or(p)
                    })
                } else {
                    parse_syllable(s)
                };
                match parsed {
                    Ok(p) => parses.push(Some(p)),
                    Err(_) => {
                        parses.push(None);
                        errors.push(s.clone());
                    }
                }
            }
            for p in apply_mined(runsyl, parses).into_iter().flatten() {
                out.push(p);
            }
            runsyl.clear();
        }
        for syl in syls {
            let first = syl.chars().next().unwrap_or(' ');
            if is_cons(first) || is_indep(first) || syl.contains('\u{e001}') {
                runsyl.push(syl);
            } else {
                close_run(&mut runsyl, out, errors);
                if let Some(p) = punct_map(&syl) {
                    out.push(p.into());
                } else if !syl.trim().is_empty() {
                    out.push(syl);
                } else {
                    out.push(" ".into());
                }
            }
        }
        close_run(&mut runsyl, out, errors);
    }

    let mut buf = String::new();
    for chunk in chunks {
        match chunk {
            Chunk::Raw(c) => buf.push(c),
            Chunk::Phon(v) => {
                if !buf.is_empty() {
                    flush(&buf, &mut out, &mut errors);
                    buf.clear();
                }
                out.push(v);
            }
        }
    }
    if !buf.is_empty() {
        flush(&buf, &mut out, &mut errors);
    }

    // Merge: spaces between Burmese words become commas (pause),
    // punctuation deduplicates (upstream `merged` loop).
    let mut merged: Vec<String> = Vec::new();
    for (idx, tok) in out.iter().enumerate() {
        if tok == " " {
            let nxt = out[idx + 1..].iter().find(|x| *x != " ");
            let last_ok = merged
                .last()
                .is_some_and(|l| !matches!(l.as_str(), "," | "." | "?" | "!") && !is_en_token(l));
            if last_ok && nxt.is_none_or(|n| !is_en_token(n)) {
                merged.push(",".into());
            }
        } else if matches!(tok.as_str(), "." | "?" | "!" | ",") {
            match merged.last().map(String::as_str) {
                Some(",") => *merged.last_mut().unwrap() = tok.clone(),
                Some("." | "?" | "!") => {
                    if merged.last().unwrap() != tok {
                        merged.push(tok.clone());
                    }
                }
                _ => merged.push(tok.clone()),
            }
        } else {
            merged.push(tok.clone());
        }
    }
    while merged.last().is_some_and(|t| t == ",") {
        merged.pop();
    }
    while merged
        .first()
        .is_some_and(|t| matches!(t.as_str(), "," | "." | "?" | "!"))
    {
        merged.remove(0);
    }
    (merged.join(" "), errors)
}

// ---------------------------------------------------------------------
// char_map (frontend/char_map.py)
// ---------------------------------------------------------------------

fn char_map(c: &str) -> Option<&'static str> {
    Some(match c {
        "k" => "k",
        "g" => "ɡ",
        "ŋ" => "ŋ",
        "s" => "s",
        "z" => "z",
        "ɲ" => "ɲ",
        "t" => "t",
        "d" => "d",
        "n" => "n",
        "p" => "p",
        "b" => "b",
        "m" => "m",
        "j" => "j",
        "r" => "r",
        "l" => "l",
        "w" => "w",
        "θ" => "θ",
        "ð" => "ð",
        "h" => "h",
        "ʔ" => "ʔ",
        "ʃ" => "ʃ",
        "f" => "f",
        "kʰ" => "kʰ",
        "sʰ" => "sʰ",
        "tʰ" => "tʰ",
        "pʰ" => "pʰ",
        "tɕ" => "ʧ",
        "tɕʰ" => "ʧʰ",
        "dʑ" => "ʤ",
        "m̥" => "ʰm",
        "n̥" => "ʰn",
        "ɲ̥" => "ʰɲ",
        "ŋ̊" => "ʰŋ",
        "l̥" => "ʰl",
        "w̥" => "w",
        "a" => "a",
        "i" => "i",
        "u" => "u",
        "e" => "e",
        "ɛ" => "ɛ",
        "ɔ" => "ɔ",
        "o" => "o",
        "ə" => "ə",
        "ɴ" => "ɴ",
        "ʔfin" => "ʔ",
        "eɪ" => "A",
        "oʊ" => "O",
        "aɪ" => "I",
        "aʊ" => "W",
        "˧" => "→",
        "˥" => "↗",
        "ˀ" => "↓",
        _ => return None,
    })
}

fn rhyme_split(rhyme: &str) -> Option<&'static [&'static str]> {
    Some(match rhyme {
        "ɪɴ" => &["i", "ɴ"],
        "aɴ" => &["a", "ɴ"],
        "eɪɴ" => &["A", "ɴ"],
        "oʊɴ" => &["O", "ɴ"],
        "ʊɴ" => &["u", "ɴ"],
        "aɪɴ" => &["I", "ɴ"],
        "aʊɴ" => &["W", "ɴ"],
        "ɪʔ" => &["i", "ʔ"],
        "ʊʔ" => &["u", "ʔ"],
        "aʔ" => &["a", "ʔ"],
        "ɛʔ" => &["ɛ", "ʔ"],
        "eɪʔ" => &["A", "ʔ"],
        "oʊʔ" => &["O", "ʔ"],
        "aɪʔ" => &["I", "ʔ"],
        "aʊʔ" => &["W", "ʔ"],
        "a" => &["a"],
        "i" => &["i"],
        "u" => &["u"],
        "e" => &["e"],
        "ɛ" => &["ɛ"],
        "ɔ" => &["ɔ"],
        "o" => &["o"],
        "ə" => &["ə"],
        _ => return None,
    })
}

fn syl_to_chars(syl: &str) -> Result<String, ()> {
    let parts: Vec<&str> = syl.split('-').collect();
    let tone = match parts.last().copied() {
        Some(t @ ("˧" | "˥" | "ˀ")) => Some(t),
        _ => None,
    };
    let core = if tone.is_some() {
        &parts[..parts.len() - 1]
    } else {
        &parts[..]
    };
    if core.len() < 2 {
        return Err(());
    }
    let (onset, meds, rhyme) = (core[0], &core[1..core.len() - 1], core[core.len() - 1]);
    let mut out = String::new();
    out.push_str(char_map(onset).ok_or(())?);
    for m in meds {
        out.push_str(char_map(m).ok_or(())?);
    }
    for c in rhyme_split(rhyme).ok_or(())? {
        out.push_str(char_map(c).unwrap_or(c));
    }
    if let Some(t) = tone {
        out.push_str(char_map(t).ok_or(())?);
    }
    Ok(out)
}

/// Phoneme syllables -> vocab symbol string (nara_frontend.phonemize).
pub fn phonemize(text: &str) -> String {
    let (phon, _errors) = g2p(text);
    let mut out: Vec<String> = Vec::new();
    for tok in phon.split_whitespace() {
        if matches!(tok, "," | "." | "?" | "!") {
            out.push(tok.into());
        } else if tok.chars().count() == 1
            && ('\u{e100}'..'\u{e200}').contains(&tok.chars().next().unwrap())
        {
            out.push(tok.into()); // name placeholder, restored by caller
        } else if tok.contains('-') {
            if let Ok(s) = syl_to_chars(tok) {
                out.push(s);
            }
        } else if rhyme_split(tok).is_some() || is_en_token(tok) {
            out.push(tok.into());
        } else if tok
            .chars()
            .next()
            .is_some_and(|c| c.is_alphanumeric() && !c.is_numeric())
        {
            if let Ok(s) = syl_to_chars(tok) {
                out.push(s);
            }
        }
    }
    out.join(" ")
}

// ---------------------------------------------------------------------
// numbers (frontend/my_numbers.py)
// ---------------------------------------------------------------------

const DIGITS: [&str; 10] = [
    "သုည",
    "တစ်",
    "နှစ်",
    "သုံး",
    "လေး",
    "ငါး",
    "ခြောက်",
    "ခုနစ်",
    "ရှစ်",
    "ကိုး",
];

fn below_lakh(n: u64) -> String {
    let s = n.to_string();
    let parts: Vec<(u64, usize)> = s
        .chars()
        .enumerate()
        .filter_map(|(i, ch)| {
            let d = ch.to_digit(10)? as u64;
            (d != 0).then_some((d, s.len() - 1 - i))
        })
        .collect();
    let mut words = String::new();
    for (j, (d, place)) in parts.iter().enumerate() {
        if *place == 0 {
            words.push_str(DIGITS[*d as usize]);
            continue;
        }
        let mut unit = match place {
            1 => "ဆယ်",
            2 => "ရာ",
            3 => "ထောင်",
            _ => "သောင်း",
        };
        if j < parts.len() - 1 {
            unit = match unit {
                "ဆယ်" => "ဆယ့်",
                "ရာ" => "ရာ့",
                "ထောင်" => "ထောင့်",
                u => u,
            };
        }
        if !(*d == 1 && *place == 1 && j == 0) {
            words.push_str(DIGITS[*d as usize]);
        }
        words.push_str(unit);
    }
    words
}

fn number_words(n: u64) -> String {
    if n == 0 {
        return DIGITS[0].into();
    }
    if n < 100_000 {
        return below_lakh(n);
    }
    let (lakhs, rest) = (n / 100_000, n % 100_000);
    let mut out = number_words(lakhs);
    out.push_str("သိန်း");
    if rest != 0 {
        out.push_str(&below_lakh(rest));
    }
    out
}

fn digit_by_digit(s: &str) -> String {
    s.chars()
        .filter_map(|c| c.to_digit(10))
        .map(|d| DIGITS[d as usize])
        .collect::<Vec<_>>()
        .join(" ")
}

fn is_num_digit(c: char) -> bool {
    c.is_ascii_digit() || ('\u{1040}'..='\u{1049}').contains(&c)
}
fn to_ascii_digits(s: &str) -> String {
    s.chars()
        .map(|c| {
            if ('\u{1040}'..='\u{1049}').contains(&c) {
                char::from_digit(c as u32 - 0x1040, 10).unwrap()
            } else {
                c
            }
        })
        .collect()
}

/// Verbalize numeric expressions as Burmese words (my_numbers.verbalize).
pub fn verbalize(text: &str) -> String {
    if !text.chars().any(is_num_digit) {
        return text.into();
    }
    // _WA_RUN: ဝ inside a Myanmar-digit run reads as ၀.
    let chars: Vec<char> = text.chars().collect();
    let mut stage = String::new();
    let mut i = 0;
    while i < chars.len() {
        let wa_ok = |idx: usize| {
            chars[idx] == 'ဝ'
                && chars
                    .get(idx + 1)
                    .is_none_or(|n| !('\u{102b}'..='\u{103e}').contains(n))
        };
        if ('\u{1040}'..='\u{1049}').contains(&chars[i]) || wa_ok(i) {
            let start = i;
            while i < chars.len() && (('\u{1040}'..='\u{1049}').contains(&chars[i]) || wa_ok(i)) {
                i += 1;
            }
            let run: String = chars[start..i].iter().collect();
            if run.chars().any(|c| ('\u{1040}'..='\u{1049}').contains(&c)) {
                stage.push_str(&run.replace('ဝ', "၀"));
            } else {
                stage.push_str(&run);
            }
        } else {
            stage.push(chars[i]);
            i += 1;
        }
    }

    // _NUM substitution, hand-scanned.
    let chars: Vec<char> = stage.chars().collect();
    let mut out = String::new();
    let mut i = 0;
    while i < chars.len() {
        if !is_num_digit(chars[i]) {
            out.push(chars[i]);
            i += 1;
            continue;
        }
        // int part: \d{1,3}(,\d{3})+  |  \d+
        let start = i;
        let mut j = i;
        while j < chars.len() && is_num_digit(chars[j]) {
            j += 1;
        }
        let first_len = j - i;
        let mut int_end = j;
        if first_len <= 3 {
            let mut k = j;
            let mut groups = 0;
            while k + 4 <= chars.len()
                && chars[k] == ','
                && chars[k + 1..k + 4].iter().all(|c| is_num_digit(*c))
                && chars.get(k + 4).is_none_or(|c| !is_num_digit(*c))
            {
                k += 4;
                groups += 1;
            }
            if groups > 0 {
                int_end = k;
            }
        }
        let int_raw: String = chars[start..int_end].iter().collect();
        let mut k = int_end;
        // frac
        let mut frac = None;
        if k < chars.len() && chars[k] == '.' {
            let mut m = k + 1;
            while m < chars.len() && is_num_digit(chars[m]) {
                m += 1;
            }
            if m > k + 1 {
                frac = Some(chars[k + 1..m].iter().collect::<String>());
                k = m;
            }
        }
        // k suffix
        let mut kilo = false;
        if k < chars.len()
            && matches!(chars[k], 'k' | 'K')
            && chars.get(k + 1).is_none_or(|c| !c.is_ascii_alphabetic())
        {
            kilo = true;
            k += 1;
        }
        // pct
        let mut pct = false;
        {
            let mut m = k;
            if m < chars.len() && chars[m].is_whitespace() && chars[m] != '\n' {
                m += 1;
            }
            if m < chars.len() && chars[m] == '%' {
                pct = true;
                k = m + 1;
            }
        }
        // currency
        let mut cur = false;
        {
            let mut m = k;
            if m < chars.len() && chars[m].is_whitespace() && chars[m] != '\n' {
                m += 1;
            }
            let rest: String = chars[m..].iter().collect();
            for word in [
                "Kyats", "kyats", "Kyat", "kyat", "MMK", "mmk", "Ks", "KS", "ks",
            ] {
                if let Some(after) = rest.strip_prefix(word) {
                    if after
                        .chars()
                        .next()
                        .is_none_or(|c| !c.is_alphanumeric() && c != '_')
                    {
                        cur = true;
                        k = m + word.len();
                        break;
                    }
                }
            }
        }
        let raw = to_ascii_digits(&int_raw).replace(',', "");
        // Upstream precedence: (len>1 and leading 0 and no frac) or len>10.
        let spoken = if (raw.len() > 1 && raw.starts_with('0') && frac.is_none()) || raw.len() > 10
        {
            digit_by_digit(&raw)
        } else {
            let mut n: u64 = raw.parse().unwrap_or(0);
            if kilo {
                n *= 1000;
            }
            let mut s = number_words(n);
            if let Some(f) = &frac {
                s.push_str(" ဒသမ ");
                s.push_str(&digit_by_digit(&to_ascii_digits(f)));
            }
            s
        };
        let mut spoken = spoken;
        if pct {
            spoken.push_str(" ရာခိုင်နှုန်း");
        }
        if cur {
            spoken.push_str(" ကျပ်");
        }
        out.push(' ');
        out.push_str(&spoken);
        out.push(' ');
        i = k;
    }
    // collapse spaces/tabs, drop space before punctuation, strip
    let mut collapsed = String::new();
    let mut prev_space = false;
    for c in out.chars() {
        if c == ' ' || c == '\t' {
            if prev_space {
                continue;
            }
            prev_space = true;
            collapsed.push(' ');
        } else {
            prev_space = false;
            collapsed.push(c);
        }
    }
    let mut result = String::new();
    let cc: Vec<char> = collapsed.chars().collect();
    for (idx, c) in cc.iter().enumerate() {
        if *c == ' '
            && cc
                .get(idx + 1)
                .is_some_and(|n| matches!(n, '!' | '?' | '.' | ',' | '။' | '၊'))
        {
            continue;
        }
        result.push(*c);
    }
    result.trim().to_string()
}

// ---------------------------------------------------------------------
// names (frontend/nara_names.py)
// ---------------------------------------------------------------------

fn name_map(word: &str) -> Option<&'static str> {
    Some(match word {
        "ma" => "ma→",
        "daw" => "dɔ→",
        "ko" => "ko→",
        "u" => "ʔu↗",
        "tin" => "tiɴ→",
        "shwe" => "ʃwe→",
        "aung" => "ʔaʊɴ→",
        "kyaw" => "ʧɔ→",
        "zaw" => "zɔ→",
        "hla" => "ʰla→",
        "htet" => "tʰɛʔ",
        "naing" => "naɪɴ→",
        "thu" => "θu→",
        "moe" => "mo↗",
        "myat" => "mjaʔ",
        "min" => "miɴ→",
        "nyunt" => "ɲʊɴ↓",
        "khin" => "kʰiɴ→",
        "mya" => "mja↗",
        "hnin" => "ʰniɴ→",
        "su" => "su→",
        "phyo" => "pʰjo↗",
        "htun" => "tʰʊɴ→",
        "tun" => "tʊɴ→",
        "oo" => "ʔu↗",
        "zin" => "ziɴ→",
        "thet" => "θɛʔ",
        "nay" => "ne→",
        "lin" => "liɴ→",
        "kaung" => "kaʊɴ→",
        "shein" => "ʃeɪɴ→",
        "hein" => "heɪɴ→",
        "myo" => "mjo↗",
        "thant" => "θaɴ↓",
        "san" => "saɴ↗",
        "win" => "wɪɴ→",
        "may" => "me→",
        "soe" => "so↗",
        "ye" => "jɛ↗",
        "wai" => "we→",
        "thida" => "θi→ də ɡa→",
        _ => return None,
    })
}

const AMBIG_NAMES: &[&str] = &["win", "may", "san", "u", "so", "soe", "ye", "tin", "ma"];

struct WordSpan {
    start: usize, // char index
    end: usize,
    lower: String,
}

/// Capitalized words: \b[A-Z][a-z]+\b | \bU\b (char-index spans).
fn capitalized_words(chars: &[char]) -> Vec<WordSpan> {
    let word_char = |c: char| c.is_alphanumeric() || c == '_';
    let mut out = Vec::new();
    let mut i = 0;
    while i < chars.len() {
        if chars[i].is_ascii_uppercase() && (i == 0 || !word_char(chars[i - 1])) {
            let mut j = i + 1;
            while j < chars.len() && chars[j].is_ascii_lowercase() {
                j += 1;
            }
            let boundary = j >= chars.len() || !word_char(chars[j]);
            if boundary && (j > i + 1 || chars[i] == 'U') {
                out.push(WordSpan {
                    start: i,
                    end: j,
                    lower: chars[i..j].iter().collect::<String>().to_lowercase(),
                });
                i = j;
                continue;
            }
        }
        i += 1;
    }
    out
}

/// Replace known Burmese name words with placeholder tokens
/// (\u{e100}+index) and return the phoneme strings they stand for.
fn replace_names(text: &str) -> (String, Vec<String>) {
    let chars: Vec<char> = text.chars().collect();
    let words = capitalized_words(&chars);
    let mut keep: Vec<bool> = vec![false; words.len()];
    for (idx, w) in words.iter().enumerate() {
        if name_map(&w.lower).is_none() {
            continue;
        }
        if AMBIG_NAMES.contains(&w.lower.as_str()) {
            let gap_empty =
                |a: usize, b: usize| chars[a..b].iter().collect::<String>().trim().is_empty();
            let prev_ok = idx > 0
                && name_map(&words[idx - 1].lower).is_some()
                && gap_empty(words[idx - 1].end, w.start);
            let nxt_ok = idx + 1 < words.len()
                && name_map(&words[idx + 1].lower).is_some()
                && gap_empty(w.end, words[idx + 1].start);
            if !prev_ok && !nxt_ok {
                continue;
            }
        }
        keep[idx] = true;
    }
    let mut out = String::new();
    let mut phonemes = Vec::new();
    let mut last = 0;
    for (idx, w) in words.iter().enumerate() {
        if keep[idx] {
            out.extend(&chars[last..w.start]);
            out.push(char::from_u32(0xe100 + phonemes.len() as u32).unwrap());
            phonemes.push(name_map(&w.lower).unwrap().to_string());
            last = w.end;
        }
    }
    out.extend(&chars[last..]);
    (out, phonemes)
}

// ---------------------------------------------------------------------
// English (frontend/english.py — see deviation note at top)
// ---------------------------------------------------------------------

fn english_word(word: &str) -> String {
    let lower = word.to_lowercase();
    if let Some(ipa) = english_lexicon(&lower) {
        return ipa.into();
    }
    // Unknown word: spell it letter by letter (never dropped).
    lower
        .chars()
        .filter_map(|c| match c {
            'a' => Some("eɪ"),
            'b' => Some("bi"),
            'c' => Some("si"),
            'd' => Some("di"),
            'e' => Some("i"),
            'f' => Some("ɛf"),
            'g' => Some("ʤi"),
            'h' => Some("eɪʧ"),
            'i' => Some("aɪ"),
            'j' => Some("ʤeɪ"),
            'k' => Some("keɪ"),
            'l' => Some("ɛl"),
            'm' => Some("ɛm"),
            'n' => Some("ɛn"),
            'o' => Some("oʊ"),
            'p' => Some("pi"),
            'q' => Some("kju"),
            'r' => Some("ɑɹ"),
            's' => Some("ɛs"),
            't' => Some("ti"),
            'u' => Some("ju"),
            'v' => Some("vi"),
            'w' => Some("dʌbəlju"),
            'x' => Some("ɛks"),
            'y' => Some("waɪ"),
            'z' => Some("zi"),
            _ => None,
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn english_lexicon(word: &str) -> Option<&'static str> {
    Some(match word {
        "hello" => "həloʊ",
        "hi" => "haɪ",
        "world" => "wɜɹld",
        "thank" => "θæŋk",
        "thanks" => "θæŋks",
        "you" => "ju",
        "welcome" => "wɛlkəm",
        "good" => "ɡʊd",
        "morning" => "mɔɹnɪŋ",
        "afternoon" => "æftɚnun",
        "evening" => "ivnɪŋ",
        "night" => "naɪt",
        "please" => "pliz",
        "yes" => "jɛs",
        "no" => "noʊ",
        "ok" | "okay" => "oʊkeɪ",
        "myanmar" => "mjɑnmɑɹ",
        "burmese" => "bɚmiz",
        "yangon" => "jæŋɡɑn",
        "mandalay" => "mændəleɪ",
        "video" => "vɪdioʊ",
        "editor" => "ɛdɪtɚ",
        "edit" => "ɛdɪt",
        "caption" => "kæpʃən",
        "captions" => "kæpʃənz",
        "voice" => "vɔɪs",
        "ai" => "eɪ aɪ",
        "free" => "fɹi",
        "app" => "æp",
        "phone" => "foʊn",
        "computer" => "kəmpjutɚ",
        "internet" => "ɪntɚnɛt",
        "online" => "ɑnlaɪn",
        "music" => "mjuzɪk",
        "song" => "sɔŋ",
        "love" => "lʌv",
        "happy" => "hæpi",
        "birthday" => "bɜɹθdeɪ",
        "today" => "tədeɪ",
        "tomorrow" => "təmɑɹoʊ",
        "yesterday" => "jɛstɚdeɪ",
        "time" => "taɪm",
        "day" => "deɪ",
        "people" => "pipəl",
        "friend" => "fɹɛnd",
        "family" => "fæməli",
        "home" => "hoʊm",
        "school" => "skul",
        "work" => "wɜɹk",
        "money" => "mʌni",
        "price" => "pɹaɪs",
        "new" => "nu",
        "best" => "bɛst",
        "great" => "ɡɹeɪt",
        "beautiful" => "bjutəfəl",
        "the" => "ðə",
        "a" => "ə",
        "an" => "ən",
        "and" => "ænd",
        "is" => "ɪz",
        "are" => "ɑɹ",
        "i" => "aɪ",
        "we" => "wi",
        "they" => "ðeɪ",
        "this" => "ðɪs",
        "that" => "ðæt",
        "to" => "tu",
        "of" => "ʌv",
        "in" => "ɪn",
        "on" => "ɑn",
        "for" => "fɔɹ",
        "with" => "wɪð",
        "one" => "wʌn",
        "two" => "tu",
        "three" => "θɹi",
        "four" => "fɔɹ",
        "five" => "faɪv",
        "six" => "sɪks",
        "seven" => "sɛvən",
        "eight" => "eɪt",
        "nine" => "naɪn",
        "ten" => "tɛn",
        "zero" => "ziɹoʊ",
        "hundred" => "hʌndɹəd",
        "thousand" => "θaʊzənd",
        "million" => "mɪljən",
        "first" => "fɜɹst",
        "last" => "læst",
        "start" => "stɑɹt",
        "stop" => "stɑp",
        "play" => "pleɪ",
        "watch" => "wɑʧ",
        "like" => "laɪk",
        "share" => "ʃɛɹ",
        "subscribe" => "səbskɹaɪb",
        "channel" => "ʧænəl",
        "follow" => "fɑloʊ",
        "comment" => "kɑmɛnt",
        "download" => "daʊnloʊd",
        "upload" => "ʌploʊd",
        "facebook" => "feɪsbʊk",
        "youtube" => "jutub",
        "tiktok" => "tɪktɑk",
        "telegram" => "tɛləɡɹæm",
        "google" => "ɡuɡəl",
        "english" => "ɪŋɡlɪʃ",
        "learn" => "lɜɹn",
        "lesson" => "lɛsən",
        "teacher" => "tiʧɚ",
        "student" => "studənt",
        "book" => "bʊk",
        "read" => "ɹid",
        "speak" => "spik",
        "listen" => "lɪsən",
        "water" => "wɔtɚ",
        "food" => "fud",
        "eat" => "it",
        "go" => "ɡoʊ",
        "come" => "kʌm",
        "see" => "si",
        "know" => "noʊ",
        "make" => "meɪk",
        "take" => "teɪk",
        "get" => "ɡɛt",
        "give" => "ɡɪv",
        "buy" => "baɪ",
        "sell" => "sɛl",
        "open" => "oʊpən",
        "close" => "kloʊz",
        _ => return None,
    })
}

/// Replace Latin word runs with English IPA (english.to_tokens shape).
fn english_to_tokens(text: &str) -> String {
    if !text.chars().any(|c| c.is_ascii_alphabetic()) {
        return text.into();
    }
    let chars: Vec<char> = text.chars().collect();
    let mut out = String::new();
    let mut i = 0;
    while i < chars.len() {
        if chars[i].is_ascii_alphabetic() {
            // [A-Za-z][A-Za-z'\-. ]*[A-Za-z] | [A-Za-z]
            let start = i;
            let mut j = i + 1;
            let mut last_alpha = i;
            while j < chars.len()
                && (chars[j].is_ascii_alphabetic() || matches!(chars[j], '\'' | '-' | '.' | ' '))
            {
                if chars[j].is_ascii_alphabetic() {
                    last_alpha = j;
                }
                j += 1;
            }
            let run: String = chars[start..=last_alpha].iter().collect();
            let words: Vec<String> = run
                .split(|c: char| !(c.is_ascii_alphabetic() || c == '\''))
                .filter(|w| !w.is_empty())
                .map(english_word)
                .collect();
            out.push_str(&words.join(" "));
            i = last_alpha + 1;
        } else {
            out.push(chars[i]);
            i += 1;
        }
    }
    // collapse double spaces, strip (upstream)
    let mut collapsed = String::new();
    let mut prev_space = false;
    for c in out.chars() {
        if c == ' ' {
            if prev_space {
                continue;
            }
            prev_space = true;
        } else {
            prev_space = false;
        }
        collapsed.push(c);
    }
    collapsed.trim().to_string()
}

// ---------------------------------------------------------------------
// full pipeline + speech splitting (synthesize.py)
// ---------------------------------------------------------------------

/// Raw text (Burmese / mixed / numbers / names / English) ->
/// phoneme-symbol string for the voice vocab.
pub fn phonemize_text(text: &str) -> String {
    let verbalized = verbalize(text);
    let (named, name_phonemes) = replace_names(&verbalized);
    let english = english_to_tokens(&named);
    let phon = phonemize(&english);
    if name_phonemes.is_empty() {
        return phon;
    }
    phon.split_whitespace()
        .map(|tok| {
            let mut chars = tok.chars();
            match (chars.next(), chars.next()) {
                (Some(c), None) if ('\u{e100}'..'\u{e200}').contains(&c) => name_phonemes
                    .get(c as usize - 0xe100)
                    .cloned()
                    .unwrap_or_else(|| tok.into()),
                _ => tok.into(),
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

/// True when text looks like raw script/words (needs the frontend)
/// rather than already-phonemized vocab symbols.
pub fn needs_frontend(text: &str) -> bool {
    if text.chars().any(|c| ('\u{1000}'..='\u{109f}').contains(&c)) {
        return true;
    }
    // Already-phonemized symbol text carries tone arrows / IPA-only
    // symbols that raw English words do not.
    if text.chars().any(|c| "→↗↓ɴəɛɔʔʧʤ".contains(c)) {
        return false;
    }
    text.chars()
        .any(|c| c.is_ascii_alphabetic() || is_num_digit(c))
}

/// Split long text into <=limit-char pieces (synthesize.split_speech).
pub fn split_speech(text: &str, limit: usize) -> Vec<String> {
    // limit 0 looped forever pushing empty units.
    let limit = limit.max(1);
    let mut units: Vec<String> = Vec::new();
    for sentence in split_after(text, &['။', '!', '?', '…', '\n']) {
        for clause in split_after(&sentence, &['၊']) {
            let mut clause = clause;
            while clause.chars().count() > limit {
                let head: String = clause.chars().take(limit).collect();
                let cut = head.rfind(' ').filter(|c| *c > 0).unwrap_or(head.len());
                units.push(head[..cut].to_string());
                clause = clause[cut..].trim().to_string();
            }
            if !clause.trim().is_empty() {
                units.push(clause.trim().to_string());
            }
        }
    }
    let mut pieces: Vec<String> = Vec::new();
    let mut current = String::new();
    for unit in units {
        if !current.is_empty() && current.chars().count() + 1 + unit.chars().count() > limit {
            pieces.push(std::mem::take(&mut current));
            current = unit;
        } else {
            current = format!("{current} {unit}").trim().to_string();
        }
    }
    if !current.is_empty() {
        pieces.push(current);
    }
    pieces
}

/// re.split(r'(?<=[...])\s*', text)
fn split_after(text: &str, delims: &[char]) -> Vec<String> {
    let chars: Vec<char> = text.chars().collect();
    let mut out = Vec::new();
    let mut cur = String::new();
    let mut i = 0;
    while i < chars.len() {
        cur.push(chars[i]);
        if delims.contains(&chars[i]) {
            out.push(std::mem::take(&mut cur));
            while i + 1 < chars.len() && chars[i + 1].is_whitespace() {
                i += 1;
            }
        }
        i += 1;
    }
    out.push(cur);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Expected outputs produced by upstream Python frontend
    /// (verbalize -> prepare_names -> phonemize) on 2026-12-15.
    #[test]
    fn matches_upstream_examples() {
        let cases: &[(&str, &str)] = &[
            ("မင်္ဂလာပါ။", "miɴ→ ɡə la→ pa→ ."),
            (
                "ကျွန်တော် မြန်မာနိုင်ငံက လာပါတယ်။",
                "ʧə nɔ→ , mjaɴ→ ma→ nIɴ→ ŋaɴ→ ka↓ , la→ ba→ tɛ→ .",
            ),
            (
                "ဒီနေ့ ရာသီဥတု ကောင်းပါတယ်၊ မနက်ဖြန် မိုးရွာမယ်။",
                "di→ ne↓ , ja→ ði→ ʔu↓ du↓ , kWɴ↗ pa→ tɛ→ , mə nɛʔ pʰjaɴ→ , mo↗ jwa→ mɛ→ .",
            ),
            (
                "ကျွန်ုပ် ပညာ သင်ယူနေပါတယ်",
                "ʧə nOʔ , pjiɴ→ ɲa→ , θiɴ→ ju→ ne→ ba→ tɛ→",
            ),
            ("သင်္ဘော အင်္ကျီ ပြဿနာ", "θiɴ↗ bɔ↗ , ʔAɴ↗ ʤi→ , pjaʔ θə na→"),
            (
                "ဈေးနှုန်း ၁၅၀၀ ကျပ် ဖြစ်ပါတယ်",
                "ze↗ ʰnOɴ↗ , tə tʰWɴ↓ ŋa↗ ja→ , ʧaʔ , pʰjiʔ pa→ tɛ→",
            ),
            (
                "၂၀၂၆ ခုနှစ်၊ ၅၀% တိုးတက်လာတယ်",
                "ʰniʔ tʰWɴ↓ ʰniʔ sʰɛ↓ ʧʰWʔ , kʰu↓ ʰniʔ , ŋa↗ sʰɛ→ , ja→ kʰIɴ→ ʰnOɴ↗ , to↗ tɛʔ la→ tɛ→",
            ),
            (
                "ဖုန်းနံပါတ် ၀၉၇၉၉၉၉၉၉၉",
                "pʰOɴ↗ naɴ→ baʔ , θu↓ ɲa↓ , ko↗ , kʰə niʔ , ko↗ , ko↗ , ko↗ , ko↗ , ko↗ , ko↗ , ko↗",
            ),
            ("တစ်ယောက် နှစ်ခု သုံးခါ", "tə jWʔ , ʰniʔ kʰu↓ , θOɴ↗ kʰa→"),
            (
                "သူက စာအုပ် ဖတ်နေတယ်။ သူမ ကျောင်း သွားတယ်။",
                "θu→ ɡa↓ , sa→ ʔOʔ , pʰaʔ ne→ dɛ→ . θu→ ma↓ , ʧWɴ↗ , θwa↗ tɛ→ .",
            ),
            (
                "မြန်မာဘာသာ အလွန် လှပပါတယ်!",
                "mjaɴ→ ma→ ba→ ða→ , ʔa↓ luɴ→ , ʰla↓ ba↓ pa→ tɛ→ !",
            ),
            (
                "အိမ်မှာ လူ ၁၀၀၀၀၀ ရှိတယ်",
                "ʔAɴ→ ʰma→ , lu→ , tə θAɴ↗ , ʃi↓ dɛ→",
            ),
            (
                "3.14 နဲ့ 1,000 Ks",
                "θOɴ↗ , da↓ θa↓ ma↓ , tiʔ , le↗ , nɛ↓ , tə tʰWɴ→ , ʧaʔ",
            ),
            ("၎င်း ၌ ၍ ၏", "lə ɡWɴ↗ , ʰnIʔ , jwe↓ , ʔi↓"),
            ("ဪ ဩ ဧ ဥ", "ʔɔ→ , ʔɔ↗ , ʔe→ , ʔu↓"),
            ("ကျေးဇူးတင်ပါတယ်", "ʧe↗ zu↗ tiɴ→ pa→ tɛ→"),
        ];
        for (input, expected) in cases {
            assert_eq!(&phonemize_text(input), expected, "input: {input}");
        }
    }

    #[test]
    fn numbers_verbalize() {
        assert_eq!(verbalize("၁၅၀၀"), "တစ်ထောင့်ငါးရာ");
        assert_eq!(verbalize("10"), "ဆယ်");
        assert_eq!(verbalize("25"), "နှစ်ဆယ့်ငါး");
        assert_eq!(verbalize("100000"), "တစ်သိန်း");
        assert_eq!(verbalize("5k"), "ငါးထောင်");
        assert_eq!(verbalize("စာ"), "စာ");
    }

    #[test]
    fn names_and_english() {
        // Name phonemes emitted directly (documented deviation).
        let out = phonemize_text("U Aung Kyaw");
        assert!(out.contains("ʔu↗"), "{out}");
        assert!(out.contains("ʔaʊɴ→"), "{out}");
        assert!(out.contains("ʧɔ→"), "{out}");
        // Common English via lexicon, unknown spelled, never dropped.
        let out = phonemize_text("Hello world");
        assert!(out.contains("həloʊ") || out.contains("h ə"), "{out}");
        let out = phonemize_text("xyzq");
        assert!(!out.is_empty(), "unknown English must not vanish");
        // Mixed Burmese + English (README example shape).
        let out = phonemize_text("မင်္ဂလာပါ။ Hello world.");
        assert!(out.starts_with("miɴ→"), "{out}");
    }

    #[test]
    fn frontend_detection_and_split() {
        assert!(needs_frontend("မင်္ဂလာပါ"));
        assert!(needs_frontend("Hello"));
        assert!(!needs_frontend("miɴ→ ɡə la→"));
        let long = "စာ ".repeat(150);
        let pieces = split_speech(&long, 200);
        assert!(pieces.len() > 1);
        assert!(pieces.iter().all(|p| p.chars().count() <= 200));
        assert_eq!(split_speech("မင်္ဂလာပါ။", 200).len(), 1);
    }

    #[test]
    fn syllable_parse_errors_are_reported() {
        let (_phon, errors) = g2p("ကကက");
        // Parses fine (ka ka ka); a broken syllable reports an error.
        assert!(errors.is_empty());
        assert_eq!(parse_syllable("ကျောင်း").unwrap(), "tɕ-aʊɴ-˥");
        assert!(parse_syllable("xyz").is_err());
    }
}
