import SpriteKit

/// PLACEHOLDER stage (stage 1 of 3): simple shapes, correct perspective + physics playback + swipe input.
/// The art pass replaces the drawing; keep the input/animation contract described in NOTES.md.
final class HoopsStage: GameStage<HoopsRules> {
    typealias R = HoopsRules
    typealias P = HoopsPhysics

    // Camera (rendering only — any math is fine here).
    private let camY = 2.4, camZ = -3.5
    private var focal: CGFloat = 1000
    private var horizonY: CGFloat = 0
    private var centerX: CGFloat = 0

    private let background = SKSpriteNode()
    private let floorNode = SKShapeNode()
    private let board = SKShapeNode()
    private let target = SKShapeNode()
    private let backRim = SKShapeNode()
    private let frontRim = SKShapeNode()
    private let net = SKShapeNode()
    private let hoop = SKNode()
    private let ball = SKSpriteNode()
    private let shadow = SKShapeNode(ellipseOf: CGSize(width: 40, height: 12))
    private let hint = SKLabelNode()
    private let status = SKLabelNode()
    private var pips: [SKShapeNode] = []

    // Idle hoop motion (ticks since the ball became ready).
    private var readyTime: TimeInterval?
    private var lastUpdate: TimeInterval?
    private var idleTicks: Double = 0
    private var idleMotion: HoopsHoopMotion = .still

    // Playback.
    private var playing: HoopsShot?
    private var playElapsed: Double = 0
    private var nextEvent = 0
    private var playCompletion: (() -> Void)?
    private var playMove: R.Move?

    // Touch.
    private var touchStart: (CGPoint, TimeInterval)?

    override func setUp() {
        background.zPosition = -100
        addChild(background)
        floorNode.zPosition = -90
        floorNode.fillColor = UIColor(hex: 0xC98A4B)
        floorNode.strokeColor = .clear
        addChild(floorNode)
        addChild(hoop)
        board.zPosition = 10
        board.fillColor = UIColor(white: 1, alpha: 0.92)
        board.strokeColor = UIColor(hex: 0x9AA7BD)
        board.lineWidth = 3
        hoop.addChild(board)
        target.zPosition = 11
        target.strokeColor = UIColor(hex: 0xF0421C)
        target.lineWidth = 3
        hoop.addChild(target)
        backRim.zPosition = 12
        backRim.strokeColor = UIColor(hex: 0xC2410A)
        backRim.lineWidth = 4
        hoop.addChild(backRim)
        net.zPosition = 13
        net.strokeColor = UIColor(white: 1, alpha: 0.85)
        net.lineWidth = 1.5
        hoop.addChild(net)
        frontRim.zPosition = 30
        frontRim.strokeColor = UIColor(hex: 0xFF5A12)
        frontRim.lineWidth = 5
        hoop.addChild(frontRim)
        shadow.fillColor = UIColor(white: 0, alpha: 0.3)
        shadow.strokeColor = .clear
        shadow.zPosition = -80
        addChild(shadow)
        ball.zPosition = 20
        addChild(ball)
        for i in 0..<5 {
            let pip = SKShapeNode(circleOfRadius: 8)
            pip.lineWidth = 2
            pip.zPosition = 50
            pip.name = "pip\(i)"
            pips.append(pip)
            addChild(pip)
        }
        for label in [hint, status] {
            label.fontName = Theme.skFontName(.heavy)
            label.fontColor = UIColor(white: 1, alpha: 0.75)
            label.zPosition = 60
            addChild(label)
        }
        hint.fontSize = 16
        status.fontSize = 14
    }

    override func layoutStage() {
        background.texture = GameArt.texture("hoops-bg-ph", size: size, scale: 1) { ctx, rect in
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x1A1440), UIColor(hex: 0x05030F)],
                                   start: .zero, end: CGPoint(x: 0, y: rect.height))
        }
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)

        // Fit: release point at 16% of the play area, rim at 60%.
        let area = playArea
        let rimTerm = (P.rimHeight - camY) / (P.rimZ - camZ)
        let relTerm = (P.release.y - camY) / (P.release.z - camZ)
        focal = min(area.height * 0.44 / CGFloat(rimTerm - relTerm),
                    area.width * 0.8 * CGFloat(P.boardZ - camZ) / CGFloat(2 * P.boardHalfWidth))
        horizonY = area.minY + area.height * 0.6 - focal * CGFloat(rimTerm)
        centerX = area.midX

        let floorPath = CGMutablePath()
        let a = project(Vec3(-6, 0, 0.5)), b = project(Vec3(6, 0, 0.5)), c = project(Vec3(6, 0, 9)), d = project(Vec3(-6, 0, 9))
        floorPath.addLines(between: [a, b, c, d])
        floorPath.closeSubpath()
        floorNode.path = floorPath

        rebuildHoopShapes()
        let pipY = area.minY + 22
        for (i, pip) in pips.enumerated() { pip.position = CGPoint(x: area.midX + CGFloat(i - 2) * 26, y: pipY) }
        hint.position = CGPoint(x: area.midX, y: area.minY + 44)
        status.position = CGPoint(x: area.midX, y: area.minY + 64)
        if let s = shownState, playing == nil { show(s) }
    }

    // MARK: Projection

    private func depth(_ z: Double) -> CGFloat { CGFloat(max(0.3, z - camZ)) }

    private func project(_ p: Vec3) -> CGPoint {
        let d = depth(p.z)
        return CGPoint(x: centerX + focal * CGFloat(p.x) / d, y: horizonY + focal * CGFloat(p.y - camY) / d)
    }

    private func scale(at z: Double) -> CGFloat { focal / depth(z) }

    /// Hoop shapes are built at hoopX = 0; the `hoop` node is shifted for motion.
    private func rebuildHoopShapes() {
        let bl = project(Vec3(-P.boardHalfWidth, P.boardBottom, P.boardZ))
        let tr = project(Vec3(P.boardHalfWidth, P.boardTop, P.boardZ))
        board.path = CGPath(roundedRect: CGRect(x: bl.x, y: bl.y, width: tr.x - bl.x, height: tr.y - bl.y),
                            cornerWidth: 6, cornerHeight: 6, transform: nil)
        let tbl = project(Vec3(-P.targetHalfWidth, P.targetBottom, P.boardZ))
        let ttr = project(Vec3(P.targetHalfWidth, P.targetTop, P.boardZ))
        target.path = CGPath(rect: CGRect(x: tbl.x, y: tbl.y, width: ttr.x - tbl.x, height: ttr.y - tbl.y), transform: nil)

        func ring(_ from: Double, _ to: Double) -> CGPath {
            let path = CGMutablePath()
            for i in 0...24 {
                let a = from + (to - from) * Double(i) / 24
                let pt = project(Vec3(P.rimRadius * Foundation.cos(a), P.rimHeight, P.rimZ + P.rimRadius * Foundation.sin(a)))
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            return path
        }
        backRim.path = ring(0, .pi)          // z > rimZ: far half
        frontRim.path = ring(.pi, 2 * .pi)   // near half
        let netPath = CGMutablePath()
        for i in 0..<12 {
            let a = Double(i) / 12 * 2 * .pi
            let top = project(Vec3(P.rimRadius * Foundation.cos(a), P.rimHeight, P.rimZ + P.rimRadius * Foundation.sin(a)))
            let bottom = project(Vec3(P.netBottomRadius * Foundation.cos(a), P.rimHeight - P.netDepth,
                                      P.rimZ + P.netBottomRadius * Foundation.sin(a)))
            netPath.move(to: top)
            netPath.addLine(to: bottom)
        }
        net.path = netPath
        let side = scale(at: 0) * CGFloat(P.ballRadius * 2)
        ball.texture = GameArt.texture("hoops-ball-ph", size: CGSize(width: 96, height: 96)) { ctx, rect in
            HoopsGame.drawBall(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2 - 1)
        }
        ball.size = CGSize(width: side, height: side)
    }

    private func placeHoop(_ x: Double) {
        hoop.position = CGPoint(x: focal * CGFloat(x) / depth(P.rimZ), y: 0)
    }

    private func placeBall(_ p: Vec3) {
        ball.position = project(p)
        let side = scale(at: p.z) * CGFloat(P.ballRadius * 2)
        ball.size = CGSize(width: side, height: side)
        // Layering: in front of the front rim, between the rim halves, or behind the board.
        if p.z < P.rimZ - P.rimRadius - 0.04 { ball.zPosition = 40 }
        else if p.z > P.boardZ { ball.zPosition = 5 }
        else { ball.zPosition = 20 }
        let sh = project(Vec3(p.x, 0, p.z))
        shadow.position = sh
        let k = scale(at: p.z) * CGFloat(P.ballRadius) / 20
        shadow.setScale(max(0.05, k))
        shadow.alpha = CGFloat(max(0.15, 1 - p.y / 5))
    }

    // MARK: State

    override func show(_ state: R.State) {
        playing = nil
        idleMotion = R.hoopMotion(in: state)
        idleTicks = 0
        readyTime = nil
        placeHoop(idleMotion.x(atTick: 0))
        placeBall(P.release)
        ball.alpha = 1
        updatePips(state.turn, total: R.balls(inRound: state.round))
        status.text = R.scoreboard(of: state).status
        updateHint()
    }

    private func updatePips(_ results: [Int], total: Int) {
        for (i, pip) in pips.enumerated() {
            pip.isHidden = i >= total
            if i < results.count {
                pip.fillColor = results[i] == R.swish ? Theme.gold : (results[i] == R.make ? Theme.go : UIColor(white: 0.3, alpha: 1))
                pip.strokeColor = .white
            } else {
                pip.fillColor = UIColor(hex: 0xF26A1B, alpha: 0.35)
                pip.strokeColor = UIColor(white: 1, alpha: 0.5)
            }
        }
    }

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        let shot = P.simulate(move, motion: R.hoopMotion(in: before), full: true)
        playing = shot
        playMove = move
        playElapsed = 0
        nextEvent = 0
        hint.text = ""
        let res = shot.made ? (shot.swish ? R.swish : R.make) : R.miss
        playCompletion = { [weak self] in
            guard let self else { return }
            self.updatePips(before.turn + [res], total: R.balls(inRound: before.round))
            self.run(.wait(forDuration: 0.35)) {
                self.show(after)
                completion()
            }
        }
    }

    override func update(_ currentTime: TimeInterval) {
        let dt = min(0.05, currentTime - (lastUpdate ?? currentTime)) * Double(speed)
        lastUpdate = currentTime
        if let shot = playing {
            playElapsed += dt
            let fi = min(shot.frames.count - 1, Int(playElapsed * P.frameRate))
            let frame = shot.frames[max(0, fi)]
            placeBall(frame.ball)
            placeHoop(frame.hoopX)
            while nextEvent < shot.events.count, shot.events[nextEvent].frame <= fi {
                fire(shot.events[nextEvent])
                nextEvent += 1
            }
            if fi >= shot.frames.count - 1 {
                playing = nil
                let done = playCompletion
                playCompletion = nil
                done?()
            }
            return
        }
        if idleMotion.isMoving {
            idleTicks += dt * 60
            placeHoop(idleMotion.x(at: idleTicks / 60))
        }
    }

    private func fire(_ e: HoopsEvent) {
        switch e.kind {
        case .rim:
            haptic(.medium)
            popup("CLANK", color: UIColor(hex: 0xFFB072), at: project(e.position), size: 16)
        case .board:
            haptic(.light)
        case .floor:
            if e.strength > 2 { haptic(.soft) }
        case .make:
            haptic(.heavy)
            let at = project(Vec3(e.position.x, P.rimHeight + 0.5, P.rimZ))
            popup(e.strength > 0.5 ? "SWISH! +1" : "+1", color: e.strength > 0.5 ? Theme.gold : Theme.go, at: at, size: 30)
            net.run(.sequence([.scaleX(to: 1.0, y: 0.92, duration: 0.08), .scaleX(to: 1, y: 1, duration: 0.2)]))
        }
    }

    private func popup(_ text: String, color: UIColor, at p: CGPoint, size: CGFloat) {
        let l = SKLabelNode(text: text)
        l.fontName = Theme.skFontName(.heavy)
        l.fontSize = size
        l.fontColor = color
        l.position = p
        l.zPosition = 70
        addChild(l)
        l.run(.sequence([.group([.moveBy(x: 0, y: 50, duration: 0.8), .sequence([.wait(forDuration: 0.4), .fadeOut(withDuration: 0.4)])]),
                         .removeFromParent()]))
    }

    override func inputEnabledChanged() { updateHint() }

    private func updateHint() {
        hint.text = isInputEnabled && playing == nil ? "Flick the ball up to shoot" : ""
    }

    // MARK: Input

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isInputEnabled, playing == nil, let t = touches.first else { return }
        let p = t.location(in: self)
        guard hypot(p.x - ball.position.x, p.y - ball.position.y) < max(60, ball.size.width) else { return }
        touchStart = (p, t.timestamp)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { touchStart = nil }
        guard isInputEnabled, playing == nil, let t = touches.first, let start = touchStart else { return }
        let p = t.location(in: self)
        let h = max(1, size.height)
        let sx = Int(((p.x - start.0.x) / h * 1000).rounded())
        let sy = Int(((p.y - start.0.y) / h * 1000).rounded())
        let ms = Int(((t.timestamp - start.1) * 1000).rounded())
        let tick = Int(idleTicks) % max(1, idleMotion.periodTicks)
        let move = R.Move(sx: max(R.sxRange.lowerBound, min(R.sxRange.upperBound, sx)), sy: min(R.syRange.upperBound, sy),
                          ms: max(R.msRange.lowerBound, min(R.msRange.upperBound, ms)), t: tick)
        guard sy >= 40, let seat = localSeat, let state = shownState, R.validate(move, by: seat, in: state).isOK else { return }
        submit(move)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchStart = nil }
}
