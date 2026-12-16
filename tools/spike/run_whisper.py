#!/usr/bin/env python3
"""Run a Burmese fine-tuned Whisper ggml model via whisper-cli over the clips.

One whisper-cli process per clip (cold model load is measured separately on
the first clip and also reported as its own number; per-clip infer time
therefore includes process + model load, which overstates warm RTF — see
docs/M0-SPIKE.md). Use --batch to pass all files in one process instead:
then total wall time / total audio is the warm RTF estimate.

Usage: run_whisper.py --cli whisper-cli --model ggml-burmese-base-q5_0.bin \
         --meta data/fleurs/meta.json --out results/whisper-base.json
"""
import argparse
import json
import os
import resource
import subprocess
import tempfile
import time

from common import dump_json, load_meta, score


def run_cli(cli, model, files, threads, tmpdir):
    # Greedy decoding (-bs 1 -bo 1): beam search was ~2.6x slower on the
    # spike VM and did not fix the transcript quality.
    cmd = [
        cli, "-m", model, "-l", "my", "-t", str(threads),
        "-bs", "1", "-bo", "1",
        "-oj", "-of", os.path.join(tmpdir, "out"), "-np",
    ] + files
    t0 = time.perf_counter()
    # whisper-cli can emit truncated UTF-8 on stdout; the JSON file is the
    # source of truth, so decode console output lossily.
    try:
        proc = subprocess.run(
            cmd, capture_output=True, text=True, errors="replace", timeout=120
        )
    except subprocess.TimeoutExpired:
        # Repetition-loop decode: record as a failed clip, do not hang.
        return "", time.perf_counter() - t0, {"timeout": True}
    wall = time.perf_counter() - t0
    if proc.returncode != 0:
        raise RuntimeError(f"whisper-cli failed: {proc.stderr[-2000:]}")
    # whisper-cli writes one JSON per input file when multiple files are given
    # (<of>.json is overwritten); for batch mode we instead use -otxt per file
    # via separate output names, handled by caller. Here: single-file mode.
    # whisper-cli JSON can contain truncated UTF-8 token bytes; decode
    # lossily (the replacement chars then count against CER, as they should).
    with open(os.path.join(tmpdir, "out.json"), "rb") as f:
        data = json.loads(f.read().decode("utf-8", errors="replace"))
    text = "".join(seg["text"] for seg in data.get("transcription", [])).strip()
    return text, wall, data


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--cli", required=True)
    ap.add_argument("--model", required=True)
    ap.add_argument("--meta", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--base", default=".")
    ap.add_argument("--threads", type=int, default=2)
    ap.add_argument("--engine", default="whisper")
    args = ap.parse_args()

    meta = load_meta(args.meta)
    clips = []
    with tempfile.TemporaryDirectory() as tmpdir:
        for m in meta:
            path = os.path.join(args.base, m["file"])
            seconds = m["num_samples"] / 16000.0
            text, wall, raw = run_cli(args.cli, args.model, [path], args.threads, tmpdir)
            clips.append(
                {
                    "file": m["file"],
                    "id": m.get("id"),
                    "gender": m.get("gender"),
                    "ref": m["transcription"],
                    "hyp": text,
                    "seconds": round(seconds, 3),
                    "infer_s_incl_load": round(wall, 3),
                    "rtf_incl_load": round(wall / seconds, 4) if seconds else None,
                    "timeout": bool(raw.get("timeout")),
                }
            )
            print(m["file"], f"{seconds:.1f}s", f"wall={wall:.2f}s", text[:60])

    metrics = score(clips)
    total_audio = sum(c["seconds"] for c in clips)
    total_wall = sum(c["infer_s_incl_load"] for c in clips)
    result = {
        "engine": args.engine,
        "model": args.model,
        "model_bytes": os.path.getsize(args.model),
        "threads": args.threads,
        "note": "per-clip process: infer includes model load each time; "
        "first clip wall is the cold-load upper bound",
        "first_clip_wall_s": clips[0]["infer_s_incl_load"] if clips else None,
        "peak_rss_mb_child_max": round(
            resource.getrusage(resource.RUSAGE_CHILDREN).ru_maxrss / 1024, 1
        ),
        "audio_seconds": round(total_audio, 2),
        "rtf_mean_weighted_incl_load": round(total_wall / total_audio, 4),
        **metrics,
        "clips": clips,
    }
    dump_json(result, args.out)
    print(json.dumps({k: v for k, v in result.items() if k != "clips"}, ensure_ascii=False))


if __name__ == "__main__":
    main()
