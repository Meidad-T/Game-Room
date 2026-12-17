import UIKit
import SpriteKit

/// The table scene (room floor, leather rail, brass inlay, felt), poker chips, seat plates, light pools and the few
/// chrome pieces. One lamp hangs over the middle of the table: every highlight is on the top side of a shape and every
/// shadow is short and falls straight down (a touch toward the viewer).
extension PileUpArt {
    // MARK: Table

    /// The table's outline for the backdrop texture (UIKit coordinates of the scene).
    struct TableSpec {
        var outer: CGRect      // rail outer edge
        var radius: CGFloat    // its corner radius (circular arcs)
        var rail: CGFloat      // rail width
        var lamp: CGPoint      // center of the overhead lamp pool on the felt
        var key: String {
            [outer.minX, outer.minY, outer.width, outer.height, radius, rail, lamp.x, lamp.y].map { "\(Int($0))" }.joined(separator: ",")
        }
        var inlay: CGFloat { max(2, (rail * 0.15).rounded()) }
        var felt: CGRect { outer.insetBy(dx: rail + inlay, dy: rail + inlay) }
        var feltRadius: CGFloat { max(0, radius - rail - inlay) }
    }

    /// Rounded rect with circular corners (concentric insets stay concentric).
    static func roundedPath(_ r: CGRect, _ radius: CGFloat) -> CGPath {
        guard r.width > 0.1, r.height > 0.1 else { return CGPath(rect: .zero, transform: nil) }
        let k = max(0, min(radius, r.width / 2 - 0.01, r.height / 2 - 0.01))
        return CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil)
    }

    /// A sample table for previews / contact sheets: the table nearly fills `size`.
    static func defaultSpec(_ size: CGSize) -> TableSpec {
        let rail = max(15, min(22, (size.width * 0.05).rounded()))
        let outer = CGRect(x: 4, y: 44, width: size.width - 8, height: size.height - 44 - 40)
        return TableSpec(outer: outer, radius: outer.width * 0.46, rail: rail,
                         lamp: CGPoint(x: size.width / 2, y: size.height * 0.5))
    }

    /// The whole backdrop for a scene of `size`.
    static func table(size: CGSize, spec: TableSpec) -> SKTexture {
        GameArt.texture("pileup-table2-\(spec.key)", size: size, scale: 2) { ctx, rect in drawTable(ctx, rect, spec: spec) }
    }

    static func drawTable(_ ctx: CGContext, _ rect: CGRect, spec: TableSpec) {
        drawRoom(ctx, rect, spec: spec)
        // The table's short soft shadow on the floor.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: spec.rail * 0.45), blur: spec.rail * 1.8,
                      color: UIColor(white: 0, alpha: Theme.isDay ? 0.3 : 0.75).cgColor)
        ctx.addPath(roundedPath(spec.outer, spec.radius))
        ctx.setFillColor(pal.railLow.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        drawRail(ctx, spec: spec)
        drawFelt(ctx, spec: spec)
    }

    /// Floor boards running away from the viewer (each a slightly different tone, fine seams, a few butt joints),
    /// lamp spill near the table, darker corners.
    static func drawRoom(_ ctx: CGContext, _ rect: CGRect, spec: TableSpec) {
        let p = pal
        GameArt.linearGradient(ctx, in: rect, colors: [p.room, p.roomLow],
                               start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY))
        ctx.saveGState()
        ctx.clip(to: rect)
        let pw = max(30, (rect.width / 6.5).rounded())
        var seed: UInt64 = 0x51F1_E2D3_A4B5_C6D7
        func rnd() -> CGFloat {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return CGFloat(seed % 10_000) / 10_000
        }
        var x = rect.minX - pw * 0.4
        while x < rect.maxX {
            let v = (rnd() - 0.5) * 2 * p.plankVar
            ctx.setFillColor((v >= 0 ? UIColor(white: 1, alpha: v) : UIColor(white: 0, alpha: -v * 1.6)).cgColor)
            ctx.fill(CGRect(x: x, y: rect.minY, width: pw, height: rect.height))
            ctx.setFillColor(UIColor(white: Theme.isDay ? 0.35 : 0, alpha: Theme.isDay ? 0.05 : 0.1).cgColor)
            for _ in 0..<4 { ctx.fill(CGRect(x: x + rnd() * pw, y: rect.minY, width: 0.6, height: rect.height)) }
            ctx.setFillColor(p.plankSeam.cgColor)
            ctx.fill(CGRect(x: x, y: rect.minY, width: 1, height: rect.height))
            var y = rect.minY - rnd() * 240
            while y < rect.maxY {
                y += 170 + rnd() * 280
                ctx.fill(CGRect(x: x, y: y, width: pw, height: 1))
            }
            x += pw
        }
        grain(ctx, in: rect, alpha: Theme.isDay ? 0.1 : 0.14, tile: 72)
        let c = CGPoint(x: spec.outer.midX, y: spec.outer.midY)
        GameArt.radialGradient(ctx, center: c, radius: hypot(rect.width, rect.height) * 0.6,
                               colors: [p.lamp.withAlphaComponent(Theme.isDay ? 0.2 : 0.08), UIColor(white: 0, alpha: 0),
                                        UIColor(white: 0, alpha: Theme.isDay ? 0.12 : 0.55)], locations: [0, 0.55, 1])
        ctx.restoreGState()
    }

    /// The padded leather rail (cylindrical shading, a stitched seam) and the brass inlay strip.
    static func drawRail(_ ctx: CGContext, spec: TableSpec) {
        let p = pal, o = spec.outer, R = spec.radius, rw = spec.rail
        ctx.saveGState()
        ctx.addPath(roundedPath(o, R))
        ctx.addPath(roundedPath(o.insetBy(dx: rw, dy: rw), R - rw))
        ctx.clip(using: .evenOdd)
        let n = max(18, Int(rw * 1.5))
        for i in 0..<n {
            let t = (CGFloat(i) + 0.5) / CGFloat(n)
            ctx.addPath(roundedPath(o.insetBy(dx: t * rw, dy: t * rw), R - t * rw))
            ctx.setStrokeColor(railColor(t).cgColor)
            ctx.setLineWidth(rw / CGFloat(n) + 0.7)
            ctx.strokePath()
        }
        GameArt.linearGradient(ctx, in: o, colors: [UIColor(white: 1, alpha: Theme.isDay ? 0.12 : 0.07), UIColor(white: 1, alpha: 0),
                                                    UIColor(white: 0, alpha: Theme.isDay ? 0.12 : 0.22)],
                               locations: [0, 0.45, 1], start: CGPoint(x: o.midX, y: o.minY), end: CGPoint(x: o.midX, y: o.maxY))
        grain(ctx, in: o, alpha: 0.2, tile: 44)
        let si = rw * 0.26
        ctx.addPath(roundedPath(o.insetBy(dx: si, dy: si), R - si))
        ctx.setStrokeColor(p.stitch.cgColor)
        ctx.setLineWidth(max(0.6, rw * 0.05))
        ctx.setLineDash(phase: 0, lengths: [rw * 0.17, rw * 0.13])
        ctx.strokePath()
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.restoreGState()
        let iw = spec.inlay
        ctx.addPath(roundedPath(o.insetBy(dx: rw + iw / 2, dy: rw + iw / 2), R - rw - iw / 2))
        ctx.setStrokeColor(p.inlay.cgColor)
        ctx.setLineWidth(iw)
        ctx.strokePath()
        ctx.addPath(roundedPath(o.insetBy(dx: rw + iw * 0.3, dy: rw + iw * 0.3), R - rw - iw * 0.3))
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.32).cgColor)
        ctx.setLineWidth(max(0.5, iw * 0.22))
        ctx.strokePath()
        ctx.addPath(roundedPath(o.insetBy(dx: rw + iw, dy: rw + iw), R - rw - iw))
        ctx.setStrokeColor(UIColor(white: 0, alpha: 0.4).cgColor)
        ctx.setLineWidth(0.8)
        ctx.strokePath()
    }

    /// Rail cross-section color, t = 0 (outer edge, in shade) ... 1 (inner edge): a soft highlight band near the inner side.
    static func railColor(_ t: CGFloat) -> UIColor {
        let p = pal
        if t < 0.38 { return mix(p.railLow, p.railMid, t / 0.38) }
        if t < 0.72 { return mix(p.railMid, p.railTop, (t - 0.38) / 0.34) }
        return mix(p.railTop, p.railMid, (t - 0.72) / 0.28 * 0.7)
    }

    /// The felt: the lamp pool around `spec.lamp` fading to a deeper tone near the rail, a fine fabric grain and the
    /// rail's soft contact shadow. No marks on it.
    static func drawFelt(_ ctx: CGContext, spec: TableSpec) {
        let p = pal, f = spec.felt
        let path = roundedPath(f, spec.feltRadius)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor(p.feltEdge.cgColor)
        ctx.fill(f)
        GameArt.radialGradient(ctx, center: spec.lamp, radius: max(f.width, f.height) * 0.6,
                               colors: [p.feltLamp, p.feltMid, p.feltEdge], locations: [0, 0.45, 1])
        grain(ctx, in: f, alpha: Theme.isDay ? 0.14 : 0.18, tile: 40)
        ctx.setShadow(offset: CGSize(width: 0, height: spec.rail * 0.2), blur: spec.rail * 0.8,
                      color: UIColor(white: 0, alpha: Theme.isDay ? 0.35 : 0.6).cgColor)
        ctx.addRect(f.insetBy(dx: -80, dy: -80))
        ctx.addPath(path)
        ctx.setFillColor(UIColor.black.cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    // MARK: Chips

    static func chipThickness(_ d: CGFloat) -> CGFloat { max(2, (d * 0.11).rounded()) }
    static func chipPad(_ d: CGFloat) -> CGFloat { max(3, (d * 0.2).rounded()) }
    /// Texture size of a chip of diameter `d` (top face + edge + shadow room). The top face's center sits
    /// `chipThickness / 2` ABOVE the texture's center (node coordinates).
    static func chipTextureSize(_ d: CGFloat) -> CGSize {
        let pad = chipPad(d)
        return CGSize(width: d + pad * 2, height: d + chipThickness(d) + pad * 2)
    }

    /// A poker chip seen from above with a sliver of its edge: `color` body, six ivory edge spots, a fine dashed ivory
    /// ring, a slightly lighter center with the color-blind shape of `glyph` (a color index) if given. `shadow` = a
    /// short soft shadow on the felt (only the bottom chip of a tower casts one).
    static func chip(_ color: UIColor, diameter d: CGFloat, glyph: Int? = nil, shadow: Bool = true) -> SKTexture {
        let size = chipTextureSize(d), pad = chipPad(d), t = chipThickness(d)
        return GameArt.texture("pileup-pchip-\(ck(color))-\(glyph ?? -1)-\(shadow)", size: size) { ctx, _ in
            let p = pal
            let top = CGRect(x: pad, y: pad, width: d, height: d)
            let r = d / 2, c = CGPoint(x: top.midX, y: top.midY)
            let side = CGMutablePath()
            side.addEllipse(in: top.offsetBy(dx: 0, dy: t))
            side.addRect(CGRect(x: top.minX, y: top.midY, width: d, height: t))
            if shadow {
                ctx.saveGState()
                ctx.setShadow(offset: CGSize(width: 0, height: d * 0.05), blur: d * 0.13, color: UIColor(white: 0, alpha: 0.55).cgColor)
                ctx.addPath(side)
                ctx.setFillColor(UIColor.black.cgColor)
                ctx.fillPath()
                ctx.restoreGState()
            }
            ctx.addPath(side)
            ctx.setFillColor(color.shade(-0.4).cgColor)
            ctx.fillPath()
            ctx.saveGState()
            ctx.addPath(side)
            ctx.clip()
            ctx.setFillColor(p.chipIvory.withAlphaComponent(0.7).cgColor)
            for k in 0..<3 {
                let a = CGFloat(k) * .pi / 3 + .pi / 6
                let x = c.x + r * cos(a), sw = d * 0.15 * sin(a)
                ctx.fill(CGRect(x: x - sw / 2, y: c.y + r * sin(a) - 1, width: sw, height: t + 2))
            }
            ctx.restoreGState()
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: top)
            ctx.setFillColor(p.chipIvory.cgColor)
            for k in 0..<6 {
                let a = CGFloat(k) * .pi / 3 + .pi / 6, hw: CGFloat = 0.19
                let spot = CGMutablePath()
                spot.addArc(center: c, radius: r * 0.97, startAngle: a - hw, endAngle: a + hw, clockwise: false)
                spot.addArc(center: c, radius: r * 0.74, startAngle: a + hw * 0.92, endAngle: a - hw * 0.92, clockwise: true)
                spot.closeSubpath()
                ctx.addPath(spot)
            }
            ctx.fillPath()
            ctx.setStrokeColor(p.chipIvory.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(max(0.6, d * 0.024))
            ctx.setLineDash(phase: 0, lengths: [d * 0.05, d * 0.034])
            ctx.strokeEllipse(in: top.insetBy(dx: r * 0.33, dy: r * 0.33))
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setFillColor(color.shade(0.12).cgColor)
            ctx.fillEllipse(in: top.insetBy(dx: r * 0.4, dy: r * 0.4))
            if let g = glyph { shapeGlyph(ctx, g, center: c, size: d * 0.22, color: p.deep[((g % 4) + 4) % 4]) }
            ctx.saveGState()
            ctx.addEllipse(in: top)
            ctx.clip()
            GameArt.linearGradient(ctx, in: top, colors: [UIColor(white: 1, alpha: 0.18), UIColor(white: 1, alpha: 0),
                                                          UIColor(white: 0, alpha: 0.14)],
                                   locations: [0, 0.5, 1], start: CGPoint(x: c.x, y: top.minY), end: CGPoint(x: c.x, y: top.maxY))
            ctx.restoreGState()
            ctx.addEllipse(in: top.insetBy(dx: 0.3, dy: 0.3))
            ctx.setStrokeColor(UIColor(white: 0, alpha: 0.28).cgColor)
            ctx.setLineWidth(0.6)
            ctx.strokePath()
        }
    }

    // MARK: Seats, light, hints

    static func plateSide(_ d: CGFloat) -> CGFloat { (d * 1.4).rounded() }
    /// The avatar's diameter on a plate of diameter `d`.
    static func plateAvatar(_ d: CGFloat) -> CGFloat { (d * 0.84).rounded() }

    /// Seat plate: a dark disc with a fine rim (ivory; gold for the winner) and a short soft shadow on the rail.
    static func plate(diameter d: CGFloat, rim: UIColor) -> SKTexture {
        let side = plateSide(d)
        return GameArt.texture("pileup-plate-\(ck(rim))", size: CGSize(width: side, height: side)) { ctx, rect in
            let disc = CGRect(x: rect.midX - d / 2, y: rect.midY - d / 2, width: d, height: d)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: d * 0.06), blur: d * 0.14, color: UIColor(white: 0, alpha: 0.55).cgColor)
            ctx.setFillColor(pal.plateFill.cgColor)
            ctx.fillEllipse(in: disc)
            ctx.restoreGState()
            let lw = max(1.5, d * 0.045)
            ctx.setStrokeColor(rim.cgColor)
            ctx.setLineWidth(lw)
            ctx.strokeEllipse(in: disc.insetBy(dx: lw / 2, dy: lw / 2))
        }
    }

    /// A soft glowing ring around a seat plate of diameter `d` (its turn). Side = 2 d.
    static func halo(diameter d: CGFloat, color: UIColor) -> SKTexture {
        let side = (d * 2).rounded()
        return GameArt.texture("pileup-halo-\(ck(color))", size: CGSize(width: side, height: side)) { ctx, rect in
            GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: side / 2,
                                   colors: [color.withAlphaComponent(0), color.withAlphaComponent(0), color.withAlphaComponent(0.7),
                                            color.withAlphaComponent(0)], locations: [0, 0.4, 0.52, 1])
        }
    }

    /// A pool of lamp light (turn / winner / motes; use additive blending). Side = 2 r.
    static func lightPool(radius r: CGFloat, color: UIColor) -> SKTexture {
        let side = max(2, (r * 2).rounded())
        return GameArt.texture("pileup-pool-\(ck(color))", size: CGSize(width: side, height: side)) { ctx, rect in
            GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: side / 2,
                                   colors: [color.withAlphaComponent(0.55), color.withAlphaComponent(0.2), color.withAlphaComponent(0)],
                                   locations: [0, 0.48, 1])
        }
    }

    /// Dims the whole scene except a soft round hole at `hole` (node coordinates): nothing playable -> the deck.
    static func spotlight(size: CGSize, hole: CGPoint, radius r: CGFloat) -> SKTexture {
        GameArt.texture("pileup-spot-\(Int(hole.x)),\(Int(hole.y)),\(Int(r))", size: size, scale: 1) { ctx, _ in
            let c = CGPoint(x: hole.x, y: size.height - hole.y)
            let a: CGFloat = Theme.isDay ? 0.42 : 0.58
            GameArt.radialGradient(ctx, center: c, radius: r * 2.4,
                                   colors: [UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: a)],
                                   locations: [0, 0.38, 0.72])
        }
    }

    /// A soft glow hugging a card outline (`width` card): the deck when drawing is the move. Texture = card + 2 pad.
    static func cardGlow(width: CGFloat, color: UIColor) -> SKTexture {
        let s = cardSize(width), pad = cardGlowPad(width)
        return GameArt.texture("pileup-cglow-\(ck(color))", size: CGSize(width: s.width + pad * 2, height: s.height + pad * 2)) { ctx, rect in
            let card = rect.insetBy(dx: pad, dy: pad).insetBy(dx: -2, dy: -2)
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: pad * 0.75, color: color.cgColor)
            ctx.addPath(cardPath(card))
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(3)
            ctx.strokePath()
            ctx.restoreGState()
            ctx.addPath(cardPath(card))
            ctx.setStrokeColor(color.withAlphaComponent(0.9).cgColor)
            ctx.setLineWidth(2)
            ctx.strokePath()
        }
    }
    static func cardGlowPad(_ width: CGFloat) -> CGFloat { (width * 0.3).rounded() }

    /// The deck's stacked paper edges under its top card: `layers` edges stepping down `deckStep` each, with the
    /// block's shadow. The top card's rect is the texture's top `cardSize` (after the pad).
    static func deckEdges(width: CGFloat, layers: Int) -> SKTexture {
        let s = cardSize(width), step = deckStep(width), pad = shadowPad(width), n = max(1, layers)
        let size = CGSize(width: s.width + pad * 2, height: s.height + CGFloat(n) * step + pad * 2)
        return GameArt.texture("pileup-deck-\(n)", size: size) { ctx, _ in
            let base = CGRect(x: pad, y: pad, width: s.width, height: s.height)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: pad * 0.35), blur: pad * 0.7, color: pal.shadow.cgColor)
            ctx.addPath(cardPath(base.offsetBy(dx: 0, dy: CGFloat(n) * step)))
            ctx.setFillColor(pal.paperEdge.shade(-0.3).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            for i in stride(from: n, through: 1, by: -1) {
                let r = base.offsetBy(dx: 0, dy: CGFloat(i) * step)
                ctx.addPath(cardPath(r))
                ctx.setFillColor((i % 2 == 0 ? pal.paperEdge : pal.paperEdge.shade(-0.12)).cgColor)
                ctx.fillPath()
                ctx.addPath(cardPath(r.insetBy(dx: 0.25, dy: 0.25)))
                ctx.setStrokeColor(UIColor(white: 0, alpha: 0.25).cgColor)
                ctx.setLineWidth(0.5)
                ctx.strokePath()
            }
        }
    }
    static func deckStep(_ width: CGFloat) -> CGFloat { max(1.2, (width * 0.016 * 10).rounded() / 10) }

    // MARK: Chrome

    /// Timer ring segment (SpriteKit coordinates, centered at the origin): the remaining `fraction` (0...1) of a circle,
    /// starting at 12 o'clock and running clockwise. Stroke it with `timerColor(fraction)`, round caps.
    static func timerArc(radius r: CGFloat, fraction: CGFloat) -> CGPath {
        let f = min(1, max(0, fraction))
        let path = CGMutablePath()
        guard f > 0 else { return path }
        let start = CGFloat.pi / 2
        path.addArc(center: .zero, radius: r, startAngle: start, endAngle: start - f * 2 * .pi, clockwise: true)
        return path
    }

    /// My 25 s bar (SpriteKit coordinates, centered at the origin): a capsule of `fraction` of `width`.
    static func timerBar(width: CGFloat, height: CGFloat, fraction: CGFloat) -> CGPath {
        let w = max(height, width * min(1, max(0, fraction)))
        return CGPath(roundedRect: CGRect(x: -width / 2, y: -height / 2, width: w, height: height),
                      cornerWidth: height / 2, cornerHeight: height / 2, transform: nil)
    }

    /// Calm -> warning colors for the remaining fraction of a turn.
    static func timerColor(_ fraction: CGFloat) -> UIColor {
        fraction > 0.4 ? pal.mint : fraction > 0.16 ? pal.gold : pal.rose
    }

    /// A capsule with centered text (toasts, buttons). Height `h`; width fits the text.
    static func pill(_ text: String, height h: CGFloat, fill: UIColor, textColor: UIColor, weight: UIFont.Weight = .bold,
                     tracked: Bool = false, minWidth: CGFloat = 0, key: String) -> SKTexture {
        let fs = h * (tracked ? 0.42 : 0.48)
        let font = UIFont.systemFont(ofSize: fs, weight: weight)
        let kern = tracked ? fs * 0.12 : 0
        let tw = NSAttributedString(string: text, attributes: [.font: font, .kern: kern]).size().width - kern
        let w = max(minWidth, (tw + h * 1.1).rounded(.up))
        return GameArt.texture("pileup-pill-\(key)-\(text)-\(ck(fill))", size: CGSize(width: w, height: h)) { ctx, rect in
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: h / 2).cgPath)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            label(text, in: ctx, center: CGPoint(x: rect.midX, y: rect.midY), size: fs, color: textColor,
                  weight: weight, kern: tracked ? 0.12 : 0)
        }
    }

    /// The draw button on the deck when nothing is playable: a gold capsule ("Draw" / "Take 8") lying on the deck's
    /// face with a short soft shadow (texture = capsule + `pad` on every side).
    static func drawTag(_ title: String, height h: CGFloat) -> SKTexture {
        let fs = h * 0.46
        let font = UIFont.systemFont(ofSize: fs, weight: .heavy)
        let tw = NSAttributedString(string: title, attributes: [.font: font]).size().width
        let w = max(h * 2.3, (tw + h * 1.1).rounded(.up)), pad: CGFloat = 7
        let fill = mix(pal.gold, pal.lamp, 0.25)
        return GameArt.texture("pileup-drawtag2-\(title)-\(ck(fill))", size: CGSize(width: w + pad * 2, height: h + pad * 2)) { ctx, rect in
            let r = CGRect(x: pad, y: pad, width: w, height: h)
            let path = UIBezierPath(roundedRect: r, cornerRadius: h / 2).cgPath
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2.5), blur: 5, color: UIColor(white: 0, alpha: 0.5).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            // The lamp catches the top edge.
            ctx.saveGState()
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: h / 2).cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: r, colors: [UIColor(white: 1, alpha: 0.35), UIColor(white: 1, alpha: 0)],
                                   start: CGPoint(x: r.midX, y: r.minY), end: CGPoint(x: r.midX, y: r.midY))
            ctx.restoreGState()
            label(title, in: ctx, center: CGPoint(x: r.midX, y: r.midY), size: fs, color: pal.pillText, weight: .heavy, kern: 0.02)
        }
    }

    /// The "Done" capsule in Dump mode: ivory with a short soft shadow (a button lying on the felt).
    static func doneCapsule(height h: CGFloat, title: String = "Done") -> SKTexture {
        let fs = h * 0.44
        let font = UIFont.systemFont(ofSize: fs, weight: .bold)
        let tw = NSAttributedString(string: title, attributes: [.font: font]).size().width
        let w = max(h * 2.6, (tw + h * 1.4).rounded(.up)), pad: CGFloat = 8
        return GameArt.texture("pileup-done-\(title)", size: CGSize(width: w + pad * 2, height: h + pad * 2)) { ctx, rect in
            let r = rect.insetBy(dx: pad, dy: pad)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 6, color: UIColor(white: 0, alpha: 0.4).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: h / 2).cgPath)
            ctx.setFillColor(pal.pillFill.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            label(title, in: ctx, center: CGPoint(x: r.midX, y: r.midY), size: fs, color: pal.pillText, weight: .bold, kern: 0)
        }
    }
}
