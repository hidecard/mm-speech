# Additional model options + model-update design

Research verified 2026-12-17 against live sources (Hugging Face API
tree/LFS metadata, model cards, GitHub releases API).

**Status (v1.0.1): implemented, plus Whisper-tiny.** Whisper-tiny
int8 packs are in the Dart + Rust catalogs with a Tiny/Base/Small
picker (decoder shape 4 layers/6 heads added), remote catalog
bumped to v3 (16 packs), `minAppVersion: 1.0.1` so older apps are
not offered a pack they cannot run. Fresh research 2026-12-17
re-confirmed the section 4 pin; Silero VAD v6.2.3 (MIT,
2,327,524 B, SHA-256
`1a153a22f4509e292a94e67d6f9b85e8deb25b4988682b7e174c65279d8788e3`,
commit `5cd7945676eb32225748052e2e6a0580e4686a08`) is the next
addable optional pack but needs engine plumbing + A/B proof, so it
is not catalogued yet. Nara SAR (Apache-2.0 Burmese+English ASR,
~450 MB with LM) and YellowMIST punctuation (Apache-2.0) are
spike candidates — exact pins unverified. Hy-MT2-1.8B GGUF Q4_K_M
(Apache-2.0, 1,133,080,448 B) is the credible MT quality step but
needs a llama.cpp runtime (owner decision); avoid HY-MT1.5
(territory-restricted licence). MMS-TTS/NLLB CC BY-NC and Piper
previews CC BY-SA remain rejected.

**Status (v0.11.0): implemented.** Whisper-small packs are in the
Dart + Rust catalogs (licence labelled exactly as section 1 states),
Nara URLs are pinned to the section 2 revision, the whisper-base
licence label is corrected, and the section 5 remote-catalog design
is built: `models/catalog.json` (schema 1, catalog v2, regenerated
by `tool/generate_model_catalog.dart`), validated fetch/cache/merge
with opt-out, installed-manifest sidecar, and update/repair/new
badges. Still unverified, as noted below: on-device RTF/RAM/heat and
the accuracy gain for whisper-small — the UI states this. The
ready-to-paste entries at the bottom remain as the research record.

Existing catalog: 12 packs in `lib/core/model_catalog.dart` /
`rust_core/src/catalog.rs` — freecoco fp16 + vocab, 4 Nara Mini v1
voices, Whisper-base int8 (encoder/decoder/vocab), SMaLL-100 int8
(encoder/decoder/tokenizer).

## Summary of verdicts

| Option | Verified size | Licence | Verdict |
| --- | ---: | --- | --- |
| Whisper-small int8 (quality pack) | 250,113,589 B total | Apache-2.0 base; export repo states none (see §1) | **Add** as optional quality pack, after on-device RTF/RAM check |
| Extra Nara voices | — | Apache-2.0 | **None exist** — only the 4 already in the catalog (§2) |
| freecoco fp32 | 78,115,082 B | Apache-2.0 | **Do not add** — same CER, 2× size, slower (§3) |
| Whisper-tiny int8 (fast pack) | 41,880,815 B total | Apache-2.0 base; export repo states none (§4) | **Added v1.0.1** as optional fast pack; quality caveat in UI |
| Whisper-medium / large-v3-turbo, distil-small.en | not fully verified | not verified | Not recommended now (§4) |

## 1. Whisper-small int8 ONNX (onnx-community)

Source: `https://huggingface.co/api/models/onnx-community/whisper-small/tree/main?recursive=true`
(LFS `oid` = SHA-256 of file contents) and the model API for the pinned
revision.

- Pinned revision (current `main` head, last modified 2025-06-19):
  `36050c46d777d46dc4b5f43f6d90574fc38f8732`
- Files matching the existing Whisper-base pack shape
  (`encoder_model_quantized.onnx` + `decoder_model_merged_quantized.onnx`
  + `vocab.json`):

| File | Bytes | SHA-256 (HF LFS oid) |
| --- | ---: | --- |
| `onnx/encoder_model_quantized.onnx` | 92,326,160 | `a43a83f3c5361cd591cfa7c36f14b43cf7cb22f47a415cc14a8d557be800fa92` |
| `onnx/decoder_model_merged_quantized.onnx` | 156,750,845 | `ec07c3cbb64172c39791e26ee870a65ac22b458c36722bfe2776b3dbf741e0c9` |
| `vocab.json` | 1,036,584 | `50d6a919f0a0601d56a04eb583c780d18553aa388254ba3158eb6a00f13e2c1a` |

- **Total 250,113,589 B = 250.1 MB (238.5 MiB).** The "~252 MB" /
  "about 251.6 MB" claim in `docs/OTHER-LANGUAGE.md` is close but
  overstates by ~1.5 MB; use 250.1 MB. If the existing `whisper-vocab`
  pack is reused (see below), the new download is 249,077,005 B.
- `vocab.json` is byte-identical to the existing `whisper-vocab` pack:
  same size, and downloading it from the small revision and hashing it
  gives the catalog's existing SHA-256 `50d6a919…`. No new vocab pack
  needed; small/tiny can share `whisper-vocab`.
- Naming note: `decoder_model_merged_quantized.onnx` and
  `decoder_model_merged_int8.onnx` are the same file (identical LFS
  oid). The encoder differs slightly by name:
  `encoder_model_int8.onnx` is 92,326,127 B, SHA-256
  `2601c9eb2d345c5916d4576d36f663a7c96589740fb2273828c48c3fc2c7db75`
  (33 B smaller). The existing base packs use the `_quantized` names,
  so the entries below keep that convention. Which encoder variant
  runs faster on-device is **unverified**.
- Licence, stated exactly as found:
  - `onnx-community/whisper-small` card/README declares **no licence**
    (front matter is only `base_model: openai/whisper-small`,
    `library_name: transformers.js`).
  - `openai/whisper-small` card declares **`license: apache-2.0`**.
  - So the clean claim is "Whisper weights Apache-2.0 per the OpenAI
    model card; ONNX export repo states no licence of its own." Do not
    copy the existing base packs' label blindly: those say
    "MIT (weights) / Apache-2.0 (ONNX export)", but the cards checked
    today say the opposite way round — `openai/whisper-base` card is
    `apache-2.0` and `onnx-community/whisper-base` card is also
    `apache-2.0`. The MIT claim was **not** verified from any card
    checked here; the catalog owner should review the base label.
  - Residual risk is low (format conversion of Apache-2.0 weights) but
    it is the owner's call. The zero-ambiguity alternative is to
    self-export from `openai/whisper-small` with Optimum and host the
    files as `models-v2` release assets; that also removes the HF
    dependency, at the cost of a 250 MB release upload.
- Quality honesty: small is a larger model than base and is expected
  to transcribe English/Chinese/Japanese/Korean/Thai better, but that
  gain is **not measured in Mm Speech yet**, and phone RTF/RAM/heat
  for a 250 MB int8 pack are **unverified**. It must not be marketed
  for Burmese: the M0 spike's Burmese Whisper-small result was very
  poor (different format, q5_0 GGML, but no evidence small fixes
  Burmese). Gate shipping on a phone benchmark + a small
  other-language accuracy spot-check, same as base.

## 2. Additional Nara voices

Source: `https://huggingface.co/api/models/YeeNyunn/nara-mini-v1/tree/main?recursive=true`
plus the repo's own `SHA256SUMS`, `LICENSE`, and `NOTICE` files.

- **There are no additional voices.** `packages/` contains exactly the
  four already in the catalog, and `onnx/` / `weights/` contain the
  same four (shoon, thazin, ko-banyar, htet-myat). NOTICE confirms:
  "The four preset voices were developed using synthetic speech
  generated with VoxCPM2…".
- Verified against upstream `SHA256SUMS` and LFS oids — catalog values
  are exact:

| Package | Bytes | SHA-256 |
| --- | ---: | --- |
| `packages/nara-mini-1-shoon.nara` | 173,121,142 | `e31d74e809b4129d976c261105a8f9faa7c4cf772738c66f34d0e9cd0e978ce4` |
| `packages/nara-mini-1-thazin.nara` | 173,128,771 | `7a5ebd0fada86a1c603d644a1964b41602593a59d337ab2b5380fc26225854ea` |
| `packages/nara-mini-1-ko-banyar.nara` | 173,125,747 | `dbddc4d0f17787ac4f29806d0c0a05317bc1560acaaf23f5fd56a25e65b31f73` |
| `packages/nara-mini-1-htet-myat.nara` | 173,127,303 | `e8eb76f4f08e5f5863ecb0153e7bde346e54b3eb5478c37c08ce4eb0a773a919` |

- Licence: Apache-2.0, verified three ways — card `license: apache-2.0`,
  a full `LICENSE` file (11,358 B), and `NOTICE` crediting Kokoro
  (hexgrad, Apache-2.0) and VoxCPM2 (OpenBMB, Apache-2.0). The
  existing attribution string is accurate.
- Current head revision: `3bb67349a64aa700c48964687f02c69635d4eeb9`
  (last modified 2026-11-16). **The catalog URLs use
  `/resolve/main/`, i.e. unpinned** — unlike the Whisper/SMaLL-100
  packs. If upstream ever force-pushes, downloads would fail checksum
  (safe, but broken). Recommend pinning all four URLs to the revision
  above, e.g.
  `https://huggingface.co/YeeNyunn/nara-mini-v1/resolve/3bb67349a64aa700c48964687f02c69635d4eeb9/packages/nara-mini-1-shoon.nara`.
  Same bytes, same hashes; only the URL changes.
- If more voices are wanted later, they would have to come from a new
  upstream release (watch this repo) or a different TTS family — no
  other clean Burmese voice pack was verified in this pass, and none
  should be added on spec.

## 3. freecoco fp32 option

Two possible sources, both checked:

- **GitHub `models-v1` release** (releases API, published 2026-12-16):
  contains only `freecoco-asr-fp16.onnx` (39,336,215 B, digest matches
  catalog), `freecoco-vocab.json` (60,989 B, matches), and
  `SHA256SUMS`. **No fp32 asset is hosted there.**
- **HF `thura2/freococo-myanmar-asr-onnx`** (the export the fp16 pack
  was converted from), pinned revision
  `e5041e673745d9fcd62872710820c22d8ccb9307`:
  - `freococo.onnx` — 78,115,082 B, SHA-256
    `07f445eb6fd7b558e3d59accd8bdbd579f4af13ef15cd2efb8d271eca0209a3c`
    (LFS oid and the repo README table agree).
  - Licence Apache-2.0 on the export card, and Apache-2.0 on the
    upstream `freococo/myanmar_asr` card (revision
    `e40d48e354f6ee1b8e15e4fc513cfba7d624e80a`, which the export README
    cites). Clean.
  - URL: `https://huggingface.co/thura2/freococo-myanmar-asr-onnx/resolve/e5041e673745d9fcd62872710820c22d8ccb9307/freococo.onnx`

**Recommendation: do not add it as a user-facing pack.** Honesty check
against `docs/M0-SPIKE.md` (17 clips ≤ 12 s): fp32 CER **1.50%** and
fp16 CER **1.50%** — identical. fp16 is half the download
(39.3 MB vs 78.1 MB), faster (weighted RTF 0.046 vs 0.059), and the
same RAM (~200 MB). There is no measured quality gain to sell; listing
an "fp32 quality" pack would be a fake upgrade. The only legitimate
reason to keep the fp32 entry ready is as a **fallback** if some
device's ONNX Runtime path mishandles fp16 — that failure has not been
observed, so keep it in this document, not in the catalog. A
ready-to-paste entry is included below, clearly marked do-not-ship.

## 4. Other clean options considered

### Whisper-tiny int8 (fast pack) — verified, optional

Source: `onnx-community/whisper-tiny`, pinned revision
`ff4177021cc41f7db950912b73ea4fdf7d01d8e7` (last modified 2025-06-19).

| File | Bytes | SHA-256 (HF LFS oid) |
| --- | ---: | --- |
| `onnx/encoder_model_quantized.onnx` | 10,124,990 | `2af4a414ca47aa30f61246017e5fe82b0a8d229281d1255ba666a2a7f6b84d19` |
| `onnx/decoder_model_merged_quantized.onnx` | 30,719,241 | `25e807a962b6349356d0ea5d0dfe530b7e5bf0e2a484aeca0359d03143faddd3` |
| `vocab.json` (shared, already in catalog) | 1,036,584 | `50d6a919f0a0601d56a04eb583c780d18553aa388254ba3158eb6a00f13e2c1a` |

Total 41,880,815 B (41.9 MB); 40,844,231 B new download if
`whisper-vocab` is reused. Licence situation is identical to small:
export card states none, `openai/whisper-tiny` card is Apache-2.0.

Honesty: tiny is the weakest multilingual Whisper. Its value is speed
and storage, mainly for English; Chinese/Thai/Japanese/Korean quality
will be worse than base, by an amount **not measured here**. Worth
adding only if users ask for a fast/low-storage option, and only with
UI copy that says "fast, lower accuracy". Lower priority than small,
which improves the feature users already have. Same engine path as
base/small, so implementation cost is catalog-only (plus the
`versionLabel` fix noted below).

### Considered and not recommended now

- **Whisper-medium / large-v3-turbo**: `onnx-community/whisper-medium`
  does not resolve as a plain repo (API returned 401); variants exist
  (`whisper-medium-ONNX`, `whisper-large-v3-turbo`, …) but sizes,
  hashes, and licences were **not verified** in this pass, and int8
  medium-class packs are phone-hostile in size/RAM. Do not add without
  a fresh verification + phone benchmark.
- **`onnx-community/distil-small.en`** (revision
  `69be759f982d1d4c5b8a987d4140752742619bd0`): encoder 92,326,170 B +
  merged decoder 79,741,921 B + vocab 999,186 B, but English-only and
  its card states no licence (**unverified**). Base/small already
  cover English plus four more languages; not worth a third ASR family.

## 5. Model-update mechanism design

Goal: new packs and fixed packs reach installed apps without an app
release, while everything keeps working fully offline and nothing
downloads without the user tapping it.

### Where the remote catalog lives

Recommendation: **a raw file in this repo**, `models/catalog.json` on
`main`, fetched from
`https://raw.githubusercontent.com/hidecard/mm-speech/main/models/catalog.json`.

- Pros: free, git history is the audit trail and rollback, editable in
  the GitHub web UI (Smith's browser-only push rule), one URL forever,
  CDN-cached (a few minutes' staleness is fine for model packs).
- Cons: `main` is mutable, so a bad push publishes instantly —
  mitigated by client-side validation + fallback below, and by the
  monotonic `catalogVersion` rule.
- Also attach the same `catalog.json` to each `models-vN` release as an
  immutable snapshot for audit. A release asset as the *primary* URL
  was rejected: every catalog tweak would need a new release or an
  asset replacement, and `releases/latest/download/...` cannot be used
  because app releases share the repo's "latest" slot.
- Trust boundary, stated plainly: the catalog carries the SHA-256s, so
  whoever controls the catalog controls what the app downloads. HTTPS
  + GitHub account security is the protection in v1. Client-side
  mitigations: only accept `downloadUrl`s on an allowlist of hosts
  (`github.com`, `huggingface.co` and its redirect CDN), require
  64-hex SHA-256 and positive size, and never auto-download. A signed
  catalog (e.g. ed25519 verified in the Rust core) is the phase-2
  hardening if the user base grows; do not block v1 on it.

### Catalog format

Keep pack field names identical to today's `ModelPack.fromJson`
(`id`, `name`, `purpose`, `sizeBytes`, `sha256`, `license`,
`attribution`, `downloadUrl`) so one parser serves bundled and remote,
and add versioning around it:

```json
{
  "schemaVersion": 1,
  "catalogVersion": 3,
  "generatedAt": "2026-12-17T00:00:00Z",
  "packs": [
    {
      "id": "whisper-small-encoder",
      "version": 1,
      "versionLabel": "Whisper small int8 · pinned revision",
      "engine": "whisper",
      "minAppVersion": "0.7.0",
      "name": "…", "purpose": "…",
      "sizeBytes": 92326160,
      "sha256": "a43a83f3…",
      "license": "Apache-2.0",
      "attribution": "…",
      "downloadUrl": "https://huggingface.co/…"
    }
  ]
}
```

Rules:

- `catalogVersion` is a monotonic integer, bumped on **every** publish.
  The client ignores a remote catalog whose `catalogVersion` is lower
  than the last one it accepted (downgrade/replay protection) and
  ignores `schemaVersion` values it does not understand.
- Per-pack `version` is a monotonic integer, bumped **only when the
  pack's bytes change**. Never publish different bytes under the same
  `id` + `version`. Pack `id`s are immutable; a new engine or
  incompatible format gets a new `id`.
- `engine` names the app feature that can run the pack
  (`freecoco`, `nara`, `whisper`, `small100`, …). A pack whose
  `engine` this app build does not know is shown as "needs a newer
  app version", never as installable. `minAppVersion` is the second
  gate for the same purpose.
- `versionLabel` replaces today's id-prefix guessing in
  `ModelPack.versionLabel` — note that the current getter returns
  "Whisper base int8 · pinned revision" for **any** `whisper-` id, so
  it must be fixed before small/tiny packs ship or they will be
  mislabelled.

### Installed state and "update available"

Today `ModelManager.refresh()` treats a pack as installed when
`<id>.pack` exists with exactly the catalog `sizeBytes`. That breaks
under updates: if a remote catalog changes a pack's size, the old
installed file suddenly looks "not installed". Fix with an installed
manifest:

- On every successful install/update, write a small sidecar manifest
  (one JSON file in the models directory) recording per pack:
  `id`, `version`, `sha256`, `sizeBytes`, `installedAt`.
- Legacy installs (no manifest entry) are inferred from the bundled
  catalog at `version: 1` if the file size matches — one-time
  migration, no re-download.
- A pack shows **"Update available"** when it is installed and the
  accepted remote catalog has the same `id` with
  `version > installed.version`. If `version` is equal but `sha256`
  differs, that is a publishing error or corruption: show it as
  "repair available" (re-download), not as a normal update.
- A remote pack with an unknown `id` shows a **"New"** badge; a pack
  present locally but absent remotely stays installed and usable
  (removal from the catalog never deletes user files; optionally mark
  `deprecated: true` in the catalog to hide it from new installs).
- Updating reuses the existing pipeline: download to `<id>.pack.part`
  (resumable), verify SHA-256, then atomically rename over
  `<id>.pack`. The old version keeps working until the new file
  verifies; a failed update leaves the old pack untouched. Show the
  size delta before the user confirms.

### Offline behaviour

- The bundled catalog (Rust + Dart mirror, as today) is the floor and
  always works with no network.
- On opening the Models screen (and on a manual "Check for updates"
  tap — no background polling, no account, no telemetry), fetch the
  remote catalog with a short timeout and `If-None-Match` caching.
  On success + validation, cache it to disk atomically and use it.
  On any failure (offline, timeout, invalid JSON, downgrade), silently
  use the last cached catalog, or the bundled one if there is no
  cache. The Models screen never blocks on the network.
- Show provenance honestly in the UI, e.g. "Model catalog v3 · checked
  2026-12-17" or "Offline — showing catalog v2 from 2026-12-10" /
  "bundled catalog". Never claim "up to date" when the check failed.
- Installed packs run exactly as before offline; updates are always
  user-initiated downloads, same as first installs.

### Implementation order (for the catalog owner)

1. Add `version` (+ `versionLabel`, `engine`) to `ModelPack` in Dart
   and Rust, defaulting existing packs to `version: 1`; fix
   `versionLabel` prefix guessing.
2. Installed-manifest sidecar + legacy migration; `refresh()` reads
   the manifest instead of size-matching the live catalog.
3. Remote fetch/cache/validate with the rules above; merge remote over
   bundled by `id`; update/new/repair badges + provenance line in the
   Models screen.
4. Publish `models/catalog.json` (starting `catalogVersion: 1`
   mirroring the bundled 12 packs), then add small/tiny packs by
   bumping `catalogVersion` — no app release needed from then on.
5. Tests: downgrade catalog rejected, invalid JSON falls back,
   unknown-engine pack not installable, same-version/different-hash
   shows repair, update keeps old pack on checksum failure, offline
   start uses cache/bundled.

## 6. Ready-to-paste Dart entries

For `fallbackCatalog` in `lib/core/model_catalog.dart`, with matching
entries in `rust_core/src/catalog.rs`. Licence strings follow §1/§4
exactly; adjust only if the owner chooses the self-export route.

```dart
  // Whisper-small int8 quality pack. Pinned HF revision
  // 36050c46d777d46dc4b5f43f6d90574fc38f8732; sizes/hashes verified
  // 2026-12-17 via HF LFS metadata. Shares the whisper-vocab pack
  // (byte-identical vocab.json, hash verified by download).
  // Ship only after phone RTF/RAM check (docs/MODEL-UPDATES.md §1).
  ModelPack(
    id: 'whisper-small-encoder',
    name: 'Other-language speech recognition, quality — Whisper small encoder (int8)',
    purpose: 'Transcribe English/Chinese/Japanese/Korean/Thai audio/video, higher accuracy than base',
    sizeBytes: 92326160,
    sha256: 'a43a83f3c5361cd591cfa7c36f14b43cf7cb22f47a415cc14a8d557be800fa92',
    license: 'Apache-2.0',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-small/resolve/36050c46d777d46dc4b5f43f6d90574fc38f8732/onnx/encoder_model_quantized.onnx',
  ),
  ModelPack(
    id: 'whisper-small-decoder',
    name: 'Other-language speech recognition, quality — Whisper small decoder (int8)',
    purpose: 'Transcribe English/Chinese/Japanese/Korean/Thai audio/video, higher accuracy than base',
    sizeBytes: 156750845,
    sha256: 'ec07c3cbb64172c39791e26ee870a65ac22b458c36722bfe2776b3dbf741e0c9',
    license: 'Apache-2.0',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-small/resolve/36050c46d777d46dc4b5f43f6d90574fc38f8732/onnx/decoder_model_merged_quantized.onnx',
  ),
  // Whisper-tiny int8 fast pack (optional). Pinned HF revision
  // ff4177021cc41f7db950912b73ea4fdf7d01d8e7; verified 2026-12-17.
  // Shares whisper-vocab. Lower accuracy than base — label it so.
  ModelPack(
    id: 'whisper-tiny-encoder',
    name: 'Other-language speech recognition, fast — Whisper tiny encoder (int8)',
    purpose: 'Transcribe English/Chinese/Japanese/Korean/Thai audio/video, fastest, lower accuracy',
    sizeBytes: 10124990,
    sha256: '2af4a414ca47aa30f61246017e5fe82b0a8d229281d1255ba666a2a7f6b84d19',
    license: 'Apache-2.0',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-tiny/resolve/ff4177021cc41f7db950912b73ea4fdf7d01d8e7/onnx/encoder_model_quantized.onnx',
  ),
  ModelPack(
    id: 'whisper-tiny-decoder',
    name: 'Other-language speech recognition, fast — Whisper tiny decoder (int8)',
    purpose: 'Transcribe English/Chinese/Japanese/Korean/Thai audio/video, fastest, lower accuracy',
    sizeBytes: 30719241,
    sha256: '25e807a962b6349356d0ea5d0dfe530b7e5bf0e2a484aeca0359d03143faddd3',
    license: 'Apache-2.0',
    attribution:
        'Whisper by OpenAI (Apache-2.0 model card), int8 ONNX export by onnx-community',
    downloadUrl:
        'https://huggingface.co/onnx-community/whisper-tiny/resolve/ff4177021cc41f7db950912b73ea4fdf7d01d8e7/onnx/decoder_model_merged_quantized.onnx',
  ),
```

Do-not-ship fallback, kept only in case an fp16 failure is ever
observed on a real device (§3 — same CER 1.50%, 2× size, slower):

```dart
  // DO NOT SHIP as a quality pack: fp32 CER == fp16 CER (1.50%,
  // docs/M0-SPIKE.md). Fallback only. Pinned HF revision
  // e5041e673745d9fcd62872710820c22d8ccb9307; verified 2026-12-17.
  ModelPack(
    id: 'freecoco-asr-fp32',
    name: 'Burmese speech recognition (freococo, fp32 fallback)',
    purpose: 'Dictate + Transcribe/subtitles ASR engine, fp16 fallback',
    sizeBytes: 78115082,
    sha256: '07f445eb6fd7b558e3d59accd8bdbd579f4af13ef15cd2efb8d271eca0209a3c',
    license: 'Apache-2.0',
    attribution: 'Model by freococo (myanmar_asr), ONNX export by thura2',
    downloadUrl:
        'https://huggingface.co/thura2/freococo-myanmar-asr-onnx/resolve/e5041e673745d9fcd62872710820c22d8ccb9307/freococo.onnx',
  ),
```

## Sources (all fetched 2026-12-17)

- `https://huggingface.co/api/models/onnx-community/whisper-small?blobs=true`
  and `…/tree/main?recursive=true` (revision, sizes, LFS SHA-256s)
- Same API shape for `onnx-community/whisper-tiny`,
  `onnx-community/whisper-base`, `YeeNyunn/nara-mini-v1`,
  `thura2/freococo-myanmar-asr-onnx`, `freococo/myanmar_asr`,
  `openai/whisper-small|tiny|base` (licence fields)
- Raw files: onnx-community whisper-small/tiny `README.md` (no licence
  declared), `YeeNyunn/nara-mini-v1` `SHA256SUMS` + `NOTICE`,
  `thura2/freococo-myanmar-asr-onnx` `README.md`
- `vocab.json` downloaded from the whisper-small and whisper-tiny
  pinned revisions and hashed locally (matches existing catalog)
- `https://api.github.com/repos/hidecard/mm-speech/releases/tags/models-v1`
  (asset list, sizes, digests — no fp32 asset)
- Repo: `lib/core/model_catalog.dart`, `lib/core/model_manager.dart`,
  `rust_core/src/catalog.rs`, `docs/M0-SPIKE.md`, `docs/OTHER-LANGUAGE.md`

Unverified, explicitly: on-device RTF/RAM/heat and accuracy gain for
whisper-small/tiny in Mm Speech; `_quantized` vs `_int8` encoder speed;
any MIT licence claim for Whisper weights; whisper-medium /
large-v3-turbo / distil-small.en sizes, hashes, and licences.
