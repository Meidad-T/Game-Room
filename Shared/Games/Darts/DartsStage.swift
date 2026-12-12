import SpriteKit

/// Darts stage — FIRST PASS (rules stage): functional board, hold-to-aim input with live sway,
/// deterministic flight animation re-run from DartsRules.simulate, popups. The art/feel stages
/// replace the visuals; keep the input mapping (see NOTES.md) and the use of DartsRules.simulate.
final class DartsStage: GameStage<DartsRules> {
    typealias R = DartsRules
    typealias P = DartsPhysics

    /// The reticle is drawn this many points above the finger.
    static let reticleLift: CGFloat = 70

    private let background = SKSpriteNode()
    private let board = SKSpriteNode()
    private let dartLayer = SKNode()
    private let reticle = SKNode()
    private let hint = SKLabelNode()
    private let turnLabel = SKLabelNode()
    private var dartsLeftDots: [SKShapeNode] = []

    /// Board center (scene points) and points per board unit.
    private var center = CGPoint.zero
    private var ppu: CGFloat = 0.15

    // Hold state.
    private var holdStart: TimeInterval?
    private var finger = CGPoint.zero
    private var sway: DartsSway?
    private var flying = false

    // MARK: Coordinates

    func scenePoint(_ b: Vec2) -> CGPoint { CGPoint(x: center.x + CGFloat(b.x) * ppu, y: center.y + CGFloat(b.y) * ppu) }
    func boardPoint(_ p: CGPoint) -> Vec2 { Vec2(Double((p.x - center.x) / ppu), Double((p.y - center.y) / ppu)) }

    /// Finger location -> quantized aim (board units), clamped to the legal range.
    func aim(forFinger p: CGPoint) -> (x: Int, y: Int) {
        let b = boardPoint(CGPoint(x: p.x, y: p.y + DartsStage.reticleLift))
        let lim = Double(P.maxAim)
        return (Fixed.q(DetMath.clamp(b.x, -lim, lim), 1), Fixed.q(DetMath.clamp(b.y, -lim, lim), 1))
    }

    // MARK: Lifecycle

    override func setUp() {
        background.zPosition = -10
        addChild(background)
        board.zPosition = 0
        addChild(board)
        dartLayer.zPosition = 5
        addChild(dartLayer)

        let ring = SKShapeNode(circleOfRadius: 16)
        ring.strokeColor = .white
        ring.lineWidth = 2.5
        ring.glowWidth = 2
        reticle.addChild(ring)
        let dot = SKShapeNode(circleOfRadius: 2.5)
        dot.fillColor = UIColor(hex: 0xFF3B4E)
        dot.strokeColor = .clear
        reticle.addChild(dot)
        for a in 0..<4 {
            let tick = SKShapeNode(rectOf: CGSize(width: 2.5, height: 8))
            tick.fillColor = .white
            tick.strokeColor = .clear
            let ang = CGFloat(a) * .pi / 2
            tick.position = CGPoint(x: cos(ang) * 22, y: sin(ang) * 22)
            tick.zRotation = ang + .pi / 2
            reticle.addChild(tick)
        }
        reticle.zPosition = 20
        reticle.isHidden = true
        addChild(reticle)

        for l in [hint, turnLabel] {
            l.fontName = Theme.skFontName(.heavy)
            l.fontColor = UIColor(white: 1, alpha: 0.8)
            l.zPosition = 30
            addChild(l)
        }
        hint.fontSize = 16
        turnLabel.fontSize = 22
        for _ in 0..<R.dartsPerTurn {
            let d = SKShapeNode(circleOfRadius: 6)
            d.lineWidth = 2
            d.zPosition = 30
            addChild(d)
            dartsLeftDots.append(d)
        }
    }

    override func layoutStage() {
        background.texture = GameArt.texture("darts-bg", size: size, scale: 1) { ctx, rect in
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x3A2418), UIColor(hex: 0x140C08)],
                                   start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: rect.height))
        }
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)

        let area = playArea
        let edgeFrac = CGFloat(P.boardEdge) / CGFloat(P.unitsPerRadius)
        let outer = min(area.width * 0.47, area.height * 0.33)       // radius of the number band
        let R = outer / edgeFrac                                     // double ring radius in points
        ppu = R / CGFloat(P.unitsPerRadius)
        center = CGPoint(x: area.midX, y: area.minY + area.height * 0.60)
        let side = ceil(outer * 2 + 24)
        board.texture = GameArt.texture("darts-board-\(Int(R))", size: CGSize(width: side, height: side)) { ctx, rect in
            DartsArt.drawBoard(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: R)
        }
        board.size = CGSize(width: side, height: side)
        board.position = center

        hint.position = CGPoint(x: area.midX, y: area.minY + 40)
        turnLabel.position = CGPoint(x: area.midX, y: center.y - outer - 46)
        for (i, d) in dartsLeftDots.enumerated() {
            d.position = CGPoint(x: area.midX + CGFloat(i - 1) * 22, y: turnLabel.position.y - 20)
        }
        if let s = shownState { show(s) }
    }

    // MARK: State

    override func show(_ state: R.State) {
        dartLayer.removeAllChildren()
        let b = R.boardDarts(state)
        for d in b.darts { dartLayer.addChild(makeDart(seat: b.seat, at: Vec2(Double(d.x), Double(d.y)))) }
        updateHUD(state)
    }

    private func updateHUD(_ state: R.State) {
        let total = R.turnTotal(state)
        turnLabel.text = state.dartInTurn == 0 && state.result == nil ? "\(state.remaining[state.next]) to go" : "Turn: \(total)"
        let left = R.dartsLeft(state)
        let col = color(for: state.next)
        for (i, d) in dartsLeftDots.enumerated() {
            d.strokeColor = col
            d.fillColor = i < left ? col : .clear
        }
        hint.text = isInputEnabled ? "Hold to aim • release to throw" : ""
    }

    override func inputEnabledChanged() {
        if !isInputEnabled { cancelHold() }
        if let s = shownState { updateHUD(s) }
        #if DEBUG
        runDemoIfRequested()
        #endif
    }

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        cancelHold()
        flying = true
        let t = R.simulate(move, in: before)
        let landing = scenePoint(t.landing)
        let start = CGPoint(x: center.x + (landing.x - center.x) * 0.3, y: playArea.minY - 30)
        let dart = makeDart(seat: seat, at: t.landing)
        dart.position = start
        dartLayer.addChild(dart)
        let ppu = self.ppu
        let duration = Double(P.flightTicks) / P.tickRate
        let fly = SKAction.customAction(withDuration: duration) { node, elapsed in
            let f = P.flightFrame(t: Double(elapsed) / duration)
            let k = CGFloat(f.progress)
            node.position = CGPoint(x: start.x + (landing.x - start.x) * k,
                                    y: start.y + (landing.y - start.y) * k + CGFloat(f.lift) * ppu)
            node.setScale(CGFloat(f.scale))
        }
        dart.run(.sequence([fly, .run { [weak self] in self?.landed(t, seat: seat, before: before, after: after, completion: completion) }]))
    }

    private func landed(_ t: DartsThrow, seat: Seat, before: R.State, after: R.State, completion: @escaping () -> Void) {
        haptic(t.hit.isMiss ? .light : .medium)
        let bust = R.isBust(t, by: seat, in: before)
        popup(bust ? "BUST!" : t.hit.popup, at: scenePoint(t.landing), big: t.hit.m >= 2 || bust)
        updateHUD(after)
        if R.turnEnded(from: before, to: after) && after.result == nil {
            run(.sequence([.wait(forDuration: 0.9), .run { [weak self] in
                self?.flying = false
                self?.show(after)
                completion()
            }]))
        } else {
            run(.sequence([.wait(forDuration: after.result != nil ? 0.8 : 0.25), .run { [weak self] in
                self?.flying = false
                completion()
            }]))
        }
    }

    private func popup(_ text: String, at p: CGPoint, big: Bool) {
        let l = SKLabelNode(text: text)
        l.fontName = Theme.skFontName(.heavy)
        l.fontSize = big ? 30 : 22
        l.fontColor = text == "BUST!" ? Theme.danger : (big ? Theme.gold : .white)
        l.position = CGPoint(x: p.x, y: p.y + 30)
        l.zPosition = 40
        addChild(l)
        l.setScale(0.4)
        l.run(.sequence([.scale(to: 1.1, duration: 0.12), .scale(to: 1, duration: 0.08),
                         .group([.moveBy(x: 0, y: 40, duration: 0.8), .sequence([.wait(forDuration: 0.4), .fadeOut(withDuration: 0.4)])]),
                         .removeFromParent()]))
    }

    private func makeDart(seat: Seat, at b: Vec2) -> SKSpriteNode {
        let col = color(for: seat)
        let size = CGSize(width: 18, height: 44)
        let tex = GameArt.texture("darts-dart-\(seat)", size: size) { ctx, rect in DartsArt.drawDart(ctx, rect: rect, color: col) }
        let s = SKSpriteNode(texture: tex, size: size)
        s.anchorPoint = CGPoint(x: 0.5, y: 1)      // the texture's tip is at the top: anchor = tip
        s.position = scenePoint(b)
        s.zRotation = 0.35
        return s
    }

    // MARK: Input (hold to aim, release to throw)

    private var currentState: R.State? { shownState }

    func beginHold(at p: CGPoint, time: TimeInterval) {
        guard isInputEnabled, !flying, let s = currentState, s.result == nil else { return }
        holdStart = time
        finger = p
        sway = P.sway(seed: s.seed, dart: s.thrown)
        reticle.isHidden = false
        updateReticle(ticks: 0)
    }

    func moveHold(to p: CGPoint) { if holdStart != nil { finger = p } }

    func endHold(at p: CGPoint, time: TimeInterval) {
        guard let t0 = holdStart else { return }
        finger = p
        let h = min(P.maxHold, Int((time - t0) * P.tickRate))
        cancelHold()
        guard h >= P.minHold else { return }      // an accidental tap — no throw
        let a = aim(forFinger: p)
        submit(R.Move(x: a.x, y: a.y, h: h))
    }

    private func cancelHold() {
        holdStart = nil
        sway = nil
        reticle.isHidden = true
    }

    private func updateReticle(ticks h: Int) {
        guard let sw = sway else { return }
        let a = aim(forFinger: finger)
        let p = Vec2(Double(a.x), Double(a.y)) + sw.offset(ticks: h)
        reticle.position = scenePoint(p)
        let fatigue = CGFloat(min(1, max(0, (DartsSway.amplitude(ticks: h) - P.swayBase) / 120)))
        reticle.setScale(1 + fatigue * 0.3)
    }

    override func update(_ currentTime: TimeInterval) {
        guard let t0 = holdStart else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let h = Int((now - t0) * P.tickRate)
        if h >= P.maxHold { endHold(at: finger, time: t0 + Double(P.maxHold) / P.tickRate); return }
        updateReticle(ticks: h)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        beginHold(at: t.location(in: self), time: t.timestamp)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        moveHold(to: t.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        endHold(at: t.location(in: self), time: t.timestamp)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { cancelHold() }

    // MARK: Debug demo (-dartsDemo aim | throw)

    #if DEBUG
    private var demoStarted = false
    private func runDemoIfRequested() {
        guard isInputEnabled, !demoStarted, let mode = UserDefaults.standard.string(forKey: "dartsDemo") else { return }
        demoStarted = true
        // Finger 70 pt below the treble 20 so the reticle sits on it.
        let target = scenePoint(P.target(n: 20, m: 3))
        let fingerPoint = CGPoint(x: target.x, y: target.y - DartsStage.reticleLift)
        let t0 = ProcessInfo.processInfo.systemUptime
        beginHold(at: fingerPoint, time: t0)
        if mode == "throw" {
            run(.sequence([.wait(forDuration: 1.3), .run { [weak self] in
                self?.endHold(at: fingerPoint, time: ProcessInfo.processInfo.systemUptime)
                self?.demoStarted = false
            }]))
        }
    }
    #endif
}
