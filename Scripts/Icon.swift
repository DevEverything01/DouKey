import AppKit

// Draw all icon sizes locally. No vendor logos or downloaded assets.
let output = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for side in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = side * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: n * 4, bitsPerPixel: 32)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        let c = context.cgContext
        c.scaleBy(x: CGFloat(n)/100, y: CGFloat(n)/100)
        let plate = NSBezierPath(roundedRect: NSRect(x: 7, y: 7, width: 86, height: 86), xRadius: 20, yRadius: 20)
        NSGradient(starting: NSColor(srgbRed: 0.06, green: 0.09, blue: 0.17, alpha: 1),
                   ending: NSColor(srgbRed: 0.09, green: 0.24, blue: 0.31, alpha: 1))!
            .draw(in: plate, angle: 90)
        c.setLineCap(.round)
        c.setLineWidth(6.5)
        for (i, h) in [10.0, 25, 43, 25, 10].enumerated() {
            let x = CGFloat(28 + i * 11)
            let extent = CGFloat(h) / 2
            c.setStrokeColor((i == 2 ? NSColor.white : NSColor(srgbRed: 0.39, green: 0.96, blue: 0.80, alpha: 1)).cgColor)
            c.move(to: CGPoint(x: x, y: 52 - extent))
            c.addLine(to: CGPoint(x: x, y: 52 + extent))
            c.strokePath()
        }
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 1 ? "" : "@2x"
        try bitmap.representation(using: .png, properties: [:])!.write(
            to: output.appendingPathComponent("icon_\(side)x\(side)\(suffix).png"))
    }
}
