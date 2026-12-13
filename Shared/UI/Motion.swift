import SpriteKit

/// Apple-like motion for SpriteKit (springs, pops, eased counters). See docs/DESIGN.md §5.
public enum Motion {
    /// Damped spring curve: 0 -> 1 with overshoot controlled by `damping` (0.5 bouncy … 1 critically damped).
    public static func spring(_ t: CGFloat, damping: CGFloat = 0.7, frequency: CGFloat = 2.2) -> CGFloat {
        if t >= 1 { return 1 }
        let w = 2 * .pi * frequency
        let zeta = min(0.999, max(0.05, damping))
        let wd = w * sqrt(1 - zeta * zeta)
        return 1 - exp(-zeta * w * t) * (cos(wd * t) + zeta * w / wd * sin(wd * t))
    }

    /// Scale to `target` with a spring.
    public static func springScale(to target: CGFloat, duration: TimeInterval = 0.55, damping: CGFloat = 0.62) -> SKAction {
        var from: CGFloat = 1
        var started = false
        return .customAction(withDuration: duration) { node, elapsed in
            if !started { from = node.xScale; started = true }
            let k = spring(CGFloat(elapsed / duration), damping: damping)
            node.setScale(from + (target - from) * k)
        }
    }

    /// Move to `target` with a spring.
    public static func springMove(to target: CGPoint, duration: TimeInterval = 0.6, damping: CGFloat = 0.75) -> SKAction {
        var from = CGPoint.zero
        var started = false
        return .customAction(withDuration: duration) { node, elapsed in
            if !started { from = node.position; started = true }
            let k = spring(CGFloat(elapsed / duration), damping: damping)
            node.position = CGPoint(x: from.x + (target.x - from.x) * k, y: from.y + (target.y - from.y) * k)
        }
    }

    /// Fade + scale in from 0.85 with a soft spring (entrances, popups).
    public static func popIn(duration: TimeInterval = 0.5) -> SKAction {
        .group([.fadeIn(withDuration: duration * 0.4),
                .sequence([.scale(to: 0.85, duration: 0), springScale(to: 1, duration: duration, damping: 0.6)])])
    }

    /// Eased number counter: calls `update` with values from `from` to `to` (fast, then slowing near the end).
    public static func count(from: Double, to: Double, duration: TimeInterval, update: @escaping (Double) -> Void) -> SKAction {
        .customAction(withDuration: duration) { _, elapsed in
            let t = Double(min(1, elapsed / CGFloat(duration)))
            let e = 1 - pow(1 - t, 3.2)
            update(from + (to - from) * e)
        }
    }

    /// A small tasteful particle burst (no SKEmitter files): `count` dots flying outward and fading.
    public static func burst(at point: CGPoint, in parent: SKNode, colors: [UIColor], count: Int = 24,
                             radius: CGFloat = 70, dotSize: CGFloat = 4, zPosition: CGFloat = 50) {
        for i in 0..<count {
            let dot = SKShapeNode(circleOfRadius: dotSize * CGFloat.random(in: 0.5...1))
            dot.fillColor = colors[i % colors.count]
            dot.strokeColor = .clear
            dot.position = point
            dot.zPosition = zPosition
            parent.addChild(dot)
            let a = CGFloat(i) / CGFloat(count) * 2 * .pi + CGFloat.random(in: -0.2...0.2)
            let d = radius * CGFloat.random(in: 0.55...1)
            let move = SKAction.moveBy(x: cos(a) * d, y: sin(a) * d, duration: 0.7)
            move.timingMode = .easeOut
            dot.run(.sequence([.group([move, .sequence([.wait(forDuration: 0.25), .fadeOut(withDuration: 0.45)]),
                                       .scale(to: 0.3, duration: 0.7)]), .removeFromParent()]))
        }
    }
}
