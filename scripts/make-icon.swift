// Draws the Oversight icon (1024 px PNG). Usage: swift scripts/make-icon.swift out.png
import AppKit

let size = 1024.0
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)
NSGradient(colors: [NSColor(red: 0.16, green: 0.17, blue: 0.42, alpha: 1), NSColor(red: 0.05, green: 0.06, blue: 0.16, alpha: 1)])!
    .draw(in: shape, angle: -90)

// timeline bars behind the eye
shape.addClip()
let bars: [(Double, Double, Double, NSColor)] = [
    (190, 300, 330, NSColor.systemBlue), (420, 235, 300, NSColor.systemOrange), (250, 170, 240, NSColor.systemTeal),
]
for (x, y, w, c) in bars {
    c.withAlphaComponent(0.9).setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: 38), xRadius: 19, yRadius: 19).fill()
}
// the eye
let cfg = NSImage.SymbolConfiguration(pointSize: 330, weight: .semibold).applying(.init(paletteColors: [.white]))
if let eye = NSImage(systemSymbolName: "eye.fill", accessibilityDescription: nil)?.withSymbolConfiguration(cfg) {
    let s = eye.size
    eye.draw(in: NSRect(x: (size - s.width) / 2, y: 430, width: s.width, height: s.height))
}
NSGraphicsContext.current?.flushGraphics()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
