import Foundation

/// Pile Up — the pure game engine (no UI, no clocks, no stdlib randomness). See docs/specs/PILE_UP.md.
///
/// A thin `GameRules` adapter wraps it: `State = PileUpState`, `Move = PileUpAction`,
/// `validate` / `apply` / `phase` forward to `PileUpEngine`, `botMove` forwards to `PileUpBot`.
///
/// Piles are arrays whose END is the top (`draw.last` is drawn next, `discard.last` is face up).

/// The raw input of one move (Int fields only; maps 1:1 to the spec's Move `{k, c, col, cl}`).
/// Fields a kind doesn't use must be 0 (`validate` rejects anything else), so build moves with the factories.
struct PileUpAction: Codable, Equatable {
    /// Kind: 0 play, 1 draw, 2 pickColor, 3 dumpDone, 4 timeout (see `PileUpMoveKind`).
    var k: Int
    /// Card id 0..<123 (play only): a card the player holds.
    var c: Int
    /// Color 0...3: the chosen color when playing a wild from the hand, or for pickColor.
    var col: Int
    /// Claimant seat (timeout only): the seat whose device claimed the timeout.
    var cl: Int

    init(k: Int, c: Int = 0, col: Int = 0, cl: Int = 0) { self.k = k; self.c = c; self.col = col; self.cl = cl }

    // Compact wire form: zero fields are omitted (`{"c":45}` = play card 45, `{"k":1}` = draw), because live chains
    // are sent whole with every action and are never compacted. A missing key decodes as 0; `validate` stays strict.
    private enum CodingKeys: String, CodingKey { case k, c, col, cl }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        k = try box.decodeIfPresent(Int.self, forKey: .k) ?? 0
        c = try box.decodeIfPresent(Int.self, forKey: .c) ?? 0
        col = try box.decodeIfPresent(Int.self, forKey: .col) ?? 0
        cl = try box.decodeIfPresent(Int.self, forKey: .cl) ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        if k != 0 { try box.encode(k, forKey: .k) }
        if c != 0 { try box.encode(c, forKey: .c) }
        if col != 0 { try box.encode(col, forKey: .col) }
        if cl != 0 { try box.encode(cl, forKey: .cl) }
    }

    var kind: PileUpMoveKind? { PileUpMoveKind(rawValue: k) }
    /// For `GameRules.isTimeout`.
    var isTimeout: Bool { k == PileUpMoveKind.timeout.rawValue }

    /// Play `card` from the hand. `color` is required (0...3) for Wild / +8 / Dump and must be 0 otherwise.
    static func play(_ card: Int, color: Int = 0) -> PileUpAction { PileUpAction(k: PileUpMoveKind.play.rawValue, c: card, col: color) }
    /// Tap the deck: take the pending stack, or draw 1 (auto-played if playable).
    static let draw = PileUpAction(k: PileUpMoveKind.draw.rawValue)
    /// The color for a drawn (auto-played) wild.
    static func pickColor(_ color: Int) -> PileUpAction { PileUpAction(k: PileUpMoveKind.pickColor.rawValue, col: color) }
    /// End a Dump sequence.
    static let dumpDone = PileUpAction(k: PileUpMoveKind.dumpDone.rawValue)
    /// The idle seat ran out of time (made FOR the idle seat, claimed by `claimant`).
    static func timeout(claimant: Seat) -> PileUpAction { PileUpAction(k: PileUpMoveKind.timeout.rawValue, cl: claimant) }
}

enum PileUpMoveKind: Int, CaseIterable {
    case play = 0, draw, pickColor, dumpDone, timeout
}

/// An active Dump sequence (the same seat keeps playing cards of `color`).
struct PileUpDump: Codable, Equatable {
    var color: Int
    /// Cards dumped so far (after the Dump card itself).
    var count: Int
    /// Id of the last dumped card, -1 if none yet. Only its effect applies when the Dump ends.
    var last: Int
}

/// One thing that happened during the last action (for toasts / animations). `value` per kind:
/// played, autoPlayed, dumped: card id · drew: cards drawn · pickedColor, dumpStarted: color · skipped: 0 (`seat` is
/// the skipped seat) · reversed: new direction · stackGrew: new total · tookStack: cards drawn · dumpEnded: cards
/// dumped · timedOut: strikes now · removed: 0 · reshuffled: reshuffle count · won: 0.
enum PileUpEventKind: Int, Codable {
    case played, drew, autoPlayed, pickedColor, skipped, reversed, stackGrew, tookStack
    case dumpStarted, dumped, dumpEnded, timedOut, removed, reshuffled, won
}

struct PileUpEvent: Codable, Equatable {
    var kind: PileUpEventKind
    var seat: Seat
    var value: Int
}

struct PileUpState: Codable, Equatable {
    var seed: MatchSeed
    var seats: Int
    /// Draw pile, END = top. A removed seat's hand goes to the FRONT (bottom).
    var draw: [Int]
    /// Discard pile, END = top (the face-up card).
    var discard: [Int]
    /// Hands per seat, in the order the cards were received.
    var hands: [[Int]]
    /// The seat that must act (meaningless once `winner` is set).
    var turn: Seat
    /// +1 = seat order, -1 = reversed.
    var direction: Int
    /// Current color 0...3 (the chosen color after a wild).
    var color: Int
    /// Pending stack total (0 = no stack).
    var stack: Int
    /// Value of the top draw card in the pending stack (0 when none).
    var stackTop: Int
    /// Number of draw cards in the pending stack (they are the top `stackCards` discards).
    var stackCards: Int
    /// Active Dump sequence, if any.
    var dump: PileUpDump?
    /// A drawn wild that was auto-played (it is the top discard) and still needs its color: only pickColor is legal.
    var pick: Int?
    /// Consecutive timeouts per seat.
    var strikes: [Int]
    var removed: [Bool]
    var winner: Seat?
    var reshuffles: Int
    /// Actions applied so far.
    var actions: Int
    /// What happened during the LAST action (cleared by every apply).
    var log: [PileUpEvent]

    var isFinished: Bool { winner != nil }
    var activeSeats: [Seat] { (0..<seats).filter { !removed[$0] } }
    var topCard: PileUpCard { PileUpCards.all[discard[discard.count - 1]] }
}

enum PileUpEngine {
    static let minSeats = 2
    static let maxSeats = 8
    static let maxStrikes = 3
    /// Safety net for the message size (live chains are sent whole and every entry costs ~8 URL chars): once this many
    /// actions have been played, the match ends as soon as no Dump / color pick is open, and the active seat with
    /// the fewest cards wins (ties: the first of them in play order from the seat to act). Real games end long before.
    static let maxActions = 480

    // MARK: - Setup

    static func newGame(seed: MatchSeed, seats: Int) -> PileUpState {
        newGame(deck: PileUpCards.shuffledDeck(seed: seed), seed: seed, seats: seats)
    }

    /// Deals 7 to every seat (one at a time, seat 0 first) from a given deck order (END = top), then flips the first
    /// NUMBER card from the top to start the discard pile; actions/wilds above it go to the bottom of the draw pile one
    /// by one. `deck` must be a permutation of 0..<123 (tests use this to arrange the first flip).
    static func newGame(deck: [Int], seed: MatchSeed, seats: Int) -> PileUpState {
        let n = min(max(seats, minSeats), maxSeats)
        var pile = deck
        var hands = Array(repeating: [Int](), count: n)
        for _ in 0..<PileUpCards.handSize { for s in 0..<n { hands[s].append(pile.removeLast()) } }
        // 76 numbers vs at most 56 dealt cards: a number is always left in the pile.
        let at = pile.lastIndex { PileUpCards.all[$0].kind == .number } ?? pile.count - 1
        let flipped = Array(pile[(at + 1)...])     // bottom-to-top order; the topmost was flipped first
        pile.removeSubrange((at + 1)...)
        let start = pile.removeLast()
        pile.insert(contentsOf: flipped, at: 0)  // each flipped card went to the bottom in turn
        return PileUpState(seed: seed, seats: n, draw: pile, discard: [start], hands: hands, turn: 0, direction: 1,
                           color: max(0, PileUpCards.all[start].color), stack: 0, stackTop: 0, stackCards: 0,
                           dump: nil, pick: nil, strikes: Array(repeating: 0, count: n),
                           removed: Array(repeating: false, count: n), winner: nil, reshuffles: 0, actions: 0, log: [])
    }

    /// A hand-arranged game (tests, Lab scenes): `hands` as given, `top` face up with `color`, every other card in the
    /// draw pile in id order (END = top). Returns nil if a card is duplicated or out of range.
    static func arranged(seed: MatchSeed = MatchSeed(1), hands: [[Int]], top: Int, color: Int? = nil,
                         turn: Seat = 0) -> PileUpState? {
        let n = hands.count
        guard (minSeats...maxSeats).contains(n), let topCard = PileUpCards.card(top) else { return nil }
        var used = Array(repeating: false, count: PileUpCards.count)
        for id in hands.joined() + [top] {
            guard PileUpCards.card(id) != nil, !used[id] else { return nil }
            used[id] = true
        }
        let draw = (0..<PileUpCards.count).filter { !used[$0] }
        return PileUpState(seed: seed, seats: n, draw: draw, discard: [top], hands: hands, turn: turn, direction: 1,
                           color: color ?? max(0, topCard.color), stack: 0, stackTop: 0, stackCards: 0, dump: nil,
                           pick: nil, strikes: Array(repeating: 0, count: n), removed: Array(repeating: false, count: n),
                           winner: nil, reshuffles: 0, actions: 0, log: [])
    }

    // MARK: - Queries

    static func whoseTurn(_ s: PileUpState) -> Seat? { s.winner == nil ? s.turn : nil }
    static func isFinished(_ s: PileUpState) -> Bool { s.winner != nil }
    static func winner(_ s: PileUpState) -> Seat? { s.winner }

    static func phase(_ s: PileUpState) -> MatchPhase {
        if let w = s.winner { return .finished(.win(w)) }
        return .turn(s.turn)
    }

    static func cardCount(_ s: PileUpState) -> Int { s.draw.count + s.discard.count + s.hands.reduce(0) { $0 + $1.count } }

    /// Can the seat to act play `card` (assumed to be in its hand) right now?
    static func canPlay(_ card: PileUpCard, in s: PileUpState) -> Bool {
        if s.winner != nil || s.pick != nil { return false }
        if let d = s.dump { return !card.isWild && card.color == d.color }
        if s.stack > 0 { return card.drawValue >= s.stackTop }
        if card.isWild || card.color == s.color { return true }
        return card.sameSymbol(as: s.topCard)
    }

    /// Card ids in the acting seat's hand that may be played now (hand order).
    static func legalPlays(_ s: PileUpState) -> [Int] {
        guard s.winner == nil else { return [] }
        return s.hands[s.turn].filter { canPlay(PileUpCards.all[$0], in: s) }
    }

    /// Every legal non-timeout action for the acting seat (wilds once per color).
    static func legalActions(_ s: PileUpState) -> [PileUpAction] {
        guard s.winner == nil else { return [] }
        if s.pick != nil { return (0..<PileUpCards.colorCount).map { .pickColor($0) } }
        var out: [PileUpAction] = []
        for id in legalPlays(s) {
            if PileUpCards.all[id].isWild {
                for c in 0..<PileUpCards.colorCount { out.append(.play(id, color: c)) }
            } else {
                out.append(.play(id))
            }
        }
        out.append(s.dump != nil ? .dumpDone : .draw)
        return out
    }

    // MARK: - Validate

    /// Never traps, whatever the Ints.
    static func validate(_ a: PileUpAction, by seat: Seat, in s: PileUpState) -> MoveCheck {
        guard s.winner == nil else { return .illegal("game over") }
        guard seat >= 0, seat < s.seats, seat == s.turn, !s.removed[seat] else { return .illegal("not your turn") }
        guard let kind = a.kind else { return .illegal("unknown move") }
        switch kind {
        case .play:
            guard a.cl == 0 else { return .illegal("unexpected field") }
            guard let card = PileUpCards.card(a.c) else { return .illegal("no such card") }
            guard s.hands[seat].contains(a.c) else { return .illegal("card not in hand") }
            if card.isWild {
                guard a.col >= 0, a.col < PileUpCards.colorCount else { return .illegal("pick a color") }
            } else {
                guard a.col == 0 else { return .illegal("unexpected color") }
            }
            guard canPlay(card, in: s) else { return .illegal("can't play that now") }
        case .draw:
            guard a.c == 0, a.col == 0, a.cl == 0 else { return .illegal("unexpected field") }
            guard s.pick == nil, s.dump == nil else { return .illegal("finish your turn") }
        case .pickColor:
            guard a.c == 0, a.cl == 0 else { return .illegal("unexpected field") }
            guard s.pick != nil else { return .illegal("no color to pick") }
            guard a.col >= 0, a.col < PileUpCards.colorCount else { return .illegal("no such color") }
        case .dumpDone:
            guard a.c == 0, a.col == 0, a.cl == 0 else { return .illegal("unexpected field") }
            guard s.dump != nil else { return .illegal("not dumping") }
        case .timeout:
            guard a.c == 0, a.col == 0 else { return .illegal("unexpected field") }
            guard a.cl >= 0, a.cl < s.seats, a.cl != seat, !s.removed[a.cl] else { return .illegal("bad claimant") }
        }
        return .ok
    }

    // MARK: - Apply

    /// The state after `a` by the acting seat. Only call with actions that passed `validate` (it never traps
    /// otherwise, but the result is unspecified).
    static func apply(_ a: PileUpAction, by seat: Seat, to state: PileUpState) -> PileUpState {
        var s = state
        guard s.winner == nil, seat == s.turn, seat >= 0, seat < s.seats, let kind = a.kind else { return s }
        s.log = []
        s.actions += 1
        if kind != .timeout { s.strikes[seat] = 0 }
        switch kind {
        case .play:
            guard let card = PileUpCards.card(a.c), let i = s.hands[seat].firstIndex(of: a.c) else { return s }
            s.hands[seat].remove(at: i)
            s.discard.append(a.c)
            if s.dump != nil {
                dumpPlay(card, &s)
            } else {
                s.log.append(PileUpEvent(kind: .played, seat: seat, value: a.c))
                playFromHand(card, color: a.col, &s)
            }
        case .draw:
            drawAction(&s)
        case .pickColor:
            guard let id = s.pick else { return s }
            s.pick = nil
            resolveWild(PileUpCards.all[id], color: a.col, &s)
        case .dumpDone:
            endDump(&s)
        case .timeout:
            timeout(&s)
        }
        if s.winner == nil {
            let active = s.activeSeats
            if active.count == 1 { win(active[0], &s) }
        }
        if s.winner == nil, s.actions >= maxActions, s.dump == nil, s.pick == nil { win(fewestCards(s), &s) }
        return s
    }

    /// The active seat with the fewest cards (ties: the first of them in play order, starting at the seat to act).
    static func fewestCards(_ s: PileUpState) -> Seat {
        var best = s.turn, fewest = Int.max
        for i in 0..<s.seats {
            let seat = ((s.turn + i * s.direction) % s.seats + s.seats) % s.seats
            if !s.removed[seat] && s.hands[seat].count < fewest { best = seat; fewest = s.hands[seat].count }
        }
        return best
    }

    private static func log(_ kind: PileUpEventKind, _ seat: Seat, _ value: Int = 0, _ s: inout PileUpState) {
        s.log.append(PileUpEvent(kind: kind, seat: seat, value: value))
    }

    private static func win(_ seat: Seat, _ s: inout PileUpState) {
        s.winner = seat
        s.dump = nil
        s.pick = nil
        log(.won, seat, 0, &s)
    }

    private static func nextActive(from seat: Seat, _ s: PileUpState) -> Seat {
        var i = seat
        for _ in 0..<s.seats {
            i = ((i + s.direction) % s.seats + s.seats) % s.seats
            if !s.removed[i] { return i }
        }
        return seat
    }

    private static func advance(_ steps: Int, _ s: inout PileUpState) {
        for _ in 0..<steps { s.turn = nextActive(from: s.turn, s) }
    }

    private static func hasColor(_ color: Int, _ hand: [Int]) -> Bool {
        hand.contains { PileUpCards.all[$0].color == color }
    }

    /// The card (already on the discard pile) was played from the hand outside a Dump.
    private static func playFromHand(_ card: PileUpCard, color: Int, _ s: inout PileUpState) {
        let seat = s.turn
        if s.hands[seat].isEmpty {
            s.color = card.isWild ? color : card.color
            win(seat, &s)
            return
        }
        if card.isWild {
            resolveWild(card, color: color, &s)
        } else {
            s.color = card.color
            applyEffect(card, &s)
        }
    }

    /// A wild (played from the hand or drawn) gets its color, then its effect.
    private static func resolveWild(_ card: PileUpCard, color: Int, _ s: inout PileUpState) {
        s.color = color
        log(.pickedColor, s.turn, color, &s)
        if card.kind == .dump { startDump(color, &s) } else { applyEffect(card, &s) }
    }

    /// Skip / Reverse / +N / plain: what a card does to the turn order and the stack once it lands.
    private static func applyEffect(_ card: PileUpCard, _ s: inout PileUpState) {
        switch card.kind {
        case .number, .wild, .dump:
            advance(1, &s)
        case .skip:
            log(.skipped, nextActive(from: s.turn, s), 0, &s)
            advance(2, &s)
        case .reverse:
            s.direction = -s.direction
            log(.reversed, s.turn, s.direction, &s)
            if s.activeSeats.count == 2 {
                log(.skipped, nextActive(from: s.turn, s), 0, &s)
                advance(2, &s)
            } else {
                advance(1, &s)
            }
        case .draw, .wildDraw:
            s.stack += card.drawValue
            s.stackTop = card.drawValue
            s.stackCards += 1
            log(.stackGrew, s.turn, s.stack, &s)
            advance(1, &s)
        }
    }

    private static func startDump(_ color: Int, _ s: inout PileUpState) {
        s.dump = PileUpDump(color: color, count: 0, last: -1)
        log(.dumpStarted, s.turn, color, &s)
        if !hasColor(color, s.hands[s.turn]) { endDump(&s) }   // nothing to dump = a plain color change
    }

    /// A card of the Dump color (already on the discard pile) was dumped.
    private static func dumpPlay(_ card: PileUpCard, _ s: inout PileUpState) {
        let seat = s.turn
        s.dump?.count += 1
        s.dump?.last = card.id
        log(.dumped, seat, card.id, &s)
        if s.hands[seat].isEmpty { win(seat, &s); return }
        if !hasColor(s.dump?.color ?? -1, s.hands[seat]) { endDump(&s) }
    }

    /// Ends the Dump: only the LAST dumped card's effect applies (none dumped = color change, turn passes).
    private static func endDump(_ s: inout PileUpState) {
        guard let d = s.dump else { return }
        s.dump = nil
        log(.dumpEnded, s.turn, d.count, &s)
        if let last = PileUpCards.card(d.last) { applyEffect(last, &s) } else { advance(1, &s) }
    }

    /// Takes the top of the draw pile, reshuffling the discard pile (except its top) when the draw pile is empty.
    private static func drawOne(_ s: inout PileUpState) -> Int? {
        if s.draw.isEmpty && s.discard.count > 1 {
            let top = s.discard.removeLast()
            var pile = s.discard
            s.discard = [top]
            s.reshuffles += 1
            var rng = SeededRandom(seed: s.seed, stream: UInt64(s.reshuffles))
            rng.shuffle(&pile)
            s.draw = pile
            log(.reshuffled, s.turn, s.reshuffles, &s)
        }
        return s.draw.popLast()
    }

    /// Draws up to `n` cards into the acting seat's hand (fewer if both piles run dry). Returns how many.
    @discardableResult
    private static func drawCards(_ n: Int, _ s: inout PileUpState) -> Int {
        var got = 0
        while got < n, let id = drawOne(&s) {
            s.hands[s.turn].append(id)
            got += 1
        }
        return got
    }

    private static func takeStack(_ s: inout PileUpState) {
        let total = s.stack
        s.stack = 0
        s.stackTop = 0
        s.stackCards = 0
        let got = drawCards(total, &s)
        log(.tookStack, s.turn, got, &s)
        advance(1, &s)
    }

    private static func drawAction(_ s: inout PileUpState) {
        if s.stack > 0 { takeStack(&s); return }
        let seat = s.turn
        guard drawCards(1, &s) == 1, let id = s.hands[seat].last else {
            log(.drew, seat, 0, &s)
            advance(1, &s)
            return
        }
        log(.drew, seat, 1, &s)
        let card = PileUpCards.all[id]
        guard canPlay(card, in: s) else { advance(1, &s); return }
        s.hands[seat].removeLast()
        s.discard.append(id)
        log(.autoPlayed, seat, id, &s)
        if card.isWild {
            s.pick = id                      // the same seat now picks its color
        } else {
            s.color = card.color
            applyEffect(card, &s)
        }
    }

    /// The idle seat ran out of time: pending pick → the drawn wild keeps the current color (a drawn Dump = nothing);
    /// mid-Dump → draw 1, then the Dump ends; stack → take it; else draw 1 (no auto-play). The turn always passes
    /// (never straight back to the idle seat). Strike +1; 3 → removed.
    private static func timeout(_ s: inout PileUpState) {
        let seat = s.turn
        s.strikes[seat] += 1
        log(.timedOut, seat, s.strikes[seat], &s)
        if let id = s.pick {
            s.pick = nil
            let card = PileUpCards.all[id]
            if card.kind == .dump { advance(1, &s) } else { applyEffect(card, &s) }
        } else if s.dump != nil {
            log(.drew, seat, drawCards(1, &s), &s)
            endDump(&s)
        } else if s.stack > 0 {
            takeStack(&s)
        } else {
            log(.drew, seat, drawCards(1, &s), &s)
            advance(1, &s)
        }
        if s.turn == seat {
            // Two active seats: a dumped Skip / Reverse would hand the turn straight back to the idle seat, and then
            // nobody could ever claim it again (the match would hang). A timeout always passes the turn.
            s.log.removeAll { $0.kind == .skipped }
            advance(1, &s)
        }
        if s.strikes[seat] >= maxStrikes {
            s.removed[seat] = true
            s.draw.insert(contentsOf: s.hands[seat], at: 0)
            s.hands[seat] = []
            log(.removed, seat, 0, &s)
            if s.turn == seat { s.turn = nextActive(from: seat, s) }
        }
    }

    // MARK: - Invariants (tests, debug checks)

    /// nil if `s` is consistent, else a description of the first problem found.
    static func invariantViolation(_ s: PileUpState) -> String? {
        var seen = Array(repeating: false, count: PileUpCards.count)
        for id in s.draw + s.discard + s.hands.joined() {
            guard id >= 0, id < PileUpCards.count else { return "bad card id \(id)" }
            guard !seen[id] else { return "card \(id) twice" }
            seen[id] = true
        }
        guard cardCount(s) == PileUpCards.count else { return "card count \(cardCount(s))" }
        guard s.hands.count == s.seats, s.strikes.count == s.seats, s.removed.count == s.seats else { return "seat arrays" }
        guard !s.discard.isEmpty else { return "empty discard pile" }
        guard (0..<PileUpCards.colorCount).contains(s.color) else { return "bad color \(s.color)" }
        guard s.direction == 1 || s.direction == -1 else { return "bad direction" }
        for seat in 0..<s.seats {
            guard (0...maxStrikes).contains(s.strikes[seat]) else { return "strikes of \(seat)" }
            if s.removed[seat] && !s.hands[seat].isEmpty { return "removed seat \(seat) holds cards" }
        }
        let active = s.activeSeats
        if let w = s.winner {
            guard w >= 0, w < s.seats, !s.removed[w] else { return "bad winner" }
            guard s.hands[w].isEmpty || active == [w] || s.actions >= maxActions else { return "winner holds cards" }
            return nil
        }
        guard active.count >= 2 else { return "unfinished with \(active.count) active seats" }
        guard s.turn >= 0, s.turn < s.seats, !s.removed[s.turn] else { return "turn on inactive seat \(s.turn)" }
        for seat in active where s.hands[seat].isEmpty { return "active seat \(seat) has no cards" }
        if s.stack > 0 {
            guard s.dump == nil, s.pick == nil else { return "stack during dump/pick" }
            guard s.stackCards >= 1, s.stackCards <= s.discard.count else { return "stack cards \(s.stackCards)" }
            let cards = s.discard.suffix(s.stackCards).map { PileUpCards.all[$0] }
            guard cards.allSatisfy(\.isDrawCard) else { return "stack holds a non-draw card" }
            guard cards.reduce(0, { $0 + $1.drawValue }) == s.stack else { return "stack total \(s.stack)" }
            guard cards.last?.drawValue == s.stackTop else { return "stack top \(s.stackTop)" }
            for i in 1..<cards.count where cards[i].drawValue < cards[i - 1].drawValue { return "stack went down" }
        } else {
            guard s.stackTop == 0, s.stackCards == 0 else { return "stale stack fields" }
        }
        if let p = s.pick {
            guard s.discard.last == p, PileUpCards.all[p].isWild, s.dump == nil else { return "bad pick \(p)" }
        }
        if let d = s.dump {
            guard d.color == s.color, d.count >= 0 else { return "bad dump color" }
            guard d.last == -1 ? d.count == 0 : s.discard.last == d.last else { return "bad dump last" }
            guard hasColor(d.color, s.hands[s.turn]) else { return "dump with nothing left to dump" }
        }
        return nil
    }
}
