import SpriteKit
import UIKit

/// Sing It Back art, all drawn in code: a little concert stage at dusk (pastel studio by day), flat rounded syllable
/// bubbles colored by vowel, the robot choir (three flat speaker-bots with an LED mouth), glass cards and pills.
enum SingItBackArt {
    // MARK: Colors

    /// One color per vowel class, so the "words" are learnable at a glance (ee sky, eh mint, ah gold, oh coral, oo violet).
    static func vowelColor(_ v: SingItBackVowel) -> UIColor {
        switch v {
        case .ee: return Theme.pick(UIColor(hex: 0x6FBDFF), UIColor(hex: 0x3D97F5))
        case .eh: return Theme.pick(UIColor(hex: 0x6FD9B8), UIColor(hex: 0x26B583))
        case .ah: return Theme.pick(UIColor(hex: 0xFFC75E), UIColor(hex: 0xF5A314))
        case .oh: return Theme.pick(UIColor(hex: 0xFF8A6B), UIColor(hex: 0xFF6B4A))
        case .oo: return Theme.pick(UIColor(hex: 0xB79BFF), UIColor(hex: 0x8D6CF0))
        }
    }

    static var accent: UIColor { Theme.pick(UIColor(hex: 0xFF7DBA), UIColor(hex: 0xF0479A)) }
    /// The sung pitch line (yours / theirs).
    static var lineColor: UIColor { Theme.pick(.white, UIColor(hex: 0x1C1C1E)) }
    static var good: UIColor { Theme.P.mint }
    static var bad: UIColor { Theme.P.rose }

    // MARK: Fonts

    static func rounded(_ size: CGFloat, _ weight: UIFont.Weight = .heavy) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if let d = base.fontDescriptor.withDesign(.rounded) { return UIFont(descriptor: d, size: size) }
        return base
    }

    static func text(_ s: String, _ size: CGFloat, _ weight: UIFont.Weight = .semibold, _ color: UIColor = Theme.P.text,
                     kern: CGFloat = 0, rounded: Bool = false, mono: Bool = false) -> NSAttributedString {
        let f: UIFont = rounded ? Self.rounded(size, weight)
            : (mono ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight))
        return NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color, .kern: kern])
    }

    static func label(_ s: NSAttributedString, align: SKLabelHorizontalAlignmentMode = .center) -> SKLabelNode {
        let l = SKLabelNode()
        l.attributedText = s
        l.horizontalAlignmentMode = align
        l.verticalAlignmentMode = .center
        l.zPosition = 2   // above a card parent (sibling order is ignored)
        return l
    }

    // MARK: Bubbles

    /// A flat rounded syllable bubble: one soft two-tone shade (lighter top, a slightly deeper band at the bottom).
    static func drawBubble(_ ctx: CGContext, _ r: CGRect, color: UIColor) {
        let radius = min(r.height / 2, r.width / 2)
        let p = UIBezierPath(roundedRect: r, cornerRadius: radius)
        ctx.saveGState()
        ctx.addPath(p.cgPath)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
        ctx.addPath(p.cgPath)
        ctx.clip()
        ctx.setFillColor(UIColor(white: 0, alpha: 0.12).cgColor)
        ctx.fill(CGRect(x: r.minX, y: r.maxY - r.height * 0.28, width: r.width, height: r.height * 0.28))
        ctx.restoreGState()
    }

    /// `layer`: `.both` = the bubble with its word; `.fill` / `.word` = only one of them (the staff draws the word on
    /// its own sprite ABOVE the sung line, so a line through a bubble never hides the word).
    enum BubbleLayer: String { case both, fill, word }

    static func bubbleTexture(word: String, size: CGSize, vowel: SingItBackVowel, fontSize: CGFloat,
                              layer: BubbleLayer = .both) -> SKTexture {
        let key = "sib-bubble-\(layer.rawValue)-\(layer == .fill ? "" : word)-\(vowel.rawValue)-\(Int(fontSize))"
        return GameArt.texture(key, size: size) { ctx, rect in
            if layer != .word { drawBubble(ctx, rect.insetBy(dx: 1, dy: 1), color: vowelColor(vowel)) }
            guard layer != .fill else { return }
            let f = rounded(fontSize, .heavy)
            let s = NSAttributedString(string: word, attributes: [.font: f, .foregroundColor: UIColor.white])
            // On its own layer the word gets a halo in the bubble color, so a sung line passing behind it stops
            // short of the letters instead of striking through them.
            let halo = layer == .word ? NSAttributedString(string: word, attributes: [
                .font: f, .strokeColor: vowelColor(vowel), .strokeWidth: 34]) : nil
            let ts = s.size()
            UIGraphicsPushContext(ctx)
            let k = ts.width > rect.width - 8 ? (rect.width - 8) / ts.width : 1   // long words: squeeze a little
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: 0)
            ctx.scaleBy(x: k, y: 1)
            let at = CGPoint(x: -ts.width / 2, y: rect.midY - ts.height / 2 - 1)
            halo?.draw(at: at)
            s.draw(at: at)
            ctx.restoreGState()
            UIGraphicsPopContext()
        }
    }

    // MARK: Backdrop

    /// The concert stage: sky gradient, two soft spotlight cones, a few stars (dusk) / clouds (day), a floor band.
    static func backdrop(size: CGSize, floorY: CGFloat) -> SKTexture {
        GameArt.texture("sib-backdrop-\(Int(floorY))", size: size) { ctx, rect in
            // UIKit image coordinates: y down. floorY is measured from the bottom.
            let floorTop = rect.height - floorY
            if Theme.isDay {
                GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0xF4D9F2), UIColor(hex: 0xFBE7F0), UIColor(hex: 0xFFF3EA)],
                                       locations: [0, 0.55, 1], start: .zero, end: CGPoint(x: 0, y: rect.height))
                for c in GameArt.cloudLayout(CGRect(x: 0, y: 0, width: rect.width, height: floorTop * 0.6)) { GameArt.cloud(ctx, c, alpha: 0.7) }
            } else {
                GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x14122C), UIColor(hex: 0x2A1E4E), UIColor(hex: 0x4A2A5E)],
                                       locations: [0, 0.6, 1], start: .zero, end: CGPoint(x: 0, y: rect.height))
                FlatArt.stars(ctx, rect, count: 34, seed: 31, maxY: floorTop * 0.55)
            }
            // Warm glow behind the stage floor.
            ctx.saveGState()
            ctx.clip(to: rect)
            FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: floorTop), radius: rect.width * 0.8,
                         color: Theme.pick(Theme.Dusk.horizon, UIColor(hex: 0xFFC9DE)), strength: Theme.pick(0.32, 0.45))
            // Two soft spotlight cones from above.
            for (x, tilt) in [(0.18, 0.22), (0.82, -0.22)] as [(CGFloat, CGFloat)] {
                let top = CGPoint(x: rect.width * x, y: -10)
                let foot = CGPoint(x: rect.width * (x + tilt), y: floorTop + 6)
                let spread = rect.width * 0.2
                let cone = UIBezierPath()
                cone.move(to: CGPoint(x: top.x - 8, y: top.y))
                cone.addLine(to: CGPoint(x: top.x + 8, y: top.y))
                cone.addLine(to: CGPoint(x: foot.x + spread, y: foot.y))
                cone.addLine(to: CGPoint(x: foot.x - spread, y: foot.y))
                cone.close()
                ctx.addPath(cone.cgPath)
                ctx.setFillColor(Theme.pick(UIColor(white: 1, alpha: 0.035), UIColor(white: 1, alpha: 0.28)).cgColor)
                ctx.fillPath()
            }
            ctx.restoreGState()
            // The floor: a flat band + a thin warm edge.
            let floor = CGRect(x: 0, y: floorTop, width: rect.width, height: rect.height - floorTop)
            GameArt.linearGradient(ctx, in: floor, colors: Theme.isDay ? [UIColor(hex: 0xF2CFE0), UIColor(hex: 0xE9BCD3)]
                                   : [UIColor(hex: 0x2A1C45), UIColor(hex: 0x1A1430)],
                                   start: CGPoint(x: 0, y: floor.minY), end: CGPoint(x: 0, y: floor.maxY))
            ctx.setFillColor(Theme.pick(UIColor(hex: 0xFF9E8A, alpha: 0.55), UIColor(hex: 0xFFFFFF, alpha: 0.7)).cgColor)
            ctx.fill(CGRect(x: 0, y: floorTop, width: rect.width, height: 1.5))
        }
    }

    // MARK: Cards / pills

    static func cardTexture(_ size: CGSize, radius: CGFloat = 22, strong: Bool = true) -> SKTexture {
        GameArt.texture("sib-card-\(radius)-\(strong)", size: size) { ctx, r in
            let p = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius)
            ctx.addPath(p.cgPath)
            let fill = strong ? Theme.pick(Theme.Dusk.ink.withAlphaComponent(0.66), UIColor(white: 1, alpha: 0.84))
                : Theme.pick(Theme.Dusk.ink.withAlphaComponent(0.4), UIColor(white: 1, alpha: 0.55))
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            ctx.addPath(p.cgPath)
            ctx.setStrokeColor(Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.07)).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    /// A pill button: primary = solid (white by dusk / ink by day), secondary = glass.
    static func pillTexture(_ title: String, size: CGSize, primary: Bool, icon: String? = nil) -> SKTexture {
        GameArt.texture("sib-pill-\(title)-\(primary)-\(icon ?? "")", size: size) { ctx, r in
            let p = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: r.height / 2)
            ctx.addPath(p.cgPath)
            ctx.setFillColor((primary ? Theme.P.primary : Theme.pick(UIColor(white: 1, alpha: 0.14), UIColor(white: 1, alpha: 0.8))).cgColor)
            ctx.fillPath()
            if !primary {
                ctx.addPath(p.cgPath)
                ctx.setStrokeColor(Theme.pick(UIColor(white: 1, alpha: 0.16), UIColor(white: 0, alpha: 0.08)).cgColor)
                ctx.setLineWidth(1)
                ctx.strokePath()
            }
            let color = primary ? Theme.P.onPrimary : Theme.P.text
            let f = UIFont.systemFont(ofSize: min(17, r.height * 0.36), weight: .semibold)
            let s = NSAttributedString(string: title, attributes: [.font: f, .foregroundColor: color])
            let ts = s.size()
            var x = r.midX - ts.width / 2
            if let icon {
                let iw = f.pointSize * 0.9
                x += iw * 0.6
                drawIcon(icon, ctx, CGRect(x: x - iw * 1.35, y: r.midY - iw / 2, width: iw, height: iw), color: color)
            }
            UIGraphicsPushContext(ctx)
            s.draw(at: CGPoint(x: x, y: r.midY - ts.height / 2))
            UIGraphicsPopContext()
        }
    }

    /// Tiny glyphs for pills: "play", "mic", "redo".
    static func drawIcon(_ name: String, _ ctx: CGContext, _ r: CGRect, color: UIColor) {
        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor)
        switch name {
        case "play":
            let p = UIBezierPath()
            p.move(to: CGPoint(x: r.minX + r.width * 0.18, y: r.minY + r.height * 0.08))
            p.addLine(to: CGPoint(x: r.maxX - r.width * 0.05, y: r.midY))
            p.addLine(to: CGPoint(x: r.minX + r.width * 0.18, y: r.maxY - r.height * 0.08))
            p.close()
            ctx.addPath(p.cgPath)
            ctx.fillPath()
        case "mic":
            drawMic(ctx, r, color: color)
        case "redo":
            ctx.setLineWidth(r.width * 0.14)
            ctx.setLineCap(.round)
            ctx.addArc(center: CGPoint(x: r.midX, y: r.midY), radius: r.width * 0.36, startAngle: -.pi * 0.35, endAngle: .pi * 1.3, clockwise: false)
            ctx.strokePath()
            let tip = CGPoint(x: r.midX + r.width * 0.36 * cos(-.pi * 0.35), y: r.midY + r.width * 0.36 * sin(-.pi * 0.35))
            let a = UIBezierPath()
            a.move(to: CGPoint(x: tip.x + r.width * 0.2, y: tip.y - r.width * 0.02))
            a.addLine(to: CGPoint(x: tip.x - r.width * 0.06, y: tip.y - r.width * 0.2))
            a.addLine(to: CGPoint(x: tip.x - r.width * 0.02, y: tip.y + r.width * 0.16))
            a.close()
            ctx.addPath(a.cgPath)
            ctx.fillPath()
        default:
            break
        }
        ctx.restoreGState()
    }

    /// A flat microphone: rounded capsule head, a cradle arc and a short stand.
    static func drawMic(_ ctx: CGContext, _ r: CGRect, color: UIColor) {
        ctx.saveGState()
        ctx.setFillColor(color.cgColor)
        ctx.setStrokeColor(color.cgColor)
        let hw = r.width * 0.42, hh = r.height * 0.6
        let head = CGRect(x: r.midX - hw / 2, y: r.minY, width: hw, height: hh)
        ctx.addPath(UIBezierPath(roundedRect: head, cornerRadius: hw / 2).cgPath)
        ctx.fillPath()
        ctx.setLineWidth(max(1, r.width * 0.09))
        ctx.setLineCap(.round)
        ctx.addArc(center: CGPoint(x: r.midX, y: r.minY + hh * 0.55), radius: r.width * 0.34, startAngle: 0, endAngle: .pi, clockwise: false)
        ctx.strokePath()
        ctx.move(to: CGPoint(x: r.midX, y: r.minY + hh * 0.55 + r.width * 0.34))
        ctx.addLine(to: CGPoint(x: r.midX, y: r.maxY - r.height * 0.04))
        ctx.strokePath()
        ctx.move(to: CGPoint(x: r.midX - r.width * 0.2, y: r.maxY - r.height * 0.04))
        ctx.addLine(to: CGPoint(x: r.midX + r.width * 0.2, y: r.maxY - r.height * 0.04))
        ctx.strokePath()
        ctx.restoreGState()
    }

    static func micTexture(_ side: CGFloat, color: UIColor, key: String) -> SKTexture {
        GameArt.texture("sib-mic-\(key)", size: CGSize(width: side, height: side)) { ctx, r in
            drawMic(ctx, r.insetBy(dx: side * 0.12, dy: side * 0.06), color: color)
        }
    }

    // MARK: Robot choir

    /// One choir bot (body only; the LED mouth is a separate node so it can open with the sound). Flat: a rounded
    /// head with a dark visor and two small light dots, an antenna with a glowing tip, a speaker-grill body.
    static func robotTexture(width w: CGFloat, color: UIColor, index: Int) -> SKTexture {
        let h = w * 1.25
        return GameArt.texture("sib-robot-\(index)-\(Int(w))", size: CGSize(width: w, height: h)) { ctx, r in
            let shade = UIColor(white: 0, alpha: 0.14)
            // Antenna.
            ctx.setStrokeColor(Theme.pick(UIColor(white: 1, alpha: 0.5), UIColor(hex: 0x1C1C1E, alpha: 0.45)).cgColor)
            ctx.setLineWidth(max(1, w * 0.035))
            ctx.move(to: CGPoint(x: r.midX, y: h * 0.16))
            ctx.addLine(to: CGPoint(x: r.midX, y: h * 0.05))
            ctx.strokePath()
            ctx.setFillColor(Theme.P.gold.cgColor)
            ctx.fillEllipse(in: CGRect(x: r.midX - w * 0.055, y: h * 0.0, width: w * 0.11, height: w * 0.11))
            // Head.
            let head = CGRect(x: w * 0.12, y: h * 0.14, width: w * 0.76, height: h * 0.4)
            let hp = UIBezierPath(roundedRect: head, cornerRadius: w * 0.2)
            ctx.addPath(hp.cgPath)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
            ctx.saveGState()
            ctx.addPath(hp.cgPath)
            ctx.clip()
            ctx.setFillColor(shade.cgColor)
            ctx.fill(CGRect(x: head.minX, y: head.maxY - head.height * 0.22, width: head.width, height: head.height * 0.22))
            ctx.restoreGState()
            // Visor with two light dots.
            let visor = CGRect(x: head.minX + w * 0.1, y: head.minY + head.height * 0.2, width: head.width - w * 0.2, height: head.height * 0.3)
            ctx.addPath(UIBezierPath(roundedRect: visor, cornerRadius: visor.height / 2).cgPath)
            ctx.setFillColor(Theme.pick(Theme.Dusk.ink.withAlphaComponent(0.85), UIColor(hex: 0x2B2740, alpha: 0.85)).cgColor)
            ctx.fillPath()
            let d = visor.height * 0.42
            ctx.setFillColor(UIColor(hex: 0x9FF0FF).cgColor)
            for k in [-1.0, 1.0] as [CGFloat] {
                ctx.fillEllipse(in: CGRect(x: visor.midX + k * visor.width * 0.22 - d / 2, y: visor.midY - d / 2, width: d, height: d))
            }
            // Body (speaker grill).
            let body = CGRect(x: w * 0.2, y: h * 0.58, width: w * 0.6, height: h * 0.4)
            let bp = UIBezierPath(roundedRect: body, cornerRadius: w * 0.14)
            ctx.addPath(bp.cgPath)
            ctx.setFillColor(color.withAlphaComponent(0.85).cgColor)
            ctx.fillPath()
            ctx.setStrokeColor(shade.cgColor)
            ctx.setLineWidth(max(1, w * 0.03))
            for k in 0..<3 {
                let y = body.minY + body.height * (0.3 + CGFloat(k) * 0.2)
                ctx.move(to: CGPoint(x: body.minX + w * 0.1, y: y))
                ctx.addLine(to: CGPoint(x: body.maxX - w * 0.1, y: y))
                ctx.strokePath()
            }
        }
    }

    static func robotColors() -> [UIColor] {
        Theme.isDay ? [UIColor(hex: 0xA7C7F2), UIColor(hex: 0xF2B5CF), UIColor(hex: 0xB5E3CF)]
            : [UIColor(hex: 0x5D6FB8), UIColor(hex: 0x9A5D9E), UIColor(hex: 0x4F8A86)]
    }

    // MARK: Bars

    static func barTrack(_ size: CGSize) -> SKTexture {
        GameArt.texture("sib-bar-track", size: size) { ctx, r in
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: r.height / 2).cgPath)
            ctx.setFillColor(Theme.pick(UIColor(white: 1, alpha: 0.1), UIColor(white: 0, alpha: 0.07)).cgColor)
            ctx.fillPath()
        }
    }

    static func barFill(_ size: CGSize) -> SKTexture {
        GameArt.texture("sib-bar-fill", size: size) { ctx, r in
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: r.height / 2).cgPath)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    static func dot(_ d: CGFloat) -> SKTexture {
        GameArt.texture("sib-dot", size: CGSize(width: d, height: d)) { ctx, r in
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: r)
        }
    }
}
