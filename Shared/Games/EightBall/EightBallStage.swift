import SpriteKit

/// 8 Ball stage: the table, the balls, the cue, the aim guide and the controls.
///
/// Input -> Move (exactly what `EightBallRules.validate` expects):
///   aim   drag anywhere on the table = turn a dial around the cue ball (x0.5 for precision), tap = point the cue
///         at the tap, the ribbed wheel under the power bar = fine tune (0.07 degrees per point).
///   power drag the power bar down (pull the cue back), release to shoot; p = u^1.6 * 1000, u < 0.03 cancels.
///   bih   ball in hand: drag the cue ball (green ring = legal spot, red = illegal; snaps back on release).
///   k     on the 8: tap a pocket to call it; the power bar is locked until a pocket is called.
/// Animation re-runs `EightBallRules.simulate` (the exact simulation `apply` ran) and plays its frames back
/// in real time (dt * speed). The same `animate` plays live shots and the friend's replayed shots.
final class EightBallStage: GameStage<EightBallRules> {
    typealias R = EightBallRules
    typealias T = EightBallTable
    typealias Art = EightBallStageArt
    typealias D = Theme.Dusk

    // MARK: Layout

    private var scale: CGFloat = 200             // points per meter
    private var tableCenter = CGPoint.zero       // scene point of the table middle (= world position)
    private var tableSize = CGSize.zero          // incl. rails
    private var columnRect = CGRect.zero         // left control column (scene)
    private var powerRect = CGRect.zero          // power track (scene)
    private var wheelRect = CGRect.zero          // fine-tune wheel (scene)
    private var spinRect = CGRect.zero           // spin (follow / draw) ball (scene)
    private var ballD: CGFloat = 12
    /// Power knob height; the knob travels `powerTravel` points (capped so full power is never a very long
    /// downward drag — inside iMessage a long pull-down can also trigger Messages' swipe-to-collapse).
    private let knobH: CGFloat = 26
    private static let maxPowerTravel: CGFloat = 250
    private var powerTravel: CGFloat { max(40, powerRect.height - knobH) }

    // MARK: Nodes

    private let background = SKSpriteNode()
    private let world = SKNode()
    private let tableNode = SKSpriteNode()
    private let kitchenNode = SKShapeNode()
    private let shadowLayer = SKNode()
    private let ballLayer = SKNode()
    private let guideLayer = SKNode()
    private let aimLine = SKShapeNode()
    private let ghostRing = SKShapeNode()
    private let objLine = SKShapeNode()
    private let cueLine = SKShapeNode()
    private let badMark = SKShapeNode()
    private let cueNode = SKNode()
    private let cueStick = SKSpriteNode()
    private let cueShadow = SKSpriteNode()
    private let handRing = SKSpriteNode()
    private let handBadge = SKSpriteNode()
    private var pocketMarks: [SKSpriteNode] = []
    private let callMark = SKNode()
    private var callMarkShown: Int?               // pocket the call marker currently shows (nil = none)
    private var knobTex: SKTexture?
    private var knobDragTex: SKTexture?
    private let fxLayer = SKNode()
    private let controls = SKNode()
    private let powerTrack = SKSpriteNode()
    private let powerCrop = SKCropNode()
    private let powerFill = SKSpriteNode()
    private let powerMask = SKSpriteNode(color: .white, size: CGSize(width: 1, height: 1))
    private let powerKnob = SKSpriteNode()
    private let powerLabel = SKLabelNode()
    private let powerTitle = SKLabelNode()
    private let wheelNode = SKSpriteNode()
    private let wheelCrop = SKCropNode()
    private let wheelMask = SKSpriteNode(color: .white, size: CGSize(width: 1, height: 1))
    private var ribs: [SKSpriteNode] = []
    private let wheelTitle = SKLabelNode()
    private let spinBall = SKSpriteNode()
    private let spinDot = SKSpriteNode()
    private let spinTitle = SKLabelNode()
    private let trays = [SKNode(), SKNode()]
    private let hintNode = SKSpriteNode()
    private var hintText = ""
    private let popupLayer = SKNode()
    private var balls: [EightBallBallNode] = []

    // MARK: Input state

    private enum Drag {
        case aim(last: CGPoint, start: CGPoint, time: TimeInterval, moved: Bool)
        case power(startY: CGFloat)
        case wheel(lastY: CGFloat)
        case spin
        case place(offset: CGPoint)
        case pocket(Int)
    }
    private var drag: Drag?
    private weak var activeTouch: UITouch?
    private var aimAngle: Double = .pi / 2
    private var pull: CGFloat = 0                 // 0...1 power-bar pull
    private var placement: Vec2?                  // ball-in-hand spot (nil = where the state has it)
    private var lastGoodPlacement: Vec2?
    private var placementOK = true
    private var calledPocket: Int?
    /// Follow (+) / draw (-) in steps of 10, -100...100 (Move.s). 0 = natural roll.
    private var spin = 0
    private var wheelPhase: CGFloat = 0
    private var lastTick = 0
    private var shooting = false
    private let selection = UISelectionFeedbackGenerator()
    /// Aiming / power ticks: the prepared generator (low latency), silenced by the Haptics switch like every haptic.
    private func aimTick() {
        guard Haptics.isEnabled else { return }
        selection.selectionChanged()
    }
    private var lastSoundT = -1.0

    // MARK: Playback

    private struct Playback {
        var outcome: EightBallOutcome
        var t: Double
        var rate: Double
        var before: R.State
        var after: R.State
        var nextEvent: Int
        var prev: [Vec2]
        var completion: () -> Void
    }
    private var playback: Playback?
    private var striking = false                  // cue windup / strike running (before the balls move)
    /// State the guide/cue describe while a shot is being wound up (the host already set shownState = after).
    private var guideState: R.State?
    private var dropped = Set<Int>()
    private var lastTime: TimeInterval?
    private var lastClickT = -1.0
    private var cuePull: CGFloat = 0              // what the cue stick currently shows (0...1)

    // MARK: Setup

    override func setUp() {
        background.zPosition = -100
        background.anchorPoint = .zero
        addChild(background)
        world.zPosition = 0
        addChild(world)
        tableNode.zPosition = 0
        world.addChild(tableNode)
        kitchenNode.zPosition = 1
        kitchenNode.lineWidth = 0
        world.addChild(kitchenNode)
        shadowLayer.zPosition = 2
        world.addChild(shadowLayer)
        handRing.zPosition = 3
        world.addChild(handRing)
        ballLayer.zPosition = 4
        world.addChild(ballLayer)
        guideLayer.zPosition = 3.5
        world.addChild(guideLayer)
        for line in [aimLine, objLine, cueLine, ghostRing, badMark] {
            line.lineCap = .round
            line.isAntialiased = true
            guideLayer.addChild(line)
        }
        aimLine.strokeColor = UIColor(white: 1, alpha: 0.5)
        objLine.strokeColor = UIColor(white: 1, alpha: 0.8)
        cueLine.strokeColor = D.sky.withAlphaComponent(0.75)
        badMark.strokeColor = D.rose
        for _ in 0..<6 {
            let m = SKSpriteNode()
            m.zPosition = 7
            m.alpha = 0
            world.addChild(m)
            pocketMarks.append(m)
        }
        callMark.zPosition = 8
        world.addChild(callMark)
        fxLayer.zPosition = 9
        world.addChild(fxLayer)
        cueShadow.zPosition = 10
        cueShadow.anchorPoint = CGPoint(x: 1, y: 0.5)
        cueShadow.color = .black
        cueShadow.colorBlendFactor = 1
        cueShadow.alpha = Self.cueShadowAlpha
        world.addChild(cueShadow)
        cueNode.zPosition = 11
        cueStick.anchorPoint = CGPoint(x: 1, y: 0.5)
        cueNode.addChild(cueStick)
        world.addChild(cueNode)
        handBadge.zPosition = 12
        handBadge.texture = Art.handBadge
        world.addChild(handBadge)

        for n in 0..<T.ballCount {
            let b = EightBallBallNode(number: n)
            shadowLayer.addChild(b.shadow)
            ballLayer.addChild(b.sprite)
            balls.append(b)
        }

        controls.zPosition = 20
        addChild(controls)
        powerTrack.zPosition = 0
        controls.addChild(powerTrack)
        powerCrop.zPosition = 1
        powerCrop.maskNode = powerMask
        powerMask.anchorPoint = CGPoint(x: 0.5, y: 1)
        powerCrop.addChild(powerFill)
        controls.addChild(powerCrop)
        powerKnob.zPosition = 2
        controls.addChild(powerKnob)
        for l in [powerLabel, powerTitle, wheelTitle, spinTitle] {
            l.verticalAlignmentMode = .center
            l.horizontalAlignmentMode = .center
            l.zPosition = 3
            controls.addChild(l)
        }
        setTitle(powerTitle, "Power")
        setTitle(wheelTitle, "Fine")
        setTitle(spinTitle, "Spin")
        spinBall.zPosition = 0
        controls.addChild(spinBall)
        spinDot.zPosition = 1
        controls.addChild(spinDot)
        wheelNode.zPosition = 0
        controls.addChild(wheelNode)
        wheelCrop.zPosition = 1
        wheelCrop.maskNode = wheelMask
        controls.addChild(wheelCrop)
        for _ in 0..<12 {
            let r = SKSpriteNode()
            wheelCrop.addChild(r)
            ribs.append(r)
        }
        for tray in trays {
            tray.zPosition = 20
            addChild(tray)
        }
        hintNode.zPosition = 20
        addChild(hintNode)
        popupLayer.zPosition = 30
        addChild(popupLayer)
        selection.prepare()
    }

    /// The area the layout uses: `playArea`, or (DEBUG `-eight-ballLayout se|imsg`) a simulated small phone:
    /// iPhone SE (375 x 667: 375 x 547 below the HUD) or the SE inside the iMessage expanded view (375 x 491).
    private var layoutArea: CGRect {
        #if DEBUG
        if let mode = UserDefaults.standard.string(forKey: "eight-ballLayout") {
            let h: CGFloat = mode == "imsg" ? 491 : 547
            let w = min(375, playArea.width)
            return CGRect(x: playArea.midX - w / 2, y: playArea.minY, width: w, height: min(h, playArea.height))
        }
        #endif
        return playArea
    }

    override func layoutStage() {
        let area = layoutArea
        let trayH: CGFloat = 24, hintH: CGFloat = 34, colW: CGFloat = 46, gap: CGFloat = 8
        let fullW = CGFloat(T.width + 2 * Art.rail), fullL = CGFloat(T.length + 2 * Art.rail)
        let availW = area.width - colW - gap - 14
        let availH = area.height - trayH - hintH - 10
        scale = max(40, floor(min(availW / fullW, availH / fullL) * 4) / 4)
        tableSize = CGSize(width: fullW * scale, height: fullL * scale)
        let groupW = colW + gap + tableSize.width
        let left = area.midX - groupW / 2
        let bottom = area.minY + hintH + (availH - tableSize.height) / 2 + 2
        tableCenter = CGPoint(x: left + colW + gap + tableSize.width / 2, y: bottom + tableSize.height / 2)
        columnRect = CGRect(x: left, y: bottom + 6, width: colW, height: tableSize.height - 12)

        background.texture = Art.background(size: size, tableCenter: tableCenter, tableSize: tableSize)
        background.size = size
        background.position = .zero
        world.removeAction(forKey: "shake")
        world.position = tableCenter
        tableNode.texture = Art.table(scale: scale)
        tableNode.size = tableSize
        tableNode.position = .zero

        ballD = CGFloat(2 * T.ballRadius) * scale
        for b in balls { b.setDiameter(ballD) }
        let cueLen = CGFloat(1.45) * scale, cueThick = max(5, CGFloat(0.026) * scale)
        cueStick.texture = Art.cue(length: cueLen, thick: cueThick)
        cueStick.size = CGSize(width: cueLen, height: cueThick)
        cueShadow.texture = cueStick.texture
        cueShadow.size = cueStick.size
        handRing.size = CGSize(width: ballD * 2.3 + 8, height: ballD * 2.3 + 8)
        handBadge.size = CGSize(width: 18, height: 18)

        // Kitchen (behind the head string) overlay.
        let k0 = scenePoint(Vec2(0, 0)), k1 = scenePoint(Vec2(T.width, T.headString))
        kitchenNode.path = CGPath(rect: CGRect(x: k0.x, y: k0.y, width: k1.x - k0.x, height: k1.y - k0.y), transform: nil)

        // Pocket call markers.
        let markD = CGFloat(0.13) * scale
        for (k, m) in pocketMarks.enumerated() {
            m.texture = Art.ring(diameter: markD, color: UIColor(white: 1, alpha: 0.9), width: 1.5, key: "pocket-\(Int(markD))")
            m.size = CGSize(width: markD + 8, height: markD + 8)
            m.position = scenePoint(Art.holes[k].0)
        }

        // Control column: power bar on top, fine-tune wheel, spin ball at the bottom.
        let trackW: CGFloat = 30, spinD: CGFloat = 36
        spinRect = CGRect(x: columnRect.midX - spinD / 2, y: columnRect.minY + 2, width: spinD, height: spinD)
        spinBall.texture = Art.spinBall(diameter: spinD)
        spinBall.size = CGSize(width: spinD + 8, height: spinD + 8)
        spinBall.position = CGPoint(x: spinRect.midX, y: spinRect.midY)
        spinDot.texture = Art.spinDot
        spinDot.size = CGSize(width: 11, height: 11)
        spinTitle.position = CGPoint(x: spinRect.midX, y: spinRect.maxY + 11)
        let wheelH = min(130, columnRect.height * 0.22)
        let wheelMinY = spinRect.maxY + 30
        let powerH = min(Self.maxPowerTravel + knobH, columnRect.maxY - 18 - (wheelMinY + wheelH + 34))
        powerRect = CGRect(x: columnRect.midX - trackW / 2, y: columnRect.maxY - 18 - powerH, width: trackW, height: powerH)
        // Spare height (tall phones, where the power bar is capped) is shared evenly around the wheel.
        let spare = max(0, powerRect.minY - 34 - wheelMinY - wheelH)
        wheelRect = CGRect(x: columnRect.midX - trackW / 2, y: wheelMinY + spare / 2, width: trackW, height: wheelH)
        powerTrack.texture = Art.powerTrack(size: powerRect.size)
        powerTrack.size = powerRect.size
        powerTrack.position = CGPoint(x: powerRect.midX, y: powerRect.midY)
        powerFill.texture = Art.powerFill(size: powerRect.size)
        powerFill.size = powerRect.size
        powerFill.position = CGPoint(x: powerRect.midX, y: powerRect.midY)
        powerMask.position = CGPoint(x: powerRect.midX, y: powerRect.maxY)
        let knobSize = CGSize(width: trackW + 8, height: knobH)
        knobTex = Art.powerKnob(size: knobSize)
        knobDragTex = Art.powerKnobPlain(size: knobSize)
        powerKnob.texture = knobTex
        powerKnob.size = knobSize
        powerTitle.position = CGPoint(x: powerRect.midX, y: powerRect.maxY + 10)
        wheelNode.texture = Art.wheel(size: wheelRect.size)
        wheelNode.size = wheelRect.size
        wheelNode.position = CGPoint(x: wheelRect.midX, y: wheelRect.midY)
        wheelMask.size = CGSize(width: wheelRect.width - 6, height: wheelRect.height - 8)
        wheelMask.position = CGPoint(x: wheelRect.midX, y: wheelRect.midY)
        for r in ribs {
            r.texture = Art.rib(width: wheelRect.width - 8)
            r.size = CGSize(width: wheelRect.width - 8, height: 3)
        }
        wheelTitle.position = CGPoint(x: wheelRect.midX, y: wheelRect.maxY + 10)

        // Trays (top) + hint (bottom).
        let trayY = tableCenter.y + tableSize.height / 2 + trayH / 2 + 3
        trays[0].position = CGPoint(x: area.minX + 12, y: trayY)
        trays[1].position = CGPoint(x: area.maxX - 12, y: trayY)
        hintNode.position = CGPoint(x: area.midX, y: area.minY + 16)

        layoutWheel()
        layoutSpin()
        if let s = shownState, playback == nil, !striking { show(s) }
    }

    // MARK: Coordinates (world-local: origin at the table middle)

    func scenePoint(_ v: Vec2) -> CGPoint {
        CGPoint(x: CGFloat(v.x - T.width / 2) * scale, y: CGFloat(v.y - T.length / 2) * scale)
    }

    func tablePoint(_ p: CGPoint) -> Vec2 {
        Vec2(Double(p.x / scale) + T.width / 2, Double(p.y / scale) + T.length / 2)
    }

    // MARK: State

    override func show(_ state: R.State) {
        playback = nil
        striking = false
        guideState = nil
        cueNode.removeAction(forKey: "shot")
        dropped.removeAll()
        for (n, b) in balls.enumerated() {
            b.sprite.removeAllActions()
            b.sprite.setScale(1)
            b.sprite.alpha = 1
            b.shadow.alpha = 1
            b.isVisible = state.on[n]
            b.position = scenePoint(state.pos[n])
        }
        updateTrays(state)
        refreshControls()
    }

    override func inputEnabledChanged() {
        if isInputEnabled {
            prepareTurn()
        } else if !shooting {
            drag = nil
        }
        refreshControls()
    }

    private var controlsActive: Bool {
        guard isInputEnabled, playback == nil, !striking, let s = shownState else { return false }
        return s.result == nil
    }

    private func prepareTurn() {
        guard let s = shownState else { return }
        placement = nil
        lastGoodPlacement = nil
        placementOK = true
        calledPocket = nil
        spin = 0
        layoutSpin()
        pull = 0
        cuePull = 0
        drag = nil
        shooting = false
        guideState = nil
        for n in [cueNode, cueShadow] as [SKNode] { n.removeAllActions() }
        cueNode.alpha = 1
        cueShadow.alpha = Self.cueShadowAlpha
        aimAngle = defaultAim(s)
        #if DEBUG
        runDemoIfRequested()
        #endif
    }

    private var cuePosition: Vec2 {
        guard let s = guideState ?? shownState else { return .zero }
        return placement ?? s.pos[0]
    }

    /// Point at the nearest ball the shooter may hit (the rack apex on the break).
    private func defaultAim(_ s: R.State) -> Double {
        let cue = placement ?? s.pos[0]
        let targets: [Int]
        if s.isBreak { targets = (1..<T.ballCount).filter { s.on[$0] } }
        else if R.isOnEight(s.turn, s) { targets = [8] }
        else { targets = R.targets(for: s.turn, in: s) }
        var best: Vec2? = nil, bestD = Double.infinity
        for b in targets where s.on[b] {
            let d = (s.pos[b] - cue).length
            if d < bestD { bestD = d; best = s.pos[b] }
        }
        guard let target = best else { return .pi / 2 }
        let d = target - cue
        return atan2(d.y, d.x)
    }

    /// The move the controls currently describe (quantized exactly as sent).
    private func currentMove(_ s: R.State) -> R.Move {
        let dx = Fixed.q(cos(aimAngle), 10_000), dy = Fixed.q(sin(aimAngle), 10_000)
        let p = max(1, min(1000, Int((pow(Double(pull), 1.6) * 1000).rounded())))
        var m = R.Move(dx: dx, dy: dy, p: p)
        if s.bih != 0, let pl = placement {
            m.bx = Fixed.q(pl.x, 10_000)
            m.by = Fixed.q(pl.y, 10_000)
        }
        if R.isOnEight(s.turn, s) { m.k = calledPocket }
        if spin != 0 { m.s = max(-100, min(100, spin)) }
        return m
    }

    // MARK: Controls rendering

    private func refreshControls() {
        let active = controlsActive
        let s = shownState
        let onEight = s.map { R.isOnEight($0.turn, $0) } ?? false
        let bih = s?.bih ?? 0
        let showCue = active || striking || shooting

        cueNode.isHidden = !showCue
        cueShadow.isHidden = !showCue
        if showCue { layoutCue() }
        updateGuide(visible: active || striking)

        // Ball in hand affordance.
        let placing = active && bih != 0
        handRing.isHidden = !placing
        handBadge.isHidden = !placing
        if placing {
            let p = scenePoint(cuePosition)
            balls[0].position = p
            handRing.position = p
            handBadge.position = CGPoint(x: p.x + ballD * 0.95, y: p.y + ballD * 0.95)
            let ok = placementOK
            handRing.texture = Art.ring(diameter: ballD * 2.3, color: ok ? D.mint : D.rose, width: 1.5,
                                        key: ok ? "hand-ok-\(Int(ballD))" : "hand-bad-\(Int(ballD))")
            if handRing.action(forKey: "pulse") == nil {
                handRing.run(.repeatForever(.sequence([Self.eased(.scale(to: 1.08, duration: 0.8)),
                                                       Self.eased(.scale(to: 0.96, duration: 0.8))])), withKey: "pulse")
            }
        }
        kitchenNode.isHidden = !(placing && bih == 2)
        if case .place = drag { kitchenNode.fillColor = UIColor(white: 1, alpha: 0.09) }
        else { kitchenNode.fillColor = UIColor(white: 1, alpha: 0.045) }

        // Pocket calls.
        for (k, m) in pocketMarks.enumerated() {
            let show = active && onEight
            if show && m.action(forKey: "pulse") == nil {
                m.alpha = 1
                m.run(.repeatForever(.sequence([.group([Self.eased(.scale(to: 1.12, duration: 0.8)), Self.eased(.fadeAlpha(to: 0.4, duration: 0.8))]),
                                                .group([Self.eased(.scale(to: 1.0, duration: 0.8)), Self.eased(.fadeAlpha(to: 1, duration: 0.8))])])),
                      withKey: "pulse")
            }
            if !show { m.removeAllActions(); m.alpha = 0 }
            m.isHidden = !show || calledPocket == k
        }
        updateCallMark(onEight && (active || striking))

        // Power bar + wheel.
        let canShoot = active && !(onEight && calledPocket == nil)
        controls.alpha = active ? 1 : 0.4
        powerKnob.alpha = canShoot ? 1 : 0.4
        let needCall = onEight && calledPocket == nil && active
        setTitle(powerTitle, needCall ? "Call" : "Power", color: needCall ? D.gold : nil)
        layoutPower()
        updateHint()
    }

    private func layoutCue() {
        let c = scenePoint(cuePosition)
        let dist = CGFloat(T.ballRadius + 0.006 + 0.28 * Double(cuePull)) * scale
        let ang = CGFloat(aimAngle)
        cueNode.position = c
        cueNode.zRotation = ang
        cueStick.position = CGPoint(x: -dist, y: 0)
        cueShadow.zRotation = ang
        cueShadow.position = CGPoint(x: c.x - cos(ang) * dist + 3, y: c.y - sin(ang) * dist - 6)
    }

    private func layoutPower() {
        let travel = powerTravel
        powerMask.size = CGSize(width: powerRect.width, height: max(0.01, knobH / 2 + pull * travel))
        powerKnob.position = CGPoint(x: powerRect.midX, y: powerRect.maxY - knobH / 2 - pull * travel)
        if case .power = drag {
            powerLabel.isHidden = false
            let pct = "\(Int((pull * 100).rounded()))"
            if powerLabel.attributedText?.string != pct {
                powerLabel.attributedText = NSAttributedString(string: pct, attributes: [
                    .font: Theme.digits(12, .semibold), .foregroundColor: Art.inkText])
            }
            powerLabel.position = powerKnob.position
            if powerKnob.texture !== knobDragTex { powerKnob.texture = knobDragTex }
        } else {
            powerLabel.isHidden = true
            if powerKnob.texture !== knobTex { powerKnob.texture = knobTex }
        }
    }

    /// Spin dot on the cue-ball face: up = follow, down = draw.
    private func layoutSpin() {
        let r = spinRect.height / 2 * 0.68
        spinDot.position = CGPoint(x: spinRect.midX, y: spinRect.midY + CGFloat(spin) / 100 * r)
    }

    private func setSpin(at p: CGPoint) {
        let v = (p.y - spinRect.midY) / (spinRect.height / 2 * 0.68)
        var k = Int((max(-1, min(1, v)) * 10).rounded()) * 10
        if abs(k) <= 10 { k = 0 }
        guard k != spin else { return }
        spin = k
        aimTick()
        layoutSpin()
    }

    private func layoutWheel() {
        let h = wheelRect.height - 8, n = ribs.count
        let spacing = h / CGFloat(n - 2)
        for (i, r) in ribs.enumerated() {
            var y = (CGFloat(i) * spacing + wheelPhase).truncatingRemainder(dividingBy: spacing * CGFloat(n))
            if y < 0 { y += spacing * CGFloat(n) }
            let v = y / h * 2 - 1                    // -1...1 across the wheel face
            let a = max(-1, min(1, v))
            let squash = cos(a * .pi / 2)
            r.position = CGPoint(x: wheelRect.midX, y: wheelRect.midY + sin(a * .pi / 2) * h / 2)
            r.yScale = max(0.2, squash)
            r.alpha = abs(v) > 1 ? 0 : 0.3 + 0.7 * squash
        }
    }

    private func updateGuide(visible: Bool) {
        guard visible, let s = guideState ?? shownState else {
            guideLayer.isHidden = true
            return
        }
        guideLayer.isHidden = false
        let m = currentMove(s)
        let dir = R.aim(of: m)
        let cue = cuePosition
        let pv = R.aimPreview(s, aim: dir, cueAt: cue)
        let R0 = T.ballRadius
        let c = scenePoint(cue + dir * (R0 * 1.15)), g = scenePoint(pv.ghost)
        let width = max(1, ballD * 0.08)
        let line = CGMutablePath()
        if (pv.ghost - cue).length > R0 * 2.3 {
            line.move(to: c)
            line.addLine(to: scenePoint(pv.ghost - dir * R0))
        }
        aimLine.path = line
        aimLine.lineWidth = width
        ghostRing.path = CGPath(ellipseIn: CGRect(x: g.x - ballD / 2, y: g.y - ballD / 2, width: ballD, height: ballD), transform: nil)
        ghostRing.lineWidth = width

        var legal = true
        if let b = pv.ball, !s.isBreak {
            legal = R.isLegalFirstContact(b, seat: s.turn, onEight: R.isOnEight(s.turn, s), in: s)
        }
        ghostRing.strokeColor = legal ? UIColor(white: 1, alpha: 0.85) : D.rose
        ghostRing.fillColor = legal ? UIColor(white: 1, alpha: 0.06) : D.rose.withAlphaComponent(0.14)
        let bad = CGMutablePath()
        if !legal {
            let k = ballD * 0.28
            bad.move(to: CGPoint(x: g.x - k, y: g.y - k)); bad.addLine(to: CGPoint(x: g.x + k, y: g.y + k))
            bad.move(to: CGPoint(x: g.x - k, y: g.y + k)); bad.addLine(to: CGPoint(x: g.x + k, y: g.y - k))
        }
        badMark.path = bad
        badMark.lineWidth = width * 1.2

        let ol = CGMutablePath(), cl = CGMutablePath()
        if legal, let b = pv.ball, let od = pv.objectDir {
            // SHORT deflection lines on purpose (long guides are what cheaters patch in), stopped at the cushions.
            func segment(_ path: CGMutablePath, from p: Vec2, dir: Vec2, length: Double) {
                let a = R0 * 1.2, e = min(R0 + length, EightBallBot.distanceToRail(from: p, dir: dir) + R0)
                guard e > a + 0.012 else { return }
                path.move(to: scenePoint(p + dir * a))
                path.addLine(to: scenePoint(p + dir * e))
            }
            segment(ol, from: s.pos[b], dir: od, length: 0.16)
            if let cd = pv.cueDir { segment(cl, from: pv.ghost, dir: cd, length: 0.09) }
        }
        objLine.path = ol
        objLine.lineWidth = width
        cueLine.path = cl
        cueLine.lineWidth = width
    }

    private func updateCallMark(_ visible: Bool) {
        let want = visible ? calledPocket : nil
        guard want != callMarkShown || (want != nil && callMark.children.isEmpty) else { return }
        callMarkShown = want
        callMark.removeAllChildren()
        guard let k = want else { return }
        let p = scenePoint(Art.holes[k].0)
        let d = CGFloat(0.15) * scale
        let ring = SKSpriteNode(texture: Art.ring(diameter: d, color: D.gold, width: 2, key: "call-\(Int(d))"))
        ring.size = CGSize(width: d + 8, height: d + 8)
        ring.position = p
        ring.run(.repeatForever(.sequence([Self.eased(.scale(to: 1.08, duration: 0.7)), Self.eased(.scale(to: 1.0, duration: 0.7))])))
        callMark.addChild(ring)
        let icon = SKSpriteNode(texture: Art.trayBall(8, diameter: 16))
        icon.size = CGSize(width: 16, height: 16)
        // Badge sits on the felt side of the pocket.
        let inward = T.pocketAxis[k] * -1
        icon.position = CGPoint(x: p.x + CGFloat(inward.x) * d * 0.95, y: p.y + CGFloat(inward.y) * d * 0.95)
        icon.setScale(0.6)
        icon.run(Motion.springScale(to: 1, duration: 0.5, damping: 0.6))
        callMark.addChild(icon)
    }

    private func updateHint() {
        var text = ""
        if let s = shownState, controlsActive {
            if s.isBreak { text = "Place the cue ball · pull Power down to break" }
            else if R.isOnEight(s.turn, s) && calledPocket == nil { text = "Tap a pocket to call the 8" }
            else if R.isOnEight(s.turn, s) { text = "Pull Power down to shoot the 8" }
            else if s.bih != 0 { text = "Ball in hand · drag the cue ball" }
            else { text = "Drag the table to aim · pull Power to shoot" }
        }
        guard text != hintText else { return }
        hintText = text
        hintNode.removeAllActions()
        if text.isEmpty {
            hintNode.run(.fadeOut(withDuration: 0.15))
            return
        }
        let tex = Art.pill(text, fontSize: 12, dot: nil, textColor: UIColor(white: 1, alpha: 0.82))
        hintNode.texture = tex
        hintNode.size = tex.size()
        hintNode.alpha = 0
        hintNode.setScale(0.96)
        hintNode.run(.group([.fadeIn(withDuration: 0.25), Motion.springScale(to: 1, duration: 0.5, damping: 0.85)]))
    }

    private func updateTrays(_ s: R.State) {
        for seat in 0..<2 {
            let tray = trays[seat]
            tray.removeAllChildren()
            let d: CGFloat = 14, gap: CGFloat = 3, pad: CGFloat = 6
            let w = pad * 2 + d * 8 + gap * 7, h: CGFloat = 22
            let shooting = s.result == nil && s.turn == seat
            let back = SKSpriteNode(texture: Art.trayBack(size: CGSize(width: w, height: h), accent: shooting ? color(for: seat) : nil))
            back.size = CGSize(width: w + 8, height: h + 8)
            let sign: CGFloat = seat == 0 ? 1 : -1
            back.position = CGPoint(x: sign * w / 2, y: 0)
            tray.addChild(back)
            let g = s.group[seat]
            if g == 0 {
                let l = SKLabelNode()
                l.attributedText = Theme.label("Open table", size: 9.5, color: UIColor(white: 1, alpha: 0.55))
                l.verticalAlignmentMode = .center
                l.position = back.position
                l.zPosition = 1
                tray.addChild(l)
                continue
            }
            let list = R.groupBalls(g) + [8]
            let cleared = R.groupBalls(g).allSatisfy { !s.on[$0] }
            for (i, b) in list.enumerated() {
                let x0 = seat == 0 ? pad + d / 2 + CGFloat(i) * (d + gap) : -(pad + d / 2 + CGFloat(list.count - 1 - i) * (d + gap))
                let node = SKSpriteNode(texture: s.on[b] ? Art.trayBall(b, diameter: d) : Art.traySocket(diameter: d))
                node.size = CGSize(width: d, height: d)
                node.position = CGPoint(x: x0, y: 0)
                node.zPosition = 2
                if b == 8 && !cleared { node.alpha = 0.3 }
                if b == 8 && cleared && s.on[b] && s.result == nil {
                    let glow = SKSpriteNode(texture: Art.glow(diameter: 28, color: D.gold, key: "tray8"))
                    glow.size = CGSize(width: 28, height: 28)
                    glow.position = node.position
                    glow.zPosition = 1
                    glow.run(.repeatForever(.sequence([Self.eased(.fadeAlpha(to: 0.35, duration: 0.9)),
                                                       Self.eased(.fadeAlpha(to: 1, duration: 0.9))])))
                    tray.addChild(glow)
                }
                tray.addChild(node)
            }
        }
    }

    // MARK: Animation

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        demoTimer = nil
        let outcome = R.simulate(move, in: before, recordFrames: true)
        let dir = R.aim(of: move)
        let start = outcome.frames.first ?? before.pos
        // Replays (and live moves the controls didn't make, e.g. Lab autoplay) get the full place-aim-pull windup.
        let newAngle = atan2(dir.y, dir.x)
        let windup = isReplay || cuePull < 0.03 || abs(remainder(aimAngle - newAngle, 2 * .pi)) > 0.003
        // Balls as they were before the shot (for replays the cue ball starts where it was before any placement).
        for (n, b) in balls.enumerated() {
            b.sprite.removeAllActions()
            b.sprite.setScale(1); b.sprite.alpha = 1; b.shadow.alpha = 1
            b.isVisible = before.on[n] || n == 0
            b.position = scenePoint(n == 0 && !windup ? start[0] : before.pos[n])
        }
        dropped.removeAll()
        drag = nil
        striking = true
        shooting = false
        playback = nil
        guideState = before
        handRing.isHidden = true
        handBadge.isHidden = true
        kitchenNode.isHidden = true
        pocketMarks.forEach { $0.isHidden = true }
        controls.alpha = 0.35
        updateHint()
        if isReplay { flashReplayTag() }

        let targetPull = CGFloat(pow(Double(move.p) / 1000, 1 / 1.6))
        aimAngle = newAngle
        calledPocket = move.k
        spin = move.s ?? 0
        layoutSpin()
        placement = start[0]

        var steps: [SKAction] = []
        if windup {
            let from = scenePoint(before.pos[0]), to = scenePoint(start[0])
            cuePull = 0
            pull = 0
            cueNode.removeAllActions(); cueShadow.removeAllActions()
            cueNode.alpha = 0
            cueShadow.alpha = 0
            cueNode.isHidden = true
            cueShadow.isHidden = true
            guideLayer.isHidden = true
            callMark.removeAllChildren(); callMarkShown = nil
            if hypot(to.x - from.x, to.y - from.y) > 1 {
                balls[0].position = from
                steps.append(.customAction(withDuration: 0.45) { [weak self] _, t in
                    guard let self else { return }
                    let k = Double(min(1, t / 0.45)), e = k * k * (3 - 2 * k)
                    let p = before.pos[0] * (1 - e) + start[0] * e
                    self.balls[0].position = self.scenePoint(p)
                })
            }
            steps.append(.run { [weak self] in
                guard let self else { return }
                self.cueNode.isHidden = false; self.cueShadow.isHidden = false
                self.layoutCue()
                self.updateGuide(visible: true)
                self.updateCallMark(move.k != nil)
                self.cueNode.run(.fadeIn(withDuration: 0.15))
                self.cueShadow.run(.fadeAlpha(to: Self.cueShadowAlpha, duration: 0.15))
            })
            steps.append(.wait(forDuration: 0.3))
            steps.append(pullAction(from: 0, to: targetPull, duration: 0.5))
            steps.append(.wait(forDuration: 0.15))
        } else {
            cueNode.isHidden = false
            cueShadow.isHidden = false
            cueNode.alpha = 1
            cueShadow.alpha = Self.cueShadowAlpha
            guideLayer.isHidden = true
        }
        steps.append(strikeAction(from: windup ? targetPull : cuePull))
        steps.append(.run { [weak self] in
            guard let self else { return }
            self.striking = false
            self.guideLayer.isHidden = true
            self.pull = 0
            self.layoutPower()
            self.callMark.alpha = 0.6
            self.cueNode.run(.sequence([.wait(forDuration: 0.05), .fadeOut(withDuration: 0.3)]))
            self.cueShadow.run(.sequence([.wait(forDuration: 0.05), .fadeOut(withDuration: 0.3)]))
            if before.isBreak {
                self.haptic(.heavy)
                self.shake(amount: 2)          // a gentle nudge, never screen-shaking chaos
            } else {
                self.haptic(move.p > 650 ? .heavy : .medium)
            }
            // The cue tip on the cue ball: a short knock, firmer with power.
            let power = Float(max(0, min(1000, move.p))) / 1000
            self.playSound(.tap, volume: 0.6 + 0.8 * power, pitch: 1.15)
            self.playSound(.bonk, volume: 0.3 + 0.4 * power, pitch: 1.7)
            self.lastSoundT = -1
            self.playback = Playback(outcome: outcome, t: 0, rate: isReplay ? 1.15 : 1, before: before, after: after,
                                     nextEvent: 0, prev: start, completion: completion)
            self.lastTime = nil
        })
        cueNode.run(.sequence(steps), withKey: "shot")
    }

    private func pullAction(from a: CGFloat, to b: CGFloat, duration: Double) -> SKAction {
        .customAction(withDuration: duration) { [weak self] _, t in
            guard let self else { return }
            let k = min(1, t / CGFloat(duration))
            let e = 1 - (1 - k) * (1 - k)
            self.cuePull = a + (b - a) * e
            self.layoutCue()
        }
    }

    private func strikeAction(from a: CGFloat) -> SKAction {
        let d = 0.05 + 0.06 * Double(a)
        return .customAction(withDuration: d) { [weak self] _, t in
            guard let self else { return }
            let k = min(1, t / CGFloat(d))
            self.cuePull = a - (a + 0.02) * k * k
            self.layoutCue()
        }
    }

    override func update(_ currentTime: TimeInterval) {
        defer { lastTime = currentTime }
        let rawDt = min(1.0 / 20, max(0, currentTime - (lastTime ?? currentTime)))
        #if DEBUG
        demoTick(rawDt)
        #endif
        guard var pb = playback else { return }
        pb.t += rawDt * Double(speed) * pb.rate
        let frames = pb.outcome.frames
        guard !frames.isEmpty else { finish(pb); return }
        let last = Double(frames.count - 1) * EightBallPhysics.frameDt
        let t = min(pb.t, last)
        let f = t / EightBallPhysics.frameDt
        let i0 = min(frames.count - 1, Int(f)), i1 = min(frames.count - 1, i0 + 1)
        let a = f - Double(i0)
        for n in 0..<T.ballCount where balls[n].isVisible && !dropped.contains(n) {
            let p = frames[i0][n] * (1 - a) + frames[i1][n] * a
            balls[n].roll(by: p - pb.prev[n])
            pb.prev[n] = p
            balls[n].position = scenePoint(p)
        }
        while pb.nextEvent < pb.outcome.events.count, pb.outcome.events[pb.nextEvent].t <= t {
            handle(pb.outcome.events[pb.nextEvent], before: pb.before)
            pb.nextEvent += 1
        }
        playback = pb
        if pb.t >= last { finish(pb) }
    }

    /// Ball-on-ball = a clack (louder the faster), cushion = a soft thud; throttled so a break never clatters.
    private func playEventSound(_ e: EightBallEvent) {
        switch e.kind {
        case .pocket:
            break   // pocketBall
        case .ball:
            guard e.speed > 0.3, e.t - lastSoundT > 0.03 else { return }
            lastSoundT = e.t
            let k = Float(min(1, e.speed / 4))
            playSound(.chipClink, volume: 0.25 + 0.75 * k, pitch: 0.82)
            playSound(.tap, volume: 0.3 + 0.6 * k, pitch: 1.5)
        case .cushion:
            guard e.speed > 0.8, e.t - lastSoundT > 0.05 else { return }
            lastSoundT = e.t
            playSound(.bonk, volume: 0.2 + 0.4 * Float(min(1, e.speed / 4)), pitch: 0.62)
        }
    }

    private func handle(_ e: EightBallEvent, before: R.State) {
        playEventSound(e)
        switch e.kind {
        case .pocket:
            pocketBall(e.a, pocket: e.b, before: before)
        case .ball:
            if e.speed > 0.5 && e.t - lastClickT > 0.06 {
                lastClickT = e.t
                haptic(e.speed > 2.5 ? .medium : .light)
            }
            if e.speed > 1.6 {
                let pa = balls[e.a].position, pb = balls[e.b].position
                flash(at: CGPoint(x: (pa.x + pb.x) / 2, y: (pa.y + pb.y) / 2),
                      size: ballD * (1.1 + CGFloat(min(e.speed, 6)) * 0.15), alpha: min(0.4, CGFloat(e.speed) * 0.08))
            }
        case .cushion:
            if e.speed > 1.4 && e.t - lastClickT > 0.08 {
                lastClickT = e.t
                haptic(.soft)
            }
        }
    }

    private func pocketBall(_ n: Int, pocket k: Int, before: R.State) {
        dropped.insert(n)
        let b = balls[n]
        let hole = scenePoint(Art.holes[k].0)
        let dur = 0.16
        b.shadow.run(.fadeOut(withDuration: 0.08))
        b.sprite.run(.sequence([.group([.move(to: hole, duration: dur), .scale(to: 0.62, duration: dur)]),
                                .fadeOut(withDuration: 0.1)]))
        haptic(n == 8 ? .heavy : .medium)
        let mine: Bool = {
            if n == 0 { return false }
            if n == 8 { return true }
            let g = before.group[before.turn]
            return g == 0 || R.inGroup(n, g)
        }()
        let color: UIColor = n == 0 ? D.rose : (n == 8 ? D.gold : EightBallArt.color(n).shade(0.15))
        burst(at: hole, color: color, big: n == 8 || mine)
        // The drop: a hollow thunk in the pocket, + a bright blip for one of mine, the soft "buh" for a scratch.
        playSound(.bonk, volume: 0.9, pitch: 0.5)
        if n == 0 {
            playSound(.wrong, volume: 0.6)
        } else if mine && n != 8 {
            run(.wait(forDuration: 0.1)) { [weak self] in self?.playSound(.select, volume: 0.6) }
        }
        if n != 0 {
            let icon = SKSpriteNode(texture: Art.trayBall(n, diameter: 18))
            icon.size = CGSize(width: 18, height: 18)
            let inward = T.pocketAxis[k] * -1
            icon.position = CGPoint(x: hole.x + CGFloat(inward.x) * 32, y: hole.y + CGFloat(inward.y) * 32)
            icon.zPosition = 2
            icon.alpha = 0
            icon.setScale(0.6)
            fxLayer.addChild(icon)
            let rise = SKAction.moveBy(x: 0, y: 12, duration: 0.9)
            rise.timingMode = .easeOut
            icon.run(.sequence([.group([.fadeIn(withDuration: 0.15), Motion.springScale(to: 1, duration: 0.45, damping: 0.6)]),
                                .group([rise, .sequence([.wait(forDuration: 0.4), .fadeOut(withDuration: 0.5)])]),
                                .removeFromParent()]))
        }
    }

    private func finish(_ pb: Playback) {
        playback = nil
        guideState = nil
        let after = pb.after
        for (n, b) in balls.enumerated() {
            let target = scenePoint(after.pos[n])
            if after.on[n] {
                if dropped.contains(n) || !b.isVisible {
                    // Back on the table (8 re-spotted on the break, cue ball after a scratch).
                    b.sprite.removeAllActions()
                    b.isVisible = true
                    b.position = target
                    b.sprite.alpha = 0
                    b.sprite.setScale(1.6)
                    b.shadow.alpha = 0
                    b.sprite.run(.sequence([.wait(forDuration: 0.25), .group([.fadeIn(withDuration: 0.2), .scale(to: 1, duration: 0.25)])]))
                    b.shadow.run(.sequence([.wait(forDuration: 0.35), .fadeIn(withDuration: 0.2)]))
                } else {
                    b.position = target
                }
            } else if !dropped.contains(n) {
                b.isVisible = false
            }
        }
        dropped.removeAll()
        callMark.removeAllChildren(); callMarkShown = nil
        callMark.alpha = 1
        placement = nil
        pull = 0
        cuePull = 0
        updateTrays(after)
        showRecap(after)
        refreshControls()
        let done = pb.completion
        run(.wait(forDuration: 0.2)) { done() }
    }

    // MARK: Feedback

    private func showRecap(_ s: R.State) {
        guard let r = s.last else { return }
        // Small, calm glass pills: (text, status dot, font size).
        var pills: [(String, UIColor, CGFloat)] = []
        if let foul = r.foul { pills.append(("Foul · \(foul)", D.rose, 15)) }
        if let note = r.note {
            let good = note == "8 ball sunk!" || note == "Solids!" || note == "Stripes!" || note == "8 re-spotted"
            let text = note.hasSuffix("!") && note != "8 ball sunk!" ? String(note.dropLast()) : note
            pills.append((text, good ? (note == "8 ball sunk!" ? D.gold : D.mint) : D.rose, note == "8 ball sunk!" ? 18 : 15))
        } else if r.foul == nil && r.continued && !r.potted.isEmpty {
            let words = ["Nice shot", "Clean pot", "Smooth", "Lovely"]
            let text = r.potted.count >= 3 ? "Triple" : (r.potted.count == 2 ? "Double" : words[s.shots % words.count])
            pills.append((text, D.mint, 15))
        }
        if r.foul != nil, s.result == nil, s.bih != 0 {
            let name = s.turn < playerNames.count ? playerNames[s.turn] : "Opponent"
            pills.append(("Ball in hand · \(name)", color(for: s.turn), 12))
        }
        var y = tableCenter.y + tableSize.height * 0.06
        for (i, p) in pills.enumerated() {
            popup(p.0, color: p.1, size: p.2, at: CGPoint(x: tableCenter.x, y: y), delay: Double(i) * 0.1)
            y -= p.2 * 2.6
        }
        if r.note == "8 ball sunk!" { celebrate() }
    }

    /// A small glass pill that springs in, rests, then drifts up and fades (DESIGN §5 entrances / exits).
    private func popup(_ text: String, color: UIColor, size: CGFloat, at p: CGPoint, delay: Double) {
        let tex = Art.pill(text, fontSize: size, dot: color, strong: true)
        let n = SKSpriteNode(texture: tex)
        n.size = tex.size()
        n.position = CGPoint(x: p.x, y: p.y - 10)
        n.setScale(0.94)
        n.alpha = 0
        popupLayer.addChild(n)
        let rise = SKAction.moveBy(x: 0, y: 10, duration: 0.5)
        rise.timingMode = .easeOut
        let exitRise = SKAction.moveBy(x: 0, y: 8, duration: 0.3)
        exitRise.timingMode = .easeIn
        n.run(.sequence([.wait(forDuration: delay),
                         .group([.fadeIn(withDuration: 0.2), rise, Motion.springScale(to: 1, duration: 0.5, damping: 0.7)]),
                         .wait(forDuration: 1.4),
                         .group([exitRise, .fadeOut(withDuration: 0.3), .scale(to: 0.98, duration: 0.3)]), .removeFromParent()]))
    }

    private func flashReplayTag() {
        let tex = Art.pill("Replay", fontSize: 11, dot: D.sky)
        let n = SKSpriteNode(texture: tex)
        n.size = tex.size()
        n.position = hintNode.position     // the hint row is empty while a shot plays
        n.alpha = 0
        popupLayer.addChild(n)
        n.run(.sequence([.fadeIn(withDuration: 0.25), .wait(forDuration: 1.6), .fadeOut(withDuration: 0.4), .removeFromParent()]))
    }

    /// Pocket moment: a thin ring opening up + a few small dots (palette colors).
    private func burst(at p: CGPoint, color: UIColor, big: Bool) {
        let ring = SKSpriteNode(texture: Art.ring(diameter: 40, color: color.withAlphaComponent(0.9), width: 1.5, key: "burst"))
        ring.size = CGSize(width: 48, height: 48)
        ring.position = p
        ring.setScale(0.35)
        fxLayer.addChild(ring)
        let grow = SKAction.scale(to: big ? 1.25 : 0.95, duration: 0.45)
        grow.timingMode = .easeOut
        ring.run(.sequence([.group([grow, .fadeOut(withDuration: 0.45)]), .removeFromParent()]))
        Motion.burst(at: p, in: fxLayer, colors: [color, D.glow], count: big ? 14 : 8, radius: big ? 34 : 24,
                     dotSize: 2.2, zPosition: 1)
    }

    private func flash(at p: CGPoint, size: CGFloat, alpha: CGFloat) {
        let s = SKSpriteNode(texture: Art.spark)
        s.size = CGSize(width: size, height: size)
        s.position = p
        s.alpha = alpha
        s.blendMode = .add
        fxLayer.addChild(s)
        s.run(.sequence([.group([.scale(to: 1.4, duration: 0.18), .fadeOut(withDuration: 0.18)]), .removeFromParent()]))
    }

    private func shake(amount: CGFloat) {
        world.removeAction(forKey: "shake")
        world.position = tableCenter
        var seq: [SKAction] = []
        for i in 0..<6 {
            let k = amount * CGFloat(6 - i) / 6
            seq.append(.move(to: CGPoint(x: tableCenter.x + CGFloat.random(in: -k...k), y: tableCenter.y + CGFloat.random(in: -k...k)),
                             duration: 0.03))
        }
        seq.append(.move(to: tableCenter, duration: 0.04))
        world.run(.sequence(seq), withKey: "shake")
    }

    /// Win moment: a soft glow over the table and two small palette bursts (no confetti storm).
    private func celebrate() {
        let glow = SKSpriteNode(texture: Art.glow(diameter: 200, color: D.glow, key: "win"))
        glow.size = CGSize(width: tableSize.width * 1.2, height: tableSize.width * 1.2)
        glow.position = CGPoint(x: tableCenter.x, y: tableCenter.y + tableSize.height * 0.06)
        glow.alpha = 0
        glow.zPosition = -2
        popupLayer.addChild(glow)
        glow.run(.sequence([.fadeAlpha(to: 0.45, duration: 0.4), .wait(forDuration: 0.6), .fadeOut(withDuration: 1.2), .removeFromParent()]))
        let colors = [D.gold, D.mint, D.glow, D.sky, D.coral]
        Motion.burst(at: CGPoint(x: tableCenter.x, y: tableCenter.y + tableSize.height * 0.06), in: popupLayer, colors: colors,
                     count: 36, radius: tableSize.width * 0.42, dotSize: 3.2, zPosition: -1)
        run(.wait(forDuration: 0.25)) { [weak self] in
            guard let self else { return }
            Motion.burst(at: CGPoint(x: self.tableCenter.x, y: self.tableCenter.y + self.tableSize.height * 0.06), in: self.popupLayer,
                         colors: colors, count: 24, radius: self.tableSize.width * 0.28, dotSize: 2.4, zPosition: -1)
        }
    }

    /// Ease-in-out version of an action (calm idle pulses).
    private static func eased(_ a: SKAction) -> SKAction {
        a.timingMode = .easeInEaseOut
        return a
    }

    private static let cueShadowAlpha: CGFloat = 0.2

    /// Small uppercase tracked SF Pro label for the control column.
    private func setTitle(_ l: SKLabelNode, _ text: String, color: UIColor? = nil) {
        l.attributedText = Theme.label(text, size: 9, color: color ?? UIColor(white: 1, alpha: 0.62))
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard activeTouch == nil, let t = touches.first else { return }
        activeTouch = t
        touchBegan(at: t.location(in: self), time: t.timestamp)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t) else { return }
        touchMoved(to: t.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t) else { return }
        activeTouch = nil
        touchEnded(at: t.location(in: self), time: t.timestamp)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = activeTouch, touches.contains(t) else { return }
        activeTouch = nil
        // A cancelled touch (e.g. the system took the gesture) never fires a shot and never loses the aim:
        // power drops back to zero, an unfinished ball-in-hand drag snaps back to the last legal spot.
        switch drag {
        case .power?:
            pull = 0; cuePull = 0
        case .place?:
            if !placementOK { placement = lastGoodPlacement; placementOK = true }
        default:
            break
        }
        drag = nil
        refreshControls()
    }

    /// Scene-coordinate input (real touches and the DEBUG demo script both come through here).
    private func touchBegan(at p: CGPoint, time: TimeInterval) {
        guard controlsActive, let s = shownState else { return }
        let onEight = R.isOnEight(s.turn, s)
        if columnRect.insetBy(dx: -14, dy: -10).contains(p) {
            if p.y < spinRect.maxY + 12 {
                drag = .spin
                setSpin(at: p)
            } else if p.y < wheelRect.maxY + 14 {
                drag = .wheel(lastY: p.y)
            } else if onEight && calledPocket == nil {
                nudgePocketMarks()
            } else {
                drag = .power(startY: p.y)
                selection.prepare()
                lastTick = 0
                layoutPower()
            }
            return
        }
        let w = convert(p, to: world)
        if s.bih != 0 {
            let c = scenePoint(cuePosition)
            if hypot(w.x - c.x, w.y - c.y) < max(30, ballD * 2) {
                drag = .place(offset: CGPoint(x: c.x - w.x, y: c.y - w.y))
                lastGoodPlacement = placement
                refreshControls()
                return
            }
        }
        if onEight {
            for k in 0..<6 {
                let h = scenePoint(Art.holes[k].0)
                if hypot(w.x - h.x, w.y - h.y) < max(28, CGFloat(0.1) * scale) {
                    drag = .pocket(k)
                    return
                }
            }
        }
        drag = .aim(last: w, start: w, time: time, moved: false)
    }

    private func touchMoved(to p: CGPoint) {
        guard let d = drag, controlsActive, let s = shownState else { return }
        switch d {
        case .power(let startY):
            let travel = powerTravel
            pull = max(0, min(1, (startY - p.y) / travel))
            cuePull = pull
            let tick = Int(pull * 20)
            if tick != lastTick { lastTick = tick; aimTick() }
            layoutCue()
            layoutPower()
        case .spin:
            setSpin(at: p)
        case .wheel(let lastY):
            let dy = p.y - lastY
            aimAngle += Double(dy) * 0.0012
            wheelPhase += dy
            drag = .wheel(lastY: p.y)
            let tick = Int(floor(wheelPhase / 8))
            if tick != lastTick { lastTick = tick; aimTick() }
            layoutWheel()
            layoutCue()
            updateGuide(visible: true)
        case .place(let off):
            let w = convert(p, to: world)
            var v = tablePoint(CGPoint(x: w.x + off.x, y: w.y + off.y))
            let R0 = T.ballRadius
            v = Vec2(min(max(v.x, R0), T.width - R0), min(max(v.y, R0), T.length - R0))
            setPlacement(v, in: s)
        case .aim(let last, let start, let time, var moved):
            let w = convert(p, to: world)
            if hypot(w.x - start.x, w.y - start.y) > 6 { moved = true }
            let c = scenePoint(cuePosition)
            let v0 = CGPoint(x: last.x - c.x, y: last.y - c.y), v1 = CGPoint(x: w.x - c.x, y: w.y - c.y)
            if moved && hypot(v0.x, v0.y) > 18 && hypot(v1.x, v1.y) > 18 {
                let da = atan2(v0.x * v1.y - v0.y * v1.x, v0.x * v1.x + v0.y * v1.y)
                aimAngle += Double(da) * 0.5
                layoutCue()
                updateGuide(visible: true)
            }
            drag = .aim(last: w, start: start, time: time, moved: moved)
        case .pocket:
            break
        }
    }

    private func touchEnded(at p: CGPoint, time: TimeInterval) {
        guard let d = drag else { return }
        drag = nil
        guard controlsActive, let s = shownState else { return }
        switch d {
        case .power:
            if pull < 0.03 {
                pull = 0
                cuePull = 0
                refreshControls()
            } else {
                shoot(s)
            }
        case .place:
            if !placementOK {
                placement = lastGoodPlacement
                placementOK = true
                haptic(.rigid)
                balls[0].sprite.run(.sequence([.scale(to: 1.3, duration: 0.08), .scale(to: 1, duration: 0.12)]))
            }
            refreshControls()
        case .aim(_, let start, let t0, let moved):
            if !moved && time - t0 < 0.4 {
                let dv = tablePoint(start) - cuePosition
                if dv.length > T.ballRadius * 1.5 {
                    aimAngle = atan2(dv.y, dv.x)
                    aimTick()
                }
            }
            refreshControls()
        case .pocket(let k):
            calledPocket = k
            haptic(.medium)
            playSound(.select)
            refreshControls()
        case .wheel, .spin:
            refreshControls()
        }
    }

    private func setPlacement(_ v: Vec2, in s: R.State) {
        // Check the exact (quantized) spot the move will carry.
        let q = Vec2(Fixed.dq(Fixed.q(v.x, 10_000), 10_000), Fixed.dq(Fixed.q(v.y, 10_000), 10_000))
        placement = q
        let ok = R.canPlaceCue(at: q, in: s)
        if ok != placementOK { placementOK = ok; if !ok { aimTick() } }
        if ok { lastGoodPlacement = q }
        refreshControls()
    }

    private func nudgePocketMarks() {
        haptic(.rigid)
        for m in pocketMarks where !m.isHidden {
            m.run(.sequence([.scale(to: 1.5, duration: 0.1), .scale(to: 1, duration: 0.15)]))
        }
        popup("Call a pocket first", color: D.gold, size: 14, at: tableCenter, delay: 0)
    }

    private func shoot(_ s: R.State) {
        let m = currentMove(s)
        if case .illegal(let why) = R.validate(m, by: s.turn, in: s) {
            popup(why.prefix(1).uppercased() + why.dropFirst(), color: D.rose, size: 14, at: tableCenter, delay: 0)
            pull = 0; cuePull = 0
            refreshControls()
            return
        }
        shooting = true
        #if DEBUG
        if UserDefaults.standard.string(forKey: "eight-ballDemo") != nil { NSLog("EIGHTBALL-DEMO submit %@", "\(m)") }
        #endif
        submit(m)
        if playback == nil && !striking {
            // The host didn't take it (not our turn any more): put the cue back.
            shooting = false
            pull = 0; cuePull = 0
            refreshControls()
        }
    }

    // MARK: DEBUG demo (verify input paths without real touches)

    private var demoTimer: Double? = nil
    private var demoScript: [(Double, () -> Void)] = []

    #if DEBUG
    /// `-eight-ballDemo aim`    freeze mid-aim: guide + cue pulled back to 60 %
    /// `-eight-ballDemo shoot`  scripted drag-aim + power pull + release through the touch code path
    /// `-eight-ballDemo place`  ball in hand: drag the cue ball over the head string (illegal tint), freeze
    /// `-eight-ballDemo replay` plays a bot break through the replay animation path (windup + guide), visual only
    /// `-eight-ballDemo eight`  local "on the 8" view (visual only): pocket markers, then a scripted pocket tap
    /// `-eight-ballDemo popups` the recap pills (foul + ball in hand, then a pot, then the win moment), visual only;
    ///                          `-eight-ballPopup N` freezes on step N (0 foul, 1 pot, 2 win) for a screenshot
    private func runDemoIfRequested() {
        guard let mode = UserDefaults.standard.string(forKey: "eight-ballDemo"), let s = shownState else { return }
        let col = CGPoint(x: powerRect.midX, y: powerRect.maxY - 10)
        func scene(_ v: Vec2) -> CGPoint { convert(scenePoint(v), from: world) }
        let travel = powerTravel
        demoScript = []
        switch mode {
        case "aim":
            demoScript = [(0.6, { [weak self] in
                guard let self else { return }
                self.aimAngle += 0.04
                self.touchBegan(at: col, time: 0)
                self.touchMoved(to: CGPoint(x: col.x, y: col.y - travel * 0.6))
            })]
        case "shoot":
            let c = s.pos[0]
            let a = scene(c + Vec2(0.25, 0.5)), b = scene(c + Vec2(0.17, 0.54))
            demoScript = [
                (0.6, { [weak self] in self?.touchBegan(at: a, time: 0) }),
                (0.1, { [weak self] in self?.touchMoved(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)) }),
                (0.1, { [weak self] in self?.touchMoved(to: b) }),
                (0.1, { [weak self] in self?.touchEnded(at: b, time: 1) }),
                // Spin: touch the lower half of the spin ball (draw), drag a bit lower, release.
                (0.2, { [weak self] in
                    guard let self else { return }
                    self.touchBegan(at: CGPoint(x: self.spinRect.midX, y: self.spinRect.midY - 6), time: 1.5)
                }),
                (0.05, { [weak self] in
                    guard let self else { return }
                    self.touchMoved(to: CGPoint(x: self.spinRect.midX, y: self.spinRect.midY - 9))
                }),
                (0.05, { [weak self] in
                    guard let self else { return }
                    self.touchEnded(at: CGPoint(x: self.spinRect.midX, y: self.spinRect.midY - 9), time: 1.6)
                }),
                (0.4, { [weak self] in self?.touchBegan(at: col, time: 2) }),
            ]
            for i in 1...10 {
                demoScript.append((0.06, { [weak self] in
                    self?.touchMoved(to: CGPoint(x: col.x, y: col.y - travel * 0.085 * CGFloat(i)))
                }))
            }
            demoScript.append((0.5, { [weak self] in self?.touchEnded(at: col, time: 3) }))
        case "place":
            let c = scene(s.pos[0])
            let target = scene(Vec2(T.width * 0.62, T.headString + 0.12))
            demoScript = [(0.6, { [weak self] in self?.touchBegan(at: c, time: 0) })]
            for i in 1...8 {
                let k = CGFloat(i) / 8
                demoScript.append((0.05, { [weak self] in
                    self?.touchMoved(to: CGPoint(x: c.x + (target.x - c.x) * k, y: c.y + (target.y - c.y) * k))
                }))
            }
        case "replay":
            // Plays a bot break through the replay path (the Lab shares one store, so real replays are skipped there).
            demoScript = [(0.8, { [weak self] in
                guard let self else { return }
                var rng = SeededRandom(seed: s.seed, stream: 77)
                let m = R.botMove(for: s.turn, in: s, rng: &rng)
                let after = R.apply(m, by: s.turn, to: s)
                self.setInputEnabled(false)
                self.animate(m, by: s.turn, from: s, to: after, isReplay: true) {}
            })]
        case "popups":
            let freeze = UserDefaults.standard.object(forKey: "eight-ballPopup") as? Int
                ?? Int(UserDefaults.standard.string(forKey: "eight-ballPopup") ?? "")
            let steps: [() -> Void] = [
                { [weak self] in
                    guard let self else { return }
                    self.popup("Foul · Scratch", color: D.rose, size: 15, at: CGPoint(x: self.tableCenter.x, y: self.tableCenter.y + self.tableSize.height * 0.06), delay: 0)
                    self.popup("Ball in hand · \(self.playerNames.last ?? "Friend")", color: self.color(for: 1), size: 12,
                               at: CGPoint(x: self.tableCenter.x, y: self.tableCenter.y + self.tableSize.height * 0.06 - 39), delay: 0.1)
                },
                { [weak self] in
                    guard let self else { return }
                    self.popup("Nice shot", color: D.mint, size: 15, at: CGPoint(x: self.tableCenter.x, y: self.tableCenter.y + self.tableSize.height * 0.06), delay: 0)
                },
                { [weak self] in
                    guard let self else { return }
                    self.popup("8 ball sunk!", color: D.gold, size: 18, at: CGPoint(x: self.tableCenter.x, y: self.tableCenter.y + self.tableSize.height * 0.06), delay: 0)
                    self.celebrate()
                },
            ]
            if let f = freeze, steps.indices.contains(f) {
                popupLayer.speed = 1
                demoScript = [(0.8, steps[f]), (0.45, { [weak self] in self?.popupLayer.speed = 0 })]
            } else {
                demoScript = steps.map { (1.2, $0) }
            }
        case "eight":
            var v = s
            v.isBreak = false
            v.bih = 0
            v.turn = localSeat ?? 0
            v.group = v.turn == 0 ? [1, 2] : [2, 1]
            let keep: Set<Int> = v.turn == 0 ? [8, 11, 14] : [8, 3, 5]
            for b in 1..<T.ballCount { v.on[b] = keep.contains(b) }
            v.pos[8] = Vec2(0.9, 2.1)
            v.pos[0] = Vec2(0.55, 1.5)
            shownState = v
            show(v)
            aimAngle = atan2(v.pos[8].y - v.pos[0].y, v.pos[8].x - v.pos[0].x)
            refreshControls()
            let pocket = scene(Art.holes[5].0)
            demoScript = [(1.2, { [weak self] in self?.touchBegan(at: pocket, time: 0) }),
                          (0.1, { [weak self] in self?.touchEnded(at: pocket, time: 0.1) })]
        default:
            break
        }
        demoTimer = demoScript.isEmpty ? nil : 0
    }

    private func demoTick(_ dt: Double) {
        guard var t = demoTimer, !demoScript.isEmpty else { return }
        t += dt
        if t >= demoScript[0].0 {
            let step = demoScript.removeFirst()
            t = 0
            step.1()
        }
        demoTimer = demoScript.isEmpty ? nil : t
    }
    #endif
}
