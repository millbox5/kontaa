#!/usr/bin/env python3
"""Rebuild every launcher icon from the Kontaa mark.

One master, `branding/kontaa-logo.png` (512px, square, full-bleed blue), is the
source for all three desktop/mobile icon sets:

    android/app/src/main/res/mipmap-*/ic_launcher.png          legacy launcher
    android/app/src/main/res/mipmap-*/ic_launcher_foreground.png  adaptive layer
    windows/runner/resources/app_icon.ico                       taskbar + explorer
    assets/images/app_icon.png / app_icon_256.png               Linux window icon

The last pair is not a spare: `linux/runner/my_application.cc` loads
`flutter_assets/assets/images/app_icon.png` at start-up and hands it to GTK, so
that asset *is* the Linux icon.

Android 8+ masks whatever `@mipmap/ic_launcher` points at, and the two XML files
that opt into an adaptive icon are hand-written — this script only produces the
pixel layers they reference. The foreground keeps the blue field and shrinks it
into the 66% safe zone, so the mark survives a circular mask without the seam a
cropped square would show.

Dev-only: run it when the artwork changes.

    python3 tool/generate_app_icons.py

Pillow only — no new app dependencies.
"""

from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
MASTER = ROOT / "branding" / "kontaa-logo.png"

# Launcher icon edge, in pixels, per density bucket.
ANDROID_LEGACY = {
    "mdpi": 48,
    "hdpi": 72,
    "xhdpi": 96,
    "xxhdpi": 144,
    "xxxhdpi": 192,
}

# Adaptive icon canvas: 108dp, of which only the middle 72dp is guaranteed
# visible once the launcher applies its mask.
ANDROID_ADAPTIVE = {
    "mdpi": 108,
    "hdpi": 162,
    "xhdpi": 216,
    "xxhdpi": 324,
    "xxxhdpi": 432,
}

# The Windows shell asks for a different size at every zoom level and in every
# corner of the UI, so one 256px entry makes the taskbar thumbnail soft.
WINDOWS_SIZES = [16, 20, 24, 32, 40, 48, 64, 80, 96, 128, 256]

# Fraction of the adaptive canvas the mark may occupy. 0.70 leaves the K inside
# the safe zone with room to spare; higher values get their corners clipped.
FOREGROUND_SCALE = 0.70


def resized(image: Image.Image, edge: int) -> Image.Image:
    return image.resize((edge, edge), Image.Resampling.LANCZOS)


def foreground(image: Image.Image, edge: int) -> Image.Image:
    """The mark shrunk onto a transparent 108dp-equivalent square."""
    canvas = Image.new("RGBA", (edge, edge), (0, 0, 0, 0))
    art = resized(image, round(edge * FOREGROUND_SCALE))
    canvas.paste(art, ((edge - art.width) // 2, (edge - art.height) // 2), art)
    return canvas


def write(path: Path, image: Image.Image) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path)
    print(f"  {path.relative_to(ROOT)}  {image.width}x{image.height}")


def main() -> int:
    if not MASTER.is_file():
        print(f"missing master artwork: {MASTER}", file=sys.stderr)
        return 1

    master = Image.open(MASTER).convert("RGBA")
    if master.width != master.height:
        print(f"master must be square, got {master.size}", file=sys.stderr)
        return 1

    res = ROOT / "android" / "app" / "src" / "main" / "res"

    print("android")
    for bucket, edge in ANDROID_LEGACY.items():
        write(res / f"mipmap-{bucket}" / "ic_launcher.png", resized(master, edge))
    for bucket, edge in ANDROID_ADAPTIVE.items():
        write(
            res / f"mipmap-{bucket}" / "ic_launcher_foreground.png",
            foreground(master, edge),
        )

    print("windows")
    icon = resized(master, max(WINDOWS_SIZES))
    icon_path = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
    icon_path.parent.mkdir(parents=True, exist_ok=True)
    icon.save(icon_path, format="ICO", sizes=[(edge, edge) for edge in WINDOWS_SIZES])
    print(f"  {icon_path.relative_to(ROOT)}  {' '.join(map(str, WINDOWS_SIZES))}")

    print("linux (bundled asset, see my_application.cc)")
    write(ROOT / "assets" / "images" / "app_icon.png", master)
    write(ROOT / "assets" / "images" / "app_icon_256.png", resized(master, 256))

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
