import UIKit
import SpriteKit

/// Move animations (my moves, live moves from others, replays, timeout entries): the card that lands flies to the pile
/// on a springy arc, draws fly from the deck to my hand or to an opponent's badge, a removed seat's cards slide back
/// under the deck; then the new state lands with its effects (Dump fill, stack pop, Reverse, skip, toasts).
extension PileUpStage {
    func chipPoint(_ seat: Seat) -> CGPoint {
        if let chip = chips[seat] { return chip.position }
        guard let L = layout else { return .zero }
        return CGPoint(x: L.area.midX, y: L.handY)
    }

    func playMove(_ move: PileUpAction, by seat: Seat, from before: PileUpState, to after: PileUpState,
                  completion: @escaping () -> Void) {
        guard let L = layout, isSetUp, demo == nil, before.seats == after.seats, after.seats == displayed?.seats else {
            render(after, animated: false)
            completion()
            return
        }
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
                node = n
                if face != n.face { n.show(face) }
            } else {
                node = PileUpCardNode(face: face, faceUp: false, width: L.pileW)
                node.position = l.fromDeck ? L.deck : chipPoint(l.seat)
                node.setScale(l.fromDeck ? 1 : 0.42)
                flyLayer.addChild(node)
                node.flip(to: face, duration: 0.34)
            }
            node.zPosition = 400
            node.fly(to: target, rotation: pose.rot, scale: L.pileW / node.cardWidth, duration: dur)
            flyers.append(node)
            phaseA = max(phaseA, dur)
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
            renderHand(after, animated: true, incomingFromDeck: incoming, stagger: stagger)
            if !incoming.isEmpty { phaseA = max(phaseA, stagger * Double(min(incoming.count - 1, 8)) + 0.54) }
        }

        // 3. Opponents: draws fly from the deck to the count badge; a removed seat's cards go back to the deck.
        for (s, chip) in chips where s < after.seats {
            let played = landed.map { !$0.fromDeck && $0.seat == s } == true ? 1 : 0
            let delta = after.hands[s].count - before.hands[s].count + played
            let badge = CGPoint(x: chip.position.x + chip.badgePoint.x, y: chip.position.y + chip.badgePoint.y)
            if delta > 0 {
                for i in 0..<min(delta, 6) {
                    let back = backFlyer(at: L.deck, width: L.pileW)
                    let delay = 0.06 * Double(i)
                    back.run(.sequence([.wait(forDuration: delay), .run { [weak back] in
                        back?.fly(to: badge, rotation: 0.2, scale: 0.3, duration: dur)
                    }, .wait(forDuration: dur * 0.75), .fadeOut(withDuration: dur * 0.25)]))
                    phaseA = max(phaseA, delay + dur)
                }
            }
            if after.removed[s] && !before.removed[s] {
                for i in 0..<min(before.hands[s].count, 5) {
                    let back = backFlyer(at: chip.position, width: L.pileW)
                    back.setScale(0.35)
                    let delay = 0.05 * Double(i)
                    back.run(.sequence([.wait(forDuration: delay), .run { [weak back] in
                        back?.fly(to: L.deck, rotation: 0, scale: 1, duration: dur)
                    }]))
                    phaseA = max(phaseA, delay + dur)
                }
            }
        }
        if after.log.contains(where: { $0.kind == .reshuffled }) {
            for (i, n) in deckNodes.enumerated() { n.run(.sequence([.wait(forDuration: 0.04 * Double(i)), .run { n.pulse(0.1) }])) }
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
                extra = PileUpDumpFill.duration + 0.05
            } else if landed {
                node.pulse(0.05)
            }
        }
        for e in after.log {
            switch e.kind {
            case .skipped: chips[e.seat]?.popSkipped()
            case .won:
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
            case .stackGrew:
                let next = after.turn == me ? "you" : name(after.turn)
                out.append("+\(after.stackTop) → \(next) · stack \(e.value)")
            case .tookStack: out.append(you ? "You took \(e.value)" : "\(who) took \(e.value)")
            case .dumpStarted: if !you { out.append("\(who) dumps \(PileUpArt.colorNames[min(3, max(0, e.value))])") }
            case .dumpEnded: if e.value > 1 { out.append(you ? "You dumped \(e.value) cards" : "\(who) dumped \(e.value) cards") }
            case .autoPlayed: if !you { out.append("\(who) drew and played") }
            case .reshuffled: out.append("Deck reshuffled")
            default: break
            }
        }
        if after.winner == nil {
            for s in 0..<after.seats where !after.removed[s] && after.hands[s].count == 1 && before.hands[s].count != 1 {
                out.append(s == me ? "Last card!" : "\(name(s)) is on the last card")
            }
        }
        return out
    }
}
