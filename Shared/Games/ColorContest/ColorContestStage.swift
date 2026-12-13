import SpriteKit
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import UIKit

/// Presents the system photo picker (works inside the Messages extension, no permission prompt).
final class ColorContestPickerCoordinator: NSObject, PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
    var onCancel: (() -> Void)?
    var onChosen: (() -> Void)?
    var onImage: ((UIImage?) -> Void)?
    private var token = 0

    func makePicker() -> PHPickerViewController {
        token += 1
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        config.preferredAssetRepresentationMode = .current
        let vc = PHPickerViewController(configuration: config)
        vc.delegate = self
        if let sheet = vc.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.largestUndimmedDetentIdentifier = .medium
        }
        vc.presentationController?.delegate = self
        return vc
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        let t = token
        guard let provider = results.first?.itemProvider else {
            onCancel?()
            return
        }
        let deliver: (UIImage?) -> Void = { [weak self] image in
            DispatchQueue.main.async {
                guard let self, self.token == t else { return }
                self.onImage?(image)
            }
        }
        let type = UTType.image.identifier
        if provider.hasItemConformingToTypeIdentifier(type) {
            onChosen?()
            // A downsampled decode straight from the file: a 48 MP photo never becomes a 200 MB bitmap
            // (the Messages extension has a tight memory budget).
            provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
                if let url, let img = Self.thumbnail(url, maxPixel: 1024) { deliver(img); return }
                Self.loadObject(provider, deliver)
            }
        } else if provider.canLoadObject(ofClass: UIImage.self) {
            onChosen?()
            Self.loadObject(provider, deliver)
        } else {
            onCancel?()
        }
    }

    private static func loadObject(_ provider: NSItemProvider, _ deliver: @escaping (UIImage?) -> Void) {
        guard provider.canLoadObject(ofClass: UIImage.self) else { deliver(nil); return }
        provider.loadObject(ofClass: UIImage.self) { object, _ in deliver(object as? UIImage) }
    }

    /// EXIF-oriented thumbnail, longest side <= `maxPixel`.
    static func thumbnail(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { onCancel?() }
}

/// Rendering + input for Color Contest. Screens: round intro (hero swatch + countdown ring), photo analysis
/// (photo -> dot grid -> diagonal wave + counter), reveal (both grids + round result), sealed card (friend picked,
/// your turn), waiting, final summary.
final class ColorContestStage: GameStage<ColorContestRules> {
    typealias R = ColorContestRules

    private enum Screen { case blank, intro, picking, reading, analysis, reveal, sealed, waiting, final }

    private let background = SKSpriteNode()
    private let ambient = SKSpriteNode()
    private var ambientHex: UInt32 = 0
    private var content = SKNode()
    private var screen: Screen = .blank
    private var screenRound = 0
    private var generation = 0

    // Timeline (driven in update by dt * speed, so Skip speeds it up and DEBUG can freeze it).
    private struct Tween { let start: Double; let duration: Double; let tick: (Double) -> Void }
    private var tweens: [Tween] = []
    private var events: [(at: Double, run: () -> Void)] = []
    private var clock: Double = 0
    private var lastTime: TimeInterval?
    private var animStart: Double = 0
    private var pendingCompletion: (() -> Void)?

    // Intro
    private var heroGroup: SKNode?
    private var ring: SKShapeNode?
    private var secondsLabel: ColorContestLabel?
    private var hintLabel: ColorContestLabel?
    private var introFade: [SKNode] = []
    private var heroRest = CGPoint.zero
    private var button: SKSpriteNode?
    private var buttonAction: (() -> Void)?
    private var timerStart: Double?
    private var timerKey: String?
    private var timerFired = false
    private var lastRingFrac: CGFloat = -1
    private var ringRadius: CGFloat = 0
    /// Hero group extent above / below its anchor (ring top, hex label bottom).
    private var heroExtent: (top: CGFloat, bottom: CGFloat) = (0, 0)

    // Picking
    private let picker = ColorContestPickerCoordinator()
    private var cached: ColorContestAnalysis?
    private var cachedMove: R.Move?

    private var viewer: Seat { localSeat ?? 0 }
    private var friendName: String {
        let f = 1 - viewer
        return f < playerNames.count && !playerNames[f].isEmpty ? playerNames[f] : "Friend"
    }

    // MARK: Debug flags (Lab)

    #if DEBUG
    private let dbg = UserDefaults.standard
    private var debugDemo: Bool { dbg.bool(forKey: "colorDemo") }
    private var debugAuto: Bool { dbg.bool(forKey: "colorDemoAuto") }
    private var debugImage: Int? { dbg.object(forKey: "colorDemoImage") == nil ? nil : dbg.integer(forKey: "colorDemoImage") }
    private var debugFreeze: Double? { dbg.object(forKey: "colorDemoFreeze") == nil ? nil : dbg.double(forKey: "colorDemoFreeze") }
    private var debugReplay: Int { dbg.integer(forKey: "colorReplayDemo") }
    private var debugReplayDone = false
    private var debugReplaying = false
    /// Stage instances created in this process (one per Lab hand-over) — `-colorReplayDemo` only runs on the
    /// first manual turn (instance autoTurns + 1) so autoplay turns are never hijacked.
    private static var instances = 0
    private var instance = 0
    private var debugReplayEligible: Bool { debugReplay > 0 && debugManualTurn }

    /// The first manual turn (`-autoTurns K` -> stage instance K + 1), or every turn without `-autoTurns`.
    private var debugManualTurn: Bool {
        dbg.object(forKey: "autoTurns") == nil || instance == dbg.integer(forKey: "autoTurns") + 1
    }

    /// `-colorDemoAreaHeight H` / `-colorDemoAreaWidth W`: lay out in a smaller play area (iPhone SE / Messages
    /// expanded checks on a big simulator). The area keeps its bottom edge and is centered horizontally.
    private var debugArea: CGRect? {
        let h = dbg.double(forKey: "colorDemoAreaHeight"), w = dbg.double(forKey: "colorDemoAreaWidth")
        guard h > 0 || w > 0 else { return nil }
        let a = playArea
        let ww = w > 0 ? min(a.width, CGFloat(w)) : a.width, hh = h > 0 ? min(a.height, CGFloat(h)) : a.height
        return CGRect(x: a.midX - ww / 2, y: a.minY, width: ww, height: hh)
    }
    #endif

    private var isFrozen: Bool {
        #if DEBUG
        // Freezes only on the first manual turn; with -colorReplayDemo only the debug replay freezes.
        guard let t = debugFreeze, debugManualTurn else { return false }
        let active = debugReplay > 0 ? debugReplaying : pendingCompletion != nil
        return active && clock - animStart >= t
        #else
        return false
        #endif
    }

    // MARK: Lifecycle

    override func setUp() {
        #if DEBUG
        Self.instances += 1
        instance = Self.instances
        #endif
        background.zPosition = -20
        addChild(background)
        ambient.zPosition = -10
        ambient.alpha = 0
        addChild(ambient)
        ambient.run(.repeatForever(.sequence([.scale(to: 1.05, duration: 3.2), .scale(to: 1.0, duration: 3.2)])))
        addChild(content)
        picker.onCancel = { [weak self] in self?.pickerCancelled() }
        picker.onChosen = { [weak self] in self?.pickerChosen() }
        picker.onImage = { [weak self] img in self?.pickerImage(img) }
    }

    override func layoutStage() {
        background.texture = ColorContestArt.background(size: size)
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        // Rebuild static screens for the new size (animations keep their layout).
        if pendingCompletion == nil, let s = shownState, screen != .picking, screen != .reading { render(s, animated: false) }
    }

    override func show(_ state: R.State) {
        let c = pendingCompletion
        pendingCompletion = nil
        render(state, animated: false)
        c?()
        #if DEBUG
        if debugReplayEligible, !debugReplayDone { debugReplayDone = true; runDebugReplay(state, count: debugReplay) }
        #endif
    }

    private func render(_ state: R.State, animated: Bool) {
        if state.result != nil || state.step >= R.order.count {
            buildFinal(state, animated: animated)
        } else if R.phase(of: state).activeSeat == viewer {
            buildIntro(state, animated: animated)
            if isInputEnabled { activateIntro(state) }
        } else {
            buildWaiting(state, animated: animated)
        }
    }

    override func inputEnabledChanged() {
        guard let s = shownState else { return }
        if isInputEnabled {
            #if DEBUG
            if debugReplaying { return }
            #endif
            guard pendingCompletion == nil else { return }
            guard s.result == nil, R.phase(of: s).activeSeat == viewer else { return }
            switch screen {
            case .intro where screenRound == R.currentRound(s): activateIntro(s)
            case .reveal:
                showButton(R.currentRound(s) >= 2 ? "Tiebreaker" : "Next round", primary: true) { [weak self] in
                    guard let self, let s = self.shownState else { return }
                    self.buildIntro(s, animated: true)
                    self.activateIntro(s)
                }
                #if DEBUG
                if debugAuto {
                    let gen = generation
                    at(1.6) { [weak self] in
                        guard let self, self.generation == gen, self.screen == .reveal, self.isInputEnabled else { return }
                        self.buttonAction?()
                    }
                }
                #endif
            default:
                buildIntro(s, animated: true)
                activateIntro(s)
            }
        } else {
            stopTimer()
            removeButton()
        }
    }

    // MARK: Timeline

    override func update(_ currentTime: TimeInterval) {
        let dt = lastTime.map { max(0, min(1.0 / 20, currentTime - $0)) } ?? 0
        lastTime = currentTime
        if !isFrozen { clock += dt * Double(speed) } else { content.speed = 0 }
        runTimeline()
        updateTimer()
    }

    private func runTimeline() {
        let gen = generation
        let snapshot = tweens
        tweens = []
        var keep: [Tween] = []
        for t in snapshot {
            let p = (clock - t.start) / t.duration
            if p < 0 { keep.append(t); continue }
            t.tick(min(1, p))
            if generation != gen { break }
            if p < 1 { keep.append(t) }
        }
        if generation == gen { tweens = keep + tweens }
        var guardCount = 0
        while guardCount < 64, let i = events.firstIndex(where: { $0.at <= clock }) {
            guardCount += 1
            let e = events.remove(at: i)
            e.run()
        }
    }

    private func tween(_ delay: Double, _ duration: Double, _ tick: @escaping (Double) -> Void) {
        tweens.append(Tween(start: clock + delay, duration: max(0.0001, duration), tick: tick))
    }

    private func at(_ delay: Double, _ run: @escaping () -> Void) { events.append((clock + delay, run)) }

    /// Replace the current screen (old content fades out).
    private func newScreen(animated: Bool) {
        generation += 1
        tweens.removeAll()
        events.removeAll()
        let old = content
        if animated {
            old.run(.sequence([.fadeOut(withDuration: 0.22), .removeFromParent()]))
        } else {
            old.removeFromParent()
        }
        content = SKNode()
        addChild(content)
        heroGroup = nil; ring = nil; secondsLabel = nil; hintLabel = nil; introFade = []
        button = nil; buttonAction = nil
        if animated { appear(content, delay: 0.12) }
    }

    /// DESIGN entrance: fade + scale 0.96 -> 1 + small rise.
    private func appear(_ node: SKNode, delay: Double = 0, duration: Double = 0.5, rise: CGFloat = 10) {
        let base = node.position
        node.alpha = 0
        node.position = CGPoint(x: base.x, y: base.y - rise)
        tween(delay, duration) { p in
            let k = Motion.spring(CGFloat(p), damping: 0.85, frequency: 1.6)
            node.alpha = CGFloat(min(1, p * 2.2))
            node.position = CGPoint(x: base.x, y: base.y - rise * (1 - k))
        }
    }

    private func popIn(_ node: SKNode, delay: Double = 0, duration: Double = 0.55, from: CGFloat = 0.9) {
        let target = node.xScale
        node.alpha = 0
        node.setScale(target * from)
        tween(delay, duration) { p in
            let k = Motion.spring(CGFloat(p), damping: 0.62, frequency: 1.8)
            node.alpha = CGFloat(min(1, p * 2.5))
            node.setScale(target * (from + (1 - from) * k))
        }
    }

    private func complete() {
        let c = pendingCompletion
        pendingCompletion = nil
        c?()
    }

    // MARK: Layout metrics

    private var area: CGRect {
        #if DEBUG
        if let a = debugArea { return a }
        #endif
        return playArea
    }
    private var headerY: CGFloat { area.maxY - 26 }
    private var panelTop: CGFloat { area.minY + Self.panelZone }
    private var bigSide: CGFloat {
        let avail = (headerY - 26) - (panelTop + 8) - 84 - 24
        return max(150, min(area.width - 64, avail, 330))
    }
    private var bigCenter: CGPoint { CGPoint(x: area.midX, y: headerY - 26 - 12 - bigSide / 2) }
    private var counterY: CGFloat { bigCenter.y - bigSide / 2 - 12 - 34 }
    private var smallSide: CGFloat { max(110, min((area.width - 40 - 14) / 2 - 16, bigSide * 0.8)) }
    /// Reveal composition (cards + labels + result, ~cardOuter + 150 tall) centered between header and panel zone.
    private var revealY: CGFloat {
        let outer = smallSide * 1.074, top = headerY - 26, bottom = panelTop + 8
        let slack = max(0, (top - bottom) - (outer + 150))
        return top - slack * 0.4 - outer / 2
    }
    private var leftX: CGFloat { area.midX - (smallSide + 16) / 2 - 7 }
    private var rightX: CGFloat { area.midX + (smallSide + 16) / 2 + 7 }
    private var buttonY: CGFloat { area.minY + 46 }

    // MARK: Ambient glow

    private func setAmbient(_ hex: UInt32, at point: CGPoint, side: CGFloat, alpha: CGFloat = 1) {
        ambient.position = point
        ambient.size = CGSize(width: side, height: side)
        if hex != ambientHex {
            ambientHex = hex
            ambient.texture = ColorContestArt.glow(hex, side: 256, strength: 0.42)
        }
        ambient.removeAction(forKey: "fade")
        ambient.run(.fadeAlpha(to: alpha, duration: 0.5), withKey: "fade")
    }

    // MARK: Intro

    private func buildIntro(_ state: R.State, animated: Bool) {
        newScreen(animated: animated)
        screen = .intro
        let round = R.currentRound(state)
        screenRound = round
        timerFired = false
        let sw = R.swatch(state, round: round)

        let top = area.maxY - 16, bottom = buttonY + 27 + 18
        let d = max(96, min(196, area.width * 0.48, (top - bottom) * 0.38))
        let ringR = d / 2 + 15
        let friendPicked = state.rounds[round].picks[1 - viewer] != nil
        let stackH: CGFloat = 14 + 22 + ringR * 2 + 26 + 34 + 6 + 18 + 18 + 20 + (friendPicked ? 18 + 30 : 0)
        var y = (top + bottom) / 2 + stackH / 2

        let caps = ColorContestLabel.caps(R.roundTitle(round), size: 12)
        caps.position = CGPoint(x: area.midX, y: y - 7)
        content.addChild(caps)
        y -= 14 + 22

        let group = SKNode()
        group.position = CGPoint(x: area.midX, y: y - ringR)
        heroRest = group.position
        content.addChild(group)
        heroGroup = group
        setAmbient(sw.hex, at: group.position, side: d * 3.6)

        let disc = SKSpriteNode(texture: ColorContestArt.disc(sw.hex, side: d))
        disc.size = CGSize(width: d, height: d)
        group.addChild(disc)
        let track = SKShapeNode(circleOfRadius: ringR)
        track.strokeColor = UIColor(white: 1, alpha: 0.12)
        track.lineWidth = 3
        track.fillColor = .clear
        track.zPosition = 1
        group.addChild(track)
        let r = SKShapeNode()
        r.strokeColor = UIColor(white: 1, alpha: 0.92)
        r.lineWidth = 3
        r.lineCap = .round
        r.fillColor = .clear
        r.zPosition = 1
        group.addChild(r)
        ring = r
        ringRadius = ringR
        lastRingFrac = -1
        setRing(1)
        let dark = ColorContestArt.luminance(sw.hex) > 0.55
        let secs = ColorContestLabel("\(R.roundSeconds)s", font: Theme.digits(min(30, d * 0.17), .semibold),
                                     color: dark ? Theme.Dusk.ink.withAlphaComponent(0.75) : UIColor(white: 1, alpha: 0.92))
        secs.zPosition = 2
        group.addChild(secs)
        secondsLabel = secs

        // Name + hex ride along with the hero when the picker sheet is up.
        let name = ColorContestLabel(sw.name, font: Theme.pro(30, .bold))
        name.fit(area.width - 48)
        name.position = CGPoint(x: 0, y: -ringR - 26 - 17)
        group.addChild(name)
        let hex = ColorContestLabel(sw.hexString, font: Theme.mono(15, .medium), color: UIColor(white: 1, alpha: 0.5), kern: 0.5)
        hex.position = CGPoint(x: 0, y: name.position.y - 17 - 6 - 9)
        group.addChild(hex)
        heroExtent = (ringR + 2, -(hex.position.y - 10))
        y -= ringR * 2 + 26 + 34 + 6 + 18 + 18

        let hint = ColorContestLabel("Pick the photo with the most of this color", font: Theme.pro(15, .regular),
                                     color: UIColor(white: 1, alpha: 0.7))
        hint.position = CGPoint(x: area.midX, y: y - 10)
        content.addChild(hint)
        hintLabel = hint
        introFade = [hint, caps]
        y -= 20

        if friendPicked {
            let chip = makeChip("\(friendName) has picked theirs", dot: Theme.Dusk.mint)
            chip.position = CGPoint(x: area.midX, y: y - 18 - 15)
            content.addChild(chip)
            introFade.append(chip)
        }
        if animated {
            popIn(group, delay: 0.1, duration: 0.6, from: 0.86)
        }
    }

    private func makeChip(_ text: String, dot: UIColor) -> SKNode {
        let node = SKNode()
        let label = ColorContestLabel(text, font: Theme.pro(13, .semibold), color: UIColor(white: 1, alpha: 0.8))
        let w = label.frame.width + 44
        let bg = SKSpriteNode(texture: ColorContestArt.pill(size: CGSize(width: w, height: 30), primary: false))
        bg.size = CGSize(width: w, height: 30)
        node.addChild(bg)
        let dotNode = SKShapeNode(circleOfRadius: 3.5)
        dotNode.fillColor = dot
        dotNode.strokeColor = .clear
        dotNode.position = CGPoint(x: -w / 2 + 17, y: 0)
        dotNode.zPosition = 1
        node.addChild(dotNode)
        label.position = CGPoint(x: 8, y: 0)
        label.zPosition = 1
        node.addChild(label)
        return node
    }

    private func setRing(_ frac: CGFloat) {
        guard let ring, abs(frac - lastRingFrac) > 0.0005 else { return }
        lastRingFrac = frac
        let path = CGMutablePath()
        if frac > 0.001 {
            path.addArc(center: .zero, radius: max(1, ringRadius), startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * frac, clockwise: true)
        }
        ring.path = path
        ring.strokeColor = frac < 10.0 / 45 ? Theme.Dusk.rose : UIColor(white: 1, alpha: 0.92)
    }

    /// The local player may act: start (or resume) the round's 45 s, offer the button.
    private func activateIntro(_ state: R.State) {
        guard screen == .intro else { return }
        let round = screenRound
        let key = "\(state.seed).\(round).\(viewer)"
        timerKey = key
        let now = Date().timeIntervalSince1970
        var start = Self.storedStart(key) ?? now
        #if DEBUG
        if debugDemo { start = now }
        #endif
        if start >= now { start = now; Self.storeStart(key, now) }
        timerStart = start
        showButton("Choose a photo", primary: true) { [weak self] in self?.choosePhoto() }
        #if DEBUG
        if debugAuto {
            let gen = generation
            at(1.3) { [weak self] in
                guard let self, self.generation == gen, self.screen == .intro else { return }
                self.choosePhoto()
            }
        }
        #endif
    }

    private func stopTimer() {
        timerStart = nil
    }

    private func updateTimer() {
        guard let start = timerStart, screen == .intro || screen == .picking || screen == .reading else { return }
        let remaining = Double(R.roundSeconds) - (Date().timeIntervalSince1970 - start)
        setRing(CGFloat(max(0, min(1, remaining / Double(R.roundSeconds)))))
        secondsLabel?.string = "\(max(0, Int(remaining.rounded(.up))))s"
        if !timerFired, remaining <= (screen == .reading ? -1 : 0) {
            timerFired = true
            timeOut()
        }
    }

    private func elapsedMillis() -> Int {
        guard let s = timerStart else { return 0 }
        let ms = (Date().timeIntervalSince1970 - s) * 1000
        return ms.isFinite ? max(0, Int(ms)) : 0
    }

    private func timeOut() {
        guard isInputEnabled else { return }
        if hostViewController?.presentedViewController is PHPickerViewController {
            hostViewController?.dismiss(animated: true)
        }
        haptic(.medium)
        hintLabel?.string = "Time's up"
        clearTimerKey()
        let move = R.timeoutMove()
        cached = nil
        cachedMove = nil
        submit(move)
    }

    private func clearTimerKey() {
        if let k = timerKey { Self.storeStart(k, nil) }
    }

    /// Round start times ("seed.round.seat" -> epoch seconds), so closing and reopening doesn't reset the 45 s.
    private static let startsKey = "colorContest.roundStarts"

    private static func storedStart(_ key: String) -> Double? {
        (UserDefaults.standard.dictionary(forKey: startsKey) as? [String: Double])?[key]
    }

    private static func storeStart(_ key: String, _ value: Double?) {
        var all = (UserDefaults.standard.dictionary(forKey: startsKey) as? [String: Double]) ?? [:]
        // Abandoned rounds are forgotten after a week.
        let cutoff = Date().timeIntervalSince1970 - 7 * 86_400
        all = all.filter { $0.value > cutoff }
        all[key] = value
        UserDefaults.standard.set(all, forKey: startsKey)
    }

    // MARK: Buttons + touches

    private func showButton(_ title: String, primary: Bool, action: @escaping () -> Void) {
        removeButton()
        let w = min(280, area.width - 64), h: CGFloat = 54
        let b = SKSpriteNode(texture: ColorContestArt.pill(size: CGSize(width: w, height: h), primary: primary))
        b.size = CGSize(width: w, height: h)
        b.position = CGPoint(x: area.midX, y: buttonY)
        b.zPosition = 20
        let l = ColorContestLabel(title, font: Theme.pro(17, .semibold), color: primary ? Theme.Dusk.ink : .white)
        l.zPosition = 1
        b.addChild(l)
        content.addChild(b)
        appear(b, delay: 0.05, duration: 0.45, rise: 12)
        button = b
        buttonAction = action
    }

    private func removeButton() {
        guard let b = button else { return }
        button = nil
        buttonAction = nil
        b.run(.sequence([.group([.fadeOut(withDuration: 0.18), .scale(to: 0.98, duration: 0.18)]), .removeFromParent()]))
    }

    private func buttonHit(_ touches: Set<UITouch>) -> Bool {
        guard let b = button, let t = touches.first else { return false }
        return b.frame.insetBy(dx: -8, dy: -10).contains(t.location(in: content))
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if buttonHit(touches) { button?.run(.scale(to: 0.97, duration: 0.08)) }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        button?.run(.scale(to: 1, duration: 0.12))
        if isInputEnabled, buttonHit(touches), let a = buttonAction { a() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        button?.run(.scale(to: 1, duration: 0.12))
    }

    // MARK: Picking

    private func choosePhoto() {
        guard isInputEnabled, screen == .intro, let s = shownState else { return }
        haptic(.light)
        #if DEBUG
        if debugDemo { demoPick(s); return }
        #endif
        guard let host = hostViewController else { return }
        host.present(picker.makePicker(), animated: true)
        enterPicking()
    }

    /// Hero shrinks into the visible top part while the sheet (medium detent) covers the bottom.
    private func enterPicking() {
        guard heroGroup != nil else { return }
        screen = .picking
        removeButton()
        let visibleBottom = size.height * 0.5 + 14
        let scale: CGFloat = 0.6
        let top = heroExtent.top * scale, bottom = heroExtent.bottom * scale
        // Center the shrunken hero (ring + name + hex) in the strip above the sheet.
        let mid = (area.maxY - 8 + visibleBottom) / 2
        let targetY = mid - (top - bottom) / 2
        moveHero(to: CGPoint(x: area.midX, y: targetY), scale: scale, fadeOthers: true)
    }

    private func moveHero(to target: CGPoint, scale: CGFloat, fadeOthers: Bool) {
        guard let g = heroGroup else { return }
        let from = g.position, s0 = g.xScale
        let fades = introFade
        let a0 = fades.first?.alpha ?? 1
        tween(0, 0.55) { p in
            let k = Motion.spring(CGFloat(p), damping: 0.86, frequency: 1.5)
            g.position = CGPoint(x: from.x + (target.x - from.x) * k, y: from.y + (target.y - from.y) * k)
            g.setScale(s0 + (scale - s0) * k)
            for n in fades { n.alpha = a0 + ((fadeOthers ? 0 : 1) - a0) * CGFloat(min(1, p * 2)) }
        }
    }

    private func pickerCancelled() {
        guard screen == .picking else { return }
        screen = .intro
        moveHero(to: heroRest, scale: 1, fadeOthers: false)
        if isInputEnabled { showButton("Choose a photo", primary: true) { [weak self] in self?.choosePhoto() } }
    }

    private func pickerChosen() {
        guard screen == .picking else { return }
        screen = .reading
        moveHero(to: heroRest, scale: 1, fadeOthers: false)
        hintLabel?.string = "Reading colors…"
    }

    private func pickerImage(_ image: UIImage?) {
        guard screen == .reading || screen == .picking else { return }
        guard let image else {
            screen = .picking
            pickerCancelled()
            hintLabel?.string = "Couldn't open that photo — try another"
            return
        }
        startReading(image)
    }

    private func startReading(_ image: UIImage) {
        guard let s = shownState else { return }
        screen = .reading
        hintLabel?.string = "Reading colors…"
        let round = screenRound, gen = generation
        let target = R.swatch(s, round: round).hex
        DispatchQueue.global(qos: .userInitiated).async {
            let a = ColorContestAnalyzer.analyze(image, target: target)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == gen, self.screen == .reading, self.isInputEnabled, !self.timerFired else { return }
                let ms = self.elapsedMillis()
                if ms > R.maxMillis { self.timerFired = true; self.timeOut(); return }
                let move = a.move(ms: ms)
                self.cached = a
                self.cachedMove = move
                self.clearTimerKey()
                self.submit(move)
            }
        }
    }

    #if DEBUG
    /// `-colorDemo YES`: generated test photos instead of the picker. Seat 0 gets the best-matching scene,
    /// seat 1 the runner-up (close contests), unless `-colorDemoImage N` picks one.
    private func demoPick(_ s: R.State) {
        screen = .reading
        removeButton()
        hintLabel?.string = "Reading colors…"
        let target = R.swatch(s, round: screenRound).hex
        let fixed = debugImage, seat = viewer, round = screenRound
        DispatchQueue.global(qos: .userInitiated).async {
            let index: Int
            if let f = fixed { index = f } else {
                let scores = (0..<ColorContestAnalyzer.demoNames.count).map {
                    ColorContestAnalyzer.analyze(ColorContestAnalyzer.demoImage($0), target: target, keepSquare: false).cells
                }
                let ranked = scores.indices.sorted { scores[$0] > scores[$1] }
                index = ranked[(seat + round) % 2]
            }
            let img = ColorContestAnalyzer.demoImage(index)
            DispatchQueue.main.async { [weak self] in self?.startReading(img) }
        }
    }

    /// `-colorReplayDemo N`: the Lab never replays on one device, so replay the last N moves of the shown
    /// state like a friend's turn (sealed card / reveal paths).
    private func runDebugReplay(_ state: R.State, count: Int) {
        var states = [R.newMatch(MatchSetup(seed: state.seed, seats: 2))]
        var moves: [(R.Move, Seat)] = []
        for k in 0..<min(state.step, R.order.count) {
            let (round, seat) = R.order[k]
            guard let p = state.rounds[round].picks[seat] else { break }
            let m = R.Move(m: p.m, l: p.l, ms: p.ms)
            moves.append((m, seat))
            states.append(R.apply(m, by: seat, to: states[states.count - 1]))
        }
        let first = max(0, moves.count - count)
        guard first < moves.count else { return }
        debugReplaying = true
        func step(_ i: Int) {
            guard i < moves.count else {
                debugReplaying = false
                if isInputEnabled, let s = shownState { buildIntro(s, animated: true); activateIntro(s) }
                return
            }
            animate(moves[i].0, by: moves[i].1, from: states[i], to: states[i + 1], isReplay: true) { [weak self] in
                self?.at(0.3) { step(i + 1) }
            }
        }
        at(0.4) { step(first) }
    }
    #endif

    // MARK: Cards

    private final class Card {
        let node = SKNode()
        let grid: ColorContestDotGrid
        var photo: SKSpriteNode?
        let side: CGFloat
        init(grid: ColorContestDotGrid, side: CGFloat) { self.grid = grid; self.side = side }
    }

    /// Start/end dot colors for a pick. With a local analysis the dots start in the photo's own colors;
    /// otherwise (friend / replay) they start as gray dots from the 16x16 luminance grid.
    private func makeCard(m: String, l: String, target hex: UInt32, side: CGFloat, analysis: ColorContestAnalysis?,
                          sealed: Bool = false) -> Card {
        let bits = R.decodeMask(m).map(R.maskBits) ?? Array(repeating: false, count: R.cellCount)
        let luma = R.decodeLuma(l).map(R.lumaValues) ?? Array(repeating: 0, count: 256)
        let target = ColorContestRGB(hex: hex)
        var start: [ColorContestRGB] = [], end: [ColorContestRGB] = []
        let noPhoto = !sealed && analysis == nil && !luma.contains(where: { $0 > 0 }) && !bits.contains(true)
        for i in 0..<R.cellCount {
            let col = i % 32, row = i / 32
            let s: ColorContestRGB
            let light: CGFloat
            if sealed || noPhoto {
                s = ColorContestRGB(gray: 0.62)
                light = 0.5
            } else if let a = analysis, i < a.cellColors.count {
                s = ColorContestRGB(hex: a.cellColors[i])
                light = s.lightness
            } else {
                light = CGFloat(luma[(row / 2) * 16 + col / 2]) / 15
                s = ColorContestRGB(gray: 0.16 + 0.72 * light).mix(ColorContestRGB(hex: 0x9C93C9), 0.1)
            }
            start.append(s)
            if sealed || noPhoto {
                end.append(ColorContestRGB(gray: 0.38))
            } else if bits[i] {
                // Vivid tint of the target, keeping a whisper of the photo's light.
                let lift = (light - 0.5) * 0.2
                end.append(target.mix(lift >= 0 ? ColorContestRGB(gray: 1) : ColorContestRGB(gray: 0), abs(lift)))
            } else {
                // Tonal gray (the photo stays readable as a quiet monochrome), a touch of dusk violet.
                end.append(ColorContestRGB(gray: 0.13 + 0.52 * light).mix(ColorContestRGB(hex: 0x5B4677), 0.14))
            }
        }
        let grid = ColorContestDotGrid(side: side, start: start, end: end, matched: sealed || noPhoto ? Array(repeating: false, count: R.cellCount) : bits)
        let card = Card(grid: grid, side: side)
        // Padding/radius proportional to the side so a scaled-down big card matches a small one exactly.
        let pad = (side * 0.037).rounded(), radius = (side * 0.075).rounded()
        let bg = SKSpriteNode(texture: ColorContestArt.card(size: CGSize(width: side + pad * 2, height: side + pad * 2), radius: radius))
        bg.size = CGSize(width: side + pad * 2, height: side + pad * 2)
        card.node.addChild(bg)
        if let img = analysis?.square {
            let p = SKSpriteNode(texture: ColorContestArt.photo(img, side: side, radius: radius - pad * 0.6))
            p.size = CGSize(width: side, height: side)
            p.zPosition = 1
            card.node.addChild(p)
            card.photo = p
        }
        grid.zPosition = 2
        card.node.addChild(grid)
        return card
    }

    private func addHeader(_ sw: ColorContestSwatch, round: Int) {
        let node = SKNode()
        node.position = CGPoint(x: area.midX, y: headerY)
        let name = ColorContestLabel(sw.name, font: Theme.pro(17, .semibold))
        let hex = ColorContestLabel(sw.hexString, font: Theme.mono(13, .medium), color: UIColor(white: 1, alpha: 0.5))
        let d: CGFloat = 14, gap: CGFloat = 8
        let total = d + gap + name.frame.width + 10 + hex.frame.width
        let disc = SKSpriteNode(texture: ColorContestArt.disc(sw.hex, side: 28))
        disc.size = CGSize(width: d, height: d)
        disc.position = CGPoint(x: -total / 2 + d / 2, y: 0)
        name.position = CGPoint(x: -total / 2 + d + gap + name.frame.width / 2, y: 0)
        hex.position = CGPoint(x: total / 2 - hex.frame.width / 2, y: 0)
        node.addChild(disc)
        node.addChild(name)
        node.addChild(hex)
        content.addChild(node)
    }

    private static func pctText(_ v: Double) -> String { String(format: "%.1f%%", v) }

    // MARK: Animate

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        guard before.step >= 0, before.step < R.order.count else { show(after); completion(); return }
        if pendingCompletion != nil { complete() }
        pendingCompletion = completion
        animStart = clock
        content.speed = 1
        let round = R.order[before.step].round
        let both = after.rounds[round].picks.allSatisfy { $0 != nil }
        if seat == viewer, localSeat != nil {
            // However the move was made (picker, time-out, Lab bot), this round's clock is done.
            Self.storeStart("\(before.seed).\(round).\(seat)", nil)
        }
        if seat == viewer {
            let a = (!isReplay && cachedMove == move) ? cached : nil
            playAnalysis(move, round: round, state: after, analysis: a) { [weak self] card, counter, caption in
                guard let self else { return }
                if both {
                    self.playReveal(round, after, myCard: card, fade: [counter, caption]) { [weak self] in self?.finishMove(after) }
                } else {
                    caption.string = caption.string.hasPrefix("Time ran out") ? "Time ran out · \(self.friendName) plays next"
                        : "\(self.friendName) gets the same color next"
                    self.at(1.2) { [weak self] in self?.finishMove(after) }
                }
            }
        } else if before.rounds[round].picks[viewer] != nil {
            newScreen(animated: true)
            playReveal(round, after, myCard: nil, fade: []) { [weak self] in self?.finishMove(after) }
        } else {
            playSealed(round, after) { [weak self] in self?.complete() }
        }
    }

    private func finishMove(_ after: R.State) {
        if after.result != nil {
            at(1.8) { [weak self] in
                self?.buildFinal(after, animated: true)
                self?.at(0.5) { self?.complete() }
            }
        } else {
            complete()
        }
    }

    /// Photo (or luma dots) in a card -> dots -> diagonal wave + eased counter -> small burst.
    private func playAnalysis(_ move: R.Move, round: Int, state: R.State, analysis: ColorContestAnalysis?,
                              then next: @escaping (Card, ColorContestLabel, ColorContestLabel) -> Void) {
        newScreen(animated: true)
        screen = .analysis
        screenRound = round
        let sw = R.swatch(state, round: round)
        addHeader(sw, round: round)
        setAmbient(sw.hex, at: bigCenter, side: bigSide * 2.6, alpha: 0.75)
        let side = bigSide
        let card = makeCard(m: move.m, l: move.l, target: sw.hex, side: side, analysis: analysis)
        card.node.position = bigCenter
        content.addChild(card.node)
        let cells = R.decodeMask(move.m).map(R.popcount) ?? 0
        let final = R.percent(cells)

        let counter = ColorContestLabel(Self.pctText(0), font: Theme.digits(46, .heavy))
        counter.position = CGPoint(x: area.midX, y: counterY)
        content.addChild(counter)
        let caption = ColorContestLabel(cells == 0 && analysis == nil && move.l == R.timeoutMove().l ? "Time ran out — no photo"
                                        : "of the photo is \(sw.name)",
                                        font: Theme.pro(15, .regular), color: UIColor(white: 1, alpha: 0.7))
        caption.position = CGPoint(x: area.midX, y: counterY - 38)
        content.addChild(caption)

        popIn(card.node, delay: 0.05, duration: 0.6, from: 0.94)
        appear(counter, delay: 0.2)
        appear(caption, delay: 0.3)

        var t = 0.0
        if card.photo != nil {
            card.grid.alpha = 0
            card.grid.setMosaic(1.32)
            tween(0.75, 0.6) { p in
                let e = CGFloat(1 - pow(1 - p, 2.4))
                card.grid.alpha = CGFloat(min(1, p * 1.8))
                card.grid.setMosaic(1.32 - 0.32 * e)
                card.photo?.alpha = 1 - CGFloat(p)
            }
            t = 1.45
        } else {
            t = 0.55
        }
        let wave = 2.4
        tween(t, wave + 0.35) { p in
            let w = p * (wave + 0.35) / wave
            card.grid.setWave(w, transition: 0.16)
            counter.string = Self.pctText(R.percent(card.grid.litCount(at: w, transition: 0.16)))
        }
        at(t + wave + 0.3) { [weak self] in
            guard let self else { return }
            counter.string = Self.pctText(final)
            counter.run(.sequence([.scale(to: 1.08, duration: 0.12), Motion.springScale(to: 1, duration: 0.45, damping: 0.55)]))
            if cells > 0 {
                Motion.burst(at: counter.position, in: self.content, colors: [ColorContestArt.color(sw.hex), .white, Theme.Dusk.glow],
                             count: 20, radius: 64, dotSize: 2.6, zPosition: 30)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        at(t + wave + 0.9) { next(card, counter, caption) }
    }

    /// Both grids side by side; the friend's grid gets its own quick wave + counter; then the round result.
    private func playReveal(_ round: Int, _ state: R.State, myCard: Card?, fade: [SKNode], instant: Bool = false,
                            then next: @escaping () -> Void) {
        screen = .reveal
        screenRound = round
        let k = instant ? 0.0 : 1.0
        let sw = R.swatch(state, round: round)
        let me = viewer, friend = 1 - viewer
        guard let mine = state.rounds[round].picks[me], let theirs = state.rounds[round].picks[friend] else { next(); return }
        let small = smallSide
        setAmbient(sw.hex, at: CGPoint(x: area.midX, y: revealY), side: area.width * 1.5, alpha: 0.55)

        // My card: from the analysis (spring to the left) or fresh from mask + luma.
        let my: Card
        if let c = myCard {
            my = c
            let from = c.node.position, s0 = c.node.xScale, to = CGPoint(x: leftX, y: revealY), s1 = small / c.side
            tween(0, 0.65 * k) { p in
                let e = Motion.spring(CGFloat(p), damping: 0.84, frequency: 1.4)
                c.node.position = CGPoint(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e)
                c.node.setScale(s0 + (s1 - s0) * e)
            }
            for n in fade { n.run(.fadeOut(withDuration: 0.25 * k)) }
        } else {
            addHeader(sw, round: round)
            my = makeCard(m: mine.m, l: mine.l, target: sw.hex, side: small, analysis: nil)
            my.grid.finish()
            my.node.position = CGPoint(x: leftX, y: revealY)
            content.addChild(my.node)
            if !instant { popIn(my.node, duration: 0.5, from: 0.94) }
        }

        let theirCard = makeCard(m: theirs.m, l: theirs.l, target: sw.hex, side: small, analysis: nil)
        theirCard.node.position = CGPoint(x: rightX, y: revealY)
        content.addChild(theirCard.node)
        if !instant { popIn(theirCard.node, delay: 0.45, duration: 0.55, from: 0.92) }

        let labelY = revealY - (small + 24) / 2 - 18
        let myName = ColorContestLabel.caps("You", size: 11, alpha: 0.6)
        myName.fit(small)
        myName.position = CGPoint(x: leftX, y: labelY)
        let theirName = ColorContestLabel.caps(friendName, size: 11, alpha: 0.6)
        theirName.fit(small)
        theirName.position = CGPoint(x: rightX, y: labelY)
        let myPct = ColorContestLabel(Self.pctText(R.percent(mine.cells)), font: Theme.digits(26, .bold))
        myPct.position = CGPoint(x: leftX, y: labelY - 26)
        let theirPct = ColorContestLabel(Self.pctText(0), font: Theme.digits(26, .bold))
        theirPct.position = CGPoint(x: rightX, y: labelY - 26)
        for n in [myName, theirName, myPct, theirPct] { content.addChild(n) }
        if !instant {
            appear(myName, delay: 0.35); appear(myPct, delay: 0.35)
            appear(theirName, delay: 0.6); appear(theirPct, delay: 0.6)
        }

        let wave = 1.3
        if instant {
            theirCard.grid.finish()
            theirPct.string = Self.pctText(R.percent(theirs.cells))
        } else {
            tween(0.95, wave + 0.25) { p in
                let w = p * (wave + 0.25) / wave
                theirCard.grid.setWave(w, transition: 0.18)
                theirPct.string = Self.pctText(R.percent(theirCard.grid.litCount(at: w, transition: 0.18)))
            }
        }

        let resultY = labelY - 26 - 50
        let title: String
        let winner: Seat? = mine.cells == theirs.cells ? nil : (mine.cells > theirs.cells ? me : friend)
        if let w = winner { title = w == me ? "You take the round" : "\(friendName) takes the round" } else { title = "Tie — no point" }
        let result = ColorContestLabel(title, font: Theme.pro(24, .bold))
        result.fit(area.width - 40)
        result.position = CGPoint(x: area.midX, y: resultY)
        let sub = ColorContestLabel.caps(winner == nil ? "Same score" : "+1 point", size: 11, alpha: 0.55)
        sub.position = CGPoint(x: area.midX, y: resultY - 26)
        content.addChild(result)
        content.addChild(sub)
        result.alpha = 0
        sub.alpha = 0
        let tResult = (0.95 + wave + 0.35) * k
        at(tResult) { [weak self] in
            guard let self else { return }
            theirPct.string = Self.pctText(R.percent(theirs.cells))
            if instant { result.alpha = 1; sub.alpha = 1 } else { self.popIn(result, duration: 0.55, from: 0.9); self.appear(sub, delay: 0.15) }
            if let w = winner {
                let (win, lose) = w == me ? (myPct, theirPct) : (theirPct, myPct)
                win.uiColor = Theme.Dusk.gold
                lose.uiColor = UIColor(white: 1, alpha: 0.45)
                if !instant {
                    win.run(.sequence([.scale(to: 1.14, duration: 0.12), Motion.springScale(to: 1, duration: 0.5, damping: 0.5)]))
                    if w == me {
                        Motion.burst(at: my.node.position, in: self.content, colors: [ColorContestArt.color(sw.hex), Theme.Dusk.gold, .white],
                                     count: 26, radius: small * 0.75, dotSize: 2.8, zPosition: 30)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                    } else {
                        self.haptic(.light)
                    }
                }
            } else if !instant {
                self.haptic(.light)
            }
        }
        at(tResult + 1.1 * k, next)
    }

    /// Friend played a round you haven't: a sealed card, no score, no photo.
    private func playSealed(_ round: Int, _ state: R.State, then next: @escaping () -> Void) {
        newScreen(animated: true)
        screen = .sealed
        screenRound = round
        let sw = R.swatch(state, round: round)
        addHeader(sw, round: round)
        setAmbient(sw.hex, at: bigCenter, side: bigSide * 2.4, alpha: 0.6)
        let empty = R.timeoutMove()
        let card = makeCard(m: empty.m, l: empty.l, target: sw.hex, side: bigSide, analysis: nil, sealed: true)
        card.node.position = bigCenter
        content.addChild(card.node)
        card.grid.shimmer(-1)
        let glowNode = SKSpriteNode(texture: ColorContestArt.glow(sw.hex, side: 256, strength: 0.6))
        glowNode.size = CGSize(width: bigSide * 0.7, height: bigSide * 0.7)
        glowNode.zPosition = 3
        card.node.addChild(glowNode)
        let glyph = SKSpriteNode(texture: ColorContestArt.photoGlyph(side: 64))
        glyph.size = CGSize(width: 64, height: 51)
        glyph.zPosition = 4
        card.node.addChild(glyph)
        popIn(card.node, delay: 0.05, duration: 0.6, from: 0.94)
        tween(0.3, 2.2) { p in card.grid.shimmer(-0.2 + p * 1.6) }

        let title = ColorContestLabel("\(friendName) picked their photo", font: Theme.pro(22, .bold))
        title.fit(area.width - 40)
        title.position = CGPoint(x: area.midX, y: counterY + 4)
        let sub = ColorContestLabel("Your turn — same color, no peeking", font: Theme.pro(15, .regular), color: UIColor(white: 1, alpha: 0.7))
        sub.position = CGPoint(x: area.midX, y: counterY - 26)
        content.addChild(title)
        content.addChild(sub)
        appear(title, delay: 0.3)
        appear(sub, delay: 0.4)
        haptic(.light)
        at(2.6, next)
    }

    // MARK: Static screens

    /// Not your turn: your latest photo (and the round result if both played it).
    private func buildWaiting(_ state: R.State, animated: Bool) {
        newScreen(animated: animated)
        screen = .waiting
        guard let round = state.rounds.indices.last(where: { state.rounds[$0].picks[viewer] != nil }),
              let mine = state.rounds[round].picks[viewer] else {
            let sw = R.swatch(state, round: R.currentRound(state))
            addHeader(sw, round: R.currentRound(state))
            let l = ColorContestLabel("\(friendName) picks first", font: Theme.pro(20, .semibold), color: UIColor(white: 1, alpha: 0.8))
            l.position = CGPoint(x: area.midX, y: bigCenter.y)
            content.addChild(l)
            return
        }
        screenRound = round
        let sw = R.swatch(state, round: round)
        if state.rounds[round].picks[1 - viewer] != nil {
            playReveal(round, state, myCard: nil, fade: [], instant: true) {}
            screen = .waiting
            return
        }
        addHeader(sw, round: round)
        setAmbient(sw.hex, at: bigCenter, side: bigSide * 2.6, alpha: 0.6)
        let card = makeCard(m: mine.m, l: mine.l, target: sw.hex, side: bigSide, analysis: nil)
        card.grid.finish()
        card.node.position = bigCenter
        content.addChild(card.node)
        let pct = ColorContestLabel(Self.pctText(R.percent(mine.cells)), font: Theme.digits(46, .heavy))
        pct.position = CGPoint(x: area.midX, y: counterY)
        content.addChild(pct)
        let cap = ColorContestLabel("\(friendName) gets the same color next", font: Theme.pro(15, .regular),
                                    color: UIColor(white: 1, alpha: 0.7))
        cap.position = CGPoint(x: area.midX, y: counterY - 38)
        content.addChild(cap)
    }

    /// Round-by-round summary (both percentages are revealed by now).
    private func buildFinal(_ state: R.State, animated: Bool) {
        newScreen(animated: animated)
        screen = .final
        let me = viewer, friend = 1 - viewer
        let rounds = R.completedRounds(state)
        // Compact metrics when the area is short (iPhone SE / Messages): the result panel covers panelZone.
        let top = area.maxY - 18
        let rowsN = CGFloat(max(1, rounds.count))
        let roomy = (top - 116) - (panelTop + 8) >= rowsN * 60 + 44
        let scoreDrop: CGFloat = roomy ? 50 : 44, labelDrop: CGFloat = roomy ? 90 : 80, cardDrop: CGFloat = roomy ? 116 : 102
        let caps = ColorContestLabel.caps("Final score", size: 12)
        caps.position = CGPoint(x: area.midX, y: top - 6)
        content.addChild(caps)
        // Two numbers with their names right under them (dash centered between).
        let gap: CGFloat = 70
        let score = SKNode()
        score.position = CGPoint(x: area.midX, y: top - scoreDrop)
        content.addChild(score)
        let mine = ColorContestLabel("\(state.points[me])", font: Theme.digits(roomy ? 54 : 48, .heavy))
        mine.position = CGPoint(x: -gap, y: 0)
        let theirs = ColorContestLabel("\(state.points[friend])", font: Theme.digits(roomy ? 54 : 48, .heavy))
        theirs.position = CGPoint(x: gap, y: 0)
        let dash = ColorContestLabel("–", font: Theme.pro(roomy ? 40 : 36, .semibold), color: UIColor(white: 1, alpha: 0.35))
        dash.position = CGPoint(x: 0, y: 2)
        for n in [mine, theirs, dash] { score.addChild(n) }
        if case .win(let w)? = state.result {
            (w == me ? theirs : mine).uiColor = UIColor(white: 1, alpha: 0.55)
        }
        let youL = ColorContestLabel.caps("You", size: 11, alpha: 0.55)
        youL.position = CGPoint(x: area.midX - gap, y: top - labelDrop)
        let frL = ColorContestLabel.caps(friendName, size: 11, alpha: 0.55)
        frL.fit(gap * 2 - 24)
        frL.position = CGPoint(x: area.midX + gap, y: top - labelDrop)
        content.addChild(youL)
        content.addChild(frL)
        let winHex = state.rounds[rounds.last ?? 0].color
        setAmbient(state.result == .win(me) ? 0xFFD27A : R.palette[max(0, min(R.palette.count - 1, winHex))].hex,
                   at: CGPoint(x: area.midX, y: top - scoreDrop), side: area.width * 1.3, alpha: 0.45)

        let w = min(area.width - 40, 380)
        let cardTop = top - cardDrop
        let rowH: CGFloat = roomy ? 60 : max(46, min(60, ((cardTop - (panelTop + 6)) - 40) / rowsN))
        let headH: CGFloat = roomy ? 44 : 38
        let h = rowsN * rowH + headH
        let card = SKSpriteNode(texture: ColorContestArt.card(size: CGSize(width: w, height: h), radius: 22))
        card.size = CGSize(width: w, height: h)
        card.position = CGPoint(x: area.midX, y: cardTop - h / 2)
        card.zPosition = -1
        content.addChild(card)
        let colMe = area.midX + w / 2 - 128, colFr = area.midX + w / 2 - 50
        let hMe = ColorContestLabel.caps("You", size: 10, alpha: 0.5)
        hMe.position = CGPoint(x: colMe, y: cardTop - headH * 0.45)
        let hFr = ColorContestLabel.caps(friendName, size: 10, alpha: 0.5)
        hFr.fit(80)
        hFr.position = CGPoint(x: colFr, y: cardTop - headH * 0.45)
        content.addChild(hMe)
        content.addChild(hFr)
        for (i, r) in rounds.enumerated() {
            let y = cardTop - headH - rowH * (CGFloat(i) + 0.5) + 8
            let sw = R.swatch(state, round: r)
            let disc = SKSpriteNode(texture: ColorContestArt.disc(sw.hex, side: 60))
            disc.size = CGSize(width: 30, height: 30)
            disc.position = CGPoint(x: area.midX - w / 2 + 34, y: y)
            content.addChild(disc)
            let name = ColorContestLabel(sw.name, font: Theme.pro(16, .semibold))
            name.horizontalAlignmentMode = .left
            name.position = CGPoint(x: area.midX - w / 2 + 60, y: y + 8)
            let sub = ColorContestLabel.caps(R.roundTitle(r), size: 10, alpha: 0.5)
            sub.horizontalAlignmentMode = .left
            sub.position = CGPoint(x: area.midX - w / 2 + 60, y: y - 11)
            content.addChild(name)
            content.addChild(sub)
            guard let a = state.rounds[r].picks[me], let b = state.rounds[r].picks[friend] else { continue }
            for (cells, other, x) in [(a.cells, b.cells, colMe), (b.cells, a.cells, colFr)] {
                let won = cells > other
                let l = ColorContestLabel(Self.pctText(R.percent(cells)), font: Theme.digits(17, won ? .bold : .medium),
                                          color: won ? Theme.Dusk.gold : UIColor(white: 1, alpha: cells == other ? 0.75 : 0.45))
                l.position = CGPoint(x: x, y: y)
                content.addChild(l)
            }
            if i < rounds.count - 1 {
                let line = SKSpriteNode(color: UIColor(white: 1, alpha: 0.08), size: CGSize(width: w - 32, height: 1))
                line.position = CGPoint(x: area.midX, y: y - rowH / 2 + 2)
                content.addChild(line)
            }
        }
        if animated { popIn(score, delay: 0.15, duration: 0.6, from: 0.85) }
    }
}
