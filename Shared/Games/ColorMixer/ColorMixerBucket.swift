import SpriteKit
import UIKit

/// The big paint bucket (3/4 view): back (handle, rim, inner wall), the paint seen through the opening, the pour
/// stream with its can, the stir stick, and the front (body + front rim). Origin = center of the rim ellipse.
///
/// The paint is shown UNMIXED: every pour lands near the back-center and pushes the older paint outward, so the surface
/// reads as concentric "acrylic pour" rings whose areas are the poured volumes (newest in the middle). Only `stir`
/// blends them into the mixed color (computed by the rules' paint model and passed in).
final class ColorMixerBucketNode: SKNode {
    let g: ColorMixerArt.Bucket

    private let back = SKSpriteNode()
    private let front = SKSpriteNode()
    private let opening = SKCropNode()
    private let floorNode: SKShapeNode
    private let surface = SKCropNode()
    private let surfaceMask = SKShapeNode(circleOfRadius: 100)
    /// Paint space: radius 100 = the surface radius; scaled to the surface ellipse (tilt) and positioned at its center.
    private let paint = SKNode()
    private let swirl = SKNode()
    private let streaks = SKNode()
    private let mixed = SKShapeNode(circleOfRadius: 118)
    private let ripples = SKNode()
    private let meniscus = SKShapeNode(circleOfRadius: 100)
    /// Where the stream lands: thick paint piling up for a moment before it spreads (paint space, so it is tilted).
    private let mound = SKShapeNode(circleOfRadius: 10)
    private let stream = SKShapeNode()
    private let streamShade = SKShapeNode()
    private let drops = SKNode()
    private let can = SKSpriteNode()
    private let stick = SKSpriteNode()
    private let stickCoat = SKSpriteNode()

    private struct Puddle {
        let pigment: ColorMixerPigment
        var ml: Double
        let node: SKShapeNode
    }
    private var puddles: [Puddle] = []
    private(set) var totalMl: Double = 0
    private var shownF: CGFloat = 0
    private var puddleSeed: UInt64 = 1

    // Stream state.
    private enum StreamPhase { case off, starting, flowing, ending }
    private var streamPhase: StreamPhase = .off
    private var streamPigment: ColorMixerPigment = .red
    private var streamHead: CGFloat = 0      // 0...1 along the curve (bottom end while starting)
    private var streamTail: CGFloat = 0      // 0...1 (top end while ending)
    private var streamFlow: CGFloat = 0
    private var streamPhaseT: CGFloat = 0
    private var rippleTimer: CGFloat = 0
    private var impactWobble: CGFloat = 0

    /// Height of the can's center above the rim center (set by the stage from the free space above the bucket).
    var canLift: CGFloat = 60 { didSet { placeCan() } }
    let canWidth: CGFloat
    private static let pourAngle: CGFloat = -1.78

    init(width: CGFloat) {
        g = ColorMixerArt.Bucket(w: width.rounded())
        floorNode = SKShapeNode(ellipseOf: CGSize(width: g.openRX * 2 * 0.84, height: g.openRY * 2 * 0.84))
        canWidth = max(22, (width * 0.16).rounded())
        super.init()
        back.texture = ColorMixerArt.bucketBack(g)
        back.size = g.imageSize
        back.anchorPoint = g.anchor
        back.zPosition = 0
        addChild(back)

        let om = SKShapeNode(ellipseOf: CGSize(width: g.openRX * 2 - 1, height: g.openRY * 2 - 1))
        om.fillColor = .white
        om.strokeColor = .clear
        opening.maskNode = om
        opening.zPosition = 1
        addChild(opening)
        floorNode.fillColor = Theme.isDay ? UIColor(hex: 0xA9B1BF) : UIColor(hex: 0x1A1E33)
        floorNode.strokeColor = .clear
        floorNode.position = CGPoint(x: 0, y: -g.openRY * 2 * 0.8)
        opening.addChild(floorNode)

        surfaceMask.fillColor = .white
        surfaceMask.strokeColor = .clear
        surface.maskNode = surfaceMask
        opening.addChild(surface)
        surface.addChild(paint)
        paint.addChild(swirl)
        mixed.strokeColor = .clear
        mixed.alpha = 0
        mixed.zPosition = 50
        paint.addChild(mixed)
        streaks.zPosition = 40
        paint.addChild(streaks)
        ripples.zPosition = 70
        paint.addChild(ripples)
        meniscus.fillColor = .clear
        meniscus.strokeColor = UIColor(white: 0, alpha: Theme.isDay ? 0.12 : 0.25)
        meniscus.lineWidth = 5
        meniscus.zPosition = 80
        meniscus.alpha = 0
        paint.addChild(meniscus)
        // The bucket wall shades the back edge of the paint a little (soft and short: two faint bands).
        for (width, alpha) in [(26.0, 0.05), (12.0, 0.06)] as [(CGFloat, CGFloat)] {
            let band = SKShapeNode(path: CGPath(ellipseIn: CGRect(x: -100, y: -100, width: 200, height: 200), transform: nil))
            band.fillColor = .clear
            band.strokeColor = UIColor(white: 0, alpha: alpha * (Theme.isDay ? 1 : 1.5))
            band.lineWidth = width
            band.position = CGPoint(x: 0, y: -4)
            meniscus.addChild(band)
        }
        mound.zPosition = 68
        mound.lineWidth = 2.2
        mound.alpha = 0
        paint.addChild(mound)

        stream.zPosition = 2
        stream.strokeColor = .clear
        stream.lineWidth = 0
        addChild(stream)
        streamShade.zPosition = 2.1
        streamShade.fillColor = .clear
        streamShade.lineCap = .round
        addChild(streamShade)
        drops.zPosition = 2.2
        addChild(drops)

        stick.texture = ColorMixerArt.stick(length: (g.w * 0.62).rounded())
        stick.size = stick.texture!.size()
        stick.anchorPoint = CGPoint(x: 0.5, y: 0)
        stick.zPosition = 2.5
        stick.alpha = 0
        addChild(stick)
        stickCoat.texture = ColorMixerArt.stickCoat(length: (g.w * 0.62).rounded())
        stickCoat.size = stickCoat.texture!.size()
        stickCoat.anchorPoint = CGPoint(x: 0.5, y: 0)
        stickCoat.colorBlendFactor = 1
        stickCoat.alpha = 0
        stickCoat.zPosition = 0.01
        stick.addChild(stickCoat)

        front.texture = ColorMixerArt.bucketFront(g)
        front.size = g.imageSize
        front.anchorPoint = g.anchor
        front.zPosition = 3
        addChild(front)

        can.zPosition = 4
        can.alpha = 0
        addChild(can)
        placeCan()
        applyLevel(0)
        swirl.run(.repeatForever(.rotate(byAngle: -0.6, duration: 12)), withKey: "idle")
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Geometry

    /// Visual fill 0...1 for a volume (sqrt: the first millilitres already show).
    private static func fill(_ ml: Double) -> CGFloat { CGFloat(min(1, (max(0, ml) / 300).squareRoot())) }

    private var surfRX: CGFloat { g.openRX * (0.86 + 0.13 * shownF) }
    private var surfRY: CGFloat { surfRX * g.tilt }
    private var surfCenter: CGPoint { CGPoint(x: 0, y: -g.openRY * 2 * (0.70 - 0.58 * shownF)) }

    private func applyLevel(_ f: CGFloat) {
        shownF = f
        let c = surfCenter
        for n in [paint, surfaceMask] as [SKNode] {
            n.position = c
            n.xScale = surfRX / 100
            n.yScale = surfRY / 100
        }
    }

    /// Where the stream lands / the brush dips (bucket coordinates): near the back-center of the visible surface.
    var impactPoint: CGPoint {
        let c = surfCenter
        return CGPoint(x: c.x + surfRX * (-0.04 + impactWobble), y: c.y + surfRY * 0.56)
    }

    var dipPoint: CGPoint { CGPoint(x: impactPoint.x + surfRX * 0.1, y: impactPoint.y) }

    /// Paint-space point of a bucket-space point on the surface.
    private func paintPoint(_ p: CGPoint) -> CGPoint {
        let c = surfCenter
        return CGPoint(x: (p.x - c.x) / (surfRX / 100), y: (p.y - c.y) / (surfRY / 100))
    }

    private var canCenter: CGPoint { CGPoint(x: -g.w * 0.25, y: canLift) }
    private var canHeight: CGFloat { (canWidth * 1.15).rounded() }

    private func placeCan() { can.position = canCenter }

    private func lip(angle a: CGFloat) -> CGPoint {
        let u = CGPoint(x: -sin(a), y: cos(a))
        return CGPoint(x: canCenter.x + u.x * canHeight * 0.5, y: canCenter.y + u.y * canHeight * 0.5)
    }

    // MARK: Paint

    var isEmpty: Bool { totalMl <= 0 }

    /// Adds `ml` of `p` to the newest puddle (a new puddle when the paint changes).
    func add(_ p: ColorMixerPigment, ml: Double) {
        guard ml > 0 else { return }
        if puddles.last?.pigment != p { newPuddle(p) }
        puddles[puddles.count - 1].ml += ml
        totalMl += ml
        layoutPuddles()
        floorNode.isHidden = true
        meniscus.removeAllActions()
        meniscus.alpha = 1
    }

    private func newPuddle(_ p: ColorMixerPigment) {
        puddleSeed &+= 0x9E37
        let color = ColorMixerArt.ui(p)
        let first = puddles.isEmpty
        let n = SKShapeNode(path: ColorMixerArt.blobPath(radius: 100, seed: puddleSeed, wobble: first ? 0.02 : 0.11))
        n.fillColor = color
        n.strokeColor = first ? .clear : (p == .black ? UIColor(white: 1, alpha: 0.12) : color.shade(-0.22).withAlphaComponent(0.45))
        n.lineWidth = 2.5
        n.zPosition = CGFloat(puddles.count + 1) * 0.1
        n.setScale(0.001)
        // Pours land near the impact point (back-center), with a little scatter.
        let ip = paintPoint(impactPoint)
        let rot = swirl.zRotation
        let scatter = CGPoint(x: CGFloat.random(in: -26...26), y: CGFloat.random(in: -20...14))
        let q = CGPoint(x: (ip.x + scatter.x) * 0.5, y: (ip.y + scatter.y) * 0.5)
        // Into swirl space (it rotates slowly).
        n.position = CGPoint(x: q.x * cos(-rot) - q.y * sin(-rot), y: q.x * sin(-rot) + q.y * cos(-rot))
        n.zRotation = CGFloat.random(in: 0...6.28)
        if !first {
            // Marbling: thin tendrils of this paint curling into the older rings, and a few "cells" of the paint
            // underneath showing through (children scale with the puddle).
            for _ in 0..<2 {
                let path = CGMutablePath()
                let a0 = CGFloat.random(in: 0...6.28), r0 = CGFloat.random(in: 98...106), len = CGFloat.random(in: 0.9...1.6)
                for k in 0...16 {
                    let t = CGFloat(k) / 16
                    let a = a0 + len * t, r = r0 + 22 * t
                    let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
                    if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
                }
                let tendril = SKShapeNode(path: path)
                tendril.strokeColor = color
                tendril.lineWidth = CGFloat.random(in: 3.5...6)
                tendril.lineCap = .round
                n.addChild(tendril)
            }
            if let prev = puddles.last?.pigment {
                for _ in 0..<Int.random(in: 1...3) {
                    let r = CGFloat.random(in: 5...10)
                    let cell = SKShapeNode(circleOfRadius: r)
                    cell.fillColor = ColorMixerArt.ui(prev)
                    cell.strokeColor = .clear
                    let a = CGFloat.random(in: 0...6.28), d = CGFloat.random(in: 35...78)
                    cell.position = CGPoint(x: cos(a) * d, y: sin(a) * d)
                    n.addChild(cell)
                }
            }
        }
        swirl.addChild(n)
        puddles.append(Puddle(pigment: p, ml: 0, node: n))
        if puddles.count > 28 {
            // Fold the oldest into the next one (it only shows as the outermost ring anyway).
            let old = puddles.removeFirst()
            puddles[0].ml += old.ml
            old.node.removeFromParent()
        }
    }

    /// Ring radii: newest in the middle; puddle i's outer radius covers everything poured from i to the newest.
    private func layoutPuddles() {
        guard totalMl > 0 else { return }
        var cum = 0.0
        for i in stride(from: puddles.count - 1, through: 0, by: -1) {
            cum += puddles[i].ml
            let r = i == 0 ? 132 : 104 * CGFloat((cum / totalMl).squareRoot())   // areas ~ volumes inside the rim (r 100)
            puddles[i].node.setScale(max(0.001, r / 100))
            if i == 0 { puddles[i].node.position = .zero }
        }
    }

    /// Instantly fills the bucket with `amounts` (ml, pigment order) — restoring a pour or a bot's mix.
    func fill(ml amounts: [Double], order: [ColorMixerPigment]? = nil) {
        clear()
        for p in order ?? ColorMixerPigment.allCases where amounts.indices.contains(p.rawValue) {
            let v = amounts[p.rawValue]
            if v > 0 { add(p, ml: v) }
        }
        applyLevel(Self.fill(totalMl))
    }

    /// Empties the bucket (drain + fade when animated).
    func empty(animated: Bool) {
        endPour(immediate: true)
        guard animated, totalMl > 0 else { clear(); return }
        // The old paint drains away as a snapshot below the live layer, while the bucket's state is already empty:
        // pouring again right after Reset starts a clean surface (it used to land in the draining puddles and vanish
        // with them).
        let ghost = SKNode()
        ghost.name = "drain"
        ghost.zPosition = -1
        ghost.zRotation = swirl.zRotation
        paint.addChild(ghost)
        for p in puddles { p.node.removeFromParent(); ghost.addChild(p.node) }
        puddles.removeAll()
        totalMl = 0
        let level = shownF
        ghost.run(.sequence([.group([.fadeOut(withDuration: 0.4), .scale(to: 0.92, duration: 0.4)]), .removeFromParent()]))
        meniscus.removeAllActions()
        meniscus.run(.fadeOut(withDuration: 0.4))
        floorNode.isHidden = false
        // The level eases down in `tick` (target 0); keep it from snapping.
        applyLevel(level)
    }

    private func clear() {
        paint.removeAllActions()
        paint.alpha = 1
        for p in puddles { p.node.removeFromParent() }
        puddles.removeAll()
        paint.children.filter { $0.name == "drain" }.forEach { $0.removeFromParent() }
        streaks.removeAllChildren()
        ripples.removeAllChildren()
        mixed.alpha = 0
        mixed.setScale(1)
        mixed.removeAllActions()
        mound.alpha = 0
        meniscus.removeAllActions()
        totalMl = 0
        floorNode.isHidden = false
        meniscus.alpha = 0
        swirl.zRotation = 0
        applyLevel(0)
    }

    /// The bucket shows one fully mixed color (resting after a mix).
    func showMixed(_ c: UIColor, ml: Double) {
        clear()
        totalMl = max(ml, 1)
        mixed.fillColor = c
        mixed.alpha = 1
        mixed.setScale(1)
        floorNode.isHidden = true
        meniscus.alpha = 1
        applyLevel(Self.fill(totalMl))
    }

    // MARK: Pouring

    /// Starts pouring `p`: the can tips in over the bucket, the stream falls.
    func beginPour(_ p: ColorMixerPigment) {
        streamPigment = p
        can.texture = ColorMixerArt.can(p, width: canWidth)
        can.size = CGSize(width: canWidth, height: canHeight)
        can.removeAllActions()
        let fromAngle: CGFloat = can.alpha > 0.5 ? can.zRotation : -0.25
        can.zRotation = fromAngle
        can.position = CGPoint(x: canCenter.x - 10, y: canCenter.y + 8)
        let tip = SKAction.customAction(withDuration: 0.16) { n, t in
            let k = CGFloat(t / 0.16)
            n.zRotation = fromAngle + (Self.pourAngle - fromAngle) * (1 - (1 - k) * (1 - k))
        }
        can.run(.group([.fadeIn(withDuration: 0.1), tip, Motion.springMove(to: canCenter, duration: 0.3, damping: 0.8)]))
        stream.fillColor = ColorMixerArt.ui(p)
        streamShade.strokeColor = ColorMixerArt.ui(p).shade(p == .black ? 0.2 : -0.18).withAlphaComponent(0.45)
        if p == .white {
            stream.strokeColor = UIColor(white: 0, alpha: 0.1)
            stream.lineWidth = 0.6
        } else {
            stream.strokeColor = .clear
            stream.lineWidth = 0
        }
        mound.fillColor = ColorMixerArt.ui(p)
        mound.strokeColor = p == .white ? UIColor(white: 0, alpha: 0.14)
            : ColorMixerArt.ui(p).shade(p == .black ? 0.25 : -0.2).withAlphaComponent(0.55)
        mound.removeAllActions()
        mound.alpha = 0
        streamPhase = .starting
        streamHead = 0
        streamTail = 0
        streamFlow = 0.03
        rippleTimer = 0.1
    }

    /// Adds paint while pouring (`flow` 0...1 sets the stream width).
    func pour(ml: Double, flow: CGFloat) {
        add(streamPigment, ml: ml)
        streamFlow = flow
    }

    /// Stops pouring: the stream's tail falls in, a last drop or two, the can tips back.
    func endPour(immediate: Bool = false) {
        guard streamPhase != .off else { return }
        if immediate {
            streamPhase = .off
            stream.path = nil
            streamShade.path = nil
            mound.alpha = 0
            can.removeAllActions()
            can.alpha = 0
            return
        }
        streamPhase = .ending
        streamTail = 0
        mound.run(.sequence([.wait(forDuration: 0.12), .group([.fadeOut(withDuration: 0.3), .scale(to: mound.xScale * 1.6, duration: 0.3)])]))
        let from = can.zRotation
        can.removeAllActions()
        can.run(.sequence([
            .wait(forDuration: 0.08),
            .group([.customAction(withDuration: 0.24) { n, t in
                        let k = CGFloat(t / 0.24)
                        n.zRotation = from + (-0.2 - from) * k * k },
                    .sequence([.wait(forDuration: 0.1), .fadeOut(withDuration: 0.16)]),
                    .moveBy(x: -8, y: 8, duration: 0.24)]),
        ]))
        // A drop falls from the lip after the stream.
        let l = lip(angle: Self.pourAngle), target = impactPoint
        for (i, delay) in [0.16, 0.34].enumerated() where i == 0 || streamFlow > 0.2 {
            let d = SKShapeNode(circleOfRadius: i == 0 ? 2.2 : 1.6)
            d.fillColor = stream.fillColor
            d.strokeColor = stream.strokeColor
            d.position = l
            d.alpha = 0
            drops.addChild(d)
            let fall = SKAction.move(to: target, duration: 0.26)
            fall.timingMode = .easeIn
            d.run(.sequence([.wait(forDuration: delay), .fadeIn(withDuration: 0.01), fall,
                             .run { [weak self] in self?.spawnRipple(small: true) }, .removeFromParent()]))
        }
    }

    var isPouring: Bool { streamPhase == .starting || streamPhase == .flowing }

    /// Per frame: stream shape, ripples, level easing.
    func tick(_ dt: CGFloat) {
        let target = Self.fill(totalMl)
        if abs(target - shownF) > 0.0005, mixed.action(forKey: "stir") == nil, paint.hasActions() == false {
            applyLevel(shownF + (target - shownF) * min(1, dt * 7))
        }
        guard streamPhase != .off else { return }
        streamPhaseT += dt
        impactWobble = 0.03 * sin(streamPhaseT * 5.3)
        switch streamPhase {
        case .starting:
            streamHead = min(1, streamHead + dt * 7)
            if streamHead >= 1 { streamPhase = .flowing }
        case .ending:
            streamTail = min(1, streamTail + dt * 6)
            if streamTail >= 1 { streamPhase = .off; stream.path = nil; streamShade.path = nil; return }
        default: break
        }
        if streamPhase == .flowing || streamPhase == .starting {
            rippleTimer -= dt
            if rippleTimer <= 0, streamHead >= 1 {
                spawnRipple(small: streamFlow < 0.25)
                rippleTimer = 0.22 - 0.12 * streamFlow
                if streamFlow > 0.3 || (streamFlow > 0.12 && Bool.random()) { spawnSplash() }
            }
        }
        drawStream()
    }

    private func drawStream() {
        let p0 = lip(angle: Self.pourAngle), p1 = impactPoint
        let u = CGPoint(x: -sin(Self.pourAngle), y: cos(Self.pourAngle))
        let cx = (p0.x + p1.x) / 2
        let c = CGPoint(x: cx, y: p0.y + (u.y / max(0.2, u.x)) * (cx - p0.x))
        func bez(_ t: CGFloat) -> CGPoint {
            let a = (1 - t) * (1 - t), b = 2 * (1 - t) * t, d = t * t
            return CGPoint(x: a * p0.x + b * c.x + d * p1.x, y: a * p0.y + b * c.y + d * p1.y)
        }
        let t0 = streamPhase == .ending ? streamTail : 0
        let t1 = streamPhase == .starting ? streamHead : 1
        guard t1 - t0 > 0.01 else { stream.path = nil; streamShade.path = nil; return }
        let n = 18
        let base = 1.8 + 8.6 * streamFlow
        let amp = 0.4 + 2.0 * streamFlow
        var left = [CGPoint](), right = [CGPoint](), mid = [CGPoint]()
        for i in 0...n {
            let t = t0 + (t1 - t0) * CGFloat(i) / CGFloat(n)
            let p = bez(t)
            let q = bez(min(1, t + 0.02)), r = bez(max(0, t - 0.02))
            var tx = q.x - r.x, ty = q.y - r.y
            let len = max(0.001, (tx * tx + ty * ty).squareRoot())
            tx /= len; ty /= len
            let nx = -ty, ny = tx
            let wob = sin(streamPhaseT * 9.5 - t * 10) * amp * t
            let w = base * (1 - 0.45 * t) + 0.6
            left.append(CGPoint(x: p.x + nx * (wob + w / 2), y: p.y + ny * (wob + w / 2)))
            right.append(CGPoint(x: p.x + nx * (wob - w / 2), y: p.y + ny * (wob - w / 2)))
            mid.append(CGPoint(x: p.x + nx * (wob - w * 0.22), y: p.y + ny * (wob - w * 0.22)))
        }
        let path = CGMutablePath()
        path.move(to: left[0])
        for p in left.dropFirst() { path.addLine(to: p) }
        // Rounded bottom end.
        let lb = left[n], rb = right[n]
        path.addQuadCurve(to: rb, control: CGPoint(x: (lb.x + rb.x) / 2, y: (lb.y + rb.y) / 2 - base * 0.5))
        for p in right.reversed().dropFirst() { path.addLine(to: p) }
        path.closeSubpath()
        stream.path = path
        let shade = CGMutablePath()
        shade.move(to: mid[0])
        for p in mid.dropFirst() { shade.addLine(to: p) }
        streamShade.path = shade
        streamShade.lineWidth = max(0.8, base * 0.3)
        // The impact mound: a little wider than the ribbon, breathing with the flow (hidden while the tail falls in).
        if streamPhase != .ending, t1 >= 1, totalMl > 0 {
            let unit = max(0.01, surfRX / 100)
            let r = (base * 0.65 + 2) / unit / 10
            mound.position = paintPoint(p1)
            mound.xScale = r * (1 + 0.1 * sin(streamPhaseT * 11))
            mound.yScale = r * (1 + 0.1 * cos(streamPhaseT * 9))
            if mound.action(forKey: "in") == nil, mound.alpha < 1 { mound.run(.fadeIn(withDuration: 0.08), withKey: "in") }
        }
    }

    private func spawnRipple(small: Bool) {
        guard totalMl > 0 else { return }
        let r = SKShapeNode(circleOfRadius: 7)
        let c = streamPhase == .off ? stream.fillColor : ColorMixerArt.ui(streamPigment)
        r.strokeColor = (streamPigment == .white || streamPigment == .yellow ? UIColor(white: 0, alpha: 0.22)
                         : c.shade(0.35).withAlphaComponent(0.7))
        r.fillColor = .clear
        r.lineWidth = small ? 2.5 : 3.5
        r.position = paintPoint(impactPoint)
        ripples.addChild(r)
        r.run(.sequence([.group([.scale(to: small ? 2.6 : 4.2, duration: 0.6), .fadeOut(withDuration: 0.6)]), .removeFromParent()]))
    }

    private func spawnSplash() {
        let ip = impactPoint
        for _ in 0..<(streamFlow > 0.6 ? 4 : streamFlow > 0.3 ? 3 : 2) {
            let d = SKShapeNode(circleOfRadius: CGFloat.random(in: 1.2...(1.6 + 1.4 * streamFlow)))
            d.fillColor = ColorMixerArt.ui(streamPigment)
            d.strokeColor = streamPigment == .white ? UIColor(white: 0, alpha: 0.15) : .clear
            d.position = ip
            drops.addChild(d)
            let dx = CGFloat.random(in: -12...12), up = CGFloat.random(in: 5...(8 + 8 * streamFlow))
            let rise = SKAction.moveBy(x: dx * 0.6, y: up, duration: 0.14)
            rise.timingMode = .easeOut
            let fall = SKAction.moveBy(x: dx * 0.4, y: -up, duration: 0.14)
            fall.timingMode = .easeIn
            d.run(.sequence([rise, fall, .removeFromParent()]))
        }
    }

    // MARK: Stir

    /// The stick dips in and stirs: the poured rings orbit and wind into spiral marbling bands around a vortex, and the
    /// mixed color (from the rules) grows out of the middle as an organic front that swallows the bands; the stick
    /// lifts out coated.
    func stir(to mix: UIColor, duration: TimeInterval, completion: @escaping () -> Void) {
        endPour(immediate: true)
        swirl.removeAction(forKey: "idle")
        mixed.path = ColorMixerArt.blobPath(radius: 118, seed: puddleSeed &+ 0x51, wobble: 0.09)
        mixed.fillColor = mix
        mixed.alpha = 0
        mixed.setScale(0.04)
        // Marbling bands: two per poured color (largest volumes first, up to 3 colors), wound around the centre.
        var volume: [ColorMixerPigment: Double] = [:]
        for p in puddles { volume[p.pigment, default: 0] += p.ml }
        let colors = volume.sorted { $0.value > $1.value }.prefix(3).map { ColorMixerArt.ui($0.key) }
        streaks.removeAllChildren()
        streaks.zPosition = 40                                  // under the mix front
        var bands: [(SKShapeNode, CGFloat, CGFloat)] = []       // node, start angle, width
        let bandColors = colors.isEmpty ? [mix] : colors
        for i in 0..<(bandColors.count * 2) {
            let band = SKShapeNode()
            let c = bandColors[i % bandColors.count]
            band.strokeColor = c
            band.lineCap = .round
            band.fillColor = .clear
            band.alpha = 0
            streaks.addChild(band)
            bands.append((band, CGFloat(i) * 2 * .pi / CGFloat(bandColors.count * 2) + 0.4, CGFloat(10 + (i * 5) % 9)))
        }
        func spiral(_ a0: CGFloat, winding: CGFloat) -> CGPath {
            let path = CGMutablePath()
            for k in 0...30 {
                let u = CGFloat(k) / 30
                let r = 12 + 116 * u
                let a = a0 + winding * 2 * .pi * (1 - u)        // the inside is wound tighter
                let pt = CGPoint(x: cos(a) * r, y: sin(a) * r)
                if k == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            return path
        }
        let start = stickPose(0)
        stick.removeAllActions()
        stick.position = CGPoint(x: start.x + g.w * 0.35, y: start.y + g.w * 0.45)
        stick.zRotation = -0.5
        stick.alpha = 0
        stickCoat.color = colors.first ?? mix
        stickCoat.alpha = 0
        let enter = SKAction.group([.fadeIn(withDuration: 0.12), Motion.springMove(to: start, duration: 0.32, damping: 0.85),
                                    .rotate(toAngle: -0.38, duration: 0.3)])
        let puddleStart = puddles.map { $0.node.position }
        let stirAction = SKAction.customAction(withDuration: duration) { [weak self] _, el in
            guard let self else { return }
            let t = CGFloat(el / duration)
            let e = t * t * (3 - 2 * t)
            let theta = e * 2 * .pi * 2.6
            let pose = self.stickPose(theta)
            self.stick.position = pose
            self.stick.zRotation = -0.38 + 0.12 * sin(theta)
            self.stickCoat.alpha = min(1, t * 4)
            self.swirl.zRotation = -theta * 0.55
            for (i, p) in self.puddles.enumerated() where i < puddleStart.count {
                let k = 1 + 0.35 * CGFloat(i % 3)
                let a = theta * k * 0.35
                let s0 = puddleStart[i]
                let pull = 1 - 0.6 * e
                p.node.position = CGPoint(x: (s0.x * cos(a) - s0.y * sin(a)) * pull, y: (s0.x * sin(a) + s0.y * cos(a)) * pull)
                p.node.xScale = p.node.yScale * (1 + 0.25 * sin(theta + CGFloat(i)))
            }
            // Bands wind up (0.4 -> 2.2 turns) and turn with the stick; they come in fast and leave with the front.
            let bandAlpha = min(1, t / 0.14) * (1 - max(0, (t - 0.72) / 0.28))
            for (i, (band, a0, width)) in bands.enumerated() {
                band.path = spiral(a0 - theta * (0.9 + 0.08 * CGFloat(i)), winding: 0.4 + 1.8 * e)
                band.lineWidth = width * (1 - 0.35 * e)
                band.alpha = 0.92 * bandAlpha
            }
            // The mix front: grows from the vortex (organic edge, turning), fully covering by ~85%.
            let m = max(0, min(1, (t - 0.1) / 0.75))
            let grow = m * m * (3 - 2 * m)
            self.mixed.alpha = min(1, max(0, (t - 0.06) * 8))
            self.mixed.setScale(max(0.04, 0.08 + 1.1 * grow))
            self.mixed.zRotation = -theta * 0.7
            self.stickCoat.color = Self.blend(self.stickCoat.color, mix, 0.06)
            if Int(el * 9) != Int((el - 0.016) * 9) { self.stirRipple() }
        }
        let exit = SKAction.group([.moveBy(x: g.w * 0.3, y: g.w * 0.5, duration: 0.3), .fadeOut(withDuration: 0.3),
                                   .rotate(toAngle: -0.6, duration: 0.3)])
        mixed.run(.wait(forDuration: duration + 0.35), withKey: "stir")
        // The brush may start while the stick lifts out.
        stick.run(.sequence([enter, .run { [weak self] in self?.stickCoat.alpha = 0.5 }, stirAction,
                             .run { [weak self] in self?.finishStir(mix); completion() }, exit]))
    }

    private func finishStir(_ mix: UIColor) {
        for p in puddles { p.node.removeFromParent() }
        puddles.removeAll()
        streaks.removeAllChildren()
        mixed.alpha = 1
        mixed.setScale(1.2)
        stickCoat.color = mix
        stickCoat.alpha = 1
    }

    /// Stick tip on the surface for stir angle `theta` (a small loop around the visible back of the surface).
    private func stickPose(_ theta: CGFloat) -> CGPoint {
        let c = surfCenter
        return CGPoint(x: c.x + surfRX * 0.34 * cos(theta), y: c.y + surfRY * (0.5 + 0.28 * sin(theta)))
    }

    private func stirRipple() {
        let r = SKShapeNode(circleOfRadius: 8)
        r.strokeColor = UIColor(white: 1, alpha: 0.28)
        r.fillColor = .clear
        r.lineWidth = 3
        r.position = paintPoint(stick.position)
        ripples.addChild(r)
        r.run(.sequence([.group([.scale(to: 2.4, duration: 0.45), .fadeOut(withDuration: 0.45)]), .removeFromParent()]))
    }

    /// A dip ring where the brush touches the paint (bucket point).
    func dipRipple(at p: CGPoint) {
        let r = SKShapeNode(circleOfRadius: 6)
        r.strokeColor = UIColor(white: 1, alpha: 0.35)
        r.fillColor = .clear
        r.lineWidth = 3
        r.position = paintPoint(p)
        ripples.addChild(r)
        r.run(.sequence([.group([.scale(to: 3.2, duration: 0.5), .fadeOut(withDuration: 0.5)]), .removeFromParent()]))
    }

    static func blend(_ a: UIColor, _ b: UIColor, _ k: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k, alpha: 1)
    }
}
