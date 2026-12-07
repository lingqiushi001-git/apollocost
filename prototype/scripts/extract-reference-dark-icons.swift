import AppKit
import ImageIO
import UniformTypeIdentifiers
// Static export of authorized appearance variants; no source app data or GUI is opened.
let bundle = Bundle(path: "/Applications/iCost.app")!
let target = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
let appearance = NSAppearance(named: .darkAqua)!
appearance.performAsCurrentDrawingAppearance {
 for name in ["add_record_setup", "keyboard_calendar", "main_arrow_down", "money_eye_close", "money_eye_open", "record_remark_expand", "record_remark_expand_reversed"] {
  guard let image=bundle.image(forResource:NSImage.Name(name)),let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil),let writer=CGImageDestinationCreateWithURL(target.appendingPathComponent(name+"__dark.png") as CFURL,UTType.png.identifier as CFString,1,nil) else { fatalError("Missing authorized dark asset") }
  CGImageDestinationAddImage(writer,cg,nil);guard CGImageDestinationFinalize(writer) else {fatalError("Could not export")}
  print(name,cg.width,cg.height)
 }
}
