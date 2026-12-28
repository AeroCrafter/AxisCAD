import SwiftUI

let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func drawIcon(in c: CGContext, pixels: Int) {
    let scale = CGFloat(pixels) / 1024
    c.scaleBy(x: scale, y: scale)
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    c.addPath(RoundedRectangle(cornerRadius: 185, style: .continuous).path(in: tile).cgPath)
    c.setFillColor(NSColor.black.cgColor)
    c.fillPath()

    // The bore and the two plates share a 30° isometric projection.
    c.translateBy(x: 512, y: 512)
    let radius: CGFloat = pixels <= 32 ? 284 : 266
    let rise = radius / sqrt(3)
    let halfHeight = rise + 162
    let shoulder = halfHeight - rise
    let joint = shoulder - rise
    c.setFillColor(NSColor.white.cgColor)
    c.addLines(between: [
        CGPoint(x: 0, y: halfHeight), CGPoint(x: radius, y: shoulder),
        CGPoint(x: radius, y: -shoulder), CGPoint(x: 0, y: -halfHeight),
        CGPoint(x: -radius, y: -shoulder), CGPoint(x: -radius, y: shoulder)
    ])
    c.closePath()
    c.fillPath()

    c.setFillColor(NSColor.black.cgColor)
    c.fillEllipse(in: CGRect(x: -120, y: shoulder - 70, width: 240, height: 140))
    c.setStrokeColor(NSColor.black.cgColor)
    c.setLineCap(.square)
    // Keep the joints visible in the smallest Finder representations.
    c.setLineWidth(max(34, 1.15 / scale))
    for y in [joint, (joint - halfHeight) / 2] {
        c.move(to: CGPoint(x: -radius, y: y + rise))
        c.addLine(to: CGPoint(x: 0, y: y))
        c.addLine(to: CGPoint(x: radius, y: y + rise))
    }
    c.move(to: CGPoint(x: 0, y: joint))
    c.addLine(to: CGPoint(x: 0, y: -halfHeight))
    c.strokePath()
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = size * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        drawIcon(in: NSGraphicsContext(bitmapImageRep: image)!.cgContext, pixels: pixels)
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(size)x\(size)\(suffix).png"
        try image.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
    }
}
