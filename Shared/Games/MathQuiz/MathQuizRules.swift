import Foundation

/// Math Quiz — two rounds of five mental-math questions; tap the right one of three answers as fast as you can.
/// A question's time = ms from the options appearing to the first CORRECT tap, + 2 s per wrong tap before it; no correct
/// tap by 20 s = 20 s (+ its penalties). Lowest total over both rounds wins; equal totals = draw.
///
/// Turn order (one Move per turn = the whole 5-question round, strict alternation): R1 seat 0, R1 seat 1, R2 seat 0,
/// R2 seat 1. Fairness without memorizing the friend's replay: per round the seed picks 5 SLOT templates (operation +
/// difficulty, in the same order for both seats); each seat gets its OWN operands for every slot.
///
/// The Move is the raw input: per question the taps {option index, ms since the options appeared}. The stage measures
/// the times (self-reported, like every timing game — see NOTES.md); the rules range-check them and compute the score.
enum MathQuizRules: GameRules {
    static let rounds = 2
    static let questionsPerRound = 5
    static let seats = 2
    static var steps: Int { rounds * seats }
    static let optionCount = 3
    /// No correct tap by this time (ms since the options appeared): the question counts this much (+ its penalties).
    static let capMs = 20_000
    /// Added for every wrong tap.
    static let penaltyMs = 2_000
    /// Human floor for the first tap of a question (reading 3 numbers takes longer than this).
    static let minFirstTapMs = 250
    /// At most every option once (2 wrong + the right one).
    static let maxTaps = 3

    // MARK: Questions

    enum Op: Int, Equatable {
        case add, sub, mul, div
        var symbol: String { ["+", "\u{2212}", "\u{00D7}", "\u{00F7}"][rawValue] }
    }

    /// Slot templates: round 1 = warm-up mix, round 2 = harder.
    enum Kind: Int, Equatable, CaseIterable {
        case add2, sub2, table, div1, teen          // 47 + 28, 82 − 37, 7 × 8, 56 ÷ 7, 14 × 6
        case add3, sub3, mul2, div2, multi          // 186 + 147, 312 − 147, 13 × 15, 144 ÷ 12, 6 × 7 + 8
    }

    static let roundKinds: [[Kind]] = [[.add2, .sub2, .table, .div1, .teen], [.add3, .sub3, .mul2, .div2, .multi]]

    /// One question template, shared by both seats in a round (`op2` is only used by `.multi`: + or −).
    struct Slot: Equatable {
        var kind: Kind
        var op2: Op
    }

    struct Question: Equatable {
        var slot: Slot
        /// 2 operands (a op b), or 3 for `.multi` (a × b op2 c). Division: [dividend, divisor], always exact.
        var operands: [Int]
        var answer: Int
        /// 3 distinct non-negative numbers, the answer exactly once.
        var options: [Int]
        /// Index of the answer in `options`.
        var correct: Int

        var ops: [Op] {
            switch slot.kind {
            case .add2, .add3: return [.add]
            case .sub2, .sub3: return [.sub]
            case .table, .teen, .mul2: return [.mul]
            case .div1, .div2: return [.div]
            case .multi: return [.mul, slot.op2]
            }
        }

        /// ["13", "×", "15"] (numbers and operators, without "= ?").
        var tokens: [String] {
            var t: [String] = []
            for (i, n) in operands.enumerated() {
                if i > 0 { t.append(ops[min(i - 1, ops.count - 1)].symbol) }
                t.append("\(n)")
            }
            return t
        }

        /// "13 × 15".
        var text: String { tokens.joined(separator: " ") }
    }

    // MARK: State / Move

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// Moves made so far (0...4). Round = step / 2, seat = step % 2.
        var step: Int
        /// Question time in ms (hundredths precision), [seat][round][question]: the first correct tap, or `capMs` if
        /// none. -1 = not played yet. Penalties are separate (`wrong`).
        var ms: [[[Int]]]
        /// Wrong taps per question (each adds `penaltyMs`).
        var wrong: [[[Int]]]
        /// The question was answered (a correct tap); false = time's up / interrupted.
        var solved: [[[Bool]]]
        var result: MatchResult?
    }

    struct Move: Codable, Equatable {
        /// The step this round is for (0...3) — a stale or replayed move can't land in another round.
        var r: Int
        /// Exactly 5 entries (one per question), each a flat list of taps [option, ms, option, ms, ...]:
        /// option 0...2, ms since the options appeared (strictly ascending, first >= 250, all <= 20 000). Wrong options
        /// at most once each; the correct option at most once and only as the last tap. No correct tap = time's up.
        var t: [[Int]]
    }

    // MARK: GameRules

    static func newMatch(_ setup: MatchSetup) -> State {
        func grid<T>(_ v: T) -> [[[T]]] {
            Array(repeating: Array(repeating: Array(repeating: v, count: questionsPerRound), count: rounds), count: seats)
        }
        return State(seed: setup.seed, step: 0, ms: grid(-1), wrong: grid(0), solved: grid(false), result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil, state.step >= 0, state.step < steps else { return .illegal("game over") }
        guard wellFormed(state) else { return .illegal("bad state") }
        guard seat == seatFor(step: state.step) else { return .illegal("not your turn") }
        guard move.r == state.step else { return .illegal("wrong round") }
        guard move.t.count == questionsPerRound else { return .illegal("a round has 5 questions") }
        let qs = questions(seed: state.seed, seat: seat, round: roundFor(step: state.step))
        for (i, taps) in move.t.enumerated() {
            if let why = check(taps, correct: qs[i].correct) { return .illegal(why) }
        }
        return .ok
    }

    /// Why a question's taps are impossible for a real player (nil = fine). Comparisons only (never traps).
    static func check(_ taps: [Int], correct: Int) -> String? {
        guard taps.count % 2 == 0, taps.count <= maxTaps * 2 else { return "bad tap list" }
        var used = [false, false, false]
        var last = 0
        var solved = false
        var k = 0
        while k < taps.count {
            let o = taps[k], ms = taps[k + 1]
            guard o >= 0, o < optionCount else { return "bad option" }
            guard ms >= 0, ms <= capMs else { return "tap time out of range" }
            if k == 0 {
                guard ms >= minFirstTapMs else { return "tap faster than a human" }
            } else {
                guard ms > last else { return "taps out of order" }
            }
            guard !solved else { return "tap after the right answer" }
            guard !used[o] else { return "same option tapped twice" }
            used[o] = true
            if o == correct { solved = true }
            last = ms
            k += 2
        }
        return nil
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        guard validate(move, by: seat, in: state) == .ok else { return s }
        let round = roundFor(step: s.step)
        let qs = questions(seed: s.seed, seat: seat, round: round)
        for (i, taps) in move.t.enumerated() {
            let r = score(taps, correct: qs[i].correct)
            s.ms[seat][round][i] = r.ms
            s.wrong[seat][round][i] = r.wrong
            s.solved[seat][round][i] = r.solved
        }
        s.step += 1
        if s.step >= steps {
            let t0 = total(s, seat: 0), t1 = total(s, seat: 1)
            s.result = t0 == t1 ? .draw : .win(t0 < t1 ? 0 : 1)
        }
        return s
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        return .turn(seatFor(step: state.step))
    }

    static func scoreboard(of state: State) -> Scoreboard {
        let lines = (0..<seats).map { seat -> Scoreboard.Line in
            let played = (0..<rounds).filter { roundTotal(state, seat: seat, round: $0) != nil }
            guard let last = played.last, let rt = roundTotal(state, seat: seat, round: last) else {
                return .init(score: "0.00", detail: "lowest wins")
            }
            return .init(score: format(total(state, seat: seat)), detail: "R\(last + 1) \(format(rt))")
        }
        let status = state.result != nil ? "Game over" : "Round \(roundFor(step: state.step) + 1) of \(rounds)"
        return Scoreboard(lines: lines, status: status)
    }

    /// Plausible human play: 0.7-2.6 s per question in round 1, up to 4 s in round 2, sometimes a wrong tap first.
    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let step = min(max(state.step, 0), steps - 1)
        let round = roundFor(step: step)
        let qs = questions(seed: state.seed, seat: seatFor(step: step), round: round)
        let t = qs.map { q -> [Int] in
            var taps: [Int] = []
            var ms = rng.int(in: 700...(2600 + round * 1400))
            if rng.chance(0.14) {
                taps += [(q.correct + 1 + rng.int(2)) % optionCount, ms]
                ms += rng.int(in: 350...1500)
            }
            return taps + [q.correct, min(ms, capMs)]
        }
        return Move(r: step, t: t)
    }

    static func fingerprint(of state: State) -> String {
        "\(phase(of: state))|\(state.seed)|\(state.step)|\(state.ms)|\(state.wrong)|\(state.solved)"
    }

    // MARK: Helpers (shared with the stage)

    static func roundFor(step: Int) -> Int { min(max(step, 0), steps - 1) / seats }
    static func seatFor(step: Int) -> Seat { min(max(step, 0), steps - 1) % seats }

    static func wellFormed(_ s: State) -> Bool {
        func ok<T>(_ g: [[[T]]]) -> Bool {
            g.count == seats && g.allSatisfy { $0.count == rounds && $0.allSatisfy { $0.count == questionsPerRound } }
        }
        return ok(s.ms) && ok(s.wrong) && ok(s.solved)
    }

    /// Score of one question's (validated) taps: the first correct tap's ms (to hundredths), wrong taps, answered.
    static func score(_ taps: [Int], correct: Int) -> (ms: Int, wrong: Int, solved: Bool) {
        var wrong = 0
        var k = 0
        while k + 1 < taps.count {
            if taps[k] == correct { return (hundredths(taps[k + 1]), wrong, true) }
            wrong += 1
            k += 2
        }
        return (capMs, wrong, false)
    }

    /// ms rounded to the hundredth (so the shown round times always add up to the shown total).
    static func hundredths(_ ms: Int) -> Int { (min(max(ms, 0), capMs) + 5) / 10 * 10 }

    /// Points of one question in ms (time + penalties); nil = not played.
    static func points(_ s: State, seat: Seat, round: Int, question: Int) -> Int? {
        guard s.ms.indices.contains(seat), s.ms[seat].indices.contains(round),
              s.ms[seat][round].indices.contains(question), s.ms[seat][round][question] >= 0 else { return nil }
        return s.ms[seat][round][question] + s.wrong[seat][round][question] * penaltyMs
    }

    /// A round's total in ms; nil = not played.
    static func roundTotal(_ s: State, seat: Seat, round: Int) -> Int? {
        var sum = 0
        for q in 0..<questionsPerRound {
            guard let p = points(s, seat: seat, round: round, question: q) else { return nil }
            sum += p
        }
        return sum
    }

    /// Sum of the rounds played (ms).
    static func total(_ s: State, seat: Seat) -> Int {
        (0..<rounds).reduce(0) { $0 + (roundTotal(s, seat: seat, round: $1) ?? 0) }
    }

    /// ms -> "9.82" (seconds, 2 decimals).
    static func format(_ ms: Int) -> String {
        let h = (max(0, ms) + 5) / 10
        let frac = h % 100
        return "\(h / 100).\(frac < 10 ? "0" : "")\(frac)"
    }

    // MARK: Generation (deterministic, from the seed)

    /// The 5 slot templates of a round, in play order — the same for both seats.
    static func slots(seed: MatchSeed, round: Int) -> [Slot] {
        let r = min(max(round, 0), rounds - 1)
        var g = SeededRandom(seed: seed, stream: 0x3A71_00 &+ UInt64(r))
        var kinds = roundKinds[r]
        g.shuffle(&kinds)
        let op2: Op = g.chance(0.5) ? .add : .sub
        return kinds.map { Slot(kind: $0, op2: op2) }
    }

    /// A seat's 5 questions in a round: the round's slots with this seat's own operands (always different from the
    /// other seat's for the same slot) and its own shuffled options.
    static func questions(seed: MatchSeed, seat: Seat, round: Int) -> [Question] {
        let r = min(max(round, 0), rounds - 1), st = seat == 1 ? 1 : 0
        let slots = slots(seed: seed, round: r)
        var g0 = SeededRandom(seed: seed, stream: 0x3A72_00 &+ UInt64(r * 2))
        let first = slots.map { operands($0, &g0) }
        var mine = first
        if st == 1 {
            var g1 = SeededRandom(seed: seed, stream: 0x3A72_00 &+ UInt64(r * 2 + 1))
            mine = slots.enumerated().map { i, slot in
                var o = operands(slot, &g1)
                var tries = 0
                while o == first[i], tries < 24 { o = operands(slot, &g1); tries += 1 }
                if o == first[i] { o[0] += slot.kind == .div1 || slot.kind == .div2 ? o[1] : 1 }   // never reached in practice
                return o
            }
        }
        var g = SeededRandom(seed: seed, stream: 0x3A73_00 &+ UInt64(r * 2 + st))
        return slots.enumerated().map { i, slot in
            let o = mine[i]
            let ans = answer(slot, o)
            let (opts, correct) = options(answer: ans, slot: slot, operands: o, &g)
            return Question(slot: slot, operands: o, answer: ans, options: opts, correct: correct)
        }
    }

    static func answer(_ slot: Slot, _ o: [Int]) -> Int {
        switch slot.kind {
        case .add2, .add3: return o[0] + o[1]
        case .sub2, .sub3: return o[0] - o[1]
        case .table, .teen, .mul2: return o[0] * o[1]
        case .div1, .div2: return o[1] == 0 ? 0 : o[0] / o[1]
        case .multi: return slot.op2 == .sub ? o[0] * o[1] - o[2] : o[0] * o[1] + o[2]
        }
    }

    /// Operands for a slot. Integers only, non-negative answers, exact divisions, results <= ~400.
    static func operands(_ slot: Slot, _ g: inout SeededRandom) -> [Int] {
        func n(_ tens: ClosedRange<Int>, _ units: ClosedRange<Int>) -> Int { g.int(in: tens) * 10 + g.int(in: units) }
        switch slot.kind {
        case .add2:                                  // 11-69 + 11-39 (no round tens)
            return [n(1...6, 1...9), n(1...3, 1...9)]
        case .sub2:                                  // 40-99 − 11-89, answer >= 1, often with a borrow
            let at = g.int(in: 4...9)
            let a = at * 10 + g.int(in: 0...9)
            return [a, n(1...(at - 1), 1...9)]
        case .table:                                 // 3-9 × 4-9, either order
            let x = g.int(in: 3...9), y = g.int(in: 4...9)
            return g.chance(0.5) ? [x, y] : [y, x]
        case .div1:                                  // 9-90 ÷ 3-9
            let d = g.int(in: 3...9), q = g.int(in: 3...10)
            return [d * q, d]
        case .teen:                                  // 11-19 × 3-7
            return [g.int(in: 11...19), g.int(in: 3...7)]
        case .add3:                                  // 101-249 + 21-159
            return [n(10...24, 1...9), n(2...15, 1...9)]
        case .sub3:                                  // 151-399 − 21-199, answer >= 11
            let a = n(15...39, 1...9)
            return [a, n(2...min(19, a / 10 - 2), 1...9)]
        case .mul2:                                  // 11-19 × 11-19 (13 × 15)
            return [g.int(in: 11...19), g.int(in: 11...19)]
        case .div2:                                  // 144 ÷ 12, 96 ÷ 8: divisor or quotient >= 11
            var d = g.int(in: 6...15), q = g.int(in: 6...15)
            if d < 11, q < 11 { if g.chance(0.5) { d += 5 } else { q += 5 } }
            return [d * q, d]
        case .multi:                                 // 6 × 7 + 8, 7 × 8 − 9
            let x = g.int(in: 3...9), y = g.int(in: 4...9)
            let c = slot.op2 == .sub ? g.int(in: 2...min(19, x * y - 1)) : g.int(in: 3...19)
            return [x, y, c]
        }
    }

    /// The answer + 2 plausible distinct non-negative distractors (tens slips, ±1/±2, neighbouring table products,
    /// swapped digits, the wrong order of operations), shuffled.
    static func options(answer a: Int, slot: Slot, operands o: [Int], _ g: inout SeededRandom) -> ([Int], Int) {
        func swapped(_ v: Int) -> Int {
            let u = v % 10, t = (v / 10) % 10
            return v >= 10 && u != t && u != 0 ? v - t * 10 - u + u * 10 + t : -1
        }
        var near: [Int], far: [Int]
        switch slot.kind {
        case .div1, .div2:
            near = [a + 1, a - 1, a + 2, a - 2]
            far = [a + 3, a - 3, a + 10]
        case .table, .teen, .mul2:
            near = [a + o[1], a - o[1], a + o[0], a - o[0], a + 10, a - 10]
            far = [a + 1, a - 1, a + 2, a - 2, swapped(a)]
        case .multi:
            let order = slot.op2 == .add ? o[0] * (o[1] + o[2]) : (o[1] > o[2] ? o[0] * (o[1] - o[2]) : -1)
            near = [a + o[0], a - o[0], a + 10, a - 10, a + 1, a - 1]
            far = [order, a + 2, a - 2, swapped(a)]
        default:
            near = [a + 10, a - 10, a + 1, a - 1, a + 2, a - 2]
            far = [swapped(a), a + 9, a - 9, a + 11, a - 11, a + 20]
        }
        g.shuffle(&near)
        g.shuffle(&far)
        var picked: [Int] = []
        func take(_ list: [Int]) {
            guard picked.count < optionCount - 1 else { return }
            // Close enough to be tempting (a far-off number is a giveaway): within max(20, half the answer).
            let reach = max(20, a / 2)
            if let v = list.first(where: { $0 >= 1 && $0 != a && $0 - a <= reach && a - $0 <= reach && !picked.contains($0) }) {
                picked.append(v)
            }
        }
        take(near)
        take(g.chance(0.6) ? near : far)
        take(near + far)
        var k = 1
        while picked.count < optionCount - 1 { take([a + k]); k += 1 }
        var opts = [a] + picked
        g.shuffle(&opts)
        return (opts, opts.firstIndex(of: a) ?? 0)
    }
}
