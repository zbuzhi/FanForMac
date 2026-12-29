import AppKit

let directory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let pixels = size * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
             bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let cg = context.cgContext
        cg.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 190, yRadius: 190)
        cg.saveGState()
        cg.setShadow(offset: CGSize(width: 0, height: -10), blur: 18, color: NSColor.black.withAlphaComponent(0.25).cgColor)
        NSColor.systemBlue.setFill()
        tile.fill()
        cg.restoreGState()
        NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.80, blue: 0.95, alpha: 1),
                            NSColor(srgbRed: 0.05, green: 0.44, blue: 0.98, alpha: 1),
                            NSColor(srgbRed: 0.08, green: 0.21, blue: 0.78, alpha: 1)])!.draw(in: tile, angle: -65)
        cg.translateBy(x: 512, y: 512)
        NSColor.white.setFill()
        let blade = NSBezierPath()
        blade.move(to: NSPoint(x: -45, y: 98))
        blade.curve(to: NSPoint(x: -140, y: 258), controlPoint1: NSPoint(x: -46, y: 184), controlPoint2: NSPoint(x: -177, y: 188))
        blade.curve(to: NSPoint(x: 74, y: 282), controlPoint1: NSPoint(x: -110, y: 315), controlPoint2: NSPoint(x: 47, y: 335))
        blade.curve(to: NSPoint(x: 27, y: 93), controlPoint1: NSPoint(x: 99, y: 231), controlPoint2: NSPoint(x: 77, y: 141))
        blade.curve(to: NSPoint(x: -45, y: 98), controlPoint1: NSPoint(x: 11, y: 81), controlPoint2: NSPoint(x: -31, y: 78))
        for _ in 0..<6 {
            blade.fill()
            cg.rotate(by: .pi / 3)
        }
        NSBezierPath(ovalIn: NSRect(x: -60, y: -60, width: 120, height: 120)).fill()
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
    }
}
