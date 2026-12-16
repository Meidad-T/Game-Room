import SpriteKit
import UIKit

/// The Dump card's signature moment: the grey card fills with the chosen color like liquid rising from the bottom
/// (a gentle two-harmonic wave crest, crop node + animated wave path), then a soft shimmer sweep and a few sparkles.
/// ~0.9 s. Reduce Motion: a plain cross-fade.
///
///     PileUpDumpFill.play(on: card, color: 2) { ... }   // card shows .dump(filled: 2) at the end
///
/// The overlay is a plain node so tests / previews can pose it at any moment (`setPose`, `pose(at:)`), and
/// `drawFrame` renders the same moment with CoreGraphics (same wave math).
final class PileUpDumpFill: SKNode {
    static let duration: TimeInterval = 0.9
    static let overlayName = "pileup-dump-fill"

    let color: Int
    let cardSize: CGSize
    private let liquidMask = SKShapeNode()
    private let liquid = SKCropNode()
    private let edges = SKCropNode()
    private let crest = SKShapeNode()
    private let shimmer: SKSpriteNode

    init(cardWidth w: CGFloat, color: Int) {
        self.color = color
        cardSize = PileUpArt.cardSize(w)
        shimmer = SKSpriteNode(texture: Self.shimmerTexture(cardSize), size: CGSize(width: cardSize.width * 0.5,
                                                                                    height: cardSize.height * 1.7))
        super.init()
        name = Self.overlayName
        liquidMask.fillColor = .white
        liquidMask.strokeColor = .clear
        liquid.maskNode = liquidMask
        liquid.addChild(SKSpriteNode(texture: PileUpArt.face(.dump(filled: color), width: w), size: cardSize))
        addChild(liquid)
        edges.maskNode = SKSpriteNode(texture: PileUpArt.silhouette(width: w), size: cardSize)
        crest.strokeColor = Self.crestColor(color)
        crest.lineWidth = max(1.5, w * 0.024)
        crest.lineCap = .round
        crest.fillColor = .clear
        crest.isAntialiased = true
        edges.addChild(crest)
        shimmer.zRotation = -0.38
        shimmer.alpha = 0
        edges.addChild(shimmer)
        edges.zPosition = 1
        addChild(edges)
        setPose(progress: 0, phase: 0, shimmer: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Poses the overlay: liquid `progress` 0...1, wave `phase` (radians), shimmer band position 0...1 (nil = hidden).
    func setPose(progress: CGFloat, phase: CGFloat, shimmer s: CGFloat?) {
        liquidMask.path = Self.wavePath(size: cardSize, progress: progress, phase: phase, closed: true)
        crest.path = Self.wavePath(size: cardSize, progress: progress, phase: phase, closed: false)
        crest.alpha = progress <= 0 || progress >= 1 ? 0 : min(1, (1 - progress) * 8)
        if let s {
            shimmer.alpha = sin(.pi * min(1, max(0, s)))
            shimmer.position = CGPoint(x: Self.shimmerX(cardSize, s), y: 0)
        } else {
            shimmer.alpha = 0
        }
    }

    // MARK: Timeline

    struct Pose { let progress: CGFloat; let phase: CGFloat; let shimmer: CGFloat?; let sparkle: CGFloat? }

    /// The animation's state at time `t` (seconds): fill 0...0.62 D (ease in-out), shimmer 0.5...0.88 D,
    /// sparkles from 0.55 D.
    static func pose(at t: TimeInterval) -> Pose {
        let d = CGFloat(duration), x = CGFloat(t)
        let u = min(1, max(0, x / (d * 0.62)))
        let progress = 0.5 - 0.5 * cos(.pi * u)
        let s = (x - d * 0.5) / (d * 0.38)
        let sp = (x - d * 0.55) / (d * 0.45)
        return Pose(progress: progress, phase: x * 2 * .pi * 2.1,
                    shimmer: s >= 0 && s <= 1 ? s : nil, sparkle: sp >= 0 && sp <= 1 ? sp : nil)
    }

    /// Plays the fill on `card` (any face; normally the grey Dump). Ends with `card.show(.dump(filled: color))`.
    static func play(on card: PileUpCardNode, color: Int, reduceMotion: Bool = UIAccessibility.isReduceMotionEnabled,
                     completion: (() -> Void)? = nil) {
        card.body.childNode(withName: overlayName)?.removeFromParent()
        if reduceMotion {
            let ghost = SKSpriteNode(texture: PileUpArt.face(.dump(filled: color), width: card.cardWidth), size: card.cardSize)
            ghost.name = overlayName
            ghost.alpha = 0
            ghost.zPosition = 1
            card.body.addChild(ghost)
            ghost.run(.sequence([.fadeIn(withDuration: 0.3), .run {
                card.show(.dump(filled: color))
                ghost.removeFromParent()
                completion?()
            }]))
            return
        }
        let fill = PileUpDumpFill(cardWidth: card.cardWidth, color: color)
        fill.zPosition = 1
        card.body.addChild(fill)
        let anim = SKAction.customAction(withDuration: duration) { node, elapsed in
            let p = pose(at: TimeInterval(elapsed))
            (node as? PileUpDumpFill)?.setPose(progress: p.progress, phase: p.phase, shimmer: p.shimmer)
        }
        let sparkles = SKAction.sequence([.wait(forDuration: duration * 0.55), .run {
            for (i, s) in sparkleSpots(card.cardSize).enumerated() {
                let tint = i % 2 == 0 ? UIColor.white : PileUpArt.pal.tint[color]
                let node = SKSpriteNode(texture: PileUpArt.sparkleTexture(s.r, color: tint))
                node.position = s.p
                node.zPosition = 3
                node.setScale(0)
                card.body.addChild(node)
                node.run(.sequence([.wait(forDuration: 0.035 * Double(i)),
                                    .group([.sequence([.scale(to: 1, duration: 0.14), .scale(to: 0, duration: 0.24)]),
                                            .rotate(byAngle: 0.8, duration: 0.38)]),
                                    .removeFromParent()]))
            }
        }])
        fill.run(.group([anim, sparkles]), completion: {
            card.show(.dump(filled: color))
            fill.removeFromParent()
            card.pulse(0.05)
            completion?()
        })
    }

    // MARK: Shared geometry (node coordinates: origin at the card center, y up)

    /// Liquid surface: closed = the liquid region (below the wave); open = the crest line only.
    static func wavePath(size: CGSize, progress p: CGFloat, phase: CGFloat, closed: Bool) -> CGPath {
        let w = size.width, h = size.height
        let margin = h * 0.05
        let level = -h / 2 - margin + min(1, max(0, p)) * (h + margin * 2)
        let amp = h * 0.035 * sin(.pi * min(1, max(0, p)))
        let k = 2 * .pi / (w * 0.95)
        // A gentle slosh: the surface tilts slightly as it rises.
        let tilt = h * 0.025 * sin(.pi * p) * sin(phase * 0.35 + 0.6)
        func y(_ x: CGFloat) -> CGFloat {
            level + amp * (0.72 * sin(k * x + phase) + 0.28 * sin(1.8 * k * x - phase * 1.35)) + tilt * x / (w / 2)
        }
        let path = CGMutablePath()
        let x0 = -w / 2 - 2, x1 = w / 2 + 2, n = 28
        if closed {
            path.move(to: CGPoint(x: x0, y: -h / 2 - 4))
            path.addLine(to: CGPoint(x: x0, y: y(x0)))
        } else {
            path.move(to: CGPoint(x: x0, y: y(x0)))
        }
        for i in 1...n {
            let x = x0 + (x1 - x0) * CGFloat(i) / CGFloat(n)
            path.addLine(to: CGPoint(x: x, y: y(x)))
        }
        if closed {
            path.addLine(to: CGPoint(x: x1, y: -h / 2 - 4))
            path.closeSubpath()
        }
        return path
    }

    /// The liquid's surface line: a lighter tint of the color.
    static func crestColor(_ color: Int) -> UIColor { PileUpArt.pal.tint[color].shade(0.4) }

    static func shimmerX(_ size: CGSize, _ s: CGFloat) -> CGFloat { -size.width * 0.95 + s * size.width * 1.9 }

    /// Sparkle spots around the card (node coordinates) + radius.
    static func sparkleSpots(_ size: CGSize) -> [(p: CGPoint, r: CGFloat)] {
        let w = size.width, h = size.height
        return [(CGPoint(x: -w * 0.38, y: h * 0.4), w * 0.08), (CGPoint(x: w * 0.44, y: h * 0.3), w * 0.1),
                (CGPoint(x: w * 0.12, y: h * 0.52), w * 0.06), (CGPoint(x: -w * 0.5, y: -h * 0.02), w * 0.06),
                (CGPoint(x: w * 0.5, y: -h * 0.26), w * 0.07), (CGPoint(x: -w * 0.18, y: -h * 0.5), w * 0.05)]
    }

    static func shimmerTexture(_ card: CGSize) -> SKTexture {
        let size = CGSize(width: (card.width * 0.5).rounded(), height: (card.height * 1.7).rounded())
        return GameArt.texture("pileup-shimmer", size: size) { ctx, rect in
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(white: 1, alpha: 0), UIColor(white: 1, alpha: 0.45),
                                                           UIColor(white: 1, alpha: 0)],
                                   locations: [0, 0.5, 1], start: CGPoint(x: rect.minX, y: rect.midY),
                                   end: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }

    // MARK: CoreGraphics frame (previews, contact sheets)

    /// Draws the animation at time `t` into `rect` (UIKit coordinates) using the same geometry as the node.
    static func drawFrame(_ ctx: CGContext, rect: CGRect, color: Int, at t: TimeInterval) {
        let pose = pose(at: t)
        let done = t >= duration
        PileUpArt.drawFace(ctx, rect, done ? .dump(filled: color) : .dump(filled: nil))
        if done { return }
        let size = rect.size
        var flip = CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: 1, y: -1)
        let liquidPath = wavePath(size: size, progress: pose.progress, phase: pose.phase, closed: true).copy(using: &flip)!
        let crestPath = wavePath(size: size, progress: pose.progress, phase: pose.phase, closed: false).copy(using: &flip)!
        ctx.saveGState()
        ctx.addPath(liquidPath)
        ctx.clip()
        PileUpArt.drawFace(ctx, rect, .dump(filled: color))
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(PileUpArt.cardPath(rect))
        ctx.clip()
        if pose.progress > 0 && pose.progress < 1 {
            ctx.addPath(crestPath)
            ctx.setStrokeColor(crestColor(color).withAlphaComponent(min(1, (1 - pose.progress) * 8)).cgColor)
            ctx.setLineWidth(max(1.5, size.width * 0.024))
            ctx.setLineCap(.round)
            ctx.strokePath()
        }
        if let s = pose.shimmer {
            let bandW = size.width * 0.5, bandH = size.height * 1.7
            ctx.translateBy(x: rect.midX + shimmerX(size, s), y: rect.midY)
            ctx.rotate(by: 0.38) // node rotation -0.38 (y up) == +0.38 in UIKit coordinates
            ctx.setAlpha(sin(.pi * s))
            GameArt.linearGradient(ctx, in: CGRect(x: -bandW / 2, y: -bandH / 2, width: bandW, height: bandH),
                                   colors: [UIColor(white: 1, alpha: 0), UIColor(white: 1, alpha: 0.45), UIColor(white: 1, alpha: 0)],
                                   locations: [0, 0.5, 1], start: CGPoint(x: -bandW / 2, y: 0), end: CGPoint(x: bandW / 2, y: 0))
        }
        ctx.restoreGState()
        if let sp = pose.sparkle {
            for (i, s) in sparkleSpots(size).enumerated() {
                let local = sp * 0.45 * CGFloat(duration) - 0.035 * CGFloat(i)
                guard local > 0, local < 0.38 else { continue }
                let k = local < 0.14 ? local / 0.14 : max(0, 1 - (local - 0.14) / 0.24)
                let tint = i % 2 == 0 ? UIColor.white : PileUpArt.pal.tint[color]
                PileUpArt.sparkle(ctx, center: CGPoint(x: rect.midX + s.p.x, y: rect.midY - s.p.y), radius: s.r * k, color: tint)
            }
        }
    }
}
