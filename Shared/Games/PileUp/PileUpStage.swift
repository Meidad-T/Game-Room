import UIKit
import SpriteKit

/// The Pile Up table (docs/specs/PILE_UP.md "Art & UI"): a top-down card table lit by one lamp. Opponents sit on the
/// rail with their card backs fanned in front of them, the draw pile and the discard pile lie in the lamp pool (a poker
/// chip marks the color after a wild, a chip tower the pending stack), a light arrow on the felt sweeps from seat to
/// seat to show whose turn it is, and my hand lies along the near rail in as many rows as it needs. Everything is a
/// tap (no drags), so Messages' resize gesture never fights the game. The same `animate` runs for my moves, live moves
/// from others, replays and timeout entries.
final class PileUpStage: GameStage<PileUpRules> {
    override var hidesHUD: Bool { true }
    override var drawsLiveToasts: Bool { true }

    // Layers (scene coordinates; only the hand layer moves, a few points up on my turn).
    let tableBG = SKSpriteNode()
    let ambientLayer = SKNode()
    let arrowLayer = SKNode()
    let centerLayer = SKNode()
    let seatLayer = SKNode()
    let handLayer = SKNode()
    let flyLayer = SKNode()
    let uiLayer = SKNode()

    var layout: PileUpTableLayout?
    private var layoutKey = ""
    var chips: [Seat: PileUpSeatChip] = [:]
    var handNodes: [Int: PileUpCardNode] = [:]
    /// Hand card ids, front-most first (tap order).
    var handOrder: [Int] = []
    var pileNodes: [Int: PileUpCardNode] = [:]
    // The deck: a lift holder (edges + top back + glow), the pointer and caption.
    let deckRoot = SKNode()
    let deckLift = SKNode()
    let deckEdges = SKSpriteNode()
    var deckTop: PileUpCardNode?
    let deckGlow = SKSpriteNode()
    /// Nothing playable: a gold outline ripples out from the deck, a "Draw" tag bobs over it.
    let deckRipple = SKSpriteNode()
    let deckPointer = SKSpriteNode()
    private var shownTag = ""
    let deckCaption = SKLabelNode()
    private var shownDeckLayers = -1
    private(set) var deckAlive = false
    let spot = SKSpriteNode()
    // Chips: the current color after a wild, the pending stack tower.
    let colorChip = SKSpriteNode()
    private var shownChipColor = -1
    var stackChips: [SKSpriteNode] = []
    let stackLabel = SKLabelNode()
    let stackShadow = SKLabelNode()
    private var shownStack = 0
    // Turn: the light arrow on the felt and my side's glow.
    let arrowNode = SKNode()
    let arrowCore = SKShapeNode()
    let arrowHalo = SKShapeNode()
    private var shownTurn: Seat?
    private var arrowHidden = false
    private var meLit = false
    private var shownTurnActions = -1
    let meGlow = SKSpriteNode()
    let lampLight = SKSpriteNode()
    private var motes: [SKSpriteNode] = []
    let statusLabel = SKLabelNode()
    let statusShadow = SKLabelNode()
    let timerTrack = SKShapeNode()
    let timerFill = SKShapeNode()
    let doneButton = SKSpriteNode()
    /// Colors chosen for wilds that are now under the top card (display memory only).
    var wildColors: [Int: Int] = [:]
    private var avatarCache: [String: SKTexture] = [:]
    private var timerSeat: Seat?
    private var handLifted = false

    // Live
    var turnSeat: Seat?
    var deadline: Date?
    var claim: LiveClaimInfo?
    // Picker / banner / toasts (PileUpOverlays.swift)
    var picker: SKNode?
    var pickerCard: Int?
    var pickerCancellable = false
    var banner: SKNode?
    var bannerKey = ""
    var toastQueue: [String] = []
    var toastShowing = false
    private var touchStart: CGPoint?
    var animating = false
    /// The opening deal is running (cards fly out one by one).
    var dealing = false
    var dealtKey = ""
    /// Nodes flying this move (removed when the move lands).
    var flyers: [SKNode] = []
    /// The state on screen (the crafted one in a DEBUG demo).
    var displayed: PileUpState?
    var demoToastShown = false
    /// The Dump on the pile while its fill animation runs (its face is left alone until it ends).
    var fillingCard: Int?
    /// DEBUG Lab scene (`-pileUpDemo …`): the stage shows a crafted state and ignores the real one.
    var demo: String?

    var flyDuration: TimeInterval { 0.46 }
    var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }

    override func setUp() {
        backgroundColor = PileUpArt.pal.roomLow
        tableBG.anchorPoint = .zero
        // The host sets `ignoresSiblingOrder`: every node has an explicit z. Cards step by 10 (their insides use -1...3).
        let layers: [(SKNode, CGFloat)] = [(tableBG, -10), (ambientLayer, -8), (centerLayer, 0),
                                           (seatLayer, 200), (arrowLayer, 210), (spot, 250), (handLayer, 300), (flyLayer, 2000), (uiLayer, 3000)]
        for (n, z) in layers { n.zPosition = z; addChild(n) }
        lampLight.blendMode = .add
        lampLight.zPosition = 0
        meGlow.blendMode = .add
        meGlow.alpha = 0
        meGlow.zPosition = 1
        ambientLayer.addChild(lampLight)
        ambientLayer.addChild(meGlow)
        // The arrow is a beam of the lamp's light: a solid core with a soft glow around it (the halo's stroke glow).
        arrowHalo.lineWidth = 2
        arrowHalo.glowWidth = 7
        arrowHalo.fillColor = .clear
        arrowCore.lineWidth = 0
        arrowHalo.zPosition = 0
        arrowCore.zPosition = 1
        arrowNode.addChild(arrowHalo)
        arrowNode.addChild(arrowCore)
        arrowNode.alpha = 0
        arrowLayer.addChild(arrowNode)
        deckRoot.name = "deck"
        deckRoot.addChild(deckLift)
        deckGlow.zPosition = -2
        deckGlow.alpha = 0
        deckRipple.zPosition = -3
        deckRipple.alpha = 0
        deckEdges.zPosition = -1
        deckLift.addChild(deckRipple)
        deckLift.addChild(deckGlow)
        deckLift.addChild(deckEdges)
        deckPointer.zPosition = 20
        deckPointer.alpha = 0
        deckPointer.name = "deck"
        deckCaption.verticalAlignmentMode = .center
        deckCaption.zPosition = 20
        deckLift.addChild(deckPointer)
        deckRoot.addChild(deckCaption)
        centerLayer.addChild(deckRoot)
        colorChip.zPosition = 70
        colorChip.isHidden = true
        centerLayer.addChild(colorChip)
        for (l, z) in [(stackShadow, CGFloat(119)), (stackLabel, 120)] {
            l.verticalAlignmentMode = .center
            l.zPosition = z
            centerLayer.addChild(l)
        }
        spot.anchorPoint = .zero
        spot.alpha = 0
        for (l, z) in [(statusShadow, CGFloat(0)), (statusLabel, 1)] {
            l.verticalAlignmentMode = .center
            l.zPosition = z
            uiLayer.addChild(l)
        }
        timerTrack.lineWidth = 0
        timerFill.lineWidth = 0
        timerTrack.zPosition = 1
        timerFill.zPosition = 2
        doneButton.zPosition = 2
        doneButton.name = "done"
        for n in [timerTrack, timerFill, doneButton] as [SKNode] { uiLayer.addChild(n) }
        #if DEBUG
        demo = UserDefaults.standard.string(forKey: "pileUpDemo")
        #endif
    }

    override func layoutStage() {
        if let s = shownState { render(s, animated: false) }
    }

    override func show(_ state: PileUpState) {
        guard isSetUp else { return }
        render(state, animated: false)
    }

    override func inputEnabledChanged() {
        if !isInputEnabled { closePicker() }
        if let s = shownState, !animating { render(s, animated: true) }
    }

    // MARK: Helpers

    func name(_ seat: Seat) -> String { seat >= 0 && seat < playerNames.count ? playerNames[seat] : "Player \(seat + 1)" }

    /// Is it the local player's move right now (input on, their seat to act)?
    func isMyTurn(_ s: PileUpState) -> Bool {
        guard let me = localSeat, isInputEnabled, !animating, !dealing, s.winner == nil else { return false }
        return s.turn == me && me < s.seats && !s.removed[me]
    }

    /// My turn, no Dump / pick open, and not one card in my hand can be played: drawing is the only move.
    func mustDraw(_ s: PileUpState) -> Bool {
        guard isMyTurn(s), s.dump == nil, s.pick == nil, let me = localSeat else { return false }
        return !s.hands[me].contains { PileUpEngine.canPlay(PileUpCards.all[$0], in: s) }
    }

    func avatarTexture(_ seat: Seat, _ d: CGFloat) -> SKTexture? {
        let key = "\(seat)-\(Int(d))"
        if let t = avatarCache[key] { return t }
        guard let img = avatarImage(for: seat, diameter: d) else { return nil }
        let t = SKTexture(image: img)
        avatarCache[key] = t
        return t
    }

    private func pileFace(_ id: Int, top: Bool, in s: PileUpState) -> PileUpFace? {
        guard let c = PileUpCards.card(id) else { return nil }
        guard c.isWild else { return PileUpLook.face(id) }
        if top { return PileUpLook.face(id, chosen: s.pick == nil ? s.color : nil) }
        return PileUpLook.face(id, chosen: wildColors[id])
    }

    // MARK: Layout

    private func ensureLayout(_ s: PileUpState) {
        let key = "\(Int(size.width))x\(Int(size.height))|\(playArea.debugDescription)|\(s.seats)|\(localSeat ?? -1)|\(Theme.mode.rawValue)"
        guard key != layoutKey else { return }
        layoutKey = key
        let L = PileUpTableLayout(size: size, area: playArea, seats: s.seats, me: localSeat)
        layout = L
        let p = PileUpArt.pal
        backgroundColor = p.roomLow
        tableBG.texture = PileUpArt.table(size: size, spec: L.table)
        tableBG.size = size
        avatarCache = [:]
        chips.values.forEach { $0.removeFromParent() }
        chips = [:]
        for (i, seat) in L.others.enumerated() {
            guard let g = L.seatGeo[seat] else { continue }
            let chip = PileUpSeatChip(seat: seat, geo: g, diameter: L.plateD, fanW: L.fanW, fanH: L.fanH)
            chip.zPosition = CGFloat(i) * 0.1
            seatLayer.addChild(chip)
            chips[seat] = chip
        }
        timerSeat = nil
        handNodes.values.forEach { $0.removeFromParent() }
        handNodes = [:]
        pileNodes.values.forEach { $0.removeFromParent() }
        pileNodes = [:]
        // Ambient: the lamp's pool breathes very slightly; a few dust motes drift through it (Dusk).
        let lampR = max(L.pileW * 2.6, size.width * 0.6)
        lampLight.texture = PileUpArt.lightPool(radius: lampR, color: p.lamp)
        lampLight.size = CGSize(width: lampR * 2, height: lampR * 2)
        lampLight.position = L.center
        lampLight.removeAllActions()
        lampLight.alpha = Theme.isDay ? 0.16 : 0.2
        if !reduceMotion {
            let a = lampLight.alpha
            lampLight.run(.repeatForever(.sequence([.fadeAlpha(to: a * 0.7, duration: 3.4), .fadeAlpha(to: a, duration: 3.4)])))
        }
        // My side: a pool of lamp light spilling over the felt just above my cards (visible over the top row).
        meGlow.texture = PileUpArt.lightPool(radius: 100, color: p.lamp)
        meGlow.size = CGSize(width: size.width * 1.4, height: L.handH * 2.1)
        meGlow.position = L.meGlow
        meGlow.removeAllActions()
        meGlow.alpha = 0
        meLit = false
        setUpMotes(L)
        // Deck.
        deckRoot.position = L.deck
        deckRoot.zPosition = 0
        deckTop?.removeFromParent()
        let top = PileUpCardNode(face: nil, faceUp: false, width: L.pileW)
        top.name = "deck"
        deckLift.addChild(top)
        deckTop = top
        shownDeckLayers = -1
        deckGlow.texture = PileUpArt.cardGlow(width: L.pileW, color: p.gold)
        deckGlow.size = deckGlow.texture?.size() ?? .zero
        deckRipple.texture = deckGlow.texture
        deckRipple.size = deckGlow.size
        shownTag = ""
        setDrawTag("Draw")
        deckPointer.position = CGPoint(x: 0, y: pointerRestY(L))
        deckCaption.position = CGPoint(x: 0, y: -L.pileH / 2 - 14)
        deckAlive = false
        for n in [deckLift, deckGlow, deckRipple, deckPointer, spot] as [SKNode] { n.removeAllActions() }
        deckLift.position = .zero
        deckLift.setScale(1)
        deckGlow.alpha = 0
        deckRipple.alpha = 0
        deckPointer.alpha = 0
        spot.alpha = 0
        spot.texture = PileUpArt.spotlight(size: size, hole: L.deck, radius: L.pileH * 0.62)
        spot.size = size
        shownChipColor = -1
        colorChip.isHidden = true
        stackChips.forEach { $0.removeFromParent() }
        stackChips = []
        shownStack = 0
        let beam = PileUpArt.beam
        arrowCore.fillColor = beam
        arrowHalo.strokeColor = beam.withAlphaComponent(Theme.isDay ? 0.55 : 0.45)
        arrowNode.removeAllActions()
        arrowNode.alpha = 0
        shownTurn = nil
        statusLabel.position = CGPoint(x: L.area.midX, y: L.promptY)
        statusShadow.position = CGPoint(x: L.area.midX, y: L.promptY - 1)
        timerTrack.path = PileUpArt.timerBar(width: timerWidth, height: 3, fraction: 1)
        timerTrack.fillColor = UIColor(white: 1, alpha: 0.16)
        timerTrack.position = CGPoint(x: L.area.midX, y: L.timerY)
        timerFill.position = timerTrack.position
        doneButton.position = CGPoint(x: L.area.midX, y: L.doneY)
        closePicker()
        banner?.removeFromParent()
        banner = nil
        bannerKey = ""
    }

    var timerWidth: CGFloat { min(150, (layout?.area.width ?? 375) * 0.36) }

    /// The draw button is clipped over the deck's bottom edge (the medallion stays clear; it never meets a fan).
    private func pointerRestY(_ L: PileUpTableLayout) -> CGFloat { -L.pileH / 2 + drawTagHeight(L) * 0.12 }
    private func drawTagHeight(_ L: PileUpTableLayout) -> CGFloat { (L.pileW * 0.3).rounded() }

    private func setDrawTag(_ title: String) {
        guard title != shownTag, let L = layout else { return }
        shownTag = title
        let t = PileUpArt.drawTag(title, height: drawTagHeight(L))
        deckPointer.texture = t
        deckPointer.size = t.size()
    }

    private func setUpMotes(_ L: PileUpTableLayout) {
        motes.forEach { $0.removeFromParent() }
        motes = []
        guard !Theme.isDay, !reduceMotion else { return }
        let tex = PileUpArt.lightPool(radius: 3, color: PileUpArt.pal.lamp)
        var seed: UInt64 = 0xA5A5_1234_9876_5432
        func rnd() -> CGFloat { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return CGFloat(seed % 10_000) / 10_000 }
        let r = max(L.pileW * 2.2, size.width * 0.45)
        for i in 0..<9 {
            let m = SKSpriteNode(texture: tex, size: CGSize(width: 6, height: 6))
            m.blendMode = .add
            m.setScale(0.5 + rnd() * 0.7)
            m.alpha = 0
            m.zPosition = 2
            let start = CGPoint(x: L.center.x + (rnd() - 0.5) * r * 1.6, y: L.center.y + (rnd() - 0.5) * r * 1.4)
            m.position = start
            ambientLayer.addChild(m)
            motes.append(m)
            let dx = (rnd() - 0.5) * 60, dy = 20 + rnd() * 50, dur = 9 + Double(rnd()) * 8
            let peak = 0.35 + rnd() * 0.35
            let loop = SKAction.sequence([
                .move(to: start, duration: 0),
                .group([.moveBy(x: dx, y: dy, duration: dur),
                        .sequence([.fadeAlpha(to: peak, duration: dur * 0.3), .wait(forDuration: dur * 0.4),
                                   .fadeAlpha(to: 0, duration: dur * 0.3)])])])
            m.run(.sequence([.wait(forDuration: Double(i) * 1.3), .repeatForever(loop)]))
        }
    }

    // MARK: Render (jump to a state; `animated` springs the hand and drops chips)

    func render(_ state: PileUpState, animated: Bool) {
        guard isSetUp, size.width > 10 else { return }
        var s = state
        #if DEBUG
        if let d = demo, let crafted = demoState(d, seats: state.seats) { s = crafted }
        #endif
        displayed = s
        ensureLayout(s)
        if dealing { return }
        renderSeats(s, animated: animated)
        renderDeck(s, animated: animated)
        renderPile(s)
        renderChips(s, animated: animated)
        renderTurn(s, animated: animated)
        renderHand(s, animated: animated, incomingFromDeck: [])
        renderStatus(s)
        renderBanner(s, animated: animated)
        updateMusic(s)
        if isMyTurn(s), s.pick != nil, picker == nil { openPicker(card: nil, cancellable: false, s: s) }
        if picker != nil, !isMyTurn(s) { closePicker() }
        updateTimers()
        dealIfNeeded(s)
        #if DEBUG
        if let d = demo { applyDemoExtras(d, s) }
        #endif
    }

    /// The "lounge" track, low, under the whole match (a live table: it doesn't stop between turns); a pending stack
    /// adds a little more drive. Stops when someone wins (the host plays the fanfare).
    private func updateMusic(_ s: PileUpState) {
        #if DEBUG
        if demo != nil { return }
        #endif
        guard s.winner == nil else { stopMusic(fade: 1); return }
        startMusic(.lounge, intensity: s.stack > 0 ? 0.42 : 0.28)
    }

    func renderSeats(_ s: PileUpState, animated: Bool) {
        guard let L = layout else { return }
        for (seat, chip) in chips where seat < s.seats {
            chip.update(name: name(seat), maxNameWidth: L.nameWidth, avatar: avatarTexture(seat, PileUpArt.plateAvatar(L.plateD)),
                        color: color(for: seat), cards: s.hands[seat].count, strikes: s.strikes[seat], removed: s.removed[seat],
                        isTurn: s.winner == nil && s.turn == seat, isWinner: s.winner == seat, animated: animated)
        }
    }

    private func renderDeck(_ s: PileUpState, animated: Bool) {
        guard let L = layout, let top = deckTop else { return }
        let n = s.draw.count
        let layers = n <= 1 ? 0 : min(6, 1 + n / 14)
        if layers != shownDeckLayers {
            shownDeckLayers = layers
            if layers > 0 {
                let t = PileUpArt.deckEdges(width: L.pileW, layers: layers)
                deckEdges.texture = t
                deckEdges.size = t.size()
                deckEdges.position = CGPoint(x: 0, y: -CGFloat(layers) * PileUpArt.deckStep(L.pileW) / 2)
            }
        }
        deckEdges.isHidden = layers == 0
        top.isHidden = n == 0
        deckRoot.alpha = s.winner == nil ? 1 : 0.6
        // Nothing playable: the prompt line says it; the deck itself lights up with a "Draw" / "Take 8" tag.
        deckCaption.isHidden = true
        let stuck = mustDraw(s)
        if stuck { setDrawTag(s.stack > 0 ? "Take \(s.stack)" : "Draw") }
        setDeckAlive(stuck, animated: animated)
    }

    /// Nothing playable: the table dims around the deck, the deck lifts with a pulsing glow and a bobbing pointer.
    private func setDeckAlive(_ on: Bool, animated: Bool) {
        guard on != deckAlive, let L = layout else { return }
        deckAlive = on
        deckRoot.zPosition = on ? 260 : 0
        for n in [deckLift, deckGlow, deckRipple, deckPointer, spot] as [SKNode] { n.removeAllActions() }
        let rest = pointerRestY(L)
        deckPointer.position.y = rest
        if on {
            spot.run(.fadeIn(withDuration: animated ? 0.35 : 0))
            deckGlow.run(.fadeAlpha(to: 1, duration: animated ? 0.3 : 0))
            deckPointer.run(.fadeIn(withDuration: animated ? 0.3 : 0))
            if reduceMotion {
                deckLift.position = CGPoint(x: 0, y: 4)
            } else {
                deckLift.run(.group([Motion.springMove(to: CGPoint(x: 0, y: 5), duration: 0.5),
                                     Motion.springScale(to: 1.05, duration: 0.5)]))
                deckGlow.run(.sequence([.wait(forDuration: 0.3), .repeatForever(.sequence([
                    .fadeAlpha(to: 0.55, duration: 0.7), .fadeAlpha(to: 1, duration: 0.7)]))]))
                let ripple = SKAction.group([.scale(to: 1.16, duration: 1.1), .sequence([.fadeAlpha(to: 0.9, duration: 0.08),
                                                                                       .fadeOut(withDuration: 1.02)])])
                ripple.timingMode = .easeOut
                deckRipple.run(.sequence([.wait(forDuration: 0.35), .repeatForever(.sequence([
                    .scale(to: 1, duration: 0), ripple, .wait(forDuration: 0.3)]))]))
                let beat = SKAction.sequence([.scale(to: 1.08, duration: 0.45), .scale(to: 1, duration: 0.45)])
                beat.timingMode = .easeInEaseOut
                deckPointer.run(.sequence([.wait(forDuration: 0.3), .repeatForever(beat)]))
            }
        } else {
            spot.run(.fadeOut(withDuration: animated ? 0.25 : 0))
            deckGlow.run(.fadeOut(withDuration: animated ? 0.2 : 0))
            deckRipple.run(.fadeOut(withDuration: animated ? 0.15 : 0))
            deckPointer.run(.fadeOut(withDuration: animated ? 0.2 : 0))
            deckLift.run(.group([.move(to: .zero, duration: animated ? 0.2 : 0), .scale(to: 1, duration: animated ? 0.2 : 0)]))
        }
    }

    private func renderPile(_ s: PileUpState) {
        guard let L = layout else { return }
        let shown = Array(s.discard.suffix(4))
        if let top = shown.last, PileUpCards.all[top].isWild, s.pick == nil { wildColors[top] = s.color }
        for (id, node) in pileNodes where !shown.contains(id) {
            node.removeFromParent()
            pileNodes[id] = nil
        }
        for (j, id) in shown.enumerated() {
            let depth = shown.count - 1 - j
            let pose = PileUpLook.pilePose(id, depth: depth)
            let node: PileUpCardNode
            if let n = pileNodes[id] { node = n } else {
                node = PileUpCardNode(face: nil, width: L.pileW)
                node.cardID = id
                pileNodes[id] = node
            }
            if node.parent !== centerLayer {
                if node.parent == nil { centerLayer.addChild(node) } else { node.move(toParent: centerLayer) }
            }
            node.removeAction(forKey: "move")
            node.position = CGPoint(x: L.discard.x + pose.dx, y: L.discard.y + pose.dy)
            node.zRotation = pose.rot
            node.setScale(1)
            node.zPosition = 20 + CGFloat(j) * 10
            let face = pileFace(id, top: depth == 0, in: s)
            if id != fillingCard, node.face != face || !node.isFaceUp { node.show(face) }
            node.setDimmed(false, animated: false)
            node.setLifted(false, animated: false)
            node.setGreyed(false, animated: false)
            node.setBobbing(false)
        }
    }

    /// The current-color chip (after a wild) and the pending stack tower (one chip per 2 cards, max 10, "+12").
    private func renderChips(_ s: PileUpState, animated: Bool) {
        guard let L = layout else { return }
        let p = PileUpArt.pal
        let t = PileUpArt.chipThickness(L.chipD)
        let motion = animated && !reduceMotion
        let topKind = s.discard.last.flatMap { PileUpCards.card($0)?.kind }
        let c = s.winner == nil && s.pick == nil && (topKind == .wild || topKind == .wildDraw) ? s.color : -1
        if c != shownChipColor {
            let was = shownChipColor
            shownChipColor = c
            colorChip.removeAllActions()
            if c >= 0 {
                let tex = PileUpArt.chip(PileUpArt.color(c), diameter: L.chipD, glyph: c)
                colorChip.texture = tex
                colorChip.size = tex.size()
                let rest = CGPoint(x: L.colorChip.x, y: L.colorChip.y - t / 2)
                colorChip.isHidden = false
                if motion {
                    colorChip.position = CGPoint(x: rest.x, y: rest.y + L.chipD * 1.2)
                    colorChip.alpha = was >= 0 ? 1 : 0
                    colorChip.setScale(1.15)
                    let fall = SKAction.move(to: rest, duration: 0.22)
                    fall.timingMode = .easeIn
                    colorChip.run(.group([.fadeIn(withDuration: 0.1), .scale(to: 1, duration: 0.22),
                                          .sequence([fall, .moveBy(x: 0, y: 3, duration: 0.07), .moveBy(x: 0, y: -3, duration: 0.09)])]))
                } else {
                    colorChip.position = rest
                    colorChip.alpha = 1
                    colorChip.setScale(1)
                }
            } else if motion && !colorChip.isHidden {
                colorChip.run(.sequence([.fadeOut(withDuration: 0.2), .hide()]))
            } else {
                colorChip.isHidden = true
            }
        }
        // Stack tower: new chips drop onto it one after another with a small bounce.
        let want = s.stack > 0 && s.winner == nil ? min(10, max(1, (s.stack + 1) / 2)) : 0
        if want < stackChips.count {
            for chip in stackChips[want...] {
                if motion { chip.run(.sequence([.fadeOut(withDuration: 0.2), .removeFromParent()])) } else { chip.removeFromParent() }
            }
            stackChips.removeLast(stackChips.count - want)
        }
        let grew = want > stackChips.count || s.stack > shownStack
        var k = 0
        while stackChips.count < want {
            let i = stackChips.count
            let chip = SKSpriteNode(texture: PileUpArt.chip(p.stack, diameter: L.chipD, shadow: i == 0))
            chip.size = PileUpArt.chipTextureSize(L.chipD)
            let rest = CGPoint(x: L.stackBase.x, y: L.stackBase.y + CGFloat(i) * t - t / 2)
            chip.zPosition = 80 + CGFloat(i)
            centerLayer.addChild(chip)
            stackChips.append(chip)
            if motion {
                chip.position = CGPoint(x: rest.x, y: rest.y + L.chipD * 1.4)
                chip.alpha = 0
                let fall = SKAction.move(to: rest, duration: 0.18)
                fall.timingMode = .easeIn
                chip.run(.sequence([.wait(forDuration: 0.07 * Double(k)), .group([.fadeIn(withDuration: 0.08), fall]),
                                    .moveBy(x: 0, y: 2.5, duration: 0.06), .moveBy(x: 0, y: -2.5, duration: 0.08)]))
                k += 1
            } else {
                chip.position = rest
            }
        }
        stackLabel.isHidden = want == 0
        stackShadow.isHidden = want == 0
        if want > 0 {
            let text = "+\(s.stack)"
            let font = UIFont.systemFont(ofSize: max(14, L.chipD * 0.46), weight: .heavy)
            stackLabel.attributedText = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: UIColor.white])
            stackShadow.attributedText = NSAttributedString(string: text, attributes: [
                .font: font, .foregroundColor: UIColor(white: 0, alpha: 0.5)])
            stackLabel.position = CGPoint(x: L.stackBase.x, y: L.stackBase.y - L.chipD / 2 - t - 9)
            stackShadow.position = CGPoint(x: stackLabel.position.x, y: stackLabel.position.y - 1.5)
            if grew && motion && shownStack > 0 {
                for l in [stackLabel, stackShadow] {
                    l.removeAllActions()
                    l.setScale(1.3)
                    l.run(Motion.springScale(to: 1, duration: 0.45))
                }
            }
        }
        shownStack = s.stack
    }

    // MARK: Turn (arrow + my side)

    private func renderTurn(_ s: PileUpState, animated: Bool) {
        guard let L = layout else { return }
        let mine = isMyTurn(s)
        // My side lights up (and breathes slowly) while it's my move.
        if mine != meLit {
            meLit = mine
            meGlow.removeAction(forKey: "fade")
            let a: CGFloat = mine ? (Theme.isDay ? 0.75 : 0.9) : 0
            var steps: [SKAction] = [.fadeAlpha(to: a, duration: animated ? 0.35 : 0)]
            if mine && !reduceMotion {
                steps.append(.repeatForever(.sequence([.fadeAlpha(to: a * 0.62, duration: 1.8), .fadeAlpha(to: a, duration: 1.8)])))
            }
            meGlow.run(.sequence(steps), withKey: "fade")
        }
        if mine != handLifted {
            handLifted = mine
            handLayer.removeAction(forKey: "lift")
            let y: CGFloat = mine ? 5 : 0
            if animated && !reduceMotion { handLayer.run(Motion.springMove(to: CGPoint(x: 0, y: y), duration: 0.45), withKey: "lift") } else {
                handLayer.position = CGPoint(x: 0, y: y)
            }
        }
        // Dumping on my turn: the Done capsule sits where the arrow rests, and the move is plainly mine.
        let hideArrow = mine && s.dump != nil
        if hideArrow != arrowHidden {
            arrowHidden = hideArrow
            arrowLayer.removeAction(forKey: "show")
            let a: CGFloat = hideArrow ? 0 : 1
            if animated { arrowLayer.run(.fadeAlpha(to: a, duration: 0.25), withKey: "show") } else { arrowLayer.alpha = a }
        }
        guard s.winner == nil else {
            if arrowNode.alpha > 0 { arrowNode.removeAllActions(); arrowNode.run(.fadeOut(withDuration: 0.3)) }
            shownTurn = nil
            return
        }
        let sign: CGFloat = s.direction >= 0 ? -1 : 1
        let target = L.trackAngle(s.turn, me: localSeat)
        let hook = s.turn == localSeat ? meHook : seatHook
        // On MY turn the arrow sweeps down to my side, then fades away (its resting tip would sit under my cards; my
        // side's glow + "Your turn" say it). On someone else's turn it rests pointing at them.
        let restAlpha: CGFloat = s.turn == localSeat ? 0 : Self.arrowRestAlpha
        let passedBack = s.log.contains { $0.kind == .skipped || $0.kind == .reversed }
        let newAction = s.actions != shownTurnActions
        let changed = shownTurn != s.turn || (newAction && passedBack)
        if let from = shownTurn, changed, newAction, animated, !reduceMotion {
            sweepArrow(from: L.trackAngle(from, me: localSeat), to: target, sign: sign, fullLoop: from == s.turn, hook: hook,
                       restAlpha: restAlpha)
        } else if shownTurn == nil || changed {
            arrowNode.removeAllActions()
            setArrow(head: target, tail: target - sign * Self.arrowRest, hook: hook)
            if shownTurn == nil && animated && !reduceMotion {
                arrowNode.alpha = 0
                arrowNode.run(.fadeAlpha(to: restAlpha, duration: 0.3))
            } else {
                arrowNode.alpha = restAlpha
            }
        }
        shownTurn = s.turn
        shownTurnActions = s.actions
    }

    /// Resting arrow: how far back along the track its tail reaches (radians) and how bright it stays.
    static let arrowRest: CGFloat = 0.75
    static let arrowRestAlpha: CGFloat = 0.85

    /// The resting arrow bends toward the player: down at my cards, up / out at an opponent's fan.
    var meHook: CGFloat { 22 }
    var seatHook: CGFloat { 13 }

    func setArrow(head: CGFloat, tail: CGFloat, hook: CGFloat = 0) {
        guard let L = layout else { return }
        let w: CGFloat = L.area.width < 380 ? 7 : 8
        let path = L.arrowPath(tail: tail, head: head, width: w, hook: hook)
        arrowCore.path = path
        arrowHalo.path = path
    }

    /// The light arrow travels along the track from the previous seat to the next (through skipped seats, the other
    /// way after a Reverse, a full loop when the turn comes back), then rests pointing at the seat and dims.
    func sweepArrow(from a: CGFloat, to b: CGFloat, sign: CGFloat, fullLoop: Bool, hook: CGFloat = 0,
                    restAlpha: CGFloat = PileUpStage.arrowRestAlpha) {
        arrowNode.removeAllActions()
        var delta = (sign * (b - a)).truncatingRemainder(dividingBy: 2 * .pi)
        if delta < 0 { delta += 2 * .pi }
        if delta < 0.05 { delta = fullLoop ? 2 * .pi : 0 }
        // At rest the arrow still reads "from the last player to this one" (up to `arrowRest` of the way back).
        let rest: CGFloat = max(0.5, min(Self.arrowRest, delta))
        let end = a + sign * delta
        guard delta > 0 else { setArrow(head: end, tail: end - sign * rest, hook: hook); arrowNode.alpha = restAlpha; return }
        let dur = 0.42 + 0.15 * Double(delta)
        arrowNode.alpha = 1
        let sweep = SKAction.customAction(withDuration: dur) { [weak self] _, elapsed in
            let u = min(1, CGFloat(elapsed) / CGFloat(dur))
            let e = u < 0.5 ? 2 * u * u : 1 - pow(-2 * u + 2, 2) / 2
            let head = a + sign * delta * e
            let len = max(0.12, min(rest + 0.4 * sin(.pi * u), delta * e + 0.12))
            let k = max(0, (u - 0.7) / 0.3)
            self?.setArrow(head: head, tail: head - sign * len, hook: hook * k * k * (3 - 2 * k))
        }
        arrowNode.run(.sequence([sweep, .run { [weak self] in self?.setArrow(head: end, tail: end - sign * rest, hook: hook) },
                                 .wait(forDuration: restAlpha == 0 ? 0.6 : 1.5), .fadeAlpha(to: restAlpha, duration: 0.6)]))
    }

    // MARK: Hand

    /// Lays out my hand in rows. `incomingFromDeck` cards are created at the deck (face down) and fly into their slots.
    func renderHand(_ s: PileUpState, animated: Bool, incomingFromDeck: Set<Int>, stagger: TimeInterval = 0.07) {
        guard let L = layout else { return }
        var ids: [Int] = []
        if let me = localSeat, me < s.seats, !s.removed[me], s.winner == nil { ids = PileUpLook.sorted(s.hands[me]) }
        let mine = isMyTurn(s)
        let slots = L.hand(ids.count, topLimit: mine && s.dump != nil ? L.doneY - 22 : nil)
        let stuck = mustDraw(s)
        let set = Set(ids)
        for (id, node) in handNodes where !set.contains(id) {
            node.removeFromParent()
            handNodes[id] = nil
        }
        var k = 0
        let lift: CGFloat = slots.rows > 1 ? 0.5 : 1
        for (i, id) in ids.enumerated() {
            let p = slots.points[i], r = slots.rotations[i], z = slots.z[i]
            let playable = mine && PileUpEngine.canPlay(PileUpCards.all[id], in: s)
            if let node = handNodes[id] {
                node.setLiftScale(lift, animated: animated)
                if animated { node.spring(to: p, rotation: r, scale: slots.scale, duration: 0.5) } else {
                    node.removeAction(forKey: "move")
                    node.position = p
                    node.zRotation = r
                    node.setScale(slots.scale)
                }
                node.zPosition = z
                node.setLifted(playable, animated: animated)
                node.setDimmed(mine && !playable && !stuck, animated: animated)
                node.setGreyed(stuck, animated: animated)
                node.setBobbing(playable, phase: CGFloat(i) * 0.9)
            } else {
                let incoming = incomingFromDeck.contains(id)
                let node = PileUpCardNode(face: PileUpLook.face(id), faceUp: !incoming, width: L.handW)
                node.cardID = id
                node.zPosition = z
                handLayer.addChild(node)
                handNodes[id] = node
                node.setLiftScale(lift, animated: false)
                node.setLifted(playable, animated: false)
                node.setDimmed(mine && !playable && !stuck, animated: false)
                node.setGreyed(stuck, animated: false)
                node.setBobbing(playable, phase: CGFloat(i) * 0.9)
                if incoming {
                    node.position = handLayer.convert(L.deck, from: self)
                    node.setScale(L.pileW / L.handW)
                    node.zPosition = 1400 + CGFloat(k) * 10
                    let delay = stagger * Double(min(k, 8))
                    k += 1
                    node.isHidden = true
                    let scale = slots.scale
                    node.run(.sequence([.wait(forDuration: delay), .unhide(), .run { [weak node] in
                        guard let node else { return }
                        node.fly(to: p, rotation: r, scale: scale, duration: 0.5)
                        node.flip(to: PileUpLook.face(id), duration: 0.34)
                    }, .wait(forDuration: 0.52), .run { [weak node] in node?.zPosition = z }]))
                } else {
                    node.position = p
                    node.zRotation = r
                    node.setScale(slots.scale)
                    if animated && !reduceMotion { node.alpha = 0; node.run(.fadeIn(withDuration: 0.2)) }
                }
            }
        }
        // Tap order: front-most first (lower rows are in front; within a row, later cards overlap earlier ones).
        handOrder = zip(ids, slots.z).sorted { $0.1 > $1.1 }.map(\.0)
        renderDone(s)
    }

    private func renderDone(_ s: PileUpState) {
        let show = isMyTurn(s) && s.dump != nil
        if show {
            let t = PileUpArt.doneCapsule(height: 34, title: "Done")
            doneButton.texture = t
            doneButton.size = t.size()
            if doneButton.isHidden { doneButton.alpha = 0; doneButton.run(Motion.popIn(duration: 0.4)) }
        }
        doneButton.isHidden = !show
    }

    func renderStatus(_ s: PileUpState) {
        let p = PileUpArt.pal
        var text: String
        var strong = false
        guard s.winner == nil else {
            statusLabel.isHidden = true
            statusShadow.isHidden = true
            return
        }
        statusLabel.isHidden = false
        statusShadow.isHidden = false
        let color = PileUpArt.colorNames[min(3, max(0, s.dump?.color ?? s.color))]
        if isMyTurn(s) {
            strong = true
            if mustDraw(s) {
                text = s.stack > 0 ? "Can't stack · tap the deck to take \(s.stack)" : "No match · tap the deck to draw"
            } else if let c = claim, !c.skipped.isEmpty, s.dump == nil, s.pick == nil {
                let who = PileUpStage.list(c.skipped.map(name))
                text = s.stack > 0 ? "Your turn · stack +\(s.stackTop) or higher, or take \(s.stack)"
                                   : "Your turn · \(who) \(c.skipped.count == 1 ? "was" : "were") skipped"
            } else if s.dump != nil {
                text = "Dump \(color): tap your \(color) cards"
            } else if s.pick != nil {
                text = "Pick a color"
            } else if s.stack > 0 {
                text = s.stackTop >= 8 ? "Stack a +8 or take \(s.stack)" : "Stack +\(s.stackTop) or higher, or take \(s.stack)"
            } else {
                text = "Your turn"
            }
        } else if let me = localSeat, me < s.seats, s.removed[me] {
            text = "You were removed · watching"
        } else if s.turn == localSeat {
            text = "Your turn"
        } else {
            let who = name(s.turn)
            if s.dump != nil { text = "\(who) is dumping \(color)" }
            else if s.pick != nil { text = "\(who) is picking a color" }
            else if s.stack > 0 { text = "\(who)'s turn · stack \(s.stack)" }
            else { text = "\(who)'s turn" }
        }
        let size: CGFloat = (layout?.area.width ?? 375) < 360 ? 13 : 14
        let font = UIFont.systemFont(ofSize: size, weight: strong ? .bold : .semibold)
        statusLabel.attributedText = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: strong ? PileUpArt.beamText : p.textDim])
        statusShadow.attributedText = NSAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: UIColor(white: 0, alpha: 0.45)])
        statusLabel.setScale(1)
        let maxW = (layout?.area.width ?? 375) - 24
        let sc = statusLabel.frame.width > maxW ? maxW / statusLabel.frame.width : 1
        statusLabel.setScale(sc)
        statusShadow.setScale(sc)
    }

    static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    // MARK: Timers (liveTurnChanged)

    override func liveTurnChanged(seat: Seat?, deadline: Date?) {
        turnSeat = seat
        self.deadline = deadline
        updateTimers()
    }

    override func liveClaimChanged(_ claim: LiveClaimInfo?) {
        self.claim = claim
        if let s = shownState { render(s, animated: true) }
    }

    override func liveToast(_ text: String) { enqueueToast(text) }

    override func animate(_ move: PileUpAction, by seat: Seat, from before: PileUpState, to after: PileUpState,
                          isReplay: Bool, completion: @escaping () -> Void) {
        playMove(move, by: seat, from: before, to: after, completion: completion)
    }

    override func update(_ currentTime: TimeInterval) { updateTimers() }

    /// Which seat's ring (or my bar) shows, and how full (nil = no countdown): the seat to act in the DISPLAYED
    /// state, counting down only when the live deadline is that seat's. During a replay (or right after a move
    /// lands) the host's `liveTurnChanged` still describes the previous seat, whose ring would otherwise linger on
    /// the wrong plate (or show my bar on someone else's turn).
    static func timerTarget(_ s: PileUpState, liveSeat: Seat?, deadline: Date?, now: Date = Date()) -> (seat: Seat?, fraction: CGFloat?) {
        guard s.winner == nil else { return (nil, nil) }
        guard let d = deadline, liveSeat == s.turn else { return (s.turn, nil) }
        let total = Double(PileUpGame.descriptor.live?.turnSeconds ?? 25)
        return (s.turn, CGFloat(max(0, min(1, d.timeIntervalSince(now) / total))))
    }

    func updateTimers() {
        guard let s = displayed else { return }
        let (seat, live) = Self.timerTarget(s, liveSeat: turnSeat, deadline: deadline)
        #if DEBUG
        let fraction: CGFloat? = demo != nil && live == nil ? 0.62 : live
        #else
        let fraction = live
        #endif
        if timerSeat != seat, let old = timerSeat { chips[old]?.setTimer(nil) }
        timerSeat = seat
        let mineBar = seat != nil && seat == localSeat && fraction != nil && !dealing
        if let seat, let chip = chips[seat] { chip.setTimer(fraction) }
        timerTrack.isHidden = !mineBar
        timerFill.isHidden = !mineBar
        if mineBar, let f = fraction {
            timerFill.path = PileUpArt.timerBar(width: timerWidth, height: 3, fraction: f)
            timerFill.fillColor = PileUpArt.timerColor(f)
        }
    }

    // MARK: Touches (taps only)

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchStart = touches.first?.location(in: self)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { touchStart = nil }
        guard let t = touches.first else { return }
        let p = t.location(in: self)
        if let start = touchStart, hypot(p.x - start.x, p.y - start.y) > 14 { return }
        tap(p)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touchStart = nil }

    private func tap(_ p: CGPoint) {
        guard let s = shownState, let L = layout else { return }
        if picker != nil { pickerTap(p); return }
        guard isMyTurn(s), demo == nil else { return }
        if !doneButton.isHidden, doneButton.frame.insetBy(dx: -6, dy: -6).contains(p) {
            hapticSelection()
            playSound(.tap)
            submit(.dumpDone)
            return
        }
        let deckRect = CGRect(x: L.deck.x - L.pileW / 2 - 10, y: L.deck.y - L.pileH / 2 - 22,
                              width: L.pileW + 20, height: L.pileH + 36)
        // Nothing playable: the whole deck area (its Draw button included) draws, ahead of the greyed hand.
        if deckAlive, deckRect.insetBy(dx: 0, dy: -L.pileH * 0.2).contains(p), s.dump == nil, s.pick == nil {
            haptic()
            submit(.draw)
            return
        }
        let hp = handLayer.convert(p, from: self)
        for id in handOrder {
            guard let node = handNodes[id], node.hit(hp) else { continue }
            tapCard(id, node: node, s: s)
            return
        }
        if deckRect.contains(p), s.dump == nil, s.pick == nil {
            haptic()
            submit(.draw)
        }
    }

    private func tapCard(_ id: Int, node: PileUpCardNode, s: PileUpState) {
        let card = PileUpCards.all[id]
        guard PileUpEngine.canPlay(card, in: s) else {
            hapticNotify(.warning)
            playSound(.wrong, volume: 0.45)
            if !reduceMotion {
                node.body.run(.sequence([.moveBy(x: -5, y: 0, duration: 0.05), .moveBy(x: 10, y: 0, duration: 0.08),
                                         .moveBy(x: -5, y: 0, duration: 0.05)]))
            }
            if deckAlive, let top = deckTop { top.pulse(0.06) }
            return
        }
        if card.isWild && s.dump == nil {
            hapticSelection()
            playSound(.select)
            openPicker(card: id, cancellable: true, s: s)
            return
        }
        haptic()
        submit(.play(id))
    }
}
