// Draws the app icon and writes it as an .iconset folder:
//   swift tools/make-icon.swift build/AppIcon.iconset && iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
// The result is checked in as Resources/AppIcon.icns, so building the app does not need this.
import AppKit

func color(hue: CGFloat, saturation: CGFloat = 0.85, brightness: CGFloat = 1, alpha: CGFloat = 1) -> NSColor {
    NSColor(calibratedHue: hue - floor(hue), saturation: saturation, brightness: brightness, alpha: alpha)
}

/// The icon on a 1024-point canvas: a dark tile holding three rows of glowing key caps.
func draw() {
    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 186, yRadius: 186)

    NSGraphicsContext.saveGraphicsState()
    let drop = NSShadow()
    drop.shadowColor = NSColor.black.withAlphaComponent(0.35)
    drop.shadowBlurRadius = 24
    drop.shadowOffset = NSSize(width: 0, height: -12)
    drop.set()
    NSColor.black.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    NSGradient(colors: [NSColor(calibratedWhite: 0.20, alpha: 1), NSColor(calibratedWhite: 0.07, alpha: 1)])!.draw(in: shape, angle: -90)

    // Key caps: two rows of five, then a row with a long space bar. Hue runs left to right.
    let key: CGFloat = 116, gap: CGFloat = 24
    let width = key * 5 + gap * 4
    let left = tile.midX - width / 2
    let top = tile.midY + (key * 3 + gap * 2) / 2
    var caps: [NSRect] = []
    for row in 0..<2 {
        for column in 0..<5 {
            caps.append(NSRect(x: left + CGFloat(column) * (key + gap), y: top - key - CGFloat(row) * (key + gap), width: key, height: key))
        }
    }
    let bottom = top - key - 2 * (key + gap)
    caps.append(NSRect(x: left, y: bottom, width: key, height: key))
    caps.append(NSRect(x: left + key + gap, y: bottom, width: key * 3 + gap * 2, height: key))
    caps.append(NSRect(x: left + 4 * (key + gap), y: bottom, width: key, height: key))

    for cap in caps {
        let hue = 0.50 + 0.50 * (cap.midX - left) / width   // cyan through blue and violet to red
        let path = NSBezierPath(roundedRect: cap, xRadius: 26, yRadius: 26)
        NSGraphicsContext.saveGraphicsState()
        let glow = NSShadow()
        glow.shadowColor = color(hue: hue, alpha: 0.75)
        glow.shadowBlurRadius = 34
        glow.set()
        color(hue: hue).setFill()
        path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(colors: [color(hue: hue, saturation: 0.55), color(hue: hue, saturation: 0.9, brightness: 0.92)])!.draw(in: path, angle: -90)
    }

    // A thin light edge, so the tile holds its shape on a dark desktop.
    NSColor.white.withAlphaComponent(0.10).setStroke()
    let edge = NSBezierPath(roundedRect: tile.insetBy(dx: 2, dy: 2), xRadius: 184, yRadius: 184)
    edge.lineWidth = 4
    edge.stroke()
}

func png(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = NSSize(width: 1024, height: 1024)   // draw in 1024 points, whatever the pixel size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: swift tools/make-icon.swift <folder>.iconset\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try png(pixels: points).write(to: folder.appendingPathComponent("icon_\(points)x\(points).png"))
    try png(pixels: points * 2).write(to: folder.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
