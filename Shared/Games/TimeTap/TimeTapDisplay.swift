import SpriteKit
import UIKit

/// The game-show display above the button: a marquee frame with warm bulbs around a dark inset screen in two tiers:
/// - top "STOP AT": the round's target in big gold 7-segment digits (shown whenever a round is on screen);
/// - bottom "TIME": the clock (cool white digits), "READY?", the 3·2·1 countdown, "GO!" and the result line.
/// The auto intro first uses the whole screen ("STOP THE TIMER AT", the target pops in big at the center), then the
/// target glides up into its tier (`introSettle`). Words are SF Pro labels; numbers are `TimeTapSevenSeg` digits.
final class TimeTapDisplay: SKNode {
    /// The target digits are built at the intro pop size and shown at 1 / popScale in their tier (crisp both ways).
    static let popScale: CGFloat = 1.4

    static func margin(width w: CGFloat) -> CGFloat { max(12, min(16, w * 0.045)) }
    static func targetHeight(clock hc: CGFloat) -> CGFloat { max(40, (hc * 0.78).rounded()) }
    /// Display height for a width and a clock digit height: top tier (target) + bottom tier (clock + result) + frame.
    static func height(width w: CGFloat, clockHeight hc: CGFloat) -> CGFloat {
        targetHeight(clock: hc) + 34 + hc + 60 + 2 * margin(width: w)
    }

    let size: CGSize
    let clockHeight: CGFloat
    let targetHeight: CGFloat
    // Top tier ("STOP AT").
    let targetCaption = SKLabelNode()
    let target: TimeTapSevenSeg
    private let targetUnit = SKLabelNode()
    private let tierGlow = SKSpriteNode()
    private let divider = SKSpriteNode()
    // Bottom tier ("TIME").
    let caption = SKLabelNode()
    let corner = SKLabelNode()
    let sub = SKLabelNode()
    let unit = SKLabelNode()
    let digits: TimeTapSevenSeg
    let bigDigit: TimeTapSevenSeg
    let word = SKLabelNode()
    // Intro (whole screen).
    let headline = SKLabelNode()
    let introLine = SKLabelNode()
    let introLine2 = SKLabelNode()
    /// Tiebreaker warning: an eye-off icon over "THE TIMER" / "WILL BE HIDDEN".
    private let warn = SKNode()
    private let warnIcon = SKSpriteNode()
    private let warnLine1 = SKLabelNode()
    private let warnLine2 = SKLabelNode()

    private var bulbs: [SKSpriteNode] = []
    private let screenRect: CGRect
    private let targetHome: CGPoint
    private let targetPop: CGPoint
    private let headlineY: CGFloat
    /// What `unit` currently shows (the running clock calls `setTime` every frame; labels re-rasterize on every set).
    private var unitKey: String?

    init(width w: CGFloat, clockHeight hc: CGFloat) {
        let m = Self.margin(width: w)
        let h = Self.height(width: w, clockHeight: hc)
        size = CGSize(width: w, height: h)
        clockHeight = hc
        let ht = Self.targetHeight(clock: hc), hBig = ht * Self.popScale
        targetHeight = ht
        let screen = CGRect(x: -w / 2 + m, y: -h / 2 + m, width: w - m * 2, height: h - m * 2)
        screenRect = screen
        digits = TimeTapSevenSeg(slots: 4, height: hc, dotAfter: 1)
        bigDigit = TimeTapSevenSeg(slots: 1, height: hc * 1.04, dotAfter: nil)
        target = TimeTapSevenSeg(slots: 4, height: hBig, dotAfter: 1)
        let top = screen.maxY, tierH = ht + 34
        targetHome = CGPoint(x: -ht * 0.14, y: top - 25 - ht / 2)
        targetPop = CGPoint(x: -hBig * 0.14, y: screen.midY - 2)
        headlineY = top - 26
        super.init()
        let frame = SKSpriteNode(texture: Self.frameTexture(size: size, screen: screen))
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
        // Top tier: a soft gold wash behind the target + a hairline under it.
        let gw = screen.width * 0.86
        tierGlow.texture = GameArt.texture("timetap-tierglow-\(Int(gw))", size: CGSize(width: gw, height: gw)) { ctx, r in
            FlatArt.glow(ctx, center: CGPoint(x: r.midX, y: r.midY), radius: r.width / 2, color: TimeTapArt.amber, strength: 0.16)
        }
        tierGlow.size = CGSize(width: gw, height: tierH * 1.1)
        tierGlow.position = CGPoint(x: 0, y: top - tierH / 2)
        tierGlow.zPosition = 1.5
        addChild(tierGlow)
        divider.color = UIColor(white: 1, alpha: 0.12)
        divider.size = CGSize(width: screen.width - 28, height: 1)
        divider.position = CGPoint(x: 0, y: top - tierH)
        divider.zPosition = 2
        addChild(divider)
        for l in [targetCaption, caption, corner, sub, unit, word, headline, introLine, introLine2] {
            l.fontName = Theme.skFontName(.bold)
            l.verticalAlignmentMode = .center
            l.zPosition = 3
            addChild(l)
        }
        targetCaption.horizontalAlignmentMode = .left
        targetCaption.position = CGPoint(x: screen.minX + 14, y: top - 15)
        targetCaption.attributedText = Self.small("Stop at", color: TimeTapArt.amber.withAlphaComponent(0.9))
        target.position = targetHome
        target.zPosition = 4
        target.litColor = TimeTapArt.amber
        target.hidesBlankLead = true
        addChild(target)
        targetUnit.fontName = Theme.skFontName(.bold)
        targetUnit.verticalAlignmentMode = .center
        targetUnit.horizontalAlignmentMode = .left
        targetUnit.position = CGPoint(x: target.totalWidth / 2 + hBig * 0.12, y: -hBig * 0.32)
        targetUnit.attributedText = Self.text("s", size: max(12, hBig * 0.3), color: TimeTapArt.amber.withAlphaComponent(0.75))
        target.addChild(targetUnit)

        let bTop = top - tierH
        caption.horizontalAlignmentMode = .left
        caption.position = CGPoint(x: screen.minX + 14, y: bTop - 15)
        corner.horizontalAlignmentMode = .right
        corner.position = CGPoint(x: screen.maxX - 14, y: bTop - 15)
        digits.position = CGPoint(x: -hc * 0.14, y: bTop - 25 - hc / 2)
        digits.zPosition = 2
        addChild(digits)
        unit.horizontalAlignmentMode = .left
        unit.position = CGPoint(x: digits.position.x + digits.totalWidth / 2 + hc * 0.12, y: digits.position.y - hc * 0.32)
        // Countdown digits and words sit centered in the tier under its caption (no result line below them).
        bigDigit.position = CGPoint(x: 0, y: (bTop - 22 + screen.minY) / 2)
        bigDigit.zPosition = 2
        addChild(bigDigit)
        word.position = bigDigit.position
        sub.position = CGPoint(x: 0, y: digits.position.y - hc / 2 - 17)
        headline.position = CGPoint(x: 0, y: headlineY)
        introLine.position = CGPoint(x: 0, y: screen.minY + 30)
        introLine2.position = CGPoint(x: 0, y: screen.minY + 13)
        warn.zPosition = 3
        addChild(warn)
        let iconS = min(46, (screen.height * 0.24).rounded())
        warnIcon.texture = Self.eyeOffTexture(size: iconS, color: TimeTapArt.late)
        warnIcon.size = CGSize(width: iconS, height: iconS)
        warnIcon.position = CGPoint(x: 0, y: screen.midY + screen.height * 0.27)
        warn.addChild(warnIcon)
        let fs = min(25, (screen.width * 0.08).rounded())
        for (l, t, c, y) in [(warnLine1, "THE TIMER", UIColor.white, screen.midY + fs * 0.1),
                             (warnLine2, "WILL BE HIDDEN", TimeTapArt.late, screen.midY - fs * 1.15)] {
            l.verticalAlignmentMode = .center
            l.attributedText = NSAttributedString(string: t, attributes: [
                .font: UIFont.systemFont(ofSize: fs, weight: .heavy), .foregroundColor: c, .kern: 1.8])
            l.position = CGPoint(x: 0, y: y)
            warn.addChild(l)
        }
        clear()
        setTarget(nil)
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

    /// Static screens: both tiers shown, the bottom tier empty, intro words gone (the target is set by `setTarget`).
    func clear() {
        for l in [caption, corner, sub, unit, word, headline, introLine, introLine2] {
            l.removeAllActions()
            l.text = nil
            l.attributedText = nil
        }
        for l in [caption, corner, sub, unit] { l.alpha = 1 }
        for l in [word, headline, introLine, introLine2] { l.alpha = 0; l.setScale(1) }
        warn.removeAllActions()
        warn.alpha = 0
        unitKey = nil
        digits.removeAllActions()
        digits.alpha = 0
        bigDigit.removeAllActions()
        bigDigit.alpha = 0
        showTiers(true)
    }

    private func fade(_ n: SKNode, _ a: CGFloat, _ d: TimeInterval) {
        n.removeAction(forKey: "fade")
        if d <= 0 { n.alpha = a } else { n.run(.fadeAlpha(to: a, duration: d), withKey: "fade") }
    }

    /// The tier frame (captions, gold wash, hairline). The target digits are separate (`setTarget`).
    func showTiers(_ on: Bool, duration d: TimeInterval = 0) {
        for n in [tierGlow, divider, targetCaption, caption, corner] as [SKNode] { fade(n, on ? 1 : 0, d) }
    }

    /// Where the target sits for a value at a scale: centered on its lit digits + unit (a blank tens slot is hidden).
    private func targetSpot(_ base: CGPoint, value v: Int, scale k: CGFloat) -> CGPoint {
        CGPoint(x: base.x - (v < 1000 ? (target.digitWidth + target.gap) / 2 * k : 0), y: base.y)
    }

    private var targetValue = 0

    /// The target (hundredths) in its "STOP AT" slot; nil hides it.
    func setTarget(_ v: Int?) {
        target.removeAllActions()
        target.setScale(1 / Self.popScale)
        target.alpha = v == nil ? 0 : 1
        if let v { targetValue = v; target.setHundredths(v) }
        target.position = targetSpot(targetHome, value: targetValue, scale: 1 / Self.popScale)
    }

    // MARK: Intro (auto: STOP THE TIMER AT -> pop -> READY? -> 3 · 2 · 1 -> GO!)
    // `pace` scales durations (1 normal, 1/3 after a skip tap).

    /// The screen goes dark (the bulbs keep chasing).
    func introBegin(pace: Double) {
        let d = 0.22 * pace
        showTiers(false, duration: d)
        for n in [target, digits, unit, sub, bigDigit, word, headline, introLine, introLine2, warn] as [SKNode] { fade(n, 0, d) }
    }

    /// A short centered beat ("YOUR TURN", "IT'S A TIE!", "TIEBREAKER") before the title, with an optional line below.
    func introBeat(_ t: String, color: UIColor, line: NSAttributedString? = nil, pace: Double, reduceMotion: Bool) {
        warn.removeAllActions()
        fade(warn, 0, 0.12 * pace)
        headline.removeAllActions()
        headline.attributedText = NSAttributedString(string: t, attributes: [
            .font: UIFont.systemFont(ofSize: min(30, clockHeight * 0.5), weight: .heavy), .foregroundColor: color, .kern: 2.4])
        headline.position = CGPoint(x: 0, y: screenRect.midY + (line == nil ? 0 : 8))
        pop(headline, from: 0.7, pace: pace, reduceMotion: reduceMotion)
        introLine2.removeAllActions()
        introLine2.alpha = 0
        introLine.removeAllActions()
        introLine.attributedText = line
        introLine.alpha = 0
        if line != nil { introLine.run(.sequence([.wait(forDuration: 0.15 * pace), .fadeIn(withDuration: 0.25 * pace)])) }
    }

    /// Tiebreaker: "THE TIMER / WILL BE HIDDEN" under an eye-off icon, big and centered (held by the stage >= 1.5 s).
    func introHidden(pace: Double, reduceMotion: Bool) {
        for l in [headline, introLine2] {
            l.removeAllActions()
            l.run(.fadeOut(withDuration: 0.12 * pace))
        }
        introLine.removeAllActions()
        introLine.alpha = 0
        introLine.attributedText = Self.text("Count the seconds in your head", size: 13, weight: .semibold,
                                             color: UIColor(white: 1, alpha: 0.82))
        introLine.run(.sequence([.wait(forDuration: 0.35 * pace), .fadeIn(withDuration: 0.3 * pace)]))
        pop(warn, from: 0.75, pace: pace, reduceMotion: reduceMotion, delay: 0.1 * pace)
        warnIcon.removeAllActions()
        warnIcon.alpha = 1
        if !reduceMotion {
            // The icon "blinks shut" once: a quick squash on the vertical axis.
            warnIcon.run(.sequence([.wait(forDuration: 0.5 * pace), .scaleY(to: 0.15, duration: 0.09),
                                    .scaleY(to: 1, duration: 0.14)]))
        }
    }

    /// "STOP THE TIMER AT" slides in at the top; the round's rule (+ the friend's result) fade in at the bottom.
    func introTitle(rule: NSAttributedString?, line2: NSAttributedString?, pace: Double, reduceMotion: Bool) {
        let d = 0.35 * pace
        warn.removeAllActions()
        fade(warn, 0, 0.15 * pace)
        let title = NSAttributedString(string: "STOP THE TIMER AT", attributes: [
            .font: UIFont.systemFont(ofSize: 16, weight: .heavy), .foregroundColor: UIColor.white, .kern: 2.6])
        let y = headlineY
        let enter = SKAction.run { [weak headline] in
            guard let headline else { return }
            headline.attributedText = title
            headline.setScale(1)
            headline.position = CGPoint(x: 0, y: reduceMotion ? y : y - 12)
        }
        let slide = SKAction.move(to: CGPoint(x: 0, y: y), duration: d)
        slide.timingMode = .easeOut
        headline.removeAllActions()
        headline.run(.sequence([headline.alpha > 0.01 ? .fadeOut(withDuration: 0.15 * pace) : .wait(forDuration: 0), enter,
                                .group([.fadeIn(withDuration: d), reduceMotion ? .wait(forDuration: 0) : slide])]))
        for (l, t) in [(introLine, rule), (introLine2, line2)] {
            l.removeAllActions()
            l.attributedText = t
            l.alpha = 0
            l.run(.sequence([.wait(forDuration: 0.2 * pace), .fadeIn(withDuration: d)]))
        }
    }

    /// The target pops in big at the center (0.4 -> ~1.08 -> 1) and the bulbs flash.
    func introPop(_ v: Int, reduceMotion: Bool) {
        target.removeAllActions()
        targetValue = v
        target.setHundredths(v)
        target.position = targetSpot(targetPop, value: v, scale: 1)
        if reduceMotion {
            target.setScale(1)
            target.alpha = 0
            target.run(.fadeIn(withDuration: 0.25))
        } else {
            target.alpha = 1
            target.setScale(0.4)
            target.run(Motion.springScale(to: 1, duration: 0.6, damping: 0.55))
            flashBulbs()
        }
    }

    /// The target glides up into its "STOP AT" slot, the tiers come back and "READY?" pops in the clock tier.
    func introSettle(pace: Double, reduceMotion: Bool) {
        for l in [headline, introLine, introLine2] {
            l.removeAllActions()
            l.run(.fadeOut(withDuration: 0.2 * pace))
        }
        showTiers(true, duration: 0.3 * pace)
        sub.attributedText = nil
        for n in [sub, unit] as [SKNode] { fade(n, 1, 0) }
        target.removeAllActions()
        let homeScale = 1 / Self.popScale, home = targetSpot(targetHome, value: targetValue, scale: homeScale)
        if reduceMotion {
            target.run(.sequence([.fadeOut(withDuration: 0.15 * pace),
                                  .run { [weak target] in target?.position = home; target?.setScale(homeScale) },
                                  .fadeIn(withDuration: 0.2 * pace)]))
        } else {
            let shrink = SKAction.scale(to: homeScale, duration: 0.42 * pace)
            shrink.timingMode = .easeInEaseOut
            target.run(.group([Motion.springMove(to: home, duration: 0.5 * pace, damping: 0.8), shrink]))
        }
        setWord("READY?", color: .white, pace: pace, reduceMotion: reduceMotion, delay: 0.18 * pace)
    }

    private func pop(_ n: SKNode, from s: CGFloat, pace: Double, reduceMotion: Bool, delay: TimeInterval = 0) {
        n.removeAllActions()
        n.alpha = 0
        let show: SKAction = reduceMotion
            ? .fadeIn(withDuration: 0.2 * pace)
            : .group([.fadeIn(withDuration: 0.12 * pace),
                      .sequence([.scale(to: s, duration: 0), Motion.springScale(to: 1, duration: 0.45 * pace, damping: 0.55)])])
        n.run(delay > 0 ? .sequence([.wait(forDuration: delay), show]) : show)
    }

    /// Big single countdown digit (3, 2, 1): a springy pop.
    func setCount(_ n: Int, pace: Double = 1, reduceMotion: Bool = false) {
        digits.alpha = 0
        unit.attributedText = nil
        unitKey = nil
        word.removeAllActions()
        word.alpha = 0
        bigDigit.litColor = TimeTapArt.clock
        bigDigit.setText("\(n)")
        pop(bigDigit, from: 0.45, pace: pace, reduceMotion: reduceMotion)
    }

    /// A big word in the clock tier ("READY?", "GO!").
    func setWord(_ t: String, color: UIColor, pace: Double = 1, reduceMotion: Bool = false, delay: TimeInterval = 0) {
        digits.alpha = 0
        bigDigit.removeAllActions()
        bigDigit.alpha = 0
        unit.attributedText = nil
        unitKey = nil
        word.attributedText = NSAttributedString(string: t, attributes: [
            .font: UIFont.systemFont(ofSize: bigDigit.height * 0.8, weight: .heavy), .foregroundColor: color, .kern: 2])
        pop(word, from: 0.6, pace: pace, reduceMotion: reduceMotion, delay: delay)
    }

    /// An eye with a slash (drawn in code): the "timer hidden" mark.
    static func eyeOffTexture(size s: CGFloat, color: UIColor) -> SKTexture {
        GameArt.texture("timetap-eyeoff-\(Int(s))", size: CGSize(width: s, height: s)) { ctx, r in
            let lw = max(2, s * 0.075)
            let c = CGPoint(x: r.midX, y: r.midY)
            let w = r.width * 0.84, h = r.height * 0.62
            let eye = UIBezierPath()
            eye.move(to: CGPoint(x: c.x - w / 2, y: c.y))
            eye.addQuadCurve(to: CGPoint(x: c.x + w / 2, y: c.y), controlPoint: CGPoint(x: c.x, y: c.y - h))
            eye.addQuadCurve(to: CGPoint(x: c.x - w / 2, y: c.y), controlPoint: CGPoint(x: c.x, y: c.y + h))
            eye.close()
            ctx.setStrokeColor(color.cgColor)
            ctx.setFillColor(color.cgColor)
            ctx.setLineWidth(lw)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.addPath(eye.cgPath)
            ctx.strokePath()
            let pr = s * 0.125
            ctx.fillEllipse(in: CGRect(x: c.x - pr, y: c.y - pr, width: pr * 2, height: pr * 2))
            // The slash, with a cut-out gap on each side so it reads as "off".
            let a = CGPoint(x: r.minX + s * 0.15, y: r.minY + s * 0.15), b = CGPoint(x: r.maxX - s * 0.15, y: r.maxY - s * 0.15)
            ctx.setBlendMode(.clear)
            ctx.setLineWidth(lw * 3)
            ctx.move(to: a); ctx.addLine(to: b)
            ctx.strokePath()
            ctx.setBlendMode(.normal)
            ctx.setLineWidth(lw)
            ctx.move(to: a); ctx.addLine(to: b)
            ctx.strokePath()
        }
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

    /// Clock tier captions (top-left / top-right).
    func setCaption(_ t: String?, corner c: NSAttributedString? = nil) {
        caption.attributedText = t.map { Self.small($0) }
        corner.attributedText = c
    }

    func setSub(_ t: NSAttributedString?) { sub.attributedText = t }

    /// Shows a time on the clock digits (hundredths), or ghost/dashes when `value` is nil.
    func setTime(_ value: Int?, color: UIColor = TimeTapArt.clock, unitText: String? = "s", dashes: Bool = false) {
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

    var digitsCenter: CGPoint { CGPoint(x: position.x + digits.position.x, y: position.y + digits.position.y) }
    var targetCenter: CGPoint { CGPoint(x: position.x + target.position.x, y: position.y + target.position.y) }
}
