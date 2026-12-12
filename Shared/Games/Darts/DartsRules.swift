import Foundation

/// Darts 301 — rules.
///
/// Both players start at 301. A turn = 3 darts; each dart subtracts its score. Exactly 0 wins at once
/// (no double-out). Below 0 = BUST: the turn ends and the score reverts to the start of that turn.
/// After `maxRounds` rounds each, the lower remaining score wins (equal = draw).
///
/// A Move is the RAW throw input: the flick's release velocity as a swipe vector (sx, sy) in 1/1000 of the
/// scene height over `ms` milliseconds. apply() maps it to an aim point (slope -> sideways, release speed ->
/// height), adds a small seeded scatter and scores the landing (see DartsPhysics).
enum DartsRules: GameRules {
    static let startScore = 301
    static let dartsPerTurn = 3
    static let maxRounds = 15

    /// One dart stuck in the board.
    struct Dart: Codable, Equatable {
        /// Landing point in board units (exactly the point that was scored).
        var x: Int
        var y: Int
        /// Number (1...20, 25 bull, 0 miss) and multiplier (0...3).
        var n: Int
        var m: Int
        var hit: DartsHit { DartsHit(n: n, m: m) }
        var score: Int { n * m }
    }

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// Remaining points per seat (live: includes darts already thrown this turn).
        var remaining: [Int]
        /// Remaining points of `next` at the start of the current turn (restored on a bust).
        var turnStart: Int
        /// Seat to throw.
        var next: Seat
        /// Current round, 1...maxRounds (a round = one turn per seat).
        var round: Int
        /// Darts already thrown in the current turn (0...2).
        var dartInTurn: Int
        /// Per seat: darts of the current (or most recent) turn. Cleared when that seat starts a new turn.
        var darts: [[Dart]]
        /// Per seat: did the most recent turn bust?
        var busted: [Bool]
        /// Darts thrown in the whole match (selects the scatter random stream of the next dart).
        var thrown: Int
        var result: MatchResult?
    }

    struct Move: Codable, Equatable {
        /// Release velocity of the flick as a swipe vector in 1/1000 of the scene height, + = right. -1500...1500.
        var sx: Int
        /// Upward component, 1/1000 of the scene height. 30...1500.
        var sy: Int
        /// Milliseconds the vector was measured over (the stage sends 80). 20...1500.
        var ms: Int
    }

    // MARK: GameRules

    static func newMatch(_ setup: MatchSetup) -> State {
        let seats = max(2, setup.seats)
        return State(seed: setup.seed, remaining: Array(repeating: startScore, count: seats), turnStart: startScore,
                     next: 0, round: 1, dartInTurn: 0, darts: Array(repeating: [], count: seats),
                     busted: Array(repeating: false, count: seats), thrown: 0, result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil else { return .illegal("game over") }
        guard seat == state.next else { return .illegal("not your turn") }
        guard state.dartInTurn >= 0, state.dartInTurn < dartsPerTurn else { return .illegal("no darts left") }
        // Range checks first (no abs(): abs(Int.min) traps, and a forged message must never crash the receiver).
        // After them every product below is < 2^31, so the speed check can't overflow.
        let P = DartsPhysics.self
        guard P.msRange.contains(move.ms) else { return .illegal("flick duration out of range") }
        guard P.syRange.contains(move.sy) else { return .illegal("flick must go up") }
        guard P.sxRange.contains(move.sx) else { return .illegal("flick too wide") }
        let maxLen = P.maxFlickSpeed * move.ms
        guard move.sx * move.sx + move.sy * move.sy <= maxLen * maxLen else { return .illegal("faster than a finger") }
        return .ok
    }

    /// The throw this move produces in `state` (same function the stage uses to animate it).
    static func simulate(_ move: Move, in state: State) -> DartsThrow {
        DartsPhysics.simulateThrow(sx: move.sx, sy: move.sy, ms: move.ms, seed: state.seed, dart: state.thrown)
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        guard s.result == nil, seat == s.next else { return s }
        let t = simulate(move, in: s)
        s.thrown += 1
        if s.dartInTurn == 0 {
            s.darts[seat] = []
            s.busted[seat] = false
            s.turnStart = s.remaining[seat]
        }
        s.darts[seat].append(Dart(x: t.x, y: t.y, n: t.hit.n, m: t.hit.m))
        let left = s.remaining[seat] - t.hit.score
        if left == 0 {
            s.remaining[seat] = 0
            s.dartInTurn += 1
            s.result = .win(seat)
            return s
        }
        if left < 0 {
            s.remaining[seat] = s.turnStart
            s.busted[seat] = true
            endTurn(&s)
            return s
        }
        s.remaining[seat] = left
        s.dartInTurn += 1
        if s.dartInTurn >= dartsPerTurn { endTurn(&s) }
        return s
    }

    private static func endTurn(_ s: inout State) {
        let seats = s.remaining.count
        let seat = s.next
        if seat == seats - 1 {
            if s.round >= maxRounds {
                let best = s.remaining.min() ?? 0
                let leaders = s.remaining.indices.filter { s.remaining[$0] == best }
                s.result = leaders.count == 1 ? .win(leaders[0]) : .draw
                s.dartInTurn = 0
                return
            }
            s.round += 1
        }
        s.next = (seat + 1) % seats
        s.dartInTurn = 0
        s.turnStart = s.remaining[s.next]
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        return .turn(state.next)
    }

    static func scoreboard(of state: State) -> Scoreboard {
        let lines = state.remaining.indices.map { seat -> Scoreboard.Line in
            Scoreboard.Line(score: "\(state.remaining[seat])", detail: turnDetail(state, seat: seat))
        }
        let status: String
        if state.result != nil {
            status = isCheckout(state) ? "Checkout • Round \(state.round)" : "\(maxRounds) rounds played"
        } else {
            status = "Round \(state.round) • Dart \(state.dartInTurn + 1) of \(dartsPerTurn)"
        }
        return Scoreboard(lines: lines, status: status)
    }

    static func fingerprint(of state: State) -> String {
        var s = "\(phase(of: state))|r\(state.round)|d\(state.dartInTurn)|t\(state.thrown)|"
        s += state.remaining.map(String.init).joined(separator: ",")
        for seat in state.darts.indices {
            s += "|" + state.darts[seat].map { "\($0.x):\($0.y):\($0.n)x\($0.m)" }.joined(separator: ",")
            s += state.busted[seat] ? "B" : ""
        }
        return s
    }

    // MARK: Helpers for the stage / HUD

    /// "T20 5 D3", with " BUST" appended after a bust. nil before the seat's first dart.
    static func turnDetail(_ state: State, seat: Seat) -> String? {
        guard seat < state.darts.count, !state.darts[seat].isEmpty else { return nil }
        var s = state.darts[seat].map { $0.hit.label }.joined(separator: " ")
        if state.busted[seat] { s += " BUST" }
        return s
    }

    /// True when the match ended by someone reaching exactly 0.
    static func isCheckout(_ state: State) -> Bool { state.result != nil && state.remaining.contains(0) }

    /// The darts that are currently in the board: the active turn's darts, the winning (checkout) turn's,
    /// or — after the round cap — the match's final turn (thrown by `next`, which the cap leaves unchanged).
    static func boardDarts(_ state: State) -> (seat: Seat, darts: [Dart]) {
        if case .win(let w)? = state.result, isCheckout(state) { return (w, state.darts[w]) }
        if state.result != nil { return (state.next, state.darts[state.next]) }
        if state.dartInTurn > 0 { return (state.next, state.darts[state.next]) }
        return (state.next, [])
    }

    /// Points scored so far in the current turn of `next` (0 at the start of a turn).
    static func turnTotal(_ state: State) -> Int {
        let b = boardDarts(state)
        return b.darts.reduce(0) { $0 + $1.score }
    }

    /// Did throw `t` by `seat` bust (score more than what was left)?
    static func isBust(_ t: DartsThrow, by seat: Seat, in before: State) -> Bool {
        seat < before.remaining.count && t.hit.score > before.remaining[seat]
    }

    /// Darts left in the current turn.
    static func dartsLeft(_ state: State) -> Int { state.result == nil ? dartsPerTurn - state.dartInTurn : 0 }

    /// True when `after` started a new turn (the board should be cleared once the last dart has landed).
    static func turnEnded(from before: State, to after: State) -> Bool {
        after.result != nil || after.dartInTurn == 0
    }

    // MARK: Bot

    /// Bot hand error per dart: stroke slope sd (dx/dy) and relative release-speed sd, each drawn per dart.
    static let botRatioSigma = (0.03, 0.05)
    static let botSpeedSigma = (0.06, 0.08)

    /// Picks a sensible bed: treble 20 while far out, then checkout-minded targets.
    static func botTarget(remaining rem: Int, rng: inout SeededRandom) -> (n: Int, m: Int) {
        if rem > 60 { return rng.chance(0.12) ? (19, 3) : (20, 3) }
        if rem == 50 { return (25, 2) }
        if rem <= 20 { return (rem, 1) }
        if rem % 3 == 0 && rem / 3 <= 20 { return (rem / 3, 3) }
        if rem % 2 == 0 && rem / 2 <= 20 { return (rem / 2, 2) }
        if rem > 40 { return (rem - 40, 1) }   // leave 40 (double 20)
        return (rem - 20, 1)                    // leave 20
    }

    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let rem = seat < state.remaining.count ? state.remaining[seat] : startScore
        let bed = botTarget(remaining: rem, rng: &rng)
        // The flick that would land on the bed's center, then a human hand: a slightly-off stroke angle and
        // a slightly-off release speed (roughly Gaussian).
        let ideal = DartsPhysics.flick(toward: DartsPhysics.target(n: bed.n, m: bed.m))
        let ratioSigma = rng.double(botRatioSigma.0, botRatioSigma.1)
        let speedSigma = rng.double(botSpeedSigma.0, botSpeedSigma.1)
        func gauss() -> Double { (rng.unit() + rng.unit() + rng.unit() - 1.5) * 2 }
        let ratio = ideal.ratio + gauss() * ratioSigma
        let speed = ideal.speed * max(0.5, 1 + gauss() * speedSigma)
        let w = DartsPhysics.swipe(ratio: ratio, speed: speed)
        return Move(sx: w.sx, sy: w.sy, ms: w.ms)
    }
}
