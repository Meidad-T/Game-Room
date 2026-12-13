import Foundation

/// One target color of the contest (friendly name + sRGB hex).
struct ColorContestSwatch: Equatable {
    let name: String
    let hex: UInt32
    var hexString: String { "#" + String(format: "%06X", hex) }
}

/// Color Contest — find the photo with the most of the round's color.
///
/// Up to 3 rounds. Turn order R1 seat0, R1 seat1, R2 seat1, R2 seat0, R3 seat0, R3 seat1 (each message carries
/// 1-2 photo summaries, nobody waits twice). A round point goes to the higher match count (tie = no point).
/// After R2: points differ -> winner, else R3 tiebreaker. After R3: points differ -> winner, else draw.
///
/// The Move is a SUMMARY of the picked photo (computed on the sender's phone by `ColorContestAnalyzer`):
///   m  base64 of a 32x32 bitmask (128 bytes, LSB-first, cell index = row * 32 + col, row 0 = TOP of the photo)
///   l  base64 of a 16x16 grid of 4-bit luminance (128 bytes, two cells per byte: low nibble = even index)
///   ms time used, 0...92000 (90 s round + grace) (an empty mask is the time-out move)
/// The score (matched cells out of 1024) is recomputed from `m` by `apply` on both phones.
enum ColorContestRules: GameRules {
    static let gridSide = 32
    static let cellCount = 1024
    static let maskBytes = 128
    static let lumaSide = 16
    static let lumaBytes = 128
    static let maxMillis = 92_000
    static let roundSeconds = 90
    static let maxRounds = 3

    /// (round, seat) for each step of the match.
    static let order: [(round: Int, seat: Seat)] = [(0, 0), (0, 1), (1, 1), (1, 0), (2, 0), (2, 1)]

    /// Curated, ABUNDANT everyday colors (things you can actually find in a camera roll).
    static let palette: [ColorContestSwatch] = [
        .init(name: "Sky Blue", hex: 0x7DB9E8),
        .init(name: "Ocean Blue", hex: 0x1F6FA8),
        .init(name: "Denim Blue", hex: 0x3E5F8A),
        .init(name: "Lagoon Teal", hex: 0x2A9D8F),
        .init(name: "Leaf Green", hex: 0x4E9A3A),
        .init(name: "Grass Green", hex: 0x7BAE4A),
        .init(name: "Forest Green", hex: 0x2F5D3A),
        .init(name: "Olive Green", hex: 0x7A7A3A),
        .init(name: "Mint", hex: 0x9ED9B5),
        .init(name: "Sunset Orange", hex: 0xF28C28),
        .init(name: "Peach", hex: 0xF6B48F),
        .init(name: "Terracotta", hex: 0xC8643B),
        .init(name: "Warm Yellow", hex: 0xF2C641),
        .init(name: "Golden Wheat", hex: 0xD9B26A),
        .init(name: "Brick Red", hex: 0xA8432F),
        .init(name: "Tomato Red", hex: 0xD9412B),
        .init(name: "Pink Blossom", hex: 0xF2A7C1),
        .init(name: "Lavender", hex: 0xA99AD6),
        .init(name: "Plum", hex: 0x6A3F73),
        .init(name: "Sand Beige", hex: 0xD8C3A0),
        .init(name: "Coffee Brown", hex: 0x6B4A33),
        .init(name: "Oak Brown", hex: 0x9A6A42),
        .init(name: "Slate Gray", hex: 0x6E7B87),
        .init(name: "Cloud White", hex: 0xE9ECEF),
    ]

    struct Pick: Codable, Equatable {
        /// Matched cells (0...1024), recomputed from the mask.
        var cells: Int
        var m: String
        var l: String
        var ms: Int
    }

    struct Round: Codable, Equatable {
        /// Index into `palette`.
        var color: Int
        /// Per seat; nil = not played yet.
        var picks: [Pick?]
    }

    struct State: Codable, Equatable {
        var seed: MatchSeed
        var rounds: [Round]
        /// Index into `order` of the next move (6 = all played).
        var step: Int
        var points: [Int]
        var result: MatchResult?
    }

    struct Move: Codable, Equatable {
        var m: String
        var l: String
        var ms: Int
    }

    // MARK: Rules

    static func newMatch(_ setup: MatchSetup) -> State {
        var rng = SeededRandom(seed: setup.seed, stream: 0xC010)
        var idx = Array(0..<palette.count)
        rng.shuffle(&idx)
        let rounds = (0..<maxRounds).map { Round(color: idx[$0], picks: [nil, nil]) }
        return State(seed: setup.seed, rounds: rounds, step: 0, points: [0, 0], result: nil)
    }

    static func validate(_ move: Move, by seat: Seat, in state: State) -> MoveCheck {
        guard state.result == nil else { return .illegal("game over") }
        guard state.step >= 0, state.step < order.count else { return .illegal("no more rounds") }
        guard seat == order[state.step].seat else { return .illegal("not your turn") }
        guard move.ms >= 0, move.ms <= maxMillis else { return .illegal("time out of range") }
        guard decodeMask(move.m) != nil else { return .illegal("bad mask") }
        guard decodeLuma(move.l) != nil else { return .illegal("bad luminance grid") }
        return .ok
    }

    static func apply(_ move: Move, by seat: Seat, to state: State) -> State {
        var s = state
        guard s.result == nil, s.step >= 0, s.step < order.count, let mask = decodeMask(move.m) else { return s }
        let (round, turnSeat) = order[s.step]
        guard seat == turnSeat, round < s.rounds.count, s.rounds[round].picks.count == 2 else { return s }
        let cells = popcount(mask)
        s.rounds[round].picks[seat] = Pick(cells: cells, m: move.m, l: move.l, ms: move.ms)
        if let a = s.rounds[round].picks[0], let b = s.rounds[round].picks[1] {
            if a.cells > b.cells { s.points[0] += 1 } else if b.cells > a.cells { s.points[1] += 1 }
        }
        s.step += 1
        if s.step == 4 || s.step == 6 {
            if s.points[0] != s.points[1] {
                s.result = .win(s.points[0] > s.points[1] ? 0 : 1)
            } else if s.step == 6 {
                s.result = .draw
            }
        }
        return s
    }

    static func phase(of state: State) -> MatchPhase {
        if let r = state.result { return .finished(r) }
        guard state.step >= 0, state.step < order.count else { return .finished(.draw) }
        return .turn(order[state.step].seat)
    }

    /// Shared by BOTH players: round points and the (non-secret) color only — never a percentage.
    static func scoreboard(of state: State) -> Scoreboard {
        let lines = state.points.map { Scoreboard.Line(score: $0 == 1 ? "1 pt" : "\($0) pts") }
        if state.result != nil { return Scoreboard(lines: lines, status: "Game over") }
        let round = currentRound(state)
        let name = palette[state.rounds[round].color].name
        return Scoreboard(lines: lines, status: "\(roundTitle(round)) • \(name)")
    }

    /// Includes the hidden per-round counts (only its hash travels).
    static func fingerprint(of state: State) -> String {
        var s = "\(phase(of: state))|\(state.step)|\(state.points)|"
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
        // Luma: a soft vertical gradient (bright "sky" top) + gentle noise, matched blobs a bit brighter.
        let top = rng.double(8, 14), bottom = rng.double(2, 7)
        var luma = [UInt8](repeating: 0, count: lumaSide * lumaSide)
        for y in 0..<lumaSide {
            for x in 0..<lumaSide {
                let t = Double(y) / Double(lumaSide - 1)
                var v = top + (bottom - top) * t + rng.jitter(1.6)
                if bits[(y * 2) * gridSide + x * 2] { v += 1.5 }
                luma[y * lumaSide + x] = UInt8(max(0, min(15, Int(v.rounded()))))
            }
        }
        return Move(m: encodeMask(bits), l: encodeLuma(luma), ms: rng.int(in: 4_000...40_000))
    }

    // MARK: Helpers (shared with the stage)

    /// The round being played now (or the last one when finished).
    static func currentRound(_ state: State) -> Int {
        if state.step >= 0, state.step < order.count { return order[state.step].round }
        return lastPlayedRound(state)
    }

    static func lastPlayedRound(_ state: State) -> Int {
        var last = 0
        for (i, r) in state.rounds.enumerated() where r.picks.contains(where: { $0 != nil }) { last = i }
        return last
    }

    static func roundTitle(_ round: Int) -> String { round >= 2 ? "Tiebreaker" : "Round \(round + 1)" }

    static func swatch(_ state: State, round: Int) -> ColorContestSwatch {
        let i = state.rounds[max(0, min(state.rounds.count - 1, round))].color
        return palette[max(0, min(palette.count - 1, i))]
    }

    /// Which seat moves first in `round`.
    static func firstSeat(of round: Int) -> Seat { round == 1 ? 1 : 0 }

    /// Rounds actually played by both players.
    static func completedRounds(_ state: State) -> [Int] {
        state.rounds.indices.filter { state.rounds[$0].picks.allSatisfy { $0 != nil } }
    }

    /// Percent with one decimal, e.g. 37.2.
    static func percent(_ cells: Int) -> Double { (Double(cells) * 1000 / Double(cellCount)).rounded() / 10 }

    static func popcount(_ bytes: [UInt8]) -> Int { bytes.reduce(0) { $0 + $1.nonzeroBitCount } }

    static func decodeMask(_ s: String) -> [UInt8]? { decode(s, bytes: maskBytes) }
    static func decodeLuma(_ s: String) -> [UInt8]? { decode(s, bytes: lumaBytes) }

    private static func decode(_ s: String, bytes: Int) -> [UInt8]? {
        // Cheap length bound before decoding anything (base64 of 128 bytes = 172 chars).
        guard s.utf8.count <= 4 * ((bytes + 2) / 3), let d = Data(base64Encoded: s), d.count == bytes else { return nil }
        return [UInt8](d)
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

    /// 256 values 0...15 (index = row * 16 + col, row 0 = top) -> base64.
    static func encodeLuma(_ values: [UInt8]) -> String {
        var bytes = [UInt8](repeating: 0, count: lumaBytes)
        for i in 0..<min(values.count, lumaSide * lumaSide) {
            let v = min(values[i], 15)
            bytes[i >> 1] |= (i & 1 == 0) ? v : (v << 4)
        }
        return Data(bytes).base64EncodedString()
    }

    static func lumaValues(_ bytes: [UInt8]) -> [UInt8] {
        (0..<(lumaSide * lumaSide)).map { i in
            guard i >> 1 < bytes.count else { return 0 }
            let b = bytes[i >> 1]
            return i & 1 == 0 ? b & 0x0F : b >> 4
        }
    }

    /// The time-out move (empty mask).
    static func timeoutMove(ms: Int = roundSeconds * 1000) -> Move {
        Move(m: encodeMask([]), l: encodeLuma([]), ms: max(0, min(maxMillis, ms)))
    }
}
