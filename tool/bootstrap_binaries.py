#!/usr/bin/env python3
"""Generate binary assets that cannot travel through the UTF-8 snapshot
push route: app icons (PNG/ICO) and the Gradle wrapper jar.

Run once after cloning, and in CI before building:
    python3 tool/bootstrap_binaries.py

Icons are a simple generated mark (teal rounded square, white "M"
bars) drawn with a tiny pure-Python PNG encoder — no dependencies.
Replace with designed artwork later; file names/sizes match the
Flutter scaffold exactly. The wrapper jar is fetched from the pinned
Gradle release on GitHub and verified by size sanity only (the wrapper
itself verifies the distribution it downloads).
"""

import struct
import sys
import urllib.request
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

TEAL = (14, 124, 102, 255)
WHITE = (255, 255, 255, 255)
TRANSPARENT = (0, 0, 0, 0)


def png_bytes(size: int) -> bytes:
    """RGBA PNG: teal rounded square with three white vertical bars."""
    rows = []
    radius = size * 0.22
    for y in range(size):
        row = bytearray()
        for x in range(size):
            # Rounded-corner mask.
            cx = min(x, size - 1 - x)
            cy = min(y, size - 1 - y)
            if cx < radius and cy < radius:
                dx, dy = radius - cx, radius - cy
                if dx * dx + dy * dy > radius * radius:
                    row += bytes(TRANSPARENT)
                    continue
            # Three bars (sound-wave / M columns) in the middle band.
            fx, fy = x / size, y / size
            bar = any(abs(fx - c) < 0.055 for c in (0.32, 0.5, 0.68))
            heights = {0.32: 0.30, 0.5: 0.44, 0.68: 0.30}
            in_bar = bar and any(
                abs(fx - c) < 0.055 and abs(fy - 0.5) < h / 2
                for c, h in heights.items()
            )
            row += bytes(WHITE if in_bar else TEAL)
        rows.append(b"\x00" + bytes(row))
    raw = b"".join(rows)

    def chunk(tag: bytes, data: bytes) -> bytes:
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )


def ico_bytes() -> bytes:
    """ICO wrapping a 256px PNG (valid for Windows Vista+)."""
    png = png_bytes(256)
    header = struct.pack("<HHH", 0, 1, 1)
    entry = struct.pack(
        "<BBBBHHII", 0, 0, 0, 0, 1, 32, len(png), len(header) + 16
    )
    return header + entry + png


ICONS = {
    "android/app/src/main/res/mipmap-mdpi/ic_launcher.png": 48,
    "android/app/src/main/res/mipmap-hdpi/ic_launcher.png": 72,
    "android/app/src/main/res/mipmap-xhdpi/ic_launcher.png": 96,
    "android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png": 144,
    "android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png": 192,
    "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_16.png": 16,
    "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_32.png": 32,
    "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_64.png": 64,
    "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_128.png": 128,
    "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_256.png": 256,
    "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_512.png": 512,
    "macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_1024.png": 1024,
}

WRAPPER_JAR = ROOT / "android/gradle/wrapper/gradle-wrapper.jar"
WRAPPER_URL = (
    "https://raw.githubusercontent.com/gradle/gradle/v8.12.0/"
    "gradle/wrapper/gradle-wrapper.jar"
)


def main() -> int:
    for rel, size in ICONS.items():
        path = ROOT / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(png_bytes(size))
        print(f"icon {rel} ({size}px)")
    ico = ROOT / "windows/runner/resources/app_icon.ico"
    ico.parent.mkdir(parents=True, exist_ok=True)
    ico.write_bytes(ico_bytes())
    print("icon windows/runner/resources/app_icon.ico")

    if WRAPPER_JAR.exists() and WRAPPER_JAR.stat().st_size > 10_000:
        print("gradle-wrapper.jar already present")
    else:
        print(f"downloading {WRAPPER_URL}")
        with urllib.request.urlopen(WRAPPER_URL, timeout=60) as resp:
            data = resp.read()
        if len(data) < 10_000 or not data.startswith(b"PK"):
            print("ERROR: wrapper jar download looks wrong", file=sys.stderr)
            return 1
        WRAPPER_JAR.parent.mkdir(parents=True, exist_ok=True)
        WRAPPER_JAR.write_bytes(data)
        print(f"gradle-wrapper.jar ({len(data)} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
