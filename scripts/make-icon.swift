// Renders the app icon. Usage: swift scripts/make-icon.swift && iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
import AppKit
import Foundation

func fail(_ message: String) -> Never {
    fputs("make-icon.swift: \(message)\n", stderr)
    Foundation.exit(1)
}

let output = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("build/AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let sizes: [(name: String, pixels: Int)] = [
    ("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
    ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024),
]

for (name, pixels) in sizes {
    guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0) else {
        fail("failed to create bitmap image rep for \(name)")
    }
    guard let context = NSGraphicsContext(bitmapImageRep: rep) else {
        fail("failed to create graphics context for \(name)")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = context

    // Body follows the macOS icon grid: 824/1024 with a ~22% corner radius.
    let size = CGFloat(pixels)
    let body = NSRect(x: size * 0.098, y: size * 0.098, width: size * 0.804, height: size * 0.804)
    let shape = NSBezierPath(roundedRect: body, xRadius: body.width * 0.225, yRadius: body.width * 0.225)
    guard let backgroundGradient = NSGradient(colors: [
        NSColor(srgbRed: 0.08, green: 0.09, blue: 0.16, alpha: 1),
        NSColor(srgbRed: 0.20, green: 0.17, blue: 0.30, alpha: 1),
    ]) else {
        fail("failed to create background gradient")
    }
    backgroundGradient.draw(in: shape, angle: 90)

    // A warm glow behind the sun.
    context.saveGraphicsState()
    shape.addClip()
    guard let glowGradient = NSGradient(colors: [
        NSColor(srgbRed: 1.0, green: 0.72, blue: 0.25, alpha: 0.75),
        NSColor(srgbRed: 1.0, green: 0.55, blue: 0.15, alpha: 0),
    ]) else {
        fail("failed to create glow gradient")
    }
    glowGradient.draw(fromCenter: NSPoint(x: body.midX, y: body.midY), radius: 0,
                      toCenter: NSPoint(x: body.midX, y: body.midY), radius: body.width * 0.55, options: [])
    context.restoreGraphicsState()

    let config = NSImage.SymbolConfiguration(pointSize: body.width * 0.5, weight: .bold)
        .applying(.init(paletteColors: [NSColor(srgbRed: 1.0, green: 0.97, blue: 0.85, alpha: 1)]))
    guard let sun = NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) else {
        fail("failed to load SF Symbol sun.max.fill")
    }
    sun.draw(in: NSRect(x: body.midX - sun.size.width / 2, y: body.midY - sun.size.height / 2,
                        width: sun.size.width, height: sun.size.height))

    NSGraphicsContext.restoreGraphicsState()
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fail("failed to encode PNG for \(name)")
    }
    try pngData.write(to: output.appendingPathComponent("icon_\(name).png"))
}
