// Draws the app icon. Usage: swift make-icon.swift <output.icns>
import AppKit

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }

/// Draws on a 1024-point canvas.
func drawIcon() {
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: color(0.10, 0.36, 0.80), ending: color(0.40, 0.74, 1.0))!.draw(in: tile, angle: 90)

    // The duplicate behind, then the photo that is kept.
    let back = NSBezierPath(roundedRect: NSRect(x: 230, y: 390, width: 450, height: 350), xRadius: 40, yRadius: 40)
    color(1, 1, 1).withAlphaComponent(0.45).setFill()
    back.fill()

    let frame = NSRect(x: 330, y: 270, width: 470, height: 370)
    color(1, 1, 1).setFill()
    NSBezierPath(roundedRect: frame, xRadius: 40, yRadius: 40).fill()

    let picture = frame.insetBy(dx: 32, dy: 32)
    NSBezierPath(roundedRect: picture, xRadius: 18, yRadius: 18).addClip()
    color(0.80, 0.92, 1.0).setFill()
    picture.fill()
    color(1.0, 0.78, 0.25).setFill()
    NSBezierPath(ovalIn: NSRect(x: 405, y: 490, width: 76, height: 76)).fill()
    for (tint, points) in [(color(0.35, 0.68, 0.55), [(480, 302), (640, 530), (800, 302)]),
                           (color(0.18, 0.50, 0.42), [(340, 302), (490, 450), (640, 302)])] {
        let hill = NSBezierPath()
        hill.move(to: NSPoint(x: points[0].0, y: points[0].1))
        for p in points.dropFirst() { hill.line(to: NSPoint(x: p.0, y: p.1)) }
        hill.close()
        tint.setFill()
        hill.fill()
    }
}

let output = URL(fileURLWithPath: CommandLine.arguments[1])
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: iconset) }

for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        drawIcon()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: iconset.appendingPathComponent(name))
    }
}

let iconutil = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"),
                               arguments: ["-c", "icns", iconset.path, "-o", output.path])
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { fatalError("iconutil failed") }
