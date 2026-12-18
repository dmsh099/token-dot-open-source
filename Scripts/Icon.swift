import AppKit
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        ctx.scaleBy(x: CGFloat(px)/1024, y: CGFloat(px)/1024)
        ctx.setShadow(offset: CGSize(width: 0, height: -15), blur: 32, color: NSColor.black.withAlphaComponent(0.25).cgColor)
        let square = CGPath(roundedRect: CGRect(x: 95, y: 95, width: 834, height: 834), cornerWidth: 192, cornerHeight: 192, transform: nil)
        ctx.addPath(square)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0)
        ctx.addPath(square)
        ctx.clip()
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(srgbRed: 0.03, green: 0.03, blue: 0.04, alpha: 1).cgColor,
            NSColor(srgbRed: 0.15, green: 0.15, blue: 0.18, alpha: 1).cgColor] as CFArray, locations: nil)!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 350, y: 960), options: [.drawsAfterEndLocation])
        ctx.setLineCap(.round)
        ctx.setLineWidth(64)
        let colors = [0xB591FF, 0xFF687E, 0x45FFD5]
        for (i, hex) in colors.enumerated() {
            let c = NSColor(srgbRed: CGFloat(hex>>16)/255, green: CGFloat((hex>>8)&255)/255, blue: CGFloat(hex&255)/255, alpha: 1)
            let step = CGFloat.pi * 2 / CGFloat(colors.count)
            let a = CGFloat(i)*step
            ctx.setStrokeColor(c.cgColor)
            ctx.addArc(center: CGPoint(x: 512, y: 512), radius: 256, startAngle: a+0.23, endAngle: a + step - 0.23, clockwise: false)
            ctx.strokePath()
        }
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: 437, y: 437, width: 150, height: 150))
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try rep.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(name))
    }
}
