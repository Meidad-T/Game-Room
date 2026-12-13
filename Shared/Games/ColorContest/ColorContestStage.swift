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

/// Rendering + input for Color Contest. A persistent header (both players + the target color badge, whose outline
/// is the 90 s timer) over a bottom sheet: inline gallery -> chosen photo (back / Submit) -> analysis (photo -> dot
/// grid -> diagonal wave + counter), reveal, sealed card, waiting, time-up, final summary.
final class ColorContestStage: GameStage<ColorContestRules> {
    typealias R = ColorContestRules

    private enum Screen { case blank, gallery, chosen, submitting, timeUp, analysis, reveal, sealed, waiting, final }

    override var hidesHUD: Bool { true }

    private let background = SKSpriteNode()
    private let ambient = SKSpriteNode()
    private let sheet = SKSpriteNode()
    private let header = SKNode()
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
    private var outline: [CGPoint] = []
    private var outlineLen: [CGFloat] = []
    private var timerStroke: SKShapeNode?
    private var lastTimerFrac: CGFloat = -1
    private var timerUrgent = false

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
                addButton(.primary(R.currentRound(s) >= 2 ? "Tiebreaker" : "Next round"), width: min(280, area.width - 64),
                          center: CGPoint(x: area.midX, y: buttonY)) { [weak self] in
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
    private var bigTop: CGFloat { sheetTop - 24 }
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
        max(96, min((area.width - 40 - 14) / 2 - 16, restSide * 0.8, (restTop - restBottom - 136) / 1.074))
    }
    /// Reveal composition (cards + labels + result, ~outer + 136 tall) in the resting area.
    private var revealY: CGFloat {
        let outer = smallSide * 1.074
        let slack = max(0, (restTop - restBottom) - (outer + 136))
        return restTop - slack * 0.35 - outer / 2
    }
    private var leftX: CGFloat { area.midX - (smallSide + 16) / 2 - 7 }
    private var rightX: CGFloat { area.midX + (smallSide + 16) / 2 + 7 }

    /// The sheet in host-view coordinates (for the embedded gallery).
    private func galleryFrame() -> CGRect? {
        guard let v = view, let host = hostViewController, sheetTop > 10 else { return nil }
        return v.convert(CGRect(x: 0, y: size.height - sheetTop, width: size.width, height: sheetTop), to: host.view)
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
        headerHex = sw.hex
        let top = area.maxY, h = headerH
        let bw = max(150, min(area.width - 180, 232))
        let bh = max(84, min(bw * 0.58, h - 64, 128))
        let stackH = 13 + 12 + bh
        let capY = top - (h - stackH) / 2 - 6
        let bc = CGPoint(x: area.midX, y: capY - 6.5 - 12 - bh / 2)

        let cap = ColorContestLabel.caps("Find this color", size: 11, alpha: 0.55)
        cap.position = CGPoint(x: area.midX, y: capY)
        header.addChild(cap)
        headerCaption = cap

        // The badge: a tilted pebble filled with the color; its outline is the round timer.
        let group = SKNode()
        group.position = bc
        group.zRotation = (sw.hex % 2 == 0 ? 1 : -1) * 0.05
        header.addChild(group)
        let shape = ColorContestArt.blob(width: bw, height: bh, seed: sw.hex)
        let fillPath = ColorContestArt.closedPath(shape)
        if Theme.isDay {
            let shadow = SKShapeNode(path: fillPath)
            shadow.fillColor = UIColor(white: 0, alpha: 0.07)
            shadow.strokeColor = .clear
            shadow.position = CGPoint(x: 0, y: -3)
            shadow.zPosition = -1
            group.addChild(shadow)
        }
        let fill = SKShapeNode(path: fillPath)
        fill.fillColor = ColorContestArt.color(sw.hex)
        fill.strokeColor = .clear
        group.addChild(fill)
        outline = ColorContestArt.offset(shape, by: 5)
        var lens: [CGFloat] = [0]
        for i in 1...outline.count {
            let a = outline[i - 1], b = outline[i % outline.count]
            lens.append(lens[i - 1] + hypot(b.x - a.x, b.y - a.y))
        }
        outlineLen = lens
        let track = SKShapeNode(path: ColorContestArt.closedPath(outline))
        track.strokeColor = txt(Theme.isDay ? 0.1 : 0.14)
        track.fillColor = .clear
        track.lineWidth = 3
        track.zPosition = 1
        group.addChild(track)
        let stroke = SKShapeNode()
        stroke.strokeColor = ringColor
        stroke.fillColor = .clear
        stroke.lineWidth = 3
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
        let name = ColorContestLabel(sw.name, font: Theme.pro(min(26, bh * 0.23), .bold), color: ink)
        name.fit(bw - 36)
        name.position = CGPoint(x: 0, y: bh * 0.08)
        name.zPosition = 3
        group.addChild(name)
        let hex = ColorContestLabel(sw.hexString, font: Theme.mono(12, .medium), color: ink.withAlphaComponent(0.6), kern: 0.4)
        hex.position = CGPoint(x: 0, y: name.position.y - 25)
        hex.zPosition = 3
        group.addChild(hex)
        setAmbient(sw.hex, at: bc, side: bw * 2.1, alpha: 0.5)

        // Players: me left, friend right.
        let me = viewer, fr = 1 - viewer
        var pts = [ColorContestLabel(font: Theme.pro(1)), ColorContestLabel(font: Theme.pro(1))]
        var glows: [SKNode] = [SKNode(), SKNode()]
        for (seat, x, label) in [(me, area.minX + 46, "You"), (fr, area.maxX - 46, friendName)] where seat >= 0 && seat < 2 {
            let a = makeAvatar(seat: seat, label: label)
            a.node.position = CGPoint(x: x, y: bc.y + 21)
            header.addChild(a.node)
            pts[seat] = a.points
            glows[seat] = a.glow
        }
        headerPoints = pts
        headerGlows = glows

        let line = SKSpriteNode(color: txt(Theme.isDay ? 0.1 : 0.12), size: CGSize(width: area.width - 40, height: 0.5))
        line.position = CGPoint(x: area.midX, y: headerBottom)
        header.addChild(line)
    }

    private var ringColor: UIColor { Theme.isDay ? UIColor(hex: 0x1C1C1E) : UIColor(white: 1, alpha: 0.95) }

    private func makeAvatar(seat: Seat, label: String) -> (node: SKNode, points: ColorContestLabel, glow: SKNode) {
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
        let disc = SKShapeNode(circleOfRadius: 26)
        disc.fillColor = c.withAlphaComponent(Theme.isDay ? 0.16 : 0.22)
        disc.strokeColor = c
        disc.lineWidth = 2
        node.addChild(disc)
        let full = seat < playerNames.count && !playerNames[seat].isEmpty ? playerNames[seat] : label
        let ini = ColorContestLabel(String(full.first ?? "?").uppercased(), font: Theme.font(22, .bold), color: c)
        ini.zPosition = 1
        node.addChild(ini)
        let pts = ColorContestLabel("0", font: Theme.digits(20, .bold))
        pts.position = CGPoint(x: 0, y: -43)
        node.addChild(pts)
        let name = ColorContestLabel.caps(label, size: 9.5, alpha: 0.55)
        name.fit(84)
        name.position = CGPoint(x: 0, y: -62)
        node.addChild(name)
        return (node, pts, glow)
    }

    /// The badge outline drawn along the blob path from the top, clockwise, for `f` of its length.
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
        timerUrgent = false
        timerStroke?.strokeColor = ringColor
        timerStroke?.lineWidth = 3
        setTimerFrac(1)
    }

    private func bumpPoints(_ points: [Int], winner: Seat?) {
        for (i, l) in headerPoints.enumerated() where i < points.count { l.string = "\(points[i])" }
        headerArgs?.points = points
        if let w = winner, w >= 0, w < headerPoints.count {
            headerPoints[w].run(.sequence([.scale(to: 1.3, duration: 0.12), Motion.springScale(to: 1, duration: 0.5, damping: 0.5)]))
        }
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
        let sw = R.swatch(state, round: round)
        // Under the gallery (visible while it slides in, or in the Lab demo).
        let hint = SKNode()
        hint.position = CGPoint(x: area.midX, y: (sheetTop + area.minY) / 2 + 20)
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
                s.strokeColor = P.rose.withAlphaComponent(0.55 + 0.45 * pulse)
                s.lineWidth = 3 + 1.1 * pulse
            } else if timerUrgent {
                s.strokeColor = ringColor
                s.lineWidth = 3
            }
        }
        timerUrgent = urgent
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
        guard isInputEnabled, screen == .gallery || screen == .chosen else { return }
        gallery.remove(animated: true)
        newScreen(animated: true)
        screen = .timeUp
        setTimerFrac(0)
        timeUpSub = buildTimeUp("No photo this round", animated: true)
        clearTimerKey()
        cached = nil
        cachedMove = nil
        submit(R.timeoutMove())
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

    /// Green Submit (also the time-out path): analyze, then hand the move to the host (-> `animate`).
    private func submitChosen() {
        guard isInputEnabled, let s = shownState, let image = chosenImage, screen == .chosen || screen == .gallery else { return }
        if screen == .gallery { showChosen(buttons: false) }
        screen = .submitting
        haptic(.medium)
        removeButtons()
        gallery.setVisible(false, animated: true)
        let caption = ColorContestLabel("Reading colors…", font: Theme.pro(15, .regular), color: txt(0.6))
        caption.position = CGPoint(x: area.midX, y: buttonY)
        content.addChild(caption)
        appear(caption, delay: 0.1)
        let round = screenRound, gen = generation
        let target = R.swatch(s, round: round).hex
        DispatchQueue.global(qos: .userInitiated).async {
            let a = ColorContestAnalyzer.analyze(image, target: target)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == gen, self.screen == .submitting, self.isInputEnabled else { return }
                let move = a.move(ms: min(self.elapsedMillis(), R.roundSeconds * 1000))
                self.cached = a
                self.cachedMove = move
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

    /// Start/end dot colors for a pick. With a local analysis the dots start in the photo's own colors;
    /// otherwise (friend / replay) they start as gray dots from the 16x16 luminance grid.
    private func makeCard(m: String, l: String, target hex: UInt32, side: CGFloat, analysis: ColorContestAnalysis?,
                          sealed: Bool = false) -> Card {
        let bits = R.decodeMask(m).map(R.maskBits) ?? Array(repeating: false, count: R.cellCount)
        let luma = R.decodeLuma(l).map(R.lumaValues) ?? Array(repeating: 0, count: 256)
        let target = ColorContestRGB(hex: hex)
        let day = Theme.isDay
        var start: [ColorContestRGB] = [], end: [ColorContestRGB] = []
        let noPhoto = !sealed && analysis == nil && !luma.contains(where: { $0 > 0 }) && !bits.contains(true)
        for i in 0..<R.cellCount {
            let col = i % 32, row = i / 32
            let s: ColorContestRGB
            let light: CGFloat
            if sealed || noPhoto {
                s = ColorContestRGB(gray: day ? 0.8 : 0.62)
                light = 0.5
            } else if let a = analysis, i < a.cellColors.count {
                s = ColorContestRGB(hex: a.cellColors[i])
                light = s.lightness
            } else {
                light = CGFloat(luma[(row / 2) * 16 + col / 2]) / 15
                s = day ? ColorContestRGB(gray: 0.42 + 0.5 * light).mix(ColorContestRGB(hex: 0xA9B0C2), 0.12)
                        : ColorContestRGB(gray: 0.16 + 0.72 * light).mix(ColorContestRGB(hex: 0x9C93C9), 0.1)
            }
            start.append(s)
            if sealed || noPhoto {
                end.append(ColorContestRGB(gray: day ? 0.72 : 0.38))
            } else if bits[i] {
                // Vivid tint of the target, keeping a whisper of the photo's light.
                let lift = (light - 0.5) * 0.2
                end.append(target.mix(lift >= 0 ? ColorContestRGB(gray: 1) : ColorContestRGB(gray: 0), abs(lift)))
            } else if day {
                // Quiet light tonal gray (the photo stays readable as a monochrome).
                end.append(ColorContestRGB(gray: 0.5 + 0.4 * light).mix(ColorContestRGB(hex: 0xB4BACB), 0.12))
            } else {
                // Tonal gray, a touch of dusk violet.
                end.append(ColorContestRGB(gray: 0.15 + 0.6 * light).mix(ColorContestRGB(hex: 0x5B4677), 0.14))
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

    private static func pctText(_ v: Double) -> String { String(format: "%.1f%%", v) }

    private static func isTimeoutPick(m: String, l: String) -> Bool {
        let t = R.timeoutMove()
        return m == t.m && l == t.l
    }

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
            // However the move was made (gallery, time-out, Lab bot), this round's clock is done.
            Self.storeStart("\(before.seed).\(round).\(seat)", nil)
        }
        stopTimer()
        gallery.remove(animated: true)
        let winner: Seat? = both ? {
            let a = after.rounds[round].picks[0]?.cells ?? 0, b = after.rounds[round].picks[1]?.cells ?? 0
            return a == b ? nil : (a > b ? 0 : 1)
        }() : nil
        if seat == viewer {
            setHeader(after, round: round, caption: "Find this color", points: before.points, active: viewer)
            if Self.isTimeoutPick(m: move.m, l: move.l) {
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
                        self.playReveal(round, after, myCard: nil, fade: [], newPoints: after.points, winner: winner) { [weak self] in
                            self?.finishMove(after)
                        }
                    } else {
                        self.timeUpSub?.string = "\(self.friendName) plays next"
                        self.at(1.0) { [weak self] in self?.finishMove(after) }
                    }
                }
                return
            }
            let a = (!isReplay && cachedMove == move) ? cached : nil
            playAnalysis(move, round: round, state: after, analysis: a) { [weak self] card, counter, caption in
                guard let self else { return }
                if both {
                    self.playReveal(round, after, myCard: card, fade: [counter, caption], newPoints: after.points, winner: winner) { [weak self] in
                        self?.finishMove(after)
                    }
                } else {
                    caption.string = "\(self.friendName) gets the same color next"
                    self.settle(card, counter, caption)
                    self.at(1.4) { [weak self] in self?.finishMove(after) }
                }
            }
        } else if before.rounds[round].picks[viewer] != nil {
            setHeader(after, round: round, caption: R.roundTitle(round), points: before.points, active: seat)
            resetTimerRing()
            newScreen(animated: true)
            playReveal(round, after, myCard: nil, fade: [], newPoints: after.points, winner: winner) { [weak self] in self?.finishMove(after) }
        } else {
            setHeader(after, round: round, caption: R.roundTitle(round), points: before.points, active: seat)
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

    /// Photo in the big card -> dots -> diagonal wave + eased counter -> small burst (header stays).
    private func playAnalysis(_ move: R.Move, round: Int, state: R.State, analysis: ColorContestAnalysis?,
                              then next: @escaping (Card, ColorContestLabel, ColorContestLabel) -> Void) {
        // From the chosen photo the card is already in place: no fade, the dots grow out of the same photo.
        let seamless = screen == .submitting && analysis != nil
        newScreen(animated: !seamless)
        screen = .analysis
        screenRound = round
        let sw = R.swatch(state, round: round)
        let side = bigSide
        let card = makeCard(m: move.m, l: move.l, target: sw.hex, side: side, analysis: analysis)
        card.node.position = bigCenter
        content.addChild(card.node)
        let cells = R.decodeMask(move.m).map(R.popcount) ?? 0
        let final = R.percent(cells)

        let cardBottom = bigCenter.y - side * 1.074 / 2
        let counterY = max(area.minY + 44, (cardBottom + area.minY) / 2 + 14)
        let counter = ColorContestLabel(Self.pctText(0), font: Theme.digits(40, .heavy))
        counter.position = CGPoint(x: area.midX, y: counterY)
        content.addChild(counter)
        let caption = ColorContestLabel("of the photo is \(sw.name)", font: Theme.pro(15, .regular), color: txt(0.7))
        caption.position = CGPoint(x: area.midX, y: counterY - 32)
        content.addChild(caption)

        if !seamless { popIn(card.node, delay: 0.05, duration: 0.6, from: 0.94) }
        appear(counter, delay: 0.2)
        appear(caption, delay: 0.3)

        var t = 0.0
        if card.photo != nil {
            card.grid.alpha = 0
            card.grid.setMosaic(1.32)
            let d0 = seamless ? 0.35 : 0.75
            tween(d0, 0.6) { p in
                let e = CGFloat(1 - pow(1 - p, 2.4))
                card.grid.alpha = CGFloat(min(1, p * 1.8))
                card.grid.setMosaic(1.32 - 0.32 * e)
                card.photo?.alpha = 1 - CGFloat(p)
            }
            t = d0 + 0.7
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
                Motion.burst(at: counter.position, in: self.content, colors: [ColorContestArt.color(sw.hex), self.winColor, self.txt(0.9)],
                             count: 20, radius: 64, dotSize: 2.6, zPosition: 30)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.success)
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

    /// Both grids side by side; the friend's grid gets its own quick wave + counter; then the round result.
    private func playReveal(_ round: Int, _ state: R.State, myCard: Card?, fade: [SKNode], instant: Bool = false,
                            newPoints: [Int]? = nil, winner pointWinner: Seat? = nil, then next: @escaping () -> Void) {
        screen = .reveal
        screenRound = round
        let k = instant ? 0.0 : 1.0
        let sw = R.swatch(state, round: round)
        let me = viewer, friend = 1 - viewer
        guard let mine = state.rounds[round].picks[me], let theirs = state.rounds[round].picks[friend] else { next(); return }
        let small = smallSide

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

        let labelY = revealY - (small * 1.074) / 2 - 18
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

        let resultY = labelY - 26 - 46
        let title: String
        let winner: Seat? = mine.cells == theirs.cells ? nil : (mine.cells > theirs.cells ? me : friend)
        if let w = winner { title = w == me ? "You take the round" : "\(friendName) takes the round" } else { title = "Tie — no point" }
        let result = ColorContestLabel(title, font: Theme.pro(22, .bold))
        result.fit(area.width - 40)
        result.position = CGPoint(x: area.midX, y: resultY)
        let sub = ColorContestLabel.caps(winner == nil ? "Same score" : "+1 point", size: 11, alpha: 0.55)
        sub.position = CGPoint(x: area.midX, y: resultY - 24)
        content.addChild(result)
        content.addChild(sub)
        result.alpha = 0
        sub.alpha = 0
        let tResult = (0.95 + wave + 0.35) * k
        at(tResult) { [weak self] in
            guard let self else { return }
            theirPct.string = Self.pctText(R.percent(theirs.cells))
            if instant { result.alpha = 1; sub.alpha = 1 } else { self.popIn(result, duration: 0.55, from: 0.9); self.appear(sub, delay: 0.15) }
            if let p = newPoints { self.bumpPoints(p, winner: instant ? nil : pointWinner) }
            if let w = winner {
                let (win, lose) = w == me ? (myPct, theirPct) : (theirPct, myPct)
                win.uiColor = self.winColor
                lose.uiColor = self.txt(0.45)
                if !instant {
                    win.run(.sequence([.scale(to: 1.14, duration: 0.12), Motion.springScale(to: 1, duration: 0.5, damping: 0.5)]))
                    if w == me {
                        Motion.burst(at: my.node.position, in: self.content, colors: [ColorContestArt.color(sw.hex), self.winColor, self.txt(0.9)],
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
        let side = restSide
        let empty = R.timeoutMove()
        let card = makeCard(m: empty.m, l: empty.l, target: sw.hex, side: side, analysis: nil, sealed: true)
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
            setHeader(state, round: r, caption: R.roundTitle(r), points: state.points, active: active)
            resetTimerRing()
            let l = ColorContestLabel("\(friendName) picks first", font: Theme.pro(20, .semibold), color: txt(0.8))
            l.position = CGPoint(x: area.midX, y: (restTop + restBottom) / 2)
            content.addChild(l)
            return
        }
        screenRound = round
        setHeader(state, round: round, caption: R.roundTitle(round), points: state.points, active: active)
        resetTimerRing()
        let sw = R.swatch(state, round: round)
        if state.rounds[round].picks[1 - viewer] != nil {
            playReveal(round, state, myCard: nil, fade: [], instant: true) {}
            screen = .waiting
            return
        }
        if Self.isTimeoutPick(m: mine.m, l: mine.l) {
            _ = buildTimeUp("\(friendName) plays next", animated: false)
            return
        }
        let card = makeCard(m: mine.m, l: mine.l, target: sw.hex, side: restSide, analysis: nil)
        card.grid.finish()
        card.node.position = restCenter
        content.addChild(card.node)
        let pct = ColorContestLabel(Self.pctText(R.percent(mine.cells)), font: Theme.digits(40, .heavy))
        pct.position = CGPoint(x: area.midX, y: restCounterY)
        content.addChild(pct)
        let cap = ColorContestLabel("\(friendName) gets the same color next", font: Theme.pro(15, .regular), color: txt(0.7))
        cap.position = CGPoint(x: area.midX, y: restCounterY - 34)
        content.addChild(cap)
    }

    /// Result + round-by-round summary (the header shows the final points).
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
        title.position = CGPoint(x: area.midX, y: top - 18)
        content.addChild(title)
        let sub = ColorContestLabel.caps("Final score \(state.points[me]) – \(state.points[friend])", size: 11, alpha: 0.55)
        sub.position = CGPoint(x: area.midX, y: top - 48)
        content.addChild(sub)

        let rowsN = CGFloat(max(1, rounds.count))
        let w = min(area.width - 40, 380)
        let cardTop = top - 70
        let headH: CGFloat = 38
        let rowH: CGFloat = max(44, min(58, ((cardTop - restBottom) - headH) / rowsN))
        let h = rowsN * rowH + headH
        let card = SKSpriteNode(texture: ColorContestArt.card(size: CGSize(width: w, height: h), radius: 22))
        card.size = CGSize(width: w, height: h)
        card.position = CGPoint(x: area.midX, y: cardTop - h / 2)
        card.zPosition = -1
        content.addChild(card)
        let colMe = area.midX + w / 2 - 128, colFr = area.midX + w / 2 - 50
        let hMe = ColorContestLabel.caps("You", size: 10, alpha: 0.5)
        hMe.position = CGPoint(x: colMe, y: cardTop - headH * 0.5)
        let hFr = ColorContestLabel.caps(friendName, size: 10, alpha: 0.5)
        hFr.fit(80)
        hFr.position = CGPoint(x: colFr, y: cardTop - headH * 0.5)
        content.addChild(hMe)
        content.addChild(hFr)
        for (i, r) in rounds.enumerated() {
            let y = cardTop - headH - rowH * (CGFloat(i) + 0.5) + 4
            let sw = R.swatch(state, round: r)
            let disc = SKSpriteNode(texture: ColorContestArt.disc(sw.hex, side: 60))
            disc.size = CGSize(width: 30, height: 30)
            disc.position = CGPoint(x: area.midX - w / 2 + 34, y: y)
            content.addChild(disc)
            let name = ColorContestLabel(sw.name, font: Theme.pro(16, .semibold))
            name.horizontalAlignmentMode = .left
            name.position = CGPoint(x: area.midX - w / 2 + 60, y: y + 8)
            let rsub = ColorContestLabel.caps(R.roundTitle(r), size: 10, alpha: 0.5)
            rsub.horizontalAlignmentMode = .left
            rsub.position = CGPoint(x: area.midX - w / 2 + 60, y: y - 11)
            content.addChild(name)
            content.addChild(rsub)
            guard let a = state.rounds[r].picks[me], let b = state.rounds[r].picks[friend] else { continue }
            for (cells, other, x) in [(a.cells, b.cells, colMe), (b.cells, a.cells, colFr)] {
                let won = cells > other
                let l = ColorContestLabel(Self.pctText(R.percent(cells)), font: Theme.digits(17, won ? .bold : .medium),
                                          color: won ? winColor : txt(cells == other ? 0.75 : 0.45))
                l.position = CGPoint(x: x, y: y)
                content.addChild(l)
            }
            if i < rounds.count - 1 {
                let line = SKSpriteNode(color: txt(0.08), size: CGSize(width: w - 32, height: 1))
                line.position = CGPoint(x: area.midX, y: y - rowH / 2 + 2)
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
