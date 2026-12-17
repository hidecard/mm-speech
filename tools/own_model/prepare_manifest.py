#!/usr/bin/env python3
"""Data-prep skeleton for the Mm ASR fine-tune (see docs/OWN-MODEL.md).

Stdlib only. Input layout (one folder per source):

    data/<source>/<speaker_id>/<clip>.wav
    data/<source>/<speaker_id>/<clip>.txt   (UTF-8 Unicode transcript)

Output: manifest.jsonl + stats printed to stdout. Each row:
    {"audio", "text", "speaker", "source", "licence", "duration_s", "split"}

Splits are by speaker (deterministic hash), never by clip, so the same
voice cannot leak into both train and test.

Usage:
    python3 prepare_manifest.py data/ --licence fleurs=CC-BY-4.0 \
        --licence slr80=CC-BY-SA-4.0 -o manifest.jsonl
"""

import argparse
import hashlib
import json
import sys
import unicodedata
import wave
from pathlib import Path

MIN_S, MAX_S = 0.5, 12.0  # model chunk design (M0 spike: >12 s degrades)


def wav_duration_s(path: Path) -> float | None:
    try:
        with wave.open(str(path), "rb") as w:
            if w.getframerate() != 16000 or w.getnchannels() != 1:
                return None  # caller reports; resample step comes before this
            return w.getnframes() / w.getframerate()
    except (wave.Error, EOFError, OSError):
        return None


def normalize_text(text: str) -> str:
    text = unicodedata.normalize("NFC", text).strip()
    return " ".join(text.split())


def split_for_speaker(speaker: str) -> str:
    h = int(hashlib.sha256(speaker.encode()).hexdigest()[:8], 16) % 100
    return "test" if h < 10 else "dev" if h < 20 else "train"


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("root", type=Path)
    ap.add_argument("-o", "--out", type=Path, default=Path("manifest.jsonl"))
    ap.add_argument("--licence", action="append", default=[],
                    metavar="SOURCE=LICENCE",
                    help="licence tag per source folder (required per source)")
    args = ap.parse_args()
    licences = dict(kv.split("=", 1) for kv in args.licence)

    rows, skipped = [], []
    for wav in sorted(args.root.rglob("*.wav")):
        rel = wav.relative_to(args.root)
        if len(rel.parts) < 3:
            skipped.append((str(rel), "expected <source>/<speaker>/<clip>.wav"))
            continue
        source, speaker = rel.parts[0], rel.parts[1]
        if source not in licences:
            skipped.append((str(rel), f"no --licence for source {source!r}"))
            continue
        txt = wav.with_suffix(".txt")
        if not txt.exists():
            skipped.append((str(rel), "missing transcript .txt"))
            continue
        dur = wav_duration_s(wav)
        if dur is None:
            skipped.append((str(rel), "not 16 kHz mono WAV (resample first)"))
            continue
        if not MIN_S <= dur <= MAX_S:
            skipped.append((str(rel), f"duration {dur:.2f}s outside {MIN_S}-{MAX_S}s"))
            continue
        text = normalize_text(txt.read_text(encoding="utf-8"))
        if not text:
            skipped.append((str(rel), "empty transcript"))
            continue
        rows.append({
            "audio": str(rel), "text": text, "speaker": speaker,
            "source": source, "licence": licences[source],
            "duration_s": round(dur, 3), "split": split_for_speaker(speaker),
        })

    with args.out.open("w", encoding="utf-8") as f:
        for r in rows:
            f.write(json.dumps(r, ensure_ascii=False) + "\n")

    by_split: dict[str, list] = {}
    for r in rows:
        by_split.setdefault(r["split"], []).append(r)
    print(f"kept {len(rows)} clips, skipped {len(skipped)} -> {args.out}")
    for split in ("train", "dev", "test"):
        rs = by_split.get(split, [])
        hrs = sum(r["duration_s"] for r in rs) / 3600
        spk = len({r["speaker"] for r in rs})
        print(f"  {split:5s} {len(rs):6d} clips  {hrs:6.2f} h  {spk} speakers")
    for path, why in skipped[:20]:
        print(f"  SKIP {path}: {why}", file=sys.stderr)
    if len(skipped) > 20:
        print(f"  ... and {len(skipped) - 20} more skips", file=sys.stderr)
    return 0 if rows else 1


if __name__ == "__main__":
    raise SystemExit(main())
