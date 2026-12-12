import Foundation

public struct SelfTestConfig {
    public var matches = 40
    public var firstSeed: UInt64 = 0xC0FFEE
    /// A match longer than this many moves counts as "never finishes".
    public var maxMoves = 3000
    /// URL length budget for one message. Apple doesn't publish the limit; we stay well under ~5 KB.
    public var maxURLLength = 5000
    public init() {}
}

public struct SelfTestReport: CustomStringConvertible {
    public var gameID: String
    public var matchesPlayed = 0
    public var totalMoves = 0
    public var longestMatch = 0
    public var longestURL = 0
    public var wins: [Int] = []
    public var draws = 0
    public var failures: [String] = []
    public var passed: Bool { failures.isEmpty }

    public var description: String {
        "\(gameID): \(matchesPlayed) matches, \(totalMoves) moves, longest \(longestMatch) moves, " +
        "longest URL \(longestURL) chars, wins \(wins), draws \(draws)" +
        (failures.isEmpty ? " — OK" : "\n  FAIL: " + failures.prefix(8).joined(separator: "\n  FAIL: "))
    }
}

/// The game contract, checked generically for every game (see `GameRules` docs).
enum SelfTest {
    /// A hacked friend can put ANY numbers into a move. `validate` (and `apply` on accepted moves) must
    /// survive extreme values without trapping (a crash here would crash the receiver's Messages app).
    static func fuzz<R: GameRules>(_ rules: R.Type, _ move: R.Move, seat: Seat, state: R.State, fail: (String) -> Void) where R.Move: Codable {
        guard let data = try? JSONEncoder().encode(move),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return }
        let extremes: [Any] = [Int.max, Int.min, Int(Int32.max), -Int(Int32.max), -1, 0, 999_999_999, NSNull()]
        var variants: [Any] = []
        func mutate(_ v: Any, _ emit: (Any) -> Void) {
            if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() {
                for e in extremes { emit(e) }
            } else if let d = v as? [String: Any] {
                for (k, sub) in d { mutate(sub) { r in var c = d; c[k] = r; emit(c) } }
            } else if let a = v as? [Any] {
                for (i, sub) in a.enumerated() { mutate(sub) { r in var c = a; c[i] = r; emit(c) } }
            }
        }
        mutate(obj) { variants.append($0) }
        for v in variants.prefix(200) {
            guard let d = try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed]),
                  let m = try? JSONDecoder().decode(R.Move.self, from: d) else { continue }
            if R.validate(m, by: seat, in: state) == .ok { _ = R.apply(m, by: seat, to: state) }
        }
    }

    static func run<R: GameRules>(_ rules: R.Type, descriptor: GameDescriptor, config: SelfTestConfig) -> SelfTestReport {
        var report = SelfTestReport(gameID: descriptor.id)
        report.wins = Array(repeating: 0, count: descriptor.seats)
        func fail(_ s: String) { if report.failures.count < 50 { report.failures.append(s) } }

        if !GameCatalog.isValidID(descriptor.id) { fail("invalid id") }

        for k in 0..<config.matches {
            let seed = MatchSeed(config.firstSeed &+ UInt64(k) &* 0x9E37_79B9)
            let players = (0..<descriptor.seats).map { "p\($0)" }
            var record = MatchRecord<R>(gameID: descriptor.id, rulesVersion: descriptor.rulesVersion,
                                        matchID: "test-\(k)", seed: seed, players: players, options: [:], moves: [])
            let setup = record.setup
            var state = R.newMatch(setup)
            if R.newMatch(setup) != state { fail("newMatch is not deterministic (seed \(seed))"); break }
            var rng = SeededRandom(seed: seed, stream: 0xB07)
            var moves = 0
            var sawTurnChange = false
            var lastSeat: Seat? = nil

            while case .turn(let seat) = R.phase(of: state) {
                if seat < 0 || seat >= descriptor.seats { fail("phase returned seat \(seat)"); break }
                if let l = lastSeat, l != seat { sawTurnChange = true }
                lastSeat = seat
                let move = R.botMove(for: seat, in: state, rng: &rng)
                if k < 2 && moves % 5 == 0 { fuzz(R.self, move, seat: seat, state: state, fail: fail) }
                if case .illegal(let why) = R.validate(move, by: seat, in: state) {
                    fail("bot made an illegal move at #\(moves) (seed \(seed)): \(why)"); break
                }
                // Moving out of turn must be rejected by the core (replay) — rules may also reject.
                let next = R.apply(move, by: seat, to: state)
                if R.apply(move, by: seat, to: state) != next { fail("apply is not deterministic at #\(moves) (seed \(seed))"); break }
                // State must survive a JSON round trip unchanged (it's cached/compared as JSON).
                if let d = try? JSONEncoder().encode(next), let back = try? JSONDecoder().decode(R.State.self, from: d) {
                    if back != next { fail("State changes after a JSON round trip at #\(moves)"); break }
                } else { fail("State is not JSON-codable at #\(moves)"); break }
                record.moves.append(SeatedMove(seat: seat, move: move))
                state = next
                moves += 1
                if moves > config.maxMoves { fail("match did not finish within \(config.maxMoves) moves (seed \(seed))"); break }

                // Wire round trip at every turn boundary (that's when a message is sent).
                if R.phase(of: state).activeSeat != seat {
                    do {
                        let url = try MatchCodec.encode(record, finalState: state, senderID: players[seat])
                        report.longestURL = max(report.longestURL, url.absoluteString.count)
                        let packet = try MatchPacket.open(url)
                        let decoded = try MatchCodec.decode(packet, as: R.self, descriptor: descriptor)
                        if decoded.states.last != state { fail("replayed state differs from live state at #\(moves)") }
                    } catch {
                        fail("wire round trip failed at #\(moves): \(error)")
                        break
                    }
                }
            }
            report.matchesPlayed += 1
            report.totalMoves += moves
            report.longestMatch = max(report.longestMatch, moves)
            if case .finished(let result) = R.phase(of: state) {
                switch result {
                case .draw: report.draws += 1
                case .win(let s): if s >= 0 && s < report.wins.count { report.wins[s] += 1 } else { fail("winner seat \(s) out of range") }
                }
            }
            if descriptor.seats > 1 && moves > 1 && !sawTurnChange && !R.phase(of: state).isFinished { fail("turn never changes seats") }

            // Tamper checks on the finished record.
            if !record.moves.isEmpty {
                // 1) a move by the wrong seat must not replay.
                var wrongSeat = record
                wrongSeat.moves[0].s = (wrongSeat.moves[0].s + 1) % descriptor.seats
                if descriptor.seats > 1, (try? MatchEngine.replay(wrongSeat)) != nil {
                    fail("a move made by the wrong seat replayed without error")
                }
                // 2) an edited URL must be rejected by the signature.
                if let url = try? MatchCodec.encode(record, finalState: state, senderID: "p0"),
                   var c = URLComponents(url: url, resolvingAgainstBaseURL: false),
                   let idx = c.queryItems?.firstIndex(where: { $0.name == "d" }),
                   var d = c.queryItems?[idx].value, d.count > 8 {
                    let mid = d.index(d.startIndex, offsetBy: d.count / 2)
                    d.replaceSubrange(mid...mid, with: d[mid] == "A" ? "B" : "A")
                    c.queryItems?[idx].value = d
                    if let bad = c.url, (try? MatchPacket.open(bad)) != nil { fail("edited packet passed signature check") }
                }
            }
        }
        return report
    }
}
