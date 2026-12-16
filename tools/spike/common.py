"""Shared helpers for the Mm Speech M0 ASR spike.

Scoring normalization (headline CER): Unicode NFC, lowercase, remove all
whitespace and punctuation (Unicode category P* plus Burmese ၊ ။), then
character Levenshtein distance / reference length, aggregated over all clips
(micro-average). This makes the syllable-spaced freococo output comparable
with Whisper's word-spaced output. WER splits on whitespace and is reported
only as a secondary number: Burmese spacing is inconsistent, so WER is not
meaningful across engines with different spacing conventions.
"""
import json
import re
import unicodedata
import wave

import numpy as np


def normalize(text):
    text = unicodedata.normalize("NFC", text or "").lower()
    out = []
    for ch in text:
        if ch.isspace():
            continue
        if unicodedata.category(ch).startswith("P"):
            continue
        out.append(ch)
    return "".join(out)


def levenshtein(a, b):
    if len(a) < len(b):
        a, b = b, a
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1):
            cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]


def score(clips):
    """clips: list of dicts with 'ref' and 'hyp'. Returns aggregate metrics."""
    cer_edits = cer_ref = 0
    wer_edits = wer_ref = 0
    for c in clips:
        r, h = normalize(c["ref"]), normalize(c["hyp"])
        cer_edits += levenshtein(r, h)
        cer_ref += len(r)
        rw, hw = (c["ref"] or "").split(), (c["hyp"] or "").split()
        wer_edits += levenshtein(rw, hw)
        wer_ref += len(rw)
        c["cer"] = round(levenshtein(r, h) / len(r), 4) if r else None
    return {
        "clips": len(clips),
        "cer": round(cer_edits / cer_ref, 4) if cer_ref else None,
        "wer_space_split": round(wer_edits / wer_ref, 4) if wer_ref else None,
        "ref_chars_normalized": cer_ref,
    }


def read_wav_16k(path):
    """Read a 16 kHz WAV as float32 in [-1, 1]. Supports PCM and float WAV
    (FLEURS ships float32 WAV, which the stdlib wave module rejects)."""
    import struct

    with open(path, "rb") as f:
        blob = f.read()
    if blob[:4] != b"RIFF" or blob[8:12] != b"WAVE":
        raise ValueError(f"{path}: not a WAV file")
    fmt = data = None
    pos = 12
    while pos + 8 <= len(blob):
        chunk, size = blob[pos : pos + 4], struct.unpack("<I", blob[pos + 4 : pos + 8])[0]
        body = blob[pos + 8 : pos + 8 + size]
        if chunk == b"fmt ":
            fmt = struct.unpack("<HHIIHH", body[:16])
        elif chunk == b"data":
            data = body
        pos += 8 + size + (size % 2)
    if fmt is None or data is None:
        raise ValueError(f"{path}: missing fmt/data chunk")
    audio_format, channels, rate, _byte_rate, _align, bits = fmt
    if rate != 16000:
        raise ValueError(f"{path}: expected 16000 Hz, got {rate}")
    width = bits // 8
    raw = data
    if audio_format == 3 and width == 4:  # IEEE float
        audio = np.frombuffer(raw, dtype=np.float32).copy()
    elif width == 2:
        audio = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
    elif width == 4:
        audio = np.frombuffer(raw, dtype=np.int32).astype(np.float32) / 2147483648.0
    elif width == 1:
        audio = (np.frombuffer(raw, dtype=np.uint8).astype(np.float32) - 128) / 128.0
    else:
        raise ValueError(f"{path}: unsupported sample width {width}")
    if channels > 1:
        audio = audio.reshape(-1, channels).mean(axis=1)
    return np.ascontiguousarray(audio, dtype=np.float32)


def load_meta(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def dump_json(obj, path):
    with open(path, "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, indent=1)


# Digits / Latin letters present in a reference or hypothesis (for the
# numbers / English-mixed behaviour note).
MIXED_RE = re.compile(r"[0-9A-Za-z]")


def has_mixed(text):
    return bool(MIXED_RE.search(text or ""))
