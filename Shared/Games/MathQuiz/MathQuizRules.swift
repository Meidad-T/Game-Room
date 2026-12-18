import Foundation

/// Math Quiz — two rounds of five mental-math questions; tap the right one of three answers as fast as you can.
/// A question's time = ms from the options appearing to the first CORRECT tap, + 2 s per wrong tap before it; no correct
/// tap by 20 s = 20 s (+ its penalties). Lowest total over both rounds wins; equal totals = draw.
///
/// The match creator picks the level (Easy / Medium / Hard) with the FIRST move (`d`, absent afterwards); it sets the
/// question templates of every round for both players.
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

    /// Difficulty, chosen by the match creator with the first move (`Move.d`): it sets every round's templates.
    enum Level: Int, Equatable, CaseIterable {
        case easy, medium, hard
        var name: String { ["Easy", "Medium", "Hard"][rawValue] }
    }
    static let defaultLevel = Level.medium.rawValue

    /// Slot templates per level and round (round 2 a little harder than round 1). Hard = three numbers each.
    enum Kind: Int, Equatable, CaseIterable {
        case eFives, eTens, eTable, eDivTen, eOnes          // 55 + 45, 110 − 10, 5 × 6, 110 ÷ 10, 3 + 104
        case eAdd, eSub, eTable2, eDiv, eHundreds           // 34 + 25, 68 − 23, 7 × 4, 18 ÷ 3, 240 + 36
        case add2, sub2, table, div1, teen                  // 47 + 28, 82 − 37, 7 × 8, 56 ÷ 7, 14 × 6
        case add3, sub3, mul2, div2, mul21                  // 186 + 147, 312 − 147, 13 × 15, 256 ÷ 16, 24 × 6
        case hAdd3, hTabPM, hPlusTab, hMixPM, hMul3         // 17 + 15 + 6, 7 × 8 − 9, 25 + 6 × 7, 84 − 27 + 15, 3 × 4 × 6
        case hAdd3b, hTeenPM, hMul3b, hDivPM, hBigTab       // 47 + 38 + 26, 17 × 4 − 31, 12 × 7 × 3, 96 ÷ 8 + 15, 250 − 7 × 8
    }

    /// [level][round] -> the 5 templates of that round.
    static let levelKinds: [[[Kind]]] = [
        [[.eFives, .eTens, .eTable, .eDivTen, .eOnes], [.eAdd, .eSub, .eTable2, .eDiv, .eHundreds]],
        [[.add2, .sub2, .table, .div1, .teen], [.add3, .sub3, .mul2, .div2, .mul21]],
        [[.hAdd3, .hTabPM, .hPlusTab, .hMixPM, .hMul3], [.hAdd3b, .hTeenPM, .hMul3b, .hDivPM, .hBigTab]],
    ]

    static func clampLevel(_ level: Int) -> Int { min(max(level, 0), Level.allCases.count - 1) }

    /// One question template, shared by both seats in a round. `op2` (+ or −) picks the variant of the kinds that have
    /// one (a × b ± c, a ± b × c, a − b + c / a + b − c, a ÷ b + c / c − a ÷ b).
    struct Slot: Equatable {
        var kind: Kind
        var op2: Op
    }

    struct Question: Equatable {
        var slot: Slot
        /// The numbers in reading order: 2 (a op b) or 3 (a op b op c). Divisions are always exact.
        var operands: [Int]
        var answer: Int
        /// 3 distinct non-negative numbers, the answer exactly once.
        var options: [Int]
        /// Index of the answer in `options`.
        var correct: Int

        /// The operators between the numbers, in reading order (× and ÷ bind before + and −).
        var ops: [Op] { MathQuizRules.ops(slot) }

        /// ["13", "×", "15"] (numbers and operators, without "= ?").
        var tokens: [String] {
            var t: [String] = []
            for (i, n) in operands.enumerated() {
                if i > 0 { t.append(ops.indices.contains(i - 1) ? ops[i - 1].symbol : "?") }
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
        /// `Level` raw value, set by the creator's first move (`defaultLevel` before it).
        var level: Int
        var result: MatchResult?
    }

    struct Move: Codable, Equatable {
        /// The step this round is for (0...3) — a stale or replayed move can't land in another round.
        var r: Int
        /// Exactly 5 entries (one per question), each a flat list of taps [option, ms, option, ms, ...]:
        /// option 0...2, ms since the options appeared (strictly ascending, first >= 250, all <= 20 000). Wrong options
        /// at most once each; the correct option at most once and only as the last tap. No correct tap = time's up.
        var t: [[Int]]
        /// Level (0 easy / 1 medium / 2 hard): the match's FIRST move only (required there), absent afterwards.
        var d: Int?

        init(r: Int, t: [[Int]], d: Int? = nil) {
            self.r = r
            self.t = t
            self.d = d
        }
    }

    // MARK: GameRules

    static func newMatch(_ setup: MatchSetup) -> State {
        func grid<T>(_ v: T) -> [[[T]]] {
            Array(repeating: Array(repeating: Array(repeating: v, count: questionsPerRound), count: rounds), count: seats)
        }
        return State(seed: setup.seed, step: 0, ms: grid(-1), wrong: grid(0), solved: grid(false), level: defaultLevel, result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil, state.step >= 0, state.step < steps else { return .illegal("game over") }
        guard wellFormed(state) else { return .illegal("bad state") }
        guard seat == seatFor(step: state.step) else { return .illegal("not your turn") }
        guard move.r == state.step else { return .illegal("wrong round") }
        if state.step == 0 {
            guard let d = move.d, d >= 0, d < Level.allCases.count else { return .illegal("choose easy, medium or hard") }
        } else if move.d != nil {
            return .illegal("the level is chosen on the first move")
        }
        guard move.t.count == questionsPerRound else { return .illegal("a round has 5 questions") }
        let qs = questions(seed: state.seed, seat: seat, round: roundFor(step: state.step), level: level(for: move, in: state))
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
        if s.step == 0 { s.level = level(for: move, in: state) }
        let qs = questions(seed: s.seed, seat: seat, round: round, level: s.level)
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
        var status = state.result != nil ? "Game over" : "Round \(roundFor(step: state.step) + 1) of \(rounds)"
        if state.step > 0 { status += " \u{00B7} \(levelName(state.level))" }
        return Scoreboard(lines: lines, status: status)
    }

    /// Plausible human play: 0.7-2.2 s per question (Easy round 1) up to 5 s (Hard round 2), sometimes a wrong tap
    /// first. On the match's first move the bot picks a level too.
    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        botMove(for: seat, in: state, rng: &rng, level: nil)
    }

    /// `level` = the level a bot creator picks (nil = random); ignored after the first move.
    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom, level pick: Int?) -> Move {
        let step = min(max(state.step, 0), steps - 1)
        let round = roundFor(step: step)
        let random = rng.int(Level.allCases.count)
        let d: Int? = state.step == 0 ? clampLevel(pick ?? random) : nil
        let level = clampLevel(d ?? state.level)
        let qs = questions(seed: state.seed, seat: seatFor(step: step), round: round, level: level)
        let t = qs.map { q -> [Int] in
            var taps: [Int] = []
            var ms = rng.int(in: 700...(2200 + round * 1000 + level * 900))
            if rng.chance(0.14) {
                taps += [(q.correct + 1 + rng.int(2)) % optionCount, ms]
                ms += rng.int(in: 350...1500)
            }
            return taps + [q.correct, min(ms, capMs)]
        }
        return Move(r: step, t: t, d: d)
    }

    static func fingerprint(of state: State) -> String {
        "\(phase(of: state))|\(state.seed)|\(state.step)|\(state.level)|\(state.ms)|\(state.wrong)|\(state.solved)"
    }

    // MARK: Helpers (shared with the stage)

    static func roundFor(step: Int) -> Int { min(max(step, 0), steps - 1) / seats }
    static func seatFor(step: Int) -> Seat { min(max(step, 0), steps - 1) % seats }

    static func wellFormed(_ s: State) -> Bool {
        func ok<T>(_ g: [[[T]]]) -> Bool {
            g.count == seats && g.allSatisfy { $0.count == rounds && $0.allSatisfy { $0.count == questionsPerRound } }
        }
        return ok(s.ms) && ok(s.wrong) && ok(s.solved) && s.level >= 0 && s.level < Level.allCases.count
    }

    /// The level a move's questions use: the move's own choice on the first move, the match's afterwards.
    static func level(for move: Move, in state: State) -> Int {
        clampLevel(state.step == 0 ? move.d ?? defaultLevel : state.level)
    }

    /// "Easy" / "Medium" / "Hard".
    static func levelName(_ level: Int) -> String { Level(rawValue: clampLevel(level))?.name ?? "Medium" }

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

    /// The operators of a slot, in reading order.
    static func ops(_ slot: Slot) -> [Op] {
        let alt: Op = slot.op2 == .sub ? .sub : .add
        switch slot.kind {
        case .eFives, .eOnes, .eAdd, .eHundreds, .add2, .add3: return [.add]
        case .eTens, .eSub, .sub2, .sub3: return [.sub]
        case .eTable, .eTable2, .table, .teen, .mul2, .mul21: return [.mul]
        case .eDivTen, .eDiv, .div1, .div2: return [.div]
        case .hAdd3, .hAdd3b: return [.add, .add]
        case .hMul3, .hMul3b: return [.mul, .mul]
        case .hTabPM, .hTeenPM: return [.mul, alt]                       // a × b ± c
        case .hPlusTab, .hBigTab: return [alt, .mul]                     // a ± b × c
        case .hMixPM: return alt == .add ? [.sub, .add] : [.add, .sub]   // a − b + c / a + b − c
        case .hDivPM: return alt == .add ? [.div, .add] : [.sub, .div]   // a ÷ b + c / c − a ÷ b
        }
    }

    /// Value with the usual precedence: × and ÷ first (left to right), then + and − (left to right). Integer division
    /// (generation only makes exact ones); ÷ 0 counts as 0.
    static func evaluate(_ o: [Int], _ ops: [Op]) -> Int {
        guard !o.isEmpty, ops.count == o.count - 1 else { return 0 }
        var terms = [o[0]], signs: [Op] = []
        for (i, op) in ops.enumerated() {
            let v = o[i + 1]
            switch op {
            case .mul: terms[terms.count - 1] *= v
            case .div: terms[terms.count - 1] = v == 0 ? 0 : terms[terms.count - 1] / v
            case .add, .sub: terms.append(v); signs.append(op)
            }
        }
        var r = terms[0]
        for (i, op) in signs.enumerated() { r = op == .add ? r + terms[i + 1] : r - terms[i + 1] }
        return r
    }

    /// Strictly left to right (the classic order-of-operations slip, used as a distractor).
    static func leftToRight(_ o: [Int], _ ops: [Op]) -> Int {
        guard !o.isEmpty, ops.count == o.count - 1 else { return 0 }
        var r = o[0]
        for (i, op) in ops.enumerated() { r = evaluate([r, o[i + 1]], [op]) }
        return r
    }

    /// The 5 slot templates of a round, in play order — the same for both seats.
    static func slots(seed: MatchSeed, round: Int, level: Int) -> [Slot] {
        let r = min(max(round, 0), rounds - 1), l = clampLevel(level)
        var g = SeededRandom(seed: seed, stream: 0x3A71_00 &+ UInt64(l * 16 + r))
        var kinds = levelKinds[l][r]
        g.shuffle(&kinds)
        return kinds.map { Slot(kind: $0, op2: g.chance(0.5) ? .add : .sub) }
    }

    /// A seat's 5 questions in a round: the round's slots with this seat's own operands (always different from the
    /// other seat's for the same slot) and its own shuffled options.
    static func questions(seed: MatchSeed, seat: Seat, round: Int, level: Int) -> [Question] {
        let r = min(max(round, 0), rounds - 1), st = seat == 1 ? 1 : 0, l = clampLevel(level)
        let slots = slots(seed: seed, round: r, level: l)
        let base = UInt64(l * 16 + r * 2)
        var g0 = SeededRandom(seed: seed, stream: 0x3A72_00 &+ base)
        let first = slots.map { operands($0, &g0) }
        var mine = first
        if st == 1 {
            var g1 = SeededRandom(seed: seed, stream: 0x3A72_00 &+ base &+ 1)
            mine = slots.enumerated().map { i, slot in
                var o = operands(slot, &g1)
                var tries = 0
                while o == first[i], tries < 24 { o = operands(slot, &g1); tries += 1 }
                if o == first[i] { o[0] += ops(slot).first == .div ? o[1] : 1 }   // never reached in practice
                return o
            }
        }
        var g = SeededRandom(seed: seed, stream: 0x3A73_00 &+ base &+ UInt64(st))
        return slots.enumerated().map { i, slot in
            let o = mine[i]
            let ans = answer(slot, o)
            let (opts, correct) = options(answer: ans, slot: slot, operands: o, &g)
            return Question(slot: slot, operands: o, answer: ans, options: opts, correct: correct)
        }
    }

    static func answer(_ slot: Slot, _ o: [Int]) -> Int { evaluate(o, ops(slot)) }

    /// Operands for a slot, in reading order. Integers only, answers >= 1 (no negatives, also mid-way), exact
    /// divisions, results <= ~450.
    static func operands(_ slot: Slot, _ g: inout SeededRandom) -> [Int] {
        func n(_ tens: ClosedRange<Int>, _ units: ClosedRange<Int>) -> Int { g.int(in: tens) * 10 + g.int(in: units) }
        func either(_ x: Int, _ y: Int) -> [Int] { g.chance(0.5) ? [x, y] : [y, x] }
        let add = slot.op2 != .sub
        switch slot.kind {
        // Easy, round 1
        case .eFives:                                // 55 + 45: two fives/tens to a round 50-150
            let t = 10 * g.int(in: 5...15)
            let a = 5 * g.int(in: 3...(t / 5 - 3))
            return [a, t - a]
        case .eTens:                                 // 110 − 10: round tens
            let a = 10 * g.int(in: 3...15)
            return [a, 10 * g.int(in: 1...min(9, a / 10 - 1))]
        case .eTable:                                // 5 × 6: 2-6 × 2-6
            return [g.int(in: 2...6), g.int(in: 2...6)]
        case .eDivTen:                               // 110 ÷ 10, 40 ÷ 5, 16 ÷ 2
            let d = [10, 10, 5, 2][g.int(4)]
            let q = g.int(in: 2...(d == 10 ? 15 : 10))
            return [d * q, d]
        case .eOnes:                                 // 3 + 104: a 1-digit to a 101-196, no carry
            let u = g.int(in: 1...6)
            let a = 100 + 10 * g.int(in: 0...9) + u
            return either(a, g.int(in: 1...(9 - u)))
        // Easy, round 2
        case .eAdd:                                  // 34 + 25: no carry
            let at = g.int(in: 1...7), au = g.int(in: 1...8)
            return [at * 10 + au, g.int(in: 1...(8 - at)) * 10 + g.int(in: 0...(9 - au))]
        case .eSub:                                  // 68 − 23: no borrow
            let at = g.int(in: 3...9), au = g.int(in: 2...9)
            return [at * 10 + au, g.int(in: 1...(at - 1)) * 10 + g.int(in: 0...au)]
        case .eTable2:                               // 7 × 4: 2-9 × 2-5, either order
            return either(g.int(in: 2...9), g.int(in: 2...5))
        case .eDiv:                                  // 18 ÷ 3: by 2-5
            let d = g.int(in: 2...5)
            return [d * g.int(in: 2...9), d]
        case .eHundreds:                             // 240 + 36: round tens 100-390 + 11-59
            return [10 * g.int(in: 10...39), n(1...5, 1...9)]
        // Medium, round 1
        case .add2:                                  // 11-69 + 11-39 (no round tens)
            return [n(1...6, 1...9), n(1...3, 1...9)]
        case .sub2:                                  // 40-99 − 11-89, answer >= 1, often with a borrow
            let at = g.int(in: 4...9)
            let a = at * 10 + g.int(in: 0...9)
            return [a, n(1...(at - 1), 1...9)]
        case .table:                                 // 3-9 × 4-9, either order
            return either(g.int(in: 3...9), g.int(in: 4...9))
        case .div1:                                  // 9-90 ÷ 3-9
            let d = g.int(in: 3...9), q = g.int(in: 3...10)
            return [d * q, d]
        case .teen:                                  // 11-19 × 3-7
            return [g.int(in: 11...19), g.int(in: 3...7)]
        // Medium, round 2
        case .add3:                                  // 101-249 + 21-159
            return [n(10...24, 1...9), n(2...15, 1...9)]
        case .sub3:                                  // 151-399 − 21-199, answer >= 11
            let a = n(15...39, 1...9)
            return [a, n(2...min(19, a / 10 - 2), 1...9)]
        case .mul2:                                  // 11-19 × 11-19 (13 × 15)
            return [g.int(in: 11...19), g.int(in: 11...19)]
        case .div2:                                  // 256 ÷ 16, 144 ÷ 12, 104 ÷ 8: divisor or quotient >= 11
            var d = g.int(in: 6...16), q = g.int(in: 6...16)
            if d < 11, q < 11 { if g.chance(0.5) { d += 5 } else { q += 5 } }
            return [d * q, d]
        case .mul21:                                 // 24 × 6: 21-39 × 3-9
            return [n(2...3, 1...9), g.int(in: 3...9)]
        // Hard, round 1 (three numbers)
        case .hAdd3:                                 // 17 + 15 + 6
            return [n(1...3, 1...9), n(1...2, 1...9), g.int(in: 3...9)]
        case .hTabPM:                                // 7 × 8 + 9, 6 × 7 − 8 (product first)
            let xy = either(g.int(in: 3...9), g.int(in: 4...9))
            let c = add ? g.int(in: 3...19) : g.int(in: 2...min(19, xy[0] * xy[1] - 1))
            return xy + [c]
        case .hPlusTab:                              // 25 + 6 × 7, 90 − 6 × 7 (× first)
            let b = g.int(in: 3...9), c = g.int(in: 3...9)
            return [add ? n(1...4, 1...9) : b * c + g.int(in: 5...40), b, c]
        case .hMixPM:                                // 84 − 27 + 15 / 45 + 28 − 19 (left to right)
            if add {
                let a = n(4...9, 1...9)
                return [a, n(1...min(5, a / 10 - 1), 1...9), g.int(in: 3...29)]
            }
            return [n(2...5, 1...9), n(1...3, 1...9), g.int(in: 3...29)]
        case .hMul3:                                 // 3 × 4 × 6: 2-4, 3-9, 2-6 in any order
            var o = [g.int(in: 2...4), g.int(in: 3...9), g.int(in: 2...6)]
            g.shuffle(&o)
            return o
        // Hard, round 2 (three numbers, bigger)
        case .hAdd3b:                                // 47 + 38 + 26
            return [n(2...6, 1...9), n(1...4, 1...9), n(1...3, 1...9)]
        case .hTeenPM:                               // 17 × 4 − 31, 13 × 6 + 27
            let a = g.int(in: 11...19), b = g.int(in: 3...7)
            return [a, b, add ? g.int(in: 11...49) : g.int(in: 11...min(49, a * b - 1))]
        case .hMul3b:                                // 12 × 7 × 3
            return [g.int(in: 11...15), g.int(in: 2...9), g.int(in: 2...3)]
        case .hDivPM:                                // 96 ÷ 8 + 15 / 50 − 72 ÷ 8 (÷ first)
            let d = g.int(in: 3...9), q = g.int(in: 3...12)
            return add ? [d * q, d, g.int(in: 11...49)] : [n(3...9, 0...9), d * q, d]
        case .hBigTab:                               // 150 + 7 × 8, 250 − 7 × 8
            return [g.int(in: 101...299), g.int(in: 6...9), g.int(in: 6...9)]
        }
    }

    /// The answer + 2 plausible distinct non-negative distractors (tens slips, ±1/±2, neighbouring table products,
    /// swapped digits, the wrong order of operations), shuffled.
    static func options(answer a: Int, slot: Slot, operands o: [Int], _ g: inout SeededRandom) -> ([Int], Int) {
        func swapped(_ v: Int) -> Int {
            let u = v % 10, t = (v / 10) % 10
            return v >= 10 && u != t && u != 0 ? v - t * 10 - u + u * 10 + t : -1
        }
        let ops = ops(slot)
        let slip = o.count > 2 ? leftToRight(o, ops) : -1
        var near: [Int], far: [Int]
        switch slot.kind {
        case .eDivTen, .eDiv, .div1, .div2:
            near = [a + 1, a - 1, a + 2, a - 2]
            far = [a + 3, a - 3, a + 10]
        case .eTable, .eTable2, .table, .teen, .mul2, .mul21:
            near = [a + o[1], a - o[1], a + o[0], a - o[0], a + 10, a - 10]
            far = [a + 1, a - 1, a + 2, a - 2, swapped(a)]
        case .eFives, .eTens:
            near = [a + 10, a - 10, a + 5, a - 5]
            far = [a + 20, a - 20, a + 1, a - 1]
        case .hMul3, .hMul3b:
            near = [a + o[0] * o[1], a - o[0] * o[1], a + o[1] * o[2], a - o[1] * o[2], a + o[0] * o[2], a - o[0] * o[2], a + 10, a - 10]
            far = [a + 1, a - 1, a + 2, a - 2, swapped(a)]
        case .hTabPM, .hTeenPM:
            near = [a + o[0], a - o[0], a + o[1], a - o[1], a + 10, a - 10]
            far = [slip, o[0] * (o[1] + (ops[1] == .add ? o[2] : -o[2])), a + 1, a - 1, a + 2, a - 2, swapped(a)]
        case .hPlusTab, .hBigTab:
            near = [a + o[1], a - o[1], a + o[2], a - o[2], a + 10, a - 10]
            far = [slip, a + 1, a - 1, a + 2, a - 2, swapped(a)]
        case .hDivPM:
            near = [a + 1, a - 1, a + 2, a - 2, a + 10, a - 10]
            far = [slip, a + 3, a - 3, swapped(a)]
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
