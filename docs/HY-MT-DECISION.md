# Hy-MT translation upgrade — decision needed (Smith)

Current: SMaLL-100 615 MB, gist-level Burmese.
Option: Hy-MT GGUF (Apache-2.0, ~1.13-1.35 GB) + llama.cpp runtime.
Pros: likely much better Myanmar. Cons: 2x download, second native
runtime on 4 platforms, phone RAM/heat unmeasured, weeks of work.
Recommendation: optional "Quality translation pack" only, keep SMaLL-100
default; spike on desktop first, measure CER/quality + speed, ship only
if clearly better. Avoid HY-MT1.5 (restricted licence).
Decision for Smith: spike now / later / never.
