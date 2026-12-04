// Describes a photo for the test scripts, as one line of JSON:
//
//   orientation        EXIF orientation tag (1 if absent)
//   pixels             stored [width, height]
//   displayed          [width, height] once the orientation is applied
//   corners            colours of the four corners of the displayed image,
//                      {"tl","tr","bl","br"}: "red", "green", "blue",
//                      "yellow", or "other" (static-sim-cam's orientation
//                      grid has red, green, blue, yellow corners TL, TR, BL,
//                      BR, so an upright photo reads red, green, blue, yellow)
//   make, model, lensModel, dateTimeOriginal, gps, makerNote
//                      identifying metadata (null/false when absent)
//
// Compile once (swiftc -O photo_info.swift -o photo_info), then:
//   photo_info PHOTO.jpg
import Foundation
import ImageIO

let path = CommandLine.arguments[1]
guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
      let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any]
else {
    FileHandle.standardError.write(Data("photo_info: can't read \(path)\n".utf8))
    exit(1)
}
let orientation = props[kCGImagePropertyOrientation as String] as? Int ?? 1
let width = props[kCGImagePropertyPixelWidth as String] as? Int ?? 0
let height = props[kCGImagePropertyPixelHeight as String] as? Int ?? 0

// The image as a viewer shows it: the EXIF orientation applied.
let displayed = CGImageSourceCreateThumbnailAtIndex(src, 0, [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceCreateThumbnailWithTransform: true,
    kCGImageSourceThumbnailMaxPixelSize: max(width, height),
] as CFDictionary)!

/// Average colour of a small square 4% in from a corner, named.
func corner(_ fx: Double, _ fy: Double) -> String {
    let w = displayed.width, h = displayed.height
    let side = max(4, min(w, h) / 50)
    let x = Int(fx * Double(w - side)), y = Int(fy * Double(h - side))
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    let ctx = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // CoreGraphics' origin is bottom-left; draw so the wanted square lands in the context.
    ctx.draw(displayed, in: CGRect(x: -x, y: -(h - y - side), width: w, height: h))
    var sum = [0, 0, 0]
    for i in stride(from: 0, to: pixels.count, by: 4) {
        for c in 0..<3 { sum[c] += Int(pixels[i + c]) }
    }
    let n = side * side
    let (r, g, b) = (sum[0] / n, sum[1] / n, sum[2] / n)
    switch (r > 150, g > 150, b > 150, r < 100, g < 100, b < 100) {
    case (true, _, _, _, true, true): return "red"
    case (_, true, _, true, _, true): return "green"
    case (_, _, true, true, true, _): return "blue"
    case (true, true, _, _, _, true): return "yellow"
    default: return "other"
    }
}
let inset = 0.04
let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
let info: [String: Any] = [
    "orientation": orientation,
    "pixels": [width, height],
    "displayed": [displayed.width, displayed.height],
    "corners": ["tl": corner(inset, inset), "tr": corner(1 - inset, inset),
                "bl": corner(inset, 1 - inset), "br": corner(1 - inset, 1 - inset)],
    "make": tiff[kCGImagePropertyTIFFMake as String] ?? NSNull(),
    "model": tiff[kCGImagePropertyTIFFModel as String] ?? NSNull(),
    "lensModel": exif[kCGImagePropertyExifLensModel as String] ?? NSNull(),
    "dateTimeOriginal": exif[kCGImagePropertyExifDateTimeOriginal as String] ?? NSNull(),
    "gps": props[kCGImagePropertyGPSDictionary as String] != nil,
    "makerNote": props[kCGImagePropertyMakerAppleDictionary as String] != nil,
]
let json = try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys])
print(String(decoding: json, as: UTF8.self))
