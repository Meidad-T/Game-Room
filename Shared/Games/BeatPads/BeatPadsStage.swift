import SpriteKit
import UIKit

/// Beat Pads: a calm music stage (Dusk: deep indigo with faint sound rings; Daylight: pale sky to peach). Six pads in a
/// ring — each a flat shape in its own color and note — around a beat ring that pulses with the tempo.
///
/// Flow of a round (local player), all on ONE beat grid at the round's tempo:
/// automatic intro ("ROUND 1" + notes / BPM + the friend's score; taps speed it up, nothing is committed yet) ->
/// LISTEN (2 lead-in beats, then the pattern plays once: pads light + tones, the strip draws the rhythm; the round is
/// COMMITTED from here: anti-redo) -> "YOUR TURN" -> 4-beat count-in (clicks, 4 · 3 · 2 · 1) -> PLAY (a soft metronome
/// keeps going, every tap plays its pad and pops a judgement, the strip fills with accuracy dots) -> `submit` (all
/// taps of the round) -> `animate` shows the round card. A friend's (or bot's) round = the same card as a short recap
/// (<= 2.5 s), then my intro. Tap times are `UITouch.timestamp` against the same uptime clock the audio is scheduled on
/// (`BeatPadsAudio`), so they're measured against the beat the player actually hears.
///
/// DEBUG Lab flags: `-beatPadsDemo listen|countin|play|judge|summary|reveal|final`, `-beatPadsFreeze YES`,
/// `-beatPadsRound 0|1|2` (which round the listen / countin / play / judge / summary demos use).
final class BeatPadsStage: GameStage<BeatPadsRules> {
    typealias R = BeatPadsRules
    typealias Art = BeatPadsArt

    private enum Mode { case idle, intro, listen, countIn, play, done, interrupted, card, final }
    private var mode: Mode = .idle

    private enum EventKind {
        case beat(Int)          // lead-in / listen / gap beats (soft tick)
        case listenNote(Int)
        case listenDone
        case countIn(Int)       // 0...3 (shows 4 · 3 · 2 · 1)
        case go
        case playBeat(Int)
        case end
    }

    private struct Event {
        var time: TimeInterval
        var kind: EventKind
    }

    /// One round's beat grid. `t0` = uptime of the LISTEN downbeat (note 1); the player's note 1 is at `playStart`.
    private struct Timeline {
        var t0: TimeInterval
        var bpm: Int
        var countBeat: Int
        var playBeat: Int
        var lastMs: Int
        func at(beat: Int) -> TimeInterval { t0 + Double(R.beatMs(beat, bpm: bpm)) / 1000 }
        var playStart: TimeInterval { at(beat: playBeat) }
        var end: TimeInterval { playStart + Double(lastMs + 900) / 1000 }
    }

    // MARK: Nodes

    private let background = SKSpriteNode()
    private let ringNode = SKNode()
    private var pads: [BeatPadsPad] = []
    private let centerNode = SKNode()
    private let beatDisc = SKSpriteNode()
    private let beatRing = SKSpriteNode()
    private let centerLabel = SKLabelNode()
    private let centerSub = SKLabelNode()
    /// Four beads on the beat ring, one per beat of the bar (12, 3, 6, 9 o'clock): the beat lights its bead.
    private var beatDots: [SKSpriteNode] = []
    private let header = SKNode()
    private let bannerBG = SKSpriteNode()
    private let bannerLabel = SKLabelNode()
    private let strip = SKNode()
    private let playhead = SKSpriteNode()
    private var stripDots: [SKSpriteNode] = []
    private let overlay = SKNode()
    private let cardNode = SKNode()
    private let fx = SKNode()
    private let hint = SKLabelNode()
    private let introClock = SKNode()

    // MARK: Layout

    private var ringCenter = CGPoint.zero
    private var ringRadius: CGFloat = 110
    private var padSize: CGFloat = 88
    private var centerD: CGFloat = 100
    private var stripWidth: CGFloat = 280
    private var cardTop: CGFloat = 0
    private var cardBottom: CGFloat = 0

    // MARK: Live round

    private var liveStep: Int?
    private var roundState: R.State?
    private var pattern: R.Pattern?
    private var timeline: Timeline?
    private var events: [Event] = []
    private var eventIndex = 0
    private var taps: [Int] = []
    private var lastTapOnPad: [Int?] = Array(repeating: nil, count: R.padCount)
    /// Per note what the strip shows in PLAY: 0 hidden (pending), 1 / 2 / 3 matched (>= 70 / 1...69 / 0 points), 4 missed.
    private var noteMark: [Int] = []
    private var missPopped: [Bool] = []
    private var passedNotes = 0
    /// The pop on each pad (a newer pop on the same pad replaces it at once: no stacked words on quick repeats).
    private var padPops: [SKNode?] = Array(repeating: nil, count: R.padCount)
    /// A note counts as missed this long after its window closed (a touch is delivered a frame or two after its
    /// timestamp: a late-but-valid tap must not first show a miss).
    private static let missGraceMs = 60
    private var dotColors: [UIColor?] = []
    private var listenDots: Int = 0
    private var pendingMove: R.Move?
    private var introID = 0
    private var introFast = false
    private var justRevealed = false
    private var pendingCard: (R.State, Seat, Int)?
    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    private let audio = BeatPadsAudio()

    private var demoNoStore = false
    private var demoFrozen = false
    private var demoTaps: [(pad: Int, ms: Int)] = []
    private var demoLocal = false
    private var demoHoldTitle = false

    // MARK: Setup / layout

    override func setUp() {
        backgroundColor = Theme.P.skyTop
        background.zPosition = -10
        addChild(background)
        ringNode.zPosition = 2
        addChild(ringNode)
        for i in 0..<R.padCount {
            let p = BeatPadsPad(index: i)
            ringNode.addChild(p)
            pads.append(p)
        }
        centerNode.zPosition = 3
        ringNode.addChild(centerNode)
        beatDisc.colorBlendFactor = 1
        centerNode.addChild(beatDisc)
        beatRing.colorBlendFactor = 1
        beatRing.zPosition = 1
        centerNode.addChild(beatRing)
        for _ in 0..<4 {
            let d = SKSpriteNode()
            d.colorBlendFactor = 1
            d.zPosition = 2
            d.alpha = 0
            centerNode.addChild(d)
            beatDots.append(d)
        }
        for l in [centerLabel, centerSub] {
            l.verticalAlignmentMode = .center
            l.zPosition = 3
            centerNode.addChild(l)
        }
        header.zPosition = 5
        addChild(header)
        bannerBG.colorBlendFactor = 0
        header.addChild(bannerBG)
        bannerLabel.verticalAlignmentMode = .center
        bannerLabel.zPosition = 1
        header.addChild(bannerLabel)
        header.addChild(strip)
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
        audio.onRestart = { [weak self] in self?.rescheduleAudio() }
    }

    override func didMove(to view: SKView) {
        super.didMove(to: view)
        view.isMultipleTouchEnabled = true
        audio.muted = !GameSound.effectsEnabled
        audio.start()
        if soundObserver == nil {
            // The Sound effects switch (tap your avatar): Beat Pads' own synth follows it live (no background music
            // here — players must hear the pattern); off = playable silently, the pads still light up on the beat.
            soundObserver = NotificationCenter.default.addObserver(forName: GameSound.settingsDidChange, object: nil,
                                                                   queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.audio.muted = !GameSound.effectsEnabled
                    self.updateHint()
                }
            }
        }
    }

    override func willMove(from view: SKView) {
        super.willMove(from: view)
        audio.stop()
        if let o = soundObserver { NotificationCenter.default.removeObserver(o) }
        soundObserver = nil
    }

    private var soundObserver: NSObjectProtocol?
    static let soundsOffHint = "Sounds are off \u{2014} tap your avatar to turn them on"

    override func layoutStage() {
        let a = playArea
        guard a.width > 60, a.height > 200 else { return }
        let bannerY = a.maxY - 20
        let stripY = bannerY - 36
        let zoneTop = stripY - 20, zoneBottom = a.minY + 30
        let h = zoneTop - zoneBottom
        ringRadius = max(70, min((a.width - 16) / 2.8, h / 2.6, 140))
        padSize = ringRadius * 0.8
        ringCenter = CGPoint(x: a.midX, y: zoneBottom + h / 2 - 4)
        centerD = max(64, (ringRadius - padSize / 2 - 12) * 2)
        stripWidth = min(a.width - 56, 300)
        cardTop = a.maxY - 6
        cardBottom = min(a.minY + Self.panelZone + 8, cardTop - 290)

        background.texture = Art.backdrop(size: size, ring: ringCenter, radius: ringRadius)
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        ringNode.position = ringCenter
        for (i, p) in pads.enumerated() {
            p.layout(size: padSize)
            p.position = Self.padOffset(i, radius: ringRadius)
        }
        beatDisc.texture = Art.disc(centerD)
        beatDisc.size = CGSize(width: centerD, height: centerD)
        beatDisc.color = Theme.pick(UIColor(hex: 0x0E0D1F), UIColor.white)
        beatDisc.alpha = Theme.isDay ? 0.6 : 0.42
        beatRing.texture = Art.ring(centerD, width: 2)
        beatRing.size = CGSize(width: centerD, height: centerD)
        beatRing.color = Theme.P.text
        beatRing.alpha = Theme.isDay ? 0.22 : 0.26
        for (k, d) in beatDots.enumerated() {
            let a = CGFloat.pi / 2 - CGFloat(k) * .pi / 2
            d.texture = Art.disc(16)
            d.size = CGSize(width: 7, height: 7)
            d.position = CGPoint(x: cos(a) * (centerD / 2 - 1), y: sin(a) * (centerD / 2 - 1))
        }
        header.position = .zero
        bannerY0 = bannerY
        stripY0 = stripY
        overlay.position = ringCenter
        hint.position = CGPoint(x: a.midX, y: max(a.minY + 12, ringCenter.y - ringRadius * 0.866 - padSize / 2 - 16))
        rerender()
        #if DEBUG
        runDemoIfNeeded()
        #endif
    }

    private var bannerY0: CGFloat = 0
    private var stripY0: CGFloat = 0

    /// Flat-top hexagon ring: pad 0 (lowest note) on the left, then clockwise (pitch rises around the ring).
    static func padOffset(_ i: Int, radius: CGFloat) -> CGPoint {
        let a = CGFloat.pi - CGFloat(i) * .pi / 3
        return CGPoint(x: cos(a) * radius, y: sin(a) * radius)
    }

    private func rerender() {
        guard let s = shownState else { return }
        switch mode {
        case .final: showFinal(s, animated: false)
        case .intro: startIntro(s)                         // nothing committed yet: replay the intro
        case .listen, .countIn, .play, .done:
            if let p = pattern { buildStrip(p) }
            setBanner(bannerText)
        case .interrupted: showInterruptedCard()
        case .card:
            if let p = pendingCard { showRoundCard(p.0, seat: p.1, round: p.2, animated: false, reveal: false) } else { show(s) }
        default: show(s)
        }
    }

    // MARK: Header (banner + rhythm strip)

    private var bannerText = ""

    private func setBanner(_ text: String, color: UIColor? = nil, pop: Bool = false) {
        bannerText = text
        guard !text.isEmpty else { header.alpha = 0; return }
        let attr = Art.text(text, 12, .bold, color: color ?? Theme.P.textDim, kern: 1.6)
        bannerLabel.attributedText = attr
        let w = ceil(attr.size().width) + 30, h: CGFloat = 28
        bannerBG.texture = Art.pill(CGSize(width: w, height: h))
        bannerBG.size = CGSize(width: w, height: h)
        bannerBG.position = CGPoint(x: playArea.midX, y: bannerY0)
        bannerLabel.position = bannerBG.position
        if pop, !reduceMotion {
            for n in [bannerBG, bannerLabel] as [SKNode] {
                n.setScale(0.92)
                n.run(Motion.springScale(to: 1, duration: 0.45, damping: 0.6))
            }
        }
    }

    private func stripX(_ ms: Int) -> CGFloat {
        guard let p = pattern, p.lastMs > 0 else { return 0 }
        let m: CGFloat = 8
        return -stripWidth / 2 + m + (stripWidth - 2 * m) * CGFloat(ms) / CGFloat(p.lastMs)
    }

    /// Track + a tick per beat + the note dots (hidden until played / judged) + the playhead.
    private func buildStrip(_ p: R.Pattern) {
        strip.removeAllChildren()
        stripDots = []
        strip.position = CGPoint(x: playArea.midX, y: stripY0)
        let track = SKSpriteNode(color: Theme.P.text, size: CGSize(width: stripWidth, height: 2))
        track.alpha = Theme.isDay ? 0.12 : 0.14
        strip.addChild(track)
        let beats = (p.lastMs * p.bpm) / 60_000
        for b in 0...max(0, beats) {
            let t = SKSpriteNode(color: Theme.P.text, size: CGSize(width: 1.5, height: b % 4 == 0 ? 12 : 8))
            t.alpha = Theme.isDay ? 0.2 : 0.24
            t.position = CGPoint(x: stripX(R.beatMs(b, bpm: p.bpm)), y: 0)
            strip.addChild(t)
        }
        for i in 0..<p.count {
            let d = SKSpriteNode(texture: Art.disc(24), size: CGSize(width: 12, height: 12))
            d.colorBlendFactor = 1
            d.position = CGPoint(x: stripX(p.times[i]), y: 0)
            d.zPosition = 2
            d.alpha = 0
            strip.addChild(d)
            stripDots.append(d)
            if dotColors.indices.contains(i), let c = dotColors[i] {
                d.color = c
                d.alpha = 1
            }
        }
        playhead.texture = Art.roundedRect(CGSize(width: 3, height: 20), radius: 1.5)
        playhead.size = CGSize(width: 3, height: 20)
        playhead.color = Theme.P.text
        playhead.colorBlendFactor = 1
        playhead.zPosition = 3
        playhead.alpha = 0
        playhead.removeFromParent()
        strip.addChild(playhead)
    }

    private func showDot(_ i: Int, color: UIColor, animated: Bool) {
        guard stripDots.indices.contains(i) else { return }
        if dotColors.indices.contains(i) { dotColors[i] = color }
        let d = stripDots[i]
        d.removeAllActions()
        d.color = color
        d.alpha = 1
        if animated, !reduceMotion {
            d.setScale(1.7)
            d.run(Motion.springScale(to: 1, duration: 0.4, damping: 0.55))
        }
    }

    private func hideDot(_ i: Int) {
        guard stripDots.indices.contains(i) else { return }
        if dotColors.indices.contains(i) { dotColors[i] = nil }
        stripDots[i].removeAllActions()
        stripDots[i].run(.fadeOut(withDuration: 0.15))
    }

    private func clearDots() {
        dotColors = Array(repeating: nil, count: pattern?.count ?? 0)
        for d in stripDots { d.run(.fadeOut(withDuration: 0.25)) }
    }

    // MARK: Center (beat ring + words)

    private func setCenter(_ main: String, size: CGFloat = 13, color: UIColor? = nil, sub: String? = nil, pop: Bool = false) {
        let big = size > 20
        centerLabel.attributedText = Art.text(main, size, big ? .heavy : .bold, color: color ?? Theme.P.textDim,
                                              kern: big ? 0 : 1.8, mono: big)
        centerLabel.position = CGPoint(x: 0, y: sub == nil ? 0 : (big ? 6 : 7))
        centerSub.attributedText = sub.map { Art.text($0, 10, .bold, color: Theme.P.textFaint, kern: 1.4) }
        centerSub.position = CGPoint(x: 0, y: big ? -size * 0.62 : -12)
        if pop, !reduceMotion {
            centerLabel.removeAllActions()
            centerLabel.setScale(0.7)
            centerLabel.alpha = 1
            centerLabel.run(Motion.springScale(to: 1, duration: 0.4, damping: 0.55))
        }
    }

    /// A beat: the center ring sends out a ripple (`strong` = count-in, gold) and the disc breathes.
    private func pulse(strong: Bool) {
        guard !reduceMotion else { return }
        let r = SKSpriteNode(texture: Art.ring(centerD, width: strong ? 3 : 2), size: CGSize(width: centerD, height: centerD))
        r.color = strong ? Art.amber : Theme.P.text
        r.colorBlendFactor = 1
        r.alpha = strong ? 0.85 : (Theme.isDay ? 0.32 : 0.4)
        r.zPosition = 0.5
        centerNode.addChild(r)
        r.run(.sequence([.group([.scale(to: strong ? 1.3 : 1.18, duration: 0.45), .fadeOut(withDuration: 0.45)]), .removeFromParent()]))
        beatDisc.removeAllActions()
        beatDisc.setScale(strong ? 1.06 : 1.03)
        beatDisc.run(.scale(to: 1, duration: 0.3))
    }

    /// Beads on (dim) for a round's timeline, off otherwise.
    private func showBeatDots(_ on: Bool) {
        for d in beatDots {
            d.removeAllActions()
            d.setScale(1)
            d.color = Theme.P.text
            d.run(.fadeAlpha(to: on ? Self.beadDim : 0, duration: 0.25))
        }
    }

    private static var beadDim: CGFloat { Theme.isDay ? 0.22 : 0.26 }

    /// Beat `k` of the bar (0 = the downbeat): its bead lights (gold on the count-in), the others rest.
    private func beatBead(_ k: Int, accent: Bool) {
        guard beatDots.count == 4 else { return }
        let k = ((k % 4) + 4) % 4
        for (i, d) in beatDots.enumerated() {
            d.removeAllActions()
            if i == k {
                d.color = accent ? Art.amber : Theme.P.text
                d.alpha = 1
                if !reduceMotion {
                    d.setScale(k == 0 ? 1.9 : 1.6)
                    d.run(Motion.springScale(to: 1, duration: 0.35, damping: 0.6))
                }
                d.run(.sequence([.wait(forDuration: 0.18), .fadeAlpha(to: 0.55, duration: 0.3)]))
            } else {
                d.setScale(1)
                d.color = Theme.P.text
                d.alpha = Self.beadDim
            }
        }
    }

    // MARK: State

    override func show(_ state: R.State) {
        if state.result != nil { showFinal(state, animated: false); return }
        if let live = liveStep, live == state.step,
           [.intro, .listen, .countIn, .play, .done, .interrupted].contains(mode) { return }
        cancelIntro()
        stopTimeline()
        showResting(state)
        if isInputEnabled { enterReady() }
    }

    /// The resting screen: the last round's card (or the welcome ring before the first round).
    private func showResting(_ s: R.State) {
        mode = .idle
        liveStep = nil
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
        if isInputEnabled {
            if let m = pendingMove {
                // The round ended while Messages was collapsed: send it now.
                pendingMove = nil
                submit(m)
                return
            }
            enterReady()
            updateHint()
            return
        }
        if mode == .intro, let s = shownState {
            // Nothing is committed before LISTEN: leaving during the intro just returns to the resting screen.
            cancelIntro()
            showResting(s)
        }
        updateHint()
    }

    private func enterReady() {
        guard let s = shownState, s.result == nil, isInputEnabled, mode == .idle || mode == .card else { return }
        if liveStep != s.step, let stored = BeatPadsRoundStore.load(Self.key(s, s.step)) {
            interrupt(s, stored)
            return
        }
        startIntro(s)
    }

    private func updateHint() {
        var text: String?
        switch mode {
        case .intro: text = introFast ? nil : "Tap to speed up"
        case .listen: text = "Listen: watch the pads, feel the beat"
        case .countIn: text = "Get ready: start on the beat after 1"
        case .play: text = nil      // the judgement chips under the bottom pads need the room
        default: text = nil
        }
        // Sound effects off: say why it's quiet (and how to fix it) before the pattern plays.
        if !GameSound.effectsEnabled, [.intro, .listen, .countIn].contains(mode) { text = Self.soundsOffHint }
        if let text, isInputEnabled {
            hint.attributedText = Art.text(text, 14, .semibold, color: Theme.P.textFaint)
            hint.removeAllActions()
            hint.run(.fadeIn(withDuration: 0.2))
        } else {
            hint.removeAllActions()
            hint.run(.fadeOut(withDuration: 0.15))
        }
    }

    private func name(_ seat: Seat) -> String {
        let n = playerNames.indices.contains(seat) ? playerNames[seat] : "Player \(seat + 1)"
        return n.count > 12 ? String(n.prefix(11)) + "…" : n
    }

    private func setRing(alpha: CGFloat, animated: Bool) {
        ringNode.removeAction(forKey: "fade")
        if animated { ringNode.run(.fadeAlpha(to: alpha, duration: 0.3), withKey: "fade") } else { ringNode.alpha = alpha }
    }

    private func setActivePads(_ active: [Int]?, animated: Bool) {
        for p in pads { p.setActive(active?.contains(p.index) ?? true, animated: animated) }
    }

    private func showWelcome() {
        cardNode.removeAllChildren()
        overlay.removeAllChildren()
        strip.removeAllChildren()
        setRing(alpha: 1, animated: false)
        setActivePads(nil, animated: false)
        setBanner("3 ROUNDS · HIGHEST SCORE WINS")
        header.alpha = 1
        strip.alpha = 0
        setCenter("BEAT PADS", size: 13, color: Theme.P.text, sub: "LISTEN · PLAY BACK")
        startShimmer()
    }

    /// Calm idle motion on the welcome ring: one pad glows softly at a time, around the ring.
    private func startShimmer() {
        ringNode.removeAction(forKey: "shimmer")
        guard !reduceMotion else { return }
        var k = 0
        ringNode.run(.repeatForever(.sequence([.wait(forDuration: 0.9), .run { [weak self] in
            guard let self, self.mode == .idle else { return }
            self.pads[k % R.padCount].shimmer()
            k += 1
        }])), withKey: "shimmer")
    }

    // MARK: Intro

    private func cancelIntro() {
        introID += 1
        introClock.removeAllActions()
        introClock.speed = 1
        introFast = false
        overlay.removeAllChildren()
    }

    /// Resets the stage for a round of `s.step`: pads in play, banner, strip, center.
    private func prepareRound(_ s: R.State) {
        let seat = R.seatFor(step: s.step), round = R.roundFor(step: s.step)
        let p = R.pattern(seed: s.seed, seat: seat, round: round)
        pattern = p
        roundState = s
        taps = []
        lastTapOnPad = Array(repeating: nil, count: R.padCount)
        noteMark = Array(repeating: 0, count: p.count)
        missPopped = Array(repeating: false, count: p.count)
        passedNotes = 0
        dotColors = Array(repeating: nil, count: p.count)
        listenDots = 0
        pendingMove = nil
        ringNode.removeAction(forKey: "shimmer")
        if !cardNode.children.isEmpty {
            cardNode.removeAllActions()
            cardNode.run(.sequence([.group([.fadeOut(withDuration: 0.25), .scale(to: 0.97, duration: 0.25)]),
                                    .run { [weak self] in self?.cardNode.removeAllChildren() },
                                    .fadeIn(withDuration: 0), .scale(to: 1, duration: 0)]))
        }
        setActivePads(p.active, animated: true)
        buildStrip(p)
        strip.alpha = 1
        header.removeAllActions()
        header.alpha = 1
        setBanner("ROUND \(round + 1)  ·  \(p.bpm) BPM")
        setCenter("")
    }

    private func startIntro(_ s: R.State) {
        cancelIntro()
        stopTimeline()
        mode = .intro
        liveStep = s.step
        let id = introID, round = R.roundFor(step: s.step)
        prepareRound(s)
        setRing(alpha: 0.16, animated: true)
        updateHint()
        let beat = justRevealed
        justRevealed = false
        introClock.run(.wait(forDuration: 0.35)) { [weak self] in
            guard let self, self.introID == id else { return }
            if beat {
                self.introWord("YOUR TURN", color: Theme.P.text)
                self.introClock.run(.wait(forDuration: 0.85)) { [weak self] in self?.introTitle(s, round: round, id: id) }
            } else {
                self.introTitle(s, round: round, id: id)
            }
        }
    }

    private func introTitle(_ s: R.State, round: Int, id: Int) {
        guard introID == id, mode == .intro else { return }
        let feel = ["QUARTER NOTES", "EIGHTHS + RESTS", "OFFBEATS + REPEATS"][round]
        var lines = ["\(R.noteCounts[round]) NOTES  ·  \(R.bpm[round]) BPM  ·  \(feel)", "Listen once, then play it back in time"]
        var colors = [Theme.P.textDim, Theme.P.text]
        let other = 1 - R.seatFor(step: s.step)
        if let t = R.roundScore(s, seat: other, round: round) {
            lines.append("\(name(other)): \(t) points")
            colors.append(color(for: other))
        } else if round > 0 {
            lines.append("Your total so far: \(R.total(s, seat: R.seatFor(step: s.step)))")
            colors.append(Theme.P.textDim)
        }
        introWord("ROUND \(round + 1)", color: Art.amberText, sub: lines, subColors: colors)
        haptic(.medium)
        #if DEBUG
        if demoHoldTitle { return }
        #endif
        introClock.run(.wait(forDuration: 2.0)) { [weak self] in
            guard let self, self.introID == id, self.mode == .intro else { return }
            self.beginListen(s, lead: 0.5)
        }
    }

    /// A big word over the (dimmed) ring, with optional lines under it.
    private func introWord(_ text: String, color: UIColor, sub: [String] = [], subColors: [UIColor] = []) {
        overlay.removeAllChildren()
        let size: CGFloat = min(44, ringRadius * 0.36)
        let lift: CGFloat = sub.isEmpty ? 0 : CGFloat(sub.count) * 13
        let w = Art.label(Art.text(text, size, .heavy, color: color))
        w.position = CGPoint(x: 0, y: lift)
        overlay.addChild(w)
        if !reduceMotion {
            w.setScale(0.6)
            w.alpha = 0
            w.run(.group([.fadeIn(withDuration: 0.15), Motion.springScale(to: 1, duration: 0.5, damping: 0.6)]))
        }
        for (i, t) in sub.enumerated() {
            let caps = t == t.uppercased()
            let l = Art.label(caps ? Art.text(t, 11, .bold, color: subColors[i], kern: 1.4)
                                   : Art.text(t, 15, .semibold, color: subColors[i]))
            l.position = CGPoint(x: 0, y: lift - size * 0.62 - 20 - CGFloat(i) * 25)
            overlay.addChild(l)
            if !reduceMotion {
                l.alpha = 0
                l.run(.sequence([.wait(forDuration: 0.12 + Double(i) * 0.08), .fadeIn(withDuration: 0.25)]))
            }
        }
    }

    // MARK: Round timeline

    /// LISTEN starts: the round is committed from here (saved locally; reopening can't replay the pattern).
    private func beginListen(_ s: R.State, lead: TimeInterval, t0: TimeInterval? = nil) {
        guard let p = pattern else { return }
        overlay.removeAllChildren()
        introClock.speed = 1
        setRing(alpha: 1, animated: true)
        mode = .listen
        liveStep = s.step
        persist()
        setBanner("ROUND \(R.roundFor(step: s.step) + 1)  ·  LISTEN", color: Theme.P.text, pop: true)
        setCenter("LISTEN", sub: "\(p.count) NOTES")
        updateHint()
        let beat = 60.0 / Double(p.bpm)
        let start = t0 ?? (ProcessInfo.processInfo.systemUptime + lead + 2 * beat)
        makeTimeline(p, t0: start)
        showBeatDots(true)
        scheduleAudio(after: ProcessInfo.processInfo.systemUptime + 0.02)
        #if DEBUG
        // `-beatPadsAutoTap YES`: the stage plays its own round (bot taps fed through the real tap path + submit).
        if demoTaps.isEmpty, UserDefaults.standard.bool(forKey: "beatPadsAutoTap") {
            var rng = SeededRandom(seed: s.seed, stream: 0xA070 &+ UInt64(s.step))
            let bot = R.botMove(for: R.seatFor(step: s.step), in: s, rng: &rng).t
            demoTaps = stride(from: 0, to: bot.count - 1, by: 2).map { (bot[$0], bot[$0 + 1]) }
            demoTapIndex = 0
        }
        #endif
    }

    private func makeTimeline(_ p: R.Pattern, t0: TimeInterval) {
        let lastTick = p.ticks.last ?? 0
        let listenEndBeat = (lastTick + 1) / 2
        let countBeat = listenEndBeat + 2
        let tl = Timeline(t0: t0, bpm: p.bpm, countBeat: countBeat, playBeat: countBeat + 4, lastMs: p.lastMs)
        var ev: [Event] = []
        for b in -2..<countBeat { ev.append(Event(time: tl.at(beat: b), kind: .beat(b))) }
        for k in 0..<4 { ev.append(Event(time: tl.at(beat: countBeat + k), kind: .countIn(k))) }
        let playBeats = (p.lastMs * p.bpm + 59_999) / 60_000 + 1
        for b in 0...playBeats { ev.append(Event(time: tl.at(beat: tl.playBeat + b), kind: .playBeat(b))) }
        for (i, ms) in p.times.enumerated() { ev.append(Event(time: t0 + Double(ms) / 1000, kind: .listenNote(i))) }
        ev.append(Event(time: t0 + Double(p.lastMs) / 1000 + 0.5, kind: .listenDone))
        ev.append(Event(time: tl.playStart, kind: .go))
        ev.append(Event(time: tl.end, kind: .end))
        events = ev.enumerated().sorted { $0.element.time != $1.element.time ? $0.element.time < $1.element.time : $0.offset < $1.offset }
            .map(\.element)
        eventIndex = 0
        timeline = tl
    }

    /// Hands every sound still ahead (after `from`) to the audio clock.
    private func scheduleAudio(after from: TimeInterval) {
        guard let p = pattern else { return }
        for e in events where e.time > from {
            switch e.kind {
            case .beat: audio.schedule(.tick, at: e.time)
            case .countIn(let k): audio.schedule(.click(accent: k == 0), at: e.time)
            case .playBeat: audio.schedule(.tick, at: e.time)
            case .listenNote(let i): audio.schedule(.pad(p.pads[i]), at: e.time)
            default: break
            }
        }
    }

    private func rescheduleAudio() {
        guard timeline != nil, [.listen, .countIn, .play].contains(mode) else { return }
        scheduleAudio(after: ProcessInfo.processInfo.systemUptime + 0.03)
    }

    private func stopTimeline() {
        if timeline != nil {
            audio.cancelScheduled()
            showBeatDots(false)
        }
        timeline = nil
        events = []
        eventIndex = 0
        demoTaps = []
        playhead.alpha = 0
    }

    override func update(_ currentTime: TimeInterval) {
        guard let tl = timeline, !demoFrozen else { return }
        let now = ProcessInfo.processInfo.systemUptime
        while eventIndex < events.count, events[eventIndex].time <= now + 0.006 {
            let e = events[eventIndex]
            eventIndex += 1
            fire(e, stale: now - e.time > 0.2)
            if timeline == nil { return }
        }
        guard let p = pattern else { return }
        switch mode {
        case .listen:
            let ms = Int((now - tl.t0) * 1000)
            playhead.alpha = ms >= -80 && ms <= p.lastMs + 400 ? 0.85 : 0
            playhead.position = CGPoint(x: stripX(min(max(ms, 0), p.lastMs + 300)), y: 0)
        case .countIn, .play:
            let ms = Int((now - tl.playStart) * 1000)
            playhead.alpha = mode == .play || ms > -900 ? 0.85 : 0
            playhead.position = CGPoint(x: min(stripWidth / 2, stripX(max(ms, 0))), y: 0)
            #if DEBUG
            feedDemoTaps(now, tl)
            #endif
            checkMissedNotes(now, tl, p)
        default:
            break
        }
    }

    private func fire(_ e: Event, stale: Bool) {
        guard let p = pattern else { return }
        switch e.kind {
        case .beat(let b):
            if !stale {
                pulse(strong: false)
                beatBead(b, accent: false)
            }
            if b == -2, mode == .listen { setCenter("LISTEN", sub: "\(p.count) NOTES") }
        case .listenNote(let i):
            guard mode == .listen else { return }
            if !stale {
                pads[p.pads[i]].light()
                hapticSelection()
            }
            showDot(i, color: Art.padColor(p.pads[i]), animated: !stale)
        case .listenDone:
            guard mode == .listen else { return }
            setCenter("YOUR TURN", color: Theme.P.text, sub: "GET READY", pop: !stale)
            setBanner("ROUND \(p.round + 1)  ·  YOUR TURN", color: Art.amberText, pop: !stale)
            clearDots()
            if !stale { haptic(.medium) }
        case .countIn(let k):
            guard mode == .listen || mode == .countIn else { return }
            mode = .countIn
            if k == 0 { updateHint() }
            setCenter("\(4 - k)", size: min(46, centerD * 0.42), color: k == 0 ? Art.amberText : Theme.P.text, pop: !stale)
            if !stale {
                pulse(strong: true)
                beatBead(k, accent: true)
                haptic(k == 0 ? .medium : .light)
            }
        case .go:
            guard mode == .countIn || mode == .listen else { return }
            mode = .play
            setCenter("GO", size: min(40, centerD * 0.36), color: Art.great, pop: !stale)
            setBanner("ROUND \(p.round + 1)  ·  PLAY", color: Art.greatText)
            updateHint()
        case .playBeat(let b):
            if !stale {
                pulse(strong: false)
                beatBead(b, accent: false)
            }
            if b == 1, mode == .play { setCenter("PLAY", sub: "\(p.count) NOTES") }
        case .end:
            finishRound()
        }
    }

    // MARK: Taps

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isInputEnabled else { return }
        switch mode {
        case .intro:
            guard !introFast else { return }
            introFast = true
            introClock.speed = 3
            hapticSelection()
            updateHint()
        case .countIn, .play:
            for t in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
                guard let pad = padAt(t.location(in: self)) else { continue }
                registerTap(pad: pad, at: t.timestamp)
            }
        default:
            break
        }
    }

    /// The pad under a point (nearest center, generous radius); nil = between pads / a pad not in play.
    private func padAt(_ point: CGPoint) -> Int? {
        let p = CGPoint(x: point.x - ringCenter.x, y: point.y - ringCenter.y)
        var best: (Int, CGFloat)?
        for pad in pads where pad.isActive {
            let dx = p.x - pad.position.x, dy = p.y - pad.position.y
            let d = (dx * dx + dy * dy).squareRoot()
            if d <= padSize * 0.64, d < (best?.1 ?? .greatestFiniteMagnitude) { best = (pad.index, d) }
        }
        return best?.0
    }

    /// One tap at `uptime` (the touch's own timestamp): recorded (ms from the player's downbeat), sounded, judged live.
    private func registerTap(pad: Int, at uptime: TimeInterval) {
        guard let tl = timeline, let p = pattern, p.active.contains(pad), mode == .countIn || mode == .play else { return }
        let raw = Int(((uptime - tl.playStart) * 1000).rounded())
        guard raw >= -R.windowMs else {
            // Still counting in: a soft press, nothing recorded.
            pads[pad].press(soft: true)
            return
        }
        guard raw <= p.lastMs + R.tailMs, taps.count < p.maxTaps * 2 else { return }
        if let prev = lastTapOnPad[pad], raw < prev + R.minSamePadGapMs { return }
        let ms = max(raw, taps.last ?? raw)
        taps += [pad, ms]
        lastTapOnPad[pad] = ms
        persist()
        audio.play(.pad(pad))
        haptic(.light)
        pads[pad].press(soft: false)
        let now = Int(((ProcessInfo.processInfo.systemUptime - tl.playStart) * 1000).rounded())
        refreshJudgements(nowMs: max(now, ms), tap: taps.count / 2 - 1, pad: pad)
    }

    /// Notes whose window passed: re-judge (they turn rose, a faint MISS on the pad that was due).
    private func checkMissedNotes(_ now: TimeInterval, _ tl: Timeline, _ p: R.Pattern) {
        let ms = Int((now - tl.playStart) * 1000)
        let passed = p.times.reduce(0) { $0 + ($1 + R.windowMs + Self.missGraceMs < ms ? 1 : 0) }
        guard passed != passedNotes else { return }
        passedNotes = passed
        refreshJudgements(nowMs: ms)
    }

    /// The live judgement IS the rules' scoring: the optimal alignment of the taps so far (`R.align`), so the pops and
    /// the strip always agree with the round card. A later tap may re-assign an earlier one (round 3's quick same-pad
    /// pairs: a late first tap first reads as an early second note, then the real second tap moves it back) and the
    /// strip dots follow. `tap` = the tap just played: pops its note's word, or MISS if it matched nothing (an extra
    /// tap or a wrong pad, −5). Notes whose window passed unmatched turn rose with a faint MISS on the pad that was due.
    private func refreshJudgements(nowMs: Int, tap: Int? = nil, pad: Int? = nil, popMisses: Bool = true) {
        guard let p = pattern, noteMark.count == p.count, missPopped.count == p.count else { return }
        let a = R.align(taps, pattern: p)
        for i in 0..<p.count {
            let mark: Int
            if a.tapOfNote[i] >= 0 {
                mark = a.points[i] >= 70 ? 1 : (a.points[i] > 0 ? 2 : 3)
            } else {
                mark = nowMs > p.times[i] + R.windowMs + Self.missGraceMs ? 4 : 0
            }
            guard mark != noteMark[i] else { continue }
            noteMark[i] = mark
            if mark == 0 { hideDot(i); continue }
            showDot(i, color: mark == 4 ? Art.miss : Art.accuracy(a.points[i]), animated: true)
            if mark == 4, popMisses, !missPopped[i] {
                missPopped[i] = true
                popJudgement(.miss, at: p.pads[i], faint: true)
            }
        }
        if let tap, let pad {
            if let i = a.tapOfNote.firstIndex(of: tap) {
                popJudgement(R.judgement(offset: a.offsets[i]), at: pad)
            } else {
                popJudgement(.miss, at: pad)
            }
        }
    }

    /// A judgement chip over (bottom row: under) the pad: the word in its color on a small capsule (dark glass by
    /// dusk, white by day) with a tint + hairline in the same color. Springs in, rises a little, fades. PERFECT pops
    /// a touch bigger. A newer pop on the same pad replaces the old one at once (quick repeats never stack).
    private func popJudgement(_ j: R.Judgement, at pad: Int, faint: Bool = false) {
        guard pads.indices.contains(pad) else { return }
        if let old = padPops[pad] {
            old.removeAllActions()
            old.run(.sequence([.fadeOut(withDuration: 0.08), .removeFromParent()]))
        }
        let c = Art.judgementColor(j)
        let attr = Art.text(j.word.uppercased(), 11, .heavy, color: c, kern: 1.3)
        let size = CGSize(width: ceil(attr.size().width) + 20, height: 22)
        let chip = SKNode()
        let base = SKSpriteNode(texture: Art.chip(size), size: size)
        base.color = Theme.pick(UIColor(hex: 0x15132F), .white)
        base.colorBlendFactor = 1
        base.alpha = Theme.isDay ? 0.94 : 0.86
        chip.addChild(base)
        let tint = SKSpriteNode(texture: Art.chip(size), size: size)
        tint.color = c
        tint.colorBlendFactor = 1
        tint.alpha = Theme.isDay ? 0.12 : 0.18
        tint.zPosition = 1
        chip.addChild(tint)
        let rim = SKSpriteNode(texture: Art.chipRim(size), size: size)
        rim.color = c
        rim.colorBlendFactor = 1
        rim.alpha = 0.55
        rim.zPosition = 2
        chip.addChild(rim)
        let l = Art.label(attr)
        l.position = CGPoint(x: 0, y: 0.5)
        l.zPosition = 3
        chip.addChild(l)
        let p = pads[pad].position
        let up: CGFloat = p.y >= -1 ? 1 : -1
        chip.position = CGPoint(x: ringCenter.x + p.x, y: ringCenter.y + p.y + up * (padSize * 0.5 + 14))
        chip.zPosition = 4
        chip.alpha = faint ? 0.6 : 1
        fx.addChild(chip)
        padPops[pad] = chip
        let hold: TimeInterval = j == .perfect ? 0.5 : 0.42
        if reduceMotion {
            chip.run(.sequence([.wait(forDuration: hold + 0.1), .fadeOut(withDuration: 0.2), .removeFromParent()]))
        } else {
            chip.setScale(j == .perfect ? 0.55 : 0.75)
            chip.run(.sequence([.group([Motion.springScale(to: j == .perfect ? 1.06 : 1, duration: 0.38, damping: 0.55),
                                        .moveBy(x: 0, y: 8, duration: 0.5)]),
                                .wait(forDuration: hold - 0.3),
                                .group([.fadeOut(withDuration: 0.22), .moveBy(x: 0, y: 4, duration: 0.22)]),
                                .removeFromParent()]))
        }
    }

    private func finishRound() {
        guard let step = liveStep, let p = pattern else { return }
        refreshJudgements(nowMs: p.lastMs + 10_000, popMisses: false)
        stopTimeline()
        mode = .done
        updateHint()
        persist()
        // Valid by construction (the tap path enforces every rule); the sanitizer is a safety net: an illegal move
        // would be dropped by the host and leave the round hanging.
        let move = roundState.map { Self.interruptedMove($0, taps) } ?? R.Move(r: step, t: taps)
        setCenter("")
        #if DEBUG
        if demoLocal, let s = roundState {
            let seat = R.seatFor(step: s.step)
            let after = R.apply(move, by: seat, to: s)
            animate(move, by: seat, from: s, to: after, isReplay: false) {}
            return
        }
        #endif
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "beatPadsAutoTap") {
            print("BEATPADS: round done step=\(step) taps=\(taps.count / 2) inputEnabled=\(isInputEnabled)")
        }
        #endif
        deliver(move)
    }

    /// Hands a finished round to the host now, or as soon as input is back (Messages collapsed meanwhile).
    private func deliver(_ move: R.Move) {
        if isInputEnabled { submit(move) } else { pendingMove = move }
    }

    // MARK: Animate

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        let round = R.roundFor(step: move.r)
        guard let score = R.roundScore(after, seat: seat, round: round) else { show(after); completion(); return }
        if seat == localSeat { BeatPadsRoundStore.clear(Self.key(before, move.r)) }
        let own = !isReplay && liveStep == move.r && (mode == .done || mode == .interrupted)
        cancelIntro()
        stopTimeline()
        liveStep = nil
        pendingMove = nil
        mode = .card
        justRevealed = !own && seat != localSeat && after.result == nil
        updateHint()
        if own, score >= 70 { audio.play(.chime) }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "beatPadsAutoTap") {
            print("BEATPADS: animate step=\(move.r) seat=\(seat) own=\(own) score=\(score) replay=\(isReplay)")
        }
        #endif
        showRoundCard(after, seat: seat, round: round, animated: true, reveal: !own) { [weak self] in
            guard let self else { completion(); return }
            guard after.result != nil else { completion(); return }
            self.run(.wait(forDuration: 1.0)) { [weak self] in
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
        let bg = SKSpriteNode(texture: Art.card(CGSize(width: width, height: height)))
        bg.size = CGSize(width: width, height: height)
        cardNode.addChild(bg)
        overlay.removeAllChildren()
        header.removeAllActions()
        header.alpha = 0
        setRing(alpha: 0.1, animated: true)
        setCenter("")
    }

    @discardableResult
    private func cardLabel(_ attr: NSAttributedString, x: CGFloat, y: CGFloat,
                           align: SKLabelHorizontalAlignmentMode = .center, parent: SKNode? = nil) -> SKLabelNode {
        let l = Art.label(attr, align: align)
        l.position = CGPoint(x: x, y: y)
        l.zPosition = 2
        (parent ?? cardNode).addChild(l)
        return l
    }

    /// A note's accuracy dot (mint / gold / rose) with its pad's shape in white.
    private func noteDot(points: Int, pad: Int, size d: CGFloat) -> SKNode {
        let n = SKNode()
        let disc = SKSpriteNode(texture: Art.disc(d * 2), size: CGSize(width: d, height: d))
        disc.color = Art.accuracy(points)
        disc.colorBlendFactor = 1
        n.addChild(disc)
        let g = SKSpriteNode(texture: Art.shape(pad, size: d), size: CGSize(width: d * 0.52, height: d * 0.52))
        g.color = .white
        g.colorBlendFactor = 1
        g.alpha = points > 0 ? 0.95 : 0.75
        g.zPosition = 1
        n.addChild(g)
        return n
    }

    /// A round's card: score (counts up), one accuracy dot per note, the judgement counts, extra taps, totals.
    /// `reveal` = a friend's recap (<= 2.5 s).
    private func showRoundCard(_ s: R.State, seat: Seat, round: Int, animated: Bool, reveal: Bool,
                               completion: (() -> Void)? = nil) {
        guard let score = R.roundScore(s, seat: seat, round: round) else { cardNode.removeAllChildren(); completion?(); return }
        let a = playArea
        let cw = min(a.width - 28, 360)
        let extras = s.extras[seat][round]
        let ch: CGFloat = extras > 0 ? 268 : 248
        addCardBackground(width: cw, height: ch)
        let top = ch / 2, left = -cw / 2, right = cw / 2
        let text = Theme.P.text, dim = Theme.P.textDim
        let who = seat == localSeat ? "YOU" : name(seat).uppercased()
        cardLabel(Art.text("ROUND \(round + 1)  ·  \(who)", 12, .bold, color: color(for: seat), kern: 1.6), x: 0, y: top - 26)
        let big = cardLabel(Art.text("\(animated ? 0 : score)", 50, .heavy, color: Art.amberText, mono: true), x: 0, y: top - 70)
        cardLabel(Art.text("POINTS  ·  \(R.bpm[round]) BPM", 11, .bold, color: dim, kern: 1.4), x: 0, y: top - 104)
        // Dots, one per note.
        let p = R.pattern(seed: s.seed, seat: seat, round: round)
        let pts = s.points[seat][round], offs = s.offsets[seat][round]
        let n = pts.count
        let d = min(26, (cw - 36) / CGFloat(max(n, 1)) - 4)
        let gap = d + 4
        var dots: [SKNode] = []
        for i in 0..<n {
            let dot = noteDot(points: pts[i], pad: p.pads.indices.contains(i) ? p.pads[i] : 0, size: d)
            dot.position = CGPoint(x: (CGFloat(i) - CGFloat(n - 1) / 2) * gap, y: top - 140)
            dot.zPosition = 2
            cardNode.addChild(dot)
            dots.append(dot)
        }
        // Judgement counts.
        var counts: [R.Judgement: Int] = [:]
        for i in 0..<n { counts[pts[i] > 0 || offs[i] != R.missed ? R.judgement(offset: offs[i]) : .miss, default: 0] += 1 }
        let order: [R.Judgement] = [.perfect, .great, .early, .late, .miss]
        let line = NSMutableAttributedString()
        for j in order {
            guard let c = counts[j], c > 0 else { continue }
            if line.length > 0 { line.append(Art.text("  ·  ", 13, .semibold, color: Theme.P.textFaint)) }
            line.append(Art.text("\(c) ", 13, .heavy, color: Art.judgementColor(j), mono: true))
            line.append(Art.text(j.word, 13, .semibold, color: dim))
        }
        let countsLabel = cardLabel(line, x: 0, y: top - 172)
        if line.size().width > cw - 24 { countsLabel.setScale((cw - 24) / line.size().width) }
        if extras > 0 {
            cardLabel(Art.text("\(extras) extra tap\(extras == 1 ? "" : "s")  ·  −\(extras * R.extraPenalty)", 13, .semibold,
                               color: Art.miss), x: 0, y: top - 194)
        }
        // Footer: hairline, match total, the other player's score for this round.
        let fy = -ch / 2 + 30
        let hair = SKSpriteNode(color: Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.08)),
                                size: CGSize(width: cw - 36, height: 1))
        hair.position = CGPoint(x: 0, y: -ch / 2 + 58)
        hair.zPosition = 1
        cardNode.addChild(hair)
        cardLabel(Art.text("MATCH TOTAL", 11, .bold, color: dim, kern: 1.4), x: left + 20, y: fy + 9, align: .left)
        cardLabel(Art.text("\(R.total(s, seat: seat))", 17, .heavy, color: text, mono: true), x: left + 20, y: fy - 10, align: .left)
        let other = 1 - seat
        if let os = R.roundScore(s, seat: other, round: round) {
            let on = other == localSeat ? "YOU" : name(other).uppercased()
            cardLabel(Art.text("\(on) · R\(round + 1)", 11, .bold, color: color(for: other), kern: 1.4), x: right - 20, y: fy + 9, align: .right)
            cardLabel(Art.text("\(os)", 17, .heavy, color: text, mono: true), x: right - 20, y: fy - 10, align: .right)
        } else {
            cardLabel(Art.text("HIGHEST TOTAL WINS", 11, .bold, color: Theme.P.textFaint, kern: 1.4), x: right - 20, y: fy, align: .right)
        }
        guard animated else { completion?(); return }
        cardNode.alpha = 0
        cardNode.setScale(0.96)
        cardNode.run(.group([.fadeIn(withDuration: 0.25), Motion.springScale(to: 1, duration: 0.5, damping: 0.75)]))
        let step = reveal ? 0.06 : 0.07
        for (i, dot) in dots.enumerated() {
            dot.alpha = 0
            dot.setScale(0.5)
            dot.run(.sequence([.wait(forDuration: 0.15 + step * Double(i)),
                               .group([.fadeIn(withDuration: 0.15), Motion.springScale(to: 1, duration: 0.35, damping: 0.55)])]))
        }
        let countAt = 0.2
        let countFor = 0.15 + step * Double(n)
        big.run(.sequence([
            .wait(forDuration: countAt),
            Motion.count(from: 0, to: Double(score), duration: countFor) { [weak big] v in
                big?.attributedText = Art.text("\(Int(v))", 50, .heavy, color: Art.amberText, mono: true)
            },
            .run { [weak self, weak big] in
                big?.attributedText = Art.text("\(score)", 50, .heavy, color: Art.amberText, mono: true)
                if let big, let self, !self.reduceMotion {
                    big.run(.sequence([.scale(to: 1.12, duration: 0.1), Motion.springScale(to: 1, duration: 0.4, damping: 0.55)]))
                }
                self?.haptic(.medium)
            },
        ]))
        // The completion runs on the scene (a relayout may rebuild the card; `animate` must still complete).
        pendingCard = (s, seat, round)
        removeAction(forKey: "cardDone")
        run(.sequence([.wait(forDuration: countAt + countFor + (reveal ? 0.7 : 0.6)), .run { [weak self] in
            self?.pendingCard = nil
            completion?()
        }]), withKey: "cardDone")
    }

    // MARK: Interrupted round

    private var interruptedTaps: [Int] = []

    private func interrupt(_ s: R.State, _ stored: [Int]) {
        #if DEBUG
        print("BEATPADS: interrupted step=\(s.step) stored taps=\(stored.count / 2)")
        #endif
        cancelIntro()
        stopTimeline()
        mode = .interrupted
        liveStep = s.step
        interruptedTaps = stored
        showInterruptedCard()
        updateHint()
        hapticNotify(.warning)
        let move = Self.interruptedMove(s, stored)
        run(.sequence([.wait(forDuration: 2.2), .run { [weak self] in
            guard let self, self.mode == .interrupted, self.shownState?.step == s.step else { return }
            self.mode = .done
            self.deliver(move)
        }]), withKey: "interrupt")
    }

    private func showInterruptedCard() {
        let cw = min(playArea.width - 28, 360), ch: CGFloat = 170
        addCardBackground(width: cw, height: ch)
        let n = interruptedTaps.count / 2
        cardLabel(Art.text("ROUND INTERRUPTED", 22, .heavy, color: Art.miss), x: 0, y: 40)
        cardLabel(Art.text("Started, then closed: no fresh round.", 15, .semibold, color: Theme.P.text), x: 0, y: -2)
        cardLabel(Art.text(n == 0 ? "No taps were played · every note is a miss" : "\(n) tap\(n == 1 ? "" : "s") count · the rest are misses",
                           13, .semibold, color: Theme.P.textDim), x: 0, y: -30)
    }

    /// The stored taps as a valid Move (taps that don't fit are dropped; never an invalid move).
    static func interruptedMove(_ s: R.State, _ stored: [Int]) -> R.Move {
        let seat = R.seatFor(step: s.step)
        let p = R.pattern(seed: s.seed, seat: seat, round: R.roundFor(step: s.step))
        var kept: [Int] = []
        var k = 0
        while k + 1 < stored.count {
            let next = kept + [stored[k], stored[k + 1]]
            if R.check(next, pattern: p) == nil { kept = next }
            k += 2
        }
        let m = R.Move(r: s.step, t: kept)
        return R.validate(m, by: seat, in: s) == .ok ? m : R.Move(r: s.step, t: [])
    }

    // MARK: Final table

    private func showFinal(_ s: R.State, animated: Bool) {
        cancelIntro()
        stopTimeline()
        mode = .final
        liveStep = nil
        updateHint()
        let a = playArea
        let cw = min(a.width - 28, 360)
        let rh = min(44, max(32, (cardTop - cardBottom - 112) / 5))
        let ch = 48 + rh * 5 + 52
        addCardBackground(width: cw, height: ch)
        let top = ch / 2, left = -cw / 2
        let text = Theme.P.text, dim = Theme.P.textDim
        let totals = [R.total(s, seat: 0), R.total(s, seat: 1)]
        let winner: Seat? = totals[0] == totals[1] ? nil : (totals[0] > totals[1] ? 0 : 1)
        let cols: [CGFloat] = [cw * 0.06, cw * 0.33]
        cardLabel(Art.text("GAME OVER", 13, .heavy, color: Art.amberText, kern: 2), x: 0, y: top - 26)
        let rowY = { (i: Int) -> CGFloat in top - 46 - rh * (CGFloat(i) + 0.5) }
        if let w = winner {
            let hs = CGSize(width: cw * 0.26, height: rh * 5 - 6)
            let hl = SKSpriteNode(texture: Art.roundedRect(hs, radius: 16), size: hs)
            hl.color = color(for: w)
            hl.colorBlendFactor = 1
            hl.alpha = Theme.isDay ? 0.16 : 0.2
            hl.zPosition = 1
            hl.position = CGPoint(x: cols[w], y: (rowY(0) + rowY(4)) / 2)
            cardNode.addChild(hl)
        }
        for seat in 0..<2 {
            let n = seat == localSeat ? "You" : name(seat)
            cardLabel(Art.text(n, 15, .bold, color: color(for: seat)), x: cols[seat], y: rowY(0))
        }
        let titles = ["ROUND 1", "ROUND 2", "ROUND 3", "TOTAL"]
        var totalLabels: [SKLabelNode] = []
        for (r, title) in titles.enumerated() {
            let y = rowY(r + 1)
            cardLabel(Art.text(title, 11, .bold, color: dim, kern: 1.4), x: left + 22, y: y, align: .left)
            let v = (0..<2).map { r < 3 ? R.roundScore(s, seat: $0, round: r) ?? 0 : totals[$0] }
            for seat in 0..<2 {
                let best = v[seat] > v[1 - seat]
                let isTotal = r == 3
                let c: UIColor = isTotal ? (winner == seat ? Art.amberText : text) : (best ? text : dim)
                let l = cardLabel(Art.text("\(v[seat])", isTotal ? 24 : 18, isTotal || best ? .heavy : .semibold, color: c, mono: true),
                                  x: cols[seat], y: y)
                if isTotal { totalLabels.append(l) }
            }
        }
        let verdict = winner.map { ($0 == localSeat ? "YOU WIN" : "\(name($0).uppercased()) WINS") + "  ·  HIGHEST SCORE" }
            ?? "DRAW  ·  SAME SCORE"
        cardLabel(Art.text(verdict, 12, .heavy, color: winner.map { color(for: $0) } ?? Art.amberText, kern: 1.6), x: 0, y: -ch / 2 + 26)
        guard animated else { return }
        cardNode.alpha = 0
        cardNode.setScale(0.96)
        cardNode.run(.group([.fadeIn(withDuration: 0.3), Motion.springScale(to: 1, duration: 0.55, damping: 0.75)]))
        if let w = winner, totalLabels.indices.contains(w) {
            let p = CGPoint(x: cardNode.position.x + cols[w], y: cardNode.position.y + rowY(4))
            run(.wait(forDuration: 0.35)) { [weak self] in
                guard let self else { return }
                Motion.burst(at: p, in: self.fx, colors: [Art.amber, self.color(for: w), Art.padColor(4)], count: 26,
                             radius: 60, dotSize: 3, zPosition: 0)
                let l = totalLabels[w]
                l.run(.sequence([.scale(to: 1.15, duration: 0.1), Motion.springScale(to: 1, duration: 0.4, damping: 0.55)]))
                self.hapticNotify(.success)
                if w == self.localSeat { self.audio.play(.chime) }
            }
        }
    }

    // MARK: Committed rounds (anti-redo)

    private static func key(_ s: R.State, _ step: Int) -> String { "\(s.seed.value).\(step)" }

    private func persist() {
        guard let s = roundState, let step = liveStep, s.step == step else { return }
        if demoNoStore { return }
        BeatPadsRoundStore.save(Self.key(s, step), taps)
    }

    // MARK: DEBUG demos (Lab screenshots)

    #if DEBUG
    private var demoDone = false
    private var demoTapIndex = 0

    private func feedDemoTaps(_ now: TimeInterval, _ tl: Timeline) {
        while demoTapIndex < demoTaps.count {
            let t = demoTaps[demoTapIndex]
            let at = tl.playStart + Double(t.ms) / 1000
            guard at <= now else { return }
            demoTapIndex += 1
            registerTap(pad: t.pad, at: at)
        }
    }

    private func runDemoIfNeeded() {
        guard !demoDone, let demo = UserDefaults.standard.string(forKey: "beatPadsDemo") else { return }
        demoDone = true
        let d = UserDefaults.standard
        let freeze = d.bool(forKey: "beatPadsFreeze")
        let demoRound = min(max(d.integer(forKey: "beatPadsRound"), 0), R.rounds - 1)
        run(.wait(forDuration: 0.6)) { [weak self] in
            guard let self, let s0 = self.shownState else { return }
            let me = self.localSeat ?? 0
            var rng = SeededRandom(seed: s0.seed, stream: 77)
            func advance(_ s: R.State, to step: Int) -> R.State {
                var s = s
                while s.step < step, s.result == nil {
                    let seat = R.seatFor(step: s.step)
                    s = R.apply(R.botMove(for: seat, in: s, rng: &rng), by: seat, to: s)
                }
                return s
            }
            /// Pauses the whole scene a moment after an event (holds a mid-animation frame for a screenshot).
            func hold(after t: TimeInterval) {
                guard freeze else { return }
                self.run(.wait(forDuration: max(0, t))) { [weak self] in
                    self?.demoFrozen = true
                    self?.isPaused = true
                }
            }
            self.demoNoStore = true
            let roundStep = demoRound * 2 + me
            switch demo {
            case "intro":
                self.demoHoldTitle = freeze
                self.startIntro(s0)
            case "listen", "countin", "play", "judge":
                let s = advance(s0, to: roundStep)
                self.cancelIntro()
                self.stopTimeline()
                self.demoLocal = true
                self.mode = .intro
                self.liveStep = s.step
                self.prepareRound(s)
                guard let p = self.pattern else { return }
                let now = ProcessInfo.processInfo.systemUptime
                let beat = 60.0 / Double(p.bpm)
                let countBeat = ((p.ticks.last ?? 0) + 1) / 2 + 2
                switch demo {
                case "listen":
                    self.beginListen(s, lead: 0.2)
                    let t0 = now + 0.2 + 2 * beat
                    let k = min(3, p.count - 1)
                    hold(after: t0 - now + Double(p.times[k]) / 1000 + 0.12)
                case "countin":
                    let t0 = now + 0.3 - Double(R.beatMs(countBeat + 1, bpm: p.bpm)) / 1000
                    self.beginListen(s, lead: 0, t0: t0)
                    hold(after: 0.42)
                default:
                    let t0 = now + 0.3 - Double(R.beatMs(countBeat, bpm: p.bpm)) / 1000
                    self.beginListen(s, lead: 0, t0: t0)
                    let bot = R.botMove(for: R.seatFor(step: s.step), in: s, rng: &rng).t
                    self.demoTaps = stride(from: 0, to: bot.count - 1, by: 2).map { (bot[$0], bot[$0 + 1]) }
                    self.demoTapIndex = 0
                    let playIn = 0.3 + 4 * beat
                    if demo == "judge" {
                        let k = min(2, self.demoTaps.count - 1)
                        hold(after: playIn + Double(self.demoTaps[max(k, 0)].ms) / 1000 + 0.1)
                    } else {
                        let k = Int(Double(p.count) * 0.7)
                        hold(after: playIn + Double(p.times[min(k, p.count - 1)]) / 1000 + 0.18)
                    }
                }
            case "summary":
                let s = advance(s0, to: roundStep)
                let seat = R.seatFor(step: s.step)
                let move = R.botMove(for: seat, in: s, rng: &rng)
                let after = R.apply(move, by: seat, to: s)
                self.cancelIntro()
                self.stopTimeline()
                self.mode = .card
                self.updateHint()
                self.showRoundCard(after, seat: seat, round: demoRound, animated: true, reveal: false)
            case "reveal":
                let friend = 1 - me
                let before = advance(s0, to: friend)
                let move = R.botMove(for: friend, in: before, rng: &rng)
                let after = R.apply(move, by: friend, to: before)
                self.shownState = after
                self.animate(move, by: friend, from: before, to: after, isReplay: true) { [weak self] in
                    guard let self, !freeze else { return }
                    self.mode = .card
                    self.enterReady()
                }
                hold(after: 1.6)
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

// MARK: - Pad

/// One pad: a soft glow, a socket disc (one soft shade) tinted with the pad's dark (Dusk) / pale (Daylight) color, and
/// the flat shape glyph with a flat lift shade below it. Lighting = a crisp spring + glow + an expanding ring.
final class BeatPadsPad: SKNode {
    let index: Int
    private(set) var size: CGFloat = 88
    private(set) var isActive = true
    private let glowNode = SKSpriteNode()
    private let socketNode = SKSpriteNode()
    private let rimNode = SKSpriteNode()
    private let liftNode = SKSpriteNode()
    private let shapeNode = SKSpriteNode()

    init(index: Int) {
        self.index = index
        super.init()
        for (z, n) in [glowNode, socketNode, rimNode, liftNode, shapeNode].enumerated() {
            n.colorBlendFactor = 1
            n.zPosition = CGFloat(z)
            addChild(n)
        }
        glowNode.alpha = 0
    }

    required init?(coder aDecoder: NSCoder) { nil }

    private var color: UIColor { BeatPadsArt.padColor(index) }
    /// The socket: the pad's color laid thinly over the dusk indigo (or over white by day) — a hint only, so the warm
    /// pads don't turn muddy brown; the color rim + glyph carry the identity. Much stronger when lit.
    private func socketColor(lit: Bool) -> UIColor {
        Theme.isDay ? Self.mix(.white, color, lit ? 0.4 : 0.13) : Self.mix(UIColor(hex: 0x221F47), color, lit ? 0.46 : 0.12)
    }
    private var rimAlpha: CGFloat { Theme.isDay ? 0.5 : 0.42 }

    static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
    }
    private func shapeColor(lit: Bool) -> UIColor {
        Theme.isDay ? (lit ? color.shade(-0.1) : color) : (lit ? color.shade(0.35) : color)
    }

    func layout(size d: CGFloat) {
        size = d
        glowNode.texture = BeatPadsArt.glow(128)
        glowNode.size = CGSize(width: d * 1.9, height: d * 1.9)
        glowNode.color = color
        socketNode.texture = BeatPadsArt.socket(d)
        socketNode.size = CGSize(width: d, height: d)
        socketNode.color = socketColor(lit: false)
        rimNode.texture = BeatPadsArt.ring(d, width: max(1.5, d * 0.018))
        rimNode.size = CGSize(width: d, height: d)
        rimNode.color = Theme.isDay ? color : color.shade(0.1)
        rimNode.alpha = rimAlpha
        let sd = (d * 0.5).rounded()
        liftNode.texture = BeatPadsArt.shape(index, size: sd)
        liftNode.size = CGSize(width: sd, height: sd)
        liftNode.color = Theme.isDay ? color.shade(-0.25) : color.shade(-0.55)
        liftNode.alpha = Theme.isDay ? 0.35 : 0.6
        liftNode.position = CGPoint(x: 0, y: -max(2, d * 0.03))
        shapeNode.texture = BeatPadsArt.shape(index, size: sd)
        shapeNode.size = CGSize(width: sd, height: sd)
        shapeNode.color = shapeColor(lit: false)
    }

    func setActive(_ on: Bool, animated: Bool) {
        isActive = on
        let a: CGFloat = on ? 1 : (Theme.isDay ? 0.3 : 0.22)
        removeAction(forKey: "active")
        if animated { run(.fadeAlpha(to: a, duration: 0.3), withKey: "active") } else { alpha = a }
    }

    /// The pad lights up (a pattern note or the player's tap).
    func light(hold: TimeInterval = 0.16, strong: Bool = true) {
        glowNode.removeAllActions()
        glowNode.alpha = strong ? 0.85 : 0.4
        glowNode.setScale(0.92)
        glowNode.run(.sequence([.wait(forDuration: hold), .group([.fadeOut(withDuration: 0.45), .scale(to: 1.04, duration: 0.45)])]))
        socketNode.removeAllActions()
        socketNode.color = socketColor(lit: true)
        socketNode.run(.sequence([.wait(forDuration: hold), .colorize(with: socketColor(lit: false), colorBlendFactor: 1, duration: 0.4)]))
        rimNode.removeAllActions()
        rimNode.alpha = 1
        rimNode.run(.sequence([.wait(forDuration: hold), .fadeAlpha(to: rimAlpha, duration: 0.4)]))
        shapeNode.removeAllActions()
        shapeNode.color = shapeColor(lit: true)
        shapeNode.run(.sequence([.wait(forDuration: hold), .colorize(with: shapeColor(lit: false), colorBlendFactor: 1, duration: 0.4)]))
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        for n in [shapeNode, liftNode] {
            n.setScale(1.16)
            n.run(Motion.springScale(to: 1, duration: 0.42, damping: 0.5))
        }
        guard strong else { return }
        let ring = SKSpriteNode(texture: BeatPadsArt.ring(128, width: 5), size: CGSize(width: size * 1.02, height: size * 1.02))
        ring.color = color
        ring.colorBlendFactor = 1
        ring.alpha = 0.75
        ring.zPosition = 5
        addChild(ring)
        ring.run(.sequence([.group([.scale(to: 1.3, duration: 0.5), .fadeOut(withDuration: 0.5)]), .removeFromParent()]))
    }

    /// The player's tap: a quick press-in + light (`soft` = a tap that isn't recorded, e.g. during the count-in).
    func press(soft: Bool) {
        if !UIAccessibility.isReduceMotionEnabled {
            removeAction(forKey: "press")
            setScale(0.94)
            run(Motion.springScale(to: 1, duration: 0.35, damping: 0.55), withKey: "press")
        }
        light(hold: soft ? 0.02 : 0.08, strong: !soft)
    }

    /// Idle: a soft glow breathes in and out.
    func shimmer() {
        guard glowNode.alpha < 0.05 else { return }
        glowNode.removeAllActions()
        glowNode.setScale(1)
        glowNode.run(.sequence([.fadeAlpha(to: 0.32, duration: 0.6), .fadeAlpha(to: 0, duration: 1.0)]))
    }
}

// MARK: - Anti-redo store

/// Taps of the round being played, saved from LISTEN on (UserDefaults, "seed.step" -> flat taps). Reopening a round
/// with a saved entry submits it (the rest of the notes = misses) instead of offering a fresh listen.
/// Entries go when that step's own move is animated, or after 7 days.
enum BeatPadsRoundStore {
    private static let key = "beatPads.liveRounds"

    static func load(_ id: String) -> [Int]? {
        guard let all = UserDefaults.standard.dictionary(forKey: key), let e = all[id] as? [String: Any],
              let t = e["t"] as? [Int] else { return nil }
        return t
    }

    static func save(_ id: String, _ taps: [Int]) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        let now = Date().timeIntervalSince1970
        all = all.filter { (($0.value as? [String: Any])?["at"] as? Double ?? 0) > now - 7 * 86_400 }
        all[id] = ["t": taps, "at": now] as [String: Any]
        UserDefaults.standard.set(all, forKey: key)
    }

    static func clear(_ id: String) {
        guard var all = UserDefaults.standard.dictionary(forKey: key), all[id] != nil else { return }
        all[id] = nil
        UserDefaults.standard.set(all, forKey: key)
    }
}
