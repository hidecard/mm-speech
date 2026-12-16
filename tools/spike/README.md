# M0 ASR spike — reproducible scripts

Compares Burmese speech-recognition engines on real human speech.
Results and verdict: [../../docs/M0-SPIKE.md](../../docs/M0-SPIKE.md).
Summary data: [results/summary.json](results/summary.json).

**Never commit model files or test audio.** Everything below runs from a
scratch directory outside the repo (we used `~/workspace/mm-speech-spike/`).

## Setup

```bash
mkdir -p ~/workspace/mm-speech-spike/{models,data,results}
cd ~/workspace/mm-speech-spike
python3 -m venv venv
./venv/bin/pip install onnxruntime numpy pyarrow requests onnx
export PYTHONPATH=~/workspace/mm-speech/tools/spike
```

## Models (pinned)

| Model | Source | Bytes | SHA-256 |
| --- | --- | --- | --- |
| freococo `myanmar_asr` ONNX | https://huggingface.co/thura2/freococo-myanmar-asr-onnx (`freococo.onnx`, `vocab.json`) | 78,115,082 | `07f445eb6fd7b558e3d59accd8bdbd579f4af13ef15cd2efb8d271eca0209a3c` |
| Burmese Whisper base q5_0 | Mm Cut models-v1 (local `ggml-burmese-base-q5_0.bin`) | 55,295,450 | `3ba2d84d5a512c4e391ec45cd50d07d14ffd4b48760e0ab06dd4fcdd3377319e` |
| Burmese Whisper small q5_0 | Mm Cut models-v1 (local `ggml-burmese-small-q5_0.bin`) | 175,209,680 | `bfe666fdb038b10f9ab7203d01e7d2861b68e0fd65c726eb458260f19720bb8f` |

All three are Apache-2.0. Whisper needs a `whisper-cli` binary
(whisper.cpp); we reused the Mm Cut v0.1.26 Linux sidecar build because the
locally built one died with `Illegal instruction` on this VM and the older
sidecar needed GLIBC_2.43.

## Test data (real human speech, not committed)

- **FLEURS my_mm test** (CC-BY-4.0): first 40 rows fetched with
  `fetch_fleurs.py` (HTTP range reads of the converted parquet; the whole
  846 MB file is never stored). All 880 my_mm test rows carry gender code 1.
- **OpenSLR-80 female** (CC-BY-SA-4.0, Google): 12 clips spread across
  `line_index.tsv`, extracted from the 948 MB zip by HTTP range requests,
  converted 48 kHz → 16 kHz mono PCM16 with ffmpeg.
- Headline comparison set: clips ≤ 12 s from both sources (17 clips,
  121.0 s, 12 female + 5 male) — dictation-length utterances, and short
  enough for Whisper on a throttled VM. freococo was additionally run on
  all 40 clips (515.0 s).
- The Nara Shoon synthesized sample is a labelled extra only, never in the
  headline CER.

FLEURS/OpenSLR are clean read speech. Noisy, conversational, phone-mic
dictation is still untested — see the spike report.

## Run

```bash
./venv/bin/python ~/workspace/mm-speech/tools/spike/fetch_fleurs.py --n 40
# (OpenSLR-80 extraction + subset selection: see docs/M0-SPIKE.md)

./venv/bin/python ~/workspace/mm-speech/tools/spike/run_freecoco.py \
  --model models/freococo.onnx --vocab models/vocab.json \
  --meta data/meta_spike.json --out results/freecoco.json --threads 4

./venv/bin/python ~/workspace/mm-speech/tools/spike/quantize_int8.py \
  --in models/freococo.onnx --out models/freococo-int8.onnx

./venv/bin/python ~/workspace/mm-speech/tools/spike/run_whisper.py \
  --cli /path/to/whisper-cli --model /path/to/ggml-burmese-base-q5_0.bin \
  --meta data/meta_spike.json --out results/whisper-base.json --threads 4

./venv/bin/python ~/workspace/mm-speech/tools/spike/summarize.py \
  results/freecoco.json results/freecoco-int8.json \
  results/whisper-base.json results/whisper-small.json \
  --out results/summary.json
```

Scoring normalization is defined in `common.py`: NFC, lowercase, strip
whitespace + punctuation, character Levenshtein micro-averaged over clips.
