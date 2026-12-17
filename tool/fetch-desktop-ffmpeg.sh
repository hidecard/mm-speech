#!/usr/bin/env bash
# Fetch + stage a pinned LGPL FFmpeg for the Mm Speech desktop bundle
# (Linux x86_64; macOS see below). Stages into <dest-dir>:
#   ffmpeg              (executable; ffprobe is NOT staged — the app
#                        never calls it, and it would roughly double
#                        the added bundle size)
#   ffmpeg-LICENSE.txt  (licence file from inside the archive)
#
# Source: FFmpeg-Builds (BtbN) static LGPL builds. The pin is a
# month-end autobuild tag on purpose: upstream keeps only the last
# ~14 daily builds, but the last build of each month for two years,
# so a mid-month daily pin would rot within weeks. The sha256 below
# is from that release's checksums.sha256; a mismatch is a hard
# failure, never a silent swap.
#
# Re-pin deliberately: pick a newer month-end tag from
# https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases , update
# TAG/ASSET/SHA256 here and in fetch-desktop-ffmpeg.ps1 together
# (asset names embed FFmpeg's git-describe, so they change every
# build), and re-run this script to prove the new pin end to end.
#
# macOS: there is no clean LGPL static arm64 build to pin today
# (FFmpeg-Builds ships win/linux only; evermeet.cx is Intel + GPL;
# osxexperts/Martin Riedl arm64 builds are GPL or licence-unclear —
# see docs/FFMPEG-DESKTOP.md). So on Darwin this script refuses to
# silently bundle a GPL binary. Two honest routes:
#   1. Ship without bundled FFmpeg; the app locates a system one
#      (PATH / $MM_SPEECH_FFMPEG), e.g. `brew install ffmpeg`.
#   2. Point MM_SPEECH_FFMPEG_URL + MM_SPEECH_FFMPEG_SHA256 at a
#      build you produced/vetted yourself (zip or tar.xz/tar.gz
#      containing ffmpeg and a LICENSE file); it is then verified
#      and staged exactly like the Linux pin.
#
# Usage: tool/fetch-desktop-ffmpeg.sh <dest-dir>
set -euo pipefail

DEST="${1:-}"
if [ -z "$DEST" ]; then
  echo "usage: $0 <dest-dir>" >&2
  exit 64
fi

TAG="autobuild-2026-11-30-12-45"
BASE="https://github.com/FFmpeg-Builds/FFmpeg-Builds/releases/download/${TAG}"

OS="$(uname -s)"
ARCH="$(uname -m)"

ASSET=""
SHA256=""
case "${OS}/${ARCH}" in
  Linux/x86_64)
    # FFmpeg n8.1.3-1018-g945159fc5b, LGPL static, 53.9 MiB archive.
    ASSET="ffmpeg-n8.1.3-1018-g945159fc5b-linux64-lgpl-8.1.tar.xz"
    SHA256="254dbd9798cfd2248168239121a3385f06c6d41919051ebe11a5317c2ac2af5e"
    ;;
  Darwin/*)
    if [ -z "${MM_SPEECH_FFMPEG_URL:-}" ] || [ -z "${MM_SPEECH_FFMPEG_SHA256:-}" ]; then
      cat >&2 <<'EOF'
ERROR: no pinned LGPL FFmpeg exists for macOS (see docs/FFMPEG-DESKTOP.md).
Refusing to bundle a GPL/licence-unclear binary silently.
Either ship macOS without bundled FFmpeg (app locates a system one,
e.g. `brew install ffmpeg`, via PATH or $MM_SPEECH_FFMPEG), or set
MM_SPEECH_FFMPEG_URL and MM_SPEECH_FFMPEG_SHA256 to a vetted build.
EOF
      exit 3
    fi
    ;;
  *)
    echo "ERROR: unsupported platform ${OS}/${ARCH}; only Linux x86_64 is pinned (macOS via env override)." >&2
    exit 3
    ;;
esac

URL="${MM_SPEECH_FFMPEG_URL:-${BASE}/${ASSET}}"
EXPECTED_SHA="${MM_SPEECH_FFMPEG_SHA256:-${SHA256}}"
ARCHIVE_NAME="$(basename "${URL%%\?*}")"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "Downloading ${URL}"
curl -fsSL --retry 6 --retry-delay 15 --retry-all-errors \
  -o "${WORK}/${ARCHIVE_NAME}" "${URL}"

# Verify sha256 (sha256sum on Linux, shasum on macOS).
if command -v sha256sum >/dev/null 2>&1; then
  ACTUAL_SHA="$(sha256sum "${WORK}/${ARCHIVE_NAME}" | awk '{print $1}')"
else
  ACTUAL_SHA="$(shasum -a 256 "${WORK}/${ARCHIVE_NAME}" | awk '{print $1}')"
fi
if [ "${ACTUAL_SHA}" != "${EXPECTED_SHA}" ]; then
  echo "ERROR: sha256 mismatch for ${ARCHIVE_NAME}" >&2
  echo "  expected: ${EXPECTED_SHA}" >&2
  echo "  actual:   ${ACTUAL_SHA}" >&2
  exit 1
fi
echo "sha256 OK: ${ACTUAL_SHA}"

mkdir -p "${WORK}/extract" "${DEST}"
# Extract only what we stage (ffmpeg + licence). The full archive
# also carries ffplay/ffprobe and HTML docs we never ship, and
# unpacking all of it wastes several hundred MB of CI disk.
case "${ARCHIVE_NAME}" in
  *.tar.xz|*.tar.gz|*.tgz)
    if [ "${ARCHIVE_NAME##*.}" = "xz" ]; then TAR_FLAG="J"; else TAR_FLAG="z"; fi
    MEMBERS="$(tar "-t${TAR_FLAG}f" "${WORK}/${ARCHIVE_NAME}")"
    FFMPEG_MEMBER="$(printf '%s\n' "${MEMBERS}" | grep -E '(^|/)bin/ffmpeg$' | head -n 1 || true)"
    if [ -z "${FFMPEG_MEMBER}" ]; then
      FFMPEG_MEMBER="$(printf '%s\n' "${MEMBERS}" | grep -E '(^|/)ffmpeg$' | head -n 1 || true)"
    fi
    LICENSE_MEMBER="$(printf '%s\n' "${MEMBERS}" | grep -iE '(^|/)LICENSE[^/]*$' | head -n 1 || true)"
    if [ -z "${FFMPEG_MEMBER}" ] || [ -z "${LICENSE_MEMBER}" ]; then
      echo "ERROR: archive lacks ffmpeg and/or LICENSE member:" >&2
      printf '%s\n' "${MEMBERS}" | head -n 20 >&2
      exit 1
    fi
    tar "-x${TAR_FLAG}f" "${WORK}/${ARCHIVE_NAME}" -C "${WORK}/extract" \
      "${FFMPEG_MEMBER}" "${LICENSE_MEMBER}"
    ;;
  *.zip)
    unzip -q -o "${WORK}/${ARCHIVE_NAME}" \
      '*/bin/ffmpeg' '*/LICENSE*' 'ffmpeg' 'LICENSE*' \
      -d "${WORK}/extract" || unzip -q -o "${WORK}/${ARCHIVE_NAME}" -d "${WORK}/extract"
    ;;
  *)
    echo "ERROR: unknown archive type: ${ARCHIVE_NAME}" >&2
    exit 1
    ;;
esac

# BtbN layout: <name>/bin/ffmpeg plus <name>/LICENSE.txt. Accept a
# bare ffmpeg at the archive root too (self-built macOS archives).
FFMPEG_SRC="$(find "${WORK}/extract" -type f -path '*/bin/ffmpeg' | head -n 1)"
if [ -z "${FFMPEG_SRC}" ]; then
  FFMPEG_SRC="$(find "${WORK}/extract" -type f -name 'ffmpeg' | head -n 1)"
fi
if [ -z "${FFMPEG_SRC}" ]; then
  echo "ERROR: no ffmpeg binary inside ${ARCHIVE_NAME}" >&2
  find "${WORK}/extract" -maxdepth 3 >&2
  exit 1
fi

LICENSE_SRC="$(find "${WORK}/extract" -type f -iname 'LICENSE*' | head -n 1)"
if [ -z "${LICENSE_SRC}" ]; then
  echo "ERROR: no LICENSE file inside ${ARCHIVE_NAME}; refusing to stage FFmpeg without its licence." >&2
  exit 1
fi

cp "${FFMPEG_SRC}" "${DEST}/ffmpeg"
chmod +x "${DEST}/ffmpeg"
# BtbN static builds are ~136 MiB unstripped; strip symbols when a
# strip tool exists (capability checks below re-prove the binary).
if command -v strip >/dev/null 2>&1; then
  strip "${DEST}/ffmpeg" || echo "WARNING: strip failed; staging unstripped" >&2
fi
cp "${LICENSE_SRC}" "${DEST}/ffmpeg-LICENSE.txt"

# Prove the staged binary is the one burn-in needs: libass
# `subtitles` filter present, and an LGPL-safe video encoder
# (libopenh264 or built-in mpeg4; libx264 must NOT be required).
VERSION_LINE="$("${DEST}/ffmpeg" -hide_banner -version | head -n 1)"
echo "Staged: ${VERSION_LINE}"
if ! "${DEST}/ffmpeg" -hide_banner -filters 2>/dev/null | grep -qw 'subtitles'; then
  echo "ERROR: staged ffmpeg lacks the libass 'subtitles' filter; burn-in would fail." >&2
  exit 1
fi
ENCODERS="$("${DEST}/ffmpeg" -hide_banner -encoders 2>/dev/null)"
if ! printf '%s\n' "${ENCODERS}" | grep -qw 'libopenh264' \
   && ! printf '%s\n' "${ENCODERS}" | grep -qw 'mpeg4'; then
  echo "ERROR: staged ffmpeg has neither libopenh264 nor mpeg4 encoder." >&2
  exit 1
fi
echo "Filters/encoders OK: subtitles filter present; encoders:" \
  "$(printf '%s\n' "${ENCODERS}" | grep -owE 'libopenh264|mpeg4|libx264' | sort -u | tr '\n' ' ')"

ls -lh "${DEST}/ffmpeg" "${DEST}/ffmpeg-LICENSE.txt"
echo "Done: ${DEST}/ffmpeg (+ ffmpeg-LICENSE.txt) from ${TAG:-env override}"
