import XCTest
@testable import GameRoomLab

/// Burrow Bop: schedule (deterministic, fair, no overlaps), validate (hostile input), scoring (reaction floor, gold,
/// sleepy, no double hits), bots, the shared live scorer, and the anti-redo store.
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
                    counts.append([pops.count, pops.filter { $0.kind == .gold }.count, pops.filter { $0.kind == .decoy }.count])
                    XCTAssertEqual(pops.first?.kind, .normal)
                    var lastDown = [Int](repeating: -1_000, count: R.holeCount)
                    var lastUp = -1
                    for p in pops {
                        XCTAssertTrue((0..<R.holeCount).contains(p.hole))
                        XCTAssertGreaterThanOrEqual(p.upMs, lastUp, "sorted")
                        lastUp = p.upMs
                        XCTAssertGreaterThanOrEqual(p.upMs, 0)
                        XCTAssertLessThanOrEqual(p.downMs, R.roundMs - 100, "ends inside the round")
                        XCTAssertGreaterThanOrEqual(p.downMs - p.upMs, 300)
                        XCTAssertGreaterThanOrEqual(p.upMs, lastDown[p.hole] + R.holeRestMs, "same-hole overlap (seed \(seed))")
                        lastDown[p.hole] = p.downMs
                    }
                    // At most 2 (Easy, mostly 1) / 3 (Frenzy) moles up at once.
                    let maxTogether = (0..<2000).map { i -> Int in
                        let t = i * 10
                        return pops.filter { $0.upMs <= t && t < $0.downMs }.count
                    }.max() ?? 0
                    XCTAssertLessThanOrEqual(maxTogether, pf.maxTogether)
                }
                XCTAssertEqual(counts[0], counts[1], "both seats get the same counts")
                XCTAssertEqual(counts[0], [pf.waves.reduce(0, +), pf.golds, pf.decoys])
            }
        }
        XCTAssertEqual(R.profile(round: 0).waves.reduce(0, +), 16)
        XCTAssertEqual(R.profile(round: 1).waves.reduce(0, +), 32)
    }

    func testEasyIsMostlyOneMoleAtATime() {
        var single = 0, total = 0
        for k in 0..<50 {
            let pops = R.schedule(seed: MatchSeed(UInt64(k)), round: 0, seat: 0)
            for i in 0..<200 {
                let t = 900 + i * 95
                let up = pops.filter { $0.upMs <= t && t < $0.downMs }.count
                if up > 0 { total += 1; if up == 1 { single += 1 } }
            }
        }
        XCTAssertGreaterThan(Double(single) / Double(total), 0.8)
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
        XCTAssertEqual(R.validate(move(0, [(0, 0), (20_000, 5)]), by: 0, in: s), .ok, "bounds are inclusive")
        XCTAssertNotEqual(R.validate(move(0, [(-1, 1)]), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(move(0, [(500, 6)]), by: 0, in: s), .ok, "no hole 6")
        XCTAssertNotEqual(R.validate(move(0, [(500, -1)]), by: 0, in: s), .ok)
        for v in [Int.min, Int.max, Int(Int32.max), -Int(Int32.max)] {
            XCTAssertNotEqual(R.validate(move(0, [(v, 1)]), by: 0, in: s), .ok)
            XCTAssertNotEqual(R.validate(move(0, [(500, v)]), by: 0, in: s), .ok)
            XCTAssertNotEqual(R.validate(move(0, [(500, 1), (v, 2)]), by: 0, in: s), .ok)
            XCTAssertNotEqual(R.validate(R.Move(r: v, t: [], h: []), by: 0, in: s), .ok)
            _ = R.apply(move(0, [(v, 1), (500, v)]), by: 0, to: s)   // never traps, even unvalidated
        }
        // Tap cap: 160 OK, 161 not.
        let many = (0..<161).map { ($0 * 100, $0 % 6) }
        XCTAssertEqual(R.validate(move(0, Array(many.prefix(160))), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(move(0, many), by: 0, in: s), .ok)
        // Game over.
        let done = state(at: 4)
        XCTAssertNotNil(done.result)
        XCTAssertNotEqual(R.validate(move(4, []), by: 0, in: done), .ok)
    }

    // MARK: Scoring

    func testScoringReactionFloorGoldDecoyAndNoDoubleHits() {
        let pops = [R.Pop(hole: 0, upMs: 1000, downMs: 2000, kind: .normal),
                    R.Pop(hole: 1, upMs: 1000, downMs: 1800, kind: .gold),
                    R.Pop(hole: 2, upMs: 3000, downMs: 3800, kind: .decoy),
                    R.Pop(hole: 0, upMs: 2200, downMs: 3000, kind: .normal)]
        // Too early (reaction floor) and too late are misses; exact edges count.
        XCTAssertNil(R.target(t: 1089, hole: 0, pops: pops, bopped: [false, false, false, false]))
        XCTAssertEqual(R.target(t: 1090, hole: 0, pops: pops, bopped: [false, false, false, false]), 0)
        XCTAssertEqual(R.target(t: 2060, hole: 0, pops: pops, bopped: [false, false, false, false]), 0)
        XCTAssertNil(R.target(t: 2061, hole: 0, pops: pops, bopped: [false, false, false, false]))
        XCTAssertNil(R.target(t: 1500, hole: 3, pops: pops, bopped: [false, false, false, false]), "empty hole")

        var play = R.Play(pops: pops)
        XCTAssertNil(play.tap(t: 1050, hole: 0), "faster than a human")
        XCTAssertEqual(play.tap(t: 1300, hole: 0), 0)
        XCTAssertNil(play.tap(t: 1400, hole: 0), "already bopped")
        XCTAssertEqual(play.tap(t: 1500, hole: 1), 1)
        XCTAssertEqual(play.tap(t: 2400, hole: 0), 3, "next mole in the same hole")
        XCTAssertEqual(play.tap(t: 3300, hole: 2), 2)
        XCTAssertEqual(play.tally, R.Tally(score: 1 + 3 + 1 - 2, hits: 3, golds: 1, decoys: 1, taps: 6))
    }

    func testApplyScoresAgainstTheSeededScheduleAndDecidesTheMatch() {
        var s = newState(99)
        // Seat 0, round 1: tap every mole 200 ms after it rises.
        let pops = R.schedule(seed: s.seed, round: 0, seat: 0)
        var log = R.TapLog()
        for p in pops { _ = log.add(t: p.upMs + 200, hole: p.hole) }
        let m = R.Move(r: 0, t: log.t, h: log.h)
        XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
        s = R.apply(m, by: 0, to: s)
        let perfect = 14 * 1 + 2 * 3
        XCTAssertEqual(R.tally(s, round: 0, seat: 0)?.score, perfect)
        XCTAssertEqual(R.tally(s, round: 0, seat: 0)?.hits, 16)
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertEqual(R.scoreboard(of: s).lines[0].detail, "R1 \(perfect)")
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 1 · Easy")
        // Seat 1 plays both of its rounds (R1 then R2) in one turn, then seat 0 plays R2.
        s = R.apply(move(1, []), by: 1, to: s)
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 2 · Frenzy")
        s = R.apply(move(2, []), by: 1, to: s)
        XCTAssertEqual(R.phase(of: s), .turn(0))
        s = R.apply(move(3, []), by: 0, to: s)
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
        XCTAssertNil(log.add(t: 600, hole: 7))
        XCTAssertNil(log.add(t: 20_001, hole: 1))
        XCTAssertEqual(log.add(t: 19_990, hole: 3), 19_990)
        XCTAssertNil(log.add(t: 19_990, hole: 4), "nudge would leave the round")
        XCTAssertEqual(R.validate(R.Move(r: 0, t: log.t, h: log.h), by: 0, in: newState()), .ok)
        var full = R.TapLog()
        for i in 0..<200 { _ = full.add(t: i * 90, hole: i % 6) }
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
        XCTAssertGreaterThan(avg, 8)
        XCTAssertLessThan(avg, 40)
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
        XCTAssertEqual(R.validate(BurrowBopRoundStore.load(id)!, by: 1, in: s), .ok)
        BurrowBopRoundStore.clear(id)
        XCTAssertNil(BurrowBopRoundStore.load(id))
    }

    /// A frantic real player: 160 taps in every round (the cap), irregular times. The message must stay < 5000 chars.
    func testWorstCaseURLFits() throws {
        var s = newState(3)
        var rng = SeededRandom(seed: s.seed, stream: 77)
        var record = MatchRecord<R>(gameID: "burrow-bop", rulesVersion: BurrowBopGame.descriptor.rulesVersion,
                                    matchID: String(repeating: "x", count: 36), seed: s.seed, players: ["a", "b"], options: [:], moves: [])
        var longest = 0
        while case .turn(let seat) = R.phase(of: s) {
            var log = R.TapLog()
            var t = 0
            while log.t.count < R.maxTaps {
                t += rng.int(in: 60...140)
                _ = log.add(t: t, hole: rng.int(R.holeCount))
            }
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
