import Foundation

/// Pile Up bot: always legal, sensible, and it always finishes (it never refuses to play when stuck: drawing is
/// always available). Stacks when it can (smallest card that fits, +8 last), saves +8 otherwise, uses Dump when it
/// holds >= 2 cards of one color, dumps its best effect card last, and picks its most common color.
enum PileUpBot {
    static func action(for seat: Seat, in s: PileUpState, rng: inout SeededRandom) -> PileUpAction {
        guard s.winner == nil, seat == s.turn, seat >= 0, seat < s.seats else { return .draw }
        let hand = s.hands[seat]
        if s.pick != nil { return .pickColor(favoriteColor(hand, fallback: s.color)) }

        if let d = s.dump {
            // Shed plain cards first so the strongest effect is the LAST one (the only one that applies).
            let mine = hand.filter { PileUpCards.all[$0].color == d.color }
            guard let next = mine.min(by: { rank($0) < rank($1) }) else { return .dumpDone }
            return .play(next)
        }

        let plays = PileUpEngine.legalPlays(s)
        if s.stack > 0 {
            // Smallest draw card that fits keeps the bigger ones (and +8) for later.
            guard let c = plays.min(by: { drawRank($0) < drawRank($1) }) else { return .draw }
            return play(c, hand: hand, s)
        }
        if plays.isEmpty { return .draw }

        // Dump when a color has >= 2 cards to shed.
        if let dumpCard = plays.first(where: { PileUpCards.all[$0].kind == .dump }) {
            let (color, n) = bestColor(hand)
            if n >= 2 { return .play(dumpCard, color: color) }
        }

        let colored = plays.filter { !PileUpCards.all[$0].isWild }
        if !colored.isEmpty {
            let counts = colorCounts(hand)
            let nextSeat = nextSeatHandSize(s)
            let attack = nextSeat <= 2
            let best = colored.max { score($0, counts: counts, attack: attack) < score($1, counts: counts, attack: attack) }!
            return .play(best)
        }

        // Only wilds: plain Wild, then Dump (a color change), then +8 (saved unless the hand is small).
        let order: [PileUpKind] = [.wild, .dump, .wildDraw]
        for kind in order {
            guard let c = plays.first(where: { PileUpCards.all[$0].kind == kind }) else { continue }
            if kind == .wildDraw && hand.count > 3 && rng.chance(0.5) { return .draw }
            return play(c, hand: hand, s)
        }
        return .draw
    }

    private static func play(_ id: Int, hand: [Int], _ s: PileUpState) -> PileUpAction {
        guard PileUpCards.all[id].isWild else { return .play(id) }
        return .play(id, color: favoriteColor(hand.filter { $0 != id }, fallback: s.color))
    }

    private static func colorCounts(_ hand: [Int]) -> [Int] {
        var counts = Array(repeating: 0, count: PileUpCards.colorCount)
        for id in hand where PileUpCards.all[id].color >= 0 { counts[PileUpCards.all[id].color] += 1 }
        return counts
    }

    /// The color with the most cards (lowest index on ties) and its count.
    private static func bestColor(_ hand: [Int]) -> (Int, Int) {
        let counts = colorCounts(hand)
        var best = 0
        for c in 1..<counts.count where counts[c] > counts[best] { best = c }
        return (best, counts[best])
    }

    private static func favoriteColor(_ hand: [Int], fallback: Int) -> Int {
        let (c, n) = bestColor(hand)
        return n > 0 ? c : fallback
    }

    /// Dump order: numbers first, then Reverse, Skip, then draw cards (bigger last).
    private static func rank(_ id: Int) -> Int {
        let card = PileUpCards.all[id]
        switch card.kind {
        case .number: return 0
        case .reverse: return 1
        case .skip: return 2
        default: return 3 + card.drawValue
        }
    }

    private static func drawRank(_ id: Int) -> Int {
        let card = PileUpCards.all[id]
        return card.kind == .wildDraw ? 100 : card.drawValue
    }

    private static func nextSeatHandSize(_ s: PileUpState) -> Int {
        var i = s.turn
        for _ in 0..<s.seats {
            i = ((i + s.direction) % s.seats + s.seats) % s.seats
            if !s.removed[i] { return s.hands[i].count }
        }
        return Int.max
    }

    /// Prefer cards of the color we hold most of; attack (actions / draw cards) when the next seat is close to out,
    /// otherwise shed high numbers and keep the actions.
    private static func score(_ id: Int, counts: [Int], attack: Bool) -> Int {
        let card = PileUpCards.all[id]
        var v = counts[card.color] * 20
        switch card.kind {
        case .number: v += card.value
        case .skip, .reverse: v += attack ? 40 : 5
        case .draw: v += attack ? 50 : 2
        default: break
        }
        return v * 128 + (PileUpCards.count - id) % 128   // deterministic tie-break
    }
}
