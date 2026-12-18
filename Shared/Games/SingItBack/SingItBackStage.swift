import AVFoundation
import QuartzCore
import SpriteKit
import UIKit

/// Sing It Back: a little concert stage. The phrase (one syllable, "la la laaaa", then a looong glide) sits on a glass
/// lane as rounded syllable bubbles placed by pitch, the glide as a big swoosh with an arrow; the robot choir stands
/// on the stage floor below.
///
/// Own round (automatic intro ~0.4 s after the round becomes playable): ROUND n title -> the bubbles pop in -> LISTEN:
/// the robot choir sings it (bubbles bounce in time, a playhead sweeps) -> "Hear again" / "Sing it!" -> microphone
/// permission (a friendly card if denied, with "Skip round" = 0) -> 3 · 2 · 1 in REAL seconds (the mic is already
/// on) -> GO = note 1 is due (round committed, see `SingItBackRoundStore`) -> recording: playhead + live pitch line +
/// level meter, stops by itself `tailMs` after the phrase -> "Listening back..." (analysis off the main thread) ->
/// the take's features are the Move (`submit`), the recording is attached to the turn (`attachToTurn`) -> the result:
/// score count-up, Pitch / Rhythm / Sound bars, the GLIDE pill on the swoosh, a verdict, "Play mine back", confetti >= 90,
/// "Your recording goes to the chat for <friend>" (every sung round's turn carries its .m4a).
/// Friend's round (`animate` of the other seat): their bubbles, their sung line drawing in time while the round's
/// voice re-sings their contour, their score; "Their recording is in the chat — tap it to listen"; "Play their hum" /
/// "Your turn". Last move -> GAME OVER table.
///
/// DEBUG Lab flags: `-singItBackDemo phrase|demo|countin|recording|analysis|verdict|reveal|final`, `-singItBackFreeze YES`,
/// `-singItBackRound 1|2|3` (phrase / demo), `-singItBackVoice chipmunk|opera|bear|robot`.
final class SingItBackStage: GameStage<SingItBackRules> {
    typealias R = SingItBackRules

    private enum Mode { case idle, intro, demo, ready, asking, noMic, countIn, recording, analyzing, result, reveal, interrupted, final }
    private var mode: Mode = .idle

    /// A take on screen (own result or a friend's reveal).
    private struct Take {
        let step: Int
        let seat: Seat
        let phrase: SingItBackPhrase
        let move: R.Move
        let score: SingItBackScore.Result
        let after: R.State
        /// Own recording (nil for friends, bots, demos without audio).
        var file: URL?
        /// Demo: synthesized "recording" to play back instead of a file.
        var samples: (x: [Float], rate: Double)?
    }

    private typealias ButtonSpec = (title: String, primary: Bool, icon: String?, action: () -> Void)

    // Nodes
    private let background = SKSpriteNode()
    private let banner = SKSpriteNode()
    private let bannerLabel = SKLabelNode()
    private let caption = SKLabelNode()
    private var staff: SingItBackStaffNode?
    private let choir = SKNode()
    private var robots: [SKSpriteNode] = []
    private var mouths: [SKSpriteNode] = []
    private let titleNode = SKNode()
    private let micNode = SKNode()
    private let micLevel = SKShapeNode()
    private let nowWord = SKLabelNode()
    private let cardNode = SKNode()
    private let hint = SKLabelNode()
    private let fx = SKNode()
    private let table = SKNode()
    private let introClock = SKNode()
    private var buttons: [(node: SKSpriteNode, action: () -> Void)] = []

    // Layout
    private var staffRect = CGRect.zero
    private var bottomRect = CGRect.zero
    private var floorY: CGFloat = 0
    private var cardTop: CGFloat = 0
    private let cardHeight: CGFloat = 156

    // Audio
    private let audio = SingItBackAudio()
    private var recorder: SingItBackRecorder?
    /// Rendered demos per phrase: the PCM and the voice that actually sings it (the robot when speech failed).
    private var pcm: [String: Demo] = [:]
    private var rendering: Set<String> = []
    private struct Demo {
        let x: [Float]
        let rate: Double
        let preset: SingItBackSinger.Preset
    }
    /// Re-sung takes (the friend's hum), per step.
    private var hums: [Int: Demo] = [:]
    private var humWaiting: [Int: [(Demo?) -> Void]] = [:]
    private static let synthRate = 24000.0
    private static let renderQueue = DispatchQueue(label: "singitback.render", qos: .userInitiated)
    private var observers: [NSObjectProtocol] = []

    // Live round
    private var liveStep: Int?
    private var introID = 0
    private var introFast = false
    private var countBase: Double?
    private var countShown = 0
    private var micRestarts = 0
    /// Host time (CACurrentMediaTime) when note 1 is due.
    private var goTime: Double = 0
    private var stopTime: Double = 0
    private var livePoints: [(ms: Double, tenths: Double?)] = []
    private var liveDiffs: [Double] = []
    private var liveLevel: Float = -120
    private var lastBounced = -1
    /// What plays right now: the demo choir, a robot hum of a take, or my recording (drives playhead / bounces / mouths).
    private enum Playing { case demo, hum(Take), mine(Take) }
    private var playing: Playing?
    private var shownTake: Take?
    private var revealDrawing = false
    private var revealStart: Double = 0
    private var pendingMove: R.Move?
    private var lastFile: (step: Int, url: URL)?
    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    #if DEBUG
    private var demoMode = false
    private var demoFreeze = false
    private var fakeTake: (x: [Float], rate: Double)?
    private var demoSamples: (x: [Float], rate: Double)?
    private var freezeDemoAt: Double?
    /// Lab freeze mid-song: the audio plays on, its end must not move the frozen screen to "ready".
    private var demoFrozen = false
    #endif

    deinit {
        for o in observers { NotificationCenter.default.removeObserver(o) }
    }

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
        caption.verticalAlignmentMode = .center
        caption.zPosition = 5
        addChild(caption)
        choir.zPosition = 3
        addChild(choir)
        titleNode.zPosition = 8
        addChild(titleNode)
        micNode.zPosition = 8
        addChild(micNode)
        nowWord.verticalAlignmentMode = .center
        nowWord.zPosition = 8
        addChild(nowWord)
        cardNode.zPosition = 10
        addChild(cardNode)
        hint.verticalAlignmentMode = .center
        hint.zPosition = 6
        addChild(hint)
        table.zPosition = 20
        addChild(table)
        fx.zPosition = 30
        addChild(fx)
        addChild(introClock)
        SingItBackAudio.cleanUp()
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            MainActor.assumeIsolated { self?.audioInterrupted() }
        })
        // The engine stops itself on a hardware change (headphones in/out, a Bluetooth route, the session settling
        // right after the switch to play-and-record): during the count-in the mic is simply restarted (nothing is
        // committed yet), while recording the take ends there and what was sung is scored.
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] n in
            let source = n.object as AnyObject?
            MainActor.assumeIsolated {
                // Only the recorder's own engine: Game Room's core sound engine reconfigures too when the category
                // switches to play-and-record, and that must not end a take.
                guard let self, let r = self.recorder, source === r.audioEngine else { return }
                if self.mode == .countIn { self.restartRecorder() } else if self.mode == .recording { self.audioInterrupted() }
            }
        })
        // The Sound effects switch (tap your avatar): the playback mutes / unmutes itself (SingItBackAudio); the hint
        // says why it's quiet.
        observers.append(nc.addObserver(forName: GameSound.settingsDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshHint() }
        })
        // Low memory: forget the spoken syllables (they come back from the tmp files) and the re-sung hums.
        observers.append(nc.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                SingItBackSpeech.shared.purge()
                self?.hums = [:]
            }
        })
    }

    override func willMove(from view: SKView) {
        super.willMove(from: view)
        audio.stop()
        recorder?.stop()
        recorder = nil
        SingItBackAudio.relax()
    }

    override func layoutStage() {
        let area = playArea
        guard area.width > 40, area.height > 160 else { return }
        let top = area.maxY - 6
        let bannerH: CGFloat = 26, captionH: CGFloat = 22
        let staffTop = top - bannerH - 4 - captionH
        // The take card sits right under the staff and must stay above the Send panel zone.
        let room = staffTop - 12 - cardHeight - (area.minY + Self.panelZone + 4)
        let hS = max(118, min(250, area.height * 0.4, room))
        let w = min(area.width - 20, 520)
        staffRect = CGRect(x: area.midX - w / 2, y: staffTop - hS, width: w, height: hS)
        bottomRect = CGRect(x: area.minX, y: area.minY, width: area.width, height: staffRect.minY - 8 - area.minY)
        cardTop = staffRect.minY - 10
        floorY = area.minY + max(34, min(bottomRect.height * 0.2, 80))

        background.texture = SingItBackArt.backdrop(size: size, floorY: floorY)
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        banner.position = CGPoint(x: area.midX, y: top - bannerH / 2)
        caption.position = CGPoint(x: area.midX, y: staffTop + captionH / 2 - 1)
        hint.position = CGPoint(x: area.midX, y: area.minY + 14)

        staff?.removeFromParent()
        let st = SingItBackStaffNode(size: staffRect.size)
        st.position = CGPoint(x: staffRect.midX, y: staffRect.midY)
        st.zPosition = 4
        addChild(st)
        staff = st

        buildChoir()
        buildMic()
        rerender()
        #if DEBUG
        runDemoIfNeeded()
        #endif
    }

    private func buildChoir() {
        choir.removeAllChildren()
        robots = []
        mouths = []
        let rw = max(40, min(66, bottomRect.width * 0.14, (floorY - playArea.minY + 60) * 0.6))
        let colors = SingItBackArt.robotColors()
        for i in 0..<3 {
            let r = SKSpriteNode(texture: SingItBackArt.robotTexture(width: rw, color: colors[i], index: i))
            r.size = CGSize(width: rw, height: rw * 1.25)
            r.anchorPoint = CGPoint(x: 0.5, y: 0)
            r.position = CGPoint(x: bottomRect.midX + CGFloat(i - 1) * rw * 1.35, y: floorY - 6 + (i == 1 ? 4 : 0))
            choir.addChild(r)
            robots.append(r)
            // LED mouth under the visor: a small pill that opens with the sound.
            let m = SKSpriteNode(texture: SingItBackArt.barFill(CGSize(width: 20, height: 6)))
            m.size = CGSize(width: rw * 0.28, height: max(2, rw * 0.05))
            m.color = UIColor(hex: 0x9FF0FF)
            m.colorBlendFactor = 1
            m.position = CGPoint(x: 0, y: rw * 1.25 * (1 - 0.5))
            m.zPosition = 1
            r.addChild(m)
            mouths.append(m)
            let d = 1.1 + Double(i) * 0.17
            r.run(.repeatForever(.sequence([.moveBy(x: 0, y: 2, duration: d), .moveBy(x: 0, y: -2, duration: d)])), withKey: "idle")
        }
    }

    private func buildMic() {
        micNode.removeAllChildren()
        let side: CGFloat = 50
        let ring = SKShapeNode(circleOfRadius: side * 0.62)
        ring.fillColor = SingItBackArt.accent.withAlphaComponent(0.16)
        ring.strokeColor = SingItBackArt.accent.withAlphaComponent(0.5)
        ring.lineWidth = 1.5
        micNode.addChild(ring)
        let mic = SKSpriteNode(texture: SingItBackArt.micTexture(side, color: Theme.P.text, key: Theme.isDay ? "day" : "dusk"))
        mic.size = CGSize(width: side, height: side)
        mic.zPosition = 2
        micNode.addChild(mic)
        micLevel.path = CGPath(ellipseIn: CGRect(x: -side * 0.62, y: -side * 0.62, width: side * 1.24, height: side * 1.24), transform: nil)
        micLevel.fillColor = SingItBackArt.accent.withAlphaComponent(0.24)
        micLevel.strokeColor = .clear
        micLevel.zPosition = -1
        micNode.addChild(micLevel)
        micNode.alpha = 0
    }

    private func rerender() {
        guard let s = shownState else { return }
        switch mode {
        case .final: showFinal(s, animated: false)
        case .result, .reveal:
            if let t = shownTake { showTake(t, animated: false, buttons: mode == .reveal ? revealButtons(t) : ownButtons(t)) } else { show(s) }
        case .recording, .countIn, .analyzing, .interrupted:
            if let step = liveStep { setPhrase(R.phrase(s, step: step)); staff?.showAll() }
            if mode == .recording || mode == .countIn {
                // The mic + meter were rebuilt hidden: show them again where they belong.
                micNode.position = CGPoint(x: bottomRect.midX, y: cardTop - 118)
                micNode.alpha = 1
                staff?.setLine(livePoints.filter { $0.ms >= -300 })
            }
        case .intro, .demo, .ready, .asking, .noMic:
            cancelIntro()
            mode = .idle
            show(s)
        default: show(s)
        }
    }

    // MARK: State

    override func show(_ state: R.State) {
        if state.result != nil { showFinal(state, animated: false); return }
        if let live = liveStep, live == state.step,
           [.intro, .demo, .ready, .asking, .noMic, .countIn, .recording, .analyzing, .interrupted].contains(mode) { return }
        cancelIntro()
        showResting(state)
        mode = .idle
        if isInputEnabled { enterReady() }
    }

    /// The resting screen: the phrase of the seat to play, no intro.
    private func showResting(_ s: R.State) {
        clearBottom()
        table.removeAllChildren()
        staff?.alpha = 1; choir.alpha = 1; banner.alpha = 1; caption.alpha = 1
        let round = R.roundFor(step: s.step), seat = R.seatFor(step: s.step)
        setBanner("ROUND \(round + 1) OF \(R.rounds)", color: Theme.P.text)
        setPhrase(R.phrase(s, step: s.step))
        staff?.showAll()
        setHint(seat != localSeat ? "Waiting for \(name(seat)) to sing" : nil)
        if seat == localSeat, s.result == nil { prerender(R.phrase(s, step: s.step)) }   // the demo voice warms up early
    }

    override func inputEnabledChanged() {
        if isInputEnabled {
            if let m = pendingMove { pendingMove = nil; submit(m); return }
            enterReady()
            return
        }
        if [.intro, .demo, .ready, .asking, .noMic].contains(mode), let s = shownState {
            // Nothing is committed before GO: leaving now just returns to the resting screen.
            cancelIntro()
            audio.stop()
            SingItBackAudio.relax()
            showResting(s)
        }
    }

    private func enterReady() {
        guard let s = shownState, s.result == nil, isInputEnabled, R.seatFor(step: s.step) == localSeat else { return }
        guard mode == .idle || mode == .result else { return }   // a friend's reveal waits for "Your turn"
        if liveStep != s.step, SingItBackRoundStore.started(SingItBackRoundStore.key(s, s.step)) { interrupt(s); return }
        startIntro(s)
    }

    // MARK: Text helpers

    private func name(_ seat: Seat) -> String {
        let n = playerNames.indices.contains(seat) ? playerNames[seat] : "Player \(seat + 1)"
        return n.count > 12 ? String(n.prefix(11)) + "…" : n
    }

    private func setBanner(_ text: String, color: UIColor) {
        bannerLabel.attributedText = SingItBackArt.text(text, 12, .bold, color, kern: 1.6)
        let w = bannerLabel.frame.width + 30
        banner.texture = SingItBackArt.cardTexture(CGSize(width: w.rounded(), height: 26), radius: 13, strong: true)
        banner.size = CGSize(width: w.rounded(), height: 26)
    }

    /// "SING  la  ×5 + A LOOONG GLIDE ↗" — the round's one syllable in its vowel color.
    private func setCaption(_ p: SingItBackPhrase, prefix: String? = nil) {
        let out = NSMutableAttributedString(attributedString: SingItBackArt.text(
            (prefix.map { $0 + " · " } ?? "") + "SING  ", 11, .bold, Theme.P.textDim, kern: 1.2))
        out.append(SingItBackArt.text(p.syllable.text, 16, .heavy, SingItBackArt.vowelColor(p.syllable.vowel), rounded: true))
        out.append(SingItBackArt.text("  ×\(p.melodyCount) + A LOOONG GLIDE \(Self.arrows(p))", 11, .bold, Theme.P.textDim, kern: 1.2))
        caption.attributedText = out
    }

    /// The glide's direction(s): "↗", "↘", "↗↘".
    private static func arrows(_ p: SingItBackPhrase) -> String {
        guard let g = p.glideIndex else { return "" }
        return p.notes[g].legs.map { $0 > 0 ? "↗" : "↘" }.joined()
    }

    /// "then a looong glide up to a squeak" etc.
    private static func glideLine(_ p: SingItBackPhrase) -> String {
        guard let g = p.glideIndex else { return "" }
        let legs = p.notes[g].legs
        if legs.count > 1 { return legs[0] > 0 ? "up to a squeak, down to a growl" : "down to a growl, up to a squeak" }
        return legs[0] > 0 ? "a looong glide up to a squeak" : "a looong glide down to a growl"
    }

    /// The hint the flow asked for last (the sounds-off line can stand in for it while something would play).
    private var hintText: String?
    static let soundsOffHint = "Sounds are off \u{2014} tap your avatar to turn them on"

    private func setHint(_ text: String?) {
        hintText = text
        refreshHint()
    }

    /// Sound effects off: while the demo singer / a take would be heard, the hint says so (the game stays playable
    /// silently: the staff, the playhead and the mouths still move).
    private func refreshHint() {
        let listening = mode == .demo || playing != nil
        let text = !SingItBackAudio.soundOn && listening ? Self.soundsOffHint : hintText
        hint.attributedText = text.map { SingItBackArt.text($0, 13, .semibold, Theme.P.textDim) }
        hint.isHidden = text == nil
    }

    private func setPhrase(_ p: SingItBackPhrase) {
        guard let staff else { return }
        if staff.phrase != p { staff.setPhrase(p) }
        staff.clearLine()
        staff.clearResults()
        staff.setPlayhead(ms: nil)
        setCaption(p)
    }

    private func clearBottom() {
        titleNode.removeAllActions()
        titleNode.removeAllChildren()
        titleNode.alpha = 1
        cardNode.removeAllChildren()
        for b in buttons { b.node.removeFromParent() }
        buttons = []
        micNode.alpha = 0
        nowWord.attributedText = nil
    }

    // MARK: Buttons

    @discardableResult
    private func addButton(_ title: String, primary: Bool, icon: String? = nil, at p: CGPoint, width: CGFloat, height: CGFloat = 46,
                           parent: SKNode? = nil, action: @escaping () -> Void) -> SKSpriteNode {
        let size = CGSize(width: width.rounded(), height: height)
        let b = SKSpriteNode(texture: SingItBackArt.pillTexture(title, size: size, primary: primary, icon: icon))
        b.size = size
        b.position = p
        b.zPosition = 12
        (parent ?? self).addChild(b)
        buttons.append((b, action))
        return b
    }

    private func button(at p: CGPoint) -> (node: SKSpriteNode, action: () -> Void)? {
        buttons.first { b in
            guard let parent = b.node.parent, b.node.alpha > 0.5 else { return false }
            return b.node.frame.insetBy(dx: -6, dy: -6).contains(convert(p, to: parent))
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        if let b = button(at: t.location(in: self)) {
            b.node.run(.sequence([.scale(to: 0.97, duration: 0.06), .scale(to: 1, duration: 0.12)]))
            haptic(.light)
            b.action()
            return
        }
        if mode == .intro, !introFast {
            introFast = true
            introClock.speed = 3
            hapticSelection()
        }
    }

    // MARK: Synth (pre-rendered off the main thread)

    private static func key(_ p: SingItBackPhrase) -> String {
        "\(p.round).\(p.root).\(p.bpm)." + p.notes.map { "\($0.syllable)-\($0.semi)-\($0.start)-\($0.length)" }.joined(separator: ",")
    }

    /// The voice of a round (from the match seed: both phones hear the same singer).
    private func voice(round: Int) -> SingItBackSinger.Preset {
        #if DEBUG
        if let v = UserDefaults.standard.string(forKey: "singItBackVoice"),
           let p = SingItBackSinger.Preset.allCases.first(where: { $0.id == v.lowercased() }) { return p }
        #endif
        guard let s = shownState else { return .opera }
        return SingItBackSinger.preset(seed: s.seed, round: round)
    }

    /// Renders the demo of `p` off the main thread: the round's voice singing the speech syllables (rendered once per
    /// syllable, `SingItBackSpeech`), or the robot choir when that voice is the robot or speech gives no audio.
    private func prerender(_ p: SingItBackPhrase) {
        let k = Self.key(p)
        guard pcm[k] == nil, !rendering.contains(k) else { return }
        rendering.insert(k)
        let preset = voice(round: p.round)
        let store: (Demo) -> Void = { [weak self] d in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.pcm[k] == nil { self.pcm[k] = d }
                    self.rendering.remove(k)
                }
            }
        }
        let robot = {
            Self.renderQueue.async {
                store(Demo(x: SingItBackVoice.render(phrase: p, style: .robot, sampleRate: Self.synthRate), rate: Self.synthRate, preset: .robot))
            }
        }
        guard preset.usesSpeech else { robot(); return }
        SingItBackSpeech.shared.samples(for: p.notes.map(\.syllable)) { voice, samples in
            Self.renderQueue.async {
                let st = SingItBackSinger.style(preset)
                let units = SingItBackSpeech.shared.units(for: samples, voice: voice ?? "")
                if let x = SingItBackSinger.render(SingItBackSinger.notes(of: p, style: st), units: units, style: st) {
                    store(Demo(x: x, rate: SingItBackSinger.rate, preset: preset))
                } else {
                    robot()   // no speech voice / silent output: the formant choir, silently
                }
            }
        }
    }

    /// The robot choir's demo of `p`, unless a demo is already there (speech too slow / unavailable).
    private func renderRobotDemo(_ p: SingItBackPhrase) {
        let k = Self.key(p)
        Self.renderQueue.async { [weak self] in
            let x = SingItBackVoice.render(phrase: p, style: .robot, sampleRate: Self.synthRate)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.pcm[k] == nil else { return }
                    self.pcm[k] = Demo(x: x, rate: Self.synthRate, preset: .robot)
                }
            }
        }
    }

    /// A take re-sung (the friend's hum) by the round's voice with their syllables; the robot when speech fails.
    /// `done` on the main thread.
    private func prepareHum(_ t: Take, done: @escaping (Demo?) -> Void) {
        if let h = hums[t.step] { done(h); return }
        if humWaiting[t.step] != nil { humWaiting[t.step]!.append(done); return }
        humWaiting[t.step] = [done]
        guard let f = R.features(of: t.move), !f.notes.isEmpty else { finishHum(t.step, nil); return }
        let preset = voice(round: R.roundFor(step: t.step))
        let st = SingItBackSinger.style(preset)
        let notes = SingItBackSinger.notes(of: f, phrase: t.phrase, score: t.score, style: st)
        let robot = { [weak self] in
            let hs = Self.humStyle
            Self.renderQueue.async {
                let x = SingItBackVoice.render(SingItBackVoice.performance(of: f, leadIn: hs.leadIn), style: hs, sampleRate: Self.synthRate)
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.finishHum(t.step, Demo(x: x, rate: Self.synthRate, preset: .robot)) } }
            }
        }
        guard preset.usesSpeech, !notes.isEmpty else { robot(); return }
        SingItBackSpeech.shared.samples(for: notes.map(\.syllable)) { voice, samples in
            Self.renderQueue.async { [weak self] in
                let units = SingItBackSpeech.shared.units(for: samples, voice: voice ?? "")
                guard let x = SingItBackSinger.render(notes, units: units, style: st) else { robot(); return }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.finishHum(t.step, Demo(x: x, rate: SingItBackSinger.rate, preset: preset)) }
                }
            }
        }
    }

    private func finishHum(_ step: Int, _ d: Demo?) {
        if let d {
            if hums.count >= 2 { hums = hums.filter { abs($0.key - step) <= 1 } }   // memory: the recent ones only
            hums[step] = d
        }
        for f in humWaiting.removeValue(forKey: step) ?? [] { f(d) }
    }

    /// The robot re-singing a take from its features (one voice: it's "their" hum).
    private static let humStyle: SingItBackVoice.Style = {
        var st = SingItBackVoice.Style.robot
        st.choir = 1
        st.vibratoDepth = 0.12
        st.leadIn = 0.3
        return st
    }()

    // MARK: Intro (automatic; taps speed it up)

    private var pace: Double { introFast ? 1.0 / 3 : 1 }

    private func cancelIntro() {
        introID += 1
        introClock.removeAllActions()
        introClock.speed = 1
        introFast = false
        countBase = nil
        if [.intro, .demo, .ready, .asking, .noMic, .countIn].contains(mode) {
            if case .demo? = playing { audio.stop() }
            recorder?.stop()
            recorder = nil
            playing = nil
            liveStep = nil
            mode = .idle
        }
    }

    private func after(_ seconds: TimeInterval, id: Int, _ body: @escaping () -> Void) {
        introClock.run(.wait(forDuration: seconds)) { [weak self] in
            guard let self, self.introID == id else { return }
            body()
        }
    }

    /// ROUND n -> bubbles pop in -> LISTEN (the robot choir sings) -> Hear again / Sing it!
    private func startIntro(_ s: R.State) {
        guard let staff else { return }
        cancelIntro()
        mode = .intro
        liveStep = s.step
        shownTake = nil
        let id = introID
        let round = R.roundFor(step: s.step)
        let p = R.phrase(s, step: s.step)
        clearBottom()
        table.removeAllChildren()
        staff.alpha = 1; choir.alpha = 1; banner.alpha = 1; caption.alpha = 1
        setBanner("ROUND \(round + 1) OF \(R.rounds)", color: Theme.P.text)
        setPhrase(p)
        prerender(p)
        for b in staff.bubbles { b.alpha = 0 }
        setHint("Tap to speed up")
        after(0.4, id: id) { [weak self] in
            guard let self else { return }
            self.showTitle(s, round: round)
            self.after(1.1, id: id) { [weak self] in
                guard let self else { return }
                staff.popIn(stagger: 0.11 * self.pace, reduceMotion: self.reduceMotion) { [weak self] _ in self?.haptic(.light) }
                self.after(0.11 * Double(p.notes.count) + 0.6, id: id) { [weak self] in
                    self?.titleNode.run(.fadeOut(withDuration: 0.2))
                    self?.startDemo(p, id: id)
                }
            }
        }
    }

    private func showTitle(_ s: R.State, round: Int) {
        titleNode.removeAllChildren()
        titleNode.alpha = 1
        let cy = cardTop - 40
        let title = SingItBackArt.label(SingItBackArt.text("ROUND \(round + 1)", 30, .heavy, Theme.P.gold, rounded: true))
        title.position = CGPoint(x: bottomRect.midX, y: cy)
        titleNode.addChild(title)
        let p = R.phrase(s, step: s.step)
        let l1 = SingItBackArt.label(SingItBackArt.text("\(p.syllable.text) ×\(p.melodyCount), then \(Self.glideLine(p))", 13, .semibold, Theme.P.textDim))
        l1.position = CGPoint(x: bottomRect.midX, y: cy - 30)
        titleNode.addChild(l1)
        if let me = localSeat, let fp = R.points(s, seat: 1 - me, round: round) {
            let l2 = SingItBackArt.label(SingItBackArt.text("\(name(1 - me)) scored \(fp) · beat it!", 13, .bold, color(for: 1 - me)))
            l2.position = CGPoint(x: bottomRect.midX, y: cy - 51)
            titleNode.addChild(l2)
        }
        if !reduceMotion {
            title.setScale(0.6)
            title.run(Motion.springScale(to: 1, duration: 0.5, damping: 0.6))
        }
        haptic(.medium)
    }

    /// The round's voice sings the phrase (bubbles bounce, playhead sweeps, LED mouths open with the sound).
    private func startDemo(_ p: SingItBackPhrase, id: Int, waited: Double = 0) {
        guard introID == id else { return }
        guard let d = pcm[Self.key(p)] else {
            // Still rendering (the first time a syllable is spoken): "warming up", at most ~8 s, then without the demo.
            prerender(p)
            if Int((waited * 10).rounded()) == 40 { renderRobotDemo(p) }   // speech is slow today: the robot sings instead
            if waited < 8 {
                if waited == 0 {
                    mode = .demo
                    introClock.speed = 1
                    introFast = false
                    clearBottom()
                    setBanner("LISTEN", color: SingItBackArt.accent)
                    setHint("Warming up the choir…")
                }
                introClock.run(.wait(forDuration: 0.1)) { [weak self] in self?.startDemo(p, id: id, waited: waited + 0.1) }
            } else {
                finishDemo(id: id)
            }
            return
        }
        mode = .demo
        introClock.speed = 1
        introFast = false
        clearBottom()
        setBanner("LISTEN", color: SingItBackArt.accent)
        showVoice(d.preset)
        setHint("\(d.preset.title) sings it first · \(d.preset.blurb)")
        SingItBackAudio.setSession(.round)
        lastBounced = -1
        playing = .demo
        refreshHint()
        let ok = audio.play(samples: d.x, sampleRate: d.rate) { [weak self] in
            MainActor.assumeIsolated { self?.finishDemo(id: id) }
        }
        if !ok { finishDemo(id: id) }
    }

    /// The singer's name tag under the staff ("VOICE · OPERA DIVA").
    private func showVoice(_ p: SingItBackSinger.Preset) {
        let t = NSMutableAttributedString(attributedString: SingItBackArt.text("VOICE  ", 11, .bold, Theme.P.textDim))
        t.append(SingItBackArt.text(p.title.uppercased(), 13, .heavy, Theme.P.gold, rounded: true))
        let l = SingItBackArt.label(t)
        let w = l.frame.width + 28
        let tag = SKSpriteNode(texture: SingItBackArt.cardTexture(CGSize(width: w, height: 26), radius: 13, strong: false))
        tag.size = CGSize(width: w, height: 26)
        tag.position = CGPoint(x: bottomRect.midX, y: cardTop - 18)
        tag.name = "voiceTag"
        l.position = .zero
        l.zPosition = 1
        tag.addChild(l)
        titleNode.addChild(tag)
        if !reduceMotion { tag.setScale(0.7); tag.run(Motion.springScale(to: 1, duration: 0.45, damping: 0.6)) }
    }

    private func finishDemo(id: Int) {
        #if DEBUG
        if demoFrozen { return }
        #endif
        guard introID == id, mode == .demo || mode == .intro else { return }
        playing = nil
        staff?.setPlayhead(ms: nil)
        for m in mouths { m.yScale = 1 }
        showReady()
    }

    private func showReady() {
        guard let s = shownState, let step = liveStep, step == s.step else { return }
        mode = .ready
        clearBottom()
        choir.alpha = 1
        setBanner("ROUND \(R.roundFor(step: step) + 1) · YOUR TURN", color: localSeat.map { color(for: $0) } ?? Theme.P.text)
        let w = min(bottomRect.width - 32, 360)
        let y = cardTop - 34
        let bw = (w - 12) / 2
        addButton("Hear it again", primary: false, icon: "redo", at: CGPoint(x: bottomRect.midX - (bw + 12) / 2, y: y), width: bw) { [weak self] in
            self?.replayDemo()
        }
        addButton("Sing it!", primary: true, icon: "mic", at: CGPoint(x: bottomRect.midX + (bw + 12) / 2, y: y), width: bw) { [weak self] in
            self?.askMicrophone()
        }
        let sung = pcm[Self.key(R.phrase(s, step: step))]?.preset
        let line = sung.map { "Sung by \($0.title) · same sound + swoosh, any key" } ?? "Same notes, same swoosh. Any key is fine."
        let l = SingItBackArt.label(SingItBackArt.text(line, 13, .semibold, Theme.P.textDim))
        l.position = CGPoint(x: bottomRect.midX, y: y - 42)
        titleNode.addChild(l)
        setHint(nil)
        if !reduceMotion {
            for b in buttons { b.node.alpha = 0; b.node.run(Motion.popIn(duration: 0.4)) }
        }
    }

    private func replayDemo() {
        guard mode == .ready, let s = shownState else { return }
        startDemo(R.phrase(s, step: s.step), id: introID)
    }

    // MARK: Microphone

    private func askMicrophone() {
        guard mode == .ready || mode == .noMic else { return }
        #if DEBUG
        if demoMode { startCountIn(); return }
        #endif
        switch SingItBackAudio.permission {
        case .granted: startCountIn()
        case .denied: showNoMic(found: true)
        case .undetermined:
            mode = .asking
            clearBottom()
            setHint("Allow the microphone to sing")
            let id = introID
            SingItBackAudio.requestPermission { [weak self] ok in
                MainActor.assumeIsolated {
                    guard let self, self.introID == id, self.mode == .asking else { return }
                    if ok { self.startCountIn() } else { self.showNoMic(found: true) }
                }
            }
        }
    }

    /// The friendly fallback: no permission (or no microphone). The round can still be skipped with a 0.
    private func showNoMic(found: Bool) {
        guard let s = shownState else { return }
        mode = .noMic
        recorder?.stop()
        recorder = nil
        SingItBackAudio.relax()
        clearBottom()
        setHint(nil)
        let cw = min(bottomRect.width - 24, 380), ch: CGFloat = 150
        let card = SKSpriteNode(texture: SingItBackArt.cardTexture(CGSize(width: cw, height: ch)))
        card.size = CGSize(width: cw, height: ch)
        card.position = CGPoint(x: bottomRect.midX, y: cardTop - ch / 2)
        cardNode.addChild(card)
        let icon = SKSpriteNode(texture: SingItBackArt.micTexture(30, color: SingItBackArt.bad, key: "off"))
        icon.size = CGSize(width: 30, height: 30)
        icon.position = CGPoint(x: -cw / 2 + 32, y: ch / 2 - 38)
        icon.zPosition = 2
        card.addChild(icon)
        let t1 = SingItBackArt.label(SingItBackArt.text(found ? "Turn on the microphone" : "No microphone found", 16, .bold), align: .left)
        t1.position = CGPoint(x: -cw / 2 + 58, y: ch / 2 - 26)
        card.addChild(t1)
        let t2 = SingItBackArt.label(SingItBackArt.text(found ? "for Game Room in Settings" : "Connect one, or skip this round", 13, .semibold,
                                                        Theme.P.textDim), align: .left)
        t2.position = CGPoint(x: -cw / 2 + 58, y: ch / 2 - 46)
        card.addChild(t2)
        if found {
            let t3 = SingItBackArt.label(SingItBackArt.text("Settings > Privacy & Security > Microphone", 11, .semibold, Theme.P.textFaint), align: .left)
            t3.position = CGPoint(x: -cw / 2 + 58, y: ch / 2 - 64)
            card.addChild(t3)
        }
        let bw = (cw - 36) / 2
        let by = -ch / 2 + 30
        addButton("Try again", primary: false, at: CGPoint(x: -bw / 2 - 6, y: by), width: bw, height: 40, parent: card) { [weak self] in
            self?.askMicrophone()
        }
        addButton("Skip round (0)", primary: true, at: CGPoint(x: bw / 2 + 6, y: by), width: bw, height: 40, parent: card) { [weak self] in
            guard let self, self.mode == .noMic, let st = self.shownState, st.step == s.step else { return }
            self.mode = .analyzing
            self.submitTake(R.move(step: st.step, features: .empty, take: .noMic), file: nil)
        }
        hapticNotify(.warning)
    }

    // MARK: Count-in + recording

    private func startCountIn() {
        guard let s = shownState, let step = liveStep, step == s.step else { return }
        audio.stop()
        playing = nil
        #if DEBUG
        let fake = demoMode
        #else
        let fake = false
        #endif
        if !fake {
            SingItBackAudio.setSession(.round)
            let r = SingItBackRecorder()
            do { try r.start() } catch {
                NSLog("SingItBack: microphone failed: \(error)")
                showNoMic(found: false)
                return
            }
            recorder = r
        }
        mode = .countIn
        micRestarts = 0
        clearBottom()
        setBanner("ROUND \(R.roundFor(step: step) + 1) · SING", color: SingItBackArt.accent)
        setHint("Get ready to sing")
        micNode.position = CGPoint(x: bottomRect.midX, y: cardTop - 118)
        micNode.alpha = 1
        choir.run(.fadeAlpha(to: 0.3, duration: 0.3))
        countBase = CACurrentMediaTime()
        showCount(3)
    }

    private func showCount(_ n: Int) {
        countShown = n
        titleNode.removeAllChildren()
        let l = SingItBackArt.label(SingItBackArt.text("\(n)", 54, .heavy, Theme.P.text, rounded: true))
        l.position = CGPoint(x: bottomRect.midX, y: cardTop - 44)
        titleNode.addChild(l)
        if !reduceMotion {
            l.setScale(0.5)
            l.run(Motion.springScale(to: 1, duration: 0.4, damping: 0.55))
        }
        haptic(.light)
    }

    private func tickCountdown(_ now: Double) {
        guard let base = countBase else { return }
        let due = base + Double(4 - countShown)   // "2" at +1 s, "1" at +2 s, GO at +3 s
        guard now >= due else { return }
        if now - due > 0.25 {
            // Stalled (paused scene: Control Center, a notification...): keep the number up one more full second
            // instead of jumping into a late GO, and start the mic afresh (its buffer keeps ~14 s from its start: a
            // long pause would leave no room for the take).
            countBase = now - Double(3 - countShown)
            if recorder != nil { restartRecorder() }
            return
        }
        if countShown <= 1 { countBase = nil; go(at: due); return }
        showCount(countShown - 1)
        #if DEBUG
        if demoFreeze, countShown == 2 { countBase = nil }
        #endif
    }

    /// GO: note 1 is due now. The round is committed from here (anti-redo).
    private func go(at time: Double) {
        guard let s = shownState, let step = liveStep, step == s.step else { return }
        let p = R.phrase(s, step: step)
        goTime = time
        stopTime = time + Double(p.durationMs + R.tailMs) / 1000
        #if DEBUG
        if !demoMode { SingItBackRoundStore.begin(SingItBackRoundStore.key(s, step)) }
        #else
        SingItBackRoundStore.begin(SingItBackRoundStore.key(s, step))
        #endif
        mode = .recording
        livePoints = []
        liveDiffs = []
        lastBounced = -1
        titleNode.removeAllChildren()
        let l = SingItBackArt.label(SingItBackArt.text("SING!", 28, .heavy, SingItBackArt.accent, rounded: true))
        l.position = CGPoint(x: bottomRect.midX, y: cardTop - 34)
        titleNode.addChild(l)
        if !reduceMotion { l.setScale(0.6); l.run(Motion.springScale(to: 1, duration: 0.4, damping: 0.55)) }
        setHint("It stops by itself")
        haptic(.medium)
    }

    /// Live pitch line + level meter (main thread, from the recorder's readings).
    private func updateRecording(_ now: Double) {
        guard let staff, let s = shownState, let step = liveStep else { return }
        let p = R.phrase(s, step: step)
        let ms = (now - goTime) * 1000
        staff.setPlayhead(ms: ms)
        if let i = staff.noteIndex(at: ms), i != lastBounced {
            lastBounced = i
            staff.bounce(i)
            showNowWord(i)
        }
        var readings: [SingItBackRecorder.Reading] = recorder?.drainReadings() ?? []
        #if DEBUG
        if let f = fakeTake {
            // Demo: the synthesized take "arrives" in real time.
            let end = min(f.x.count, Int((now - (goTime - Double(R.leadMs) / 1000)) * f.rate))
            if end > 2000, livePoints.last.map({ ms - $0.ms >= 35 }) ?? true {
                readings.append(.init(time: now, pitch: SingItBackAnalyzer.livePitch(f.x[max(0, end - 3200)..<end], sampleRate: f.rate),
                                      level: SingItBackAnalyzer.level(f.x[max(0, end - 480)..<end])))
            }
        }
        #endif
        for r in readings {
            let t = (r.time - goTime) * 1000
            liveLevel = r.level
            guard let midi = r.pitch, let target = staff.targetTenths(at: t) else { livePoints.append((t, nil)); continue }
            // Shown in the phrase key: octaves folded, then the running median key shift (any key scores the same).
            var v = midi * 10
            while v - target > 60 { v -= 120 }
            while target - v > 60 { v += 120 }
            if staff.noteIndex(at: t) != nil { liveDiffs.append(v - target) }
            let shift = liveDiffs.isEmpty ? 0 : liveDiffs.sorted()[liveDiffs.count / 2]
            var shown = v - shift
            while shown - target > 90 { shown -= 120 }
            while target - shown > 90 { shown += 120 }
            livePoints.append((t, shown))
        }
        if !readings.isEmpty { staff.setLine(livePoints.filter { $0.ms >= -300 }) }
        let lv = CGFloat(max(0, min(1, (liveLevel + 55) / 45)))
        micLevel.setScale(1 + lv * 0.6)
        micLevel.alpha = 0.3 + lv * 0.7
        if now >= stopTime { finishRecording() }
        #if DEBUG
        if demoFreeze, ms > Double(p.durationMs) * 0.62 { isPaused = true }
        #endif
    }

    /// The word being sung right now, big and in its vowel color (karaoke), with a small pop.
    private func showNowWord(_ i: Int) {
        guard let p = staff?.phrase, p.words.indices.contains(i) else { return }
        nowWord.attributedText = SingItBackArt.text(p.words[i], 30, .heavy, SingItBackArt.vowelColor(p.notes[i].vowel), rounded: true)
        nowWord.position = CGPoint(x: bottomRect.midX, y: mode == .recording ? cardTop - 74 : max(floorY + 110, cardTop - 60))
        nowWord.removeAllActions()
        guard !reduceMotion else { return }
        nowWord.setScale(0.75)
        nowWord.run(Motion.springScale(to: 1, duration: 0.3, damping: 0.5))
    }

    /// The phrase is over (+ the tail), or the audio was interrupted: cut the window, analyse, submit.
    private func finishRecording() {
        guard mode == .recording, let s = shownState, let step = liveStep, step == s.step else { return }
        mode = .analyzing
        staff?.setPlayhead(ms: nil)
        let p = R.phrase(s, step: step)
        var window: (samples: [Float], rate: Double)?
        if let r = recorder {
            r.stop()
            recorder = nil
            if r.sampleCount == 0 {
                // The mic started but never delivered a sample (a device / route failure, not the singer): nothing
                // was heard and no score exists yet, so the round isn't held against them.
                SingItBackRoundStore.clear(SingItBackRoundStore.key(s, step))
                mode = .ready
                showNoMic(found: false)
                return
            }
            window = r.window(start: goTime - Double(R.leadMs) / 1000, lengthMs: R.leadMs + p.durationMs + R.tailMs)
        }
        #if DEBUG
        if let f = fakeTake { window = (f.x, f.rate) }
        #endif
        SingItBackAudio.relax()
        micNode.run(.fadeOut(withDuration: 0.2))
        nowWord.attributedText = nil
        titleNode.removeAllChildren()
        let l = SingItBackArt.label(SingItBackArt.text("Listening back…", 20, .bold, Theme.P.text, rounded: true))
        l.position = CGPoint(x: bottomRect.midX, y: cardTop - 40)
        titleNode.addChild(l)
        for i in 0..<3 {
            let d = SKSpriteNode(texture: SingItBackArt.dot(10))
            d.size = CGSize(width: 8, height: 8)
            d.color = SingItBackArt.accent
            d.colorBlendFactor = 1
            d.position = CGPoint(x: bottomRect.midX + CGFloat(i - 1) * 16, y: cardTop - 68)
            d.run(.repeatForever(.sequence([.wait(forDuration: 0.15 * Double(i)), .scale(to: 1.5, duration: 0.25),
                                            .scale(to: 1, duration: 0.25), .wait(forDuration: 0.3 - 0.15 * Double(i))])))
            titleNode.addChild(d)
        }
        setHint(nil)
        guard let w = window, !w.samples.isEmpty else {
            submitTake(R.move(step: step, features: .empty), file: nil)
            return
        }
        let fileURL = Self.takeURL(s, step: step)
        let storeKey = SingItBackRoundStore.key(s, step)
        #if DEBUG
        let real = !demoMode
        #else
        let real = true
        #endif
        Self.renderQueue.async { [weak self] in
            let f = SingItBackAnalyzer.analyze(samples: w.samples, sampleRate: w.rate, phraseStartMs: R.leadMs)
            let move = R.move(step: step, features: f)
            var file: URL?
            if real {
                do { try SingItBackAudio.writeM4A(w.samples, sampleRate: w.rate, to: fileURL); file = fileURL }
                catch { NSLog("SingItBack: writing the take failed: \(error)") }
                // Saved right away, not on the main thread: if Messages collapses / closes during "Listening back..."
                // (this stage may be gone by then), reopening sends this take instead of a 0.
                SingItBackRoundStore.save(storeKey, move: move)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.mode == .analyzing, self.liveStep == step else { return }
                    if let file { self.attachToTurn(file, filename: Self.takeFilename(step: step)) }
                    self.submitTake(move, file: file)
                }
            }
        }
    }

    /// The recording of my take for `step` (tmp; removed after 24 h).
    private static func takeURL(_ s: R.State, step: Int) -> URL {
        SingItBackAudio.folder.appendingPathComponent("take-\(s.seed)-\(step).m4a")
    }

    private static func takeFilename(step: Int) -> String { "Sing It Back - Round \(R.roundFor(step: step) + 1).m4a" }

    /// Attaches my recording of `step` to the turn being played again, if it still exists: a take re-sent after the
    /// stage was closed ("YOUR TAKE WAS SAVED"). (A turn Messages restores unsent keeps its attachments in the core.)
    private func reattachTake(_ s: R.State, step: Int) {
        let url = Self.takeURL(s, step: step)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        attachToTurn(url, filename: Self.takeFilename(step: step))
        if lastFile?.step != step { lastFile = (step, url) }
    }

    private func submitTake(_ move: R.Move, file: URL?) {
        guard let s = shownState else { return }
        if let file { lastFile = (move.r, file) }
        #if DEBUG
        if demoMode {
            // Demos never touch the real match: show the result as if the host had applied it.
            demoSamples = fakeTake
            fakeTake = nil
            let after = R.apply(move, by: R.seatFor(step: s.step), to: s)
            shownState = after
            animate(move, by: R.seatFor(step: s.step), from: s, to: after, isReplay: false) {}
            return
        }
        #endif
        // Never stuck on "Listening back...": a take the rules would refuse (an analyzer edge case) goes as silence.
        var move = move
        if R.validate(move, by: R.seatFor(step: s.step), in: s) != .ok {
            NSLog("SingItBack: take refused by validate (\(R.validate(move, by: R.seatFor(step: s.step), in: s))); sending silence")
            move = R.move(step: s.step, features: .empty, take: R.Take(rawValue: move.x) ?? .sung)
        }
        SingItBackRoundStore.save(SingItBackRoundStore.key(s, move.r), move: move)
        if isInputEnabled { submit(move) } else { pendingMove = move }
    }

    /// The count-in's recorder stopped (hardware change) or stalled: start a fresh one, the count goes on (a few
    /// times at most: a route that keeps flapping ends in the "No microphone found" card).
    private func restartRecorder() {
        guard mode == .countIn else { return }
        recorder?.stop()
        micRestarts += 1
        let r = SingItBackRecorder()
        do {
            guard micRestarts <= 3 else { throw SingItBackRecorder.Failure.noInput }
            try r.start()
            recorder = r
        } catch {
            NSLog("SingItBack: microphone restart failed: \(error)")
            recorder = nil
            countBase = nil
            showNoMic(found: false)
        }
    }

    private func audioInterrupted() {
        switch mode {
        case .recording:
            finishRecording()   // score what was sung so far
        case .countIn:
            recorder?.stop()
            recorder = nil
            countBase = nil
            SingItBackAudio.relax()
            showReady()
        default:
            if playing != nil { audio.stop() }
        }
    }

    // MARK: Interrupted round (anti-redo)

    private func interrupt(_ s: R.State) {
        let seat = R.seatFor(step: s.step)
        let saved = SingItBackRoundStore.savedMove(SingItBackRoundStore.key(s, s.step)).flatMap { R.validate($0, by: seat, in: s) == .ok ? $0 : nil }
        mode = .interrupted
        liveStep = s.step
        clearBottom()
        setPhrase(R.phrase(s, step: s.step))
        staff?.showAll()
        setBanner(saved != nil ? "YOUR TAKE WAS SAVED" : "ROUND INTERRUPTED", color: saved != nil ? Theme.P.text : SingItBackArt.bad)
        let cw = min(bottomRect.width - 24, 380), ch: CGFloat = 92
        let card = SKSpriteNode(texture: SingItBackArt.cardTexture(CGSize(width: cw, height: ch)))
        card.size = CGSize(width: cw, height: ch)
        card.position = CGPoint(x: bottomRect.midX, y: cardTop - ch / 2)
        cardNode.addChild(card)
        let t1 = SingItBackArt.label(SingItBackArt.text(saved != nil ? "Sending the take you sang" : "Started, then closed", 16, .bold))
        t1.position = CGPoint(x: 0, y: 13)
        card.addChild(t1)
        let t2 = SingItBackArt.label(SingItBackArt.text(saved != nil ? "No do-overs, no worries" : "It counts as 0 · no do-overs", 13, .semibold,
                                                        saved != nil ? Theme.P.textDim : SingItBackArt.bad))
        t2.position = CGPoint(x: 0, y: -12)
        card.addChild(t2)
        hapticNotify(.warning)
        let move = saved ?? R.move(step: s.step, features: .empty, take: .interrupted)
        run(.wait(forDuration: 2.2)) { [weak self] in
            guard let self, self.mode == .interrupted, self.shownState?.step == s.step else { return }
            if let saved, saved.x == R.Take.sung.rawValue { self.reattachTake(s, step: s.step) }
            self.mode = .analyzing
            if self.isInputEnabled { self.submit(move) } else { self.pendingMove = move }
        }
    }

    // MARK: Animate

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        let step = move.r, round = R.roundFor(step: step)
        guard R.points(after, seat: seat, round: round) != nil else { show(after); completion(); return }
        if seat == localSeat { SingItBackRoundStore.clear(SingItBackRoundStore.key(before, step)) }
        let own = !isReplay && liveStep == step && (mode == .analyzing || mode == .interrupted)
        let wasMode = mode
        cancelIntro()
        audio.stop()
        recorder?.stop()
        recorder = nil
        liveStep = nil
        playing = nil
        var take = Take(step: step, seat: seat, phrase: R.phrase(before, step: step), move: move,
                        score: R.score(move, in: before), after: after, file: nil, samples: nil)
        if own, wasMode == .analyzing, let f = lastFile, f.step == step { take.file = f.url }
        #if DEBUG
        if own, demoMode { take.samples = demoSamples }
        #endif
        let finish: () -> Void = { [weak self] in
            guard let self else { completion(); return }
            if after.result != nil {
                self.run(.wait(forDuration: 2.4)) { [weak self] in
                    self?.showFinal(after, animated: true)
                    self?.run(.wait(forDuration: 0.6), completion: completion)
                }
            } else {
                completion()
            }
        }
        shownTake = take
        if seat == localSeat {
            mode = .result
            showTake(take, animated: true, buttons: ownButtons(take), completion: finish)
        } else {
            mode = .reveal
            reveal(take, completion: finish)
        }
    }

    private func sung(_ t: Take) -> Bool {
        R.take(t.after, seat: t.seat, round: R.roundFor(step: t.step)) == .sung && !t.move.n.isEmpty
    }

    private func ownButtons(_ t: Take) -> [ButtonSpec] {
        var hasAudio = t.file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        #if DEBUG
        if t.samples != nil { hasAudio = true }
        #endif
        if hasAudio { return [("Play mine back", false, "play", { [weak self] in self?.playMine(t) })] }
        guard sung(t) else { return [] }
        return [("Play it re-sung", false, "play", { [weak self] in self?.playHum(t, ambient: false) })]
    }

    private func revealButtons(_ t: Take) -> [ButtonSpec] {
        var b: [ButtonSpec] = []
        if sung(t) { b.append(("Play their hum", false, "play", { [weak self] in self?.playHum(t, ambient: false) })) }
        if t.after.result == nil, R.seatFor(step: t.after.step) == localSeat {
            b.append(("Your turn", true, nil, { [weak self] in self?.leaveReveal() }))
        }
        return b
    }

    private func leaveReveal() {
        guard mode == .reveal, let s = shownState else { return }
        audio.stop()
        SingItBackAudio.relax()
        mode = .idle
        guard isInputEnabled else { show(s); return }
        enterReady()
    }

    /// Their bubbles -> their sung line draws in time while the robot re-sings their contour -> their score.
    private func reveal(_ t: Take, completion: @escaping () -> Void) {
        clearBottom()
        table.removeAllChildren()
        staff?.alpha = 1; banner.alpha = 1; caption.alpha = 1; choir.alpha = 1
        setBanner("\(name(t.seat).uppercased()) · ROUND \(R.roundFor(step: t.step) + 1)", color: color(for: t.seat))
        setPhrase(t.phrase)
        setCaption(t.phrase, prefix: "THEIR PHRASE")
        staff?.popIn(stagger: 0.06, reduceMotion: reduceMotion)
        let sung = sung(t)
        setHint(sung ? Self.voiceHint : nil)
        let duration = Double(t.phrase.durationMs) / 1000 + 0.7
        let hum = sung && speed <= 1
        if hum { prepareHum(t) { _ in } }   // the voice warms up while the bubbles pop in
        let begin = { [weak self] in
            guard let self, self.mode == .reveal else { return }
            self.revealStart = CACurrentMediaTime()
            self.lastBounced = -1
            self.revealDrawing = sung
            self.run(.wait(forDuration: sung ? duration : 0.2)) { [weak self] in
                guard let self, self.mode == .reveal else { return }
                self.revealDrawing = false
                self.showTake(t, animated: true, buttons: self.revealButtons(t), completion: completion)
            }
        }
        run(.wait(forDuration: 0.6)) { [weak self] in
            guard let self, self.mode == .reveal else { return }
            guard hum else { begin(); return }
            // Their line draws in step with the hum: wait for it (first time: speech renders), at most 2.5 s.
            var begun = false
            self.prepareHum(t) { [weak self] d in
                guard let self, !begun, self.mode == .reveal else { return }
                begun = true
                if d != nil { self.playHum(t, ambient: true) }
                begin()
            }
            self.run(.wait(forDuration: 2.5)) { if !begun { begun = true; begin() } }
        }
    }

    // MARK: The take card (own result / friend's reveal)

    /// Only a sung take has a recording in the chat (skips / interrupted rounds don't).
    private static let voiceHint = "Their recording is in the chat — tap it to listen"

    /// My take's recording goes out with this turn (it exists: real takes, or a Lab demo take).
    private func recordingLine(_ t: Take) -> String? {
        var has = t.file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        #if DEBUG
        if t.samples != nil { has = true }
        #endif
        guard has, sung(t) else { return nil }
        return "Your recording goes to the chat for \(name(1 - t.seat))"
    }

    /// The take's contour as a line in the phrase's key and time (the score's key shift and start offset removed).
    private func linePoints(_ t: Take, upTo limit: Double = .infinity) -> [(ms: Double, tenths: Double?)] {
        guard let f = R.features(of: t.move), let staff else { return [] }
        var out: [(ms: Double, tenths: Double?)] = []
        for (i, level) in f.contour.enumerated() {
            let ms = Double(f.contourStart + i * SingItBackFeatures.contourStepMs - t.score.offset)
            guard ms <= limit else { break }
            guard let p = f.contourPitch(level), let target = staff.targetTenths(at: ms) else { out.append((ms, nil)); continue }
            var v = Double(p - t.score.shift)
            while v - target > 90 { v -= 120 }
            while target - v > 90 { v += 120 }
            out.append((ms, v))
        }
        return out
    }

    private func showTake(_ t: Take, animated: Bool, buttons spec: [ButtonSpec], completion: (() -> Void)? = nil) {
        guard let staff else { completion?(); return }
        clearBottom()
        table.removeAllChildren()
        staff.alpha = 1; banner.alpha = 1; caption.alpha = 1
        choir.run(.fadeAlpha(to: 0, duration: animated ? 0.25 : 0))
        let round = R.roundFor(step: t.step)
        let mine = t.seat == localSeat
        setBanner(mine ? "ROUND \(round + 1) · YOUR TAKE" : "\(name(t.seat).uppercased()) · ROUND \(round + 1)",
                  color: mine ? Theme.P.text : color(for: t.seat))
        if staff.phrase != t.phrase { setPhrase(t.phrase) }
        setCaption(t.phrase, prefix: mine ? nil : "THEIR PHRASE")
        staff.showAll()
        staff.setPlayhead(ms: nil)
        staff.setLine(linePoints(t))
        staff.showResults(t.score.notes, animated: animated, glide: sung(t) ? t.score.glide : -1)
        setHint(mine ? recordingLine(t) : (sung(t) ? Self.voiceHint : nil))

        let kind = R.take(t.after, seat: t.seat, round: round)
        let cw = min(bottomRect.width - 20, 400), ch = cardHeight
        let card = SKSpriteNode(texture: SingItBackArt.cardTexture(CGSize(width: cw, height: ch)))
        card.size = CGSize(width: cw, height: ch)
        card.position = CGPoint(x: bottomRect.midX, y: cardTop - ch / 2)
        cardNode.addChild(card)
        let left = -cw / 2 + 18
        // Header: whose take + the round summary.
        let other = 1 - t.seat
        let h1 = SingItBackArt.label(SingItBackArt.text(mine ? "YOUR TAKE" : "THEIR TAKE", 11, .bold,
                                                        Theme.P.textDim, kern: 1.4), align: .left)
        h1.position = CGPoint(x: left, y: ch / 2 - 18)
        card.addChild(h1)
        var summary = "TOTAL \(R.total(t.after, seat: t.seat))"
        if let op = R.points(t.after, seat: other, round: round) {
            summary = "\(other == localSeat ? "YOU" : name(other).uppercased()) \(op) · " + summary
        }
        let h2 = SingItBackArt.label(SingItBackArt.text(summary, 11, .bold, Theme.P.textFaint, kern: 1.0), align: .right)
        h2.position = CGPoint(x: cw / 2 - 18, y: ch / 2 - 18)
        card.addChild(h2)

        // Big score + verdict (left), the three bars (right).
        let score = t.score.total
        func bigText(_ v: Int, final: Bool) -> NSAttributedString {
            SingItBackArt.text("\(v)", 46, .heavy, final && score >= 90 ? Theme.P.gold : Theme.P.text, rounded: true)
        }
        let big = SingItBackArt.label(bigText(animated ? 0 : score, final: !animated), align: .left)
        big.position = CGPoint(x: left - 2, y: ch / 2 - 58)
        card.addChild(big)
        let verdict = SingItBackArt.label(SingItBackArt.text(R.verdict(score, take: kind, glide: t.score.glide), 15, .bold,
                                                             score >= 90 ? Theme.P.gold : SingItBackArt.accent), align: .left)
        verdict.position = CGPoint(x: left, y: ch / 2 - 93)
        card.addChild(verdict)
        let barX = cw * 0.03, barW = cw / 2 - barX - 18
        let parts = [("PITCH", t.score.pitch), ("RHYTHM", t.score.rhythm), ("SOUND", t.score.words)]
        var fills: [(SKSpriteNode, CGFloat)] = []
        for (i, (label, value)) in parts.enumerated() {
            let y = ch / 2 - 38 - CGFloat(i) * 22
            let l = SingItBackArt.label(SingItBackArt.text(label, 9, .bold, Theme.P.textDim, kern: 1.1), align: .left)
            l.position = CGPoint(x: barX, y: y + 6)
            card.addChild(l)
            let v = SingItBackArt.label(SingItBackArt.text("\(value)", 11, .bold, Theme.P.text, mono: true), align: .right)
            v.position = CGPoint(x: barX + barW, y: y + 6)
            card.addChild(v)
            let track = SKSpriteNode(texture: SingItBackArt.barTrack(CGSize(width: barW.rounded(), height: 6)))
            track.size = CGSize(width: barW, height: 6)
            track.anchorPoint = CGPoint(x: 0, y: 0.5)
            track.position = CGPoint(x: barX, y: y - 5)
            track.zPosition = 1
            card.addChild(track)
            let fill = SKSpriteNode(color: [SingItBackArt.vowelColor(.ee), SingItBackArt.vowelColor(.eh), SingItBackArt.vowelColor(.ah)][i],
                                    size: CGSize(width: max(3, barW * CGFloat(value) / 100), height: 6))
            fill.anchorPoint = CGPoint(x: 0, y: 0.5)
            fill.position = track.position
            fill.zPosition = 2
            card.addChild(fill)
            fills.append((fill, fill.size.width))
        }
        // Buttons along the bottom of the card.
        let n = CGFloat(spec.count)
        if n > 0 {
            let bw = min(220, (cw - 36 - (n - 1) * 10) / n)
            let total = bw * n + (n - 1) * 10
            for (i, b) in spec.enumerated() {
                let x = -total / 2 + bw / 2 + CGFloat(i) * (bw + 10)
                addButton(b.title, primary: b.primary, icon: b.icon, at: CGPoint(x: x, y: -ch / 2 + 26), width: bw, height: 38,
                          parent: card, action: b.action)
            }
        }
        guard animated else { completion?(); return }

        card.alpha = 0
        card.setScale(0.96)
        card.run(.group([.fadeIn(withDuration: 0.25), Motion.springScale(to: 1, duration: 0.5, damping: 0.75)]))
        verdict.alpha = 0
        for (fill, full) in fills {
            fill.size.width = 3
            fill.run(.sequence([.wait(forDuration: 0.25), .customAction(withDuration: 0.9) { node, e in
                let k = 1 - pow(1 - Double(min(1, e / 0.9)), 3)
                (node as? SKSpriteNode)?.size.width = 3 + (full - 3) * CGFloat(k)
            }]))
        }
        for b in buttons { b.node.alpha = 0; b.node.run(.sequence([.wait(forDuration: 0.5), .fadeIn(withDuration: 0.25)])) }
        let dur = 0.4 + Double(score) / 100 * 0.9
        big.run(.sequence([.wait(forDuration: 0.2), Motion.count(from: 0, to: Double(score), duration: dur) { [weak big] v in
            big?.attributedText = bigText(Int(v.rounded()), final: false)
        }])) { [weak self, weak big, weak verdict] in
            guard let self else { completion?(); return }
            big?.attributedText = bigText(score, final: true)
            verdict?.alpha = 1
            if !self.reduceMotion {
                verdict?.setScale(0.6)
                verdict?.run(Motion.springScale(to: 1, duration: 0.45, damping: 0.55))
            }
            if score >= 90 {
                self.confetti()
                self.hapticNotify(.success)
            } else {
                self.haptic(.medium)
            }
            self.run(.wait(forDuration: 0.4)) { completion?() }
        }
    }

    /// Display-only confetti (system random is fine here: it never touches the rules).
    private func confetti() {
        guard !reduceMotion else { return }
        let colors = [Theme.P.gold, SingItBackArt.accent, SingItBackArt.vowelColor(.ee), SingItBackArt.vowelColor(.eh), Theme.P.text]
        let area = playArea
        for i in 0..<40 {
            let c = SKSpriteNode(color: colors[i % colors.count], size: CGSize(width: .random(in: 4...7), height: .random(in: 7...11)))
            c.position = CGPoint(x: .random(in: area.minX...area.maxX), y: area.maxY + 10)
            c.zRotation = .random(in: 0...(2 * .pi))
            fx.addChild(c)
            let d = Double.random(in: 1.3...2.1)
            let fall = SKAction.moveBy(x: .random(in: -50...50), y: -(area.height * .random(in: 0.55...0.95)), duration: d)
            fall.timingMode = .easeIn
            c.run(.sequence([.wait(forDuration: .random(in: 0...0.35)),
                             .group([fall, .rotate(byAngle: .random(in: -8...8), duration: d),
                                     .sequence([.wait(forDuration: d * 0.6), .fadeOut(withDuration: d * 0.4)])]),
                             .removeFromParent()]))
        }
        Motion.burst(at: CGPoint(x: bottomRect.midX - 90, y: cardTop - 58), in: fx, colors: colors, count: 22, radius: 70, dotSize: 3, zPosition: 0)
    }

    // MARK: Playback (demo / a robot hum of a take / my recording)

    /// Their take re-sung by the round's voice (`prepareHum`), as soon as it's ready.
    private func playHum(_ t: Take, ambient: Bool, started: ((Bool) -> Void)? = nil) {
        audio.stop()
        prepareHum(t) { [weak self] d in
            guard let self, let d, self.mode == .reveal || self.mode == .result, self.shownTake == nil || self.shownTake?.step == t.step else {
                started?(false); return
            }
            SingItBackAudio.setSession(ambient ? .ambient : .playback)
            self.playing = .hum(t)
            let ok = self.audio.play(samples: d.x, sampleRate: d.rate) { [weak self] in
                MainActor.assumeIsolated { self?.playbackEnded() }
            }
            if !ok { self.playing = nil }
            self.refreshHint()
            started?(ok)
        }
    }

    private func playMine(_ t: Take) {
        audio.stop()
        SingItBackAudio.setSession(.playback)
        playing = .mine(t)
        var ok = false
        #if DEBUG
        if let s = t.samples {
            ok = audio.play(samples: s.x, sampleRate: s.rate) { [weak self] in MainActor.assumeIsolated { self?.playbackEnded() } }
        }
        #endif
        if !ok, let file = t.file {
            ok = audio.play(file: file) { [weak self] in MainActor.assumeIsolated { self?.playbackEnded() } }
        }
        if !ok { playing = nil }
        refreshHint()
    }

    private func playbackEnded() {
        playing = nil
        refreshHint()
        staff?.setPlayhead(ms: nil)
        for m in mouths { m.yScale = 1 }
        if mode != .demo && mode != .intro && mode != .ready { SingItBackAudio.relax() }
    }

    /// Staff time (ms) of a robot hum playing `at` seconds in.
    private func humMs(_ t: Take, at: Double) -> Double? {
        guard let first = R.features(of: t.move)?.notes.first else { return nil }
        return Double(first.on) + (at - SingItBackSinger.humLeadIn) * 1000 - Double(t.score.offset)
    }

    override func update(_ currentTime: TimeInterval) {
        let now = CACurrentMediaTime()
        switch mode {
        case .countIn:
            tickCountdown(now)
            _ = recorder?.drainReadings()
        case .recording:
            updateRecording(now)
        default:
            break
        }
        if revealDrawing, mode == .reveal, let t = shownTake, let staff {
            // The friend's line draws in real time (in step with their hum when it plays).
            var ms = (now - revealStart) * 1000 * Double(speed) - 300
            if case .hum(let h)? = playing, let at = audio.time, let m = humMs(h, at: at) { ms = m }
            staff.setLine(linePoints(t, upTo: ms))
            staff.setPlayhead(ms: ms)
            // Karaoke for their phrase too: the bubble being sung hops, its word pops up big.
            if let i = staff.noteIndex(at: ms), i != lastBounced {
                lastBounced = i
                staff.bounce(i)
                showNowWord(i)
            }
        }
        guard let playing, let at = audio.time, let staff else { return }
        switch playing {
        case .demo:
            #if DEBUG
            if let f = freezeDemoAt, at >= f { freezeDemoAt = nil; demoFrozen = true; isPaused = true }
            #endif
            let ms = (at - SingItBackSinger.leadIn) * 1000
            staff.setPlayhead(ms: ms)
            if let i = staff.noteIndex(at: ms), i != lastBounced {
                lastBounced = i
                staff.bounce(i)
                let r = robots[i % robots.count]
                r.run(.sequence([.moveBy(x: 0, y: 5, duration: 0.08), .moveBy(x: 0, y: -5, duration: 0.22)]))
                showNowWord(i)
            }
            let lv = CGFloat(audio.level(at: at))
            for m in mouths { m.yScale = 1 + lv * 3.2 }
        case .hum(let t):
            if !revealDrawing, let ms = humMs(t, at: at) { staff.setPlayhead(ms: ms) }
            if mouths.count > 1 { mouths[1].yScale = 1 + CGFloat(audio.level(at: at)) * 3.2 }
        case .mine(let t):
            staff.setPlayhead(ms: at * 1000 - Double(R.leadMs) - Double(t.score.offset))
        }
    }

    // MARK: Final table

    private func showFinal(_ s: R.State, animated: Bool) {
        cancelIntro()
        mode = .final
        clearBottom()
        setHint(nil)
        table.removeAllChildren()
        let fade: (SKNode?) -> Void = { n in
            guard let n else { return }
            if animated { n.run(.fadeAlpha(to: 0, duration: 0.3)) } else { n.alpha = 0 }
        }
        fade(staff); fade(caption); fade(banner); fade(choir)
        let area = playArea
        let topY = area.maxY - 8
        let bottomY = min(area.minY + Self.panelZone + 40, topY - 250)
        let regionH = topY - bottomY
        let cw = min(area.width - 28, 360)
        let rows = R.rounds
        let rh = min(46, max(34, (regionH - 80) / 5))
        let ch = 62 + rh * CGFloat(rows + 2) + 14
        let card = SKSpriteNode(texture: SingItBackArt.cardTexture(CGSize(width: cw, height: ch)))
        card.size = CGSize(width: cw, height: ch)
        let cy = min(topY - ch / 2, bottomY + regionH / 2)
        table.position = CGPoint(x: area.midX, y: cy)
        table.addChild(card)
        func label(_ t: String, _ size: CGFloat, _ weight: UIFont.Weight, _ c: UIColor, x: CGFloat, y: CGFloat,
                   align: SKLabelHorizontalAlignmentMode = .center, kern: CGFloat = 0, rounded: Bool = false) {
            let l = SingItBackArt.label(SingItBackArt.text(t, size, weight, c, kern: kern, rounded: rounded, mono: !rounded), align: align)
            l.position = CGPoint(x: x, y: y)
            l.zPosition = 2
            table.addChild(l)
        }
        let left = -cw / 2 + 18
        let cols: [CGFloat] = [-cw / 2 + cw * 0.53, -cw / 2 + cw * 0.81]
        let colW = cw * 0.27
        var y = ch / 2 - 24
        label("GAME OVER", 12, .bold, Theme.P.textDim, x: left, y: y, align: .left, kern: 1.8)
        label("HIGHEST TOTAL WINS", 10, .bold, Theme.P.textFaint, x: cw / 2 - 18, y: y, align: .right, kern: 1.4)
        y -= 34
        let winner: Seat? = { if case .win(let w)? = s.result { return w } else { return nil } }()
        if let w = winner {
            let laneH = rh * CGFloat(rows + 1) + 30
            let lane = SKShapeNode(rect: CGRect(x: -colW / 2, y: -laneH / 2, width: colW, height: laneH), cornerRadius: 14)
            lane.fillColor = color(for: w).withAlphaComponent(Theme.pick(0.2, 0.16))
            lane.strokeColor = color(for: w).withAlphaComponent(0.45)
            lane.lineWidth = 1
            lane.position = CGPoint(x: cols[w], y: y + 14 - laneH / 2)
            lane.zPosition = 1
            table.addChild(lane)
        }
        for seat in 0..<2 { label(name(seat), 14, .bold, color(for: seat), x: cols[seat], y: y) }
        for round in 0..<rows {
            y -= rh
            label("R\(round + 1)", 14, .bold, Theme.P.text, x: left, y: y + 7, align: .left)
            let rp = R.phrase(s, step: R.step(round: round, seat: 0))
            label("\(rp.syllable.text) + \(Self.arrows(rp))", 11, .semibold, Theme.P.textFaint, x: left, y: y - 9, align: .left)
            let p0 = R.points(s, seat: 0, round: round) ?? 0, p1 = R.points(s, seat: 1, round: round) ?? 0
            for seat in 0..<2 {
                let pts = seat == 0 ? p0 : p1
                let better = pts > (seat == 0 ? p1 : p0)
                let kind = R.take(s, seat: seat, round: round)
                let c = pts >= 90 ? Theme.P.gold : (better ? Theme.P.text : Theme.P.textDim)
                label(kind == .sung ? "\(pts)" : "0", 19, better ? .heavy : .semibold, c, x: cols[seat], y: y + 5, rounded: true)
                let v = R.verdict(pts, take: kind)
                label(v.count > 17 ? String(v.prefix(16)) + "…" : v, 9, .semibold, Theme.P.textFaint, x: cols[seat], y: y - 12)
            }
        }
        y -= rh * 0.6
        let rule = SKSpriteNode(color: Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.08)), size: CGSize(width: cw - 32, height: 1))
        rule.position = CGPoint(x: 0, y: y)
        rule.zPosition = 2
        table.addChild(rule)
        y -= rh * 0.65
        label("TOTAL", 12, .bold, Theme.P.textDim, x: left, y: y, align: .left, kern: 1.6)
        for seat in 0..<2 {
            label("\(R.total(s, seat: seat))", 26, .heavy, winner == seat ? Theme.P.gold : Theme.P.text, x: cols[seat], y: y, rounded: true)
        }
        if winner == nil { label("DRAW · SAME TOTAL", 10, .bold, Theme.P.textDim, x: 0, y: y - 24, kern: 1.4) }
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

    // MARK: DEBUG demos (Lab screenshots; never need a microphone)

    #if DEBUG
    private var demoDone = false

    /// A synthesized "human" take of `p` cut to the recording window: another voice and key, sloppy timing;
    /// `goofy` = wrong notes and vowels.
    private static func syntheticTake(_ p: SingItBackPhrase, goofy: Bool) -> (x: [Float], rate: Double) {
        var st = SingItBackVoice.Style.woman
        st.transpose = goofy ? 3 : -5
        st.jitterMs = goofy ? 140 : 40
        st.vibratoDepth = 0.3
        st.leadIn = Double(R.leadMs) / 1000
        st.tail = 2
        let rate = 16000.0
        var notes = SingItBackVoice.performance(of: p, style: st)
        if goofy {
            var rng = SeededRandom(raw: 4)
            for i in notes.indices {
                notes[i].midi += Double(rng.int(in: -6...6))
                notes[i].vowel = SingItBackVowel(rawValue: rng.int(5)) ?? .ah
                notes[i].legs = []          // ...and no swoosh at all
            }
        }
        var x = SingItBackVoice.render(notes, style: st, sampleRate: rate)
        let n = Int(Double(R.leadMs + p.durationMs + R.tailMs) / 1000 * rate)
        if x.count > n { x.removeLast(x.count - n) } else { x += [Float](repeating: 0, count: n - x.count) }
        return (x, rate)
    }

    private func runDemoIfNeeded() {
        guard !demoDone, let demo = UserDefaults.standard.string(forKey: "singItBackDemo") else { return }
        demoDone = true
        demoMode = true
        demoFreeze = UserDefaults.standard.bool(forKey: "singItBackFreeze")
        run(.wait(forDuration: 0.6)) { [weak self] in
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
            let freeze = self.demoFreeze
            switch demo {
            case "phrase", "demo":
                // `-singItBackRound 1|2|3` picks the round (default: the match's current one).
                let round = UserDefaults.standard.integer(forKey: "singItBackRound")
                let s1 = (1...R.rounds).contains(round) ? advance(s0, to: R.step(round: round - 1, seat: me)) : s0
                self.shownState = s1
                self.startIntro(s1)
                if freeze {
                    let p = R.phrase(s1, step: s1.step)
                    if demo == "phrase" {
                        self.run(.wait(forDuration: 1.5 + 0.11 * Double(p.notes.count) + 0.6)) { [weak self] in self?.isPaused = true }
                    } else {
                        self.freezeDemoAt = SingItBackSinger.leadIn + Double(p.durationMs) / 1000 * 0.55   // mid-song
                    }
                }
            case "countin", "recording", "analysis", "verdict":
                // Round 2 (more notes) for the singing screens.
                let s = advance(s0, to: R.step(round: 1, seat: me))
                let p = R.phrase(s, step: s.step)
                self.cancelIntro()
                self.shownState = s
                self.liveStep = s.step
                self.setPhrase(p)
                self.staff?.showAll()
                self.setBanner("ROUND 2 · YOUR TURN", color: self.color(for: me))
                self.mode = .ready
                if demo == "countin" { self.startCountIn(); return }
                self.setHint("Warming up the demo singer…")
                let goofy = demo == "verdict"
                Self.renderQueue.async {
                    let take = Self.syntheticTake(p, goofy: goofy)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            self.fakeTake = take
                            if demo == "recording" {
                                self.startCountIn()
                                self.countBase = nil
                                self.go(at: CACurrentMediaTime() + 0.2)
                            } else {
                                self.mode = .recording
                                self.goTime = CACurrentMediaTime()
                                self.finishRecording()
                            }
                        }
                    }
                }
            case "reveal":
                let friend = 1 - me
                let before = advance(s0, to: R.step(round: 1, seat: friend))
                let p = R.phrase(before, step: before.step)
                Self.renderQueue.async {
                    let take = Self.syntheticTake(p, goofy: false)
                    let f = SingItBackAnalyzer.analyze(samples: take.x, sampleRate: take.rate, phraseStartMs: R.leadMs)
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated {
                            let move = R.move(step: before.step, features: f)
                            let after = R.apply(move, by: friend, to: before)
                            self.shownState = after
                            self.animate(move, by: friend, from: before, to: after, isReplay: true) {}
                            if freeze {
                                self.run(.wait(forDuration: 0.6 + Double(p.durationMs) / 1000 * 0.75)) { self.isPaused = true }
                            }
                        }
                    }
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

/// Anti-redo: a round is committed at GO. "seed.step" -> {at: epoch seconds, m: the analysed Move as JSON once the take
/// was heard}. If my turn opens with an entry and no live take in this stage (Messages killed mid-round), the round is
/// not offered again: a saved take is sent as is, otherwise it counts as 0. Cleared when an own move for the step
/// animates; entries > 7 days are pruned on write.
enum SingItBackRoundStore {
    private static let storeKey = "singItBack.rounds"

    static func key(_ s: SingItBackRules.State, _ step: Int) -> String { "\(s.seed).\(step)" }

    private static func all() -> [String: [String: Any]] {
        (UserDefaults.standard.dictionary(forKey: storeKey) as? [String: [String: Any]]) ?? [:]
    }

    private static func write(_ d: [String: [String: Any]]) {
        let cutoff = Date().timeIntervalSince1970 - 7 * 86_400
        UserDefaults.standard.set(d.filter { (($0.value["at"] as? Double) ?? 0) > cutoff }, forKey: storeKey)
    }

    static func started(_ key: String) -> Bool { all()[key] != nil }

    static func begin(_ key: String) {
        var d = all()
        d[key] = ["at": Date().timeIntervalSince1970]
        write(d)
    }

    static func save(_ key: String, move: SingItBackRules.Move) {
        guard let json = try? JSONEncoder().encode(move) else { return }
        var d = all()
        d[key] = ["at": Date().timeIntervalSince1970, "m": String(decoding: json, as: UTF8.self)]
        write(d)
    }

    static func savedMove(_ key: String) -> SingItBackRules.Move? {
        guard let text = all()[key]?["m"] as? String else { return nil }
        return try? JSONDecoder().decode(SingItBackRules.Move.self, from: Data(text.utf8))
    }

    static func clear(_ key: String) {
        var d = all()
        guard d[key] != nil else { return }
        d[key] = nil
        write(d)
    }
}
