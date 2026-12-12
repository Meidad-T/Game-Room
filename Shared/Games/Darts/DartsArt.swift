import UIKit

/// CoreGraphics art for Darts. Everything is drawn in code (no image files).
/// All functions draw in UIKit coordinates (origin top-left, y down). Rendering only — nothing here
/// affects outcomes, so it may use any math.
enum DartsArt {
    static let red = UIColor(hex: 0xD8243A)
    static let green = UIColor(hex: 0x129659)
    static let dark = UIColor(hex: 0x1D1A19)
    static let cream = UIColor(hex: 0xF0DFBB)
    static let band = UIColor(hex: 0x141213)
    static let wire = UIColor(hex: 0xD9DEE6)
    static let gold = UIColor(hex: 0xFFC83D)
    /// Radius of the foam surround on the wall, relative to the number band (`DartsPhysics.boardEdge`).
    static let surroundScale: CGFloat = 1.075

    /// Tiny deterministic PRNG for texture noise (so a texture always looks the same).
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

    private static func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2) }

    /// Fills the annulus r0...r1 with a diagonal metallic gradient (chrome rims).
    private static func metalRing(_ ctx: CGContext, c: CGPoint, r0: CGFloat, r1: CGFloat, dark: Bool = false) {
        ctx.saveGState()
        let p = CGMutablePath()
        p.addEllipse(in: circle(c, r1))
        p.addEllipse(in: circle(c, r0))
        ctx.addPath(p)
        ctx.clip(using: .evenOdd)
        let cols: [UIColor] = dark
            ? [UIColor(white: 0.42, alpha: 1), UIColor(white: 0.16, alpha: 1), UIColor(white: 0.30, alpha: 1), UIColor(white: 0.08, alpha: 1)]
            : [UIColor(white: 0.97, alpha: 1), UIColor(white: 0.55, alpha: 1), UIColor(white: 0.85, alpha: 1), UIColor(white: 0.35, alpha: 1)]
        GameArt.linearGradient(ctx, in: circle(c, r1), colors: cols, locations: [0, 0.45, 0.7, 1],
                               start: CGPoint(x: c.x - r1 * 0.3, y: c.y - r1), end: CGPoint(x: c.x + r1 * 0.3, y: c.y + r1))
        ctx.restoreGState()
    }

    // MARK: Board

    /// Draws the full board. `radius` = outer edge of the double ring (1000 board units).
    /// `numbers` draws the number band (out to DartsPhysics.boardEdge). `detail` adds fiber texture + 3D wires.
    static func drawBoard(_ ctx: CGContext, center c: CGPoint, radius R: CGFloat, numbers: Bool = true,
                          wires: Bool = true, detail: Bool = true) {
        let P = DartsPhysics.self
        let u = R / CGFloat(P.unitsPerRadius)
        let edge = CGFloat(P.boardEdge) * u
        ctx.saveGState()

        // Number band: deep black with a soft dome, chrome rim.
        if numbers {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: edge * 0.03), blur: edge * 0.06,
                          color: UIColor(white: 0, alpha: 0.7).cgColor)
            ctx.setFillColor(band.cgColor)
            ctx.fillEllipse(in: circle(c, edge))
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addEllipse(in: circle(c, edge))
            ctx.clip()
            GameArt.radialGradient(ctx, center: c, radius: edge,
                                   colors: [UIColor(hex: 0x2C2828), UIColor(hex: 0x1A1717), UIColor(hex: 0x0B0A0A)],
                                   locations: [0, 0.8, 1], focus: CGPoint(x: c.x - edge * 0.2, y: c.y - edge * 0.3))
            ctx.restoreGState()
            metalRing(ctx, c: c, r0: edge * 0.965, r1: edge, dark: true)
            // Thin chrome number-ring wire just outside the doubles.
            metalRing(ctx, c: c, r0: R * 1.012, r1: R * 1.03)
        }

        // Sisal beds.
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
                ctx.addPath(wedgePath(c: c, r0: r0, r1: r1, a0: a0, a1: a1))
                ctx.fillPath()
            }
        }
        let ob = CGFloat(P.outerBullRadius) * u, ib = CGFloat(P.bullRadius) * u
        ctx.setFillColor(green.cgColor)
        ctx.fillEllipse(in: circle(c, ob))
        ctx.setFillColor(red.cgColor)
        ctx.fillEllipse(in: circle(c, ib))

        if detail {
            // Sisal fibers: end-on speckle + a few short radial strands, clipped to the playing area.
            ctx.saveGState()
            ctx.addEllipse(in: circle(c, R))
            ctx.clip()
            var n = Noise(0xD47)
            let count = Int(min(9000, max(600, R * R * 0.22)))
            for _ in 0..<count {
                let a = n.next() * .pi * 2
                let r = sqrt(n.next()) * R
                let p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                let light = n.next() < 0.5
                let s = n.range(0.35, 1.0) * max(0.6, R * 0.006)
                ctx.setFillColor(UIColor(white: light ? 1 : 0, alpha: n.range(0.04, light ? 0.11 : 0.16)).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s))
            }
            ctx.setLineCap(.round)
            for _ in 0..<(count / 6) {
                let a = n.next() * .pi * 2
                let r = sqrt(n.next()) * R
                let len = n.range(0.6, 1.6) * max(0.8, R * 0.012)
                let p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                ctx.setStrokeColor(UIColor(white: n.next() < 0.5 ? 1 : 0, alpha: 0.06).cgColor)
                ctx.setLineWidth(max(0.4, R * 0.003))
                ctx.move(to: p)
                ctx.addLine(to: CGPoint(x: p.x + cos(a) * len, y: p.y + sin(a) * len))
                ctx.strokePath()
            }
            // Dome shading: light center, darker rim.
            GameArt.radialGradient(ctx, center: c, radius: R,
                                   colors: [UIColor(white: 1, alpha: 0.06), UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0.22)],
                                   locations: [0, 0.6, 1])
            ctx.restoreGState()
        }

        if wires {
            let lw = max(0.6, R * 0.0075)
            let radii = [P.doubleOuter, P.doubleInner, P.trebleOuter, P.trebleInner, P.outerBullRadius, P.bullRadius]
            func spider(color: UIColor, width: CGFloat, dx: CGFloat, dy: CGFloat) {
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(width)
                for r in radii {
                    let rr = CGFloat(r) * u
                    ctx.strokeEllipse(in: circle(CGPoint(x: c.x + dx, y: c.y + dy), rr))
                }
                for i in 0..<20 {
                    let a = cgAngle(CGFloat(i) * w - w / 2)
                    ctx.move(to: CGPoint(x: c.x + dx + cos(a) * ob, y: c.y + dy + sin(a) * ob))
                    ctx.addLine(to: CGPoint(x: c.x + dx + cos(a) * R, y: c.y + dy + sin(a) * R))
                }
                ctx.strokePath()
            }
            ctx.setLineCap(.round)
            if detail {
                spider(color: UIColor(white: 0, alpha: 0.45), width: lw * 1.3, dx: lw * 0.5, dy: lw * 0.8)  // shadow
                spider(color: UIColor(hex: 0x8D939C), width: lw, dx: 0, dy: 0)                             // metal
                spider(color: UIColor(white: 1, alpha: 0.75), width: lw * 0.4, dx: -lw * 0.18, dy: -lw * 0.22)  // shine
            } else {
                spider(color: wire.withAlphaComponent(0.85), width: lw, dx: 0, dy: 0)
            }
        }

        if numbers {
            let font = Theme.font(max(6, R * 0.135), .heavy)
            let rn = (R * 1.03 + edge * 0.965) / 2
            for (i, num) in P.segments.enumerated() {
                let a = cgAngle(CGFloat(i) * w)
                let p = CGPoint(x: c.x + cos(a) * rn, y: c.y + sin(a) * rn)
                if detail {
                    GameArt.drawText("\(num)", font: font, color: UIColor(white: 0, alpha: 0.8),
                                     center: CGPoint(x: p.x, y: p.y + font.pointSize * 0.07), in: ctx, shadow: false)
                }
                GameArt.drawText("\(num)", font: font, color: UIColor(white: 0.97, alpha: 1), center: p, in: ctx, shadow: false)
            }
        }

        if detail {
            // Spotlight sheen from the top-left.
            ctx.saveGState()
            ctx.addEllipse(in: circle(c, numbers ? edge : R))
            ctx.clip()
            GameArt.radialGradient(ctx, center: CGPoint(x: c.x - R * 0.35, y: c.y - R * 0.55), radius: R * 1.1,
                                   colors: [UIColor(white: 1, alpha: 0.13), UIColor(white: 1, alpha: 0)])
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    /// The bed outline (scene-agnostic, UIKit coords) used for the aim highlight. `hit` from DartsPhysics.score,
    /// `r` = radius of the aimed point in board units (picks the inner vs outer single).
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

    /// The bar wall: dark wood planks, the board surround + its drop shadow, a warm spotlight and vignette.
    /// `c` = board center (UIKit coords), `edge` = board number-band radius in points.
    static func drawWall(_ ctx: CGContext, rect: CGRect, boardCenter c: CGPoint, edge: CGFloat) {
        ctx.setFillColor(UIColor(hex: 0x24150C).cgColor)
        ctx.fill(rect)
        var n = Noise(0xBA5)
        let plankW = max(56, rect.width / 5.2)
        let tones: [UInt32] = [0x3A2213, 0x311C0F, 0x412716, 0x372011, 0x2C190D]
        var x = rect.minX - n.range(0, plankW * 0.5)
        while x < rect.maxX {
            let pr = CGRect(x: x, y: rect.minY, width: plankW, height: rect.height)
            let base = UIColor(hex: tones[Int(n.next() * CGFloat(tones.count)) % tones.count])
            GameArt.linearGradient(ctx, in: pr, colors: [base.shade(0.06), base, base.shade(-0.18)],
                                   locations: [0, 0.5, 1], start: CGPoint(x: pr.minX, y: 0), end: CGPoint(x: pr.maxX, y: 0))
            // Grain: long wavy strands.
            ctx.saveGState()
            ctx.clip(to: pr)
            for _ in 0..<16 {
                let gx = pr.minX + n.next() * pr.width
                let amp = n.range(1, 5), k = n.range(0.008, 0.02), ph = n.next() * 6
                let path = CGMutablePath()
                var y = rect.minY
                path.move(to: CGPoint(x: gx + sin(ph) * amp, y: y))
                while y < rect.maxY { y += 6; path.addLine(to: CGPoint(x: gx + sin(y * k + ph) * amp, y: y)) }
                ctx.addPath(path)
                let light = n.next() < 0.35
                ctx.setStrokeColor(UIColor(white: light ? 1 : 0, alpha: light ? n.range(0.02, 0.05) : n.range(0.08, 0.2)).cgColor)
                ctx.setLineWidth(n.range(0.5, 2.2))
                ctx.strokePath()
            }
            // A knot now and then.
            if n.next() < 0.6 {
                let kc = CGPoint(x: pr.minX + n.range(0.25, 0.75) * pr.width, y: n.next() * rect.height)
                for j in 0..<4 {
                    let r = CGFloat(4 + j * 3)
                    ctx.setStrokeColor(UIColor(white: 0, alpha: 0.18).cgColor)
                    ctx.setLineWidth(1)
                    ctx.strokeEllipse(in: CGRect(x: kc.x - r * 0.6, y: kc.y - r * 1.6, width: r * 1.2, height: r * 3.2))
                }
            }
            // Butt joint somewhere along the plank.
            let jy = n.next() * rect.height
            ctx.setFillColor(UIColor(white: 0, alpha: 0.55).cgColor)
            ctx.fill(CGRect(x: pr.minX, y: jy, width: pr.width, height: 1.5))
            ctx.setFillColor(UIColor(white: 1, alpha: 0.05).cgColor)
            ctx.fill(CGRect(x: pr.minX, y: jy + 1.5, width: pr.width, height: 1))
            ctx.restoreGState()
            // Plank gap.
            ctx.setFillColor(UIColor(hex: 0x0E0805).cgColor)
            ctx.fill(CGRect(x: pr.minX - 1, y: rect.minY, width: 2.2, height: rect.height))
            ctx.setFillColor(UIColor(white: 1, alpha: 0.05).cgColor)
            ctx.fill(CGRect(x: pr.minX + 1.2, y: rect.minY, width: 1, height: rect.height))
            x += plankW
        }

        // Warm spotlight from above the board.
        ctx.saveGState()
        ctx.setBlendMode(.screen)
        GameArt.radialGradient(ctx, center: CGPoint(x: c.x, y: c.y - edge * 0.25), radius: edge * 2.3,
                               colors: [UIColor(hex: 0xFFB45C, alpha: 0.36), UIColor(hex: 0xC8702E, alpha: 0.12), UIColor(hex: 0x000000, alpha: 0)],
                               locations: [0, 0.5, 1])
        ctx.restoreGState()
        // Vignette.
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [UIColor(white: 0, alpha: 0).cgColor, UIColor(white: 0, alpha: 0.6).cgColor,
                                       UIColor(white: 0, alpha: 0.9).cgColor] as CFArray, locations: [0, 0.55, 1]) {
            let far = hypot(max(c.x, rect.width - c.x), max(c.y, rect.height - c.y))
            ctx.drawRadialGradient(g, startCenter: c, startRadius: edge * 1.05, endCenter: c, endRadius: far * 0.95,
                                   options: [.drawsAfterEndLocation])
        }

        // Surround: a thick black foam ring with a red pinstripe, casting a soft shadow on the wall.
        let sr = edge * surroundScale
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: edge * 0.06), blur: edge * 0.16, color: UIColor(white: 0, alpha: 0.85).cgColor)
        ctx.setFillColor(UIColor(hex: 0x151112).cgColor)
        ctx.fillEllipse(in: circle(c, sr))
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addEllipse(in: circle(c, sr))
        ctx.clip()
        GameArt.radialGradient(ctx, center: c, radius: sr,
                               colors: [UIColor(hex: 0x050404), UIColor(hex: 0x231C1D), UIColor(hex: 0x0E0B0B)],
                               locations: [0.88, 0.95, 1], focus: c)
        ctx.restoreGState()
        ctx.setStrokeColor(UIColor(hex: 0xE33B4E, alpha: 0.9).cgColor)
        ctx.setLineWidth(max(1.5, edge * 0.012))
        ctx.strokeEllipse(in: circle(c, sr * 0.975))
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.08).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: circle(c, sr - 0.5))
    }

    // MARK: Dart

    /// A dart seen from behind and below, tip at the TOP-CENTER of `rect`, flights at the bottom.
    static func drawDart(_ ctx: CGContext, rect: CGRect, color: UIColor) {
        let w = rect.width, h = rect.height, cx = rect.midX
        let top = rect.minY
        ctx.saveGState()
        // Center flight seen edge-on (behind the side flights).
        let cf = UIBezierPath()
        cf.move(to: CGPoint(x: cx, y: top + h * 0.6))
        cf.addLine(to: CGPoint(x: cx + w * 0.07, y: top + h * 0.97))
        cf.addLine(to: CGPoint(x: cx - w * 0.07, y: top + h * 0.97))
        cf.close()
        ctx.setFillColor(color.shade(-0.45).cgColor)
        ctx.addPath(cf.cgPath)
        ctx.fillPath()

        // Side flights (kite shapes).
        for side in [-1.0, 1.0] as [CGFloat] {
            let fl = UIBezierPath()
            fl.move(to: CGPoint(x: cx + side * w * 0.04, y: top + h * 0.6))
            fl.addQuadCurve(to: CGPoint(x: cx + side * w * 0.48, y: top + h * 0.86),
                            controlPoint: CGPoint(x: cx + side * w * 0.42, y: top + h * 0.66))
            fl.addLine(to: CGPoint(x: cx + side * w * 0.40, y: rect.maxY - h * 0.01))
            fl.addLine(to: CGPoint(x: cx + side * w * 0.04, y: top + h * 0.93))
            fl.close()
            ctx.saveGState()
            ctx.addPath(fl.cgPath)
            ctx.clip()
            let inner = side < 0 ? color.shade(0.35) : color.shade(0.05)
            let outer = side < 0 ? color.shade(-0.05) : color.shade(-0.35)
            GameArt.linearGradient(ctx, in: rect, colors: [inner, outer],
                                   start: CGPoint(x: cx, y: top + h * 0.7), end: CGPoint(x: cx + side * w * 0.5, y: top + h * 0.95))
            // Gloss stripe + a little white chevron emblem.
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.45).cgColor)
            ctx.setLineWidth(max(0.6, w * 0.05))
            ctx.move(to: CGPoint(x: cx + side * w * 0.1, y: top + h * 0.66))
            ctx.addQuadCurve(to: CGPoint(x: cx + side * w * 0.42, y: top + h * 0.85),
                             control: CGPoint(x: cx + side * w * 0.34, y: top + h * 0.7))
            ctx.strokePath()
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.85).cgColor)
            ctx.setLineWidth(max(0.6, w * 0.06))
            ctx.move(to: CGPoint(x: cx + side * w * 0.12, y: top + h * 0.86))
            ctx.addLine(to: CGPoint(x: cx + side * w * 0.24, y: top + h * 0.8))
            ctx.addLine(to: CGPoint(x: cx + side * w * 0.3, y: top + h * 0.9))
            ctx.strokePath()
            ctx.restoreGState()
            ctx.setStrokeColor(color.shade(-0.6).cgColor)
            ctx.setLineWidth(max(0.5, w * 0.035))
            ctx.setLineJoin(.round)
            ctx.addPath(fl.cgPath)
            ctx.strokePath()
        }

        // Shaft.
        let sw = w * 0.13
        let shaft = CGRect(x: cx - sw / 2, y: top + h * 0.47, width: sw, height: h * 0.2)
        ctx.saveGState()
        ctx.addPath(UIBezierPath(roundedRect: shaft, cornerRadius: sw * 0.3).cgPath)
        ctx.clip()
        GameArt.linearGradient(ctx, in: shaft, colors: [UIColor(white: 0.35, alpha: 1), UIColor(white: 0.08, alpha: 1)],
                               start: CGPoint(x: shaft.minX, y: 0), end: CGPoint(x: shaft.maxX, y: 0))
        ctx.restoreGState()

        // Barrel: knurled tungsten with a seat-colored grip ring.
        let bw = w * 0.27
        let barrel = CGRect(x: cx - bw / 2, y: top + h * 0.16, width: bw, height: h * 0.33)
        ctx.saveGState()
        ctx.addPath(UIBezierPath(roundedRect: barrel, cornerRadius: bw * 0.45).cgPath)
        ctx.clip()
        GameArt.linearGradient(ctx, in: barrel,
                               colors: [UIColor(white: 0.38, alpha: 1), UIColor(white: 0.98, alpha: 1), UIColor(white: 0.62, alpha: 1), UIColor(white: 0.22, alpha: 1)],
                               locations: [0, 0.35, 0.6, 1], start: CGPoint(x: barrel.minX, y: 0), end: CGPoint(x: barrel.maxX, y: 0))
        ctx.setStrokeColor(UIColor(white: 0.15, alpha: 0.55).cgColor)
        ctx.setLineWidth(max(0.5, h * 0.007))
        var y = barrel.minY + h * 0.05
        while y < barrel.minY + h * 0.2 {
            ctx.move(to: CGPoint(x: barrel.minX, y: y)); ctx.addLine(to: CGPoint(x: barrel.maxX, y: y)); y += h * 0.022
        }
        ctx.strokePath()
        let grip = CGRect(x: barrel.minX, y: barrel.minY + h * 0.225, width: bw, height: h * 0.04)
        GameArt.linearGradient(ctx, in: grip, colors: [color.shade(0.3), color.shade(-0.3)],
                               start: CGPoint(x: grip.minX, y: 0), end: CGPoint(x: grip.maxX, y: 0))
        ctx.restoreGState()

        // Point.
        let pw = w * 0.09
        ctx.saveGState()
        let pt = UIBezierPath()
        pt.move(to: CGPoint(x: cx - pw / 2, y: barrel.minY + 1))
        pt.addLine(to: CGPoint(x: cx - pw * 0.25, y: top + h * 0.02))
        pt.addLine(to: CGPoint(x: cx, y: top))
        pt.addLine(to: CGPoint(x: cx + pw * 0.25, y: top + h * 0.02))
        pt.addLine(to: CGPoint(x: cx + pw / 2, y: barrel.minY + 1))
        pt.close()
        ctx.addPath(pt.cgPath)
        ctx.clip()
        GameArt.linearGradient(ctx, in: CGRect(x: cx - pw, y: top, width: pw * 2, height: h * 0.2),
                               colors: [UIColor(white: 0.55, alpha: 1), UIColor(white: 1, alpha: 1), UIColor(white: 0.45, alpha: 1)],
                               start: CGPoint(x: cx - pw / 2, y: 0), end: CGPoint(x: cx + pw / 2, y: 0))
        ctx.restoreGState()
        ctx.restoreGState()
    }

    /// Soft dark silhouette used as the dart's shadow on the board (same layout as drawDart).
    static func drawDartShadow(_ ctx: CGContext, rect: CGRect) {
        let w = rect.width, h = rect.height, cx = rect.midX
        let inner = rect.insetBy(dx: w * 0.12, dy: h * 0.06)
        let iw = inner.width, ih = inner.height
        ctx.setShadow(offset: .zero, blur: w * 0.1, color: UIColor(white: 0, alpha: 1).cgColor)
        ctx.setFillColor(UIColor(white: 0, alpha: 0.9).cgColor)
        let p = UIBezierPath()
        p.move(to: CGPoint(x: cx, y: inner.minY))
        p.addLine(to: CGPoint(x: cx + iw * 0.1, y: inner.minY + ih * 0.55))
        p.addLine(to: CGPoint(x: cx + iw * 0.45, y: inner.minY + ih * 0.86))
        p.addLine(to: CGPoint(x: cx + iw * 0.36, y: inner.maxY))
        p.addLine(to: CGPoint(x: cx - iw * 0.36, y: inner.maxY))
        p.addLine(to: CGPoint(x: cx - iw * 0.45, y: inner.minY + ih * 0.86))
        p.addLine(to: CGPoint(x: cx - iw * 0.1, y: inner.minY + ih * 0.55))
        p.close()
        ctx.addPath(p.cgPath)
        ctx.fillPath()
    }

    // MARK: UI bits

    /// White aiming reticle (tinted by the stage): four arcs with ticks and a center pip.
    static func drawReticle(_ ctx: CGContext, rect: CGRect) {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = rect.width * 0.3
        ctx.setLineCap(.round)
        for (col, lw) in [(UIColor(white: 0, alpha: 0.55), rect.width * 0.075), (UIColor.white, rect.width * 0.04)] {
            ctx.setStrokeColor(col.cgColor)
            ctx.setLineWidth(lw)
            for q in 0..<4 {
                let a0 = CGFloat(q) * .pi / 2 + 0.28, a1 = a0 + .pi / 2 - 0.56
                ctx.addArc(center: c, radius: r, startAngle: a0, endAngle: a1, clockwise: false)
                ctx.strokePath()
                let a = CGFloat(q) * .pi / 2
                ctx.move(to: CGPoint(x: c.x + cos(a) * r * 0.55, y: c.y + sin(a) * r * 0.55))
                ctx.addLine(to: CGPoint(x: c.x + cos(a) * r * 1.45, y: c.y + sin(a) * r * 1.45))
                ctx.strokePath()
            }
        }
        ctx.setFillColor(UIColor(white: 0, alpha: 0.6).cgColor)
        ctx.fillEllipse(in: circle(c, rect.width * 0.065))
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: circle(c, rect.width * 0.04))
    }

    /// Soft round blob (particles, finger marker, glows).
    static func drawSoftDot(_ ctx: CGContext, rect: CGRect) {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        GameArt.radialGradient(ctx, center: c, radius: rect.width / 2,
                               colors: [UIColor(white: 1, alpha: 1), UIColor(white: 1, alpha: 0.6), UIColor(white: 1, alpha: 0)],
                               locations: [0, 0.4, 1])
    }

    /// A thin bright ring (impact flash).
    static func drawRing(_ ctx: CGContext, rect: CGRect) {
        ctx.setShadow(offset: .zero, blur: rect.width * 0.05, color: UIColor.white.cgColor)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(rect.width * 0.045)
        ctx.strokeEllipse(in: rect.insetBy(dx: rect.width * 0.1, dy: rect.width * 0.1))
    }

    /// Size of a popup image for `text` at font size `size`.
    static func popupImageSize(_ text: String, size: CGFloat) -> CGSize {
        let s = NSAttributedString(string: text, attributes: [.font: Theme.font(size, .black)]).size()
        return CGSize(width: ceil(s.width + size * 0.7), height: ceil(s.height + size * 0.5))
    }

    /// Chunky outlined popup text ("T20 • 60", "BULL!", "BUST!").
    static func drawPopup(_ ctx: CGContext, rect: CGRect, text: String, size: CGFloat, fill: UIColor, outline: UIColor) {
        let font = Theme.font(size, .black)
        let outlineAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: outline, .strokeColor: outline,
                                                           .strokeWidth: 24.0]
        let f = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: fill])
        let o = NSAttributedString(string: text, attributes: outlineAttrs)
        let ts = f.size()
        let origin = CGPoint(x: rect.midX - ts.width / 2, y: rect.midY - ts.height / 2)
        UIGraphicsPushContext(ctx)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: size * 0.1), blur: size * 0.12, color: UIColor(white: 0, alpha: 0.5).cgColor)
        o.draw(at: origin)
        ctx.restoreGState()
        f.draw(at: origin)
        // Glossy top half.
        ctx.saveGState()
        ctx.clip(to: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: origin.y - rect.minY + ts.height * 0.5))
        NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor(white: 1, alpha: 0.3)]).draw(at: origin)
        ctx.restoreGState()
        UIGraphicsPopContext()
    }

    /// Rounded glossy panel (turn card, tags).
    static func drawPanel(_ ctx: CGContext, rect: CGRect, fill: UIColor, edge: UIColor, radius: CGFloat) {
        let r = rect.insetBy(dx: 3, dy: 3)
        let path = UIBezierPath(roundedRect: r, cornerRadius: radius).cgPath
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor(white: 0, alpha: 0.5).cgColor)
        ctx.setFillColor(fill.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        GameArt.linearGradient(ctx, in: r, colors: [UIColor(white: 1, alpha: 0.16), UIColor(white: 1, alpha: 0)],
                               start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.midY))
        ctx.restoreGState()
        ctx.setStrokeColor(edge.cgColor)
        ctx.setLineWidth(2)
        ctx.addPath(path)
        ctx.strokePath()
    }
}
