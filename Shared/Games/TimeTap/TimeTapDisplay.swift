import SpriteKit
import UIKit

/// The game-show display above the button: a marquee frame with warm bulbs around a dark inset screen.
/// Words are SF Pro labels; numbers are the glowing 7-segment digits (`TimeTapSevenSeg`).
final class TimeTapDisplay: SKNode {
    let size: CGSize
    let caption = SKLabelNode()
    let corner = SKLabelNode()
    let sub = SKLabelNode()
    let sub2 = SKLabelNode()
    let unit = SKLabelNode()
    let digits: TimeTapSevenSeg
    let bigDigit: TimeTapSevenSeg
    let word = SKLabelNode()
    private var bulbs: [SKSpriteNode] = []
    private let screenRect: CGRect

    init(size: CGSize) {
        self.size = size
        let m = max(12, min(16, size.width * 0.045))
        screenRect = CGRect(x: -size.width / 2 + m, y: -size.height / 2 + m, width: size.width - m * 2, height: size.height - m * 2)
        let sh = screenRect.height
        digits = TimeTapSevenSeg(slots: 4, height: min(sh * 0.36, screenRect.width * 0.19), dotAfter: 1)
        bigDigit = TimeTapSevenSeg(slots: 1, height: sh * 0.46, dotAfter: nil)
        super.init()
        let frame = SKSpriteNode(texture: Self.frameTexture(size: size, screen: screenRect))
        frame.size = size
        addChild(frame)
        // Bulbs along the frame band.
        let bulbTex = GameArt.texture("timetap-bulb", size: CGSize(width: 22, height: 22)) { ctx, r in
            let c = CGPoint(x: r.midX, y: r.midY)
            FlatArt.glow(ctx, center: c, radius: r.width / 2, color: Theme.isDay ? UIColor(hex: 0xFFB020) : Theme.Dusk.glow,
                         strength: Theme.isDay ? 0.35 : 0.6)
            ctx.setFillColor(UIColor(hex: Theme.isDay ? 0xFFE7A8 : 0xFFF0CF).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - 3.2, y: c.y - 3.2, width: 6.4, height: 6.4))
        }
        let band = CGRect(x: -size.width / 2 + m / 2, y: -size.height / 2 + m / 2, width: size.width - m, height: size.height - m)
        let spacing: CGFloat = 19
        let nx = max(4, Int(band.width / spacing)), ny = max(2, Int(band.height / spacing))
        var pts: [CGPoint] = []
        for i in 0...nx { let x = band.minX + band.width * CGFloat(i) / CGFloat(nx); pts.append(CGPoint(x: x, y: band.maxY)); pts.append(CGPoint(x: x, y: band.minY)) }
        for j in 1..<ny { let y = band.minY + band.height * CGFloat(j) / CGFloat(ny); pts.append(CGPoint(x: band.minX, y: y)); pts.append(CGPoint(x: band.maxX, y: y)) }
        for (i, p) in pts.enumerated() {
            let b = SKSpriteNode(texture: bulbTex)
            b.size = CGSize(width: 22, height: 22)
            b.position = p
            b.zPosition = 1
            b.userData = ["odd": (i / 2) % 2 == 1]
            addChild(b)
            bulbs.append(b)
        }
        for l in [caption, corner, sub, sub2, unit, word] {
            l.fontName = Theme.skFontName(.bold)
            l.verticalAlignmentMode = .center
            l.zPosition = 3
            addChild(l)
        }
        let top = screenRect.maxY - 15
        caption.horizontalAlignmentMode = .left
        caption.position = CGPoint(x: screenRect.minX + 14, y: top)
        corner.horizontalAlignmentMode = .right
        corner.position = CGPoint(x: screenRect.maxX - 14, y: top)
        digits.position = CGPoint(x: -digits.height * 0.12, y: screenRect.midY + sh * 0.12)
        digits.zPosition = 2
        addChild(digits)
        unit.horizontalAlignmentMode = .left
        unit.position = CGPoint(x: digits.position.x + digits.totalWidth / 2 + 7, y: digits.position.y - digits.height * 0.32)
        bigDigit.position = CGPoint(x: 0, y: screenRect.midY + sh * 0.08)
        bigDigit.zPosition = 2
        addChild(bigDigit)
        word.position = bigDigit.position
        sub.position = CGPoint(x: 0, y: screenRect.minY + sh * 0.2)
        sub2.position = CGPoint(x: 0, y: screenRect.minY + sh * 0.13)
        clear()
        setChase(fast: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    static func frameTexture(size: CGSize, screen: CGRect) -> SKTexture {
        GameArt.texture("timetap-frame-\(Int(screen.width))x\(Int(screen.height))", size: size) { ctx, r in
            let day = Theme.isDay
            let outer = UIBezierPath(roundedRect: r.insetBy(dx: 1, dy: 1), cornerRadius: 24)
            ctx.addPath(outer.cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: r, colors: day ? [UIColor(hex: 0xFF8FA0), UIColor(hex: 0xF0697F)]
                                                           : [UIColor(hex: 0x5A2B66), UIColor(hex: 0x3A1E4C)],
                                   start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY))
            // Screen (UIKit y is flipped relative to the node: the screen rect is symmetric, so only the origin moves).
            let s = CGRect(x: r.midX + screen.minX, y: r.midY - screen.maxY, width: screen.width, height: screen.height)
            let sp = UIBezierPath(roundedRect: s, cornerRadius: 14)
            ctx.addPath(sp.cgPath)
            ctx.setFillColor(UIColor(hex: day ? 0x1C1830 : 0x0C0A18).cgColor)
            ctx.fillPath()
            // Inset: a soft darker band under the top edge.
            ctx.saveGState()
            ctx.addPath(sp.cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: CGRect(x: s.minX, y: s.minY, width: s.width, height: 14),
                                   colors: [UIColor(white: 0, alpha: 0.45), UIColor(white: 0, alpha: 0)],
                                   start: CGPoint(x: 0, y: s.minY), end: CGPoint(x: 0, y: s.minY + 14))
            FlatArt.glow(ctx, center: CGPoint(x: s.midX, y: s.midY), radius: s.width * 0.55,
                         color: TimeTapArt.amber, strength: 0.05)
            ctx.restoreGState()
        }
    }

    /// Bulbs chase slowly (idle) or quickly (countdown / running).
    func setChase(fast: Bool) {
        let period = fast ? 0.22 : 0.9
        for b in bulbs {
            b.removeAllActions()
            let odd = (b.userData?["odd"] as? Bool) ?? false
            let lo: CGFloat = 0.4
            b.alpha = odd ? lo : 1
            let cycle = SKAction.sequence([.fadeAlpha(to: odd ? 1 : lo, duration: period * 0.5), .wait(forDuration: period * 0.5),
                                           .fadeAlpha(to: odd ? lo : 1, duration: period * 0.5), .wait(forDuration: period * 0.5)])
            b.run(.repeatForever(cycle))
        }
    }

    /// All bulbs flash together a few times (a perfect press / a win).
    func flashBulbs() {
        for b in bulbs {
            b.run(.sequence([.repeat(.sequence([.fadeAlpha(to: 1, duration: 0.08), .fadeAlpha(to: 0.3, duration: 0.12)]), count: 4),
                             .fadeAlpha(to: 1, duration: 0.1)]))
        }
    }

    func clear() {
        for l in [caption, corner, sub, sub2, unit, word] { l.text = nil; l.attributedText = nil }
        unitKey = nil
        digits.alpha = 0
        bigDigit.alpha = 0
        word.alpha = 0
    }

    // MARK: Text helpers

    static func small(_ text: String, size: CGFloat = 11, color: UIColor = UIColor(white: 1, alpha: 0.62)) -> NSAttributedString {
        NSAttributedString(string: text.uppercased(), attributes: [.font: UIFont.systemFont(ofSize: size, weight: .bold),
                                                                    .foregroundColor: color, .kern: 1.6])
    }

    static func text(_ text: String, size: CGFloat, weight: UIFont.Weight = .bold, color: UIColor,
                     kern: CGFloat = 0) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight),
                                                      .foregroundColor: color, .kern: kern])
    }

    func setCaption(_ t: String?, corner c: String? = nil) {
        caption.attributedText = t.map { Self.small($0) }
        corner.attributedText = c.map { Self.small($0, color: UIColor(white: 1, alpha: 0.5)) }
    }

    func setSub(_ t: NSAttributedString?, _ t2: NSAttributedString? = nil) {
        sub.attributedText = t
        sub2.attributedText = t2
        sub.position.y = screenRect.minY + screenRect.height * (t2 == nil ? 0.2 : 0.3)
    }

    /// Shows a time on the digits (hundredths), or ghost/dashes when `value` is nil.
    func setTime(_ value: Int?, color: UIColor = TimeTapArt.amber, unitText: String? = "s", dashes: Bool = false) {
        digits.litColor = color
        if let value { digits.setHundredths(value) } else if dashes { digits.setDashes() } else { digits.setHundredths(nil) }
        digits.alpha = 1
        bigDigit.alpha = 0
        word.alpha = 0
        let key = "\(unitText ?? "")|\(color.hashValue)"
        if key != unitKey {
            unitKey = key
            unit.attributedText = unitText.map { Self.text($0, size: max(12, digits.height * 0.3), color: color.withAlphaComponent(0.75)) }
        }
    }

    /// What `unit` currently shows (the running clock calls `setTime` every frame; labels re-rasterize on every set).
    private var unitKey: String?

    /// Big single countdown digit (3, 2, 1).
    func setCount(_ n: Int) {
        digits.alpha = 0
        unit.attributedText = nil
        unitKey = nil
        word.alpha = 0
        bigDigit.litColor = TimeTapArt.amber
        bigDigit.setText("\(n)")
        bigDigit.alpha = 1
        bigDigit.removeAllActions()
        bigDigit.setScale(1.25)
        bigDigit.run(Motion.springScale(to: 1, duration: 0.4, damping: 0.6))
    }

    /// A big word in the middle of the screen ("GO!").
    func setWord(_ t: String, color: UIColor) {
        digits.alpha = 0
        bigDigit.alpha = 0
        unit.attributedText = nil
        unitKey = nil
        word.attributedText = NSAttributedString(string: t, attributes: [
            .font: UIFont.systemFont(ofSize: bigDigit.height * 0.85, weight: .heavy), .foregroundColor: color, .kern: 2])
        word.alpha = 1
        word.removeAllActions()
        word.setScale(0.7)
        word.run(Motion.springScale(to: 1, duration: 0.45, damping: 0.55))
    }

    var digitsCenter: CGPoint { CGPoint(x: position.x + digits.position.x, y: position.y + digits.position.y) }
}
