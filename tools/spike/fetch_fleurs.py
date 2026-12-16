#!/usr/bin/env python3
"""Fetch a small FLEURS my_mm test subset (real human Burmese read speech).

Source: google/fleurs on Hugging Face, config my_mm, split test.
Licence: CC-BY-4.0. The converted parquet is a single ~846 MB file with one
row group; this script reads it over HTTP range requests and takes only the
first N rows of the first batch, so the whole dataset is never stored.
Audio is written outside the git repo (default ~/workspace/mm-speech-spike).

Usage: fetch_fleurs.py [--n 40] [--out data/fleurs]
Requires: pyarrow, requests (see README.md in this folder).
"""
import argparse
import io
import json
import os

import pyarrow.parquet as pq
import requests

URL = "https://huggingface.co/api/datasets/google/fleurs/parquet/my_mm/test/0.parquet"


class RangeFile(io.RawIOBase):
    """Seekable read-only file over HTTP Range requests."""

    def __init__(self, url):
        self.session = requests.Session()
        head = self.session.head(url, allow_redirects=True, timeout=30)
        head.raise_for_status()
        self.url = head.url
        self.size = int(head.headers.get("x-linked-size") or head.headers["content-length"])
        self.pos = 0

    def seekable(self):
        return True

    def readable(self):
        return True

    def tell(self):
        return self.pos

    def seek(self, offset, whence=0):
        self.pos = offset if whence == 0 else self.pos + offset if whence == 1 else self.size + offset
        return self.pos

    def read(self, n=-1):
        if n is None or n < 0:
            n = self.size - self.pos
        n = min(n, self.size - self.pos)
        if n <= 0:
            return b""
        resp = self.session.get(
            self.url, headers={"Range": f"bytes={self.pos}-{self.pos + n - 1}"}, timeout=180
        )
        resp.raise_for_status()
        self.pos += len(resp.content)
        return resp.content


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--n", type=int, default=40)
    ap.add_argument("--out", default="data/fleurs")
    args = ap.parse_args()

    pf = pq.ParquetFile(RangeFile(URL))
    cols = ["id", "num_samples", "path", "audio", "transcription", "raw_transcription", "gender"]
    batch = next(pf.iter_batches(batch_size=args.n, columns=cols))
    rows = batch.to_pylist()
    os.makedirs(args.out, exist_ok=True)
    meta = []
    for i, row in enumerate(rows):
        name = f"{i:03d}_{row['id']}.wav"
        with open(os.path.join(args.out, name), "wb") as f:
            f.write(row["audio"]["bytes"])
        meta.append(
            {
                "file": os.path.join(args.out, name),
                "id": row["id"],
                "num_samples": row["num_samples"],
                "path": row["path"],
                "transcription": row["transcription"],
                "raw_transcription": row["raw_transcription"],
                "gender": row["gender"],
            }
        )
    with open(os.path.join(args.out, "meta.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1)
    total = sum(m["num_samples"] for m in meta) / 16000.0
    print(f"{len(meta)} clips, {total:.1f}s total, meta at {args.out}/meta.json")


if __name__ == "__main__":
    main()
