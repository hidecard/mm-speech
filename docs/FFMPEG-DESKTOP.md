# Desktop FFmpeg bundling

Status: staging scripts ready (`tool/fetch-desktop-ffmpeg.sh`,
`tool/fetch-desktop-ffmpeg.ps1`); workflow wiring and the
`locate_ffmpeg` fix below are still to land. Until then FFmpeg is
located, not bundled, exactly as `rust_core/src/ffmpeg.rs` says.

## Pin (Windows + Linux)

- Source: FFmpeg-Builds (BtbN) static builds —
  <https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases>
- Release tag: `autobuild-2026-11-30-12-45` (FFmpeg
  `n8.1.3-1018-g945159fc5b`, 8.1 branch). A **month-end** tag is
  pinned on purpose: upstream keeps only the last ~14 daily builds
  but keeps each month's last build for two years, so pinning a
  mid-month daily (or Mm Cut's unpinned `latest`) either rots or
  silently changes under us.
- Variant: `lgpl` static (not `-shared`, no DLL/.so family to stage;
  not `gpl`, so no libx264/libx265). Configured with
  `--enable-version3` and without `--enable-gpl`/`--enable-nonfree`,
  i.e. LGPL-3.0-or-later, with third-party libs under their own
  licences (libass ISC, OpenH264 BSD-2-Clause, …). The archive's
  `LICENSE.txt` is staged next to the binary as
  `ffmpeg-LICENSE.txt`; keep the source offer (exact release URL
  above + build scripts at that tag) in `THIRD_PARTY_NOTICES.md`
  when this ships.
- Capability: the lgpl variant includes libass, so the `subtitles`
  filter burn-in needs is present, plus `libopenh264` and the
  built-in `mpeg4` encoder (no `libx264` — that is GPL-only). The
  fetch scripts verify all of this on the staged binary and fail
  the build if it ever stops being true. Note the current Rust
  burn-in tries `libx264` then `mpeg4`; with the bundled build the
  first attempt always fails and `mpeg4` does the work — adding
  `libopenh264` (with `-b:v`, it has no CRF) ahead of `mpeg4` would
  give H.264 output instead of MPEG-4 Part 2.
- `ffprobe` is deliberately **not** staged: nothing in the app
  calls it, and it is roughly the same size as `ffmpeg` again.

| Platform | Asset | Archive | sha256 |
| --- | --- | --- | --- |
| Windows x86_64 | `ffmpeg-n8.1.3-1018-g945159fc5b-win64-lgpl-8.1.zip` | 163.2 MiB | `a38f0e8a61686838186ac51e7b81afe3e23a5950b5e9346b38114689da8e02bc` |
| Linux x86_64 | `ffmpeg-n8.1.3-1018-g945159fc5b-linux64-lgpl-8.1.tar.xz` | 53.9 MiB | `254dbd9798cfd2248168239121a3385f06c6d41919051ebe11a5317c2ac2af5e` |
| macOS arm64 | — none (see below) | — | — |

Hashes are from that release's `checksums.sha256`. The archives
are large because they also carry ffprobe/ffplay/docs; only
`ffmpeg` is staged, but the staged static binary itself measured
**142,358,800 bytes (~136 MiB)** on Linux — budget for the
bundle/zip/DEB growing by roughly that much uncompressed
(compressed download grows by about the archive sizes above).
Windows staged size to confirm on first CI run. Verified locally
2026-12-17 by running the fetch script end to end: sha256 match,
`ffmpeg version n8.1.3-1018-g945159fc5b-20261130`, configuration
shows `--enable-version3 --enable-libass --enable-libopenh264
--disable-libx264 --disable-libx265` (no `--enable-gpl`), the
`subtitles`/`ass` filters and `libopenh264`/`mpeg4` encoders are
present, the staged `LICENSE.txt` is the LGPL-3.0 text, and a
1-second lavfi clip burned an SRT in successfully with both
`mpeg4` and `libopenh264`.

Re-pinning: choose a newer month-end tag, update tag/asset/sha256
in **both** fetch scripts together (asset names embed FFmpeg's
git-describe and change every build), re-run the shell script
locally, and let CI prove the PowerShell one.

## macOS arm64: no clean LGPL option today

FFmpeg-Builds publishes win/linux targets only — there is no macOS
asset at any licence. The known macOS static sources do not meet
the LGPL bar:

- evermeet.cx: Intel x86_64 only, and built `--enable-gpl` with
  libx264/libx265 (GPL-3.0). Wrong arch and wrong licence.
- osxexperts.net: arm64 builds exist, but no published configure
  line/licence to verify LGPL status.
- Martin Riedl build server / ErsatzTV macosarm64: GPL builds.

So macOS ships **without** bundled FFmpeg for now: the app locates
a system one via `$MM_SPEECH_FFMPEG` or `PATH` (e.g.
`brew install ffmpeg` — user-installed, its licence is the user's
copy, not something we redistribute; check
`ffmpeg -filters | grep subtitles` for burn-in), and WAV work is
unaffected when none is found. `fetch-desktop-ffmpeg.sh` on Darwin
exits non-zero with this explanation instead of silently staging a
GPL binary; setting `MM_SPEECH_FFMPEG_URL` +
`MM_SPEECH_FFMPEG_SHA256` stages a self-built/vetted archive
through the same verify-and-check path if we later build our own
LGPL arm64 FFmpeg on a macOS runner. Any bundled macOS binary also
needs Developer ID signing + notarization and must run under the
app sandbox (`macos/Runner/Release.entitlements` has
`app-sandbox: true`) — another reason not to bolt on a third-party
binary casually.

## Staging paths in the bundle

- Windows: `build/windows/x64/runner/Release/ffmpeg.exe` +
  `ffmpeg-LICENSE.txt`, next to `mm_speech.exe` (so the portable
  zip and any installer inherit them).
- Linux: `build/linux/x64/release/bundle/ffmpeg` +
  `ffmpeg-LICENSE.txt`, at the bundle root next to `mm_speech`
  (the DEB step copies the whole bundle to `/opt/mm-speech/`).
- macOS (future, if a vetted build exists):
  `Mm Speech.app/Contents/MacOS/ffmpeg` next to the app executable
  (not `Contents/Resources` — it is code, must be signed as such).

## Blocker: `locate_ffmpeg` does not look next to the executable

Dart passes `getApplicationSupportDirectory()` as `appDir`
(`lib/main.dart`), i.e. a per-user data directory — **not** the
install/bundle directory. So a bundled `ffmpeg` sitting next to
the app executable will never be found by the current search
(`$MM_SPEECH_FFMPEG`, `appDir/ffmpeg[.exe]`, `appDir/ffmpeg/…`,
`PATH`). Before/with wiring the workflow steps, `locate_ffmpeg`
must also check the executable's own directory, e.g.
`std::env::current_exe()` → parent → `ffmpeg[.exe]` (and for
macOS that parent is `Contents/MacOS`, matching the staging path
above). Order: env override, exe dir, app dir, PATH. Add a unit
test with a temp exe-dir layout if the function is refactored to
take candidate dirs.

## Evidence

- Release + asset names/sizes:
  <https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/tag/autobuild-2026-11-30-12-45>
- Checksums:
  <https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/autobuild-2026-11-30-12-45/checksums.sha256>
- Variant/retention/targets (win/linux only, lgpl lacks
  libx264/libx265, month-end builds kept two years): project
  README via <https://github.com/FFmpeg-Builds/FFmpeg-Builds>
- evermeet configure line (`--enable-gpl --enable-libass
  --enable-libx264 …`, Intel): <https://evermeet.cx/ffmpeg/>
- macOS GPL-only summary: <https://www.beemmeup.io/blog/shipping-ffmpeg-inside-a-desktop-app>
