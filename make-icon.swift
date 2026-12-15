import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"
let size = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

let rect = NSRect(x: 64, y: 64, width: 896, height: 896)
let path = NSBezierPath(roundedRect: rect, xRadius: 200, yRadius: 200)
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.30, green: 0.32, blue: 0.95, alpha: 1),
    NSColor(calibratedRed: 0.66, green: 0.36, blue: 0.98, alpha: 1)
])!
gradient.draw(in: path, angle: -50)

let paragraph = NSMutableParagraphStyle()
paragraph.alignment = .center
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 540, weight: .bold),
    .foregroundColor: NSColor.white,
    .paragraphStyle: paragraph
]
let text = NSAttributedString(string: "✳", attributes: attrs)
text.draw(in: NSRect(x: 0, y: 220, width: size, height: 620))

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    exit(1)
}
try! png.write(to: URL(fileURLWithPath: out))
