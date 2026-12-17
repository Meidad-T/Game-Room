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

/// Pile Up's art kit (docs/specs/PILE_UP.md "Art & UI"): one physical scene lit by one lamp from above — a top-down
/// card table (leather rail, brass inlay, felt), printed cards, poker chips. Everything is drawn in code and cached
/// through `GameArt.texture` (keys include the Dusk/Daylight mode). Table / chip / chrome textures live in
/// `PileUpTableArt.swift`. CoreGraphics drawing uses UIKit coordinates (origin top-left); SpriteKit paths use node
/// coordinates (y up).
enum PileUpArt {
    static let colorNames = ["Coral", "Sun", "Leaf", "Sky"]

    struct Pal {
        let card: [UIColor]      // card face, by color index
        let tint: [UIColor]      // the lighter inset behind the numeral / glyph, the fine inner border
        let deep: [UIColor]      // numerals, glyphs, corner indices
        let ink, inkTint: UIColor                  // Wild / +8 body
        let slate, slateTint, slateDeep: UIColor   // grey Dump
        let backTop, backLow, backLine, backGold: UIColor   // card back (navy, teal lattice, gold frame)
        let paperEdge: UIColor                     // the deck's stacked card edges
        let paper: UIColor                         // card stock: the slim rim around every face and back
        let room, roomLow, plankSeam: UIColor      // floor around the table
        let plankVar: CGFloat
        let railTop, railMid, railLow, stitch: UIColor   // leather rail: inner highlight band, body, outer edge
        let inlay: UIColor                         // brass strip between rail and felt
        let feltLamp, feltMid, feltEdge: UIColor   // felt: lamp pool -> middle -> near the rail
        let lamp: UIColor                          // warm overhead light (pools, arrow, motes)
        let shadow: UIColor
        let dim: UIColor, dimAmount: CGFloat       // dimmed (unplayable) cards blend toward the felt
        let text, textDim: UIColor                 // text on the felt (both looks: the felt is dark enough)
        let panel, panelEdge: UIColor              // picker / banner tray
        let pillFill, pillText: UIColor            // ivory capsule (Done)
        let plateFill, plateRim: UIColor           // opponent seat plates
        let chipIvory: UIColor                     // poker chip edge spots / inlay ring
        let stack, gold, mint, rose: UIColor
        let wheel: [UIColor]                       // wild wheel quadrants (= card colors)

        // Cards are printed objects: the same inks under both lights.
        static let cards = [UIColor(hex: 0xF7705A), UIColor(hex: 0xF8BE3E), UIColor(hex: 0x4CC383), UIColor(hex: 0x4D9FF5)]
        static let tints = [UIColor(hex: 0xFFA796), UIColor(hex: 0xFFDC8E), UIColor(hex: 0x98E3BA), UIColor(hex: 0xA2CDFF)]
        static let deeps = [UIColor(hex: 0x7A2116), UIColor(hex: 0x6B4000), UIColor(hex: 0x0B5130), UIColor(hex: 0x0F3B75)]

        static let dusk = Pal(
            card: cards, tint: tints, deep: deeps,
            ink: UIColor(hex: 0x1F1D3A), inkTint: UIColor(hex: 0x2E2B52),
            slate: UIColor(hex: 0x7B8094), slateTint: UIColor(hex: 0x9DA1B3), slateDeep: UIColor(hex: 0x2F3245),
            backTop: UIColor(hex: 0x1E3860), backLow: UIColor(hex: 0x10203C), backLine: UIColor(hex: 0x74C7C2, alpha: 0.2),
            backGold: UIColor(hex: 0xD9B979), paperEdge: UIColor(hex: 0xD9D2C3), paper: UIColor(hex: 0xF4EFE4),
            room: UIColor(hex: 0x1D1613), roomLow: UIColor(hex: 0x0D0A09), plankSeam: UIColor(white: 0, alpha: 0.45),
            plankVar: 0.035,
            railTop: UIColor(hex: 0x6A372E), railMid: UIColor(hex: 0x41201B), railLow: UIColor(hex: 0x1C0D0B),
            stitch: UIColor(white: 1, alpha: 0.2),
            inlay: UIColor(hex: 0xB48D55),
            feltLamp: UIColor(hex: 0x1F806A), feltMid: UIColor(hex: 0x145B4A), feltEdge: UIColor(hex: 0x0A352D),
            lamp: UIColor(hex: 0xFFE2B2),
            shadow: UIColor(white: 0, alpha: 0.55), dim: UIColor(hex: 0x15191C), dimAmount: 0.38,
            text: .white, textDim: UIColor(white: 1, alpha: 0.72),
            panel: UIColor(hex: 0x0F2D27, alpha: 0.97), panelEdge: UIColor(hex: 0xB48D55, alpha: 0.55),
            pillFill: UIColor(hex: 0xF5EFE3), pillText: UIColor(hex: 0x17302B),
            plateFill: UIColor(hex: 0x15110F), plateRim: UIColor(hex: 0xE9DFCB),
            chipIvory: UIColor(hex: 0xF4EEE2),
            stack: UIColor(hex: 0xD8434C), gold: Theme.Dusk.gold, mint: Theme.Dusk.mint, rose: Theme.Dusk.rose,
            wheel: cards)

        static let day = Pal(
            card: cards, tint: tints, deep: deeps,
            ink: UIColor(hex: 0x24234A), inkTint: UIColor(hex: 0x353466),
            slate: UIColor(hex: 0x8D92A6), slateTint: UIColor(hex: 0xB3B7C6), slateDeep: UIColor(hex: 0x353A4D),
            backTop: UIColor(hex: 0x21406B), backLow: UIColor(hex: 0x132748), backLine: UIColor(hex: 0x7ACBC6, alpha: 0.22),
            backGold: UIColor(hex: 0xE0C287), paperEdge: UIColor(hex: 0xEDE8DC), paper: UIColor(hex: 0xFBF8F1),
            room: UIColor(hex: 0xF0E9DD), roomLow: UIColor(hex: 0xE2D6C3), plankSeam: UIColor(hex: 0x6E5131, alpha: 0.14),
            plankVar: 0.03,
            railTop: UIColor(hex: 0xDDB081), railMid: UIColor(hex: 0xB38253), railLow: UIColor(hex: 0x7A512E),
            stitch: UIColor(white: 1, alpha: 0.5),
            inlay: UIColor(hex: 0xEAD3A0),
            feltLamp: UIColor(hex: 0x49BB99), feltMid: UIColor(hex: 0x2F9D80), feltEdge: UIColor(hex: 0x1E7861),
            lamp: UIColor(hex: 0xFFF5D8),
            shadow: UIColor(white: 0, alpha: 0.34), dim: UIColor(hex: 0x2A3634), dimAmount: 0.34,
            text: .white, textDim: UIColor(white: 1, alpha: 0.82),
            panel: UIColor(hex: 0x1D6957, alpha: 0.97), panelEdge: UIColor(hex: 0xEAD3A0, alpha: 0.7),
            pillFill: UIColor(hex: 0xFFFBF2), pillText: UIColor(hex: 0x17302B),
            plateFill: UIColor(hex: 0x2B231E), plateRim: UIColor(hex: 0xFFF8EA),
            chipIvory: UIColor(hex: 0xFAF5EA),
            stack: UIColor(hex: 0xD63C45), gold: UIColor(hex: 0xFFCF5C), mint: Theme.Day.mint, rose: Theme.Day.rose,
            wheel: cards)
    }

    static var pal: Pal { Theme.isDay ? .day : .dusk }

    /// Whose turn it is: the warm gold-white of the turn arrow, the active seat's name and my prompt.
    static var beam: UIColor { mix(pal.lamp, pal.gold, Theme.isDay ? 0.62 : 0.45) }
    /// Text in the beam's color (Dusk); Daylight's lighter felt and tan rail keep it white for contrast.
    static var beamText: UIColor { Theme.isDay ? pal.text : beam }

    /// The base color of card color `c` (0...3) (chips, toasts, the picker).
    static func color(_ c: Int) -> UIColor { pal.card[((c % 4) + 4) % 4] }

    // MARK: Card geometry

    /// Card size for a card `width` (portrait, 1 : 1.42).
    static func cardSize(_ width: CGFloat) -> CGSize {
        CGSize(width: width.rounded(), height: (width * 1.42).rounded())
    }
    static func cornerRadius(_ width: CGFloat) -> CGFloat { width * 0.13 }

    static func cardPath(_ rect: CGRect) -> CGPath {
        UIBezierPath(roundedRect: rect, cornerRadius: cornerRadius(rect.width)).cgPath
    }
    /// The ivory card-stock rim around a face's (or back's) printed field.
    static func paperRim(_ width: CGFloat) -> CGFloat { max(0.8, width * 0.034) }
    static func fieldPath(_ field: CGRect, cardWidth w: CGFloat) -> CGPath {
        UIBezierPath(roundedRect: field, cornerRadius: max(1, cornerRadius(w) - paperRim(w) * 0.8)).cgPath
    }

    // MARK: Textures

    /// A card face texture (`cardSize(width)`); `grey` = the desaturated "nothing to play" version.
    static func face(_ face: PileUpFace, width: CGFloat, grey: Bool = false) -> SKTexture {
        GameArt.texture("pileup-face2-\(face.key)\(grey ? "-g" : "")", size: cardSize(width)) { ctx, rect in
            drawFace(ctx, rect, face, grey: grey)
        }
    }

    /// The card back texture (`cardSize(width)`; small backs drop the wordmark).
    static func back(width: CGFloat) -> SKTexture {
        GameArt.texture("pileup-back2", size: cardSize(width)) { ctx, rect in drawBack(ctx, rect) }
    }

    /// The top back of a big opponent fan: the medallion carries the card count instead of the mark (printed in the
    /// back's gold, so it reads as part of the card, not a tag).
    static func back(width: CGFloat, count: Int) -> SKTexture {
        GameArt.texture("pileup-back2-n\(count)", size: cardSize(width)) { ctx, rect in drawBack(ctx, rect, count: count) }
    }

    /// Plain white card silhouette (crop masks, highlight overlays).
    static func silhouette(width: CGFloat) -> SKTexture {
        GameArt.texture("pileup-silhouette", size: cardSize(width)) { ctx, rect in
            ctx.addPath(cardPath(rect))
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    /// The card's one soft shadow (the lamp is overhead: short, straight down): a blurred silhouette, texture = card
    /// size + `shadowPad(width)` on every side.
    static func shadow(width: CGFloat) -> SKTexture {
        let s = cardSize(width), pad = shadowPad(width)
        return GameArt.texture("pileup-shadow2", size: CGSize(width: s.width + pad * 2, height: s.height + pad * 2)) { ctx, rect in
            // Only the blur is drawn: the shape sits off-canvas and its shadow is offset back in.
            let card = rect.insetBy(dx: pad, dy: pad), off = rect.width * 2
            ctx.setShadow(offset: CGSize(width: off, height: 0), blur: pad * 0.55, color: pal.shadow.cgColor)
            ctx.addPath(cardPath(card.offsetBy(dx: -off, dy: 0)))
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fillPath()
        }
    }
    static func shadowPad(_ width: CGFloat) -> CGFloat { max(3, (width * 0.12).rounded()) }

    // MARK: Card drawing (CoreGraphics, UIKit coordinates)

    /// Draws a card face filling `rect`. Printed card: flat ink with the lamp's soft top-down falloff, a faint paper
    /// grain, a fine inner border in the lighter tint, the numeral / glyph on a soft rounded inset, corner indices with
    /// the color-blind shape. `grey` desaturates it (nothing playable).
    static func drawFace(_ ctx: CGContext, _ rect: CGRect, _ face: PileUpFace, grey: Bool = false) {
        if grey {
            ctx.saveGState()
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            drawFace(ctx, rect, face)
            ctx.addPath(cardPath(rect))
            ctx.clip()
            ctx.setBlendMode(.saturation)
            ctx.setFillColor(UIColor(white: 0.5, alpha: 1).cgColor)
            ctx.fill(rect)
            ctx.setBlendMode(.normal)
            ctx.setFillColor(UIColor(white: 0.08, alpha: 0.18).cgColor)
            ctx.fill(rect)
            ctx.endTransparencyLayer()
            ctx.restoreGState()
            return
        }
        let p = pal, w = rect.width
        let body: UIColor, tint: UIColor, deep: UIColor
        var isInk = false
        // Printed on card stock: a slim ivory rim around the colored field (it also separates overlapping cards).
        let field = rect.insetBy(dx: paperRim(w), dy: paperRim(w))
        ctx.saveGState()
        ctx.addPath(cardPath(rect))
        ctx.clip()
        ctx.setFillColor(p.paper.cgColor)
        ctx.fill(rect)
        ctx.restoreGState()
        switch face {
        case .wild, .wildDraw: body = p.ink; tint = p.inkTint; deep = .white; isInk = true
        case .dump(nil): body = p.slate; tint = p.slateTint; deep = p.slateDeep
        default:
            let c = face.color ?? 0
            body = p.card[c]; tint = p.tint[c]; deep = p.deep[c]
        }
        ctx.saveGState()
        ctx.addPath(fieldPath(field, cardWidth: w))
        ctx.clip()
        ctx.setFillColor(body.cgColor)
        ctx.fill(rect)
        // The lamp is overhead: a touch lighter at the top, a touch deeper at the bottom (no bands, no gloss).
        GameArt.linearGradient(ctx, in: rect, colors: [UIColor(white: 1, alpha: isInk ? 0.07 : 0.13), UIColor(white: 1, alpha: 0),
                                                       UIColor(white: 0, alpha: isInk ? 0.1 : 0.08)],
                               locations: [0, 0.5, 1], start: CGPoint(x: rect.midX, y: rect.minY),
                               end: CGPoint(x: rect.midX, y: rect.maxY))
        grain(ctx, in: rect, alpha: isInk ? 0.1 : 0.12, tile: max(24, w * 0.9))
        // Fine inner border.
        let bi = w * 0.072
        ctx.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: bi, dy: bi), cornerRadius: cornerRadius(w) - bi * 0.6).cgPath)
        ctx.setStrokeColor((isInk ? UIColor(white: 1, alpha: 0.2) : tint.withAlphaComponent(0.9)).cgColor)
        ctx.setLineWidth(max(0.7, w * 0.013))
        ctx.strokePath()

        // Inset: a soft rounded square of the lighter tint.
        let side = w * 0.64
        let inset = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        ctx.addPath(UIBezierPath(roundedRect: inset, cornerRadius: side * 0.3).cgPath)
        ctx.setFillColor((isInk ? tint : tint.withAlphaComponent(0.92)).cgColor)
        ctx.fillPath()
        let center = CGPoint(x: inset.midX, y: inset.midY)

        switch face {
        case let .number(n, _):
            numeral("\(n)", in: ctx, center: center, size: side * 0.8, color: deep)
            if n == 6 || n == 9 { // underline so a rotated 6 never reads as 9
                let bar = CGRect(x: center.x - side * 0.13, y: center.y + side * 0.35, width: side * 0.26, height: side * 0.055)
                ctx.addPath(UIBezierPath(roundedRect: bar, cornerRadius: bar.height / 2).cgPath)
                ctx.setFillColor(deep.cgColor)
                ctx.fillPath()
            }
        case .skip: skipGlyph(ctx, center: center, radius: side * 0.3, color: deep)
        case .reverse: reverseGlyph(ctx, center: center, radius: side * 0.3, color: deep)
        case let .draw(n, _): numeral("+\(n)", in: ctx, center: center, size: side * 0.6, color: deep)
        case let .wild(chosen): wheel(ctx, center: center, radius: side * 0.38, hole: 0, chosen: chosen, gap: tint)
        case let .wildDraw(chosen):
            wheel(ctx, center: center, radius: side * 0.4, hole: side * 0.27, chosen: chosen, gap: tint)
            numeral("+8", in: ctx, center: center, size: side * 0.32, color: .white)
        case .dump:
            bucketGlyph(ctx, center: CGPoint(x: center.x, y: center.y - side * 0.08), size: side * 0.56, color: deep)
            label("DUMP", in: ctx, center: CGPoint(x: center.x, y: inset.maxY - side * 0.16), size: side * 0.13, color: deep)
        }

        // Corner indices: top-left and (rotated) bottom-right, inside the border.
        for corner in 0..<2 {
            ctx.saveGState()
            if corner == 1 {
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.rotate(by: .pi)
                ctx.translateBy(x: -rect.midX, y: -rect.midY)
            }
            cornerIndex(ctx, face: face, at: CGPoint(x: rect.minX + w * 0.175, y: rect.minY + w * 0.19), width: w, color: deep)
            ctx.restoreGState()
        }
        ctx.restoreGState()
        // The paper rim catches the lamp along the top (and the whole card stock grain).
        ctx.saveGState()
        ctx.addPath(cardPath(rect))
        ctx.clip()
        grain(ctx, in: rect, alpha: 0.05, tile: max(24, w * 0.9))
        ctx.restoreGState()
        // A fine darker edge so cards read on the felt and on each other.
        ctx.addPath(cardPath(rect.insetBy(dx: 0.3, dy: 0.3)))
        ctx.setStrokeColor(UIColor(white: 0, alpha: 0.28).cgColor)
        ctx.setLineWidth(0.6)
        ctx.strokePath()
    }

    /// Small index in the top-left corner (center of the index symbol at `p`), with the color's shape below it.
    private static func cornerIndex(_ ctx: CGContext, face: PileUpFace, at p: CGPoint, width w: CGFloat, color: UIColor) {
        let s = w * 0.19
        switch face {
        case let .number(n, _): numeral("\(n)", in: ctx, center: p, size: s, color: color)
        case let .draw(n, _): numeral("+\(n)", in: ctx, center: CGPoint(x: p.x + s * 0.16, y: p.y), size: s * 0.82, color: color)
        case .skip: skipGlyph(ctx, center: p, radius: s * 0.36, color: color)
        case .reverse: reverseGlyph(ctx, center: p, radius: s * 0.36, color: color)
        case let .wild(chosen): wheel(ctx, center: p, radius: s * 0.38, hole: 0, chosen: chosen, gap: pal.ink)
        case .wildDraw:
            numeral("+8", in: ctx, center: CGPoint(x: p.x + s * 0.16, y: p.y), size: s * 0.82, color: .white)
        case .dump: dropGlyph(ctx, center: p, radius: s * 0.28, color: color)
        }
        if let c = face.color {
            shapeGlyph(ctx, c, center: CGPoint(x: p.x, y: p.y + s * 0.82), size: s * 0.4, color: color)
        } else if case .wildDraw = face {
            wheel(ctx, center: CGPoint(x: p.x, y: p.y + s * 0.82), radius: s * 0.2, hole: 0, chosen: nil, gap: pal.ink)
        }
    }

    /// Draws the card back filling `rect`: deep navy lit from above, a fine teal lattice with gold points inside a
    /// double gold frame, and a medallion with the "PILE UP" mark (three fanned mini cards; the wordmark from 44 pt).
    static func drawBack(_ ctx: CGContext, _ rect: CGRect, count: Int? = nil) {
        let p = pal, w = rect.width
        ctx.saveGState()
        ctx.addPath(cardPath(rect))
        ctx.clip()
        ctx.setFillColor(p.paper.cgColor)
        ctx.fill(rect)
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(fieldPath(rect.insetBy(dx: paperRim(w), dy: paperRim(w)), cardWidth: w))
        ctx.clip()
        GameArt.linearGradient(ctx, in: rect, colors: [p.backTop, p.backLow],
                               start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY))
        grain(ctx, in: rect, alpha: 0.1, tile: max(24, w * 0.9))
        let fi = w * 0.08
        let frame = rect.insetBy(dx: fi, dy: fi)
        let frameR = cornerRadius(w) * 0.5
        // Lattice: two families of diagonals through a shared grid, a gold point at every other crossing.
        ctx.saveGState()
        ctx.addPath(UIBezierPath(roundedRect: frame, cornerRadius: frameR).cgPath)
        ctx.clip()
        let step = max(3, w * 0.13), c = CGPoint(x: rect.midX, y: rect.midY)
        let reach = Int((rect.width + rect.height) / step) + 2
        ctx.setStrokeColor(p.backLine.cgColor)
        ctx.setLineWidth(max(0.45, w * 0.009))
        for m in -reach...reach {
            let k = CGFloat(m) * step
            ctx.move(to: CGPoint(x: c.x + k - rect.height, y: c.y - rect.height))
            ctx.addLine(to: CGPoint(x: c.x + k + rect.height, y: c.y + rect.height))
            ctx.move(to: CGPoint(x: c.x + k + rect.height, y: c.y - rect.height))
            ctx.addLine(to: CGPoint(x: c.x + k - rect.height, y: c.y + rect.height))
        }
        ctx.strokePath()
        if w >= 30 {
            ctx.setFillColor(p.backGold.withAlphaComponent(0.4).cgColor)
            let dot = max(0.6, w * 0.014)
            let half = Int(rect.height / step) + 2
            for i in -half...half {
                for j in -half...half where (i + j) % 2 == 0 {
                    let q = CGPoint(x: c.x + CGFloat(i) * step / 2, y: c.y + CGFloat(j) * step / 2)
                    ctx.fillEllipse(in: CGRect(x: q.x - dot, y: q.y - dot, width: dot * 2, height: dot * 2))
                }
            }
        }
        ctx.restoreGState()
        // Double gold frame.
        ctx.addPath(UIBezierPath(roundedRect: frame, cornerRadius: frameR).cgPath)
        ctx.setStrokeColor(p.backGold.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(max(0.6, w * 0.014))
        ctx.strokePath()
        if w >= 30 {
            let f2 = frame.insetBy(dx: w * 0.03, dy: w * 0.03)
            ctx.addPath(UIBezierPath(roundedRect: f2, cornerRadius: max(0, frameR - w * 0.03)).cgPath)
            ctx.setStrokeColor(p.backGold.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(max(0.4, w * 0.007))
            ctx.strokePath()
        }
        // Medallion (the mark, or the count on a big fan's top card).
        let words = w >= 44 && count == nil
        let mw = count != nil ? w * 0.74 : w * 0.5, mh = count != nil ? w * 0.6 : words ? w * 0.66 : w * 0.5
        let med = CGRect(x: rect.midX - mw / 2, y: rect.midY - mh / 2, width: mw, height: mh)
        let medPath = UIBezierPath(roundedRect: med, cornerRadius: mw * 0.24).cgPath
        ctx.addPath(medPath)
        ctx.setFillColor(p.backLow.cgColor)
        ctx.fillPath()
        ctx.addPath(medPath)
        ctx.setStrokeColor(p.backGold.withAlphaComponent(0.85).cgColor)
        ctx.setLineWidth(max(0.6, w * 0.014))
        ctx.strokePath()
        if let count {
            numeral("\(count)", in: ctx, center: CGPoint(x: med.midX, y: med.midY), size: w * (count > 9 ? 0.44 : 0.5), color: p.backGold)
        } else {
            drawMark(ctx, center: CGPoint(x: rect.midX, y: med.midY - (words ? mh * 0.13 : 0)), width: mw * 0.62)
        }
        if words {
            label("PILE UP", in: ctx, center: CGPoint(x: rect.midX, y: med.maxY - mh * 0.18), size: w * 0.085,
                  color: p.backGold, weight: .heavy, kern: 0.14)
        }
        ctx.restoreGState()
        ctx.addPath(cardPath(rect.insetBy(dx: 0.3, dy: 0.3)))
        ctx.setStrokeColor(UIColor(white: 0, alpha: 0.35).cgColor)
        ctx.setLineWidth(0.6)
        ctx.strokePath()
    }

    /// The "PILE UP" mark: three small cards (coral, sun, sky) stacked with a slight fan, `width` wide.
    static func drawMark(_ ctx: CGContext, center: CGPoint, width: CGFloat) {
        let cw = width * 0.5, ch = cw * 1.38
        let colors = [pal.card[0], pal.card[1], pal.card[3]]
        for (i, col) in colors.enumerated() {
            let k = CGFloat(i - 1)
            ctx.saveGState()
            ctx.translateBy(x: center.x + k * width * 0.2, y: center.y + abs(k) * width * 0.05)
            ctx.rotate(by: k * 0.26)
            let r = CGRect(x: -cw / 2, y: -ch / 2, width: cw, height: ch)
            ctx.setShadow(offset: CGSize(width: 0, height: cw * 0.05), blur: cw * 0.14, color: UIColor(white: 0, alpha: 0.4).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: cw * 0.16).cgPath)
            ctx.setFillColor(col.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    // MARK: Grain

    /// A 128 px tile of soft monochrome noise (seeded, so textures are stable between launches).
    static let noiseTile: CGImage? = {
        let n = 128
        var bytes = [UInt8](repeating: 0, count: n * n)
        var x: UInt64 = 0x9E37_79B9_7F4A_7C15
        for i in 0..<(n * n) {
            x ^= x << 13; x ^= x >> 7; x ^= x << 17
            // Two octaves: fine speckle + a slightly larger mottle so the felt never looks like a pattern.
            let fine = Int(x & 0xFF), coarse = Int((x >> 8) & 0x3F)
            bytes[i] = UInt8(min(255, max(0, 96 + fine / 2 + coarse / 3 - 16)))
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: n,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: 0),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }()

    /// Overlays the noise tile on `rect` (already clipped by the caller): paper / felt / leather grain.
    static func grain(_ ctx: CGContext, in rect: CGRect, alpha: CGFloat, tile: CGFloat = 64) {
        guard let img = noiseTile else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.setAlpha(alpha)
        ctx.setBlendMode(.overlay)
        ctx.draw(img, in: CGRect(x: rect.minX, y: rect.minY, width: tile, height: tile), byTiling: true)
        ctx.restoreGState()
    }

    // MARK: Glyphs

    /// A numeral (or "+N") centered optically on `center` (digit height = cap height). Heavy SF Rounded.
    static func numeral(_ s: String, in ctx: CGContext, center: CGPoint, size: CGFloat, color: UIColor,
                        weight: UIFont.Weight = .heavy) {
        let font = Theme.font(size, weight)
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


    /// Stable texture-key fragment for a color.
    static func ck(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return "\(Int(r * 255)),\(Int(g * 255)),\(Int(b * 255)),\(Int(a * 100))"
    }

    /// Linear blend of two colors (t = 0 -> a, 1 -> b).
    static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let k = min(1, max(0, t))
        return UIColor(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k, alpha: a1 + (a2 - a1) * k)
    }
}
