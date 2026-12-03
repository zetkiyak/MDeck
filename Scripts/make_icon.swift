import AppKit

// MDeck simgesi: siyah zemin, turuncu gösterge yayı ve içinde M.
// Kullanım: make_icon <çıktı.iconset>

let outputDirectory = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outputDirectory, withIntermediateDirectories: true)

func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1)
}

func drawIcon(pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixels, height: pixels)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(pixels) / 1024

    // macOS simge ızgarası: 1024'lük tuvalde 824'lük yuvarlatılmış kare.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s),
                            xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(starting: color(0x34363D), ending: color(0x121317))!.draw(in: tile, angle: -90)
    tile.addClip()

    // Gösterge yayı: soluk iz, üstünde dolu kısım.
    let small = pixels <= 32 // küçük boylarda çizgiler kalın, M büyük
    let center = NSPoint(x: 512 * s, y: 462 * s)
    func arc(to end: CGFloat, _ stroke: NSColor) {
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: 290 * s, startAngle: 215, endAngle: end, clockwise: true)
        path.lineWidth = (small ? 72 : 58) * s
        path.lineCapStyle = .round
        stroke.setStroke()
        path.stroke()
    }
    arc(to: -35, NSColor(white: 1, alpha: 0.16))
    arc(to: 30, color(0xFFA02E))

    let letter = NSBezierPath()
    let points: [(CGFloat, CGFloat)] = [(-110, -100), (-110, 104), (0, -14), (110, 104), (110, -100)]
    for (index, point) in points.enumerated() {
        let scale = s * (small ? 1.15 : 1)
        let target = NSPoint(x: center.x + point.0 * scale, y: center.y + point.1 * scale)
        if index == 0 { letter.move(to: target) } else { letter.line(to: target) }
    }
    letter.lineWidth = (small ? 76 : 60) * s
    letter.lineCapStyle = .round
    letter.lineJoinStyle = .round
    color(0xF4F5F8).setStroke()
    letter.stroke()
    return rep
}

let entries: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, pixels) in entries {
    let data = drawIcon(pixels: pixels).representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: outputDirectory).appendingPathComponent(name))
}
print("Simge: \(outputDirectory)")
