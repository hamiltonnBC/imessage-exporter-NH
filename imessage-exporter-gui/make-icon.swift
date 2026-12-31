// Draws the app icon and writes AppIcon.icns next to this file. Run: swift make-icon.swift
import AppKit

func icon(pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
        samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let scale = CGFloat(pixels) / 1024
    let transform = NSAffineTransform()
    transform.scale(by: scale)
    transform.concat()

    // The standard macOS icon shape: an 824-point rounded square inside a 1024-point canvas
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(
        starting: NSColor(red: 0.36, green: 0.89, blue: 0.47, alpha: 1),
        ending: NSColor(red: 0.04, green: 0.52, blue: 0.96, alpha: 1))!
        .draw(in: tile, angle: -60)

    func symbol(_ name: String, size: CGFloat, color: NSColor, at origin: NSPoint) {
        let configuration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
            .applying(.init(paletteColors: [color]))
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)!
            .withSymbolConfiguration(configuration)!
        image.draw(at: NSPoint(x: origin.x - image.size.width / 2, y: origin.y - image.size.height / 2),
                   from: .zero, operation: .sourceOver, fraction: 1)
    }
    symbol("bubble.left.fill", size: 470, color: .white, at: NSPoint(x: 512, y: 520))
    symbol("tag.fill", size: 210, color: NSColor(red: 0.05, green: 0.45, blue: 0.9, alpha: 1), at: NSPoint(x: 512, y: 560))
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}

let here = URL(filePath: #filePath).deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    try icon(pixels: points).write(to: iconset.appending(path: "icon_\(points)x\(points).png"))
    try icon(pixels: points * 2).write(to: iconset.appending(path: "icon_\(points)x\(points)@2x.png"))
}
let iconutil = Process()
iconutil.executableURL = URL(filePath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", here.appending(path: "AppIcon.icns").path]
try iconutil.run()
iconutil.waitUntilExit()
try FileManager.default.removeItem(at: iconset)
