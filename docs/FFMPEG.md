# FFmpeg bundling

Mm Speech uses FFmpeg for exactly two jobs, both in Transcribe:

1. **Audio extraction** — mp3/m4a/ogg/flac and the audio track of
   mp4/mov/mkv/webm become 16 kHz mono WAV for the ASR engine
   (`rust_core/src/ffmpeg.rs: extract_audio_args`).
2. **Subtitle burn-in** — the edited SRT is rendered into the video
   with FFmpeg's `subtitles` filter, re-encoded as mpeg4 video +
   AAC audio in MP4 (`burn_in_args`). The code tries `libx264`
   first and falls back to the built-in `mpeg4` encoder.

WAV input needs no FFmpeg at all. Dictate, Speak and Convert never
touch it.

## Why the libass stack is required

The `subtitles` filter is not part of plain FFmpeg: it exists only
when FFmpeg is built `--enable-libass`. libass (ASS/SSA subtitle
renderer) in turn needs:

| Library | Role in burn-in | Licence |
| --- | --- | --- |
| libass | Parses SRT/ASS, lays out and rasterises subtitle images | ISC |
| HarfBuzz | OpenType text shaping — essential for Burmese script (stacked consonants, medials, kinzi) to render in the right order and form | MIT-like ("Old MIT") |
| FreeType | Glyph rasterisation from TTF/OTF/TTC font files | FreeType Licence (FTL; the GPL alternative is not used) |
| FriBidi | Unicode bidirectional algorithm (mixed-direction text) | LGPL-2.1-or-later |

Mm Cut's Android FFmpeg is a plain LGPL build without
libfreetype/libass, so it has **no `subtitles` filter** and cannot
be reused here. That is the whole reason Mm Speech builds its own:
`tool/build-android-ffmpeg.sh`.

No GPL component is involved anywhere: FFmpeg is configured
without `--enable-gpl` / `--enable-nonfree` (so no libx264 — hence
the mpeg4 fallback), and every library above is LGPL/ISC/FTL/MIT.
The build script asserts `CONFIG_GPL 0` and `CONFIG_NONFREE 0` in
the generated config and fails otherwise.

### Fonts: the part that bites

libass is built **without fontconfig**. There is no fontconfig
configuration or cache on Android, and bundling fontconfig would
drag in expat plus runtime config files. Without a system font
provider, libass only finds fonts that the filter is pointed at:

- the `fontsdir` filter option, and
- fonts embedded in an ASS file (our SRTs embed none).

So burn-in **must** pass a fonts directory. Wired in v0.5.0: the
app bundles Noto Sans Myanmar Regular (OFL-1.1, 192 KB asset),
extracts it to the app directory on first burn-in, and
`burn_in_args` passes
`fontsdir=<that dir>:force_style='FontName=Noto Sans Myanmar'`.
Without `fontsdir` the filter still "succeeds" but renders boxes
or nothing — a silent wrong result, the worst kind. The filter
syntax is proven on Linux (rendered Burmese glyphs in a test
frame); burn-in is not done until a real phone shows Burmese
glyphs in the output video.

FreeType is likewise built without zlib/bzip2/png/brotli: plain
TTF/OTF/TTC fonts need none of them (no WOFF2, no colour-bitmap
emoji fonts in subtitles).

## Per-platform design

| Platform | FFmpeg source | Location at runtime | Status |
| --- | --- | --- | --- |
| Android arm64-v8a | Built by `tool/build-android-ffmpeg.sh` (this doc): FFmpeg 7.1.1 LGPL + libass stack, static, minimal components | `android/app/src/main/jniLibs/arm64-v8a/libffmpeg.so`, extracted to `nativeLibraryDir` (`android:extractNativeLibs="true"` is already set) and exec'd from there | CI job + jniLibs staging + locator wired (v0.5.0); first CI build + phone proof pending |
| Windows | Pinned FFmpeg-Builds (BtbN) LGPL static, libass verified — see FFMPEG-DESKTOP.md | `ffmpeg.exe` next to the app executable | Bundled by CI fetch script (v0.5.0); first CI run pending |
| macOS | No clean LGPL arm64 static build exists (verified, FFMPEG-DESKTOP.md) | System FFmpeg via `PATH` / `$MM_SPEECH_FFMPEG` (`brew install ffmpeg`) | **Not bundled** — honest fallback; WAV unaffected |
| Linux | Pinned FFmpeg-Builds (BtbN) LGPL static, libass + burn-in proven locally | `ffmpeg` in the bundle root (DEB `/opt/mm-speech/`) | Bundled by CI fetch script (v0.5.0) |

The locator (`locate_ffmpeg`) searches `$MM_SPEECH_FFMPEG`, the
app directory, the executable's directory (desktop bundles, incl.
macOS `Contents/Resources`), the Android native-library directory
(found via `/proc/self/maps` — sibling `libffmpeg.so` of the Rust
core), then `PATH`.

Only arm64-v8a is built for Android. That matches the app's
current single-ABI release; a 32-bit or x86_64 emulator build would
be a second run of the same script with a different triple, not a
different design.

## Android build

`tool/build-android-ffmpeg.sh [output-dir]` with `NDK` (or
`ANDROID_NDK_HOME`) set. It:

1. Downloads pinned tarballs and verifies SHA-256 before
   extracting (FFmpeg 7.1.1, libass 0.17.3, FriBidi 1.0.16,
   FreeType 2.13.3, HarfBuzz 10.2.0 — versions, URLs and hashes
   are at the top of the script, with hash provenance).
2. Cross-builds FriBidi, FreeType and HarfBuzz with Meson
   (generated Android cross file, static, `-fPIC`), then libass
   with autotools (static, no fontconfig, no libunibreak).
   FreeType is built without HarfBuzz and HarfBuzz without
   FreeType to break their circular dependency; libass uses each
   directly. HarfBuzz is C++, so libc++/libc++abi are
   static-linked into the final binary — no `libc++_shared.so`
   is staged (a wrong-NDK shared STL is what broke Mm Cut
   v0.1.33 on phone).
3. Builds FFmpeg `--disable-everything` plus an explicit minimal
   component list: demuxers/decoders for the formats above
   (including the `srt`/`ass` demuxer+decoder the subtitles
   filter itself needs), mpeg4/aac/pcm_s16le encoders, mp4/mov/wav
   muxers, `subtitles`/`ass`/`scale`/`aresample`/`transpose`
   filters (transpose/hflip/vflip for phone-video autorotation),
   `file` protocol only. No network, no avdevice, no postproc,
   no ffplay/ffprobe, no autodetect.
4. Asserts from `ffbuild/config*.h` that libass, the subtitles
   filter and the mpeg4/aac encoders are present and GPL/nonfree/
   network are absent (the arm64 binary cannot run on an x86_64
   CI runner, so config headers are the evidence).
5. Strips the binary to `libffmpeg.so`, writes
   `ffmpeg-LICENSE.txt` (source-offer header with every pin, then
   the LGPL-2.1, ISC, FriBidi LGPL, FTL and HarfBuzz licence
   texts from the exact tarballs built), checks with
   `llvm-readelf` that the ELF is AArch64 and every `DT_NEEDED`
   is an Android system library, checks for undefined libc++
   symbols, and prints the size.

Host tools: bash, curl, tar, make, meson, ninja, pkg-config,
python3. On GitHub's ubuntu runner that is
`sudo apt-get install -y meson ninja-build pkg-config` on top of
the preinstalled set.

### Size

**Estimate, not measured:** a stripped minimal arm64 build like
this is expected to land around **8–14 MB** (Mm Cut's full-codec
plain build is larger; the libass stack adds roughly 1–2 MB of
that, mostly HarfBuzz). Replace this with the real number from
the first CI run — the script prints it — and update this section
rather than quoting the estimate. The APK grows by roughly the
compressed size of the `.so`; `extractNativeLibs="true"` also
means an extracted copy on device storage.

## Licences and source offer

| Component | Version | Licence | How it ships |
| --- | --- | --- | --- |
| FFmpeg | 7.1.1 | LGPL-2.1-or-later (this build: no GPL/nonfree parts) | Static in `libffmpeg.so` |
| libass | 0.17.3 | ISC | Static |
| FriBidi | 1.0.16 | LGPL-2.1-or-later | Static |
| FreeType | 2.13.3 | FTL (chosen over its GPL alternative) | Static |
| HarfBuzz | 10.2.0 | MIT-like | Static |
| Android system libs (libc, libm, libdl, liblog, libz) | — | Android platform licences | Dynamic (`DT_NEEDED`), provided by the device |

Static linking LGPL libraries into one executable is the normal
FFmpeg-on-Android arrangement, but it carries the LGPL
relinking/source obligations. The corresponding source offer is:
the unmodified upstream tarballs at the pinned versions/URLs/
SHA-256 hashes listed at the top of
`tool/build-android-ffmpeg.sh` and in the shipped
`ffmpeg-LICENSE.txt`, plus that build script itself, which is how
anyone rebuilds and replaces `libffmpeg.so`. Keep
`ffmpeg-LICENSE.txt` next to the binary in the APK and keep the
pins and this doc in the repo; if a version is bumped, bump the
script pin, this table and `THIRD_PARTY_NOTICES.md` together.
(This is a practical summary, not legal advice.)

## Fallback behaviour

- **No FFmpeg found** (not bundled on that platform/build, or
  locator not wired): the UI says so plainly. WAV transcription,
  Dictate, Speak and Convert keep working; compressed-format
  extraction and burn-in are unavailable. Nothing is faked.
- **FFmpeg without libass** (e.g. a system build lacking the
  filter): extraction works; burn-in fails with FFmpeg's own
  `No such filter: 'subtitles'` error tail shown to the user.
  The bundled Android build cannot be in this state — the script
  fails the build if the filter is missing.
- **No libx264** (always, in LGPL builds): burn-in uses the
  built-in `mpeg4` encoder. Output is valid MP4/AAC, larger and
  lower quality than x264 at the same bitrate; the UI reports
  which encoder succeeded.
- **Missing fonts**: see "Fonts" above — must be prevented by
  passing `fontsdir`, not detected after the fact.
- **Android sidecar build fails in CI**: follow the Mm Cut
  pattern — the APK still ships (without `libffmpeg.so`) and the
  app falls back to the no-FFmpeg behaviour above, rather than
  blocking the release. The failure stays visible in CI; it is
  not silently swallowed.

## Not yet done

- First CI run of the Android cross-build (script not yet run
  end-to-end; Meson option names / libass configure link tests are
  the unknowns) and of the Windows fetch script.
- Real-phone verification: extraction and a Burmese burn-in on
  device. CI config assertions are not phone proof.
- macOS bundling (no LGPL arm64 build to bundle; see above).
- Desktop bundle size: BtbN static ffmpeg is ~136 MiB unstripped;
  the fetch script strips it, final size from first CI run.
- libass 0.17.3 tarball hash has only one (third-party lockfile)
  source so far; verify against the upstream detached signature
  and record a second source in the script header.
