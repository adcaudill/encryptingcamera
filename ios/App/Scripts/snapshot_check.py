#!/usr/bin/env python3
"""Checks that app-switcher snapshots show only the privacy cover.

A snapshot passes if it is either
  - blank: one solid color (the launch screen), or
  - the privacy cover: a solid white or black background whose only other
    pixels sit in a small box at the center (the lock glyph).
Anything else, such as controls at the edges, a sheet, or camera content,
fails.

Images are read with `sips` (macOS), so this handles anything sips can open,
including the simulator's .ktx snapshots. Standard library only.

Usage: snapshot_check.py IMAGE...        exit 1 if any image fails
       snapshot_check.py --expect-fail IMAGE...
                                         exit 1 if any image passes (self-test)
"""

import os
import struct
import subprocess
import sys
import tempfile
from collections import Counter

# Downscale before analysis; the cover's structure survives easily.
MAX_DIMENSION = 660
# A pixel differs from the background if any channel differs by more.
TOLERANCE = 24
# The lock glyph must lie entirely inside this central box (fractions of the
# image size). The glyph is about 48pt on a screen of roughly 400 x 870pt.
CENTER_BOX = (0.30, 0.70, 0.38, 0.62)  # x0, x1, y0, y1
# Background must be near white or near black (systemBackground).
EXTREME = 40


def read_pixels(path):
    """Returns (width, height, rows) where rows[y] is a bytes row of BGR."""
    with tempfile.TemporaryDirectory() as tmp:
        bmp = os.path.join(tmp, "image.bmp")
        subprocess.run(
            ["sips", "-Z", str(MAX_DIMENSION), "-s", "format", "bmp", path, "--out", bmp],
            check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        with open(bmp, "rb") as f:
            data = f.read()
    if data[:2] != b"BM":
        raise ValueError("sips did not produce a BMP")
    offset = struct.unpack_from("<I", data, 10)[0]
    width, height = struct.unpack_from("<ii", data, 18)
    bpp = struct.unpack_from("<H", data, 28)[0]
    if bpp not in (24, 32):
        raise ValueError(f"unsupported BMP depth {bpp}")
    step = bpp // 8
    stride = (width * step + 3) & ~3
    top_down = height < 0
    height = abs(height)
    rows = []
    for y in range(height):
        src = y if top_down else height - 1 - y
        row = data[offset + src * stride: offset + src * stride + width * step]
        if step == 4:
            row = b"".join(row[i:i + 3] for i in range(0, len(row), 4))
        rows.append(row)
    return width, height, rows


def classify(path):
    """Returns (ok, description)."""
    width, height, rows = read_pixels(path)
    counts = Counter()
    for row in rows[::2]:
        for i in range(0, len(row), 6):
            counts[row[i:i + 3]] += 1
    bg = counts.most_common(1)[0][0]

    x0 = y0 = None
    x1 = y1 = -1
    for y, row in enumerate(rows):
        for x in range(width):
            p = row[3 * x: 3 * x + 3]
            if (abs(p[0] - bg[0]) > TOLERANCE or abs(p[1] - bg[1]) > TOLERANCE
                    or abs(p[2] - bg[2]) > TOLERANCE):
                x0 = x if x0 is None else min(x0, x)
                y0 = y if y0 is None else min(y0, y)
                x1 = max(x1, x)
                y1 = max(y1, y)

    if x0 is None:
        return True, "blank (solid color)"
    box = (x0 / width, (x1 + 1) / width, y0 / height, (y1 + 1) / height)
    where = "x %.2f-%.2f, y %.2f-%.2f" % box
    extreme = all(c <= EXTREME for c in bg) or all(c >= 255 - EXTREME for c in bg)
    bx0, bx1, by0, by1 = CENTER_BOX
    centered = box[0] >= bx0 and box[1] <= bx1 and box[2] >= by0 and box[3] <= by1
    if extreme and centered:
        return True, f"privacy cover (glyph at {where})"
    reason = "background is not white or black" if not extreme else "content outside the center"
    return False, f"not the privacy cover: {reason} (content at {where})"


def main(argv):
    expect_fail = argv[:1] == ["--expect-fail"]
    paths = argv[1:] if expect_fail else argv
    if not paths:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    bad = 0
    for path in paths:
        ok, desc = classify(path)
        name = os.path.basename(path)
        if expect_fail:
            if ok:
                bad += 1
                print(f"FAIL self-test: {name} was accepted as a cover ({desc})")
            else:
                print(f"ok   self-test: {name} rejected ({desc})")
        else:
            if ok:
                print(f"ok   snapshot {name}: {desc}")
            else:
                bad += 1
                print(f"FAIL snapshot {name}: {desc}")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
