import UIKit
import SpriteKit

/// One opponent on the top arc: avatar in a seat-colored chip ring, name, card-count badge, idle-strike dots,
/// "LAST CARD" / "REMOVED" / "WINNER" badges and the 25 s timer ring (driven by the stage).
final class PileUpSeatChip: SKNode {
    let seat: Seat
    let diameter: CGFloat
    private let ring = SKSpriteNode()
    private let avatar = SKSpriteNode()
    private let initial = SKLabelNode(fontNamed: Theme.skFontName(.bold))
    private let nameLabel = SKLabelNode(fontNamed: Theme.skFontName(.semibold))
    private let count = SKSpriteNode()
    private let below = SKSpriteNode()
    private let timer = SKShapeNode()
    private let skipped = SKSpriteNode()
    private var shownCount = -1
    private var shownBelow = ""
    /// (active, winner) the ring was drawn for: a seat that wins on its own turn stays active but turns gold.
    private var ringState: [Bool]?

    /// Where drawn cards fly to (the count badge), in this node's coordinates.
    var badgePoint: CGPoint { count.position }

    init(seat: Seat, diameter d: CGFloat) {
        self.seat = seat
        diameter = d
        super.init()
        let side = PileUpArt.chipTextureSide(d)
        ring.size = CGSize(width: side, height: side)
        avatar.size = CGSize(width: d * 0.84, height: d * 0.84)
        avatar.zPosition = 1
        initial.fontSize = d * 0.4
        initial.verticalAlignmentMode = .center
        initial.zPosition = 1
        nameLabel.fontSize = d >= 48 ? 12 : 11
        nameLabel.verticalAlignmentMode = .center
        nameLabel.zPosition = 1
        nameLabel.position = CGPoint(x: 0, y: -d / 2 - 17)
        count.position = CGPoint(x: 0, y: -d / 2 + 1)
        count.zPosition = 3
        below.position = CGPoint(x: 0, y: -d / 2 - 31)
        below.zPosition = 1
        timer.lineWidth = 3
        timer.lineCap = .round
        timer.zPosition = 2
        skipped.zPosition = 6
        skipped.alpha = 0
        skipped.position = CGPoint(x: 0, y: d * 0.62)
        for n in [ring, avatar, initial, nameLabel, count, below, timer, skipped] as [SKNode] { addChild(n) }
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(name: String, maxNameWidth: CGFloat, avatar tex: SKTexture?, color: UIColor, cards: Int, strikes: Int,
                removed: Bool, isTurn: Bool, isWinner: Bool, animated: Bool) {
        let p = PileUpArt.pal
        let on = (isTurn || isWinner) && !removed
        if ringState != [on, isWinner] {
            ringState = [on, isWinner]
            ring.texture = PileUpArt.chipRing(diameter: diameter, color: isWinner ? p.gold : color, active: on)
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
        nameLabel.attributedText = NSAttributedString(string: Self.truncate(name, width: maxNameWidth, size: nameLabel.fontSize), attributes: [
            .font: UIFont.systemFont(ofSize: nameLabel.fontSize, weight: .semibold),
            .foregroundColor: isTurn && !removed ? p.text : p.textDim])
        // Count badge.
        let bh: CGFloat = diameter >= 48 ? 18 : 16
        if removed || isWinner {
            count.isHidden = true
        } else {
            count.isHidden = false
            let t = PileUpArt.countBadge(cards, height: bh)
            count.texture = t
            count.size = t.size()
            if animated && shownCount >= 0 && shownCount != cards { count.run(Motion.popIn(duration: 0.4)) }
        }
        shownCount = cards
        // Below the name: REMOVED / WINNER / LAST CARD / strike dots.
        let key = removed ? "R" : isWinner ? "W" : cards == 1 ? "L\(strikes)" : "S\(strikes)"
        if key != shownBelow {
            let tex: SKTexture?
            if removed { tex = PileUpArt.removedBadge(height: 14) }
            else if isWinner { tex = PileUpArt.pill("WINNER", height: 14, fill: p.gold, textColor: Theme.Dusk.ink, weight: .heavy, tracked: true, key: "win") }
            else if cards == 1 { tex = PileUpArt.lastCardBadge(height: 14) }
            else if strikes > 0 { tex = PileUpArt.strikeDots(strikes, dot: 5) }
            else { tex = nil }
            below.texture = tex
            below.size = tex?.size() ?? .zero
            below.isHidden = tex == nil
            if animated, tex != nil, !shownBelow.isEmpty { below.run(Motion.popIn(duration: 0.4)) }
            shownBelow = key
        }
        // Strikes alongside the LAST CARD badge stay readable as dots under it.
        alpha = removed ? 0.42 : 1
    }

    /// The timer ring: `fraction` of the turn left (nil = hidden).
    func setTimer(_ fraction: CGFloat?) {
        guard let f = fraction else { timer.path = nil; return }
        timer.path = PileUpArt.timerArc(radius: diameter / 2 + 4, fraction: f)
        timer.strokeColor = PileUpArt.timerColor(f)
    }

    /// A short "SKIPPED" pop above the chip.
    func popSkipped() {
        let t = PileUpArt.pill("SKIPPED", height: 16, fill: PileUpArt.pal.rose, textColor: .white, weight: .heavy, tracked: true, key: "skipped")
        skipped.texture = t
        skipped.size = t.size()
        skipped.removeAllActions()
        skipped.alpha = 0
        skipped.run(.sequence([Motion.popIn(duration: 0.4), .wait(forDuration: 0.9), .fadeOut(withDuration: 0.3)]))
        if !UIAccessibility.isReduceMotionEnabled {
            let x = position.x
            run(.sequence([.moveTo(x: x - 4, duration: 0.05), .moveTo(x: x + 4, duration: 0.08), .moveTo(x: x, duration: 0.06)]))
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
