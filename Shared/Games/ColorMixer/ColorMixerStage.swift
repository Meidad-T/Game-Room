import SpriteKit
import UIKit

/// Color Mixer: an art studio (warm lamp by night, window light by day). TOP: the paper comparison card (target chip +
/// hex | your mix); MIDDLE: the big paint bucket; BOTTOM: five paint pots with the poured millilitres, Reset and MIX.
///
/// A round (local player): long-press a pot -> a can tips in over the bucket and pours (the flow ramps from 0.5 to
/// 20 ml/s over ~2 s, so taps give tiny doses; release stops). The bucket shows the paints UNMIXED (rings). MIX submits
/// the move at once (no redo); `animate` then plays: the stick stirs (rings blend into the mixed color), a brush dips
/// and paints a stroke on the card right next to the target so the two touch, and the score ring counts up (ease-out):
/// 100 = confetti + stars, 90-99 = sparkle, < 70 = calm. A friend's (or bot's) round plays as a short reveal (<= 2.5 s:
/// their target | their mix | their score, no recipe). The last move ends on the GAME OVER table.
///
/// DEBUG Lab flags: `-colorMixerDemo pour|bucket|mix|stroke|score|perfect|reveal|final`, `-colorMixerFreeze YES`
/// (hold the demo's key frame), `-colorMixerFreezeAt T` (freeze T s after the demo starts instead).
final class ColorMixerStage: GameStage<ColorMixerRules> {
    typealias R = ColorMixerRules
    typealias P = ColorMixerPigment

    private enum Mode { case idle, intro, play, mixing, reveal, final }
    private var mode: Mode = .idle

    /// Everything animated lives under `world` (so a demo freeze = `world.speed = 0`).
    private let world = SKNode()
    private let clock = SKNode()
    private let background = SKSpriteNode()
    private let motes = SKNode()
    private var card: ColorMixerCardNode?
    private var bucket: ColorMixerBucketNode?
    private var ring: ColorMixerScoreRing?
    private let controls = SKNode()
    private var pots: [SKSpriteNode] = []
    private var halos: [SKSpriteNode] = []
    private var potLabels: [SKLabelNode] = []
    private var potHome: [CGPoint] = []
    private var potSize = CGSize.zero
    private let resetButton = SKSpriteNode()
    private let resetLabel = SKLabelNode()
    private let mixButton = SKSpriteNode()
    private let mixLabel = SKLabelNode()
    private let banner = SKSpriteNode()
    private let bannerLabel = SKLabelNode()
    private let hint = SKLabelNode()
    /// Under the score ring when both players have played the round: "ROUND 1 · You 96 · Alex 88" (tall screens).
    private let summary = SKLabelNode()
    private var summaryFits = false
    private let brush = SKNode()
    private let brushBody = SKSpriteNode()
    private let brushTip = SKSpriteNode()
    private let fx = SKNode()
    private let table = SKNode()

    private var cardCenter = CGPoint.zero
    private var bucketHome = CGPoint.zero
    private var ringCenter = CGPoint.zero
    private var ringRadius: CGFloat = 60
    private var bannerMaxWidth: CGFloat = 260

    /// The round being poured (my turn), its millilitres per paint, the press in progress.
    private var liveStep: Int?
    private var ml = [Double](repeating: 0, count: ColorMixerPaint.count)
    private var pouring: Int?
    private var pourTouch: UITouch?
    private var pourTime: TimeInterval = 0
    private var pressMl: Double = 0
    /// Pour time of the last splash sound (a pour sounds every ~0.3 s, louder as the flow ramps up).
    private var lastPourSound: TimeInterval = 0
    private var lastTickMl: Double = 0
    private var lastTickTime: TimeInterval = 0
    private var lastUpdate: TimeInterval = 0
    /// A friend's round was just revealed: the next round opens with a short "YOUR TURN" beat.
    private var justRevealed = false
    /// The host's completion for the move being animated (called exactly once, also if a relayout interrupts it).
    private var pending: (() -> Void)?
    private var frozen = false

    private static let maxPerPaintMl = Double(R.maxPerPaint) / 10
    private static let maxTotalMl = Double(R.maxTotal) / 10 - 0.4
    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    // MARK: Setup / layout

    override func setUp() {
        backgroundColor = Theme.isDay ? UIColor(hex: 0xEFE9E1) : UIColor(hex: 0x15122B)
        addChild(world)
        world.addChild(clock)
        background.zPosition = -10
        world.addChild(background)
        motes.zPosition = -5
        world.addChild(motes)
        controls.zPosition = 4
        world.addChild(controls)
        banner.zPosition = 7
        world.addChild(banner)
        bannerLabel.verticalAlignmentMode = .center
        bannerLabel.zPosition = 1
        banner.addChild(bannerLabel)
        hint.verticalAlignmentMode = .center
        hint.zPosition = 7
        world.addChild(hint)
        summary.verticalAlignmentMode = .center
        summary.zPosition = 6
        summary.alpha = 0
        world.addChild(summary)
        table.zPosition = 20
        world.addChild(table)
        brush.zPosition = 25
        brush.alpha = 0
        brush.addChild(brushBody)
        brushTip.colorBlendFactor = 1
        brushTip.zPosition = 1
        brush.addChild(brushTip)
        world.addChild(brush)
        fx.zPosition = 30
        world.addChild(fx)
        for (b, l) in [(resetButton, resetLabel), (mixButton, mixLabel)] {
            b.zPosition = 2
            controls.addChild(b)
            l.verticalAlignmentMode = .center
            l.zPosition = 1
            b.addChild(l)
        }
    }

    override func layoutStage() {
        let area = playArea
        guard area.width > 40, area.height > 220 else { return }
        if pouring != nil { endPour() }                 // the bucket is rebuilt below
        cancelTimeline()
        let w = area.width
        // The HUD's status line already says "Round 1 of 3": the banner is only a transient pop ("YOUR TURN").
        let top = area.maxY - 10
        let cw = min(w - 32, 360).rounded()
        let ch = min(max(area.height * 0.2, 106), 134).rounded()
        let spacing = min((w - 16) / 5, 80)
        let potW = min(spacing - 12, 60).rounded()
        let potH = (potW * 0.95).rounded()
        potSize = CGSize(width: potW, height: potH)
        let btnH: CGFloat = area.height < 560 ? 44 : 50
        let btnY = area.minY + 10 + btnH / 2
        let mlY = btnY + btnH / 2 + 14
        let potY = mlY + 11 + potH / 2
        cardCenter = CGPoint(x: area.midX, y: top - ch / 2)
        let cardBottom = cardCenter.y - ch / 2
        let potTop = potY + potH / 2
        let avail = cardBottom - potTop - 4
        let bw = max(110, min(w * 0.66, 270, avail / 1.22).rounded())
        let g = ColorMixerArt.Bucket(w: bw)
        let base = potTop - 2
        let rimY = base + g.bodyH + g.bottomRY
        bucketHome = CGPoint(x: area.midX + bw * 0.04, y: rimY)
        ringRadius = max(44, min(bw * 0.34, 74, rimY - g.bodyH * 0.3 - (area.minY + Self.panelZone) - 22))
        // The score ring sits right under the card (the bucket fades away after the mix), above the Send panel.
        ringCenter = CGPoint(x: area.midX, y: max(area.minY + Self.panelZone + ringRadius + 20,
                                                  cardBottom - 54 - ringRadius))

        background.texture = ColorMixerArt.studio(size: size, tableY: base + g.bodyH * 0.55,
                                                  pool: CGPoint(x: area.midX, y: base + g.bodyH * 0.2))
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)
        buildMotes(area)

        card?.removeFromParent()
        let c = ColorMixerCardNode(size: CGSize(width: cw, height: ch))
        c.position = cardCenter
        c.zPosition = 6
        world.addChild(c)
        card = c

        bucket?.removeFromParent()
        let b = ColorMixerBucketNode(width: bw)
        b.position = bucketHome
        b.zPosition = 2
        b.canLift = max(bw * 0.2, min(bw * 0.5, cardBottom - rimY - b.canWidth * 0.62 - 14))
        world.addChild(b)
        bucket = b

        ring?.removeFromParent()
        let r = ColorMixerScoreRing(radius: ringRadius)
        r.position = ringCenter
        r.zPosition = 6
        r.alpha = 0
        world.addChild(r)
        ring = r

        // Pots + their millilitres.
        for n in pots { n.removeFromParent() }
        for n in halos { n.removeFromParent() }
        for n in potLabels { n.removeFromParent() }
        pots = []; halos = []; potLabels = []; potHome = []
        for p in P.allCases {
            let x = area.midX + CGFloat(p.rawValue - 2) * spacing
            // A soft pool of the paint's light under the pot while it pours (black glows faintly pale at dusk).
            let halo = SKSpriteNode(texture: ColorMixerArt.glow(size: CGSize(width: potW * 1.9, height: potW * 0.7)))
            halo.size = CGSize(width: potW * 1.9, height: potW * 0.7)
            halo.colorBlendFactor = 1
            halo.color = p == .black ? (Theme.isDay ? UIColor(white: 0.1, alpha: 1) : UIColor(white: 0.85, alpha: 1))
                : (p == .white && Theme.isDay ? UIColor(hex: 0x9AA3B5) : ColorMixerArt.ui(p))
            halo.blendMode = Theme.isDay ? .alpha : .add
            halo.position = CGPoint(x: x, y: potY - potH * 0.4)
            halo.alpha = 0
            halo.zPosition = 0
            controls.addChild(halo)
            halos.append(halo)
            let pot = SKSpriteNode(texture: ColorMixerArt.pot(p, width: potW))
            pot.size = potSize
            pot.anchorPoint = CGPoint(x: 0.5, y: 0.08)
            pot.position = CGPoint(x: x, y: potY - potH * 0.42)
            pot.zPosition = 1
            controls.addChild(pot)
            pots.append(pot)
            potHome.append(pot.position)
            let l = SKLabelNode()
            l.verticalAlignmentMode = .center
            l.horizontalAlignmentMode = .center
            l.position = CGPoint(x: x, y: mlY)
            l.zPosition = 1
            controls.addChild(l)
            potLabels.append(l)
        }
        let rowW = min(w - 32, 340)
        let resetW: CGFloat = 104, gap: CGFloat = 10
        let mixW = rowW - resetW - gap
        resetButton.texture = ColorMixerArt.pill(size: CGSize(width: resetW, height: btnH), fill: Theme.P.card.withAlphaComponent(Theme.isDay ? 0.9 : 0.7),
                                                 edge: Theme.P.cardEdge, key: "reset")
        resetButton.size = CGSize(width: resetW, height: btnH)
        resetButton.position = CGPoint(x: area.midX - rowW / 2 + resetW / 2, y: btnY)
        resetLabel.attributedText = NSAttributedString(string: "Reset", attributes: [
            .font: Theme.pro(16, .semibold), .foregroundColor: Theme.P.text])
        mixButton.texture = ColorMixerArt.pill(size: CGSize(width: mixW, height: btnH), fill: Theme.P.primary, edge: nil, key: "mix")
        mixButton.size = CGSize(width: mixW, height: btnH)
        mixButton.position = CGPoint(x: area.midX + rowW / 2 - mixW / 2, y: btnY)
        mixLabel.attributedText = NSAttributedString(string: "MIX", attributes: [
            .font: Theme.pro(18, .bold), .kern: 2.4, .foregroundColor: Theme.P.onPrimary])

        banner.position = CGPoint(x: area.midX, y: cardBottom - 25)
        bannerMaxWidth = min(w - 40, 300)
        banner.alpha = 0
        hint.position = CGPoint(x: area.midX, y: cardBottom - 15)
        summary.position = CGPoint(x: area.midX, y: ringCenter.y - ringRadius - 34)
        summaryFits = summary.position.y - 12 > area.minY + Self.panelZone
        summary.alpha = 0

        let bl = min(max(cw * 0.3, 64), 92).rounded()
        brushBody.texture = ColorMixerArt.brush(length: bl)
        brushBody.size = brushBody.texture!.size()
        brushBody.anchorPoint = CGPoint(x: 0.5, y: 0)   // the node origin is the bristle tip
        brushTip.texture = ColorMixerArt.brushTip(length: bl)
        brushTip.size = brushTip.texture!.size()
        brushTip.anchorPoint = CGPoint(x: 0.5, y: 0)

        rerender()
        #if DEBUG
        runDemoIfNeeded()
        #endif
    }

    private func buildMotes(_ area: CGRect) {
        motes.removeAllChildren()
        var rng = SeededRandom(raw: 0x3073)
        let day = Theme.isDay
        for _ in 0..<10 {
            let d = SKShapeNode(circleOfRadius: CGFloat(1 + rng.unit() * 1.3))
            d.fillColor = day ? UIColor(white: 1, alpha: 0.85) : Theme.Dusk.glow.withAlphaComponent(0.55)
            d.strokeColor = .clear
            let x = day ? area.minX + area.width * CGFloat(0.35 + rng.unit() * 0.6) : area.minX + area.width * CGFloat(rng.unit() * 0.7)
            d.position = CGPoint(x: x, y: area.minY + area.height * CGFloat(0.35 + rng.unit() * 0.6))
            d.alpha = CGFloat(0.25 + rng.unit() * 0.5)
            motes.addChild(d)
            let dx = CGFloat(rng.double(-26, 26)), dy = CGFloat(rng.double(-18, 18))
            let t = rng.double(5, 9)
            let a = SKAction.moveBy(x: dx, y: dy, duration: t)
            a.timingMode = .easeInEaseOut
            d.run(.repeatForever(.sequence([.group([a, .fadeAlpha(to: 0.15, duration: t)]),
                                            .group([a.reversed(), .fadeAlpha(to: 0.6, duration: t)])])))
        }
    }

    /// Rebuilds the current screen after a layout (nodes were recreated).
    private func rerender() {
        guard let s = shownState else { return }
        switch mode {
        case .final:
            showFinal(s, animated: false)
        case .play, .intro:
            mode = .play
            showPlay(s, animated: false)
        case .mixing, .reveal:
            // An animation was cut by the relayout: settle on the resting screen and release the host.
            mode = .idle
            if s.result != nil { showFinal(s, animated: false) } else { showSummary(s) }
            callPending()
        case .idle:
            showSummary(s)
        }
    }

    // MARK: Timeline

    private func after(_ t: TimeInterval, _ block: @escaping () -> Void) {
        clock.run(.sequence([.wait(forDuration: t), .run(block)]))
    }

    private func cancelTimeline() {
        clock.removeAllActions()
        brush.removeAllActions()
        brush.alpha = 0
    }

    private func callPending() {
        let p = pending
        pending = nil
        p?()
    }

    // MARK: State

    override func show(_ state: R.State) {
        if state.result != nil {
            cancelTimeline()
            showFinal(state, animated: false)
            return
        }
        if mode == .play || mode == .intro, liveStep == state.step { return }
        if pending != nil { return }                    // an animation is running and ends on its own
        cancelTimeline()
        mode = .idle
        showSummary(state)
        if isInputEnabled { enterReady() }
    }

    override func inputEnabledChanged() {
        if isInputEnabled {
            enterReady()
            updateControls()
            return
        }
        if pouring != nil { endPour() }
        savePour()
    }

    private func enterReady() {
        guard let s = shownState, s.result == nil, isInputEnabled, mode == .idle else { return }
        startRound(s)
    }

    private func name(_ seat: Seat) -> String {
        let n = playerNames.indices.contains(seat) ? playerNames[seat] : "Player \(seat + 1)"
        return n.count > 10 ? String(n.prefix(9)) + "…" : n
    }

    private func possessive(_ seat: Seat) -> String {
        seat == localSeat ? "Your" : "\(name(seat))'s"
    }

    /// A transient pill over the card ("YOUR TURN · ROUND 2 OF 3"); the HUD status line shows the round otherwise.
    private func setBanner(_ text: String, pop: Bool = false) {
        bannerLabel.setScale(1)
        bannerLabel.attributedText = NSAttributedString(string: text, attributes: [
            .font: Theme.pro(12, .bold), .kern: 1.6, .foregroundColor: UIColor.white])
        let maxW = bannerMaxWidth
        if bannerLabel.frame.width + 36 > maxW { bannerLabel.setScale((maxW - 36) / max(1, bannerLabel.frame.width)) }
        let w = min(maxW, max(120, bannerLabel.frame.width + 40)).rounded()
        banner.texture = ColorMixerArt.pill(size: CGSize(width: w, height: 30), fill: ColorMixerArt.paperInk.withAlphaComponent(0.92),
                                            edge: nil, key: "banner")
        banner.size = CGSize(width: w, height: 30)
        banner.removeAllActions()
        banner.alpha = 1
        banner.setScale(1)
        if pop, !reduceMotion {
            banner.setScale(0.7)
            banner.alpha = 0
            banner.run(.group([.fadeIn(withDuration: 0.15), Motion.springScale(to: 1, duration: 0.45, damping: 0.55)]))
        }
    }

    private func hideBanner() {
        guard banner.alpha > 0 else { return }
        banner.run(.group([.fadeOut(withDuration: 0.2), .scale(to: 0.9, duration: 0.2)]))
    }

    private func setHint(_ text: String?) {
        hint.removeAllActions()
        guard let text else { hint.run(.fadeOut(withDuration: 0.2)); return }
        hint.attributedText = NSAttributedString(string: text, attributes: [
            .font: Theme.pro(13, .medium), .foregroundColor: Theme.P.textDim])
        hint.run(.fadeIn(withDuration: 0.25))
    }

    private func roundBanner(_ round: Int) -> String { "ROUND \(round + 1) OF \(R.rounds)" }

    // MARK: Screens

    /// The resting screen of a state: the latest round (target | mix + score), or the first target.
    private func showSummary(_ s: R.State) {
        guard let card, let bucket, let ring else { return }
        table.removeAllChildren()
        setControls(visible: false, animated: false)
        hint.alpha = 0
        card.alpha = 1
        card.position = cardCenter
        card.removeAllActions()
        if s.step == 0 {
            let seat = localSeat ?? 0
            if let t = R.target(s, round: 0, seat: seat) { card.setTarget(t, caption: "Target", animated: false) }
            card.clearMix(caption: "Your mix")
            ring.alpha = 0
            summary.alpha = 0
            bucket.removeAllActions()
            bucket.empty(animated: false)
            bucket.alpha = 1
            bucket.position = bucketHome
            banner.alpha = 0
            return
        }
        let last = s.step - 1, seat = R.seatFor(step: last), round = R.roundFor(step: last)
        guard let t = R.target(s, round: round, seat: seat), let m = R.mix(s, seat: seat, round: round),
              let sc = R.score(s, seat: seat, round: round) else { return }
        card.setTarget(t, caption: seat == localSeat ? "Target" : "\(possessive(seat)) target", animated: false)
        card.setMix(m, caption: "\(possessive(seat)) mix")
        bucket.removeAllActions()
        bucket.alpha = 0
        ring.removeAllActions()
        ring.alpha = 1
        ring.setScale(1)
        ring.set(sc, final: sc, caption: ringCaption(seat, round), showVerdict: true)
        showRoundSummary(s, round: round, animated: false)
        banner.alpha = 0
    }

    private func ringCaption(_ seat: Seat, _ round: Int) -> String {
        seat == localSeat ? "Round \(round + 1)" : "\(name(seat)) · R\(round + 1)"
    }

    /// My round: the target on the card, the bucket (restored pour), pots and buttons.
    private func showPlay(_ s: R.State, animated: Bool) {
        guard let card, let bucket, let ring else { return }
        let round = R.roundFor(step: s.step), seat = R.seatFor(step: s.step)
        guard let target = R.target(s, round: round, seat: seat) else { return }
        table.removeAllChildren()
        card.alpha = 1
        card.setTarget(target, caption: "Target", animated: animated)
        card.clearMix(caption: "Your mix")
        banner.alpha = 0
        hideRoundSummary()
        ring.removeAllActions()
        if animated, ring.alpha > 0 {
            ring.run(.group([.fadeOut(withDuration: 0.25), .scale(to: 0.9, duration: 0.25)]))
        } else {
            ring.alpha = 0
        }
        bucket.removeAllActions()
        bucket.fill(ml: ml)
        if animated, bucket.alpha < 0.5 || bucket.position != bucketHome {
            bucket.alpha = 0
            bucket.position = CGPoint(x: bucketHome.x, y: bucketHome.y - 26)
            bucket.run(.group([.fadeIn(withDuration: 0.3), Motion.springMove(to: bucketHome, duration: 0.55, damping: 0.8)]))
        } else {
            bucket.alpha = 1
            bucket.position = bucketHome
        }
        setControls(visible: true, animated: animated)
        updateControls()
        setHint(totalMl == 0 ? "Hold a paint to pour · tap for a drop" : "Mix when the ratio feels right")
        if totalMl == 0 { invitePots() }
    }

    /// While the bucket is empty the pots do a small wave every few seconds ("press me").
    private func invitePots() {
        stopInvite()
        guard !reduceMotion else { return }
        for (i, pot) in pots.enumerated() {
            let hop = SKAction.moveBy(x: 0, y: 6, duration: 0.16)
            hop.timingMode = .easeOut
            let land = SKAction.moveBy(x: 0, y: -6, duration: 0.3)
            land.timingMode = .easeIn
            pot.run(.sequence([.wait(forDuration: 1.4 + 0.07 * Double(i)),
                               .repeatForever(.sequence([hop, land, .wait(forDuration: 3.2)]))]), withKey: "invite")
        }
    }

    private func stopInvite() {
        for (i, pot) in pots.enumerated() where pot.action(forKey: "invite") != nil {
            pot.removeAction(forKey: "invite")
            pot.position = potHome[i]
        }
    }

    private func setControls(visible: Bool, animated: Bool) {
        controls.removeAllActions()
        if !visible {
            if animated {
                controls.run(.group([.fadeOut(withDuration: 0.25), .moveTo(y: -24, duration: 0.25)]))
            } else {
                controls.alpha = 0
            }
            return
        }
        controls.alpha = 1
        controls.position = .zero
        for (i, pot) in pots.enumerated() {
            pot.removeAllActions()
            pot.setScale(1)
            pot.zRotation = 0
            pot.position = potHome[i]
            halos[i].alpha = 0
            guard animated, !reduceMotion else { pot.alpha = 1; continue }
            pot.alpha = 0
            pot.position.y -= 22
            pot.run(.sequence([.wait(forDuration: 0.12 + 0.05 * Double(i)),
                               .group([.fadeIn(withDuration: 0.2), Motion.springMove(to: potHome[i], duration: 0.5, damping: 0.68)])]))
        }
        let fading: [SKNode] = [resetButton, mixButton] + potLabels
        for n in fading {
            guard animated else { continue }
            let a = n.alpha
            n.alpha = 0
            n.run(.sequence([.wait(forDuration: 0.3), .fadeAlpha(to: max(a, 0.35), duration: 0.25)])) { [weak self] in
                self?.updateControls()
            }
        }
    }

    private var totalMl: Double { ml.reduce(0, +) }
    private func tenths(_ i: Int) -> Int { Int((ml[i] * 10).rounded()) }
    private var amountsTenths: [Int] { ml.indices.map { tenths($0) } }

    private func mlText(_ i: Int) -> String {
        let t = tenths(i)
        return "\(t / 10).\(t % 10) ml"
    }

    private func updateLabel(_ i: Int) {
        guard potLabels.indices.contains(i) else { return }
        let on = tenths(i) > 0
        potLabels[i].attributedText = NSAttributedString(string: mlText(i), attributes: [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 13, weight: on ? .semibold : .medium),
            .foregroundColor: on ? Theme.P.text : Theme.P.textFaint])
    }

    private func updateControls() {
        for i in ml.indices { updateLabel(i) }
        let any = amountsTenths.reduce(0, +) > 0
        if mixButton.action(forKey: "press") == nil { mixButton.alpha = any ? 1 : 0.35 }
        resetButton.alpha = any ? 1 : 0.5
    }

    // MARK: Round flow

    private func startRound(_ s: R.State) {
        liveStep = s.step
        startMusic(.studio, intensity: 0.4)
        ml = Self.storedPour(Self.key(s.seed, s.step)) ?? [Double](repeating: 0, count: ColorMixerPaint.count)
        mode = .intro
        let go: () -> Void = { [weak self] in
            guard let self, self.mode == .intro, self.liveStep == s.step, let card = self.card else { return }
            self.mode = .play
            self.hideBanner()
            if card.alpha > 0.5, s.step > 0 {
                self.swapCard(duration: 0.24) { [weak self] in self?.showPlay(s, animated: true) }
            } else {
                self.showPlay(s, animated: true)
            }
        }
        if justRevealed {
            justRevealed = false
            setBanner("YOUR TURN · \(roundBanner(R.roundFor(step: s.step)))", pop: true)
            haptic(.light)
            after(0.85, go)
        } else {
            go()
        }
    }

    /// Slides the card out to the left, runs `change`, slides it back in from the right.
    private func swapCard(duration d: TimeInterval, _ change: @escaping () -> Void) {
        guard let card else { change(); return }
        card.removeAllActions()
        if reduceMotion {
            card.run(.sequence([.fadeOut(withDuration: d), .run(change), .fadeIn(withDuration: d)]))
            return
        }
        let out = SKAction.group([.moveBy(x: -36, y: 0, duration: d), .fadeOut(withDuration: d)])
        out.timingMode = .easeIn
        card.run(.sequence([out, .run { [weak self] in
            guard let self else { return }
            card.position = CGPoint(x: self.cardCenter.x + 36, y: self.cardCenter.y)
            change()
            card.run(.group([.fadeIn(withDuration: d), Motion.springMove(to: self.cardCenter, duration: d * 2.2, damping: 0.8)]))
        }]))
    }

    // MARK: Pouring

    private func room(_ i: Int) -> Double {
        max(0, min(Self.maxPerPaintMl - ml[i], Self.maxTotalMl - totalMl))
    }

    private func beginPour(_ i: Int, touch: UITouch?) {
        guard pouring == nil, mode == .play, let bucket else { return }
        if room(i) <= 0.05 {
            setHint(ml[i] >= Self.maxPerPaintMl - 0.05 ? "300 ml is the most of one paint" : "The bucket is full")
            hapticNotify(.warning)
            return
        }
        stopInvite()
        pouring = i
        pourTouch = touch
        pourTime = 0
        pressMl = 0
        lastTickMl = ml[i]
        bucket.beginPour(P(rawValue: i) ?? .red)
        let pot = pots[i]
        pot.removeAllActions()
        pot.run(.group([Motion.springScale(to: 0.9, duration: 0.25, damping: 0.7),
                        .rotate(toAngle: CGFloat(i - 2) * -0.03 - 0.06, duration: 0.15)]))
        halos[i].removeAllActions()
        halos[i].run(.fadeAlpha(to: Theme.isDay ? 0.5 : 0.6, duration: 0.12))
        haptic(.light)
        lastPourSound = 0
        playSound(.splash, at: pot.position, volume: 0.4, pitch: 1.25)
        setHint(nil)
    }

    private func endPour() {
        guard let i = pouring else { return }
        if pressMl < 0.1 {
            // Every press gives at least a drop (0.1 ml) so a quick tap always registers.
            let add = min(0.1 - pressMl, room(i))
            if add > 0 { ml[i] += add; bucket?.add(P(rawValue: i) ?? .red, ml: add) }
        }
        pouring = nil
        pourTouch = nil
        bucket?.endPour()
        let pot = pots[i]
        pot.removeAllActions()
        pot.run(.group([Motion.springScale(to: 1, duration: 0.4, damping: 0.55), .rotate(toAngle: 0, duration: 0.2)]))
        halos[i].removeAllActions()
        halos[i].run(.fadeOut(withDuration: 0.3))
        updateControls()
        savePour()
        if mode == .play { setHint("Mix when the ratio feels right") }
    }

    private func resetBucket() {
        guard mode == .play, totalMl > 0 else { return }
        if pouring != nil { endPour() }
        ml = [Double](repeating: 0, count: ColorMixerPaint.count)
        bucket?.empty(animated: true)
        updateControls()
        savePour()
        haptic(.medium)
        playSound(.whoosh, volume: 0.6, pitch: 0.85)
        press(resetButton)
        setHint("Hold a paint to pour · tap for a drop")
        invitePots()
    }

    private func press(_ b: SKSpriteNode) {
        b.run(.sequence([.scale(to: 0.96, duration: 0.06), Motion.springScale(to: 1, duration: 0.3, damping: 0.6)]), withKey: "press")
    }

    private func mixNow() {
        guard mode == .play, isInputEnabled, let s = shownState, let step = liveStep, s.step == step else { return }
        if pouring != nil { endPour() }
        let move = R.Move(s: step, amounts: amountsTenths)
        guard R.validate(move, by: R.seatFor(step: step), in: s) == .ok else { hapticNotify(.warning); return }
        mode = .mixing
        haptic(.medium)
        playSound(.tap)
        press(mixButton)
        submit(move)
    }

    override func update(_ currentTime: TimeInterval) {
        let raw = lastUpdate == 0 ? 0 : currentTime - lastUpdate
        lastUpdate = currentTime
        guard !frozen else { return }
        let dt = min(0.05, max(0, raw)) * Double(speed)
        if let i = pouring, let bucket {
            pourTime += dt
            let k = min(1, pourTime / 2)
            let rate = 0.5 + 19.5 * k * k                  // ml/s: taps give drops, a long hold pours
            let add = min(rate * dt, room(i))
            if add > 0 {
                ml[i] += add
                pressMl += add
                bucket.pour(ml: add, flow: CGFloat(rate / 20))
                updateLabel(i)
                if pourTime - lastPourSound >= 0.3 {
                    lastPourSound = pourTime
                    playSound(.splash, volume: 0.22 + 0.5 * Float(k), pitch: 1.15 - 0.2 * Float(k))
                }
            }
            let step = rate > 6 ? 1.0 : 0.25
            if (ml[i] / step).rounded(.down) != (lastTickMl / step).rounded(.down), currentTime - lastTickTime > 0.07 {
                hapticSelection()
                lastTickTime = currentTime
            }
            lastTickMl = ml[i]
            if room(i) <= 0.0001 {
                endPour()
                setHint(ml[i] >= Self.maxPerPaintMl - 0.05 ? "300 ml is the most of one paint" : "The bucket is full")
                hapticNotify(.warning)
            }
        }
        bucket?.tick(CGFloat(dt))
    }

    // MARK: Input (taps and long-presses; moves are ignored so a hold is never a drag)

    private func potIndex(at p: CGPoint) -> Int? {
        guard controls.alpha > 0.5 else { return nil }
        for (i, home) in potHome.enumerated() {
            // Down to the ml label, but not into the Reset / MIX row (a tap on a button's top edge must not pour).
            let r = CGRect(x: home.x - potSize.width / 2 - 6, y: home.y - 21, width: potSize.width + 12, height: potSize.height + 35)
            if r.contains(p) { return i }
        }
        return nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isInputEnabled, mode == .play, let t = touches.first else { return }
        let p = t.location(in: self)
        if let i = potIndex(at: p) { beginPour(i, touch: t); return }
        if resetButton.frame.insetBy(dx: -6, dy: -6).contains(p) { resetBucket(); return }
        if mixButton.frame.insetBy(dx: -6, dy: -6).contains(p) {
            if amountsTenths.reduce(0, +) > 0 { mixNow() } else {
                setHint("Pour some paint first")
                hapticNotify(.warning)
                playSound(.wrong, volume: 0.45)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let t = pourTouch, touches.contains(t) { endPour() }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let t = pourTouch, touches.contains(t) { endPour() }
    }

    // MARK: Animate

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        let round = R.roundFor(step: move.s)
        guard card != nil, let score = R.score(after, seat: seat, round: round), let mix = R.mix(after, seat: seat, round: round),
              let target = R.target(after, round: round, seat: seat) else {
            show(after); completion(); return
        }
        if seat == localSeat { Self.storePour(Self.key(before.seed, move.s), nil) }
        callPending()
        cancelTimeline()
        pending = completion
        let finish: () -> Void = { [weak self] in self?.finishMove(after) }
        if seat == localSeat, !isReplay {
            let live = mode == .mixing && liveStep == move.s
            liveStep = nil
            if !live {
                // A bot playing my seat (Lab autoplay): its paints go in at once, then it mixes like a live turn.
                ml = move.amounts.map { Double($0) / 10 }
                mode = .play
                showPlay(before, animated: false)
            }
            mode = .mixing
            runMix(target: target, mix: mix, score: score, round: round, seat: seat, completion: finish)
        } else {
            mode = .reveal
            justRevealed = seat != localSeat && after.result == nil
            runReveal(target: target, mix: mix, score: score, round: round, seat: seat, completion: finish)
        }
    }

    private func finishMove(_ after: R.State) {
        if after.result != nil {
            self.after(1.0) { [weak self] in
                self?.showFinal(after, animated: true)
                self?.after(0.6) { [weak self] in self?.callPending() }
            }
        } else {
            mode = .idle
            if after.step > 0 { showRoundSummary(after, round: R.roundFor(step: after.step - 1), animated: true) }
            callPending()
        }
    }

    private func showRoundSummary(_ s: R.State, round: Int, animated: Bool) {
        summary.removeAllActions()
        guard summaryFits, let a = R.score(s, seat: 0, round: round), let b = R.score(s, seat: 1, round: round) else {
            summary.alpha = 0
            return
        }
        let t = NSMutableAttributedString(string: "ROUND \(round + 1)   ", attributes: [
            .font: Theme.pro(11, .bold), .kern: 1.4, .foregroundColor: Theme.P.textFaint])
        for (seat, sc) in [(0, a), (1, b)] {
            if seat == 1 {
                t.append(NSAttributedString(string: "   ·   ", attributes: [.font: Theme.pro(14, .medium), .foregroundColor: Theme.P.textFaint]))
            }
            t.append(NSAttributedString(string: (seat == localSeat ? "You" : name(seat)) + "  ", attributes: [
                .font: Theme.pro(14, .semibold), .foregroundColor: color(for: seat)]))
            let best = sc >= (seat == 0 ? b : a)
            t.append(NSAttributedString(string: "\(sc)", attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: 15, weight: best ? .bold : .medium),
                .foregroundColor: best ? Theme.P.text : Theme.P.textDim]))
        }
        summary.attributedText = t
        if animated {
            summary.alpha = 0
            summary.run(.sequence([.wait(forDuration: 0.1), .fadeIn(withDuration: 0.3)]))
        } else {
            summary.alpha = 1
        }
    }

    private func hideRoundSummary() {
        summary.removeAllActions()
        if summary.alpha > 0 { summary.run(.fadeOut(withDuration: 0.2)) }
    }

    /// My mix: stir -> brush sample -> stroke next to the target -> score count-up -> celebration.
    private func runMix(target: ColorMixerColor, mix: ColorMixerColor, score: Int, round: Int, seat: Seat,
                        completion: @escaping () -> Void) {
        guard let bucket, let card, let ring else { completion(); return }
        setControls(visible: false, animated: true)
        setHint(nil)
        hideRoundSummary()
        ring.alpha = 0
        bucket.alpha = 1
        setMusicIntensity(0.6)
        playSound(.stir, volume: 0.9)
        after(0.6) { [weak self] in self?.playSound(.stir, volume: 0.7, pitch: 0.94) }
        bucket.stir(to: ColorMixerArt.ui(mix), duration: 1.25) { [weak self] in
            guard let self else { return }
            self.brushSample(mix, card: card, dip: true) { [weak self] in
                guard let self else { return }
                bucket.run(.group([.fadeOut(withDuration: 0.3), .moveBy(x: 0, y: -18, duration: 0.3)]))
                self.countScore(score, caption: self.ringCaption(seat, round), duration: 0.7 + 1.1 * Double(score) / 100,
                                full: true, completion: completion)
            }
        }
    }

    /// A friend's (or bot's / replayed) round: their target | their mix painted in | their score. <= 2.5 s.
    private func runReveal(target: ColorMixerColor, mix: ColorMixerColor, score: Int, round: Int, seat: Seat,
                           completion: @escaping () -> Void) {
        guard let bucket, let card, let ring else { completion(); return }
        startMusic(.studio, intensity: 0.45)
        table.removeAllChildren()
        setControls(visible: false, animated: controls.alpha > 0)
        setHint(nil)
        bucket.removeAllActions()
        bucket.run(.fadeOut(withDuration: 0.2))
        ring.removeAllActions()
        ring.run(.fadeOut(withDuration: 0.2))
        hideRoundSummary()
        banner.alpha = 0
        swapCard(duration: 0.2) { [weak self] in
            guard let self else { return }
            card.setTarget(target, caption: seat == self.localSeat ? "Target" : "\(self.possessive(seat)) target", animated: false)
            card.clearMix(caption: "\(self.possessive(seat)) mix", placeholderText: "")
        }
        after(0.4) { [weak self] in
            guard let self else { return }
            self.brushSample(mix, card: card, dip: false) { [weak self] in
                self?.countScore(score, caption: self?.ringCaption(seat, round) ?? "", duration: 0.85, full: false) { [weak self] in
                    self?.after(0.25, completion)
                }
            }
        }
    }

    // MARK: Brush

    private func scenePoint(_ p: CGPoint, in node: SKNode) -> CGPoint { node.convert(p, to: world) }

    /// The brush (optionally dipping into the bucket first) paints the mix stroke on the card next to the target.
    private func brushSample(_ mix: ColorMixerColor, card: ColorMixerCardNode, dip: Bool, completion: @escaping () -> Void) {
        let paint = ColorMixerArt.ui(mix)
        let start = scenePoint(card.strokePoint(0), in: card)
        brush.removeAllActions()
        brush.setScale(1)
        var steps: [SKAction] = []
        if dip, let bucket {
            let dp = scenePoint(bucket.dipPoint, in: bucket)
            brush.position = CGPoint(x: playArea.maxX + 40, y: dp.y + 90)
            brush.zRotation = -0.55
            brushTip.alpha = 0
            brushTip.color = paint
            let approach = SKAction.move(to: CGPoint(x: dp.x, y: dp.y + 16), duration: 0.34)
            approach.timingMode = .easeOut
            let down = SKAction.move(to: dp, duration: 0.11)
            down.timingMode = .easeIn
            let up = SKAction.move(to: CGPoint(x: dp.x + 6, y: dp.y + 24), duration: 0.16)
            up.timingMode = .easeOut
            let fly = SKAction.move(to: start, duration: 0.42)
            fly.timingMode = .easeInEaseOut
            steps = [.fadeIn(withDuration: 0.1), approach, down,
                     .run { [weak self, weak bucket] in
                         bucket?.dipRipple(at: bucket?.dipPoint ?? .zero)
                         self?.brushTip.run(.fadeIn(withDuration: 0.08))
                         self?.haptic(.light)
                         self?.playSound(.splash, volume: 0.35, pitch: 1.5)
                     },
                     .wait(forDuration: 0.06), up,
                     .group([fly, .rotate(toAngle: -0.75, duration: 0.42)])]
        } else {
            brush.position = CGPoint(x: start.x + 60, y: start.y + 50)
            brush.zRotation = -0.6
            brushTip.color = paint
            brushTip.alpha = 1
            let fly = SKAction.move(to: start, duration: 0.22)
            fly.timingMode = .easeOut
            steps = [.fadeIn(withDuration: 0.08), .group([fly, .rotate(toAngle: -0.75, duration: 0.22)])]
        }
        let sweepD: TimeInterval = dip ? 0.72 : 0.45
        let sweep = SKAction.customAction(withDuration: sweepD) { [weak self, weak card] node, el in
            guard let self, let card else { return }
            let t = CGFloat(el / sweepD)
            let e = t * t * (3 - 2 * t)
            card.setStroke(e)
            node.position = self.scenePoint(card.strokePoint(e), in: card)
            node.zRotation = -0.75 + 0.3 * e
        }
        let lift = SKAction.group([.moveBy(x: 46, y: 40, duration: 0.3), .fadeOut(withDuration: 0.3)])
        lift.timingMode = .easeOut
        steps += [.run { [weak self] in
                      card.beginStroke(mix)
                      self?.playSound(.whoosh, volume: 0.5, pitch: dip ? 1.35 : 1.5)   // the brush swish
                  },
                  .scale(to: 0.96, duration: 0.05), sweep,
                  .run { [weak self] in card.finishStroke(mix); self?.haptic(.light); completion() },
                  .scale(to: 1, duration: 0.05), lift]
        brush.run(.sequence(steps))
    }

    // MARK: Score + celebration

    private func countScore(_ score: Int, caption: String, duration: TimeInterval, full: Bool, completion: @escaping () -> Void) {
        guard let ring else { completion(); return }
        ring.removeAllActions()
        ring.position = ringCenter
        ring.set(0, final: score, caption: caption)
        ring.alpha = 0
        ring.setScale(0.88)
        ring.run(.group([.fadeIn(withDuration: 0.2), Motion.springScale(to: 1, duration: 0.45, damping: 0.7)]))
        playCountTicks(score, duration: duration)
        ring.count(to: score, caption: caption, duration: duration) { [weak self] in
            guard let self else { return }
            self.celebrate(score, full: full)
            self.after(full ? 0.55 : 0.2, completion)
        }
    }

    /// Soft ticks while the score ring counts up (every 5 points, same ease-out as the ring, rising in pitch).
    private func playCountTicks(_ score: Int, duration: TimeInterval) {
        guard let ring, score > 0, duration > 0 else { return }
        var last = 0
        var lastAt: CGFloat = -1
        ring.run(.customAction(withDuration: duration) { [weak self] _, el in
            let t = Double(min(1, el / CGFloat(duration)))
            let v = Int((Double(score) * (1 - pow(1 - t, 3.4))).rounded(.down))
            guard v / 5 > last, el - lastAt >= 0.05 else { return }
            last = v / 5
            lastAt = el
            self?.playSound(.tick, volume: 0.38, pitch: 0.85 + 0.5 * Float(v) / 100)
        }, withKey: "countTicks")
    }

    /// 100 = fanfare + glitter, 90-99 = glitter, 70-89 = a soft chime, < 70 = calm (no sound).
    private func celebrate(_ score: Int, full: Bool) {
        guard let ring else { return }
        switch score {
        case 100: playSound(.win); playSound(.sparkle)
        case 90...99: playSound(.sparkle)
        case 70...89: playSound(.correct, volume: 0.6)
        default: break
        }
        setMusicIntensity(0.35)
        switch score {
        case 100:
            ring.popNumber()
            hapticNotify(.success)
            confetti(count: full ? 40 : 26)
            stars(around: ring.position, radius: ringRadius + 16, count: 8, big: true)
            if let card {
                Motion.burst(at: scenePoint(card.seamPoint, in: card), in: fx,
                             colors: [Theme.P.gold, .white, ColorMixerArt.ui(.yellow)], count: 16, radius: 46, dotSize: 2.6, zPosition: 0)
            }
        case 90...99:
            ring.popNumber()
            haptic(.medium)
            stars(around: ring.position, radius: ringRadius + 12, count: score >= 95 ? 6 : 4, big: false)
        case 70...89:
            haptic(.light)
        default:
            break                                           // calm: no celebration under 70
        }
    }

    /// Confetti: small paper bits in the paint colors drifting down over the whole stage.
    private func confetti(count: Int) {
        guard !reduceMotion else { return }
        let area = playArea
        let colors = [ColorMixerArt.ui(.red), ColorMixerArt.ui(.yellow), ColorMixerArt.ui(.blue), Theme.P.gold, Theme.P.mint,
                      Theme.isDay ? UIColor(hex: 0xFF8FB1) : .white]
        for i in 0..<count {
            let piece = SKSpriteNode(color: colors[i % colors.count],
                                     size: CGSize(width: CGFloat.random(in: 4...6), height: CGFloat.random(in: 7...11)))
            piece.position = CGPoint(x: area.minX + CGFloat.random(in: 0.05...0.95) * area.width,
                                     y: area.maxY + CGFloat.random(in: 0...60))
            piece.zRotation = CGFloat.random(in: 0...6.28)
            fx.addChild(piece)
            let fallH = area.height * CGFloat.random(in: 0.55...0.95)
            let d = Double.random(in: 1.5...2.4)
            let fall = SKAction.moveBy(x: CGFloat.random(in: -40...40), y: -fallH, duration: d)
            fall.timingMode = .easeIn
            let sway = SKAction.repeatForever(.sequence([.scaleX(to: 0.2, duration: 0.22), .scaleX(to: 1, duration: 0.22)]))
            piece.run(sway)
            piece.run(.sequence([.wait(forDuration: Double(i % 8) * 0.04),
                                 .group([fall, .rotate(byAngle: CGFloat.random(in: -7...7), duration: d),
                                         .sequence([.wait(forDuration: d * 0.7), .fadeOut(withDuration: d * 0.3)])]),
                                 .removeFromParent()]))
        }
    }

    /// Four-point sparkles popping around a point.
    private func stars(around c: CGPoint, radius: CGFloat, count: Int, big: Bool) {
        for i in 0..<count {
            let a = CGFloat(i) / CGFloat(count) * 2 * .pi + 0.4
            let s = SKShapeNode(path: ColorMixerArt.starPath(big ? CGFloat.random(in: 7...11) : CGFloat.random(in: 4.5...7)))
            s.fillColor = i % 2 == 0 ? Theme.P.gold : (Theme.isDay ? UIColor(hex: 0xFFE7A3) : .white)
            s.strokeColor = .clear
            s.position = CGPoint(x: c.x + cos(a) * radius, y: c.y + sin(a) * radius)
            s.setScale(0)
            fx.addChild(s)
            let out = SKAction.moveBy(x: cos(a) * 14, y: sin(a) * 14, duration: 0.7)
            out.timingMode = .easeOut
            s.run(.sequence([.wait(forDuration: Double(i) * 0.04),
                             .group([out, .rotate(byAngle: 1.2, duration: 0.7),
                                     .sequence([Motion.springScale(to: 1, duration: 0.3, damping: 0.5), .wait(forDuration: 0.15),
                                                .scale(to: 0, duration: 0.25)])]),
                             .removeFromParent()]))
        }
    }

    // MARK: Final table

    private func showFinal(_ s: R.State, animated: Bool) {
        mode = .final
        if pouring != nil { endPour() }
        let fade: (SKNode?) -> Void = { n in
            guard let n else { return }
            n.removeAllActions()
            if animated { n.run(.fadeOut(withDuration: 0.3)) } else { n.alpha = 0 }
        }
        fade(card); fade(bucket); fade(ring); fade(banner); fade(hint); fade(summary)
        setControls(visible: false, animated: animated)
        table.removeAllChildren()
        let area = playArea
        let topY = area.maxY - 8
        let bottomY = min(area.minY + Self.panelZone + 40, topY - 250)
        let regionH = topY - bottomY
        let cw = min(area.width - 28, 360)
        let rh = min(46, max(32, (regionH - 80) / 5))
        let ch = 62 + rh * CGFloat(R.rounds + 2) + 10
        let card = SKSpriteNode(texture: ColorMixerArt.glass(size: CGSize(width: cw, height: ch)))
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
        /// A tiny split chip: target | mix, touching.
        func chip(_ t: ColorMixerColor, _ m: ColorMixerColor, x: CGFloat, y: CGFloat) {
            let w: CGFloat = 13, h: CGFloat = 18
            for (i, c) in [t, m].enumerated() {
                let path = UIBezierPath(roundedRect: CGRect(x: i == 0 ? -w : 0, y: -h / 2, width: w, height: h),
                                        byRoundingCorners: i == 0 ? [.topLeft, .bottomLeft] : [.topRight, .bottomRight],
                                        cornerRadii: CGSize(width: 5, height: 5))
                let n = SKShapeNode(path: path.cgPath)
                n.fillColor = ColorMixerArt.ui(c)
                n.strokeColor = .clear
                n.position = CGPoint(x: x, y: y)
                n.zPosition = 2
                table.addChild(n)
            }
            let edge = SKShapeNode(rect: CGRect(x: -w, y: -h / 2, width: 2 * w, height: h), cornerRadius: 5)
            edge.strokeColor = Theme.pick(UIColor(white: 1, alpha: 0.16), UIColor(white: 0, alpha: 0.1))
            edge.fillColor = .clear
            edge.lineWidth = 1
            edge.position = CGPoint(x: x, y: y)
            edge.zPosition = 3
            table.addChild(edge)
        }
        let left = -cw / 2 + 18
        let cols: [CGFloat] = [-cw / 2 + cw * 0.47, -cw / 2 + cw * 0.78]
        let colW = cw * 0.28
        var y = ch / 2 - 24
        label("GAME OVER", 12, .bold, dim, x: left, y: y, align: .left, kern: 1.8)
        label("HIGHEST AVERAGE WINS", 10, .bold, Theme.P.textFaint, x: cw / 2 - 18, y: y, align: .right, kern: 1.3)
        y -= 34
        let winner: Seat? = { if case .win(let w)? = s.result { return w } else { return nil } }()
        if let w = winner {
            let laneH = rh * CGFloat(R.rounds + 1) + 30
            let lane = SKShapeNode(rect: CGRect(x: -colW / 2, y: -laneH / 2, width: colW, height: laneH), cornerRadius: 14)
            lane.fillColor = color(for: w).withAlphaComponent(Theme.pick(0.2, 0.16))
            lane.strokeColor = color(for: w).withAlphaComponent(0.45)
            lane.lineWidth = 1
            lane.position = CGPoint(x: cols[w], y: y + 13 - laneH / 2)
            lane.zPosition = 1
            table.addChild(lane)
        }
        for seat in 0..<R.seats { label(name(seat), 14, .bold, color(for: seat), x: cols[seat], y: y) }
        for round in 0..<R.rounds {
            y -= rh
            label("R\(round + 1)", 13, .semibold, dim, x: left, y: y, align: .left)
            let s0 = R.score(s, seat: 0, round: round) ?? 0, s1 = R.score(s, seat: 1, round: round) ?? 0
            for seat in 0..<R.seats {
                guard let sc = R.score(s, seat: seat, round: round), let t = R.target(s, round: round, seat: seat),
                      let m = R.mix(s, seat: seat, round: round) else {
                    label("–", 15, .medium, dim, x: cols[seat], y: y)
                    continue
                }
                let better = sc > (seat == 0 ? s1 : s0)
                chip(t, m, x: cols[seat] - 22, y: y)
                label("\(sc)", 17, better ? .bold : .medium, sc == 100 ? Theme.P.gold : (better ? text : dim),
                      x: cols[seat] + 18, y: y)
            }
        }
        y -= rh * 0.55
        let rule = SKSpriteNode(color: Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.08)),
                                size: CGSize(width: cw - 32, height: 1))
        rule.position = CGPoint(x: 0, y: y)
        rule.zPosition = 2
        table.addChild(rule)
        y -= rh * 0.62
        label("AVERAGE", 12, .bold, dim, x: left, y: y, align: .left, kern: 1.6)
        // Rounded averages that tie while the sums differ get one decimal, so the winner is visible.
        let precise = winner != nil && R.average(s, seat: 0) == R.average(s, seat: 1)
        for seat in 0..<R.seats {
            let won = winner == seat
            let n = max(1, R.roundsPlayed(s, seat: seat)), total = R.total(s, seat: seat)
            let tenths = (20 * total + n) / (2 * n)
            let t = precise ? "\(tenths / 10).\(tenths % 10)" : "\(R.average(s, seat: seat) ?? 0)"
            label(t, 26, .heavy, won ? Theme.P.gold : text, x: cols[seat], y: y)
        }
        if winner == nil { label("DRAW", 10, .bold, dim, x: 0, y: y - 22, kern: 1.4) }
        if animated {
            table.alpha = 0
            table.setScale(0.96)
            table.position.y -= 10
            table.run(.group([.fadeIn(withDuration: 0.3), Motion.springScale(to: 1, duration: 0.55, damping: 0.75),
                              Motion.springMove(to: CGPoint(x: area.midX, y: cy), duration: 0.55, damping: 0.8)]))
            if let w = winner {
                let p = CGPoint(x: area.midX + cols[w], y: cy + y)
                after(0.35) { [weak self] in
                    guard let self else { return }
                    Motion.burst(at: p, in: self.fx, colors: [Theme.P.gold, self.color(for: w), .white], count: 26,
                                 radius: 60, dotSize: 3, zPosition: 0)
                    if w == self.localSeat { self.hapticNotify(.success) }
                }
            }
        }
    }

    // MARK: Pour persistence (closing Messages mid-pour keeps the paint; nothing is committed before MIX)

    private static let poursKey = "colorMixer.pours"

    private static func key(_ seed: MatchSeed, _ step: Int) -> String { "\(seed).\(step)" }

    private static func storedPour(_ key: String) -> [Double]? {
        guard let all = UserDefaults.standard.dictionary(forKey: poursKey) as? [String: [Double]],
              let v = all[key], v.count == ColorMixerPaint.count + 1 else { return nil }
        // A corrupted entry (NaN, negative, too much paint) must never produce an illegal move: clamp each paint,
        // then scale an over-full bucket back under the limit.
        let ml = Array(v.prefix(ColorMixerPaint.count)).map { $0.isFinite ? max(0, min(maxPerPaintMl, $0)) : 0 }
        let total = ml.reduce(0, +)
        return total > maxTotalMl ? ml.map { $0 * maxTotalMl / total } : ml
    }

    private static func storePour(_ key: String, _ value: [Double]?) {
        var all = (UserDefaults.standard.dictionary(forKey: poursKey) as? [String: [Double]]) ?? [:]
        guard value != nil || all[key] != nil else { return }
        let now = Date().timeIntervalSince1970
        all = all.filter { ($0.value.last ?? 0) > now - 7 * 86_400 }
        all[key] = value.map { $0 + [now] }
        UserDefaults.standard.set(all, forKey: poursKey)
    }

    private func savePour() {
        guard let s = shownState, let step = liveStep, mode == .play || mode == .intro else { return }
        Self.storePour(Self.key(s.seed, step), totalMl > 0 ? ml : nil)
    }

    // MARK: DEBUG demos (Lab screenshots)

    #if DEBUG
    private var demoDone = false

    private func runDemoIfNeeded() {
        guard !demoDone, let demo = UserDefaults.standard.string(forKey: "colorMixerDemo") else { return }
        demoDone = true
        let d = UserDefaults.standard
        let freezeAt: Double? = d.object(forKey: "colorMixerFreezeAt") != nil ? d.double(forKey: "colorMixerFreezeAt")
            : (d.bool(forKey: "colorMixerFreeze") ? [
                "pour": 1.6, "bucket": 1.2, "mix": 1.5, "stroke": 3.85, "score": 6.4, "perfect": 6.5, "low": 6.4, "reset": 2.4,
                "reveal": 2.9, "final": 1.6,
            ][demo] : nil)
        // Scheduled on the scene itself: `clock` is cleared whenever the host shows a state.
        run(.wait(forDuration: 0.7)) { [weak self] in
            guard let self, let s0 = self.shownState else { return }
            var rng = SeededRandom(seed: s0.seed, stream: 99)
            func advance(_ s: R.State, to step: Int) -> R.State {
                var s = s
                while s.step < step, s.result == nil {
                    let seat = R.seatFor(step: s.step)
                    s = R.apply(R.botMove(for: seat, in: s, rng: &rng), by: seat, to: s)
                }
                return s
            }
            /// Paints for the demos (ml) and the order they went in.
            let sample: [Double] = [38.4, 21.0, 9.6, 46.2, 1.8]
            let order: [P] = [.white, .red, .yellow, .blue, .black]
            func playScreen(_ s: R.State, ml: [Double]) {
                self.cancelTimeline()
                self.shownState = s
                self.liveStep = s.step
                self.ml = ml
                self.mode = .play
                self.showPlay(s, animated: false)
                self.bucket?.fill(ml: ml, order: order)
            }
            func mixDemo(_ s: R.State, tenths: [Int]) {
                playScreen(s, ml: tenths.map { Double($0) / 10 })
                self.bucket?.fill(ml: self.ml, order: order)
                let seat = R.seatFor(step: s.step), round = R.roundFor(step: s.step)
                let move = R.Move(s: s.step, amounts: tenths)
                let after = R.apply(move, by: seat, to: s)
                guard let t = R.target(after, round: round, seat: seat), let m = R.mix(after, seat: seat, round: round),
                      let sc = R.score(after, seat: seat, round: round) else { return }
                self.shownState = after
                self.liveStep = nil
                self.mode = .mixing
                self.runMix(target: t, mix: m, score: sc, round: round, seat: seat) { [weak self] in self?.mode = .idle }
            }
            switch demo {
            case "pour":
                playScreen(s0, ml: [12.0, 0, 3.4, 0, 0])
                self.bucket?.fill(ml: self.ml, order: [.blue, .red])
                self.beginPour(1, touch: nil)
                self.pourTime = 1.6
            case "bucket":
                playScreen(s0, ml: sample)
            case "reset":
                // Reset, then pour again while the old paint is still draining: the new paint must stay.
                playScreen(s0, ml: sample)
                self.run(.sequence([.wait(forDuration: 0.4), .run { self.resetBucket() }, .wait(forDuration: 0.1),
                                    .run { self.beginPour(2, touch: nil); self.pourTime = 1.2 }, .wait(forDuration: 0.5),
                                    .run { self.endPour() }]))
            case "mix", "stroke", "score":
                // A decent but imperfect mix of this round's target (~85-95).
                let t = ColorMixerTargets.target(seed: s0.seed, round: R.roundFor(step: s0.step), seat: R.seatFor(step: s0.step))
                let tenths = t.recipe.enumerated().map { i, v in v == 0 ? 0 : v * 6 + (i % 2 == 0 ? v : -v) }
                mixDemo(s0, tenths: tenths)
            case "low":
                // A clearly wrong mix (< 70): the round's recipe with a big dose of another paint.
                let t = ColorMixerTargets.target(seed: s0.seed, round: R.roundFor(step: s0.step), seat: R.seatFor(step: s0.step))
                let total = t.recipe.reduce(0, +) * 6
                var tenths = t.recipe.map { $0 * 6 }
                for extra in [2, 4, 0, 1, 3] where (ColorMixerPaint.mix(tenths).map {
                    ColorMixerScore.score(target: t.color, mix: $0) } ?? 0) >= 70 {
                    tenths = t.recipe.map { $0 * 6 }
                    tenths[extra] += extra == 4 ? total / 6 : total
                }
                mixDemo(s0, tenths: tenths)
            case "perfect":
                let t = ColorMixerTargets.target(seed: s0.seed, round: R.roundFor(step: s0.step), seat: R.seatFor(step: s0.step))
                mixDemo(s0, tenths: t.recipe.map { $0 * 6 })
            case "reveal":
                let me = self.localSeat ?? 0
                let friend = 1 - me
                let before = advance(s0, to: friend)
                let move = R.botMove(for: friend, in: before, rng: &rng)
                let after = R.apply(move, by: friend, to: before)
                self.shownState = before
                self.showSummary(before)
                self.shownState = after
                self.animate(move, by: friend, from: before, to: after, isReplay: true) { [weak self] in
                    self?.mode = .idle
                    self?.enterReady()                  // -> the "YOUR TURN" beat (-colorMixerFreezeAt 3.5 holds it)
                }
            case "final":
                let s = advance(s0, to: R.steps)
                self.shownState = s
                self.showFinal(s, animated: true)
            default:
                break
            }
            if let f = freezeAt {
                self.run(.wait(forDuration: max(0, f - 0.7))) { [weak self] in
                    self?.frozen = true
                    self?.world.speed = 0
                }
            }
        }
    }
    #endif
}
