import SpriteKit

/// Burrow Bop on screen: an arcade cabinet in a calm game room; its screen shows a tiny meadow with nine burrows.
/// Rendering + live input only — scoring is `BurrowBopRules.Play`, the same scorer `apply` uses.
///
/// Flow on my turn: intro card ("TAP TO START" / START button) -> 3 · 2 · 1 · GO! -> 20 s live round on the stage
/// clock -> TIME! -> `submit` (raw taps) -> `animate` shows the round summary. A friend's round (and the Lab bot's)
/// is REPLAYED by `animate`: moles pop on the same schedule and the recorded taps swing the mallet at their times.
/// A friend's round opens on the REVEAL card instead (score-attack: their points count up, both players' totals,
/// "Watch replay" plays the full round, anything else / a few seconds -> my round's intro).
///
/// Anti-redo: the taps of a live round are saved locally (UserDefaults, per match seed + step) from GO on. If the round
/// is reopened after an interruption (Messages collapsed, app killed), no fresh round is offered: "Round interrupted"
/// and the recorded taps are submitted as the move.
///
/// DEBUG Lab flags: `-burrowDemo fast|frenzy|hit|reveal|countdown|summary|interrupted|board` (instead of the intro on my
/// turn; demo rounds replay a bot round and never submit), `-burrowFreeze S` (freeze S s into the demo round),
/// `-burrowSpeed X` (replays X times faster, for quick `-auto YES` runs).
final class BurrowBopStage: GameStage<BurrowBopRules> {
    typealias R = BurrowBopRules
    typealias A = BurrowBopArt

    // MARK: Nodes

    private let content = SKNode()
    private let room = SKSpriteNode()
    private let cabinet = SKSpriteNode()
    private let marquee = SKSpriteNode()
    private let screen = SKSpriteNode()
    private let startButton = SKSpriteNode()
    private let field = SKNode()
    private let fx = SKNode()
    private let overlay = SKNode()
    private let timeDisplay = BurrowBopDisplay(digits: 2, title: "TIME")
    private let scoreDisplay = BurrowBopDisplay(digits: 3, title: "SCORE")
    private let roundSmall = SKLabelNode()
    private let roundBig = SKLabelNode()
    private var burrows: [BurrowBopBurrow] = []

    // MARK: Layout

    private var screenRect = CGRect.zero
    private var fieldRect = CGRect.zero
    private var barRect = CGRect.zero
    private var layoutKey = ""

    // MARK: Round state

    private enum Phase { case idle, intro, countdown, live, replay, timeUp, summary, interrupted, board, reveal }
    private var phase: Phase = .idle
    private var clock: Double = 0
    private var lastTime: TimeInterval?
    private var pops: [R.Pop] = []
    private var holePops: [[Int]] = Array(repeating: [], count: R.holeCount)
    private var play = R.Play(pops: [])
    private var log = R.TapLog()
    private var bopTimes: [Int: Int] = [:]
    private var replayMove: R.Move?
    private var replayCursor = 0
    private var roundIndex = 0
    private var roundStep = 0
    private var shownSecond = -1
    private var generation = 0
    private var pendingCompletion: (() -> Void)?
    private var pendingAfter: R.State?
    /// The last round played live on this stage (its own `animate` shows the summary instead of a replay).
    private var liveDone: (step: Int, move: R.Move)?
    private var rebuildOverlay: (() -> Void)?
    private var frozen = false
    /// Next pop (sorted by rise time) whose "pop" sound hasn't played yet.
    private var popSoundCursor = 0

    private var viewer: Seat { localSeat ?? 0 }

    private var replaySpeed: Double {
        #if DEBUG
        return debugSpeed
        #else
        return 1
        #endif
    }

    // MARK: Setup

    override func setUp() {
        backgroundColor = A.pal.wallTop
        addChild(content)
        room.anchorPoint = .zero
        room.zPosition = -20
        cabinet.anchorPoint = .zero
        cabinet.zPosition = -10
        marquee.zPosition = -9
        screen.anchorPoint = .zero
        screen.zPosition = -8
        startButton.zPosition = -7
        field.zPosition = 0
        fx.zPosition = 60
        overlay.zPosition = 80
        for n in [room, cabinet, marquee, screen, startButton, field, fx, overlay, timeDisplay, scoreDisplay, roundSmall, roundBig] as [SKNode] {
            content.addChild(n)
        }
        timeDisplay.zPosition = 50
        scoreDisplay.zPosition = 50
        for l in [roundSmall, roundBig] {
            l.zPosition = 50
            l.verticalAlignmentMode = .center
            l.horizontalAlignmentMode = .center
        }
        for i in 0..<R.holeCount {
            let b = BurrowBopBurrow()
            b.zBase = CGFloat(10 + (i / R.columns) * 10)   // nearer rows draw over farther ones
            field.addChild(b.node)
            burrows.append(b)
        }
    }

    override func didMove(to view: SKView) {
        super.didMove(to: view)
        view.isMultipleTouchEnabled = true
    }

    override func layoutStage() {
        let a = playArea
        guard a.width > 60, a.height > 160 else { return }
        let cabW = min(a.width - 14, 470).rounded()
        let side = max(12, min(22, (cabW * 0.05).rounded()))
        let fm: CGFloat = cabW < 380 ? 7 : 9
        let depth = max(8, min(13, (cabW * 0.03).rounded()))
        let bz: CGFloat = 7
        let mH = max(40, min(64, (cabW * 0.14).rounded()))
        let topCap: CGFloat = 10, under: CGFloat = 12
        let planeTop = (depth * 1.2).rounded(), planeBottom = (depth * 0.8).rounded()
        let aboveScreen = topCap + mH + under + planeTop + bz
        let screenW = cabW - 2 * (side + fm + depth + bz)
        let top = a.maxY - 6
        // The screen ends above the panel zone (the Send / result card) when there's room.
        var screenBottom = a.minY + Self.panelZone + 16
        var screenH = top - aboveScreen - screenBottom
        if screenH < 220 {
            screenBottom = max(a.minY + 80, top - aboveScreen - 220)
            screenH = top - aboveScreen - screenBottom
        }
        screenH = max(120, min(screenH, (screenW * 1.05).rounded())).rounded()
        let cx = a.midX.rounded()
        let sr = CGRect(x: cx - screenW / 2, y: screenBottom.rounded(), width: screenW, height: screenH)
        let bezel = sr.insetBy(dx: -bz, dy: -bz)
        let opening = CGRect(x: bezel.minX - depth, y: bezel.minY - planeBottom, width: bezel.width + 2 * depth,
                             height: bezel.height + planeBottom + planeTop)
        let mW = cabW - 2 * side - 2 * fm - 10
        let mq = CGRect(x: cx - mW / 2, y: opening.maxY + under, width: mW, height: mH)
        let cab = CGRect(x: cx - cabW / 2, y: 0, width: cabW, height: mq.maxY + topCap)
        let deckTop = opening.minY - fm * 0.5
        let deckH = max(30, min(62, deckTop * 0.32)).rounded()
        let deckBottom = deckTop - deckH
        let lipBottom = deckBottom - 10

        let key = "\(Int(size.width))x\(Int(size.height))|\(Int(a.minY))|\(Int(a.height))"
        screenRect = sr
        let barH = max(40, min(58, (screenW * 0.17).rounded()))
        barRect = CGRect(x: sr.minX, y: sr.maxY - barH, width: sr.width, height: barH)
        fieldRect = CGRect(x: sr.minX, y: sr.minY, width: sr.width, height: sr.height - barH)

        func local(_ r: CGRect) -> CGRect { CGRect(x: r.minX - cab.minX, y: cab.maxY - r.maxY, width: r.width, height: r.height) }
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height) }
        if key != layoutKey {
            layoutKey = key
            room.texture = A.room(size, cab: flip(cab), marquee: flip(mq), wallTop: size.height - a.maxY)
            room.size = size
            let geo = A.CabinetGeo(size: cab.size, side: side, marquee: local(mq), opening: local(opening), bezel: local(bezel),
                                   screen: local(sr), deckTop: cab.maxY - deckTop, deckBottom: cab.maxY - deckBottom,
                                   lipBottom: cab.maxY - lipBottom)
            cabinet.texture = A.cabinet(geo)
            cabinet.size = cab.size
            cabinet.position = cab.origin
            marquee.texture = A.marquee(mq.size)
            marquee.size = mq.size
            marquee.position = CGPoint(x: mq.midX, y: mq.midY)
            screen.texture = A.screen(sr.size, barH: barH)
            screen.size = sr.size
            screen.position = sr.origin
            let sb = CGSize(width: (min(120, cabW * 0.26)).rounded(), height: (deckH * 0.62).rounded())
            startButton.size = sb
            startButton.position = CGPoint(x: cx, y: deckBottom + deckH * 0.5)
            startButton.texture = A.startButton(sb, lit: false)
        }

        // Display bar: TIME left, SCORE right, round in the middle.
        let ph = barH - 12
        let tw = timeDisplay.layout(height: ph)
        let sw = scoreDisplay.layout(height: ph)
        timeDisplay.position = CGPoint(x: barRect.minX + 6 + tw / 2, y: barRect.midY)
        scoreDisplay.position = CGPoint(x: barRect.maxX - 6 - sw / 2, y: barRect.midY)
        let midX = (barRect.minX + 6 + tw + barRect.maxX - 6 - sw) / 2
        roundSmall.position = CGPoint(x: midX, y: barRect.midY + ph * 0.24)
        roundBig.position = CGPoint(x: midX, y: barRect.midY - ph * 0.16)

        // Burrows: 3 x 3, farther rows smaller and closer together (perspective).
        let f = fieldRect
        let wFront = min(f.width * 0.235, f.height * 0.29, 104).rounded()
        let rowScale: [CGFloat] = [0.8, 0.9, 1], rowPitch: [CGFloat] = [0.28, 0.305, 0.33]
        let rowY: [CGFloat] = [0.69, 0.425, 0.155]   // back, middle, front (fraction of the field height)
        for (i, b) in burrows.enumerated() {
            let row = min(2, i / R.columns)
            let col = CGFloat(i % R.columns - 1)
            let x = f.midX + col * f.width * rowPitch[row]
            let y = f.minY + f.height * rowY[row]
            b.layout(center: CGPoint(x: x.rounded(), y: y.rounded()), width: (wFront * rowScale[row]).rounded())
        }
        renderMoles(Int(clock * 1000))
        updateRoundLabels()
        rebuildOverlay?()
    }

    // MARK: Host hooks

    override func show(_ state: R.State) {
        let c = pendingCompletion
        pendingCompletion = nil
        guard fieldRect.width > 0 else { c?(); return }
        reset()
        if state.result != nil || R.phase(of: state).isFinished {
            showBoard(state)
        } else if R.phase(of: state).activeSeat == viewer, localSeat != nil {
            roundIndex = R.slot(state.step).round
            idleScreen(state)
            if isInputEnabled { enterTurn(state) }
        } else {
            showBoard(state)
        }
        c?()
    }

    override func inputEnabledChanged() {
        guard let s = shownState else { return }
        if isInputEnabled {
            guard pendingCompletion == nil else { return }
            if phase == .idle || phase == .board || phase == .summary || phase == .reveal { enterTurn(s) }
        } else {
            switch phase {
            case .live:
                // Interrupted mid-round: the saved taps stay (reopening submits them).
                reset()
                idleScreen(s)
            case .intro, .countdown, .interrupted:
                reset()
                idleScreen(s)
            default: break
            }
        }
    }

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        if seat == localSeat { BurrowBopRoundStore.clear(BurrowBopRoundStore.id(before)) }
        guard before.step >= 0, before.step < R.stepCount else { show(after); completion(); return }
        let wasLive = !isReplay && liveDone?.step == before.step && liveDone?.move == move && seat == localSeat
        liveDone = nil
        if wasLive {
            pendingCompletion = completion
            pendingAfter = after
            let tally = R.tally(after, round: R.order[before.step].round, seat: seat) ?? play.tally
            showSummary(tally, seat: seat, round: R.order[before.step].round, live: true)
            finishAfterSummary(gen: generation)
        } else if let me = localSeat, seat != me {
            showReveal(move, seat: seat, before: before, after: after, completion: completion)
        } else {
            startReplay(move, seat: seat, step: before.step, seed: before.seed, after: after, completion: completion)
        }
    }

    // MARK: Turn entry

    private func idleScreen(_ state: R.State) {
        phase = .idle
        roundIndex = R.slot(state.step).round
        updateRoundLabels()
        timeDisplay.set(R.roundMs / 1000, color: A.pal.timeDigit)
        scoreDisplay.set(0, color: A.pal.scoreDigit)
        hideMoles()
    }

    private func enterTurn(_ state: R.State) {
        guard isInputEnabled, state.result == nil, state.step >= 0, state.step < R.stepCount,
              R.order[state.step].seat == viewer else { return }
        reset()
        roundStep = state.step
        roundIndex = R.order[state.step].round
        loadPops(seed: state.seed, round: roundIndex, seat: viewer)
        idleScreen(state)
        #if DEBUG
        if runDebugDemo(state) { return }
        #endif
        if let saved = BurrowBopRoundStore.load(BurrowBopRoundStore.id(state)) {
            showInterrupted(saved, state: state)
        } else {
            showIntro()
        }
    }

    private func loadPops(seed: MatchSeed, round: Int, seat: Seat) {
        pops = R.schedule(seed: seed, round: round, seat: seat)
        holePops = Array(repeating: [], count: R.holeCount)
        for (i, p) in pops.enumerated() where p.hole >= 0 && p.hole < R.holeCount { holePops[p.hole].append(i) }
        play = R.Play(pops: pops)
        log = R.TapLog()
        bopTimes = [:]
        clock = 0
        shownSecond = -1
        popSoundCursor = 0
    }

    // MARK: Sound

    /// The "arcade" track during a round (live and replayed): FAST at the track's own pace, FRENZY faster and fuller;
    /// the last 5 seconds bring every layer in.
    private func startRoundMusic(calm: Bool) {
        let frenzy = roundIndex > 0
        startMusic(.arcade, tempo: frenzy ? 158 : 140, intensity: calm ? 0.3 : (frenzy ? 0.72 : 0.55))
    }

    /// One soft pop per mole as it rises (panned toward its burrow); quieter in Frenzy (twice the moles).
    private func playPopSounds(_ ms: Int) {
        while popSoundCursor < pops.count, pops[popSoundCursor].upMs <= ms {
            let p = pops[popSoundCursor]
            popSoundCursor += 1
            guard ms - p.upMs < 200, p.hole >= 0, p.hole < burrows.count else { continue }
            let pitch: Float = p.kind == .gold ? 1.25 : (p.kind == .bomb ? 0.8 : 1)
            playSound(.pop, at: burrows[p.hole].center, volume: roundIndex > 0 ? 0.3 : 0.38, pitch: pitch)
        }
    }

    private func reset() {
        generation += 1
        phase = .idle
        reveal = nil
        frozen = false
        content.speed = 1
        overlay.removeAllChildren()
        overlay.removeAllActions()
        fx.removeAllChildren()
        rebuildOverlay = nil
        replayMove = nil
        startButton.removeAllActions()
        countdownShown = -1
        if startButton.size.width > 0 { startButton.texture = A.startButton(startButton.size, lit: false) }
    }

    // MARK: Intro / countdown / live

    private func showIntro() {
        phase = .intro
        let build = { [weak self] in
            guard let self else { return }
            self.overlay.removeAllChildren()
            let card = self.makeCard(height: min(self.fieldRect.height - 12, 190))
            let h = card.size.height, w = card.size.width
            let frenzy = self.roundIndex > 0
            var y = h / 2 - 20
            card.addChild(self.text("ROUND \(self.roundIndex + 1)", 11, .semibold, A.pal.textDim, kern: 1.8, at: CGPoint(x: 0, y: y)))
            y -= min(25, h * 0.14)
            card.addChild(self.text(frenzy ? "FRENZY" : "FAST", min(30, w * 0.1), .black, self.roundColor, kern: 1.5, at: CGPoint(x: 0, y: y)))
            y -= min(23, h * 0.13)
            card.addChild(self.text(frenzy ? "Twice the moles, half the time. Mind the bombs!" : "Bop every mole, skip the traps!",
                                    min(12.5, w * 0.042), .medium, A.pal.textDim, at: CGPoint(x: 0, y: y)))
            // Legend: every kind with its value.
            let kinds = R.Kind.allCases
            let gap = min(62, (w - 16) / CGFloat(kinds.count))
            let mw = min(40, h * 0.22, gap * 0.72)
            let legendY = -h / 2 + 30 + mw * 0.72
            for (i, k) in kinds.enumerated() {
                let x = (CGFloat(i) - CGFloat(kinds.count - 1) / 2) * gap
                let m = SKSpriteNode(texture: A.mole(mw, kind: k, bopped: false))
                m.anchorPoint = CGPoint(x: 0.5, y: 0)
                m.position = CGPoint(x: x, y: legendY - mw * 0.3)
                m.zPosition = 1
                card.addChild(m)
                let v = k.value
                card.addChild(self.text(v > 0 ? "+\(v)" : "−\(-v)", 13, .heavy, self.valueColor(k), at: CGPoint(x: x, y: legendY - mw * 0.3 - 9)))
            }
            let start = self.text("TAP TO START", 12, .bold, A.pal.text, kern: 2, at: CGPoint(x: 0, y: -h / 2 + 13))
            start.run(.repeatForever(.sequence([.fadeAlpha(to: 0.25, duration: 0.5), .fadeAlpha(to: 1, duration: 0.5)])))
            card.addChild(start)
        }
        rebuildOverlay = build
        build()
        overlay.alpha = 0
        overlay.run(.fadeIn(withDuration: 0.25))
        let lit = A.startButton(startButton.size, lit: true), dim = A.startButton(startButton.size, lit: false)
        startButton.run(.repeatForever(.sequence([.setTexture(lit), .wait(forDuration: 0.5), .setTexture(dim), .wait(forDuration: 0.5)])))
    }

    private func startCountdown() {
        guard phase == .intro, isInputEnabled else { return }
        haptic(.light)
        playSound(.tap)
        reset()
        loadPops(seed: shownState?.seed ?? MatchSeed(0), round: roundIndex, seat: viewer)
        phase = .countdown
        clock = 0
        startRoundMusic(calm: true)
        let lit = A.startButton(startButton.size, lit: true)
        startButton.texture = lit
        countdownStep(0)
    }

    private static let countdownBeats: [(at: Double, text: String)] = [(0, "3"), (0.8, "2"), (1.6, "1"), (2.4, "GO!")]
    private var countdownShown = -1

    private func countdownStep(_ i: Int) {
        guard i != countdownShown, i < Self.countdownBeats.count else { return }
        countdownShown = i
        overlay.removeAllChildren()
        let go = i == Self.countdownBeats.count - 1
        let s = min(fieldRect.height * 0.34, 110)
        let badge = SKSpriteNode(texture: A.card(CGSize(width: go ? s * 1.6 : s, height: s)))
        badge.position = CGPoint(x: fieldRect.midX, y: fieldRect.midY)
        overlay.addChild(badge)
        badge.addChild(text(Self.countdownBeats[i].text, s * (go ? 0.42 : 0.56), .black, go ? A.pal.scoreDigit : A.pal.timeDigit,
                            at: .zero))
        badge.setScale(0.7)
        badge.run(Motion.springScale(to: 1, duration: 0.4, damping: 0.55))
        if go {
            badge.run(.sequence([.wait(forDuration: 0.45), .group([.fadeOut(withDuration: 0.25), .scale(to: 1.15, duration: 0.25)]),
                                 .removeFromParent()]))
            haptic(.medium)
            playSound(.go)
        } else {
            hapticSelection()
            playSound(.tick)
        }
    }

    private func beginLive() {
        phase = .live
        clock = 0
        startRoundMusic(calm: false)
        startButton.texture = A.startButton(startButton.size, lit: false)
        if let s = shownState { BurrowBopRoundStore.save(BurrowBopRoundStore.id(s), log: log) }
    }

    private func liveTap(at p: CGPoint) {
        guard phase == .live, isInputEnabled else { return }
        guard let hole = hole(at: p) else { swing(at: p, mirror: p.x > screenRect.midX + 4); return }
        guard let t = log.add(t: Int(clock * 1000), hole: hole) else { return }
        if let s = shownState { BurrowBopRoundStore.save(BurrowBopRoundStore.id(s), log: log) }
        let hit = play.tap(t: t, hole: hole)
        tapFeedback(hole: hole, hit: hit, t: t, point: p, live: true)
    }

    private func endRound() {
        let gen = generation
        let wasLive = phase == .live
        phase = .timeUp
        renderMoles(R.roundMs + 1000)
        timeDisplay.set(0, color: A.pal.warnDigit)
        overlay.removeAllChildren()
        let s = min(fieldRect.height * 0.3, 96)
        let badge = SKSpriteNode(texture: A.card(CGSize(width: s * 2.1, height: s)))
        badge.position = CGPoint(x: fieldRect.midX, y: fieldRect.midY)
        badge.addChild(text("TIME!", s * 0.44, .black, A.pal.warnDigit, kern: 1, at: .zero))
        badge.setScale(0.7)
        badge.run(Motion.springScale(to: 1, duration: 0.4, damping: 0.55))
        overlay.addChild(badge)
        stopMusic(fade: 0.5)
        playSound(.go, volume: 0.8, pitch: 0.75)
        if wasLive {
            hapticNotify(.success)
            guard let state = shownState else { return }
            let move = R.Move(r: roundStep, t: log.t, h: log.h)
            run(.wait(forDuration: 0.9)) { [weak self] in
                guard let self, self.generation == gen else { return }
                self.liveDone = (state.step, move)
                self.submit(move)
            }
        } else {
            overlay.run(.sequence([.wait(forDuration: 0.8), .run { [weak self] in
                guard let self, self.generation == gen else { return }
                self.replayEnded()
            }]))
        }
    }

    // MARK: Interrupted

    private func showInterrupted(_ saved: R.Move, state: R.State) {
        phase = .interrupted
        var move = R.Move(r: state.step, t: saved.t, h: saved.h)
        if R.validate(move, by: viewer, in: state) != .ok { move = R.Move(r: state.step, t: [], h: []) }
        let tally = R.tally(of: move, pops: pops)
        let build = { [weak self] in
            guard let self else { return }
            self.overlay.removeAllChildren()
            let card = self.makeCard(height: min(self.fieldRect.height - 16, 150))
            let h = card.size.height, w = card.size.width
            card.addChild(self.text("ROUND \(self.roundIndex + 1)", 11, .semibold, A.pal.textDim, kern: 1.8, at: CGPoint(x: 0, y: h / 2 - 22)))
            card.addChild(self.text("ROUND INTERRUPTED", min(20, w * 0.065), .black, A.pal.warnDigit, kern: 1, at: CGPoint(x: 0, y: h / 2 - 48)))
            card.addChild(self.text("The game closed mid-round, so time ran out.", min(12.5, w * 0.04), .medium, A.pal.textDim,
                                    at: CGPoint(x: 0, y: h / 2 - 72)))
            card.addChild(self.text("Taps so far count: \(tally.score) pts", min(15, w * 0.048), .bold, A.pal.text,
                                    at: CGPoint(x: 0, y: -h / 2 + 26)))
        }
        rebuildOverlay = build
        build()
        scoreDisplay.set(tally.score, color: A.pal.scoreDigit)
        timeDisplay.set(0, color: A.pal.warnDigit)
        let gen = generation
        #if DEBUG
        if debugDemo == "interrupted" { return }
        #endif
        run(.wait(forDuration: 2.2)) { [weak self] in
            guard let self, self.generation == gen, self.phase == .interrupted, self.isInputEnabled else { return }
            self.liveDone = (state.step, move)
            self.submit(move)
        }
    }

    // MARK: Replay

    private func startReplay(_ move: R.Move, seat: Seat, step: Int, seed: MatchSeed, after: R.State?,
                             completion: (() -> Void)?) {
        reset()
        roundStep = step
        roundIndex = R.order[step].round
        loadPops(seed: seed, round: roundIndex, seat: seat)
        replayMove = move
        replayCursor = 0
        replaySeat = seat
        pendingCompletion = completion
        pendingAfter = after
        updateRoundLabels()
        timeDisplay.set(R.roundMs / 1000, color: A.pal.timeDigit)
        scoreDisplay.set(0, color: A.pal.scoreDigit)
        hideMoles()
        phase = .summary   // parked until the banner is gone
        let gen = generation
        let who = seat == localSeat ? "YOUR ROUND" : "\(name(seat).uppercased())'S ROUND"
        let s = min(fieldRect.height * 0.36, 110)
        let badge = SKSpriteNode(texture: A.card(CGSize(width: min(fieldRect.width - 30, 260), height: s)))
        badge.position = CGPoint(x: fieldRect.midX, y: fieldRect.midY)
        badge.addChild(text(who, min(18, badge.size.width * 0.075), .black, A.pal.text, kern: 1, at: CGPoint(x: 0, y: s * 0.13)))
        badge.addChild(text(R.roundTitle(roundIndex).uppercased(), 11, .semibold, roundColor, kern: 1.6, at: CGPoint(x: 0, y: -s * 0.2)))
        overlay.addChild(badge)
        badge.alpha = 0
        badge.run(.sequence([.fadeIn(withDuration: 0.2), .wait(forDuration: 0.85), .fadeOut(withDuration: 0.2), .removeFromParent()]))
        overlay.run(.sequence([.wait(forDuration: 1.2), .run { [weak self] in
            guard let self, self.generation == gen else { return }
            self.phase = .replay
            self.clock = 0
            self.startRoundMusic(calm: false)
        }]))
    }

    private var replaySeat: Seat = 0

    // MARK: Reveal (the friend's round: score first, replay on request)

    private var reveal: (move: R.Move, seat: Seat, before: R.State, after: R.State)?
    private var revealWatchRect = CGRect.zero
    private var revealReady = false

    /// Score-attack: a friend's round opens on their result (points counting up over ~1.5 s, both players' rounds and
    /// totals) instead of a 20 s replay. "Watch replay" plays the round (the host's Skip works); a tap anywhere else,
    /// or a few seconds, continues to my round (or the final board).
    private func showReveal(_ move: R.Move, seat: Seat, before: R.State, after: R.State, completion: @escaping () -> Void) {
        reset()
        let round = R.order[before.step].round
        roundStep = before.step
        roundIndex = round
        pendingCompletion = completion
        pendingAfter = after
        reveal = (move, seat, before, after)
        phase = .reveal
        revealReady = false
        updateRoundLabels()
        hideMoles()
        timeDisplay.set(0, color: A.pal.timeDigit)
        let tally = R.tally(after, round: round, seat: seat) ?? R.tally(of: move, pops: R.schedule(seed: before.seed, round: round, seat: seat))
        let countDur = 1.5
        scoreDisplay.set(0, color: A.pal.scoreDigit)
        scoreDisplay.run(Motion.count(from: 0, to: Double(tally.score), duration: countDur) { [weak self] v in
            self?.scoreDisplay.set(Int(v.rounded()), color: A.pal.scoreDigit)
        })
        var animateIn = true
        let final = after.result != nil
        let build = { [weak self] in
            guard let self else { return }
            self.overlay.removeAllChildren()
            let card = self.makeCard(height: min(self.fieldRect.height - 12, 196))
            let h = card.size.height, w = card.size.width
            let title = "\(self.name(seat).uppercased()) · ROUND \(round + 1)"
            card.addChild(self.text(title, 11, .semibold, A.pal.textDim, kern: 1.6, at: CGPoint(x: 0, y: h / 2 - 18)))
            let bigSize = min(40, h * 0.21)
            let bigY = h / 2 - 18 - min(30, h * 0.16)
            let big = self.text("0", bigSize, .black, self.color(for: seat), at: CGPoint(x: 0, y: bigY))
            card.addChild(big)
            card.addChild(self.text("PTS", 9, .bold, A.pal.textDim, kern: 1.6, at: CGPoint(x: 0, y: bigY - bigSize * 0.62)))
            // Both players' rounds + totals; the friend's new round and total count up with the big number.
            let colX: [CGFloat] = [w * 0.07, w * 0.19, w * 0.34]
            let headerY = bigY - bigSize * 0.62 - min(22, h * 0.11)
            for (i, hd) in ["R1", "R2", "TOTAL"].enumerated() {
                card.addChild(self.text(hd, 9, .bold, A.pal.textDim, kern: 1.2, at: CGPoint(x: colX[i], y: headerY)))
            }
            let rowGap = min(20, h * 0.1)
            let base = R.total(after, seat: seat) - tally.score
            var countLabels: [(SKLabelNode, Int, CGFloat, UIFont.Weight, UIColor)] = []
            for s in 0..<2 {
                let y = headerY - rowGap - CGFloat(s) * rowGap
                let dot = SKShapeNode(circleOfRadius: 3.5)
                dot.fillColor = self.color(for: s)
                dot.strokeColor = .clear
                dot.position = CGPoint(x: -w / 2 + 20, y: y)
                dot.zPosition = 1
                card.addChild(dot)
                let n = self.text(s == self.localSeat ? "You" : self.name(s), 13, .semibold, A.pal.text, at: CGPoint(x: -w / 2 + 30, y: y))
                n.horizontalAlignmentMode = .left
                card.addChild(n)
                for r in 0..<R.roundCount {
                    let isNew = s == seat && r == round
                    let v = R.tally(after, round: r, seat: s).map { "\($0.score)" } ?? "–"
                    let l = self.text(animateIn && isNew ? "0" : v, 13, isNew ? .bold : .semibold, isNew ? A.pal.text : A.pal.textDim,
                                      at: CGPoint(x: colX[r], y: y))
                    card.addChild(l)
                    if isNew { countLabels.append((l, 0, 13, .bold, A.pal.text)) }
                }
                let total = R.total(after, seat: s)
                let tl = self.text(animateIn && s == seat ? "\(base)" : "\(total)", 15, .heavy, A.pal.text, at: CGPoint(x: colX[2], y: y))
                card.addChild(tl)
                if s == seat { countLabels.append((tl, base, 15, .heavy, A.pal.text)) }
            }
            // Bottom row: "Watch replay" pill (left) + continue hint (right).
            let pillW = min(124, w * 0.46), pillH: CGFloat = 26
            let pillPos = CGPoint(x: -w / 2 + 14 + pillW / 2, y: -h / 2 + 12 + pillH / 2)
            let pill = SKShapeNode(rectOf: CGSize(width: pillW, height: pillH), cornerRadius: pillH / 2)
            pill.fillColor = A.pal.text.withAlphaComponent(Theme.isDay ? 0.08 : 0.12)
            pill.strokeColor = A.pal.text.withAlphaComponent(0.18)
            pill.lineWidth = 1
            pill.position = pillPos
            pill.zPosition = 1
            card.addChild(pill)
            let tri = CGMutablePath()
            tri.move(to: CGPoint(x: -3.5, y: -4.5))
            tri.addLine(to: CGPoint(x: 4.5, y: 0))
            tri.addLine(to: CGPoint(x: -3.5, y: 4.5))
            tri.closeSubpath()
            let play = SKShapeNode(path: tri)
            play.fillColor = A.pal.text
            play.strokeColor = .clear
            play.position = CGPoint(x: -pillW / 2 + 15, y: 0)
            play.zPosition = 2
            pill.addChild(play)
            let wl = self.text("WATCH REPLAY", 10, .bold, A.pal.text, kern: 1.1, at: CGPoint(x: 8, y: 0))
            pill.addChild(wl)
            let nextRound = min(R.roundCount, self.myNextRound(after) + 1)
            // The long hint only when it clears the pill with a 12 pt gap (small cards get "PLAY ›").
            let room = (w / 2 - 14) - (pillPos.x + pillW / 2) - 12
            var next = self.text(final ? "RESULTS ›" : "PLAY ROUND \(nextRound) ›", 10.5, .heavy,
                                 self.roundColor, kern: 1.2, at: CGPoint(x: w / 2 - 14, y: pillPos.y))
            if !final, next.frame.width > room {
                next = self.text("PLAY ›", 10.5, .heavy, self.roundColor, kern: 1.2, at: CGPoint(x: w / 2 - 14, y: pillPos.y))
            }
            next.horizontalAlignmentMode = .right
            card.addChild(next)
            next.run(.repeatForever(.sequence([.fadeAlpha(to: 0.35, duration: 0.6), .fadeAlpha(to: 1, duration: 0.6)])))
            self.revealWatchRect = CGRect(x: card.position.x + pillPos.x - pillW / 2, y: card.position.y + pillPos.y - pillH / 2,
                                          width: pillW, height: pillH)
            let font = UIFont.monospacedDigitSystemFont(ofSize: bigSize, weight: .black)
            let color = self.color(for: seat)
            let setAll: (Double) -> Void = { v in
                let n = Int(v.rounded())
                big.attributedText = NSAttributedString(string: "\(n)", attributes: [.font: font, .foregroundColor: color])
                for (l, b, size, weight, c) in countLabels {
                    l.attributedText = NSAttributedString(string: "\(b + n)", attributes: [
                        .font: UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: c])
                }
            }
            if animateIn {
                big.run(Motion.count(from: 0, to: Double(tally.score), duration: countDur) { setAll($0) })
                card.setScale(0.94)
                card.alpha = 0
                card.run(.group([.fadeIn(withDuration: 0.2), Motion.springScale(to: 1, duration: 0.45)]))
            } else {
                setAll(Double(tally.score))
            }
            animateIn = false
        }
        rebuildOverlay = build
        build()
        let gen = generation
        run(.sequence([.wait(forDuration: 0.35), .run { [weak self] in
            guard let self, self.generation == gen else { return }
            self.revealReady = true
        }, .wait(forDuration: countDur - 0.35), .run { [weak self] in
            guard let self, self.generation == gen else { return }
            self.haptic(.light)
        }, .wait(forDuration: 4.5), .run { [weak self] in
            guard let self, self.generation == gen else { return }
            self.finishReveal()
        }]))
    }

    /// My next round after `state` (display only).
    private func myNextRound(_ state: R.State) -> Int {
        guard state.step >= 0, state.step < R.stepCount else { return R.roundCount - 1 }
        return R.order[state.step].round
    }

    private func revealTap(at p: CGPoint) {
        guard let r = reveal, revealReady else { return }
        if revealWatchRect.insetBy(dx: -10, dy: -10).contains(p) {
            haptic(.light)
            playSound(.tap)
            startReplay(r.move, seat: r.seat, step: r.before.step, seed: r.before.seed, after: r.after, completion: pendingCompletion)
        } else {
            finishReveal()
        }
    }

    private func finishReveal() {
        guard phase == .reveal else { return }
        let c = pendingCompletion
        pendingCompletion = nil
        reveal = nil
        phase = .idle
        if let after = pendingAfter, after.result != nil {
            showBoard(after)
            run(.wait(forDuration: 0.3)) { c?() }
        } else {
            c?()   // the host turns input on -> `enterTurn` -> my round's intro
        }
    }

    private func replayEnded() {
        let tally = play.tally
        #if DEBUG
        if let after = pendingAfter, let t = R.tally(after, round: roundIndex, seat: replaySeat), t != tally {
            print("BURROW-BOP: replay tally \(tally) != rules \(t)")
        }
        if pendingCompletion == nil && debugDemo != nil {
            showSummary(tally, seat: replaySeat, round: roundIndex, live: false)
            return
        }
        #endif
        showSummary(tally, seat: replaySeat, round: roundIndex, live: false)
        finishAfterSummary(gen: generation)
    }

    private func finishAfterSummary(gen: Int) {
        run(.wait(forDuration: 1.9)) { [weak self] in
            guard let self, self.generation == gen else { return }
            let c = self.pendingCompletion
            self.pendingCompletion = nil
            if let after = self.pendingAfter, after.result != nil {
                self.showBoard(after)
                self.run(.wait(forDuration: 0.5)) { c?() }
            } else {
                c?()
            }
        }
    }

    // MARK: Frame loop

    override func update(_ currentTime: TimeInterval) {
        let dt = lastTime.map { max(0, min(0.05, currentTime - $0)) } ?? 0
        lastTime = currentTime
        guard !frozen else { return }
        let step = dt * Double(speed) * (phase == .replay ? replaySpeed : 1)
        switch phase {
        case .countdown:
            clock += step
            var i = 0
            for (k, b) in Self.countdownBeats.enumerated() where clock >= b.at { i = k }
            countdownStep(i)
            if clock >= Self.countdownBeats[Self.countdownBeats.count - 1].at {
                countdownShown = -1
                beginLive()
            }
        case .live, .replay:
            clock += step
            #if DEBUG
            if let f = debugFreezeAt, clock >= f {
                clock = f
                frozen = true
                content.speed = 0
            }
            #endif
            tick()
        default:
            break
        }
    }

    private func tick() {
        let ms = min(R.roundMs, Int(clock * 1000))
        #if DEBUG
        // `-burrowDemo live`: a bot finger taps the burrows through the real touch path.
        if phase == .live, let m = debugFinger {
            while debugFingerCursor < m.t.count, m.t[debugFingerCursor] <= ms {
                let h = m.h[debugFingerCursor]
                debugFingerCursor += 1
                if h >= 0, h < burrows.count { liveTap(at: burrows[h].headPoint) }
            }
        }
        #endif
        if phase == .replay, let m = replayMove {
            while replayCursor < min(m.t.count, m.h.count), m.t[replayCursor] <= ms {
                let t = m.t[replayCursor], h = m.h[replayCursor]
                replayCursor += 1
                guard h >= 0, h < burrows.count else { continue }
                let hit = play.tap(t: t, hole: h)
                tapFeedback(hole: h, hit: hit, t: t, point: nil, live: false)
            }
        }
        renderMoles(ms)
        playPopSounds(ms)
        let secs = (R.roundMs - ms + 999) / 1000
        if secs != shownSecond {
            shownSecond = secs
            let warn = secs <= 5
            timeDisplay.set(secs, color: warn ? A.pal.warnDigit : A.pal.timeDigit)
            if warn && secs > 0 {
                timeDisplay.removeAction(forKey: "bump")
                timeDisplay.setScale(1.12)
                timeDisplay.run(Motion.springScale(to: 1, duration: 0.35), withKey: "bump")
                if phase == .live && secs <= 3 { hapticSelection() }
                if secs <= 3 { playSound(.tick, volume: 0.7, pitch: 1.1) }
                if secs == 5 { setMusicIntensity(1) }
            }
        }
        if clock * 1000 >= Double(R.roundMs) { endRound() }
    }

    // MARK: Moles

    private func hideMoles() {
        for b in burrows { b.show(nil, height: 0, squash: 0, wobble: 0, bopped: false) }
    }

    private func renderMoles(_ ms: Int) {
        guard burrows.count == R.holeCount else { return }
        for (h, b) in burrows.enumerated() {
            var shown = false
            for i in holePops[h] {
                let p = pops[i]
                guard ms >= p.upMs else { break }
                if let bt = bopTimes[i] {
                    let k = ms - bt
                    guard k < 340 else { continue }
                    let base = rawHeight(p, min(ms, bt))
                    let squash: CGFloat = k < 40 ? CGFloat(k) / 40 : max(0.35, 1 - CGFloat(k - 40) / 160)
                    let sink: CGFloat = k < 120 ? 1 : max(0, 1 - pow(CGFloat(k - 120) / 220, 2))
                    b.show(p.kind, height: base * sink, squash: squash, wobble: 0, bopped: true)
                    shown = true
                    break
                }
                guard ms < p.downMs + 120 else { continue }
                let since = CGFloat(ms - p.upMs)
                let wobble = since < 450 ? sin(since / 55) * 0.05 * (1 - since / 450) : 0
                b.show(p.kind, height: rawHeight(p, ms), squash: 0, wobble: wobble, bopped: false)
                shown = true
                break
            }
            if !shown { b.show(nil, height: 0, squash: 0, wobble: 0, bopped: false) }
        }
    }

    /// 0 = hidden, 1 = fully up. Springy rise, quick duck. Visual only.
    private func rawHeight(_ p: R.Pop, _ ms: Int) -> CGFloat {
        let rise = 150, duck = 120
        if ms < p.upMs { return 0 }
        if ms < p.upMs + rise {
            let u = CGFloat(ms - p.upMs) / CGFloat(rise)
            let c: CGFloat = 1.9   // ease-out-back overshoot
            let v = u - 1
            return 1 + (c + 1) * v * v * v + c * v * v
        }
        if ms < p.downMs { return 1 }
        let u = min(1, CGFloat(ms - p.downMs) / CGFloat(duck))
        return max(0, 1 - u * u)
    }

    // MARK: Taps

    /// Which burrow a touch belongs to (the mole's body area above it counts). Zones of neighbouring rows overlap:
    /// a burrow with something up right now wins over an empty one, then the nearest mole center wins.
    private func hole(at p: CGPoint) -> Int? {
        let ms = Int(clock * 1000)
        var best: (Int, CGFloat)?
        for (i, b) in burrows.enumerated() {
            let dx = p.x - b.center.x, dy = p.y - b.center.y
            guard abs(dx) <= b.width * 0.66, dy >= -b.width * 0.4, dy <= b.width * 1.02 else { continue }
            var d = dx * dx + (dy - b.width * 0.32) * (dy - b.width * 0.32)
            if !isUp(hole: i, at: ms) { d += 1_000_000 }
            if best == nil || d < best!.1 { best = (i, d) }
        }
        return best?.0
    }

    /// Is a not-yet-bopped mole up in `hole` (its scoring window, plus a little before it, for the touch zones)?
    private func isUp(hole: Int, at ms: Int) -> Bool {
        guard hole >= 0, hole < holePops.count else { return false }
        return holePops[hole].contains { i in
            let p = pops[i]
            return !play.bopped[i] && ms >= p.upMs && ms <= p.downMs + R.lateGraceMs
        }
    }

    private func tapFeedback(hole: Int, hit: Int?, t: Int, point: CGPoint?, live: Bool) {
        let b = burrows[hole]
        let head = b.headPoint
        var target = point ?? head
        if point != nil { target = CGPoint(x: (target.x + head.x) / 2, y: (target.y + head.y) / 2) }
        swing(at: target, mirror: b.center.x > screenRect.midX + 4)
        guard let i = hit else {
            Motion.burst(at: CGPoint(x: b.center.x, y: b.center.y - b.width * 0.08), in: fx,
                         colors: [A.pal.dirtLight, A.pal.dirt], count: 6, radius: b.width * 0.28, dotSize: 2.2, zPosition: 5)
            playSound(.tap, at: b.center, volume: 0.55, pitch: 0.7)   // the mallet thumps the dirt
            return
        }
        bopTimes[i] = t
        let kind = pops[i].kind
        scoreDisplay.set(play.tally.score, color: A.pal.scoreDigit)
        scoreDisplay.removeAction(forKey: "bump")
        scoreDisplay.setScale(1.1)
        scoreDisplay.run(Motion.springScale(to: 1, duration: 0.35), withKey: "bump")
        popup(kind, at: CGPoint(x: head.x, y: head.y + b.width * 0.35))
        playBopSound(kind, at: b.center)
        if kind == .bomb {
            explode(at: CGPoint(x: b.center.x, y: b.center.y + b.width * 0.3), size: b.width)
        } else {
            dizzy(at: CGPoint(x: head.x, y: head.y + b.width * 0.12), size: b.width)
            let colors: [UIColor]
            switch kind {
            case .gold: colors = [A.pal.gold, A.pal.pom, A.pal.dirtLight]
            case .hedgehog: colors = [A.pal.quill, A.pal.hogFace, A.pal.dirtLight]
            default: colors = [A.pal.dirtLight, A.pal.dirt, A.pal.muzzle]
            }
            Motion.burst(at: CGPoint(x: b.center.x, y: b.center.y + b.width * 0.05), in: fx, colors: colors,
                         count: kind == .gold ? 16 : 10, radius: b.width * 0.5, dotSize: 2.6, zPosition: 5)
        }
        guard live else { return }
        switch kind {
        case .normal: haptic(.medium)
        case .gold: haptic(.heavy)
        case .decoy, .hedgehog: hapticNotify(.warning)
        case .bomb: hapticNotify(.error)
        }
    }

    /// Bonk for a mole, + a glitter for gold, a gentle "buh" for the traps, a soft low boom (thud + puff) for a bomb.
    private func playBopSound(_ kind: R.Kind, at p: CGPoint) {
        switch kind {
        case .normal:
            playSound(.bonk, at: p)
        case .gold:
            playSound(.bonk, at: p, pitch: 1.12)
            playSound(.sparkle, at: p)
        case .decoy, .hedgehog:
            playSound(.bonk, at: p, volume: 0.7, pitch: 0.85)
            playSound(.wrong, at: p, volume: 0.55)
        case .bomb:
            playSound(.bonk, at: p, volume: 1.1, pitch: 0.45)
            playSound(.splash, at: p, volume: 0.7, pitch: 0.5)
        }
    }

    /// Bomb: a small flat puff, a brief flash over the screen and one gentle nudge of the field (no shaking).
    private func explode(at p: CGPoint, size w: CGFloat) {
        let puff = SKSpriteNode(texture: A.puff((w * 1.5).rounded()))
        puff.position = p
        puff.zPosition = 8
        puff.setScale(0.3)
        fx.addChild(puff)
        let grow = SKAction.scale(to: 1, duration: 0.22)
        grow.timingMode = .easeOut
        puff.run(.sequence([grow, .group([.fadeOut(withDuration: 0.3), .scale(to: 1.12, duration: 0.3)]), .removeFromParent()]))
        Motion.burst(at: p, in: fx, colors: [A.pal.flame, A.pal.flameCore, A.pal.puff], count: 14, radius: w * 0.75,
                     dotSize: 3, zPosition: 9)
        let flash = SKSpriteNode(color: Theme.isDay ? .white : A.pal.puff, size: screenRect.size)
        flash.anchorPoint = .zero
        flash.position = screenRect.origin
        flash.zPosition = 55
        flash.alpha = Theme.isDay ? 0.45 : 0.28
        fx.addChild(flash)
        flash.run(.sequence([.fadeOut(withDuration: 0.22), .removeFromParent()]))
        field.removeAction(forKey: "nudge")
        field.position = .zero
        let nudge = SKAction.sequence([.moveBy(x: 0, y: -3, duration: 0.05), .moveBy(x: 0, y: 4, duration: 0.09),
                                       .moveBy(x: 0, y: -1, duration: 0.08)])
        field.run(nudge, withKey: "nudge")
    }

    private func swing(at target: CGPoint, mirror: Bool) {
        let len = (burrows.last?.width ?? 70) * 1.05
        let m = SKSpriteNode(texture: A.mallet(len))
        m.anchorPoint = CGPoint(x: 0.5, y: 0)
        let headDist = len * 0.83
        let strike: CGFloat = mirror ? -0.95 : 0.95
        let raised: CGFloat = mirror ? -0.05 : 0.05
        m.position = CGPoint(x: target.x - headDist * -sin(strike), y: target.y - headDist * cos(strike))
        m.zRotation = raised
        m.zPosition = 10
        fx.addChild(m)
        let down = SKAction.rotate(toAngle: strike, duration: 0.07, shortestUnitArc: true)
        down.timingMode = .easeIn
        let recoil = SKAction.rotate(toAngle: strike * 0.86, duration: 0.07, shortestUnitArc: true)
        recoil.timingMode = .easeOut
        m.run(.sequence([down, recoil, .wait(forDuration: 0.05),
                         .group([.fadeOut(withDuration: 0.16), .rotate(toAngle: strike * 0.5, duration: 0.16, shortestUnitArc: true)]),
                         .removeFromParent()]))
    }

    private func popup(_ kind: R.Kind, at p: CGPoint) {
        let v = kind.value
        let s = v > 0 ? "+\(v)" : "−\(-v)"
        let size = min(30, (burrows.last?.width ?? 70) * 0.36) * (kind == .gold ? 1.2 : 1)
        let node = SKNode()
        node.position = p
        node.zPosition = 20
        let shadow = text(s, size, .black, UIColor(white: 0, alpha: 0.3), at: CGPoint(x: 0, y: -1.5))
        shadow.zPosition = 1
        node.addChild(shadow)
        node.addChild(text(s, size, .black, valueColor(kind, onField: true), at: .zero))
        fx.addChild(node)
        node.setScale(0.6)
        node.run(.sequence([.group([Motion.springScale(to: 1, duration: 0.35, damping: 0.55), .moveBy(x: 0, y: 26, duration: 0.6)]),
                            .fadeOut(withDuration: 0.2), .removeFromParent()]))
        node.run(.sequence([.wait(forDuration: 0.4), .fadeAlpha(to: 0, duration: 0.4)]))
    }

    private func dizzy(at p: CGPoint, size w: CGFloat) {
        let r = max(3, w * 0.07)
        let holder = SKNode()
        holder.position = p
        holder.zPosition = 15
        fx.addChild(holder)
        let tex = A.star(r, color: A.pal.gold)
        var stars: [SKSpriteNode] = []
        for _ in 0..<3 {
            let s = SKSpriteNode(texture: tex)
            holder.addChild(s)
            stars.append(s)
        }
        let rx = w * 0.32, ry = w * 0.1
        holder.run(.sequence([.customAction(withDuration: 0.6) { _, t in
            for (i, s) in stars.enumerated() {
                let a = CGFloat(t) * 9 + CGFloat(i) * 2.094
                s.position = CGPoint(x: cos(a) * rx, y: sin(a) * ry)
                s.setScale(0.75 + 0.25 * sin(a))
            }
        }, .fadeOut(withDuration: 0.15), .removeFromParent()]))
    }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if phase == .reveal, let t = touches.first {
            // The reveal runs inside `animate` (input is off): its own two choices.
            revealTap(at: t.location(in: self))
            return
        }
        guard isInputEnabled else { return }
        for t in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            let p = t.location(in: self)
            switch phase {
            case .intro: startCountdown(); return
            case .live: liveTap(at: p)
            default: break
            }
        }
    }

    // MARK: Cards

    private func makeCard(height: CGFloat) -> SKSpriteNode {
        let w = min(fieldRect.width - 20, 330).rounded()
        let card = SKSpriteNode(texture: A.card(CGSize(width: w, height: height.rounded())))
        card.position = CGPoint(x: fieldRect.midX, y: (fieldRect.midY + (fieldRect.height > height + 40 ? 6 : 0)).rounded())
        overlay.addChild(card)
        return card
    }

    private func showSummary(_ tally: R.Tally, seat: Seat, round: Int, live: Bool) {
        phase = .summary
        scoreDisplay.set(tally.score, color: A.pal.scoreDigit)
        let title = live || seat == localSeat ? "YOUR ROUND \(round + 1)" : "\(name(seat).uppercased()) · ROUND \(round + 1)"
        var animateIn = true
        let build = { [weak self] in
            guard let self else { return }
            self.overlay.removeAllChildren()
            let card = self.makeCard(height: min(self.fieldRect.height - 16, 150))
            let h = card.size.height, w = card.size.width
            card.addChild(self.text(title, 11, .semibold, A.pal.textDim, kern: 1.6, at: CGPoint(x: 0, y: h / 2 - 20)))
            let big = self.text("0", min(44, h * 0.3), .black, A.pal.text, at: CGPoint(x: 0, y: h / 2 - 20 - min(34, h * 0.24)))
            card.addChild(big)
            let pts = self.text("POINTS", 9, .bold, A.pal.textDim, kern: 1.6, at: CGPoint(x: 0, y: big.position.y - min(28, h * 0.2)))
            card.addChild(pts)
            let font = UIFont.monospacedDigitSystemFont(ofSize: min(44, h * 0.3), weight: .black)
            let setBig: (Int) -> Void = { v in
                big.attributedText = NSAttributedString(string: "\(v)", attributes: [.font: font, .foregroundColor: A.pal.text])
            }
            if animateIn {
                big.run(Motion.count(from: 0, to: Double(tally.score), duration: 0.8) { setBig(Int($0.rounded())) })
            } else {
                setBig(tally.score)
            }
            let cols: [(String, Int, UIColor)] = [("HITS", tally.hits, A.pal.text), ("GOLD", tally.golds, self.valueColor(.gold)),
                                                  ("TRAPS", tally.traps, self.valueColor(.decoy))]
            for (i, c) in cols.enumerated() {
                let x = (CGFloat(i) - 1) * min(84, w * 0.28)
                card.addChild(self.text("\(c.1)", 17, .heavy, c.2, at: CGPoint(x: x, y: -h / 2 + 32)))
                card.addChild(self.text(c.0, 9, .bold, A.pal.textDim, kern: 1.4, at: CGPoint(x: x, y: -h / 2 + 15)))
            }
            if animateIn {
                card.setScale(0.94)
                card.alpha = 0
                card.run(.group([.fadeIn(withDuration: 0.2), Motion.springScale(to: 1, duration: 0.45)]))
            }
            animateIn = false
        }
        rebuildOverlay = build
        build()
    }

    /// Waiting / final screen: both players' round scores.
    private func showBoard(_ state: R.State) {
        phase = .board
        roundIndex = state.result != nil ? 1 : R.slot(state.step).round
        updateRoundLabels()
        hideMoles()
        timeDisplay.set(0, color: A.pal.timeDigit)
        scoreDisplay.set(R.total(state, seat: viewer), color: A.pal.scoreDigit)
        let build = { [weak self] in
            guard let self else { return }
            self.overlay.removeAllChildren()
            let card = self.makeCard(height: min(self.fieldRect.height - 16, 156))
            let h = card.size.height, w = card.size.width
            let title: String
            var sub: String?
            switch state.result {
            case .win(let s)?:
                title = "GAME OVER"
                sub = s == self.localSeat ? "YOU WIN!" : "\(self.name(s).uppercased()) WINS"
            case .draw?:
                title = "GAME OVER"
                sub = "DRAW"
            case nil:
                let next = R.slot(state.step).seat
                title = next == self.localSeat ? "YOUR TURN" : "\(self.name(next).uppercased())'S TURN"
                sub = R.roundTitle(R.slot(state.step).round).uppercased()
            }
            card.addChild(self.text(title, min(19, w * 0.06), .black, A.pal.text, kern: 1.2, at: CGPoint(x: 0, y: h / 2 - 22)))
            if let sub { card.addChild(self.text(sub, 11, .bold, self.roundColor, kern: 1.6, at: CGPoint(x: 0, y: h / 2 - 42))) }
            // Table.
            let colX: [CGFloat] = [w * 0.06, w * 0.16, w * 0.33]
            let headerY = h / 2 - 66
            for (i, hd) in ["R1", "R2", "TOTAL"].enumerated() {
                card.addChild(self.text(hd, 9, .bold, A.pal.textDim, kern: 1.2, at: CGPoint(x: colX[i], y: headerY)))
            }
            let winner: Seat? = { if case .win(let s)? = state.result { return s } else { return nil } }()
            for seat in 0..<2 {
                let y = headerY - 24 - CGFloat(seat) * 24
                let dot = SKShapeNode(circleOfRadius: 4)
                dot.fillColor = self.color(for: seat)
                dot.strokeColor = .clear
                dot.position = CGPoint(x: -w / 2 + 22, y: y)
                dot.zPosition = 1
                card.addChild(dot)
                let n = self.text(self.name(seat), 14, .semibold, A.pal.text, at: CGPoint(x: -w / 2 + 32, y: y))
                n.horizontalAlignmentMode = .left
                card.addChild(n)
                for r in 0..<R.roundCount {
                    let v = R.tally(state, round: r, seat: seat).map { "\($0.score)" } ?? "–"
                    card.addChild(self.text(v, 14, .semibold, A.pal.textDim, at: CGPoint(x: colX[r], y: y)))
                }
                card.addChild(self.text("\(R.total(state, seat: seat))", 16, .heavy, winner == seat ? self.valueColor(.gold) : A.pal.text,
                                        at: CGPoint(x: colX[2], y: y)))
            }
        }
        rebuildOverlay = build
        build()
    }

    // MARK: Helpers

    private func updateRoundLabels() {
        let frenzy = roundIndex > 0
        let ph = barRect.height - 12
        roundSmall.attributedText = NSAttributedString(string: "ROUND \(roundIndex + 1)", attributes: [
            .font: UIFont.systemFont(ofSize: max(8, min(10, ph * 0.26)), weight: .semibold),
            .foregroundColor: UIColor(white: 1, alpha: 0.55), .kern: 1.6])
        roundBig.attributedText = NSAttributedString(string: frenzy ? "FRENZY" : "FAST", attributes: [
            .font: UIFont.systemFont(ofSize: max(12, min(17, ph * 0.44)), weight: .black),
            .foregroundColor: frenzy ? A.pal.warnDigit : A.pal.timeDigit, .kern: 1.4])
    }

    private var roundColor: UIColor { roundIndex > 0 ? A.pal.warnDigit.shade(Theme.isDay ? -0.1 : 0) : (Theme.isDay ? UIColor(hex: 0xE08A00) : A.pal.timeDigit) }

    private func valueColor(_ k: R.Kind, onField: Bool = false) -> UIColor {
        switch k {
        case .normal: return onField ? .white : A.pal.text
        case .gold: return Theme.isDay && !onField ? UIColor(hex: 0xE08A00) : A.pal.gold
        case .decoy, .hedgehog, .bomb: return Theme.isDay ? UIColor(hex: 0xE5304F) : A.pal.warnDigit
        }
    }

    private func name(_ seat: Seat) -> String {
        let n = seat >= 0 && seat < playerNames.count ? playerNames[seat] : "Player \(seat + 1)"
        return n.count > 12 ? String(n.prefix(11)) + "…" : n
    }

    private func text(_ s: String, _ size: CGFloat, _ weight: UIFont.Weight, _ color: UIColor, kern: CGFloat = 0,
                      at p: CGPoint) -> SKLabelNode {
        let l = SKLabelNode()
        l.attributedText = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight),
                                                                      .foregroundColor: color, .kern: kern])
        l.verticalAlignmentMode = .center
        l.horizontalAlignmentMode = .center
        l.position = p
        l.zPosition = 2   // the host ignores sibling order: always above its card / shadow
        return l
    }

    // MARK: DEBUG demos

    #if DEBUG
    private var debugDemo: String? { UserDefaults.standard.string(forKey: "burrowDemo") }
    private var debugFreezeAt: Double? {
        guard debugDemo != nil else { return nil }
        if let f = debugHitFreeze { return f }
        return UserDefaults.standard.object(forKey: "burrowFreeze") == nil ? nil : UserDefaults.standard.double(forKey: "burrowFreeze")
    }
    private var debugHitFreeze: Double?
    private var debugFinger: R.Move?
    private var debugFingerCursor = 0
    private var debugSpeed: Double { let v = UserDefaults.standard.double(forKey: "burrowSpeed"); return v > 0 ? v : 1 }

    /// Lab screenshots: replaces the intro on my turn. Returns true if a demo took over.
    private func runDebugDemo(_ state: R.State) -> Bool {
        guard let demo = debugDemo else { return false }
        var rng = SeededRandom(seed: state.seed, stream: 0xDE)
        switch demo {
        case "fast", "easy", "frenzy", "replay":
            let round = demo == "fast" || demo == "easy" ? 0 : 1
            let step = R.order.firstIndex { $0.round == round && $0.seat == viewer } ?? state.step
            var s = state
            s.step = step
            let move = R.botMove(for: viewer, in: s, rng: &rng)
            startReplay(move, seat: demo == "replay" ? 1 - viewer : viewer, step: step, seed: state.seed, after: nil, completion: nil)
            return true
        case "hit":
            guard let (seed, move, freeze) = hitDemo(state) else { return false }
            debugHitFreeze = freeze
            startReplay(move, seat: viewer, step: R.order.firstIndex { $0.round == 1 && $0.seat == viewer } ?? 2,
                        seed: seed, after: nil, completion: nil)
            return true
        case "reveal":
            // The friend's first round as it opens on my phone (bots play every round up to it).
            let friend = 1 - viewer
            var s = R.newMatch(MatchSetup(seed: state.seed, seats: 2))
            while s.step < R.stepCount {
                let seat = R.order[s.step].seat
                let m = R.botMove(for: seat, in: s, rng: &rng)
                let next = R.apply(m, by: seat, to: s)
                if seat == friend {
                    showReveal(m, seat: seat, before: s, after: next) {}
                    return true
                }
                s = next
            }
            return false
        case "live":
            debugFinger = R.botMove(for: viewer, in: state, rng: &rng)
            debugFingerCursor = 0
            showIntro()
            run(.wait(forDuration: 0.6)) { [weak self] in self?.startCountdown() }
            return true
        case "countdown":
            showIntro()
            startCountdown()
            run(.wait(forDuration: 1.1)) { [weak self] in self?.frozen = true; self?.content.speed = 0 }
            return true
        case "summary":
            showSummary(R.Tally(score: 31, hits: 30, golds: 3, traps: 2, bombs: 1, taps: 41), seat: viewer, round: roundIndex, live: true)
            return true
        case "interrupted":
            var t: [Int] = [], h: [Int] = []
            for (i, p) in pops.prefix(6).enumerated() { t.append(p.upMs + 300 + i); h.append(p.hole) }
            showInterrupted(R.Move(r: state.step, t: t, h: h), state: state)
            return true
        case "board":
            showBoard(state)
            return true
        default:
            return false
        }
    }

    /// A Frenzy demo round frozen 70 ms after a mallet hit on a normal mole while a gold mole, a bomb and a hedgehog
    /// are fully up (searches nearby seeds; display only). Returns (seed, move, freeze seconds).
    private func hitDemo(_ state: R.State) -> (MatchSeed, R.Move, Double)? {
        for k in 0..<1500 {
            let seed = MatchSeed(state.seed.value &+ UInt64(k))
            let ps = R.schedule(seed: seed, round: 1, seat: viewer)
            func up(_ p: R.Pop, _ t: Int) -> Bool { p.upMs + 160 <= t && t + 40 < p.downMs }
            for bomb in ps where bomb.kind == .bomb {
            for t in stride(from: bomb.upMs + 160, to: bomb.downMs - 40, by: 10) {
                guard ps.contains(where: { $0.kind == .gold && up($0, t) }), ps.contains(where: { $0.kind == .hedgehog && up($0, t) }),
                      let target = ps.first(where: { $0.kind == .normal && $0.upMs + 120 <= t - 70 && t < $0.downMs }) else { continue }
                // A plausible round up to that moment, then the hit.
                var rng = SeededRandom(seed: seed, stream: 0xDE)
                var s = state
                s.seed = seed
                s.step = R.order.firstIndex { $0.round == 1 && $0.seat == viewer } ?? 2
                let bot = R.botMove(for: viewer, in: s, rng: &rng)
                var log = R.TapLog()
                var added = false
                for i in bot.t.indices where bot.t[i] < t - 400 {
                    _ = log.add(t: bot.t[i], hole: bot.h[i])
                }
                if log.add(t: t - 70, hole: target.hole) != nil { added = true }
                guard added else { continue }
                return (seed, R.Move(r: s.step, t: log.t, h: log.h), Double(t) / 1000)
            }
            }
        }
        return nil
    }
    #endif
}

// MARK: - Burrow (one hole: mound, mole, front lip, paws)

final class BurrowBopBurrow {
    let node = SKNode()
    private let back = SKSpriteNode()
    private let crop = SKCropNode()
    private let mask = SKSpriteNode()
    private let mole = SKSpriteNode()
    private let sparkle = SKSpriteNode()
    private let spark = SKSpriteNode()
    private let front = SKSpriteNode()
    private let paws = SKSpriteNode()
    private(set) var center = CGPoint.zero
    private(set) var width: CGFloat = 60
    var zBase: CGFloat = 10
    private var upY: CGFloat = 0
    private var hiddenY: CGFloat = -100
    private var kind: BurrowBopRules.Kind?
    private var bopped = false

    init() {
        node.addChild(back)
        crop.maskNode = mask
        mask.anchorPoint = CGPoint(x: 0.5, y: 0)
        crop.addChild(mole)
        mole.anchorPoint = CGPoint(x: 0.5, y: 0)
        mole.addChild(sparkle)
        sparkle.zPosition = 1
        node.addChild(crop)
        node.addChild(front)
        node.addChild(paws)
        sparkle.run(.repeatForever(.sequence([.scale(to: 0.6, duration: 0.35), .scale(to: 1, duration: 0.35)])))
        // The bomb's fuse spark: a quick flicker.
        mole.addChild(spark)
        spark.zPosition = 2
        spark.run(.repeatForever(.group([.sequence([.scale(to: 0.55, duration: 0.09), .scale(to: 1.1, duration: 0.09)]),
                                         .rotate(byAngle: 0.5, duration: 0.18)])))
    }

    /// Where the mallet lands (the mole's head when up).
    var headPoint: CGPoint { CGPoint(x: center.x, y: center.y + width * 0.5) }

    func layout(center c: CGPoint, width w: CGFloat) {
        center = c
        width = w
        node.position = c
        back.zPosition = zBase
        crop.zPosition = zBase + 1
        front.zPosition = zBase + 2
        paws.zPosition = zBase + 3
        let bs = BurrowBopArt.burrowSize(w)
        back.texture = BurrowBopArt.burrowBack(w)
        back.size = bs
        front.texture = BurrowBopArt.burrowFront(w)
        front.size = bs
        // Burrow textures: the opening center sits 0.03 w above the texture center (UIKit y-down).
        let openingOffset = w * 0.03
        back.position = CGPoint(x: 0, y: -openingOffset)
        front.position = back.position
        let oh = w * 0.34
        let ts = BurrowBopArt.moleTextureSize(w)
        let body = BurrowBopArt.moleBody(w)
        let maskSize = CGSize(width: ts.width + 8, height: (ts.height + body.height * 0.3 + oh * 1.5).rounded())
        mask.texture = BurrowBopArt.burrowMask(w, size: maskSize)
        mask.size = maskSize
        mask.position = CGPoint(x: 0, y: -oh)
        upY = -oh / 2 - body.height * 0.11
        hiddenY = -oh / 2 - ts.height - 4
        mole.size = ts
        paws.size = CGSize(width: (w * 0.62).rounded(), height: (w * 0.14).rounded())
        paws.zPosition = zBase + 3
        paws.position = CGPoint(x: 0, y: -oh * 0.42)
        sparkle.texture = BurrowBopArt.star(max(3, body.width * 0.12), color: .white)
        sparkle.size = CGSize(width: body.width * 0.24, height: body.width * 0.24)
        sparkle.position = CGPoint(x: -body.width * 0.42, y: body.height * 0.95)
        spark.texture = BurrowBopArt.star(max(3, body.width * 0.14), color: BurrowBopArt.pal.flameCore)
        spark.size = CGSize(width: body.width * 0.5, height: body.width * 0.5)
        // Fuse tip (art: relative to the body top center, y-down) -> sprite coords (anchor at the body bottom).
        spark.position = CGPoint(x: body.width * BurrowBopArt.fuseTip.x, y: body.height - body.width * BurrowBopArt.fuseTip.y)
        kind = nil
        mole.texture = nil
        mole.isHidden = true
        paws.isHidden = true
    }

    func show(_ k: BurrowBopRules.Kind?, height h: CGFloat, squash: CGFloat, wobble: CGFloat, bopped b: Bool) {
        guard let k, h > 0.001 else {
            mole.isHidden = true
            paws.isHidden = true
            return
        }
        if k != kind || b != bopped || mole.texture == nil {
            kind = k
            bopped = b
            mole.texture = BurrowBopArt.mole(width, kind: k, bopped: b)
            paws.texture = BurrowBopArt.paws(width, kind: k)
            sparkle.isHidden = k != .gold
        }
        spark.isHidden = k != .bomb || b
        mole.isHidden = false
        mole.position = CGPoint(x: 0, y: hiddenY + (upY - hiddenY) * h)
        mole.xScale = 1 + 0.16 * squash
        mole.yScale = 1 - 0.24 * squash
        mole.zRotation = wobble
        let pawAlpha = max(0, min(1, (h - 0.75) / 0.25)) * (b ? max(0, 1 - squash * 0.4) : 1)
        paws.isHidden = pawAlpha <= 0.01 || (b && h < 0.9) || k == .bomb
        paws.alpha = pawAlpha
    }
}

// MARK: - 7-segment display panel

final class BurrowBopDisplay: SKNode {
    private let panel = SKSpriteNode()
    private let caption = SKLabelNode()
    private var cells: [SKSpriteNode] = []
    private let count: Int
    private let title: String
    private var digitH: CGFloat = 20
    private var value: Int?
    private var color: UIColor = .white

    init(digits: Int, title: String) {
        count = digits
        self.title = title
        super.init()
        addChild(panel)
        caption.verticalAlignmentMode = .center
        caption.horizontalAlignmentMode = .left
        caption.zPosition = 1
        addChild(caption)
        for _ in 0..<digits {
            let c = SKSpriteNode()
            c.zPosition = 1
            addChild(c)
            cells.append(c)
        }
    }

    required init?(coder aDecoder: NSCoder) { fatalError() }

    /// Lays out for a panel `height` tall; returns its width.
    func layout(height: CGFloat) -> CGFloat {
        digitH = (height * 0.64).rounded()
        let font = UIFont.systemFont(ofSize: max(7.5, min(10, height * 0.25)), weight: .bold)
        caption.attributedText = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: BurrowBopArt.pal.panelLabel,
                                                                                .kern: 1.3])
        let capW = caption.frame.width
        let dw = BurrowBopArt.digitWidth(digitH)
        let w = (10 + capW + 8 + dw * CGFloat(count) + 8).rounded()
        panel.texture = BurrowBopArt.inset(CGSize(width: w, height: height), radius: 7)
        panel.size = CGSize(width: w, height: height)
        caption.position = CGPoint(x: -w / 2 + 10, y: 0)
        for (i, c) in cells.enumerated() {
            c.position = CGPoint(x: w / 2 - 8 - dw * (CGFloat(count - i) - 0.5), y: 0)
        }
        let v = value
        value = nil
        if let v { set(v, color: color) }
        return w
    }

    func set(_ v: Int, color: UIColor) {
        let maxV = count >= 3 ? 999 : 99
        let minV = count >= 3 ? -99 : -9
        let clamped = max(minV, min(maxV, v))
        guard clamped != value || !color.isEqual(self.color) else { return }
        value = clamped
        self.color = color
        let s = String(clamped)
        let chars = Array(String(repeating: " ", count: max(0, count - s.count)) + s)
        for (i, c) in cells.enumerated() {
            let ch = i < chars.count ? chars[i] : " "
            let tex = BurrowBopArt.digit(ch, height: digitH, color: color)
            c.texture = tex
            c.size = tex.size()
        }
    }
}

// MARK: - Anti-redo store

/// Taps of the round being played, saved from GO on (UserDefaults, "seed.step" -> taps). Reopening a round with a
/// saved entry submits it instead of offering a fresh round. Entries go when that step's own move is animated, or
/// after 3 days.
enum BurrowBopRoundStore {
    private static let key = "burrowBop.liveRounds"

    static func id(_ s: BurrowBopRules.State) -> String { "\(s.seed.value).\(s.step)" }

    static func load(_ id: String) -> BurrowBopRules.Move? {
        guard let all = UserDefaults.standard.dictionary(forKey: key), let e = all[id] as? [String: Any],
              let t = e["t"] as? [Int], let h = e["h"] as? [Int], let r = e["r"] as? Int else { return nil }
        return BurrowBopRules.Move(r: r, t: t, h: h)
    }

    static func save(_ id: String, log: BurrowBopRules.TapLog) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        let now = Date().timeIntervalSince1970
        all = all.filter { (($0.value as? [String: Any])?["at"] as? Double ?? 0) > now - 3 * 86_400 }
        let step = Int(id.split(separator: ".").last ?? "0") ?? 0
        all[id] = ["t": log.t, "h": log.h, "r": step, "at": now] as [String: Any]
        UserDefaults.standard.set(all, forKey: key)
    }

    static func clear(_ id: String) {
        guard var all = UserDefaults.standard.dictionary(forKey: key), all[id] != nil else { return }
        all[id] = nil
        UserDefaults.standard.set(all, forKey: key)
    }
}
