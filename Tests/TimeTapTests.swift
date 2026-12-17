import XCTest
@testable import GameRoomLab

/// TimeTap: targets, scoring math, validation, turn order, two visible rounds + a hidden tiebreaker on a tie, winner, bot.
final class TimeTapTests: XCTestCase {
    typealias R = TimeTapRules

    private func newMatch(_ seed: UInt64 = 0x71AE) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    private func play(_ s: R.State, _ p: Int) -> R.State {
        let seat = R.seatFor(step: s.step)
        let m = R.Move(r: s.step, p: p)
        XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
        return R.apply(m, by: seat, to: s)
    }

    /// Plays `offsets` (ms from the target) for the next steps.
    private func play(_ s: R.State, offsets: [Int]) -> R.State {
        offsets.reduce(s) { s, off in play(s, s.targets[R.roundFor(step: s.step)] * 10 + off) }
    }

    func testTargetsAreDeterministicInRangeAndShared() {
        for seed in UInt64(1)...300 {
            let a = newMatch(seed), b = newMatch(seed)
            XCTAssertEqual(a.targets, b.targets)
            XCTAssertEqual(a.targets.count, 3)
            for (round, t) in a.targets.enumerated() { XCTAssertTrue(R.targetRanges[round].contains(t), "\(round) \(t)") }
        }
        XCTAssertNotEqual(newMatch(1).targets, newMatch(2).targets)
        // Both seats play the same target in a round (it's per round, not per seat).
        var s = newMatch()
        let t0 = s.targets[0]
        s = play(s, 1000)
        XCTAssertEqual(s.targets[0], t0)
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 1 of 2 · Target \(R.format(t0)) s")
        // Including the tiebreaker's target: every round's target in 0.50...15.00 s, in hundredths.
        for seed in UInt64(1)...300 {
            for t in newMatch(seed).targets { XCTAssertTrue((50...1500).contains(t), "\(t)") }
        }
    }

    func testScoringIsSymmetricAndRoundsToHundredths() {
        XCTAssertEqual(R.signedMiss(pressMs: 1280, targetHundredths: 128), 0)
        XCTAssertEqual(R.signedMiss(pressMs: 1450, targetHundredths: 128), 17)
        XCTAssertEqual(R.signedMiss(pressMs: 1110, targetHundredths: 128), -17)
        XCTAssertEqual(R.signedMiss(pressMs: 1284, targetHundredths: 128), 0)
        XCTAssertEqual(R.signedMiss(pressMs: 1285, targetHundredths: 128), 1)
        XCTAssertEqual(R.signedMiss(pressMs: 1275, targetHundredths: 128), -1)
        XCTAssertEqual(R.signedMiss(pressMs: 1276, targetHundredths: 128), 0)
        XCTAssertEqual(R.signedMiss(pressMs: 2280, targetHundredths: 128), 100)
        XCTAssertEqual(R.format(117), "1.17")
        XCTAssertEqual(R.format(5), "0.05")
        XCTAssertEqual(R.format(500), "5.00")
        XCTAssertEqual(R.missText(17), "0.17 late")
        XCTAssertEqual(R.missText(-3), "0.03 early")
        XCTAssertEqual(R.missText(1), "perfect")
    }

    func testCapAndEarlyPressesAreScored() {
        var s = newMatch()
        let t = s.targets[0]
        let cap = R.capMs(s, round: 0)
        XCTAssertEqual(cap, t * 10 + 5000)
        s = play(s, cap)                       // nobody pressed: 5.00
        XCTAssertEqual(R.points(s, seat: 0, round: 0), 500)
        s = play(s, 0)                         // pressed at GO: early by the whole target
        XCTAssertEqual(R.points(s, seat: 1, round: 0), t)
        XCTAssertEqual(s.offset[1][0], -t)
    }

    func testValidateRejectsHostileAndOutOfTurnMoves() {
        let s = newMatch()
        let cap = R.capMs(s, round: 0)
        for p in [-1, cap + 1, Int.min, Int.max] {
            XCTAssertNotEqual(R.validate(R.Move(r: 0, p: p), by: 0, in: s), .ok, "p \(p)")
        }
        for r in [-1, 1, 6, Int.min, Int.max] {
            XCTAssertNotEqual(R.validate(R.Move(r: r, p: 1000), by: 0, in: s), .ok, "r \(r)")
        }
        XCTAssertNotEqual(R.validate(R.Move(r: 0, p: 1000), by: 1, in: s), .ok, "seat 1 can't open")
        XCTAssertEqual(R.validate(R.Move(r: 0, p: 0), by: 0, in: s), .ok)
        XCTAssertEqual(R.validate(R.Move(r: 0, p: cap), by: 0, in: s), .ok)
        // A replayed old move (wrong step) is rejected.
        let s1 = play(s, 1200)
        XCTAssertNotEqual(R.validate(R.Move(r: 0, p: 1200), by: 1, in: s1), .ok)
        XCTAssertEqual(R.validate(R.Move(r: 1, p: 1200), by: 1, in: s1), .ok)
        // Apply ignores an invalid move instead of trapping.
        XCTAssertEqual(R.apply(R.Move(r: 0, p: Int.max), by: 0, to: s), s)
    }

    func testTwoVisibleRoundsThenAClearWinnerEndsTheMatch() {
        XCTAssertEqual(R.visibility(round: 0), .visible)
        XCTAssertEqual(R.visibility(round: 1), .visible)
        XCTAssertEqual(R.visibility(round: 2), .blind)
        var s = newMatch()
        let seats = (0..<4).map { step -> Seat in
            defer { s = play(s, s.targets[R.roundFor(step: s.step)] * 10 + (R.seatFor(step: s.step) == 0 ? 1000 : 300)) }
            XCTAssertEqual(R.phase(of: s), .turn(R.seatFor(step: step)))
            XCTAssertFalse(R.inTiebreaker(s))
            return R.seatFor(step: s.step)
        }
        XCTAssertEqual(seats, [0, 1, 0, 1])
        XCTAssertEqual(R.scoreboard(of: newMatch()).status?.hasPrefix("Round 1 of 2"), true)
        XCTAssertEqual(s.step, 4)
        XCTAssertEqual(R.total(s, seat: 0), 200)
        XCTAssertEqual(R.total(s, seat: 1), 60)
        XCTAssertEqual(R.phase(of: s), .finished(.win(1)))
        XCTAssertFalse(R.hasTiebreaker(s))
        // No tie: tiebreaker moves are rejected (by any seat, any time).
        for seat in 0..<2 {
            for r in [4, 5, 6] { XCTAssertNotEqual(R.validate(R.Move(r: r, p: 1000), by: seat, in: s), .ok) }
        }
        // Even in a hand-made unfinished state at step 4 without a tie.
        var forged = s
        forged.result = nil
        XCTAssertEqual(R.validate(R.Move(r: 4, p: 1000), by: 0, in: forged), .illegal("no tiebreaker"))
        let board = R.scoreboard(of: s)
        XCTAssertEqual(board.lines.map(\.score), ["2.00", "0.60"])
        XCTAssertEqual(board.lines[1].detail, "R2 0.30 late")
        XCTAssertEqual(board.status, "Game over")
    }

    func testTieAfterRoundTwoPlaysAHiddenTiebreaker() {
        var s = newMatch()
        s = play(s, offsets: [300, -200, -100, 200])   // 0.40 each
        XCTAssertNil(s.result)
        XCTAssertEqual(R.regularTotal(s, seat: 0), R.regularTotal(s, seat: 1))
        XCTAssertTrue(R.inTiebreaker(s))
        XCTAssertTrue(R.hasTiebreaker(s))
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(R.roundFor(step: s.step), R.tiebreakerRound)
        XCTAssertEqual(R.visibility(round: R.roundFor(step: s.step)), .blind)
        XCTAssertEqual(R.scoreboard(of: s).status, "Tiebreaker · timer hidden")
        XCTAssertNotEqual(R.validate(R.Move(r: 4, p: 1000), by: 1, in: s), .ok, "seat 0 opens the tiebreaker")
        XCTAssertNotEqual(R.validate(R.Move(r: 5, p: 1000), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(R.Move(r: 4, p: R.capMs(s, round: 2) + 1), by: 0, in: s), .ok)
        s = play(s, s.targets[2] * 10 + 120)
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertTrue(R.inTiebreaker(s))
        s = play(s, s.targets[2] * 10 - 50)
        XCTAssertEqual(s.step, 6)
        XCTAssertEqual(R.total(s, seat: 0), 52)
        XCTAssertEqual(R.total(s, seat: 1), 45)
        XCTAssertEqual(s.result, .win(1))
        XCTAssertFalse(R.inTiebreaker(s))
        XCTAssertTrue(R.hasTiebreaker(s))
        XCTAssertEqual(R.scoreboard(of: s).lines[1].detail, "R3 0.05 early")
        XCTAssertNotEqual(R.validate(R.Move(r: 6, p: 1000), by: 0, in: s), .ok)
        // Fingerprints differ through the tiebreaker steps.
        XCTAssertNotEqual(R.fingerprint(of: s), R.fingerprint(of: play(newMatch(), offsets: [300, -200, -100, 200])))
    }

    func testOwnerExampleAndDraw() {
        // "I missed by 1.00 then 0.17 = 1.17; the friend had 1.13, so they win." Decided after round 2.
        var s = newMatch()
        let t = s.targets.map { $0 * 10 }
        s = play(s, t[0] + 1000); s = play(s, t[0] - 1000)
        s = play(s, t[1] - 170); s = play(s, t[1] + 130)
        XCTAssertEqual(R.total(s, seat: 0), 117)
        XCTAssertEqual(R.total(s, seat: 1), 113)
        XCTAssertEqual(s.result, .win(1))
        XCTAssertEqual(s.step, 4)
        // Equal totals after round 2 -> tiebreaker; equal again after it -> draw.
        var d = newMatch(7)
        for _ in 0..<4 { d = play(d, d.targets[R.roundFor(step: d.step)] * 10 + 250) }
        XCTAssertNil(d.result)
        d = play(d, offsets: [-80, 80])
        XCTAssertEqual(d.step, 6)
        XCTAssertEqual(d.result, .draw)
        // A tiebreaker win for seat 0 (both perfect in the regular rounds).
        var w = newMatch(9)
        w = play(w, offsets: [0, 0, 0, 0, 30, 80])
        XCTAssertEqual(w.result, .win(0))
    }

    func testBotIsValidAndFinishes() {
        for seed in UInt64(1)...60 {
            var s = newMatch(seed)
            var rng = SeededRandom(seed: MatchSeed(seed), stream: 5)
            var n = 0
            while case .turn(let seat) = R.phase(of: s) {
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                s = R.apply(m, by: seat, to: s)
                n += 1
            }
            XCTAssertEqual(n, s.step)
            XCTAssertTrue(n == 4 || (n == 6 && R.regularTotal(s, seat: 0) == R.regularTotal(s, seat: 1)), "\(n)")
            XCTAssertNotNil(s.result)
        }
        // Bots are valid in every state of a tiebreaker too (and in finished states they don't trap).
        var s = play(newMatch(3), offsets: [100, 100, -100, -100])
        var rng = SeededRandom(seed: MatchSeed(3), stream: 1)
        for _ in 0..<2 {
            guard case .turn(let seat) = R.phase(of: s) else { return XCTFail("tiebreaker expected") }
            let m = R.botMove(for: seat, in: s, rng: &rng)
            XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
            s = R.apply(m, by: seat, to: s)
        }
        XCTAssertNotNil(s.result)
        _ = R.botMove(for: 0, in: s, rng: &rng)
    }

    @MainActor func testIconRenders() {
        let img = GameArt.image(size: CGSize(width: 60, height: 60)) { ctx, r in TimeTapGame.drawIcon(in: ctx, rect: r) }
        XCTAssertEqual(img.size, CGSize(width: 60, height: 60))
        XCTAssertNotNil(img.pngData())
    }

    func testDescriptor() {
        let d = TimeTapGame.descriptor
        XCTAssertEqual(d.id, "time-tap")
        XCTAssertEqual(d.category, .time)
        XCTAssertTrue(d.revealsScoresInBubble)
    }
}
