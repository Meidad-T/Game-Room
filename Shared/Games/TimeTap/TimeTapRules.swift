import Foundation

/// TimeTap — stop the clock at exactly the target time. Two rounds (clock visible), lowest total miss wins; equal
/// totals after round 2 -> a TIEBREAKER round with the clock hidden from GO.
///
/// Turn order (one Move per turn, strict alternation): R1 seat 0, R1 seat 1, R2 seat 0, R2 seat 1, and only on a tie
/// TB seat 0, TB seat 1. Both players get the SAME target in a round (from the seed). A round's points = how far the
/// press was from the target, in hundredths of a second (early and late count the same). Lowest total (incl. the
/// tiebreaker) wins; still equal after the tiebreaker = draw.
///
/// The Move is the raw input: the press time in ms since GO. The stage measures it (self-reported, like every
/// timing game — see NOTES.md); the rules only range-check it and compute the miss.
enum TimeTapRules: GameRules {
    /// Rounds including the tiebreaker (the state's per-round arrays have this size).
    static let rounds = 3
    /// Regular rounds (clock visible); the tiebreaker is round index 2, played only on equal totals.
    static let regularRounds = 2
    static let tiebreakerRound = 2
    static let seats = 2
    /// Most moves a match can take (with the tiebreaker).
    static var steps: Int { rounds * seats }
    /// Moves without a tiebreaker.
    static var regularSteps: Int { regularRounds * seats }
    /// Pressing nothing for this long after the target ends the round (score capped at 5.00).
    static let capAfterTargetMs = 5000
    /// Target ranges per round, in hundredths of a second: any value from 0.50 s to 15.00 s (e.g. 1.74, 11.03).
    static let targetRanges: [ClosedRange<Int>] = Array(repeating: 50...1500, count: 3)
    /// A miss this small (hundredths) is "PERFECT!".
    static let perfectPoints = 1

    enum Visibility: Equatable {
        /// The running clock is visible the whole round (rounds 1 and 2).
        case visible
        /// The clock is hidden from GO (the tiebreaker).
        case blind
    }

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// Target per round, hundredths of a second.
        var targets: [Int]
        /// Moves made so far (0...4, or 0...6 with a tiebreaker). Round = step / 2, seat = step % 2.
        var step: Int
        /// Press time in ms since GO, [seat][round]; -1 = not played yet.
        var press: [[Int]]
        /// Signed miss in hundredths, [seat][round] (negative = early). 0 when not played.
        var offset: [[Int]]
        var result: MatchResult?
    }

    struct Move: Codable, Equatable {
        /// The step this press is for (0...3, 4...5 in a tiebreaker) — a stale or replayed move can't land in another round.
        var r: Int
        /// Press time in ms since GO, 0...(target + 5000).
        var p: Int
    }

    // MARK: GameRules

    static func newMatch(_ setup: MatchSetup) -> State {
        State(seed: setup.seed, targets: targets(for: setup.seed), step: 0,
              press: Array(repeating: Array(repeating: -1, count: rounds), count: seats),
              offset: Array(repeating: Array(repeating: 0, count: rounds), count: seats), result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil, state.step >= 0, state.step < steps else { return .illegal("game over") }
        guard state.targets.count == rounds, state.press.count == seats else { return .illegal("bad state") }
        guard state.press.allSatisfy({ $0.count == rounds }), state.offset.count == seats,
              state.offset.allSatisfy({ $0.count == rounds }) else { return .illegal("bad state") }
        guard state.step < regularSteps || regularTotal(state, seat: 0) == regularTotal(state, seat: 1)
        else { return .illegal("no tiebreaker") }
        guard seat == seatFor(step: state.step) else { return .illegal("not your turn") }
        guard move.r == state.step else { return .illegal("wrong round") }
        let cap = capMs(state, round: roundFor(step: state.step))
        guard move.p >= 0, move.p <= cap else { return .illegal("press time out of range") }
        return .ok
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        guard validate(move, by: seat, in: state) == .ok else { return s }
        let round = roundFor(step: s.step)
        s.press[seat][round] = move.p
        s.offset[seat][round] = signedMiss(pressMs: move.p, targetHundredths: s.targets[round])
        s.step += 1
        let t0 = total(s, seat: 0), t1 = total(s, seat: 1)
        if s.step == regularSteps, t0 != t1 {
            s.result = .win(t0 < t1 ? 0 : 1)          // decided in the regular rounds
        } else if s.step >= steps {
            s.result = t0 == t1 ? .draw : .win(t0 < t1 ? 0 : 1)   // after the tiebreaker
        }                                             // else: next turn (a tie after round 2 -> tiebreaker)
        return s
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        return .turn(seatFor(step: state.step))
    }

    static func scoreboard(of state: State) -> Scoreboard {
        let lines = (0..<seats).map { seat -> Scoreboard.Line in
            let played = (0..<rounds).filter { state.press[seat][$0] >= 0 }
            guard let last = played.last else { return .init(score: "0.00", detail: "lowest wins") }
            return .init(score: format(total(state, seat: seat)), detail: "R\(last + 1) \(missText(state.offset[seat][last]))")
        }
        let status: String
        if state.result != nil {
            status = "Game over"
        } else {
            let round = roundFor(step: state.step)
            status = round >= tiebreakerRound ? "Tiebreaker · timer hidden"
                : "Round \(round + 1) of \(regularRounds) · Target \(format(state.targets[round])) s"
        }
        return Scoreboard(lines: lines, status: status)
    }

    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let step = min(max(state.step, 0), steps - 1)
        let round = roundFor(step: step)
        let target = state.targets.indices.contains(round) ? state.targets[round] * 10 : 1000
        // Mostly within ±0.30 s, sometimes a real miss; later rounds are a little harder.
        let spread = 160 + target / 15 + round * 40   // longer targets are harder to feel
        let noise = rng.chance(0.82) ? rng.int(in: -spread...spread) : rng.int(in: -1400...1800)
        return Move(r: step, p: min(max(0, target + noise), target + capAfterTargetMs))
    }

    static func fingerprint(of state: State) -> String {
        "\(phase(of: state))|\(state.seed)|\(state.step)|\(state.targets)|\(state.press)|\(state.offset)"
    }

    // MARK: Helpers (shared with the stage)

    static func roundFor(step: Int) -> Int { min(max(step, 0), steps - 1) / seats }
    static func seatFor(step: Int) -> Seat { min(max(step, 0), steps - 1) % seats }
    static func visibility(round: Int) -> Visibility { round >= tiebreakerRound ? .blind : .visible }

    /// The match is at the tiebreaker (the regular rounds ended in a tie and it isn't over yet).
    static func inTiebreaker(_ state: State) -> Bool { state.result == nil && state.step >= regularSteps }

    /// A tiebreaker was (or is being) played in this match.
    static func hasTiebreaker(_ state: State) -> Bool {
        state.step > regularSteps || inTiebreaker(state)
    }

    /// Targets (hundredths) for a match: one per round, the same for both players.
    static func targets(for seed: MatchSeed) -> [Int] {
        (0..<rounds).map { round in
            var rng = SeededRandom(seed: seed, stream: 0x7A_0000 &+ UInt64(round))
            return rng.int(in: targetRanges[round])
        }
    }

    /// Latest allowed press (ms since GO) in `round`.
    static func capMs(_ state: State, round: Int) -> Int {
        guard state.targets.indices.contains(round) else { return 0 }
        return state.targets[round] * 10 + capAfterTargetMs
    }

    /// Signed miss in hundredths, rounded half away from zero (|ms| 5 -> 1). Negative = early.
    /// Inputs are already range-checked (no overflow).
    static func signedMiss(pressMs: Int, targetHundredths: Int) -> Int {
        let diff = pressMs - targetHundredths * 10
        let points = (abs(diff) + 5) / 10
        return diff < 0 ? -points : points
    }

    static func points(_ state: State, seat: Seat, round: Int) -> Int? {
        guard state.press.indices.contains(seat), state.press[seat].indices.contains(round),
              state.press[seat][round] >= 0 else { return nil }
        return abs(state.offset[seat][round])
    }

    /// Sum of the rounds played so far, incl. the tiebreaker (hundredths).
    static func total(_ state: State, seat: Seat) -> Int {
        (0..<rounds).reduce(0) { $0 + (points(state, seat: seat, round: $1) ?? 0) }
    }

    /// Sum of the regular rounds only (hundredths): equal after round 2 = tiebreaker.
    static func regularTotal(_ state: State, seat: Seat) -> Int {
        (0..<regularRounds).reduce(0) { $0 + (points(state, seat: seat, round: $1) ?? 0) }
    }

    /// Hundredths -> "1.17".
    static func format(_ hundredths: Int) -> String {
        let v = max(0, hundredths)
        let frac = v % 100
        return "\(v / 100).\(frac < 10 ? "0" : "")\(frac)"
    }

    /// "0.17 late", "0.03 early", "perfect".
    static func missText(_ signed: Int) -> String {
        if abs(signed) <= perfectPoints { return "perfect" }
        return "\(format(abs(signed))) \(signed < 0 ? "early" : "late")"
    }
}
