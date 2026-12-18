import SpriteKit
import UIKit

/// Math Quiz: a cheerful quiz room (Dusk: deep violet; Daylight: pastel) with slowly drifting + − × ÷ glyphs. The big
/// bubbly question builds left to right (first number, operator, second number, "= ?" — boom, boom, boom), then three
/// candy-colored answer tiles pop up and the clock starts. Right = everything turns green (the "?" becomes the answer,
/// confetti, the time flies into the total) and the next question slides in; wrong = red flash, gentle shake, "+2 s",
/// that tile stays dimmed and the player keeps trying. No right answer by 20 s = time's up (20 s + penalties).
///
/// The match creator first picks the level (three big Easy / Medium / Hard pills; default = the
/// last choice, Medium at first): it is sent with the first round and sets every round for both players.
///
/// Flow of a round (local player): automatic intro ("ROUND 1" + rules -> READY? -> 3 · 2 · 1 in real seconds -> GO!;
/// taps speed up the part before the countdown) -> 5 questions -> `submit` (all taps of the round) -> `animate` shows the
/// round summary card. The round is committed when its first question starts: taps are saved locally after every tap
/// (`MathQuizRoundStore`); reopening an interrupted round submits what was played (the rest = 20 s each).
/// A friend's (or bot's) round plays as a short recap card (<= 2.5 s), then my round's intro.
///
/// DEBUG Lab flags: `-mathQuizDemo picker|pick|intro|question|answers|correct|wrong|summary|reveal|final`, `-mathQuizFreeze YES`,
/// `-mathQuizLevel 0|1|2` (the creator's level in demos / the picker's default).
final class MathQuizStage: GameStage<MathQuizRules> {
    typealias R = MathQuizRules
    typealias Role = MathQuizArt.Role

    private enum Mode { case idle, picker, intro, building, answering, feedback, done, interrupted, card, final }
    private enum Dot { case pending, current, clean, penalty }
    private var mode: Mode = .idle

    // MARK: Nodes

    private let background = SKSpriteNode()
    private let glyphLayer = SKNode()
    private var glyphTints: [UIColor] = []
    private let flash = SKSpriteNode()
    private let header = SKNode()
    private let questionNode = SKNode()
    private let tilesNode = SKNode()
    private let overlay = SKNode()
    private let cardNode = SKNode()
    private let fx = SKNode()
    private let hint = SKLabelNode()
    private let introClock = SKNode()
    private let countClock = SKNode()
    private var dotNodes: [SKSpriteNode] = []
    private var dotLabels: [SKLabelNode] = []
    private var dotStates: [Dot] = Array(repeating: .pending, count: MathQuizRules.questionsPerRound)
    private let clockCaption = SKLabelNode(), clockLabel = SKLabelNode()
    private let totalCaption = SKLabelNode(), totalLabel = SKLabelNode()
    private var tokens: [SKSpriteNode] = []
    private var tokenRoles: [Role] = []
    private var tiles: [MathQuizTile] = []

    // MARK: Layout

    private var headerY: CGFloat = 0
    private var questionY: CGFloat = 0
    private var tileY: CGFloat = 0
    private var tileSize = CGSize(width: 100, height: 76)
    private var tileGap: CGFloat = 12
    private var maxToken: CGFloat = 80
    private var cardTop: CGFloat = 0
    private var cardBottom: CGFloat = 0

    // MARK: Live round

    private var liveStep: Int?
    /// Level of the live round: the creator's pick on the match's first round, the match's level afterwards.
    private var liveLevel = R.defaultLevel
    private var qs: [R.Question] = []
    private var qIndex = 0
    /// Taps per question, flat [option, ms, ...] — exactly the Move's format.
    private var taps: [[Int]] = []
    /// Uptime when the current question's options appeared (the clock's 0).
    private var shownAt: TimeInterval = 0
    /// Points of the finished questions of this round (ms).
    private var roundMs = 0
    private var clockKey = ""
    private var clockTintUntil: TimeInterval = 0
    private var introID = 0
    private var introFast = false
    private var counting = false
    private var justRevealed = false
    private var clockFrozen = false
    /// The round card being animated by `animate` (its completion is still due).
    private var pendingCard: (R.State, Seat, Int)?
    /// Level picker (creator's first round): the pills' and the Start button's hit rects (scene coordinates).
    private var pickerHits: [(rect: CGRect, level: Int)] = []
    private var pickerStart: CGRect = .zero
    private var pickerPills: [Int: SKNode] = [:]
    private var pickerPillSize = CGSize(width: 260, height: 62)
    private let headerBadge = SKNode()
    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    /// Sound: the last quarter-second the music was pushed for (intensity / tempo build with the clock) and the last
    /// half-second of the final-seconds tick-tock.
    private var musicBeat = -1
    private var lastTock = -1
    #if DEBUG
    private var demoNoStore = false
    private var demoHoldTitle = false
    private var demoHoldBuild: Int?
    private var demoHoldFeedback = false
    private var demoOnOptions: (() -> Void)?
    #endif

    // MARK: Setup / layout

    override func setUp() {
        backgroundColor = Theme.P.skyTop
        background.zPosition = -10
        addChild(background)
        glyphLayer.zPosition = -8
        addChild(glyphLayer)
        flash.zPosition = -6
        flash.alpha = 0
        flash.colorBlendFactor = 1
        addChild(flash)
        header.zPosition = 5
        addChild(header)
        for l in [clockCaption, clockLabel, totalCaption, totalLabel] {
            l.verticalAlignmentMode = .center
            header.addChild(l)
        }
        header.addChild(headerBadge)
        clockCaption.horizontalAlignmentMode = .left
        clockLabel.horizontalAlignmentMode = .left
        totalCaption.horizontalAlignmentMode = .right
        totalLabel.horizontalAlignmentMode = .right
        for _ in 0..<R.questionsPerRound {
            let d = SKSpriteNode()
            d.colorBlendFactor = 1
            header.addChild(d)
            dotNodes.append(d)
            let l = SKLabelNode()
            l.verticalAlignmentMode = .center
            l.zPosition = 1
            d.addChild(l)
            dotLabels.append(l)
        }
        questionNode.zPosition = 6
        addChild(questionNode)
        tilesNode.zPosition = 7
        addChild(tilesNode)
        overlay.zPosition = 8
        addChild(overlay)
        cardNode.zPosition = 20
        addChild(cardNode)
        fx.zPosition = 30
        addChild(fx)
        hint.zPosition = 6
        hint.verticalAlignmentMode = .center
        addChild(hint)
        addChild(introClock)
        addChild(countClock)
    }

    override func layoutStage() {
        let a = playArea
        guard a.width > 40, a.height > 160 else { return }
        let top = a.maxY - 6
        headerY = top - 24
        let headerBottom = headerY - 30
        tileGap = a.width < 360 ? 10 : 12
        let tw = min((a.width - 32 - tileGap * 2) / 3, 150)
        let th = min(max(a.height * 0.15, 72), 100)          // >= 64 pt: big, comfortable targets
        tileSize = CGSize(width: tw, height: th)
        // Question zone + tiles, centered between the header and the bottom panel zone (tiles stay above it unless the
        // screen is too short for a readable question).
        let gap: CGFloat = 18, minQ: CGFloat = 150
        var low = a.minY + Self.panelZone + 6
        if headerBottom - low < minQ + gap + th { low = max(a.minY + 34, headerBottom - minQ - gap - th) }
        let region = headerBottom - low
        let qZone = max(110, min(region - gap - th, 300))
        let group = qZone + gap + th
        let groupBottom = low + max(0, (region - group) * 0.42)
        tileY = groupBottom + th / 2 + 4
        questionY = groupBottom + th + gap + qZone / 2
        maxToken = min(112, qZone * 0.5)
        cardTop = top - 2
        cardBottom = min(a.minY + Self.panelZone + 10, cardTop - 250)

        background.texture = MathQuizArt.backdrop(size: size, focus: CGPoint(x: a.midX, y: questionY))
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        flash.texture = MathQuizArt.glow(256)
        flash.size = CGSize(width: a.width * 1.4, height: a.width * 1.4)
        flash.position = CGPoint(x: a.midX, y: questionY)
        buildGlyphs()
        layoutHeader()
        hint.position = CGPoint(x: a.midX, y: max(a.minY + 12, tileY - th / 2 - 22))
        questionNode.position = CGPoint(x: a.midX, y: questionY)
        tilesNode.position = CGPoint(x: a.midX, y: tileY)
        overlay.position = CGPoint(x: a.midX, y: questionY)
        rerender()
        #if DEBUG
        runDemoIfNeeded()
        #endif
    }

    private func rerender() {
        guard let s = shownState else { return }
        switch mode {
        case .final: showFinal(s, animated: false)
        case .picker: showPicker(s, animated: false)
        case .intro: startIntro(s)                       // nothing committed yet: replay the intro
        case .building: startQuestion(qIndex)           // the clock hasn't started: rebuild this question
        case .answering: renderLiveStatic()
        case .feedback, .done:
            if qs.indices.contains(qIndex) { makeTokens(qs[qIndex], answered: true, size: tokenSize(qs[qIndex]), color: MathQuizArt.right) }
        case .interrupted: showInterruptedCard()
        case .card:
            if let p = pendingCard { showRoundCard(p.0, seat: p.1, round: p.2, animated: false, reveal: false) } else { show(s) }
        default: show(s)
        }
    }

    /// Floating flat + − × ÷ glyphs drifting slowly behind everything.
    private func buildGlyphs() {
        glyphLayer.removeAllChildren()
        glyphTints = []
        let spots: [(CGFloat, CGFloat, CGFloat, Int)] = [
            (0.09, 0.9, 34, 2), (0.93, 0.68, 40, 0), (0.16, 0.6, 26, 3), (0.86, 0.55, 30, 1), (0.07, 0.33, 42, 0),
            (0.92, 0.3, 28, 3), (0.5, 0.97, 22, 1), (0.28, 0.08, 30, 2), (0.74, 0.1, 38, 1), (0.6, 0.72, 18, 0),
        ]
        let roles: [Role] = [.first, .op, .second, .third, .equals]
        for (i, sp) in spots.enumerated() {
            let op = R.Op(rawValue: sp.3) ?? .add
            let d = round(sp.2 * min(1.25, max(0.85, size.width / 390)))
            let g = SKSpriteNode(texture: MathQuizArt.glyph(op, size: d), size: CGSize(width: d, height: d))
            let tint = MathQuizArt.color(roles[i % roles.count])
            g.color = tint
            g.colorBlendFactor = 1
            g.alpha = Theme.isDay ? 0.28 : 0.2
            g.position = CGPoint(x: size.width * sp.0, y: size.height * sp.1)
            g.zRotation = CGFloat(i % 3) * 0.2 - 0.2
            glyphLayer.addChild(g)
            glyphTints.append(tint)
            guard !reduceMotion else { continue }
            let dx = CGFloat(i % 2 == 0 ? 10 : -12), dy = CGFloat(i % 3 == 0 ? 16 : -14)
            let drift = SKAction.moveBy(x: dx, y: dy, duration: 5.5 + Double(i % 4) * 0.9)
            drift.timingMode = .easeInEaseOut
            let spin = SKAction.rotate(byAngle: i % 2 == 0 ? 0.22 : -0.22, duration: 8 + Double(i % 3))
            spin.timingMode = .easeInEaseOut
            g.run(.repeatForever(.sequence([drift, drift.reversed()])))
            g.run(.repeatForever(.sequence([spin, spin.reversed()])))
        }
    }

    // MARK: Header (clock, progress dots, total)

    private func layoutHeader() {
        let a = playArea
        clockCaption.position = CGPoint(x: a.minX + 20, y: headerY + 14)
        clockLabel.position = CGPoint(x: a.minX + 18, y: headerY - 7)
        totalCaption.position = CGPoint(x: a.maxX - 20, y: headerY + 14)
        totalLabel.position = CGPoint(x: a.maxX - 18, y: headerY - 7)
        clockCaption.attributedText = caption("TIME")
        totalCaption.attributedText = caption("TOTAL")
        let d: CGFloat = a.width < 360 ? 20 : 22, g: CGFloat = 7
        for (i, n) in dotNodes.enumerated() {
            n.size = CGSize(width: d, height: d)
            n.position = CGPoint(x: a.midX + (CGFloat(i) - 2) * (d + g), y: headerY - 3)
        }
        headerBadge.position = CGPoint(x: a.midX, y: headerY + 18)
        renderDots()
        clockKey = ""
    }

    private func caption(_ t: String, color: UIColor? = nil) -> NSAttributedString {
        MathQuizArt.text(t, 11, .bold, color: color ?? Theme.P.textDim, kern: 1.6, rounded: false)
    }

    private func renderDots() {
        for (i, n) in dotNodes.enumerated() {
            let st = dotStates[i]
            let filled = st == .clean || st == .penalty
            n.texture = MathQuizArt.circle(n.size.width, ring: filled ? 0 : (st == .current ? 2.5 : 1.5))
            n.color = st == .clean ? MathQuizArt.right : (st == .penalty ? MathQuizArt.wrong
                : (st == .current ? Theme.P.text : Theme.P.textFaint))
            let num: UIColor = filled ? .white : (st == .current ? Theme.P.text : Theme.P.textFaint)
            dotLabels[i].attributedText = MathQuizArt.text("\(i + 1)", 11, .heavy, color: num)
            if st == .current, !reduceMotion {
                if n.action(forKey: "pulse") == nil {
                    let up = SKAction.scale(to: 1.14, duration: 0.45)
                    up.timingMode = .easeInEaseOut
                    let down = SKAction.scale(to: 1, duration: 0.45)
                    down.timingMode = .easeInEaseOut
                    n.run(.repeatForever(.sequence([up, down])), withKey: "pulse")
                }
            } else if n.action(forKey: "pulse") != nil {
                n.removeAction(forKey: "pulse")
                n.run(Motion.springScale(to: 1, duration: 0.4, damping: 0.5))
            }
        }
    }

    private func setClock(_ ms: Int, color: UIColor? = nil) {
        let t = R.format(ms)
        let c = color ?? Theme.P.text
        let key = "\(t)|\(c.hashValue)"
        guard key != clockKey else { return }
        clockKey = key
        clockLabel.attributedText = MathQuizArt.text(t, 28, .heavy, color: c, mono: true)
    }

    private func setTotal(_ ms: Int) {
        totalLabel.attributedText = MathQuizArt.text(R.format(ms), 28, .heavy, color: MathQuizArt.amber, mono: true)
    }

    private func pulse(_ n: SKNode, to s: CGFloat = 1.16) {
        guard !reduceMotion else { return }
        n.removeAction(forKey: "pulse1")
        n.run(.sequence([.scale(to: s, duration: 0.08), Motion.springScale(to: 1, duration: 0.4, damping: 0.5)]), withKey: "pulse1")
    }

    // MARK: State

    override func show(_ state: R.State) {
        if state.result != nil { showFinal(state, animated: false); return }
        if let live = liveStep, live == state.step,
           [.picker, .intro, .building, .answering, .feedback, .done, .interrupted].contains(mode) { return }
        cancelIntro()
        showResting(state)
        if isInputEnabled { enterReady() }
    }

    /// The resting screen: the last round's card (or the welcome screen before the first round).
    private func showResting(_ s: R.State) {
        stopMusic(fade: 0.5)
        mode = .idle
        liveStep = nil
        clearPlay()
        if s.step > 0 {
            let st = s.step - 1
            mode = .card
            showRoundCard(s, seat: R.seatFor(step: st), round: R.roundFor(step: st), animated: false, reveal: false)
        } else {
            showWelcome()
        }
        updateHint()
    }

    override func inputEnabledChanged() {
        if isInputEnabled { enterReady(); updateHint(); return }
        if mode == .intro || mode == .picker, let s = shownState {
            // Nothing is committed before the first question: leaving during the intro just returns to the resting screen.
            cancelIntro()
            showResting(s)
        }
        updateHint()
    }

    private func enterReady() {
        guard let s = shownState, s.result == nil, isInputEnabled, mode == .idle || mode == .card else { return }
        if liveStep != s.step, let stored = MathQuizRoundStore.load(Self.key(s, s.step)) {
            interrupt(s, stored.taps, level: stored.level)
            return
        }
        if s.step == 0 { showPicker(s, animated: true); return }
        liveLevel = s.level
        startIntro(s)
    }

    private func updateHint() {
        let text: String?
        switch mode {
        case .picker: text = nil
        case .intro: text = counting ? nil : (introFast ? nil : "Tap to speed up")
        case .building, .answering, .feedback: text = "Tap the right answer  ·  wrong = +2 s"
        default: text = nil
        }
        if let text, isInputEnabled {
            hint.attributedText = MathQuizArt.text(text, 14, .semibold, color: Theme.P.textFaint, rounded: false)
            hint.run(.fadeIn(withDuration: 0.2))
        } else {
            hint.run(.fadeOut(withDuration: 0.15))
        }
    }

    private func name(_ seat: Seat) -> String {
        let n = playerNames.indices.contains(seat) ? playerNames[seat] : "Player \(seat + 1)"
        return n.count > 12 ? String(n.prefix(11)) + "…" : n
    }

    private func clearPlay() {
        questionNode.removeAllActions()
        questionNode.removeAllChildren()
        questionNode.alpha = 1
        questionNode.setScale(1)
        questionNode.position = CGPoint(x: playArea.midX, y: questionY)
        tokens = []
        tilesNode.removeAllActions()
        tilesNode.removeAllChildren()
        tilesNode.alpha = 1
        tilesNode.position = CGPoint(x: playArea.midX, y: tileY)
        tiles = []
        overlay.removeAllChildren()
        removeAction(forKey: "next")
        removeAction(forKey: "interrupt")
    }

    private func showWelcome() {
        cardNode.removeAllChildren()
        header.alpha = 0
        overlay.removeAllChildren()
        let s1 = MathQuizArt.token("MATH", size: min(64, maxToken * 0.8))
        let s2 = MathQuizArt.token("QUIZ", size: min(64, maxToken * 0.8))
        s1.color = MathQuizArt.color(.first)
        s2.color = MathQuizArt.color(.second)
        let gap: CGFloat = 14
        let w = s1.size.width + s2.size.width + gap
        s1.position = CGPoint(x: -w / 2 + s1.size.width / 2, y: 30)
        s2.position = CGPoint(x: w / 2 - s2.size.width / 2, y: 30)
        overlay.addChild(s1)
        overlay.addChild(s2)
        addSubLines(["2 ROUNDS · 5 QUESTIONS", "Tap the right answer as fast as you can", "Wrong answer = +2 s · lowest total wins"],
                    colors: [Theme.P.textDim, Theme.P.text, Theme.P.textDim], from: 30 - s1.size.height * 0.55 - 26)
    }

    private func addSubLines(_ lines: [String], colors: [UIColor], from y0: CGFloat) {
        for (i, t) in lines.enumerated() {
            let caps = t == t.uppercased()
            let l = MathQuizArt.label(caps ? caption(t, color: colors[i]) :
                                        MathQuizArt.text(t, 16, .semibold, color: colors[i], rounded: false))
            l.position = CGPoint(x: 0, y: y0 - CGFloat(i) * 25)
            overlay.addChild(l)
            if !reduceMotion {
                l.alpha = 0
                l.run(.sequence([.wait(forDuration: 0.12 + Double(i) * 0.08), .fadeIn(withDuration: 0.25)]))
            }
        }
    }

    // MARK: Level picker (the creator's first round only)

    private static let levelKey = "mathQuiz.level"

    /// The creator's last pick (default Medium). DEBUG: `-mathQuizLevel 0|1|2` forces it (Lab demos).
    private static var savedLevel: Int {
        #if DEBUG
        if let forced = UserDefaults.standard.object(forKey: "mathQuizLevel") as? Int { return R.clampLevel(forced) }
        if let forced = UserDefaults.standard.string(forKey: "mathQuizLevel"), let v = Int(forced) { return R.clampLevel(v) }
        #endif
        guard let v = UserDefaults.standard.object(forKey: levelKey) as? Int else { return R.defaultLevel }
        return R.clampLevel(v)
    }

    /// "CHOOSE THE LEVEL": three big pills (Easy / Medium / Hard) and Start. Nothing is committed here.
    private func showPicker(_ s: R.State, animated: Bool) {
        if mode != .picker { liveLevel = Self.savedLevel }
        cancelIntro()
        clearPlay()
        mode = .picker
        liveStep = s.step
        header.removeAllActions()
        header.alpha = 0
        updateHint()
        let a = playArea
        let cw = min(a.width - 28, 360)
        let region = cardTop - cardBottom
        let ph = min(70, max(54, (region - 176) / 3 - 10)), gap: CGFloat = ph < 62 ? 8 : 10
        let ch = 78 + ph * 3 + gap * 2 + 20 + 50 + 20
        addCardBackground(width: cw, height: ch)
        let top = ch / 2
        _ = cardLabel(MathQuizArt.text("CHOOSE THE LEVEL", 13, .heavy, color: MathQuizArt.amber, kern: 2, rounded: false),
                      x: 0, y: top - 28)
        _ = cardLabel(MathQuizArt.text("For both of you, every round", 14, .semibold, color: Theme.P.textDim, rounded: false),
                      x: 0, y: top - 52)
        pickerHits = []
        pickerPills = [:]
        let pw = cw - 32
        pickerPillSize = CGSize(width: pw, height: ph)
        for level in 0..<R.Level.allCases.count {
            let y = top - 78 - ph / 2 - CGFloat(level) * (ph + gap)
            let pill = SKNode()
            pill.position = CGPoint(x: 0, y: y)
            pill.zPosition = 2
            cardNode.addChild(pill)
            pickerPills[level] = pill
            let c = cardNode.position
            pickerHits.append((CGRect(x: c.x - pw / 2, y: c.y + y - ph / 2 - gap / 2, width: pw, height: ph + gap), level))
            renderPill(level, size: pickerPillSize)
            if animated, !reduceMotion {
                pill.alpha = 0
                pill.position = CGPoint(x: 0, y: y - 14)
                pill.run(.sequence([.wait(forDuration: 0.12 + 0.07 * Double(level)),
                                    .group([.fadeIn(withDuration: 0.2), Motion.springMove(to: CGPoint(x: 0, y: y), duration: 0.45, damping: 0.7)])]))
            }
        }
        // Start (primary button).
        let by = -ch / 2 + 20 + 25
        let bs = CGSize(width: pw, height: 50)
        let button = SKSpriteNode(texture: MathQuizArt.roundedRect(bs, radius: 25), size: bs)
        button.color = Theme.P.primary
        button.colorBlendFactor = 1
        button.position = CGPoint(x: 0, y: by)
        button.zPosition = 2
        button.name = "start"
        cardNode.addChild(button)
        let bl = MathQuizArt.label(MathQuizArt.text("Start", 18, .bold, color: Theme.P.onPrimary, rounded: false))
        bl.zPosition = 1
        button.addChild(bl)
        let c = cardNode.position
        pickerStart = CGRect(x: c.x - bs.width / 2, y: c.y + by - bs.height / 2 - 6, width: bs.width, height: bs.height + 12)
        guard animated, !reduceMotion else { return }
        cardNode.alpha = 0
        cardNode.setScale(0.96)
        cardNode.run(.group([.fadeIn(withDuration: 0.25), Motion.springScale(to: 1, duration: 0.5, damping: 0.75)]))
    }

    /// One level pill: the level's name; the chosen one is solid with a check, the others tinted.
    private func renderPill(_ level: Int, size: CGSize) {
        guard let pill = pickerPills[level] else { return }
        pill.removeAllChildren()
        let on = level == liveLevel, c = MathQuizArt.levelColor(level)
        let tex = MathQuizArt.roundedRect(size, radius: min(22, size.height * 0.36))
        if on {
            let shade = SKSpriteNode(texture: tex, size: size)
            shade.color = c.shade(-0.4)
            shade.colorBlendFactor = 1
            shade.position = CGPoint(x: 0, y: -4)
            pill.addChild(shade)
        }
        let plate = SKSpriteNode(texture: tex, size: size)
        plate.color = c
        plate.colorBlendFactor = 1
        plate.alpha = on ? 1 : (Theme.isDay ? 0.16 : 0.2)
        plate.zPosition = 1
        pill.addChild(plate)
        let left = -size.width / 2 + 18
        let nameColor: UIColor = on ? .white : (Theme.isDay ? c.shade(-0.25) : c)
        let n = MathQuizArt.label(MathQuizArt.text(R.levelName(level), size.height < 62 ? 23 : 26, .heavy, color: nameColor), align: .left)
        n.position = CGPoint(x: left, y: 0)
        n.zPosition = 2
        pill.addChild(n)
        // Check (chosen) / empty ring.
        let d: CGFloat = 24
        let ring = SKSpriteNode(texture: MathQuizArt.circle(d, ring: on ? 0 : 2), size: CGSize(width: d, height: d))
        ring.color = on ? .white : c.withAlphaComponent(0.55)
        ring.colorBlendFactor = 1
        ring.position = CGPoint(x: size.width / 2 - 18 - d / 2, y: 0)
        ring.zPosition = 2
        pill.addChild(ring)
        if on {
            let check = SKShapeNode(path: {
                let p = CGMutablePath()
                p.move(to: CGPoint(x: -5.5, y: 0.5))
                p.addLine(to: CGPoint(x: -1.5, y: -4))
                p.addLine(to: CGPoint(x: 6, y: 4.5))
                return p
            }())
            check.strokeColor = c
            check.lineWidth = 2.6
            check.lineCap = .round
            check.lineJoin = .round
            check.position = ring.position
            check.zPosition = 3
            pill.addChild(check)
        }
    }

    private func selectLevel(_ level: Int) {
        guard mode == .picker, level != liveLevel, R.Level(rawValue: level) != nil else { return }
        let before = liveLevel
        liveLevel = level
        UserDefaults.standard.set(level, forKey: Self.levelKey)
        hapticSelection()
        playSound(.select, pitch: [0.94, 1, 1.08][level])
        for l in [before, level] { renderPill(l, size: pickerPillSize) }
        if let pill = pickerPills[level], !reduceMotion {
            pill.removeAllActions()
            pill.setScale(0.94)
            pill.run(Motion.springScale(to: 1, duration: 0.45, damping: 0.5))
        }
    }

    /// Start: the picked level goes with this (first) round; the normal intro follows.
    private func startFromPicker() {
        guard mode == .picker, let s = shownState, s.step == 0 else { return }
        haptic(.medium)
        playSound(.tap)
        if let b = cardNode.childNode(withName: "start"), !reduceMotion {
            b.run(.sequence([.scale(to: 0.95, duration: 0.06), .scale(to: 1, duration: 0.1)]))
        }
        mode = .idle
        cardNode.removeAllActions()
        cardNode.run(.sequence([.group([.fadeOut(withDuration: 0.22), .scale(to: 0.97, duration: 0.22)]),
                                .run { [weak self] in self?.cardNode.removeAllChildren() },
                                .fadeIn(withDuration: 0), .scale(to: 1, duration: 0)]))
        startIntro(s)
    }

    /// A centered card title followed by the level pill ("ROUND 1 · YOU  [HARD]").
    private func titleWithBadge(_ attr: NSAttributedString, level: Int, y: CGFloat) {
        let b = MathQuizArt.levelBadge(level, height: 18)
        let tw = ceil(attr.size().width), gap: CGFloat = 8
        let x0 = -(tw + gap + b.width) / 2
        _ = cardLabel(attr, x: x0, y: y, align: .left)
        b.node.position = CGPoint(x: x0 + tw + gap + b.width / 2, y: y)
        b.node.zPosition = 2
        cardNode.addChild(b.node)
    }

    // MARK: Intro

    private func cancelIntro() {
        introID += 1
        introClock.removeAllActions()
        countClock.removeAllActions()
        introClock.speed = 1
        introFast = false
        counting = false
        overlay.removeAllChildren()
    }

    private func prepareRound() {
        clearPlay()
        if !cardNode.children.isEmpty {
            cardNode.removeAllActions()
            cardNode.run(.sequence([.group([.fadeOut(withDuration: 0.25), .scale(to: 0.97, duration: 0.25)]),
                                    .run { [weak self] in self?.cardNode.removeAllChildren() },
                                    .fadeIn(withDuration: 0), .scale(to: 1, duration: 0)]))
        }
        header.removeAllActions()
        header.run(.fadeIn(withDuration: 0.3))
        dotStates = Array(repeating: .pending, count: R.questionsPerRound)
        renderDots()
        setClock(0, color: Theme.P.textFaint)
        setTotal(0)
        headerBadge.removeAllChildren()
        headerBadge.addChild(MathQuizArt.levelBadge(liveLevel, height: 15).node)
    }

    private func startIntro(_ s: R.State) {
        cancelIntro()
        mode = .intro
        liveStep = s.step
        if s.step > 0 { liveLevel = s.level }    // the first round keeps the creator's pick
        let id = introID, round = R.roundFor(step: s.step)
        prepareRound()
        updateHint()
        let beat = justRevealed
        justRevealed = false
        introClock.run(.wait(forDuration: 0.35)) { [weak self] in
            guard let self, self.introID == id else { return }
            if beat {
                self.introWord("YOUR TURN", color: MathQuizArt.color(.second))
                self.introClock.run(.wait(forDuration: 0.9)) { [weak self] in self?.introTitle(s, round: round, id: id) }
            } else {
                self.introTitle(s, round: round, id: id)
            }
        }
    }

    private func introTitle(_ s: R.State, round: Int, id: Int) {
        guard introID == id, mode == .intro else { return }
        var lines = [round == 0 ? "5 QUESTIONS · FASTEST WINS" : "BIGGER NUMBERS · 5 QUESTIONS", "Wrong answer = +2 s"]
        var colors = [Theme.P.textDim, MathQuizArt.wrong]
        let other = 1 - R.seatFor(step: s.step)
        if let t = R.roundTotal(s, seat: other, round: round) {
            lines.append("\(name(other)): \(R.format(t)) s")
            colors.append(color(for: other))
        } else if round > 0 {
            lines.append("Your total so far: \(R.format(R.total(s, seat: R.seatFor(step: s.step)))) s")
            colors.append(Theme.P.text)
        }
        introWord("ROUND \(round + 1)", color: MathQuizArt.amber, sub: lines, subColors: colors, badge: liveLevel)
        haptic(.medium)
        playSound(.whoosh, volume: 0.6)
        // The quiz music comes in as a calm bed under the intro and builds through the countdown.
        startMusic(.quiz, tempo: Self.baseTempo, intensity: 0.2)
        #if DEBUG
        if demoHoldTitle { return }
        #endif
        introClock.run(.wait(forDuration: 1.8)) { [weak self] in
            guard let self, self.introID == id, self.mode == .intro else { return }
            self.introWord("READY?", color: MathQuizArt.right)
            self.setMusicIntensity(0.3)
            self.introClock.run(.wait(forDuration: 0.85)) { [weak self] in self?.countdown(s, n: 3, id: id) }
        }
    }

    /// 3 · 2 · 1 · GO! in real seconds (taps don't speed this part up).
    private func countdown(_ s: R.State, n: Int, id: Int) {
        guard introID == id, mode == .intro else { return }
        counting = true
        introClock.speed = 1
        updateHint()
        if n <= 0 {
            introWord("GO!", color: MathQuizArt.right, big: true)
            haptic(.medium)
            playSound(.go)
            countClock.run(.wait(forDuration: 0.55)) { [weak self] in self?.go(s, id: id) }
            return
        }
        let colors = [MathQuizArt.color(.second), MathQuizArt.color(.op), MathQuizArt.color(.first)]
        introWord("\(n)", color: colors[min(n, 3) - 1], big: true)
        haptic(.light)
        playSound(.tick, pitch: n == 1 ? 1.12 : 1)
        countClock.run(.wait(forDuration: 1.0)) { [weak self] in self?.countdown(s, n: n - 1, id: id) }
    }

    /// A big bubbly word in the question zone (pops in), with optional lines under it.
    private func introWord(_ text: String, color: UIColor, big: Bool = false, sub: [String] = [], subColors: [UIColor] = [],
                           badge: Int? = nil) {
        overlay.removeAllChildren()
        let size = floor(big ? min(maxToken * 1.3, 124) : min(maxToken * 0.78, 66))
        let w = MathQuizArt.token(text, size: size)
        w.color = color
        let lift: CGFloat = sub.isEmpty ? 0 : CGFloat(sub.count) * 12
        w.position = CGPoint(x: 0, y: lift)
        overlay.addChild(w)
        pop(w, burst: big)
        if let badge {
            // The level as a little pill above the title ("HARD").
            let b = MathQuizArt.levelBadge(badge, height: 22).node
            b.position = CGPoint(x: 0, y: lift + size * 0.5 + 22)
            overlay.addChild(b)
            if !reduceMotion {
                b.alpha = 0
                b.setScale(0.6)
                b.run(.sequence([.wait(forDuration: 0.12), .group([.fadeIn(withDuration: 0.15),
                                                                    Motion.springScale(to: 1, duration: 0.45, damping: 0.55)])]))
            }
        }
        if !sub.isEmpty { addSubLines(sub, colors: subColors, from: lift - size * 0.62 - 16) }
    }

    private func go(_ s: R.State, id: Int) {
        guard introID == id, mode == .intro, liveStep == s.step else { return }
        overlay.removeAllChildren()
        counting = false
        beginRound(s)
    }

    /// The first question starts: the round is committed from here (saved locally after every tap).
    private func beginRound(_ s: R.State) {
        liveStep = s.step
        if s.step > 0 { liveLevel = s.level }
        qs = R.questions(seed: s.seed, seat: R.seatFor(step: s.step), round: R.roundFor(step: s.step), level: liveLevel)
        taps = Array(repeating: [], count: R.questionsPerRound)
        roundMs = 0
        persist()
        startQuestion(0)
    }

    // MARK: Questions

    private func texts(_ q: R.Question, answered: Bool) -> [String] { q.tokens + ["=", answered ? "\(q.answer)" : "?"] }

    private func roles(_ q: R.Question) -> [Role] {
        q.tokens.indices.map { i -> Role in i % 2 == 1 ? .op : [Role.first, .second, .third][min(i / 2, 2)] } + [.equals, .equals]
    }

    private func width100(_ t: [String]) -> CGFloat {
        t.reduce(0) { $0 + MathQuizArt.tokenWidth($1, size: 100) } + 16 * CGFloat(t.count - 1)
    }

    /// One font size per question that fits both "13 × 15 = ?" and "13 × 15 = 195".
    private func tokenSize(_ q: R.Question) -> CGFloat {
        let w = max(width100(texts(q, answered: false)), width100(texts(q, answered: true)))
        return max(24, floor(min(maxToken, (playArea.width - 34) / (w / 100))))
    }

    private func xs(_ t: [String], size: CGFloat) -> [CGFloat] {
        let ws = t.map { MathQuizArt.tokenWidth($0, size: size) }
        let gap = size * 0.16
        var x = -(ws.reduce(0, +) + gap * CGFloat(ws.count - 1)) / 2
        return ws.map { w in
            defer { x += w + gap }
            return x + w / 2
        }
    }

    private func makeTokens(_ q: R.Question, answered: Bool, size: CGFloat, color: UIColor? = nil) {
        questionNode.removeAllChildren()
        tokens = []
        let t = texts(q, answered: answered), r = roles(q), x = xs(t, size: size)
        for i in t.indices {
            let s = MathQuizArt.token(t[i], size: size)
            s.color = color ?? MathQuizArt.color(r[i])
            s.position = CGPoint(x: x[i], y: 0)
            questionNode.addChild(s)
            tokens.append(s)
        }
        tokenRoles = r
    }

    private func startQuestion(_ i: Int) {
        guard qs.indices.contains(i) else { return }
        qIndex = i
        mode = .building
        questionNode.removeAllActions()
        questionNode.position = CGPoint(x: playArea.midX, y: questionY)
        questionNode.alpha = 1
        questionNode.setScale(1)
        tilesNode.removeAllActions()
        tilesNode.removeAllChildren()
        tiles = []
        overlay.removeAllChildren()
        dotStates[i] = .current
        renderDots()
        setClock(0, color: Theme.P.textFaint)
        updateHint()
        // Every question starts the build again: calm-ish bed at the base tempo.
        musicBeat = -1
        lastTock = -1
        startMusic(.quiz, tempo: Self.baseTempo, intensity: 0.38)
        let q = qs[i]
        makeTokens(q, answered: false, size: tokenSize(q))
        for t in tokens { t.alpha = 0 }
        // Boom, boom, boom: one token per beat, "= ?" as the last beat, then the answers pop up.
        let beat: TimeInterval = q.operands.count > 2 ? 0.24 : 0.29
        let n = tokens.count
        let groups: [[Int]] = (0..<(n - 2)).map { [$0] } + [[n - 2, n - 1]]
        var acts: [SKAction] = [.wait(forDuration: 0.1)]
        for (g, idx) in groups.enumerated() {
            if g > 0 { acts.append(.wait(forDuration: beat)) }
            #if DEBUG
            if let hold = demoHoldBuild, g >= hold { break }
            #endif
            acts.append(.run { [weak self] in self?.popTokens(idx) })
        }
        #if DEBUG
        if demoHoldBuild != nil { questionNode.run(.sequence(acts), withKey: "build"); return }
        #endif
        acts.append(.wait(forDuration: 0.24))
        acts.append(.run { [weak self] in self?.showTiles(animated: true) })
        questionNode.run(.sequence(acts), withKey: "build")
    }

    private func popTokens(_ idx: [Int]) {
        for (k, i) in idx.enumerated() where tokens.indices.contains(i) {
            let t = tokens[i]
            if k == 0 { pop(t, burst: true) } else {
                questionNode.run(.sequence([.wait(forDuration: 0.08 * Double(k)), .run { [weak self, weak t] in
                    if let t { self?.pop(t, burst: true) }
                }]))
            }
        }
        haptic(.light)
        playSound(.pop, volume: 0.5, pitch: 0.92 + 0.07 * Float(idx.first ?? 0))
    }

    /// Spring pop-in (overshoot) + a small burst in the token's color.
    private func pop(_ n: SKSpriteNode, burst: Bool) {
        if reduceMotion {
            n.setScale(1)
            n.run(.fadeIn(withDuration: 0.15))
            return
        }
        let end = n.position
        n.alpha = 0
        n.setScale(0.25)
        n.position = CGPoint(x: end.x, y: end.y - 14)
        n.run(.group([.fadeIn(withDuration: 0.08), Motion.springScale(to: 1, duration: 0.5, damping: 0.42),
                      Motion.springMove(to: end, duration: 0.45, damping: 0.6)]))
        if burst, let parent = n.parent {
            let p = parent.convert(end, to: fx)
            Motion.burst(at: p, in: fx, colors: [n.color, n.color.shade(0.4), .white], count: 10,
                         radius: max(26, n.size.height * 0.55), dotSize: 2.6, zPosition: 0)
        }
    }

    private func wrongOptions(_ i: Int) -> [Int] {
        guard taps.indices.contains(i), qs.indices.contains(i) else { return [] }
        let t = taps[i]
        return stride(from: 0, to: t.count - 1, by: 2).map { t[$0] }.filter { $0 != qs[i].correct }
    }

    private func showTiles(animated: Bool) {
        guard qs.indices.contains(qIndex) else { return }
        let q = qs[qIndex]
        tilesNode.removeAllActions()
        tilesNode.removeAllChildren()
        tiles = []
        tilesNode.position = CGPoint(x: playArea.midX, y: tileY)
        tilesNode.alpha = 1
        let locked = wrongOptions(qIndex)
        for i in 0..<R.optionCount {
            let t = MathQuizTile(index: i, value: q.options[i], size: tileSize, color: MathQuizArt.tileColors[i])
            let p = CGPoint(x: (CGFloat(i) - 1) * (tileSize.width + tileGap), y: 0)
            t.position = p
            tilesNode.addChild(t)
            tiles.append(t)
            if locked.contains(i) { t.lock(animated: false) }
            guard animated else { continue }
            t.alpha = 0
            if reduceMotion { t.run(.fadeIn(withDuration: 0.15)); continue }
            t.setScale(0.5)
            t.position = CGPoint(x: p.x, y: p.y - 26)
            t.run(.sequence([.wait(forDuration: Double(i) * 0.05),
                             .group([.fadeIn(withDuration: 0.1), Motion.springScale(to: 1, duration: 0.5, damping: 0.5),
                                     Motion.springMove(to: p, duration: 0.45, damping: 0.65)])]))
        }
        guard animated else { return }
        haptic(.light)
        shownAt = ProcessInfo.processInfo.systemUptime   // the clock starts the moment the options appear
        mode = .answering
        clockKey = ""
        updateHint()
        #if DEBUG
        let hook = demoOnOptions
        demoOnOptions = nil
        hook?()
        #endif
    }

    /// After a relayout mid-question: the question and tiles as they are (the clock keeps running).
    private func renderLiveStatic() {
        guard qs.indices.contains(qIndex) else { return }
        questionNode.removeAllActions()
        questionNode.position = CGPoint(x: playArea.midX, y: questionY)
        makeTokens(qs[qIndex], answered: false, size: tokenSize(qs[qIndex]))
        showTiles(animated: false)
    }

    override func update(_ currentTime: TimeInterval) {
        guard mode == .answering, !clockFrozen, qs.indices.contains(qIndex) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let ms = Int((now - shownAt) * 1000)
        if ms >= R.capMs { timeUp(); return }
        setClock(ms + wrongOptions(qIndex).count * R.penaltyMs, color: now < clockTintUntil ? MathQuizArt.wrong : nil)
        updateSound(elapsedMs: ms)
    }

    /// Base tempo of the quiz music; it climbs to `baseTempo + 22` while a question's clock runs.
    private static let baseTempo: Double = 140

    /// The music builds while the clock runs (more layers in ~8 s, faster over the whole 20 s) and a clock tick-tock
    /// (every half second) marks the last 5 seconds. Pushed 4x a second, not every frame.
    private func updateSound(elapsedMs ms: Int) {
        let beat = ms / 250
        if beat != musicBeat {
            musicBeat = beat
            let t = Double(ms) / 1000
            setMusicIntensity(0.42 + 0.58 * min(1, t / 8))
            if beat % 2 == 0 { setMusicTempo(Self.baseTempo + 22 * min(1, t / Double(R.capMs / 1000))) }
        }
        let left = R.capMs - ms
        guard left <= 5000 else { return }
        let half = left / 500
        if half != lastTock {
            lastTock = half
            playSound(.tick, volume: 0.75 + 0.05 * Float(10 - half), pitch: half % 2 == 0 ? 1.08 : 0.86)
        }
    }

    // MARK: Taps

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isInputEnabled, let t = touches.first else { return }
        let p = t.location(in: self)
        switch mode {
        case .picker:
            if pickerStart.contains(p) { startFromPicker(); return }
            if let hit = pickerHits.first(where: { $0.rect.contains(p) }) { selectLevel(hit.level) }
        case .intro:
            // Speeds up the part before the countdown (3 · 2 · 1 always runs in real seconds).
            guard !counting, !introFast else { return }
            introFast = true
            introClock.speed = 3
            hapticSelection()
            playSound(.tap, volume: 0.6)
            updateHint()
        case .answering:
            guard let tile = tiles.first(where: { !$0.locked && hits($0, p) }) else { return }
            tap(tile, ms: Int(((t.timestamp - shownAt) * 1000).rounded()))
        default:
            break
        }
    }

    private func hits(_ t: MathQuizTile, _ p: CGPoint) -> Bool {
        let c = CGPoint(x: tilesNode.position.x + t.position.x, y: tilesNode.position.y + t.position.y)
        let w = tileSize.width + tileGap * 0.8, h = tileSize.height + 16
        return CGRect(x: c.x - w / 2, y: c.y - h / 2 - 4, width: w, height: h).contains(p)
    }

    private func tap(_ tile: MathQuizTile, ms raw: Int) {
        guard mode == .answering, taps.indices.contains(qIndex), !tile.locked else { return }
        var ms = raw
        if let last = taps[qIndex].last {
            ms = max(ms, last + 1)
        } else if ms < R.minFirstTapMs {
            return   // the tiles are still popping in: not a real answer yet
        }
        guard ms <= R.capMs else { timeUp(); return }
        taps[qIndex] += [tile.index, ms]
        persist()
        tile.press()
        if tile.index == qs[qIndex].correct { answerRight(tile, ms: ms) } else { answerWrong(tile) }
    }

    private func scenePoint(_ t: MathQuizTile) -> CGPoint {
        CGPoint(x: tilesNode.position.x + t.position.x, y: tilesNode.position.y + t.position.y)
    }

    private func answerRight(_ tile: MathQuizTile, ms: Int) {
        mode = .feedback
        let q = qs[qIndex]
        let wrongs = wrongOptions(qIndex).count
        let pts = R.hundredths(ms) + wrongs * R.penaltyMs
        let before = roundMs
        roundMs += pts
        setClock(pts, color: MathQuizArt.right)
        pulse(clockLabel)
        tile.paint(MathQuizArt.right, duration: 0.1)
        if !reduceMotion {
            tile.run(.sequence([.scale(to: 1.1, duration: 0.09), Motion.springScale(to: 1, duration: 0.45, damping: 0.5)]))
        }
        for t in tiles where t !== tile { t.run(.group([.fadeAlpha(to: 0.25, duration: 0.2), .scale(to: 0.94, duration: 0.2)])) }
        revealAnswer(q, color: MathQuizArt.right)
        flashScene(MathQuizArt.right, strength: Theme.isDay ? 0.5 : 0.42)
        let tp = scenePoint(tile)
        confetti(at: CGPoint(x: tp.x, y: tp.y + tileSize.height * 0.3))
        hapticNotify(.success)
        playSound(.correct, at: tp)
        setMusicIntensity(0.3)
        dotStates[qIndex] = wrongs > 0 ? .penalty : .clean
        renderDots()
        fly("+\(R.format(pts))", from: CGPoint(x: playArea.midX, y: (tileY + questionY) / 2 + 6), color: MathQuizArt.right,
            from: before, to: roundMs)
        scheduleNext(after: 1.05)
    }

    private func answerWrong(_ tile: MathQuizTile) {
        tile.lock(animated: true)
        let rose = MathQuizArt.wrong
        for (i, n) in tokens.enumerated() {
            let back = MathQuizArt.color(tokenRoles[min(i, tokenRoles.count - 1)])
            n.run(.sequence([.colorize(with: rose, colorBlendFactor: 1, duration: 0.07), .wait(forDuration: 0.25),
                             .colorize(with: back, colorBlendFactor: 1, duration: 0.35)]), withKey: "tint")
        }
        shake(questionNode, x: playArea.midX)
        flashScene(rose, strength: Theme.isDay ? 0.38 : 0.32)
        let tp = scenePoint(tile)
        floatText("+2 s", at: CGPoint(x: tp.x, y: tp.y + tileSize.height * 0.62 + 8), color: rose, size: 30)
        clockTintUntil = ProcessInfo.processInfo.systemUptime + 0.6
        clockKey = ""
        pulse(clockLabel, to: 1.22)
        hapticNotify(.warning)
        playSound(.wrong, at: tp)
    }

    /// No right answer by 20 s: the answer is shown in gold, 20 s (+ penalties) go into the total.
    private func timeUp() {
        guard mode == .answering, qs.indices.contains(qIndex) else { return }
        mode = .feedback
        let q = qs[qIndex]
        let pts = R.capMs + wrongOptions(qIndex).count * R.penaltyMs
        let before = roundMs
        roundMs += pts
        setClock(pts, color: MathQuizArt.wrong)
        pulse(clockLabel)
        for t in tiles {
            if t.index == q.correct { t.paint(MathQuizArt.amber, duration: 0.15); pulse(t, to: 1.08) } else {
                t.run(.fadeAlpha(to: 0.25, duration: 0.2))
            }
        }
        revealAnswer(q, color: MathQuizArt.amber)
        floatText("TIME'S UP", at: CGPoint(x: playArea.midX, y: (tileY + questionY) / 2 + 4), color: MathQuizArt.wrong, size: 26)
        dotStates[qIndex] = .penalty
        renderDots()
        hapticNotify(.warning)
        playSound(.wrong, pitch: 0.9)
        setMusicIntensity(0.25)
        fly("+\(R.format(pts))", from: CGPoint(x: playArea.midX, y: (tileY + questionY) / 2 - 22), color: MathQuizArt.wrong,
            from: before, to: roundMs)
        scheduleNext(after: 1.5)
    }

    /// The "?" turns into the answer (tokens re-center), everything tinted `color`, a happy pop.
    private func revealAnswer(_ q: R.Question, color: UIColor) {
        guard tokens.count >= 2 else { return }
        let size = tokenSize(q)
        let t = texts(q, answered: true), x = xs(t, size: size)
        let mark = tokens.removeLast()
        mark.run(.sequence([.group([.scale(to: 0.2, duration: 0.12), .fadeOut(withDuration: 0.12)]), .removeFromParent()]))
        for (i, n) in tokens.enumerated() {
            n.removeAction(forKey: "tint")
            n.run(.colorize(with: color, colorBlendFactor: 1, duration: 0.18))
            if x.indices.contains(i) { n.run(Motion.springMove(to: CGPoint(x: x[i], y: 0), duration: 0.35, damping: 0.8)) }
        }
        let ans = MathQuizArt.token("\(q.answer)", size: size)
        ans.color = color
        ans.position = CGPoint(x: x[x.count - 1], y: 0)
        questionNode.addChild(ans)
        tokens.append(ans)
        pop(ans, burst: true)
        if !reduceMotion {
            questionNode.run(.sequence([.scale(to: 1.06, duration: 0.1), Motion.springScale(to: 1, duration: 0.45, damping: 0.5)]))
        }
    }

    private func scheduleNext(after t: TimeInterval) {
        #if DEBUG
        if demoHoldFeedback { return }
        #endif
        let step = liveStep
        run(.sequence([.wait(forDuration: t), .run { [weak self] in
            guard let self, self.liveStep == step, self.mode == .feedback else { return }
            self.nextQuestion()
        }]), withKey: "next")
    }

    /// The solved question and its tiles slide out to the left, then the next one builds.
    private func nextQuestion() {
        guard qIndex + 1 < R.questionsPerRound else { finishRound(); return }
        let out = SKAction.group([.moveBy(x: -70, y: 0, duration: 0.22), .fadeOut(withDuration: 0.22)])
        out.timingMode = .easeIn
        tilesNode.run(out)
        let next = qIndex + 1
        questionNode.run(.sequence([out, .run { [weak self] in self?.startQuestion(next) }]), withKey: "build")
    }

    private func finishRound() {
        guard let step = liveStep else { return }
        mode = .done
        updateHint()
        persist()
        stopMusic(fade: 0.9)
        let out = SKAction.fadeOut(withDuration: 0.25)
        questionNode.run(out)
        tilesNode.run(out)
        submit(R.Move(r: step, t: taps, d: step == 0 ? liveLevel : nil))
    }

    // MARK: Effects

    /// "Everything turns green / red": a soft glow behind the question + the floating glyphs take the color briefly.
    private func flashScene(_ c: UIColor, strength: CGFloat) {
        flash.removeAllActions()
        flash.color = c
        flash.alpha = 0
        flash.run(.sequence([.fadeAlpha(to: strength, duration: 0.08), .fadeAlpha(to: 0, duration: 0.7)]))
        for (i, g) in glyphLayer.children.enumerated() {
            guard let s = g as? SKSpriteNode, glyphTints.indices.contains(i) else { continue }
            s.removeAction(forKey: "tint")
            s.run(.sequence([.colorize(with: c, colorBlendFactor: 1, duration: 0.1), .wait(forDuration: 0.3),
                             .colorize(with: glyphTints[i], colorBlendFactor: 1, duration: 0.6)]), withKey: "tint")
        }
    }

    private func shake(_ n: SKNode, x: CGFloat) {
        guard !reduceMotion else { return }
        n.removeAction(forKey: "shake")
        let a = SKAction.sequence([.moveTo(x: x + 9, duration: 0.05), .moveTo(x: x - 8, duration: 0.07), .moveTo(x: x + 5, duration: 0.06),
                                   .moveTo(x: x - 2, duration: 0.05), .moveTo(x: x, duration: 0.05)])
        n.run(a, withKey: "shake")
    }

    /// Small flat confetti (rects + dots in the palette), flying out and drifting down.
    private func confetti(at p: CGPoint) {
        guard !reduceMotion else { return }
        let colors = [MathQuizArt.right, MathQuizArt.amber, MathQuizArt.color(.second), MathQuizArt.color(.first),
                      MathQuizArt.color(.third)]
        for i in 0..<30 {
            let w = CGFloat.random(in: 3...5), h = i % 3 == 0 ? w : w * 2
            let c = SKSpriteNode(color: colors[i % colors.count], size: CGSize(width: w, height: h))
            c.position = p
            c.zRotation = CGFloat.random(in: 0...3)
            fx.addChild(c)
            let a = CGFloat(i) / 30 * 2 * .pi + CGFloat.random(in: -0.2...0.2)
            let d = CGFloat.random(in: 50...120)
            let out = SKAction.moveBy(x: cos(a) * d, y: sin(a) * d * 0.8 + 30, duration: 0.45)
            out.timingMode = .easeOut
            let fall = SKAction.moveBy(x: CGFloat.random(in: -10...10), y: -50, duration: 0.6)
            fall.timingMode = .easeIn
            c.run(.sequence([.group([.sequence([out, fall]), .rotate(byAngle: CGFloat.random(in: -6...6), duration: 1.05),
                                     .sequence([.wait(forDuration: 0.6), .fadeOut(withDuration: 0.45)])]), .removeFromParent()]))
        }
    }

    /// A bubbly word that pops in and floats up ("+2 s", "TIME'S UP").
    private func floatText(_ t: String, at p: CGPoint, color: UIColor, size: CGFloat) {
        let n = MathQuizArt.token(t, size: size)
        n.color = color
        n.position = p
        fx.addChild(n)
        pop(n, burst: false)
        n.run(.sequence([.wait(forDuration: 0.5), .group([.moveBy(x: 0, y: 30, duration: 0.6), .fadeOut(withDuration: 0.6)]),
                         .removeFromParent()]))
    }

    /// The question's time pops in, then flies into the TOTAL, which counts up.
    private func fly(_ t: String, from p: CGPoint, color: UIColor, from a: Int, to b: Int) {
        let l = MathQuizArt.label(MathQuizArt.text(t, 30, .heavy, color: color, mono: true))
        l.position = p
        fx.addChild(l)
        let dest = CGPoint(x: totalLabel.position.x - totalLabel.frame.width / 2, y: totalLabel.position.y)
        l.setScale(0.5)
        let go = SKAction.move(to: dest, duration: 0.42)
        go.timingMode = .easeIn
        l.run(.sequence([Motion.springScale(to: 1, duration: 0.3, damping: 0.55), .wait(forDuration: 0.2),
                         .group([go, .scale(to: 0.6, duration: 0.42), .sequence([.wait(forDuration: 0.3), .fadeOut(withDuration: 0.12)])]),
                         .removeFromParent()]))
        totalLabel.removeAction(forKey: "count")
        totalLabel.run(.sequence([.wait(forDuration: 0.9),
                                  Motion.count(from: Double(a), to: Double(b), duration: 0.35) { [weak self] v in self?.setTotal(Int(v)) },
                                  .run { [weak self] in
                                      guard let self else { return }
                                      self.setTotal(b)
                                      self.pulse(self.totalLabel)
                                  }]), withKey: "count")
    }

    // MARK: Animate

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        let round = R.roundFor(step: move.r)
        guard R.roundTotal(after, seat: seat, round: round) != nil else { show(after); completion(); return }
        if seat == localSeat { MathQuizRoundStore.clear(Self.key(before, move.r)) }
        let own = !isReplay && liveStep == move.r && (mode == .done || mode == .interrupted)
        cancelIntro()
        liveStep = nil
        clearPlay()
        mode = .card
        justRevealed = !own && seat != localSeat && after.result == nil
        updateHint()
        showRoundCard(after, seat: seat, round: round, animated: true, reveal: !own) { [weak self] in
            guard let self else { completion(); return }
            guard after.result != nil else { completion(); return }
            self.run(.wait(forDuration: 1.1)) { [weak self] in
                self?.showFinal(after, animated: true)
                self?.run(.wait(forDuration: 0.6), completion: completion)
            }
        }
    }

    // MARK: Cards

    private func cardCenter(_ h: CGFloat) -> CGFloat {
        let region = cardTop - cardBottom
        return h >= region ? cardTop - h / 2 : min(cardTop - h / 2, cardBottom + region / 2 + 8)
    }

    private func addCardBackground(width: CGFloat, height: CGFloat) {
        cardNode.removeAllActions()
        cardNode.removeAllChildren()
        cardNode.alpha = 1
        cardNode.setScale(1)
        cardNode.position = CGPoint(x: playArea.midX, y: cardCenter(height))
        let bg = SKSpriteNode(texture: MathQuizArt.card(CGSize(width: width, height: height)))
        bg.size = CGSize(width: width, height: height)
        cardNode.addChild(bg)
    }

    private func cardLabel(_ attr: NSAttributedString, x: CGFloat, y: CGFloat,
                           align: SKLabelHorizontalAlignmentMode = .center, parent: SKNode? = nil) -> SKLabelNode {
        let l = MathQuizArt.label(attr, align: align)
        l.position = CGPoint(x: x, y: y)
        l.zPosition = 2
        (parent ?? cardNode).addChild(l)
        return l
    }

    /// A round's card: 5 rows (question = answer, time, penalties) + the round time. `reveal` = a friend's recap.
    private func showRoundCard(_ s: R.State, seat: Seat, round: Int, animated: Bool, reveal: Bool,
                               completion: (() -> Void)? = nil) {
        header.removeAllActions()
        header.run(.fadeAlpha(to: 0, duration: animated ? 0.2 : 0))
        overlay.removeAllChildren()
        guard let rt = R.roundTotal(s, seat: seat, round: round) else { cardNode.removeAllChildren(); completion?(); return }
        let a = playArea
        let cw = min(a.width - 28, 380)
        let rh = min(42, max(31, (cardTop - cardBottom - 124) / 5))
        let ch = 56 + rh * 5 + 66
        addCardBackground(width: cw, height: ch)
        let top = ch / 2, left = -cw / 2, right = cw / 2
        let text = Theme.P.text, dim = Theme.P.textDim
        let who = seat == localSeat ? "YOU" : name(seat).uppercased()
        titleWithBadge(MathQuizArt.text("ROUND \(round + 1)  ·  \(who)", 12, .bold, color: color(for: seat), kern: 1.6, rounded: false),
                       level: s.level, y: top - 28)
        let questions = R.questions(seed: s.seed, seat: seat, round: round, level: s.level)
        var rows: [SKNode] = []
        for i in 0..<R.questionsPerRound {
            let row = SKNode()
            row.zPosition = 1
            row.position = CGPoint(x: 0, y: top - 52 - rh * (CGFloat(i) + 0.5))
            cardNode.addChild(row)
            rows.append(row)
            let solved = s.solved[seat][round][i], wrong = s.wrong[seat][round][i], ms = s.ms[seat][round][i]
            let clean = solved && wrong == 0
            let dot = SKSpriteNode(texture: MathQuizArt.circle(22), size: CGSize(width: 22, height: 22))
            dot.color = clean ? MathQuizArt.right : MathQuizArt.wrong
            dot.colorBlendFactor = 1
            dot.position = CGPoint(x: left + 30, y: 0)
            dot.zPosition = 1
            row.addChild(dot)
            _ = cardLabel(MathQuizArt.text("\(i + 1)", 11, .heavy, color: .white), x: left + 30, y: 0, parent: row)
            let q = questions[i]
            let qt = NSMutableAttributedString(attributedString: MathQuizArt.text(q.text + " = ", 18, .bold, color: text))
            qt.append(MathQuizArt.text("\(q.answer)", 18, .heavy, color: solved ? MathQuizArt.right : MathQuizArt.amber))
            let ql = cardLabel(qt, x: left + 52, y: 0, align: .left, parent: row)
            _ = cardLabel(MathQuizArt.text(R.format(ms), 18, .heavy, color: solved ? text : MathQuizArt.wrong, mono: true),
                          x: right - 20, y: 0, align: .right, parent: row)
            if wrong > 0 || !solved {
                let pen = solved ? "+\(wrong * 2) s" : (wrong > 0 ? "time's up +\(wrong * 2)" : "time's up")
                let pa = MathQuizArt.text(pen, 13, .bold, color: MathQuizArt.wrong)
                _ = cardLabel(pa, x: right - 82, y: 0, align: .right, parent: row)
                // SE width: "249 + 159 = 408" + "time's up +4" would overlap; shrink the question to the room left.
                let room = right - 82 - pa.size().width - 8 - (left + 52), qw = qt.size().width
                if qw > room, room > 40 { ql.setScale(room / qw) }
            }
        }
        // Footer: hairline, round time (gold), match total / the other player's time for this round.
        let fy = -ch / 2 + 33
        let line = SKSpriteNode(color: Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.08)),
                                size: CGSize(width: cw - 36, height: 1))
        line.position = CGPoint(x: 0, y: -ch / 2 + 64)
        line.zPosition = 1
        cardNode.addChild(line)
        _ = cardLabel(MathQuizArt.text("ROUND TIME", 11, .bold, color: dim, kern: 1.6, rounded: false), x: left + 20, y: fy + 10, align: .left)
        let other = 1 - seat
        let sub: String
        if round > 0 { sub = "Match total \(R.format(R.total(s, seat: seat))) s" } else if let ot = R.roundTotal(s, seat: other, round: round) {
            sub = "\(seat == localSeat ? name(other) : "You"): \(R.format(ot)) s"
        } else { sub = "Lowest total wins" }
        _ = cardLabel(MathQuizArt.text(sub, 13, .semibold, color: dim, rounded: false), x: left + 20, y: fy - 10, align: .left)
        let total = cardLabel(MathQuizArt.text("\(R.format(animated ? 0 : rt)) s", 30, .heavy, color: MathQuizArt.amber, mono: true),
                              x: right - 20, y: fy, align: .right)
        guard animated else { completion?(); return }
        cardNode.alpha = 0
        cardNode.setScale(0.96)
        cardNode.run(.group([.fadeIn(withDuration: 0.25), Motion.springScale(to: 1, duration: 0.5, damping: 0.75)]))
        let step = reveal ? 0.2 : 0.12
        for (i, r) in rows.enumerated() {
            r.alpha = 0
            let p = r.position
            r.position = CGPoint(x: p.x + 16, y: p.y)
            r.run(.sequence([.wait(forDuration: 0.15 + step * Double(i)),
                             .group([.fadeIn(withDuration: 0.2), Motion.springMove(to: p, duration: 0.4, damping: 0.75)]),
                             .run { [weak self] in
                                 self?.hapticSelection()
                                 self?.playSound(.tick, volume: 0.45, pitch: 1 + 0.06 * Float(i))
                             }]))
        }
        let countAt = 0.15 + step * Double(rows.count - 1) + 0.22
        total.run(.sequence([
            .wait(forDuration: countAt),
            Motion.count(from: 0, to: Double(rt), duration: 0.45) { [weak total] v in
                total?.attributedText = MathQuizArt.text("\(R.format(Int(v))) s", 30, .heavy, color: MathQuizArt.amber, mono: true)
            },
            .run { [weak self, weak total] in
                total?.attributedText = MathQuizArt.text("\(R.format(rt)) s", 30, .heavy, color: MathQuizArt.amber, mono: true)
                if let total { self?.pulse(total, to: 1.12) }
                self?.haptic(.medium)
                // Round-end fanfare for my own finished round; a friend's recap / the last round (the result card
                // plays win / lose next) get a lighter sparkle.
                if !reveal, s.result == nil { self?.playSound(.win, volume: 0.75) } else { self?.playSound(.sparkle) }
            },
        ]))
        // The completion runs on the scene (a relayout may rebuild the card; `animate` must still complete).
        pendingCard = (s, seat, round)
        removeAction(forKey: "cardDone")
        run(.sequence([.wait(forDuration: countAt + 0.45 + (reveal ? 0.55 : 0.5)), .run { [weak self] in
            self?.pendingCard = nil
            completion?()
        }]), withKey: "cardDone")
    }

    // MARK: Interrupted round

    private var interruptedTaps: [[Int]] = []
    private var interruptedLevel: Int?

    private func interrupt(_ s: R.State, _ stored: [[Int]], level: Int?) {
        cancelIntro()
        clearPlay()
        mode = .interrupted
        liveStep = s.step
        interruptedTaps = stored
        interruptedLevel = level
        showInterruptedCard()
        updateHint()
        hapticNotify(.warning)
        stopMusic(fade: 0.4)
        playSound(.wrong, volume: 0.7)
        let move = Self.interruptedMove(s, stored, level: level)
        run(.sequence([.wait(forDuration: 2.2), .run { [weak self] in
            guard let self, self.mode == .interrupted, self.shownState?.step == s.step else { return }
            self.submit(move)
        }]), withKey: "interrupt")
    }

    private func showInterruptedCard() {
        header.alpha = 0
        let cw = min(playArea.width - 28, 360), ch: CGFloat = 170
        addCardBackground(width: cw, height: ch)
        var answered = 0
        if let s = shownState {
            let m = Self.interruptedMove(s, interruptedTaps, level: interruptedLevel)
            let qs = R.questions(seed: s.seed, seat: R.seatFor(step: s.step), round: R.roundFor(step: s.step),
                                 level: R.level(for: m, in: s))
            answered = m.t.indices.filter { R.score(m.t[$0], correct: qs[$0].correct).solved }.count
        }
        let w = MathQuizArt.token("ROUND INTERRUPTED", size: min(30, (cw - 40) / 9.6))
        w.color = MathQuizArt.wrong
        w.zPosition = 2
        w.position = CGPoint(x: 0, y: 40)
        cardNode.addChild(w)
        _ = cardLabel(MathQuizArt.text("Started, then closed: no fresh round.", 15, .semibold, color: Theme.P.text, rounded: false), x: 0, y: -4)
        _ = cardLabel(MathQuizArt.text("\(answered) answered count · the rest are 20 s each", 13, .semibold,
                                       color: Theme.P.textDim, rounded: false), x: 0, y: -32)
    }

    /// The stored taps as a valid Move (a damaged question becomes "time's up"; never an invalid move). On the match's
    /// first round it carries the level that round was played at (stored with the taps; Medium if missing).
    static func interruptedMove(_ s: R.State, _ stored: [[Int]], level: Int? = nil) -> R.Move {
        let seat = R.seatFor(step: s.step)
        let d: Int? = s.step == 0 ? R.clampLevel(level ?? R.defaultLevel) : nil
        let qs = R.questions(seed: s.seed, seat: seat, round: R.roundFor(step: s.step), level: d ?? s.level)
        var t = (0..<R.questionsPerRound).map { i in stored.indices.contains(i) ? stored[i] : [] }
        for i in t.indices where R.check(t[i], correct: qs[i].correct) != nil { t[i] = [] }
        let m = R.Move(r: s.step, t: t, d: d)
        return R.validate(m, by: seat, in: s) == .ok ? m
            : R.Move(r: s.step, t: Array(repeating: [], count: R.questionsPerRound), d: d)
    }

    // MARK: Final table

    private func showFinal(_ s: R.State, animated: Bool) {
        cancelIntro()
        mode = .final
        liveStep = nil
        clearPlay()
        header.removeAllActions()
        header.alpha = 0
        updateHint()
        let a = playArea
        let cw = min(a.width - 28, 360)
        let rh = min(46, max(36, (cardTop - cardBottom - 140) / 4))
        let ch = 50 + rh * 4 + 54
        addCardBackground(width: cw, height: ch)
        let top = ch / 2, left = -cw / 2
        let text = Theme.P.text, dim = Theme.P.textDim
        let totals = [R.total(s, seat: 0), R.total(s, seat: 1)]
        let winner: Seat? = totals[0] == totals[1] ? nil : (totals[0] < totals[1] ? 0 : 1)
        let cols: [CGFloat] = [cw * 0.06, cw * 0.33]
        titleWithBadge(MathQuizArt.text("GAME OVER", 13, .heavy, color: MathQuizArt.amber, kern: 2, rounded: false), level: s.level, y: top - 26)
        let rowY = { (i: Int) -> CGFloat in top - 48 - rh * (CGFloat(i) + 0.5) }
        if let w = winner {
            let hl = SKSpriteNode(texture: MathQuizArt.roundedRect(CGSize(width: cw * 0.26, height: rh * 4 - 6), radius: 16))
            hl.size = CGSize(width: cw * 0.26, height: rh * 4 - 6)
            hl.color = color(for: w)
            hl.colorBlendFactor = 1
            hl.alpha = Theme.isDay ? 0.16 : 0.2
            hl.zPosition = 1
            hl.position = CGPoint(x: cols[w], y: (rowY(0) + rowY(3)) / 2)
            cardNode.addChild(hl)
        }
        for seat in 0..<2 {
            let n = seat == localSeat ? "You" : name(seat)
            _ = cardLabel(MathQuizArt.text(n, 15, .bold, color: color(for: seat), rounded: false), x: cols[seat], y: rowY(0))
        }
        let titles = ["ROUND 1", "ROUND 2", "TOTAL"]
        var totalLabels: [SKLabelNode] = []
        for (r, title) in titles.enumerated() {
            let y = rowY(r + 1)
            _ = cardLabel(MathQuizArt.text(title, 11, .bold, color: dim, kern: 1.6, rounded: false), x: left + 22, y: y, align: .left)
            let v = (0..<2).map { r < 2 ? R.roundTotal(s, seat: $0, round: r) ?? 0 : totals[$0] }
            for seat in 0..<2 {
                let best = v[seat] < v[1 - seat]
                let isTotal = r == 2
                let c: UIColor = isTotal ? (winner == seat ? MathQuizArt.amber : text) : (best ? text : dim)
                let l = cardLabel(MathQuizArt.text(R.format(v[seat]), isTotal ? 24 : 18, isTotal || best ? .heavy : .semibold,
                                                   color: c, mono: true), x: cols[seat], y: y)
                if isTotal { totalLabels.append(l) }
            }
        }
        let verdict = winner.map { ($0 == localSeat ? "YOU WIN" : "\(name($0).uppercased()) WINS") + "  ·  LOWEST TIME" } ?? "DRAW  ·  SAME TIME"
        _ = cardLabel(MathQuizArt.text(verdict, 12, .heavy, color: winner.map { color(for: $0) } ?? MathQuizArt.amber,
                                       kern: 1.6, rounded: false), x: 0, y: -ch / 2 + 26)
        guard animated else { return }
        cardNode.alpha = 0
        cardNode.setScale(0.96)
        cardNode.run(.group([.fadeIn(withDuration: 0.3), Motion.springScale(to: 1, duration: 0.55, damping: 0.75)]))
        if let w = winner, totalLabels.indices.contains(w) {
            let p = CGPoint(x: cardNode.position.x + cols[w], y: cardNode.position.y + rowY(3))
            run(.wait(forDuration: 0.35)) { [weak self] in
                guard let self else { return }
                Motion.burst(at: p, in: self.fx, colors: [MathQuizArt.amber, self.color(for: w), .white], count: 26,
                             radius: 60, dotSize: 3, zPosition: 0)
                self.pulse(totalLabels[w], to: 1.15)
                self.hapticNotify(.success)
            }
        }
    }

    // MARK: Committed rounds (anti-redo)

    private static func key(_ s: R.State, _ step: Int) -> String { "\(s.seed.value).\(step)" }

    private func persist() {
        guard let s = shownState, let step = liveStep else { return }
        #if DEBUG
        if demoNoStore { return }
        #endif
        MathQuizRoundStore.save(Self.key(s, step), taps, level: liveLevel)
    }

    // MARK: DEBUG demos (Lab screenshots)

    #if DEBUG
    private var demoDone = false

    /// A tap at a scene point through the same hit tests as `touchesBegan` (picker only).
    private func demoTap(_ p: CGPoint) {
        guard mode == .picker else { return }
        if pickerStart.contains(p) { startFromPicker(); return }
        if let hit = pickerHits.first(where: { $0.rect.contains(p) }) { selectLevel(hit.level) }
    }

    private func runDemoIfNeeded() {
        guard !demoDone, let demo = UserDefaults.standard.string(forKey: "mathQuizDemo") else { return }
        demoDone = true
        let freeze = UserDefaults.standard.bool(forKey: "mathQuizFreeze")
        run(.wait(forDuration: 0.6)) { [weak self] in
            guard let self, let s0 = self.shownState else { return }
            let me = self.localSeat ?? 0
            var rng = SeededRandom(seed: s0.seed, stream: 77)
            func advance(_ s: R.State, to step: Int) -> R.State {
                var s = s
                while s.step < step, s.result == nil {
                    let seat = R.seatFor(step: s.step)
                    s = R.apply(R.botMove(for: seat, in: s, rng: &rng, level: Self.savedLevel), by: seat, to: s)
                }
                return s
            }
            /// Pauses the whole scene a moment after an event (holds a mid-animation frame for a screenshot).
            func hold(after t: TimeInterval) {
                guard freeze else { return }
                self.run(.wait(forDuration: t)) { [weak self] in self?.isPaused = true }
            }
            self.demoNoStore = true
            if s0.step == 0 { self.liveLevel = Self.savedLevel }
            switch demo {
            case "picker", "pick":
                guard s0.step == 0 else { break }
                self.showPicker(s0, animated: true)
                guard demo == "pick" else { break }
                // Drives the real taps: pick Hard, then Start (the intro holds its title with -mathQuizFreeze YES).
                self.demoHoldTitle = freeze
                let pick = self.pickerHits.first { $0.level == 2 }?.rect, start = self.pickerStart
                self.run(.sequence([.wait(forDuration: 0.9), .run { [weak self] in
                    if let r = pick { self?.demoTap(CGPoint(x: r.midX, y: r.midY)) }
                }, .wait(forDuration: 0.8), .run { [weak self] in self?.demoTap(CGPoint(x: start.midX, y: start.midY)) }]))
            case "intro":
                self.demoHoldTitle = freeze
                self.shownState = s0
                self.startIntro(s0)
            case "question", "answers", "correct", "wrong":
                self.cancelIntro()
                self.prepareRound()
                self.mode = .intro
                if demo == "question" { self.demoHoldBuild = freeze ? 3 : nil }
                self.demoHoldFeedback = freeze
                self.demoOnOptions = { [weak self] in
                    guard let self else { return }
                    switch demo {
                    case "answers":
                        self.shownAt = ProcessInfo.processInfo.systemUptime - 1.23
                        if freeze { self.run(.wait(forDuration: 0.6)) { [weak self] in self?.clockFrozen = true } }
                    case "correct", "wrong":
                        self.run(.wait(forDuration: 0.9)) { [weak self] in
                            guard let self, self.qs.indices.contains(self.qIndex) else { return }
                            let q = self.qs[self.qIndex]
                            let i = demo == "correct" ? q.correct : (q.correct + 1) % R.optionCount
                            self.shownAt = ProcessInfo.processInfo.systemUptime - (demo == "correct" ? 1.84 : 1.21)
                            if let t = self.tiles.first(where: { $0.index == i }) {
                                self.tap(t, ms: demo == "correct" ? 1840 : 1210)
                            }
                            hold(after: demo == "correct" ? 0.32 : 0.16)
                        }
                    default: break
                    }
                }
                self.beginRound(s0)
            case "summary":
                let d: Int? = s0.step == 0 ? self.liveLevel : nil
                let qs = R.questions(seed: s0.seed, seat: R.seatFor(step: s0.step), round: 0, level: d ?? s0.level)
                let w = { (i: Int) in (qs[i].correct + 1) % R.optionCount }
                let t = [[qs[0].correct, 1840], [w(1), 1210, qs[1].correct, 3120], [qs[2].correct, 2210],
                         [qs[3].correct, 1490], [qs[4].correct, 2675]]
                let s = R.apply(R.Move(r: s0.step, t: t, d: d), by: R.seatFor(step: s0.step), to: s0)
                self.cancelIntro()
                self.clearPlay()
                self.shownState = s
                self.mode = .card
                self.updateHint()
                self.showRoundCard(s, seat: R.seatFor(step: s0.step), round: 0, animated: true, reveal: false)
            case "reveal":
                let friend = 1 - me
                let before = advance(s0, to: friend)
                let move = R.botMove(for: friend, in: before, rng: &rng, level: Self.savedLevel)
                let after = R.apply(move, by: friend, to: before)
                self.shownState = after
                self.animate(move, by: friend, from: before, to: after, isReplay: true) { [weak self] in
                    guard let self, !freeze else { return }
                    self.mode = .card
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

// MARK: - Answer tile

/// A candy-colored rounded tile with a big bubbly number; a flat darker shade below gives it a little lift.
final class MathQuizTile: SKNode {
    let index: Int
    let size: CGSize
    private(set) var locked = false
    private let lift: CGFloat
    private let shade: SKSpriteNode
    private let face = SKNode()
    private let plate: SKSpriteNode
    private let number: SKSpriteNode

    init(index: Int, value: Int, size: CGSize, color: UIColor) {
        self.index = index
        self.size = size
        lift = max(4, round(size.height * 0.07))
        let tex = MathQuizArt.roundedRect(size, radius: min(24, round(size.height * 0.3)))
        shade = SKSpriteNode(texture: tex, size: size)
        plate = SKSpriteNode(texture: tex, size: size)
        let w100 = max(1, MathQuizArt.tokenWidth("\(value)", size: 100) / 100)
        number = MathQuizArt.token("\(value)", size: floor(min(size.height * 0.52, (size.width - 20) / w100)))
        super.init()
        shade.position = CGPoint(x: 0, y: -lift)
        shade.colorBlendFactor = 1
        plate.colorBlendFactor = 1
        number.color = .white
        number.zPosition = 1
        addChild(shade)
        addChild(face)
        face.addChild(plate)
        face.addChild(number)
        paint(color, duration: 0)
    }

    required init?(coder aDecoder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func paint(_ c: UIColor, duration: TimeInterval) {
        let dark = c.shade(-0.4)
        if duration <= 0 {
            plate.color = c
            shade.color = dark
        } else {
            plate.run(.colorize(with: c, colorBlendFactor: 1, duration: duration))
            shade.run(.colorize(with: dark, colorBlendFactor: 1, duration: duration))
        }
    }

    func press() {
        face.removeAction(forKey: "press")
        face.run(.sequence([.moveTo(y: -lift * 0.7, duration: 0.05), .moveTo(y: 0, duration: 0.14)]), withKey: "press")
    }

    /// A wrong answer: flashes red, gently shakes, then stays dimmed (and can't be tapped again).
    func lock(animated: Bool) {
        locked = true
        guard animated else {
            paint(MathQuizArt.dimTile, duration: 0)
            number.alpha = 0.5
            return
        }
        paint(MathQuizArt.wrong, duration: 0.06)
        run(.sequence([.wait(forDuration: 0.4), .run { [weak self] in self?.paint(MathQuizArt.dimTile, duration: 0.3) }]))
        number.run(.sequence([.wait(forDuration: 0.4), .fadeAlpha(to: 0.5, duration: 0.3)]))
        let x = position.x
        run(.sequence([.moveTo(x: x + 6, duration: 0.05), .moveTo(x: x - 5, duration: 0.06), .moveTo(x: x + 3, duration: 0.05),
                       .moveTo(x: x, duration: 0.05)]))
    }
}

// MARK: - Anti-redo store

/// Taps of the round being played, saved from its first question on (UserDefaults, "seed.step" -> taps per question).
/// Reopening a round with a saved entry submits it (unanswered questions = 20 s) instead of offering a fresh round.
/// Entries go when that step's own move is animated, or after 7 days.
enum MathQuizRoundStore {
    private static let key = "mathQuiz.liveRounds"

    /// The saved taps + the level the round was played at (it matters on the match's first round: the creator's pick).
    static func load(_ id: String) -> (taps: [[Int]], level: Int?)? {
        guard let all = UserDefaults.standard.dictionary(forKey: key), let e = all[id] as? [String: Any],
              let t = e["t"] as? [[Int]] else { return nil }
        return (t, e["d"] as? Int)
    }

    static func save(_ id: String, _ taps: [[Int]], level: Int) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        let now = Date().timeIntervalSince1970
        all = all.filter { (($0.value as? [String: Any])?["at"] as? Double ?? 0) > now - 7 * 86_400 }
        all[id] = ["t": taps, "at": now, "d": level] as [String: Any]
        UserDefaults.standard.set(all, forKey: key)
    }

    static func clear(_ id: String) {
        guard var all = UserDefaults.standard.dictionary(forKey: key), all[id] != nil else { return }
        all[id] = nil
        UserDefaults.standard.set(all, forKey: key)
    }
}
