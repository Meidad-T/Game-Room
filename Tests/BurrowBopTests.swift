import XCTest
@testable import GameRoomLab

/// Burrow Bop v2: schedule (deterministic, fair per kind, no overlaps, Frenzy busier and accelerating), validate
/// (hostile input, 9 holes, 200-tap cap), scoring (reaction floor, gold, sleepy / hedgehog / bomb, no double hits),
/// strict alternation, the score reveal flag, bots, the shared live scorer, and the anti-redo store.
final class BurrowBopTests: XCTestCase {
    typealias R = BurrowBopRules

    private func newState(_ seed: UInt64 = 42) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    private func move(_ step: Int, _ taps: [(Int, Int)]) -> R.Move {
        R.Move(r: step, t: taps.map { $0.0 }, h: taps.map { $0.1 })
    }

    /// Plays empty rounds until `step`.
    private func state(at step: Int, seed: UInt64 = 42) -> R.State {
        var s = newState(seed)
        while s.step < step {
            let seat = R.order[s.step].seat
            let m = move(s.step, [])
            XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
            s = R.apply(m, by: seat, to: s)
        }
        return s
    }

    // MARK: Schedule

    func testScheduleIsDeterministicAndDiffersPerSeat() {
        let seed = MatchSeed(7)
        for round in 0..<2 {
            XCTAssertEqual(R.schedule(seed: seed, round: round, seat: 0), R.schedule(seed: seed, round: round, seat: 0))
            XCTAssertNotEqual(R.schedule(seed: seed, round: round, seat: 0), R.schedule(seed: seed, round: round, seat: 1))
        }
        XCTAssertNotEqual(R.schedule(seed: MatchSeed(7), round: 0, seat: 0), R.schedule(seed: MatchSeed(8), round: 0, seat: 0))
    }

    func testScheduleIsFairAndWellFormed() {
        for k in 0..<300 {
            let seed = MatchSeed(UInt64(k) &* 0x9E37_79B9_7F4A_7C15)
            for round in 0..<2 {
                let pf = R.profile(round: round)
                var counts: [[Int]] = []
                for seat in 0..<2 {
                    let pops = R.schedule(seed: seed, round: round, seat: seat)
                    counts.append(R.Kind.allCases.map { k in pops.filter { $0.kind == k }.count })
                    XCTAssertEqual(pops.first?.kind, .normal)
                    var lastDown = [Int](repeating: -1_000, count: R.holeCount)
                    var lastUp = -1
                    for p in pops {
                        XCTAssertTrue((0..<R.holeCount).contains(p.hole))
                        XCTAssertGreaterThanOrEqual(p.upMs, lastUp, "sorted")
                        lastUp = p.upMs
                        XCTAssertGreaterThanOrEqual(p.upMs, 0)
                        XCTAssertLessThanOrEqual(p.downMs, R.roundMs - 100, "ends inside the round")
                        XCTAssertGreaterThanOrEqual(p.downMs - p.upMs, p.kind == .gold ? 240 : 300)
                        XCTAssertGreaterThanOrEqual(p.upMs, lastDown[p.hole] + R.holeRestMs, "same-hole overlap (seed \(seed))")
                        lastDown[p.hole] = p.downMs
                    }
                    // At most 3 (Fast) / 5 (Frenzy) moles up at once.
                    let maxTogether = (0..<2000).map { i -> Int in
                        let t = i * 10
                        return pops.filter { $0.upMs <= t && t < $0.downMs }.count
                    }.max() ?? 0
                    XCTAssertLessThanOrEqual(maxTogether, pf.maxTogether)
                }
                XCTAssertEqual(counts[0], counts[1], "both seats get the same counts per kind")
                let traps = pf.traps
                XCTAssertEqual(counts[0], [pf.popCount - pf.golds - traps.count, pf.golds, traps.filter { $0 == .decoy }.count,
                                           traps.filter { $0 == .hedgehog }.count, traps.filter { $0 == .bomb }.count])
            }
        }
        // The tuning (NOTES.md): Fast 44 pops (4 gold, 2 sleepy, 1 hedgehog, 1 bomb), Frenzy 80 (7 gold, 4 / 3 / 3).
        XCTAssertEqual(R.profile(round: 0).popCount, 44)
        XCTAssertEqual(R.profile(round: 0).golds, 4)
        XCTAssertEqual(R.profile(round: 0).traps.count, 4)
        XCTAssertEqual(R.profile(round: 1).popCount, 80)
        XCTAssertEqual(R.profile(round: 1).golds, 7)
        XCTAssertEqual(R.profile(round: 1).traps.count, 10)
        XCTAssertEqual(R.profile(round: 0).maxTogether, 3)
        XCTAssertEqual(R.profile(round: 1).maxTogether, 5)
        XCTAssertEqual(R.Kind.allCases.map(\.value), [1, 3, -2, -3, -5])
    }

    /// Frenzy keeps more moles up than Fast, and its waves come faster toward the end.
    func testFrenzyIsBusierAndAccelerates() {
        var busy = [0, 0]
        var early = 0, late = 0
        for k in 0..<60 {
            for round in 0..<2 {
                let pops = R.schedule(seed: MatchSeed(UInt64(k) * 977 + 1), round: round, seat: k % 2)
                for i in 0..<190 { let t = 500 + i * 100; busy[round] += pops.filter { $0.upMs <= t && t < $0.downMs }.count }
                if round == 1 {
                    early += pops.filter { $0.upMs < 6000 }.count
                    late += pops.filter { $0.upMs >= 13_000 }.count
                }
            }
        }
        XCTAssertGreaterThan(Double(busy[1]), Double(busy[0]) * 1.1)
        XCTAssertGreaterThan(Double(late), Double(early) * 1.5)
    }

    // MARK: Validate

    func testValidateRejectsHostileMoves() {
        let s = newState()
        let ok = move(0, [(500, 1), (600, 2)])
        XCTAssertEqual(R.validate(ok, by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(ok, by: 1, in: s), .ok, "not your turn")
        XCTAssertNotEqual(R.validate(move(1, [(500, 1)]), by: 0, in: s), .ok, "wrong step")
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: [1, 2], h: [1]), by: 0, in: s), .ok, "length mismatch")
        XCTAssertNotEqual(R.validate(move(0, [(700, 1), (600, 2)]), by: 0, in: s), .ok, "unsorted")
        XCTAssertNotEqual(R.validate(move(0, [(600, 1), (600, 2)]), by: 0, in: s), .ok, "same time")
        XCTAssertNotEqual(R.validate(move(0, [(600, 1), (620, 2)]), by: 0, in: s), .ok, "faster than 25 ms")
        XCTAssertEqual(R.validate(move(0, [(600, 1), (625, 2)]), by: 0, in: s), .ok, "25 ms is fine across holes")
        XCTAssertNotEqual(R.validate(move(0, [(600, 1), (650, 1)]), by: 0, in: s), .ok, "same hole within 60 ms")
        XCTAssertEqual(R.validate(move(0, [(600, 1), (660, 1)]), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(move(0, [(20_001, 1)]), by: 0, in: s), .ok, "after the round")
        XCTAssertEqual(R.validate(move(0, [(0, 0), (20_000, 8)]), by: 0, in: s), .ok, "bounds are inclusive (9 holes)")
        XCTAssertNotEqual(R.validate(move(0, [(-1, 1)]), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(move(0, [(500, 9)]), by: 0, in: s), .ok, "no hole 9")
        XCTAssertNotEqual(R.validate(move(0, [(500, -1)]), by: 0, in: s), .ok)
        for v in [Int.min, Int.max, Int(Int32.max), -Int(Int32.max)] {
            XCTAssertNotEqual(R.validate(move(0, [(v, 1)]), by: 0, in: s), .ok)
            XCTAssertNotEqual(R.validate(move(0, [(500, v)]), by: 0, in: s), .ok)
            XCTAssertNotEqual(R.validate(move(0, [(500, 1), (v, 2)]), by: 0, in: s), .ok)
            XCTAssertNotEqual(R.validate(R.Move(r: v, t: [], h: []), by: 0, in: s), .ok)
            _ = R.apply(move(0, [(v, 1), (500, v)]), by: 0, to: s)   // never traps, even unvalidated
        }
        // Tap cap: 200 OK, 201 not.
        XCTAssertEqual(R.maxTaps, 200)
        let many = (0..<201).map { ($0 * 99, $0 % 9) }
        XCTAssertEqual(R.validate(move(0, Array(many.prefix(200))), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(move(0, many), by: 0, in: s), .ok)
        // Game over.
        let done = state(at: 4)
        XCTAssertNotNil(done.result)
        XCTAssertNotEqual(R.validate(move(4, []), by: 0, in: done), .ok)
    }

    // MARK: Scoring

    func testScoringReactionFloorGoldTrapsAndNoDoubleHits() {
        let pops = [R.Pop(hole: 0, upMs: 1000, downMs: 2000, kind: .normal),
                    R.Pop(hole: 1, upMs: 1000, downMs: 1800, kind: .gold),
                    R.Pop(hole: 2, upMs: 3000, downMs: 3800, kind: .decoy),
                    R.Pop(hole: 0, upMs: 2200, downMs: 3000, kind: .normal),
                    R.Pop(hole: 7, upMs: 4000, downMs: 4600, kind: .hedgehog),
                    R.Pop(hole: 8, upMs: 4000, downMs: 4700, kind: .bomb)]
        // Too early (reaction floor) and too late are misses; exact edges count.
        let none = [Bool](repeating: false, count: pops.count)
        XCTAssertNil(R.target(t: 1089, hole: 0, pops: pops, bopped: none))
        XCTAssertEqual(R.target(t: 1090, hole: 0, pops: pops, bopped: none), 0)
        XCTAssertEqual(R.target(t: 2060, hole: 0, pops: pops, bopped: none), 0)
        XCTAssertNil(R.target(t: 2061, hole: 0, pops: pops, bopped: none))
        XCTAssertNil(R.target(t: 1500, hole: 3, pops: pops, bopped: none), "empty hole")

        var play = R.Play(pops: pops)
        XCTAssertNil(play.tap(t: 1050, hole: 0), "faster than a human")
        XCTAssertEqual(play.tap(t: 1300, hole: 0), 0)
        XCTAssertNil(play.tap(t: 1400, hole: 0), "already bopped")
        XCTAssertEqual(play.tap(t: 1500, hole: 1), 1)
        XCTAssertEqual(play.tap(t: 2400, hole: 0), 3, "next mole in the same hole")
        XCTAssertEqual(play.tap(t: 3300, hole: 2), 2)
        XCTAssertEqual(play.tap(t: 4300, hole: 7), 4)
        XCTAssertEqual(play.tap(t: 4400, hole: 8), 5)
        XCTAssertNil(play.tap(t: 4500, hole: 8), "a bomb only goes off once")
        XCTAssertEqual(play.tally, R.Tally(score: 1 + 3 + 1 - 2 - 3 - 5, hits: 3, golds: 1, traps: 3, bombs: 1, taps: 9))
    }

    func testApplyScoresAgainstTheSeededScheduleAndDecidesTheMatch() {
        var s = newState(99)
        // Seat 0, round 1: tap every mole (not the traps) 200 ms after it rises.
        let pops = R.schedule(seed: s.seed, round: 0, seat: 0)
        var log = R.TapLog()
        for p in pops where !p.kind.isTrap { _ = log.add(t: p.upMs + 200, hole: p.hole) }
        let m = R.Move(r: 0, t: log.t, h: log.h)
        XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
        s = R.apply(m, by: 0, to: s)
        let perfect = 36 * 1 + 4 * 3
        XCTAssertEqual(R.tally(s, round: 0, seat: 0)?.score, perfect)
        XCTAssertEqual(R.tally(s, round: 0, seat: 0)?.hits, 40)
        XCTAssertEqual(R.tally(s, round: 0, seat: 0)?.traps, 0)
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertEqual(R.scoreboard(of: s).lines[0].detail, "R1 \(perfect)")
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 1 · Fast")
        // Strict alternation: seat 1 R1, seat 0 R2, seat 1 R2 (seat 1 finishes the match).
        s = R.apply(move(1, []), by: 1, to: s)
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 2 · Frenzy")
        s = R.apply(move(2, []), by: 0, to: s)
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertNil(s.result)
        s = R.apply(move(3, []), by: 1, to: s)
        XCTAssertEqual(s.result, .win(0))
        XCTAssertEqual(R.scoreboard(of: s).lines[0].detail, "R1 \(perfect) · R2 0")
        XCTAssertEqual(R.scoreboard(of: s).status, "Game over")
        // All empty = draw.
        XCTAssertEqual(state(at: 4).result, .draw)
    }

    func testTapLogMatchesValidate() {
        var log = R.TapLog()
        XCTAssertEqual(log.add(t: 500, hole: 1), 500)
        XCTAssertEqual(log.add(t: 500, hole: 2), 525, "two thumbs in one frame: nudged 25 ms")
        XCTAssertNil(log.add(t: 555, hole: 1), "same hole within 60 ms")
        XCTAssertEqual(log.add(t: 600, hole: 8), 600, "hole 8 exists")
        XCTAssertNil(log.add(t: 700, hole: 9))
        XCTAssertNil(log.add(t: 20_001, hole: 1))
        XCTAssertEqual(log.add(t: 19_990, hole: 3), 19_990)
        XCTAssertNil(log.add(t: 19_990, hole: 4), "nudge would leave the round")
        XCTAssertEqual(R.validate(R.Move(r: 0, t: log.t, h: log.h), by: 0, in: newState()), .ok)
        var full = R.TapLog()
        for i in 0..<260 { _ = full.add(t: i * 70, hole: i % 9) }
        XCTAssertEqual(full.t.count, R.maxTaps)
    }

    // MARK: Bot + live scorer

    func testBotRoundsAreValidAndPlausible() {
        var scores: [Int] = []
        for k in 0..<60 {
            var s = newState(UInt64(k) + 1)
            var rng = SeededRandom(seed: s.seed, stream: 3)
            while case .turn(let seat) = R.phase(of: s) {
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                let round = R.order[s.step].round
                s = R.apply(m, by: seat, to: s)
                if let t = R.tally(s, round: round, seat: seat) { scores.append(t.score) }
            }
            XCTAssertNotNil(s.result)
        }
        let avg = Double(scores.reduce(0, +)) / Double(scores.count)
        XCTAssertGreaterThan(avg, 20)
        XCTAssertLessThan(avg, 70)
    }

    // MARK: Turn order + reveal

    /// One round per turn, strictly alternating; seat 1 plays the last round, so seat 0 gets the final result.
    func testTurnOrderAlternatesAndSeat1Finishes() {
        XCTAssertEqual(R.order.map { [$0.round, $0.seat] }, [[0, 0], [0, 1], [1, 0], [1, 1]])
        var s = newState(11)
        var seats: [Seat] = []
        var rng = SeededRandom(seed: s.seed, stream: 4)
        while case .turn(let seat) = R.phase(of: s) {
            seats.append(seat)
            s = R.apply(R.botMove(for: seat, in: s, rng: &rng), by: seat, to: s)
            if s.step < R.stepCount { XCTAssertNotEqual(R.phase(of: s).activeSeat, seat, "every move ends the turn") }
        }
        XCTAssertEqual(seats, [0, 1, 0, 1])
        XCTAssertNotNil(s.result)
    }

    func testDescriptorRevealsScoresAndIsNew() {
        let d = BurrowBopGame.descriptor
        XCTAssertTrue(d.revealsScoresInBubble)
        XCTAssertEqual(d.category, .arcade)
        XCTAssertEqual(d.rulesVersion, 2)
    }

    /// The stage scores live with `Play.tap` on the recorded (TapLog) times; that must equal what `apply` stores.
    func testLiveScorerEqualsApply() {
        for k in 0..<40 {
            var s = newState(UInt64(k) * 31 + 5)
            var rng = SeededRandom(seed: s.seed, stream: 9)
            while case .turn(let seat) = R.phase(of: s) {
                let round = R.order[s.step].round
                let pops = R.schedule(seed: s.seed, round: round, seat: seat)
                // Raw "finger" input: frame-quantized times, some double taps, some two-thumb frames.
                var raw: [(Int, Int)] = []
                for p in pops where rng.chance(0.8) {
                    let t = (p.upMs + rng.int(in: 40...500)) / 16 * 16
                    raw.append((t, p.hole))
                    if rng.chance(0.2) { raw.append((t, rng.int(R.holeCount))) }
                    if rng.chance(0.1) { raw.append((t + 30, p.hole)) }
                }
                raw.sort { $0.0 < $1.0 }
                var live = R.Play(pops: pops)
                var log = R.TapLog()
                for (t, h) in raw {
                    guard let at = log.add(t: t, hole: h) else { continue }
                    live.tap(t: at, hole: h)
                }
                let m = R.Move(r: s.step, t: log.t, h: log.h)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                s = R.apply(m, by: seat, to: s)
                XCTAssertEqual(R.tally(s, round: round, seat: seat), live.tally)
            }
        }
    }

    func testStateSurvivesJSON() throws {
        var s = newState(5)
        var rng = SeededRandom(seed: s.seed, stream: 1)
        s = R.apply(R.botMove(for: 0, in: s, rng: &rng), by: 0, to: s)
        let back = try JSONDecoder().decode(R.State.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        XCTAssertEqual(R.fingerprint(of: back), R.fingerprint(of: s))
    }

    // MARK: Anti-redo store

    func testRoundStoreRoundTrip() {
        let s = state(at: 2, seed: 0xABCDEF)
        let id = BurrowBopRoundStore.id(s)
        BurrowBopRoundStore.clear(id)
        XCTAssertNil(BurrowBopRoundStore.load(id))
        var log = R.TapLog()
        _ = log.add(t: 1200, hole: 3)
        _ = log.add(t: 1500, hole: 0)
        BurrowBopRoundStore.save(id, log: log)
        XCTAssertEqual(BurrowBopRoundStore.load(id), R.Move(r: 2, t: [1200, 1500], h: [3, 0]))
        XCTAssertEqual(R.validate(BurrowBopRoundStore.load(id)!, by: R.order[2].seat, in: s), .ok)
        BurrowBopRoundStore.clear(id)
        XCTAssertNil(BurrowBopRoundStore.load(id))
    }

    /// A frantic real player: 200 taps in every round (the cap), irregular times. The message must stay < 5000 chars.
    func testWorstCaseURLFits() throws {
        var s = newState(3)
        var rng = SeededRandom(seed: s.seed, stream: 77)
        var record = MatchRecord<R>(gameID: "burrow-bop", rulesVersion: BurrowBopGame.descriptor.rulesVersion,
                                    matchID: String(repeating: "x", count: 36), seed: s.seed, players: ["a", "b"], options: [:], moves: [])
        var longest = 0
        while case .turn(let seat) = R.phase(of: s) {
            var log = R.TapLog()
            var t = 0
            while log.t.count < R.maxTaps, t < R.roundMs {
                t += rng.int(in: 30...150)
                _ = log.add(t: t, hole: rng.int(R.holeCount))
            }
            XCTAssertGreaterThanOrEqual(log.t.count, R.maxTaps - 5)
            let m = R.Move(r: s.step, t: log.t, h: log.h)
            XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
            record.moves.append(SeatedMove(seat: seat, move: m))
            s = R.apply(m, by: seat, to: s)
            if R.phase(of: s).activeSeat != seat {
                let url = try MatchCodec.encode(record, finalState: s, senderID: record.players[seat])
                longest = max(longest, url.absoluteString.count)
            }
        }
        print("BURROW-BOP worst-case URL:", longest)
        XCTAssertLessThan(longest, 5000)
    }

    func testCatalogAndContract() {
        XCTAssertTrue(GameCatalog.all.contains { $0.id == "burrow-bop" })
        let report = SelfTest.run(R.self, descriptor: BurrowBopGame.descriptor, config: SelfTestConfig())
        XCTAssertTrue(report.passed, report.description)
        XCTAssertLessThan(report.longestURL, 5000)
        print("BURROW-BOP:", report)
    }
}
