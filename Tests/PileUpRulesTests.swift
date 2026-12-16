import XCTest
@testable import GameRoomLab

/// Pile Up's GameRules adapter: forwarding, timeout hooks, scoreboard, fingerprint coverage, message sizes for long
/// 8-seat live games, and the automatic contract (SelfTest).
final class PileUpRulesTests: XCTestCase {
    typealias R = PileUpRules
    typealias A = PileUpAction

    /// The timer ring follows the seat to act on screen; the live deadline only counts when it is that seat's
    /// (during a replay the host still reports the previous seat, which must not keep a ring or my bar).
    func testTimerRingFollowsTheDisplayedSeat() {
        var s = PileUpEngine.arranged(hands: [[0, 1], [27, 28], [54, 55]], top: 2, turn: 1)!
        let now = Date(timeIntervalSince1970: 1_000_000)
        let half = now.addingTimeInterval(12.5)
        let same = PileUpStage.timerTarget(s, liveSeat: 1, deadline: half, now: now)
        XCTAssertEqual(same.seat, 1)
        XCTAssertEqual(Double(same.fraction ?? -1), 0.5, accuracy: 0.001)
        let stale = PileUpStage.timerTarget(s, liveSeat: 0, deadline: half, now: now)
        XCTAssertEqual(stale.seat, 1, "the ring sits on the displayed seat to act, not the host's previous seat")
        XCTAssertNil(stale.fraction, "another seat's deadline never drives this seat's ring")
        XCTAssertNil(PileUpStage.timerTarget(s, liveSeat: nil, deadline: nil, now: now).fraction)
        XCTAssertEqual(Double(PileUpStage.timerTarget(s, liveSeat: 1, deadline: now.addingTimeInterval(-3), now: now).fraction ?? -1), 0)
        s.winner = 1
        let done = PileUpStage.timerTarget(s, liveSeat: 1, deadline: half, now: now)
        XCTAssertNil(done.seat)
        XCTAssertNil(done.fraction)
    }

    func testAdapterForwardsToTheEngine() {
        for seats in 2...8 {
            let setup = MatchSetup(seed: MatchSeed(UInt64(100 + seats)), seats: seats)
            var s = R.newMatch(setup)
            XCTAssertEqual(s, PileUpEngine.newGame(seed: setup.seed, seats: seats))
            XCTAssertEqual(s.seats, seats)
            var rng = SeededRandom(seed: setup.seed, stream: 3)
            var rng2 = rng
            for _ in 0..<60 {
                guard case .turn(let seat) = R.phase(of: s) else { break }
                XCTAssertEqual(R.phase(of: s), PileUpEngine.phase(s))
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(m, PileUpBot.action(for: seat, in: s, rng: &rng2))
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                XCTAssertEqual(R.validate(m, by: seat, in: s), PileUpEngine.validate(m, by: seat, in: s))
                let next = R.apply(m, by: seat, to: s)
                XCTAssertEqual(next, PileUpEngine.apply(m, by: seat, to: s))
                s = next
            }
        }
    }

    func testMoveCodableRoundTrip() throws {
        for m in [A.play(5), .play(110, color: 3), .draw, .pickColor(2), .dumpDone, .timeout(claimant: 4)] {
            let back = try JSONDecoder().decode(A.self, from: JSONEncoder().encode(m))
            XCTAssertEqual(back, m)
        }
        // Compact wire form: zero fields are omitted, missing keys decode as 0, full objects still decode.
        XCTAssertEqual(String(data: try JSONEncoder().encode(A.draw), encoding: .utf8), "{\"k\":1}")
        XCTAssertEqual(String(data: try JSONEncoder().encode(A.play(0)), encoding: .utf8), "{}")
        let full = try JSONDecoder().decode(A.self, from: Data("{\"k\":0,\"c\":5,\"col\":0,\"cl\":0}".utf8))
        XCTAssertEqual(full, .play(5))
        XCTAssertEqual(try JSONDecoder().decode(A.self, from: Data("{\"k\":4,\"cl\":3}".utf8)), .timeout(claimant: 3))
        // Hostile JSON (every key present, extreme values) never traps and never validates into something illegal.
        let s = R.newMatch(MatchSetup(seed: MatchSeed(4), seats: 3))
        let legal = PileUpEngine.legalActions(s)
        for k in [-1, 0, 1, 4, 5, Int.max] { for c in [Int.min, -1, 0, 122, 123] { for col in [-1, 0, 3, 4] { for cl in [Int.min, 0, 1, 2, 3] {
            let json = "{\"k\":\(k),\"c\":\(c),\"col\":\(col),\"cl\":\(cl)}"
            guard let m = try? JSONDecoder().decode(A.self, from: Data(json.utf8)), R.validate(m, by: 0, in: s) == .ok else { continue }
            XCTAssertTrue(legal.contains(m) || m.isTimeout, json)
            _ = R.apply(m, by: 0, to: s)
        } } } }
    }

    func testTimeoutHooks() {
        let t = R.timeoutMove(for: 2, claimedBy: 0)
        XCTAssertEqual(t, .timeout(claimant: 0))
        XCTAssertTrue(R.isTimeout(t!))
        for m in [A.play(5), .draw, .pickColor(1), .dumpDone] { XCTAssertFalse(R.isTimeout(m)) }
        // The core identifies the claimant by comparing timeout moves: a pure function of the claimant only.
        XCTAssertEqual(R.timeoutMove(for: 1, claimedBy: 3), R.timeoutMove(for: 5, claimedBy: 3))
        XCTAssertNotEqual(R.timeoutMove(for: 1, claimedBy: 3), R.timeoutMove(for: 1, claimedBy: 2))
        // Validate: on the idle seat's turn, any other active seat may claim.
        var s = R.newMatch(MatchSetup(seed: MatchSeed(9), seats: 4))
        XCTAssertEqual(s.turn, 0)
        XCTAssertEqual(R.validate(R.timeoutMove(for: 0, claimedBy: 2)!, by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(R.timeoutMove(for: 0, claimedBy: 0)!, by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(.timeout(claimant: 9), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(.timeout(claimant: -1), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(R.timeoutMove(for: 1, claimedBy: 2)!, by: 1, in: s), .ok, "not seat 1's turn")
        // Effect: draw 1, strike, turn passes; three in a row remove the seat and the turn never comes back to it.
        let before = s.hands[0].count
        s = R.apply(R.timeoutMove(for: 0, claimedBy: 1)!, by: 0, to: s)
        XCTAssertEqual(s.hands[0].count, before + 1)
        XCTAssertEqual(s.strikes[0], 1)
        XCTAssertNotEqual(R.phase(of: s), .turn(0))
        var guardCount = 0
        while s.strikes[0] < 3 && !s.removed[0] && guardCount < 400 {
            guard case .turn(let seat) = R.phase(of: s) else { break }
            let m = seat == 0 ? R.timeoutMove(for: 0, claimedBy: 1)! : (PileUpEngine.legalActions(s).last ?? .draw)
            XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
            s = R.apply(m, by: seat, to: s)
            guardCount += 1
        }
        XCTAssertTrue(s.removed[0])
        XCTAssertTrue(s.hands[0].isEmpty)
        XCTAssertNotEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(R.scoreboard(of: s).lines[0].score, "Removed")
        XCTAssertEqual(PileUpEngine.cardCount(s), PileUpCards.count)
    }

    func testScoreboard() {
        let hands = [[0, 1, 2, 3, 4], [27], [28, 29]]
        var s = PileUpEngine.arranged(hands: hands, top: 54)!
        var b = R.scoreboard(of: s)
        XCTAssertEqual(b.lines.map(\.score), ["5 cards", "1 card", "2 cards"])
        XCTAssertEqual(b.status, "Player 1's turn")
        s.stack = 6
        s.stackTop = 4
        s.turn = 2
        XCTAssertEqual(R.scoreboard(of: s).status, "Player 3's turn · +4 stack 6")
        s.stack = 0
        s.removed[2] = true
        s.winner = 1
        b = R.scoreboard(of: s)
        XCTAssertEqual(b.lines.map(\.score), ["5 cards", "Out!", "Removed"])
        XCTAssertEqual(b.status, "Player 2 won")
        XCTAssertEqual(R.status(of: s, names: ["You", "Dana", "Lee"]), "Dana won")
    }

    func testFingerprintCoversHiddenState() {
        let a = PileUpEngine.arranged(hands: [[0, 1, 2], [27, 28, 29]], top: 54)!
        // Same counts, same scoreboard — but different cards in the hands.
        let b = PileUpEngine.arranged(hands: [[0, 1, 3], [27, 28, 2]], top: 54)!
        XCTAssertEqual(R.scoreboard(of: a), R.scoreboard(of: b))
        XCTAssertNotEqual(R.fingerprint(of: a), R.fingerprint(of: b))
        var c = a
        c.draw.swapAt(0, 1)
        XCTAssertNotEqual(R.fingerprint(of: a), R.fingerprint(of: c), "draw pile order")
        var d = a
        d.color = (a.color + 1) % 4
        XCTAssertNotEqual(R.fingerprint(of: a), R.fingerprint(of: d), "current color")
        var e = a
        e.direction = -1
        XCTAssertNotEqual(R.fingerprint(of: a), R.fingerprint(of: e), "direction")
        var f = a
        f.stack = 4; f.stackTop = 4; f.stackCards = 1
        XCTAssertNotEqual(R.fingerprint(of: a), R.fingerprint(of: f), "stack")
        var g = a
        g.strikes[1] = 2
        XCTAssertNotEqual(R.fingerprint(of: a), R.fingerprint(of: g), "strikes")
        var h = a
        h.dump = PileUpDump(color: 2, count: 0, last: -1)
        XCTAssertNotEqual(R.fingerprint(of: a), R.fingerprint(of: h), "dump")
        XCTAssertEqual(R.fingerprint(of: a), R.fingerprint(of: PileUpEngine.arranged(hands: [[0, 1, 2], [27, 28, 29]], top: 54)!))
    }

    /// Long live matches (bots + ~1 in 9 timeout claims, realistic ids, profiles and times): every message of the chain
    /// (live chains are sent whole and never compacted) must stay under the 5000-char URL limit.
    private func worstURL(seats n: Int, games: Int, drawOnly: Bool = false) throws -> (url: Int, moves: Int, average: Int) {
        var longest = 0, longestMoves = 0, totalMoves = 0
        for g in 0..<games {
            let seed = MatchSeed(UInt64(9_000 + g * 31 + n) &* 0x9E37_79B9)
            let players = (0..<n).map { i in String(format: "%08X-4B1C-4E2A-9D3F-%012X", g * 8 + i, (g + 1) * 7_777_777 + i) }
            var record = MatchRecord<R>(gameID: "pile-up", rulesVersion: PileUpGame.descriptor.rulesVersion,
                                        matchID: UUID().uuidString, seed: seed, players: players, options: [:], moves: [])
            record.profiles = (0..<n).map { "k3f9a2c7b1e4d8|Player\($0)" }
            var clock = SeededRandom(seed: seed, stream: 0x71)
            var now = 1_766_000_000_000
            record.startTime = now
            var s = R.newMatch(record.setup)
            var rng = SeededRandom(seed: seed, stream: 5)
            var moves = 0
            while case .turn(let seat) = R.phase(of: s), moves < 3000 {
                var m = R.botMove(for: seat, in: s, rng: &rng)
                if drawOnly { m = s.pick != nil ? .pickColor(0) : s.dump != nil ? .dumpDone : .draw }
                let claimant = (seat + 1 + Int(clock.next() % UInt64(n - 1))) % n
                if clock.next() % 9 == 0, let t = R.timeoutMove(for: seat, claimedBy: claimant), R.validate(t, by: seat, in: s) == .ok {
                    m = t
                    now += 25_000 + Int(clock.next() % 4000)
                } else {
                    now += 600 + Int(clock.next() % 9000)
                }
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                s = R.apply(m, by: seat, to: s)
                record.moves.append(SeatedMove(seat: seat, move: m))
                record.times.append(now)
                moves += 1
                // Live: every entry is sent at once (check the long tail only; the URL grows monotonically).
                if moves > 120 || R.phase(of: s).isFinished {
                    let url = try MatchCodec.encode(record, finalState: s, senderID: players[seat])
                    longest = max(longest, url.absoluteString.count)
                }
            }
            XCTAssertTrue(R.phase(of: s).isFinished, "game \(g) did not finish")
            longestMoves = max(longestMoves, moves)
            totalMoves += moves
        }
        return (longest, longestMoves, totalMoves / games)
    }

    func testMessageSizeOfLongGames() throws {
        for (n, games) in [(8, 40), (4, 60), (2, 150)] {
            let w = try worstURL(seats: n, games: games)
            print("PILE-UP message size, \(n) seats, \(games) games: longest URL \(w.url) chars, " +
                  "longest match \(w.moves) moves, average \(w.average) moves")
            XCTAssertLessThan(w.url, 5000)
        }
        // Worst case: 8 seats that only ever draw run into the action cap with the longest possible chain.
        let w = try worstURL(seats: 8, games: 3, drawOnly: true)
        print("PILE-UP message size, 8 seats drawing only: longest URL \(w.url) chars, \(w.moves) moves")
        XCTAssertLessThanOrEqual(w.moves, PileUpEngine.maxActions + 1)
        XCTAssertLessThan(w.url, 5000)
    }

    /// The message-size safety net: at `maxActions` the match ends and the fewest cards win (ties: play order).
    func testActionCapEndsWithFewestCards() {
        var s = PileUpEngine.arranged(hands: [[0, 1, 2], [27, 28], [54, 55, 56, 57]], top: 3)!
        s.actions = PileUpEngine.maxActions - 1
        s = R.apply(.play(1), by: 0, to: s)
        XCTAssertEqual(R.phase(of: s), .finished(.win(1)), "seats 0 and 1 both hold 2; seat 1 is next in play order")
        XCTAssertNil(PileUpEngine.invariantViolation(s))
        var d = PileUpEngine.arranged(hands: [[0, 116, 2], [27, 28], [54, 55, 56, 57]], top: 3)!
        d.actions = PileUpEngine.maxActions - 1
        d = R.apply(.play(116, color: 0), by: 0, to: d)
        XCTAssertEqual(R.phase(of: d), .turn(0), "an open Dump finishes first")
        d = R.apply(.dumpDone, by: 0, to: d)
        XCTAssertTrue(R.phase(of: d).isFinished)
    }

    func testContract() {
        XCTAssertTrue(GameCatalog.all.contains { $0.id == "pile-up" })
        let report = SelfTest.run(R.self, descriptor: PileUpGame.descriptor, config: SelfTestConfig())
        XCTAssertTrue(report.passed, report.description)
        XCTAssertLessThan(report.longestURL, 5000)
        print("PILE-UP:", report)
    }
}
