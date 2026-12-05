import AppKit

let root = CommandLine.arguments.dropFirst().first ?? "."
let base = URL(fileURLWithPath: root)
let iconset = base.appendingPathComponent("dist/AppIcon.iconset")
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 2 ? "@2x" : ""
        let url = iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        guard let data = try? Data(contentsOf: url),
              let bitmap = NSBitmapImageRep(data: data) else {
            fatalError("Cannot read \(url.path)")
        }
        let pixels = size * scale
        precondition(bitmap.pixelsWide == pixels && bitmap.pixelsHigh == pixels)
        precondition(bitmap.hasAlpha, "Missing alpha: \(url.path)")
        // The outermost frame must be transparent, not an opaque studio matte.
        for p in 0..<pixels {
            for (x, y) in [(p, 0), (p, pixels - 1), (0, p), (pixels - 1, p)] {
                precondition(bitmap.colorAt(x: x, y: y)!.alphaComponent < 0.01,
                             "Nontransparent margin: \(url.path)")
            }
        }
        precondition(bitmap.colorAt(x: pixels / 2, y: pixels / 2)!.alphaComponent > 0.99)
    }
}

// Render a QA contact sheet without modifying any exported icon artwork.
let width = 640, height = 360
let sheet = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width,
    pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
    isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let context = NSGraphicsContext(bitmapImageRep: sheet)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = context
for row in 0..<2 {
    let dark = row == 0
    (dark ? NSColor(calibratedWhite: 0.10, alpha: 1)
          : NSColor(calibratedWhite: 0.94, alpha: 1)).setFill()
    NSRect(x: 0, y: row * 180, width: width, height: 180).fill()
    for (index, size) in [16, 32, 64, 128].enumerated() {
        let name = size == 64 ? "icon_32x32@2x.png" : "icon_\(size)x\(size).png"
        let icon = NSImage(contentsOf: iconset.appendingPathComponent(name))!
        let x = CGFloat(index * 160) + (160 - CGFloat(size)) / 2
        icon.draw(in: NSRect(x: x, y: CGFloat(row * 180 + 38),
                            width: CGFloat(size), height: CGFloat(size)))
        ("\(size) px" as NSString).draw(at: NSPoint(x: index * 160 + 60, y: row * 180 + 12),
            withAttributes: [.font: NSFont.systemFont(ofSize: 11),
                             .foregroundColor: dark ? NSColor.white : NSColor.black])
    }
}
NSGraphicsContext.restoreGraphicsState()
let output = base.appendingPathComponent("dist/AppIcon-size-check.png")
try sheet.representation(using: .png, properties: [:])!.write(to: output)
print("Verified 10 icon representations: dimensions, alpha and transparent margins.")
print("Rendered light/dark size check: \(output.path)")
