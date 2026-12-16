#!/usr/bin/env python3
"""Merge per-engine result JSONs into one summary + example comparisons.

Usage: summarize.py results/freecoco.json results/whisper-base.json ... \
         --out results/summary.json
"""
import argparse
import json

from common import dump_json, has_mixed


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("results", nargs="+")
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    engines = []
    by_file = {}
    for path in args.results:
        with open(path, encoding="utf-8") as f:
            r = json.load(f)
        engines.append({k: v for k, v in r.items() if k != "clips"})
        for clip in r["clips"]:
            entry = by_file.setdefault(
                clip["file"],
                {"file": clip["file"], "id": clip.get("id"), "gender": clip.get("gender"),
                 "seconds": clip["seconds"], "ref": clip["ref"], "hyp": {}},
            )
            entry["hyp"][r["engine"]] = clip["hyp"]
            entry.setdefault("cer", {})[r["engine"]] = clip.get("cer")

    examples = sorted(by_file.values(), key=lambda e: e["file"])
    summary = {
        "engines": engines,
        "mixed_digit_or_latin_refs": sum(1 for e in examples if has_mixed(e["ref"])),
        "examples": examples,
    }
    dump_json(summary, args.out)
    for e in engines:
        print(e["engine"], "CER", e["cer"], "WER(space)", e["wer_space_split"])


if __name__ == "__main__":
    main()
