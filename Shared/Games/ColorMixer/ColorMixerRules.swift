import Foundation

/// Color Mixer — mix the target color from five paints. Three rounds; a round's score is 0...100 (how close the mix is,
/// CIEDE2000 -> `ColorMixerScore`); the highest average after round 3 wins, equal averages = draw.
///
/// Turn order (one Move per turn, strict alternation): R1 seat 0, R1 seat 1, R2 seat 0, R2 seat 1, R3 seat 0, R3 seat 1.
/// Each seat gets its OWN target per round (`ColorMixerTargets`: same paint template, different amounts), so the second
/// player can't copy the first player's recipe from the replay.
///
/// The Move is the raw input: how much of each paint was poured (tenths of a millilitre). `apply` mixes them with the
/// spectral paint model and scores the result; nothing about the outcome travels in the move.
enum ColorMixerRules: GameRules {
    static let rounds = ColorMixerTargets.rounds
    static let seats = ColorMixerTargets.seats
    static var steps: Int { rounds * seats }
    /// Most of one paint that fits the stage's pour limit (tenths of a millilitre: 300 ml).
    static let maxPerPaint = 3000
    /// Bucket capacity (tenths of a millilitre: 500 ml).
    static let maxTotal = 5000

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// Target colors (0xRRGGBB), [round][seat].
        var targets: [[Int]]
        /// Moves made so far (0...6). Round = step / 2, seat = step % 2.
        var step: Int
        /// Round scores 0...100, [seat][round]; -1 = not played yet.
        var scores: [[Int]]
        /// The mixed colors (0xRRGGBB), [seat][round]; -1 = not played yet.
        var mixes: [[Int]]
        var result: MatchResult?
    }

    struct Move: Codable, Equatable {
        /// The step this mix is for (0...5): a stale or replayed move can't land in another round.
        var s: Int
        /// Poured amounts in tenths of a millilitre: red, yellow, blue, white, black (each 0...3000, total 1...5000).
        var r: Int
        var y: Int
        var b: Int
        var w: Int
        var k: Int

        /// Amounts in `ColorMixerPigment` order.
        var amounts: [Int] { [r, y, b, w, k] }

        init(s: Int, amounts a: [Int]) {
            self.s = s
            let v = (0..<ColorMixerPaint.count).map { a.indices.contains($0) ? a[$0] : 0 }
            r = v[0]; y = v[1]; b = v[2]; w = v[3]; k = v[4]
        }
    }

    // MARK: GameRules

    static func newMatch(_ setup: MatchSetup) -> State {
        let match = ColorMixerTargets.match(seed: setup.seed)
        return State(seed: setup.seed,
                     targets: match.map { row in row.map { Int($0.color.rgb24) } },
                     step: 0,
                     scores: Array(repeating: Array(repeating: -1, count: rounds), count: seats),
                     mixes: Array(repeating: Array(repeating: -1, count: rounds), count: seats),
                     result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil, state.step >= 0, state.step < steps else { return .illegal("game over") }
        guard wellFormed(state) else { return .illegal("bad state") }
        guard seat == seatFor(step: state.step) else { return .illegal("not your turn") }
        guard move.s == state.step else { return .illegal("wrong round") }
        var total = 0
        for a in move.amounts {
            guard a >= 0, a <= maxPerPaint else { return .illegal("amount out of range") }
            total += a                                  // each <= 3000: no overflow
        }
        guard total >= 1, total <= maxTotal else { return .illegal("bucket empty or overflowing") }
        return .ok
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        guard validate(move, by: seat, in: state) == .ok else { return s }
        let round = roundFor(step: s.step)
        let target = color(rgb: s.targets[round][seat])
        guard let mix = ColorMixerPaint.mix(move.amounts) else { return s }   // unreachable after validate
        s.scores[seat][round] = ColorMixerScore.score(target: target, mix: mix)
        s.mixes[seat][round] = Int(mix.rgb24)
        s.step += 1
        if s.step >= steps {
            let t0 = total(s, seat: 0), t1 = total(s, seat: 1)
            s.result = t0 == t1 ? .draw : .win(t0 > t1 ? 0 : 1)
        }
        return s
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        return .turn(seatFor(step: state.step))
    }

    static func scoreboard(of state: State) -> Scoreboard {
        let lines = (0..<seats).map { seat -> Scoreboard.Line in
            let played = (0..<rounds).compactMap { round in score(state, seat: seat, round: round).map { (round, $0) } }
            guard !played.isEmpty, let avg = average(state, seat: seat) else {
                return .init(score: "0", detail: "avg of \(rounds) rounds")
            }
            return .init(score: "\(avg)", detail: played.map { "R\($0.0 + 1) \($0.1)" }.joined(separator: " · "))
        }
        let status = state.result != nil ? "Game over" : "Round \(roundFor(step: state.step) + 1) of \(rounds)"
        return Scoreboard(lines: lines, status: status)
    }

    /// A human-like mix: the round's recipe at a realistic volume (20-120 ml), every paint off by a seeded error
    /// (sometimes a big slip, sometimes a stray drop of another paint), kept when it scores 70...99. Always valid.
    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let step = min(max(state.step, 0), steps - 1)
        let round = roundFor(step: step)
        let target = ColorMixerTargets.target(seed: state.seed, round: round, seat: seatFor(step: step))
        let recipe = target.recipe
        let recipeTotal = max(1, recipe.reduce(0, +))
        var best: [Int]?
        for attempt in 0..<10 {
            let volume = rng.int(in: 200...1200)                     // 20...120 ml
            let error = attempt < 7 ? rng.double(0.08, 0.45) : 0.05   // later attempts: careful
            var a = recipe.map { $0 == 0 ? 0 : max(1, Int((Double($0 * volume) / Double(recipeTotal)
                                                        * (1 + rng.jitter(error))).rounded())) }
            if attempt < 7, rng.chance(0.2) {
                // A stray drop of an unused paint.
                let unused = a.indices.filter { a[$0] == 0 }
                if !unused.isEmpty { a[rng.pick(unused)] = rng.int(in: 1...12) }
            }
            a = a.map { min(max(0, $0), maxPerPaint) }
            guard a.reduce(0, +) >= 1, let mix = ColorMixerPaint.mix(a) else { continue }
            let sc = ColorMixerScore.score(target: target.color, mix: mix)
            if best == nil { best = a }
            if (70...99).contains(sc) { best = a; break }
        }
        let amounts = best ?? recipe.map { min($0 * 10, maxPerPaint) }
        return Move(s: step, amounts: amounts)
    }

    static func fingerprint(of state: State) -> String {
        "\(phase(of: state))|\(state.seed)|\(state.step)|\(state.targets)|\(state.scores)|\(state.mixes)"
    }

    // MARK: Helpers (shared with the stage)

    static func roundFor(step: Int) -> Int { min(max(step, 0), steps - 1) / seats }
    static func seatFor(step: Int) -> Seat { min(max(step, 0), steps - 1) % seats }
    /// The step at which `seat` plays `round`.
    static func step(round: Int, seat: Seat) -> Int { round * seats + seat }

    static func wellFormed(_ s: State) -> Bool {
        s.targets.count == rounds && s.targets.allSatisfy { $0.count == seats }
            && s.scores.count == seats && s.scores.allSatisfy { $0.count == rounds }
            && s.mixes.count == seats && s.mixes.allSatisfy { $0.count == rounds }
    }

    static func color(rgb: Int) -> ColorMixerColor {
        ColorMixerColor(r: (rgb >> 16) & 0xFF, g: (rgb >> 8) & 0xFF, b: rgb & 0xFF)
    }

    static func target(_ s: State, round: Int, seat: Seat) -> ColorMixerColor? {
        guard s.targets.indices.contains(round), s.targets[round].indices.contains(seat) else { return nil }
        return color(rgb: s.targets[round][seat])
    }

    static func mix(_ s: State, seat: Seat, round: Int) -> ColorMixerColor? {
        guard s.mixes.indices.contains(seat), s.mixes[seat].indices.contains(round), s.mixes[seat][round] >= 0
        else { return nil }
        return color(rgb: s.mixes[seat][round])
    }

    static func score(_ s: State, seat: Seat, round: Int) -> Int? {
        guard s.scores.indices.contains(seat), s.scores[seat].indices.contains(round), s.scores[seat][round] >= 0
        else { return nil }
        return s.scores[seat][round]
    }

    static func roundsPlayed(_ s: State, seat: Seat) -> Int {
        (0..<rounds).filter { score(s, seat: seat, round: $0) != nil }.count
    }

    /// Sum of the round scores so far (the winner compare: both seats play the same number of rounds).
    static func total(_ s: State, seat: Seat) -> Int {
        (0..<rounds).reduce(0) { $0 + (score(s, seat: seat, round: $1) ?? 0) }
    }

    /// Average of the rounds played so far, rounded half up; nil before the first round.
    static func average(_ s: State, seat: Seat) -> Int? {
        let n = roundsPlayed(s, seat: seat)
        guard n > 0 else { return nil }
        return (2 * total(s, seat: seat) + n) / (2 * n)
    }

    /// Short verdict for a round score.
    static func verdict(_ score: Int) -> String {
        switch score {
        case 100: return "Perfect match"
        case 95...99: return "Nearly identical"
        case 90...94: return "Excellent"
        case 80...89: return "Great mix"
        case 70...79: return "Good"
        case 50...69: return "Close-ish"
        default: return "Different color"
        }
    }
}
