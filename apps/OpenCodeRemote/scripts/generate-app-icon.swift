import AppKit
import CoreGraphics

let targetDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let alsoWriteIOS = CommandLine.arguments.contains("--with-ios")
let fm = FileManager.default
try fm.createDirectory(atPath: targetDir, withIntermediateDirectories: true)

func renderIcon(size: Int, fullBleedOpaque: Bool) -> Data? {
    let samples = fullBleedOpaque ? 3 : 4
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: samples,
        hasAlpha: !fullBleedOpaque,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let rect = NSRect(x: 0, y: 0, width: CGFloat(size), height: CGFloat(size))
    let topColor = NSColor(calibratedRed: 0x8B / 255.0, green: 0x7B / 255.0, blue: 0xE8 / 255.0, alpha: 1.0)
    let bottomColor = NSColor(calibratedRed: 0x3F / 255.0, green: 0x2B / 255.0, blue: 0x96 / 255.0, alpha: 1.0)
    let gradient = NSGradient(starting: bottomColor, ending: topColor)

    let cardRect: NSRect
    if fullBleedOpaque {
        cardRect = rect
        gradient?.draw(in: rect, angle: 60)
    } else {
        let inset = CGFloat(size) * 0.08
        cardRect = rect.insetBy(dx: inset, dy: inset)
        let radius = cardRect.width * 0.225
        let path = NSBezierPath(roundedRect: cardRect, xRadius: radius, yRadius: radius)
        gradient?.draw(in: path, angle: 60)
    }

    let cx = rect.midX
    let cy = rect.midY
    let half = cardRect.width * (fullBleedOpaque ? 0.23 : 0.24)
    let diamond = NSBezierPath()
    diamond.move(to: NSPoint(x: cx, y: cy + half))
    diamond.line(to: NSPoint(x: cx + half * 0.85, y: cy))
    diamond.line(to: NSPoint(x: cx, y: cy - half))
    diamond.line(to: NSPoint(x: cx - half * 0.85, y: cy))
    diamond.close()
    NSColor.white.setFill()
    diamond.fill()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let macSpecs: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in macSpecs {
    if let png = renderIcon(size: spec.pixels, fullBleedOpaque: false) {
        let outURL = URL(fileURLWithPath: targetDir).appendingPathComponent(spec.name)
        try png.write(to: outURL)
    }
}

if alsoWriteIOS {
    if let iosPng = renderIcon(size: 1024, fullBleedOpaque: true) {
        let outURL = URL(fileURLWithPath: targetDir).appendingPathComponent("ios_1024.png")
        try iosPng.write(to: outURL)
    }
}
