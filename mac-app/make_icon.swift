// Generates a simple placeholder app icon (1024x1024 PNG) — a rounded
// square with "SL" lettering, battery-green gradient. Run with:
//   swift make_icon.swift AppIcon1024.png
// Replace with a real icon whenever one is designed; this just gets the
// app bundle out of "no icon" state.
import AppKit

let size = 1024
let image = NSImage(size: NSSize(width: size, height: size))
image.lockFocus()

let rect = NSRect(x: 0, y: 0, width: size, height: size)
let path = NSBezierPath(roundedRect: rect, xRadius: 220, yRadius: 220)
let gradient = NSGradient(colors: [
    NSColor(calibratedRed: 0.10, green: 0.55, blue: 0.30, alpha: 1.0),
    NSColor(calibratedRed: 0.05, green: 0.30, blue: 0.18, alpha: 1.0),
])
gradient?.draw(in: path, angle: -90)

let text = "SL\nSS"
let paragraph = NSMutableParagraphStyle()
paragraph.alignment = .center
paragraph.lineSpacing = -20
let attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 320, weight: .bold),
    .foregroundColor: NSColor.white,
    .paragraphStyle: paragraph,
]
let textSize = (text as NSString).size(withAttributes: attrs)
let textRect = NSRect(
    x: (CGFloat(size) - textSize.width) / 2,
    y: (CGFloat(size) - textSize.height) / 2,
    width: textSize.width,
    height: textSize.height
)
(text as NSString).draw(in: textRect, withAttributes: attrs)

image.unlockFocus()

guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("Could not render icon")
}

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon1024.png"
try png.write(to: URL(fileURLWithPath: outputPath))
print("Wrote \(outputPath)")
