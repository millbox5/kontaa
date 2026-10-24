#!/usr/bin/env python3
"""Rebuild the bundled Gilroy OTFs as TrueType fonts for PDF embedding.

Gilroy ships with CFF outlines (`OTTO` sfnt version). The Dart `pdf` package
reads glyph data from the `glyf`/`loca` tables only — see
`pdf/lib/src/pdf/font/ttf_parser.dart` in davbfr/dart_pdf — so a CFF font
embedded into a document produces text with no metrics. This script converts
the cubic (CFF) outlines to the quadratic ones TrueType requires and writes a
sibling font under `fonts/truetype/`, which the app uses for PDFs only. The
Flutter UI keeps rendering the OTFs through Skia, which handles CFF fine.

Dev-only: run it when the vendor updates the font files.

    python3 tool/convert_fonts_to_truetype.py

fontTools only — no new app dependencies.
"""

from __future__ import annotations

import sys
from pathlib import Path

from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont, newTable

# Maximum squared distance (in units per em) between the cubic and the fitted
# quadratic curve. 1.0 is the value Adobe's own converter uses: far below what
# a printer can resolve at text sizes, and it keeps the point count low.
MAX_ERROR = 1.0

# CFF contours run counter-clockwise for outer paths; TrueType runs clockwise.
REVERSE_DIRECTION = True

ROOT = Path(__file__).resolve().parent.parent
SOURCE_DIR = ROOT / "fonts"
TARGET_DIR = SOURCE_DIR / "truetype"

SOURCES = (
    "Gilroy-Light.otf",
    "Gilroy-ExtraBold.otf",
)


def convert(source: Path, target: Path) -> str:
    font = TTFont(source)
    if font.sfntVersion != "OTTO" or "CFF " not in font:
        raise ValueError(f"{source.name} is not a CFF-flavoured OpenType font")

    glyph_order = font.getGlyphOrder()
    glyph_set = font.getGlyphSet()

    glyf = newTable("glyf")
    glyf.glyphOrder = glyph_order
    glyf.glyphs = {}
    for name in glyph_order:
        pen = TTGlyphPen(glyph_set)
        glyph_set[name].draw(Cu2QuPen(pen, MAX_ERROR, reverse_direction=REVERSE_DIRECTION))
        glyf[name] = pen.glyph()

    font["glyf"] = glyf
    font["loca"] = newTable("loca")
    del font["CFF "]
    if "VORG" in font:
        del font["VORG"]

    font.sfntVersion = "\000\001\000\000"
    font["head"].glyphDataFormat = 0

    # maxp was version 0.5 (CFF). TrueType needs 1.0 with the outline limits;
    # the values fontTools recomputes itself are left unset on purpose.
    maxp = font["maxp"]
    maxp.tableVersion = 0x00010000
    for attr, value in (
        ("maxZones", 1),
        ("maxTwilightPoints", 0),
        ("maxStorage", 0),
        ("maxFunctionDefs", 0),
        ("maxInstructionDefs", 0),
        ("maxStackElements", 0),
        ("maxSizeOfInstructions", 0),
        ("maxComponentElements", 0),
        ("maxComponentDepth", 0),
    ):
        setattr(maxp, attr, value)

    # A CFF font's `post` is normally already format 3.0 (no glyph names),
    # which is valid for TrueType as well. Only rewrite it when it is not.
    post = font["post"]
    if getattr(post, "formatType", None) != 3.0:
        fresh = newTable("post")
        fresh.formatType = 3.0
        fresh.italicAngle = getattr(post, "italicAngle", 0)
        fresh.underlinePosition = getattr(post, "underlinePosition", -75)
        fresh.underlineThickness = getattr(post, "underlineThickness", 50)
        fresh.isFixedPitch = getattr(post, "isFixedPitch", 0)
        fresh.minMemType42 = fresh.maxMemType42 = 0
        fresh.minMemType1 = fresh.maxMemType1 = 0
        font["post"] = fresh

    target.parent.mkdir(parents=True, exist_ok=True)
    # Bounds and the maxp/head values that depend on them are recalculated on
    # save; recompiling the bbox keeps `head` honest either way.
    font.recalcBBoxes = True
    font.save(target)
    font.close()

    check = TTFont(target, lazy=False)
    if check.sfntVersion != "\000\001\000\000" or "glyf" not in check:
        raise AssertionError(f"{target.name} did not come out as TrueType")
    outline_count = sum(
        1 for g in check["glyf"].glyphs.values() if g.numberOfContours
    )
    advance = check["hmtx"]["A"][0] if "A" in check["hmtx"].metrics else 0
    check.close()
    return (
        f"{target.name}: {len(glyph_order)} glyphs, {outline_count} with "
        f"outlines, unitsPerEm 1000, 'A' advance {advance}"
    )


def main() -> int:
    TARGET_DIR.mkdir(parents=True, exist_ok=True)
    failures = 0
    for name in SOURCES:
        source = SOURCE_DIR / name
        target = TARGET_DIR / (source.stem + ".ttf")
        if not source.is_file():
            print(f"missing source {source}", file=sys.stderr)
            failures += 1
            continue
        try:
            print(convert(source, target))
        except Exception as error:  # noqa: BLE001 - report every font, then fail
            print(f"{source.name}: {type(error).__name__}: {error}", file=sys.stderr)
            failures += 1
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
