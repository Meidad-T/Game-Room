import SpriteKit

/// Darts stage: bar wall + spotlight, the board, a dart in hand you FLICK up to throw, darts that fly in from
/// the release point, thunk + wobble + shadow, popups, a turn card with darts left and the turn total.
///
/// Input: `FlickTracker` (release speed over the last 80 ms, fires early on a long flick, survives Messages
/// cancelling the touch). The flick becomes a raw `Move { sx, sy, ms }`; nothing is decided here.
/// Determinism: animate() re-runs `DartsRules.simulate` (the same function apply() uses) for the landing.
/// Everything else (drag follow, particles, wobble, shake) is cosmetic.
final class DartsStage: GameStage<DartsRules> {
    typealias R = DartsRules
    typealias P = DartsPhysics

    /// A flick may start anywhere in the lower part of the play area (fraction of its height).
    static let flickZone: CGFloat = 0.55
    /// Upward travel (fraction of the scene height) after which the throw fires before lift-off.
    static let autoRelease: CGFloat = 0.45
    /// The dart in hand follows the finger by this fraction of the drag, up to `followMax` × its height.
    static let followGain: CGFloat = 0.5
    static let followMax: CGFloat = 0.45

    // Scene graph.
    private let wall = SKSpriteNode()
    private let world = SKNode()            // board + darts (shaken on impact)
    private let board = SKSpriteNode()
    private let bedGlow = SKShapeNode()
    private let dartLayer = SKNode()
    private let fxLayer = SKNode()
    private let card = SKSpriteNode()
    private var cardDarts: [SKSpriteNode] = []
    private let cardCaption = SKLabelNode()
    private let cardTotal = SKLabelNode()
    private var cardSlots: [SKSpriteNode] = []
    private var cardSlotLabels: [SKLabelNode] = []
    private let outTag = SKSpriteNode()
    private let hint = SKLabelNode()
    /// The dart in hand: `hand` sits at the rest point (and does the reload rise), `handBody` carries the
    /// drag follow + tilt, its sprite's anchor is the tip.
    private let hand = SKNode()
    private let handBody = SKNode()
    private let handSprite = SKSpriteNode()
    private let handShadow = SKSpriteNode()

    /// Board center (scene points) and points per board unit.
    private var center = CGPoint.zero
    private var ppu: CGFloat = 0.15
    private var outer: CGFloat = 150
    private var dartSize = CGSize(width: 20, height: 50)
    private var cardSeat: Seat = -1

    // Dart in hand / flick state.
    private let flicks = FlickTracker()
    private var trackedTouch: UITouch?
    private var dragOrigin = CGPoint.zero
    private var restPoint = CGPoint.zero        // tip of the resting dart
    private var restScale: CGFloat = 1.5        // its size relative to a stuck dart
    private var handSeat: Seat = -1
    private var flickTop: CGFloat = 0           // touches must start below this y
    private var flying = false
    /// The move the local player just flicked and where the dart was when it left the hand (no pre-roll for it).
    private var liveMove: R.Move?
    private var liveRelease: HandPose?
    /// Completion of the move being animated (called exactly once, also if a relayout aborts the animation).
    private var pendingCompletion: (() -> Void)?

    /// Where the dart in hand is drawn: tip point (scene), rotation, scale relative to a stuck dart.
    private struct HandPose { var point: CGPoint; var rotation: CGFloat; var scale: CGFloat }

    #if DEBUG
    private let debugSlowmo = UserDefaults.standard.double(forKey: "dartsSlowmo")
    private let debugFrame = SKShapeNode()
    /// `-dartsArea 375x500`: lay out in a smaller rect (bottom-centered in playArea) to check small screens.
    private static let debugArea: CGSize? = {
        guard let spec = UserDefaults.standard.string(forKey: "dartsArea") else { return nil }
        let parts = spec.lowercased().split(separator: "x").compactMap { Double($0) }
        return parts.count == 2 ? CGSize(width: parts[0], height: parts[1]) : nil
    }()
    #endif

    /// Where the stage lays itself out (playArea; DEBUG can emulate a smaller screen).
    private var area: CGRect {
        #if DEBUG
        if let s = DartsStage.debugArea {
            let w = min(playArea.width, s.width), h = min(playArea.height, s.height)
            return CGRect(x: playArea.midX - w / 2, y: playArea.minY, width: w, height: h)
        }
        #endif
        return playArea
    }

    // MARK: Coordinates

    func scenePoint(_ b: Vec2) -> CGPoint { CGPoint(x: center.x + CGFloat(b.x) * ppu, y: center.y + CGFloat(b.y) * ppu) }
    func boardPoint(_ p: CGPoint) -> Vec2 { Vec2(Double((p.x - center.x) / ppu), Double((p.y - center.y) / ppu)) }

    /// A flick -> the raw move: its release velocity over the 80 ms window as a swipe vector in 1/1000 of the
    /// scene height (fair across phone sizes), rounded into the validated ranges.
    func move(for f: FlickTracker.Flick) -> R.Move {
        let h = max(1, size.height)
        let v = f.vector(over: Double(P.flickMs) / 1000)
        let w = P.clampSwipe(sx: Double(v.dx / h * 1000), sy: Double(v.dy / h * 1000), ms: P.flickMs)
        return R.Move(sx: w.sx, sy: w.sy, ms: w.ms)
    }

    // MARK: Textures

    private func dartTexture(_ seat: Seat) -> SKTexture {
        let col = color(for: seat)
        let s = CGSize(width: 40, height: 96)
        return GameArt.texture("darts-dart-dusk-\(seat)", size: s) { ctx, rect in DartsArt.drawDart(ctx, rect: rect, color: col) }
    }

    private var shadowTexture: SKTexture {
        GameArt.texture("darts-dart-shadow-dusk", size: CGSize(width: 40, height: 96), scale: 1) { ctx, rect in
            DartsArt.drawDartShadow(ctx, rect: rect)
        }
    }

    private var dotTexture: SKTexture {
        GameArt.texture("darts-dot-dusk", size: CGSize(width: 12, height: 12)) { ctx, rect in DartsArt.drawSoftDot(ctx, rect: rect) }
    }

    private var ringTexture: SKTexture {
        GameArt.texture("darts-ring-dusk", size: CGSize(width: 64, height: 64)) { ctx, rect in DartsArt.drawRing(ctx, rect: rect) }
    }

    // MARK: Type (SF Pro, docs/DESIGN.md §3)

    /// Plain attributed text.
    static func text(_ s: String, _ font: UIFont, _ color: UIColor, kern: CGFloat = 0) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color, .kern: kern])
    }

    /// Small uppercase tracked label (11–13 pt, +1.4 pt).
    static func smallCaps(_ s: String, size: CGFloat = 11, color: UIColor = UIColor(white: 1, alpha: 0.7)) -> NSAttributedString {
        text(s.uppercased(), Theme.pro(size, .semibold), color, kern: size * 0.13)
    }

    /// A hit's popup: "T20 · 60" (label tinted, points white), "Bull · 50", "25", "5", "Miss".
    static func hitText(_ hit: DartsHit, size: CGFloat) -> NSAttributedString {
        let tint = hitColor(hit)
        if hit.isMiss { return text("Miss", Theme.pro(size, .semibold), UIColor(white: 1, alpha: 0.6)) }
        let label = hit.isBull ? "Bull" : hit.label
        if hit.m < 2 || hit.isOuterBull { return text(label, Theme.digits(size, .bold), tint) }
        let s = NSMutableAttributedString(attributedString: text(label, Theme.digits(size, .bold), tint))
        s.append(text(" · \(hit.score)", Theme.digits(size, .semibold), UIColor(white: 1, alpha: 0.88)))
        return s
    }

    /// A cached popup texture (glass chip or bare text) and its size in points.
    private func popupTexture(_ text: NSAttributedString, fontSize: CGFloat, chip: Bool,
                              edge: UIColor = UIColor(white: 1, alpha: 0.14)) -> (SKTexture, CGSize) {
        let s = DartsArt.popupSize(text, fontSize: fontSize, chip: chip)
        var colors = ""
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { v, _, _ in
            if let c = v as? UIColor { colors += DartsStage.colorKey(c) + "/" }
        }
        let key = "darts-pop-dusk-\(text.string)-\(Int(fontSize))-\(chip)-\(colors)-\(DartsStage.colorKey(edge))"
        let t = GameArt.texture(key, size: s) { ctx, rect in
            DartsArt.drawPopup(ctx, rect: rect, text: text, fontSize: fontSize, chip: chip, edge: edge)
        }
        return (t, s)
    }

    /// Sets an SKLabelNode's SF Pro text (SKLabelNode has no kerning / monospaced digits without attributed text).
    private func set(_ label: SKLabelNode, _ s: NSAttributedString) {
        if label.attributedText?.isEqual(to: s) != true { label.attributedText = s }
    }

    // MARK: Lifecycle

    override func setUp() {
        backgroundColor = DartsArt.wallBottom
        wall.zPosition = -10
        addChild(wall)
        addChild(world)
        board.zPosition = 0
        world.addChild(board)
        bedGlow.zPosition = 1
        bedGlow.fillColor = Theme.Dusk.gold.withAlphaComponent(0.3)
        bedGlow.strokeColor = UIColor(white: 1, alpha: 0.7)
        bedGlow.lineWidth = 1
        bedGlow.glowWidth = 0
        bedGlow.isHidden = true
        world.addChild(bedGlow)
        dartLayer.zPosition = 5
        world.addChild(dartLayer)
        fxLayer.zPosition = 30
        addChild(fxLayer)

        // The dart in hand floats above the card (z 24 > card 20, hint 22).
        hand.zPosition = 24
        hand.isHidden = true
        addChild(hand)
        hand.addChild(handBody)
        handShadow.texture = shadowTexture
        handShadow.anchorPoint = CGPoint(x: 0.5, y: 1)
        handShadow.alpha = 0.35
        handShadow.zPosition = 0
        handBody.addChild(handShadow)
        handSprite.anchorPoint = CGPoint(x: 0.5, y: 1)      // tip
        handSprite.zPosition = 1
        handBody.addChild(handSprite)

        // Turn card: frosted glass, SF Pro labels (attributed: tracking + monospaced digits).
        card.zPosition = 20
        addChild(card)
        for _ in 0..<R.dartsPerTurn {
            let d = SKSpriteNode()
            d.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            d.zRotation = -0.35
            d.zPosition = 1          // the host ignores sibling order: children need explicit z
            card.addChild(d)
            cardDarts.append(d)
        }
        for l in [cardCaption, cardTotal] {
            l.horizontalAlignmentMode = .left
            l.verticalAlignmentMode = .center
            l.zPosition = 2
            card.addChild(l)
        }
        // Result slots, one per dart of the turn: "T20" "5" "–".
        for _ in 0..<R.dartsPerTurn {
            let slot = SKSpriteNode()
            slot.zPosition = 1
            card.addChild(slot)
            cardSlots.append(slot)
            let l = SKLabelNode()
            l.verticalAlignmentMode = .center
            l.horizontalAlignmentMode = .center
            l.zPosition = 1
            slot.addChild(l)
            cardSlotLabels.append(l)
        }
        outTag.zPosition = 21
        outTag.isHidden = true
        addChild(outTag)

        hint.verticalAlignmentMode = .center
        hint.zPosition = 22
        addChild(hint)

        #if DEBUG
        if DartsStage.debugArea != nil {
            debugFrame.strokeColor = UIColor(hex: 0x38B6FF)
            debugFrame.lineWidth = 1
            debugFrame.zPosition = 100
            addChild(debugFrame)
        }
        #endif
    }

    override func layoutStage() {
        cancelDrag()
        abortAnimation()
        let area = self.area
        let edgeFrac = CGFloat(P.boardEdge) / CGFloat(P.unitsPerRadius)
        // Radius of the number band. 0.445 w keeps the whole surround (1.075 x) on screen with a small margin.
        outer = min(area.width * 0.445, area.height * 0.33)
        let Rpt = outer / edgeFrac                                       // double ring radius in points
        ppu = Rpt / CGFloat(P.unitsPerRadius)
        center = CGPoint(x: area.midX, y: area.minY + area.height * 0.60)
        dartSize = CGSize(width: round(Rpt * 0.24), height: round(Rpt * 0.52))

        let sz = size, c = center, o = outer
        let top = area.maxY
        wall.texture = GameArt.texture("darts-wall-dusk-\(Int(sz.width))x\(Int(sz.height))-\(Int(c.x))-\(Int(c.y))-\(Int(o))-\(Int(top))",
                                       size: sz, scale: 2) { ctx, rect in
            DartsArt.drawWall(ctx, rect: rect, boardCenter: CGPoint(x: c.x, y: rect.height - c.y), edge: o,
                              areaTop: rect.height - top)
        }
        wall.size = size
        wall.position = CGPoint(x: size.width / 2, y: size.height / 2)

        let side = ceil(outer * 2.25)
        board.texture = GameArt.texture("darts-board-dusk-\(Int(Rpt))", size: CGSize(width: side, height: side)) { ctx, rect in
            DartsArt.drawBoard(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: Rpt)
        }
        board.size = CGSize(width: side, height: side)
        board.position = center

        // Bottom UI, kept between the play area's bottom and the board surround.
        let surroundBottom = center.y - outer * DartsArt.surroundScale
        let cardH: CGFloat = 62
        let cardW = min(area.width - 32, 320)
        let cardY = max(area.minY + 70, min(area.minY + 92, surroundBottom - cardH / 2 - 14))
        card.position = CGPoint(x: area.midX, y: cardY)
        card.size = CGSize(width: cardW, height: cardH)
        let dx: CGFloat = 22
        for (i, d) in cardDarts.enumerated() {
            d.size = CGSize(width: 16, height: 38)
            d.position = CGPoint(x: -cardW / 2 + 28 + CGFloat(i) * dx, y: -1)
        }
        let textX = -cardW / 2 + 28 + dx * CGFloat(R.dartsPerTurn) + 6
        cardCaption.position = CGPoint(x: textX, y: 13)
        cardTotal.position = CGPoint(x: textX - 1, y: -9)
        let slotW: CGFloat = 38, slotGap: CGFloat = 5
        for (i, slot) in cardSlots.enumerated() {
            let fromRight = CGFloat(R.dartsPerTurn - 1 - i)
            slot.size = CGSize(width: slotW, height: 24)
            slot.position = CGPoint(x: cardW / 2 - 14 - slotW / 2 - fromRight * (slotW + slotGap), y: -9)
        }
        captionWidth = cardW / 2 - 14 - textX
        hint.position = CGPoint(x: area.midX, y: max(area.minY + 12, cardY - cardH / 2 - 20))
        cardSeat = -1

        // The dart in hand stands on the card, tip up; as big as fits under the board (it may overlap the
        // surround on short screens — it's in front, near the camera).
        let cardTop = cardY + cardH / 2
        let room = surroundBottom + dartSize.height * 0.25 - (cardTop + 6)
        restScale = min(P.flightStartScale, max(1.15, room / dartSize.height))
        restPoint = CGPoint(x: area.midX, y: cardTop + 6 + dartSize.height * restScale)
        hand.removeAllActions()
        hand.alpha = 1
        hand.position = restPoint
        handSprite.size = CGSize(width: dartSize.width * restScale, height: dartSize.height * restScale)
        handShadow.size = handSprite.size
        handShadow.position = CGPoint(x: handSprite.size.width * 0.22, y: -handSprite.size.width * 0.12)
        handShadow.zRotation = 0.12
        flickTop = area.minY + area.height * DartsStage.flickZone
        flicks.autoReleaseDistance = size.height * DartsStage.autoRelease
        flicks.cancelledSpeedFloor = CGFloat(P.idealSpeed) * size.height
        #if DEBUG
        if DartsStage.debugArea != nil { debugFrame.path = CGPath(rect: area, transform: nil) }
        #endif
        if let s = shownState { show(s) }
    }

    // MARK: State

    override func show(_ state: R.State) {
        dartLayer.removeAllChildren()
        fxLayer.removeAllChildren()
        let b = R.boardDarts(state)
        for d in b.darts { dartLayer.addChild(makePin(seat: b.seat, dart: d)) }
        let seat = state.result == nil ? state.next : b.seat
        updateCard(seat: seat, darts: b.darts, busted: false, left: R.dartsLeft(state), state: state)
        if trackedTouch == nil && !flying { refreshHand(animated: false) }
        updateHint()
    }

    /// Width available for the card caption (set in layoutStage).
    private var captionWidth: CGFloat = 180

    /// Turn card: darts left (seat-colored), whose turn, the running turn total, one result slot per dart;
    /// a gold one-dart checkout tag above it.
    private func updateCard(seat: Seat, darts: [R.Dart], busted: Bool, left: Int, state: R.State) {
        if seat != cardSeat {
            cardSeat = seat
            let col = color(for: seat)
            let cs = card.size
            card.texture = GameArt.texture("darts-card-dusk-\(seat)-\(Int(cs.width))x\(Int(cs.height))", size: cs) { ctx, rect in
                DartsArt.drawGlass(ctx, rect: rect, radius: 20, edge: col.withAlphaComponent(0.32))
            }
            let tex = dartTexture(seat)
            for d in cardDarts { d.texture = tex }
        }
        let used = R.dartsPerTurn - left
        for (i, d) in cardDarts.enumerated() {
            d.removeAllActions()
            d.alpha = i < used ? 0.2 : 1
            d.setScale(1)
        }
        let name = seat < playerNames.count ? playerNames[seat] : "Player \(seat + 1)"
        let total = darts.reduce(0) { $0 + $1.score }
        let caption: (String) -> String
        let totalText: String, totalColor: UIColor
        if state.result != nil {
            caption = { R.isCheckout(state) ? "\($0) checked out" : "Final · \(R.maxRounds) rounds" }
            totalText = "\(total)"
            totalColor = Theme.Dusk.gold
        } else if busted {
            caption = { "\($0) · bust" }
            totalText = "Bust"
            totalColor = Theme.Dusk.rose
        } else {
            caption = { "\($0) · this turn" }
            totalText = "\(total)"
            totalColor = .white
        }
        set(cardTotal, DartsStage.text(totalText, busted ? Theme.pro(24, .bold) : Theme.digits(26, .bold), totalColor))
        setCaption(caption, name: name)
        // Slots: thrown darts, then the dart in hand (seat-colored edge), then empty.
        let col = color(for: seat)
        for (i, slot) in cardSlots.enumerated() {
            let label = cardSlotLabels[i]
            let active = state.result == nil && !busted && i == darts.count && left > 0
            slot.texture = slotTexture(edge: active ? col : nil)
            let str: String, c: UIColor
            if i < darts.count {
                let hit = darts[i].hit
                str = hit.label == "BULL" ? "Bull" : hit.label
                c = busted ? Theme.Dusk.rose.withAlphaComponent(0.85) : DartsStage.hitColor(hit)
            } else {
                str = "–"
                c = UIColor(white: 1, alpha: 0.28)
            }
            var fs: CGFloat = 14
            set(label, DartsStage.text(str, Theme.digits(fs, .semibold), c))
            while label.frame.width > slot.size.width - 6 && fs > 9 {
                fs -= 1
                set(label, DartsStage.text(str, Theme.digits(fs, .semibold), c))
            }
        }
        // One-dart checkout hint at the start of each dart.
        if state.result == nil, !busted, left > 0, let out = DartsStage.oneDartOut(state.remaining[seat]) {
            let s = NSMutableAttributedString(attributedString: DartsStage.smallCaps("Out", size: 10, color: UIColor(white: 1, alpha: 0.6)))
            s.append(DartsStage.text("  " + (out == "BULL" ? "Bull" : out), Theme.digits(13, .bold), Theme.Dusk.gold))
            let (t, sz) = popupTexture(s, fontSize: 12, chip: true, edge: Theme.Dusk.gold.withAlphaComponent(0.3))
            outTag.texture = t
            outTag.size = sz
            // Right-aligned above the card (the dart in hand stands in the middle).
            outTag.position = CGPoint(x: card.position.x + card.size.width / 2 - sz.width / 2 - 4,
                                      y: card.position.y + card.size.height / 2 + sz.height / 2 + 6)
            outTag.isHidden = false
        } else {
            outTag.isHidden = true
        }
    }

    /// Sets the caption (small caps), shortening a long player name with "…" until it fits the card.
    private func setCaption(_ make: (String) -> String, name: String) {
        set(cardCaption, DartsStage.smallCaps(make(name)))
        var n = name
        while cardCaption.frame.width > captionWidth && n.count > 1 {
            n.removeLast()
            set(cardCaption, DartsStage.smallCaps(make(n.trimmingCharacters(in: .whitespaces) + "…")))
        }
    }

    private func slotTexture(edge: UIColor?) -> SKTexture {
        let key = edge.map { DartsStage.colorKey($0) } ?? "none"
        return GameArt.texture("darts-slot-dusk-\(key)", size: CGSize(width: 38, height: 24)) { ctx, rect in
            DartsArt.drawGlass(ctx, rect: rect, radius: 9, edge: edge?.withAlphaComponent(0.9) ?? UIColor(white: 1, alpha: 0.1),
                               fill: UIColor(white: 1, alpha: 0.06))
        }
    }

    /// Text color for a hit: gold treble/bull, mint double/25, white single, gray miss.
    static func hitColor(_ hit: DartsHit) -> UIColor {
        if hit.isMiss { return UIColor(white: 1, alpha: 0.5) }
        if hit.m == 3 || hit.isBull { return Theme.Dusk.gold }
        if hit.m == 2 || hit.isOuterBull { return Theme.Dusk.mint }
        return .white
    }

    /// Stable texture-cache key for a color.
    static func colorKey(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return "\(Int(r * 255))-\(Int(g * 255))-\(Int(b * 255))-\(Int(a * 100))"
    }

    /// The bed that finishes `rem` with one dart, if any ("T17", "D8", "BULL", "25", "13").
    static func oneDartOut(_ rem: Int) -> String? {
        if rem <= 0 { return nil }
        if rem <= 20 { return "\(rem)" }
        if rem == 25 { return "25" }
        if rem == 50 { return "BULL" }
        if rem % 3 == 0 && rem / 3 <= 20 { return "T\(rem / 3)" }
        if rem % 2 == 0 && rem / 2 <= 20 { return "D\(rem / 2)" }
        return nil
    }

    private var hintShown = false

    private func updateHint() {
        hint.removeAllActions()
        hint.setScale(1)
        guard isInputEnabled, shownState?.result == nil else {
            hintShown = false
            hint.isHidden = true
            return
        }
        hintShown = true
        hint.isHidden = false
        set(hint, DartsStage.smallCaps("Flick up to throw", size: 12, color: UIColor(white: 1, alpha: 0.72)))
        hint.alpha = 1
        let breathe = SKAction.sequence([.fadeAlpha(to: 0.5, duration: 1.1), .fadeAlpha(to: 1, duration: 1.1)])
        breathe.timingMode = .easeInEaseOut
        hint.run(.repeatForever(breathe), withKey: "pulse")
    }

    /// A touch that didn't make a flick: a small spring nudge on the hint.
    private func nudgeHint() {
        guard isInputEnabled, hintShown else { return }
        hint.removeAction(forKey: "nudge")
        hint.alpha = 1
        hint.run(.sequence([.scale(to: 1.08, duration: 0.08), Motion.springScale(to: 1, duration: 0.45, damping: 0.55)]),
                 withKey: "nudge")
    }

    override func inputEnabledChanged() {
        if !isInputEnabled { cancelDrag() }
        if !flying { refreshHand(animated: isInputEnabled) }
        updateHint()
        #if DEBUG
        runDemoIfRequested()
        #endif
    }

    // MARK: Darts

    /// Lean of a stuck dart: its tail points back toward the thrower (a camera below the screen).
    private func lean(at p: CGPoint, dart d: R.Dart) -> CGFloat {
        let cam = CGPoint(x: center.x, y: area.minY - outer * 1.6)
        let jitter = CGFloat(((d.x &* 7 &+ d.y &* 13) % 11 + 11) % 11 - 5) * 0.014
        return atan2(cam.x - p.x, p.y - cam.y) * 0.55 + jitter
    }

    private func makePin(seat: Seat, dart d: R.Dart) -> SKNode {
        let node = SKNode()
        node.position = scenePoint(d.landingVec)
        node.name = "pin"
        let rot = lean(at: node.position, dart: d)
        let shadow = SKSpriteNode(texture: shadowTexture, size: dartSize)
        shadow.anchorPoint = CGPoint(x: 0.5, y: 1)
        shadow.alpha = 0.3
        shadow.zRotation = rot + 0.42
        shadow.yScale = 0.8
        shadow.position = CGPoint(x: dartSize.width * 0.18, y: -dartSize.width * 0.1)
        shadow.name = "shadow"
        shadow.zPosition = 0
        node.addChild(shadow)
        let dart = SKSpriteNode(texture: dartTexture(seat), size: dartSize)
        dart.anchorPoint = CGPoint(x: 0.5, y: 1)      // the texture's tip is at the top: anchor = tip
        dart.zRotation = rot
        dart.name = "dart"
        dart.zPosition = 1
        dart.colorBlendFactor = 0
        node.addChild(dart)
        return node
    }

    // MARK: Animation

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        let release = liveMove == move ? liveRelease : nil
        liveMove = nil
        liveRelease = nil
        cancelDrag(snap: false)
        flying = true
        pendingCompletion = completion
        // Board shows the thrower's turn so far (clears the previous turn on the first dart).
        if before.dartInTurn == 0 {
            dartLayer.removeAllChildren()
            fxLayer.removeAllChildren()
        }
        let t = R.simulate(move, in: before)
        let left = R.dartsLeft(before)
        updateCard(seat: seat, darts: before.dartInTurn == 0 ? [] : before.darts[seat], busted: false, left: left, state: before)
        let throwIt: (HandPose) -> Void = { [weak self] pose in
            guard let self else { return }
            // The dart leaves the hand (and the card).
            self.hideHand()
            let idx = R.dartsPerTurn - left      // icons are used up from the left
            if idx >= 0 && idx < self.cardDarts.count {
                self.cardDarts[idx].run(.group([.fadeAlpha(to: 0.18, duration: 0.15),
                                                .sequence([.scale(to: 1.3, duration: 0.07), .scale(to: 1, duration: 0.1)])]))
            }
            self.fly(t, from: pose, seat: seat, before: before, after: after)
        }
        if let pose = release {
            throwIt(pose)              // our own flick: the dart is already where the finger let it go
        } else {
            preRoll(move, seat: seat, isReplay: isReplay, then: throwIt)
        }
    }

    /// For moves we did not flick ourselves (friend's replay, bot): the thrower's dart rises into the hand,
    /// then makes the same little flick along the move's stroke and leaves from there.
    private func preRoll(_ move: R.Move, seat: Seat, isReplay: Bool, then: @escaping (HandPose) -> Void) {
        let ready = !hand.isHidden && hand.alpha > 0.95 && handSeat == seat && hand.action(forKey: "reload") == nil
        if !ready { showHand(seat: seat, animated: true) }
        let len = max(1, hypot(CGFloat(move.sx), CGFloat(move.sy)))
        let dir = CGVector(dx: CGFloat(move.sx) / len, dy: CGFloat(move.sy) / len)
        let reach = handSprite.size.height * DartsStage.followMax
        let flick = SKAction.customAction(withDuration: 0.12) { [weak self] _, e in
            let k = min(1, e / 0.12)
            let ease = k * k
            self?.setFollow(CGVector(dx: dir.dx * reach * ease, dy: dir.dy * reach * ease), direction: dir)
        }
        let wait = ready ? 0.12 : (isReplay ? 0.3 : 0.42)
        run(.sequence([.wait(forDuration: wait), flick, .run { [weak self] in
            guard let self else { return }
            then(self.handPose)
        }]), withKey: "preroll")
    }

    private func fly(_ t: DartsThrow, from pose: HandPose, seat: Seat, before: R.State, after: R.State) {
        let landing = scenePoint(t.landing)
        let start = pose.point
        let d = R.Dart(x: t.x, y: t.y, n: t.hit.n, m: t.hit.m)
        let rest = lean(at: landing, dart: d)
        let flyer = SKSpriteNode(texture: dartTexture(seat), size: dartSize)
        flyer.anchorPoint = CGPoint(x: 0.5, y: 1)
        flyer.position = start
        flyer.zRotation = pose.rotation
        flyer.setScale(pose.scale)
        flyer.zPosition = 18          // above the turn card (z 20 = dartLayer 5 + 18 > 20)
        dartLayer.addChild(flyer)
        let ghost = SKSpriteNode(texture: shadowTexture, size: dartSize)
        ghost.anchorPoint = CGPoint(x: 0.5, y: 1)
        ghost.alpha = 0
        ghost.zPosition = 9
        dartLayer.addChild(ghost)
        playSound(.whoosh, volume: 0.55, pitch: 1.3)   // the dart leaves the hand (live and replayed)

        let ppu = self.ppu
        let duration = Double(P.flightTicks) / P.tickRate
        let ws = dartSize.width
        let startScale = pose.scale, startRot = pose.rotation
        let pos: (Double) -> CGPoint = { tt in
            let f = P.flightFrame(t: tt)
            let k = CGFloat(f.progress)
            return CGPoint(x: start.x + (landing.x - start.x) * k, y: start.y + (landing.y - start.y) * k + CGFloat(f.lift) * ppu)
        }
        let flight = SKAction.customAction(withDuration: duration) { node, elapsed in
            let tt = min(1, Double(elapsed) / duration)
            let f = P.flightFrame(t: tt)
            let p = pos(tt)
            let a = pos(min(tt, 0.96)), b = pos(min(tt, 0.96) + 0.04)
            node.position = p
            // Nose along the velocity (turning from the hand's tilt), then settling into the stuck lean.
            let velRot = atan2(-(b.x - a.x), max(1, b.y - a.y))
            let early = CGFloat(min(1, tt / 0.15))
            let blend = CGFloat(max(0, min(1, (f.progress - 0.55) / 0.45)))
            let k = CGFloat(1 - f.progress)
            if let s = node as? SKSpriteNode {
                s.zRotation = (startRot * (1 - early) + velRot * early) * (1 - blend) + rest * blend
                let scale = 1 + (startScale - 1) * k * k          // near the camera -> board size
                s.xScale = scale
                s.yScale = scale * (1 - 0.22 * CGFloat(abs(f.pitch)) * early)
            }
            // Shadow converges on the landing point as the dart arrives.
            ghost.position = CGPoint(x: landing.x + k * ws * 3.2, y: landing.y - k * ws * 2.4)
            ghost.alpha = 0.28 * (1 - k) * (1 - k)
            ghost.zRotation = rest + 0.38
            ghost.setScale((1 + (startScale - 1) * k * k) * 0.9)
        }
        flyer.run(.sequence([flight, .run { [weak self] in
            flyer.removeFromParent()
            ghost.removeFromParent()
            self?.landed(t, dart: d, seat: seat, before: before, after: after)
        }]))
    }

    /// The thunk of the dart in the board (a duller thud off the board), then a cue for the bed: bull / treble =
    /// glitter, double = a bright blip, bust = the soft "buh-buh", checkout = a chime (the host plays the fanfare).
    private func playLandingSound(hit: DartsHit, at p: CGPoint, bust: Bool, checkout: Bool, onBoard: Bool) {
        playSound(.bonk, at: p, volume: onBoard ? 0.95 : 0.6, pitch: onBoard ? 1.55 : 0.75)
        if !onBoard { return }
        playSound(.tap, at: p, volume: 0.8, pitch: 0.7)
        if checkout {
            playSound(.correct)
        } else if bust {
            playSound(.wrong, volume: 0.8)
        } else if hit.isBull || hit.m == 3 {
            playSound(.sparkle, at: p, volume: 0.8)
        } else if hit.m == 2 || hit.isOuterBull {
            playSound(.select, at: p, volume: 0.7, pitch: 1.1)
        }
    }

    private func landed(_ t: DartsThrow, dart d: R.Dart, seat: Seat, before: R.State, after: R.State) {
        let p = scenePoint(t.landing)
        let pin = makePin(seat: seat, dart: d)
        dartLayer.addChild(pin)
        if let dart = pin.childNode(withName: "dart") {
            let rest = dart.zRotation
            dart.setScale(1.18)
            dart.run(.scale(to: 1, duration: 0.09))
            let wob = SKAction.customAction(withDuration: 0.55) { n, e in
                let tt = Double(e)
                n.zRotation = rest + CGFloat(0.11 * exp(-7 * tt) * sin(48 * tt))
            }
            dart.run(.sequence([wob, .run { dart.zRotation = rest }]))
        }
        let bust = R.isBust(t, by: seat, in: before)
        let checkout = after.result != nil && R.isCheckout(after)
        let hit = t.hit
        let big = hit.m >= 2 || bust || checkout
        playLandingSound(hit: hit, at: p, bust: bust, checkout: checkout,
                         onBoard: !hit.isMiss || t.landing.length <= Double(P.boardEdge))
        shake(big ? 2.2 : 1.2)
        dust(at: p, onBoard: !hit.isMiss || t.landing.length <= Double(P.boardEdge))
        highlightBed(hit, radius: t.landing.length, bust: bust)

        // Popup chip ("T20 · 60") + thin ring flash + a small burst + haptics.
        let label = DartsStage.hitText(hit, size: 16)
        let gold = Theme.Dusk.gold, mint = Theme.Dusk.mint
        if checkout {
            popup(label, at: p, fontSize: 16, edge: gold.withAlphaComponent(0.4), hold: 1.2)
            callout("Checkout", font: Theme.pro(34, .bold), color: gold, at: CGPoint(x: center.x, y: center.y + outer * 0.12),
                    hold: 1.3, delay: 0.25)
            flash(at: p, color: gold, scale: 2.6)
            sparks(at: p, colors: [gold, .white], count: 16, radius: 46)
            celebrate(delay: 0.2)
            hapticNotify(.success)
        } else if bust {
            popup(DartsStage.text("Bust", Theme.pro(16, .bold), Theme.Dusk.rose), at: p, fontSize: 16,
                  edge: Theme.Dusk.rose.withAlphaComponent(0.4), hold: 0.9)
            flash(at: p, color: Theme.Dusk.rose, scale: 2)
            tintPins(Theme.Dusk.rose)
            hapticNotify(.error)
        } else if hit.isBull {
            popup(label, at: p, fontSize: 16, edge: gold.withAlphaComponent(0.4), hold: 0.75)
            flash(at: p, color: gold, scale: 2.4)
            sparks(at: p, colors: [gold, DartsArt.rose.shade(0.3), .white], count: 18, radius: 48)
            haptic(.heavy)
        } else if hit.m == 3 {
            popup(label, at: p, fontSize: 16, edge: gold.withAlphaComponent(0.35), hold: 0.6)
            flash(at: p, color: gold, scale: 2)
            sparks(at: p, colors: [gold, .white], count: 12, radius: 40)
            haptic(.heavy)
        } else if hit.m == 2 || hit.isOuterBull {
            popup(label, at: p, fontSize: 16, edge: mint.withAlphaComponent(0.35), hold: 0.55)
            flash(at: p, color: mint, scale: 1.7)
            sparks(at: p, colors: [mint, .white], count: 8, radius: 32)
            haptic(.medium)
        } else if hit.isMiss {
            popup(label, at: p, fontSize: 15, hold: 0.45)
            haptic(.light)
        } else {
            // Singles: on a glass chip, so "5" never reads as one of the board's numbers.
            popup(label, at: p, fontSize: 16, hold: 0.5)
            haptic(.medium)
        }

        let turnOver = R.turnEnded(from: before, to: after)
        let left = turnOver ? 0 : R.dartsLeft(after)
        updateCard(seat: seat, darts: after.darts[seat], busted: after.busted[seat] && turnOver,
                   left: left, state: after.result != nil ? after : (turnOver ? before : after))
        if !bust {
            cardTotal.removeAction(forKey: "pop")
            cardTotal.run(.sequence([.scale(to: 1.12, duration: 0.07), Motion.springScale(to: 1, duration: 0.45, damping: 0.6)]),
                          withKey: "pop")
        }
        if turnOver && after.result == nil {
            let total = after.darts[seat].reduce(0) { $0 + $1.score }
            if !bust && total == 180 {
                callout("180", font: Theme.digits(44, .heavy), color: gold, at: CGPoint(x: center.x, y: center.y - outer * 0.08),
                        hold: 1.0, delay: 0.35)
                celebrate(delay: 0.35)
            } else if !bust && total >= 100 {
                callout("Ton \(total)", font: Theme.pro(30, .bold), color: gold, at: CGPoint(x: center.x, y: center.y - outer * 0.2),
                        hold: 0.8, delay: 0.35)
            }
            // Pull the darts and hand over.
            run(.sequence([.wait(forDuration: bust ? 1.1 : 0.95), .run { [weak self] in self?.pullDarts() },
                           .wait(forDuration: 0.32), .run { [weak self] in
                self?.show(after)
                self?.finishAnimation()
            }]), withKey: "settle")
        } else {
            if let result = after.result, !checkout {
                // Round cap reached: the host's panel names the winner; the board just calls time.
                callout(result == .draw ? "Draw" : "Game over", font: Theme.pro(30, .bold), color: gold,
                        at: CGPoint(x: center.x, y: center.y - outer * 0.2), hold: 1.2, delay: bust ? 0.7 : 0.35)
            }
            run(.sequence([.wait(forDuration: after.result != nil ? 1.0 : 0.3), .run { [weak self] in
                self?.finishAnimation()
            }]), withKey: "settle")
        }
    }

    /// Ends the current move's animation: calls the host's completion exactly once.
    private func finishAnimation() {
        flying = false
        guard let c = pendingCompletion else { return }
        pendingCompletion = nil
        c()
    }

    /// A relayout (size change, e.g. the iMessage view resizing) mid-animation: drop the in-flight nodes and
    /// actions, jump to the final state and hand control back, so the host never waits on a dead animation.
    private func abortAnimation() {
        guard pendingCompletion != nil || flying else { return }
        removeAction(forKey: "preroll")
        removeAction(forKey: "settle")
        hideHand()
        flying = false
        guard let c = pendingCompletion else { return }
        pendingCompletion = nil
        DispatchQueue.main.async { c() }      // layoutStage then shows shownState (= the move's `after`)
    }

    // MARK: Effects (cosmetic)

    /// Lights up the bed that was hit for a moment (gold, red on a bust).
    private func highlightBed(_ hit: DartsHit, radius r: Double, bust: Bool) {
        bedGlow.removeAllActions()
        guard let path = DartsArt.bedPath(hit: hit, radiusUnits: r, center: .zero, ppu: ppu) else {
            bedGlow.isHidden = true
            return
        }
        var tr = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: center.x, ty: center.y)
        bedGlow.path = path.copy(using: &tr)
        let col = bust ? Theme.Dusk.rose : (hit.m == 2 || hit.isOuterBull ? Theme.Dusk.mint : Theme.Dusk.gold)
        bedGlow.fillColor = col.withAlphaComponent(0.34)
        bedGlow.strokeColor = UIColor(white: 1, alpha: 0.65)
        bedGlow.isHidden = false
        bedGlow.alpha = 1
        let fade = SKAction.fadeOut(withDuration: 0.6)
        fade.timingMode = .easeIn
        bedGlow.run(.sequence([.wait(forDuration: 0.35), fade, .hide()]))
    }

    /// A popup: SF Pro text on a small glass chip (or bare, `chip: false`), springs in, drifts up a little, fades.
    private func popup(_ text: NSAttributedString, at p: CGPoint, fontSize: CGFloat, chip: Bool = true,
                       edge: UIColor = UIColor(white: 1, alpha: 0.14), lift: CGFloat = 32, rise: CGFloat = 14,
                       hold: Double, delay: Double = 0) {
        let (tex, s) = popupTexture(text, fontSize: fontSize, chip: chip, edge: edge)
        let n = SKSpriteNode(texture: tex, size: s)
        let area = self.area
        let half = s.width / 2 + 8
        var x = p.x, y = p.y + lift
        x = min(max(x, area.minX + half), area.maxX - half)
        y = min(y, area.maxY - s.height / 2 - rise - 4)
        n.position = CGPoint(x: x, y: y)
        n.zPosition = 50
        n.alpha = 0
        n.setScale(0.86)
        fxLayer.addChild(n)
        let drift = SKAction.moveBy(x: 0, y: rise, duration: hold + 0.3)
        drift.timingMode = .easeOut
        n.run(.sequence([.wait(forDuration: delay),
                         .group([.fadeIn(withDuration: 0.16), Motion.springScale(to: 1, duration: 0.5, damping: 0.62), drift,
                                 .sequence([.wait(forDuration: hold),
                                            .group([.fadeOut(withDuration: 0.3), .scale(to: 0.97, duration: 0.3)])])]),
                         .removeFromParent()]))
    }

    /// A big moment ("Checkout", "180", "Ton 140"): larger SF Pro text on a glass capsule with a tinted hairline.
    private func callout(_ title: String, font: UIFont, color: UIColor, at p: CGPoint, hold: Double, delay: Double = 0) {
        popup(DartsStage.text(title, font, color), at: p, fontSize: font.pointSize * 0.8, edge: color.withAlphaComponent(0.4),
              lift: 0, rise: 10, hold: hold, delay: delay)
    }

    /// A thin ring that widens and fades (no glow, no additive blend).
    private func flash(at p: CGPoint, color: UIColor, scale: CGFloat) {
        let r = SKSpriteNode(texture: ringTexture, size: CGSize(width: 36, height: 36))
        r.position = p
        r.color = color
        r.colorBlendFactor = 1
        r.alpha = 0.85
        r.setScale(0.3)
        fxLayer.addChild(r)
        let grow = SKAction.scale(to: scale, duration: 0.45)
        grow.timingMode = .easeOut
        r.run(.sequence([.group([grow, .fadeOut(withDuration: 0.45)]), .removeFromParent()]))
    }

    /// A few sisal specks where the dart went in.
    private func dust(at p: CGPoint, onBoard: Bool) {
        let cols: [UIColor] = onBoard ? [DartsArt.cream, DartsArt.cream.shade(-0.25)] : [DartsArt.wallTop.shade(0.25)]
        for i in 0..<6 {
            let s = SKSpriteNode(texture: dotTexture, size: CGSize(width: 3.5, height: 3.5))
            s.color = cols[i % cols.count]
            s.colorBlendFactor = 1
            s.position = p
            s.alpha = 0.85
            s.setScale(CGFloat.random(in: 0.6...1))
            fxLayer.addChild(s)
            let a = CGFloat.random(in: 0...(2 * .pi)), dist = CGFloat.random(in: 8...18)
            let move = SKAction.moveBy(x: cos(a) * dist, y: sin(a) * dist - 5, duration: 0.4)
            move.timingMode = .easeOut
            s.run(.sequence([.group([move, .fadeOut(withDuration: 0.4)]), .removeFromParent()]))
        }
    }

    /// A small tasteful burst: 2–5 pt dots flying outward, easing out, fading (docs/DESIGN.md §5).
    private func sparks(at p: CGPoint, colors: [UIColor], count: Int, radius: CGFloat, delay: Double = 0) {
        for i in 0..<count {
            let s = SKSpriteNode(texture: dotTexture, size: CGSize(width: 5, height: 5))
            s.color = colors[i % colors.count]
            s.colorBlendFactor = 1
            s.position = p
            s.alpha = 0
            s.setScale(CGFloat.random(in: 0.55...1))
            fxLayer.addChild(s)
            let a = CGFloat(i) / CGFloat(count) * 2 * .pi + CGFloat.random(in: -0.25...0.25)
            let d = radius * CGFloat.random(in: 0.55...1)
            let move = SKAction.moveBy(x: cos(a) * d, y: sin(a) * d, duration: 0.7)
            move.timingMode = .easeOut
            s.run(.sequence([.wait(forDuration: delay), .fadeIn(withDuration: 0.01),
                             .group([move, .sequence([.wait(forDuration: 0.25), .fadeOut(withDuration: 0.45)]),
                                     .scale(to: 0.3, duration: 0.7)]),
                             .removeFromParent()]))
        }
    }

    /// Checkout / 180: two soft rings of palette dots from the board center (no confetti rain).
    private func celebrate(delay: Double) {
        let cols = [Theme.Dusk.gold, Theme.Dusk.mint, Theme.Dusk.coral, Theme.Dusk.sky, .white]
        sparks(at: center, colors: cols, count: 36, radius: outer * 0.95, delay: delay)
        sparks(at: center, colors: cols.reversed(), count: 20, radius: outer * 0.55, delay: delay + 0.14)
    }

    private func shake(_ amount: CGFloat) {
        world.removeAction(forKey: "shake")
        world.position = .zero
        world.run(.sequence([.moveBy(x: amount * 0.4, y: -amount, duration: 0.03),
                             .moveBy(x: -amount * 0.7, y: amount * 1.4, duration: 0.05),
                             .moveBy(x: amount * 0.3, y: -amount * 0.4, duration: 0.05),
                             .move(to: .zero, duration: 0.04)]), withKey: "shake")
    }

    private func tintPins(_ c: UIColor) {
        for pin in dartLayer.children where pin.name == "pin" {
            guard let d = pin.childNode(withName: "dart") as? SKSpriteNode else { continue }
            d.color = c
            d.run(.colorize(with: c, colorBlendFactor: 0.45, duration: 0.2))
        }
    }

    private func pullDarts() {
        for (i, pin) in dartLayer.children.enumerated() where pin.name == "pin" {
            pin.run(.sequence([.wait(forDuration: Double(i) * 0.04),
                               .group([.moveBy(x: 0, y: -18, duration: 0.22), .fadeOut(withDuration: 0.22)])]))
        }
    }

    // MARK: Dart in hand

    private var handPose: HandPose {
        HandPose(point: handBody.convert(CGPoint.zero, to: self), rotation: handBody.zRotation, scale: restScale)
    }

    /// Shows the dart in hand when the local player may throw. When input turns off it stays while the same
    /// seat is still up (a bot / our own move is about to throw it) and goes away otherwise.
    private func refreshHand(animated: Bool) {
        guard let s = shownState, s.result == nil else { return hideHand() }
        if isInputEnabled {
            if hand.isHidden || handSeat != s.next { showHand(seat: s.next, animated: animated) }
        } else if handSeat != s.next {
            hideHand()
        }
    }

    private func hideHand() {
        hand.removeAllActions()
        hand.isHidden = true
    }

    /// The dart in hand for `seat`, at rest; `animated` = reload (rises up from the card).
    private func showHand(seat: Seat, animated: Bool) {
        if seat != handSeat {
            handSeat = seat
            handSprite.texture = dartTexture(seat)
        }
        hand.removeAllActions()
        handBody.removeAllActions()
        setFollow(.zero, direction: nil)
        hand.isHidden = false
        if animated {
            hand.alpha = 0
            hand.position = CGPoint(x: restPoint.x, y: restPoint.y - 28)
            let rise = SKAction.move(to: restPoint, duration: 0.22)
            rise.timingMode = .easeOut
            hand.run(.group([rise, .fadeIn(withDuration: 0.16)]), withKey: "reload")
        } else {
            hand.alpha = 1
            hand.position = restPoint
        }
    }

    /// Drag follow: offset of the dart from its rest point (points) and tilt toward the stroke direction.
    private func setFollow(_ offset: CGVector, direction: CGVector?) {
        handBody.position = CGPoint(x: offset.dx, y: offset.dy)
        if let d = direction, d.dy > 0.05 {
            handBody.zRotation = max(-0.55, min(0.55, -atan2(d.dx, d.dy) * 0.8))
        } else if direction == nil {
            handBody.zRotation = 0
        }
    }

    /// The finger moved: the dart follows a little (capped), tilting along the stroke.
    private func dragTo(_ p: CGPoint) {
        let d = CGVector(dx: p.x - dragOrigin.x, dy: p.y - dragOrigin.y)
        let maxLen = handSprite.size.height * DartsStage.followMax
        var o = CGVector(dx: d.dx * DartsStage.followGain, dy: d.dy * DartsStage.followGain)
        let len = hypot(o.dx, o.dy)
        if len > maxLen { o = CGVector(dx: o.dx * maxLen / len, dy: o.dy * maxLen / len) }
        o.dy = max(o.dy, -maxLen * 0.3)           // pulling down only dips it a little
        let dl = hypot(d.dx, d.dy)
        setFollow(o, direction: dl > 10 ? CGVector(dx: d.dx / dl, dy: d.dy / dl) : CGVector(dx: 0, dy: 1))
    }

    /// Not a flick (or the throw was refused): the dart slides back to rest.
    private func snapBack(nudge: Bool) {
        let from = handBody.position, rot = handBody.zRotation
        handBody.removeAllActions()
        handBody.run(.customAction(withDuration: 0.18) { node, e in
            let u = max(0, 1 - e / 0.18), k = u * u
            node.position = CGPoint(x: from.x * k, y: from.y * k)
            node.zRotation = rot * k
        })
        if nudge { nudgeHint() }
    }

    /// Stops tracking the finger (relayout, input disabled, throw started).
    private func cancelDrag(snap: Bool = true) {
        let wasTracking = trackedTouch != nil
        trackedTouch = nil
        flicks.reset()
        if wasTracking && snap && !hand.isHidden { snapBack(nudge: false) }
    }

    // MARK: Input (flick up to throw)

    private var canThrow: Bool {
        guard isInputEnabled, !flying, pendingCompletion == nil, let s = shownState, s.result == nil else { return false }
        return true
    }

    /// A finished flick — from real touches (lift, auto-release, or Messages cancelling the touch) or the demo.
    func release(_ f: FlickTracker.Flick) {
        trackedTouch = nil
        flicks.reset()
        guard canThrow else { return snapBack(nudge: false) }
        let move = self.move(for: f)
        if handSeat < 0 || hand.isHidden, let s = shownState { showHand(seat: s.next, animated: false) }
        hand.removeAction(forKey: "reload")
        hand.position = restPoint
        hand.alpha = 1
        liveMove = move
        liveRelease = handPose
        haptic(.light)
        submit(move)
        if !flying {                   // refused (not our turn any more, illegal…): put the dart back
            liveMove = nil
            liveRelease = nil
            snapBack(nudge: false)
        }
    }

    override func update(_ currentTime: TimeInterval) {
        #if DEBUG
        // -dartsSlowmo 0.15 : slow motion for inspecting the flight/impact in screenshots.
        if debugSlowmo > 0 && speed != CGFloat(debugSlowmo) && speed <= 1 { speed = CGFloat(debugSlowmo) }
        #endif
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        // A tracked touch whose end/cancel never reached us must not block input forever.
        if let t = trackedTouch, t.phase == .ended || t.phase == .cancelled { cancelDrag() }
        guard trackedTouch == nil else { return }            // one finger at a time; extra touches are ignored
        guard canThrow else { return }
        guard let t = touches.first(where: { $0.location(in: self).y <= flickTop }) else { return nudgeHint() }
        trackedTouch = t
        dragOrigin = t.location(in: self)
        flicks.begin(t, event, in: self)
        if hand.isHidden, let s = shownState { showHand(seat: s.next, animated: false) }
        handBody.removeAllActions()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = trackedTouch, touches.contains(t) else { return }
        if let f = flicks.move(t, event, in: self) { return release(f) }     // auto-release: long, clear flick
        dragTo(t.location(in: self))
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let t = trackedTouch, touches.contains(t) else { return }
        trackedTouch = nil
        if let f = flicks.end(t, event, in: self) { release(f) } else { snapBack(nudge: true) }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        // Messages may take the touch for its own gesture mid-flick: throw if the finger was clearly flicking.
        guard let t = trackedTouch, touches.contains(t) else { return }
        trackedTouch = nil
        if let f = flicks.cancel() { release(f) } else { snapBack(nudge: false) }
    }

    // MARK: Debug demo (-dartsDemo flick | drag | fx)

    #if DEBUG
    private var demoStarted = false
    private var demoDart = 0

    /// `-dartsDemo flick`: every local dart is thrown by a scripted flick through `release(_:)` (the path real
    /// touches use), after animating the drag follow. Default script cycles T20 / bull / T19 strokes;
    /// `-dartsDemoSpeed 5.6` (screen heights / s) and `-dartsDemoAngle 4` (degrees, + = right) override it.
    /// `-dartsDemo drag`: freezes a drag in progress (follow + tilt). `-dartsDemo fx`: every popup style, frozen.
    private func runDemoIfRequested() {
        let d = UserDefaults.standard
        guard isInputEnabled, !demoStarted, let mode = d.string(forKey: "dartsDemo") else { return }
        demoStarted = true
        if mode == "fx" {
            // Every popup style at once, a few stuck darts and a lit bed, frozen (art review).
            let hits: [(DartsHit, Vec2)] = [
                (DartsHit(n: 20, m: 3), Vec2(0, 605)), (DartsHit(n: 16, m: 2), Vec2(-560, -830)),
                (DartsHit(n: 25, m: 2), Vec2(0, 0)), (DartsHit(n: 25, m: 1), Vec2(60, -30)),
                (DartsHit(n: 5, m: 1), Vec2(-260, 760)), (DartsHit.miss, Vec2(900, 1100))]
            for (i, (hit, at)) in hits.enumerated() {
                popup(DartsStage.hitText(hit, size: 16), at: scenePoint(at), fontSize: 16, lift: i == 3 ? -40 : 32, rise: 0, hold: 60)
            }
            popup(DartsStage.text("Bust", Theme.pro(16, .bold), Theme.Dusk.rose), at: scenePoint(Vec2(560, -420)), fontSize: 16,
                  edge: Theme.Dusk.rose.withAlphaComponent(0.4), rise: 0, hold: 60)
            callout("Ton 140", font: Theme.pro(30, .bold), color: Theme.Dusk.gold, at: scenePoint(Vec2(0, -560)), hold: 60)
            callout("Checkout", font: Theme.pro(34, .bold), color: Theme.Dusk.gold, at: scenePoint(Vec2(0, 300)), hold: 60)
            for (seat, x, y, n, m) in [(0, 6, 610, 20, 3), (0, -40, 590, 20, 3), (1, -330, -870, 16, 2)] {
                dartLayer.addChild(makePin(seat: seat, dart: R.Dart(x: x, y: y, n: n, m: m)))
            }
            highlightBed(DartsHit(n: 20, m: 3), radius: 605, bust: false)
            run(.wait(forDuration: 0.55)) { [weak self] in
                self?.fxLayer.isPaused = true
                self?.bedGlow.isPaused = true
            }
            return
        }
        // The scripted stroke: angle (degrees off vertical) and release speed (screen heights / s).
        let script: [(Double, Double)] = [(0, 5.6), (0, 3.0), (-5.3, 1.66)]       // T20, bull, T19 (soft = low)
        let step = script[demoDart % script.count]
        demoDart += 1
        let angle = d.object(forKey: "dartsDemoAngle") == nil ? step.0 : d.double(forKey: "dartsDemoAngle")
        let hs = d.object(forKey: "dartsDemoSpeed") == nil ? step.1 : d.double(forKey: "dartsDemoSpeed")
        let rad = CGFloat(angle * .pi / 180)
        let dir = CGVector(dx: sin(rad), dy: cos(rad))
        let speed = CGFloat(hs) * size.height                       // points per second
        let length = size.height * DartsStage.autoRelease
        let start = CGPoint(x: restPoint.x, y: restPoint.y - handSprite.size.height * 0.6)
        let end = CGPoint(x: start.x + dir.dx * length, y: start.y + dir.dy * length)
        run(.wait(forDuration: 0.6)) { [weak self] in
            guard let self, self.canThrow else { self?.demoStarted = false; return }
            self.dragOrigin = start
            let drag = SKAction.customAction(withDuration: 0.14) { [weak self] _, e in
                let k = CGFloat(min(1, e / 0.14))
                self?.dragTo(CGPoint(x: start.x + (end.x - start.x) * k, y: start.y + (end.y - start.y) * k))
            }
            if mode == "drag" {
                self.run(.sequence([.wait(forDuration: 0.3), .customAction(withDuration: 0.3) { [weak self] _, e in
                    let k = CGFloat(min(1, e / 0.3)) * 0.55
                    self?.dragTo(CGPoint(x: start.x + (end.x - start.x) * k, y: start.y + (end.y - start.y) * k))
                }]))
                return
            }
            self.run(.sequence([drag, .run { [weak self] in
                guard let self else { return }
                let flick = FlickTracker.Flick(direction: dir, speed: speed, start: start, end: end, length: length,
                                               duration: 0.14, trigger: .autoRelease)
                self.demoStarted = false
                self.release(flick)
            }]))
        }
    }
    #endif
}

private extension DartsRules.Dart {
    var landingVec: Vec2 { Vec2(Double(x), Double(y)) }
}

private extension UIColor {
    func mix(_ o: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        o.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let k = max(0, min(1, t))
        return UIColor(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k, alpha: a1 + (a2 - a1) * k)
    }
}
