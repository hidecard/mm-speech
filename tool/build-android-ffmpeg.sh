#!/usr/bin/env bash
# Build a minimal, LGPL-only FFmpeg for Android arm64-v8a (API 24) with
# the libass `subtitles` filter, for staging as jniLibs/libffmpeg.so.
#
# Why this exists: Mm Cut's plain LGPL Android FFmpeg has no
# libfreetype/libass, so it has no `subtitles` filter and cannot burn
# subtitles into video. Mm Speech Transcribe needs both jobs from one
# bundled binary:
#   1. extract audio (mp3/m4a/ogg/flac/mp4/mov/mkv/webm -> 16 kHz WAV)
#   2. burn an SRT into video (`-vf subtitles=...`, mpeg4/aac encode)
# So this script cross-builds the libass text stack (FriBidi, FreeType,
# HarfBuzz, libass) as static archives, then FFmpeg statically linked
# against them. No GPL component is enabled anywhere: no libx264, no
# --enable-gpl, no --enable-nonfree. See docs/FFMPEG.md.
#
# Usage:
#   NDK=/path/to/android-ndk tool/build-android-ffmpeg.sh [output-dir]
#
# Environment:
#   NDK / ANDROID_NDK_HOME / ANDROID_NDK_LATEST_HOME
#       Android NDK root (first set wins). Required.
#   OUTPUT_DIR   Where libffmpeg.so + ffmpeg-LICENSE.txt go.
#                Overridden by the positional argument.
#                Default: $PWD/build/ffmpeg-android
#   WORK_DIR     Scratch dir for downloads/sources/prefix.
#                Default: a fresh mktemp dir (deleted on success
#                unless KEEP_WORK=1). Point it at a CI cache dir to
#                reuse verified tarballs between runs; sources and
#                the prefix are rebuilt from scratch every run.
#   JOBS         Parallel jobs. Default: nproc, else 4.
#   KEEP_WORK=1  Keep WORK_DIR after a successful build (debugging).
#
# Host tools required: bash, curl, tar (+xz, gzip), make, meson,
# ninja, pkg-config, python3, sha256sum (or shasum). On the GitHub
# ubuntu runner: `sudo apt-get install -y meson ninja-build pkg-config`
# (the rest are preinstalled).
#
# Outputs (output-dir):
#   libffmpeg.so       stripped arm64-v8a PIE executable, named as a
#                      jniLib so Android extracts it to
#                      nativeLibraryDir where it may be exec'd
#                      (needs android:extractNativeLibs="true").
#   ffmpeg-LICENSE.txt LGPL-2.1 text + libass/FriBidi/FreeType/
#                      HarfBuzz licence texts + pinned source list.
#
# The script fails (non-zero) if: a tarball hash mismatches, the
# `subtitles` filter / libass / mpeg4 / aac are missing from the
# FFmpeg config, GPL/nonfree somehow got enabled, the ELF is not
# AArch64, or any DT_NEEDED entry is not an Android system library.
# It cannot run the arm64 binary on an x86_64 runner, so filter
# presence is asserted from config.h/config_components.h at the
# build root, not `ffmpeg -filters`.

set -euo pipefail

# ---------------------------------------------------------------- pins
# Every tarball is pinned by version + URL + SHA-256 and verified
# before extraction. Hash provenance (checked 2026-12-17):
#   FFmpeg   7.1.1   hash carried over from Mm Cut's Android sidecar
#                    job (already proven in its CI).
#   FriBidi  1.0.16  Ubuntu/Debian orig tarball checksum and the
#                    OpenEmbedded recipe agree.
#   FreeType 2.13.3  OpenEmbedded recipe checksum (Savannah .tar.xz).
#   HarfBuzz 10.2.0  Ubuntu orig tarball checksum and MacPorts agree.
#   libass   0.17.3  .tar.gz checksum from a third-party pinned
#                    lockfile only -- upstream publishes a detached
#                    .asc signature, not a checksum list, and no
#                    distro checksum for the .tar.gz was found.
#                    TODO: verify against the upstream signature /
#                    first CI download and record a second source.
#                    The pin still fails closed: if the bytes ever
#                    differ, this script stops instead of building.
FFMPEG_VERSION="7.1.1"
FFMPEG_URL="https://ffmpeg.org/releases/ffmpeg-${FFMPEG_VERSION}.tar.xz"
FFMPEG_SHA256="733984395e0dbbe5c046abda2dc49a5544e7e0e1e2366bba849222ae9e3a03b1"

FRIBIDI_VERSION="1.0.16"
FRIBIDI_URL="https://github.com/fribidi/fribidi/releases/download/v${FRIBIDI_VERSION}/fribidi-${FRIBIDI_VERSION}.tar.xz"
FRIBIDI_SHA256="1b1cde5b235d40479e91be2f0e88a309e3214c8ab470ec8a2744d82a5a9ea05c"

FREETYPE_VERSION="2.13.3"
FREETYPE_URL="https://download.savannah.gnu.org/releases/freetype/freetype-${FREETYPE_VERSION}.tar.xz"
FREETYPE_SHA256="0550350666d427c74daeb85d5ac7bb353acba5f76956395995311a9c6f063289"

HARFBUZZ_VERSION="10.2.0"
HARFBUZZ_URL="https://github.com/harfbuzz/harfbuzz/releases/download/${HARFBUZZ_VERSION}/harfbuzz-${HARFBUZZ_VERSION}.tar.xz"
HARFBUZZ_SHA256="620e3468faec2ea8685d32c46a58469b850ef63040b3565cde05959825b48227"

LIBASS_VERSION="0.17.3"
LIBASS_URL="https://github.com/libass/libass/releases/download/${LIBASS_VERSION}/libass-${LIBASS_VERSION}.tar.gz"
LIBASS_SHA256="da7c348deb6fa6c24507afab2dee7545ba5dd5bbf90a137bfe9e738f7df68537"

ANDROID_API="24"
TARGET_TRIPLE="aarch64-linux-android"

# ------------------------------------------------------------- helpers
log() { printf '\n==> %s\n' "$*"; }
die() { printf 'error: %s\n' "$*" >&2; exit 1; }

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

# fetch <name> <url> <sha256> <dest-file>
# Reuses a cached file only if its hash already matches; a mismatch
# in cache is re-downloaded once, a mismatch after download is fatal.
fetch() {
  local name="$1" url="$2" want="$3" dest="$4" got
  if [ -f "$dest" ]; then
    got="$(sha256_of "$dest")"
    if [ "$got" = "$want" ]; then
      log "$name: cached tarball verified ($dest)"
      return 0
    fi
    log "$name: cached tarball hash mismatch, re-downloading"
    rm -f "$dest"
  fi
  log "$name: downloading $url"
  curl -fL --retry 5 --retry-delay 5 -o "$dest.part" "$url"
  got="$(sha256_of "$dest.part")"
  if [ "$got" != "$want" ]; then
    rm -f "$dest.part"
    die "$name: SHA-256 mismatch for $url (want $want, got $got)"
  fi
  mv "$dest.part" "$dest"
  log "$name: SHA-256 verified"
}

# extract <tarball> <dest-dir>  (dest recreated empty)
extract() {
  local tarball="$1" dest="$2"
  rm -rf "$dest"
  mkdir -p "$dest"
  tar -xf "$tarball" -C "$dest" --strip-components=1
}

# ------------------------------------------------------------ arguments
OUTPUT_DIR="${1:-${OUTPUT_DIR:-$PWD/build/ffmpeg-android}}"
NDK="${NDK:-${ANDROID_NDK_HOME:-${ANDROID_NDK_LATEST_HOME:-}}}"
[ -n "$NDK" ] || die "set NDK (or ANDROID_NDK_HOME) to the Android NDK root"
[ -d "$NDK/toolchains/llvm/prebuilt" ] || die "NDK not found at: $NDK"

# The prebuilt host tag differs per runner OS; take the only entry.
HOST_TAG="$(ls "$NDK/toolchains/llvm/prebuilt" | head -n 1)"
TC="$NDK/toolchains/llvm/prebuilt/$HOST_TAG"
CC="$TC/bin/${TARGET_TRIPLE}${ANDROID_API}-clang"
CXX="$TC/bin/${TARGET_TRIPLE}${ANDROID_API}-clang++"
[ -x "$CC" ] || die "NDK clang not found: $CC (API $ANDROID_API, arm64)"

for tool in curl tar make meson ninja pkg-config python3; do
  command -v "$tool" >/dev/null 2>&1 || die "host tool missing: $tool"
done

if [ -n "${WORK_DIR:-}" ]; then
  mkdir -p "$WORK_DIR"
  WORK_DIR="$(cd "$WORK_DIR" && pwd)"
  WORK_IS_TEMP=0
else
  WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/mm-speech-ffmpeg.XXXXXX")"
  WORK_IS_TEMP=1
fi
# Refuse obviously dangerous scratch roots before any rm -rf below.
case "$WORK_DIR" in
  ""|"/"|"$HOME"|"$PWD") die "refusing WORK_DIR=$WORK_DIR" ;;
esac

cleanup() {
  local rc=$?
  # Keep the work dir on failure so CI logs / a local rerun can
  # inspect configure logs; delete only a temp dir after success.
  if [ "$rc" = "0" ] && [ "$WORK_IS_TEMP" = "1" ] && [ "${KEEP_WORK:-0}" != "1" ]; then
    rm -rf "$WORK_DIR"
  else
    log "work dir kept: $WORK_DIR"
  fi
}
trap cleanup EXIT

JOBS="${JOBS:-$(nproc 2>/dev/null || echo 4)}"
DOWNLOADS="$WORK_DIR/downloads"
PREFIX="$WORK_DIR/prefix"
SRC="$WORK_DIR/src"
mkdir -p "$DOWNLOADS" "$OUTPUT_DIR"
OUTPUT_DIR="$(cd "$OUTPUT_DIR" && pwd)"
# Prefix and sources are rebuilt clean every run; only the verified
# tarballs in $DOWNLOADS may survive between runs (CI cache).
rm -rf "$PREFIX" "$SRC"
mkdir -p "$PREFIX" "$SRC"

export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
export PKG_CONFIG_PATH=""
export PKG_CONFIG_SYSROOT_DIR=""

log "NDK:        $NDK"
log "compiler:   $CC"
log "work dir:   $WORK_DIR"
log "output dir: $OUTPUT_DIR"
log "jobs:       $JOBS"

# ------------------------------------------------------------ downloads
fetch "FriBidi $FRIBIDI_VERSION"   "$FRIBIDI_URL"   "$FRIBIDI_SHA256"   "$DOWNLOADS/fribidi.tar.xz"
fetch "FreeType $FREETYPE_VERSION" "$FREETYPE_URL"  "$FREETYPE_SHA256"  "$DOWNLOADS/freetype.tar.xz"
fetch "HarfBuzz $HARFBUZZ_VERSION" "$HARFBUZZ_URL"  "$HARFBUZZ_SHA256"  "$DOWNLOADS/harfbuzz.tar.xz"
fetch "libass $LIBASS_VERSION"     "$LIBASS_URL"    "$LIBASS_SHA256"    "$DOWNLOADS/libass.tar.gz"
fetch "FFmpeg $FFMPEG_VERSION"     "$FFMPEG_URL"    "$FFMPEG_SHA256"    "$DOWNLOADS/ffmpeg.tar.xz"

extract "$DOWNLOADS/fribidi.tar.xz"  "$SRC/fribidi"
extract "$DOWNLOADS/freetype.tar.xz" "$SRC/freetype"
extract "$DOWNLOADS/harfbuzz.tar.xz" "$SRC/harfbuzz"
extract "$DOWNLOADS/libass.tar.gz"   "$SRC/libass"
extract "$DOWNLOADS/ffmpeg.tar.xz"   "$SRC/ffmpeg"

# ------------------------------------------------------- meson cross file
# One cross file for the three Meson deps. needs_exe_wrapper=true
# because arm64 test binaries cannot run on the x86_64 runner; the
# deps' configure checks must not try. -fPIC everywhere: these static
# archives are linked into a PIE executable. 16 KiB max page size to
# match Mm Cut / current Android devices.
CROSS_FILE="$WORK_DIR/android-arm64-cross.txt"
cat > "$CROSS_FILE" <<EOF
[binaries]
c = '$CC'
cpp = '$CXX'
ar = '$TC/bin/llvm-ar'
strip = '$TC/bin/llvm-strip'
pkg-config = 'pkg-config'

[built-in options]
c_args = ['-fPIC', '-O2']
cpp_args = ['-fPIC', '-O2']
c_link_args = ['-Wl,-z,max-page-size=16384']
cpp_link_args = ['-Wl,-z,max-page-size=16384']

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'armv8-a'
endian = 'little'

[properties]
# Deliberately NO sys_root property. Meson turns sys_root into
# PKG_CONFIG_SYSROOT_DIR for its pkg-config calls (overriding the
# empty value exported above), and pkg-config then prepends it to
# every absolute -I/-L in our prefix .pc files, producing nonsense
# like -I<NDK>/sysroot$PREFIX/include/freetype2 (CI 49961456617:
# harfbuzz hb-ft.cc 'ft2build.h' not found). Our deps live in
# $PREFIX, outside the NDK sysroot, so their paths must stay
# absolute. The NDK clang wrappers already embed --sysroot, so
# system headers/libs resolve without the property.
needs_exe_wrapper = true
EOF

meson_build() {
  # meson_build <name> <src-dir> [extra -D options...]
  local name="$1" src="$2"
  shift 2
  log "building $name (meson, static)"
  # --wrap-mode=nodownload: never let Meson fetch subprojects (glib
  # etc.) from the network; everything here is pinned above.
  # PKG_CONFIG_LIBDIR (exported) keeps host .pc files invisible, so
  # `auto` features cannot silently pick up host libraries.
  meson setup \
    --cross-file "$CROSS_FILE" \
    --prefix "$PREFIX" \
    --libdir lib \
    --default-library=static \
    --buildtype=release \
    --wrap-mode=nodownload \
    -Db_staticpic=true \
    "$@" \
    "$src/build" "$src"
  meson compile -C "$src/build" -j "$JOBS"
  meson install -C "$src/build"
}

# FriBidi: bidirectional algorithm for libass. LGPL-2.1+.
meson_build "FriBidi $FRIBIDI_VERSION" "$SRC/fribidi" \
  -Dbin=false -Dtests=false -Ddocs=false

# FreeType: glyph rasteriser. Built WITHOUT HarfBuzz to break the
# freetype<->harfbuzz circle (libass does its shaping through
# HarfBuzz directly; FreeType's HarfBuzz autohinter aid is not
# needed). No zlib/bzip2/png/brotli: plain TTF/OTF/TTC system fonts
# need none of them. FTL licence (not the GPL alternative).
meson_build "FreeType $FREETYPE_VERSION" "$SRC/freetype" \
  -Dzlib=disabled -Dbzip2=disabled -Dpng=disabled \
  -Dharfbuzz=disabled -Dbrotli=disabled -Dtests=disabled

# HarfBuzz: OpenType shaping (essential for Burmese script).
# FreeType integration off (hb-ft not needed by libass), and every
# optional integration off so no glib/icu/cairo/graphite sneaks in.
# MIT-like licence. It is C++, so the final FFmpeg link static-links
# libc++ below.
meson_build "HarfBuzz $HARFBUZZ_VERSION" "$SRC/harfbuzz" \
  -Dglib=disabled -Dgobject=disabled -Dcairo=disabled \
  -Dicu=disabled -Dfreetype=disabled -Dgraphite=disabled \
  -Dtests=disabled -Ddocs=disabled

# HarfBuzz's .pc advertises `-lstdc++` in Libs.private, which on
# Android is the minimal system stub, not the libc++ HarfBuzz was
# compiled against. Drop it; the real libc++ archives are added
# explicitly at the FFmpeg link so no libc++_shared.so is needed.
if [ -f "$PREFIX/lib/pkgconfig/harfbuzz.pc" ]; then
  sed -i.bak 's/ -lstdc[+][+]//g' "$PREFIX/lib/pkgconfig/harfbuzz.pc"
  rm -f "$PREFIX/lib/pkgconfig/harfbuzz.pc.bak"
fi

# ---------------------------------------------------------------- libass
# Autotools. No fontconfig: there is no fontconfig config/cache on
# Android, and bundling it would drag in expat + runtime config
# files. Without a system font provider, libass takes fonts only
# from the filter's fontsdir (and embedded ASS fonts), so the app
# MUST pass fontsdir (e.g. /system/fonts or a bundled Myanmar font
# dir) -- see docs/FFMPEG.md. No libunibreak (line breaking aid,
# optional). ISC licence.
# HarfBuzz is C++: libass's configure link tests and the final
# FFmpeg link both need the NDK libc++ archives explicitly, because
# the C driver does not add them and the system libstdc++.so stub is
# not libc++. Static archives only -- no libc++_shared.so staged.
STL_DIR="$TC/sysroot/usr/lib/$TARGET_TRIPLE"
STL_LIBS="$STL_DIR/libc++_static.a $STL_DIR/libc++abi.a"
[ -f "$STL_DIR/libunwind.a" ] && STL_LIBS="$STL_LIBS $STL_DIR/libunwind.a"

log "building libass $LIBASS_VERSION (autotools, static)"
(
  cd "$SRC/libass"
  CC="$CC" CXX="$CXX" \
  AR="$TC/bin/llvm-ar" RANLIB="$TC/bin/llvm-ranlib" \
  STRIP="$TC/bin/llvm-strip" \
  CFLAGS="-fPIC -O2 -I$PREFIX/include" \
  LDFLAGS="-L$PREFIX/lib -Wl,-z,max-page-size=16384 $STL_LIBS" \
  ./configure \
    --host="$TARGET_TRIPLE" \
    --prefix="$PREFIX" \
    --enable-static --disable-shared \
    --disable-fontconfig \
    --disable-libunibreak \
    --disable-require-system-font-provider
  make -j "$JOBS"
  make install
)

# Libtool bundles the absolute .a paths from LDFLAGS (the libc++
# archives) as nested members of libass.a. lld then warns they are
# "neither ET_REL" and ignores them, which breaks FFmpeg's libass
# configure check. Strip any nested archive members; the real libc++
# archives are linked explicitly at the FFmpeg link (EXTRA_LIBS).
for member in $("$TC/bin/llvm-ar" t "$PREFIX/lib/libass.a" | grep '\.a$' || true); do
  log "removing nested archive member $member from libass.a"
  "$TC/bin/llvm-ar" d "$PREFIX/lib/libass.a" "$member"
done
"$TC/bin/llvm-ranlib" "$PREFIX/lib/libass.a"

for pc in fribidi freetype2 harfbuzz libass; do
  pkg-config --exists "$pc" || die "pkg-config cannot find $pc in $PREFIX"
  # Guard the sysroot-prefixing bug (see cross file): every dep's
  # include path must resolve inside $PREFIX, never under the NDK
  # sysroot. libass/FFmpeg consume these .pc files via plain
  # pkg-config with PKG_CONFIG_SYSROOT_DIR="" exported above.
  case "$(pkg-config --cflags "$pc")" in
    *"-I$PREFIX/include"*) ;;
    *) die "pkg-config $pc cflags do not point into $PREFIX: $(pkg-config --cflags "$pc")" ;;
  esac
  log "pkg-config $pc $(pkg-config --modversion "$pc")"
done

# ---------------------------------------------------------------- FFmpeg
# Minimal component set for exactly the two app jobs, LGPL only.
# --disable-everything then explicit enables, so nothing GPL or
# network-capable can creep in by default. Component notes:
#   demuxers  mov covers mp4/m4a/mov; matroska covers mkv/webm;
#             srt/ass are needed by the subtitles filter itself,
#             which opens the subtitle file through libavformat.
#   decoders  common audio (aac/mp3/flac/vorbis/opus/alac/pcm/ac3/
#             eac3/amr) + video for burn-in (h264/hevc/vp8/vp9/
#             av1/mpeg4/mjpeg) + srt/ass/webvtt/mov_text subtitle
#             decoders for the filter.
#   encoders  mpeg4 + aac (burn-in; libx264 is GPL and absent, the
#             app already falls back libx264 -> mpeg4) and
#             pcm_s16le (16 kHz WAV extraction).
#   muxers    mp4/mov (burn-in output) + wav (extraction output).
#   filters   subtitles/ass (libass), scale/format (auto-inserted
#             conversion), aresample/aformat (16 kHz mono),
#             transpose/hflip/vflip (phone-video autorotation),
#             null/anull (graph plumbing).
#   protocols file only. No network, no devices, no ffplay/ffprobe.
# Explicit dep archives in link order (libass -> harfbuzz/freetype/
# fribidi -> libc++) so FFmpeg's libass configure check and the final
# link resolve even if pkg-config --static expansion is incomplete.
EXTRA_LIBS="$PREFIX/lib/libass.a $PREFIX/lib/libharfbuzz.a $PREFIX/lib/libfreetype.a $PREFIX/lib/libfribidi.a $STL_LIBS -lm -ldl -llog"

log "building FFmpeg $FFMPEG_VERSION (LGPL, libass, minimal)"
(
  cd "$SRC/ffmpeg"
  if ! ./configure \
    --prefix="$WORK_DIR/ffmpeg-out" \
    --target-os=android --arch=aarch64 --cpu=armv8-a \
    --enable-cross-compile \
    --cross-prefix="$TC/bin/${TARGET_TRIPLE}${ANDROID_API}-" \
    --cc="$CC" --cxx="$CXX" \
    --ar="$TC/bin/llvm-ar" --nm="$TC/bin/llvm-nm" \
    --ranlib="$TC/bin/llvm-ranlib" --strip="$TC/bin/llvm-strip" \
    --sysroot="$TC/sysroot" \
    --pkg-config=pkg-config --pkg-config-flags=--static \
    --enable-static --disable-shared \
    --disable-gpl --disable-nonfree --disable-version3 \
    --enable-libass \
    --enable-zlib \
    --disable-autodetect \
    --disable-doc --disable-avdevice --disable-postproc \
    --disable-network --disable-ffplay --disable-ffprobe \
    --disable-iconv --disable-debug \
    --disable-everything \
    --enable-ffmpeg \
    --enable-demuxer=mov,matroska,mp3,ogg,flac,wav,aac,srt,ass \
    --enable-decoder=aac,mp3float,alac,flac,vorbis,opus,pcm_s16le,pcm_s24le,pcm_f32le,pcm_alaw,pcm_mulaw,ac3,eac3,amrnb,amrwb,h264,hevc,vp8,vp9,av1,mpeg4,mjpeg,srt,ass,webvtt,mov_text \
    --enable-encoder=mpeg4,aac,pcm_s16le \
    --enable-muxer=mp4,mov,wav \
    --enable-parser=aac,aac_latm,mpegaudio,flac,opus,vorbis,h264,hevc,vp9,av1,mpeg4video \
    --enable-bsf=aac_adtstoasc,av1_frame_merge,vp9_superframe \
    --enable-filter=subtitles,ass,scale,format,aformat,aresample,transpose,hflip,vflip,null,anull \
    --enable-protocol=file \
    --extra-cflags="-fPIC -O2 -I$PREFIX/include" \
    --extra-ldflags="-L$PREFIX/lib -Wl,-z,max-page-size=16384" \
    --extra-libs="$EXTRA_LIBS"; then
    echo "== FFmpeg configure failed; libass section of ffbuild/config.log ==" >&2
    grep -n -i -A 30 -B 5 'libass' ffbuild/config.log >&2 || tail -100 ffbuild/config.log >&2
    exit 1
  fi
  make -j "$JOBS"
)

# Assert the config really contains what the app needs and nothing
# copyleft beyond LGPL. The arm64 binary cannot run here, so
# config.h/config_components.h is the evidence (plus configure log).
log "verifying FFmpeg config (subtitles/libass/mpeg4/aac, no GPL)"
# NOTE: FFmpeg writes config.h / config_components.h at the BUILD ROOT
# ($SRC/ffmpeg/config.h), not under ffbuild/ -- only config.mak and
# config.log live in ffbuild/. Grepping ffbuild/config.h silently
# matches nothing (grep -s hides the missing-file error), which made
# every check fail even with libass='yes' in configure.
CONFIG_HEADERS=(
  "$SRC/ffmpeg/config.h"
  "$SRC/ffmpeg/config_components.h"
  "$SRC/ffmpeg/ffbuild/config.h"
  "$SRC/ffmpeg/ffbuild/config_components.h"
)
config_grep() {
  local name="$1" want="$2" f found=0
  for f in "${CONFIG_HEADERS[@]}"; do
    [ -f "$f" ] || continue
    if grep -Eq "^[[:space:]]*#define[[:space:]]+${name}[[:space:]]+${want}([[:space:]]|$)" "$f"; then
      found=1
      break
    fi
  done
  if [ "$found" -ne 1 ]; then
    echo "== actual ${name} lines in config headers ==" >&2
    for f in "${CONFIG_HEADERS[@]}"; do
      if [ -f "$f" ]; then
        echo "-- $f" >&2
        grep -in "${name}" "$f" >&2 || echo "   (no ${name} line)" >&2
      else
        echo "-- $f (missing)" >&2
      fi
    done
    echo "== libass lines in config headers ==" >&2
    for f in "${CONFIG_HEADERS[@]}"; do
      [ -f "$f" ] && grep -in 'libass' "$f" >&2 || true
    done
    echo "== libass section of ffbuild/config.log ==" >&2
    grep -n -i -A 30 -B 5 'libass' "$SRC/ffmpeg/ffbuild/config.log" >&2 \
      || tail -100 "$SRC/ffmpeg/ffbuild/config.log" >&2 || true
    die "FFmpeg config: expected '#define $name $want'"
  fi
}
config_grep CONFIG_LIBASS 1
config_grep CONFIG_SUBTITLES_FILTER 1
config_grep CONFIG_ASS_FILTER 1
config_grep CONFIG_SCALE_FILTER 1
config_grep CONFIG_MPEG4_ENCODER 1
config_grep CONFIG_AAC_ENCODER 1
config_grep CONFIG_PCM_S16LE_ENCODER 1
config_grep CONFIG_GPL 0
config_grep CONFIG_NONFREE 0
config_grep CONFIG_NETWORK 0

# ------------------------------------------------------------ package out
mkdir -p "$OUTPUT_DIR"
cp "$SRC/ffmpeg/ffmpeg" "$OUTPUT_DIR/libffmpeg.so"
"$TC/bin/llvm-strip" "$OUTPUT_DIR/libffmpeg.so"
chmod +x "$OUTPUT_DIR/libffmpeg.so"

# Licence bundle: source-offer header with every pin, then the
# licence texts from the exact tarballs that were built.
{
  cat <<EOF
FFmpeg for Mm Speech (Android arm64-v8a) -- licences and sources
================================================================

This binary (libffmpeg.so) is FFmpeg $FFMPEG_VERSION built LGPL-only
(no GPL, no nonfree components; no libx264) with the libass
subtitles filter, statically linked with libass, FriBidi, FreeType
and HarfBuzz. Build script: tool/build-android-ffmpeg.sh in the
Mm Speech repository. Corresponding sources are the unmodified
upstream release tarballs below; the build script downloads and
SHA-256-verifies exactly these files, so anyone can rebuild and
replace this binary.

  FFmpeg   $FFMPEG_VERSION
    $FFMPEG_URL
    SHA-256 $FFMPEG_SHA256
  libass   $LIBASS_VERSION (ISC)
    $LIBASS_URL
    SHA-256 $LIBASS_SHA256
  FriBidi  $FRIBIDI_VERSION (LGPL-2.1-or-later)
    $FRIBIDI_URL
    SHA-256 $FRIBIDI_SHA256
  FreeType $FREETYPE_VERSION (FreeType Licence, FTL)
    $FREETYPE_URL
    SHA-256 $FREETYPE_SHA256
  HarfBuzz $HARFBUZZ_VERSION (MIT-like, "Old MIT")
    $HARFBUZZ_URL
    SHA-256 $HARFBUZZ_SHA256

EOF
  echo "================ FFmpeg: GNU LGPL version 2.1 ================"
  cat "$SRC/ffmpeg/COPYING.LGPLv2.1"
  echo
  echo "================ libass: ISC ================"
  cat "$SRC/libass/COPYING"
  echo
  echo "================ FriBidi: GNU LGPL version 2.1 ================"
  cat "$SRC/fribidi/COPYING"
  echo
  echo "================ FreeType: FTL ================"
  # FTL text lives in docs/FTL.TXT in the tarball (LICENSE.TXT is
  # the dual-licence notice pointing at it / GPLv2; we use FTL).
  cat "$SRC/freetype/docs/FTL.TXT"
  echo
  echo "================ HarfBuzz: MIT-like ================"
  cat "$SRC/harfbuzz/COPYING"
} > "$OUTPUT_DIR/ffmpeg-LICENSE.txt"

# ------------------------------------------------------------- verify ELF
READELF="$TC/bin/llvm-readelf"
log "verifying $OUTPUT_DIR/libffmpeg.so"
"$READELF" -h "$OUTPUT_DIR/libffmpeg.so" | grep -E 'Class:|Machine:|Type:'
"$READELF" -h "$OUTPUT_DIR/libffmpeg.so" | grep -q 'Machine:.*AArch64' \
  || die "libffmpeg.so is not AArch64"

echo "DT_NEEDED:"
"$READELF" -d "$OUTPUT_DIR/libffmpeg.so" | grep NEEDED || true
# System libraries only. In particular no libc++_shared.so: libc++
# is static-linked above, and a staged shared STL from the wrong
# NDK is exactly what broke Mm Cut v0.1.33 on phone.
BAD_NEEDED="$("$READELF" -d "$OUTPUT_DIR/libffmpeg.so" \
  | grep -o '\[.*\]' | tr -d '[]' \
  | grep -vE '^(libc|libm|libdl|liblog|libstdc\+\+|libandroid|libz)\.so$' \
  || true)"
if [ -n "$BAD_NEEDED" ]; then
  die "non-system DT_NEEDED in libffmpeg.so: $BAD_NEEDED"
fi
echo "DT_NEEDED check: system-only OK"

# Undefined libc++ (__ndk1) symbols would mean the static STL link
# missed something and the binary would die with CANNOT LINK on
# phone -- fail here instead (same check as Mm Cut's sidecars).
UNDEF_CXX="$("$TC/bin/llvm-nm" -D -u "$OUTPUT_DIR/libffmpeg.so" \
  | grep '__ndk1' || true)"
if [ -n "$UNDEF_CXX" ]; then
  echo "$UNDEF_CXX" >&2
  die "undefined libc++ symbols in libffmpeg.so"
fi
echo "undefined libc++ check: OK"

SIZE_BYTES="$(wc -c < "$OUTPUT_DIR/libffmpeg.so" | tr -d ' ')"
log "done"
ls -la "$OUTPUT_DIR"
echo "libffmpeg.so size: $SIZE_BYTES bytes"
echo "stage as: android/app/src/main/jniLibs/arm64-v8a/libffmpeg.so"
