import UIKit
import SpriteKit

/// Move animations (my moves, live moves from others, replays, timeout entries): the card that lands flies to the pile
/// on a springy arc, draws fly from the deck into my hand or onto an opponent's fan, a removed seat's cards slide back
/// under the deck; then the new state lands with its effects (Dump fill, chips, the turn arrow, skips, toasts).
/// Also the opening deal and the winner's moment.
extension PileUpStage {
    /// Where an opponent's cards are (their fan), or the middle of my hand.
    func chipPoint(_ seat: Seat) -> CGPoint {
        if let chip = chips[seat] { return chip.fanPoint }
        guard let L = layout else { return .zero }
        return CGPoint(x: L.area.midX, y: L.handBottomY)
    }

    func playMove(_ move: PileUpAction, by seat: Seat, from before: PileUpState, to after: PileUpState,
                  completion: @escaping () -> Void) {
        guard let L = layout, isSetUp, demo == nil, before.seats == after.seats, after.seats == displayed?.seats else {
            render(after, animated: false)
            completion()
            return
        }
        cancelDeal()
        closePicker()
        animating = true
        flyers.forEach { $0.removeFromParent() }
        flyers = []
        let me = localSeat
        let dur = flyDuration
        var phaseA: TimeInterval = 0

        // The Dump fills with its color once it lands (played with a color, or a drawn Dump getting its color).
        var fillColor: Int?
        if move.kind == .play, PileUpCards.card(move.c)?.kind == .dump, before.dump == nil { fillColor = move.col }
        if move.kind == .pickColor, let p = before.pick, PileUpCards.all[p].kind == .dump { fillColor = move.col }

        // 1. The card that lands on the discard pile (one per action at most).
        var landed: (id: Int, seat: Seat, fromDeck: Bool)?
        for e in after.log {
            switch e.kind {
            case .played, .dumped: landed = (e.value, e.seat, false)
            case .autoPlayed: landed = (e.value, e.seat, true)
            default: break
            }
        }
        if let l = landed, let card = PileUpCards.card(l.id) {
            let pose = PileUpLook.pilePose(l.id, depth: 0)
            let target = CGPoint(x: L.discard.x + pose.dx, y: L.discard.y + pose.dy)
            let face = card.isWild ? PileUpLook.face(l.id, chosen: fillColor != nil || after.pick != nil ? nil : after.color)
                                   : PileUpLook.face(l.id)
            let node: PileUpCardNode
            if !l.fromDeck, l.seat == me, let n = handNodes[l.id] {
                handNodes[l.id] = nil
                n.move(toParent: flyLayer)
                n.setDimmed(false)
                n.setGreyed(false)
                n.setBobbing(false)
                node = n
                if face != n.face { n.show(face) }
            } else {
                node = PileUpCardNode(face: face, faceUp: false, width: L.pileW)
                node.position = l.fromDeck ? L.deck : chipPoint(l.seat)
                node.setScale(l.fromDeck ? 1 : L.fanW / L.pileW)
                if !l.fromDeck, let chip = chips[l.seat] { node.zRotation = chip.fanRotation }
                flyLayer.addChild(node)
                node.flip(to: face, duration: 0.34)
            }
            node.zPosition = 400
            node.fly(to: target, rotation: pose.rot, scale: L.pileW / node.cardWidth, duration: dur)
            flyers.append(node)
            phaseA = max(phaseA, dur)
            playSound(.cardSlide, at: node.position, volume: 0.85)
        }

        // 2. My hand: cards I drew fly in from the deck; a removed hand slides back under the deck.
        if let me, me < after.seats {
            let beforeSet = Set(before.hands[me]), afterSet = Set(after.hands[me])
            let incoming = afterSet.subtracting(beforeSet)
            var leaving = beforeSet.subtracting(afterSet)
            if let l = landed { leaving.remove(l.id) }
            for (i, id) in leaving.sorted().enumerated() {
                guard let n = handNodes[id] else { continue }
                handNodes[id] = nil
                n.move(toParent: flyLayer)
                n.zPosition = 200 + CGFloat(i) * 10
                n.run(.sequence([.wait(forDuration: 0.03 * Double(min(i, 10))), .run { [weak n] in
                    n?.fly(to: L.deck, rotation: 0, scale: L.pileW / L.handW, duration: dur)
                    n?.flip(to: nil, faceUp: false, duration: 0.3)
                }]))
                flyers.append(n)
                phaseA = max(phaseA, dur + 0.03 * Double(min(i, 10)))
            }
            let stagger: TimeInterval = incoming.count > 6 ? 0.05 : 0.08
            playDrawSounds(min(incoming.count, 4), stagger: stagger, at: L.deck)
            renderHand(after, animated: true, incomingFromDeck: incoming, stagger: stagger)
            if !incoming.isEmpty { phaseA = max(phaseA, stagger * Double(min(incoming.count - 1, 8)) + 0.54) }
        }

        // 3. Opponents: draws fly from the deck onto their fan; a removed seat's cards go back to the deck.
        for (s, chip) in chips where s < after.seats {
            let played = landed.map { !$0.fromDeck && $0.seat == s } == true ? 1 : 0
            let delta = after.hands[s].count - before.hands[s].count + played
            let fan = chip.fanPoint, rot = chip.fanRotation, small = L.fanW / L.pileW
            if delta > 0 {
                playDrawSounds(min(delta, 3), stagger: 0.06, at: fan, volume: 0.45)
                for i in 0..<min(delta, 6) {
                    let back = backFlyer(at: L.deck, width: L.pileW)
                    let delay = 0.06 * Double(i)
                    back.run(.sequence([.wait(forDuration: delay), .run { [weak back] in
                        back?.fly(to: fan, rotation: rot, scale: small, duration: dur)
                    }, .wait(forDuration: dur * 0.8), .fadeOut(withDuration: dur * 0.2)]))
                    phaseA = max(phaseA, delay + dur)
                }
            }
            if after.removed[s] && !before.removed[s] {
                for i in 0..<min(before.hands[s].count, 5) {
                    let back = backFlyer(at: fan, width: L.pileW)
                    back.setScale(small)
                    back.zRotation = rot
                    let delay = 0.05 * Double(i)
                    back.run(.sequence([.wait(forDuration: delay), .run { [weak back] in
                        back?.fly(to: L.deck, rotation: 0, scale: 1, duration: dur)
                    }]))
                    phaseA = max(phaseA, delay + dur)
                }
            }
        }
        if after.log.contains(where: { $0.kind == .reshuffled }) {
            deckTop?.pulse(0.1)
            playShuffle()
        }
        if phaseA == 0 { phaseA = 0.12 }
        run(.sequence([.wait(forDuration: phaseA + 0.02), .run { [weak self] in
            self?.land(move, by: seat, from: before, to: after, fillColor: fillColor, landed: landed != nil, completion: completion)
        }]), withKey: "pileup-move")
    }

    private func backFlyer(at p: CGPoint, width: CGFloat) -> PileUpCardNode {
        let n = PileUpCardNode(face: nil, faceUp: false, width: width)
        n.position = p
        n.zPosition = 100 + CGFloat(flyers.count % 10) * 10
        flyLayer.addChild(n)
        flyers.append(n)
        return n
    }

    private func land(_ move: PileUpAction, by seat: Seat, from before: PileUpState, to after: PileUpState, fillColor: Int?,
                      landed: Bool, completion: @escaping () -> Void) {
        flyers.forEach { $0.removeFromParent() }
        flyers = []
        animating = false
        render(after, animated: true)
        var extra: TimeInterval = 0.16
        if let top = after.discard.last, let node = pileNodes[top] {
            if let c = fillColor {
                node.show(.dump(filled: nil))
                fillingCard = top
                PileUpDumpFill.play(on: node, color: c) { [weak self] in
                    if self?.fillingCard == top { self?.fillingCard = nil }
                }
                glowPulse(at: node.position, color: PileUpArt.color(c), delay: PileUpDumpFill.duration * 0.55)
                extra = PileUpDumpFill.duration + 0.05
                playSound(.splash, at: node.position, volume: 0.9, pitch: 0.9)   // the Dump pours its color in
                run(.wait(forDuration: PileUpDumpFill.duration * 0.5)) { [weak self] in self?.playSound(.stir, volume: 0.5) }
            } else if landed {
                node.pulse(0.05)
                playSound(.cardFlip, at: node.position, volume: 0.7)
            }
        }
        playEventSounds(after)
        for e in after.log {
            switch e.kind {
            case .skipped: chips[e.seat]?.popSkipped()
            case .won:
                chips[e.seat]?.celebrate()
                winnerSweep()
                if e.seat == localSeat {
                    hapticNotify(.success)
                    if let b = banner { Motion.burst(at: CGPoint(x: b.position.x, y: b.position.y + 40), in: self,
                                                     colors: PileUpArt.pal.card, count: 28, radius: 90) }
                }
                extra = max(extra, 0.5)
            default: break
            }
        }
        if seat == localSeat, after.log.contains(where: { $0.kind == .stackGrew }) { haptic(.medium) }
        for t in toastLines(move, by: seat, from: before, to: after).prefix(2) { enqueueToast(t) }
        run(.sequence([.wait(forDuration: extra), .run { completion() }]), withKey: "pileup-land")
    }

    /// Short lines for what just happened ("Sam was skipped", "+4 → Lee · stack 12", "Lee ran out of time · 2/3").
    func toastLines(_ move: PileUpAction, by seat: Seat, from before: PileUpState, to after: PileUpState) -> [String] {
        var out: [String] = []
        let me = localSeat
        for e in after.log {
            let you = e.seat == me
            let who = name(e.seat)
            switch e.kind {
            case .timedOut: out.append(you ? "You ran out of time · \(e.value)/3" : "\(who) ran out of time · \(e.value)/3")
            case .removed: out.append(you ? "You were removed" : "\(who) was removed")
            case .skipped: out.append(you ? "You were skipped" : "\(who) was skipped")
            case .reversed: if after.activeSeats.count > 2 { out.append("Reversed · play goes the other way") }
            case .tookStack: out.append(you ? "You took \(e.value)" : "\(who) took \(e.value)")
            case .dumpStarted: if !you { out.append("\(who) dumps \(PileUpArt.colorNames[min(3, max(0, e.value))])") }
            case .dumpEnded: if e.value > 1 { out.append(you ? "You dumped \(e.value) cards" : "\(who) dumped \(e.value) cards") }
            case .autoPlayed: if !you { out.append("\(who) drew and played") }
            case .reshuffled: out.append("Deck reshuffled")
            default: break
            }
        }
        // Others' last card shows as the gold glow on their single card back; mine gets a word.
        if let me, me < after.seats, after.winner == nil, !after.removed[me], after.hands[me].count == 1, before.hands[me].count != 1 {
            out.append("Last card!")
        }
        return out
    }

    // MARK: Sound (the lounge track runs under the table, see PileUpStage.updateMusic)

    /// One card swish per drawn card (a few at most), following the flights.
    func playDrawSounds(_ n: Int, stagger: TimeInterval, at p: CGPoint, volume: Float = 0.6) {
        guard n > 0 else { return }
        for i in 0..<n {
            run(.wait(forDuration: stagger * Double(i))) { [weak self] in self?.playSound(.cardSlide, at: p, volume: volume) }
        }
    }

    /// The deck is reshuffled: a quick riffle of card snaps.
    func playShuffle() {
        for i in 0..<7 {
            run(.wait(forDuration: 0.045 * Double(i))) { [weak self] in
                self?.playSound(.cardFlip, volume: 0.42, pitch: 0.9 + 0.04 * Float(i % 4))
            }
        }
    }

    /// What the move did: chips clink as a stack grows (or is taken), a swish for a skip / reverse, the soft "buh" when
    /// someone runs out of time, a little glitter for the winner (the host plays the win / lose fanfare on the result).
    func playEventSounds(_ after: PileUpState) {
        for e in after.log {
            switch e.kind {
            case .stackGrew:
                playSound(.chipClink, at: CGPoint(x: size.width / 2, y: size.height / 2))
            case .tookStack:
                playSound(.chipClink, at: chipPoint(e.seat), volume: 0.8, pitch: 0.9)
                run(.wait(forDuration: 0.09)) { [weak self] in self?.playSound(.chipClink, volume: 0.6, pitch: 0.82) }
            case .skipped, .reversed:
                playSound(.whoosh, at: chipPoint(e.seat), volume: 0.5)
            case .timedOut:
                playSound(.wrong, volume: 0.55)
            case .won:
                playSound(.sparkle)
            default:
                break
            }
        }
    }

    // MARK: Effects

    /// A soft pool of `color` light flashing under a card (the Dump filling up).
    func glowPulse(at p: CGPoint, color: UIColor, delay: TimeInterval) {
        guard let L = layout, !reduceMotion else { return }
        let r = L.pileW * 1.3
        let glow = SKSpriteNode(texture: PileUpArt.lightPool(radius: r, color: color), size: CGSize(width: r * 2, height: r * 2))
        glow.blendMode = .add
        glow.position = p
        glow.zPosition = 15
        glow.alpha = 0
        centerLayer.addChild(glow)
        glow.run(.sequence([.wait(forDuration: delay), .fadeAlpha(to: 0.9, duration: 0.12), .fadeOut(withDuration: 0.7), .removeFromParent()]))
    }

    /// The winner's moment: a band of warm light sweeps once across the table.
    func winnerSweep() {
        guard let L = layout, !reduceMotion else { return }
        let r = max(size.width, size.height) * 0.3
        let band = SKSpriteNode(texture: PileUpArt.lightPool(radius: r, color: PileUpArt.pal.gold), size: CGSize(width: r * 2, height: r * 2))
        band.blendMode = .add
        band.xScale = 0.55
        band.yScale = 2.4
        band.zRotation = -0.45
        band.alpha = 0
        band.zPosition = 5
        band.position = CGPoint(x: -r, y: L.center.y)
        ambientLayer.addChild(band)
        let move = SKAction.moveTo(x: size.width + r, duration: 1.3)
        move.timingMode = .easeInEaseOut
        band.run(.sequence([.group([move, .sequence([.fadeAlpha(to: 0.5, duration: 0.3), .wait(forDuration: 0.6),
                                                     .fadeOut(withDuration: 0.4)])]), .removeFromParent()]))
    }

    // MARK: Opening deal

    /// The first time a fresh match (no actions yet) is shown, the cards fly out of the deck one at a time,
    /// round-robin: mine flip face up into their rows, the others' land on their fans. Display only (input waits);
    /// Reduce Motion: no deal. A move arriving mid-deal cancels it.
    func dealIfNeeded(_ s: PileUpState) {
        guard !dealing, s.actions == 0, s.winner == nil, !reduceMotion, let L = layout else { return }
        #if DEBUG
        if let d = demo, d != "deal" { return }
        #endif
        let key = "\(s.seed)-\(s.seats)-\(localSeat ?? -1)"
        guard key != dealtKey else { return }
        dealtKey = key
        let me = localSeat
        let start = me ?? 0
        let order = (1...s.seats).map { (start + $0) % s.seats }.filter { !s.removed[$0] }
        let mine = me.map { $0 < s.seats ? PileUpLook.sorted(s.hands[$0]) : [] } ?? []
        var targets: [Int: (p: CGPoint, r: CGFloat, s: CGFloat, z: CGFloat)] = [:]
        for id in mine { if let n = handNodes[id] { targets[id] = (n.position, n.zRotation, n.xScale, n.zPosition) } }
        let maxCount = order.map { s.hands[$0].count }.max() ?? 0
        guard maxCount > 0 else { return }
        dealing = true
        for n in handNodes.values { n.isHidden = true }
        for chip in chips.values { chip.setCount(0, animated: false) }
        var flights: [(Seat, Int)] = []
        for r in 0..<maxCount { for seat in order where r < s.hands[seat].count { flights.append((seat, r)) } }
        let stagger = min(0.07, 1.15 / Double(max(1, flights.count)))
        let deck = L.deck, small = L.fanW / L.pileW
        var acts: [SKAction] = []
        for (i, f) in flights.enumerated() {
            let (seat, r) = f
            acts.append(.sequence([.wait(forDuration: stagger * Double(i)), .run { [weak self] in
                guard let self, self.dealing else { return }
                if i % 2 == 0 { self.playSound(.cardSlide, volume: 0.35) }
                if seat == me {
                    guard r < mine.count, let node = self.handNodes[mine[r]], let t = targets[mine[r]] else { return }
                    let face = node.face
                    node.show(face, faceUp: false)
                    node.isHidden = false
                    node.position = self.handLayer.convert(deck, from: self)
                    node.zRotation = 0
                    node.setScale(L.pileW / L.handW)
                    node.zPosition = 1400 + CGFloat(r)
                    node.fly(to: t.p, rotation: t.r, scale: t.s, duration: 0.42) { [weak node] in node?.zPosition = t.z }
                    node.flip(to: face, duration: 0.3)
                } else if let chip = self.chips[seat] {
                    let back = self.backFlyer(at: deck, width: L.pileW)
                    back.fly(to: chip.fanPoint, rotation: chip.fanRotation, scale: small, duration: 0.36) { [weak back, weak chip] in
                        back?.removeFromParent()
                        if let chip { chip.setCount(chip.shownCount + 1, animated: true) }
                    }
                }
            }]))
        }
        run(.sequence([.group(acts), .wait(forDuration: 0.5), .run { [weak self] in self?.endDeal() }]), withKey: "pileup-deal")
    }

    private func endDeal() {
        guard dealing else { return }
        dealing = false
        flyers.forEach { $0.removeFromParent() }
        flyers = []
        for n in handNodes.values { n.isHidden = false }
        if let s = shownState ?? displayed { render(s, animated: true) }
    }

    /// Stops the deal at once (a move arrived): everything jumps to its place.
    func cancelDeal() {
        guard dealing else { return }
        removeAction(forKey: "pileup-deal")
        dealing = false
        for n in handNodes.values {
            n.isHidden = false
            if !n.isFaceUp, let f = n.face { n.show(f) }
        }
        if let s = displayed { renderSeats(s, animated: false) }
    }
}
