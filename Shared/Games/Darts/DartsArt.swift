import UIKit

/// CoreGraphics art for Darts in the "Dusk & calm" style (docs/DESIGN.md): a calm dark plank wall lit by one
/// warm picture lamp, a flat matte board (cream / charcoal beds, rose / teal rings, thin spider, SF Pro numbers),
/// slim flat darts with seat-colored flights, SF Pro popups on glass chips.
/// All functions draw in UIKit coordinates (origin top-left, y down). Rendering only — nothing here
/// affects outcomes, so it may use any math.
enum DartsArt {
    // Board (matte, muted).
    static let cream = UIColor(hex: 0xE9DFCB)
    static let charcoal = UIColor(hex: 0x2B2837)
    static let rose = UIColor(hex: 0xD4677A)
    static let teal = UIColor(hex: 0x3E978F)
    static let band = UIColor(hex: 0x1D1B29)
    static let surround = UIColor(hex: 0x15131E)
    static let wire = UIColor(hex: 0xD7D3E3)
    // Wall + lamp.
    static let wallTop = UIColor(hex: 0x221D31)
    static let wallBottom = UIColor(hex: 0x15121F)
    static let lamp = Theme.Dusk.glow
    // Dart metal (two flat tones: lit side / shade side).
    static let steel = UIColor(hex: 0xC9CBD6)
    static let steelShade = UIColor(hex: 0x9093A6)
    static let shaft = UIColor(hex: 0x2E2C40)
    /// Radius of the board's surround on the wall, relative to the number band (`DartsPhysics.boardEdge`).
    static let surroundScale: CGFloat = 1.075

    /// Tiny deterministic PRNG for wall variation (so a texture always looks the same).
    struct Noise {
        var s: UInt64
        init(_ seed: UInt64) { s = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
        mutating func next() -> CGFloat {
            s = s &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat((s >> 33) & 0xFF_FFFF) / CGFloat(0xFF_FFFF)
        }
        mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * next() }
    }

    /// Angle in CG (y-down) space for "clockwise from up" angle `theta`.
    @inline(__always) static func cgAngle(_ theta: CGFloat) -> CGFloat { theta - .pi / 2 }

    private static func wedgePath(c: CGPoint, r0: CGFloat, r1: CGFloat, a0: CGFloat, a1: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.addArc(center: c, radius: r1, startAngle: cgAngle(a0), endAngle: cgAngle(a1), clockwise: false)
        p.addArc(center: c, radius: r0, startAngle: cgAngle(a1), endAngle: cgAngle(a0), clockwise: true)
        p.closeSubpath()
        return p
    }

    static func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2) }

    // MARK: Board

    /// Draws the flat board. `radius` = outer edge of the double ring (1000 board units).
    /// `numbers` draws the number band (out to DartsPhysics.boardEdge). `detail` adds the lamp light (one soft shade).
    static func drawBoard(_ ctx: CGContext, center c: CGPoint, radius R: CGFloat, numbers: Bool = true,
                          wires: Bool = true, detail: Bool = true) {
        let P = DartsPhysics.self
        let u = R / CGFloat(P.unitsPerRadius)
        let edge = CGFloat(P.boardEdge) * u
        ctx.saveGState()

        // Number band: flat charcoal disc.
        if numbers {
            ctx.setFillColor(band.cgColor)
            ctx.fillEllipse(in: circle(c, edge))
        }

        // Beds: cream / charcoal singles, rose / teal scoring rings (rose on charcoal, teal on cream).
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
                let col: UIColor = scoring ? (even ? rose : teal) : (even ? charcoal : cream)
                ctx.setFillColor(col.cgColor)
                ctx.addPath(wedgePath(c: c, r0: r0, r1: r1, a0: a0, a1: a1))
                ctx.fillPath()
            }
        }
        let ob = CGFloat(P.outerBullRadius) * u, ib = CGFloat(P.bullRadius) * u
        ctx.setFillColor(teal.cgColor)
        ctx.fillEllipse(in: circle(c, ob))
        ctx.setFillColor(rose.cgColor)
        ctx.fillEllipse(in: circle(c, ib))

        // Spider: one pass of thin flat lines (no shadow, no shine).
        if wires {
            let lw = max(0.5, R * 0.0045)
            ctx.setStrokeColor(wire.withAlphaComponent(0.55).cgColor)
            ctx.setLineWidth(lw)
            for r in [P.doubleOuter, P.doubleInner, P.trebleOuter, P.trebleInner, P.outerBullRadius, P.bullRadius] {
                ctx.strokeEllipse(in: circle(c, CGFloat(r) * u))
            }
            for i in 0..<20 {
                let a = cgAngle(CGFloat(i) * w - w / 2)
                ctx.move(to: CGPoint(x: c.x + cos(a) * ob, y: c.y + sin(a) * ob))
                ctx.addLine(to: CGPoint(x: c.x + cos(a) * R, y: c.y + sin(a) * R))
            }
            ctx.strokePath()
            if numbers {
                // The number ring: a hairline just outside the doubles.
                ctx.setStrokeColor(wire.withAlphaComponent(0.3).cgColor)
                ctx.setLineWidth(lw)
                ctx.strokeEllipse(in: circle(c, R * 1.03))
            }
        }

        if numbers {
            let font = Theme.pro(max(6, R * 0.118), .semibold)
            let rn = (R * 1.03 + edge) / 2
            for (i, num) in P.segments.enumerated() {
                let a = cgAngle(CGFloat(i) * w)
                let p = CGPoint(x: c.x + cos(a) * rn, y: c.y + sin(a) * rn)
                GameArt.drawText("\(num)", font: font, color: UIColor(white: 1, alpha: 0.86), center: p, in: ctx, shadow: false)
            }
        }

        if detail {
            // The lamp above: warm light on the upper half, a soft shade toward the bottom. One shade, no gloss.
            ctx.saveGState()
            ctx.addEllipse(in: circle(c, numbers ? edge : R))
            ctx.clip()
            let top = CGPoint(x: c.x, y: c.y - edge * 1.05)
            GameArt.radialGradient(ctx, center: top, radius: edge * 1.7,
                                   colors: [lamp.withAlphaComponent(0.16), lamp.withAlphaComponent(0.05), lamp.withAlphaComponent(0)],
                                   locations: [0, 0.5, 1])
            GameArt.linearGradient(ctx, in: circle(c, edge), colors: [Theme.Dusk.ink.withAlphaComponent(0),
                                                                     Theme.Dusk.ink.withAlphaComponent(0.2)],
                                   start: CGPoint(x: c.x, y: c.y - edge * 0.1), end: CGPoint(x: c.x, y: c.y + edge))
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// The bed outline (scene-agnostic, UIKit coords) used for the landing highlight. `hit` from DartsPhysics.score,
    /// `r` = radius of the landing point in board units (picks the inner vs outer single).
    static func bedPath(hit: DartsHit, radiusUnits r: Double, center c: CGPoint, ppu u: CGFloat) -> CGPath? {
        let P = DartsPhysics.self
        if hit.isMiss { return nil }
        if hit.n == 25 {
            let p = CGMutablePath()
            if hit.isBull {
                p.addEllipse(in: circle(c, CGFloat(P.bullRadius) * u))
            } else {
                p.addEllipse(in: circle(c, CGFloat(P.outerBullRadius) * u))
                p.addEllipse(in: circle(c, CGFloat(P.bullRadius) * u))
            }
            return p
        }
        guard let i = P.index(of: hit.n) else { return nil }
        let w = CGFloat.pi * 2 / 20
        let a0 = CGFloat(i) * w - w / 2
        let (r0, r1): (Int, Int)
        switch hit.m {
        case 3: (r0, r1) = (P.trebleInner, P.trebleOuter)
        case 2: (r0, r1) = (P.doubleInner, P.doubleOuter)
        default: (r0, r1) = r < Double(P.trebleInner) ? (P.outerBullRadius, P.trebleInner) : (P.trebleOuter, P.doubleInner)
        }
        return wedgePath(c: c, r0: CGFloat(r0) * u, r1: CGFloat(r1) * u, a0: a0, a1: a0 + w)
    }

    // MARK: Wall

    /// The calm wall: dark plum planks (hairline seams only), one warm picture lamp above the board with its soft
    /// light cone, the flat board surround + a soft shadow, a gentle vignette.
    /// `c` = board center, `edge` = number-band radius (points), `areaTop` = top of the play area (all UIKit coords).
    static func drawWall(_ ctx: CGContext, rect: CGRect, boardCenter c: CGPoint, edge: CGFloat, areaTop: CGFloat) {
        GameArt.linearGradient(ctx, in: rect, colors: [wallTop, wallBottom],
                               start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY))
        // Planks: barely-there tone steps, hairline seams, an occasional butt joint.
        var n = Noise(0xBA5)
        let plankW = max(54, rect.width / 6.5)
        var x = rect.minX - plankW * 0.35
        while x < rect.maxX {
            let pr = CGRect(x: x, y: rect.minY, width: plankW, height: rect.height)
            let tone = n.range(-0.025, 0.025)
            ctx.setFillColor(UIColor(white: tone > 0 ? 1 : 0, alpha: abs(tone)).cgColor)
            ctx.fill(pr)
            ctx.setFillColor(Theme.Dusk.ink.withAlphaComponent(0.55).cgColor)
            ctx.fill(CGRect(x: pr.minX - 0.5, y: rect.minY, width: 1, height: rect.height))
            ctx.setFillColor(UIColor(white: 1, alpha: 0.025).cgColor)
            ctx.fill(CGRect(x: pr.minX + 0.5, y: rect.minY, width: 1, height: rect.height))
            if n.next() < 0.7 {
                let jy = rect.minY + n.next() * rect.height
                ctx.setFillColor(Theme.Dusk.ink.withAlphaComponent(0.35).cgColor)
                ctx.fill(CGRect(x: pr.minX, y: jy, width: pr.width, height: 1))
            }
            x += plankW
        }

        let sr = edge * surroundScale
        let boardTop = c.y - sr
        // The picture lamp sits in the gap above the board when there's room; else it's off-screen above and
        // its cone starts at the top of the scene (no hard edge mid-wall).
        let gap = boardTop - areaTop
        let hasFixture = gap >= 30
        let barW = min(edge * 0.62, 150), barH: CGFloat = 7
        let lampY = areaTop + gap * 0.5
        let lampTop = hasFixture ? lampY + barH / 2 : rect.minY

        // Warm light: a soft cone (stacked translucent trapezoids = soft edges) + a pool around the board.
        ctx.saveGState()
        let coneBottom = c.y + edge * 0.35
        for k in 0..<6 {
            let f = CGFloat(k) / 5
            let topHalf = barW * (0.42 + 0.12 * f), botHalf = edge * (1.05 + 0.35 * f)
            let cone = CGMutablePath()
            cone.move(to: CGPoint(x: c.x - topHalf, y: lampTop))
            cone.addLine(to: CGPoint(x: c.x + topHalf, y: lampTop))
            cone.addLine(to: CGPoint(x: c.x + botHalf, y: coneBottom))
            cone.addLine(to: CGPoint(x: c.x - botHalf, y: coneBottom))
            cone.closeSubpath()
            ctx.saveGState()
            ctx.addPath(cone)
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect, colors: [lamp.withAlphaComponent(0.05), lamp.withAlphaComponent(0)],
                                   start: CGPoint(x: c.x, y: lampTop), end: CGPoint(x: c.x, y: coneBottom))
            ctx.restoreGState()
        }
        ctx.restoreGState()
        FlatArt.glow(ctx, center: CGPoint(x: c.x, y: boardTop + edge * 0.15), radius: edge * 1.75, color: lamp, strength: 0.16)

        // Vignette (ink, never black).
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [Theme.Dusk.ink.withAlphaComponent(0).cgColor, Theme.Dusk.ink.withAlphaComponent(0.35).cgColor,
                                       Theme.Dusk.ink.withAlphaComponent(0.7).cgColor] as CFArray, locations: [0, 0.6, 1]) {
            let far = hypot(max(c.x, rect.width - c.x), max(c.y, rect.height - c.y))
            ctx.drawRadialGradient(g, startCenter: CGPoint(x: c.x, y: c.y - edge * 0.2), startRadius: edge * 1.1,
                                   endCenter: c, endRadius: far, options: [.drawsAfterEndLocation])
        }

        // Surround: flat matte disc, a soft shadow below it, a hairline edge.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: edge * 0.05), blur: edge * 0.12,
                      color: Theme.Dusk.ink.withAlphaComponent(0.6).cgColor)
        ctx.setFillColor(surround.cgColor)
        ctx.fillEllipse(in: circle(c, sr))
        ctx.restoreGState()
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.07).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: circle(c, sr - 0.5))
        // Light catching the top of the surround.
        ctx.saveGState()
        ctx.addEllipse(in: circle(c, sr))
        ctx.clip()
        FlatArt.glow(ctx, center: CGPoint(x: c.x, y: boardTop), radius: edge * 0.9, color: lamp, strength: 0.12)
        ctx.restoreGState()

        if hasFixture { drawLamp(ctx, center: CGPoint(x: c.x, y: lampY), width: barW, height: barH, wallTop: areaTop) }
    }

    /// A slim picture lamp: a small wall plate, a thin arm, a capsule shade glowing warm along its underside.
    static func drawLamp(_ ctx: CGContext, center p: CGPoint, width bw: CGFloat, height bh: CGFloat, wallTop: CGFloat) {
        let ink = UIColor(hex: 0x0F0D1A)
        // Arm up to a small round wall plate.
        let plate = CGPoint(x: p.x, y: max(wallTop + 6, p.y - bh * 2.6))
        ctx.setStrokeColor(ink.cgColor)
        ctx.setLineWidth(2)
        ctx.setLineCap(.round)
        ctx.move(to: plate)
        ctx.addLine(to: CGPoint(x: p.x, y: p.y))
        ctx.strokePath()
        ctx.setFillColor(ink.cgColor)
        ctx.fillEllipse(in: circle(plate, 4.5))
        // Glow under the shade.
        FlatArt.glow(ctx, center: CGPoint(x: p.x, y: p.y + bh), radius: bw * 0.75, color: lamp, strength: 0.4)
        // Shade (capsule), its lit underside a warm hairline.
        let shade = CGRect(x: p.x - bw / 2, y: p.y - bh / 2, width: bw, height: bh)
        ctx.addPath(UIBezierPath(roundedRect: shade, cornerRadius: bh / 2).cgPath)
        ctx.setFillColor(ink.cgColor)
        ctx.fillPath()
        ctx.setFillColor(lamp.withAlphaComponent(0.95).cgColor)
        ctx.addPath(UIBezierPath(roundedRect: CGRect(x: shade.minX + bh * 0.6, y: shade.maxY - 2, width: bw - bh * 1.2, height: 2),
                                 cornerRadius: 1).cgPath)
        ctx.fillPath()
    }

    // MARK: Dart

    /// A slim flat dart seen from behind and below, tip at the TOP-CENTER of `rect`, flights at the bottom.
    /// Two flat tones per part (lit left / shade right), seat-colored flights, no outlines, no gloss.
    static func drawDart(_ ctx: CGContext, rect: CGRect, color: UIColor) {
        let w = rect.width, h = rect.height, cx = rect.midX
        let top = rect.minY
        ctx.saveGState()
        // Center flight seen edge-on (behind the side flights).
        let cf = UIBezierPath()
        cf.move(to: CGPoint(x: cx, y: top + h * 0.62))
        cf.addLine(to: CGPoint(x: cx + w * 0.05, y: top + h * 0.98))
        cf.addLine(to: CGPoint(x: cx - w * 0.05, y: top + h * 0.98))
        cf.close()
        ctx.setFillColor(color.shade(-0.4).cgColor)
        ctx.addPath(cf.cgPath)
        ctx.fillPath()

        // Side flights: flat kites, the left one lit, the right one in shade.
        for side in [-1.0, 1.0] as [CGFloat] {
            let fl = UIBezierPath()
            fl.move(to: CGPoint(x: cx + side * w * 0.03, y: top + h * 0.62))
            fl.addQuadCurve(to: CGPoint(x: cx + side * w * 0.44, y: top + h * 0.86),
                            controlPoint: CGPoint(x: cx + side * w * 0.36, y: top + h * 0.68))
            fl.addLine(to: CGPoint(x: cx + side * w * 0.36, y: rect.maxY - h * 0.01))
            fl.addLine(to: CGPoint(x: cx + side * w * 0.03, y: top + h * 0.94))
            fl.close()
            ctx.setFillColor((side < 0 ? color.shade(0.08) : color.shade(-0.16)).cgColor)
            ctx.addPath(fl.cgPath)
            ctx.fillPath()
        }

        func twoTone(_ r: CGRect, radius: CGFloat, lit: UIColor, shade: UIColor) {
            ctx.saveGState()
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: radius).cgPath)
            ctx.clip()
            ctx.setFillColor(lit.cgColor)
            ctx.fill(r)
            ctx.setFillColor(shade.cgColor)
            ctx.fill(CGRect(x: r.midX + r.width * 0.08, y: r.minY, width: r.width, height: r.height))
            ctx.restoreGState()
        }

        // Shaft.
        let sw = w * 0.085
        twoTone(CGRect(x: cx - sw / 2, y: top + h * 0.46, width: sw, height: h * 0.22), radius: sw * 0.4,
                lit: shaft.shade(0.12), shade: shaft)

        // Barrel: slim steel, a seat-colored ring near the back, a few faint grip lines.
        let bw = w * 0.17
        let barrel = CGRect(x: cx - bw / 2, y: top + h * 0.17, width: bw, height: h * 0.3)
        twoTone(barrel, radius: bw * 0.45, lit: steel, shade: steelShade)
        ctx.saveGState()
        ctx.addPath(UIBezierPath(roundedRect: barrel, cornerRadius: bw * 0.45).cgPath)
        ctx.clip()
        ctx.setFillColor(UIColor(white: 0, alpha: 0.14).cgColor)
        for k in 0..<4 {
            ctx.fill(CGRect(x: barrel.minX, y: barrel.minY + h * (0.06 + CGFloat(k) * 0.03), width: bw, height: max(0.5, h * 0.006)))
        }
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(x: barrel.minX, y: barrel.minY + h * 0.215, width: bw, height: h * 0.035))
        ctx.restoreGState()

        // Point.
        let pw = w * 0.06
        let pt = UIBezierPath()
        pt.move(to: CGPoint(x: cx - pw / 2, y: barrel.minY + 1))
        pt.addLine(to: CGPoint(x: cx, y: top))
        pt.addLine(to: CGPoint(x: cx + pw / 2, y: barrel.minY + 1))
        pt.close()
        ctx.saveGState()
        ctx.addPath(pt.cgPath)
        ctx.clip()
        ctx.setFillColor(steel.shade(0.25).cgColor)
        ctx.fill(CGRect(x: cx - pw, y: top, width: pw, height: h * 0.2))
        ctx.setFillColor(steelShade.cgColor)
        ctx.fill(CGRect(x: cx, y: top, width: pw, height: h * 0.2))
        ctx.restoreGState()
        ctx.restoreGState()
    }

    /// Soft dark silhouette used as the dart's shadow on the board (same layout as drawDart).
    static func drawDartShadow(_ ctx: CGContext, rect: CGRect) {
        let w = rect.width, h = rect.height, cx = rect.midX
        let inner = rect.insetBy(dx: w * 0.14, dy: h * 0.06)
        let iw = inner.width, ih = inner.height
        ctx.setShadow(offset: .zero, blur: w * 0.12, color: Theme.Dusk.ink.cgColor)
        ctx.setFillColor(Theme.Dusk.ink.withAlphaComponent(0.85).cgColor)
        let p = UIBezierPath()
        p.move(to: CGPoint(x: cx, y: inner.minY))
        p.addLine(to: CGPoint(x: cx + iw * 0.08, y: inner.minY + ih * 0.56))
        p.addLine(to: CGPoint(x: cx + iw * 0.42, y: inner.minY + ih * 0.86))
        p.addLine(to: CGPoint(x: cx + iw * 0.34, y: inner.maxY))
        p.addLine(to: CGPoint(x: cx - iw * 0.34, y: inner.maxY))
        p.addLine(to: CGPoint(x: cx - iw * 0.42, y: inner.minY + ih * 0.86))
        p.addLine(to: CGPoint(x: cx - iw * 0.08, y: inner.minY + ih * 0.56))
        p.close()
        ctx.addPath(p.cgPath)
        ctx.fillPath()
    }

    // MARK: UI bits

    /// Small round particle (flat dot with a 1 pt soft edge).
    static func drawSoftDot(_ ctx: CGContext, rect: CGRect) {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        GameArt.radialGradient(ctx, center: c, radius: rect.width / 2,
                               colors: [UIColor(white: 1, alpha: 1), UIColor(white: 1, alpha: 1), UIColor(white: 1, alpha: 0)],
                               locations: [0, 0.72, 1])
    }

    /// A thin ring (impact flash), no glow.
    static func drawRing(_ ctx: CGContext, rect: CGRect) {
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(max(1, rect.width * 0.03))
        ctx.strokeEllipse(in: rect.insetBy(dx: rect.width * 0.08, dy: rect.width * 0.08))
    }

    /// Size of a popup image: a glass chip around the text (`chip`) or bare text with room for its soft shadow.
    static func popupSize(_ text: NSAttributedString, fontSize: CGFloat, chip: Bool) -> CGSize {
        let s = text.size()
        if chip { return CGSize(width: ceil(s.width + fontSize * 1.5), height: ceil(s.height + fontSize * 0.8)) }
        let pad = ceil(fontSize * 0.3)
        return CGSize(width: ceil(s.width + pad * 2), height: ceil(s.height + pad * 2))
    }

    /// SF Pro popup: "T20 · 60" on a glass chip (hits) or bare text with a soft 30 % shadow (big moments).
    static func drawPopup(_ ctx: CGContext, rect: CGRect, text: NSAttributedString, fontSize: CGFloat, chip: Bool,
                          edge: UIColor = UIColor(white: 1, alpha: 0.14)) {
        if chip { drawGlass(ctx, rect: rect, radius: rect.height / 2, edge: edge, fill: Theme.Dusk.ink.withAlphaComponent(0.66)) }
        let ts = text.size()
        UIGraphicsPushContext(ctx)
        ctx.saveGState()
        if !chip {
            ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: max(2, fontSize * 0.14),
                          color: UIColor(white: 0, alpha: 0.3).cgColor)
        }
        text.draw(at: CGPoint(x: rect.midX - ts.width / 2, y: rect.midY - ts.height / 2))
        ctx.restoreGState()
        UIGraphicsPopContext()
    }

    /// Frosted-glass chrome approximation (ink @ 55 % + 1 px hairline), continuous corners.
    static func drawGlass(_ ctx: CGContext, rect: CGRect, radius: CGFloat, edge: UIColor = UIColor(white: 1, alpha: 0.12),
                          fill: UIColor = Theme.Dusk.ink.withAlphaComponent(0.55)) {
        let r = rect.insetBy(dx: 0.5, dy: 0.5)
        let path = UIBezierPath(roundedRect: r, cornerRadius: min(radius, r.height / 2)).cgPath
        ctx.addPath(path)
        ctx.setFillColor(fill.cgColor)
        ctx.fillPath()
        ctx.addPath(path)
        ctx.setStrokeColor(edge.cgColor)
        ctx.setLineWidth(1)
        ctx.strokePath()
    }
}
