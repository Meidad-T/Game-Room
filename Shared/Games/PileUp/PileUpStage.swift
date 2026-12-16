import UIKit
import SpriteKit

/// The Pile Up table (docs/specs/PILE_UP.md "Art & UI"): opponents on the top arc, the draw + discard piles in the
/// middle (current-color ring, direction arrows, pending stack badge), my hand as a fan at the bottom. Everything is
/// a tap (no drags on the table), so Messages' resize gesture never fights the game; only a wide hand scrolls
/// sideways. The same `animate` runs for my moves, live moves from others, replays and timeout entries.
final class PileUpStage: GameStage<PileUpRules> {
    override var hidesHUD: Bool { true }
    override var drawsLiveToasts: Bool { true }

    // Layers (scene coordinates; none of them is transformed except the hand's scroll offset).
    let tableBG = SKSpriteNode()
    let centerLayer = SKNode()
    let seatLayer = SKNode()
    let handLayer = SKNode()
    let flyLayer = SKNode()
    let uiLayer = SKNode()

    var layout: PileUpTableLayout?
    private var layoutKey = ""
    var chips: [Seat: PileUpSeatChip] = [:]
    var handNodes: [Int: PileUpCardNode] = [:]
    var handOrder: [Int] = []
    var pileNodes: [Int: PileUpCardNode] = [:]
    var deckNodes: [PileUpCardNode] = []
    let colorRing = SKSpriteNode()
    let arrowsHolder = SKNode()
    let arrows = SKSpriteNode()
    let stackBadge = SKSpriteNode()
    let deckHint = SKSpriteNode()
    let statusLabel = SKLabelNode()
    let timerTrack = SKShapeNode()
    let timerFill = SKShapeNode()
    let doneButton = SKSpriteNode()
    /// Colors chosen for wilds that are now under the top card (display memory only).
    var wildColors: [Int: Int] = [:]
    private var avatarCache: [String: SKTexture] = [:]
    private var shownColor = -1
    private var shownStack = 0
    private var shownDirection = 0
    private var timerSeat: Seat?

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
    // Hand scrolling
    var handScroll: CGFloat = 0
    private var handWasMine = false
    var scrollMax: CGFloat = 0
    private var touchStart: CGPoint?
    private var scrolling = false
    private var scrollStart: CGFloat = 0
    var animating = false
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

    override func setUp() {
        backgroundColor = PileUpArt.pal.room
        tableBG.anchorPoint = .zero
        tableBG.zPosition = -10
        // The host sets `ignoresSiblingOrder`: every node has an explicit z. Cards step by 10 (their insides use -1...3).
        let layers: [(SKNode, CGFloat)] = [(tableBG, -10), (centerLayer, 0), (seatLayer, 200), (handLayer, 300),
                                           (flyLayer, 2000), (uiLayer, 3000)]
        for (n, z) in layers { n.zPosition = z; addChild(n) }
        arrowsHolder.addChild(arrows)
        arrowsHolder.zPosition = -2
        colorRing.zPosition = -1
        stackBadge.zPosition = 100
        deckHint.zPosition = 100
        for n in [arrowsHolder, colorRing, stackBadge, deckHint] as [SKNode] { centerLayer.addChild(n) }
        statusLabel.fontName = Theme.skFontName(.semibold)
        statusLabel.verticalAlignmentMode = .center
        statusLabel.zPosition = 1
        timerTrack.lineWidth = 0
        timerFill.lineWidth = 0
        timerFill.zPosition = 1
        doneButton.zPosition = 2
        doneButton.name = "done"
        for n in [statusLabel, timerTrack, timerFill, doneButton] as [SKNode] { uiLayer.addChild(n) }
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
        guard let me = localSeat, isInputEnabled, !animating, s.winner == nil else { return false }
        return s.turn == me && me < s.seats && !s.removed[me]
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
        backgroundColor = PileUpArt.pal.room
        tableBG.texture = PileUpArt.table(size: size, felt: L.felt)
        tableBG.size = size
        avatarCache = [:]
        chips.values.forEach { $0.removeFromParent() }
        chips = [:]
        for seat in L.others {
            let chip = PileUpSeatChip(seat: seat, diameter: L.chipD)
            chip.position = L.seatPoints[seat] ?? .zero
            seatLayer.addChild(chip)
            chips[seat] = chip
        }
        timerSeat = nil
        handNodes.values.forEach { $0.removeFromParent() }
        handNodes = [:]
        pileNodes.values.forEach { $0.removeFromParent() }
        pileNodes = [:]
        deckNodes.forEach { $0.removeFromParent() }
        deckNodes = (0..<3).map { i in
            let n = PileUpCardNode(face: nil, faceUp: false, width: L.pileW)
            n.position = CGPoint(x: L.deck.x - CGFloat(i) * 1.5, y: L.deck.y + CGFloat(i) * 2.5)
            n.zPosition = CGFloat(i) * 10
            n.name = "deck"
            centerLayer.addChild(n)
            return n
        }
        // Direction arrows: a flat ellipse around both piles, slowly turning in play direction.
        let r = L.arrowsR
        arrows.texture = PileUpArt.directionArrows(radius: r, lineWidth: 3.5)
        arrows.size = arrows.texture?.size() ?? .zero
        arrowsHolder.position = L.center
        arrowsHolder.yScale = L.arrowsRY / r
        shownDirection = 0
        shownColor = -1
        shownStack = 0
        statusLabel.position = CGPoint(x: L.area.midX, y: L.statusY)
        let bw = min(220, L.area.width * 0.5)
        timerTrack.path = PileUpArt.timerBar(width: bw, height: 5, fraction: 1)
        timerTrack.fillColor = PileUpArt.pal.textDim.withAlphaComponent(0.16)
        timerTrack.position = CGPoint(x: L.area.midX, y: L.timerY)
        timerFill.position = timerTrack.position
        doneButton.position = CGPoint(x: L.area.midX, y: L.doneY)
        closePicker()
        banner?.removeFromParent()
        banner = nil
        bannerKey = ""
    }

    // MARK: Render (jump to a state; `animated` springs the hand and pops badges)

    func render(_ state: PileUpState, animated: Bool) {
        guard isSetUp, size.width > 10 else { return }
        var s = state
        #if DEBUG
        if let d = demo, let crafted = demoState(d, seats: state.seats) { s = crafted }
        #endif
        displayed = s
        ensureLayout(s)
        renderSeats(s, animated: animated)
        renderDeck(s)
        renderPile(s)
        renderMarks(s, animated: animated)
        renderHand(s, animated: animated, incomingFromDeck: [])
        renderStatus(s)
        renderBanner(s, animated: animated)
        if isMyTurn(s), s.pick != nil, picker == nil { openPicker(card: nil, cancellable: false, s: s) }
        if picker != nil, !isMyTurn(s) { closePicker() }
        updateTimers()
        #if DEBUG
        if let d = demo { applyDemoExtras(d, s) }
        #endif
    }

    private func renderSeats(_ s: PileUpState, animated: Bool) {
        guard let L = layout else { return }
        for (seat, chip) in chips where seat < s.seats {
            chip.update(name: name(seat), maxNameWidth: max(36, L.chipSpacing - 6), avatar: avatarTexture(seat, L.chipD * 0.84),
                        color: color(for: seat), cards: s.hands[seat].count, strikes: s.strikes[seat], removed: s.removed[seat],
                        isTurn: s.winner == nil && s.turn == seat, isWinner: s.winner == seat, animated: animated)
        }
    }

    private func renderDeck(_ s: PileUpState) {
        guard let L = layout else { return }
        let n = s.draw.count
        for (i, node) in deckNodes.enumerated() {
            node.isHidden = n <= i
            node.alpha = s.winner == nil ? 1 : 0.6
        }
        let mine = isMyTurn(s) && s.dump == nil && s.pick == nil
        if mine {
            let title = s.stack > 0 ? "Take \(s.stack)" : "Draw"
            let t = PileUpArt.pill(title, height: 24, fill: s.stack > 0 ? PileUpArt.pal.stack : PileUpArt.pal.pillFill,
                                   textColor: s.stack > 0 ? .white : PileUpArt.pal.pillText, weight: .bold, key: "deckhint")
            deckHint.texture = t
            deckHint.size = t.size()
            deckHint.position = CGPoint(x: L.deck.x, y: L.deck.y - L.pileH / 2 + 2)
            if deckHint.isHidden || deckHint.alpha < 1 { deckHint.alpha = 0; deckHint.run(Motion.popIn(duration: 0.4)) }
            deckHint.isHidden = false
        } else {
            deckHint.isHidden = true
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
            node.zPosition = 40 + CGFloat(j) * 10
            let face = pileFace(id, top: depth == 0, in: s)
            if id != fillingCard, node.face != face || !node.isFaceUp { node.show(face) }
            node.setDimmed(false, animated: false)
            node.setLifted(false, animated: false)
        }
    }

    private func renderMarks(_ s: PileUpState, animated: Bool) {
        guard let L = layout else { return }
        // Current color ring.
        if s.color != shownColor {
            colorRing.texture = PileUpArt.colorRing(s.color, radius: L.ringRadius, lineWidth: 3)
            colorRing.size = colorRing.texture?.size() ?? .zero
            if animated && shownColor >= 0 && !UIAccessibility.isReduceMotionEnabled {
                colorRing.setScale(0.8)
                colorRing.run(Motion.springScale(to: 1, duration: 0.5))
            }
            shownColor = s.color
        }
        colorRing.position = L.discard
        colorRing.alpha = s.winner == nil ? 1 : 0.4
        // Direction arrows.
        if s.direction != shownDirection {
            let wasSet = shownDirection != 0
            shownDirection = s.direction
            let target: CGFloat = s.direction >= 0 ? 1 : -1
            arrows.removeAction(forKey: "spin")
            if animated && wasSet && !UIAccessibility.isReduceMotionEnabled {
                arrows.run(.sequence([.scaleX(to: 0, duration: 0.14), .scaleX(to: target, duration: 0.0),
                                      .group([Motion.springScale(to: 1, duration: 0.5)]),
                                      .rotate(byAngle: -target * .pi * 0.5, duration: 0.5)]))
                arrows.xScale = target
            } else {
                arrows.xScale = target
            }
            if !UIAccessibility.isReduceMotionEnabled {
                arrows.run(.repeatForever(.rotate(byAngle: -target * .pi * 2, duration: 48)), withKey: "spin")
            }
        }
        arrowsHolder.alpha = s.winner == nil ? 1 : 0.3
        // Pending stack badge on the discard's top-right corner.
        if s.stack > 0 {
            let t = PileUpArt.stackBadge(s.stack, height: 30)
            stackBadge.texture = t
            stackBadge.size = t.size()
            stackBadge.position = CGPoint(x: L.discard.x + L.pileW * 0.5, y: L.discard.y + L.pileH * 0.5)
            stackBadge.isHidden = false
            if animated && s.stack > shownStack {
                stackBadge.alpha = 0
                stackBadge.run(Motion.popIn(duration: 0.45))
            }
        } else {
            stackBadge.isHidden = true
        }
        shownStack = s.stack
    }

    /// Lays out my hand. `incomingFromDeck` cards are created at the deck (face down) and fly into their slots.
    func renderHand(_ s: PileUpState, animated: Bool, incomingFromDeck: Set<Int>, stagger: TimeInterval = 0.07) {
        guard let L = layout else { return }
        var ids: [Int] = []
        if let me = localSeat, me < s.seats, !s.removed[me], s.winner == nil { ids = PileUpLook.sorted(s.hands[me]) }
        let fan = L.fan(ids.count)
        scrollMax = fan.scrollMax
        handScroll = min(max(0, handScroll), scrollMax)
        handLayer.position = CGPoint(x: -handScroll, y: 0)
        let mine = isMyTurn(s)
        // A wide hand scrolls to the first playable card when my turn starts.
        if mine && !handWasMine && scrollMax > 0,
           let i = ids.firstIndex(where: { PileUpEngine.canPlay(PileUpCards.all[$0], in: s) }) {
            let x = fan.points[i].x - handScroll
            if x < L.area.minX + L.handW * 0.5 || x > L.area.maxX - L.handW * 0.5 {
                handScroll = min(max(0, fan.points[i].x - L.area.midX), scrollMax)
                if animated { handLayer.run(.moveTo(x: -handScroll, duration: 0.3)) } else { handLayer.position.x = -handScroll }
            }
        }
        handWasMine = mine
        let set = Set(ids)
        for (id, node) in handNodes where !set.contains(id) {
            node.removeFromParent()
            handNodes[id] = nil
        }
        var k = 0
        for (i, id) in ids.enumerated() {
            let p = fan.points[i], r = fan.rotations[i]
            let playable = mine && PileUpEngine.canPlay(PileUpCards.all[id], in: s)
            if let node = handNodes[id] {
                if animated { node.spring(to: p, rotation: r, scale: 1, duration: 0.5) } else {
                    node.removeAction(forKey: "move")
                    node.position = p
                    node.zRotation = r
                    node.setScale(1)
                }
                node.zPosition = CGFloat(i) * 10
                node.setLifted(playable, animated: animated)
                node.setDimmed(mine && !playable, animated: animated)
            } else {
                let incoming = incomingFromDeck.contains(id)
                let node = PileUpCardNode(face: PileUpLook.face(id), faceUp: !incoming, width: L.handW)
                node.cardID = id
                node.zPosition = CGFloat(i) * 10
                handLayer.addChild(node)
                handNodes[id] = node
                node.setLifted(playable, animated: false)
                node.setDimmed(mine && !playable, animated: false)
                if incoming {
                    let from = handLayer.convert(L.deck, from: self)
                    node.position = from
                    node.setScale(L.pileW / L.handW)
                    node.zPosition = 300 + CGFloat(k) * 10
                    let delay = stagger * Double(min(k, 8))
                    k += 1
                    node.isHidden = true
                    node.run(.sequence([.wait(forDuration: delay), .unhide(), .run { [weak node] in
                        guard let node else { return }
                        node.fly(to: p, rotation: r, scale: 1, duration: 0.5)
                        node.flip(to: PileUpLook.face(id), duration: 0.34)
                    }, .wait(forDuration: 0.52), .run { [weak node] in node?.zPosition = CGFloat(i) * 10 }]))
                } else {
                    node.position = p
                    node.zRotation = r
                    if animated && !UIAccessibility.isReduceMotionEnabled { node.alpha = 0; node.run(.fadeIn(withDuration: 0.2)) }
                }
            }
        }
        handOrder = ids
        renderDone(s)
    }

    private func renderDone(_ s: PileUpState) {
        let show = isMyTurn(s) && s.dump != nil
        if show {
            let t = PileUpArt.doneCapsule(height: 36, title: "Done")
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
        if s.winner != nil {
            statusLabel.isHidden = true
            return
        }
        statusLabel.isHidden = false
        let color = PileUpArt.colorNames[min(3, max(0, s.dump?.color ?? s.color))]
        if isMyTurn(s) {
            strong = true
            if let c = claim, !c.skipped.isEmpty, s.dump == nil, s.pick == nil {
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
        } else {
            let who = name(s.turn)
            if s.dump != nil { text = "\(who) is dumping \(color)" }
            else if s.pick != nil { text = "\(who) is picking a color" }
            else if s.stack > 0 { text = "\(who)'s turn · stack \(s.stack)" }
            else { text = "\(who)'s turn" }
        }
        let size: CGFloat = (layout?.area.width ?? 375) < 360 ? 13 : 14
        statusLabel.attributedText = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: strong ? .bold : .semibold),
            .foregroundColor: strong ? p.text : p.textDim])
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
    /// the wrong chip (or show my bar on someone else's turn).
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
        let mineBar = seat != nil && seat == localSeat && fraction != nil
        if let seat, let chip = chips[seat] { chip.setTimer(fraction) }
        timerTrack.isHidden = !mineBar
        timerFill.isHidden = !mineBar
        if mineBar, let f = fraction {
            let bw = min(220, (layout?.area.width ?? 375) * 0.5)
            timerFill.path = PileUpArt.timerBar(width: bw, height: 5, fraction: f)
            timerFill.fillColor = PileUpArt.timerColor(f)
        }
    }

    // MARK: Touches (taps only; a wide hand also scrolls sideways)

    override func allowsMessagesResize(at point: CGPoint) -> Bool {
        if scrollMax > 0, let L = layout, L.handZone.contains(point) { return false }
        return super.allowsMessagesResize(at: point)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first else { return }
        touchStart = t.location(in: self)
        scrolling = false
        scrollStart = handScroll
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = touches.first, let start = touchStart, let L = layout, scrollMax > 0, L.handZone.contains(start),
              picker == nil else { return }
        let dx = t.location(in: self).x - start.x
        if !scrolling && abs(dx) > 8 { scrolling = true }
        if scrolling {
            handScroll = min(max(0, scrollStart - dx), scrollMax)
            handLayer.position.x = -handScroll
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { touchStart = nil; scrolling = false }
        guard let t = touches.first, !scrolling else { return }
        let p = t.location(in: self)
        if let start = touchStart, hypot(p.x - start.x, p.y - start.y) > 14 { return }
        tap(p)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchStart = nil
        scrolling = false
    }

    private func tap(_ p: CGPoint) {
        guard let s = shownState, let L = layout else { return }
        if picker != nil { pickerTap(p); return }
        guard isMyTurn(s), demo == nil else { return }
        if !doneButton.isHidden, doneButton.frame.insetBy(dx: -8, dy: -8).contains(p) {
            hapticSelection()
            submit(.dumpDone)
            return
        }
        let hp = handLayer.convert(p, from: self)
        for id in handOrder.reversed() {
            guard let node = handNodes[id], node.hit(hp) else { continue }
            tapCard(id, node: node, s: s)
            return
        }
        let deckRect = CGRect(x: L.deck.x - L.pileW / 2 - 8, y: L.deck.y - L.pileH / 2 - 14,
                              width: L.pileW + 16, height: L.pileH + 24)
        if deckRect.contains(p), s.dump == nil, s.pick == nil {
            haptic()
            submit(.draw)
        }
    }

    private func tapCard(_ id: Int, node: PileUpCardNode, s: PileUpState) {
        let card = PileUpCards.all[id]
        guard PileUpEngine.canPlay(card, in: s) else {
            hapticNotify(.warning)
            if !UIAccessibility.isReduceMotionEnabled {
                node.body.run(.sequence([.moveBy(x: -5, y: 0, duration: 0.05), .moveBy(x: 10, y: 0, duration: 0.08),
                                         .moveBy(x: -5, y: 0, duration: 0.05)]))
            }
            return
        }
        if card.isWild && s.dump == nil {
            hapticSelection()
            openPicker(card: id, cancellable: true, s: s)
            return
        }
        haptic()
        submit(.play(id))
    }
}
