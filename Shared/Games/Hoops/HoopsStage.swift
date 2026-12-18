import SpriteKit

/// Hoops stage: arena view from behind the shooter, flick input, and playback of the deterministic shot.
///
/// The ball flight is NEVER simulated here with frame-time physics: `animate` re-runs `HoopsPhysics.simulate`
/// (the exact function `HoopsRules.apply` uses) and plays the recorded 120 Hz frames back in real time.
/// Everything else (net ripple, particles, popups, camera shake) is cosmetic.
final class HoopsStage: GameStage<HoopsRules> {
    typealias R = HoopsRules
    typealias P = HoopsPhysics

    private enum Z {
        static let background: CGFloat = -100, rail: CGFloat = -90, shadow: CGFloat = -60, stanchion: CGFloat = 9
        static let ballBehindBoard: CGFloat = 5, board: CGFloat = 10, boardFlash: CGFloat = 10.5
        static let ballBehindRim: CGFloat = 11, backRim: CGFloat = 12, backNet: CGFloat = 13, ballMid: CGFloat = 20
        static let frontNet: CGFloat = 28, frontRim: CGFloat = 30, ballFront: CGFloat = 40, fx: CGFloat = 50, ui: CGFloat = 70
    }

    // MARK: Nodes

    private let world = SKNode()
    private let background = SKSpriteNode()
    private let rail = SKSpriteNode()
    private let stanchion = SKSpriteNode()
    private let board = SKSpriteNode()
    private let boardFlash = SKSpriteNode()
    private let backRim = SKSpriteNode()
    private let frontRim = SKSpriteNode()
    private let backNet = SKShapeNode()
    private let frontNet = SKShapeNode()
    private let restBall = SKSpriteNode()
    private let restGlow = SKSpriteNode()
    private let fxLayer = SKNode()
    private let ui = SKNode()
    private let tray = SKSpriteNode()
    private var pips: [SKSpriteNode] = []
    private let hint = SKNode()
    private let hintLabel = SKSpriteNode()
    private var chevrons: [SKSpriteNode] = []
    private let banner = SKNode()
    private let trail = SKShapeNode()

    private var cam = HoopsCamera()
    private var layoutKey = ""
    private var ballFrames: [SKTexture] = []
    private var stanchionBase = CGPoint.zero, boardBase = CGPoint.zero, rimBase = CGPoint.zero

    // MARK: Hoop + idle state

    /// Motion of the ball that is (or will be) on the rack.
    private var motion: HoopsHoopMotion = .still
    /// 60 Hz ticks since the current ball became ready (counts only while ready).
    private var idleTicks: Double = 0
    private var hoopX: Double = 0
    private var lastHoopX: Double = 0
    private var hoopVX: Double = 0
    private var ease: (from: Double, elapsed: Double, duration: Double)?
    private var ballReady = false
    private var readyIn: Double = 0
    private var clock: Double = 0
    private var lastUpdate: TimeInterval?
    /// Key of the turn/ball the rack currently shows (nil = showing a finished turn's summary).
    private var rackKey: String?
    private var bannerKeys: Set<String> = []
    private var pendingPips: (results: [Int], total: Int, index: Int)?

    // Net + rim dynamics (cosmetic).
    private var rippleTime: Double = 10
    private var rippleAmp: Double = 0
    private var netSwayX: Double = 0
    private var netSwayV: Double = 0
    private var rimShake: CGFloat = 0
    private var rimShakeTime: Double = 0

    // MARK: Shots in the air

    private final class Flight {
        let shot: HoopsShot
        let ball = SKSpriteNode()
        let shadow = SKSpriteNode()
        var elapsed = 0.0
        var rate = 1.0
        var nextEvent = 0
        let decision: Double
        let completeAt: Double
        var decided = false
        var completion: (() -> Void)?
        var ownsHoop = true
        var launchOffset = CGPoint.zero
        var onFire = false
        var spin = 0.0
        var spinRate = -14.0
        var isReplay = false
        var fading = false
        var lastPos = Vec3.zero
        init(shot: HoopsShot, decision: Double, completeAt: Double) {
            self.shot = shot
            self.decision = decision
            self.completeAt = completeAt
        }
        var duration: Double { Double(max(0, shot.frames.count - 1)) / P.frameRate }
    }
    private var flights: [Flight] = []
    private var activeFlight: Flight? { flights.first { $0.completion != nil } }

    /// Replay / bot shots: show the hoop gliding to the release tick (and the friend's flick) first.
    private struct Preroll {
        var from: Double
        var t0: Double, t1: Double
        var elapsed = 0.0
        let easeTime = 0.25
        var move: R.Move
        var ghostShown = false
        var start: () -> Void
        var total: Double { easeTime + (t1 - t0) + 0.3 }
    }
    private var preroll: Preroll?

    // MARK: Input

    private struct Swipe {
        var down: CGPoint
        var points: [CGPoint]
    }
    private var swipe: Swipe?
    private var dragOffset = CGPoint.zero
    /// True while `submit` runs for a flick made on this stage (the host animates synchronously inside it).
    private var submittingOwnFlick = false

    #if DEBUG
    private var demoDone = false
    private var demoPending = false
    private var debugRate: Double { let v = UserDefaults.standard.double(forKey: "hoopsSlow"); return v > 0 ? v : 1 }
    private var debugFreeze: Double? {
        UserDefaults.standard.object(forKey: "hoopsFreeze") == nil ? nil : UserDefaults.standard.double(forKey: "hoopsFreeze")
    }
    #endif

    // MARK: Setup

    override func setUp() {
        backgroundColor = Theme.Dusk.skyTop
        addChild(world)
        world.addChild(background)
        background.zPosition = Z.background
        background.anchorPoint = .zero
        for (node, z) in [(rail, Z.rail), (stanchion, Z.stanchion), (board, Z.board), (backRim, Z.backRim), (frontRim, Z.frontRim)] {
            node.zPosition = z
            world.addChild(node)
        }
        boardFlash.zPosition = Z.boardFlash
        boardFlash.alpha = 0
        boardFlash.blendMode = .add
        world.addChild(boardFlash)
        for (net, z) in [(backNet, Z.backNet), (frontNet, Z.frontNet)] {
            net.zPosition = z
            net.strokeColor = UIColor(white: 1, alpha: z == Z.backNet ? 0.42 : 0.9)
            net.lineCap = .round
            net.lineJoin = .round
            net.isAntialiased = true
            world.addChild(net)
        }
        ballFrames = HoopsArt.ballFrames()
        restGlow.texture = HoopsArt.glow()
        restGlow.color = Theme.Dusk.glow
        restGlow.colorBlendFactor = 1
        restGlow.blendMode = .add
        restGlow.zPosition = Z.ballFront - 1
        restGlow.alpha = 0
        world.addChild(restGlow)
        restBall.texture = ballFrames[0]
        restBall.zPosition = Z.ballFront
        world.addChild(restBall)
        fxLayer.zPosition = Z.fx
        world.addChild(fxLayer)
        trail.strokeColor = UIColor(white: 1, alpha: 0.28)
        trail.lineWidth = 4
        trail.lineCap = .round
        trail.lineJoin = .round
        trail.zPosition = Z.ballFront - 2
        world.addChild(trail)

        ui.zPosition = Z.ui
        addChild(ui)
        ui.addChild(tray)
        for i in 0..<5 {
            let p = SKSpriteNode(texture: HoopsArt.pip(.empty))
            p.size = CGSize(width: HoopsArt.pipSide, height: HoopsArt.pipSide)
            p.zPosition = 1
            p.name = "pip\(i)"
            pips.append(p)
            ui.addChild(p)
        }
        hint.zPosition = 2
        ui.addChild(hint)
        for i in 0..<3 {
            let c = SKSpriteNode(texture: HoopsArt.chevron())
            c.size = CGSize(width: 24, height: 13)
            c.alpha = 0
            chevrons.append(c)
            hint.addChild(c)
            c.name = "chev\(i)"
        }
        let hintTex = HoopsArt.text("FLICK UP TO SHOOT", font: Theme.pro(12, .semibold), color: UIColor(white: 1, alpha: 0.72), kern: 1.7)
        hintLabel.texture = hintTex
        hintLabel.size = hintTex.size()
        hint.addChild(hintLabel)
        hint.alpha = 0
        banner.zPosition = 5
        ui.addChild(banner)
    }

    /// The play area the layout uses (DEBUG: `-hoopsArea 375x503` simulates a smaller screen / the iMessage
    /// expanded view inside the current one, anchored at the bottom).
    private var area: CGRect {
        #if DEBUG
        if let spec = UserDefaults.standard.string(forKey: "hoopsArea") {
            let parts = spec.split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 {
                let w = min(playArea.width, CGFloat(parts[0])), h = min(playArea.height, CGFloat(parts[1]))
                return CGRect(x: playArea.midX - w / 2, y: playArea.minY, width: w, height: h)
            }
        }
        #endif
        return playArea
    }

    /// Pip tray geometry (bottom of the play area).
    private static let trayHeight: CGFloat = 38, pipSpacing: CGFloat = 28
    private var trayY: CGFloat { area.minY + 24 }

    override func layoutStage() {
        let area = self.area
        // The resting ball must clear the pip tray (matters on short screens: iPhone SE, iMessage expanded).
        cam = HoopsCamera.fit(area, ballClearance: trayY - area.minY + Self.trayHeight / 2 + 6)
        layoutKey = "\(Int(size.width))x\(Int(size.height))-\(Int(area.minX))-\(Int(area.minY))-\(Int(area.width))x\(Int(area.height))"
        background.texture = HoopsArt.background(size: size, cam: cam, key: layoutKey)
        background.size = size
        background.position = .zero

        let sb = HoopsArt.supportBox(cam).integral
        stanchion.texture = HoopsArt.support(cam, key: layoutKey)
        stanchion.size = sb.size
        stanchionBase = CGPoint(x: sb.midX, y: sb.midY)
        let bb = HoopsArt.boardRect(cam).insetBy(dx: -10, dy: -10).integral
        board.texture = HoopsArt.board(cam, key: layoutKey)
        board.size = bb.size
        boardBase = CGPoint(x: bb.midX, y: bb.midY)
        boardFlash.texture = HoopsArt.glow()
        boardFlash.size = CGSize(width: bb.width * 0.9, height: bb.height * 1.1)
        let rb = HoopsArt.rimBox(cam).integral
        backRim.texture = HoopsArt.rimHalf(front: false, cam: cam, key: layoutKey)
        frontRim.texture = HoopsArt.rimHalf(front: true, cam: cam, key: layoutKey)
        backRim.size = rb.size
        frontRim.size = rb.size
        rimBase = CGPoint(x: rb.midX, y: rb.midY)
        let railBox = HoopsArt.railBox(cam).integral
        rail.texture = HoopsArt.rail(cam, key: layoutKey)
        rail.size = railBox.size
        rail.position = CGPoint(x: railBox.midX, y: railBox.midY)
        let netW = max(0.8, cam.scale(P.rimZ) * 0.0075)
        backNet.lineWidth = netW
        frontNet.lineWidth = netW * 1.2
        restingNetX = nil

        // Rack: pip tray at the bottom of the play area.
        tray.position = CGPoint(x: area.midX, y: trayY)
        layoutPips(count: max(1, pips.filter { !$0.isHidden }.count))
        let rest = restPoint
        for (i, c) in chevrons.enumerated() { c.position = CGPoint(x: 0, y: 18 + CGFloat(i) * 12) }
        hint.position = CGPoint(x: rest.x, y: rest.y + restSize * 0.5)
        // Above the chevrons (below the ball there is only the pip tray).
        // Keep the label clear of the floor track (moving rounds) that runs behind the ball.
        let trackY = cam.flat(Vec3(0, 0, HoopsArt.poleZ)).y
        hintLabel.position = CGPoint(x: 0, y: max(18 + 2 * 12 + 22, trackY + 16 - hint.position.y))
        banner.position = CGPoint(x: area.midX, y: area.minY + area.height * 0.40)
        placeHoop(hoopX)
        placeRestBall()
    }

    private func layoutPips(count: Int) {
        let n = max(1, count)
        let size = CGSize(width: CGFloat(n) * Self.pipSpacing + 18, height: Self.trayHeight)
        if tray.size != size || tray.texture == nil {
            tray.texture = HoopsArt.glass(size, radius: size.height / 2)
            tray.size = size
        }
        for (i, p) in pips.enumerated() {
            p.position = CGPoint(x: tray.position.x + (CGFloat(i) - CGFloat(n - 1) / 2) * Self.pipSpacing, y: tray.position.y)
        }
    }

    // MARK: Projection helpers

    private var restPoint: CGPoint { cam.projectBall(P.release) }
    private var restSize: CGFloat { ballDiameter(at: P.release.z) }
    private func ballDiameter(at z: Double) -> CGFloat { cam.scale(z) * CGFloat(P.ballRadius * 2) * 1.06 }

    private func placeHoop(_ x: Double) {
        let shakeY = rimShake * CGFloat(sin(rimShakeTime * 55))
        stanchion.position = CGPoint(x: stanchionBase.x + cam.scale(HoopsArt.poleZ) * CGFloat(x), y: stanchionBase.y)
        board.position = CGPoint(x: boardBase.x + cam.scale(P.boardZ) * CGFloat(x), y: boardBase.y + shakeY * 0.3)
        boardFlash.position = board.position
        let rp = CGPoint(x: rimBase.x + cam.scale(P.rimZ) * CGFloat(x), y: rimBase.y + shakeY)
        backRim.position = rp
        frontRim.position = rp
        rebuildNet(x, shakeY: shakeY)
    }

    private func layer(for p: Vec3) -> CGFloat {
        if p.z > P.boardZ + 0.03 { return Z.ballBehindBoard }
        if p.z < P.rimZ - P.rimRadius - 0.04 { return Z.ballFront }
        if p.z > P.rimZ + P.rimRadius + 0.05 { return Z.ballBehindRim }
        return Z.ballMid
    }

    private func place(ball: SKSpriteNode, shadow: SKSpriteNode, at p: Vec3, offset: CGPoint, spin: Double) {
        let d = p.z - HoopsCamera.eyeZ
        guard d > 0.9 else { ball.isHidden = true; shadow.isHidden = true; return }
        ball.isHidden = false
        let pos = cam.projectBall(p)
        ball.position = CGPoint(x: pos.x + offset.x, y: pos.y + offset.y)
        let side = ballDiameter(at: p.z)
        ball.size = CGSize(width: side, height: side)
        ball.zPosition = layer(for: p)
        let n = ballFrames.count
        let idx = ((Int((spin / (2 * .pi) * Double(n)).rounded(.down)) % n) + n) % n
        ball.texture = ballFrames[idx]
        // Shadow on the floor.
        let floor = cam.flat(Vec3(p.x, 0, p.z))
        shadow.isHidden = floor.y < -20
        shadow.position = floor
        let h = max(0, p.y - P.ballRadius)
        let w = side * 1.15 * CGFloat(1 + h * 0.3)
        shadow.size = CGSize(width: w, height: w * 0.28)
        shadow.alpha = CGFloat(max(0.1, 0.7 - h * 0.17))
    }

    private func placeRestBall() {
        let rest = restPoint
        let bob: CGFloat = ballReady && isInputEnabled && swipe == nil ? CGFloat(sin(clock * 3.2)) * 2.5 : 0
        restBall.position = CGPoint(x: rest.x + dragOffset.x, y: rest.y + dragOffset.y + bob)
        let side = restSize
        restBall.size = CGSize(width: side, height: side)
        restGlow.position = restBall.position
        let pulse = CGFloat(1 + 0.06 * sin(clock * 4))
        restGlow.size = CGSize(width: side * 1.9 * pulse, height: side * 1.9 * pulse)
    }

    // MARK: Net (cosmetic mesh hanging from the rim)

    private func netVertex(level k: Int, index i: Int, hx: Double, ballPos: Vec3?) -> Vec3 {
        let levels = 4
        let f = Double(k) / Double(levels)
        let a = (Double(i) + 0.5 * Double(k % 2)) / 12 * 2 * .pi
        if k == 0 { return Vec3(hx + P.rimRadius * cos(a), P.rimHeight, P.rimZ + P.rimRadius * sin(a)) }
        let ripple = rippleAmp * exp(-rippleTime * 4.2)
        let stretch = 1 + 0.3 * ripple * max(0, sin(rippleTime * 13 + 0.5))
        let depthY = P.netDepth * f * stretch
        var radius = (P.rimRadius - 0.012) + (P.netBottomRadius - P.rimRadius + 0.012) * pow(f, 0.85)
        radius *= 1 - 0.12 * ripple * f * sin(rippleTime * 13)
        let twist = 0.12 * ripple * sin(rippleTime * 9) * f
        let at = a + twist
        var cx = hx + netSwayX * f * f
        var cz = P.rimZ
        let y = P.rimHeight - depthY
        if let b = ballPos {
            // The ball pushes the mesh outward where it passes.
            let dy = b.y - y
            let rr = P.ballRadius * 1.08
            if abs(dy) < rr {
                let cross = (rr * rr - dy * dy).squareRoot()
                let off = ((b.x - hx) * (b.x - hx) + (b.z - P.rimZ) * (b.z - P.rimZ)).squareRoot()
                if off < radius + 0.05 {
                    radius = max(radius, cross + off * 0.6)
                    cx += (b.x - hx) * 0.35
                    cz += (b.z - P.rimZ) * 0.35
                }
            }
        }
        return Vec3(cx + radius * cos(at), y, cz + radius * sin(at))
    }

    /// Hoop x of the last net rebuild while the net was at rest (nil = moving / not built yet).
    private var restingNetX: Double?

    private func rebuildNet(_ hx: Double, shakeY: CGFloat) {
        let near: Vec3? = flights.last.flatMap { f in
            let b = f.lastPos
            return abs(b.y - (P.rimHeight - P.netDepth / 2)) < 0.5 && abs(b.x - hx) < 0.45 && abs(b.z - P.rimZ) < 0.45 ? b : nil
        }
        // Idle frames on a still hoop: the mesh is unchanged, skip rebuilding the paths.
        let resting = near == nil && shakeY == 0 && abs(netSwayX) < 1e-4 && rippleAmp * exp(-rippleTime * 4.2) < 1e-3
        if resting, let x = restingNetX, x == hx { return }
        restingNetX = resting ? hx : nil
        let levels = 4, n = 12
        var verts: [[Vec3]] = []
        for k in 0...levels { verts.append((0..<n).map { netVertex(level: k, index: $0, hx: hx, ballPos: near) }) }
        let back = CGMutablePath(), front = CGMutablePath()
        func pt(_ v: Vec3, _ k: Int) -> CGPoint {
            let p = cam.project(v)
            return CGPoint(x: p.x, y: p.y + shakeY * CGFloat(1 - Double(k) / Double(levels) * 0.7))
        }
        for k in 0..<levels {
            for i in 0..<n {
                let a = verts[k][i]
                // Diamond mesh: each knot connects to the two knots below it.
                let j0 = k % 2 == 0 ? (i + n - 1) % n : i
                let j1 = k % 2 == 0 ? i : (i + 1) % n
                for j in [j0, j1] {
                    let b = verts[k + 1][j]
                    let path = (a.z + b.z) / 2 < P.rimZ ? front : back
                    path.move(to: pt(a, k))
                    path.addLine(to: pt(b, k + 1))
                }
            }
        }
        backNet.path = back
        frontNet.path = front
    }

    // MARK: State

    private func key(_ s: R.State) -> String { "\(s.round).\(s.shooter).\(s.ball).\(s.shots)" }

    /// Hoop motion while waiting for the next ball of `s` (a finished match parks the hoop in the middle).
    private func idleMotion(_ s: R.State) -> HoopsHoopMotion { s.result == nil ? R.hoopMotion(in: s) : .still }

    override func show(_ state: R.State) {
        preroll = nil
        for f in flights where f.completion == nil { removeFlight(f, fade: true) }
        clearBanner()
        swipe = nil
        dragOffset = .zero
        trail.path = nil
        motion = idleMotion(state)
        if activeFlight == nil {
            hoopX = motion.x(atTick: 0)
            ease = nil
        }
        rack(state, animated: false)
        placeHoop(hoopX)
    }

    /// Puts the next ball of `state` on the rack (or hides it when the match is over).
    private func rack(_ state: R.State, animated: Bool) {
        rackKey = key(state)
        motion = idleMotion(state)
        idleTicks = 0
        rail.alpha = motion.isMoving ? 1 : 0
        let total = R.balls(inRound: state.round)
        updatePips(state.turn, total: total, next: state.result == nil ? state.ball : nil)
        guard state.result == nil else {
            restBall.isHidden = true
            restGlow.alpha = 0
            ballReady = false
            updateHint()
            return
        }
        restBall.isHidden = false
        restBall.removeAllActions()
        dragOffset = .zero
        if animated {
            ballReady = false
            readyIn = 0.42
            let rest = restPoint
            let drop = area.minY - restSize - rest.y
            dragOffset = CGPoint(x: 0, y: drop)
            restBall.run(.customAction(withDuration: 0.4) { [weak self] _, t in
                guard let self else { return }
                let u = Double(min(1, t / 0.4))
                let c1 = 1.2, c3 = c1 + 1   // ease-out-back
                let e = 1 + c3 * pow(u - 1, 3) + c1 * pow(u - 1, 2)
                self.dragOffset = CGPoint(x: 0, y: drop * CGFloat(1 - e))
            })
            let target = motion.x(atTick: 0)
            if abs(target - hoopX) > 1e-4 { ease = (from: hoopX, elapsed: 0, duration: 0.42) }
        } else {
            ballReady = true
            readyIn = 0
        }
        if state.ball == 0, !bannerKeys.contains(key(state)) {
            bannerKeys.insert(key(state))
            showRoundBanner(state)
        }
        updateHint()
    }

    private func updatePips(_ results: [Int], total: Int, next: Int?, pop: Int? = nil) {
        for (i, p) in pips.enumerated() {
            p.isHidden = i >= total
            let kind: HoopsArt.Pip
            if i < results.count {
                kind = results[i] == R.swish ? .swish : (results[i] == R.make ? .make : .miss)
            } else {
                kind = i == next ? .next : .empty
            }
            p.texture = HoopsArt.pip(kind)
            if i == pop {
                p.removeAllActions()
                p.setScale(0.6)
                p.run(Motion.springScale(to: 1, duration: 0.5, damping: 0.55))
            }
        }
        layoutPips(count: total)
    }

    // MARK: Animate one shot

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        var isReplay = isReplay
        #if DEBUG
        // `-hoopsForceReplay YES`: play every move like the friend's turn (the Lab never replays on one device).
        if UserDefaults.standard.bool(forKey: "hoopsForceReplay") { isReplay = true }
        #endif
        let m = R.hoopMotion(in: before)
        let shot = P.simulate(move, motion: m, full: true)
        if rackKey != key(before) {
            // A shot from a ball we have not racked yet (e.g. the first ball of the friend's turn).
            preroll = nil
            clearBanner()
            rack(before, animated: false)
            if activeFlight == nil { hoopX = m.x(atTick: 0) }
        }
        motion = m
        let start = Double(move.t) / 60
        let launch: () -> Void = { [weak self] in
            guard let self else { completion(); return }
            self.launch(shot, move: move, before: before, after: after, isReplay: isReplay, completion: completion)
        }
        // Own live flicks launch at once (the hoop is already where `t` says, within a fraction of a tick).
        // Replays and bot/Lab moves first glide the hoop to the release tick.
        let own = submittingOwnFlick && !isReplay
        let mismatch = m.isMoving && abs(hoopX - m.x(at: start)) > 0.015
        #if DEBUG
        print("HOOPS-ANIM ball \(before.ball) t \(move.t) own \(own) replay \(isReplay) mismatch \(mismatch)")
        #endif
        if !own && (isReplay || mismatch) {
            let lead = m.isMoving ? min(start, 1.2) : 0
            preroll = Preroll(from: hoopX, t0: start - lead, t1: start, move: move, start: launch)
            ease = nil
            updateHint()
        } else {
            launch()
        }
    }

    private func launch(_ shot: HoopsShot, move: R.Move, before: R.State, after: R.State, isReplay: Bool,
                        completion: @escaping () -> Void) {
        preroll = nil
        let res = shot.made ? (shot.swish ? R.swish : R.make) : R.miss
        // When is the outcome visible? The make, or the first floor bounce of a miss.
        let decisionFrame = shot.events.first { $0.kind == .make }?.frame
            ?? shot.events.first { $0.kind == .floor }?.frame
            ?? (shot.frames.count - 1)
        let decision = Double(decisionFrame) / P.frameRate
        let end = Double(max(0, shot.frames.count - 1)) / P.frameRate
        let f = Flight(shot: shot, decision: decision, completeAt: min(decision + (shot.made ? 0.55 : 0.4), end))
        f.rate = isReplay ? 1.2 : 1
        #if DEBUG
        f.rate *= debugRate
        #endif
        f.isReplay = isReplay
        f.launchOffset = dragOffset
        var streak = 0
        for r in before.turn.reversed() { if r == R.miss { break }; streak += 1 }
        f.onFire = streak >= 2
        f.spinRate = -(9 + Double(move.sy) / 45)
        world.addChild(f.ball)
        world.addChild(f.shadow)
        f.shadow.texture = HoopsArt.shadow()
        f.shadow.zPosition = Z.shadow
        f.lastPos = P.release
        place(ball: f.ball, shadow: f.shadow, at: P.release, offset: f.launchOffset, spin: 0)
        playSound(.whoosh, volume: 0.6, pitch: 0.9)   // the throw (also on the friend's replayed shots)
        pendingPips = (before.turn + [res], R.balls(inRound: before.round), before.turn.count)
        f.completion = { [weak self, weak f] in
            guard let self else { completion(); return }
            f?.ownsHoop = false
            let turnOver = after.ball == 0 || after.result != nil
            if turnOver {
                self.rackKey = nil
                self.showTurnSummary(before.turn + [res], seat: before.shooter, total: R.balls(inRound: before.round))
                self.motion = self.idleMotion(after)
                self.idleTicks = 0
                self.rail.alpha = self.motion.isMoving ? 1 : 0
                let target = self.motion.x(atTick: 0)
                if abs(target - self.hoopX) > 1e-4 { self.ease = (from: self.hoopX, elapsed: 0, duration: 0.6) }
                self.updateHint()
            } else {
                self.rack(after, animated: true)
            }
            completion()
        }
        flights.append(f)
        restBall.isHidden = true
        restGlow.alpha = 0
        dragOffset = .zero
        trail.path = nil
        ballReady = false
        updateHint()
    }

    private func removeFlight(_ f: Flight, fade: Bool) {
        flights.removeAll { $0 === f }
        if fade {
            for n in [f.ball, f.shadow] { n.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()])) }
        } else {
            f.ball.removeFromParent()
            f.shadow.removeFromParent()
        }
    }

    // MARK: Frame loop

    override func update(_ currentTime: TimeInterval) {
        let raw = min(1.0 / 20, max(0, currentTime - (lastUpdate ?? currentTime)))
        lastUpdate = currentTime
        let dt = raw * Double(speed)
        clock += dt

        // Pre-roll (replays / bot shots): ease to the start tick, glide to the release tick, show the flick, shoot.
        var ownedHoop = false
        if var pre = preroll {
            pre.elapsed += dt
            if pre.elapsed < pre.easeTime {
                let u = pre.elapsed / pre.easeTime
                let e = u * u * (3 - 2 * u)
                hoopX = pre.from + (motion.x(at: pre.t0) - pre.from) * e
            } else {
                hoopX = motion.x(at: min(pre.t1, pre.t0 + pre.elapsed - pre.easeTime))
            }
            ownedHoop = true
            if !pre.ghostShown && pre.elapsed >= pre.total - 0.3 {
                pre.ghostShown = true
                showGhostSwipe(pre.move, duration: 0.24)
            }
            preroll = pre
            if pre.elapsed >= pre.total {
                hoopX = motion.x(at: pre.t1)
                pre.start()
            }
        }

        // Shots in the air.
        for f in flights {
            var step = dt * f.rate
            #if DEBUG
            if let freeze = debugFreeze, f.completion != nil { step = max(0, min(step, freeze - f.elapsed)) }
            #endif
            f.elapsed += step
            let frames = f.shot.frames
            guard !frames.isEmpty else { continue }
            let ft = min(Double(frames.count - 1), f.elapsed * P.frameRate)
            let i = Int(ft), a = ft - Double(i)
            let f0 = frames[i], f1 = frames[min(frames.count - 1, i + 1)]
            let p = f0.ball + (f1.ball - f0.ball) * a
            if f.ownsHoop {
                hoopX = f0.hoopX + (f1.hoopX - f0.hoopX) * a
                ownedHoop = true
            }
            f.spin += f.spinRate * step * (p.y < P.ballRadius + 0.05 ? 0.4 : 1)
            let blend = max(0, 1 - f.elapsed / 0.16)
            let off = CGPoint(x: f.launchOffset.x * CGFloat(blend), y: f.launchOffset.y * CGFloat(blend))
            f.lastPos = p
            if !f.fading { place(ball: f.ball, shadow: f.shadow, at: p, offset: off, spin: f.spin) }
            if f.onFire && !f.ball.isHidden && f.elapsed < f.decision && step > 0 {
                emitFlame(at: f.ball.position, size: f.ball.size.width, z: f.ball.zPosition - 0.1)
            }
            while f.nextEvent < f.shot.events.count, f.shot.events[f.nextEvent].frame <= i {
                fire(f.shot.events[f.nextEvent], flight: f)
                f.nextEvent += 1
            }
            if !f.decided && f.elapsed >= f.decision {
                f.decided = true
                decide(f)
            }
            if let done = f.completion, f.elapsed >= f.completeAt {
                f.completion = nil
                done()
            }
            if f.elapsed >= f.duration && !f.fading && f.completion == nil {
                f.fading = true
                removeFlight(f, fade: true)
            }
        }

        // Idle hoop: ease to the next ball's start, then move with the seeded motion.
        if !ownedHoop {
            if var e = ease {
                e.elapsed += dt
                let u = min(1, e.elapsed / e.duration)
                let s = u * u * (3 - 2 * u)
                hoopX = e.from + (motion.x(atTick: 0) - e.from) * s
                ease = u >= 1 ? nil : e
            } else if motion.isMoving {
                if ballReady { idleTicks += dt * 60 }
                hoopX = motion.x(at: idleTicks / 60)
            } else {
                hoopX = 0
            }
        }
        if readyIn > 0 {
            readyIn = max(0, readyIn - dt)
            if readyIn == 0 {
                if ease == nil && preroll == nil {
                    ballReady = true
                    idleTicks = 0
                    updateHint()
                } else {
                    readyIn = 0.0001
                }
            }
        }

        // Cosmetic net + rim dynamics.
        let prevVX = hoopVX
        hoopVX = dt > 0 ? (hoopX - lastHoopX) / dt : 0
        lastHoopX = hoopX
        let accel = dt > 0 ? (hoopVX - prevVX) / dt : 0
        netSwayV += (-netSwayX * 90 - netSwayV * 7 - max(-20, min(20, accel)) * 0.3) * dt
        netSwayX = max(-0.1, min(0.1, netSwayX + netSwayV * dt))
        rippleTime += dt
        if rimShake > 0.05 { rimShake *= CGFloat(exp(-dt * 9)); rimShakeTime += dt } else { rimShake = 0 }
        placeHoop(hoopX)
        if !restBall.isHidden {
            restGlow.alpha = ballReady && isInputEnabled ? 0.16 + 0.06 * CGFloat(sin(clock * 3)) : 0
            placeRestBall()
        }
        #if DEBUG
        runDemoIfNeeded()
        #endif
    }

    // MARK: Events + juice

    private func fire(_ e: HoopsEvent, flight f: Flight) {
        let quiet = speed > 2
        let rimCenter = CGPoint(x: rimBase.x + cam.scale(P.rimZ) * CGFloat(hoopX), y: cam.pt(0, P.rimHeight, P.rimZ).y)
        playEventSound(e)
        switch e.kind {
        case .rim:
            if !quiet { haptic(e.strength > 2.5 ? .heavy : .medium) }
            rimShake = CGFloat(min(3, 0.6 + e.strength * 0.6))
            rimShakeTime = 0
            rippleAmp = min(0.5, e.strength * 0.12)
            rippleTime = 0
            sparks(at: cam.project(e.position), color: Theme.Dusk.glow, count: 6)
            if !f.shot.made, f.shot.events.firstIndex(where: { $0.kind == .rim }) == f.nextEvent {
                let rimHalfW = cam.scale(P.rimZ) * CGFloat(P.rimRadius)
                popup("Clank", color: UIColor(white: 1, alpha: 0.75), size: 17, weight: .semibold,
                      at: CGPoint(x: rimCenter.x - rimHalfW - 36, y: rimCenter.y - 30), rise: 14)
            }
            if e.strength > 3 { shakeWorld(1.2) }
        case .board:
            if !quiet { haptic(.light) }
            boardFlash.removeAllActions()
            boardFlash.alpha = CGFloat(min(0.22, 0.06 + e.strength * 0.03))
            boardFlash.run(.fadeOut(withDuration: 0.3))
        case .floor:
            if !quiet && e.strength > 2 && !f.isReplay { haptic(.soft) }
        case .make:
            if !quiet { haptic(.heavy) }
            rippleAmp = 1
            rippleTime = 0
            let swish = e.strength > 0.5
            ringFlash(at: rimCenter, gold: swish)
            Motion.burst(at: CGPoint(x: rimCenter.x, y: rimCenter.y - 6), in: fxLayer,
                         colors: swish ? [Theme.Dusk.gold, Theme.Dusk.glow, .white] : [Theme.Dusk.mint, .white],
                         count: swish ? 26 : 16, radius: swish ? 64 : 50, dotSize: 2.6, zPosition: 3)
            if swish { shakeWorld(1) }
            let top = cam.flat(Vec3(0, P.boardTop, P.boardZ)).y
            if swish {
                popup("Swish", color: Theme.Dusk.gold, size: 30, weight: .bold, at: CGPoint(x: rimCenter.x, y: top + 14), rise: 16, kern: 0.6)
                if !quiet { run(.wait(forDuration: 0.09)) { [weak self] in self?.haptic(.rigid) } }
            } else {
                let label = f.shot.boardHit && f.shot.rimHits == 0 ? "Bank shot" : "Nice"
                popup(label, color: .white, size: 26, weight: .bold, at: CGPoint(x: rimCenter.x, y: top + 14), rise: 14, kern: 0.4)
            }
            // "+1" beside the net, over the dark tree line (readable, clear of the board's target square).
            let rimHalfW = cam.scale(P.rimZ) * CGFloat(P.rimRadius)
            popup("+1", color: Theme.Dusk.mint, size: 22, weight: .bold, at: CGPoint(x: rimCenter.x + rimHalfW + 30, y: rimCenter.y - 52),
                  rise: 12, delay: 0.1, digits: true)
        }
    }

    /// Rim = a ringing clank, backboard = a hollow thud, floor = a soft bounce (louder the harder it hits), make = the
    /// net swish + a bright chime (a clean swish rings higher). No music in Hoops: the shot is the moment.
    private func playEventSound(_ e: HoopsEvent) {
        let at = cam.project(e.position)
        let k = Float(min(1, max(0.15, e.strength / 3)))
        switch e.kind {
        case .rim:
            playSound(.bonk, at: at, volume: 0.45 + 0.6 * k, pitch: 1.35)
            playSound(.chipClink, at: at, volume: 0.3 + 0.3 * k, pitch: 0.6)
        case .board:
            playSound(.bonk, at: at, volume: 0.35 + 0.5 * k, pitch: 0.8)
        case .floor:
            guard e.strength > 0.6 else { return }
            playSound(.bonk, at: at, volume: 0.25 + 0.55 * k, pitch: 0.55)
        case .make:
            let swish = e.strength > 0.5
            playSound(.whoosh, at: at, volume: 0.8, pitch: swish ? 1.7 : 1.45)
            playSound(.correct, volume: swish ? 0.85 : 0.65, pitch: swish ? 1.06 : 1)
        }
    }

    /// The outcome is visible: update the rack pips, streak / airball flair.
    private func decide(_ f: Flight) {
        guard let pp = pendingPips else { return }
        pendingPips = nil
        updatePips(pp.results, total: pp.total, next: nil, pop: pp.index)
        let res = pp.results.last ?? R.miss
        if res == R.miss {
            if f.shot.rimHits == 0 && !f.shot.boardHit {
                playSound(.wrong, volume: 0.5)
                popup("Air ball", color: UIColor(white: 1, alpha: 0.75), size: 18, weight: .semibold,
                      at: CGPoint(x: area.midX, y: cam.pt(0, P.rimHeight - P.netDepth - 0.3, P.rimZ).y), rise: 14)
            }
        } else {
            var streak = 0
            for r in pp.results.reversed() { if r == R.miss { break }; streak += 1 }
            if streak >= 3 {
                run(.wait(forDuration: 0.25)) { [weak self] in self?.playSound(.sparkle, volume: 0.8) }
                popup(streak >= 5 ? "Perfect" : "On fire", color: Theme.Dusk.gold, size: 20, weight: .semibold,
                      at: CGPoint(x: area.midX, y: area.minY + area.height * 0.34), rise: 14, delay: 0.25, kern: 0.8)
            }
        }
    }

    /// Small elegant SF Pro popup: springs in, drifts up, fades.
    private func popup(_ text: String, color: UIColor, size: CGFloat, weight: UIFont.Weight, at p: CGPoint, rise: CGFloat,
                       delay: Double = 0, kern: CGFloat = 0, digits: Bool = false) {
        let font = digits ? Theme.digits(size, weight) : Theme.pro(size, weight)
        let tex = HoopsArt.text(text, font: font, color: color, kern: kern)
        let s = SKSpriteNode(texture: tex)
        s.size = tex.size()
        let half = s.size.width / 2 + 4
        s.position = CGPoint(x: max(area.minX + half, min(area.maxX - half, p.x)), y: p.y)
        s.zPosition = 5
        s.alpha = 0
        fxLayer.addChild(s)
        let float = SKAction.moveBy(x: 0, y: rise, duration: 1.0)
        float.timingMode = .easeOut
        #if DEBUG
        if debugFreeze != nil {   // screenshots: popups stay up while a shot is frozen
            s.run(.sequence([.wait(forDuration: delay), .group([Motion.popIn(duration: 0.45), float])]))
            return
        }
        #endif
        s.run(.sequence([.wait(forDuration: delay),
                         .group([Motion.popIn(duration: 0.45), float, .sequence([.wait(forDuration: 0.75), .fadeOut(withDuration: 0.3)])]),
                         .removeFromParent()]))
    }

    private func sparks(at p: CGPoint, color: UIColor, count: Int) {
        let tex = HoopsArt.glow()
        for _ in 0..<count {
            let s = SKSpriteNode(texture: tex)
            s.size = CGSize(width: 5, height: 5)
            s.color = color
            s.colorBlendFactor = 1
            s.blendMode = .add
            s.alpha = 0.85
            s.position = p
            s.zPosition = 2
            fxLayer.addChild(s)
            let a = Double.random(in: 0...(2 * .pi)), d = CGFloat.random(in: 10...26)
            let mv = SKAction.moveBy(x: CGFloat(cos(a)) * d, y: CGFloat(sin(a)) * d + 4, duration: 0.35)
            mv.timingMode = .easeOut
            s.run(.sequence([.group([mv, .fadeOut(withDuration: 0.35), .scale(to: 0.3, duration: 0.35)]), .removeFromParent()]))
        }
    }

    private func ringFlash(at p: CGPoint, gold: Bool) {
        let w = cam.scale(P.rimZ) * CGFloat(P.rimRadius * 2)
        let color = gold ? Theme.Dusk.gold : Theme.Dusk.mint
        let s = SKSpriteNode(texture: HoopsArt.ring())
        s.size = CGSize(width: w * 1.1, height: w * 1.1 * HoopsCamera.rimAspect)
        s.position = p
        s.color = color
        s.colorBlendFactor = 1
        s.alpha = 0.8
        s.zPosition = 1
        fxLayer.addChild(s)
        let grow = SKAction.scale(to: 1.9, duration: 0.5)
        grow.timingMode = .easeOut
        s.run(.sequence([.group([grow, .fadeOut(withDuration: 0.5)]), .removeFromParent()]))
        let g = SKSpriteNode(texture: HoopsArt.glow())
        g.size = CGSize(width: w * 2.2, height: w * 1.2)
        g.position = CGPoint(x: p.x, y: p.y - w * 0.3)
        g.color = color
        g.colorBlendFactor = 1
        g.blendMode = .add
        g.alpha = 0.3
        g.zPosition = -1
        fxLayer.addChild(g)
        g.run(.sequence([.fadeOut(withDuration: 0.5), .removeFromParent()]))
    }

    /// Streak trail: a soft warm comet tail behind the ball.
    private func emitFlame(at p: CGPoint, size: CGFloat, z: CGFloat) {
        let s = SKSpriteNode(texture: HoopsArt.glow())
        s.size = CGSize(width: size * 0.8, height: size * 0.8)
        s.position = CGPoint(x: p.x + CGFloat.random(in: -1.5...1.5), y: p.y)
        s.color = [Theme.Dusk.gold, Theme.Dusk.glow, Theme.Dusk.coral].randomElement()!
        s.colorBlendFactor = 1
        s.blendMode = .add
        s.alpha = 0.4
        s.zPosition = z
        world.addChild(s)
        s.run(.sequence([.group([.scale(to: 0.2, duration: 0.35), .fadeOut(withDuration: 0.35)]), .removeFromParent()]))
    }

    private func shakeWorld(_ amount: CGFloat) {
        world.removeAction(forKey: "shake")
        world.position = .zero
        var seq: [SKAction] = []
        for i in 0..<4 {
            let k = amount * CGFloat(4 - i) / 4
            let m = SKAction.moveTo(y: i % 2 == 0 ? -k : k * 0.6, duration: 0.04)
            m.timingMode = .easeInEaseOut
            seq.append(m)
        }
        seq.append(.moveTo(y: 0, duration: 0.05))
        world.run(.sequence(seq), withKey: "shake")
    }

    // MARK: Banners (glass card, SF Pro)

    private func clearBanner() {
        banner.removeAllActions()
        banner.removeAllChildren()
    }

    private func showBanner(_ title: String, _ subtitle: String?, accent: UIColor, hold: Double?, digits: Bool = false) {
        clearBanner()
        let titleTex = HoopsArt.text(title, font: digits ? Theme.digits(34, .heavy) : Theme.pro(26, .bold), color: .white, shadow: false)
        let t = SKSpriteNode(texture: titleTex)
        t.size = titleTex.size()
        var subNode: SKSpriteNode?
        if let subtitle {
            let sub = HoopsArt.text(subtitle, font: Theme.pro(13, .semibold), color: UIColor(white: 1, alpha: 0.7), shadow: false)
            subNode = SKSpriteNode(texture: sub)
            subNode?.size = sub.size()
        }
        let contentW = max(t.size.width, (subNode?.size.width ?? 0) + 16)
        let cardW = min(area.width - 32, max(220, contentW + 40))
        let cardH: CGFloat = subNode == nil ? 64 : 84
        let card = SKSpriteNode(texture: HoopsArt.glass(CGSize(width: cardW, height: cardH), radius: 20,
                                                        fill: Theme.Dusk.ink.withAlphaComponent(0.6)))
        card.size = CGSize(width: cardW, height: cardH)
        card.zPosition = 0
        banner.addChild(card)
        t.position = CGPoint(x: 0, y: subNode == nil ? 0 : 10)
        t.zPosition = 1
        banner.addChild(t)
        if let sub = subNode {
            sub.position = CGPoint(x: 8, y: -20)
            sub.zPosition = 1
            banner.addChild(sub)
            let dot = SKShapeNode(circleOfRadius: 3.5)
            dot.fillColor = accent
            dot.strokeColor = .clear
            dot.position = CGPoint(x: sub.position.x - sub.size.width / 2 - 2, y: sub.position.y)
            dot.zPosition = 1
            banner.addChild(dot)
        }
        banner.alpha = 0
        banner.position.y = bannerY - 10
        let appear = SKAction.group([Motion.popIn(duration: 0.5), Motion.springMove(to: CGPoint(x: area.midX, y: bannerY), duration: 0.6, damping: 0.8)])
        let exit = SKAction.group([.fadeOut(withDuration: 0.2), .scale(to: 0.98, duration: 0.2)])
        banner.run(hold.map { .sequence([appear, .wait(forDuration: $0), exit]) } ?? appear)
    }

    private var bannerY: CGFloat { area.minY + area.height * 0.40 }

    private func showRoundBanner(_ s: R.State) {
        let name = playerNames.indices.contains(s.shooter) ? playerNames[s.shooter] : "Player \(s.shooter + 1)"
        let who = s.shooter == localSeat ? "Your shot" : "\(name) shooting"
        let accent = color(for: s.shooter)
        if R.isOvertime(round: s.round) {
            showBanner("Overtime \(s.round - R.regulationRounds)", "\(who) · 3 balls · moving hoop", accent: accent, hold: 1.0)
        } else if R.isMoving(round: s.round) {
            showBanner("Round 2", "\(who) · the hoop moves", accent: accent, hold: 1.0)
        } else {
            showBanner("Round 1", "\(who) · 5 balls", accent: accent, hold: 0.9)
        }
    }

    private func showTurnSummary(_ results: [Int], seat: Seat, total: Int) {
        let made = results.filter { $0 != R.miss }.count
        let swishes = results.filter { $0 == R.swish }.count
        let word: String
        switch Double(made) / Double(max(1, total)) {
        case 1: word = "Perfect"
        case 0.79...: word = "Hot hand"
        case 0.59...: word = "Nice shooting"
        case 0.39...: word = "Not bad"
        case 0.01...: word = "Tough round"
        default: word = "Ice cold"
        }
        let sub = swishes > 0 ? "\(word) · \(swishes) swish\(swishes == 1 ? "" : "es")" : word
        showBanner("\(made) / \(total)", sub, accent: color(for: seat), hold: 1.8, digits: true)
    }

    // MARK: Replay ghost (the friend's flick)

    private func showGhostSwipe(_ m: R.Move, duration: Double) {
        let h = size.height
        // The friend's flick direction, drawn at a readable length (a long flick would cross the whole court).
        let raw = CGPoint(x: CGFloat(m.sx) / 1000 * h, y: CGFloat(m.sy) / 1000 * h)
        let rawLen = max(1, hypot(raw.x, raw.y))
        let len = min(max(rawLen, area.height * 0.14), area.height * 0.24)
        let v = CGPoint(x: raw.x / rawLen * len, y: raw.y / rawLen * len)
        let start = CGPoint(x: restPoint.x, y: restPoint.y - restSize * 0.2)
        let dot = SKSpriteNode(texture: HoopsArt.glow())
        dot.size = CGSize(width: 22, height: 22)
        dot.alpha = 0.7
        dot.position = start
        dot.zPosition = Z.ballFront + 1
        world.addChild(dot)
        let line = SKShapeNode()
        line.strokeColor = UIColor(white: 1, alpha: 0.32)
        line.lineWidth = 3
        line.lineCap = .round
        line.zPosition = Z.ballFront - 2
        world.addChild(line)
        dot.run(.sequence([.customAction(withDuration: duration) { node, t in
            let u = min(1, t / CGFloat(duration))
            let p = CGPoint(x: start.x + v.x * u, y: start.y + v.y * u)
            node.position = p
            let path = CGMutablePath()
            path.move(to: start)
            path.addLine(to: p)
            line.path = path
        }, .fadeOut(withDuration: 0.15), .removeFromParent()]))
        line.run(.sequence([.wait(forDuration: duration), .fadeOut(withDuration: 0.2), .removeFromParent()]))
    }

    // MARK: Input

    override func inputEnabledChanged() {
        if isInputEnabled, let s = shownState, rackKey != key(s), activeFlight == nil {
            clearBanner()
            rack(s, animated: true)
        }
        if !isInputEnabled { cancelSwipe() }
        updateHint()
    }

    private var canShoot: Bool { isInputEnabled && ballReady && activeFlight == nil && preroll == nil && !restBall.isHidden }

    private func updateHint() {
        let on = canShoot && swipe == nil
        hint.removeAction(forKey: "fade")
        hint.run(.fadeAlpha(to: on ? 1 : 0, duration: on ? 0.3 : 0.1), withKey: "fade")
        guard on else { return }
        hintLabel.isHidden = (shownState?.ball ?? 0) > 0
        if chevrons.first?.action(forKey: "loop") == nil {
            for (i, c) in chevrons.enumerated() {
                let cycle = SKAction.sequence([.fadeAlpha(to: 0, duration: 0), .wait(forDuration: Double(i) * 0.16),
                                               .group([.fadeAlpha(to: 0.95, duration: 0.2), .moveBy(x: 0, y: 8, duration: 0.45)]),
                                               .fadeAlpha(to: 0, duration: 0.25), .moveBy(x: 0, y: -8, duration: 0),
                                               .wait(forDuration: 0.45 - Double(i) * 0.16)])
                c.run(.repeatForever(cycle), withKey: "loop")
            }
        }
    }

    /// Flick input (core helper): release-speed based, fires early, survives Messages stealing the touch.
    private let flicks = FlickTracker()
    /// Release window used to turn a flick into the (sx, sy, ms) move.
    private static let flickWindow = 0.08

    private func beginSwipe(_ t: UITouch, _ event: UIEvent?) {
        guard canShoot, swipe == nil else { return }
        let p = t.location(in: self)
        // Start anywhere in the lower part of the court (not just on the ball).
        guard p.y < area.minY + area.height * 0.62 else { return }
        flicks.autoReleaseDistance = max(160, size.height * 0.45)  // fire on LIFT: an early release measured the accelerating start (airballs)
        flicks.cancelledSpeedFloor = CGFloat(P.idealFlick) * size.height
        flicks.begin(t, event, in: self)
        swipe = Swipe(down: p, points: [p])
        updateHint()
    }

    private func moveSwipe(_ t: UITouch, _ event: UIEvent?) {
        guard swipe != nil else { return }
        if let f = flicks.move(t, event, in: self) { return shoot(f) }
        dragTo(t.location(in: self))
    }

    private func endSwipe(_ t: UITouch, _ event: UIEvent?) {
        guard swipe != nil else { return }
        if let f = flicks.end(t, event, in: self) { return shoot(f) }
        swipe = nil
        snapBack(nudge: true)
    }

    /// The system took the touch (Messages' sheet gesture): throw anyway if the finger was flicking.
    private func touchStolen() {
        guard swipe != nil else { return }
        if let f = flicks.cancel() { return shoot(f) }
        swipe = nil
        snapBack(nudge: false)
    }

    /// Visual only: the ball follows the finger a little and a trail shows the stroke.
    private func dragTo(_ p: CGPoint) {
        guard var s = swipe else { return }
        s.points.append(p)
        if s.points.count > 24 { s.points.removeFirst(s.points.count - 24) }
        swipe = s
        let d = CGPoint(x: p.x - s.down.x, y: p.y - s.down.y)
        let len = hypot(d.x, d.y), maxLen = restSize * 0.9
        let k = len > 0 ? min(0.55, maxLen / len) : 0
        dragOffset = CGPoint(x: d.x * k, y: d.y * k)
        let path = CGMutablePath()
        if let f = s.points.first {
            path.move(to: f)
            for q in s.points.dropFirst() { path.addLine(to: q) }
        }
        trail.path = path
    }

    private func shoot(_ f: FlickTracker.Flick) {
        swipe = nil
        trail.path = nil
        guard let seat = localSeat, let state = shownState, canShoot else { return snapBack(nudge: false) }
        let h = max(1, size.height)
        let speed = f.speed  // stolen-touch flicks already carry FlickTracker.cancelledSpeedFloor
        let v = CGVector(dx: f.direction.dx * speed * CGFloat(Self.flickWindow), dy: f.direction.dy * speed * CGFloat(Self.flickWindow))
        let ms = Int((Self.flickWindow * 1000).rounded())
        var sx = Int((v.dx / h * 1000).rounded())
        var sy = Int((v.dy / h * 1000).rounded())
        sy = max(R.syRange.lowerBound, min(R.syRange.upperBound, sy))
        sx = max(R.sxRange.lowerBound, min(R.sxRange.upperBound, sx))
        let maxLen = Double(R.maxFlickSpeed * ms)
        let len = Double(sx * sx + sy * sy).squareRoot()
        if len > maxLen {
            sx = Int((Double(sx) * maxLen / len).rounded(.towardZero))
            sy = max(R.syRange.lowerBound, Int((Double(sy) * maxLen / len).rounded(.towardZero)))
        }
        let tick = motion.isMoving ? Int(idleTicks.rounded()) % max(1, motion.periodTicks) : 0
        let move = R.Move(sx: sx, sy: sy, ms: ms, t: tick)
        #if DEBUG
        print("HOOPS-FLICK trigger=\(f.trigger) speed=\(Int(f.speed))pt/s (\(String(format: "%.2f", f.speed / h)) h/s) dir=(\(String(format: "%.2f", f.direction.dx)), \(String(format: "%.2f", f.direction.dy))) move=\(move)")
        #endif
        guard R.validate(move, by: seat, in: state).isOK else { return snapBack(nudge: false) }
        submittingOwnFlick = true
        submit(move)
        submittingOwnFlick = false
        if activeFlight == nil && preroll == nil { snapBack(nudge: false) }
    }

    /// Drops any stroke in progress without shooting (input got disabled).
    private func cancelSwipe() {
        guard swipe != nil else { return }
        flicks.reset()
        swipe = nil
        trail.path = nil
        snapBack(nudge: false)
    }

    private func snapBack(nudge: Bool) {
        trail.path = nil
        let from = dragOffset
        restBall.removeAllActions()
        restBall.run(.customAction(withDuration: 0.18) { [weak self] _, t in
            let u = max(0, 1 - t / 0.18)
            self?.dragOffset = CGPoint(x: from.x * u * u, y: from.y * u * u)
        })
        if nudge {
            hintLabel.isHidden = false
            hintLabel.removeAllActions()
            hintLabel.setScale(1.12)
            hintLabel.run(Motion.springScale(to: 1, duration: 0.45, damping: 0.5))
        }
        updateHint()
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        beginSwipe(t, event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        moveSwipe(t, event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        endSwipe(t, event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchStolen() }

    // MARK: Debug demo (Lab only)

    #if DEBUG
    /// `-hoopsDemo aim`   freezes a swipe in progress (shows the drag affordance).
    /// `-hoopsDemo flick` shoots every ready ball with a scripted flick through the same FlickTracker + shoot path
    ///                    (`-hoopsDemoSx 0.02 -hoopsDemoSy 0.36 -hoopsDemoMs 150`; distances in scene heights).
    /// `-hoopsDemo banner|round` holds the turn-summary / round glass card on screen (screenshots).
    /// `-hoopsSlow 0.3`   slow-motion playback; `-hoopsFreeze 1.1` freezes each live shot at that time (screenshots).
    private func runDemoIfNeeded() {
        let d = UserDefaults.standard
        guard let mode = d.string(forKey: "hoopsDemo"), canShoot, swipe == nil || mode == "aim", !demoPending else { return }
        let rest = restPoint
        let h = size.height
        switch mode {
        case "aim":
            guard !demoDone else { return }
            demoDone = true
            swipe = Swipe(down: rest, points: [rest])
            for k in 1...6 { dragTo(CGPoint(x: rest.x + CGFloat(k) * 2.5, y: rest.y + CGFloat(k) * h * 0.03)) }
        case "flick":
            demoPending = true
            let sx = d.object(forKey: "hoopsDemoSx") == nil ? 0 : d.double(forKey: "hoopsDemoSx")
            let sy = d.object(forKey: "hoopsDemoSy") == nil ? 0.36 : d.double(forKey: "hoopsDemoSy")
            let ms = d.object(forKey: "hoopsDemoMs") == nil ? 150 : d.double(forKey: "hoopsDemoMs")
            run(.wait(forDuration: 0.9)) { [weak self] in
                guard let self else { return }
                self.demoPending = false
                guard self.canShoot else { return }
                let start = self.restPoint
                let t0 = CACurrentMediaTime()
                self.flicks.autoReleaseDistance = nil
                self.flicks.begin(at: start, time: t0)
                self.swipe = Swipe(down: start, points: [start])
                let steps = 12
                var flick: FlickTracker.Flick?
                for k in 1...steps {
                    let u = CGFloat(k) / CGFloat(steps)
                    let p = CGPoint(x: start.x + CGFloat(sx) * h * u, y: start.y + CGFloat(sy) * h * u)
                    if k < steps { _ = self.flicks.move(to: p, time: t0 + ms / 1000 * Double(u)) }
                    else { flick = self.flicks.end(at: p, time: t0 + ms / 1000) }
                }
                if let flick { self.shoot(flick) } else { self.swipe = nil; self.snapBack(nudge: true) }
            }
        case "banner", "round":
            // Holds a glass card on screen (screenshots of the turn summary / round banner).
            guard !demoDone else { return }
            demoDone = true
            if mode == "banner" {
                updatePips([R.swish, R.make, R.miss, R.make, R.miss], total: 5, next: nil)
                showBanner("3 / 5", "Nice shooting · 1 swish", accent: color(for: 0), hold: nil, digits: true)
            } else {
                showBanner("Round 2", "Your shot · the hoop moves", accent: color(for: 0), hold: nil)
            }
        default:
            break
        }
    }
    #endif
}
