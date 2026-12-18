import SpriteKit
import UIKit

/// Math Quiz art, all drawn in code: bubbly rounded number tokens (white textures tinted per role, one flat soft shade),
/// candy-colored answer tiles, floating + − × ÷ glyphs and the quiz-room backdrop (Dusk: deep violet; Daylight: pastel).
enum MathQuizArt {
    // MARK: Colors

    /// Question token colors: first number, operator, second number, third number, "= ?".
    enum Role: Int { case first, op, second, third, equals }

    static func color(_ role: Role) -> UIColor {
        switch role {
        case .first: return Theme.P.coral
        case .op: return Theme.P.gold
        case .second: return Theme.P.sky
        case .third: return Theme.pick(UIColor(hex: 0xC6A2FF), UIColor(hex: 0x8E5CF7))
        case .equals: return Theme.P.mint
        }
    }

    /// The three answer tiles' colors (tangerine, violet, azure): poppy, and never green/red (those mean right/wrong).
    static var tileColors: [UIColor] {
        Theme.pick([UIColor(hex: 0xFF9A3D), UIColor(hex: 0x8F6BFF), UIColor(hex: 0x3D9BFF)],
                   [UIColor(hex: 0xFF8A2A), UIColor(hex: 0x8558FF), UIColor(hex: 0x2F8CFF)])
    }

    static var right: UIColor { Theme.pick(UIColor(hex: 0x3FD69E), UIColor(hex: 0x22B57E)) }
    static var wrong: UIColor { Theme.pick(UIColor(hex: 0xFF5C7A), UIColor(hex: 0xFF3B5C)) }
    static var amber: UIColor { Theme.P.gold }
    static var dimTile: UIColor { Theme.pick(UIColor(hex: 0x4A4170), UIColor(hex: 0xC9C3DE)) }

    /// Level colors (picker pills, badges): Easy mint, Medium azure, Hard tangerine-red.
    static func levelColor(_ level: Int) -> UIColor {
        switch MathQuizRules.clampLevel(level) {
        case 0: return Theme.pick(UIColor(hex: 0x2FCB9B), UIColor(hex: 0x14A878))
        case 1: return Theme.pick(UIColor(hex: 0x4A9DFF), UIColor(hex: 0x2B7FEA))
        default: return Theme.pick(UIColor(hex: 0xFF6A4A), UIColor(hex: 0xEE4F2C))
        }
    }

    /// Two example questions per level (picker).
    static let levelExamples = [["55 + 45", "5 \u{00D7} 6"], ["7 \u{00D7} 8", "81 \u{00F7} 9"], ["12 \u{00D7} 7 \u{00D7} 3", "17 \u{00D7} 4 \u{2212} 31"]]

    /// A small level pill ("HARD", white on the level color), centered on its origin. `width` = its laid-out width.
    static func levelBadge(_ level: Int, height h: CGFloat = 18) -> (node: SKNode, width: CGFloat) {
        let attr = text(MathQuizRules.levelName(level).uppercased(), max(9, round(h * 0.56)), .heavy, color: .white,
                        kern: 1.3, rounded: false)
        let w = ceil(attr.size().width) + h * 0.9
        let node = SKNode()
        let pill = SKSpriteNode(texture: roundedRect(CGSize(width: w, height: h), radius: h / 2), size: CGSize(width: w, height: h))
        pill.color = levelColor(level)
        pill.colorBlendFactor = 1
        node.addChild(pill)
        let l = label(attr)
        l.position = CGPoint(x: 0.6, y: 0)
        l.zPosition = 1
        node.addChild(l)
        return (node, w)
    }

    // MARK: Fonts

    /// SF Pro Rounded (the bubbly face), optionally with monospaced digits for counters.
    static func font(_ size: CGFloat, _ weight: UIFont.Weight = .black, mono: Bool = false) -> UIFont {
        let base = mono ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        if let d = base.fontDescriptor.withDesign(.rounded) { return UIFont(descriptor: d, size: size) }
        return base
    }

    static func text(_ t: String, _ size: CGFloat, _ weight: UIFont.Weight = .bold, color: UIColor,
                     kern: CGFloat = 0, mono: Bool = false, rounded: Bool = true) -> NSAttributedString {
        let f = rounded ? font(size, weight, mono: mono)
            : (mono ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight))
        return NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: color, .kern: kern])
    }

    static func label(_ attr: NSAttributedString, align: SKLabelHorizontalAlignmentMode = .center) -> SKLabelNode {
        let l = SKLabelNode()
        l.attributedText = attr
        l.verticalAlignmentMode = .center
        l.horizontalAlignmentMode = align
        return l
    }

    // MARK: Tokens

    /// Width of a token at `size` points (for layout).
    static func tokenWidth(_ t: String, size: CGFloat) -> CGFloat {
        ceil(NSAttributedString(string: t, attributes: [.font: font(size)]).size().width)
    }

    /// A bubbly token ("13", "×", "?") in WHITE with a flat gray shade below, to be tinted with `color` +
    /// `colorBlendFactor = 1` (face = the color, shade = a darker translucent version of it).
    static func token(_ t: String, size: CGFloat) -> SKSpriteNode {
        let f = font(size)
        let attr = NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: UIColor.white])
        let ts = attr.size()
        let drop = round(size * 0.075)
        let pad = ceil(size * 0.06)
        let sz = CGSize(width: ceil(ts.width) + pad * 2, height: ceil(f.ascender - f.descender) + drop + pad * 2)
        let tex = GameArt.texture("mq-tok-\(t)-\(Int(size))", size: sz) { ctx, r in
            UIGraphicsPushContext(ctx)
            let o = CGPoint(x: pad, y: pad)
            NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: Theme.pick(UIColor(white: 0.42, alpha: 0.55), UIColor(white: 0.62, alpha: 0.4))])
                .draw(at: CGPoint(x: o.x, y: o.y + drop))
            attr.draw(at: o)
            UIGraphicsPopContext()
        }
        let s = SKSpriteNode(texture: tex, size: sz)
        // Visual center of the glyphs (cap height) instead of the line box.
        let glyphMid = pad + (f.ascender - f.capHeight / 2)
        s.anchorPoint = CGPoint(x: 0.5, y: 1 - glyphMid / sz.height)
        s.colorBlendFactor = 1
        return s
    }

    // MARK: Tiles / shapes

    /// A white continuous-corner rounded rect (tinted per use).
    static func roundedRect(_ size: CGSize, radius: CGFloat) -> SKTexture {
        GameArt.texture("mq-rr-\(Int(radius))", size: size) { ctx, r in
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: radius).cgPath)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    static func circle(_ d: CGFloat, ring: CGFloat = 0) -> SKTexture {
        GameArt.texture("mq-circle-\(ring)", size: CGSize(width: d, height: d)) { ctx, r in
            if ring > 0 {
                ctx.setStrokeColor(UIColor.white.cgColor)
                ctx.setLineWidth(ring)
                ctx.strokeEllipse(in: r.insetBy(dx: ring / 2 + 0.5, dy: ring / 2 + 0.5))
            } else {
                ctx.setFillColor(UIColor.white.cgColor)
                ctx.fillEllipse(in: r.insetBy(dx: 0.5, dy: 0.5))
            }
        }
    }

    /// Glass card (summary / final table): dark translucent by dusk, white by day, hairline.
    static func card(_ size: CGSize) -> SKTexture {
        GameArt.texture("mq-card", size: size) { ctx, r in
            let p = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 24)
            ctx.addPath(p.cgPath)
            ctx.setFillColor(Theme.pick(UIColor(hex: 0x120E2C, alpha: 0.78), UIColor(white: 1, alpha: 0.88)).cgColor)
            ctx.fillPath()
            ctx.addPath(p.cgPath)
            ctx.setStrokeColor(Theme.pick(UIColor(white: 1, alpha: 0.13), UIColor(white: 0, alpha: 0.07)).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    /// A soft radial glow (white center -> clear), tinted for the right/wrong flash.
    static func glow(_ d: CGFloat) -> SKTexture {
        GameArt.texture("mq-glow", size: CGSize(width: d, height: d)) { ctx, r in
            GameArt.radialGradient(ctx, center: CGPoint(x: r.midX, y: r.midY), radius: d / 2,
                                   colors: [UIColor(white: 1, alpha: 0.9), UIColor(white: 1, alpha: 0.35), UIColor(white: 1, alpha: 0)],
                                   locations: [0, 0.45, 1])
        }
    }

    /// A rounded + − × ÷ glyph drawn with bars (white, tinted per use).
    static func glyph(_ op: MathQuizRules.Op, size d: CGFloat) -> SKTexture {
        GameArt.texture("mq-glyph-\(op.rawValue)", size: CGSize(width: d, height: d)) { ctx, r in
            drawGlyph(ctx, op, in: r, color: .white)
        }
    }

    static func drawGlyph(_ ctx: CGContext, _ op: MathQuizRules.Op, in r: CGRect, color: UIColor) {
        let c = CGPoint(x: r.midX, y: r.midY), l = r.width * 0.78, t = r.width * 0.2
        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        func bar(_ angle: CGFloat, _ length: CGFloat = l) {
            ctx.saveGState()
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: angle)
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: -length / 2, y: -t / 2, width: length, height: t), cornerRadius: t / 2).cgPath)
            ctx.fillPath()
            ctx.restoreGState()
        }
        switch op {
        case .add: bar(0); bar(.pi / 2)
        case .sub: bar(0)
        case .mul: bar(.pi / 4, l * 0.95); bar(-.pi / 4, l * 0.95)
        case .div:
            bar(0)
            let dr = t * 0.62
            for dy in [-l * 0.33, l * 0.33] { ctx.fillEllipse(in: CGRect(x: c.x - dr, y: c.y + dy - dr, width: dr * 2, height: dr * 2)) }
        }
        ctx.restoreGState()
    }

    // MARK: Backdrop

    /// The quiz room: a deep violet gradient with a soft magenta glow behind the question and a warm low glow (Dusk), or a
    /// pastel lilac -> peach day with a white haze (Daylight).
    static func backdrop(size: CGSize, focus: CGPoint) -> SKTexture {
        GameArt.texture("mq-bg-\(Int(focus.y))", size: size) { ctx, r in
            let fy = r.height - focus.y
            if Theme.isDay {
                GameArt.linearGradient(ctx, in: r, colors: [UIColor(hex: 0xDCD5FF), UIColor(hex: 0xF1ECFF), UIColor(hex: 0xFFEEE2)],
                                       locations: [0, 0.55, 1], start: .zero, end: CGPoint(x: 0, y: r.height))
                FlatArt.glow(ctx, center: CGPoint(x: focus.x, y: fy), radius: r.width * 0.75, color: .white, strength: 0.7)
                FlatArt.glow(ctx, center: CGPoint(x: r.midX, y: r.height * 1.02), radius: r.width * 0.9,
                             color: UIColor(hex: 0xFFD3B8), strength: 0.45)
            } else {
                GameArt.linearGradient(ctx, in: r, colors: [UIColor(hex: 0x15113A), UIColor(hex: 0x261C58), UIColor(hex: 0x3C2869)],
                                       locations: [0, 0.55, 1], start: .zero, end: CGPoint(x: 0, y: r.height))
                FlatArt.glow(ctx, center: CGPoint(x: focus.x, y: fy), radius: r.width * 0.8,
                             color: UIColor(hex: 0x9B5CFF), strength: 0.32)
                FlatArt.glow(ctx, center: CGPoint(x: r.midX, y: r.height * 1.04), radius: r.width * 0.95,
                             color: Theme.Dusk.horizon, strength: 0.26)
            }
        }
    }

    // MARK: Icon

    /// "7×8" in bubbly colored digits over three little answer pills (the middle one right/mint).
    static func drawIcon(_ ctx: CGContext, _ rect: CGRect) {
        let w = rect.width
        GameArt.duskTile(ctx, rect)
        let f = font(w * 0.4)
        let parts: [(String, UIColor)] = [("7", Theme.Dusk.coral), ("\u{00D7}", Theme.Dusk.gold), ("8", Theme.Dusk.sky)]
        let attrs = parts.map { NSAttributedString(string: $0.0, attributes: [.font: f, .foregroundColor: $0.1]) }
        let gap = w * 0.015
        let total = attrs.reduce(0) { $0 + $1.size().width } + gap * 2
        var x = rect.midX - total / 2
        let y = rect.minY + w * 0.13
        UIGraphicsPushContext(ctx)
        for (i, a) in attrs.enumerated() {
            let shade = NSAttributedString(string: parts[i].0, attributes: [.font: f, .foregroundColor: parts[i].1.shade(-0.55).withAlphaComponent(0.7)])
            shade.draw(at: CGPoint(x: x, y: y + w * 0.03))
            a.draw(at: CGPoint(x: x, y: y))
            x += a.size().width + gap
        }
        UIGraphicsPopContext()
        let pw = w * 0.22, ph = w * 0.13, pg = w * 0.045
        let py = rect.minY + w * 0.7
        let colors = [UIColor(hex: 0xFF9A3D), UIColor(hex: 0x3FD69E), UIColor(hex: 0x3D9BFF)]
        for i in 0..<3 {
            let px = rect.midX - pw * 1.5 - pg + CGFloat(i) * (pw + pg)
            let pr = CGRect(x: px, y: py, width: pw, height: ph)
            ctx.addPath(UIBezierPath(roundedRect: pr.offsetBy(dx: 0, dy: w * 0.025), cornerRadius: ph * 0.42).cgPath)
            ctx.setFillColor(colors[i].shade(-0.45).cgColor)
            ctx.fillPath()
            ctx.addPath(UIBezierPath(roundedRect: pr, cornerRadius: ph * 0.42).cgPath)
            ctx.setFillColor(colors[i].cgColor)
            ctx.fillPath()
        }
    }
}
