import Foundation
import ImageIO
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count == 3,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: args[1]) as CFURL, nil),
      let original = CGImageSourceCreateImageAtIndex(source, 0, nil) else { fatalError("Missing reference image") }
let scale = Double(original.width) / 1335.0
precondition([1.0, 2.0].contains(scale) && abs(Double(original.height) / 1027.0 - scale) < 0.001, "Reference viewport changed; do not crop an unverified area")
let size = Int(616 * scale)
let rect = CGRect(x: (original.width - size) / 2, y: (original.height - size) / 2, width: size, height: size)
guard let safe = original.cropping(to: rect),
      let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: args[2]) as CFURL, UTType.png.identifier as CFString, 1, nil) else { fatalError("Crop failed") }
CGImageDestinationAddImage(destination, safe, nil)
precondition(CGImageDestinationFinalize(destination))
let metadata: [String: Any] = ["logical_size": [616, 616], "native_size": [size, size], "backing_scale": scale, "crop_origin": [Int(rect.minX), Int(rect.minY)], "resized": false]
try JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: args[2] + ".json"))
print(String(data: try JSONSerialization.data(withJSONObject: metadata, options: [.sortedKeys]), encoding: .utf8)!)
