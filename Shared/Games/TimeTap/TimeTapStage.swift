import SpriteKit
import UIKit

/// TimeTap: a game-show stage at dusk (or a pastel studio by day). The big red push button is the hero; the marquee
/// display above it shows the target ("STOP AT", big gold digits, always visible in a round) over the clock tier
/// ("TIME": intro words, the 3-2-1 countdown, the running clock and the result).
///
/// Flow of a round (local player): an automatic animated intro ~0.4 s after the round becomes playable ("STOP THE TIMER
/// AT" -> the target pops in -> "READY?"; taps make this part run 3x faster) -> 3 · 2 · 1 in REAL seconds -> GO
/// (round committed: the start is persisted, see `storeStart`) -> running (clock visible in rounds 1-2, hidden in the
/// tiebreaker) -> press -> `submit`. The tiebreaker (only after a tie) opens with IT'S A TIE! -> TIEBREAKER -> THE TIMER
/// WILL BE HIDDEN. `animate` then shows the result; a friend's (or bot's) round plays as a short reveal (<= 2 s).
///
/// DEBUG Lab flags: `-timeTapDemo intro|pop|ready|countdown|tiebreak|running|running2|hidden|result|perfect|reveal|tie|
/// final|finaltb`, `-timeTapFreeze YES`.
final class TimeTapStage: GameStage<TimeTapRules> {
    typealias R = TimeTapRules

    private enum Mode { case idle, intro, running, pressed, interrupted, result, reveal, final }
    private var mode: Mode = .idle

    private let background = SKSpriteNode()
    private var display: TimeTapDisplay?
    private var button: TimeTapButtonNode?
    private let banner = SKSpriteNode()
    private let bannerLabel = SKLabelNode()
    private let hint = SKLabelNode()
    private let fx = SKNode()
    private let table = SKNode()
    private var displayBottom: CGFloat = 0

    /// Live round: the step being played (intro / running / just pressed).
    private var liveStep: Int?
    private var goTime: TimeInterval = 0
    private var interruptedStep: Int?
    private var lastRendered = Int.min

    /// Intro timeline: waits run on `introClock` (speed 1, or 3 after a skip tap); the target pop's and the "timer will
    /// be hidden" warning's minimum holds run on `introHold` (always speed 1). `introID` invalidates callbacks of a
    /// cancelled intro. The tiebreaker opens with IT'S A TIE! -> TIEBREAKER -> THE TIMER WILL BE HIDDEN.
    /// The countdown (three...go) runs in REAL seconds, driven by `update` from `countBase` (never sped up).
    private enum IntroStage: Int { case yourTurn, tie, tiebreaker, hidden, title, pop, ready, three, two, one, go }
    private let introClock = SKNode()
    private let introHold = SKNode()
    private var introID = 0
    private var introFast = false
    /// Uptime of the last tap that sped up the intro (a press right after GO that continues it is ignored).
    private var lastSkipTap: TimeInterval = -10
    /// A friend's round was just revealed: the next intro opens with a short "YOUR TURN" beat.
    private var justRevealed = false
    /// Uptime when "3" appeared: "2" at +1 s, "1" at +2 s, GO (t = 0) at exactly +3 s. nil = no countdown running.
    private var countBase: TimeInterval?
    /// The countdown number on screen (3, 2, 1).
    private var countShown = 0
    #if DEBUG
    private var introFreeze: IntroStage?
    #endif

    private static let bannerTitles = ["ROUND 1", "ROUND 2", "TIEBREAKER"]
    private static let tieBanner = "IT'S A TIE · TIEBREAKER NEXT"
    /// One countdown beat = one real second (3 · 2 · 1 · GO sets the rhythm of the seconds).
    private static let countStep: TimeInterval = 1.0
    private static let rules = ["The clock runs the whole time", "The clock runs the whole time",
                                "Timer hidden: count the seconds in your head"]
    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    // MARK: Setup / layout

    override func setUp() {
        backgroundColor = Theme.P.skyTop
        background.zPosition = -10
        addChild(background)
        banner.zPosition = 5
        addChild(banner)
        bannerLabel.verticalAlignmentMode = .center
        bannerLabel.zPosition = 1
        banner.addChild(bannerLabel)
        hint.fontName = Theme.skFontName(.semibold)
        hint.fontSize = 15
        hint.fontColor = Theme.P.textDim
        hint.verticalAlignmentMode = .center
        hint.zPosition = 6
        addChild(hint)
        table.zPosition = 20
        addChild(table)
        fx.zPosition = 30
        addChild(fx)
        addChild(introClock)
        addChild(introHold)
    }

    override func layoutStage() {
        let area = playArea
        guard area.width > 40, area.height > 120 else { return }
        let top = area.maxY - 6
        let bannerH: CGFloat = 26, hintH: CGFloat = 34
        // Display: two tiers (big target over the clock); the clock digits ~19% of the screen width, the target 78%.
        let dw = min(area.width - 32, 360)
        var hc = min(max((dw - 2 * TimeTapDisplay.margin(width: dw)) * 0.19, 52), 64)
        var dh = TimeTapDisplay.height(width: dw, clockHeight: hc)
        func buttonWidth() -> CGFloat {
            let avail = area.height - (bannerH + 10) - dh - 22 - hintH - 8
            return min(area.width * 0.62, 270, avail / 0.74)
        }
        var bw = buttonWidth()
        if bw < 170 { hc = 52; dh = TimeTapDisplay.height(width: dw, clockHeight: hc); bw = buttonWidth() }
        bw = max(96, bw)
        let gap = min(46, max(22, (area.height - (bannerH + 10 + dh + bw * 0.74 + hintH)) * 0.18))
        let group = bannerH + 10 + dh + gap + bw * 0.74 + hintH
        let groupTop = min(top, area.minY + (area.height + group) / 2 + area.height * 0.03)
        let bannerY = groupTop - bannerH / 2
        let displayY = groupTop - bannerH - 10 - dh / 2
        displayBottom = displayY - dh / 2
        // Button origin = plate center; its visual top is ~0.34 bw above, bottom ~0.31 bw below.
        let buttonY = displayBottom - gap - bw * 0.36
        let hintY = max(area.minY + 14, buttonY - bw * 0.31 - hintH / 2 - 4)

        background.texture = TimeTapArt.backdrop(size: size, floorY: buttonY + bw * 0.5,
                                                 spot: CGPoint(x: area.midX, y: buttonY - bw * 0.06), spotWidth: bw * 1.15)
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)

        display?.removeFromParent()
        let d = TimeTapDisplay(width: dw, clockHeight: hc)
        d.position = CGPoint(x: area.midX, y: displayY)
        d.zPosition = 4
        addChild(d)
        display = d

        button?.removeFromParent()
        let b = TimeTapButtonNode(width: bw)
        b.position = CGPoint(x: area.midX, y: buttonY)
        b.zPosition = 3
        addChild(b)
        button = b

        banner.position = CGPoint(x: area.midX, y: bannerY)
        hint.position = CGPoint(x: area.midX, y: hintY)
        lastRendered = Int.min
        rerender()
        #if DEBUG
        runDemoIfNeeded()
        #endif
    }

    private func rerender() {
        guard let s = shownState else { return }
        switch mode {
        case .final: showFinal(s, animated: false)
        case .intro: startIntro(s, beat: false)   // a relayout rebuilt the display: replay the intro (free before GO)
        case .running, .pressed, .interrupted: renderLiveFrame(s)
        default: show(s)
        }
    }

    // MARK: State

    override func show(_ state: R.State) {
        if state.result != nil { showFinal(state, animated: false); return }
        if let live = liveStep, live == state.step, mode == .intro || mode == .running || mode == .interrupted { return }
        cancelIntro()
        showStatic(state)
        mode = .idle
        updateHint()
        if isInputEnabled { enterReady() }
    }

    /// The resting screen of a state: the last result (or the first target), no intro.
    private func showStatic(_ state: R.State) {
        guard let display, let button else { return }
        table.removeAllChildren()
        display.alpha = 1
        button.alpha = 1
        banner.alpha = 1
        setBanner(state)
        if state.step > 0 { showResult(state, step: state.step - 1, animated: false) } else { showTarget(state) }
    }

    override func inputEnabledChanged() {
        if isInputEnabled { enterReady(); return }
        button?.setInviting(false)
        if mode == .intro, let s = shownState {
            // Nothing is committed before GO: leaving during the intro just returns to the resting screen.
            cancelIntro()
            showStatic(s)
        }
        updateHint()
    }

    private func enterReady() {
        guard let s = shownState, s.result == nil, isInputEnabled, mode == .idle || mode == .result || mode == .reveal
        else { return }
        if liveStep != s.step, Self.storedStart(Self.key(s, s.step)) != nil { interrupt(s); return }
        setBanner(round: R.roundFor(step: s.step))
        startIntro(s, beat: justRevealed)
    }

    private func updateHint() {
        let text: String?
        switch mode {
        case .intro: text = countBase != nil ? "One beat = one second" : (introFast ? nil : "Tap anywhere to speed up")
        case .running:
            if let s = shownState { text = "Tap the button at \(R.format(s.targets[R.roundFor(step: s.step)])) s" } else { text = nil }
        case .interrupted: text = "Round interrupted"
        default: text = nil
        }
        hint.removeAllActions()
        if let text, isInputEnabled || mode == .interrupted {
            hint.text = text
            hint.run(.fadeAlpha(to: 1, duration: 0.2))
        } else {
            hint.run(.fadeAlpha(to: 0, duration: 0.2))
        }
    }

    /// The banner for a resting state: the round, or "IT'S A TIE · TIEBREAKER NEXT" right after a tied round 2.
    private func setBanner(_ s: R.State) {
        if s.result == nil, s.step == R.regularSteps { setBanner(text: Self.tieBanner, color: TimeTapArt.amber) }
        else { setBanner(round: s.result == nil ? R.roundFor(step: s.step) : nil) }
    }

    private func setBanner(round: Int?) {
        setBanner(text: round.map { Self.bannerTitles[min(max($0, 0), 2)] } ?? "GAME OVER", color: Theme.P.text)
    }

    private func setBanner(text: String, color: UIColor) {
        let attr = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 12, weight: .bold),
                                                                 .foregroundColor: color, .kern: 1.8])
        bannerLabel.attributedText = attr
        let w = ceil(attr.size().width + 34)
        banner.texture = GameArt.texture("timetap-pill-\(Int(w))", size: CGSize(width: w, height: 26)) { ctx, r in
            let p = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 13)
            ctx.addPath(p.cgPath)
            ctx.setFillColor(Theme.pick(Theme.Dusk.ink.withAlphaComponent(0.6), UIColor(white: 1, alpha: 0.8)).cgColor)
            ctx.fillPath()
            ctx.addPath(p.cgPath)
            ctx.setStrokeColor(Theme.pick(UIColor(white: 1, alpha: 0.14), UIColor(white: 0, alpha: 0.08)).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
        banner.size = CGSize(width: w, height: 26)
    }

    private func name(_ seat: Seat) -> String {
        playerNames.indices.contains(seat) ? playerNames[seat] : "Player \(seat + 1)"
    }

    /// "YOUR TIME · R1" / "ALEX'S TIME · R1" (long names shortened so the caption never meets the corner total).
    private func timeCaption(_ seat: Seat, round: Int) -> String {
        let r = round >= R.tiebreakerRound ? "TB" : "R\(round + 1)"
        guard seat != localSeat else { return "YOUR TIME · \(r)" }
        let n = name(seat)
        return "\(n.count > 12 ? n.prefix(11) + "…" : n)'s time · \(r)"
    }

    private static func line(_ t: String, size: CGFloat = 13, color: UIColor = UIColor(white: 1, alpha: 0.82)) -> NSAttributedString {
        TimeTapDisplay.text(t, size: size, weight: .semibold, color: color)
    }

    /// The other player's result in the round being played, if they already played it (the score to beat).
    private func friendLine(_ s: R.State, round: Int) -> NSAttributedString? {
        let other = 1 - R.seatFor(step: s.step)
        guard let pts = R.points(s, seat: other, round: round) else { return nil }
        let off = s.offset[other][round]
        let txt = "\(name(other)): \(R.format(s.targets[round] + off)) · \(pts <= R.perfectPoints ? "perfect" : R.missText(off))"
        return Self.line(txt, size: 12, color: color(for: other))
    }

    // MARK: Screens

    /// Before a round starts (step 0 / not my turn yet): the target in its slot, an empty clock and the round's rule.
    private func showTarget(_ s: R.State) {
        guard let display else { return }
        let round = R.roundFor(step: s.step)
        display.clear()
        display.setChase(fast: false)
        display.setTarget(s.targets[round])
        let corner = round >= R.tiebreakerRound ? TimeTapDisplay.small("Tiebreaker · hidden", color: TimeTapArt.late)
            : TimeTapDisplay.small("Round \(round + 1) of \(R.regularRounds)", color: UIColor(white: 1, alpha: 0.5))
        display.setCaption("TIME", corner: corner)
        display.setTime(nil, unitText: nil)
        display.setSub(Self.line(Self.rules[round]))
    }

    /// Result of `step` (already in `s`).
    private func showResult(_ s: R.State, step: Int, animated: Bool, countFrom: Int? = nil, completion: (() -> Void)? = nil) {
        guard let display else { completion?(); return }
        let seat = R.seatFor(step: step), round = R.roundFor(step: step)
        guard let pts = R.points(s, seat: seat, round: round) else { completion?(); return }
        let off = s.offset[seat][round]
        let shown = s.targets[round] + off
        let timedOut = s.press[seat][round] >= R.capMs(s, round: round)
        let perfect = pts <= R.perfectPoints
        let tint = perfect ? TimeTapArt.perfect : (off < 0 ? TimeTapArt.early : TimeTapArt.late)
        let isMe = seat == localSeat
        display.clear()
        display.setChase(fast: false)
        display.setTarget(s.targets[round])
        let detail = TimeTapDisplay.small("total \(R.format(R.total(s, seat: seat)))", color: UIColor(white: 1, alpha: 0.55))
        display.setCaption(timeCaption(seat, round: round), corner: detail)
        let verdict: String
        if interruptedStep == step && isMe { verdict = "INTERRUPTED" } else if timedOut { verdict = "TIME OUT" }
        else if perfect { verdict = "PERFECT!" } else { verdict = "\(R.format(pts)) \(off < 0 ? "EARLY" : "LATE")" }
        let main = TimeTapDisplay.text(verdict, size: 17, weight: .heavy, color: tint, kern: 1.4)
        guard animated else {
            display.setTime(shown, color: tint)
            display.setSub(main)
            completion?()
            return
        }
        display.corner.alpha = 0
        display.setTime(countFrom ?? shown, color: TimeTapArt.clock)
        let settle = SKAction.run { [weak self, weak display] in
            guard let self, let display else { return }
            display.setTime(shown, color: tint)
            display.setSub(main)
            display.sub.setScale(0.85)
            display.sub.run(Motion.springScale(to: 1, duration: 0.4, damping: 0.6))
            display.corner.run(.fadeIn(withDuration: 0.3))
            if perfect {
                Motion.burst(at: display.digitsCenter, in: self.fx, colors: [TimeTapArt.perfect, Theme.P.gold, .white],
                             count: 34, radius: display.size.width * 0.5, dotSize: 3.4, zPosition: 0)
                display.flashBulbs()
                self.hapticNotify(.success)
            }
            self.playResultSting(points: pts, perfect: perfect, timedOut: timedOut)
        }
        if let from = countFrom, from != shown {
            let dur = 0.5
            display.run(.sequence([Motion.count(from: Double(from), to: Double(shown), duration: dur) { [weak display] v in
                display?.digits.setHundredths(Int(v.rounded()))
            }, settle, .wait(forDuration: 0.1)])) { completion?() }
        } else {
            display.run(.sequence([settle, .wait(forDuration: 0.1)])) { completion?() }
        }
    }

    // MARK: Intro (automatic, tap to speed up)

    private var pace: Double { introFast ? 1.0 / 3 : 1 }

    private func cancelIntro() {
        introID += 1
        introClock.removeAllActions()
        introHold.removeAllActions()
        introClock.speed = 1
        introFast = false
        countBase = nil
        if mode == .intro { mode = .idle; liveStep = nil }
    }

    /// ~0.4 s after the round becomes playable: ("YOUR TURN") -> STOP THE TIMER AT -> target pop -> READY? -> 3·2·1 -> GO.
    /// The tiebreaker opens with IT'S A TIE! (step 4) or YOUR TURN (step 5, after the friend's reveal) -> TIEBREAKER ->
    /// THE TIMER WILL BE HIDDEN.
    private func startIntro(_ s: R.State, beat: Bool) {
        guard display != nil else { return }
        cancelIntro()
        justRevealed = false
        mode = .intro
        liveStep = s.step
        lastSkipTap = -10
        let id = introID
        button?.setInviting(false)
        display?.setChase(fast: true)
        updateHint()
        let first: IntroStage
        if R.roundFor(step: s.step) >= R.tiebreakerRound {
            first = s.step == R.regularSteps ? .tie : (beat ? .yourTurn : .tiebreaker)
        } else {
            first = beat ? .yourTurn : .title
        }
        introClock.run(.wait(forDuration: 0.4)) { [weak self] in
            guard let self, self.introID == id else { return }
            self.display?.introBegin(pace: self.pace)
            self.introClock.run(.wait(forDuration: 0.25)) { [weak self] in self?.runIntro(first, s, id: id) }
        }
    }

    private func nextStage(after st: IntroStage, round: Int) -> IntroStage? {
        switch st {
        case .yourTurn: return round >= R.tiebreakerRound ? .tiebreaker : .title
        case .three, .two, .one, .go: return nil   // the countdown runs in `update` (real seconds)
        default: return IntroStage(rawValue: st.rawValue + 1)
        }
    }

    /// A short sting on the revealed time (no music in TimeTap: players count seconds): perfect = sparkle + chime,
    /// close (<= 0.10 s) = a bright chime, a time out / far off (> 0.50 s) = the soft "buh-buh", else a small blip.
    private func playResultSting(points: Int, perfect: Bool, timedOut: Bool) {
        if perfect {
            playSound(.sparkle, volume: 1.2)
            playSound(.correct, volume: 0.8)
        } else if timedOut || points > 50 {
            playSound(.wrong, volume: 0.75)
        } else if points <= 10 {
            playSound(.correct, volume: 0.8)
        } else {
            playSound(.select, volume: 0.9, pitch: 0.9)
        }
    }

    private func runIntro(_ st: IntroStage, _ s: R.State, id: Int) {
        guard introID == id, mode == .intro, liveStep == s.step, let display else { return }
        let round = R.roundFor(step: s.step), rm = reduceMotion, pace = self.pace
        var wait: TimeInterval = 0
        /// Minimum time at normal speed (on `introHold`), even after a skip tap.
        var hold: TimeInterval = 0
        switch st {
        case .yourTurn:
            display.introBeat("YOUR TURN", color: localSeat.map { color(for: $0) } ?? .white, pace: pace, reduceMotion: rm)
            wait = 0.75
        case .tie:
            let tot = R.format(R.regularTotal(s, seat: 0))
            display.introBeat("IT'S A TIE!", color: TimeTapArt.amber, line: Self.line("Both totals \(tot)"), pace: pace,
                              reduceMotion: rm)
            display.flashBulbs()
            hapticNotify(.warning)
            playSound(.whoosh, volume: 0.7)
            wait = 1.0
        case .tiebreaker:
            display.introBeat("TIEBREAKER", color: .white, line: Self.line("One more round decides it"), pace: pace,
                              reduceMotion: rm)
            haptic(.medium)
            wait = 1.0
        case .hidden:
            display.introHidden(pace: pace, reduceMotion: rm)
            haptic(.heavy)
            playSound(.whoosh, volume: 0.6, pitch: 0.8)
            hold = 1.5
            wait = 0.15
        case .title:
            display.introTitle(rule: Self.line(Self.rules[round]), line2: friendLine(s, round: round), pace: pace,
                               reduceMotion: rm)
            wait = 0.55
        case .pop:
            display.introPop(s.targets[round], reduceMotion: rm)
            if !rm {
                Motion.burst(at: display.targetCenter, in: fx, colors: [TimeTapArt.amber, Theme.P.gold, .white], count: 22,
                             radius: display.size.width * 0.36, dotSize: 3, zPosition: 0)
            }
            haptic(.medium)
            playSound(.pop, volume: 0.9)
            hold = 0.45
            wait = 0.5
        case .ready:
            display.setCaption("TIME")
            display.introSettle(pace: pace, reduceMotion: rm)
            wait = 0.7
        case .three:
            // From here on: real seconds, no speed-up (taps are ignored until GO).
            introClock.removeAllActions()
            introHold.removeAllActions()
            introClock.speed = 1
            introFast = false
            countBase = ProcessInfo.processInfo.systemUptime
            showCount(3)
            updateHint()
            return
        case .two, .one, .go:
            return
        }
        #if DEBUG
        if st == introFreeze { return }
        #endif
        guard let next = nextStage(after: st, round: round) else { return }
        let advance: () -> Void = { [weak self] in self?.runIntro(next, s, id: id) }
        if hold > 0 {
            // The popped target / the hidden-timer warning stays up at normal speed, even after a skip tap.
            introHold.run(.wait(forDuration: hold)) { [weak self] in
                guard let self, self.introID == id else { return }
                self.introClock.run(.wait(forDuration: wait), completion: advance)
            }
        } else {
            introClock.run(.wait(forDuration: wait), completion: advance)
        }
    }

    private func showCount(_ n: Int) {
        countShown = n
        display?.setCount(n, pace: 1, reduceMotion: reduceMotion)
        haptic(.light)
        playSound(.tick, volume: 1.1, pitch: n == 1 ? 1.12 : 1)
    }

    /// The 3 · 2 · 1 · GO beats, exactly `countStep` (1 s) apart from `countBase` (frame-accurate, no drift).
    private func tickCountdown() {
        guard mode == .intro, let base = countBase, let s = shownState, liveStep == s.step else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let due = base + Double(4 - countShown) * Self.countStep   // the next beat: 2 at +1 s, 1 at +2 s, GO at +3 s
        guard now >= due else { return }
        if now - due > 0.25 {
            // The scene was paused / stalled: keep the number up one more full second instead of jumping ahead.
            countBase = now - Double(3 - countShown) * Self.countStep
            return
        }
        if countShown <= 1 {
            countBase = nil
            go(s, at: due)
            return
        }
        showCount(countShown - 1)
        #if DEBUG
        if introFreeze == .two, countShown == 2 { countBase = nil }
        #endif
    }

    // MARK: Live round

    /// GO: the clock's t = 0 is the exact beat time `at` (uptime), one second after "1".
    private func go(_ s: R.State, at time: TimeInterval) {
        guard mode == .intro, liveStep == s.step else { return }
        introClock.removeAllActions()
        introHold.removeAllActions()
        introClock.speed = 1
        introFast = false
        countBase = nil
        goTime = time
        Self.storeStart(Self.key(s, s.step), Date().timeIntervalSince1970)   // the round is committed from here
        mode = .running
        lastRendered = Int.min
        display?.setWord("GO!", color: TimeTapArt.go, reduceMotion: reduceMotion)
        haptic(.medium)
        playSound(.go, volume: 1.1)
        renderLiveFrame(s)
        updateHint()
    }

    /// Captions for the live phases (also used after a relayout).
    private func renderLiveFrame(_ s: R.State) {
        guard let display, let step = liveStep else { return }
        let round = R.roundFor(step: step)
        switch mode {
        case .running:
            display.setTarget(s.targets[round])
            if R.visibility(round: round) == .blind {
                display.setCaption("TIME", corner: TimeTapDisplay.small("Timer hidden", color: TimeTapArt.late))
                display.setSub(Self.line("Count the seconds in your head"))
            } else {
                display.setCaption("TIME")
                display.setSub(nil)
            }
            display.setChase(fast: true)
        case .interrupted:
            showInterrupted(s)
        default:
            break
        }
    }

    override func update(_ currentTime: TimeInterval) {
        if mode == .intro { tickCountdown(); return }
        guard mode == .running, let s = shownState, let step = liveStep, let display else { return }
        let ms = Int((ProcessInfo.processInfo.systemUptime - goTime) * 1000)
        let round = R.roundFor(step: step)
        let cap = R.capMs(s, round: round)
        if ms >= cap { press(ms: cap, s, timeout: true); return }
        guard ms >= 320 else { return }   // "GO!" stays up a moment
        let value = R.visibility(round: round) == .blind ? -1 : ms / 10
        guard value != lastRendered else { return }
        lastRendered = value
        if value < 0 { display.setTime(nil, dashes: true) } else { display.setTime(value) }
    }

    private func press(ms: Int, _ s: R.State, timeout: Bool) {
        guard mode == .running, let step = liveStep, step == s.step else { return }
        let cap = R.capMs(s, round: R.roundFor(step: step))
        let p = min(max(0, ms), cap)
        mode = .pressed
        display?.digits.removeAllActions()
        // Stop the clock on the exact press time, this very frame (also in the hidden tiebreaker) — no count-up, no wait.
        display?.digits.alpha = 1
        display?.setTime(p / 10, color: TimeTapArt.clock)
        if !timeout {
            button?.press()
            haptic(.heavy)
            playSound(.tap, volume: 1.5, pitch: 0.8)
        } else {
            hapticNotify(.warning)
        }
        updateHint()
        submit(R.Move(r: step, p: p))
    }

    private func interrupt(_ s: R.State) {
        mode = .interrupted
        liveStep = s.step
        interruptedStep = s.step
        button?.setInviting(false)
        showInterrupted(s)
        updateHint()
        hapticNotify(.warning)
        playSound(.wrong, volume: 0.7)
        let cap = R.capMs(s, round: R.roundFor(step: s.step))
        run(.wait(forDuration: 1.8)) { [weak self] in
            guard let self, self.mode == .interrupted, self.shownState?.step == s.step else { return }
            self.mode = .pressed
            self.submit(R.Move(r: s.step, p: cap))
        }
    }

    private func showInterrupted(_ s: R.State) {
        guard let display else { return }
        display.clear()
        display.setChase(fast: false)
        display.setTarget(s.targets[R.roundFor(step: s.step)])
        display.setCaption("ROUND INTERRUPTED", corner: TimeTapDisplay.small("+5.00", color: TimeTapArt.late))
        display.setTime(nil, color: TimeTapArt.late, dashes: true)
        display.setSub(Self.line("Started, then closed: it counts as a miss", color: TimeTapArt.late))
    }

    // MARK: Animate

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        guard let display, let button, R.points(after, seat: seat, round: R.roundFor(step: move.r)) != nil else {
            show(after); completion(); return
        }
        let step = move.r, round = R.roundFor(step: step)
        if seat == localSeat { Self.storeStart(Self.key(before, step), nil) }
        cancelIntro()
        table.removeAllChildren()
        display.alpha = 1; button.alpha = 1; banner.alpha = 1
        setBanner(round: round)
        button.setInviting(false)
        let finish: () -> Void = { [weak self] in
            guard let self else { completion(); return }
            if after.result != nil {
                self.run(.wait(forDuration: 1.1)) { [weak self] in
                    self?.showFinal(after, animated: true)
                    self?.run(.wait(forDuration: 0.6), completion: completion)
                }
            } else {
                self.mode = .result
                if after.step == R.regularSteps { self.announceTie() }   // tied after round 2: the tiebreaker is next
                completion()
            }
        }
        let shown = after.targets[round] + after.offset[seat][round]
        if !isReplay, liveStep == step, mode == .pressed {
            // My own live press: reveal the time (counted up when the clock was hidden).
            liveStep = nil
            mode = .result
            // The clock already stopped on the press (press(ms:)): only an interrupted round counts up.
            showResult(after, step: step, animated: true, countFrom: interruptedStep == step ? 0 : nil) { [weak self] in
                self?.run(.wait(forDuration: 0.6), completion: finish)
            }
            updateHint()
            return
        }
        // Friend's round (or a bot's): a short reveal, the clock races to their press.
        liveStep = nil
        mode = .reveal
        justRevealed = seat != localSeat && after.result == nil
        updateHint()
        display.clear()
        display.setChase(fast: true)
        display.setTarget(after.targets[round])
        display.setCaption(timeCaption(seat, round: round))
        display.setTime(0)
        let dur = 0.9
        display.run(.sequence([
            .wait(forDuration: 0.15),
            Motion.count(from: 0, to: Double(shown), duration: dur) { [weak display] v in display?.digits.setHundredths(Int(v)) },
            .run { [weak self] in
                self?.button?.press()
                self?.haptic(.medium)
                self?.playSound(.tap, volume: 1.3, pitch: 0.8)
            },
        ])) { [weak self] in
            self?.showResult(after, step: step, animated: true) { [weak self] in
                self?.run(.wait(forDuration: 0.7), completion: finish)
            }
        }
    }

    /// Round 2 ended in a tie: the banner turns into "IT'S A TIE · TIEBREAKER NEXT" (gold) with a small pop.
    private func announceTie() {
        setBanner(text: Self.tieBanner, color: TimeTapArt.amber)
        banner.removeAllActions()
        banner.setScale(reduceMotion ? 1 : 0.8)
        if !reduceMotion { banner.run(Motion.springScale(to: 1, duration: 0.45, damping: 0.55)) }
        display?.flashBulbs()
        hapticNotify(.warning)
        playSound(.chipClink, volume: 0.8)
    }

    // MARK: Final table

    private func showFinal(_ s: R.State, animated: Bool) {
        cancelIntro()
        mode = .final
        button?.setInviting(false)
        updateHint()
        table.removeAllChildren()
        let fade: (SKNode?) -> Void = { n in
            guard let n else { return }
            if animated { n.run(.fadeAlpha(to: 0, duration: 0.3)) } else { n.alpha = 0 }
        }
        fade(display); fade(button); fade(banner)
        let area = playArea
        let topY = area.maxY - 8
        let bottomY = min(area.minY + Self.panelZone + 40, topY - 230)
        let regionH = topY - bottomY
        let cw = min(area.width - 28, 360)
        let rows = R.hasTiebreaker(s) ? R.rounds : R.regularRounds   // the tiebreaker row only when it was played
        let rh = min(42, max(28, (regionH - 70) / 5))
        let ch = 60 + rh * CGFloat(rows + 2) + 8
        let card = SKSpriteNode(texture: GameArt.texture("timetap-card-\(Int(cw))x\(Int(ch))", size: CGSize(width: cw, height: ch)) { ctx, r in
            let p = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 22)
            ctx.addPath(p.cgPath)
            ctx.setFillColor(Theme.pick(Theme.Dusk.ink.withAlphaComponent(0.72), UIColor(white: 1, alpha: 0.86)).cgColor)
            ctx.fillPath()
            ctx.addPath(p.cgPath)
            ctx.setStrokeColor(Theme.pick(UIColor(white: 1, alpha: 0.13), UIColor(white: 0, alpha: 0.07)).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        })
        card.size = CGSize(width: cw, height: ch)
        let cy = min(topY - ch / 2, bottomY + regionH / 2)
        table.position = CGPoint(x: area.midX, y: cy)
        table.addChild(card)

        let text = Theme.P.text, dim = Theme.P.textDim
        func label(_ t: String, _ size: CGFloat, _ weight: UIFont.Weight, _ c: UIColor, x: CGFloat, y: CGFloat,
                   align: SKLabelHorizontalAlignmentMode = .center, kern: CGFloat = 0) {
            let l = SKLabelNode()
            l.attributedText = NSAttributedString(string: t, attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight), .foregroundColor: c, .kern: kern])
            l.horizontalAlignmentMode = align
            l.verticalAlignmentMode = .center
            l.position = CGPoint(x: x, y: y)
            l.zPosition = 2
            table.addChild(l)
        }
        let left = -cw / 2 + 18
        let cols: [CGFloat] = [-cw / 2 + cw * 0.53, -cw / 2 + cw * 0.81]
        let colW = cw * 0.27
        var y = ch / 2 - 24
        label("GAME OVER", 12, .bold, dim, x: left, y: y, align: .left, kern: 1.8)
        label("LOWEST TOTAL WINS", 10, .bold, Theme.P.textFaint, x: cw / 2 - 18, y: y, align: .right, kern: 1.4)
        y -= 34
        let winner: Seat? = { if case .win(let w)? = s.result { return w } else { return nil } }()
        if let w = winner {
            // Winner's column: a soft tinted lane from the names down to the total.
            let laneH = rh * CGFloat(rows + 1) + 26
            let lane = SKShapeNode(rect: CGRect(x: -colW / 2, y: -laneH / 2, width: colW, height: laneH), cornerRadius: 14)
            lane.fillColor = color(for: w).withAlphaComponent(Theme.pick(0.2, 0.16))
            lane.strokeColor = color(for: w).withAlphaComponent(0.45)
            lane.lineWidth = 1
            lane.position = CGPoint(x: cols[w], y: y + 13 - laneH / 2)
            lane.zPosition = 1
            table.addChild(lane)
        }
        for seat in 0..<2 {
            label(name(seat), 14, .bold, color(for: seat), x: cols[seat], y: y)
        }
        for round in 0..<rows {
            y -= rh
            if round >= R.tiebreakerRound {
                label("TIEBREAKER", 9, .bold, TimeTapArt.amber, x: left, y: y + 8, align: .left, kern: 1.2)
                label("\(R.format(s.targets[round])) s · hidden", 12, .semibold, dim, x: left, y: y - 7, align: .left)
            } else {
                label("R\(round + 1)  \(R.format(s.targets[round])) s", 13, .semibold, dim, x: left, y: y, align: .left)
            }
            let p0 = R.points(s, seat: 0, round: round) ?? 0, p1 = R.points(s, seat: 1, round: round) ?? 0
            for seat in 0..<2 {
                let off = s.offset[seat][round], pts = seat == 0 ? p0 : p1
                let better = pts < (seat == 0 ? p1 : p0)
                let t = pts <= R.perfectPoints ? "perfect" : R.missText(off)
                let c = pts <= R.perfectPoints ? Theme.P.gold : (better ? text : dim)
                label(t, 14, better ? .bold : .medium, c, x: cols[seat], y: y)
            }
        }
        y -= rh * 0.55
        let rule = SKSpriteNode(color: Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.08)),
                                size: CGSize(width: cw - 32, height: 1))
        rule.position = CGPoint(x: 0, y: y)
        rule.zPosition = 2
        table.addChild(rule)
        y -= rh * 0.6
        label("TOTAL", 12, .bold, dim, x: left, y: y, align: .left, kern: 1.6)
        for seat in 0..<2 {
            let won = winner == seat
            label(R.format(R.total(s, seat: seat)), 24, .heavy, won ? Theme.P.gold : text, x: cols[seat], y: y)
        }
        if winner == nil { label("DRAW", 10, .bold, dim, x: 0, y: y - 18, kern: 1.4) }
        else if rows > R.regularRounds { label("DECIDED BY THE TIEBREAKER", 9, .bold, TimeTapArt.amber, x: 0, y: y - 27, kern: 1.2) }
        if animated {
            table.alpha = 0
            table.setScale(0.96)
            table.position.y -= 10
            table.run(.group([.fadeIn(withDuration: 0.3), Motion.springScale(to: 1, duration: 0.55, damping: 0.75),
                              Motion.springMove(to: CGPoint(x: area.midX, y: cy), duration: 0.55, damping: 0.8)]))
            if let w = winner {
                let p = CGPoint(x: area.midX + cols[w], y: cy + y)
                run(.wait(forDuration: 0.35)) { [weak self] in
                    guard let self else { return }
                    Motion.burst(at: p, in: self.fx, colors: [Theme.P.gold, self.color(for: w), .white], count: 26,
                                 radius: 60, dotSize: 3, zPosition: 0)
                }
            }
        }
    }

    // MARK: Input (taps only)

    private func hitsButton(_ p: CGPoint) -> Bool {
        guard let button else { return false }
        return button.visualFrame.insetBy(dx: -26, dy: -26).contains(p)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isInputEnabled, let t = touches.first, let s = shownState, let button else { return }
        let p = t.location(in: self)
        switch mode {
        case .intro:
            // The 3 · 2 · 1 countdown always runs in real seconds: taps do nothing there.
            guard countBase == nil else { return }
            // A tap anywhere makes the rest of the intro run 3x faster (the target pop still holds, see runIntro).
            lastSkipTap = t.timestamp
            if hitsButton(p) { button.wobble() }
            guard !introFast else { return }
            introFast = true
            introClock.speed = 3
            hapticSelection()
            playSound(.tap, volume: 0.6)
            updateHint()
        case .running:
            // The whole stage under the display is the button while the clock runs (a near miss still counts).
            guard p.y < displayBottom else { return }
            let ms = Int(((t.timestamp - goTime) * 1000).rounded())
            // A skip tap that ran into GO is not a press: ignore touches < 150 ms after GO if one came < 0.3 s before it.
            if ms < 150, goTime - lastSkipTap < 0.3 { return }
            press(ms: ms, s, timeout: false)
        default:
            break
        }
    }

    // MARK: Committed rounds (anti-redo)

    /// Round start times ("seed.step" -> epoch seconds), written at GO. If a round is reopened with an entry left
    /// (Messages collapsed / app killed mid-round), it isn't offered again: it ends as a 5.00 miss.
    private static let startsKey = "timeTap.roundStarts"

    private static func key(_ s: R.State, _ step: Int) -> String { "\(s.seed).\(step)" }

    private static func storedStart(_ key: String) -> Double? {
        (UserDefaults.standard.dictionary(forKey: startsKey) as? [String: Double])?[key]
    }

    private static func storeStart(_ key: String, _ value: Double?) {
        var all = (UserDefaults.standard.dictionary(forKey: startsKey) as? [String: Double]) ?? [:]
        guard value != nil || all[key] != nil else { return }
        let cutoff = Date().timeIntervalSince1970 - 7 * 86_400
        all = all.filter { $0.value > cutoff }
        all[key] = value
        UserDefaults.standard.set(all, forKey: startsKey)
    }

    // MARK: DEBUG demos (Lab screenshots)

    #if DEBUG
    private var demoDone = false

    private func runDemoIfNeeded() {
        guard !demoDone, let demo = UserDefaults.standard.string(forKey: "timeTapDemo") else { return }
        demoDone = true
        let freeze = UserDefaults.standard.bool(forKey: "timeTapFreeze")
        run(.wait(forDuration: 0.7)) { [weak self] in
            guard let self, let s0 = self.shownState else { return }
            let me = self.localSeat ?? 0
            var rng = SeededRandom(seed: s0.seed, stream: 99)
            func advance(_ s: R.State, to step: Int) -> R.State {
                var s = s
                while s.step < step, s.result == nil {
                    s = R.apply(R.botMove(for: R.seatFor(step: s.step), in: s, rng: &rng), by: R.seatFor(step: s.step), to: s)
                }
                return s
            }
            /// Regular rounds played to a tie (0.40 each: +0.30 / -0.20 / -0.10 / +0.20), up to `step` (<= 4).
            func tied(_ step: Int) -> R.State {
                var s = s0
                let offs = [300, -200, -100, 200]
                while s.step < min(step, R.regularSteps) {
                    let m = R.Move(r: s.step, p: s.targets[R.roundFor(step: s.step)] * 10 + offs[s.step])
                    s = R.apply(m, by: R.seatFor(step: s.step), to: s)
                }
                return s
            }
            switch demo {
            case "intro", "pop", "ready", "countdown", "tiebreak":
                // Restart the auto intro; with -timeTapFreeze it holds on the title / pop / READY? / "2" / the
                // tiebreaker's "THE TIMER WILL BE HIDDEN".
                let stops: [String: IntroStage] = ["intro": .title, "pop": .pop, "ready": .ready, "countdown": .two,
                                                   "tiebreak": .hidden]
                self.introFreeze = freeze ? stops[demo] : nil
                let s = demo == "tiebreak" ? tied(R.regularSteps) : s0
                self.shownState = s
                self.setBanner(round: R.roundFor(step: s.step))
                self.startIntro(s, beat: false)
            case "running", "running2", "blind", "hidden":
                let s = demo == "running2" ? advance(s0, to: 2) : (demo == "blind" || demo == "hidden" ? tied(4) : s0)
                self.cancelIntro()
                self.display?.clear()
                self.shownState = s
                self.setBanner(round: R.roundFor(step: s.step))
                self.liveStep = s.step
                self.mode = .running
                self.renderLiveFrame(s)
                self.updateHint()
                let hidden = R.visibility(round: R.roundFor(step: s.step)) == .blind
                let shown = demo == "running2" ? 143 : (hidden ? 240 : 87)
                self.goTime = ProcessInfo.processInfo.systemUptime - Double(shown) / 100
                if freeze {
                    self.mode = .pressed   // stop the update loop at this frame
                    if hidden { self.display?.setTime(nil, dashes: true) } else { self.display?.setTime(shown) }
                }
            case "result", "perfect":
                let round = R.roundFor(step: s0.step)
                let p = s0.targets[round] * 10 + (demo == "perfect" ? 4 : 30)
                let s = R.apply(R.Move(r: s0.step, p: p), by: R.seatFor(step: s0.step), to: s0)
                self.cancelIntro()
                self.shownState = s
                self.liveStep = s0.step
                self.mode = .pressed
                self.updateHint()
                self.button?.press()
                self.showResult(s, step: s0.step, animated: true, countFrom: nil)
            case "reveal":
                let friend = 1 - me
                let before = advance(s0, to: friend)
                let round = R.roundFor(step: before.step)
                let move = R.Move(r: before.step, p: before.targets[round] * 10 - 170)
                let after = R.apply(move, by: friend, to: before)
                self.shownState = after
                self.animate(move, by: friend, from: before, to: after, isReplay: true) { [weak self] in
                    guard let self, !freeze else { return }
                    self.mode = .idle
                    self.enterReady()
                }
            case "tie":
                // The friend's round 2 ends in a tie: reveal -> "IT'S A TIE · TIEBREAKER NEXT" -> the tiebreaker intro.
                let before = tied(R.regularSteps - 1)
                let move = R.Move(r: before.step, p: before.targets[1] * 10 + 200)
                let after = R.apply(move, by: R.seatFor(step: before.step), to: before)
                self.shownState = after
                self.animate(move, by: R.seatFor(step: before.step), from: before, to: after, isReplay: true) { [weak self] in
                    guard let self, !freeze else { return }
                    self.mode = .idle
                    self.enterReady()
                }
            case "final", "finaltb":
                let s = advance(demo == "finaltb" ? tied(R.regularSteps) : s0, to: R.steps)
                self.shownState = s
                self.showFinal(s, animated: true)
            default:
                break
            }
        }
    }
    #endif
}
