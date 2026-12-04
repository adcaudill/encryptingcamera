#!/usr/bin/env python3
"""Scans an app container for image data that isn't encrypted.

Two kinds of check, on every file under ROOT:

1. Image signatures, anywhere in the file (not just at the start, so an image
   stored inside a database or plist is found too): JPEG, PNG, HEIF/HEIC/AVIF,
   TIFF, GIF, WebP, JPEG 2000, KTX, and ASTC. KTX and ASTC are the formats of
   app-switcher snapshots, which are expected under Library/SplashBoard and
   checked separately (snapshot_check.py); anywhere else they're a leak.
2. Raw pixels of the canary color. Simulated captures fill most of the frame
   with one known color (--canary RRGGBB), so an uncompressed pixel buffer
   holding a capture shows up as a long run of that color, in any channel
   order (RGB, BGR, RGBA, BGRA, ARGB, ABGR). Matching allows a small
   difference per channel, so pixels decoded from the JPEG are caught too.

.age files are skipped only if they begin with the age header. They are
also decrypted by e2e-simulator.sh, so their content is checked there.

Usage: leak_scan.py --canary RRGGBB ROOT
       leak_scan.py --canary RRGGBB --self-test SAMPLE.jpg
           plants leaked copies of SAMPLE.jpg (PNG, HEIC, TIFF, GIF, JPEG 2000,
           raw pixels, and more) and checks each one is found, and that clean
           files aren't flagged.
Exit status 1 if a leak is found (or the self-test fails). Standard library
only; the self-test needs `sips` (macOS).
"""

import os
import re
import subprocess
import sys
import tempfile

AGE_HEADER = b"age-encryption.org/v1\n"

HEIF_BRANDS = [b"heic", b"heix", b"hevc", b"hevx", b"heim", b"heis", b"hevm",
               b"hevs", b"mif1", b"msf1", b"avif", b"avis"]

SIGNATURES = [
    ("JPEG", re.compile(re.escape(b"\xff\xd8\xff"))),
    ("PNG", re.compile(re.escape(b"\x89PNG\r\n\x1a\n"))),
    ("HEIF/HEIC/AVIF", re.compile(b"ftyp(?:" + b"|".join(HEIF_BRANDS) + b")")),
    ("TIFF", re.compile(re.escape(b"II*\x00") + b"|" + re.escape(b"MM\x00*"))),
    ("GIF", re.compile(b"GIF8[79]a")),
    ("WebP", re.compile(b"RIFF....WEBP", re.DOTALL)),
    ("JPEG 2000", re.compile(re.escape(b"\x00\x00\x00\x0cjP  \r\n\x87\n"))),
    ("KTX", re.compile(re.escape(b"\xabKTX 11\xbb") + b"|" + re.escape(b"\xabKTX 20\xbb"))),
    ("ASTC", re.compile(re.escape(b"\x13\xab\xa1\x5c"))),
]
# Allowed only in the snapshot directory, which snapshot_check.py covers.
SNAPSHOT_FORMATS = {"KTX", "ASTC"}
SNAPSHOT_DIR = os.path.join("Library", "SplashBoard")

# Raw canary pixels: per-channel tolerance and the minimum run length. A run
# of 64 pixels is a sliver of one row of the canary fill, far longer than
# anything likely to occur by chance.
CHANNEL_TOLERANCE = 12
MIN_RUN = 64


def byte_class(value):
    lo, hi = max(0, value - CHANNEL_TOLERANCE), min(255, value + CHANNEL_TOLERANCE)
    return b"[\\x%02x-\\x%02x]" % (lo, hi)


def canary_patterns(rgb):
    r, g, b = (byte_class(c) for c in rgb)
    a = b"\\xff"
    orders = {
        "RGB": r + g + b, "BGR": b + g + r,
        "RGBA": r + g + b + a, "BGRA": b + g + r + a,
        "ARGB": a + r + g + b, "ABGR": a + b + g + r,
    }
    return [(f"raw canary pixels ({name})", re.compile(b"(?:" + px + b"){%d,}" % MIN_RUN))
            for name, px in orders.items()]


def scan_file(path, rel, canary):
    """Returns a list of finding descriptions for one file."""
    with open(path, "rb") as f:
        data = f.read()
    if path.endswith(".age") and data.startswith(AGE_HEADER):
        return []
    in_snapshots = rel.startswith(SNAPSHOT_DIR + os.sep)
    findings = []
    for name, pattern in SIGNATURES:
        if name in SNAPSHOT_FORMATS and in_snapshots:
            continue
        m = pattern.search(data)
        if m:
            findings.append(f"{name} signature at offset {m.start()}")
    for name, pattern in canary:
        m = pattern.search(data)
        if m:
            findings.append(f"{name} at offset {m.start()}, {len(m.group())} bytes")
    return findings


def scan(root, canary):
    """Returns {relative path: [findings]} for files with findings."""
    leaks = {}
    for dirpath, _, files in os.walk(root):
        for name in files:
            path = os.path.join(dirpath, name)
            if os.path.islink(path) or not os.path.isfile(path):
                continue
            rel = os.path.relpath(path, root)
            findings = scan_file(path, rel, canary)
            if findings:
                leaks[rel] = findings
    return leaks


def parse_canary(text):
    if not re.fullmatch(r"[0-9a-fA-F]{6}", text):
        raise SystemExit(f"--canary must be RRGGBB hex, got {text!r}")
    return tuple(int(text[i:i + 2], 16) for i in (0, 2, 4))


def self_test(sample, rgb, canary):
    """Plants leaked copies of sample in a temp dir; each must be found."""
    with open(sample, "rb") as f:
        jpeg = f.read()
    failures = 0
    with tempfile.TemporaryDirectory() as root:
        planted = {}

        def plant(rel, data):
            path = os.path.join(root, rel)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as f:
                f.write(data)
            planted[rel] = data

        def sips_convert(src, fmt, out):
            return subprocess.run(["sips", "-s", "format", fmt, src, "--out", out],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0

        def converted(fmt):
            out = os.path.join(root, "converted." + fmt)
            if not sips_convert(sample, fmt, out):
                # macOS's JPEG 2000 encoder fails ("Error 13") on a source with
                # an EXIF orientation other than 1, as iPhone-style portrait
                # photos have. Go through a BMP, which carries no metadata
                # (sips applies the orientation); the pixels are the same.
                bmp = os.path.join(root, "via.bmp")
                if not (sips_convert(sample, "bmp", bmp) and sips_convert(bmp, fmt, out)):
                    raise RuntimeError(f"sips couldn't convert the sample to {fmt}")
                os.remove(bmp)
            with open(out, "rb") as f:
                data = f.read()
            os.remove(out)
            return data

        noise = os.urandom(4096)
        plant("Library/Caches/copy.jpg", jpeg)
        plant("Library/Caches/inside-db.sqlite", noise + jpeg + noise)  # embedded, not at offset 0
        plant("tmp/leak.png", converted("png"))
        plant("tmp/leak.heic", converted("heic"))
        plant("tmp/leak.tiff", converted("tiff"))
        plant("tmp/leak.gif", converted("gif"))
        plant("tmp/leak.jp2", converted("jp2"))
        plant("tmp/leak.webp", noise[:64] + b"RIFF\x00\x10\x00\x00WEBPVP8 " + noise[:64])
        plant("tmp/leak.ktx", b"\xabKTX 11\xbb\r\n\x1a\n" + noise)
        plant("tmp/leak.astc", b"\x13\xab\xa1\x5c" + noise)
        # Decoded pixels: BMP is uncompressed BGR rows decoded from the JPEG,
        # so this exercises the tolerance. The BMP signature itself isn't in
        # the signature list; only the raw-pixel check can find it.
        plant("Library/Caches/decoded.bmp", converted("bmp"))
        # Exact pixels as an RGBA render buffer, with no header at all.
        plant("Library/Caches/render.raw", noise[:100] + bytes([*rgb, 255]) * 4096 + noise[:100])

        # Clean files that must not be flagged.
        clean = {
            "Documents/capture.age": AGE_HEADER + noise * 4,
            "Library/Preferences/prefs.plist": b"bplist00" + noise,
            "Library/SplashBoard/Snapshots/snapshot.ktx": b"\xabKTX 11\xbb\r\n\x1a\n" + noise,
            "Library/zeros.bin": bytes(65536),
        }
        for rel, data in clean.items():
            path = os.path.join(root, rel)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as f:
                f.write(data)

        leaks = scan(root, canary)
        for rel in planted:
            if rel in leaks:
                print(f"ok   self-test: found planted {rel} ({leaks[rel][0]})")
            else:
                failures += 1
                print(f"FAIL self-test: planted {rel} was not found")
        for rel in clean:
            if rel in leaks:
                failures += 1
                print(f"FAIL self-test: clean {rel} was flagged: {'; '.join(leaks[rel])}")
            else:
                print(f"ok   self-test: clean {rel} not flagged")
    return failures


def main(argv):
    args = list(argv)
    rgb = None
    sample = None
    root = None
    while args:
        arg = args.pop(0)
        if arg == "--canary" and args:
            rgb = parse_canary(args.pop(0))
        elif arg == "--self-test" and args:
            sample = args.pop(0)
        elif root is None and not arg.startswith("-"):
            root = arg
        else:
            print(__doc__.strip(), file=sys.stderr)
            return 2
    if rgb is None or (sample is None) == (root is None):
        print(__doc__.strip(), file=sys.stderr)
        return 2
    canary = canary_patterns(rgb)

    if sample is not None:
        return 1 if self_test(sample, rgb, canary) else 0

    leaks = scan(root, canary)
    if not leaks:
        print("ok   no unencrypted image data in the app container")
        return 0
    for rel, findings in sorted(leaks.items()):
        print(f"FAIL unencrypted image data in {rel}: {'; '.join(findings)}")
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
