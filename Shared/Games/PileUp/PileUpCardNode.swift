import SpriteKit
import UIKit

/// One Pile Up card as a SpriteKit node: face or back, flips, lifts (playable), idles with a slow bob, dims
/// (unplayable), greys out (nothing playable), springs and flies. Everything is sized from one `width` (height =
/// width * 1.42). Position / zRotation / scale of the node itself belong to the stage (hand rows); the bob animates
/// an inner holder, lift / flip / pulse animate the inner `body`, so none of them fight the layout.
final class PileUpCardNode: SKNode {
    static let nodeName = "pileup-card"

    let cardWidth: CGFloat
    let cardSize: CGSize
    /// Free slot for the stage (e.g. the rules' card id). -1 = none.
    var cardID: Int = -1
    private(set) var face: PileUpFace?
    private(set) var isFaceUp: Bool
    private(set) var isLifted = false
    private(set) var isDimmed = false
    private(set) var isGreyed = false
    private(set) var isBobbing = false

    /// Holds the card art; lift / flip / pulse animate this (not the node).
    let body = SKNode()
    /// Between the node and `body`: the idle bob of a playable card.
    private let bobber = SKNode()
    let sprite: SKSpriteNode
    private let shade: SKSpriteNode
    private let highlight: SKSpriteNode

    var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    /// How far a playable card rises (`liftScale` < 1 in tight hand rows, so a lifted card never hides the corner
    /// indices of the row behind it).
    var liftHeight: CGFloat { cardSize.height * 0.12 * liftScale }
    private(set) var liftScale: CGFloat = 1

    func setLiftScale(_ k: CGFloat, animated: Bool) {
        guard abs(k - liftScale) > 0.001 else { return }
        liftScale = k
        guard isLifted else { return }
        body.removeAction(forKey: "lift")
        if animated && !reduceMotion {
            body.run(Motion.springMove(to: CGPoint(x: 0, y: liftHeight), duration: 0.45, damping: 0.7), withKey: "lift")
        } else {
            body.position = CGPoint(x: 0, y: liftHeight)
        }
    }

    init(face: PileUpFace?, faceUp: Bool = true, width: CGFloat) {
        cardWidth = width
        cardSize = PileUpArt.cardSize(width)
        self.face = face
        isFaceUp = faceUp && face != nil
        sprite = SKSpriteNode(texture: nil, size: cardSize)
        let pad = PileUpArt.shadowPad(width)
        shade = SKSpriteNode(texture: PileUpArt.shadow(width: width),
                             size: CGSize(width: cardSize.width + pad * 2, height: cardSize.height + pad * 2))
        highlight = SKSpriteNode(texture: PileUpArt.silhouette(width: width), size: cardSize)
        super.init()
        name = Self.nodeName
        shade.position = CGPoint(x: 0, y: -cardSize.height * 0.025)
        shade.alpha = 0.8
        shade.zPosition = -1
        body.addChild(shade)
        body.addChild(sprite)
        highlight.alpha = 0
        highlight.blendMode = .add
        highlight.zPosition = 2
        body.addChild(highlight)
        bobber.addChild(body)
        addChild(bobber)
        applyTexture()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func texture(for face: PileUpFace?, up: Bool) -> SKTexture {
        if up, let face { return PileUpArt.face(face, width: cardWidth, grey: isGreyed) }
        return PileUpArt.back(width: cardWidth)
    }

    private func applyTexture() { sprite.texture = texture(for: face, up: isFaceUp) }

    /// Shows `face` (nil = back) immediately.
    func show(_ face: PileUpFace?, faceUp: Bool = true) {
        self.face = face
        isFaceUp = faceUp && face != nil
        applyTexture()
    }

    /// Card-local hit test (point in this node's parent coordinates), lift included.
    func hit(_ pointInParent: CGPoint) -> Bool {
        let p = convert(pointInParent, from: parent ?? self)
        let r = CGRect(x: -cardSize.width / 2, y: body.position.y - cardSize.height / 2,
                       width: cardSize.width, height: cardSize.height)
        return r.insetBy(dx: -4, dy: -4).contains(p)
    }

    // MARK: Motion

    /// Flips to `face` (nil = back): squash to the edge, swap, open with a small spring. Reduce Motion: cross-fade.
    func flip(to face: PileUpFace?, faceUp: Bool = true, duration: TimeInterval = 0.36, completion: (() -> Void)? = nil) {
        let up = faceUp && face != nil
        body.removeAction(forKey: "flip")
        if reduceMotion {
            let ghost = SKSpriteNode(texture: sprite.texture, size: cardSize)
            ghost.zPosition = 1
            body.addChild(ghost)
            show(face, faceUp: faceUp)
            ghost.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()]))
            body.run(.wait(forDuration: 0.2), completion: { completion?() })
            return
        }
        let half = duration * 0.42
        let close = SKAction.scaleX(to: 0.02, duration: half)
        close.timingMode = .easeIn
        let swap = SKAction.run { [weak self] in self?.show(face, faceUp: up) }
        let open = SKAction.customAction(withDuration: duration - half) { node, t in
            node.xScale = 0.02 + 0.98 * Motion.spring(t / CGFloat(duration - half), damping: 0.62, frequency: 1.6)
        }
        let rise = SKAction.sequence([.moveBy(x: 0, y: cardSize.height * 0.06, duration: half),
                                      .moveBy(x: 0, y: -cardSize.height * 0.06, duration: duration - half)])
        rise.timingMode = .easeInEaseOut
        body.run(.sequence([.group([.sequence([close, swap, open]), rise]), .run { completion?() }]), withKey: "flip")
    }

    /// Playable cards rise a little (and their shadow softens); unplayable ones drop back.
    func setLifted(_ lifted: Bool, animated: Bool = true) {
        guard lifted != isLifted else { return }
        isLifted = lifted
        let y = lifted ? liftHeight : 0
        body.removeAction(forKey: "lift")
        shade.removeAction(forKey: "lift")
        if animated && !reduceMotion {
            body.run(Motion.springMove(to: CGPoint(x: 0, y: y), duration: 0.45, damping: 0.7), withKey: "lift")
            shade.run(.group([.moveTo(y: -cardSize.height * (lifted ? 0.06 : 0.025), duration: 0.3),
                              .fadeAlpha(to: lifted ? 0.65 : 0.8, duration: 0.3)]), withKey: "lift")
        } else {
            body.position = CGPoint(x: 0, y: y)
            shade.position = CGPoint(x: 0, y: -cardSize.height * (lifted ? 0.06 : 0.025))
            shade.alpha = lifted ? 0.65 : 0.8
        }
    }

    /// Unplayable cards blend toward the table (dusk ink / daylight haze).
    func setDimmed(_ dimmed: Bool, animated: Bool = true) {
        guard dimmed != isDimmed else { return }
        isDimmed = dimmed
        let p = PileUpArt.pal
        sprite.color = p.dim
        let target: CGFloat = dimmed ? p.dimAmount : 0
        sprite.removeAction(forKey: "dim")
        if animated {
            sprite.run(.colorize(with: p.dim, colorBlendFactor: target, duration: 0.22), withKey: "dim")
        } else {
            sprite.colorBlendFactor = target
        }
    }

    /// Nothing playable: the face turns grey (cross-fade); back to color when it isn't.
    func setGreyed(_ greyed: Bool, animated: Bool = true) {
        guard greyed != isGreyed else { return }
        isGreyed = greyed
        guard isFaceUp else { return }
        if animated && !reduceMotion {
            let ghost = SKSpriteNode(texture: sprite.texture, size: cardSize)
            ghost.zPosition = 1
            ghost.color = sprite.color
            ghost.colorBlendFactor = sprite.colorBlendFactor
            body.addChild(ghost)
            ghost.run(.sequence([.fadeOut(withDuration: 0.3), .removeFromParent()]))
        }
        applyTexture()
    }

    /// A playable card idles with a slow, small bob (`phase` staggers neighbours). Reduce Motion: still.
    func setBobbing(_ on: Bool, phase: CGFloat = 0) {
        let want = on && !reduceMotion
        guard want != isBobbing else { return }
        isBobbing = want
        bobber.removeAction(forKey: "bob")
        guard want else {
            bobber.run(.moveTo(y: 0, duration: 0.2), withKey: "bob")
            return
        }
        let amp = cardSize.height * 0.014, period: TimeInterval = 2.6
        let start = CACurrentMediaTime()
        bobber.run(.repeatForever(.customAction(withDuration: period) { node, _ in
            let t = CGFloat(CACurrentMediaTime() - start)
            node.position.y = amp * sin(t * 2 * .pi / CGFloat(period) + phase)
        }), withKey: "bob")
    }

    /// Springs the node to a layout slot (fan position / rotation / scale).
    func spring(to point: CGPoint, rotation: CGFloat? = nil, scale: CGFloat? = nil, duration: TimeInterval = 0.5) {
        removeAction(forKey: "move")
        if reduceMotion {
            let a = SKAction.group([.move(to: point, duration: 0.18),
                                    .rotate(toAngle: rotation ?? zRotation, duration: 0.18, shortestUnitArc: true),
                                    .scale(to: scale ?? xScale, duration: 0.18)])
            run(a, withKey: "move")
            return
        }
        var acts: [SKAction] = [Motion.springMove(to: point, duration: duration, damping: 0.74)]
        if let rotation {
            let r = SKAction.rotate(toAngle: rotation, duration: duration * 0.7, shortestUnitArc: true)
            r.timingMode = .easeOut
            acts.append(r)
        }
        if let scale { acts.append(Motion.springScale(to: scale, duration: duration, damping: 0.72)) }
        run(.group(acts), withKey: "move")
    }

    /// Flies along a springy arc (hand/deck -> pile, deck -> hand): a quadratic curve bowed by `arc` (default:
    /// 18 % of the distance, always bulging upward), easing in with a soft settle; rotation/scale follow.
    func fly(to point: CGPoint, rotation: CGFloat = 0, scale: CGFloat? = nil, arc: CGFloat? = nil,
             duration: TimeInterval = 0.5, completion: (() -> Void)? = nil) {
        removeAction(forKey: "move")
        if reduceMotion {
            run(.group([.move(to: point, duration: 0.2), .rotate(toAngle: rotation, duration: 0.2, shortestUnitArc: true),
                        .scale(to: scale ?? xScale, duration: 0.2)]), completion: { completion?() })
            return
        }
        let from = position, r0 = zRotation, s0 = xScale, s1 = scale ?? xScale
        var dr = (rotation - r0).truncatingRemainder(dividingBy: 2 * .pi)
        if dr > .pi { dr -= 2 * .pi } else if dr < -.pi { dr += 2 * .pi }
        let dist = hypot(point.x - from.x, point.y - from.y)
        let bow = arc ?? dist * 0.18
        let ctrl = CGPoint(x: (from.x + point.x) / 2, y: max(from.y, point.y) + bow)
        let lift = shade, h = cardSize.height, rest: CGFloat = isLifted ? 0.06 : 0.025
        let a = SKAction.customAction(withDuration: duration) { node, elapsed in
            let t = CGFloat(elapsed) / CGFloat(duration)
            let k = Motion.spring(t, damping: 0.82, frequency: 1.5)
            let u = min(1, k), v = 1 - u
            // Overshoot (k > 1) continues along the end tangent so the settle stays on the line.
            let over = k - u
            var x = v * v * from.x + 2 * v * u * ctrl.x + u * u * point.x
            var y = v * v * from.y + 2 * v * u * ctrl.y + u * u * point.y
            x += (point.x - ctrl.x) * over * 2
            y += (point.y - ctrl.y) * over * 2
            node.position = CGPoint(x: x, y: y)
            node.zRotation = r0 + dr * k
            node.setScale(s0 + (s1 - s0) * k + sin(.pi * min(1, t * 1.4)) * 0.06)
            lift.position.y = -h * (rest + 0.07 * sin(.pi * u))
        }
        run(.sequence([a, .run { [weak self] in
            self?.setScale(s1)
            completion?()
        }]), withKey: "move")
    }

    /// A small spring pop (stack grows, card lands).
    func pulse(_ amount: CGFloat = 0.08) {
        guard !reduceMotion else { return }
        body.removeAction(forKey: "pulse")
        body.run(.sequence([.scale(to: 1 + amount, duration: 0.08), Motion.springScale(to: 1, duration: 0.45, damping: 0.55)]),
                 withKey: "pulse")
    }

    /// A brief soft white flash over the card (landing on the pile, "your card").
    func flash(_ strength: CGFloat = 0.35) {
        highlight.removeAllActions()
        highlight.alpha = 0
        highlight.color = .white
        highlight.colorBlendFactor = 1
        highlight.run(.sequence([.fadeAlpha(to: strength, duration: 0.06), .fadeOut(withDuration: 0.35)]))
    }
}
