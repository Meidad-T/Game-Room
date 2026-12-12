import SpriteKit

/// Code-drawn art for the 8 Ball stage: table, room, cue stick, controls, markers, popups.
/// All drawings are cached textures (GameArt.texture) keyed by their size.
enum EightBallStageArt {
    typealias T = EightBallTable

    /// Visual rail width outside the cushion nose line (meters): rubber cushion + wood.
    static let rail = 0.1
    /// Rubber cushion depth (the jaws end here).
    static let cushionDepth = 0.037
    /// Pocket holes as drawn (center, radius) in table meters — slightly behind the capture circles.
    static let holes: [(Vec2, Double)] = [
        (Vec2(-0.017, -0.017), 0.066), (Vec2(T.width + 0.017, -0.017), 0.066),
        (Vec2(-0.041, T.length / 2), 0.056), (Vec2(T.width + 0.041, T.length / 2), 0.056),
        (Vec2(-0.017, T.length + 0.017), 0.066), (Vec2(T.width + 0.017, T.length + 0.017), 0.066),
    ]

    static let feltColor = UIColor(hex: 0x16A05C)
    static let feltDark = UIColor(hex: 0x0B6538)
    static let ivory = UIColor(hex: 0xFFFBF0)

    /// Tiny deterministic noise for textures (art only).
    struct Noise {
        var s: UInt64
        mutating func next() -> CGFloat {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((s >> 33) % 1_000_000) / 1_000_000
        }
    }

    // MARK: Room background

    static func background(size: CGSize, tableCenter: CGPoint, tableSize: CGSize) -> SKTexture {
        GameArt.texture("eb-room-\(Int(size.width))x\(Int(size.height))-\(Int(tableCenter.x))-\(Int(tableCenter.y))-\(Int(tableSize.width))", size: size, scale: 1) { ctx, rect in
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x2B1C5E), UIColor(hex: 0x120B2C)],
                                   start: .zero, end: CGPoint(x: 0, y: rect.height))
            // UIKit y-down: convert the scene table center.
            let c = CGPoint(x: tableCenter.x, y: rect.height - tableCenter.y)
            ctx.saveGState()
            GameArt.radialGradient(ctx, center: c, radius: max(rect.width, rect.height) * 0.62,
                                   colors: [UIColor(hex: 0x5A3FB0, alpha: 0.55), UIColor(hex: 0x2B1C5E, alpha: 0)])
            ctx.restoreGState()
            // Soft floor shadow under the table.
            let sh = CGRect(x: c.x - tableSize.width / 2 - 10, y: c.y - tableSize.height / 2 - 4,
                            width: tableSize.width + 20, height: tableSize.height + 26)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 30, color: UIColor(white: 0, alpha: 0.75).cgColor)
            ctx.setFillColor(UIColor(white: 0, alpha: 0.6).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: sh, cornerRadius: 30).cgPath)
            ctx.fillPath()
            ctx.restoreGState()
            // A few faint bokeh dots of the room.
            var nz = Noise(s: 99)
            for _ in 0..<18 {
                let p = CGPoint(x: nz.next() * rect.width, y: nz.next() * rect.height)
                let r = 10 + nz.next() * 34
                GameArt.radialGradient(ctx, center: p, radius: r,
                                       colors: [UIColor(white: 1, alpha: 0.035 + nz.next() * 0.03), UIColor(white: 1, alpha: 0)])
            }
        }
    }

    // MARK: Table

    /// The whole table (wood, cushions, felt, pockets, diamonds) at `scale` points per meter.
    /// Texture covers table x in -rail...W+rail, y in -rail...L+rail.
    static func table(scale: CGFloat) -> SKTexture {
        let rail = CGFloat(self.rail)
        let size = CGSize(width: (CGFloat(T.width) + 2 * rail) * scale, height: (CGFloat(T.length) + 2 * rail) * scale)
        return GameArt.texture("eb-table-\(Int(scale * 100))", size: size) { ctx, rect in
            func tp(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: (CGFloat(x) + rail) * scale, y: (CGFloat(T.length) + rail - CGFloat(y)) * scale)
            }
            func tp(_ v: Vec2) -> CGPoint { tp(v.x, v.y) }
            let W = T.width, L = T.length, cd = cushionDepth, m = T.cornerMouth, s = T.sideMouth
            let outer = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 0.07 * scale)

            // --- Wood rails ---
            ctx.saveGState()
            ctx.addPath(outer.cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x8A4520), UIColor(hex: 0x6B3014), UIColor(hex: 0x4E200B)],
                                   locations: [0, 0.5, 1], start: .zero, end: CGPoint(x: rect.width, y: rect.height))
            // Grain: long wavy streaks along each rail.
            var nz = Noise(s: 7)
            ctx.setLineCap(.round)
            for i in 0..<140 {
                let vertical = i % 2 == 0
                let along = vertical ? rect.height : rect.width
                let across = nz.next() * (vertical ? rect.width : rect.height)
                let dark = nz.next() < 0.6
                ctx.setStrokeColor((dark ? UIColor(hex: 0x2E1206, alpha: 0.18 + nz.next() * 0.2)
                                         : UIColor(hex: 0xC27A45, alpha: 0.08 + nz.next() * 0.12)).cgColor)
                ctx.setLineWidth(0.4 + nz.next() * 1.4)
                let path = CGMutablePath()
                let amp = 0.6 + nz.next() * 2.2, freq = 0.01 + nz.next() * 0.03, ph = nz.next() * 6
                var t: CGFloat = 0
                while t <= along {
                    let o = across + amp * sin(t * freq + ph)
                    let p = vertical ? CGPoint(x: o, y: t) : CGPoint(x: t, y: o)
                    if t == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    t += 6
                }
                ctx.addPath(path)
                ctx.strokePath()
            }
            ctx.restoreGState()
            // Rail bevels (outer light edge, inner dark edge).
            ctx.saveGState()
            ctx.setStrokeColor(UIColor(hex: 0xE09A5E, alpha: 0.55).cgColor)
            ctx.setLineWidth(1.5)
            ctx.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 0.068 * scale).cgPath)
            ctx.strokePath()
            ctx.setStrokeColor(UIColor(hex: 0x2A0F04, alpha: 0.8).cgColor)
            ctx.setLineWidth(1)
            ctx.addPath(outer.cgPath)
            ctx.strokePath()
            ctx.restoreGState()

            // --- Felt bed (under the cushions) ---
            let bed = CGRect(origin: tp(-cd, L + cd), size: CGSize(width: CGFloat(W + 2 * cd) * scale, height: CGFloat(L + 2 * cd) * scale))
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: 5, color: UIColor(white: 0, alpha: 0.8).cgColor)
            ctx.setFillColor(feltDark.cgColor)
            ctx.fill(bed)
            ctx.restoreGState()
            ctx.saveGState()
            ctx.clip(to: bed)
            let felt = CGRect(origin: tp(0, L), size: CGSize(width: CGFloat(W) * scale, height: CGFloat(L) * scale))
            let fc = CGPoint(x: felt.midX, y: felt.midY - felt.height * 0.04)
            GameArt.radialGradient(ctx, center: fc, radius: felt.height * 0.62,
                                   colors: [feltColor.shade(0.12), feltColor, feltDark], locations: [0, 0.5, 1])
            // Cloth: fine speckle + a faint diagonal weave.
            for _ in 0..<Int(felt.width * felt.height / 18) {
                let p = CGPoint(x: bed.minX + nz.next() * bed.width, y: bed.minY + nz.next() * bed.height)
                let light = nz.next() < 0.5
                ctx.setFillColor(UIColor(white: light ? 1 : 0, alpha: 0.035 + nz.next() * 0.04).cgColor)
                let r = 0.35 + nz.next() * 0.55
                ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
            }
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.018).cgColor)
            ctx.setLineWidth(0.6)
            var d: CGFloat = -bed.height
            while d < bed.width {
                ctx.move(to: CGPoint(x: bed.minX + d, y: bed.minY)); ctx.addLine(to: CGPoint(x: bed.minX + d + bed.height, y: bed.maxY))
                d += 3
            }
            ctx.strokePath()
            // Overhead lamp pools.
            for fy in [0.3, 0.7] as [CGFloat] {
                GameArt.radialGradient(ctx, center: CGPoint(x: felt.midX, y: felt.minY + felt.height * fy), radius: felt.width * 0.7,
                                       colors: [UIColor(white: 1, alpha: 0.07), UIColor(white: 1, alpha: 0)])
            }
            // Markings: head string, head + foot spots.
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.13).cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [4, 4])
            ctx.move(to: tp(0, T.headString)); ctx.addLine(to: tp(W, T.headString))
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            for spot in [T.footSpot, T.headSpot] {
                let p = tp(spot)
                ctx.setFillColor(UIColor(white: 1, alpha: 0.28).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - 2, y: p.y - 2, width: 4, height: 4))
            }
            ctx.restoreGState()

            // --- Cushions (rubber) ---
            let sideJawT = cd / 0.0495
            let cushions: [[Vec2]] = {
                var list: [[Vec2]] = []
                // Head and foot rails.
                list.append([Vec2(m, 0), Vec2(W - m, 0), Vec2(W - m + 0.047, -cd), Vec2(m - 0.047, -cd)])
                list.append([Vec2(m, L), Vec2(W - m, L), Vec2(W - m + 0.047, L + cd), Vec2(m - 0.047, L + cd)])
                // Long rails (4 halves).
                for right in [false, true] {
                    func mx(_ p: Vec2) -> Vec2 { right ? Vec2(W - p.x, p.y) : p }
                    let sj = 0.0242 * sideJawT
                    list.append([Vec2(0, m), Vec2(0, L / 2 - s), Vec2(-cd, L / 2 - s + sj), Vec2(-cd, m - 0.047)].map(mx))
                    list.append([Vec2(0, L / 2 + s), Vec2(0, L - m), Vec2(-cd, L - m + 0.047), Vec2(-cd, L / 2 + s - sj)].map(mx))
                }
                return list
            }()
            for poly in cushions {
                let path = CGMutablePath()
                path.addLines(between: poly.map { tp($0) })
                path.closeSubpath()
                ctx.saveGState()
                ctx.addPath(path)
                ctx.clip()
                let a = tp(poly[0]), b = tp(poly[3])
                let mid0 = CGPoint(x: (tp(poly[0]).x + tp(poly[1]).x) / 2, y: (tp(poly[0]).y + tp(poly[1]).y) / 2)
                let mid1 = CGPoint(x: (tp(poly[2]).x + tp(poly[3]).x) / 2, y: (tp(poly[2]).y + tp(poly[3]).y) / 2)
                _ = a; _ = b
                GameArt.linearGradient(ctx, in: path.boundingBox.insetBy(dx: -2, dy: -2),
                                       colors: [UIColor(hex: 0x0C6E3C), UIColor(hex: 0x12884F), UIColor(hex: 0x07482A)],
                                       locations: [0, 0.35, 1], start: mid0, end: mid1)
                ctx.restoreGState()
                // Nose highlight.
                ctx.setStrokeColor(UIColor(white: 1, alpha: 0.22).cgColor)
                ctx.setLineWidth(1)
                ctx.move(to: tp(poly[0])); ctx.addLine(to: tp(poly[1]))
                ctx.strokePath()
            }
            // Shadow cast by the cushions onto the felt.
            ctx.saveGState()
            ctx.clip(to: felt)
            ctx.setShadow(offset: CGSize(width: 0, height: 0), blur: 6, color: UIColor(white: 0, alpha: 0.55).cgColor)
            ctx.setStrokeColor(UIColor(white: 0, alpha: 0.35).cgColor)
            ctx.setLineWidth(2)
            ctx.stroke(felt.insetBy(dx: -1, dy: -1))
            ctx.restoreGState()

            // --- Pockets: leather cup + dark hole ---
            for (k, (c, r)) in holes.enumerated() {
                let p = tp(c), rr = CGFloat(r) * scale
                let cup = rr + 0.016 * scale
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor(white: 0, alpha: 0.6).cgColor)
                ctx.addEllipse(in: CGRect(x: p.x - cup, y: p.y - cup, width: cup * 2, height: cup * 2))
                ctx.clip()
                GameArt.radialGradient(ctx, center: p, radius: cup, colors: [UIColor(hex: 0x3A2416), UIColor(hex: 0x1E120A)],
                                       focus: CGPoint(x: p.x - cup * 0.3, y: p.y - cup * 0.3))
                ctx.restoreGState()
                // Stitch ring.
                ctx.setStrokeColor(UIColor(hex: 0xA87A4C, alpha: 0.55).cgColor)
                ctx.setLineWidth(0.8)
                ctx.setLineDash(phase: 0, lengths: [2, 2])
                let sr = rr + 0.009 * scale
                ctx.strokeEllipse(in: CGRect(x: p.x - sr, y: p.y - sr, width: sr * 2, height: sr * 2))
                ctx.setLineDash(phase: 0, lengths: [])
                // Hole with depth.
                ctx.saveGState()
                ctx.addEllipse(in: CGRect(x: p.x - rr, y: p.y - rr, width: rr * 2, height: rr * 2))
                ctx.clip()
                let inward = T.pocketAxis[k]
                GameArt.radialGradient(ctx, center: CGPoint(x: p.x + CGFloat(inward.x) * rr * 0.25, y: p.y - CGFloat(inward.y) * rr * 0.25),
                                       radius: rr * 1.1, colors: [UIColor(hex: 0x000000), UIColor(hex: 0x0B0705), UIColor(hex: 0x2A1A10)],
                                       locations: [0, 0.6, 1])
                ctx.restoreGState()
            }
            // Re-draw the cushion tips over the pocket cups so the jaws read cleanly.
            for poly in cushions {
                let path = CGMutablePath()
                path.addLines(between: poly.map { tp($0) })
                path.closeSubpath()
                ctx.saveGState()
                ctx.addPath(path)
                ctx.setStrokeColor(UIColor(hex: 0x06331C, alpha: 0.7).cgColor)
                ctx.setLineWidth(0.8)
                ctx.strokePath()
                ctx.restoreGState()
            }

            // --- Diamonds (pearl inlays) ---
            let woodMid = CGFloat(cd + (self.rail - cd) * 0.5)
            for dmd in T.diamonds {
                var p = tp(dmd)
                if dmd.x == 0 { p.x -= woodMid * scale } else if dmd.x == W { p.x += woodMid * scale }
                if dmd.y == 0 { p.y += woodMid * scale } else if dmd.y == L { p.y -= woodMid * scale }
                let h = max(2.6, 0.012 * scale)
                let path = CGMutablePath()
                path.move(to: CGPoint(x: p.x, y: p.y - h)); path.addLine(to: CGPoint(x: p.x + h * 0.62, y: p.y))
                path.addLine(to: CGPoint(x: p.x, y: p.y + h)); path.addLine(to: CGPoint(x: p.x - h * 0.62, y: p.y))
                path.closeSubpath()
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: 0.5), blur: 1, color: UIColor(white: 0, alpha: 0.6).cgColor)
                ctx.addPath(path)
                ctx.setFillColor(UIColor(hex: 0xF7EBD0).cgColor)
                ctx.fillPath()
                ctx.restoreGState()
                ctx.setFillColor(UIColor(white: 1, alpha: 0.9).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - h * 0.22, y: p.y - h * 0.5, width: h * 0.3, height: h * 0.45))
            }
        }
    }

    // MARK: Cue stick

    /// Cue stick pointing +x, tip at the right edge. `length` / `thick` in points.
    static func cue(length: CGFloat, thick: CGFloat) -> SKTexture {
        GameArt.texture("eb-cue-\(Int(length))-\(Int(thick * 10))", size: CGSize(width: length, height: thick)) { ctx, rect in
            let tipT = thick * 0.42, h = rect.height
            func y(_ x: CGFloat) -> CGFloat { // half thickness at x (taper)
                let t = x / rect.width
                return (thick - (thick - tipT) * pow(t, 1.4)) / 2
            }
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: h / 2 - y(0)))
            var x: CGFloat = 0
            while x <= rect.width { path.addLine(to: CGPoint(x: x, y: h / 2 - y(x))); x += 4 }
            path.addLine(to: CGPoint(x: rect.width, y: h / 2 - tipT / 2))
            path.addLine(to: CGPoint(x: rect.width, y: h / 2 + tipT / 2))
            x = rect.width
            while x >= 0 { path.addLine(to: CGPoint(x: x, y: h / 2 + y(x))); x -= 4 }
            path.closeSubpath()
            ctx.addPath(path)
            ctx.clip()
            // Lengthwise sections.
            let L = rect.width
            func band(_ a: CGFloat, _ b: CGFloat, _ colors: [UIColor]) {
                GameArt.linearGradient(ctx, in: CGRect(x: L * a, y: 0, width: L * (b - a), height: h), colors: colors,
                                       start: CGPoint(x: L * a, y: 0), end: CGPoint(x: L * b, y: 0))
            }
            band(0, 0.02, [UIColor(hex: 0x111111), UIColor(hex: 0x222222)])          // bumper
            band(0.02, 0.3, [UIColor(hex: 0x1C0E08), UIColor(hex: 0x3B1A0C)])        // butt
            band(0.3, 0.31, [UIColor(hex: 0xE8C77A), UIColor(hex: 0xC9A24F)])        // ring
            band(0.31, 0.5, [UIColor(hex: 0x2A140A), UIColor(hex: 0x5A2D14)])        // forearm
            band(0.5, 0.515, [UIColor(hex: 0xF2EAD8), UIColor(hex: 0xD8CBB0)])       // joint
            band(0.515, 0.975, [UIColor(hex: 0xE8C48E), UIColor(hex: 0xF6DFB4)])     // maple shaft
            band(0.975, 0.992, [UIColor(hex: 0xFFFFFF), UIColor(hex: 0xEDEDED)])     // ferrule
            band(0.992, 1.0, [UIColor(hex: 0x2F8CFF), UIColor(hex: 0x1D5FD0)])       // chalked tip
            // Wrap texture on the butt.
            ctx.setStrokeColor(UIColor(white: 0, alpha: 0.35).cgColor)
            ctx.setLineWidth(0.7)
            var wx = L * 0.06
            while wx < L * 0.27 { ctx.move(to: CGPoint(x: wx, y: 0)); ctx.addLine(to: CGPoint(x: wx + h * 0.6, y: h)); wx += 2.2 }
            ctx.strokePath()
            // Inlay points on the forearm.
            ctx.setFillColor(UIColor(hex: 0xF0D9A0, alpha: 0.9).cgColor)
            for i in 0..<2 {
                let base = L * 0.31, tipX = L * (0.44 + 0.02 * CGFloat(i))
                let p = CGMutablePath()
                p.move(to: CGPoint(x: base, y: h * (i == 0 ? 0.2 : 0.8)))
                p.addLine(to: CGPoint(x: tipX, y: h / 2))
                p.addLine(to: CGPoint(x: base, y: h / 2))
                p.closeSubpath()
                ctx.addPath(p)
                ctx.fillPath()
            }
            // Cylinder shading across the thickness.
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(white: 1, alpha: 0.45), UIColor(white: 1, alpha: 0),
                                                           UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0.45)],
                                   locations: [0, 0.35, 0.55, 1], start: .zero, end: CGPoint(x: 0, y: h))
        }
    }

    // MARK: Controls

    static func powerTrack(size: CGSize) -> SKTexture {
        GameArt.texture("eb-power-track-\(Int(size.width))x\(Int(size.height))", size: size) { ctx, rect in
            let body = UIBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: rect.width / 2)
            ctx.saveGState()
            ctx.addPath(body.cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x120A2A), UIColor(hex: 0x261A55), UIColor(hex: 0x120A2A)],
                                   locations: [0, 0.5, 1], start: .zero, end: CGPoint(x: rect.width, y: 0))
            // Tick marks.
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.18).cgColor)
            ctx.setLineWidth(1)
            let inner = rect.insetBy(dx: 0, dy: rect.width * 0.55)
            for i in 0...10 {
                let y = inner.minY + inner.height * CGFloat(i) / 10
                let w: CGFloat = i % 5 == 0 ? rect.width * 0.5 : rect.width * 0.28
                ctx.move(to: CGPoint(x: rect.midX - w / 2, y: y)); ctx.addLine(to: CGPoint(x: rect.midX + w / 2, y: y))
            }
            ctx.strokePath()
            ctx.restoreGState()
            ctx.setStrokeColor(UIColor(hex: 0x6A55C8).cgColor)
            ctx.setLineWidth(2)
            ctx.addPath(body.cgPath)
            ctx.strokePath()
        }
    }

    /// Power gradient (top = soft, bottom = full) — shown cropped to the pull amount.
    static func powerFill(size: CGSize) -> SKTexture {
        GameArt.texture("eb-power-fill-\(Int(size.width))x\(Int(size.height))", size: size) { ctx, rect in
            ctx.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: 4, dy: 4), cornerRadius: (rect.width - 8) / 2).cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x2BD67B), UIColor(hex: 0xFFE14D), UIColor(hex: 0xFF8A1F),
                                                           UIColor(hex: 0xFF3B4E)],
                                   locations: [0, 0.45, 0.72, 1], start: .zero, end: CGPoint(x: 0, y: rect.height))
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(white: 1, alpha: 0.35), UIColor(white: 1, alpha: 0),
                                                           UIColor(white: 0, alpha: 0.2)],
                                   locations: [0, 0.5, 1], start: .zero, end: CGPoint(x: rect.width, y: 0))
        }
    }

    /// Grip knob of the power bar (chevrons point down: pull).
    static func powerKnob(size: CGSize) -> SKTexture {
        GameArt.texture("eb-power-knob-\(Int(size.width))x\(Int(size.height))", size: size) { ctx, rect in
            let r = rect.insetBy(dx: 1.5, dy: 1.5)
            let body = UIBezierPath(roundedRect: r, cornerRadius: r.height * 0.45)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 3, color: UIColor(white: 0, alpha: 0.5).cgColor)
            ctx.addPath(body.cgPath)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(body.cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: r, colors: [UIColor(white: 1, alpha: 1), UIColor(hex: 0xD6D0EE)],
                                   start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY))
            ctx.restoreGState()
            // Grip lines at both ends (the middle shows the power number while dragging).
            ctx.setStrokeColor(UIColor(hex: 0x8C7FD0).cgColor)
            ctx.setLineWidth(1.2)
            for side in [r.minX + 5, r.maxX - 9] {
                for i in 0..<3 {
                    let y = r.midY - 4 + CGFloat(i) * 4
                    ctx.move(to: CGPoint(x: side, y: y)); ctx.addLine(to: CGPoint(x: side + 4, y: y))
                }
            }
            ctx.strokePath()
            // Small down arrow: pull.
            ctx.setFillColor(UIColor(hex: 0x5A46B8).cgColor)
            let a = CGMutablePath()
            a.move(to: CGPoint(x: r.midX - 5, y: r.midY - 2.5)); a.addLine(to: CGPoint(x: r.midX + 5, y: r.midY - 2.5))
            a.addLine(to: CGPoint(x: r.midX, y: r.midY + 4)); a.closeSubpath()
            ctx.addPath(a)
            ctx.fillPath()
        }
    }

    /// Knob face while dragging (no arrow; the stage writes the power number on it).
    static func powerKnobPlain(size: CGSize) -> SKTexture {
        GameArt.texture("eb-power-knob-plain-\(Int(size.width))x\(Int(size.height))", size: size) { ctx, rect in
            let r = rect.insetBy(dx: 1.5, dy: 1.5)
            let body = UIBezierPath(roundedRect: r, cornerRadius: r.height * 0.45)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 3, color: UIColor(white: 0, alpha: 0.5).cgColor)
            ctx.addPath(body.cgPath)
            ctx.setFillColor(UIColor(hex: 0xFFC83D).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(body.cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: r, colors: [UIColor(hex: 0xFFE38A), UIColor(hex: 0xF5A623)],
                                   start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY))
            ctx.restoreGState()
        }
    }

    /// Fine-tune wheel body (a vertical cylinder seen from the front).
    static func wheel(size: CGSize) -> SKTexture {
        GameArt.texture("eb-wheel-\(Int(size.width))x\(Int(size.height))", size: size) { ctx, rect in
            let body = UIBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: rect.width * 0.35)
            ctx.saveGState()
            ctx.addPath(body.cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x120A2A), UIColor(hex: 0x6A5BC0), UIColor(hex: 0x120A2A)],
                                   locations: [0, 0.5, 1], start: .zero, end: CGPoint(x: 0, y: rect.height))
            ctx.restoreGState()
            ctx.setStrokeColor(UIColor(hex: 0x6A55C8).cgColor)
            ctx.setLineWidth(2)
            ctx.addPath(body.cgPath)
            ctx.strokePath()
        }
    }

    /// Spin control: a big glossy cue-ball face with a crosshair (texture is `d + 8` square for the rim).
    static func spinBall(diameter d: CGFloat) -> SKTexture {
        GameArt.texture("eb-spin-ball-\(Int(d))", size: CGSize(width: d + 8, height: d + 8)) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY), r = d / 2
            let disc = CGRect(x: c.x - r, y: c.y - r, width: d, height: d)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 3, color: UIColor(white: 0, alpha: 0.55).cgColor)
            ctx.setFillColor(UIColor(hex: 0x6A55C8).cgColor)
            ctx.fillEllipse(in: disc.insetBy(dx: -2, dy: -2))
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addEllipse(in: disc)
            ctx.clip()
            GameArt.radialGradient(ctx, center: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.4), radius: r * 1.5,
                                   colors: [UIColor.white, ivory, UIColor(hex: 0xC9C2B0)], locations: [0, 0.45, 1])
            // Crosshair + the "natural roll" center ring.
            ctx.setStrokeColor(UIColor(hex: 0x3A2A8A, alpha: 0.28).cgColor)
            ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: c.x, y: c.y - r * 0.8)); ctx.addLine(to: CGPoint(x: c.x, y: c.y + r * 0.8))
            ctx.move(to: CGPoint(x: c.x - r * 0.5, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + r * 0.5, y: c.y))
            ctx.strokePath()
            ctx.strokeEllipse(in: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7))
            // Tiny up / down chevrons (follow / draw).
            ctx.setFillColor(UIColor(hex: 0x3A2A8A, alpha: 0.45).cgColor)
            for sgn in [-1.0, 1.0] as [CGFloat] {
                let y0 = c.y + sgn * r * 0.86, y1 = c.y + sgn * r * 0.64
                ctx.move(to: CGPoint(x: c.x, y: y0)); ctx.addLine(to: CGPoint(x: c.x + 3.5, y: y1))
                ctx.addLine(to: CGPoint(x: c.x - 3.5, y: y1)); ctx.closePath()
            }
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    /// Where the cue tip hits the cue ball (the spin control's dot).
    static let spinDot: SKTexture = GameArt.texture("eb-spin-dot", size: CGSize(width: 11, height: 11)) { ctx, rect in
        let r = rect.insetBy(dx: 1, dy: 1)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: r)
        GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX - 1, y: rect.midY - 1), radius: r.width / 2 - 1,
                               colors: [UIColor(hex: 0xFF6B6B), UIColor(hex: 0xD61F2C)])
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.4)
        ctx.strokeEllipse(in: r.insetBy(dx: 0.7, dy: 0.7))
    }

    static func rib(width: CGFloat) -> SKTexture {
        GameArt.texture("eb-rib-\(Int(width))", size: CGSize(width: width, height: 3)) { ctx, rect in
            ctx.setFillColor(UIColor(white: 1, alpha: 0.75).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: rect.width, height: 1.2))
            ctx.setFillColor(UIColor(white: 0, alpha: 0.55).cgColor)
            ctx.fill(CGRect(x: 0, y: 1.2, width: rect.width, height: 1.8))
        }
    }

    // MARK: Markers & effects

    static func ring(diameter d: CGFloat, color: UIColor, width w: CGFloat, key: String) -> SKTexture {
        GameArt.texture("eb-ring-\(key)", size: CGSize(width: d + 8, height: d + 8)) { ctx, rect in
            let r = rect.insetBy(dx: 4 + w / 2, dy: 4 + w / 2)
            ctx.setShadow(offset: .zero, blur: 4, color: color.withAlphaComponent(0.9).cgColor)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w)
            ctx.strokeEllipse(in: r)
        }
    }

    static func glow(diameter d: CGFloat, color: UIColor, key: String) -> SKTexture {
        GameArt.texture("eb-glow-\(key)", size: CGSize(width: d, height: d)) { ctx, rect in
            GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                                   colors: [color.withAlphaComponent(0.9), color.withAlphaComponent(0.35), color.withAlphaComponent(0)],
                                   locations: [0, 0.4, 1])
        }
    }

    static let spark: SKTexture = GameArt.texture("eb-spark", size: CGSize(width: 12, height: 12), scale: 2) { ctx, rect in
        GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                               colors: [UIColor(white: 1, alpha: 1), UIColor(white: 1, alpha: 0.5), UIColor(white: 1, alpha: 0)],
                               locations: [0, 0.3, 1])
    }

    /// A chunky popup pill with text (e.g. "FOUL · Scratch", "Stripes!").
    static func pill(_ text: String, fontSize: CGFloat, color: UIColor, textColor: UIColor = .white) -> SKTexture {
        let font = Theme.font(fontSize, .black)
        let tw = (text as NSString).size(withAttributes: [.font: font]).width
        let size = CGSize(width: ceil(tw + fontSize * 1.5), height: ceil(fontSize * 1.9))
        let hex = color.ebHexKey
        return GameArt.texture("eb-pill-\(text)-\(Int(fontSize))-\(hex)", size: CGSize(width: size.width + 8, height: size.height + 10)) { ctx, rect in
            let r = CGRect(x: 4, y: 3, width: size.width, height: size.height)
            let body = UIBezierPath(roundedRect: r, cornerRadius: r.height / 2)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 4, color: UIColor(white: 0, alpha: 0.45).cgColor)
            ctx.setFillColor(color.shade(-0.35).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: r.offsetBy(dx: 0, dy: 2.5), cornerRadius: r.height / 2).cgPath)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(body.cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: r, colors: [color.shade(0.25), color], start: CGPoint(x: 0, y: r.minY),
                                   end: CGPoint(x: 0, y: r.maxY))
            GameArt.linearGradient(ctx, in: CGRect(x: r.minX, y: r.minY, width: r.width, height: r.height * 0.45),
                                   colors: [UIColor(white: 1, alpha: 0.35), UIColor(white: 1, alpha: 0.05)],
                                   start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.minY + r.height * 0.45))
            ctx.restoreGState()
            GameArt.drawText(text, font: font, color: textColor, center: CGPoint(x: r.midX, y: r.midY), in: ctx)
        }
    }

    /// Small flat ball icon for the trays (UIKit drawing of the shared ball art).
    static func trayBall(_ n: Int, diameter d: CGFloat) -> SKTexture {
        GameArt.texture("eb-tray-\(n)-\(Int(d * 10))", size: CGSize(width: d, height: d)) { ctx, rect in
            EightBallArt.drawBall(ctx, number: n, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2 - 0.5)
        }
    }

    static func traySocket(diameter d: CGFloat) -> SKTexture {
        GameArt.texture("eb-socket-\(Int(d * 10))", size: CGSize(width: d, height: d)) { ctx, rect in
            let r = rect.insetBy(dx: 1, dy: 1)
            ctx.setFillColor(UIColor(white: 0, alpha: 0.35).cgColor)
            ctx.fillEllipse(in: r)
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.12).cgColor)
            ctx.setLineWidth(1)
            ctx.strokeEllipse(in: r)
        }
    }

    /// Tray capsule; `accent` (the shooter's seat color) gets a brighter rim + glow.
    static func trayBack(size: CGSize, accent: UIColor? = nil) -> SKTexture {
        let key = "eb-tray-back-\(Int(size.width))x\(Int(size.height))-\(accent?.ebHexKey ?? "off")"
        return GameArt.texture(key, size: CGSize(width: size.width + 8, height: size.height + 8)) { ctx, rect in
            let r = rect.insetBy(dx: 4.5, dy: 4.5)
            let body = UIBezierPath(roundedRect: r, cornerRadius: r.height / 2)
            ctx.saveGState()
            if let accent { ctx.setShadow(offset: .zero, blur: 5, color: accent.withAlphaComponent(0.8).cgColor) }
            ctx.addPath(body.cgPath)
            ctx.setFillColor(UIColor(hex: 0x0E0824, alpha: accent == nil ? 0.7 : 0.85).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(body.cgPath)
            ctx.setStrokeColor((accent ?? UIColor(hex: 0x4B3A93, alpha: 0.8)).cgColor)
            ctx.setLineWidth(accent == nil ? 1 : 1.6)
            ctx.strokePath()
        }
    }

    /// "Hand" badge for ball in hand.
    static let handBadge: SKTexture = GameArt.texture("eb-hand", size: CGSize(width: 22, height: 22)) { ctx, rect in
        ctx.setFillColor(UIColor(hex: 0xFFC83D).cgColor)
        ctx.fillEllipse(in: rect.insetBy(dx: 1, dy: 1))
        ctx.setStrokeColor(UIColor(hex: 0x8A5A00).cgColor)
        ctx.setLineWidth(1.6)
        ctx.setLineCap(.round)
        // Four-way move arrows.
        let c = CGPoint(x: rect.midX, y: rect.midY), a: CGFloat = 6.5, h: CGFloat = 2.6
        for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] as [(CGFloat, CGFloat)] {
            let tip = CGPoint(x: c.x + dx * a, y: c.y + dy * a)
            ctx.move(to: c); ctx.addLine(to: tip)
            ctx.move(to: CGPoint(x: tip.x - dx * h + dy * h, y: tip.y - dy * h + dx * h)); ctx.addLine(to: tip)
            ctx.addLine(to: CGPoint(x: tip.x - dx * h - dy * h, y: tip.y - dy * h - dx * h))
        }
        ctx.strokePath()
    }
}

extension UIColor {
    /// Stable cache key for a color (art only).
    var ebHexKey: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255), Int(a * 255))
    }
}
