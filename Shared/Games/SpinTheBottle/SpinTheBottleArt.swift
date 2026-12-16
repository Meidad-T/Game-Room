import UIKit

/// Spin the Bottle art, all drawn in code (docs/DESIGN.md "Dusk & calm" + Daylight): a flat sea-glass bottle
/// (translucent, one soft shade, no gloss), a flat table disc with one warm glow, seat colours, intro glyphs, icon.
enum SpinTheBottleArt {
    // MARK: Colours

    /// 12 seat colours, warm/cool alternating. A player keeps their index for the whole game.
    static let duskSeats: [UInt32] = [0xFF8A6B, 0x7CC6FF, 0xFFD27A, 0x7FE0C2, 0xFF6F86, 0xB9A3FF,
                                      0x8BE04E, 0xFFB37A, 0x5FD3E0, 0xFF8FD0, 0x9FB4FF, 0xE6C79C]
    static let daySeats: [UInt32] = [0xFF6B4A, 0x2F8CFF, 0xFFB020, 0x30C48D, 0xFF3B5C, 0x8E6CF0,
                                     0x4CB944, 0xFF8A3D, 0x1FB3C4, 0xF05CB5, 0x5C7CFA, 0xC9A36B]

    static func seatColor(_ index: Int) -> UIColor {
        let list = Theme.isDay ? daySeats : duskSeats
        return UIColor(hex: list[((index % list.count) + list.count) % list.count])
    }

    /// Seat colour for text on the background (Daylight darkens a touch so light colours stay readable).
    static func seatText(_ index: Int) -> UIColor {
        Theme.isDay ? seatColor(index).shade(-0.22) : seatColor(index).shade(0.12)
    }

    static var glass: UIColor { Theme.pick(UIColor(hex: 0x7BD3B4), UIColor(hex: 0x4FB592)) }
    static let accent: UInt32 = 0x45C49F
    /// Truth = cool, dare = warm.
    static var truthColor: UIColor { Theme.P.sky }
    static var dareColor: UIColor { Theme.P.coral }
    static func color(_ kind: SpinTheBottleKind) -> UIColor { kind == .truth ? truthColor : dareColor }

    // MARK: Bottle

    /// Outline of a bottle lying along +x: base at `base.x`, neck tip at `base.x + length`, centred on `base.y`.
    static func bottlePath(base: CGPoint, length L: CGFloat, width W: CGFloat) -> CGPath {
        let x0 = base.x, cy = base.y, h = W / 2, n = 0.17 * W, r = 0.32 * W
        let p = CGMutablePath()
        p.move(to: CGPoint(x: x0 + r, y: cy - h))
        p.addLine(to: CGPoint(x: x0 + 0.56 * L, y: cy - h))
        p.addCurve(to: CGPoint(x: x0 + 0.72 * L, y: cy - n), control1: CGPoint(x: x0 + 0.66 * L, y: cy - h),
                   control2: CGPoint(x: x0 + 0.65 * L, y: cy - n))
        p.addLine(to: CGPoint(x: x0 + 0.955 * L, y: cy - n))
        p.addLine(to: CGPoint(x: x0 + 0.955 * L, y: cy + n))
        p.addLine(to: CGPoint(x: x0 + 0.72 * L, y: cy + n))
        p.addCurve(to: CGPoint(x: x0 + 0.56 * L, y: cy + h), control1: CGPoint(x: x0 + 0.65 * L, y: cy + n),
                   control2: CGPoint(x: x0 + 0.66 * L, y: cy + h))
        p.addLine(to: CGPoint(x: x0 + r, y: cy + h))
        p.addArc(tangent1End: CGPoint(x: x0, y: cy + h), tangent2End: CGPoint(x: x0, y: cy), radius: r)
        p.addArc(tangent1End: CGPoint(x: x0, y: cy - h), tangent2End: CGPoint(x: x0 + r, y: cy - h), radius: r)
        p.closeSubpath()
        return p
    }

    /// The lip ring at the neck tip.
    static func lipRect(base: CGPoint, length L: CGFloat, width W: CGFloat) -> CGRect {
        CGRect(x: base.x + 0.935 * L, y: base.y - 0.21 * W, width: 0.065 * L, height: 0.42 * W)
    }

    /// Draws the bottle (neck along +x). Translucent sea glass: one group alpha so the shade band and the body
    /// read as one flat piece of glass; the paper label sits on top, opaque.
    static func drawBottle(_ ctx: CGContext, base: CGPoint, length L: CGFloat, width W: CGFloat,
                           alpha: CGFloat? = nil, label: Bool = true, day: Bool = Theme.isDay) {
        let body = bottlePath(base: base, length: L, width: W)
        let lip = UIBezierPath(roundedRect: lipRect(base: base, length: L, width: W), cornerRadius: 0.05 * W).cgPath
        let fill = day ? UIColor(hex: 0x4FB592) : UIColor(hex: 0x7BD3B4)
        let cream = day ? UIColor(hex: 0xFFF6E6) : UIColor(hex: 0xF2E4CC)
        ctx.saveGState()
        ctx.setAlpha(alpha ?? (day ? 0.66 : 0.58))
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.addPath(body)
        ctx.setFillColor(fill.cgColor)
        ctx.fillPath()
        // One soft shade: the lower 28% of the width.
        ctx.saveGState()
        ctx.addPath(body)
        ctx.clip()
        ctx.setFillColor(fill.shade(-0.2).cgColor)
        ctx.fill(CGRect(x: base.x - 1, y: base.y + W / 2 - 0.28 * W, width: L + 2, height: 0.28 * W + 1))
        // A faint thin streak along the body (light through glass, not a gloss blob).
        ctx.setFillColor(fill.shade(0.32).cgColor)
        let streak = CGRect(x: base.x + 0.08 * L, y: base.y - W / 2 + 0.16 * W, width: 0.44 * L, height: 0.075 * W)
        ctx.addPath(UIBezierPath(roundedRect: streak, cornerRadius: streak.height / 2).cgPath)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(lip)
        ctx.setFillColor(fill.shade(-0.26).cgColor)
        ctx.fillPath()
        ctx.endTransparencyLayer()
        ctx.restoreGState()
        // Edge.
        ctx.saveGState()
        ctx.addPath(body)
        ctx.setStrokeColor(fill.shade(-0.38).withAlphaComponent(day ? 0.6 : 0.75).cgColor)
        ctx.setLineWidth(max(1, W * 0.024))
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
        guard label else { return }
        // Plain cream label band with one small accent dot.
        ctx.saveGState()
        ctx.addPath(body)
        ctx.clip()
        let band = CGRect(x: base.x + 0.18 * L, y: base.y - W / 2 - 1, width: 0.22 * L, height: W + 2)
        ctx.setFillColor(cream.withAlphaComponent(0.96).cgColor)
        ctx.fill(band)
        ctx.setFillColor(cream.shade(-0.1).cgColor)
        ctx.fill(CGRect(x: band.minX, y: base.y + W / 2 - 0.28 * W, width: band.width, height: 0.28 * W + 1))
        let dot = 0.16 * W
        ctx.setFillColor((day ? Theme.Day.coral : Theme.Dusk.coral).cgColor)
        ctx.fillEllipse(in: CGRect(x: band.midX - dot / 2, y: base.y - dot / 2 - 0.04 * W, width: dot, height: dot))
        ctx.restoreGState()
    }

    private static let cache = NSCache<NSString, UIImage>()

    private static func cached(_ key: String, size: CGSize, _ draw: (CGContext, CGRect) -> Void) -> UIImage {
        let k = "\(Theme.mode.rawValue)|\(key)|\(Int(size.width * 10))x\(Int(size.height * 10))" as NSString
        if let i = cache.object(forKey: k) { return i }
        let img = GameArt.image(size: size, draw)
        cache.setObject(img, forKey: k)
        return img
    }

    /// Padding around the bottle inside its image.
    static let bottlePad: CGFloat = 3

    /// The bottle image, neck pointing right. The pivot sits at `pivot` (fraction of the image width).
    static func bottleImage(length L: CGFloat, width W: CGFloat) -> (image: UIImage, pivot: CGPoint) {
        let size = CGSize(width: L + bottlePad * 2, height: W + bottlePad * 2)
        let img = cached("bottle", size: size) { ctx, rect in
            drawBottle(ctx, base: CGPoint(x: bottlePad, y: rect.midY), length: L, width: W)
        }
        let pivot = CGPoint(x: (bottlePad + SpinTheBottleSpin.Layout.pivot * L) / size.width, y: 0.5)
        return (img, pivot)
    }

    // MARK: Table

    static var tableEdge: UIColor { Theme.pick(UIColor(hex: 0x1B1738), UIColor(hex: 0xE2CFB2)) }

    /// The table seen from above: a flat disc, a slightly darker rim, one warm lamp glow, a faint seat ring.
    static func tableImage(diameter d: CGFloat, ringRadius: CGFloat) -> UIImage {
        cached("table|\(Int(ringRadius * 10))", size: CGSize(width: d, height: d)) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let day = Theme.isDay
            ctx.setFillColor(tableEdge.cgColor)
            ctx.fillEllipse(in: rect)
            let top = rect.insetBy(dx: 5, dy: 5)
            ctx.saveGState()
            ctx.addEllipse(in: top)
            ctx.clip()
            if day {
                GameArt.radialGradient(ctx, center: c, radius: top.width / 2,
                                       colors: [UIColor(hex: 0xF6EEE2), UIColor(hex: 0xF0E3CF), UIColor(hex: 0xE9D9BF)],
                                       locations: [0, 0.6, 1])
                FlatArt.glow(ctx, center: c, radius: top.width * 0.42, color: UIColor(hex: 0xFFF7EA), strength: 0.7)
            } else {
                ctx.setFillColor(UIColor(hex: 0x241F47).cgColor)
                ctx.fill(top)
                FlatArt.glow(ctx, center: c, radius: top.width * 0.5, color: Theme.Dusk.glow, strength: 0.17)
            }
            ctx.restoreGState()
            // Hairlines: the rim and the seat ring.
            ctx.setLineWidth(1)
            ctx.setStrokeColor((day ? UIColor(white: 0, alpha: 0.06) : UIColor(white: 1, alpha: 0.1)).cgColor)
            ctx.strokeEllipse(in: top.insetBy(dx: 0.5, dy: 0.5))
            ctx.setStrokeColor((day ? UIColor(white: 0, alpha: 0.05) : UIColor(white: 1, alpha: 0.06)).cgColor)
            ctx.strokeEllipse(in: CGRect(x: c.x - ringRadius, y: c.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
        }
    }

    // MARK: Intro glyphs (flat, 2–3 colours, on a 40 pt glass tile)

    enum Glyph: CaseIterable { case phone, cards, pass, spin }

    static func glyph(_ g: Glyph, side: CGFloat) -> UIImage {
        cached("glyph-\(g)", size: CGSize(width: side, height: side)) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY), s = side
            let ink = Theme.pick(UIColor(white: 1, alpha: 0.92), Theme.Day.ink.withAlphaComponent(0.82))
            switch g {
            case .phone:
                // A phone with friends (dots) around it.
                for i in 0..<5 {
                    let a = -Double.pi / 2 + Double(i) * 2 * .pi / 5
                    let p = CGPoint(x: c.x + CGFloat(cos(a)) * s * 0.36, y: c.y + CGFloat(sin(a)) * s * 0.36)
                    let r = s * 0.07
                    ctx.setFillColor(seatColor(i).cgColor)
                    ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                }
                let phone = CGRect(x: c.x - s * 0.12, y: c.y - s * 0.19, width: s * 0.24, height: s * 0.38)
                ctx.addPath(UIBezierPath(roundedRect: phone, cornerRadius: s * 0.06).cgPath)
                ctx.setFillColor(ink.cgColor)
                ctx.fillPath()
                ctx.setFillColor(glass.withAlphaComponent(0.9).cgColor)
                let screen = phone.insetBy(dx: s * 0.03, dy: s * 0.045)
                ctx.addPath(UIBezierPath(roundedRect: screen, cornerRadius: s * 0.03).cgPath)
                ctx.fillPath()
            case .cards:
                for (i, (color, angle, dx)) in [(truthColor, -0.2, -0.08), (dareColor, 0.16, 0.08)].enumerated() {
                    ctx.saveGState()
                    ctx.translateBy(x: c.x + s * CGFloat(dx), y: c.y + s * (i == 0 ? 0.02 : -0.02))
                    ctx.rotate(by: CGFloat(angle))
                    let card = CGRect(x: -s * 0.15, y: -s * 0.21, width: s * 0.3, height: s * 0.42)
                    ctx.addPath(UIBezierPath(roundedRect: card, cornerRadius: s * 0.05).cgPath)
                    ctx.setFillColor(color.cgColor)
                    ctx.fillPath()
                    ctx.setFillColor(UIColor(white: 1, alpha: Theme.pick(0.7, 0.85)).cgColor)
                    for line in 0..<2 {
                        let l = CGRect(x: -s * 0.09, y: -s * 0.08 + CGFloat(line) * s * 0.09, width: s * (line == 0 ? 0.18 : 0.12), height: s * 0.035)
                        ctx.addPath(UIBezierPath(roundedRect: l, cornerRadius: l.height / 2).cgPath)
                        ctx.fillPath()
                    }
                    ctx.restoreGState()
                }
            case .pass:
                // A curved arrow going round to the left (clockwise on screen from the bottom).
                let r = s * 0.27
                ctx.setLineWidth(s * 0.075)
                ctx.setLineCap(.round)
                ctx.setStrokeColor(Theme.P.mint.cgColor)
                let start = CGFloat.pi * 0.35, end = CGFloat.pi * 1.55
                ctx.addArc(center: c, radius: r, startAngle: start, endAngle: end, clockwise: false)
                ctx.strokePath()
                let tip = CGPoint(x: c.x + cos(end) * r, y: c.y + sin(end) * r)
                let dir = CGPoint(x: -sin(end), y: cos(end))
                let back = CGPoint(x: -dir.x, y: -dir.y), side = CGPoint(x: -dir.y, y: dir.x)
                let head = s * 0.13
                ctx.setFillColor(Theme.P.mint.cgColor)
                ctx.move(to: CGPoint(x: tip.x + dir.x * head * 0.7, y: tip.y + dir.y * head * 0.7))
                ctx.addLine(to: CGPoint(x: tip.x + back.x * head * 0.5 + side.x * head * 0.75, y: tip.y + back.y * head * 0.5 + side.y * head * 0.75))
                ctx.addLine(to: CGPoint(x: tip.x + back.x * head * 0.5 - side.x * head * 0.75, y: tip.y + back.y * head * 0.5 - side.y * head * 0.75))
                ctx.closePath()
                ctx.fillPath()
                let r2 = s * 0.075
                ctx.setFillColor(ink.cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - r2, y: c.y - r2, width: r2 * 2, height: r2 * 2))
            case .spin:
                // A small bottle on a slant with a motion arc behind its base.
                ctx.setLineWidth(s * 0.05)
                ctx.setLineCap(.round)
                ctx.setStrokeColor(Theme.P.gold.cgColor)
                ctx.addArc(center: c, radius: s * 0.36, startAngle: .pi * 0.62, endAngle: .pi * 1.05, clockwise: false)
                ctx.strokePath()
                ctx.setStrokeColor(Theme.P.gold.withAlphaComponent(0.55).cgColor)
                ctx.addArc(center: c, radius: s * 0.36, startAngle: .pi * 1.62, endAngle: .pi * 2.0, clockwise: false)
                ctx.strokePath()
                ctx.saveGState()
                ctx.translateBy(x: c.x, y: c.y)
                ctx.rotate(by: -.pi / 4)
                let L = s * 0.62
                drawBottle(ctx, base: CGPoint(x: -L * SpinTheBottleSpin.Layout.pivot, y: 0), length: L, width: L * 0.3,
                           alpha: 0.95, label: false)
                ctx.restoreGState()
            }
        }
    }

    // MARK: Icon

    /// Dusk tile, a faint seat ring with three seat dots and a diagonal sea-glass bottle (neck up-right).
    static func drawIcon(_ ctx: CGContext, _ rect: CGRect) {
        GameArt.duskTile(ctx, rect, glow: 0.34)
        let c = CGPoint(x: rect.midX, y: rect.midY + rect.height * 0.02), s = rect.width
        FlatArt.glow(ctx, center: c, radius: s * 0.5, color: UIColor(hex: accent), strength: 0.22)
        let ring = s * 0.36
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.12).cgColor)
        ctx.setLineWidth(max(1, s * 0.012))
        ctx.strokeEllipse(in: CGRect(x: c.x - ring, y: c.y - ring, width: ring * 2, height: ring * 2))
        let dots: [(UInt32, Double)] = [(0xFF8A6B, Double.pi * 0.78), (0x7CC6FF, Double.pi * 1.32), (0xFFD27A, Double.pi * 0.2)]
        for (hex, a) in dots {
            let p = CGPoint(x: c.x + CGFloat(cos(a)) * ring, y: c.y + CGFloat(sin(a)) * ring)
            let r = s * 0.065
            ctx.setFillColor(UIColor(hex: hex).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: -.pi / 4)
        let L = s * 0.62
        // The icon always sits on the dusk tile: Dusk glass in both looks.
        drawBottle(ctx, base: CGPoint(x: -L * SpinTheBottleSpin.Layout.pivot, y: 0), length: L, width: L * 0.28,
                   alpha: 0.92, day: false)
        ctx.restoreGState()
    }
}
