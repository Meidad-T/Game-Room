import UIKit

/// CoreGraphics art for Darts (first pass; the art stage refines it).
/// All functions draw in UIKit coordinates (origin top-left, y down).
enum DartsArt {
    static let red = UIColor(hex: 0xE0283A)
    static let green = UIColor(hex: 0x17A35A)
    static let dark = UIColor(hex: 0x1C1A1A)
    static let cream = UIColor(hex: 0xF2E3C4)
    static let band = UIColor(hex: 0x141213)
    static let wire = UIColor(hex: 0xC9CED6)

    /// Angle in CG (y-down) space for "clockwise from up" angle `theta`.
    @inline(__always) static func cgAngle(_ theta: CGFloat) -> CGFloat { theta - .pi / 2 }

    private static func ringWedge(_ ctx: CGContext, c: CGPoint, r0: CGFloat, r1: CGFloat, a0: CGFloat, a1: CGFloat) {
        let p = CGMutablePath()
        p.addArc(center: c, radius: r1, startAngle: cgAngle(a0), endAngle: cgAngle(a1), clockwise: false)
        p.addArc(center: c, radius: r0, startAngle: cgAngle(a1), endAngle: cgAngle(a0), clockwise: true)
        p.closeSubpath()
        ctx.addPath(p)
        ctx.fillPath()
    }

    /// Draws the full board. `radius` = outer edge of the double ring (1000 board units).
    /// `numbers` draws the number band (out to DartsPhysics.boardEdge).
    static func drawBoard(_ ctx: CGContext, center c: CGPoint, radius R: CGFloat, numbers: Bool = true, wires: Bool = true) {
        let P = DartsPhysics.self
        let u = R / CGFloat(P.unitsPerRadius)
        let edge = CGFloat(P.boardEdge) * u
        ctx.saveGState()
        // Number band + rim.
        if numbers {
            ctx.setShadow(offset: CGSize(width: 0, height: edge * 0.04), blur: edge * 0.08, color: UIColor(white: 0, alpha: 0.6).cgColor)
            ctx.setFillColor(band.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - edge, y: c.y - edge, width: edge * 2, height: edge * 2))
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.10).cgColor)
            ctx.setLineWidth(max(1, edge * 0.012))
            ctx.strokeEllipse(in: CGRect(x: c.x - edge, y: c.y - edge, width: edge * 2, height: edge * 2).insetBy(dx: edge * 0.01, dy: edge * 0.01))
        }
        let w = CGFloat.pi * 2 / 20
        let rings: [(CGFloat, CGFloat, Bool)] = [
            (CGFloat(P.doubleInner) * u, CGFloat(P.doubleOuter) * u, true),
            (CGFloat(P.trebleOuter) * u, CGFloat(P.doubleInner) * u, false),
            (CGFloat(P.trebleInner) * u, CGFloat(P.trebleOuter) * u, true),
            (CGFloat(P.outerBullRadius) * u, CGFloat(P.trebleInner) * u, false),
        ]
        for i in 0..<20 {
            let a0 = CGFloat(i) * w - w / 2, a1 = a0 + w
            let even = i % 2 == 0
            for (r0, r1, scoring) in rings {
                let col: UIColor = scoring ? (even ? red : green) : (even ? dark : cream)
                ctx.setFillColor(col.cgColor)
                ringWedge(ctx, c: c, r0: r0, r1: r1, a0: a0, a1: a1)
            }
        }
        let ob = CGFloat(P.outerBullRadius) * u, ib = CGFloat(P.bullRadius) * u
        ctx.setFillColor(green.cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - ob, y: c.y - ob, width: ob * 2, height: ob * 2))
        ctx.setFillColor(red.cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - ib, y: c.y - ib, width: ib * 2, height: ib * 2))

        if wires {
            ctx.setStrokeColor(wire.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(max(0.6, R * 0.006))
            for r in [P.doubleOuter, P.doubleInner, P.trebleOuter, P.trebleInner, P.outerBullRadius, P.bullRadius] {
                let rr = CGFloat(r) * u
                ctx.strokeEllipse(in: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2))
            }
            for i in 0..<20 {
                let a = cgAngle(CGFloat(i) * w - w / 2)
                ctx.move(to: CGPoint(x: c.x + cos(a) * ob, y: c.y + sin(a) * ob))
                ctx.addLine(to: CGPoint(x: c.x + cos(a) * R, y: c.y + sin(a) * R))
            }
            ctx.strokePath()
        }
        if numbers {
            let font = Theme.font(max(6, R * 0.13), .heavy)
            let rn = (CGFloat(P.doubleOuter) * u + edge) / 2
            for (i, n) in P.segments.enumerated() {
                let a = cgAngle(CGFloat(i) * w)
                GameArt.drawText("\(n)", font: font, color: .white,
                                 center: CGPoint(x: c.x + cos(a) * rn, y: c.y + sin(a) * rn), in: ctx, shadow: false)
            }
        }
        ctx.restoreGState()
    }

    /// A dart seen roughly from behind/above, tip at the TOP-CENTER of `rect`, flights at the bottom.
    static func drawDart(_ ctx: CGContext, rect: CGRect, color: UIColor) {
        let w = rect.width, h = rect.height, cx = rect.midX
        // Flights.
        let fl = UIBezierPath()
        fl.move(to: CGPoint(x: cx, y: rect.minY + h * 0.62))
        fl.addLine(to: CGPoint(x: cx - w * 0.48, y: rect.minY + h * 0.92))
        fl.addLine(to: CGPoint(x: cx - w * 0.36, y: rect.maxY))
        fl.addLine(to: CGPoint(x: cx, y: rect.minY + h * 0.9))
        fl.addLine(to: CGPoint(x: cx + w * 0.36, y: rect.maxY))
        fl.addLine(to: CGPoint(x: cx + w * 0.48, y: rect.minY + h * 0.92))
        fl.close()
        ctx.saveGState()
        ctx.addPath(fl.cgPath)
        ctx.clip()
        GameArt.linearGradient(ctx, in: rect, colors: [color.shade(0.3), color, color.shade(-0.35)],
                               start: CGPoint(x: rect.minX, y: 0), end: CGPoint(x: rect.maxX, y: 0))
        ctx.restoreGState()
        ctx.setStrokeColor(color.shade(-0.5).cgColor)
        ctx.setLineWidth(max(0.5, w * 0.03))
        ctx.addPath(fl.cgPath)
        ctx.strokePath()
        // Shaft + barrel + point.
        let bw = w * 0.16
        ctx.setFillColor(UIColor(white: 0.15, alpha: 1).cgColor)
        ctx.fill(CGRect(x: cx - bw * 0.3, y: rect.minY + h * 0.5, width: bw * 0.6, height: h * 0.4))
        let barrel = CGRect(x: cx - bw / 2, y: rect.minY + h * 0.18, width: bw, height: h * 0.34)
        ctx.saveGState()
        ctx.addPath(UIBezierPath(roundedRect: barrel, cornerRadius: bw * 0.4).cgPath)
        ctx.clip()
        GameArt.linearGradient(ctx, in: barrel, colors: [UIColor(white: 0.55, alpha: 1), UIColor(white: 0.95, alpha: 1), UIColor(white: 0.45, alpha: 1)],
                               start: CGPoint(x: barrel.minX, y: 0), end: CGPoint(x: barrel.maxX, y: 0))
        ctx.setStrokeColor(UIColor(white: 0.3, alpha: 0.6).cgColor)
        ctx.setLineWidth(max(0.5, h * 0.006))
        var y = barrel.minY + h * 0.03
        while y < barrel.maxY { ctx.move(to: CGPoint(x: barrel.minX, y: y)); ctx.addLine(to: CGPoint(x: barrel.maxX, y: y)); y += h * 0.035 }
        ctx.strokePath()
        ctx.restoreGState()
        ctx.setFillColor(UIColor(white: 0.8, alpha: 1).cgColor)
        ctx.move(to: CGPoint(x: cx - bw * 0.22, y: barrel.minY))
        ctx.addLine(to: CGPoint(x: cx, y: rect.minY))
        ctx.addLine(to: CGPoint(x: cx + bw * 0.22, y: barrel.minY))
        ctx.fillPath()
    }
}
