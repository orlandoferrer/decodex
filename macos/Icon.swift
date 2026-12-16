import AppKit

@main
struct Icon {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        for size in [16, 32, 128, 256, 512] {
            for scale in 1...2 {
                let pixels = size * scale
                let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
                let factor = CGFloat(pixels) / 100
                NSGraphicsContext.current!.cgContext.scaleBy(x: factor, y: factor)
                let square = NSBezierPath(roundedRect: NSRect(x: 9, y: 9, width: 82, height: 82), xRadius: 19, yRadius: 19)
                NSGradient(starting: NSColor(srgbRed: 0.28, green: 0.73, blue: 1, alpha: 1),
                           ending: NSColor(srgbRed: 0.04, green: 0.26, blue: 0.90, alpha: 1))!
                    .draw(in: square, angle: -62)
                let shield = NSBezierPath()
                shield.move(to: NSPoint(x: 50, y: 76))
                shield.curve(to: NSPoint(x: 72, y: 68), controlPoint1: NSPoint(x: 57, y: 72), controlPoint2: NSPoint(x: 64, y: 69))
                shield.line(to: NSPoint(x: 72, y: 54))
                shield.curve(to: NSPoint(x: 50, y: 24), controlPoint1: NSPoint(x: 72, y: 41), controlPoint2: NSPoint(x: 65, y: 32))
                shield.curve(to: NSPoint(x: 28, y: 54), controlPoint1: NSPoint(x: 35, y: 32), controlPoint2: NSPoint(x: 28, y: 41))
                shield.line(to: NSPoint(x: 28, y: 68))
                shield.curve(to: NSPoint(x: 50, y: 76), controlPoint1: NSPoint(x: 36, y: 69), controlPoint2: NSPoint(x: 43, y: 72))
                shield.close()
                NSColor.white.withAlphaComponent(0.15).setFill()
                shield.fill()
                NSColor.white.set()
                shield.lineWidth = 3.5
                shield.lineJoinStyle = .round
                shield.stroke()
                NSBezierPath(ovalIn: NSRect(x: 43, y: 47, width: 14, height: 14)).fill()
                let key = NSBezierPath()
                key.move(to: NSPoint(x: 50, y: 59))
                key.line(to: NSPoint(x: 55, y: 38))
                key.line(to: NSPoint(x: 45, y: 38))
                key.fill()
                NSGraphicsContext.restoreGraphicsState()
                let suffix = scale == 2 ? "@2x" : ""
                try bitmap.representation(using: .png, properties: [:])!
                    .write(to: folder.appendingPathComponent("icon_\(size)x\(size)\(suffix).png"))
            }
        }
    }
}
