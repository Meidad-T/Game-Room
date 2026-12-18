import SpriteKit
import PhotosUI
import ImageIO
import UniformTypeIdentifiers
import UIKit

/// The system photo picker EMBEDDED inline (iOS 17): a child view controller of the host, framed to the stage's
/// bottom sheet. No permission prompt (out of process), works inside the Messages extension.
final class ColorContestPickerCoordinator: NSObject, PHPickerViewControllerDelegate {
    /// A photo was tapped — its image follows in `onImage` (nil if it couldn't be read).
    var onChosen: (() -> Void)?
    var onImage: ((UIImage?) -> Void)?
    private(set) var picker: PHPickerViewController?
    private var token = 0
    private var lastAssetID: String?
    private var visible = false

    var isEmbedded: Bool { picker != nil }

    func embed(in host: UIViewController, above sibling: UIView?, frame: CGRect, dark: Bool) {
        if picker != nil { layout(frame); return }
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 1
        config.selection = .continuous
        config.mode = .default
        config.disabledCapabilities = [.search, .collectionNavigation, .stagingArea, .selectionActions]
        config.edgesWithoutContentMargins = .all
        config.preferredAssetRepresentationMode = .current
        let vc = PHPickerViewController(configuration: config)
        vc.delegate = self
        vc.overrideUserInterfaceStyle = dark ? .dark : .light
        host.addChild(vc)
        let v = vc.view!
        v.layer.cornerRadius = 26
        v.layer.cornerCurve = .continuous
        v.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        v.clipsToBounds = true
        if let s = sibling, s.superview === host.view { host.view.insertSubview(v, aboveSubview: s) } else { host.view.addSubview(v) }
        vc.didMove(toParent: host)
        picker = vc
        layout(frame)
        visible = false
        v.transform = CGAffineTransform(translationX: 0, y: frame.height + 40)
        v.alpha = 0
        v.isHidden = true
    }

    /// Frame without disturbing the slide transform.
    func layout(_ frame: CGRect) {
        guard let v = picker?.view else { return }
        v.bounds = CGRect(origin: .zero, size: frame.size)
        v.center = CGPoint(x: frame.midX, y: frame.midY)
    }

    /// Slide the gallery up (in) / down (away). It stays embedded, so reopening is instant.
    func setVisible(_ on: Bool, animated: Bool) {
        guard let vc = picker, let v = vc.view, on != visible else { return }
        visible = on
        if on {
            v.isHidden = false
            // Tapping the previous photo again must select it again.
            if let id = lastAssetID { vc.deselectAssets(withIdentifiers: [id]) }
        }
        let apply = { v.transform = on ? .identity : CGAffineTransform(translationX: 0, y: v.bounds.height + 40); v.alpha = on ? 1 : 0 }
        guard animated else { apply(); v.isHidden = !on; return }
        UIView.animate(withDuration: on ? 0.55 : 0.4, delay: 0, usingSpringWithDamping: on ? 0.86 : 1, initialSpringVelocity: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState], animations: apply) { [weak self] _ in
            if self?.visible == false { v.isHidden = true }
        }
    }

    func remove(animated: Bool) {
        token += 1
        guard let vc = picker else { return }
        picker = nil
        lastAssetID = nil
        visible = false
        vc.delegate = nil
        let finish = { vc.willMove(toParent: nil); vc.view.removeFromSuperview(); vc.removeFromParent() }
        if animated, !vc.view.isHidden {
            UIView.animate(withDuration: 0.22, animations: { vc.view.alpha = 0 }) { _ in finish() }
        } else {
            finish()
        }
    }

    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        // Continuous selection: fires per tap. An empty result is a deselection — keep the last choice.
        guard picker === self.picker, let r = results.first else { return }
        token += 1
        let t = token
        lastAssetID = r.assetIdentifier
        let provider = r.itemProvider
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
}

/// Rendering + input for Color Contest. A persistent header (both players + the target color sticker, whose thick
/// outline is the 90 s timer) over a bottom sheet: (rounds chooser on the creator's first move) inline gallery ->
/// chosen photo (back / Submit) -> analysis (photo -> dot grid -> diagonal wave + counter), side-by-side photo reveal
/// (+1 confetti into the winner's header circle), sealed card, waiting, time-up, final summary.
final class ColorContestStage: GameStage<ColorContestRules> {
    typealias R = ColorContestRules

    private enum Screen { case blank, gallery, chosen, submitting, timeUp, analysis, reveal, sealed, waiting, final }

    override var hidesHUD: Bool { true }
    /// The sound / haptics quick settings open from my own header avatar (no extra host button).
    override var quickSettingsButton: QuickSettingsButtonPlacement { .hidden }
    /// Our header plays the score bar's part: a swipe that starts on it may resize / collapse the card, like the HUD
    /// in other games. The sheet's buttons keep their touches during a turn (default policy).
    override func allowsMessagesResize(at point: CGPoint) -> Bool {
        super.allowsMessagesResize(at: point) || point.y >= headerBottom
    }

    private let background = SKSpriteNode()
    private let ambient = SKSpriteNode()
    private let sheet = SKSpriteNode()
    private let header = SKNode()
    /// Confetti flying from the sheet into the header (above everything).
    private let fx = SKNode()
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

    // Header
    private var headerHex: UInt32?
    private var headerArgs: (state: R.State, round: Int, caption: String, points: [Int], active: Seat?)?
    private var headerCaption: ColorContestLabel?
    private var headerPoints: [ColorContestLabel] = []
    private var headerGlows: [SKNode] = []
    private var headerAvatars: [SKNode] = []
    private var outline: [CGPoint] = []
    private var outlineLen: [CGFloat] = []
    private var timerStroke: SKShapeNode?
    private var lastTimerFrac: CGFloat = -1
    private var timerUrgent = false
    /// Last whole second the final-seconds tick played for (sound).
    private var lastTickSecond = -1
    private static let ringWidth: CGFloat = 5

    // Rounds chooser (creator's first move only)
    private var chooser: SKNode?
    private var chooserThumb: SKSpriteNode?
    private var chooserLabels: [(label: ColorContestLabel, rounds: Int)] = []
    private var chooserHits: [(rect: CGRect, rounds: Int)] = []
    private var chosenRounds = ColorContestStage.savedRounds
    /// Extra space the chooser takes at the top of the sheet on this turn (the gallery + chosen photo sit lower).
    private var turnInset: CGFloat = 0

    // Turn
    private var timerStart: Double?
    private var timerKey: String?
    private var timerFired = false
    private let gallery = ColorContestPickerCoordinator()
    private var chosenImage: UIImage?
    private var chosenSquare: UIImage?
    private var chosenPending = false
    private var autoSubmitPending = false
    private var chosenLayer: SKNode?
    private var chosenPhoto: SKSpriteNode?
    private var chosenLoading: SKNode?
    private var sheetHint: SKNode?
    private var timeUpSub: ColorContestLabel?
    private var cached: ColorContestAnalysis?
    private var cachedMove: R.Move?

    // Buttons
    private enum ButtonKind { case primary(String), back, submit }
    private struct Button { let node: SKSpriteNode; let action: () -> Void }
    private var buttons: [Button] = []
    private weak var pressed: SKSpriteNode?
    private static let buttonH: CGFloat = 52

    private var viewer: Seat { localSeat ?? 0 }
    private var friendName: String {
        let f = 1 - viewer
        return f < playerNames.count && !playerNames[f].isEmpty ? playerNames[f] : "Friend"
    }
    private var P: Theme.Palette { Theme.P }
    private func txt(_ a: CGFloat) -> UIColor { P.text.withAlphaComponent(a) }
    private var winColor: UIColor { Theme.isDay ? UIColor(hex: 0xD98200) : Theme.Dusk.gold }

    private static let roundsKey = "colorContest.rounds"
    /// The creator's last choice (2 / 4 / 6), default 2.
    private static var savedRounds: Int {
        #if DEBUG
        let forced = UserDefaults.standard.integer(forKey: "colorRounds")
        if R.roundOptions.contains(forced) { return forced }
        #endif
        let v = UserDefaults.standard.integer(forKey: roundsKey)
        return R.roundOptions.contains(v) ? v : R.defaultRounds
    }

    // MARK: Debug flags (Lab)

    #if DEBUG
    private let dbg = UserDefaults.standard
    private func num(_ k: String) -> Double? { dbg.object(forKey: k) == nil ? nil : dbg.double(forKey: k) }
    private var debugDemo: Bool { dbg.bool(forKey: "colorDemo") }
    private var debugAuto: Bool { dbg.bool(forKey: "colorDemoAuto") }
    private var debugImage: Int? { dbg.object(forKey: "colorDemoImage") == nil ? nil : dbg.integer(forKey: "colorDemoImage") }
    private var debugFreeze: Double? { num("colorDemoFreeze") }
    /// `-colorHoldGallery S` / `-colorHoldChosen S`: hold that screen with S seconds shown on the timer outline.
    private var debugHoldGallery: Double? { num("colorHoldGallery") }
    private var debugHoldChosen: Double? { num("colorHoldChosen") }
    /// `-colorDemoTimeLeft S`: the round starts with only S seconds left (time-out / last-10-s checks).
    private var debugTimeLeft: Double? { num("colorDemoTimeLeft") }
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

    private var debugHold: Double? {
        guard debugManualTurn else { return nil }
        if screen == .gallery, let h = debugHoldGallery { return h }
        if screen == .chosen, let h = debugHoldChosen { return h }
        return nil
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
        if instance == 1, dbg.bool(forKey: "colorClearCache") { ColorContestPhotoCache.clearAll() }
        #endif
        background.zPosition = -30
        addChild(background)
        ambient.zPosition = -25
        ambient.alpha = 0
        addChild(ambient)
        ambient.run(.repeatForever(.sequence([.scale(to: 1.05, duration: 3.2), .scale(to: 1.0, duration: 3.2)])))
        sheet.anchorPoint = CGPoint(x: 0.5, y: 0)
        sheet.zPosition = -10
        addChild(sheet)
        header.zPosition = 10
        addChild(header)
        fx.zPosition = 40
        addChild(fx)
        addChild(content)
        gallery.onChosen = { [weak self] in self?.photoPicked() }
        gallery.onImage = { [weak self] img in self?.photoLoaded(img) }
    }

    override func layoutStage() {
        background.texture = ColorContestArt.background(size: size)
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        let sh = CGSize(width: size.width, height: max(1, sheetTop) + ColorContestArt.sheetShadow)
        sheet.texture = ColorContestArt.sheet(size: sh)
        sheet.size = sh
        sheet.position = CGPoint(x: size.width / 2, y: 0)
        if let h = headerArgs { setHeader(h.state, round: h.round, caption: h.caption, points: h.points, active: h.active, force: true) }
        if let f = galleryFrame() { gallery.layout(f) }
        // Rebuild static screens for the new size (animations and the live turn keep their layout).
        let live: [Screen] = [.gallery, .chosen, .submitting, .timeUp]
        if pendingCompletion == nil, let s = shownState, !live.contains(screen) { render(s, animated: false) }
    }

    override func willMove(from view: SKView) {
        super.willMove(from: view)
        gallery.remove(animated: false)
    }

    override func show(_ state: R.State) {
        ColorContestPhotoCache.harvest(state)
        let c = pendingCompletion
        pendingCompletion = nil
        render(state, animated: false)
        c?()
        #if DEBUG
        if debugReplayEligible, !debugReplayDone { debugReplayDone = true; runDebugReplay(state, count: debugReplay) }
        #endif
    }

    private func render(_ state: R.State, animated: Bool) {
        if state.result != nil || !R.isPlayable(state) {
            buildFinal(state, animated: animated)
        } else if R.phase(of: state).activeSeat == viewer {
            buildTurn(state, animated: animated)
            if isInputEnabled { activateTurn(state) }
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
            case .gallery where screenRound == R.currentRound(s):
                activateTurn(s)
            case .chosen where screenRound == R.currentRound(s):
                activateTurn(s)
                showChosen(buttons: true)
            case .reveal:
                let next = R.isTiebreaker(R.currentRound(s), s) ? "Tiebreaker" : "Next round"
                addButton(.primary(next), width: min(280, area.width - 64), center: CGPoint(x: area.midX, y: buttonY)) { [weak self] in
                    guard let self, let s = self.shownState else { return }
                    self.buildTurn(s, animated: true)
                    self.activateTurn(s)
                }
                #if DEBUG
                if debugAuto {
                    let gen = generation
                    at(1.6) { [weak self] in
                        guard let self, self.generation == gen, self.screen == .reveal, self.isInputEnabled else { return }
                        self.buttons.first?.action()
                    }
                }
                #endif
            default:
                buildTurn(s, animated: true)
                activateTurn(s)
            }
        } else {
            stopTimer()
            removeButtons()
            gallery.remove(animated: true)
        }
    }

    // MARK: Timeline

    override func update(_ currentTime: TimeInterval) {
        let dt = lastTime.map { max(0, min(0.1, currentTime - $0)) } ?? 0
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

    /// Replace the sheet content (old content fades out). The header stays.
    private func newScreen(animated: Bool) {
        generation += 1
        tweens.removeAll()
        events.removeAll()
        fx.removeAllChildren()
        let old = content
        if animated {
            old.run(.sequence([.fadeOut(withDuration: 0.22), .removeFromParent()]))
        } else {
            old.removeFromParent()
        }
        content = SKNode()
        addChild(content)
        buttons = []
        chosenLayer = nil; chosenPhoto = nil; chosenLoading = nil; sheetHint = nil; timeUpSub = nil
        chooser = nil; chooserThumb = nil; chooserLabels = []; chooserHits = []
        if animated { appear(content, delay: 0.12) }
    }

    /// DESIGN entrance: fade + small rise with a spring.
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
    /// Own header (players + target badge), right under the safe area.
    private var headerH: CGFloat { max(148, min(206, area.height * 0.25)) }
    private var headerBottom: CGFloat { area.maxY - headerH }
    private var sheetTop: CGFloat { headerBottom - 12 }
    private var buttonY: CGFloat { area.minY + 32 }
    /// The big photo / analysis card (chosen photo, pixelization).
    private var bigTop: CGFloat { sheetTop - 24 - turnInset }
    private var bigBottom: CGFloat { buttonY + Self.buttonH / 2 + 22 }
    private var bigSide: CGFloat { max(140, min(area.width - 56, (bigTop - bigBottom) / 1.074, 360)) }
    private var bigCenter: CGPoint { CGPoint(x: area.midX, y: (bigTop + bigBottom) / 2) }
    /// Resting layouts stay above the host's Send / Result panel.
    private var panelTop: CGFloat { area.minY + Self.panelZone }
    private var restTop: CGFloat { sheetTop - 20 }
    private var restBottom: CGFloat { panelTop + 6 }
    private var restSide: CGFloat { max(110, min(bigSide, (restTop - restBottom - 86) / 1.074)) }
    private var restCenter: CGPoint { CGPoint(x: area.midX, y: restTop - restSide * 1.074 / 2) }
    private var restCounterY: CGFloat { restCenter.y - restSide * 1.074 / 2 - 30 }
    private var smallSide: CGFloat {
        max(96, min((area.width - 40 - 14) / 2 - 16, restSide * 0.8, (restTop - restBottom - 140) / 1.074))
    }
    /// Reveal composition (cards + name tags + counters + result, ~outer + 140 tall) in the resting area.
    private var revealY: CGFloat {
        let outer = smallSide * 1.074
        let slack = max(0, (restTop - restBottom) - (outer + 140))
        return restTop - slack * 0.35 - outer / 2
    }
    private var leftX: CGFloat { area.midX - (smallSide + 16) / 2 - 7 }
    private var rightX: CGFloat { area.midX + (smallSide + 16) / 2 + 7 }

    /// The sheet (below the chooser, if shown) in host-view coordinates — for the embedded gallery.
    private func galleryFrame() -> CGRect? {
        guard let v = view, let host = hostViewController, sheetTop > 10 else { return nil }
        let top = sheetTop - turnInset
        return v.convert(CGRect(x: 0, y: size.height - top, width: size.width, height: top), to: host.view)
    }

    // MARK: Ambient glow

    private func setAmbient(_ hex: UInt32, at point: CGPoint, side: CGFloat, alpha: CGFloat = 1) {
        ambient.position = point
        ambient.size = CGSize(width: side, height: side)
        if hex != ambientHex {
            ambientHex = hex
            ambient.texture = ColorContestArt.glow(hex, side: 256, strength: 0.42)
        }
        ambient.removeAction(forKey: "fade")
        ambient.run(.fadeAlpha(to: Theme.isDay ? 0 : alpha, duration: 0.5), withKey: "fade")
    }

    // MARK: Header

    private func setHeader(_ state: R.State, round: Int, caption: String, points: [Int], active: Seat?, force: Bool = false) {
        headerArgs = (state, round, caption, points, active)
        let sw = R.swatch(state, round: round)
        if force || headerHex != sw.hex || headerCaption == nil { buildHeader(sw) }
        headerCaption?.string = caption.uppercased()
        for (i, l) in headerPoints.enumerated() where i < points.count { l.string = "\(points[i])" }
        for (i, g) in headerGlows.enumerated() {
            g.removeAction(forKey: "pulse")
            if i == active {
                g.run(.repeatForever(.sequence([.fadeAlpha(to: 1, duration: 1.1), .fadeAlpha(to: 0.4, duration: 1.1)])), withKey: "pulse")
            } else {
                g.run(.fadeAlpha(to: 0, duration: 0.3), withKey: "pulse")
            }
        }
    }

    private func buildHeader(_ sw: ColorContestSwatch) {
        header.removeAllChildren()
        header.removeAction(forKey: "refill")
        headerHex = sw.hex
        let top = area.maxY, h = headerH
        // Owner: badge ~87% of its first size (it felt a bit big).
        let bw = max(132, min(area.width - 178, 228) * 0.87)
        let bh = max(68, min(bw * 0.5, h - 66, 99))
        let stackH = 13 + 14 + bh
        let capY = top - (h - stackH) / 2 - 6
        let bc = CGPoint(x: area.midX, y: capY - 6.5 - 14 - bh / 2)

        let cap = ColorContestLabel.caps("Find this color", size: 11, alpha: 0.55)
        cap.position = CGPoint(x: area.midX, y: capY)
        header.addChild(cap)
        headerCaption = cap

        // The badge: a bold rounded sticker filled with the color; its thick outline is the round timer.
        let group = SKNode()
        group.position = bc
        group.zRotation = 0.03
        header.addChild(group)
        let w = Self.ringWidth
        let shape = ColorContestArt.sticker(width: bw, height: bh)
        outline = ColorContestArt.sticker(width: bw, height: bh, grow: w / 2 - 0.6)
        let soft = ColorContestArt.softShadow(shape, key: "\(Int(bw))x\(Int(bh))", blur: Theme.isDay ? 9 : 12, drop: 3,
                                              alpha: Theme.isDay ? 0.13 : 0.4)
        let shadow = SKSpriteNode(texture: soft.texture)
        shadow.size = soft.size
        shadow.zPosition = -1
        group.addChild(shadow)
        let fill = SKShapeNode(path: ColorContestArt.closedPath(shape))
        fill.fillColor = ColorContestArt.color(sw.hex)
        fill.strokeColor = .clear
        group.addChild(fill)
        var lens: [CGFloat] = [0]
        for i in 1...outline.count {
            let a = outline[i - 1], b = outline[i % outline.count]
            lens.append(lens[i - 1] + hypot(b.x - a.x, b.y - a.y))
        }
        outlineLen = lens
        let track = SKShapeNode(path: ColorContestArt.closedPath(outline))
        track.strokeColor = Theme.isDay ? UIColor(hex: 0x1C1C1E, alpha: 0.12) : UIColor(white: 1, alpha: 0.16)
        track.fillColor = .clear
        track.lineWidth = w
        track.lineJoin = .round
        track.zPosition = 1
        group.addChild(track)
        let stroke = SKShapeNode()
        stroke.strokeColor = ringColor
        stroke.fillColor = .clear
        stroke.lineWidth = w
        stroke.lineCap = .round
        stroke.lineJoin = .round
        stroke.zPosition = 2
        group.addChild(stroke)
        timerStroke = stroke
        lastTimerFrac = -1
        timerUrgent = false
        setTimerFrac(1)

        let light = ColorContestArt.luminance(sw.hex) > 0.6
        let ink = light ? UIColor(hex: 0x1C1C1E) : .white
        let name = ColorContestLabel(sw.name, font: Theme.pro(min(26, bh * 0.235), .bold), color: ink)
        name.fit(bw - 40)
        name.position = CGPoint(x: bw * 0.01, y: bh * 0.07)
        name.zPosition = 3
        group.addChild(name)
        let hex = ColorContestLabel(sw.hexString, font: Theme.mono(12, .medium), color: ink.withAlphaComponent(0.6), kern: 0.4)
        hex.position = CGPoint(x: bw * 0.01, y: name.position.y - 25)
        hex.zPosition = 3
        group.addChild(hex)
        setAmbient(sw.hex, at: bc, side: bw * 2.1, alpha: 0.5)

        // Players: me left, friend right.
        let me = viewer, fr = 1 - viewer
        var pts = [ColorContestLabel(font: Theme.pro(1)), ColorContestLabel(font: Theme.pro(1))]
        var glows: [SKNode] = [SKNode(), SKNode()]
        var avatars: [SKNode] = [SKNode(), SKNode()]
        for (seat, x, label) in [(me, area.minX + 46, "You"), (fr, area.maxX - 46, friendName)] where seat >= 0 && seat < 2 {
            let a = makeAvatar(seat: seat, label: label)
            a.node.position = CGPoint(x: x, y: bc.y + 21)
            header.addChild(a.node)
            pts[seat] = a.points
            glows[seat] = a.glow
            avatars[seat] = a.circle
        }
        headerPoints = pts
        headerGlows = glows
        headerAvatars = avatars

        let line = SKSpriteNode(color: txt(Theme.isDay ? 0.1 : 0.12), size: CGSize(width: area.width - 40, height: 0.5))
        line.position = CGPoint(x: area.midX, y: headerBottom)
        header.addChild(line)
    }

    private var ringColor: UIColor { Theme.isDay ? UIColor(hex: 0x1C1C1E) : UIColor(white: 1, alpha: 0.96) }

    /// A player's circle: their avatar image (when the host has one) or a seat-tinted disc with the initial.
    private func avatarCircle(seat: Seat, label: String, radius: CGFloat, ring: CGFloat) -> SKNode {
        let c = color(for: seat)
        let node = SKNode()
        if let img = avatarImage(for: seat, diameter: radius * 2) {
            let s = SKSpriteNode(texture: SKTexture(image: img))
            s.size = CGSize(width: radius * 2, height: radius * 2)
            node.addChild(s)
            let r = SKShapeNode(circleOfRadius: radius)
            r.strokeColor = c
            r.fillColor = .clear
            r.lineWidth = ring
            r.zPosition = 1
            node.addChild(r)
            return node
        }
        let disc = SKShapeNode(circleOfRadius: radius)
        disc.fillColor = c.withAlphaComponent(Theme.isDay ? 0.16 : 0.22)
        disc.strokeColor = c
        disc.lineWidth = ring
        node.addChild(disc)
        let full = seat < playerNames.count && !playerNames[seat].isEmpty ? playerNames[seat] : label
        let ini = ColorContestLabel(String(full.first ?? "?").uppercased(), font: Theme.font(radius * 0.85, .bold), color: c)
        ini.zPosition = 1
        node.addChild(ini)
        return node
    }

    private func makeAvatar(seat: Seat, label: String) -> (node: SKNode, points: ColorContestLabel, glow: SKNode, circle: SKNode) {
        let c = color(for: seat)
        let node = SKNode()
        let glow = SKNode()
        glow.alpha = 0
        glow.zPosition = -1
        let soft = SKSpriteNode(texture: ColorContestArt.glow(color: c, key: "seat\(seat)", side: 128, strength: Theme.isDay ? 0.35 : 0.5))
        soft.size = CGSize(width: 100, height: 100)
        glow.addChild(soft)
        let halo = SKShapeNode(circleOfRadius: 31)
        halo.strokeColor = c.withAlphaComponent(0.5)
        halo.fillColor = .clear
        halo.lineWidth = 2
        glow.addChild(halo)
        node.addChild(glow)
        let circle = avatarCircle(seat: seat, label: label, radius: 26, ring: 2)
        node.addChild(circle)
        let pts = ColorContestLabel("0", font: Theme.digits(20, .bold))
        pts.position = CGPoint(x: 0, y: -43)
        node.addChild(pts)
        let name = ColorContestLabel.caps(label, size: 9.5, alpha: 0.55)
        name.fit(84)
        name.position = CGPoint(x: 0, y: -62)
        node.addChild(name)
        return (node, pts, glow, circle)
    }

    /// My header column (circle + points + name, scene coordinates) when the touch ended on my circle.
    private func myAvatarRect(_ touches: Set<UITouch>) -> CGRect? {
        guard viewer >= 0, viewer < headerAvatars.count, headerAvatars[viewer].parent != nil, let t = touches.first else { return nil }
        let c = avatarCenter(viewer), p = t.location(in: self)
        guard hypot(p.x - c.x, p.y - c.y) < 34 else { return nil }
        return CGRect(x: c.x - 38, y: c.y - 72, width: 76, height: 100)
    }

    /// Header circle center of a seat, in scene coordinates (confetti target).
    private func avatarCenter(_ seat: Seat) -> CGPoint {
        guard seat >= 0, seat < headerAvatars.count, let parent = headerAvatars[seat].parent else {
            return CGPoint(x: seat == viewer ? area.minX + 46 : area.maxX - 46, y: area.maxY - headerH / 2)
        }
        return convert(headerAvatars[seat].position, from: parent)
    }

    /// The badge outline drawn along the sticker path from the top, clockwise, for `f` of its length.
    private func setTimerFrac(_ f: CGFloat) {
        guard let stroke = timerStroke, abs(f - lastTimerFrac) > 0.0006, outline.count > 2 else { return }
        lastTimerFrac = f
        let total = outlineLen.last ?? 0
        let target = total * max(0, min(1, f))
        let path = CGMutablePath()
        if target > 0.5 {
            path.move(to: outline[0])
            for i in 1...outline.count {
                let p = outline[i % outline.count]
                if outlineLen[i] >= target {
                    let q = outline[i - 1], l0 = outlineLen[i - 1]
                    let k = (target - l0) / max(0.0001, outlineLen[i] - l0)
                    path.addLine(to: CGPoint(x: q.x + (p.x - q.x) * k, y: q.y + (p.y - q.y) * k))
                    break
                }
                path.addLine(to: p)
            }
        }
        stroke.path = path
    }

    private func resetTimerRing() {
        header.removeAction(forKey: "refill")
        timerUrgent = false
        timerStroke?.strokeColor = ringColor
        timerStroke?.lineWidth = Self.ringWidth
        setTimerFrac(1)
    }

    /// The round is played: the outline refills smoothly (results read clean, no half-spent timer).
    private func refillTimerRing() {
        timerUrgent = false
        timerStroke?.strokeColor = ringColor
        timerStroke?.lineWidth = Self.ringWidth
        let from = max(0, lastTimerFrac)
        guard from < 0.999 else { return }
        header.removeAction(forKey: "refill")
        header.run(.customAction(withDuration: 0.8) { [weak self] _, t in
            let p = min(1, max(0, t / 0.8))
            let e = 1 - (1 - p) * (1 - p) * (1 - p)
            self?.setTimerFrac(from + (1 - from) * e)
        }, withKey: "refill")
    }

    private func bumpPoints(_ points: [Int], winner: Seat?) {
        for (i, l) in headerPoints.enumerated() where i < points.count { l.string = "\(points[i])" }
        headerArgs?.points = points
        if let w = winner, w >= 0, w < headerPoints.count {
            headerPoints[w].run(.sequence([.scale(to: 1.35, duration: 0.12), Motion.springScale(to: 1, duration: 0.5, damping: 0.5)]))
            if w < headerAvatars.count {
                headerAvatars[w].run(.sequence([.scale(to: 1.12, duration: 0.1), Motion.springScale(to: 1, duration: 0.55, damping: 0.5)]))
            }
        }
    }

    // MARK: Rounds chooser

    /// "ROUNDS [2 | 4 | 6]" at the top of the sheet — the creator's first move only. Changeable until Submit.
    private func buildChooser() {
        let node = SKNode()
        node.position = CGPoint(x: area.midX, y: sheetTop - 31)
        node.zPosition = 5
        let segW: CGFloat = 54, segH: CGFloat = 32, pad: CGFloat = 3
        let trackW = segW * 3 + pad * 2
        let cap = ColorContestLabel.caps("Rounds", size: 11, alpha: 0.55)
        let capW = cap.frame.width
        let total = capW + 14 + trackW
        cap.position = CGPoint(x: -total / 2 + capW / 2, y: 0)
        node.addChild(cap)
        let trackX = -total / 2 + capW + 14 + trackW / 2
        let trackSize = CGSize(width: trackW, height: segH + pad * 2)
        let track = SKSpriteNode(texture: ColorContestArt.pill(size: trackSize, primary: false))
        track.size = trackSize
        track.position = CGPoint(x: trackX, y: 0)
        node.addChild(track)
        let thumbSize = CGSize(width: segW, height: segH)
        let thumb = SKSpriteNode(texture: ColorContestArt.capsule(size: thumbSize, color: P.primary, key: "rounds-thumb"))
        thumb.size = thumbSize
        thumb.zPosition = 1
        node.addChild(thumb)
        chooserThumb = thumb
        chooserLabels = []
        chooserHits = []
        for (i, n) in R.roundOptions.enumerated() {
            let x = trackX - trackW / 2 + pad + segW * (CGFloat(i) + 0.5)
            let l = ColorContestLabel("\(n)", font: Theme.digits(16, .semibold), color: txt(0.7))
            l.position = CGPoint(x: x, y: 0)
            l.zPosition = 2
            node.addChild(l)
            chooserLabels.append((l, n))
            chooserHits.append((CGRect(x: node.position.x + x - segW / 2, y: node.position.y - 24, width: segW, height: 48), n))
            if n == chosenRounds { thumb.position = CGPoint(x: x, y: 0) }
        }
        refreshChooser(animated: false)
        content.addChild(node)
        chooser = node
    }

    private func refreshChooser(animated: Bool) {
        guard let thumb = chooserThumb else { return }
        for (l, n) in chooserLabels { l.uiColor = n == chosenRounds ? P.onPrimary : txt(0.7) }
        guard let target = chooserLabels.first(where: { $0.rounds == chosenRounds })?.label.position else { return }
        let to = CGPoint(x: target.x, y: 0)
        guard animated else { thumb.position = to; return }
        let from = thumb.position
        tween(0, 0.42) { p in
            let k = Motion.spring(CGFloat(p), damping: 0.78, frequency: 1.7)
            thumb.position = CGPoint(x: from.x + (to.x - from.x) * k, y: 0)
        }
    }

    private func chooseRounds(_ n: Int) {
        guard n != chosenRounds, R.roundOptions.contains(n), screen == .gallery || screen == .chosen else { return }
        haptic(.light)
        playSound(.select)
        chosenRounds = n
        UserDefaults.standard.set(n, forKey: Self.roundsKey)
        refreshChooser(animated: true)
    }

    // MARK: Turn (gallery -> chosen -> submit)

    private func buildTurn(_ state: R.State, animated: Bool) {
        newScreen(animated: animated)
        screen = .gallery
        let round = R.currentRound(state)
        screenRound = round
        timerFired = false
        chosenImage = nil; chosenSquare = nil; chosenPending = false; autoSubmitPending = false
        cached = nil; cachedMove = nil
        setHeader(state, round: round, caption: "Find this color", points: state.points, active: viewer)
        resetTimerRing()
        let creatorFirst = state.step == 0 && viewer == R.slot(0).seat
        turnInset = creatorFirst ? 56 : 0
        if creatorFirst { buildChooser() }
        let sw = R.swatch(state, round: round)
        // Under the gallery (visible while it slides in, or in the Lab demo).
        let hint = SKNode()
        hint.position = CGPoint(x: area.midX, y: (sheetTop - turnInset + area.minY) / 2 + 20)
        let a = ColorContestLabel("Pick the photo with the most", font: Theme.pro(16, .regular), color: txt(0.6))
        a.position = CGPoint(x: 0, y: 12)
        let b = ColorContestLabel(sw.name, font: Theme.pro(20, .bold), color: txt(0.85))
        b.position = CGPoint(x: 0, y: -16)
        hint.addChild(a)
        hint.addChild(b)
        if state.rounds[round].picks[1 - viewer] != nil {
            let chip = makeChip("\(friendName) has picked theirs", dot: P.mint)
            chip.position = CGPoint(x: 0, y: -62)
            hint.addChild(chip)
        }
        content.addChild(hint)
        sheetHint = hint
    }

    private func makeChip(_ text: String, dot: UIColor) -> SKNode {
        let node = SKNode()
        let label = ColorContestLabel(text, font: Theme.pro(13, .semibold), color: txt(0.8))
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

    /// The local player may act: start (or resume) the round's 90 s and open the gallery.
    private func activateTurn(_ state: R.State) {
        guard screen == .gallery || screen == .chosen else { return }
        let key = "\(state.seed).\(screenRound).\(viewer)"
        timerKey = key
        let now = Date().timeIntervalSince1970
        let stored = Self.storedStart(key)
        var start = stored ?? now
        #if DEBUG
        if debugDemo || debugHoldGallery != nil || debugHoldChosen != nil { start = now }
        if let left = debugTimeLeft { start = now - (Double(R.roundSeconds) - left) }
        #endif
        if start > now { start = now }
        if stored != start { Self.storeStart(key, start) }
        timerStart = start
        lastTickSecond = -1
        guard screen == .gallery else { return }
        #if DEBUG
        if (debugDemo || debugHoldChosen != nil) && debugHoldGallery == nil {
            let gen = generation
            at(0.7) { [weak self] in
                guard let self, self.generation == gen, self.screen == .gallery else { return }
                self.demoChoose()
            }
            return
        }
        #endif
        openGallery()
    }

    private func openGallery() {
        guard isInputEnabled, let host = hostViewController, let f = galleryFrame() else { return }
        gallery.embed(in: host, above: view, frame: f, dark: !Theme.isDay)
        gallery.layout(f)
        gallery.setVisible(true, animated: true)
    }

    private func stopTimer() {
        timerStart = nil
    }

    private func updateTimer() {
        guard let start = timerStart, screen == .gallery || screen == .chosen else { return }
        var remaining = Double(R.roundSeconds) - (Date().timeIntervalSince1970 - start)
        var held = false
        #if DEBUG
        if let h = debugHold { remaining = h; held = true }
        #endif
        setTimerFrac(CGFloat(max(0, min(1, remaining / Double(R.roundSeconds)))))
        let urgent = remaining <= 10
        if let s = timerStroke {
            if urgent {
                let t = Date().timeIntervalSince1970
                let pulse = CGFloat(0.5 + 0.5 * cos(t * 2 * .pi * 1.1))
                s.strokeColor = P.rose.withAlphaComponent(0.6 + 0.4 * pulse)
                s.lineWidth = Self.ringWidth + 1.6 * pulse
            } else if timerUrgent {
                s.strokeColor = ringColor
                s.lineWidth = Self.ringWidth
            }
        }
        timerUrgent = urgent
        // A soft tick each of the last 5 seconds (the outline pulses rose from 10 s).
        let sec = Int(remaining.rounded(.up))
        if !held, remaining > 0, sec <= 5, sec != lastTickSecond {
            lastTickSecond = sec
            playSound(.tick, volume: 0.6, pitch: sec == 1 ? 1.12 : 1)
        }
        if !held, !timerFired, remaining <= 0 {
            timerFired = true
            timeOut()
        }
    }

    private func elapsedMillis() -> Int {
        guard let s = timerStart else { return 0 }
        let ms = (Date().timeIntervalSince1970 - s) * 1000
        return ms.isFinite ? max(0, Int(ms)) : 0
    }

    /// 90 s are up: the last chosen photo goes in (even with the gallery reopened); none -> the 0% move.
    private func timeOut() {
        guard isInputEnabled else { return }
        haptic(.medium)
        playSound(.go, volume: 0.8, pitch: 0.75)
        if chosenImage != nil { submitChosen(); return }
        if chosenPending {
            autoSubmitPending = true
            let gen = generation
            at(2.5) { [weak self] in
                guard let self, self.generation == gen, self.autoSubmitPending else { return }
                self.autoSubmitPending = false
                self.timeUpNoPhoto()
            }
            return
        }
        timeUpNoPhoto()
    }

    private func timeUpNoPhoto() {
        guard isInputEnabled, let s = shownState, screen == .gallery || screen == .chosen else { return }
        let rounds: Int? = s.step == 0 ? chosenRounds : nil
        gallery.remove(animated: true)
        newScreen(animated: true)
        screen = .timeUp
        setTimerFrac(0)
        timeUpSub = buildTimeUp("No photo this round", animated: true)
        clearTimerKey()
        cached = nil
        cachedMove = nil
        submit(R.timeoutMove(rounds: rounds))
    }

    /// Flat sad face + "Time's up" in the resting area (above the host panel).
    private func buildTimeUp(_ sub: String, animated: Bool) -> ColorContestLabel {
        let side: CGFloat = 104
        let cy = (restTop + restBottom) / 2 + 40
        let face = SKSpriteNode(texture: ColorContestArt.sadFace(side: side))
        face.size = CGSize(width: side, height: side)
        face.position = CGPoint(x: area.midX, y: cy)
        content.addChild(face)
        let title = ColorContestLabel("Time's up", font: Theme.pro(26, .bold))
        title.position = CGPoint(x: area.midX, y: cy - side / 2 - 34)
        content.addChild(title)
        let subL = ColorContestLabel(sub, font: Theme.pro(15, .regular), color: txt(0.62))
        subL.position = CGPoint(x: area.midX, y: title.position.y - 32)
        content.addChild(subL)
        if animated {
            popIn(face, delay: 0.05, duration: 0.6, from: 0.85)
            appear(title, delay: 0.2)
            appear(subL, delay: 0.3)
        }
        return subL
    }

    private func clearTimerKey() {
        if let k = timerKey { Self.storeStart(k, nil) }
    }

    /// Round start times ("seed.round.seat" -> epoch seconds), so closing and reopening doesn't reset the 90 s.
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

    /// A photo was tapped in the gallery (or the Lab demo made one).
    private func photoPicked() {
        guard isInputEnabled, screen == .gallery || screen == .chosen else { return }
        haptic(.light)
        playSound(.select, pitch: 1.1)
        chosenImage = nil
        chosenSquare = nil
        chosenPending = true
        showChosen(buttons: true)
    }

    private func photoLoaded(_ image: UIImage?) {
        guard screen == .gallery || screen == .chosen else { return }
        chosenPending = false
        guard let image else {
            if screen == .chosen { reopenGallery() }
            return
        }
        chosenImage = image
        let sq = ColorContestAnalyzer.squareImage(image, side: 720)
        chosenSquare = sq
        if screen == .chosen { setChosenPhoto(sq, animated: true) }
        if autoSubmitPending { autoSubmitPending = false; submitChosen(); return }
        #if DEBUG
        if debugAuto, debugHoldChosen == nil, screen == .chosen {
            let gen = generation
            at(1.6) { [weak self] in
                guard let self, self.generation == gen, self.screen == .chosen else { return }
                self.submitChosen()
            }
        }
        #endif
    }

    /// The gallery slides away; the chosen photo springs in BIG with back + Submit.
    private func showChosen(buttons withButtons: Bool) {
        screen = .chosen
        gallery.setVisible(false, animated: true)
        removeButtons()
        chosenLayer?.removeFromParent()
        sheetHint?.run(.fadeOut(withDuration: 0.15))
        let layer = SKNode()
        content.addChild(layer)
        chosenLayer = layer
        let side = bigSide
        let pad = (side * 0.037).rounded(), radius = (side * 0.075).rounded()
        let outer = CGSize(width: side + pad * 2, height: side + pad * 2)
        let card = SKSpriteNode(texture: ColorContestArt.card(size: outer, radius: radius))
        card.size = outer
        let rest = bigCenter
        card.position = rest
        layer.addChild(card)
        let photo = SKSpriteNode(color: .clear, size: CGSize(width: side, height: side))
        photo.zPosition = 1
        card.addChild(photo)
        chosenPhoto = photo
        if let sq = chosenSquare {
            setChosenPhoto(sq, animated: false)
        } else {
            let l = ColorContestLabel.caps("Opening photo", size: 11, alpha: 0.45)
            l.zPosition = 2
            card.addChild(l)
            chosenLoading = l
        }
        card.position = CGPoint(x: rest.x, y: rest.y - 70)
        card.setScale(0.92)
        card.alpha = 0
        tween(0, 0.65) { p in
            let k = Motion.spring(CGFloat(p), damping: 0.74, frequency: 1.5)
            card.position = CGPoint(x: rest.x, y: rest.y - 70 * (1 - k))
            card.setScale(0.92 + 0.08 * k)
            card.alpha = CGFloat(min(1, p * 3))
        }
        guard withButtons else { return }
        let rowW = min(area.width - 40, 440), gap: CGFloat = 12
        let backW = max(72, (rowW * 0.25).rounded()), submitW = rowW - backW - gap
        let x0 = area.midX - rowW / 2
        addButton(.back, width: backW, center: CGPoint(x: x0 + backW / 2, y: buttonY), delay: 0.12) { [weak self] in self?.reopenGallery() }
        addButton(.submit, width: submitW, center: CGPoint(x: x0 + backW + gap + submitW / 2, y: buttonY), delay: 0.16) { [weak self] in
            self?.submitChosen()
        }
    }

    private func setChosenPhoto(_ square: UIImage, animated: Bool) {
        guard let photo = chosenPhoto else { return }
        let side = photo.size.width, pad = (side * 0.037).rounded(), radius = (side * 0.075).rounded()
        photo.texture = ColorContestArt.photo(square, side: side, radius: radius - pad * 0.6)
        photo.colorBlendFactor = 0
        chosenLoading?.removeFromParent()
        chosenLoading = nil
        if animated {
            photo.alpha = 0
            photo.run(.fadeIn(withDuration: 0.25))
        }
    }

    /// Blue back capsule: the gallery slides back up (the chosen photo is kept until another one is picked).
    private func reopenGallery() {
        guard isInputEnabled, screen == .chosen else { return }
        haptic(.light)
        playSound(.tap)
        screen = .gallery
        removeButtons()
        if let l = chosenLayer {
            l.run(.sequence([.group([.moveBy(x: 0, y: -60, duration: 0.28), .fadeOut(withDuration: 0.25)]), .removeFromParent()]))
        }
        chosenLayer = nil
        chosenPhoto = nil
        chosenLoading = nil
        sheetHint?.run(.fadeIn(withDuration: 0.3))
        #if DEBUG
        if debugDemo, !gallery.isEmbedded {
            let gen = generation
            at(0.9) { [weak self] in
                guard let self, self.generation == gen, self.screen == .gallery else { return }
                self.demoChoose()
            }
            return
        }
        #endif
        openGallery()
    }

    /// Green Submit (also the time-out path): analyze + make the travelling thumbnail (as good as the message's URL
    /// budget allows), then hand the move to the host (-> `animate`).
    private func submitChosen() {
        guard isInputEnabled, let s = shownState, let image = chosenImage, screen == .chosen || screen == .gallery else { return }
        if screen == .gallery { showChosen(buttons: false) }
        screen = .submitting
        haptic(.medium)
        playSound(.tap)
        removeButtons()
        gallery.setVisible(false, animated: true)
        chooser?.run(.fadeAlpha(to: 0.35, duration: 0.2))
        let caption = ColorContestLabel("Reading colors…", font: Theme.pro(15, .regular), color: txt(0.6))
        caption.position = CGPoint(x: area.midX, y: buttonY)
        content.addChild(caption)
        appear(caption, delay: 0.1)
        let round = screenRound, gen = generation, seat = viewer
        let target = R.swatch(s, round: round).hex
        let rounds: Int? = s.step == 0 ? chosenRounds : nil
        let ms = min(elapsedMillis(), R.roundSeconds * 1000)
        let square = chosenSquare ?? image
        DispatchQueue.global(qos: .userInitiated).async {
            let a = ColorContestAnalyzer.analyze(image, target: target)
            var move = a.move(ms: ms, rounds: rounds)
            let base = move
            move.p = ColorContestPhoto.encode(square) { candidate in
                var m = base
                m.p = candidate
                return ColorContestPhoto.urlLength(before: s, move: m, seat: seat) <= ColorContestPhoto.urlBudget
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == gen, self.screen == .submitting, self.isInputEnabled else { return }
                self.cached = a
                self.cachedMove = move
                if let p = move.p { ColorContestPhotoCache.store(p, seed: s.seed, round: round, seat: seat) }
                ColorContestPhotoCache.storeLocal(square, seed: s.seed, round: round, seat: seat)
                self.clearTimerKey()
                self.submit(move)
            }
        }
    }

    // MARK: Buttons + touches

    private func addButton(_ kind: ButtonKind, width: CGFloat, center: CGPoint, delay: Double = 0.05, action: @escaping () -> Void) {
        let size = CGSize(width: width, height: Self.buttonH)
        let b: SKSpriteNode
        switch kind {
        case .primary(let title):
            b = SKSpriteNode(texture: ColorContestArt.pill(size: size, primary: true))
            let l = ColorContestLabel(title, font: Theme.pro(17, .semibold), color: P.onPrimary)
            l.zPosition = 1
            b.addChild(l)
        case .back:
            b = SKSpriteNode(texture: ColorContestArt.capsule(size: size, color: UIColor(hex: Theme.isDay ? 0x007AFF : 0x0A84FF), key: "blue"))
            if let t = ColorContestArt.symbol("arrow.uturn.backward", pointSize: 19, color: .white) {
                let s = SKSpriteNode(texture: t)
                s.size = t.size()
                s.zPosition = 1
                b.addChild(s)
            }
        case .submit:
            b = SKSpriteNode(texture: ColorContestArt.capsule(size: size, color: UIColor(hex: Theme.isDay ? 0x34C759 : 0x30D158), key: "green"))
            let l = ColorContestLabel("Submit", font: Theme.pro(17, .semibold), color: .white)
            l.zPosition = 1
            b.addChild(l)
        }
        b.size = size
        b.position = center
        b.zPosition = 20
        content.addChild(b)
        appear(b, delay: delay, duration: 0.45, rise: 12)
        buttons.append(Button(node: b, action: action))
    }

    private func removeButtons() {
        for b in buttons {
            b.node.run(.sequence([.group([.fadeOut(withDuration: 0.18), .scale(to: 0.98, duration: 0.18)]), .removeFromParent()]))
        }
        buttons = []
    }

    private func button(at touches: Set<UITouch>) -> Button? {
        guard let t = touches.first else { return nil }
        let p = t.location(in: content)
        return buttons.first { $0.node.frame.insetBy(dx: -6, dy: -10).contains(p) }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressed = button(at: touches)?.node
        pressed?.run(.scale(to: 0.96, duration: 0.08))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressed?.run(.scale(to: 1, duration: 0.12))
        defer { pressed = nil }
        if pressed == nil, let r = myAvatarRect(touches) { showQuickSettings(below: r); return }
        if isInputEnabled, chooser != nil, let t = touches.first {
            let p = t.location(in: content)
            if let hit = chooserHits.first(where: { $0.rect.contains(p) }) { chooseRounds(hit.rounds); return }
        }
        if isInputEnabled, let b = button(at: touches), b.node === pressed { b.action() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        pressed?.run(.scale(to: 1, duration: 0.12))
        pressed = nil
    }

    #if DEBUG
    /// `-colorDemo YES`: a generated test photo becomes the chosen photo. Seat 0 gets the best-matching scene,
    /// seat 1 the runner-up (close contests), unless `-colorDemoImage N` picks one.
    private func demoChoose() {
        guard let s = shownState else { return }
        photoPicked()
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
            DispatchQueue.main.async { [weak self] in self?.photoLoaded(img) }
        }
    }

    /// `-colorReplayDemo N`: the Lab never replays on one device, so replay the last N moves of the shown
    /// state like a friend's turn (sealed card / reveal paths).
    private func runDebugReplay(_ state: R.State, count: Int) {
        var states = [R.newMatch(MatchSetup(seed: state.seed, seats: 2))]
        var moves: [(R.Move, Seat)] = []
        for k in 0..<max(0, min(state.step, R.maxSteps)) {
            let (round, seat) = R.slot(k)
            guard round < state.rounds.count, let p = state.rounds[round].picks[seat] else { break }
            let m = R.Move(m: p.m, ms: p.ms, n: k == 0 ? state.planned : nil, p: p.p)
            moves.append((m, seat))
            states.append(R.apply(m, by: seat, to: states[states.count - 1]))
        }
        let first = max(0, moves.count - count)
        guard first < moves.count else { return }
        debugReplaying = true
        gallery.remove(animated: false)
        func step(_ i: Int) {
            guard i < moves.count else {
                debugReplaying = false
                if isInputEnabled, let s = shownState { buildTurn(s, animated: true); activateTurn(s) }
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

    /// A pick's photo: the travelling thumbnail (cached on the way) or the cache (own picks in high resolution).
    private func pickPhoto(_ state: R.State, round: Int, seat: Seat) -> UIImage? {
        guard round >= 0, round < state.rounds.count, seat >= 0, seat < 2 else { return nil }
        let p = state.rounds[round].picks[seat]?.p
        return ColorContestPhotoCache.image(seed: state.seed, round: round, seat: seat, p: p)
    }

    /// Dots start in the photo's own colors (local analysis, or rebuilt from the thumbnail); without a photo they
    /// start as quiet neutral dots. Matched dots end in the target color, the rest in tonal gray.
    private func makeCard(m: String, target hex: UInt32, side: CGFloat, photo: UIImage?, colors: [UInt32]? = nil,
                          sealed: Bool = false) -> Card {
        let bits = R.decodeMask(m).map(R.maskBits) ?? Array(repeating: false, count: R.cellCount)
        let target = ColorContestRGB(hex: hex)
        let day = Theme.isDay
        let cellColors = sealed ? nil : (colors ?? photo.flatMap(ColorContestPhoto.cellColors))
        let flat = sealed || (cellColors == nil && !bits.contains(true))
        var start: [ColorContestRGB] = [], end: [ColorContestRGB] = []
        for i in 0..<R.cellCount {
            var light: CGFloat = 0.5
            if !flat, let c = cellColors, i < c.count {
                let s = ColorContestRGB(hex: c[i])
                light = s.lightness
                start.append(s)
            } else {
                start.append(ColorContestRGB(gray: day ? 0.8 : 0.5))
            }
            if flat {
                end.append(ColorContestRGB(gray: day ? 0.74 : 0.34))
            } else if bits[i] {
                // Vivid tint of the target, keeping a whisper of the photo's light.
                let lift = cellColors == nil ? 0 : (light - 0.5) * 0.2
                end.append(target.mix(lift >= 0 ? ColorContestRGB(gray: 1) : ColorContestRGB(gray: 0), abs(lift)))
            } else if cellColors == nil {
                end.append(ColorContestRGB(gray: day ? 0.74 : 0.34))
            } else if day {
                // Quiet light tonal gray (the photo stays readable as a monochrome).
                end.append(ColorContestRGB(gray: 0.5 + 0.4 * light).mix(ColorContestRGB(hex: 0xB4BACB), 0.12))
            } else {
                // Tonal gray, a touch of dusk violet.
                end.append(ColorContestRGB(gray: 0.15 + 0.6 * light).mix(ColorContestRGB(hex: 0x5B4677), 0.14))
            }
        }
        let grid = ColorContestDotGrid(side: side, start: start, end: end, matched: flat ? Array(repeating: false, count: R.cellCount) : bits)
        let card = Card(grid: grid, side: side)
        // Padding/radius proportional to the side so a scaled-down big card matches a small one exactly.
        let pad = (side * 0.037).rounded(), radius = (side * 0.075).rounded()
        let bg = SKSpriteNode(texture: ColorContestArt.card(size: CGSize(width: side + pad * 2, height: side + pad * 2), radius: radius))
        bg.size = CGSize(width: side + pad * 2, height: side + pad * 2)
        card.node.addChild(bg)
        if !sealed, let img = photo {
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

    /// Photo -> dots: the grid fades in as an overlapping mosaic over the photo and settles into round dots.
    private func pixelate(_ card: Card, at t0: Double) {
        guard card.photo != nil else { return }
        card.grid.alpha = 0
        card.grid.setMosaic(1.32)
        tween(t0, 0.6) { p in
            let e = CGFloat(1 - pow(1 - p, 2.4))
            card.grid.alpha = CGFloat(min(1, p * 1.8))
            card.grid.setMosaic(1.32 - 0.32 * e)
            card.photo?.alpha = 1 - CGFloat(p)
        }
    }

    private static func pctText(_ v: Double) -> String { String(format: "%.1f%%", v) }

    // MARK: Animate

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        guard before.result == nil, R.isPlayable(before) else { show(after); completion(); return }
        if pendingCompletion != nil { complete() }
        pendingCompletion = completion
        animStart = clock
        content.speed = 1
        let round = R.slot(before.step).round
        if let p = move.p { ColorContestPhotoCache.store(p, seed: before.seed, round: round, seat: seat) }
        let both = after.rounds[round].picks.allSatisfy { $0 != nil }
        if seat == viewer, localSeat != nil {
            // However the move was made (gallery, time-out, Lab bot), this round's clock is done.
            Self.storeStart("\(before.seed).\(round).\(seat)", nil)
        }
        stopTimer()
        gallery.remove(animated: true)
        if seat == viewer {
            if R.isTimeout(move) {
                setHeader(after, round: round, caption: "Find this color", points: before.points, active: viewer)
                if screen != .timeUp || isReplay {
                    newScreen(animated: true)
                    screen = .timeUp
                    setTimerFrac(0)
                    timeUpSub = buildTimeUp("No photo this round", animated: true)
                }
                at(1.5) { [weak self] in
                    guard let self else { return }
                    if both {
                        self.newScreen(animated: true)
                        self.headerCaption?.string = R.roundTitle(round, after).uppercased()
                        self.refillTimerRing()
                        self.playReveal(round, after, myCard: nil, newPoints: after.points) { [weak self] in self?.finishMove(after) }
                    } else {
                        self.timeUpSub?.string = "\(self.friendName) plays next"
                        self.at(1.0) { [weak self] in self?.finishMove(after) }
                    }
                }
                return
            }
            let a = (!isReplay && cachedMove == move) ? cached : nil
            refillTimerRing()
            if both {
                // Second in the round: straight to the side-by-side reveal (my photo slides over to the left).
                setHeader(after, round: round, caption: R.roundTitle(round, after), points: before.points, active: viewer)
                let seamless = screen == .submitting && a != nil
                let side = bigSide, center = bigCenter
                newScreen(animated: !seamless)
                let card = makeCard(m: move.m, target: R.swatch(after, round: round).hex, side: side,
                                    photo: a?.square ?? pickPhoto(after, round: round, seat: seat), colors: a?.cellColors)
                card.node.position = center
                content.addChild(card.node)
                if !seamless { popIn(card.node, delay: 0.05, duration: 0.5, from: 0.94) }
                playReveal(round, after, myCard: card, newPoints: after.points) { [weak self] in self?.finishMove(after) }
                return
            }
            setHeader(after, round: round, caption: "Find this color", points: before.points, active: viewer)
            playAnalysis(move, round: round, state: after, analysis: a) { [weak self] card, counter, caption in
                guard let self else { return }
                caption.string = "\(self.friendName) gets the same color next"
                self.settle(card, counter, caption)
                self.at(1.4) { [weak self] in self?.finishMove(after) }
            }
        } else if before.rounds[round].picks[viewer] != nil {
            setHeader(after, round: round, caption: R.roundTitle(round, after), points: before.points, active: seat)
            resetTimerRing()
            newScreen(animated: true)
            playReveal(round, after, myCard: nil, newPoints: after.points) { [weak self] in self?.finishMove(after) }
        } else {
            setHeader(after, round: round, caption: R.roundTitle(round, after), points: before.points, active: seat)
            resetTimerRing()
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

    /// First in the round: photo in the big card -> dots -> diagonal wave + eased counter -> small burst.
    private func playAnalysis(_ move: R.Move, round: Int, state: R.State, analysis: ColorContestAnalysis?,
                              then next: @escaping (Card, ColorContestLabel, ColorContestLabel) -> Void) {
        // From the chosen photo the card is already in place: no fade, the dots grow out of the same photo.
        let seamless = screen == .submitting && analysis != nil
        let side = bigSide, center = bigCenter
        newScreen(animated: !seamless)
        screen = .analysis
        screenRound = round
        let sw = R.swatch(state, round: round)
        let card = makeCard(m: move.m, target: sw.hex, side: side,
                            photo: analysis?.square ?? pickPhoto(state, round: round, seat: viewer), colors: analysis?.cellColors)
        card.node.position = center
        content.addChild(card.node)
        let cells = R.decodeMask(move.m).map(R.popcount) ?? 0
        let final = R.percent(cells)

        let cardBottom = center.y - side * 1.074 / 2
        let counterY = max(area.minY + 44, (cardBottom + area.minY) / 2 + 14)
        let counter = ColorContestLabel(Self.pctText(0), font: Theme.digits(40, .heavy))
        counter.position = CGPoint(x: area.midX, y: counterY)
        content.addChild(counter)
        let caption = ColorContestLabel("of the photo is \(sw.name)", font: Theme.pro(15, .regular), color: txt(0.7))
        caption.fit(area.width - 40)
        caption.position = CGPoint(x: area.midX, y: counterY - 32)
        content.addChild(caption)

        if !seamless { popIn(card.node, delay: 0.05, duration: 0.6, from: 0.94) }
        appear(counter, delay: 0.2)
        appear(caption, delay: 0.3)

        var t = 0.55
        if card.photo != nil {
            let d0 = seamless ? 0.35 : 0.75
            pixelate(card, at: d0)
            t = d0 + 0.7
        }
        let wave = 2.4
        at(t) { [weak self] in self?.playSound(.whoosh, volume: 0.5, pitch: 0.8) }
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
                Motion.burst(at: counter.position, in: self.content, colors: [ColorContestArt.color(sw.hex), self.winColor, self.txt(0.9)],
                             count: 20, radius: 64, dotSize: 2.6, zPosition: 30)
            }
            self.hapticNotify(.success)
            self.playSound(cells > 0 ? .correct : .select, volume: 0.75)
        }
        at(t + wave + 0.9) { next(card, counter, caption) }
    }

    /// First in the round: the big card settles above the host's Send panel (same layout as the waiting screen).
    private func settle(_ card: Card, _ counter: ColorContestLabel, _ caption: ColorContestLabel) {
        let from = card.node.position, s0 = card.node.xScale, to = restCenter, s1 = restSide / card.side
        let c0 = counter.position, c1 = CGPoint(x: area.midX, y: restCounterY)
        let k0 = caption.position, k1 = CGPoint(x: area.midX, y: restCounterY - 34)
        tween(0.1, 0.7) { p in
            let e = Motion.spring(CGFloat(p), damping: 0.86, frequency: 1.4)
            func lerp(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e) }
            card.node.position = lerp(from, to)
            card.node.setScale(s0 + (s1 - s0) * e)
            counter.position = lerp(c0, c1)
            caption.position = lerp(k0, k1)
        }
    }

    /// Small avatar + name under a reveal card.
    private func nameTag(seat: Seat, _ name: String, maxWidth: CGFloat) -> SKNode {
        let node = SKNode()
        let label = ColorContestLabel.caps(name, size: 11, alpha: 0.62)
        label.fit(maxWidth - 26)
        let lw = label.frame.width
        let r: CGFloat = 8.5
        let dot = avatarCircle(seat: seat, label: name, radius: r, ring: 1.5)
        let total = r * 2 + 7 + lw
        dot.position = CGPoint(x: -total / 2 + r, y: 0)
        label.position = CGPoint(x: -total / 2 + r * 2 + 7 + lw / 2, y: 0)
        node.addChild(dot)
        node.addChild(label)
        return node
    }

    /// Both picks side by side: the two PHOTOS (mine / friend's), then both pixelate together, the diagonal wave grays
    /// the non-matching dots on both while both counters count up, then the winner's side gets "+1" and a confetti
    /// burst that flies into their header circle (the points tick up on arrival). `instant`: the settled result.
    private func playReveal(_ round: Int, _ state: R.State, myCard: Card?, instant: Bool = false,
                            newPoints: [Int]? = nil, then next: @escaping () -> Void) {
        screen = .reveal
        screenRound = round
        let sw = R.swatch(state, round: round)
        let me = viewer, friend = 1 - viewer
        guard round >= 0, round < state.rounds.count,
              let mine = state.rounds[round].picks[me], let theirs = state.rounds[round].picks[friend] else { next(); return }
        let small = smallSide, outer = small * 1.074
        let leftC = CGPoint(x: leftX, y: revealY), rightC = CGPoint(x: rightX, y: revealY)

        let my: Card
        if let c = myCard {
            my = c
            let from = c.node.position, s0 = c.node.xScale, s1 = small / c.side
            tween(0.05, 0.7) { p in
                let e = Motion.spring(CGFloat(p), damping: 0.84, frequency: 1.4)
                c.node.position = CGPoint(x: from.x + (leftC.x - from.x) * e, y: from.y + (leftC.y - from.y) * e)
                c.node.setScale(s0 + (s1 - s0) * e)
            }
        } else {
            // Settled result (waiting screen): dots only, rebuilt in tonal grays from the cached photos when present.
            let photo = pickPhoto(state, round: round, seat: me)
            my = makeCard(m: mine.m, target: sw.hex, side: small, photo: instant ? nil : photo,
                          colors: instant ? photo.flatMap(ColorContestPhoto.cellColors) : nil)
            my.node.position = leftC
            content.addChild(my.node)
            if !instant { popIn(my.node, duration: 0.55, from: 0.92) }
        }
        let theirPhoto = pickPhoto(state, round: round, seat: friend)
        let their = makeCard(m: theirs.m, target: sw.hex, side: small, photo: instant ? nil : theirPhoto,
                             colors: instant ? theirPhoto.flatMap(ColorContestPhoto.cellColors) : nil)
        their.node.position = rightC
        content.addChild(their.node)
        if !instant { popIn(their.node, delay: myCard == nil ? 0.18 : 0.4, duration: 0.6, from: 0.9) }

        let tagY = revealY - outer / 2 - 19
        let myTag = nameTag(seat: me, "You", maxWidth: small)
        myTag.position = CGPoint(x: leftX, y: tagY)
        let theirTag = nameTag(seat: friend, friendName, maxWidth: small)
        theirTag.position = CGPoint(x: rightX, y: tagY)
        let myPct = ColorContestLabel(Self.pctText(instant ? R.percent(mine.cells) : 0), font: Theme.digits(26, .bold))
        myPct.position = CGPoint(x: leftX, y: tagY - 30)
        let theirPct = ColorContestLabel(Self.pctText(instant ? R.percent(theirs.cells) : 0), font: Theme.digits(26, .bold))
        theirPct.position = CGPoint(x: rightX, y: tagY - 30)
        for n in [myTag, theirTag, myPct, theirPct] { content.addChild(n) }

        let winner: Seat? = mine.cells == theirs.cells ? nil : (mine.cells > theirs.cells ? me : friend)
        let resultY = tagY - 30 - 46
        let titleText: String
        if let w = winner { titleText = w == me ? "You take the round" : "\(friendName) takes the round" } else { titleText = "Tie — no point" }
        let result = ColorContestLabel(titleText, font: Theme.pro(22, .bold))
        result.fit(area.width - 40)
        result.position = CGPoint(x: area.midX, y: resultY)
        content.addChild(result)

        func markWinner() {
            guard let w = winner else { return }
            let (win, lose) = w == me ? (myPct, theirPct) : (theirPct, myPct)
            win.uiColor = winColor
            lose.uiColor = txt(0.45)
        }

        if instant {
            my.grid.finish()
            their.grid.finish()
            markWinner()
            next()
            return
        }

        result.alpha = 0
        // Both photos side by side (held a beat: seeing the friend's photo is the moment), then -> dots together,
        // then one diagonal wave across both. The counters join with the dots (no "0.0%" under the photos).
        let photos = my.photo != nil || their.photo != nil
        let tPix = (myCard == nil ? 1.25 : 1.45) + (photos ? 0.55 : 0)
        appear(myTag, delay: 0.35)
        appear(theirTag, delay: 0.43)
        appear(myPct, delay: photos ? tPix + 0.15 : 0.5)
        appear(theirPct, delay: photos ? tPix + 0.23 : 0.58)
        pixelate(my, at: tPix)
        pixelate(their, at: tPix)
        let tWave = tPix + (photos ? 0.75 : 0.1)
        let wave = 2.1
        at(tWave) { [weak self] in self?.playSound(.whoosh, volume: 0.5, pitch: 0.8) }
        tween(tWave, wave + 0.3) { p in
            let w = p * (wave + 0.3) / wave
            my.grid.setWave(w, transition: 0.16)
            their.grid.setWave(w, transition: 0.16)
            myPct.string = Self.pctText(R.percent(my.grid.litCount(at: w, transition: 0.16)))
            theirPct.string = Self.pctText(R.percent(their.grid.litCount(at: w, transition: 0.16)))
        }
        let tEnd = tWave + wave + 0.3
        at(tEnd) { [weak self] in
            guard let self else { return }
            myPct.string = Self.pctText(R.percent(mine.cells))
            theirPct.string = Self.pctText(R.percent(theirs.cells))
            markWinner()
            self.popIn(result, duration: 0.55, from: 0.9)
            guard let w = winner else {
                self.haptic(.light)
                self.playSound(.select)
                return
            }
            let (winPct, winCard) = w == me ? (myPct, my) : (theirPct, their)
            winPct.run(.sequence([.scale(to: 1.14, duration: 0.12), Motion.springScale(to: 1, duration: 0.5, damping: 0.5)]))
            if w == me { self.hapticNotify(.success) } else { self.haptic(.light) }
            self.playSound(w == me ? .correct : .pop, volume: 0.8)
            // "+1" badge on the winner's card corner; its confetti flies into the winner's header circle.
            let badgePos = CGPoint(x: winCard.node.position.x + outer / 2 - 16, y: revealY + outer / 2 - 12)
            let badge = self.plusOneBadge()
            badge.position = badgePos
            badge.zPosition = 30
            self.content.addChild(badge)
            self.popIn(badge, delay: 0.1, duration: 0.6, from: 0.4)
            self.at(0.12) { [weak self] in self?.playSound(.pop, volume: 0.7, pitch: 1.2) }
            let target = self.avatarCenter(w)
            self.at(0.32) { [weak self] in
                guard let self else { return }
                self.confetti(from: self.convert(badgePos, from: self.content), to: target,
                              colors: [ColorContestArt.color(sw.hex), self.winColor, self.color(for: w),
                                       Theme.isDay ? self.color(for: w).withAlphaComponent(0.55) : self.txt(0.92)]) { [weak self] in
                    self?.bumpPoints(newPoints ?? state.points, winner: w)
                    self?.playSound(.sparkle, volume: 0.7)
                }
            }
        }
        at(tEnd + 2.1, next)
    }

    /// Gold "+1" capsule.
    private func plusOneBadge() -> SKNode {
        let node = SKNode()
        let size = CGSize(width: 48, height: 30)
        let bg = SKSpriteNode(texture: ColorContestArt.capsule(size: size, color: winColor, key: "plus1"))
        bg.size = size
        node.addChild(bg)
        let l = ColorContestLabel("+1", font: Theme.pro(16, .bold), color: Theme.isDay ? .white : Theme.Dusk.ink)
        l.zPosition = 1
        node.addChild(l)
        return node
    }

    /// A small burst of confetti that gathers and flies along soft curves into `to` (scene coordinates). `arrive` runs
    /// when the first piece lands.
    private func confetti(from: CGPoint, to: CGPoint, colors: [UIColor], count: Int = 22, arrive: @escaping () -> Void) {
        var rng = SeededRandom(raw: 0xC0FE77 &+ UInt64(generation))
        var landed = false
        for i in 0..<count {
            let w = CGFloat(rng.double(4.5, 7.5)), h = CGFloat(rng.double(2.8, 4))
            let piece = SKShapeNode(rectOf: CGSize(width: w, height: h), cornerRadius: h * 0.4)
            piece.fillColor = colors[i % colors.count]
            piece.strokeColor = .clear
            piece.position = from
            piece.zRotation = CGFloat(rng.double(0, 6.28))
            fx.addChild(piece)
            let a = Double(i) / Double(count) * 2 * .pi + rng.jitter(0.25)
            let d = rng.double(26, 58)
            let mid = CGPoint(x: from.x + CGFloat(cos(a) * d), y: from.y + CGFloat(sin(a) * d))
            let spin = CGFloat(rng.double(-9, 9))
            let r0 = piece.zRotation
            tween(0, 0.34) { p in
                let e = CGFloat(1 - (1 - p) * (1 - p))
                piece.position = CGPoint(x: from.x + (mid.x - from.x) * e, y: from.y + (mid.y - from.y) * e)
                piece.zRotation = r0 + spin * 0.2 * CGFloat(p)
            }
            // Curve toward the target with a sideways bow.
            let dx = to.x - mid.x, dy = to.y - mid.y
            let len = max(1, hypot(dx, dy))
            let bow = CGFloat(rng.double(-0.35, 0.35)) * len
            let ctrl = CGPoint(x: (mid.x + to.x) / 2 - dy / len * bow, y: (mid.y + to.y) / 2 + dx / len * bow)
            let delay = 0.3 + Double(i) * 0.022
            let dur = rng.double(0.52, 0.72)
            tween(delay, dur) { p in
                let t = CGFloat(p < 0.5 ? 2 * p * p : 1 - 2 * (1 - p) * (1 - p))
                let u = 1 - t
                piece.position = CGPoint(x: u * u * mid.x + 2 * u * t * ctrl.x + t * t * to.x,
                                         y: u * u * mid.y + 2 * u * t * ctrl.y + t * t * to.y)
                piece.zRotation = r0 + spin * (0.2 + CGFloat(p))
                piece.setScale(1 - 0.55 * t)
                piece.alpha = p > 0.82 ? CGFloat((1 - p) / 0.18) : 1
            }
            at(delay + dur) {
                piece.removeFromParent()
                if !landed { landed = true; arrive() }
            }
        }
    }

    /// Friend played a round you haven't: a sealed card, no score, no photo.
    private func playSealed(_ round: Int, _ state: R.State, then next: @escaping () -> Void) {
        newScreen(animated: true)
        screen = .sealed
        screenRound = round
        let sw = R.swatch(state, round: round)
        let side = restSide
        let card = makeCard(m: R.emptyMask, target: sw.hex, side: side, photo: nil, sealed: true)
        card.node.position = restCenter
        content.addChild(card.node)
        card.grid.shimmer(-1)
        let glowNode = SKSpriteNode(texture: ColorContestArt.glow(sw.hex, side: 256, strength: 0.6))
        glowNode.size = CGSize(width: side * 0.7, height: side * 0.7)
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
        title.position = CGPoint(x: area.midX, y: restCounterY + 4)
        let sub = ColorContestLabel("Your turn — same color, no peeking", font: Theme.pro(15, .regular), color: txt(0.7))
        sub.position = CGPoint(x: area.midX, y: restCounterY - 26)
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
        let active = R.phase(of: state).activeSeat
        guard let round = state.rounds.indices.last(where: { state.rounds[$0].picks[viewer] != nil }),
              let mine = state.rounds[round].picks[viewer] else {
            let r = R.currentRound(state)
            setHeader(state, round: r, caption: R.roundTitle(r, state), points: state.points, active: active)
            resetTimerRing()
            let l = ColorContestLabel("\(friendName) picks first", font: Theme.pro(20, .semibold), color: txt(0.8))
            l.position = CGPoint(x: area.midX, y: (restTop + restBottom) / 2)
            content.addChild(l)
            return
        }
        screenRound = round
        setHeader(state, round: round, caption: R.roundTitle(round, state), points: state.points, active: active)
        resetTimerRing()
        let sw = R.swatch(state, round: round)
        if state.rounds[round].picks[1 - viewer] != nil {
            playReveal(round, state, myCard: nil, instant: true) {}
            screen = .waiting
            return
        }
        if R.isTimeout(mine) {
            _ = buildTimeUp("\(friendName) plays next", animated: false)
            return
        }
        let card = makeCard(m: mine.m, target: sw.hex, side: restSide, photo: nil,
                            colors: pickPhoto(state, round: round, seat: viewer).flatMap(ColorContestPhoto.cellColors))
        card.grid.finish()
        card.node.position = restCenter
        content.addChild(card.node)
        let pct = ColorContestLabel(Self.pctText(R.percent(mine.cells)), font: Theme.digits(40, .heavy))
        pct.position = CGPoint(x: area.midX, y: restCounterY)
        content.addChild(pct)
        let cap = ColorContestLabel("\(friendName) gets the same color next", font: Theme.pro(15, .regular), color: txt(0.7))
        cap.fit(area.width - 40)
        cap.position = CGPoint(x: area.midX, y: restCounterY - 34)
        content.addChild(cap)
    }

    /// Result + round-by-round summary with both photos per round (when cached); the header shows the final points.
    private func buildFinal(_ state: R.State, animated: Bool) {
        newScreen(animated: animated)
        screen = .final
        gallery.remove(animated: false)
        let me = viewer, friend = 1 - viewer
        let rounds = R.completedRounds(state)
        setHeader(state, round: rounds.last ?? 0, caption: "Game over", points: state.points, active: nil)
        resetTimerRing()
        let top = restTop
        let titleText: String
        if case .win(let w)? = state.result { titleText = w == me ? "You win" : "\(friendName) wins" } else { titleText = "It's a draw" }
        let title = ColorContestLabel(titleText, font: Theme.pro(28, .bold))
        title.fit(area.width - 40)
        title.position = CGPoint(x: area.midX, y: top - 16)
        content.addChild(title)
        let sub = ColorContestLabel.caps("Final score \(state.points[me]) – \(state.points[friend])", size: 11, alpha: 0.55)
        sub.position = CGPoint(x: area.midX, y: top - 44)
        content.addChild(sub)

        let rowsN = CGFloat(max(1, rounds.count))
        let w = min(area.width - 32, 380)
        let cardTop = top - 62
        let headH: CGFloat = 30
        let rowH: CGFloat = max(28, min(58, ((cardTop - restBottom) - headH) / rowsN))
        let h = rowsN * rowH + headH + 4
        let card = SKSpriteNode(texture: ColorContestArt.card(size: CGSize(width: w, height: h), radius: 20))
        card.size = CGSize(width: w, height: h)
        card.position = CGPoint(x: area.midX, y: cardTop - h / 2)
        card.zPosition = -1
        content.addChild(card)
        let x0 = area.midX - w / 2
        let thumb = max(18, min(34, rowH - 12))
        let colW = thumb + 58
        let colFr = x0 + w - 12 - colW / 2, colMe = colFr - colW - 4
        let hMe = ColorContestLabel.caps("You", size: 10, alpha: 0.5)
        hMe.position = CGPoint(x: colMe, y: cardTop - headH * 0.55)
        let hFr = ColorContestLabel.caps(friendName, size: 10, alpha: 0.5)
        hFr.fit(colW)
        hFr.position = CGPoint(x: colFr, y: cardTop - headH * 0.55)
        content.addChild(hMe)
        content.addChild(hFr)
        let disc = max(18, min(28, rowH - 16))
        let nameSize: CGFloat = rowH < 40 ? 14 : 16
        for (i, r) in rounds.enumerated() {
            let y = cardTop - headH - rowH * (CGFloat(i) + 0.5)
            let sw = R.swatch(state, round: r)
            let d = SKSpriteNode(texture: ColorContestArt.disc(sw.hex, side: 60))
            d.size = CGSize(width: disc, height: disc)
            d.position = CGPoint(x: x0 + 12 + disc / 2, y: y)
            content.addChild(d)
            let nameX = x0 + 12 + disc + 10
            let maxName = colMe - colW / 2 - 6 - nameX
            let name = ColorContestLabel(sw.name, font: Theme.pro(nameSize, .semibold))
            name.horizontalAlignmentMode = .left
            name.fit(maxName)
            let showSub = rowH >= 40
            name.position = CGPoint(x: nameX, y: showSub ? y + 8 : y)
            content.addChild(name)
            if showSub {
                let rsub = ColorContestLabel.caps(R.roundTitle(r, state), size: 9.5, alpha: 0.5)
                rsub.horizontalAlignmentMode = .left
                rsub.fit(maxName)
                rsub.position = CGPoint(x: nameX, y: y - 11)
                content.addChild(rsub)
            }
            guard let a = state.rounds[r].picks[me], let b = state.rounds[r].picks[friend] else { continue }
            for (seat, cells, other, cx) in [(me, a.cells, b.cells, colMe), (friend, b.cells, a.cells, colFr)] {
                let won = cells > other
                let l = ColorContestLabel(Self.pctText(R.percent(cells)), font: Theme.digits(rowH < 40 ? 14 : 16, won ? .bold : .medium),
                                          color: won ? winColor : txt(cells == other ? 0.75 : 0.45))
                // Thumbnail (or a quiet placeholder when the photo never arrived), percentages right-aligned.
                let t: SKNode
                if let img = pickPhoto(state, round: r, seat: seat) {
                    let s = SKSpriteNode(texture: ColorContestArt.photo(img, side: thumb, radius: thumb * 0.22))
                    s.size = CGSize(width: thumb, height: thumb)
                    t = s
                } else {
                    let s = SKShapeNode(rectOf: CGSize(width: thumb, height: thumb), cornerRadius: thumb * 0.22)
                    s.fillColor = txt(Theme.isDay ? 0.07 : 0.09)
                    s.strokeColor = .clear
                    let dot = SKShapeNode(circleOfRadius: max(2.5, thumb * 0.12))
                    dot.fillColor = ColorContestArt.color(sw.hex).withAlphaComponent(cells > 0 ? 0.9 : 0.35)
                    dot.strokeColor = .clear
                    s.addChild(dot)
                    t = s
                }
                t.position = CGPoint(x: cx - colW / 2 + thumb / 2, y: y)
                t.alpha = won || cells == other ? 1 : 0.75
                content.addChild(t)
                l.horizontalAlignmentMode = .right
                l.position = CGPoint(x: cx + colW / 2, y: y)
                content.addChild(l)
            }
            if i < rounds.count - 1 {
                let line = SKSpriteNode(color: txt(0.08), size: CGSize(width: w - 24, height: 1))
                line.position = CGPoint(x: area.midX, y: y - rowH / 2)
                content.addChild(line)
            }
        }
        if animated {
            popIn(title, delay: 0.15, duration: 0.6, from: 0.85)
            if case .win(let w)? = state.result, w == me {
                at(0.4) { [weak self] in
                    guard let self else { return }
                    Motion.burst(at: title.position, in: self.content, colors: [self.winColor, self.color(for: me), self.txt(0.9)],
                                 count: 24, radius: 90, dotSize: 2.8, zPosition: 30)
                }
            }
        }
    }
}
