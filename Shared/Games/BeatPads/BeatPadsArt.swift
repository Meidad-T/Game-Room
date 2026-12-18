import SpriteKit
import UIKit

/// Beat Pads art, all drawn in code: six flat shape glyphs (circle, triangle, square, diamond, star, hexagon), the pad
/// sockets (one soft shade, no gloss), glow / ring textures, the calm music-stage backdrop (Dusk: deep indigo with faint
/// sound rings; Daylight: pale sky to peach) and the icon.
enum BeatPadsArt {
    // MARK: Colors

    /// Pad colors in pitch order: coral circle, gold triangle, mint square, sky diamond, violet star, pink hexagon.
    static var padColors: [UIColor] {
        Theme.pick(duskPads, [UIColor(hex: 0xFF6B4A), UIColor(hex: 0xF5A300), UIColor(hex: 0x22B57E),
                              UIColor(hex: 0x2F8CFF), UIColor(hex: 0x8E5CF7), UIColor(hex: 0xFF4FA3)])
    }
    static let duskPads = [UIColor(hex: 0xFF8A6B), UIColor(hex: 0xFFD27A), UIColor(hex: 0x7FE0C2),
                           UIColor(hex: 0x7CC6FF), UIColor(hex: 0xB48CFF), UIColor(hex: 0xFF8CC0)]
    static func padColor(_ i: Int) -> UIColor { padColors[((i % 6) + 6) % 6] }

    static var great: UIColor { Theme.pick(UIColor(hex: 0x5FE0AE), UIColor(hex: 0x22B57E)) }
    static var okay: UIColor { Theme.P.gold }
    static var miss: UIColor { Theme.pick(UIColor(hex: 0xFF6F86), UIColor(hex: 0xFF3B5C)) }
    static var early: UIColor { Theme.pick(UIColor(hex: 0x8FD0FF), UIColor(hex: 0x2F8CFF)) }
    static var late: UIColor { Theme.pick(UIColor(hex: 0xFFA285), UIColor(hex: 0xFF6B4A)) }
    static var amber: UIColor { Theme.P.gold }
    /// Gold for small text (a deeper amber by day so it reads on white).
    static var amberText: UIColor { Theme.pick(Theme.Dusk.gold, UIColor(hex: 0xD98A00)) }
    /// Mint for small text.
    static var greatText: UIColor { Theme.pick(UIColor(hex: 0x5FE0AE), UIColor(hex: 0x12A06B)) }

    /// Accuracy color of a note's points (the dots): mint >= 70, gold 1...69, rose 0.
    static func accuracy(_ points: Int) -> UIColor { points >= 70 ? great : (points > 0 ? okay : miss) }

    static func judgementColor(_ j: BeatPadsRules.Judgement) -> UIColor {
        switch j {
        case .perfect: return amberText
        case .great: return greatText
        case .early: return early
        case .late: return late
        case .miss: return miss
        }
    }

    // MARK: Type (SF Pro)

    static func text(_ t: String, _ size: CGFloat, _ weight: UIFont.Weight = .bold, color: UIColor,
                     kern: CGFloat = 0, mono: Bool = false) -> NSAttributedString {
        let f = mono ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        return NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: color, .kern: kern])
    }

    static func label(_ attr: NSAttributedString, align: SKLabelHorizontalAlignmentMode = .center) -> SKLabelNode {
        let l = SKLabelNode()
        l.attributedText = attr
        l.verticalAlignmentMode = .center
        l.horizontalAlignmentMode = align
        return l
    }

    // MARK: Shapes

    /// The shape of pad `kind` inside `r` (y-down CoreGraphics). Polygons get rounded corners from a round-join stroke
    /// of `stroke` width (fill + stroke the same color); sizes are balanced so all six read equally big.
    static func shapePath(_ kind: Int, in r: CGRect) -> (path: CGPath, stroke: CGFloat) {
        let c = CGPoint(x: r.midX, y: r.midY), s = min(r.width, r.height)
        func poly(_ n: Int, radius: CGFloat, start: CGFloat, center: CGPoint = c) -> CGPath {
            let p = CGMutablePath()
            for i in 0..<n {
                let a = start + CGFloat(i) / CGFloat(n) * 2 * .pi
                let pt = CGPoint(x: center.x + cos(a) * radius, y: center.y + sin(a) * radius)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            return p
        }
        switch ((kind % 6) + 6) % 6 {
        case 0:
            let d = s * 0.84
            return (CGPath(ellipseIn: CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d), transform: nil), 0)
        case 1:
            return (poly(3, radius: s * 0.47, start: -.pi / 2, center: CGPoint(x: c.x, y: c.y + s * 0.08)), s * 0.12)
        case 2:
            let w = s * 0.66
            return (CGPath(roundedRect: CGRect(x: c.x - w / 2, y: c.y - w / 2, width: w, height: w),
                           cornerWidth: s * 0.12, cornerHeight: s * 0.12, transform: nil), s * 0.06)
        case 3:
            return (poly(4, radius: s * 0.44, start: -.pi / 2), s * 0.1)
        case 4:
            let p = CGMutablePath()
            for i in 0..<10 {
                let a = -CGFloat.pi / 2 + CGFloat(i) / 10 * 2 * .pi
                let rad = i % 2 == 0 ? s * 0.48 : s * 0.21
                let pt = CGPoint(x: c.x + cos(a) * rad, y: c.y + s * 0.03 + sin(a) * rad)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            p.closeSubpath()
            return (p, s * 0.08)
        default:
            return (poly(6, radius: s * 0.42, start: -.pi / 2), s * 0.08)
        }
    }

    static func drawShape(_ ctx: CGContext, _ kind: Int, in r: CGRect, color: UIColor) {
        let (path, stroke) = shapePath(kind, in: r)
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(color.cgColor)
        if stroke > 0 {
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(stroke)
            ctx.setLineJoin(.round)
            ctx.drawPath(using: .fillStroke)
        } else {
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    /// A pad's shape in WHITE (tinted per use with `colorBlendFactor = 1`).
    static func shape(_ kind: Int, size d: CGFloat) -> SKTexture {
        GameArt.texture("bp-shape-\(kind)", size: CGSize(width: d, height: d)) { ctx, r in
            drawShape(ctx, kind, in: r.insetBy(dx: d * 0.04, dy: d * 0.04), color: .white)
        }
    }

    /// The pad socket: a flat disc with ONE soft shade (a slightly darker, shallow lower crescent), in grays so a tint
    /// gives the pad's own dark / light socket color. The pad adds its color rim on top.
    static func socket(_ d: CGFloat) -> SKTexture {
        GameArt.texture("bp-socket2", size: CGSize(width: d, height: d)) { ctx, r in
            let disc = r.insetBy(dx: 1, dy: 1)
            ctx.saveGState()
            ctx.addEllipse(in: disc)
            ctx.clip()
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(disc)
            // One soft shade: a shallow lower crescent (not a half: a half-disc reads as a hard horizon).
            ctx.setFillColor(UIColor(white: Theme.isDay ? 0.965 : 0.88, alpha: 1).cgColor)
            ctx.fillEllipse(in: disc.offsetBy(dx: 0, dy: d * 0.62).insetBy(dx: -d * 0.3, dy: 0))
            ctx.restoreGState()
        }
    }

    static func disc(_ d: CGFloat) -> SKTexture {
        GameArt.texture("bp-disc", size: CGSize(width: d, height: d)) { ctx, r in
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: r.insetBy(dx: 0.5, dy: 0.5))
        }
    }

    static func ring(_ d: CGFloat, width: CGFloat) -> SKTexture {
        GameArt.texture("bp-ring-\(Int(width * 10))", size: CGSize(width: d, height: d)) { ctx, r in
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(width)
            ctx.strokeEllipse(in: r.insetBy(dx: width / 2 + 0.5, dy: width / 2 + 0.5))
        }
    }

    /// A soft radial glow (white center -> clear), tinted per use.
    static func glow(_ d: CGFloat) -> SKTexture {
        GameArt.texture("bp-glow", size: CGSize(width: d, height: d)) { ctx, r in
            GameArt.radialGradient(ctx, center: CGPoint(x: r.midX, y: r.midY), radius: d / 2,
                                   colors: [UIColor(white: 1, alpha: 0.85), UIColor(white: 1, alpha: 0.3), UIColor(white: 1, alpha: 0)],
                                   locations: [0, 0.42, 1])
        }
    }

    static func roundedRect(_ size: CGSize, radius: CGFloat) -> SKTexture {
        GameArt.texture("bp-rr-\(Int(radius))", size: size) { ctx, r in
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: radius).cgPath)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    /// Glass card (summary / final table): dark translucent by dusk, white by day, hairline.
    static func card(_ size: CGSize) -> SKTexture {
        GameArt.texture("bp-card", size: size) { ctx, r in
            let p = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 24)
            ctx.addPath(p.cgPath)
            ctx.setFillColor(Theme.pick(UIColor(hex: 0x110F2B, alpha: 0.86), UIColor(white: 1, alpha: 0.9)).cgColor)
            ctx.fillPath()
            ctx.addPath(p.cgPath)
            ctx.setStrokeColor(Theme.pick(UIColor(white: 1, alpha: 0.13), UIColor(white: 0, alpha: 0.07)).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    /// A judgement chip's capsule (white, tinted per use).
    static func chip(_ size: CGSize) -> SKTexture {
        GameArt.texture("bp-chip", size: size) { ctx, r in
            ctx.addPath(UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: r.height / 2).cgPath)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    /// The chip's hairline (white, tinted per use).
    static func chipRim(_ size: CGSize) -> SKTexture {
        GameArt.texture("bp-chip-rim", size: size) { ctx, r in
            ctx.addPath(UIBezierPath(roundedRect: r.insetBy(dx: 0.75, dy: 0.75), cornerRadius: r.height / 2 - 0.25).cgPath)
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    /// A small pill (banner) background.
    static func pill(_ size: CGSize) -> SKTexture {
        GameArt.texture("bp-pill", size: size) { ctx, r in
            let p = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: r.height / 2)
            ctx.addPath(p.cgPath)
            ctx.setFillColor(Theme.pick(UIColor(hex: 0x0E0D1F, alpha: 0.5), UIColor(white: 1, alpha: 0.72)).cgColor)
            ctx.fillPath()
            ctx.addPath(p.cgPath)
            ctx.setStrokeColor(Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.07)).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    // MARK: Backdrop

    /// The stage: a deep dusk gradient with a soft violet glow behind the pad ring, a warm low glow, faint concentric
    /// "sound" rings and a few stars (Daylight: pale sky -> peach, white haze, no stars).
    static func backdrop(size: CGSize, ring center: CGPoint, radius: CGFloat) -> SKTexture {
        GameArt.texture("bp-bg-\(Int(center.y))-\(Int(radius))", size: size) { ctx, r in
            let c = CGPoint(x: center.x, y: r.height - center.y)
            if Theme.isDay {
                GameArt.linearGradient(ctx, in: r, colors: [UIColor(hex: 0xCADFF7), UIColor(hex: 0xECEFFB), UIColor(hex: 0xFFEFE3)],
                                       locations: [0, 0.55, 1], start: .zero, end: CGPoint(x: 0, y: r.height))
                FlatArt.glow(ctx, center: c, radius: radius * 2.1, color: .white, strength: 0.75)
                FlatArt.glow(ctx, center: CGPoint(x: r.midX, y: r.height * 1.03), radius: r.width * 0.9,
                             color: UIColor(hex: 0xFFD3B8), strength: 0.4)
            } else {
                GameArt.linearGradient(ctx, in: r, colors: [UIColor(hex: 0x111130), UIColor(hex: 0x221E4C), UIColor(hex: 0x382A5C)],
                                       locations: [0, 0.55, 1], start: .zero, end: CGPoint(x: 0, y: r.height))
                FlatArt.stars(ctx, r, count: 26, seed: 0xBEA7, maxY: r.height * 0.3)
                FlatArt.glow(ctx, center: c, radius: radius * 2.2, color: UIColor(hex: 0x7A5CFF), strength: 0.3)
                FlatArt.glow(ctx, center: CGPoint(x: r.midX, y: r.height * 1.05), radius: r.width * 0.95,
                             color: Theme.Dusk.horizon, strength: 0.24)
            }
            // Faint sound rings around the pads (farther = fainter).
            for k in 0..<5 {
                let rr = radius * 1.5 + CGFloat(k) * radius * 0.34
                let a = (Theme.isDay ? 0.07 : 0.06) * (1 - CGFloat(k) * 0.17)
                ctx.setStrokeColor((Theme.isDay ? UIColor(hex: 0x5A6FA8, alpha: a) : UIColor(white: 1, alpha: a)).cgColor)
                ctx.setLineWidth(1)
                ctx.strokeEllipse(in: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2))
            }
        }
    }

    // MARK: Icon

    /// Three lit pads (coral circle, gold triangle, violet star) on a beat ring, on the dusk tile.
    static func drawIcon(_ ctx: CGContext, _ rect: CGRect) {
        let w = rect.width
        GameArt.duskTile(ctx, rect)
        let c = CGPoint(x: rect.midX, y: rect.minY + w * 0.53)
        let rr = w * 0.27
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.12).cgColor)
        ctx.setLineWidth(max(1, w * 0.018))
        ctx.strokeEllipse(in: CGRect(x: c.x - rr * 1.42, y: c.y - rr * 1.42, width: rr * 2.84, height: rr * 2.84))
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.34).cgColor)
        ctx.setLineWidth(max(1.2, w * 0.03))
        ctx.strokeEllipse(in: CGRect(x: c.x - rr, y: c.y - rr, width: rr * 2, height: rr * 2))
        // The center beat dot.
        let bd = w * 0.07
        ctx.setFillColor(UIColor(white: 1, alpha: 0.85).cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - bd / 2, y: c.y - bd / 2, width: bd, height: bd))
        let pads: [(Int, CGFloat)] = [(1, -90), (0, 150), (4, 30)]
        let pd = w * 0.3
        for (kind, deg) in pads {
            let a = deg * .pi / 180
            let p = CGPoint(x: c.x + cos(a) * rr, y: c.y + sin(a) * rr)
            let col = duskPads[kind]
            FlatArt.glow(ctx, center: p, radius: pd * 0.95, color: col, strength: 0.55)
            let disc = CGRect(x: p.x - pd / 2, y: p.y - pd / 2, width: pd, height: pd)
            ctx.setFillColor(col.cgColor)
            ctx.fillEllipse(in: disc)
            ctx.saveGState()
            ctx.addEllipse(in: disc)
            ctx.clip()
            ctx.setFillColor(col.shade(-0.18).cgColor)
            ctx.fillEllipse(in: disc.offsetBy(dx: 0, dy: pd * 0.52).insetBy(dx: -pd * 0.25, dy: 0))
            ctx.restoreGState()
            drawShape(ctx, kind, in: disc.insetBy(dx: pd * 0.24, dy: pd * 0.24), color: UIColor(white: 1, alpha: 0.95))
        }
    }
}
