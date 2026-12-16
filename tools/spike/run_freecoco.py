#!/usr/bin/env python3
"""Run freococo myanmar_asr ONNX (or its int8 variant) over the spike clips.

Usage: run_freecoco.py --model freococo.onnx --vocab vocab.json \
         --meta data/fleurs/meta.json --out results/freecoco.json [--threads 2]
Audio paths in meta.json are resolved relative to --base (default: cwd).
"""
import argparse
import json
import os
import resource
import time

import numpy as np
import onnxruntime as ort

from common import dump_json, load_meta, read_wav_16k, score


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", required=True)
    ap.add_argument("--vocab", required=True)
    ap.add_argument("--meta", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--base", default=".")
    ap.add_argument("--threads", type=int, default=2)
    ap.add_argument("--engine", default="freecoco-onnx")
    args = ap.parse_args()

    vocab = json.load(open(args.vocab, encoding="utf-8"))
    # vocab.json maps token -> id or id -> token depending on export; normalize.
    if vocab and all(str(k).isdigit() for k in list(vocab)[:5]):
        id2tok = {int(k): v for k, v in vocab.items()}
    else:
        id2tok = {int(v): k for k, v in vocab.items()}

    opts = ort.SessionOptions()
    opts.intra_op_num_threads = args.threads
    opts.inter_op_num_threads = 1
    t0 = time.perf_counter()
    sess = ort.InferenceSession(args.model, opts, providers=["CPUExecutionProvider"])
    load_s = time.perf_counter() - t0
    inp = sess.get_inputs()[0]
    print("input", inp.name, inp.shape, inp.type)
    print("outputs", [(o.name, o.shape, o.type) for o in sess.get_outputs()])

    meta = load_meta(args.meta)
    clips = []
    for m in meta:
        path = os.path.join(args.base, m["file"])
        audio = read_wav_16k(path)
        seconds = len(audio) / 16000.0
        t0 = time.perf_counter()
        out = sess.run(None, {inp.name: audio.reshape(1, -1)})[0]
        infer_s = time.perf_counter() - t0
        ids = np.asarray(out).reshape(-1).tolist()
        # Greedy CTC: collapse repeats, drop blank id 0.
        tokens, prev = [], None
        for i in ids:
            i = int(i)
            if i != prev and i != 0:
                tokens.append(id2tok.get(i, f"<{i}>"))
            prev = i
        hyp_spaced = " ".join(tokens)
        clips.append(
            {
                "file": m["file"],
                "id": m.get("id"),
                "gender": m.get("gender"),
                "ref": m["transcription"],
                "hyp": "".join(tokens),
                "hyp_syllable_spaced": hyp_spaced,
                "seconds": round(seconds, 3),
                "infer_s": round(infer_s, 3),
                "rtf": round(infer_s / seconds, 4) if seconds else None,
            }
        )
        print(m["file"], f"{seconds:.1f}s", f"rtf={infer_s/seconds:.3f}", clips[-1]["hyp"][:60])

    metrics = score(clips)
    rtfs = sorted(c["rtf"] for c in clips)
    result = {
        "engine": args.engine,
        "model": args.model,
        "model_bytes": os.path.getsize(args.model),
        "threads": args.threads,
        "load_s": round(load_s, 3),
        "peak_rss_mb": round(resource.getrusage(resource.RUSAGE_SELF).ru_maxrss / 1024, 1),
        "audio_seconds": round(sum(c["seconds"] for c in clips), 2),
        "rtf_median": rtfs[len(rtfs) // 2],
        "rtf_mean_weighted": round(
            sum(c["infer_s"] for c in clips) / sum(c["seconds"] for c in clips), 4
        ),
        **metrics,
        "clips": clips,
    }
    dump_json(result, args.out)
    print(json.dumps({k: v for k, v in result.items() if k != "clips"}, ensure_ascii=False))


if __name__ == "__main__":
    main()
