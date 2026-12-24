#!/usr/bin/env swift
// Draws the app icon: a dark, locked front with the light still on inside.
// Writes Resources/AppIcon.icns and docs/icon.png.
// Run from the project root:  swift scripts/make_icon.swift
import AppKit

let light = [NSColor(srgbRed: 1.00, green: 0.93, blue: 0.76, alpha: 1), NSColor(srgbRed: 1.00, green: 0.70, blue: 0.28, alpha: 1)]
let dark = [NSColor(srgbRed: 0.13, green: 0.13, blue: 0.16, alpha: 1), NSColor(srgbRed: 0.035, green: 0.035, blue: 0.05, alpha: 1)]

func keyhole(center: NSPoint, height h: CGFloat) -> NSBezierPath {
    let radius = h * 0.295, top = center.y + h / 2, bottom = center.y - h / 2
    let foot = h * 0.255, corner = h * 0.05
    let path = NSBezierPath()
    path.appendArc(withCenter: NSPoint(x: center.x, y: top - radius), radius: radius, startAngle: -62, endAngle: 242)
    path.appendArc(from: NSPoint(x: center.x - foot, y: bottom), to: NSPoint(x: center.x, y: bottom), radius: corner)
    path.appendArc(from: NSPoint(x: center.x + foot, y: bottom), to: NSPoint(x: center.x + foot * 0.6, y: center.y), radius: corner)
    path.close()
    return path
}

func png(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels), small = pixels <= 32
    let margin = s * (small ? 0.05 : 0.085), side = s - 2 * margin, center = NSPoint(x: s / 2, y: s / 2)

    let plate = NSBezierPath(roundedRect: NSRect(x: margin, y: margin, width: side, height: side), xRadius: side * 0.2237, yRadius: side * 0.2237)
    plate.addClip()
    NSGradient(colors: dark)!.draw(in: plate.bounds, angle: -90)
    NSGradient(colors: [light[1].withAlphaComponent(0.34), light[1].withAlphaComponent(0)])!
        .draw(fromCenter: center, radius: 0, toCenter: center, radius: s * 0.44, options: [])
    // Small sizes get a bigger keyhole so it stays readable.
    NSGradient(colors: light)!.draw(in: keyhole(center: center, height: s * (small ? 0.58 : 0.43)), angle: -90)
    // A faint edge, so the dark plate doesn't vanish on dark backgrounds.
    NSColor(white: 1, alpha: 0.16).setStroke()
    plate.lineWidth = max(1, s * 0.008) * 2
    plate.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appending(path: "letitcook-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: set) }
for size in [16, 32, 128, 256, 512] {
    try png(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try png(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let tool = Process()
tool.executableURL = URL(filePath: "/usr/bin/iconutil")
tool.arguments = ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"]
try tool.run()
tool.waitUntilExit()
try png(512).write(to: URL(filePath: "docs/icon.png"))
print(tool.terminationStatus == 0 ? "Wrote Resources/AppIcon.icns and docs/icon.png" : "iconutil failed")
