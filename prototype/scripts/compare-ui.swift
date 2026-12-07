// Compare screenshots at their original size; no resizing or hidden masks.
import Foundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

func load(_ path: String) throws -> (Int, Int, [UInt8]) {
    guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw NSError(domain: "image", code: 1) }
    let w = image.width, h = image.height
    var bytes = [UInt8](repeating: 0, count: w * h * 4)
    try bytes.withUnsafeMutableBytes { buffer in
        guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw NSError(domain: "context", code: 1) }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return (w, h, bytes)
}

func write(_ bytes: [UInt8], _ w: Int, _ h: Int, _ path: String) throws {
    let data = Data(bytes) as CFData
    guard let provider = CGDataProvider(data: data),
          let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
          let target = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw NSError(domain: "output", code: 1) }
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else { throw NSError(domain: "output", code: 2) }
}

guard CommandLine.arguments.count == 4 else {
    fputs("usage: compare-ui.swift reference implementation output-prefix\n", stderr); exit(2)
}
let (w, h, a) = try load(CommandLine.arguments[1])
let (bw, bh, b) = try load(CommandLine.arguments[2])
guard w == bw && h == bh else { fputs("Screenshot dimensions differ; capture at matching size.\n", stderr); exit(2) }
var overlay = a, difference = a
var total = 0.0, changed = 0
for p in 0..<(w * h) {
    var maximum = 0
    for c in 0..<3 {
        let i = p * 4 + c, delta = abs(Int(a[i]) - Int(b[i]))
        total += Double(delta); maximum = max(maximum, delta)
        overlay[i] = UInt8((Int(a[i]) + Int(b[i])) / 2)
        difference[i] = UInt8(delta)
    }
    if maximum > 16 { changed += 1 }
    overlay[p * 4 + 3] = 255; difference[p * 4 + 3] = 255
}
let prefix = CommandLine.arguments[3]
try write(overlay, w, h, prefix + "-overlay.png")
try write(difference, w, h, prefix + "-difference.png")
let report: [String: Any] = ["width": w, "height": h, "meanAbsoluteRGBError": total / Double(w * h * 3),
                           "pixelsOver16Fraction": Double(changed) / Double(w * h), "masks": [],
                           "interpretation": "Diagnostic only. Different labels, focus, pointer, assets and rendering all count; this is not a parity acceptance score."]
try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: prefix + "-metrics.json"))
print("Wrote overlay, difference and diagnostic metrics")
