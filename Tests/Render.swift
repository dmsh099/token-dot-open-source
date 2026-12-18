import AppKit

@MainActor func snapshot(_ file: String, widget: WidgetView, timestamp: Double, overlay: NSView? = nil) {
    let size = widget.bounds.size
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width)*2, pixelsHigh: Int(size.height)*2,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    bitmap.size = size
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: bitmap)!
    NSGraphicsContext.current = context
    let cg = context.cgContext
    cg.translateBy(x: 0, y: size.height)
    cg.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    widget.drawWidget(at: timestamp)
    if let overlay {
        let b = overlay.bitmapImageRepForCachingDisplay(in: overlay.bounds)!
        overlay.cacheDisplay(in: overlay.bounds, to: b)
        NSImage(cgImage: b.cgImage!, size: overlay.bounds.size)
            .draw(in: widget.settingsFrame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }
    cg.setBlendMode(.destinationOver)
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [NSColor(srgbRed: 0.02, green: 0.06, blue: 0.09, alpha: 1).cgColor,
                                       NSColor(srgbRed: 0.17, green: 0.35, blue: 0.36, alpha: 1).cgColor,
                                       NSColor(srgbRed: 0.05, green: 0.12, blue: 0.14, alpha: 1).cgColor] as CFArray,
                              locations: [0, 0.46, 0.7])!
    cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 320, y: 470), options: [.drawsAfterEndLocation])
    NSGraphicsContext.restoreGraphicsState()
    try! bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: file))
}
