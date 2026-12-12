import SpriteKit

/// Darts stage: bar wall + spotlight, the board, hold-to-aim reticle with live hand sway, darts that fly
/// in from the camera, thunk + wobble + shadow, popups, a turn card with darts left and the turn total.
///
/// Determinism: the stage never decides anything. animate() re-runs `DartsRules.simulate` (the same
/// function apply() uses) and the live reticle is drawn at exactly `aim + DartsPhysics.sway(...).offset(h)`.
/// Everything else (particles, wobble, shake) is cosmetic.
final class DartsStage: GameStage<DartsRules> {
    typealias R = DartsRules
    typealias P = DartsPhysics

    /// The reticle is drawn this many points above the finger.
    static let reticleLift: CGFloat = 70

    // Scene graph.
    private let wall = SKSpriteNode()
    private let world = SKNode()            // board + darts (shaken on impact)
    private let board = SKSpriteNode()
    private let bedGlow = SKShapeNode()
    private let dartLayer = SKNode()
    private let fxLayer = SKNode()
    private let reticle = SKSpriteNode()
    private let bedTag = SKSpriteNode()
    private let fingerMark = SKSpriteNode()
    private let card = SKSpriteNode()
    private var cardDarts: [SKSpriteNode] = []
    private let cardCaption = SKLabelNode()
    private let cardTotal = SKLabelNode()
    private let outTag = SKSpriteNode()
    private let hint = SKLabelNode()

    /// Board center (scene points) and points per board unit.
    private var center = CGPoint.zero
    private var ppu: CGFloat = 0.15
    private var outer: CGFloat = 150
    private var dartSize = CGSize(width: 20, height: 50)
    private var cardSeat: Seat = -1

    // Hold state.
    private var holdStart: TimeInterval?
    private var finger = CGPoint.zero
    private var sway: DartsSway?
    private var flying = false
    private var shownBed: (hit: DartsHit, inner: Bool)?
    /// The move the local player just released (its reticle was already on screen: no pre-roll).
    private var liveMove: R.Move?

    // MARK: Coordinates

    func scenePoint(_ b: Vec2) -> CGPoint { CGPoint(x: center.x + CGFloat(b.x) * ppu, y: center.y + CGFloat(b.y) * ppu) }
    func boardPoint(_ p: CGPoint) -> Vec2 { Vec2(Double((p.x - center.x) / ppu), Double((p.y - center.y) / ppu)) }

    /// Finger location -> quantized aim (board units), clamped to the legal range.
    func aim(forFinger p: CGPoint) -> (x: Int, y: Int) {
        let b = boardPoint(CGPoint(x: p.x, y: p.y + DartsStage.reticleLift))
        let lim = Double(P.maxAim)
        return (Fixed.q(DetMath.clamp(b.x, -lim, lim), 1), Fixed.q(DetMath.clamp(b.y, -lim, lim), 1))
    }

    // MARK: Textures

    private func dartTexture(_ seat: Seat) -> SKTexture {
        let col = color(for: seat)
        let s = CGSize(width: 40, height: 96)
        return GameArt.texture("darts-dart-v2-\(seat)", size: s) { ctx, rect in DartsArt.drawDart(ctx, rect: rect, color: col) }
    }

    private var shadowTexture: SKTexture {
        GameArt.texture("darts-dart-shadow", size: CGSize(width: 40, height: 96), scale: 1) { ctx, rect in
            DartsArt.drawDartShadow(ctx, rect: rect)
        }
    }

    private var dotTexture: SKTexture {
        GameArt.texture("darts-dot", size: CGSize(width: 16, height: 16)) { ctx, rect in DartsArt.drawSoftDot(ctx, rect: rect) }
    }

    private var ringTexture: SKTexture {
        GameArt.texture("darts-ring", size: CGSize(width: 64, height: 64)) { ctx, rect in DartsArt.drawRing(ctx, rect: rect) }
    }

    private func textTexture(_ text: String, size: CGFloat, fill: UIColor, outline: UIColor = UIColor(hex: 0x1A0E08),
                             key: String) -> (SKTexture, CGSize) {
        let s = DartsArt.popupImageSize(text, size: size)
        let t = GameArt.texture("darts-pop-\(key)-\(text)-\(Int(size))", size: s) { ctx, rect in
            DartsArt.drawPopup(ctx, rect: rect, text: text, size: size, fill: fill, outline: outline)
        }
        return (t, s)
    }

    // MARK: Lifecycle

    override func setUp() {
        backgroundColor = UIColor(hex: 0x1A0F09)
        wall.zPosition = -10
        addChild(wall)
        addChild(world)
        board.zPosition = 0
        world.addChild(board)
        bedGlow.zPosition = 1
        bedGlow.fillColor = UIColor(hex: 0xFFE07A, alpha: 0.38)
        bedGlow.strokeColor = UIColor(hex: 0xFFF4C8)
        bedGlow.lineWidth = 2
        bedGlow.glowWidth = 2
        bedGlow.isHidden = true
        world.addChild(bedGlow)
        dartLayer.zPosition = 5
        world.addChild(dartLayer)
        fxLayer.zPosition = 30
        addChild(fxLayer)

        reticle.texture = GameArt.texture("darts-reticle", size: CGSize(width: 56, height: 56)) { ctx, rect in
            DartsArt.drawReticle(ctx, rect: rect)
        }
        reticle.size = CGSize(width: 56, height: 56)
        reticle.colorBlendFactor = 1
        reticle.zPosition = 40
        reticle.isHidden = true
        addChild(reticle)
        bedTag.zPosition = 41
        bedTag.isHidden = true
        addChild(bedTag)
        fingerMark.texture = dotTexture
        fingerMark.size = CGSize(width: 54, height: 54)
        fingerMark.color = .white
        fingerMark.colorBlendFactor = 1
        fingerMark.alpha = 0.22
        fingerMark.zPosition = 39
        fingerMark.isHidden = true
        addChild(fingerMark)

        card.zPosition = 20
        addChild(card)
        for _ in 0..<R.dartsPerTurn {
            let d = SKSpriteNode()
            d.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            d.zRotation = -0.5
            d.zPosition = 1          // the host ignores sibling order: children need explicit z
            card.addChild(d)
            cardDarts.append(d)
        }
        for l in [cardCaption, cardTotal] {
            l.fontName = Theme.skFontName(.heavy)
            l.horizontalAlignmentMode = .left
            l.verticalAlignmentMode = .center
            l.zPosition = 2
            card.addChild(l)
        }
        cardCaption.fontSize = 12
        cardCaption.fontColor = UIColor(white: 1, alpha: 0.65)
        cardTotal.fontName = Theme.skFontName(.black)
        cardTotal.fontSize = 28
        cardTotal.fontColor = .white
        outTag.zPosition = 21
        outTag.isHidden = true
        addChild(outTag)

        hint.fontName = Theme.skFontName(.heavy)
        hint.fontSize = 15
        hint.fontColor = UIColor(white: 1, alpha: 0.85)
        hint.verticalAlignmentMode = .center
        hint.zPosition = 22
        addChild(hint)
    }

    override func layoutStage() {
        cancelHold()
        let area = playArea
        let edgeFrac = CGFloat(P.boardEdge) / CGFloat(P.unitsPerRadius)
        outer = min(area.width * 0.47, area.height * 0.33)              // radius of the number band
        let Rpt = outer / edgeFrac                                       // double ring radius in points
        ppu = Rpt / CGFloat(P.unitsPerRadius)
        center = CGPoint(x: area.midX, y: area.minY + area.height * 0.60)
        dartSize = CGSize(width: round(Rpt * 0.24), height: round(Rpt * 0.52))

        let sz = size, c = center, o = outer
        wall.texture = GameArt.texture("darts-wall-\(Int(c.x))-\(Int(c.y))-\(Int(o))", size: sz, scale: 2) { ctx, rect in
            DartsArt.drawWall(ctx, rect: rect, boardCenter: CGPoint(x: c.x, y: rect.height - c.y), edge: o)
        }
        wall.size = size
        wall.position = CGPoint(x: size.width / 2, y: size.height / 2)

        let side = ceil(outer * 2.25)
        board.texture = GameArt.texture("darts-board-v2-\(Int(Rpt))", size: CGSize(width: side, height: side)) { ctx, rect in
            DartsArt.drawBoard(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: Rpt)
        }
        board.size = CGSize(width: side, height: side)
        board.position = center

        // Bottom UI, kept between the play area's bottom and the board surround.
        let surroundBottom = center.y - outer * 1.1
        let cardH: CGFloat = 62
        let cardW = min(area.width - 40, 290)
        let cardY = max(area.minY + 70, min(area.minY + 92, surroundBottom - cardH / 2 - 14))
        card.position = CGPoint(x: area.midX, y: cardY)
        card.size = CGSize(width: cardW, height: cardH)
        let dx: CGFloat = 26
        for (i, d) in cardDarts.enumerated() {
            d.size = CGSize(width: 18, height: 40)
            d.position = CGPoint(x: -cardW / 2 + 26 + CGFloat(i) * dx, y: -2)
        }
        let textX = -cardW / 2 + 26 + dx * CGFloat(R.dartsPerTurn) + 4
        cardCaption.position = CGPoint(x: textX, y: 13)
        cardTotal.position = CGPoint(x: textX - 1, y: -9)
        outTag.position = CGPoint(x: area.midX, y: cardY + cardH / 2 + 12)
        hint.position = CGPoint(x: area.midX, y: max(area.minY + 12, cardY - cardH / 2 - 20))
        cardSeat = -1
        if let s = shownState { show(s) }
    }

    // MARK: State

    override func show(_ state: R.State) {
        dartLayer.removeAllChildren()
        fxLayer.removeAllChildren()
        let b = R.boardDarts(state)
        for d in b.darts { dartLayer.addChild(makePin(seat: b.seat, dart: d)) }
        let seat = state.result == nil ? state.next : b.seat
        updateCard(seat: seat, darts: b.darts, busted: false, left: R.dartsLeft(state), state: state)
        updateHint()
    }

    /// Turn card: darts left (seat-colored), whose turn, the running turn total; checkout tag above it.
    private func updateCard(seat: Seat, darts: [R.Dart], busted: Bool, left: Int, state: R.State) {
        if seat != cardSeat {
            cardSeat = seat
            let col = color(for: seat)
            let cs = card.size
            card.texture = GameArt.texture("darts-card-\(seat)-\(Int(cs.width))", size: cs) { ctx, rect in
                DartsArt.drawPanel(ctx, rect: rect, fill: UIColor(hex: 0x120B08, alpha: 0.82), edge: col.withAlphaComponent(0.9),
                                   radius: rect.height * 0.36)
            }
            let tex = dartTexture(seat)
            for d in cardDarts { d.texture = tex }
        }
        let used = R.dartsPerTurn - left
        for (i, d) in cardDarts.enumerated() {
            d.removeAllActions()
            d.alpha = i < used ? 0.18 : 1
            d.setScale(1)
        }
        let name = seat < playerNames.count ? playerNames[seat] : "Player \(seat + 1)"
        let total = darts.reduce(0) { $0 + $1.score }
        if state.result != nil {
            cardCaption.text = R.isCheckout(state) ? "\(name.uppercased()) CHECKED OUT" : "FINAL"
            cardTotal.text = R.isCheckout(state) ? "\(total)" : "\(state.remaining[seat]) left"
            cardTotal.fontColor = Theme.gold
        } else if busted {
            cardCaption.text = "\(name.uppercased()) • BUST"
            cardTotal.text = "BUST"
            cardTotal.fontColor = Theme.danger
        } else {
            cardCaption.text = "\(name.uppercased()) • THIS TURN"
            cardTotal.text = "\(total)"
            cardTotal.fontColor = .white
        }
        // One-dart checkout hint at the start of each dart.
        if state.result == nil, !busted, left > 0, let out = DartsStage.oneDartOut(state.remaining[seat]) {
            let (t, s) = textTexture("OUT: \(out)", size: 15, fill: Theme.gold, key: "out")
            outTag.texture = t
            outTag.size = s
            outTag.isHidden = false
        } else {
            outTag.isHidden = true
        }
    }

    /// Stable texture-cache key for a color.
    static func colorKey(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return "\(Int(r * 255))-\(Int(g * 255))-\(Int(b * 255))"
    }

    /// The bed that finishes `rem` with one dart, if any ("T17", "D8", "BULL", "25", "13").
    static func oneDartOut(_ rem: Int) -> String? {
        if rem <= 0 { return nil }
        if rem <= 20 { return "\(rem)" }
        if rem == 25 { return "25" }
        if rem == 50 { return "BULL" }
        if rem % 3 == 0 && rem / 3 <= 20 { return "T\(rem / 3)" }
        if rem % 2 == 0 && rem / 2 <= 20 { return "D\(rem / 2)" }
        return nil
    }

    private func updateHint() {
        hint.removeAllActions()
        guard isInputEnabled, shownState?.result == nil else { hint.text = ""; return }
        if holdStart != nil {
            hint.text = "RELEASE TO THROW"
            hint.alpha = 1
        } else {
            hint.text = "TOUCH & HOLD TO AIM"
            hint.fontColor = UIColor(white: 1, alpha: 0.85)
            hint.alpha = 1
            hint.run(.repeatForever(.sequence([.fadeAlpha(to: 0.45, duration: 0.7), .fadeAlpha(to: 1, duration: 0.7)])))
        }
    }

    override func inputEnabledChanged() {
        if !isInputEnabled { cancelHold() }
        updateHint()
        #if DEBUG
        runDemoIfRequested()
        #endif
    }

    // MARK: Darts

    /// Lean of a stuck dart: its tail points back toward the thrower (a camera below the screen).
    private func lean(at p: CGPoint, dart d: R.Dart) -> CGFloat {
        let cam = CGPoint(x: center.x, y: playArea.minY - outer * 1.6)
        let jitter = CGFloat(((d.x &* 7 &+ d.y &* 13) % 11 + 11) % 11 - 5) * 0.014
        return atan2(cam.x - p.x, p.y - cam.y) * 0.55 + jitter
    }

    private func makePin(seat: Seat, dart d: R.Dart) -> SKNode {
        let node = SKNode()
        node.position = scenePoint(d.landingVec)
        node.name = "pin"
        let rot = lean(at: node.position, dart: d)
        let shadow = SKSpriteNode(texture: shadowTexture, size: dartSize)
        shadow.anchorPoint = CGPoint(x: 0.5, y: 1)
        shadow.alpha = 0.55
        shadow.zRotation = rot + 0.42
        shadow.yScale = 0.8
        shadow.position = CGPoint(x: dartSize.width * 0.18, y: -dartSize.width * 0.1)
        shadow.name = "shadow"
        shadow.zPosition = 0
        node.addChild(shadow)
        let dart = SKSpriteNode(texture: dartTexture(seat), size: dartSize)
        dart.anchorPoint = CGPoint(x: 0.5, y: 1)      // the texture's tip is at the top: anchor = tip
        dart.zRotation = rot
        dart.name = "dart"
        dart.zPosition = 1
        dart.colorBlendFactor = 0
        node.addChild(dart)
        return node
    }

    // MARK: Animation

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        let live = liveMove == move
        liveMove = nil
        cancelHold()
        flying = true
        // Board shows the thrower's turn so far (clears the previous turn on the first dart).
        if before.dartInTurn == 0 {
            dartLayer.removeAllChildren()
            fxLayer.removeAllChildren()
        }
        let t = R.simulate(move, in: before)
        let left = R.dartsLeft(before)
        updateCard(seat: seat, darts: before.dartInTurn == 0 ? [] : before.darts[seat], busted: false, left: left, state: before)
        // The dart leaves the card.
        let idx = R.dartsPerTurn - left      // icons are used up from the left
        if idx >= 0 && idx < cardDarts.count {
            cardDarts[idx].run(.group([.fadeAlpha(to: 0.18, duration: 0.15), .sequence([.scale(to: 1.3, duration: 0.07), .scale(to: 1, duration: 0.1)])]))
        }
        let throwIt: () -> Void = { [weak self] in self?.fly(t, seat: seat, before: before, after: after, completion: completion) }
        if live {
            throwIt()
        } else {
            preRoll(t, move: move, sway: P.sway(seed: before.seed, dart: before.thrown), seat: seat,
                    duration: isReplay ? 0.4 : 0.55, then: throwIt)
        }
    }

    /// For moves we did not watch live (friend's replay, bot): show the last moments of the aim —
    /// the same reticle path the thrower saw (aim + sway) gliding into the release point.
    private func preRoll(_ t: DartsThrow, move: R.Move, sway sw: DartsSway, seat: Seat, duration: Double,
                         then: @escaping () -> Void) {
        let aim = t.aim
        let span = 30
        reticle.removeAllActions()
        reticle.color = color(for: seat).shade(0.35)
        reticle.isHidden = false
        reticle.alpha = 0
        reticle.setScale(1.4)
        let place: (Int) -> Void = { [weak self] h in
            guard let self else { return }
            self.reticle.position = self.scenePoint(aim + sw.offset(ticks: h))
        }
        let h1 = move.h
        place(max(0, h1 - span))
        reticle.run(.group([.fadeIn(withDuration: 0.12), .scale(to: 1, duration: 0.18)]))
        let follow = SKAction.customAction(withDuration: duration) { _, elapsed in
            let k = min(1, Double(elapsed) / duration)
            place(max(0, h1 - span + Int((Double(span) * k).rounded())))
        }
        run(.sequence([follow, .run { [weak self] in
            self?.reticle.isHidden = true
            self?.reticle.removeAllActions()
            then()
        }]), withKey: "preroll")
    }

    private func fly(_ t: DartsThrow, seat: Seat, before: R.State, after: R.State, completion: @escaping () -> Void) {
        let landing = scenePoint(t.landing)
        let start = CGPoint(x: center.x + (landing.x - center.x) * 0.3, y: playArea.minY - 30)
        let d = R.Dart(x: t.x, y: t.y, n: t.hit.n, m: t.hit.m)
        let rest = lean(at: landing, dart: d)
        let flyer = SKSpriteNode(texture: dartTexture(seat), size: dartSize)
        flyer.anchorPoint = CGPoint(x: 0.5, y: 1)
        flyer.position = start
        flyer.zPosition = 10
        dartLayer.addChild(flyer)
        let ghost = SKSpriteNode(texture: shadowTexture, size: dartSize)
        ghost.anchorPoint = CGPoint(x: 0.5, y: 1)
        ghost.alpha = 0
        ghost.zPosition = 9
        dartLayer.addChild(ghost)

        let ppu = self.ppu
        let duration = Double(P.flightTicks) / P.tickRate
        let ws = dartSize.width
        let pos: (Double) -> CGPoint = { tt in
            let f = P.flightFrame(t: tt)
            let k = CGFloat(f.progress)
            return CGPoint(x: start.x + (landing.x - start.x) * k, y: start.y + (landing.y - start.y) * k + CGFloat(f.lift) * ppu)
        }
        let flight = SKAction.customAction(withDuration: duration) { node, elapsed in
            let tt = min(1, Double(elapsed) / duration)
            let f = P.flightFrame(t: tt)
            let p = pos(tt), q = pos(max(0, tt - 0.04))
            node.position = p
            let velRot = atan2(-(p.x - q.x), max(1, p.y - q.y))
            let blend = CGFloat(max(0, min(1, (f.progress - 0.55) / 0.45)))
            if let s = node as? SKSpriteNode {
                // Extra near-camera size at release for depth (cosmetic, on top of the flight frame's scale).
                let near = 1 + 0.35 * CGFloat((1 - f.progress) * (1 - f.progress))
                s.zRotation = velRot * (1 - blend) + rest * blend
                s.xScale = CGFloat(f.scale) * near
                s.yScale = CGFloat(f.scale) * near * (1 - 0.22 * CGFloat(abs(f.pitch)))
            }
            // Shadow converges on the landing point as the dart arrives.
            let k = CGFloat(f.progress)
            ghost.position = CGPoint(x: landing.x + (1 - k) * ws * 3.2, y: landing.y - (1 - k) * ws * 2.4)
            ghost.alpha = 0.4 * k * k
            ghost.zRotation = rest + 0.38
            ghost.setScale(CGFloat(f.scale) * 0.9)
        }
        flyer.run(.sequence([flight, .run { [weak self] in
            flyer.removeFromParent()
            ghost.removeFromParent()
            self?.landed(t, dart: d, seat: seat, before: before, after: after, completion: completion)
        }]))
    }

    private func landed(_ t: DartsThrow, dart d: R.Dart, seat: Seat, before: R.State, after: R.State,
                        completion: @escaping () -> Void) {
        let p = scenePoint(t.landing)
        let pin = makePin(seat: seat, dart: d)
        dartLayer.addChild(pin)
        if let dart = pin.childNode(withName: "dart") {
            let rest = dart.zRotation
            dart.setScale(1.18)
            dart.run(.scale(to: 1, duration: 0.09))
            let wob = SKAction.customAction(withDuration: 0.55) { n, e in
                let tt = Double(e)
                n.zRotation = rest + CGFloat(0.11 * exp(-7 * tt) * sin(48 * tt))
            }
            dart.run(.sequence([wob, .run { dart.zRotation = rest }]))
        }
        let bust = R.isBust(t, by: seat, in: before)
        let checkout = after.result != nil && R.isCheckout(after)
        let hit = t.hit
        let big = hit.m >= 2 || bust || checkout
        shake(big ? 4 : 2.5)
        dust(at: p, onBoard: !hit.isMiss || t.landing.length <= Double(P.boardEdge))

        // Popup + flash + haptics.
        if checkout {
            popup("CHECKOUT!", at: p, size: 40, fill: Theme.gold, rise: 70, hold: 1.4)
            flash(at: p, color: Theme.gold, scale: 3)
            sparks(at: p, color: Theme.gold, count: 22)
            confetti()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else if bust {
            popup("BUST!", at: p, size: 40, fill: Theme.danger, rise: 50, hold: 0.9)
            flash(at: p, color: Theme.danger, scale: 2.2)
            tintPins(Theme.danger)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        } else if hit.isBull {
            popup("BULL!", at: p, size: 38, fill: Theme.gold, rise: 50, hold: 0.7)
            flash(at: p, color: DartsArt.red.shade(0.3), scale: 2.6)
            sparks(at: p, color: Theme.gold, count: 16)
            haptic(.heavy)
        } else if hit.m == 3 {
            popup(hit.popup, at: p, size: 32, fill: Theme.gold, rise: 44, hold: 0.55)
            flash(at: p, color: Theme.gold, scale: 2)
            sparks(at: p, color: Theme.gold, count: 10)
            haptic(.heavy)
        } else if hit.m == 2 || hit.isOuterBull {
            popup(hit.popup, at: p, size: 30, fill: UIColor(hex: 0x7CF0A6), rise: 44, hold: 0.5)
            flash(at: p, color: UIColor(hex: 0x7CF0A6), scale: 1.7)
            haptic(.medium)
        } else if hit.isMiss {
            popup("MISS", at: p, size: 24, fill: UIColor(white: 0.75, alpha: 1), rise: 34, hold: 0.4)
            haptic(.light)
        } else {
            popup(hit.popup, at: p, size: 28, fill: .white, rise: 40, hold: 0.4)
            haptic(.medium)
        }

        let turnOver = R.turnEnded(from: before, to: after)
        let left = turnOver ? 0 : R.dartsLeft(after)
        updateCard(seat: seat, darts: after.darts[seat], busted: after.busted[seat] && turnOver,
                   left: left, state: after.result != nil ? after : (turnOver ? before : after))
        if !bust { cardTotal.run(.sequence([.scale(to: 1.25, duration: 0.08), .scale(to: 1, duration: 0.14)])) }
        if turnOver && after.result == nil {
            let total = after.darts[seat].reduce(0) { $0 + $1.score }
            if !bust && total == 180 {
                popup("180!", at: CGPoint(x: center.x, y: center.y), size: 64, fill: Theme.gold, rise: 30, hold: 1.0, delay: 0.35)
                confetti()
            } else if !bust && total >= 100 {
                popup("TON \(total)!", at: CGPoint(x: center.x, y: center.y - outer * 0.2), size: 40, fill: Theme.gold,
                      rise: 30, hold: 0.8, delay: 0.35)
            }
            // Pull the darts and hand over.
            run(.sequence([.wait(forDuration: bust ? 1.1 : 0.95), .run { [weak self] in self?.pullDarts() },
                           .wait(forDuration: 0.32), .run { [weak self] in
                self?.flying = false
                self?.show(after)
                completion()
            }]))
        } else {
            run(.sequence([.wait(forDuration: after.result != nil ? 1.0 : 0.3), .run { [weak self] in
                self?.flying = false
                completion()
            }]))
        }
    }

    // MARK: Effects (cosmetic)

    private func popup(_ text: String, at p: CGPoint, size: CGFloat, fill: UIColor, rise: CGFloat, hold: Double, delay: Double = 0) {
        let (tex, s) = textTexture(text, size: size, fill: fill, key: DartsStage.colorKey(fill))
        let n = SKSpriteNode(texture: tex, size: s)
        let area = playArea
        let half = s.width / 2 + 6
        var x = p.x, y = p.y + 36
        x = min(max(x, area.minX + half), area.maxX - half)
        y = min(y, area.maxY - s.height)
        n.position = CGPoint(x: x, y: y)
        n.zPosition = 50
        n.setScale(0.3)
        n.alpha = delay > 0 ? 0 : 1
        fxLayer.addChild(n)
        n.run(.sequence([.wait(forDuration: delay), .fadeIn(withDuration: 0.01),
                         .scale(to: 1.15, duration: 0.11), .scale(to: 1, duration: 0.08),
                         .group([.moveBy(x: 0, y: rise, duration: hold + 0.35),
                                 .sequence([.wait(forDuration: hold), .fadeOut(withDuration: 0.35)])]),
                         .removeFromParent()]))
    }

    private func flash(at p: CGPoint, color: UIColor, scale: CGFloat) {
        let r = SKSpriteNode(texture: ringTexture, size: CGSize(width: 40, height: 40))
        r.position = p
        r.color = color
        r.colorBlendFactor = 1
        r.blendMode = .add
        r.setScale(0.25)
        fxLayer.addChild(r)
        r.run(.sequence([.group([.scale(to: scale, duration: 0.35), .fadeOut(withDuration: 0.35)]), .removeFromParent()]))
    }

    private func dust(at p: CGPoint, onBoard: Bool) {
        let cols: [UIColor] = onBoard ? [DartsArt.cream, UIColor(hex: 0xBFA67A), UIColor(hex: 0x6B5A44)]
                                      : [UIColor(hex: 0x8A5A36), UIColor(hex: 0x5A3820)]
        for i in 0..<9 {
            let s = SKSpriteNode(texture: dotTexture, size: CGSize(width: 5, height: 5))
            s.color = cols[i % cols.count]
            s.colorBlendFactor = 1
            s.position = p
            s.setScale(CGFloat.random(in: 0.5...1.1))
            fxLayer.addChild(s)
            let a = CGFloat.random(in: 0...(2 * .pi)), dist = CGFloat.random(in: 10...26)
            s.run(.sequence([.group([.moveBy(x: cos(a) * dist, y: sin(a) * dist - 6, duration: 0.38),
                                     .fadeOut(withDuration: 0.38)]), .removeFromParent()]))
        }
    }

    private func sparks(at p: CGPoint, color: UIColor, count: Int) {
        for _ in 0..<count {
            let s = SKSpriteNode(texture: dotTexture, size: CGSize(width: 8, height: 8))
            s.color = color
            s.colorBlendFactor = 1
            s.blendMode = .add
            s.position = p
            fxLayer.addChild(s)
            let a = CGFloat.random(in: 0...(2 * .pi)), dist = CGFloat.random(in: 26...64)
            s.run(.sequence([.group([.moveBy(x: cos(a) * dist, y: sin(a) * dist, duration: 0.5),
                                     .scale(to: 0.2, duration: 0.5), .fadeOut(withDuration: 0.5)]), .removeFromParent()]))
        }
    }

    private func confetti() {
        let cols = [Theme.gold, Theme.danger, Theme.go, UIColor(hex: 0x38B6FF), .white, UIColor(hex: 0xFF5FB4)]
        let area = playArea
        for i in 0..<46 {
            let s = SKSpriteNode(color: cols[i % cols.count], size: CGSize(width: 7, height: 11))
            s.position = CGPoint(x: CGFloat.random(in: area.minX...area.maxX), y: area.maxY + CGFloat.random(in: 0...60))
            s.zRotation = CGFloat.random(in: 0...6)
            s.zPosition = 60
            fxLayer.addChild(s)
            let fall = CGFloat.random(in: area.height * 0.6...area.height * 1.05)
            let dur = Double.random(in: 1.4...2.2)
            s.run(.sequence([.group([.moveBy(x: CGFloat.random(in: -50...50), y: -fall, duration: dur),
                                     .rotate(byAngle: CGFloat.random(in: -9...9), duration: dur),
                                     .sequence([.wait(forDuration: dur * 0.7), .fadeOut(withDuration: dur * 0.3)])]),
                             .removeFromParent()]))
        }
    }

    private func shake(_ amount: CGFloat) {
        world.removeAction(forKey: "shake")
        world.position = .zero
        world.run(.sequence([.moveBy(x: amount * 0.4, y: -amount, duration: 0.03),
                             .moveBy(x: -amount * 0.7, y: amount * 1.4, duration: 0.05),
                             .moveBy(x: amount * 0.3, y: -amount * 0.4, duration: 0.05),
                             .move(to: .zero, duration: 0.04)]), withKey: "shake")
    }

    private func tintPins(_ c: UIColor) {
        for pin in dartLayer.children where pin.name == "pin" {
            guard let d = pin.childNode(withName: "dart") as? SKSpriteNode else { continue }
            d.color = c
            d.run(.colorize(with: c, colorBlendFactor: 0.55, duration: 0.15))
        }
    }

    private func pullDarts() {
        for (i, pin) in dartLayer.children.enumerated() where pin.name == "pin" {
            pin.run(.sequence([.wait(forDuration: Double(i) * 0.04),
                               .group([.moveBy(x: 0, y: -18, duration: 0.22), .fadeOut(withDuration: 0.22)])]))
        }
    }

    // MARK: Input (hold to aim, release to throw)

    func beginHold(at p: CGPoint, time: TimeInterval) {
        guard isInputEnabled, !flying, let s = shownState, s.result == nil else { return }
        holdStart = time
        finger = p
        sway = P.sway(seed: s.seed, dart: s.thrown)
        reticle.isHidden = false
        reticle.alpha = 1
        reticle.removeAllActions()
        reticle.setScale(1.5)
        reticle.run(.scale(to: 1, duration: 0.12))
        fingerMark.isHidden = false
        shownBed = nil
        updateReticle(ticks: 0)
        updateHint()
        haptic(.light)
    }

    func moveHold(to p: CGPoint) { if holdStart != nil { finger = p } }

    func endHold(at p: CGPoint, time: TimeInterval) {
        guard let t0 = holdStart else { return }
        finger = p
        let h = min(P.maxHold, Int((time - t0) * P.tickRate))
        cancelHold()
        updateHint()
        guard h >= P.minHold else { return }      // an accidental tap — no throw
        let a = aim(forFinger: p)
        let move = R.Move(x: a.x, y: a.y, h: h)
        liveMove = move
        submit(move)
    }

    private func cancelHold() {
        holdStart = nil
        sway = nil
        reticle.isHidden = true
        bedGlow.isHidden = true
        bedTag.isHidden = true
        fingerMark.isHidden = true
        shownBed = nil
    }

    private func updateReticle(ticks h: Int) {
        guard let sw = sway else { return }
        let a = aim(forFinger: finger)
        let b = Vec2(Double(a.x), Double(a.y)) + sw.offset(ticks: h)
        let rp = scenePoint(b)
        reticle.position = rp
        fingerMark.position = finger
        // Steadiness: white while steady, orange -> red as the arm tires.
        let fatigue = CGFloat(min(1, max(0, (DartsSway.amplitude(ticks: h) - P.swayBase) / 120)))
        let settling = CGFloat(DartsSway.settleWeight(ticks: h))
        reticle.setScale(1 + fatigue * 0.35 + settling * 0.25)
        reticle.alpha = 1 - settling * 0.35
        reticle.color = fatigue < 0.5 ? UIColor.white.mix(Theme.warning, fatigue * 2) : Theme.warning.mix(Theme.danger, (fatigue - 0.5) * 2)
        if fatigue > 0.15 && hint.text != "ARM GETTING TIRED!" {
            hint.text = "ARM GETTING TIRED!"
            hint.fontColor = Theme.warning
        }
        // Highlight the bed under the reticle.
        let ix = Int(b.x.rounded()), iy = Int(b.y.rounded())
        let hit = P.score(x: ix, y: iy)
        let inner = b.length < Double(P.trebleInner)
        if shownBed == nil || shownBed!.hit != hit || shownBed!.inner != inner {
            shownBed = (hit, inner)
            if let path = DartsArt.bedPath(hit: hit, radiusUnits: b.length, center: .zero, ppu: ppu) {
                var tr = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: center.x, ty: center.y)
                bedGlow.path = path.copy(using: &tr)
                bedGlow.isHidden = false
            } else {
                bedGlow.isHidden = true
            }
            let label = hit.isMiss ? "OFF" : hit.label
            let fill: UIColor = hit.m == 3 || hit.isBull ? Theme.gold : (hit.m == 2 ? UIColor(hex: 0x7CF0A6) : .white)
            let (t, s) = textTexture(label, size: 17, fill: fill, key: "tag\(hit.m)")
            bedTag.texture = t
            bedTag.size = s
        }
        bedTag.isHidden = false
        bedTag.position = CGPoint(x: rp.x, y: rp.y + 30 * reticle.yScale + 6)
    }

    override func update(_ currentTime: TimeInterval) {
        #if DEBUG
        // -dartsSlowmo 0.15 : slow motion for inspecting the flight/impact in screenshots.
        let slow = UserDefaults.standard.double(forKey: "dartsSlowmo")
        if slow > 0 && speed != CGFloat(slow) && speed <= 1 { speed = CGFloat(slow) }
        #endif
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

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelHold()
        updateHint()
    }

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
        run(.wait(forDuration: 0.3)) { [weak self] in
            self?.beginHold(at: fingerPoint, time: t0 + 0.3)
            if mode == "throw" {
                self?.run(.sequence([.wait(forDuration: 1.3), .run { [weak self] in
                    self?.endHold(at: fingerPoint, time: ProcessInfo.processInfo.systemUptime)
                    self?.demoStarted = false
                }]))
            }
        }
    }
    #endif
}

private extension DartsRules.Dart {
    var landingVec: Vec2 { Vec2(Double(x), Double(y)) }
}

private extension UIColor {
    func mix(_ o: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        o.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let k = max(0, min(1, t))
        return UIColor(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k, alpha: a1 + (a2 - a1) * k)
    }
}
