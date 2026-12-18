import AppKit

extension Logo {
    var color: NSColor {
        switch self {
        case .codex: return NSColor(srgbRed: 0.72, green: 0.56, blue: 1, alpha: 1)
        case .claude: return NSColor(srgbRed: 1, green: 0.41, blue: 0.49, alpha: 1)
        case .antigravity: return NSColor(srgbRed: 0.27, green: 1, blue: 0.83, alpha: 1)
        }
    }

    // All three marks use the same 24-point coordinate space, centered at zero.
    func draw(in ctx: CGContext, at center: CGPoint, size: CGFloat, tint: NSColor = .white) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: size/24, y: size/24)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setStrokeColor(tint.cgColor)
        ctx.setFillColor(tint.cgColor)
        switch self {
        case .codex:
            ctx.setLineWidth(1.85)
            ctx.move(to: CGPoint(x: -6, y: 8))
            ctx.addCurve(to: CGPoint(x: -8, y: -4.1), control1: CGPoint(x: -13, y: 7.5), control2: CGPoint(x: -13, y: -2.8))
            ctx.addCurve(to: CGPoint(x: 7.8, y: -4.1), control1: CGPoint(x: -5.6, y: -11.1), control2: CGPoint(x: 5.7, y: -11.1))
            ctx.addCurve(to: CGPoint(x: 6, y: 8), control1: CGPoint(x: 13, y: -2.9), control2: CGPoint(x: 13, y: 7.4))
            ctx.closePath()
            ctx.move(to: CGPoint(x: -5.2, y: -2.8))
            ctx.addLine(to: CGPoint(x: -2.1, y: 0.3))
            ctx.addLine(to: CGPoint(x: -5.2, y: 3.3))
            ctx.move(to: CGPoint(x: 0.7, y: 3.3))
            ctx.addLine(to: CGPoint(x: 5.5, y: 3.3))
            ctx.strokePath()
        case .claude:
            let lengths: [CGFloat] = [11.5, 10.4, 11.2, 9.3, 10.7, 11.4, 10.5, 10, 11.2, 11, 10.2, 10.8, 11, 9.4]
            ctx.rotate(by: 0.04)
            for (i, length) in lengths.enumerated() {
                let width: CGFloat = i % 3 == 0 ? 1.18 : (i % 2 == 0 ? 0.82 : 0.65)
                ctx.move(to: CGPoint(x: -1.14, y: 0))
                ctx.addLine(to: CGPoint(x: -width, y: -length+width))
                ctx.addQuadCurve(to: CGPoint(x: width, y: -length+width), control: CGPoint(x: 0, y: -length-0.8))
                ctx.addLine(to: CGPoint(x: 1.14, y: 0))
                ctx.fillPath()
                ctx.rotate(by: .pi/7)
            }
        case .antigravity:
            ctx.move(to: CGPoint(x: 0, y: -10.4))
            ctx.addCurve(to: CGPoint(x: 10.4, y: 8.4), control1: CGPoint(x: 6.4, y: -10.4), control2: CGPoint(x: 5.3, y: 3.4))
            ctx.addCurve(to: CGPoint(x: 9, y: 9.8), control1: CGPoint(x: 12.1, y: 10.1), control2: CGPoint(x: 10.3, y: 10.7))
            ctx.addCurve(to: CGPoint(x: 0, y: 0.7), control1: CGPoint(x: 4.2, y: 6.5), control2: CGPoint(x: 4.5, y: 0.7))
            ctx.addCurve(to: CGPoint(x: -9, y: 9.8), control1: CGPoint(x: -4.5, y: 0.7), control2: CGPoint(x: -4.2, y: 6.5))
            ctx.addCurve(to: CGPoint(x: -10.4, y: 8.4), control1: CGPoint(x: -10.3, y: 10.7), control2: CGPoint(x: -12.1, y: 10.1))
            ctx.addCurve(to: CGPoint(x: 0, y: -10.4), control1: CGPoint(x: -5.3, y: 3.4), control2: CGPoint(x: -6.4, y: -10.4))
            ctx.fillPath()
        }
    }

    func image(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            self.draw(in: NSGraphicsContext.current!.cgContext, at: CGPoint(x: rect.midX, y: rect.midY),
                      size: size, tint: self.color)
            return true
        }
    }
}

enum Geometry {
    static let rail: CGFloat = 70
    static let row: CGFloat = 106
    static let detail: CGFloat = 166
    static let settings: CGFloat = 360
    static let settingsHeight: CGFloat = 516
    static let gear: CGFloat = 54
    static let dot = CGSize(width: 14, height: 19)
    static let radius: CGFloat = 31

    // Trace the two halves in opposite directions. The side lobe merges with
    // the rail's top or bottom corner as it approaches the first or last row.
    static func silhouette(rect: CGRect, lobeWidth: CGFloat = 0, lobeY: CGFloat = 0) -> CGPath {
        let path = CGMutablePath()
        let x = rect.minX, edge = rect.maxX
        let r = min(radius, rect.width * 0.48, rect.height/2)
        let shoulder = min(radius, rect.width - r)
        let k = 0.55228475
        let w = max(0, lobeWidth)
        let top = max(rect.minY, min(lobeY - row/2, rect.maxY - row))
        let bottom = top + row
        func half(_ y: CGFloat, _ detailY: CGFloat, _ direction: CGFloat) -> CGMutablePath {
            let p = CGMutablePath()
            let s = direction
            p.move(to: CGPoint(x: edge, y: y - shoulder*s))
            p.addCurve(to: CGPoint(x: edge-shoulder, y: y),
                       control1: CGPoint(x: edge, y: y-shoulder*s*(1-k)),
                       control2: CGPoint(x: edge-shoulder*(1-k), y: y))
            let gap = max(0, (detailY-y)*s)
            var corner = r
            if w > 0 && gap > 0 {
                let bend = min(r, gap/2, w/2)
                corner = min(r, w-bend)
                let cap = min(r, gap-bend)
                p.addLine(to: CGPoint(x: x+cap, y: y))
                p.addCurve(to: CGPoint(x: x, y: y+cap*s),
                           control1: CGPoint(x: x+cap*(1-k), y: y),
                           control2: CGPoint(x: x, y: y+cap*s*(1-k)))
                p.addLine(to: CGPoint(x: x, y: detailY-bend*s))
                p.addCurve(to: CGPoint(x: x-bend, y: detailY),
                           control1: CGPoint(x: x, y: detailY-bend*s*(1-k)),
                           control2: CGPoint(x: x-bend*(1-k), y: detailY))
            }
            let left = x-w
            let end = w > 0 ? detailY : y
            p.addLine(to: CGPoint(x: left+corner, y: end))
            p.addCurve(to: CGPoint(x: left, y: end+corner*s),
                       control1: CGPoint(x: left+corner*(1-k), y: end),
                       control2: CGPoint(x: left, y: end+corner*s*(1-k)))
            return p
        }
        let a = half(rect.minY, top, 1)
        let b = half(rect.maxY, bottom, -1)
        path.addPath(a)
        let reversed = NSBezierPath(cgPath: b).reversed.cgPath
        reversed.applyWithBlock { element in
            let points = element.pointee.points
            switch element.pointee.type {
            case .moveToPoint, .addLineToPoint: path.addLine(to: points[0])
            case .addCurveToPoint: path.addCurve(to: points[2], control1: points[0], control2: points[1])
            default: break
            }
        }
        path.closeSubpath()
        return path
    }
}

func mix(_ a: CGFloat, _ b: CGFloat, _ value: CGFloat) -> CGFloat { a + (b-a)*value }
func unit(_ x: CGFloat) -> CGFloat { min(1, max(0, x)) }

struct Tween {
    var start: CGFloat
    var target: CGFloat
    var started = 0.0
    var duration = 0.0
    init(_ value: CGFloat) { start = value; target = value }
    func value(at time: Double) -> CGFloat {
        guard duration > 0 else { return target }
        let t = unit((time-started)/duration)
        return mix(start, target, 1 - pow(1-t, 3) * (1+2*t))
    }
    mutating func move(_ to: CGFloat, at time: Double, over seconds: Double) {
        guard target != to else { return }
        start = value(at: time)
        target = to
        started = time
        duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : seconds
    }
}

func drawText(_ string: String, in box: CGRect, size: CGFloat, color: NSColor = .white,
              center: Bool = false, weight: NSFont.Weight = .regular) {
    let text = string as NSString
    var attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                      .foregroundColor: color]
    var measured = text.size(withAttributes: attributes)
    if measured.width > box.width {
        attributes[.font] = NSFont.systemFont(ofSize: max(9, size*box.width/measured.width), weight: weight)
        measured = text.size(withAttributes: attributes)
    }
    let x = center ? box.midX - measured.width/2 : box.minX
    text.draw(at: CGPoint(x: x, y: box.midY-measured.height/2), withAttributes: attributes)
}

func drawRing(_ ctx: CGContext, account: Account, center: CGPoint, fraction: Double) {
    ctx.setStrokeColor(NSColor(white: 0.155, alpha: 1).cgColor)
    ctx.setLineWidth(5.8)
    ctx.strokeEllipse(in: CGRect(x: center.x-20.5, y: center.y-20.5, width: 41, height: 41))
    let fill = unit(account.ringFraction) * fraction
    if fill > 0 {
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineWidth(3.5)
        ctx.setStrokeColor(account.logo.color.cgColor)
        ctx.setShadow(offset: .zero, blur: 3, color: account.logo.color.withAlphaComponent(0.55).cgColor)
        ctx.addArc(center: center, radius: 20.5, startAngle: -.pi/2, endAngle: -.pi/2+2 * .pi * fill, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
    }
    account.logo.draw(in: ctx, at: center, size: 22)
}

func drawPin(_ ctx: CGContext, at p: CGPoint, tint: NSColor, filled: Bool) {
    ctx.saveGState()
    ctx.translateBy(x: p.x, y: p.y)
    ctx.setStrokeColor(tint.cgColor)
    ctx.setFillColor(tint.cgColor)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(1.05)
    ctx.move(to: CGPoint(x: -3.4, y: -5.6))
    ctx.addLine(to: CGPoint(x: 3.4, y: -5.6))
    ctx.addQuadCurve(to: CGPoint(x: 2, y: -3), control: CGPoint(x: 4.8, y: -3.6))
    ctx.addLine(to: CGPoint(x: 2.5, y: 0.4))
    ctx.addQuadCurve(to: CGPoint(x: 4.2, y: 2.7), control: CGPoint(x: 4.2, y: 1))
    ctx.addLine(to: CGPoint(x: -4.2, y: 2.7))
    ctx.addQuadCurve(to: CGPoint(x: -2.5, y: 0.4), control: CGPoint(x: -4.2, y: 1))
    ctx.addLine(to: CGPoint(x: -2, y: -3))
    ctx.addQuadCurve(to: CGPoint(x: -3.4, y: -5.6), control: CGPoint(x: -4.8, y: -3.6))
    ctx.closePath()
    ctx.drawPath(using: filled ? .fillStroke : .stroke)
    ctx.move(to: CGPoint(x: 0, y: 2.7))
    ctx.addLine(to: CGPoint(x: 0, y: 6.4))
    ctx.strokePath()
    ctx.restoreGState()
}

func drawGear(_ ctx: CGContext, at p: CGPoint) {
    ctx.saveGState()
    ctx.translateBy(x: p.x, y: p.y)
    ctx.setLineWidth(2.15)
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(NSColor.white.cgColor)
    func point(_ angle: CGFloat, _ radius: CGFloat) -> CGPoint {
        CGPoint(x: sin(angle) * radius, y: -cos(angle) * radius)
    }
    ctx.move(to: point(-0.18, 11.3))
    for i in 0..<6 {
        let a = CGFloat(i) * .pi/3
        ctx.addQuadCurve(to: point(a+0.18, 11.3), control: point(a, 12.6))
        ctx.addCurve(to: point(a + .pi/3 - 0.18, 11.3), control1: point(a+0.31, 7.1),
                     control2: point(a + .pi/3 - 0.31, 7.1))
    }
    ctx.closePath()
    ctx.strokePath()
    ctx.strokeEllipse(in: CGRect(x: -3.5, y: -3.5, width: 7, height: 7))
    ctx.restoreGState()
}
