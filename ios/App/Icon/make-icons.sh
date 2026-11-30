#!/usr/bin/env bash
# Generates the app icon PNGs in ECam/Assets.xcassets/AppIcon.appiconset from
# glyph.svg.in. Requires rsvg-convert (brew install librsvg) and swift.
#
#   Light:  blue gradient, white glyph. Opaque, no alpha channel (App Store requirement).
#   Dark:   transparent background (iOS supplies its dark background), light blue glyph.
#   Tinted: grayscale glyph on black, opaque, saved as RGB (iOS applies the tint).
set -euo pipefail
cd "$(dirname "$0")"
OUT=../ECam/Assets.xcassets/AppIcon.appiconset
TMP="$(mktemp -d)"
trap 'rm -rf "${TMP:?}"' EXIT

render() { # name bg_fill bg_top bg_bottom glyph
  sed -e "s|@BG_FILL@|$2|" -e "s|@BG_TOP@|$3|" -e "s|@BG_BOTTOM@|$4|" -e "s|@GLYPH@|$5|g" glyph.svg.in > "$TMP/$1.svg"
  rsvg-convert -w 1024 -h 1024 "$TMP/$1.svg" -o "$TMP/$1.png"
}

render light  "url(#bg)" "#5b80ff" "#2445d4" "#ffffff"
render dark   "none"     "#000000" "#000000" "#8fabff"
render tinted "#000000"  "#000000" "#000000" "#e6e6e6"

# Re-encode as 8-bit RGB PNGs. flatten=1 drops the alpha channel (for opaque
# variants); flatten=0 keeps it (dark variant).
cat > "$TMP/encode.swift" <<'SWIFT'
import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers
let a = CommandLine.arguments
let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: a[1]) as CFURL, nil)!
let image = CGImageSourceCreateImageAtIndex(src, 0, nil)!
let flatten = a[3] == "1"
let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: flatten ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: a[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
guard CGImageDestinationFinalize(dest) else { exit(1) }
SWIFT
swiftc -O "$TMP/encode.swift" -o "$TMP/encode" 2>/dev/null
"$TMP/encode" "$TMP/light.png"  "$OUT/AppIcon.png"        1
"$TMP/encode" "$TMP/dark.png"   "$OUT/AppIcon-Dark.png"   0
"$TMP/encode" "$TMP/tinted.png" "$OUT/AppIcon-Tinted.png" 1
echo "wrote $OUT/AppIcon{,-Dark,-Tinted}.png"
