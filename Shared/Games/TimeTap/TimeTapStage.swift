import SpriteKit
import UIKit

/// TimeTap: a game-show stage at dusk (or a pastel studio by day). The big red push button is the hero; the marquee
/// display above it shows the target, the 3-2-1 countdown, the running clock and the result.
///
/// Flow of a round (local player): ready ("Tap the button to start") -> countdown 3·2·1 -> GO (round committed: the
/// start is persisted, see `storeStart`) -> running (clock visible / fades halfway / blind) -> press -> `submit`.
/// `animate` then shows the result; a friend's (or bot's) round plays as a short reveal (<= 2 s).
///
/// DEBUG Lab flags: `-timeTapDemo target|countdown|running|blind|result|perfect|reveal|final`, `-timeTapFreeze YES`.
final class TimeTapStage: GameStage<TimeTapRules> {
    typealias R = TimeTapRules

    private enum Mode { case idle, ready, countdown, running, pressed, interrupted, result, reveal, final }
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

    /// Live round: the step being played (countdown / running / just pressed).
    private var liveStep: Int?
    private var goTime: TimeInterval = 0
    private var interruptedStep: Int?
    private var lastRendered = Int.min

    private static let bannerTitles = ["ROUND 1 · WARM-UP", "ROUND 2 · FADE", "ROUND 3 · BLIND"]
    private static let countStep: TimeInterval = 0.62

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
    }

    override func layoutStage() {
        let area = playArea
        guard area.width > 40, area.height > 120 else { return }
        let top = area.maxY - 6
        let bannerH: CGFloat = 26, hintH: CGFloat = 34
        let dw = min(area.width - 32, 360)
        var dh = min(max(dw * 0.48, 138), 172)
        func buttonWidth() -> CGFloat {
            let avail = area.height - (bannerH + 10) - dh - 22 - hintH - 8
            return min(area.width * 0.62, 270, avail / 0.74)
        }
        var bw = buttonWidth()
        if bw < 160 { dh = 138; bw = buttonWidth() }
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
        let d = TimeTapDisplay(size: CGSize(width: dw, height: dh))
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
        case .countdown, .running, .pressed, .interrupted: renderLiveFrame(s)
        default: show(s)
        }
    }

    // MARK: State

    override func show(_ state: R.State) {
        guard let display, let button else { return }
        if state.result != nil { showFinal(state, animated: false); return }
        if let live = liveStep, live == state.step, mode == .countdown || mode == .running || mode == .interrupted { return }
        table.removeAllChildren()
        display.alpha = 1
        button.alpha = 1
        banner.alpha = 1
        setBanner(round: R.roundFor(step: state.step))
        if state.step > 0 { showResult(state, step: state.step - 1, animated: false) } else { showTarget(state) }
        mode = .idle
        updateHint()
        if isInputEnabled { enterReady() }
    }

    override func inputEnabledChanged() {
        if isInputEnabled { enterReady() } else { button?.setInviting(false); updateHint() }
    }

    private func enterReady() {
        guard let s = shownState, s.result == nil, isInputEnabled, mode == .idle || mode == .result || mode == .reveal || mode == .ready
        else { return }
        if liveStep != s.step, Self.storedStart(Self.key(s, s.step)) != nil { interrupt(s); return }
        mode = .ready
        setBanner(round: R.roundFor(step: s.step))
        showTarget(s)
        button?.setInviting(true)
        updateHint()
    }

    private func updateHint() {
        let text: String?
        switch mode {
        case .ready: text = "Tap the button to start"
        case .countdown: text = "Wait for GO…"
        case .running:
            if let s = shownState { text = "Tap at \(R.format(s.targets[R.roundFor(step: s.step)])) s" } else { text = nil }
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

    private func setBanner(round: Int?) {
        let text = round.map { Self.bannerTitles[min(max($0, 0), 2)] } ?? "GAME OVER"
        let attr = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 12, weight: .bold),
                                                                 .foregroundColor: Theme.P.text, .kern: 1.8])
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

    private func targetText(_ s: R.State, round: Int) -> String { "TARGET \(R.format(s.targets[round])) S" }

    // MARK: Screens

    private func showTarget(_ s: R.State) {
        guard let display else { return }
        let round = R.roundFor(step: s.step)
        display.clear()
        display.setChase(fast: false)
        display.setCaption("TARGET", corner: "ROUND \(round + 1) OF 3")
        display.setTime(s.targets[round])
        let rule = ["Stop the clock at exactly this time", "The clock fades out halfway", "Blind: no clock, count in your head"][round]
        var line2: NSAttributedString?
        let other = 1 - R.seatFor(step: s.step)
        if let pts = R.points(s, seat: other, round: round) {
            let off = s.offset[other][round]
            let txt = "\(name(other)): \(R.format(s.targets[round] + off)) · \(pts <= R.perfectPoints ? "perfect" : R.missText(off))"
            line2 = TimeTapDisplay.text(txt, size: 12, weight: .semibold, color: color(for: other))
        }
        display.setSub(TimeTapDisplay.text(rule, size: 13, weight: .semibold, color: UIColor(white: 1, alpha: 0.82)), line2)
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
        display.setChase(fast: false)
        display.setCaption(isMe ? "YOUR TIME · R\(round + 1)" : "\(name(seat))'s time · R\(round + 1)",
                           corner: targetText(s, round: round))
        let verdict: String
        if interruptedStep == step && isMe { verdict = "INTERRUPTED" } else if timedOut { verdict = "TIME OUT" }
        else if perfect { verdict = "PERFECT!" } else { verdict = "\(R.format(pts)) \(off < 0 ? "EARLY" : "LATE")" }
        let main = TimeTapDisplay.text(verdict, size: 17, weight: .heavy, color: tint, kern: 1.4)
        let detail = TimeTapDisplay.text("+\(R.format(pts)) · total \(R.format(R.total(s, seat: seat)))", size: 12,
                                         weight: .semibold, color: UIColor(white: 1, alpha: 0.7))
        guard animated else {
            display.setTime(shown, color: tint)
            display.setSub(main, detail)
            completion?()
            return
        }
        display.setSub(nil, nil)
        display.setTime(countFrom ?? shown, color: TimeTapArt.amber)
        let settle = SKAction.run { [weak self, weak display] in
            guard let self, let display else { return }
            display.setTime(shown, color: tint)
            display.setSub(main, detail)
            for l in [display.sub, display.sub2] {
                l.setScale(0.85)
                l.run(Motion.springScale(to: 1, duration: 0.4, damping: 0.6))
            }
            if perfect {
                Motion.burst(at: display.digitsCenter, in: self.fx, colors: [TimeTapArt.perfect, Theme.P.gold, .white],
                             count: 34, radius: display.size.width * 0.5, dotSize: 3.4, zPosition: 0)
                display.flashBulbs()
                self.hapticNotify(.success)
            }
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

    // MARK: Live round

    private func startCountdown(_ s: R.State, freezeAt: Int? = nil) {
        guard let display else { return }
        mode = .countdown
        liveStep = s.step
        button?.setInviting(false)
        display.setChase(fast: true)
        let round = R.roundFor(step: s.step)
        display.setCaption("GET READY", corner: targetText(s, round: round))
        display.setSub(TimeTapDisplay.text("Press at exactly \(R.format(s.targets[round])) s", size: 13, weight: .semibold,
                                           color: UIColor(white: 1, alpha: 0.82)))
        updateHint()
        var seq: [SKAction] = []
        for n in [3, 2, 1] {
            seq.append(.run { [weak self] in self?.display?.setCount(n); self?.haptic(.light) })
            if n == freezeAt { break }
            seq.append(.wait(forDuration: Self.countStep))
        }
        if freezeAt == nil { seq.append(.run { [weak self] in self?.go(s) }) }
        run(.sequence(seq), withKey: "countdown")
    }

    private func go(_ s: R.State) {
        guard mode == .countdown, liveStep == s.step else { return }
        goTime = ProcessInfo.processInfo.systemUptime
        Self.storeStart(Self.key(s, s.step), Date().timeIntervalSince1970)   // the round is committed from here
        mode = .running
        lastRendered = Int.min
        display?.setWord("GO!", color: TimeTapArt.perfect)
        haptic(.medium)
        renderLiveFrame(s)
        updateHint()
    }

    /// Captions for the live phases (also used after a relayout).
    private func renderLiveFrame(_ s: R.State) {
        guard let display, let step = liveStep else { return }
        let round = R.roundFor(step: step)
        switch mode {
        case .countdown:
            display.setCaption("GET READY", corner: targetText(s, round: round))
        case .running:
            let vis = R.visibility(round: round)
            display.setCaption(vis == .blind ? "BLIND" : "TIME", corner: targetText(s, round: round))
            let sub = vis == .visible ? "Stop the clock at \(R.format(s.targets[round])) s"
                : (vis == .fade ? "The clock fades halfway · keep counting" : "No clock · count in your head")
            display.setSub(TimeTapDisplay.text(sub, size: 13, weight: .semibold, color: UIColor(white: 1, alpha: 0.82)))
            display.setChase(fast: true)
        case .interrupted:
            showInterrupted(s)
        default:
            break
        }
    }

    override func update(_ currentTime: TimeInterval) {
        guard mode == .running, let s = shownState, let step = liveStep, let display else { return }
        let ms = Int((ProcessInfo.processInfo.systemUptime - goTime) * 1000)
        let round = R.roundFor(step: step)
        let cap = R.capMs(s, round: round)
        if ms >= cap { press(ms: cap, s, timeout: true); return }
        guard ms >= 320 else { return }   // "GO!" stays up a moment
        let target = s.targets[round] * 10
        let value: Int
        switch R.visibility(round: round) {
        case .visible: value = ms / 10
        case .fade: value = ms < target / 2 ? ms / 10 : -1
        case .blind: value = -1
        }
        guard value != lastRendered else { return }
        if value < 0, lastRendered >= 0 {
            // Halfway fade: the digits dissolve into ghost segments.
            lastRendered = value
            display.digits.run(.sequence([.fadeAlpha(to: 0, duration: 0.3), .run { [weak display] in
                display?.setTime(nil, dashes: true)
                display?.digits.alpha = 0
            }, .fadeAlpha(to: 1, duration: 0.3)]))
            return
        }
        lastRendered = value
        if value < 0 { display.setTime(nil, dashes: true) } else { display.setTime(value) }
    }

    private func press(ms: Int, _ s: R.State, timeout: Bool) {
        guard mode == .running, let step = liveStep, step == s.step else { return }
        let cap = R.capMs(s, round: R.roundFor(step: step))
        let p = min(max(0, ms), cap)
        mode = .pressed
        display?.digits.removeAllActions()
        // Stop the clock on the exact press time, this very frame (also in Fade / Blind rounds) — no count-up, no wait.
        display?.digits.alpha = 1
        display?.setTime(p / 10, color: TimeTapArt.amber)
        if !timeout {
            button?.press()
            haptic(.heavy)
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
        let cap = R.capMs(s, round: R.roundFor(step: s.step))
        run(.wait(forDuration: 1.8)) { [weak self] in
            guard let self, self.mode == .interrupted, self.shownState?.step == s.step else { return }
            self.mode = .pressed
            self.submit(R.Move(r: s.step, p: cap))
        }
    }

    private func showInterrupted(_ s: R.State) {
        guard let display else { return }
        display.setChase(fast: false)
        display.setCaption("ROUND INTERRUPTED", corner: targetText(s, round: R.roundFor(step: s.step)))
        display.setTime(nil, color: TimeTapArt.late, dashes: true)
        display.setSub(TimeTapDisplay.text("This round started and was closed", size: 13, weight: .semibold,
                                           color: UIColor(white: 1, alpha: 0.82)),
                       TimeTapDisplay.text("It counts as a miss: +5.00", size: 12, weight: .semibold, color: TimeTapArt.late))
    }

    // MARK: Animate

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        guard let display, let button, R.points(after, seat: seat, round: R.roundFor(step: move.r)) != nil else {
            show(after); completion(); return
        }
        let step = move.r, round = R.roundFor(step: step)
        if seat == localSeat { Self.storeStart(Self.key(before, step), nil) }
        removeAction(forKey: "countdown")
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
                completion()
            }
        }
        let shown = after.targets[round] + after.offset[seat][round]
        if !isReplay, liveStep == step, mode == .pressed {
            // My own live press: reveal the time (counted up when the clock was hidden).
            liveStep = nil
            mode = .result
            let vis = R.visibility(round: round)
            let hidden = interruptedStep == step || vis == .blind || (vis == .fade && lastRendered < 0)
            // The clock already stopped on the press (press(ms:)): only an interrupted round counts up.
            showResult(after, step: step, animated: true, countFrom: interruptedStep == step && hidden ? 0 : nil) { [weak self] in
                self?.run(.wait(forDuration: 0.6), completion: finish)
            }
            updateHint()
            return
        }
        // Friend's round (or a bot's): a short reveal, the clock races to their press.
        liveStep = nil
        mode = .reveal
        updateHint()
        display.setChase(fast: true)
        display.setCaption(seat == localSeat ? "YOUR TIME · R\(round + 1)" : "\(name(seat))'s time · R\(round + 1)",
                           corner: targetText(after, round: round))
        display.setSub(nil, nil)
        display.setTime(0)
        let dur = 0.9
        display.run(.sequence([
            .wait(forDuration: 0.15),
            Motion.count(from: 0, to: Double(shown), duration: dur) { [weak display] v in display?.digits.setHundredths(Int(v)) },
            .run { [weak self] in self?.button?.press(); self?.haptic(.medium) },
        ])) { [weak self] in
            self?.showResult(after, step: step, animated: true) { [weak self] in
                self?.run(.wait(forDuration: 0.7), completion: finish)
            }
        }
    }

    // MARK: Final table

    private func showFinal(_ s: R.State, animated: Bool) {
        mode = .final
        removeAction(forKey: "countdown")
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
        let rh = min(42, max(28, (regionH - 70) / 5))
        let ch = 60 + rh * 5 + 8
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
            let laneH = rh * 4 + 26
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
        for round in 0..<R.rounds {
            y -= rh
            label("R\(round + 1)  \(R.format(s.targets[round])) s", 13, .semibold, dim, x: left, y: y, align: .left)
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
        case .ready:
            guard hitsButton(p) else { return }
            button.press()
            haptic(.medium)
            startCountdown(s)
        case .countdown:
            if hitsButton(p) { button.wobble(); haptic(.light) }
        case .running:
            // The whole stage under the display is the button while the clock runs (a near miss still counts).
            guard p.y < displayBottom else { return }
            press(ms: Int(((t.timestamp - goTime) * 1000).rounded()), s, timeout: false)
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
            switch demo {
            case "target":
                self.mode = .idle
                self.enterReady()
            case "countdown":
                self.startCountdown(s0, freezeAt: freeze ? 2 : nil)
            case "running", "blind":
                let s = demo == "blind" ? advance(s0, to: 4) : s0
                self.shownState = s
                self.setBanner(round: R.roundFor(step: s.step))
                self.liveStep = s.step
                self.mode = .running
                self.renderLiveFrame(s)
                self.updateHint()
                self.goTime = ProcessInfo.processInfo.systemUptime - (demo == "blind" ? 2.4 : 0.87)
                if freeze {
                    self.mode = .pressed   // stop the update loop at this frame
                    if demo == "blind" { self.display?.setTime(nil, dashes: true) } else { self.display?.setTime(87) }
                }
            case "result", "perfect":
                let round = R.roundFor(step: s0.step)
                let p = s0.targets[round] * 10 + (demo == "perfect" ? 4 : 30)
                let s = R.apply(R.Move(r: s0.step, p: p), by: R.seatFor(step: s0.step), to: s0)
                self.shownState = s
                self.liveStep = s0.step
                self.mode = .pressed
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
            case "final":
                let s = advance(s0, to: R.steps)
                self.shownState = s
                self.showFinal(s, animated: true)
            default:
                break
            }
        }
    }
    #endif
}
