import AppKit

// Render the vector play mark at each required macOS icon size.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let size = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        let factor = CGFloat(size) / 1024
        NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
        let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 195, yRadius: 195)
        NSGradient(colors: [NSColor(srgbRed: 1, green: 0.58, blue: 0.26, alpha: 1),
                            NSColor(srgbRed: 1, green: 0.34, blue: 0.28, alpha: 1),
                            NSColor(srgbRed: 0.84, green: 0.16, blue: 0.39, alpha: 1)])!.draw(in: body, angle: -60)
        let play = NSBezierPath()
        play.move(to: NSPoint(x: 375, y: 703))
        play.line(to: NSPoint(x: 375, y: 321))
        play.curve(to: NSPoint(x: 454, y: 280), controlPoint1: NSPoint(x: 375, y: 274), controlPoint2: NSPoint(x: 413, y: 255))
        play.line(to: NSPoint(x: 760, y: 467))
        play.curve(to: NSPoint(x: 760, y: 557), controlPoint1: NSPoint(x: 800, y: 491), controlPoint2: NSPoint(x: 800, y: 533))
        play.line(to: NSPoint(x: 454, y: 744))
        play.curve(to: NSPoint(x: 375, y: 703), controlPoint1: NSPoint(x: 413, y: 769), controlPoint2: NSPoint(x: 375, y: 750))
        NSColor.white.setFill()
        play.fill()
        NSColor.white.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: NSRect(x: 254, y: 371, width: 63, height: 282), xRadius: 31, yRadius: 31).fill()
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: filename))
    }
}
