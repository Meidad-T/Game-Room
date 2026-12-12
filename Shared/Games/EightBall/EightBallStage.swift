import SpriteKit

/// 8 Ball stage — PLACEHOLDER (stage 1 of 3): draws the table and balls, plays the exact
/// deterministic trajectory of every shot, and has a bare-bones tap-to-shoot input.
/// The real art + controls (aim drag, power bar, ball in hand drag, pocket calls) come next — see NOTES.md.
final class EightBallStage: GameStage<EightBallRules> {
    typealias R = EightBallRules
    typealias T = EightBallTable

    /// Visual rail width in meters (outside the cushion nose line).
    private let railWidth = 0.085

    private let background = SKSpriteNode()
    private let tableNode = SKSpriteNode()
    private let ballLayer = SKNode()
    private var balls: [SKSpriteNode] = []
    private let statusLabel = SKLabelNode()
    private var scale: CGFloat = 100        // points per meter
    private var origin = CGPoint.zero       // scene point of table (0, 0)

    private struct Playback {
        var outcome: EightBallOutcome
        var t: Double
        var after: R.State
        var nextEvent: Int
        var completion: () -> Void
    }
    private var playback: Playback?
    private var lastTime: TimeInterval?

    override func setUp() {
        background.zPosition = -10
        addChild(background)
        tableNode.zPosition = 0
        addChild(tableNode)
        ballLayer.zPosition = 5
        addChild(ballLayer)
        for n in 0..<T.ballCount {
            let b = SKSpriteNode()
            b.name = "ball\(n)"
            ballLayer.addChild(b)
            balls.append(b)
        }
        statusLabel.fontName = Theme.skFontName(.heavy)
        statusLabel.fontSize = 16
        statusLabel.fontColor = UIColor(white: 1, alpha: 0.85)
        statusLabel.verticalAlignmentMode = .center
        statusLabel.zPosition = 20
        addChild(statusLabel)
    }

    override func layoutStage() {
        background.texture = GameArt.roomBackground(size: size)
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)

        let area = playArea.insetBy(dx: 10, dy: 8)
        let labelSpace: CGFloat = 30
        let fullW = T.width + 2 * railWidth, fullL = T.length + 2 * railWidth
        scale = max(10, min(area.width / CGFloat(fullW), (area.height - labelSpace) / CGFloat(fullL)))
        let tableSize = CGSize(width: CGFloat(fullW) * scale, height: CGFloat(fullL) * scale)
        let center = CGPoint(x: area.midX, y: area.minY + labelSpace + (area.height - labelSpace) / 2)
        origin = CGPoint(x: center.x - CGFloat(T.width) * scale / 2, y: center.y - CGFloat(T.length) * scale / 2)
        tableNode.texture = tableTexture(size: tableSize)
        tableNode.size = tableSize
        tableNode.position = center
        statusLabel.position = CGPoint(x: area.midX, y: area.minY + labelSpace / 2)
        let d = CGFloat(2 * T.ballRadius) * scale
        for (n, b) in balls.enumerated() {
            b.texture = ballTexture(n, diameter: d)
            b.size = CGSize(width: d, height: d)
        }
        if let s = shownState, playback == nil { show(s) }
    }

    // MARK: State

    override func show(_ state: R.State) {
        for (n, b) in balls.enumerated() {
            b.removeAllActions()
            b.alpha = state.on[n] ? 1 : 0
            b.setScale(1)
            b.position = scenePoint(state.pos[n])
        }
        updateStatus(state)
    }

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        show(before)
        // Same deterministic simulation `apply` ran — frames are exactly what the rules computed.
        let outcome = R.simulate(move, in: before, recordFrames: true)
        if let first = outcome.frames.first { balls[0].position = scenePoint(first[0]); balls[0].alpha = 1 }
        haptic(.medium)
        playback = Playback(outcome: outcome, t: 0, after: after, nextEvent: 0, completion: completion)
        lastTime = nil
    }

    override func update(_ currentTime: TimeInterval) {
        defer { lastTime = currentTime }
        guard var pb = playback else { return }
        let dt = min(1.0 / 20, max(0, currentTime - (lastTime ?? currentTime)))
        pb.t += dt * Double(speed)
        let frames = pb.outcome.frames
        let last = Double(frames.count - 1) * EightBallPhysics.frameDt
        let t = min(pb.t, last)
        let f = t / EightBallPhysics.frameDt
        let i0 = min(frames.count - 1, Int(f)), i1 = min(frames.count - 1, i0 + 1)
        let a = f - Double(i0)
        for n in 0..<T.ballCount where balls[n].alpha > 0 && balls[n].action(forKey: "drop") == nil {
            let p = frames[i0][n] * (1 - a) + frames[i1][n] * a
            balls[n].position = scenePoint(p)
        }
        while pb.nextEvent < pb.outcome.events.count, pb.outcome.events[pb.nextEvent].t <= t {
            let e = pb.outcome.events[pb.nextEvent]
            pb.nextEvent += 1
            if e.kind == .pocket {
                let node = balls[e.a]
                let target = scenePoint(T.pockets[e.b])
                node.run(.group([.move(to: target, duration: 0.12), .scale(to: 0.6, duration: 0.15),
                                 .fadeOut(withDuration: 0.15)]), withKey: "drop")
                haptic(.medium)
            } else if e.kind == .ball && e.speed > 1.2 {
                haptic(.light)
            }
        }
        playback = pb
        if pb.t >= last {
            playback = nil
            show(pb.after)
            pb.completion()
        }
    }

    override func inputEnabledChanged() { if let s = shownState { updateStatus(s) } }

    private func updateStatus(_ s: R.State) {
        var text = ""
        if let last = s.last {
            if let foul = last.foul { text = "Foul: \(foul)" }
            else if let note = last.note { text = note }
            else if !last.potted.isEmpty { text = "Potted " + last.potted.map(String.init).joined(separator: ", ") }
        }
        if isInputEnabled && s.result == nil {
            let hint = R.isOnEight(s.turn, s) ? "Tap near a pocket to shoot the 8 there" : "Tap to shoot toward a point"
            text = text.isEmpty ? hint : text + "  ·  " + hint
        }
        statusLabel.text = text
    }

    // MARK: Placeholder input: tap = shoot toward the tap point, farther = harder.

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isInputEnabled, playback == nil, let s = shownState, let t = touches.first else { return }
        let p = tablePoint(t.location(in: self))
        let d = p - s.pos[0]
        guard d.length > 0.02 else { return }
        let dir = d.normalized
        var m = R.Move(dx: Fixed.q(dir.x, 10_000), dy: Fixed.q(dir.y, 10_000),
                       p: max(60, min(1000, Fixed.q(d.length / 1.6, 1000))))
        if R.isOnEight(s.turn, s) { m.k = EightBallBot.nearestPocket(to: p) }
        submit(m)
    }

    // MARK: Coordinates

    func scenePoint(_ v: Vec2) -> CGPoint {
        CGPoint(x: origin.x + CGFloat(v.x) * scale, y: origin.y + CGFloat(v.y) * scale)
    }

    func tablePoint(_ p: CGPoint) -> Vec2 {
        Vec2(Double((p.x - origin.x) / scale), Double((p.y - origin.y) / scale))
    }

    // MARK: Art (placeholder quality)

    private func ballTexture(_ n: Int, diameter d: CGFloat) -> SKTexture {
        GameArt.texture("eb-ball-\(n)", size: CGSize(width: d, height: d)) { ctx, rect in
            EightBallArt.drawBall(ctx, number: n, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2)
        }
    }

    private func tableTexture(size: CGSize) -> SKTexture {
        let scale = self.scale, rail = CGFloat(railWidth)
        return GameArt.texture("eb-table-\(Int(scale * 10))", size: size) { ctx, rect in
            // Table meters -> texture points (UIKit, y down).
            func tp(_ v: Vec2) -> CGPoint {
                CGPoint(x: (CGFloat(v.x) + rail) * scale, y: (CGFloat(T.length) + rail - CGFloat(v.y)) * scale)
            }
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: rail * scale * 0.6).cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x7A3E1C), UIColor(hex: 0x4A220C)],
                                   start: .zero, end: CGPoint(x: rect.width, y: rect.height))
            let felt = CGRect(x: rail * scale, y: rail * scale, width: CGFloat(T.width) * scale, height: CGFloat(T.length) * scale)
            ctx.setFillColor(UIColor(hex: 0x14864A).cgColor)
            ctx.fill(felt)
            GameArt.radialGradient(ctx, center: CGPoint(x: felt.midX, y: felt.midY), radius: felt.height * 0.62,
                                   colors: [UIColor(white: 1, alpha: 0.1), UIColor(white: 0, alpha: 0.25)])
            // Cushions (nose segments) and jaws.
            ctx.setStrokeColor(UIColor(hex: 0x0B5E32).cgColor)
            ctx.setLineWidth(max(2, scale * 0.012))
            ctx.setLineCap(.round)
            for (a, b) in T.segments {
                ctx.move(to: tp(a)); ctx.addLine(to: tp(b))
            }
            ctx.strokePath()
            // Pockets.
            for k in 0..<6 {
                let c = tp(T.pockets[k]), r = CGFloat(T.pocketRadius[k] + 0.012) * scale
                ctx.setFillColor(UIColor(hex: 0x0D0806).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            }
            // Head string + foot spot.
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.12).cgColor)
            ctx.setLineWidth(1)
            ctx.move(to: tp(Vec2(0, T.headString))); ctx.addLine(to: tp(Vec2(T.width, T.headString)))
            ctx.strokePath()
            let fs = tp(T.footSpot)
            ctx.setFillColor(UIColor(white: 1, alpha: 0.25).cgColor)
            ctx.fillEllipse(in: CGRect(x: fs.x - 2, y: fs.y - 2, width: 4, height: 4))
            // Diamonds.
            ctx.setFillColor(UIColor(hex: 0xF3E2B8).cgColor)
            for d in T.diamonds {
                var p = tp(d)
                let out = rail * scale * 0.5
                if d.x == 0 { p.x -= out } else if d.x == T.width { p.x += out }
                if d.y == 0 { p.y += out } else if d.y == T.length { p.y -= out }
                ctx.fillEllipse(in: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5))
            }
        }
    }
}
