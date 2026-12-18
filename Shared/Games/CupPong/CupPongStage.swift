import SpriteKit

/// Rendering + flick input for Cup Pong. First-person view from the thrower's end down the table at the target rack.
/// Every throw (own, bot, or the friend's replay) re-runs `CupPongPhysics.simulate`, so it always looks the same.
final class CupPongStage: GameStage<CupPongRules> {
    typealias R = CupPongRules
    typealias P = CupPongPhysics

    private enum Z {
        static let background: CGFloat = -100
        static let shadow: CGFloat = 2
        static let restBall: CGFloat = 80
        static let fx: CGFloat = 90
        static let ui: CGFloat = 100
        /// Cups: farther = lower. `cupZ(z)` in 10...40.
        static func cup(_ z: Double) -> CGFloat { 10 + CGFloat(3 - z) * 10 }
        static let aboveCups: CGFloat = 60
    }

    // MARK: Nodes

    private let background = SKSpriteNode()
    /// Idle ambience: a few fireflies drifting over the lawn beside the table.
    private let ambience = SKNode()
    private let world = SKNode()
    private let fxLayer = SKNode()
    private let ui = SKNode()
    private let restBall = SKSpriteNode()
    private let restShadow = SKSpriteNode()
    private let tray = SKSpriteNode()
    private var pips: [SKSpriteNode] = []
    private let hint = SKLabelNode()

    private final class CupNode {
        let root = SKNode()
        let mouth = SKSpriteNode()
        let body = SKSpriteNode()
        var slot: Int
        var spot: CupPongCupSpot
        init(slot: Int) { self.slot = slot; self.spot = P.spot(slot) }
    }
    private var cups: [Int: CupNode] = [:]
    /// Whose rack is on the table (the seat being thrown at), nil before the first show.
    private var rackOwner: Seat?

    private var cam = CupPongCamera()
    private var layoutKey = ""
    private var ballSide: CGFloat = 48

    // MARK: Flight

    private final class Flight {
        let shot: CupPongShot
        let ball = SKSpriteNode()
        let shadow = SKSpriteNode()
        var elapsed = 0.0
        /// Time of the first drawn frame (the release itself is below the screen).
        var start = 0.0
        var nextEvent = 0
        var decided = false
        var rate = 1.0
        var isReplay = false
        var launchOffset = CGPoint.zero
        var completeAt: Double
        var completion: (() -> Void)?
        var fading = false
        /// Draw order of the ball once it dropped into a cup (between the cup's mouth and body).
        var madeZ: CGFloat?
        init(shot: CupPongShot, completeAt: Double) { self.shot = shot; self.completeAt = completeAt }
        var decision: Double { shot.decisionTime }
        var duration: Double { shot.duration }
    }
    private var flights: [Flight] = []
    private var activeFlight: Flight? { flights.first { $0.completion != nil } }
    /// Replays / bots: short beat before the ball leaves.
    private var pendingLaunch: (left: Double, go: () -> Void)?

    private var ballReady = false
    private var readyIn = 0.0
    private var lastUpdate: TimeInterval?
    private var clock = 0.0

    // MARK: Input

    private let flicks = FlickTracker()
    private static let flickWindow = 0.08
    private var swipeDown: CGPoint?
    private var dragOffset = CGPoint.zero
    private var submittingOwnFlick = false
    /// The "Flick up to throw" hint shows until the local player's first throw.
    private var hasThrown = false

    #if DEBUG
    private var demoPending = false
    private var demoCount = 0
    private var debugRate: Double { let v = UserDefaults.standard.double(forKey: "cupSlow"); return v > 0 ? v : 1 }
    private var debugFreeze: Double? {
        UserDefaults.standard.object(forKey: "cupFreeze") == nil ? nil : UserDefaults.standard.double(forKey: "cupFreeze")
    }
    #endif

    // MARK: Setup

    override func setUp() {
        backgroundColor = Theme.Dusk.skyTop
        background.anchorPoint = .zero
        background.zPosition = Z.background
        addChild(background)
        ambience.zPosition = Z.background + 1
        addChild(ambience)
        addChild(world)
        fxLayer.zPosition = Z.fx
        world.addChild(fxLayer)

        restShadow.texture = CupPongArt.shadow()
        restShadow.zPosition = Z.shadow
        world.addChild(restShadow)
        restBall.zPosition = Z.restBall
        world.addChild(restBall)

        ui.zPosition = Z.ui
        addChild(ui)
        tray.texture = CupPongArt.tray(size: CGSize(width: 112, height: 34))
        tray.size = CGSize(width: 112, height: 34)
        ui.addChild(tray)
        for _ in 0..<R.ballsPerTurn {
            let p = SKSpriteNode(texture: CupPongArt.pip(.empty))
            p.size = CGSize(width: 24, height: 24)
            p.zPosition = 1
            pips.append(p)
            ui.addChild(p)
        }
        hint.attributedText = Theme.label("Flick up to throw", size: 12, color: UIColor(white: 1, alpha: 0.72))
        hint.verticalAlignmentMode = .center
        hint.alpha = 0
        ui.addChild(hint)
        #if DEBUG
        // `-cupSlow 0.2`: slow motion for the whole stage (flight + effects), for screenshots.
        if debugRate != 1 { speed = CGFloat(debugRate) }
        #endif
    }

    /// Play area used by the layout (DEBUG `-cupArea 375x520` simulates a smaller screen inside this one).
    private var area: CGRect {
        #if DEBUG
        if let spec = UserDefaults.standard.string(forKey: "cupArea") {
            let parts = spec.split(separator: "x").compactMap { Double($0) }
            if parts.count == 2 {
                let w = min(playArea.width, CGFloat(parts[0])), h = min(playArea.height, CGFloat(parts[1]))
                return CGRect(x: playArea.midX - w / 2, y: playArea.minY, width: w, height: h)
            }
        }
        #endif
        return playArea
    }

    /// The ball in your hand (bottom center). The true release point (near table edge) is below the screen: a throw
    /// becomes visible from the frame where its projection rises past this point (see `startFrame`).
    private var restPoint: CGPoint {
        let a = area
        return CGPoint(x: a.midX, y: a.minY + max(92, a.height * 0.15))
    }

    /// First frame of a throw that is drawn: where the ball's projection reaches the rest point's height.
    private func startFrame(_ frames: [Vec3]) -> Int {
        let y = restPoint.y
        for (k, p) in frames.enumerated() {
            if cam.project(p).y >= y { return k }
            if k >= 40 { return k }
        }
        return 0
    }

    override func layoutStage() {
        let a = area
        cam = CupPongCamera.fit(a)
        layoutKey = "\(Int(size.width))x\(Int(size.height))-\(Int(a.minX)).\(Int(a.minY)).\(Int(a.width))x\(Int(a.height))"
        background.texture = CupPongArt.background(size: size, cam: cam, key: layoutKey)
        background.size = size
        background.position = .zero
        // Rest ball size = the size of a straight throw where it becomes visible (seamless hand-off).
        let v = P.launchVelocity(toward: 0, P.rackMidZ)
        var t = 0.0, ref = P.release
        while t < 0.4 {
            ref = Vec3(0, P.release.y + v.y * t - P.gravity * t * t / 2, v.z * t)
            if cam.project(ref).y >= restPoint.y { break }
            t += 1.0 / 240
        }
        ballSide = cam.scale(ref) * CGFloat(2 * P.ballRadius)
        restBall.texture = CupPongArt.ball(side: ballSide * 2)
        restBall.size = CGSize(width: ballSide, height: ballSide)
        restShadow.size = CGSize(width: ballSide * 1.2, height: ballSide * 0.36)
        let trayY = a.minY + 26
        tray.position = CGPoint(x: a.midX, y: trayY)
        for (i, p) in pips.enumerated() {
            p.position = CGPoint(x: a.midX + CGFloat(i - 1) * 30, y: trayY)
        }
        hint.position = CGPoint(x: a.midX, y: restPoint.y + ballSide / 2 + 26)
        layoutFireflies()
        // Re-place cups for the new camera.
        for c in cups.values { placeCup(c, animated: false) }
        placeRestBall()
        if let s = shownState, activeFlight == nil, pendingLaunch == nil { show(s) }
    }

    /// Calm idle motion: fireflies over the lawn on both sides of the table (never over the rack).
    private func layoutFireflies() {
        ambience.removeAllChildren()
        let W = size.width, H = size.height
        let farY = cam.project(Vec3(0, 0, P.tableLength)).y
        let lawnTop = farY + H * 0.075
        let tex = CupPongArt.firefly()
        for k in 0..<8 {
            let left = k % 2 == 0
            let u = CGFloat.random(in: 0...1)
            let x = left ? W * (0.02 + 0.24 * u) : W * (0.74 + 0.24 * u)
            let y = farY + 10 + (lawnTop + H * 0.1 - farY - 10) * CGFloat.random(in: 0...1)
            let fly = SKSpriteNode(texture: tex)
            let side = CGFloat.random(in: 9...14)
            fly.size = CGSize(width: side, height: side)
            fly.position = CGPoint(x: x, y: y)
            fly.alpha = 0
            ambience.addChild(fly)
            let dx = CGFloat.random(in: -16...16), dy = CGFloat.random(in: -9...9)
            let t = Double.random(in: 3.2...4.6)
            let out = SKAction.moveBy(x: dx, y: dy, duration: t)
            out.timingMode = .easeInEaseOut
            let back = out.reversed()
            let pulse = SKAction.sequence([.fadeAlpha(to: CGFloat.random(in: 0.55...0.9), duration: t * 0.4),
                                           .wait(forDuration: t * 0.2), .fadeAlpha(to: 0.08, duration: t * 0.4)])
            fly.run(.sequence([.wait(forDuration: Double.random(in: 0...2.5)),
                               .repeatForever(.group([.sequence([out, back]), .sequence([pulse, pulse])]))]))
        }
    }

    // MARK: State

    /// The seat whose cups are being thrown at in `state`.
    private func target(of state: R.State) -> Seat { 1 - state.thrower }

    override func show(_ state: R.State) {
        // Finished throws may still be rolling away (visual tail): clear them. A throw still waiting for its
        // completion is never interrupted (the host only jumps between animations).
        guard activeFlight == nil, pendingLaunch == nil else { return }
        for f in flights { removeFlight(f, fade: true) }
        let owner = target(of: state)
        let slots = state.racks[owner]
        if rackOwner != nil && rackOwner != owner && view != nil {
            transitionRack(to: owner, slots: slots)
        } else {
            setRack(owner: owner, slots: slots)
        }
        updatePips(state.turn, next: state.result == nil ? state.ball : nil)
        let live = state.result == nil
        restBall.isHidden = !live
        restShadow.isHidden = !live
        ballReady = live
        readyIn = 0
        dragOffset = .zero
        placeRestBall()
        updateHint()
    }

    private func setRack(owner: Seat, slots: [Int]) {
        rackOwner = owner
        let want = Set(slots)
        for (slot, c) in cups where !want.contains(slot) {
            c.root.removeFromParent()
            cups[slot] = nil
        }
        for slot in slots where cups[slot] == nil {
            let c = makeCup(slot)
            cups[slot] = c
            world.addChild(c.root)
            placeCup(c, animated: false)
        }
    }

    /// The turn passed: clear the table and bring in the other player's rack with a soft spring.
    private func transitionRack(to owner: Seat, slots: [Int]) {
        for c in cups.values {
            c.root.run(.sequence([.group([.fadeOut(withDuration: 0.18), .moveBy(x: 0, y: 6, duration: 0.18)]), .removeFromParent()]))
        }
        cups = [:]
        rackOwner = owner
        for (k, slot) in slots.enumerated() {
            let c = makeCup(slot)
            cups[slot] = c
            world.addChild(c.root)
            placeCup(c, animated: false)
            let target = c.root.position
            c.root.alpha = 0
            c.root.position = CGPoint(x: target.x, y: target.y + 14)
            c.root.run(.sequence([.wait(forDuration: 0.16 + 0.04 * Double(k)),
                                  .group([.fadeIn(withDuration: 0.25), Motion.springMove(to: target, duration: 0.55, damping: 0.7)])]))
        }
    }

    private func makeCup(_ slot: Int) -> CupNode {
        let c = CupNode(slot: slot)
        c.root.addChild(c.mouth)
        c.root.addChild(c.body)
        return c
    }

    /// Positions + textures for a cup at its slot.
    private func placeCup(_ c: CupNode, animated: Bool) {
        let g = CupPongArt.cupGeometry(cam: cam, spot: c.spot)
        let canvas = CupPongArt.cupCanvas(g)
        let anchor = CupPongArt.anchor(g)
        c.mouth.texture = CupPongArt.cupMouth(g)
        c.body.texture = CupPongArt.cupBody(g)
        for s in [c.mouth, c.body] {
            s.size = canvas.size
            s.anchorPoint = anchor
        }
        let z = Z.cup(c.spot.z)
        c.root.zPosition = 0
        c.mouth.zPosition = z
        c.body.zPosition = z + 0.2
        let p = cam.project(Vec3(c.spot.x, P.cupHeight, c.spot.z))
        if animated {
            c.root.run(Motion.springMove(to: p, duration: 0.6, damping: 0.72), withKey: "slide")
        } else {
            c.root.removeAction(forKey: "slide")
            c.root.position = p
        }
    }

    /// After a cup was made: slide the rest into the re-racked formation (if it changed).
    private func rerack(to slots: [Int]) {
        let current = cups.values.sorted { a, b in a.spot.z != b.spot.z ? a.spot.z > b.spot.z : a.spot.x < b.spot.x }
        let currentSlots = Set(current.map(\.slot))
        guard currentSlots != Set(slots), current.count == slots.count else { return }
        let targets = slots.map(P.spot).sorted { a, b in a.z != b.z ? a.z > b.z : a.x < b.x }
        var next: [Int: CupNode] = [:]
        for (c, t) in zip(current, targets) {
            c.slot = t.slot
            c.spot = t
            next[t.slot] = c
            placeCup(c, animated: true)
        }
        cups = next
        haptic(.light)
        playSound(.cardSlide, volume: 0.6, pitch: 0.8)   // the cups slide into the new rack
    }

    private var rackCenter: CGPoint { cam.project(Vec3(0, P.cupHeight + 0.12, P.rackMidZ)) }

    private func updatePips(_ results: [Int], next: Int?, pop: Int? = nil) {
        for (i, p) in pips.enumerated() {
            let kind: CupPongArt.Pip
            if i < results.count {
                kind = results[i] == R.miss ? .miss : .made
            } else {
                kind = next != nil ? .ready : .empty
            }
            p.texture = CupPongArt.pip(kind)
            if i == pop {
                p.removeAllActions()
                p.setScale(0.6)
                p.run(Motion.springScale(to: 1, duration: 0.45, damping: 0.55))
            }
            p.alpha = (next != nil && i == next) ? 1 : (i < results.count ? 1 : 0.55)
        }
    }

    // MARK: Animate one throw

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        var isReplay = isReplay
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "cupForceReplay") { isReplay = true }
        #endif
        let owner = target(of: before)
        let slots = before.racks[owner]
        if rackOwner != owner || Set(cups.keys) != Set(slots) {
            for f in flights { removeFlight(f, fade: false) }
            setRack(owner: owner, slots: slots)
        }
        let shot = P.simulate(move, cups: R.spots(slots), full: true)
        let own = submittingOwnFlick && !isReplay
        let go: () -> Void = { [weak self] in
            guard let self else { completion(); return }
            self.launch(shot, before: before, after: after, isReplay: isReplay, completion: completion)
        }
        if own {
            go()
        } else {
            // Bot / replay: the ball settles at the rest point first, then leaves.
            pendingLaunch = (0.35, go)
            restBall.isHidden = false
            restShadow.isHidden = false
            ballReady = false
            updateHint()
        }
    }

    private func launch(_ shot: CupPongShot, before: R.State, after: R.State, isReplay: Bool,
                        completion: @escaping () -> Void) {
        pendingLaunch = nil
        let tail = shot.made ? 0.85 : 0.4
        let f = Flight(shot: shot, completeAt: min(shot.decisionTime + tail, max(shot.decisionTime, shot.duration)))
        f.rate = isReplay ? 1.1 : 1
        f.isReplay = isReplay
        let k0 = startFrame(shot.frames)
        f.start = Double(k0) / P.frameRate
        f.elapsed = f.start
        let projected = shot.frames.isEmpty ? restPoint : cam.project(shot.frames[k0])
        let rest = restPoint
        f.launchOffset = CGPoint(x: rest.x - projected.x + dragOffset.x, y: rest.y - projected.y + dragOffset.y)
        f.ball.texture = CupPongArt.ball(side: ballSide * 2)
        f.shadow.texture = CupPongArt.shadow()
        f.shadow.zPosition = Z.shadow
        world.addChild(f.shadow)
        world.addChild(f.ball)
        place(f, at: shot.frames.isEmpty ? P.release : shot.frames[k0], offset: f.launchOffset)
        let res = shot.made ? (shot.slot ?? 0) : R.miss
        let results = before.turn + [res]
        let owner = target(of: before)
        f.completion = { [weak self] in
            guard let self else { completion(); return }
            let turnOver = after.thrower != before.thrower || after.result != nil
            if after.result != nil {
                self.updatePips(results, next: nil)
                self.celebrate(after)
            } else if turnOver {
                self.rerack(to: after.racks[owner])
                self.updatePips(results, next: nil)
            } else {
                self.rerack(to: after.racks[owner])
                self.updatePips(after.turn, next: after.ball)
                self.readyIn = 0.25
            }
            self.updateHint()
            completion()
        }
        // Pip result appears at the decision.
        f.ball.userData = ["results": results]
        flights.append(f)
        restBall.isHidden = true
        restShadow.isHidden = true
        dragOffset = .zero
        ballReady = false
        updateHint()
        if !isReplay && speed <= 2 { haptic(.light) }
        playSound(.whoosh, volume: 0.5, pitch: 1.1)   // the toss (live and replayed)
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

    // MARK: Projection helpers

    /// Draw order for the ball: above everything when higher than the rims; else depth-sorted with the cups.
    private func ballZ(_ p: Vec3, madeZ: CGFloat?) -> CGFloat {
        if let z = madeZ { return z }
        if p.y > P.cupHeight + P.ballRadius * 0.5 { return Z.aboveCups }
        return Z.cup(p.z) + 0.25
    }

    private func place(_ f: Flight, at p: Vec3, offset: CGPoint) {
        let pt = cam.project(p)
        f.ball.position = CGPoint(x: pt.x + offset.x, y: pt.y + offset.y)
        let side = max(5, cam.scale(p) * CGFloat(2 * P.ballRadius))
        f.ball.size = CGSize(width: side, height: side)
        f.ball.zPosition = ballZ(p, madeZ: f.madeZ)
        // Shadow on the table top.
        if P.onTable(p) && p.y > -0.001 && f.madeZ == nil {
            let g = Vec3(p.x, 0, p.z)
            let sp = cam.project(g)
            let s = cam.scale(g) * CGFloat(2 * P.ballRadius)
            let h = CGFloat(max(0, p.y - P.ballRadius))
            let k = 1 + h * 1.6
            f.shadow.isHidden = false
            f.shadow.position = CGPoint(x: sp.x + offset.x, y: sp.y + offset.y * 0.3)
            f.shadow.size = CGSize(width: s * 1.25 * k, height: s * 0.42 * k)
            f.shadow.alpha = max(0.08, 0.6 - h * 0.9)
        } else {
            f.shadow.isHidden = true
        }
    }

    private func placeRestBall() {
        let rp = restPoint
        let bob = ballReady ? CGFloat(sin(clock * 2.2)) * 1.5 : 0
        restBall.position = CGPoint(x: rp.x + dragOffset.x, y: rp.y + dragOffset.y + bob)
        restShadow.position = CGPoint(x: rp.x + dragOffset.x * 0.8, y: rp.y - ballSide * 0.5 - 4)
        restShadow.alpha = 0.45
    }

    // MARK: Frame loop

    override func update(_ currentTime: TimeInterval) {
        let raw = min(1.0 / 20, max(0, currentTime - (lastUpdate ?? currentTime)))
        lastUpdate = currentTime
        let dt = raw * Double(speed)
        clock += dt

        if var pend = pendingLaunch {
            pend.left -= dt
            pendingLaunch = pend
            if pend.left <= 0 { pend.go() }
        }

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
            let p = f0 + (f1 - f0) * a
            let blend = max(0, 1 - (f.elapsed - f.start) / 0.14)
            let e = blend * blend * (3 - 2 * blend)
            let off = CGPoint(x: f.launchOffset.x * CGFloat(e), y: f.launchOffset.y * CGFloat(e))
            if !f.fading { place(f, at: p, offset: off) }
            // A missed ball dropping off the table fades away (it would draw over the table top).
            if !f.shot.made && p.y < -0.02 && !f.fading {
                f.ball.alpha = max(0, f.ball.alpha - CGFloat(step * 5))
                f.shadow.isHidden = true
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

        if readyIn > 0 {
            readyIn = max(0, readyIn - dt)
            if readyIn == 0, let s = shownState, s.result == nil, pendingLaunch == nil {
                ballReady = true
                restBall.isHidden = false
                restShadow.isHidden = false
                restBall.alpha = 0
                restBall.setScale(0.7)
                restBall.run(Motion.popIn(duration: 0.4))
                updateHint()
            }
        }
        if !restBall.isHidden { placeRestBall() }
        #if DEBUG
        runDemoIfNeeded()
        #endif
    }

    // MARK: Events + juice

    private var quiet: Bool { speed > 2 }

    /// Ping-pong ball sounds: a light tick-tock off the table (higher, quieter as it settles), a hollow plastic
    /// clink off a rim, a dull tap off a cup's side, a little plop + splash into a cup.
    private func playEventSound(_ e: CupPongEvent) {
        let at = cam.project(e.position)
        let k = Float(min(1, max(0.2, e.strength / 2.5)))
        switch e.kind {
        case .table:
            guard e.strength > 0.25 else { return }
            playSound(.tap, at: at, volume: 0.4 + 0.7 * k, pitch: 1.5)
        case .rim:
            playSound(.chipClink, at: at, volume: 0.35 + 0.5 * k, pitch: 1.2)
            playSound(.tap, at: at, volume: 0.5 * k, pitch: 1.3)
        case .wall:
            playSound(.tap, at: at, volume: 0.3 + 0.4 * k, pitch: 1.1)
        case .made:
            playSound(.bonk, at: at, volume: 0.6, pitch: 1.6)
            playSound(.splash, at: at, volume: 0.75, pitch: 1.3)
            run(.wait(forDuration: 0.12)) { [weak self] in self?.playSound(.correct, volume: 0.7) }
        case .off:
            break
        }
    }

    private func fire(_ e: CupPongEvent, flight f: Flight) {
        playEventSound(e)
        switch e.kind {
        case .rim:
            if !quiet { haptic(e.strength > 1.5 ? .medium : .light) }
            if let s = e.slot, let c = cups[s] { wobble(c, strength: CGFloat(min(1, e.strength / 2.5))) }
            sparks(at: cam.project(e.position), count: 6)
        case .wall:
            if !quiet { haptic(.soft) }
            if let s = e.slot, let c = cups[s] { wobble(c, strength: CGFloat(min(0.6, e.strength / 3))) }
        case .table:
            if !quiet && e.strength > 1 && !f.isReplay { haptic(.soft) }
            ripple(at: Vec3(e.position.x, 0, e.position.z), color: UIColor(white: 1, alpha: 0.35), radius: 0.035, z: Z.shadow + 0.1)
        case .made:
            if let s = e.slot, let c = cups[s] { splash(c) }
            if !quiet { haptic(.medium) }
        case .off:
            break
        }
    }

    private func decide(_ f: Flight) {
        guard let results = f.ball.userData?["results"] as? [Int] else { return }
        updatePips(results, next: results.count < R.ballsPerTurn ? results.count : nil, pop: results.count - 1)
        if f.shot.made, let s = f.shot.slot, let c = cups[s] {
            cups[s] = nil
            f.madeZ = c.mouth.zPosition + 0.1
            // Gone before the cup fades (the ball sits between the cup's mouth and body sprites).
            f.ball.run(.sequence([.wait(forDuration: 0.12), .fadeOut(withDuration: 0.2)]))
            sinkCup(c)
            let left = cups.count
            if left > 0 {
                // 3 / 2 / 1 left always re-racks (the slide follows at the end of the throw): one pill says both.
                let count = left == 1 ? "1 cup left" : "\(left) cups left"
                floatLabel(left <= 3 ? count + " · Re-rack" : count, at: rackCenter, color: Theme.Dusk.mint)
            }
        }
    }

    /// Made: the cup sinks a little and fades away. The ball drops in first (drawn between the cup's mouth and body
    /// sprites); once it is gone the cup fades as ONE flat shape — an effect node flattens mouth + body, so the
    /// half-faded body never shows the rim behind it. Only this one cup, only for half a second.
    private func sinkCup(_ c: CupNode) {
        let h = CupPongArt.cupGeometry(cam: cam, spot: c.spot).height
        c.root.removeAction(forKey: "slide")
        c.root.run(.sequence([.wait(forDuration: 0.3), .run { [weak self] in
            guard let self else { return }
            c.root.removeAllActions()
            let group = SKEffectNode()
            group.shouldRasterize = false
            group.position = c.root.position
            group.zPosition = c.body.zPosition
            group.zRotation = c.root.zRotation
            for (s, z) in [(c.mouth, CGFloat(0)), (c.body, CGFloat(0.2))] {
                s.removeFromParent()
                s.zPosition = z
                group.addChild(s)
            }
            c.root.removeFromParent()
            self.world.addChild(group)
            group.run(.sequence([
                .group([.moveBy(x: 0, y: -h * 0.12, duration: 0.45), .scale(to: 0.9, duration: 0.45), .fadeOut(withDuration: 0.4),
                        .rotate(toAngle: 0, duration: 0.2)]),
                .removeFromParent(),
            ]))
        }]))
    }

    private func splash(_ c: CupNode) {
        let g = CupPongArt.cupGeometry(cam: cam, spot: c.spot)
        let mouth = cam.project(Vec3(c.spot.x, P.cupHeight, c.spot.z))
        // Ripple in the mouth.
        let ring = SKShapeNode(ellipseOf: CGSize(width: g.radius * 0.6, height: g.radius * 0.6 * g.aspect))
        ring.strokeColor = CupPongArt.liquid.withAlphaComponent(0.9)
        ring.lineWidth = 1.5
        ring.fillColor = .clear
        ring.position = mouth
        ring.zPosition = c.mouth.zPosition + 0.15
        fxLayer.addChild(ring)
        ring.run(.sequence([.group([.scale(to: 2.6, duration: 0.45), .fadeOut(withDuration: 0.45)]), .removeFromParent()]))
        // Droplets.
        let colors = [CupPongArt.liquid, UIColor.white, Theme.Dusk.gold]
        for k in 0..<12 {
            let d = SKShapeNode(circleOfRadius: CGFloat.random(in: 1.2...2.4))
            d.fillColor = colors[k % colors.count]
            d.strokeColor = .clear
            d.position = mouth
            d.zPosition = Z.aboveCups + 1
            fxLayer.addChild(d)
            let vx = CGFloat.random(in: -1...1) * g.radius * 1.4
            let vy = CGFloat.random(in: 0.8...1.6) * g.radius * 1.6
            let dur = 0.5
            let path = CGMutablePath()
            path.move(to: .zero)
            path.addQuadCurve(to: CGPoint(x: vx * 1.4, y: -g.radius * 0.2), control: CGPoint(x: vx * 0.7, y: vy * 1.6))
            d.run(.sequence([.group([.follow(path, asOffset: true, orientToPath: false, duration: dur),
                                     .sequence([.wait(forDuration: dur * 0.5), .fadeOut(withDuration: dur * 0.5)])]),
                             .removeFromParent()]))
        }
        Motion.burst(at: CGPoint(x: mouth.x, y: mouth.y + g.radius * 0.4), in: fxLayer,
                     colors: [Theme.Dusk.mint, Theme.Dusk.gold, .white], count: 14, radius: g.radius * 2.2, dotSize: 2.2,
                     zPosition: Z.aboveCups + 1)
    }

    private func wobble(_ c: CupNode, strength: CGFloat) {
        let a = 0.05 + 0.07 * strength
        c.root.removeAction(forKey: "wobble")
        c.root.run(.sequence([.rotate(toAngle: a, duration: 0.05),
                              .customAction(withDuration: 0.5) { node, t in
                                  let u = t / 0.5
                                  node.zRotation = a * CGFloat(cos(Double(u) * 18)) * (1 - u) * (1 - u)
                              },
                              .rotate(toAngle: 0, duration: 0.02)]), withKey: "wobble")
    }

    private func sparks(at p: CGPoint, count: Int) {
        for k in 0..<count {
            let d = SKShapeNode(circleOfRadius: 1.3)
            d.fillColor = k % 2 == 0 ? .white : Theme.Dusk.glow
            d.strokeColor = .clear
            d.position = p
            d.zPosition = Z.aboveCups + 1
            fxLayer.addChild(d)
            let a = CGFloat(k) / CGFloat(count) * .pi + CGFloat.random(in: -0.2...0.2)
            let r = CGFloat.random(in: 10...18)
            let mv = SKAction.moveBy(x: cos(a) * r, y: sin(a) * r * 0.8, duration: 0.35)
            mv.timingMode = .easeOut
            d.run(.sequence([.group([mv, .fadeOut(withDuration: 0.35)]), .removeFromParent()]))
        }
    }

    private func ripple(at p: Vec3, color: UIColor, radius: Double, z: CGFloat) {
        let c = cam.project(p)
        let s = cam.scale(p) * CGFloat(radius)
        let ring = SKShapeNode(ellipseOf: CGSize(width: s * 2, height: s * 2 * 0.32))
        ring.strokeColor = color
        ring.lineWidth = 1.2
        ring.position = c
        ring.zPosition = z
        fxLayer.addChild(ring)
        ring.run(.sequence([.group([.scale(to: 2.2, duration: 0.4), .fadeOut(withDuration: 0.4)]), .removeFromParent()]))
    }

    /// Small frosted pill with a short message, rising and fading.
    private func floatLabel(_ text: String, at p: CGPoint, color: UIColor) {
        fxLayer.childNode(withName: "float")?.removeFromParent()
        let label = SKLabelNode()
        label.attributedText = NSAttributedString(string: text, attributes: [
            .font: Theme.pro(14, .semibold), .foregroundColor: color,
        ])
        label.verticalAlignmentMode = .center
        let w = label.frame.width + 26, h: CGFloat = 30
        let pill = SKShapeNode(rect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: h / 2)
        pill.fillColor = Theme.Dusk.ink.withAlphaComponent(0.55)
        pill.strokeColor = UIColor(white: 1, alpha: 0.12)
        pill.lineWidth = 1
        pill.addChild(label)
        pill.name = "float"
        pill.position = p
        pill.zPosition = Z.aboveCups + 5
        pill.alpha = 0
        fxLayer.addChild(pill)
        pill.run(.sequence([
            .group([Motion.popIn(duration: 0.4), .moveBy(x: 0, y: 10, duration: 0.4)]),
            .wait(forDuration: 0.6),
            .group([.fadeOut(withDuration: 0.3), .moveBy(x: 0, y: 6, duration: 0.3)]),
            .removeFromParent(),
        ]))
    }

    private func celebrate(_ state: R.State) {
        guard case .win = state.result else { return }
        let c = rackCenter
        Motion.burst(at: c, in: fxLayer, colors: [Theme.Dusk.gold, Theme.Dusk.mint, Theme.Dusk.glow, .white],
                     count: 36, radius: 110, dotSize: 3, zPosition: Z.aboveCups + 2)
        floatLabel("Rack cleared", at: CGPoint(x: c.x, y: c.y + 20), color: Theme.Dusk.gold)
        if !quiet { hapticNotify(.success) }
        playSound(.sparkle)
    }

    // MARK: Input

    private var canThrow: Bool {
        isInputEnabled && ballReady && activeFlight == nil && pendingLaunch == nil && (shownState?.result == nil)
    }

    override func inputEnabledChanged() {
        if !isInputEnabled { cancelSwipe() }
        // Our turn starts after watching the friend's: bring in the rack we throw at.
        if isInputEnabled, activeFlight == nil, let s = shownState, rackOwner != target(of: s) {
            show(s)
        }
        updateHint()
    }

    private func updateHint() {
        let on = canThrow && swipeDown == nil && !hasThrown
        hint.removeAction(forKey: "fade")
        hint.run(.fadeAlpha(to: on ? 1 : 0, duration: on ? 0.35 : 0.15), withKey: "fade")
    }

    private func beginSwipe(_ t: UITouch, _ event: UIEvent?) {
        guard canThrow, swipeDown == nil else { return }
        let p = t.location(in: self)
        guard p.y < area.minY + area.height * 0.6 else { return }
        flicks.autoReleaseDistance = max(160, size.height * 0.45)  // fire on LIFT: an early release measured the accelerating start (airballs)
        flicks.cancelledSpeedFloor = CGFloat(P.idealFlick) * size.height
        flicks.begin(t, event, in: self)
        swipeDown = p
        updateHint()
    }

    private func moveSwipe(_ t: UITouch, _ event: UIEvent?) {
        guard swipeDown != nil else { return }
        if let f = flicks.move(t, event, in: self) { return shoot(f) }
        dragTo(t.location(in: self))
    }

    private func endSwipe(_ t: UITouch, _ event: UIEvent?) {
        guard swipeDown != nil else { return }
        if let f = flicks.end(t, event, in: self) { return shoot(f) }
        swipeDown = nil
        snapBack()
    }

    /// Messages took the touch: throw anyway if the finger was clearly flicking.
    private func touchStolen() {
        guard swipeDown != nil else { return }
        if let f = flicks.cancel() { return shoot(f) }
        swipeDown = nil
        snapBack()
    }

    /// Visual only: the ball follows the finger a little.
    private func dragTo(_ p: CGPoint) {
        guard let down = swipeDown else { return }
        let d = CGPoint(x: p.x - down.x, y: p.y - down.y)
        let len = hypot(d.x, d.y), maxLen = ballSide * 0.9
        let k = len > 0 ? min(0.5, maxLen / len) : 0
        dragOffset = CGPoint(x: d.x * k, y: d.y * k)
    }

    private func shoot(_ f: FlickTracker.Flick) {
        swipeDown = nil
        guard let seat = localSeat, let state = shownState, canThrow else { return snapBack() }
        let h = max(1, size.height)
        let v = f.vector(over: Self.flickWindow)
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
        let move = R.Move(sx: sx, sy: sy, ms: ms)
        #if DEBUG
        print("CUP-FLICK trigger=\(f.trigger) speed=\(String(format: "%.2f", f.speed / h)) h/s dir=(\(String(format: "%.2f", f.direction.dx)), \(String(format: "%.2f", f.direction.dy))) move=\(move)")
        #endif
        guard R.validate(move, by: seat, in: state).isOK else { return snapBack() }
        submittingOwnFlick = true
        hasThrown = true
        submit(move)
        submittingOwnFlick = false
        if activeFlight == nil && pendingLaunch == nil { snapBack() }
    }

    private func cancelSwipe() {
        guard swipeDown != nil else { return }
        flicks.reset()
        swipeDown = nil
        snapBack()
    }

    private func snapBack() {
        let from = dragOffset
        restBall.removeAction(forKey: "snap")
        restBall.run(.customAction(withDuration: 0.2) { [weak self] _, t in
            let u = max(0, 1 - t / 0.2)
            self?.dragOffset = CGPoint(x: from.x * u * u, y: from.y * u * u)
        }, withKey: "snap")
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
    /// `-cupDemo flick`  throws every ready ball with a scripted flick through the same FlickTracker + shoot path.
    ///                   Aim: `-cupDemoSlot 5` (a cup slot; default cycles through the standing cups), or raw
    ///                   `-cupDemoSx 0.02 -cupDemoSy 0.30 -cupDemoMs 120` (stroke in scene heights).
    /// `-cupDemo aim`    freezes a drag in progress (shows the affordance).
    /// `-cupSlow 0.3` slow motion; `-cupFreeze 0.4` freezes each live throw at that time; `-cupForceReplay YES`.
    private func runDemoIfNeeded() {
        let d = UserDefaults.standard
        guard let mode = d.string(forKey: "cupDemo"), canThrow, swipeDown == nil, !demoPending else { return }
        let h = size.height
        switch mode {
        case "aim":
            guard demoCount == 0 else { return }
            demoCount += 1
            let rp = restPoint
            swipeDown = rp
            dragTo(CGPoint(x: rp.x + 6, y: rp.y + h * 0.12))
            updateHint()
        case "flick":
            demoPending = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self else { return }
                self.demoPending = false
                guard self.canThrow, let state = self.shownState else { return }
                let ms = d.object(forKey: "cupDemoMs") == nil ? 120 : d.double(forKey: "cupDemoMs")
                var sx = d.double(forKey: "cupDemoSx"), sy = d.object(forKey: "cupDemoSy") == nil ? 0.30 : d.double(forKey: "cupDemoSy")
                if d.object(forKey: "cupDemoSy") == nil {
                    // Aim at a cup: the ideal move, stretched to a stroke of `ms`.
                    let rack = state.racks[self.target(of: state)].sorted()
                    let want = d.object(forKey: "cupDemoSlot") == nil ? nil : d.integer(forKey: "cupDemoSlot")
                    let slot = want.flatMap { rack.contains($0) ? $0 : nil } ?? rack[self.demoCount % max(1, rack.count)]
                    let sp = P.spot(slot)
                    let m = R.flick(toward: sp.x, sp.z, ms: 80)
                    sx = Double(m.sx) / 1000 * ms / 80
                    sy = Double(m.sy) / 1000 * ms / 80
                }
                self.demoCount += 1
                let start = self.restPoint
                let t0 = CACurrentMediaTime()
                self.flicks.autoReleaseDistance = nil
                self.flicks.begin(at: start, time: t0)
                self.swipeDown = start
                let steps = 12
                var flick: FlickTracker.Flick?
                for k in 1...steps {
                    let u = CGFloat(k) / CGFloat(steps)
                    let p = CGPoint(x: start.x + CGFloat(sx) * h * u, y: start.y + CGFloat(sy) * h * u)
                    if k < steps { _ = self.flicks.move(to: p, time: t0 + ms / 1000 * Double(u)) }
                    else { flick = self.flicks.end(at: p, time: t0 + ms / 1000) }
                }
                if let flick { self.shoot(flick) } else { self.swipeDown = nil; self.snapBack() }
            }
        default:
            break
        }
    }
    #endif
}
