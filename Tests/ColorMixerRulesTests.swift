import XCTest
@testable import GameRoomLab

/// Color Mixer rules: targets from the science API, hostile-move validation, strict turn order, averages + winner,
/// scores equal to the paint model's, the bot. (The generic contract test also runs on this game automatically.)
final class ColorMixerRulesTests: XCTestCase {
    typealias R = ColorMixerRules

    private func newMatch(_ seed: UInt64 = 0xC0FFEE) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    private func play(_ s: R.State, _ amounts: [Int]) -> R.State {
        let seat = R.seatFor(step: s.step)
        let m = R.Move(s: s.step, amounts: amounts)
        XCTAssertEqual(R.validate(m, by: seat, in: s), .ok, "\(amounts)")
        return R.apply(m, by: seat, to: s)
    }

    /// The exact recipe of the current seat's target (scaled: only ratios matter) -> score 100.
    private func perfect(_ s: R.State) -> [Int] {
        ColorMixerTargets.target(seed: s.seed, round: R.roundFor(step: s.step), seat: R.seatFor(step: s.step)).recipe.map { $0 * 5 }
    }

    func testTargetsComeFromTheScienceAPI() {
        for seed in UInt64(1)...25 {
            let s = newMatch(seed)
            let m = ColorMixerTargets.match(seed: MatchSeed(seed))
            XCTAssertEqual(s.targets, m.map { $0.map { Int($0.color.rgb24) } })
            XCTAssertEqual(s.targets.count, 3)
            XCTAssertTrue(s.targets.allSatisfy { $0.count == 2 })
            XCTAssertEqual(s, newMatch(seed))
        }
        XCTAssertNotEqual(newMatch(1).targets, newMatch(2).targets)
        let s = newMatch()
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 1 of 3")
        XCTAssertEqual(R.scoreboard(of: s).lines.map(\.score), ["0", "0"])
    }

    func testValidateRejectsHostileMoves() {
        let s = newMatch()
        let ok = R.Move(s: 0, amounts: [100, 20, 0, 0, 0])
        XCTAssertEqual(R.validate(ok, by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(ok, by: 1, in: s), .ok, "not your turn")
        XCTAssertNotEqual(R.validate(R.Move(s: 1, amounts: [100, 0, 0, 0, 0]), by: 0, in: s), .ok, "wrong step")
        XCTAssertNotEqual(R.validate(R.Move(s: -1, amounts: [100, 0, 0, 0, 0]), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(R.Move(s: 0, amounts: [0, 0, 0, 0, 0]), by: 0, in: s), .ok, "empty bucket")
        XCTAssertNotEqual(R.validate(R.Move(s: 0, amounts: [-1, 10, 0, 0, 0]), by: 0, in: s), .ok, "negative")
        XCTAssertNotEqual(R.validate(R.Move(s: 0, amounts: [3001, 0, 0, 0, 0]), by: 0, in: s), .ok, "> 300 ml")
        XCTAssertEqual(R.validate(R.Move(s: 0, amounts: [3000, 2000, 0, 0, 0]), by: 0, in: s), .ok, "exactly 500 ml")
        XCTAssertNotEqual(R.validate(R.Move(s: 0, amounts: [3000, 2000, 1, 0, 0]), by: 0, in: s), .ok, "> 500 ml total")
        XCTAssertEqual(R.validate(R.Move(s: 0, amounts: [0, 0, 0, 0, 1]), by: 0, in: s), .ok, "a single drop")
        for e in [Int.min, Int.max, Int.min + 1, Int.max - 1, -Int(Int32.max), 999_999_999] {
            for i in 0..<5 {
                var a = [10, 10, 10, 10, 10]
                a[i] = e
                XCTAssertNotEqual(R.validate(R.Move(s: 0, amounts: a), by: 0, in: s), .ok, "\(e) at \(i)")
            }
            XCTAssertNotEqual(R.validate(R.Move(s: e, amounts: [10, 0, 0, 0, 0]), by: 0, in: s), .ok)
            XCTAssertNotEqual(R.validate(ok, by: e, in: s), .ok)
        }
        // Two paints that would overflow when added must not trap (each is range-checked first).
        var big = R.Move(s: 0, amounts: [0, 0, 0, 0, 0])
        big.r = Int.max; big.y = Int.max
        XCTAssertNotEqual(R.validate(big, by: 0, in: s), .ok)
        // A rejected move leaves the state unchanged.
        XCTAssertEqual(R.apply(R.Move(s: 0, amounts: [0, 0, 0, 0, 0]), by: 0, to: s), s)
        // Malformed states are rejected, not trapped on.
        var bad = s
        bad.scores = [[-1]]
        XCTAssertNotEqual(R.validate(ok, by: 0, in: bad), .ok)
        bad = s
        bad.targets = []
        XCTAssertNotEqual(R.validate(ok, by: 0, in: bad), .ok)
        bad = s
        bad.step = Int.max
        XCTAssertNotEqual(R.validate(ok, by: 0, in: bad), .ok)
    }

    func testStrictAlternationAveragesAndScoreboard() {
        var s = newMatch()
        let order: [(round: Int, seat: Int)] = [(0, 0), (0, 1), (1, 0), (1, 1), (2, 0), (2, 1)]
        for (i, o) in order.enumerated() {
            XCTAssertEqual(s.step, i)
            XCTAssertEqual(R.phase(of: s), .turn(o.seat))
            XCTAssertEqual(R.roundFor(step: s.step), o.round)
            XCTAssertEqual(R.scoreboard(of: s).status, "Round \(o.round + 1) of 3")
            // The other seat may never move now.
            XCTAssertNotEqual(R.validate(R.Move(s: s.step, amounts: [50, 0, 0, 0, 0]), by: 1 - o.seat, in: s), .ok)
            s = play(s, i % 3 == 0 ? perfect(s) : [120, 30, 40, 0, 5])
        }
        XCTAssertNotNil(s.result)
        XCTAssertEqual(R.scoreboard(of: s).status, "Game over")
        for seat in 0..<2 {
            let scores = (0..<3).map { s.scores[seat][$0] }
            XCTAssertTrue(scores.allSatisfy { (0...100).contains($0) })
            let sum = scores.reduce(0, +)
            XCTAssertEqual(R.total(s, seat: seat), sum)
            XCTAssertEqual(R.average(s, seat: seat), (2 * sum + 3) / 6)
            let line = R.scoreboard(of: s).lines[seat]
            XCTAssertEqual(line.score, "\(R.average(s, seat: seat)!)")
            XCTAssertEqual(line.detail, "R1 \(scores[0]) · R2 \(scores[1]) · R3 \(scores[2])")
        }
        // No move after the end.
        XCTAssertNotEqual(R.validate(R.Move(s: 6, amounts: [10, 0, 0, 0, 0]), by: 0, in: s), .ok)
        // Average so far, rounded half up.
        var t = newMatch()
        t.scores = [[96, 87, -1], [100, -1, -1]]
        t.step = 3
        XCTAssertEqual(R.average(t, seat: 0), 92)       // 91.5 -> 92
        XCTAssertEqual(R.average(t, seat: 1), 100)
        XCTAssertEqual(R.scoreboard(of: t).lines[0].detail, "R1 96 · R2 87")
        XCTAssertEqual(R.scoreboard(of: t).lines[1].detail, "R1 100")
    }

    func testScoresAreTheScienceAPIs() {
        var rng = SeededRandom(raw: 77)
        for k in 0..<60 {
            var s = newMatch(UInt64(1000 + k))
            while s.result == nil {
                let seat = R.seatFor(step: s.step), round = R.roundFor(step: s.step)
                var a = (0..<5).map { _ in rng.chance(0.5) ? rng.int(in: 0...900) : 0 }
                if a.reduce(0, +) == 0 { a[rng.int(5)] = rng.int(in: 1...50) }
                let next = play(s, a)
                let target = ColorMixerTargets.target(seed: s.seed, round: round, seat: seat).color
                let mix = ColorMixerPaint.mix(a)!
                XCTAssertEqual(next.scores[seat][round], ColorMixerScore.score(target: target, mix: mix))
                XCTAssertEqual(next.mixes[seat][round], Int(mix.rgb24))
                s = next
            }
        }
        // The exact recipe (any scale) is a perfect 100.
        let s = newMatch(5)
        let next = play(s, perfect(s))
        XCTAssertEqual(next.scores[0][0], 100)
    }

    func testHighestAverageWinsEqualIsDraw() {
        // Seat 1 matches perfectly, seat 0 pours plain red: seat 1 wins.
        var s = newMatch(11)
        while s.result == nil { s = play(s, R.seatFor(step: s.step) == 1 ? perfect(s) : [200, 0, 0, 0, 0]) }
        XCTAssertEqual(s.result, .win(1))
        XCTAssertEqual(R.average(s, seat: 1), 100)
        // Both perfect every round: a draw.
        var d = newMatch(12)
        while d.result == nil { d = play(d, perfect(d)) }
        XCTAssertEqual(d.result, .draw)
        // Winner = higher SUM after round 3 (equal round counts), even when the rounded averages tie.
        var t = newMatch(13)
        t.scores = [[90, 91, 91], [91, 91, 90]]
        XCTAssertEqual(R.total(t, seat: 0), R.total(t, seat: 1))
        var u = newMatch(14)
        while u.result == nil {
            u = play(u, R.seatFor(step: u.step) == 0 ? perfect(u) : [120, 30, 40, 0, 5])
        }
        XCTAssertEqual(u.result, R.total(u, seat: 0) > R.total(u, seat: 1) ? .win(0) : (R.total(u, seat: 0) == R.total(u, seat: 1) ? .draw : .win(1)))
    }

    func testBotIsAlwaysValidAndHumanLike() {
        var scores = [Int]()
        for seed in UInt64(1)...60 {
            var s = newMatch(seed &* 7919)
            var rng = SeededRandom(seed: s.seed, stream: 0xB07)
            while s.result == nil {
                let seat = R.seatFor(step: s.step)
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                XCTAssertTrue(m.amounts.allSatisfy { (0...R.maxPerPaint).contains($0) })
                s = R.apply(m, by: seat, to: s)
                scores.append(s.scores[seat][R.roundFor(step: s.step - 1)])
            }
        }
        let inRange = scores.filter { (70...99).contains($0) }.count
        print("ColorMixer: bot scores min \(scores.min()!) max \(scores.max()!) in 70...99: \(inRange)/\(scores.count)")
        XCTAssertGreaterThanOrEqual(Double(inRange) / Double(scores.count), 0.9)
        XCTAssertGreaterThanOrEqual(scores.min()!, 50)
        // Valid even on a finished / odd state (clamped step).
        var done = newMatch(3)
        var rng = SeededRandom(raw: 1)
        while done.result == nil { done = R.apply(R.botMove(for: R.seatFor(step: done.step), in: done, rng: &rng), by: R.seatFor(step: done.step), to: done) }
        _ = R.botMove(for: 0, in: done, rng: &rng)
    }

    func testMoveWireFormatAndFingerprint() throws {
        let m = R.Move(s: 2, amounts: [124, 0, 35, 600, 4])
        let json = String(data: try JSONEncoder().encode(m), encoding: .utf8)!
        for k in ["\"s\":2", "\"r\":124", "\"y\":0", "\"b\":35", "\"w\":600", "\"k\":4"] { XCTAssertTrue(json.contains(k), json) }
        XCTAssertEqual(try JSONDecoder().decode(R.Move.self, from: json.data(using: .utf8)!), m)
        XCTAssertEqual(R.Move(s: 0, amounts: [1, 2]).amounts, [1, 2, 0, 0, 0])
        let s = newMatch()
        let next = play(s, [100, 0, 0, 0, 0])
        XCTAssertNotEqual(R.fingerprint(of: s), R.fingerprint(of: next))
        var tampered = next
        tampered.scores[0][0] = 100
        XCTAssertNotEqual(R.fingerprint(of: tampered), R.fingerprint(of: next))
    }

    func testVerdicts() {
        XCTAssertEqual(R.verdict(100), "Perfect match")
        XCTAssertEqual(R.verdict(97), "Nearly identical")
        XCTAssertEqual(R.verdict(91), "Excellent")
        XCTAssertEqual(R.verdict(85), "Great mix")
        XCTAssertEqual(R.verdict(72), "Good")
        XCTAssertEqual(R.verdict(60), "Close-ish")
        XCTAssertEqual(R.verdict(12), "Different color")
    }
}
