import Foundation

/// Color Contest — find the photo with the most of the round's color.
///
/// The match creator picks 2, 4 or 6 rounds with the first move (`n`). Every round both players get the same color.
/// Round k (1-based) is opened by seat 0 when k is odd, seat 1 when even — so a turn is "finish this round + open the
/// next" and each message carries 1-2 photos. A round point goes to the higher match count (tie = no point). After the
/// planned rounds: points differ -> winner, else ONE tiebreaker round; still tied after it -> draw.
///
/// The Move is a SUMMARY of the picked photo (computed on the sender's phone by `ColorContestAnalyzer`):
///   m   base64 of a 32x32 bitmask (128 bytes, LSB-first, cell index = row * 32 + col, row 0 = TOP of the photo)
///   ms  time used, 0...92000 (90 s round + grace) (an empty mask is the time-out move)
///   n   rounds (2 / 4 / 6) — first move of the match only, absent afterwards
///   p   optional photo thumbnail (`ColorContestPhoto`: base64 of a compact 64 px JPEG). DISPLAY ONLY: the score,
///       the rules and the fingerprint never look at it, and `wireCompacted` drops it from moves of earlier messages.
/// The score (matched cells out of 1024) is recomputed from `m` by `apply` on both phones.
enum ColorContestRules: GameRules {
    static let gridSide = 32
    static let cellCount = 1024
    static let maskBytes = 128
    static let maxMillis = 92_000
    static let roundSeconds = 90
    static let roundOptions = [2, 4, 6]
    static let defaultRounds = 2
    /// Longest match: 6 rounds + the tiebreaker.
    static let maxRounds = 7
    static let maxSteps = maxRounds * 2
    /// Photo field bound (base64 chars) — the sender aims for <= ~1300 bytes (~1736 chars).
    static let maxPhotoChars = 2000

    /// The color bank (~500 colors).
    static var palette: [ColorContestSwatch] { ColorContestPalette.all }

    struct Pick: Codable, Equatable {
        /// Matched cells (0...1024), recomputed from the mask.
        var cells: Int
        var m: String
        var ms: Int
        /// Photo thumbnail if it travelled with this message (display only; nil once compacted).
        var p: String?
    }

    struct Round: Codable, Equatable {
        /// Index into `palette`.
        var color: Int
        /// Per seat; nil = not played yet.
        var picks: [Pick?]
    }

    struct State: Codable, Equatable {
        var seed: MatchSeed
        /// `maxRounds` rounds, colors drawn up front (only the planned ones + maybe the tiebreaker are played).
        var rounds: [Round]
        /// Rounds chosen by the creator (0 until the first move).
        var planned: Int
        /// Index of the next move (round = step / 2).
        var step: Int
        var points: [Int]
        var result: MatchResult?
    }

    struct Move: Codable, Equatable {
        var m: String
        var ms: Int
        var n: Int?
        var p: String?
    }

    // MARK: Rules

    static func newMatch(_ setup: MatchSetup) -> State {
        let colors = ColorContestPalette.pick(maxRounds, seed: setup.seed)
        let rounds = colors.map { Round(color: $0, picks: [nil, nil]) }
        return State(seed: setup.seed, rounds: rounds, planned: 0, step: 0, points: [0, 0], result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil else { return .illegal("game over") }
        guard isPlayable(state) else { return .illegal("no more rounds") }
        guard seat == slot(state.step).seat else { return .illegal("not your turn") }
        guard move.ms >= 0, move.ms <= maxMillis else { return .illegal("time out of range") }
        guard decodeMask(move.m) != nil else { return .illegal("bad mask") }
        if state.step == 0 {
            guard let n = move.n, roundOptions.contains(n) else { return .illegal("choose 2, 4 or 6 rounds") }
        } else if move.n != nil {
            return .illegal("rounds are chosen on the first move")
        }
        if let p = move.p, !isValidPhoto(p) { return .illegal("bad photo") }
        return .ok
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        guard s.result == nil, isPlayable(s), let mask = decodeMask(move.m) else { return s }
        let (round, turnSeat) = slot(s.step)
        guard seat == turnSeat, round < s.rounds.count, s.rounds[round].picks.count == 2, s.points.count == 2 else { return s }
        if s.step == 0 { s.planned = move.n.flatMap { roundOptions.contains($0) ? $0 : nil } ?? defaultRounds }
        let photo = move.p.flatMap { isValidPhoto($0) ? $0 : nil }
        s.rounds[round].picks[seat] = Pick(cells: popcount(mask), m: move.m, ms: move.ms, p: photo)
        s.step += 1
        guard let a = s.rounds[round].picks[0], let b = s.rounds[round].picks[1] else { return s }
        if a.cells > b.cells { s.points[0] += 1 } else if b.cells > a.cells { s.points[1] += 1 }
        let done = round + 1
        if done >= s.planned {
            if s.points[0] != s.points[1] {
                s.result = .win(s.points[0] > s.points[1] ? 0 : 1)
            } else if done > s.planned {
                s.result = .draw            // still tied after the tiebreaker
            }                               // else: tied after the planned rounds -> tiebreaker round
        }
        return s
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        guard isPlayable(state) else { return .finished(.draw) }
        return .turn(slot(state.step).seat)
    }

    /// Drop the photo from moves every player already has (the receiver cached it when it first arrived).
    static func wireCompacted(_ move: Move) -> Move {
        var m = move
        m.p = nil
        return m
    }

    /// Shared by BOTH players: round points and the (non-secret) color only — never a percentage.
    static func scoreboard(of state: State) -> Scoreboard {
        let lines = state.points.map { Scoreboard.Line(score: $0 == 1 ? "1 pt" : "\($0) pts") }
        if state.result != nil || !isPlayable(state) { return Scoreboard(lines: lines, status: "Game over") }
        let round = currentRound(state)
        return Scoreboard(lines: lines, status: "\(roundTitle(round, state)) • \(swatch(state, round: round).name)")
    }

    /// Includes the hidden per-round counts (only its hash travels). Never the photo.
    static func fingerprint(of state: State) -> String {
        var s = "\(phase(of: state))|\(state.step)|\(state.planned)|\(state.points)|"
        for r in state.rounds {
            s += "\(r.color):" + r.picks.map { $0.map { "\($0.cells)/\($0.ms)" } ?? "-" }.joined(separator: ",") + ";"
        }
        return s
    }

    static func botMove(for seat: Seat, in state: State, rng: inout SeededRandom) -> Move {
        let coverage = rng.double(0.05, 0.6)
        var bits = [Bool](repeating: false, count: cellCount)
        var covered = 0
        var tries = 0
        while Double(covered) < coverage * Double(cellCount), tries < 300 {
            tries += 1
            let cx = rng.double(-2, 34), cy = rng.double(-2, 34), r = rng.double(2.5, 10)
            for y in 0..<gridSide {
                for x in 0..<gridSide {
                    let dx = Double(x) + 0.5 - cx, dy = Double(y) + 0.5 - cy
                    let i = y * gridSide + x
                    if !bits[i], dx * dx + dy * dy <= r * r { bits[i] = true; covered += 1 }
                }
            }
        }
        let n: Int? = state.step == 0 ? roundOptions[rng.int(roundOptions.count)] : nil
        return Move(m: encodeMask(bits), ms: rng.int(in: 4_000...40_000), n: n, p: nil)
    }

    // MARK: Turn structure (shared with the stage)

    /// (round, seat) of move `step`: round k (0-based) is opened by seat 0 when k is even (1-based odd), else seat 1.
    static func slot(_ step: Int) -> (round: Int, seat: Seat) {
        let r = max(0, step) / 2
        let first = firstSeat(of: r)
        return (r, step % 2 == 0 ? first : 1 - first)
    }

    /// Which seat opens `round` (0-based).
    static func firstSeat(of round: Int) -> Seat { round % 2 == 0 ? 0 : 1 }

    /// Is there a next move? (Never traps on a corrupted step / planned value.)
    static func isPlayable(_ state: State) -> Bool {
        guard state.step >= 0, state.step < maxSteps, state.step / 2 < state.rounds.count else { return false }
        if state.step == 0 { return true }
        guard roundOptions.contains(state.planned) else { return false }
        return state.step < 2 * (state.planned + 1)
    }

    /// Rounds the match plays as far as known now: the plan (default before the first move) + the tiebreaker once
    /// it is needed.
    static func roundsInPlay(_ state: State) -> Int {
        let planned = roundOptions.contains(state.planned) ? state.planned : defaultRounds
        return min(maxRounds, max(planned, currentRound(state) + 1, lastPlayedRound(state) + 1))
    }

    /// The round being played now (or the last one when finished).
    static func currentRound(_ state: State) -> Int {
        if state.result == nil, isPlayable(state) { return slot(state.step).round }
        return lastPlayedRound(state)
    }

    static func lastPlayedRound(_ state: State) -> Int {
        var last = 0
        for (i, r) in state.rounds.enumerated() where r.picks.contains(where: { $0 != nil }) { last = i }
        return last
    }

    static func isTiebreaker(_ round: Int, _ state: State) -> Bool {
        roundOptions.contains(state.planned) && round >= state.planned
    }

    /// "Round 2 of 4", "Tiebreaker", or "Round 1" before the plan is known.
    static func roundTitle(_ round: Int, _ state: State) -> String {
        if isTiebreaker(round, state) { return "Tiebreaker" }
        guard roundOptions.contains(state.planned) else { return "Round \(round + 1)" }
        return "Round \(round + 1) of \(state.planned)"
    }

    static func swatch(_ state: State, round: Int) -> ColorContestSwatch {
        guard !state.rounds.isEmpty else { return palette[0] }
        let i = state.rounds[max(0, min(state.rounds.count - 1, round))].color
        return palette[max(0, min(palette.count - 1, i))]
    }

    /// Rounds actually played by both players.
    static func completedRounds(_ state: State) -> [Int] {
        state.rounds.indices.filter { state.rounds[$0].picks.allSatisfy { $0 != nil } }
    }

    /// Percent with one decimal, e.g. 37.2.
    static func percent(_ cells: Int) -> Double { (Double(cells) * 1000 / Double(cellCount)).rounded() / 10 }

    static func popcount(_ bytes: [UInt8]) -> Int { bytes.reduce(0) { $0 + $1.nonzeroBitCount } }

    static func decodeMask(_ s: String) -> [UInt8]? {
        // Cheap length bound before decoding anything (base64 of 128 bytes = 172 chars).
        guard s.utf8.count <= 4 * ((maskBytes + 2) / 3), let d = Data(base64Encoded: s), d.count == maskBytes else { return nil }
        return [UInt8](d)
    }

    /// Photo bound: <= `maxPhotoChars`, plain (padded) base64 of a non-trivial payload.
    static func isValidPhoto(_ p: String) -> Bool {
        let n = p.utf8.count
        guard n >= 8, n <= maxPhotoChars, n % 4 == 0 else { return false }
        return Data(base64Encoded: p) != nil
    }

    /// 1024 cell flags (index = row * 32 + col, row 0 = top) -> base64.
    static func encodeMask(_ bits: [Bool]) -> String {
        var bytes = [UInt8](repeating: 0, count: maskBytes)
        for i in 0..<min(bits.count, cellCount) where bits[i] { bytes[i >> 3] |= UInt8(1 << (i & 7)) }
        return Data(bytes).base64EncodedString()
    }

    static func maskBits(_ bytes: [UInt8]) -> [Bool] {
        (0..<cellCount).map { i in i >> 3 < bytes.count && (bytes[i >> 3] >> UInt8(i & 7)) & 1 == 1 }
    }

    static let emptyMask = encodeMask([])

    /// The time-out move (empty mask, no photo).
    static func timeoutMove(ms: Int = roundSeconds * 1000, rounds: Int? = nil) -> Move {
        Move(m: emptyMask, ms: max(0, min(maxMillis, ms)), n: rounds, p: nil)
    }

    /// A time-out = no matching pixels AND the full round time used. A real photo that simply scores 0% (common!)
    /// is NOT a time-out — that confusion showed "Time's up" right after a normal Submit. Display only.
    static func isTimeout(_ move: Move) -> Bool { move.m == emptyMask && move.ms >= roundSeconds * 1000 }
    static func isTimeout(_ pick: Pick) -> Bool { pick.m == emptyMask && pick.ms >= roundSeconds * 1000 }
}
