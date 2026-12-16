import UIKit
import SpriteKit

/// What a card face shows. Visual only: the rules map their card ids to a face (`PileUpRules` owns the deck).
/// Colors are indices 0...3 = coral, sun, leaf, sky (`PileUpArt.colorNames`).
enum PileUpFace: Hashable {
    case number(Int, color: Int)      // 0...9
    case skip(color: Int)
    case reverse(color: Int)
    case draw(Int, color: Int)        // +2 / +4 / +6
    case wild(chosen: Int?)           // 4-quadrant wheel; `chosen` keeps that quadrant bright (on the pile)
    case wildDraw(chosen: Int?)       // +8 wild
    case dump(filled: Int?)           // slate grey; after the pick it shows the chosen color

    /// The card's color (nil for an unpicked wild / grey Dump).
    var color: Int? {
        switch self {
        case .number(_, let c), .skip(let c), .reverse(let c), .draw(_, let c): return c
        case .wild(let c), .wildDraw(let c), .dump(let c): return c
        }
    }

    /// Stable texture-key fragment.
    var key: String {
        switch self {
        case let .number(n, c): return "n\(n)c\(c)"
        case let .skip(c): return "s\(c)"
        case let .reverse(c): return "r\(c)"
        case let .draw(n, c): return "d\(n)c\(c)"
        case let .wild(c): return "w\(c.map(String.init) ?? "-")"
        case let .wildDraw(c): return "w8\(c.map(String.init) ?? "-")"
        case let .dump(c): return "x\(c.map(String.init) ?? "-")"
        }
    }

    /// Every printed face of the deck (unpicked wilds / grey Dump): 4 × 15 colored + Wild + +8 + Dump = 63.
    static var allPrinted: [PileUpFace] {
        var out: [PileUpFace] = []
        for c in 0..<4 {
            out += (0...9).map { .number($0, color: c) }
            out += [.skip(color: c), .reverse(color: c), .draw(2, color: c), .draw(4, color: c), .draw(6, color: c)]
        }
        return out + [.wild(chosen: nil), .wildDraw(chosen: nil), .dump(filled: nil)]
    }
}

/// Pile Up's art kit (docs/specs/PILE_UP.md "Art & UI"): palette, card faces/back, table, chrome textures.
/// Everything is drawn in code and cached through `GameArt.texture` (keys include the Dusk/Daylight mode).
/// CoreGraphics drawing uses UIKit coordinates (origin top-left); SpriteKit paths use node coordinates (y up).
enum PileUpArt {
    static let colorNames = ["Coral", "Sun", "Leaf", "Sky"]

    struct Pal {
        let card: [UIColor]      // card face, by color index
        let tint: [UIColor]      // the lighter inset behind the numeral / glyph
        let deep: [UIColor]      // numerals, glyphs, corner indices
        let ink, inkTint: UIColor            // Wild / +8 body
        let slate, slateTint, slateDeep: UIColor   // grey Dump
        let backTop, backMid, backLow: UIColor     // card back gradient
        let room, roomLow: UIColor                 // backdrop around the table
        let rim, rimLip: UIColor                   // table edge
        let feltCenter, feltEdge: UIColor
        let zone: UIColor                          // the faint center ring
        let lamp: UIColor
        let shadow: UIColor
        let dim: UIColor, dimAmount: CGFloat       // dimmed (unplayable) cards blend toward this
        let marks: UIColor                         // direction arrows / table marks
        let text, textDim: UIColor
        let glass, glassEdge: UIColor
        let pillFill, pillText: UIColor            // primary capsule (Done)
        let stack, gold, mint, rose: UIColor
        let wheel: [UIColor]                       // wild wheel quadrants (= card colors)

        static let dusk = Pal(
            card: [UIColor(hex: 0xFF7E68), UIColor(hex: 0xFFC94F), UIColor(hex: 0x5ECF8C), UIColor(hex: 0x62B2FF)],
            tint: [UIColor(hex: 0xFFAD9E), UIColor(hex: 0xFFE095), UIColor(hex: 0x9CE6BA), UIColor(hex: 0xA5D3FF)],
            deep: [UIColor(hex: 0x7A2116), UIColor(hex: 0x6E4300), UIColor(hex: 0x0B5130), UIColor(hex: 0x0F3B75)],
            ink: UIColor(hex: 0x1E1B3C), inkTint: UIColor(hex: 0x2D2955),
            slate: UIColor(hex: 0x767B93), slateTint: UIColor(hex: 0x9599AE), slateDeep: UIColor(hex: 0x2F3245),
            backTop: UIColor(hex: 0x1E1C40), backMid: UIColor(hex: 0x3A2F63), backLow: UIColor(hex: 0x6A4C7E),
            room: UIColor(hex: 0x14122A), roomLow: UIColor(hex: 0x0E0D1F),
            rim: UIColor(hex: 0x1A1834), rimLip: UIColor(white: 1, alpha: 0.07),
            feltCenter: UIColor(hex: 0x332E66), feltEdge: UIColor(hex: 0x231F4A),
            zone: UIColor(white: 1, alpha: 0.045), lamp: Theme.Dusk.glow,
            shadow: UIColor(white: 0, alpha: 0.5), dim: UIColor(hex: 0x2A2652), dimAmount: 0.55,
            marks: UIColor(white: 1, alpha: 0.2),
            text: .white, textDim: UIColor(white: 1, alpha: 0.7),
            glass: UIColor(hex: 0x0E0D1F, alpha: 0.62), glassEdge: UIColor(white: 1, alpha: 0.12),
            pillFill: .white, pillText: Theme.Dusk.ink,
            stack: Theme.Dusk.rose, gold: Theme.Dusk.gold, mint: Theme.Dusk.mint, rose: Theme.Dusk.rose,
            wheel: [UIColor(hex: 0xFF7E68), UIColor(hex: 0xFFC94F), UIColor(hex: 0x5ECF8C), UIColor(hex: 0x62B2FF)])

        static let day = Pal(
            card: [UIColor(hex: 0xFF6A50), UIColor(hex: 0xFFBC2B), UIColor(hex: 0x36C07A), UIColor(hex: 0x3D93FF)],
            tint: [UIColor(hex: 0xFFA796), UIColor(hex: 0xFFDB85), UIColor(hex: 0x8EE0B6), UIColor(hex: 0x98C7FF)],
            deep: [UIColor(hex: 0x861C0E), UIColor(hex: 0x6E4100), UIColor(hex: 0x09502D), UIColor(hex: 0x0C377C)],
            ink: UIColor(hex: 0x24234A), inkTint: UIColor(hex: 0x353466),
            slate: UIColor(hex: 0x9EA3B5), slateTint: UIColor(hex: 0xBEC2D0), slateDeep: UIColor(hex: 0x3D4154),
            backTop: UIColor(hex: 0x2C2A5C), backMid: UIColor(hex: 0x4A3F80), backLow: UIColor(hex: 0x8467A0),
            room: UIColor(hex: 0xEEF4F8), roomLow: UIColor(hex: 0xF8F4EC),
            rim: UIColor(hex: 0xE9DCC6), rimLip: UIColor(white: 1, alpha: 0.6),
            feltCenter: UIColor(hex: 0xD7EEE2), feltEdge: UIColor(hex: 0xBBDDCB),
            zone: UIColor(white: 1, alpha: 0.32), lamp: Theme.Day.glow,
            shadow: UIColor(white: 0, alpha: 0.2), dim: UIColor(hex: 0xE6EBEF), dimAmount: 0.55,
            marks: UIColor(hex: 0x1C1C1E, alpha: 0.16),
            text: Theme.Day.ink, textDim: UIColor(hex: 0x1C1C1E, alpha: 0.62),
            glass: UIColor(white: 1, alpha: 0.82), glassEdge: UIColor(white: 0, alpha: 0.07),
            pillFill: Theme.Day.ink, pillText: .white,
            stack: Theme.Day.rose, gold: Theme.Day.gold, mint: Theme.Day.mint, rose: Theme.Day.rose,
            wheel: [UIColor(hex: 0xFF6A50), UIColor(hex: 0xFFBC2B), UIColor(hex: 0x36C07A), UIColor(hex: 0x3D93FF)])
    }

    static var pal: Pal { Theme.isDay ? .day : .dusk }

    /// The base color of card color `c` (0...3) in the current look (for rings, toasts, the current-color ring).
    static func color(_ c: Int) -> UIColor { pal.card[((c % 4) + 4) % 4] }

    // MARK: Card geometry

    /// Card size for a card `width` (portrait, 1 : 1.42).
    static func cardSize(_ width: CGFloat) -> CGSize {
        CGSize(width: width.rounded(), height: (width * 1.42).rounded())
    }
    static func cornerRadius(_ width: CGFloat) -> CGFloat { width * 0.12 }

    static func cardPath(_ rect: CGRect) -> CGPath {
        UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius(rect.width)).cgPath
    }

    // MARK: Textures

    /// A card face texture (`cardSize(width)`).
    static func face(_ face: PileUpFace, width: CGFloat) -> SKTexture {
        GameArt.texture("pileup-face-\(face.key)", size: cardSize(width)) { ctx, rect in drawFace(ctx, rect, face) }
    }

    /// The card back texture (`cardSize(width)`).
    static func back(width: CGFloat) -> SKTexture {
        GameArt.texture("pileup-back", size: cardSize(width)) { ctx, rect in drawBack(ctx, rect) }
    }

    /// Plain white card silhouette (crop masks, highlight overlays).
    static func silhouette(width: CGFloat) -> SKTexture {
        GameArt.texture("pileup-silhouette", size: cardSize(width)) { ctx, rect in
            ctx.addPath(cardPath(rect))
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    /// The card's one soft shadow: a blurred silhouette, texture = card size + `shadowPad(width)` on every side.
    static func shadow(width: CGFloat) -> SKTexture {
        let s = cardSize(width), pad = shadowPad(width)
        return GameArt.texture("pileup-shadow", size: CGSize(width: s.width + pad * 2, height: s.height + pad * 2)) { ctx, rect in
            // Only the blur is drawn: the shape sits off-canvas and its shadow is offset back in
            // (UIKit renderer contexts take shadow offset/blur in points).
            let card = rect.insetBy(dx: pad, dy: pad), off = rect.width * 2
            ctx.setShadow(offset: CGSize(width: off, height: 0), blur: pad * 0.6, color: pal.shadow.cgColor)
            ctx.addPath(cardPath(card.offsetBy(dx: -off, dy: 0)))
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fillPath()
        }
    }
    static func shadowPad(_ width: CGFloat) -> CGFloat { (width * 0.12).rounded() }

    // MARK: Card drawing (CoreGraphics, UIKit coordinates)

    /// Draws a card face filling `rect`.
    static func drawFace(_ ctx: CGContext, _ rect: CGRect, _ face: PileUpFace) {
        let p = pal, w = rect.width
        let body: UIColor, tint: UIColor, deep: UIColor
        var isInk = false
        switch face {
        case .wild, .wildDraw: body = p.ink; tint = p.inkTint; deep = .white; isInk = true
        case .dump(nil): body = p.slate; tint = p.slateTint; deep = p.slateDeep
        default:
            let c = face.color ?? 0
            body = p.card[c]; tint = p.tint[c]; deep = p.deep[c]
        }
        ctx.saveGState()
        ctx.addPath(cardPath(rect))
        ctx.clip()
        ctx.setFillColor(body.cgColor)
        ctx.fill(rect)
        // The one subtle lighter band: a calm diagonal sweep across the upper half (flat, hard-edged, no gloss).
        let band = CGMutablePath()
        band.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.5))
        band.addLine(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.74))
        band.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.3))
        band.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.06))
        band.closeSubpath()
        ctx.addPath(band)
        ctx.setFillColor(UIColor(white: 1, alpha: isInk ? 0.035 : 0.09).cgColor)
        ctx.fillPath()

        // Inset: a soft rounded square of a lighter tint.
        let side = w * 0.7
        let inset = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        ctx.addPath(UIBezierPath(roundedRect: inset, cornerRadius: side * 0.24).cgPath)
        ctx.setFillColor(tint.cgColor)
        ctx.fillPath()
        let center = CGPoint(x: inset.midX, y: inset.midY)

        switch face {
        case let .number(n, _):
            numeral("\(n)", in: ctx, center: center, size: side * 0.74, color: deep)
            if n == 6 || n == 9 { // underline so a rotated 6 never reads as 9
                let bar = CGRect(x: center.x - side * 0.13, y: center.y + side * 0.33, width: side * 0.26, height: side * 0.055)
                ctx.addPath(UIBezierPath(roundedRect: bar, cornerRadius: bar.height / 2).cgPath)
                ctx.setFillColor(deep.cgColor)
                ctx.fillPath()
            }
        case .skip: skipGlyph(ctx, center: center, radius: side * 0.3, color: deep)
        case .reverse: reverseGlyph(ctx, center: center, radius: side * 0.3, color: deep)
        case let .draw(n, _): numeral("+\(n)", in: ctx, center: center, size: side * 0.56, color: deep)
        case let .wild(chosen): wheel(ctx, center: center, radius: side * 0.38, hole: 0, chosen: chosen, gap: tint)
        case let .wildDraw(chosen):
            wheel(ctx, center: center, radius: side * 0.4, hole: side * 0.27, chosen: chosen, gap: tint)
            numeral("+8", in: ctx, center: center, size: side * 0.3, color: .white)
        case .dump:
            bucketGlyph(ctx, center: CGPoint(x: center.x, y: center.y - side * 0.08), size: side * 0.56, color: deep)
            label("DUMP", in: ctx, center: CGPoint(x: center.x, y: inset.maxY - side * 0.16), size: side * 0.13, color: deep)
        }

        // Corner indices: top-left and (rotated) bottom-right.
        for corner in 0..<2 {
            ctx.saveGState()
            if corner == 1 {
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.rotate(by: .pi)
                ctx.translateBy(x: -rect.midX, y: -rect.midY)
            }
            cornerIndex(ctx, face: face, at: CGPoint(x: rect.minX + w * 0.14, y: rect.minY + w * 0.155), width: w, color: deep)
            ctx.restoreGState()
        }
        ctx.restoreGState()
        // Hairline so dark cards don't melt into a dark table (and light ones into a light one).
        ctx.addPath(cardPath(rect.insetBy(dx: 0.25, dy: 0.25)))
        ctx.setStrokeColor((Theme.isDay ? UIColor(white: 0, alpha: 0.06) : UIColor(white: 1, alpha: isInk ? 0.14 : 0.08)).cgColor)
        ctx.setLineWidth(0.5)
        ctx.strokePath()
    }

    /// Small index in the top-left corner (center of the index symbol at `p`), with the color's shape below it.
    private static func cornerIndex(_ ctx: CGContext, face: PileUpFace, at p: CGPoint, width w: CGFloat, color: UIColor) {
        let s = w * 0.2
        switch face {
        case let .number(n, _): numeral("\(n)", in: ctx, center: p, size: s, color: color)
        case let .draw(n, _): numeral("+\(n)", in: ctx, center: CGPoint(x: p.x + s * 0.18, y: p.y), size: s * 0.82, color: color)
        case .skip: skipGlyph(ctx, center: p, radius: s * 0.36, color: color)
        case .reverse: reverseGlyph(ctx, center: p, radius: s * 0.36, color: color)
        case let .wild(chosen): wheel(ctx, center: p, radius: s * 0.38, hole: 0, chosen: chosen, gap: pal.ink)
        case let .wildDraw(chosen):
            numeral("+8", in: ctx, center: CGPoint(x: p.x + s * 0.18, y: p.y), size: s * 0.82, color: .white)
            _ = chosen
        case .dump: dropGlyph(ctx, center: p, radius: s * 0.28, color: color)
        }
        if let c = face.color {
            shapeGlyph(ctx, c, center: CGPoint(x: p.x, y: p.y + s * 0.8), size: s * 0.42, color: color)
        } else if case .wildDraw = face {
            wheel(ctx, center: CGPoint(x: p.x, y: p.y + s * 0.8), radius: s * 0.2, hole: 0, chosen: nil, gap: pal.ink)
        }
    }

    /// Draws the card back filling `rect`: dusk-tile gradient, a faint diamond lattice, a hairline frame and the
    /// "PILE UP" mark (three fanned mini cards over the wordmark).
    static func drawBack(_ ctx: CGContext, _ rect: CGRect) {
        let p = pal, w = rect.width
        ctx.saveGState()
        ctx.addPath(cardPath(rect))
        ctx.clip()
        GameArt.linearGradient(ctx, in: rect, colors: [p.backTop, p.backMid, p.backLow], locations: [0, 0.62, 1],
                               start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY))
        FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.maxY), radius: rect.width * 0.9,
                     color: Theme.Dusk.horizon, strength: 0.3)
        // Dusk-tile lattice: small diamonds on a diagonal grid.
        let step = w * 0.14, d = w * 0.022
        ctx.setFillColor(UIColor(white: 1, alpha: 0.07).cgColor)
        var row = 0
        var y = rect.minY
        while y <= rect.maxY + step {
            var x = rect.minX + (row % 2 == 0 ? 0 : step / 2)
            while x <= rect.maxX + step {
                ctx.move(to: CGPoint(x: x, y: y - d))
                ctx.addLine(to: CGPoint(x: x + d, y: y))
                ctx.addLine(to: CGPoint(x: x, y: y + d))
                ctx.addLine(to: CGPoint(x: x - d, y: y))
                ctx.closePath()
                x += step
            }
            y += step / 2
            row += 1
        }
        ctx.fillPath()
        // Hairline frame.
        let frame = rect.insetBy(dx: w * 0.07, dy: w * 0.07)
        ctx.addPath(UIBezierPath(roundedRect: frame, cornerRadius: cornerRadius(w) * 0.6).cgPath)
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.16).cgColor)
        ctx.setLineWidth(max(0.6, w * 0.012))
        ctx.strokePath()
        // Mark: a calm dark plate so the mark reads over the lattice.
        let plate = CGRect(x: rect.midX - w * 0.3, y: rect.midY - w * 0.42, width: w * 0.6, height: w * 0.84)
        ctx.addPath(UIBezierPath(roundedRect: plate, cornerRadius: w * 0.14).cgPath)
        ctx.setFillColor(UIColor(hex: 0x14122C, alpha: 0.55).cgColor)
        ctx.fillPath()
        drawMark(ctx, center: CGPoint(x: rect.midX, y: rect.midY - w * 0.13), width: w * 0.36)
        label("PILE", in: ctx, center: CGPoint(x: rect.midX, y: rect.midY + w * 0.15), size: w * 0.12, color: .white, kern: 0.12)
        label("UP", in: ctx, center: CGPoint(x: rect.midX, y: rect.midY + w * 0.29), size: w * 0.12, color: Theme.Dusk.gold, kern: 0.12)
        ctx.restoreGState()
        ctx.addPath(cardPath(rect.insetBy(dx: 0.25, dy: 0.25)))
        ctx.setStrokeColor(UIColor(white: 1, alpha: Theme.isDay ? 0.0 : 0.12).cgColor)
        ctx.setLineWidth(0.5)
        ctx.strokePath()
    }

    /// The "PILE UP" mark: three small cards (coral, sun, sky) stacked with a slight fan, `width` wide.
    static func drawMark(_ ctx: CGContext, center: CGPoint, width: CGFloat) {
        let cw = width * 0.52, ch = cw * 1.36
        let colors = [Theme.Dusk.coral, Theme.Dusk.gold, Theme.Dusk.sky]
        for (i, col) in colors.enumerated() {
            let k = CGFloat(i - 1)
            ctx.saveGState()
            ctx.translateBy(x: center.x + k * width * 0.2, y: center.y + abs(k) * width * 0.05)
            ctx.rotate(by: k * 0.26)
            let r = CGRect(x: -cw / 2, y: -ch / 2, width: cw, height: ch)
            ctx.setShadow(offset: CGSize(width: 0, height: cw * 0.04), blur: cw * 0.12, color: UIColor(white: 0, alpha: 0.3).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: cw * 0.16).cgPath)
            ctx.setFillColor(col.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    // MARK: Glyphs

    /// A numeral (or "+N") centered optically on `center` (digit height = cap height). Heavy SF Pro.
    static func numeral(_ s: String, in ctx: CGContext, center: CGPoint, size: CGFloat, color: UIColor,
                        weight: UIFont.Weight = .heavy) {
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: -size * 0.03])
        let sz = str.size()
        UIGraphicsPushContext(ctx)
        str.draw(at: CGPoint(x: center.x - (sz.width + size * 0.03) / 2, y: center.y - font.ascender + font.capHeight / 2))
        UIGraphicsPopContext()
    }

    /// Uppercase tracked label centered on `center` (cap-height centered). Bold SF Pro.
    static func label(_ s: String, in ctx: CGContext, center: CGPoint, size: CGFloat, color: UIColor,
                      weight: UIFont.Weight = .bold, kern: CGFloat = 0.08) {
        let font = UIFont.systemFont(ofSize: size, weight: weight)
        let str = NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: size * kern])
        let sz = str.size()
        UIGraphicsPushContext(ctx)
        str.draw(at: CGPoint(x: center.x - (sz.width - size * kern) / 2, y: center.y - font.ascender + font.capHeight / 2))
        UIGraphicsPopContext()
    }

    /// Skip: a ring with a slash.
    static func skipGlyph(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, color: UIColor) {
        let lw = r * 0.3
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(lw)
        ctx.setLineCap(.round)
        ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        ctx.strokePath()
        let k = r * 0.68
        ctx.move(to: CGPoint(x: c.x - k, y: c.y - k))
        ctx.addLine(to: CGPoint(x: c.x + k, y: c.y + k))
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// Reverse: two curved arrows chasing each other around `center` (clockwise).
    static func reverseGlyph(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, color: UIColor) {
        let lw = r * 0.3
        arcArrow(ctx, center: c, radius: r, from: .pi * 1.06, to: .pi * 1.8, lineWidth: lw, color: color)
        arcArrow(ctx, center: c, radius: r, from: .pi * 0.06, to: .pi * 0.8, lineWidth: lw, color: color)
    }

    /// An arc from angle `a0` to `a1` (UIKit angles: 0 = right, increasing = clockwise on screen) with an arrowhead at `a1`.
    static func arcArrow(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, from a0: CGFloat, to a1: CGFloat,
                         lineWidth lw: CGFloat, color: UIColor) {
        let dir: CGFloat = a1 >= a0 ? 1 : -1
        let head = lw * 1.5
        let aEnd = a1 - dir * (head * 0.75 / r)
        func pt(_ a: CGFloat, _ rr: CGFloat = r) -> CGPoint { CGPoint(x: c.x + cos(a) * rr, y: c.y + sin(a) * rr) }
        ctx.saveGState()
        ctx.setStrokeColor(color.cgColor)
        ctx.setFillColor(color.cgColor)
        ctx.setLineWidth(lw)
        ctx.setLineCap(.round)
        let n = 24
        ctx.move(to: pt(a0))
        for i in 1...n { ctx.addLine(to: pt(a0 + (aEnd - a0) * CGFloat(i) / CGFloat(n))) }
        ctx.strokePath()
        // Arrowhead: a rounded triangle pointing along the tangent at a1.
        let tip = pt(a1 + dir * (head * 0.35 / r))
        let back = aEnd - dir * (head * 0.25 / r)
        let outer = pt(back, r + head * 0.95), inner = pt(back, r - head * 0.95)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(lw * 0.35)
        ctx.move(to: tip)
        ctx.addLine(to: outer)
        ctx.addLine(to: inner)
        ctx.closePath()
        ctx.drawPath(using: .fillStroke)
        ctx.restoreGState()
    }

    /// The flat 4-quadrant color wheel (coral top-left, sun top-right, leaf bottom-right, sky bottom-left).
    /// `hole` > 0 makes it a ring; `chosen` keeps one quadrant bright and quiets the rest; `gap` = separator color.
    static func wheel(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, hole: CGFloat, chosen: Int?, gap: UIColor) {
        let p = pal
        for q in 0..<4 {
            let a0 = CGFloat.pi + CGFloat(q) * .pi / 2
            let path = CGMutablePath()
            if hole > 0 {
                path.addArc(center: c, radius: r, startAngle: a0, endAngle: a0 + .pi / 2, clockwise: false)
                path.addArc(center: c, radius: hole, startAngle: a0 + .pi / 2, endAngle: a0, clockwise: true)
            } else {
                path.move(to: c)
                path.addArc(center: c, radius: r, startAngle: a0, endAngle: a0 + .pi / 2, clockwise: false)
            }
            path.closeSubpath()
            ctx.addPath(path)
            let col = p.wheel[q]
            ctx.setFillColor((chosen == nil || chosen == q ? col : col.withAlphaComponent(0.22)).cgColor)
            ctx.fillPath()
        }
        // Separators.
        ctx.saveGState()
        ctx.setStrokeColor(gap.cgColor)
        ctx.setLineWidth(max(0.6, r * 0.09))
        ctx.move(to: CGPoint(x: c.x - r - 1, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + r + 1, y: c.y))
        ctx.move(to: CGPoint(x: c.x, y: c.y - r - 1)); ctx.addLine(to: CGPoint(x: c.x, y: c.y + r + 1))
        ctx.strokePath()
        ctx.restoreGState()
    }

    /// The color-blind helper shape of color `c`: coral = circle, sun = triangle, leaf = square, sky = diamond.
    static func shapeGlyph(_ ctx: CGContext, _ c: Int, center p: CGPoint, size s: CGFloat, color: UIColor) {
        let h = s / 2
        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        switch ((c % 4) + 4) % 4 {
        case 0: ctx.addEllipse(in: CGRect(x: p.x - h, y: p.y - h, width: s, height: s))
        case 1:
            let t = h * 1.12
            ctx.move(to: CGPoint(x: p.x, y: p.y - t))
            ctx.addLine(to: CGPoint(x: p.x + t, y: p.y + t * 0.82))
            ctx.addLine(to: CGPoint(x: p.x - t, y: p.y + t * 0.82))
            ctx.closePath()
        case 2: ctx.addPath(UIBezierPath(roundedRect: CGRect(x: p.x - h * 0.9, y: p.y - h * 0.9, width: s * 0.9, height: s * 0.9),
                                         cornerRadius: s * 0.12).cgPath)
        default:
            let t = h * 1.18
            ctx.move(to: CGPoint(x: p.x, y: p.y - t))
            ctx.addLine(to: CGPoint(x: p.x + t * 0.82, y: p.y))
            ctx.addLine(to: CGPoint(x: p.x, y: p.y + t))
            ctx.addLine(to: CGPoint(x: p.x - t * 0.82, y: p.y))
            ctx.closePath()
        }
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// A drop (point up), `radius` = the round part.
    static func dropGlyph(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, color: UIColor) {
        let path = CGMutablePath()
        let cy = c.y + r * 0.35
        path.move(to: CGPoint(x: c.x, y: cy - r * 2.1))
        path.addCurve(to: CGPoint(x: c.x + r, y: cy), control1: CGPoint(x: c.x + r * 0.35, y: cy - r * 1.3),
                      control2: CGPoint(x: c.x + r, y: cy - r * 0.75))
        path.addArc(center: CGPoint(x: c.x, y: cy), radius: r, startAngle: 0, endAngle: .pi, clockwise: false)
        path.addCurve(to: CGPoint(x: c.x, y: cy - r * 2.1), control1: CGPoint(x: c.x - r, y: cy - r * 0.75),
                      control2: CGPoint(x: c.x - r * 0.35, y: cy - r * 1.3))
        ctx.addPath(path)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
    }

    /// Dump glyph: a pail tipping to the right, pouring three drops. `size` = overall box side.
    static func bucketGlyph(_ ctx: CGContext, center c: CGPoint, size s: CGFloat, color: UIColor) {
        let topW = s * 0.62, botW = s * 0.46, h = s * 0.5, top = -h * 0.5
        let tilt = CGAffineTransform(translationX: c.x - s * 0.13, y: c.y - s * 0.1).rotated(by: 0.82)
        let lip = CGPoint(x: topW / 2 + s * 0.04, y: top).applying(tilt)
        ctx.saveGState()
        ctx.concatenate(tilt)
        // Body: a tapered pail with rounded bottom corners, opening at the top.
        let body = CGMutablePath()
        body.move(to: CGPoint(x: -topW / 2, y: top))
        body.addLine(to: CGPoint(x: topW / 2, y: top))
        body.addLine(to: CGPoint(x: botW / 2, y: top + h - s * 0.06))
        body.addQuadCurve(to: CGPoint(x: botW / 2 - s * 0.06, y: top + h), control: CGPoint(x: botW / 2, y: top + h))
        body.addLine(to: CGPoint(x: -botW / 2 + s * 0.06, y: top + h))
        body.addQuadCurve(to: CGPoint(x: -botW / 2, y: top + h - s * 0.06), control: CGPoint(x: -botW / 2, y: top + h))
        body.closeSubpath()
        ctx.addPath(body)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        // Rim.
        let rim = CGRect(x: -topW / 2 - s * 0.05, y: top - s * 0.045, width: topW + s * 0.1, height: s * 0.1)
        ctx.addPath(UIBezierPath(roundedRect: rim, cornerRadius: rim.height / 2).cgPath)
        ctx.fillPath()
        // Handle: an arc behind the opening.
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(s * 0.05)
        ctx.setLineCap(.round)
        ctx.addArc(center: CGPoint(x: 0, y: top + s * 0.02), radius: topW * 0.42, startAngle: .pi * 1.08, endAngle: .pi * 1.92, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
        // Three drops falling from the lip, getting smaller.
        for (i, k) in [CGFloat(0.07), 0.056, 0.044].enumerated() {
            let fi = CGFloat(i)
            dropGlyph(ctx, center: CGPoint(x: lip.x + s * (0.015 + fi * 0.02), y: lip.y + s * (0.17 + fi * 0.15)),
                      radius: s * k, color: color)
        }
    }

    /// Four-point sparkle (Dump fill, wins).
    static func sparkle(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, color: UIColor) {
        let p = CGMutablePath(), k = r * 0.22
        p.move(to: CGPoint(x: c.x, y: c.y - r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + k, y: c.y - k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - k, y: c.y - k))
        ctx.addPath(p)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
    }

    static func sparkleTexture(_ r: CGFloat, color: UIColor) -> SKTexture {
        GameArt.texture("pileup-sparkle-\(ck(color))", size: CGSize(width: r * 2, height: r * 2)) { ctx, rect in
            sparkle(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: r, color: color)
        }
    }

    // MARK: Table

    /// Default felt oval for a scene of `size` (UIKit coordinates): wider than the screen so its sides curve off-screen;
    /// opponents sit along its top edge, the hand overlaps its bottom edge.
    static func defaultFelt(_ size: CGSize) -> CGRect {
        let w = size.width * 1.36, h = min(size.height * 0.6, size.width * 1.3)
        return CGRect(x: (size.width - w) / 2, y: size.height * 0.47 - h / 2, width: w, height: h)
    }

    /// The table backdrop: dim room (Dusk) / bright pastel room (Daylight) with a calm flat felt oval, a soft lamp
    /// glow and a faint center ring (radius `zoneRadius(size)`, centered in `felt`).
    static func table(size: CGSize, felt: CGRect? = nil) -> SKTexture {
        let f = felt ?? defaultFelt(size)
        let key = "pileup-table-\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height))"
        return GameArt.texture(key, size: size, scale: 2) { ctx, rect in drawTable(ctx, rect, felt: f) }
    }

    static func zoneRadius(_ size: CGSize) -> CGFloat { size.width * 0.34 }

    static func drawTable(_ ctx: CGContext, _ rect: CGRect, felt f: CGRect) {
        let p = pal
        GameArt.linearGradient(ctx, in: rect, colors: [p.room, p.roomLow],
                               start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY))
        ctx.saveGState()
        ctx.clip(to: rect)
        // Warm lamp spill on the room above the table.
        FlatArt.glow(ctx, center: CGPoint(x: f.midX, y: f.midY), radius: f.width * 0.62, color: p.lamp,
                     strength: Theme.isDay ? 0.35 : 0.1)
        // Short soft shadow under the table.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: rect.width * 0.03), blur: rect.width * 0.08,
                      color: UIColor(white: 0, alpha: Theme.isDay ? 0.1 : 0.45).cgColor)
        ctx.setFillColor(p.rim.cgColor)
        ctx.fillEllipse(in: f)
        ctx.restoreGState()
        // Rim lip + felt.
        let rimW = rect.width * 0.035
        ctx.setStrokeColor(p.rimLip.cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: f.insetBy(dx: 1, dy: 1))
        let felt = f.insetBy(dx: rimW, dy: rimW)
        ctx.saveGState()
        ctx.addEllipse(in: felt)
        ctx.clip()
        GameArt.radialGradient(ctx, center: CGPoint(x: felt.midX, y: felt.midY), radius: felt.width * 0.5,
                               colors: [p.feltCenter, p.feltEdge], locations: [0.15, 1])
        FlatArt.glow(ctx, center: CGPoint(x: felt.midX, y: felt.midY - felt.height * 0.08), radius: felt.width * 0.32,
                     color: p.lamp, strength: Theme.isDay ? 0.25 : 0.08)
        // Faint inner line (a calm "table edge" detail) and the center zone.
        ctx.setStrokeColor(p.zone.cgColor)
        ctx.setLineWidth(1.5)
        ctx.strokeEllipse(in: felt.insetBy(dx: rect.width * 0.05, dy: rect.width * 0.05))
        let zr = zoneRadius(rect.size)
        let zc = CGPoint(x: felt.midX, y: felt.midY)
        ctx.setFillColor(p.zone.cgColor)
        ctx.fillEllipse(in: CGRect(x: zc.x - zr, y: zc.y - zr, width: zr * 2, height: zr * 2))
        ctx.restoreGState()
        ctx.restoreGState()
    }

    // MARK: Chrome

    /// Opponent chip ring: a seat-colored ring around a dark (light by day) disc; `active` adds a soft glow.
    /// Texture side = `chipTextureSide(diameter)`; the ring's outer diameter = `diameter`; the avatar goes on top
    /// at about `diameter * 0.84`.
    static func chipRing(diameter d: CGFloat, color: UIColor, active: Bool) -> SKTexture {
        let side = chipTextureSide(d)
        return GameArt.texture("pileup-chip-\(ck(color))-\(active)", size: CGSize(width: side, height: side)) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY)
            if active { FlatArt.glow(ctx, center: c, radius: d * 0.72, color: color, strength: Theme.isDay ? 0.35 : 0.5) }
            let lw = max(2, d * 0.06)
            let r = d / 2 - lw / 2
            ctx.setFillColor((Theme.isDay ? UIColor.white : UIColor(hex: 0x1B1938)).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            ctx.setStrokeColor((active ? color : color.withAlphaComponent(0.55)).cgColor)
            ctx.setLineWidth(lw)
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }
    }
    static func chipTextureSide(_ d: CGFloat) -> CGFloat { (d * 1.5).rounded() }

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

    /// The 25 s bar above the hand (SpriteKit coordinates, centered at the origin): a capsule of `fraction` of `width`.
    static func timerBar(width: CGFloat, height: CGFloat, fraction: CGFloat) -> CGPath {
        let w = max(height, width * min(1, max(0, fraction)))
        return CGPath(roundedRect: CGRect(x: -width / 2, y: -height / 2, width: w, height: height),
                      cornerWidth: height / 2, cornerHeight: height / 2, transform: nil)
    }

    /// Calm -> warning colors for the remaining fraction of a turn.
    static func timerColor(_ fraction: CGFloat) -> UIColor {
        fraction > 0.4 ? pal.mint : fraction > 0.16 ? pal.gold : pal.rose
    }

    /// A capsule with centered text (badges, buttons). Height `h`; width fits the text (+ optional leading glyph).
    static func pill(_ text: String, height h: CGFloat, fill: UIColor, textColor: UIColor, weight: UIFont.Weight = .bold,
                     tracked: Bool = false, minWidth: CGFloat = 0, glyph: ((CGContext, CGPoint, CGFloat) -> Void)? = nil,
                     key: String) -> SKTexture {
        let fs = h * (tracked ? 0.42 : 0.52)
        let font = UIFont.systemFont(ofSize: fs, weight: weight)
        let kern = tracked ? fs * 0.12 : 0
        let tw = NSAttributedString(string: text, attributes: [.font: font, .kern: kern]).size().width - kern
        let gw = glyph == nil ? 0 : h * 0.5
        let w = max(minWidth, (tw + gw + h * 0.9).rounded(.up))
        return GameArt.texture("pileup-pill-\(key)-\(text)-\(ck(fill))", size: CGSize(width: w, height: h)) { ctx, rect in
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: h / 2).cgPath)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            let x0 = rect.midX - (tw + gw) / 2
            if let glyph { glyph(ctx, CGPoint(x: x0 + h * 0.2, y: rect.midY), h) }
            label(text, in: ctx, center: CGPoint(x: x0 + gw + tw / 2, y: rect.midY), size: fs, color: textColor,
                  weight: weight, kern: tracked ? 0.12 : 0)
        }
    }

    /// Pending stack badge "+16" (rose capsule, a tiny two-card glyph). Pop it with `Motion.popIn` on growth.
    static func stackBadge(_ total: Int, height h: CGFloat) -> SKTexture {
        pill("+\(total)", height: h, fill: pal.stack, textColor: .white, weight: .heavy, minWidth: h * 1.9,
             glyph: { ctx, c, h in miniCards(ctx, center: c, height: h * 0.5, color: .white) }, key: "stack\(Int(h))")
    }

    /// Opponent card-count badge (a tiny card glyph + the count).
    static func countBadge(_ count: Int, height h: CGFloat) -> SKTexture {
        let fill = Theme.isDay ? Theme.Day.ink : UIColor.white
        let ink = Theme.isDay ? UIColor.white : Theme.Dusk.ink
        return pill("\(count)", height: h, fill: fill, textColor: ink, weight: .heavy, minWidth: h * 1.7,
                    glyph: { ctx, c, h in miniCards(ctx, center: c, height: h * 0.5, color: ink) }, key: "count\(Int(h))")
    }

    /// "LAST CARD" badge (gold, tracked caps).
    static func lastCardBadge(height h: CGFloat) -> SKTexture {
        pill("LAST CARD", height: h, fill: pal.gold, textColor: Theme.Dusk.ink, weight: .heavy, tracked: true, key: "last")
    }

    /// "REMOVED" badge (quiet, tracked caps).
    static func removedBadge(height h: CGFloat) -> SKTexture {
        pill("REMOVED", height: h, fill: Theme.isDay ? UIColor(white: 0, alpha: 0.08) : UIColor(white: 1, alpha: 0.12),
             textColor: pal.textDim, weight: .bold, tracked: true, key: "removed")
    }

    /// The "Done" capsule shown above the hand in Dump mode (primary pill: white by dusk, ink by day).
    static func doneCapsule(height h: CGFloat, title: String = "Done") -> SKTexture {
        pill(title, height: h, fill: pal.pillFill, textColor: pal.pillText, weight: .semibold, minWidth: h * 2.6, key: "done")
    }

    /// Idle strikes as small dots: `strikes` filled (rose) of `of`.
    static func strikeDots(_ strikes: Int, of total: Int = 3, dot: CGFloat) -> SKTexture {
        let gap = dot * 0.6
        let size = CGSize(width: CGFloat(total) * dot + CGFloat(total - 1) * gap, height: dot)
        return GameArt.texture("pileup-strikes-\(strikes)-\(total)", size: size) { ctx, _ in
            for i in 0..<total {
                let r = CGRect(x: CGFloat(i) * (dot + gap), y: 0, width: dot, height: dot)
                ctx.setFillColor((i < strikes ? pal.rose : pal.textDim.withAlphaComponent(0.25)).cgColor)
                ctx.fillEllipse(in: r)
            }
        }
    }

    private static func miniCards(_ ctx: CGContext, center c: CGPoint, height h: CGFloat, color: UIColor) {
        let w = h * 0.72
        ctx.saveGState()
        ctx.setFillColor(color.withAlphaComponent(0.5).cgColor)
        ctx.addPath(UIBezierPath(roundedRect: CGRect(x: c.x - w / 2 - h * 0.12, y: c.y - h / 2 - h * 0.08, width: w, height: h),
                                 cornerRadius: w * 0.22).cgPath)
        ctx.fillPath()
        ctx.setFillColor(color.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: CGRect(x: c.x - w / 2 + h * 0.12, y: c.y - h / 2 + h * 0.08, width: w, height: h),
                                 cornerRadius: w * 0.22).cgPath)
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// Direction indicator: two curved arrows around the center (clockwise). Mirror with `xScale = -1` for
    /// counter-clockwise and rotate it on Reverse. Texture side = `radius * 2 + lineWidth * 4`.
    static func directionArrows(radius r: CGFloat, lineWidth lw: CGFloat) -> SKTexture {
        let side = (r * 2 + lw * 4).rounded()
        return GameArt.texture("pileup-dir-\(Int(r))-\(Int(lw * 10))", size: CGSize(width: side, height: side)) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY)
            arcArrow(ctx, center: c, radius: r, from: .pi * 0.78, to: .pi * 1.36, lineWidth: lw, color: pal.marks)
            arcArrow(ctx, center: c, radius: r, from: -.pi * 0.22, to: .pi * 0.36, lineWidth: lw, color: pal.marks)
        }
    }

    /// The current-color ring around the discard pile (the chosen color, soft glow).
    static func colorRing(_ color: Int, radius r: CGFloat, lineWidth lw: CGFloat) -> SKTexture {
        let side = (r * 2 + lw * 8).rounded()
        return GameArt.texture("pileup-cring-\(color)-\(Int(r))-\(Int(lw * 10))", size: CGSize(width: side, height: side)) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY), col = self.color(color)
            FlatArt.glow(ctx, center: c, radius: r + lw * 4, color: col, strength: Theme.isDay ? 0.25 : 0.3)
            ctx.setStrokeColor(col.cgColor)
            ctx.setLineWidth(lw)
            ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        }
    }

    /// Big round color button for the color picker: flat disc + its shape glyph (color-blind friendly).
    static func colorButton(_ color: Int, diameter d: CGFloat) -> SKTexture {
        GameArt.texture("pileup-cbtn-\(color)", size: CGSize(width: d, height: d)) { ctx, rect in
            let p = pal, i = ((color % 4) + 4) % 4
            FlatArt.flatBall(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: d / 2 - 1, color: p.card[i], shade: 0.08)
            shapeGlyph(ctx, i, center: CGPoint(x: rect.midX, y: rect.midY), size: d * 0.26, color: p.deep[i].withAlphaComponent(0.8))
        }
    }

    /// The glass card behind the color picker (SpriteKit approximation of the material + hairline).
    static func glassCard(size: CGSize, radius: CGFloat = 28) -> SKTexture {
        GameArt.texture("pileup-glass-\(Int(radius))", size: size) { ctx, rect in
            let path = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius).cgPath
            ctx.addPath(path)
            ctx.setFillColor(pal.glass.cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(pal.glassEdge.cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    /// Stable texture-key fragment for a color.
    static func ck(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return "\(Int(r * 255)),\(Int(g * 255)),\(Int(b * 255)),\(Int(a * 100))"
    }
}
