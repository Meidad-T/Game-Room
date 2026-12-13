import SpriteKit

/// Code-drawn art for the 8 Ball stage in the "Dusk & calm" look (docs/DESIGN.md): a dim dusk room, a flat
/// dark-walnut table with teal felt under one warm lamp, a slim flat cue, frosted-glass controls and pills.
/// All drawings are cached textures (GameArt.texture) keyed by their size. Rendering only.
enum EightBallStageArt {
    typealias T = EightBallTable
    typealias D = Theme.Dusk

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

    // MARK: Palette (table + chrome)

    /// Felt: calm teal-green, lighter under the lamp, deeper toward the rails.
    static let feltLight = UIColor(hex: 0x2B8270)
    static let feltColor = UIColor(hex: 0x226C5D)
    static let feltDark = UIColor(hex: 0x174B42)
    static let cushion = UIColor(hex: 0x1A5A4D)
    /// Rails: flat dark walnut.
    static let wood = UIColor(hex: 0x2F2320)
    static let woodLight = UIColor(hex: 0x3D2E29)
    static let pocket = UIColor(hex: 0x0B0A12)
    static let ivory = UIColor(hex: 0xF4EFE4)
    static let inkText = UIColor(hex: 0x1B1A24)

    /// Frosted glass (SpriteKit approximation): ink @ 55 % + a white hairline.
    static let glassFill = D.ink.withAlphaComponent(0.58)
    static let glassEdge = UIColor(white: 1, alpha: 0.12)

    static func glass(_ ctx: CGContext, _ path: UIBezierPath, fill: UIColor = glassFill, edge: UIColor = glassEdge,
                      lineWidth: CGFloat = 1) {
        ctx.addPath(path.cgPath)
        ctx.setFillColor(fill.cgColor)
        ctx.fillPath()
        ctx.addPath(path.cgPath)
        ctx.setStrokeColor(edge.cgColor)
        ctx.setLineWidth(lineWidth)
        ctx.strokePath()
    }

    /// Continuous-corner rounded rect / capsule path.
    static func capsule(_ r: CGRect, radius: CGFloat? = nil) -> UIBezierPath {
        UIBezierPath(roundedRect: r, cornerRadius: radius ?? min(r.width, r.height) / 2)
    }

    // MARK: Room background

    static func background(size: CGSize, tableCenter: CGPoint, tableSize: CGSize) -> SKTexture {
        let key = "eb2-room-\(Int(size.width))x\(Int(size.height))-\(Int(tableCenter.x))-\(Int(tableCenter.y))-\(Int(tableSize.width))"
        return GameArt.texture(key, size: size, scale: 1) { ctx, rect in
            // Deep, quiet dusk: a little lighter at the top, darkest at the floor.
            FlatArt.sky(ctx, rect, top: D.skyMid.shade(-0.18), mid: UIColor(hex: 0x1A1838), low: D.skyTop)
            // UIKit y-down: convert the scene table center.
            let c = CGPoint(x: tableCenter.x, y: rect.height - tableCenter.y)
            // The one warm light: a lamp hanging over the table.
            FlatArt.glow(ctx, center: CGPoint(x: c.x, y: c.y - tableSize.height * 0.1), radius: max(rect.width, rect.height) * 0.62,
                         color: D.glow, strength: 0.09)
            FlatArt.glow(ctx, center: CGPoint(x: c.x, y: rect.height), radius: rect.width * 0.9, color: D.skyLow, strength: 0.18)
            // Soft contact shadow under the table (low, wide, no hard edge).
            let sh = CGRect(x: c.x - tableSize.width / 2 - 2, y: c.y - tableSize.height / 2 + 4,
                            width: tableSize.width + 4, height: tableSize.height + 6)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 26, color: UIColor(white: 0, alpha: 0.55).cgColor)
            ctx.setFillColor(D.ink.cgColor)
            ctx.addPath(capsule(sh, radius: 0.07 * tableSize.width / CGFloat(T.width + 2 * rail)).cgPath)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    // MARK: Table

    /// The whole table (wood, cushions, felt, pockets, diamonds) at `scale` points per meter.
    /// Texture covers table x in -rail...W+rail, y in -rail...L+rail.
    static func table(scale: CGFloat) -> SKTexture {
        let rail = CGFloat(self.rail)
        let size = CGSize(width: (CGFloat(T.width) + 2 * rail) * scale, height: (CGFloat(T.length) + 2 * rail) * scale)
        return GameArt.texture("eb2-table-\(Int(scale * 100))", size: size) { ctx, rect in
            func tp(_ x: Double, _ y: Double) -> CGPoint {
                CGPoint(x: (CGFloat(x) + rail) * scale, y: (CGFloat(T.length) + rail - CGFloat(y)) * scale)
            }
            func tp(_ v: Vec2) -> CGPoint { tp(v.x, v.y) }
            let W = T.width, L = T.length, cd = cushionDepth, m = T.cornerMouth, s = T.sideMouth
            let outer = capsule(rect.insetBy(dx: 0.5, dy: 0.5), radius: 0.07 * scale)
            let center = CGPoint(x: rect.midX, y: rect.midY)

            // Elliptical lamp pool (the table is 2:1, so stretch the radial gradient along its length).
            func lampPool(_ colors: [UIColor], locations: [CGFloat], radius: CGFloat) {
                ctx.saveGState()
                ctx.translateBy(x: center.x, y: center.y - rect.height * 0.03)
                ctx.scaleBy(x: 1, y: 1.75)
                GameArt.radialGradient(ctx, center: .zero, radius: radius, colors: colors, locations: locations)
                ctx.restoreGState()
            }

            // --- Rails: flat dark walnut, faintly lit by the lamp ---
            ctx.saveGState()
            ctx.addPath(outer.cgPath)
            ctx.clip()
            ctx.setFillColor(wood.cgColor)
            ctx.fill(rect)
            lampPool([woodLight, wood], locations: [0, 1], radius: rect.width * 0.75)
            ctx.restoreGState()
            // A single quiet hairline on the outer edge (no bevel).
            ctx.addPath(capsule(rect.insetBy(dx: 1, dy: 1), radius: 0.068 * scale).cgPath)
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.06).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()

            // --- Felt bed (under the cushions) with a soft lamp vignette, no cloth texture ---
            let bed = CGRect(origin: tp(-cd, L + cd), size: CGSize(width: CGFloat(W + 2 * cd) * scale, height: CGFloat(L + 2 * cd) * scale))
            ctx.saveGState()
            ctx.clip(to: bed)
            ctx.setFillColor(feltDark.cgColor)
            ctx.fill(bed)
            lampPool([feltLight, feltColor, feltDark], locations: [0, 0.55, 1], radius: bed.width * 0.78)
            // Warm lamp tint at the very center.
            lampPool([D.glow.withAlphaComponent(0.07), D.glow.withAlphaComponent(0)], locations: [0, 1], radius: bed.width * 0.5)
            // Markings: head string + spots, barely there.
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.08).cgColor)
            ctx.setLineWidth(1)
            ctx.setLineDash(phase: 0, lengths: [3, 5])
            ctx.move(to: tp(0, T.headString)); ctx.addLine(to: tp(W, T.headString))
            ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            for spot in [T.footSpot, T.headSpot] {
                let p = tp(spot)
                ctx.setFillColor(UIColor(white: 1, alpha: 0.2).cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3))
            }
            ctx.restoreGState()

            // --- Cushions: one flat tone, a hairline on the nose ---
            let sideJawT = cd / 0.0495
            let cushions: [[Vec2]] = {
                var list: [[Vec2]] = []
                list.append([Vec2(m, 0), Vec2(W - m, 0), Vec2(W - m + 0.047, -cd), Vec2(m - 0.047, -cd)])
                list.append([Vec2(m, L), Vec2(W - m, L), Vec2(W - m + 0.047, L + cd), Vec2(m - 0.047, L + cd)])
                for right in [false, true] {
                    func mx(_ p: Vec2) -> Vec2 { right ? Vec2(W - p.x, p.y) : p }
                    let sj = 0.0242 * sideJawT
                    list.append([Vec2(0, m), Vec2(0, L / 2 - s), Vec2(-cd, L / 2 - s + sj), Vec2(-cd, m - 0.047)].map(mx))
                    list.append([Vec2(0, L / 2 + s), Vec2(0, L - m), Vec2(-cd, L - m + 0.047), Vec2(-cd, L / 2 + s - sj)].map(mx))
                }
                return list
            }()

            // --- Pockets: simple dark circles (drawn before the cushions so the jaws read cleanly) ---
            for (c, r) in holes {
                let p = tp(c), rr = CGFloat(r) * scale
                ctx.setFillColor(pocket.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - rr, y: p.y - rr, width: rr * 2, height: rr * 2))
            }
            for poly in cushions {
                let path = CGMutablePath()
                path.addLines(between: poly.map { tp($0) })
                path.closeSubpath()
                ctx.addPath(path)
                ctx.setFillColor(cushion.cgColor)
                ctx.fillPath()
                ctx.setStrokeColor(UIColor(white: 1, alpha: 0.1).cgColor)
                ctx.setLineWidth(1)
                ctx.move(to: tp(poly[0])); ctx.addLine(to: tp(poly[1]))
                ctx.strokePath()
            }
            // A whisper of shade where the cushions meet the felt.
            ctx.saveGState()
            let felt = CGRect(origin: tp(0, L), size: CGSize(width: CGFloat(W) * scale, height: CGFloat(L) * scale))
            ctx.clip(to: felt)
            ctx.setShadow(offset: .zero, blur: 4, color: UIColor(white: 0, alpha: 0.35).cgColor)
            ctx.setStrokeColor(UIColor(white: 0, alpha: 0.2).cgColor)
            ctx.setLineWidth(1.5)
            ctx.stroke(felt.insetBy(dx: -1, dy: -1))
            ctx.restoreGState()

            // --- Diamonds: small flat warm markers on the wood ---
            let woodMid = CGFloat(cd + (self.rail - cd) * 0.5)
            ctx.setFillColor(D.glow.withAlphaComponent(0.55).cgColor)
            for dmd in T.diamonds {
                var p = tp(dmd)
                if dmd.x == 0 { p.x -= woodMid * scale } else if dmd.x == W { p.x += woodMid * scale }
                if dmd.y == 0 { p.y += woodMid * scale } else if dmd.y == L { p.y -= woodMid * scale }
                let h = max(2.2, 0.0085 * scale)
                ctx.move(to: CGPoint(x: p.x, y: p.y - h)); ctx.addLine(to: CGPoint(x: p.x + h * 0.6, y: p.y))
                ctx.addLine(to: CGPoint(x: p.x, y: p.y + h)); ctx.addLine(to: CGPoint(x: p.x - h * 0.6, y: p.y))
                ctx.closePath()
            }
            ctx.fillPath()
        }
    }

    // MARK: Cue stick

    /// Slim flat cue pointing +x, tip at the right edge. `length` / `thick` in points.
    static func cue(length: CGFloat, thick: CGFloat) -> SKTexture {
        GameArt.texture("eb2-cue-\(Int(length))-\(Int(thick * 10))", size: CGSize(width: length, height: thick)) { ctx, rect in
            let tipT = thick * 0.5, h = rect.height
            func half(_ x: CGFloat) -> CGFloat { // half thickness at x (gentle taper)
                let t = x / rect.width
                return (thick - (thick - tipT) * pow(t, 1.3)) / 2
            }
            let path = CGMutablePath()
            path.move(to: CGPoint(x: h * 0.25, y: h / 2 - half(0)))
            var x: CGFloat = 0
            while x <= rect.width { path.addLine(to: CGPoint(x: x, y: h / 2 - half(x))); x += 4 }
            path.addLine(to: CGPoint(x: rect.width, y: h / 2 - tipT / 2))
            path.addLine(to: CGPoint(x: rect.width, y: h / 2 + tipT / 2))
            x = rect.width
            while x >= 0 { path.addLine(to: CGPoint(x: x, y: h / 2 + half(x))); x -= 4 }
            path.closeSubpath()
            ctx.addPath(path)
            ctx.clip()
            let L = rect.width
            func band(_ a: CGFloat, _ b: CGFloat, _ c: UIColor) {
                ctx.setFillColor(c.cgColor)
                ctx.fill(CGRect(x: L * a, y: 0, width: L * (b - a) + 0.5, height: h))
            }
            band(0, 0.30, wood)                          // butt
            band(0.30, 0.306, D.glow)                    // thin warm ring
            band(0.306, 0.5, UIColor(hex: 0x4A3830))     // forearm
            band(0.5, 0.507, ivory)                      // joint
            band(0.507, 0.976, UIColor(hex: 0xE6D5B5))   // maple shaft
            band(0.976, 0.992, ivory)                    // ferrule
            band(0.992, 1.0, UIColor(hex: 0x5E7FA8))     // chalked tip
            // One soft shade: the lower half a touch darker.
            ctx.setFillColor(UIColor(white: 0, alpha: 0.14).cgColor)
            ctx.fill(CGRect(x: 0, y: h / 2, width: L, height: h / 2))
        }
    }

    // MARK: Controls (frosted glass)

    static func powerTrack(size: CGSize) -> SKTexture {
        GameArt.texture("eb2-power-track-\(Int(size.width))x\(Int(size.height))", size: size) { ctx, rect in
            glass(ctx, capsule(rect.insetBy(dx: 0.5, dy: 0.5)))
            // Quarter ticks.
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.14).cgColor)
            ctx.setLineWidth(1)
            let inner = rect.insetBy(dx: 0, dy: 15)
            for i in 1...3 {
                let y = inner.minY + inner.height * CGFloat(i) / 4
                ctx.move(to: CGPoint(x: rect.midX - 4, y: y)); ctx.addLine(to: CGPoint(x: rect.midX + 4, y: y))
            }
            ctx.strokePath()
        }
    }

    /// Power gradient (top = soft, bottom = full) — shown cropped to the pull amount.
    static func powerFill(size: CGSize) -> SKTexture {
        GameArt.texture("eb2-power-fill-\(Int(size.width))x\(Int(size.height))", size: size) { ctx, rect in
            ctx.addPath(capsule(rect.insetBy(dx: 3, dy: 3)).cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect, colors: [D.glow.withAlphaComponent(0.85), D.coral, D.rose],
                                   locations: [0, 0.6, 1], start: .zero, end: CGPoint(x: 0, y: rect.height))
        }
    }

    /// Grip knob of the power bar: a white pill with a small grabber (pull it down).
    static func powerKnob(size: CGSize) -> SKTexture {
        GameArt.texture("eb2-power-knob-\(Int(size.width))x\(Int(size.height))", size: size) { ctx, rect in
            let r = rect.insetBy(dx: 2, dy: 2)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor(white: 0, alpha: 0.3).cgColor)
            ctx.addPath(capsule(r).cgPath)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            // Grabber lines + a tiny down chevron.
            ctx.setStrokeColor(inkText.withAlphaComponent(0.28).cgColor)
            ctx.setLineWidth(1.2)
            ctx.setLineCap(.round)
            for dy in [-3.0, 0.0] as [CGFloat] {
                ctx.move(to: CGPoint(x: r.midX - 6, y: r.midY + dy - 1)); ctx.addLine(to: CGPoint(x: r.midX + 6, y: r.midY + dy - 1))
            }
            ctx.move(to: CGPoint(x: r.midX - 3.5, y: r.midY + 3)); ctx.addLine(to: CGPoint(x: r.midX, y: r.midY + 5.5))
            ctx.addLine(to: CGPoint(x: r.midX + 3.5, y: r.midY + 3))
            ctx.strokePath()
        }
    }

    /// Knob face while dragging (plain; the stage writes the power number on it).
    static func powerKnobPlain(size: CGSize) -> SKTexture {
        GameArt.texture("eb2-power-knob-plain-\(Int(size.width))x\(Int(size.height))", size: size) { ctx, rect in
            let r = rect.insetBy(dx: 2, dy: 2)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor(white: 0, alpha: 0.3).cgColor)
            ctx.addPath(capsule(r).cgPath)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    /// Fine-tune wheel body: a glass capsule with a center notch.
    static func wheel(size: CGSize) -> SKTexture {
        GameArt.texture("eb2-wheel-\(Int(size.width))x\(Int(size.height))", size: size) { ctx, rect in
            glass(ctx, capsule(rect.insetBy(dx: 0.5, dy: 0.5), radius: 14))
            // Center notches on both sides.
            ctx.setFillColor(D.glow.withAlphaComponent(0.8).cgColor)
            ctx.fill(CGRect(x: rect.minX + 1, y: rect.midY - 0.75, width: 3, height: 1.5))
            ctx.fill(CGRect(x: rect.maxX - 4, y: rect.midY - 0.75, width: 3, height: 1.5))
        }
    }

    /// Spin control: a flat cue-ball face on a glass disc (texture is `d + 8` square).
    static func spinBall(diameter d: CGFloat) -> SKTexture {
        GameArt.texture("eb2-spin-ball-\(Int(d))", size: CGSize(width: d + 8, height: d + 8)) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY), r = d / 2
            glass(ctx, UIBezierPath(ovalIn: CGRect(x: c.x - r - 3.5, y: c.y - r - 3.5, width: d + 7, height: d + 7)))
            FlatArt.flatBall(ctx, center: c, radius: r - 1, color: ivory, shade: 0.1)
            // Crosshair + the "natural roll" center ring.
            ctx.setStrokeColor(inkText.withAlphaComponent(0.16).cgColor)
            ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: c.x, y: c.y - r * 0.78)); ctx.addLine(to: CGPoint(x: c.x, y: c.y + r * 0.78))
            ctx.move(to: CGPoint(x: c.x - r * 0.45, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + r * 0.45, y: c.y))
            ctx.strokePath()
            ctx.strokeEllipse(in: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7))
        }
    }

    /// Where the cue tip hits the cue ball (the spin control's dot).
    static let spinDot: SKTexture = GameArt.texture("eb2-spin-dot", size: CGSize(width: 11, height: 11)) { ctx, rect in
        let r = rect.insetBy(dx: 1, dy: 1)
        ctx.setFillColor(D.coral.cgColor)
        ctx.fillEllipse(in: r)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(1.2)
        ctx.strokeEllipse(in: r.insetBy(dx: 0.6, dy: 0.6))
    }

    /// One rib of the fine-tune wheel (a hairline).
    static func rib(width: CGFloat) -> SKTexture {
        GameArt.texture("eb2-rib-\(Int(width))", size: CGSize(width: width, height: 3)) { ctx, rect in
            ctx.setFillColor(UIColor(white: 1, alpha: 0.55).cgColor)
            ctx.fill(CGRect(x: 0, y: 1, width: rect.width, height: 1))
        }
    }

    // MARK: Markers & effects

    /// A thin flat ring (no glow) — markers, ball-in-hand, bursts.
    static func ring(diameter d: CGFloat, color: UIColor, width w: CGFloat, key: String) -> SKTexture {
        GameArt.texture("eb2-ring-\(key)-\(color.ebHexKey)-\(Int(w * 10))", size: CGSize(width: d + 8, height: d + 8)) { ctx, rect in
            let r = rect.insetBy(dx: 4 + w / 2, dy: 4 + w / 2)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(w)
            ctx.strokeEllipse(in: r)
        }
    }

    static func glow(diameter d: CGFloat, color: UIColor, key: String) -> SKTexture {
        GameArt.texture("eb2-glow-\(key)", size: CGSize(width: d, height: d)) { ctx, rect in
            GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                                   colors: [color.withAlphaComponent(0.6), color.withAlphaComponent(0.2), color.withAlphaComponent(0)],
                                   locations: [0, 0.45, 1])
        }
    }

    static let spark: SKTexture = GameArt.texture("eb2-spark", size: CGSize(width: 12, height: 12), scale: 2) { ctx, rect in
        GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                               colors: [UIColor(white: 1, alpha: 0.9), UIColor(white: 1, alpha: 0.35), UIColor(white: 1, alpha: 0)],
                               locations: [0, 0.35, 1])
    }

    /// A small frosted-glass pill with SF Pro text and an optional colored status dot
    /// (e.g. "Nice shot", "Foul · Scratch"). `strong` = a slightly denser glass for popups over busy felt.
    static func pill(_ text: String, fontSize: CGFloat, dot: UIColor?, strong: Bool = false,
                     textColor: UIColor = UIColor(white: 1, alpha: 0.92)) -> SKTexture {
        let font = Theme.pro(fontSize, .semibold)
        let tw = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        let dotD = round(fontSize * 0.5)
        let padX = round(fontSize * 0.95)
        let h = ceil(fontSize * 2.15)
        let w = tw + padX * 2 + (dot == nil ? 0 : dotD + fontSize * 0.5)
        let key = "eb2-pill-\(text)-\(Int(fontSize * 10))-\(dot?.ebHexKey ?? "nil")-\(strong)-\(textColor.ebHexKey)"
        return GameArt.texture(key, size: CGSize(width: w + 8, height: h + 8)) { ctx, rect in
            let r = CGRect(x: 4, y: 4, width: w, height: h)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: UIColor(white: 0, alpha: 0.22).cgColor)
            ctx.addPath(capsule(r).cgPath)
            ctx.setFillColor(D.ink.withAlphaComponent(strong ? 0.78 : 0.62).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(capsule(r.insetBy(dx: 0.5, dy: 0.5)).cgPath)
            ctx.setStrokeColor(glassEdge.cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
            var x = r.minX + padX
            if let dot {
                ctx.setFillColor(dot.cgColor)
                ctx.fillEllipse(in: CGRect(x: x, y: r.midY - dotD / 2, width: dotD, height: dotD))
                x += dotD + fontSize * 0.5
            }
            GameArt.drawText(text, font: font, color: textColor, center: CGPoint(x: x + tw / 2, y: r.midY), in: ctx, shadow: false)
        }
    }

    /// Small flat ball icon for the trays (UIKit drawing of the shared ball art).
    static func trayBall(_ n: Int, diameter d: CGFloat) -> SKTexture {
        GameArt.texture("eb2-tray-\(n)-\(Int(d * 10))", size: CGSize(width: d, height: d)) { ctx, rect in
            EightBallArt.drawBall(ctx, number: n, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2 - 0.5)
        }
    }

    static func traySocket(diameter d: CGFloat) -> SKTexture {
        GameArt.texture("eb2-socket-\(Int(d * 10))", size: CGSize(width: d, height: d)) { ctx, rect in
            let r = rect.insetBy(dx: d * 0.22, dy: d * 0.22)
            ctx.setFillColor(UIColor(white: 1, alpha: 0.1).cgColor)
            ctx.fillEllipse(in: r)
        }
    }

    /// Tray capsule; `accent` (the shooter's seat color) gets a thin seat-colored ring + a gentle glow.
    static func trayBack(size: CGSize, accent: UIColor? = nil) -> SKTexture {
        let key = "eb2-tray-back-\(Int(size.width))x\(Int(size.height))-\(accent?.ebHexKey ?? "off")"
        return GameArt.texture(key, size: CGSize(width: size.width + 8, height: size.height + 8)) { ctx, rect in
            let r = rect.insetBy(dx: 4.5, dy: 4.5)
            let body = capsule(r)
            ctx.saveGState()
            if let accent { ctx.setShadow(offset: .zero, blur: 6, color: accent.withAlphaComponent(0.45).cgColor) }
            ctx.addPath(body.cgPath)
            ctx.setFillColor(glassFill.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(body.cgPath)
            ctx.setStrokeColor((accent?.withAlphaComponent(0.9) ?? glassEdge).cgColor)
            ctx.setLineWidth(accent == nil ? 1 : 1.3)
            ctx.strokePath()
        }
    }

    /// "Move me" badge for ball in hand: glass disc + four-way arrows.
    static let handBadge: SKTexture = GameArt.texture("eb2-hand", size: CGSize(width: 22, height: 22)) { ctx, rect in
        glass(ctx, UIBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)), fill: D.ink.withAlphaComponent(0.7),
              edge: UIColor(white: 1, alpha: 0.2))
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.92).cgColor)
        ctx.setLineWidth(1.3)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let c = CGPoint(x: rect.midX, y: rect.midY), a: CGFloat = 6, h: CGFloat = 2.2
        for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] as [(CGFloat, CGFloat)] {
            let tip = CGPoint(x: c.x + dx * a, y: c.y + dy * a)
            ctx.move(to: CGPoint(x: c.x + dx * 1.5, y: c.y + dy * 1.5)); ctx.addLine(to: tip)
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
