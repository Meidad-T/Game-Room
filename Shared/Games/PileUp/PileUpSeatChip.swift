import UIKit
import SpriteKit

/// One opponent at the table: a round seat plate on the rail (profile avatar, fine rim, the name under it, idle
/// strikes as tiny dots on the rim) and, in front of it on the felt, a fan of their card backs — the fan IS the count
/// (1, 2, 3 ... up to 10 visibly separate cards; more = a tighter fan whose top back carries the count in its gold
/// medallion). The fan slides a little further onto the felt when a long name label would run under it.
/// Their turn: a pool of lamp light on the felt in front of them, a soft halo and the 25 s timer ring on the plate.
/// Last card: a gold edge glow around the single back. Removed: the plate greys out with "Out". Winner: gold.
final class PileUpSeatChip: SKNode {
    let seat: Seat
    let geo: PileUpTableLayout.SeatGeo
    let diameter: CGFloat
    let fanW: CGFloat
    let fanH: CGFloat
    private let pool = SKSpriteNode()
    private let fan = SKNode()
    private var fanCards: [SKSpriteNode] = []
    private let lastGlow = SKSpriteNode()
    /// How far the fan sits past its layout spot (along `facing`) to clear the name label.
    private var fanPush: CGFloat = 0
    private var shownName = ""
    private let halo = SKSpriteNode()
    private let plate = SKSpriteNode()
    private let avatar = SKSpriteNode()
    private let initial = SKLabelNode(fontNamed: Theme.skFontName(.bold))
    private let outShade = SKShapeNode()
    private let outLabel = SKLabelNode()
    private let nameShadow = SKLabelNode()
    private let nameLabel = SKLabelNode()
    private let strikeDots = SKNode()
    private let timer = SKShapeNode()
    private let skipped = SKSpriteNode()
    private(set) var shownCount = -1
    private var plateKey = ""
    private var litKey = ""
    private var shownStrikes = -1

    /// Where drawn cards fly to / played cards come from (scene coordinates).
    var fanPoint: CGPoint { CGPoint(x: geo.fanCenter.x + cos(geo.facing) * fanPush, y: geo.fanCenter.y + sin(geo.facing) * fanPush) }
    /// The fan's card rotation in the scene (for flights).
    var fanRotation: CGFloat { geo.facing - .pi / 2 }

    init(seat: Seat, geo: PileUpTableLayout.SeatGeo, diameter d: CGFloat, fanW: CGFloat, fanH: CGFloat) {
        self.seat = seat
        self.geo = geo
        diameter = d
        self.fanW = fanW
        self.fanH = fanH
        super.init()
        position = geo.plate
        let toFan = CGPoint(x: geo.fanCenter.x - geo.plate.x, y: geo.fanCenter.y - geo.plate.y)
        let poolR = (fanH * 1.9 + d * 0.6).rounded()
        pool.texture = PileUpArt.lightPool(radius: poolR, color: .white)
        pool.size = CGSize(width: poolR * 2, height: poolR * 2)
        pool.position = CGPoint(x: toFan.x * 0.9, y: toFan.y * 0.9)
        pool.blendMode = .add
        pool.alpha = 0
        pool.zPosition = -10
        fan.zRotation = geo.facing
        fan.zPosition = 0
        lastGlow.texture = PileUpArt.cardGlow(width: fanW, color: PileUpArt.pal.gold)
        lastGlow.size = lastGlow.texture?.size() ?? .zero
        lastGlow.zPosition = -1
        lastGlow.isHidden = true
        fan.addChild(lastGlow)
        let side = PileUpArt.plateSide(d)
        halo.texture = PileUpArt.halo(diameter: d, color: .white)
        halo.size = CGSize(width: d * 2, height: d * 2)
        halo.blendMode = .add
        halo.alpha = 0
        halo.zPosition = 10
        plate.size = CGSize(width: side, height: side)
        plate.zPosition = 11
        let ad = PileUpArt.plateAvatar(d)
        avatar.size = CGSize(width: ad, height: ad)
        avatar.zPosition = 12
        initial.fontSize = d * 0.4
        initial.verticalAlignmentMode = .center
        initial.zPosition = 12
        outShade.path = CGPath(ellipseIn: CGRect(x: -ad / 2, y: -ad / 2, width: ad, height: ad), transform: nil)
        outShade.fillColor = UIColor(white: 0, alpha: 0.55)
        outShade.lineWidth = 0
        outShade.zPosition = 13
        outShade.isHidden = true
        outLabel.attributedText = NSAttributedString(string: "Out", attributes: [
            .font: UIFont.systemFont(ofSize: max(10, d * 0.26), weight: .bold), .foregroundColor: UIColor.white])
        outLabel.verticalAlignmentMode = .center
        outLabel.zPosition = 14
        outLabel.isHidden = true
        timer.lineWidth = 2.5
        timer.lineCap = .round
        timer.zPosition = 15
        strikeDots.zPosition = 15
        for (n, z) in [(nameShadow, CGFloat(16)), (nameLabel, 17)] {
            n.verticalAlignmentMode = .center
            n.horizontalAlignmentMode = geo.nameAlign < 0 ? .left : geo.nameAlign > 0 ? .right : .center
            n.position = geo.nameOffset
            n.zPosition = z
        }
        nameShadow.position.y -= 1
        skipped.zPosition = 20
        skipped.alpha = 0
        for n in [pool, fan, halo, plate, avatar, initial, outShade, outLabel, timer, strikeDots,
                  nameShadow, nameLabel, skipped] as [SKNode] { addChild(n) }
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(name: String, maxNameWidth: CGFloat, avatar tex: SKTexture?, color: UIColor, cards: Int, strikes: Int,
                removed: Bool, isTurn: Bool, isWinner: Bool, animated: Bool) {
        let p = PileUpArt.pal
        let on = isTurn && !removed && !isWinner
        let key = isWinner ? "W" : on ? "T" : "I"
        if key != plateKey {
            plateKey = key
            plate.texture = PileUpArt.plate(diameter: diameter, rim: isWinner ? p.gold : on ? p.lamp : p.plateRim.withAlphaComponent(0.8))
        }
        if let tex {
            avatar.texture = tex
            avatar.isHidden = false
            initial.isHidden = true
        } else {
            avatar.isHidden = true
            initial.isHidden = false
            initial.text = String(name.prefix(1)).uppercased()
            initial.fontColor = color
        }
        let fs: CGFloat = diameter >= 48 ? 12 : 11
        let shown = Self.truncate(name, width: maxNameWidth, size: fs)
        let weight: UIFont.Weight = on || isWinner ? .bold : .semibold
        nameLabel.attributedText = NSAttributedString(string: shown, attributes: [
            .font: UIFont.systemFont(ofSize: fs, weight: weight), .foregroundColor: isWinner ? p.gold : on ? PileUpArt.beamText : p.textDim])
        nameShadow.attributedText = NSAttributedString(string: shown, attributes: [
            .font: UIFont.systemFont(ofSize: fs, weight: weight), .foregroundColor: UIColor(white: 0, alpha: Theme.isDay ? 0.65 : 0.5)])
        outShade.isHidden = !removed
        outLabel.isHidden = !removed
        plate.alpha = removed ? 0.6 : 1
        avatar.alpha = removed ? 0.7 : 1
        setStrikes(removed || isWinner ? 0 : strikes)
        setLit(on ? "T" : isWinner ? "W" : "", animated: animated)
        setCount(removed || isWinner ? 0 : cards, animated: animated)
        if shown != shownName { shownName = shown; fitFan(animated: animated) }
    }

    /// Slides the fan along `facing` until no card overlaps the name label (side seats: the fan spreads along the
    /// rail, right where the name sits under the plate).
    private func fitFan(animated: Bool) {
        let label = nameLabel.calculateAccumulatedFrame().insetBy(dx: -2, dy: -1)
        guard label.width > 1, shownCount > 0 else { return }
        let visible = min(shownCount, 12)
        let c = cos(geo.facing), sn = sin(geo.facing)
        func hits(_ push: CGFloat) -> Bool {
            for i in 0..<visible {
                let slot = fanSlot(i, of: visible)
                let cr = cos(slot.rot), sr = sin(slot.rot)
                var minX = CGFloat.greatestFiniteMagnitude, maxX = -minX, minY = minX, maxY = -minX
                for (dx, dy) in [(-fanW / 2, -fanH / 2), (fanW / 2, -fanH / 2), (fanW / 2, fanH / 2), (-fanW / 2, fanH / 2)] {
                    let fx = slot.p.x + push + dx * cr - dy * sr, fy = slot.p.y + dx * sr + dy * cr
                    let x = fx * c - fy * sn, y = fx * sn + fy * c
                    minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
                }
                if CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).insetBy(dx: 1.5, dy: 1.5).intersects(label) { return true }
            }
            return false
        }
        var push: CGFloat = 0
        while push < fanH * 0.9 && hits(push) { push += 2 }
        guard abs(push - fanPush) > 0.5 else { return }
        fanPush = push
        let to = CGPoint(x: c * push, y: sn * push)
        fan.removeAction(forKey: "push")
        if animated { fan.run(.move(to: to, duration: 0.2), withKey: "push") } else { fan.position = to }
        pool.position = CGPoint(x: (geo.fanCenter.x - geo.plate.x) * 0.9 + to.x, y: (geo.fanCenter.y - geo.plate.y) * 0.9 + to.y)
    }

    /// The name label's frame in `node`'s coordinates (the win tray hides names it would cut in half).
    func nameFrame(in node: SKNode) -> CGRect {
        let f = nameLabel.calculateAccumulatedFrame()
        let a = convert(CGPoint(x: f.minX, y: f.minY), to: node), b = convert(CGPoint(x: f.maxX, y: f.maxY), to: node)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    func setNameHidden(_ hidden: Bool) {
        for n in [nameLabel, nameShadow] {
            n.removeAction(forKey: "name")
            n.run(.fadeAlpha(to: hidden ? 0 : 1, duration: 0.2), withKey: "name")
        }
    }

    // MARK: Fan

    /// Fan slot of card `i` of `n` in fan coordinates (x = the direction the seat faces): cards pivot around a point
    /// behind the plate so their near ends stay at `fanStart` and they spread sideways.
    func fanSlot(_ i: Int, of n: Int) -> (p: CGPoint, rot: CGFloat) {
        let visible = max(1, min(n, 12))
        let r = fanH * 1.7
        // Lateral offset between neighbouring cards (at mid-card): loose for a few cards, tighter for many, and never
        // wider than this seat's room (a crowded table gets thick, compressed fans; every card edge still shows).
        var spread = fanW * (n <= 10 ? 0.4 : 0.3)
        if visible > 1 { spread = max(fanW * 0.16, min(spread, (geo.fanMaxWidth - fanW) / CGFloat(visible - 1))) }
        let step = spread / (r + fanH / 2)
        let a = (CGFloat(i) - CGFloat(visible - 1) / 2) * step
        let reach = r + fanH / 2
        return (CGPoint(x: geo.fanStart - r + cos(a) * reach, y: sin(a) * reach), a - .pi / 2)
    }

    /// Shows `n` card backs (animated: cards slide to their new slots, new ones grow in, leaving ones fade).
    func setCount(_ n: Int, animated: Bool) {
        guard n != shownCount else { return }
        let old = shownCount
        shownCount = n
        let visible = min(max(0, n), 12)
        let size = PileUpArt.cardSize(fanW)
        let pad = PileUpArt.shadowPad(fanW)
        let motion = animated && old >= 0 && !UIAccessibility.isReduceMotionEnabled
        while fanCards.count < visible {
            let card = SKSpriteNode(texture: PileUpArt.back(width: fanW), size: size)
            let shade = SKSpriteNode(texture: PileUpArt.shadow(width: fanW),
                                     size: CGSize(width: size.width + pad * 2, height: size.height + pad * 2))
            shade.position = CGPoint(x: 0, y: -size.height * 0.03)
            shade.zPosition = -0.25
            shade.alpha = 0.75
            card.addChild(shade)
            fan.addChild(card)
            let slot = fanSlot(fanCards.count, of: visible)
            card.position = slot.p
            card.zRotation = slot.rot
            if motion {
                card.setScale(0.6)
                card.alpha = 0
                card.run(.group([.fadeIn(withDuration: 0.15), Motion.springScale(to: 1, duration: 0.35)]))
            }
            fanCards.append(card)
        }
        while fanCards.count > visible {
            let card = fanCards.removeLast()
            if motion {
                card.run(.sequence([.group([.fadeOut(withDuration: 0.18), .scale(to: 0.7, duration: 0.18)]), .removeFromParent()]))
            } else {
                card.removeFromParent()
            }
        }
        for (i, card) in fanCards.enumerated() {
            let slot = fanSlot(i, of: visible)
            card.zPosition = CGFloat(i) * 0.5
            if motion {
                card.run(.group([.move(to: slot.p, duration: 0.22), .rotate(toAngle: slot.rot, duration: 0.22, shortestUnitArc: true)]))
            } else {
                card.position = slot.p
                card.zRotation = slot.rot
            }
        }
        lastGlow.isHidden = n != 1
        lastGlow.removeAllActions()
        if n == 1 {
            let slot = fanSlot(0, of: 1)
            lastGlow.position = slot.p
            lastGlow.zRotation = slot.rot
            lastGlow.alpha = 0.95
            if !UIAccessibility.isReduceMotionEnabled {
                lastGlow.run(.repeatForever(.sequence([.fadeAlpha(to: 0.45, duration: 1.1), .fadeAlpha(to: 0.95, duration: 1.1)])))
            }
        }
        // A big fan's top back shows the count in its medallion (the others keep the plain back).
        for (i, card) in fanCards.enumerated() {
            card.texture = n > 10 && i == fanCards.count - 1 ? PileUpArt.back(width: fanW, count: n) : PileUpArt.back(width: fanW)
        }
        if !shownName.isEmpty { fitFan(animated: animated) }
    }

    // MARK: Turn light, timer, strikes

    private func setLit(_ key: String, animated: Bool) {
        guard key != litKey else { return }
        litKey = key
        let on = !key.isEmpty
        let tint = key == "W" ? PileUpArt.pal.gold : PileUpArt.pal.lamp
        for n in [pool, halo] {
            n.color = tint
            n.colorBlendFactor = 1
            n.removeAllActions()
            let target: CGFloat = on ? (n === pool ? (Theme.isDay ? 0.7 : 0.85) : 0.9) : 0
            if animated { n.run(.fadeAlpha(to: target, duration: on ? 0.35 : 0.25)) } else { n.alpha = target }
            if on && !UIAccessibility.isReduceMotionEnabled {
                n.run(.sequence([.wait(forDuration: 0.4), .repeatForever(.sequence([
                    .fadeAlpha(to: target * 0.7, duration: 1.6), .fadeAlpha(to: target, duration: 1.6)]))]))
            }
        }
    }

    private func setStrikes(_ n: Int) {
        guard n != shownStrikes else { return }
        shownStrikes = n
        strikeDots.removeAllChildren()
        guard n > 0 else { return }
        let r = diameter / 2 + 0.5
        for i in 0..<3 {
            let dot = SKShapeNode(circleOfRadius: 2.6)
            let a = -CGFloat.pi * (0.16 + 0.12 * CGFloat(i))
            dot.position = CGPoint(x: cos(a) * r, y: sin(a) * r)
            dot.fillColor = i < n ? PileUpArt.pal.rose : PileUpArt.pal.plateFill
            dot.strokeColor = i < n ? PileUpArt.pal.plateFill : UIColor(white: 1, alpha: 0.5)
            dot.lineWidth = 1
            strikeDots.addChild(dot)
        }
    }

    /// The timer ring: `fraction` of the turn left (nil = hidden).
    func setTimer(_ fraction: CGFloat?) {
        guard let f = fraction else { timer.path = nil; return }
        timer.path = PileUpArt.timerArc(radius: diameter / 2 + 3.5, fraction: f)
        timer.strokeColor = PileUpArt.timerColor(f)
    }

    /// A short "Skipped" pill that pops over the plate (inside the seat, so it never leaves the screen).
    func popSkipped() {
        let t = PileUpArt.pill("Skipped", height: 18, fill: PileUpArt.pal.rose, textColor: .white, weight: .heavy, key: "skipped")
        skipped.texture = t
        skipped.size = t.size()
        skipped.removeAllActions()
        skipped.position = CGPoint(x: 0, y: -diameter * 0.18)
        skipped.alpha = 0
        skipped.setScale(0.7)
        skipped.run(.sequence([.group([.fadeIn(withDuration: 0.12), Motion.springScale(to: 1, duration: 0.4)]),
                               .wait(forDuration: 0.9), .fadeOut(withDuration: 0.3)]))
        if !UIAccessibility.isReduceMotionEnabled {
            let x = position.x
            run(.sequence([.moveTo(x: x - 4, duration: 0.05), .moveTo(x: x + 4, duration: 0.08), .moveTo(x: x, duration: 0.06)]))
        }
    }

    /// Winner: a springy pop of the plate.
    func celebrate() {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        for n in [plate, avatar, initial] as [SKNode] {
            n.run(.sequence([.scale(to: 1.18, duration: 0.12), Motion.springScale(to: 1, duration: 0.5, damping: 0.5)]))
        }
    }

    static func truncate(_ s: String, width: CGFloat, size: CGFloat) -> String {
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        func w(_ t: String) -> CGFloat { (t as NSString).size(withAttributes: [.font: font]).width }
        guard w(s) > width else { return s }
        var t = s
        while !t.isEmpty && w(t + "…") > width { t.removeLast() }
        return t + "…"
    }
}
