import XCTest
@testable import GameRoomLab

/// TimeTap: targets, scoring math, validation, turn order, winner, bot.
final class TimeTapTests: XCTestCase {
    typealias R = TimeTapRules

    private func newMatch(_ seed: UInt64 = 0x71AE) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    private func play(_ s: R.State, _ p: Int) -> R.State {
        let seat = R.seatFor(step: s.step)
        let m = R.Move(r: s.step, p: p)
        XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
        return R.apply(m, by: seat, to: s)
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
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 1 of 3 · Target \(R.format(t0)) s")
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

    func testStrictAlternationAndLowestTotalWins() {
        var s = newMatch()
        let seats = (0..<6).map { step -> Seat in
            defer { s = play(s, s.targets[R.roundFor(step: s.step)] * 10 + (R.seatFor(step: s.step) == 0 ? 1000 : 300)) }
            XCTAssertEqual(R.phase(of: s), .turn(R.seatFor(step: step)))
            return R.seatFor(step: s.step)
        }
        XCTAssertEqual(seats, [0, 1, 0, 1, 0, 1])
        XCTAssertEqual(R.total(s, seat: 0), 300)
        XCTAssertEqual(R.total(s, seat: 1), 90)
        XCTAssertEqual(R.phase(of: s), .finished(.win(1)))
        XCTAssertNotEqual(R.validate(R.Move(r: 6, p: 1000), by: 0, in: s), .ok)
        let board = R.scoreboard(of: s)
        XCTAssertEqual(board.lines.map(\.score), ["3.00", "0.90"])
        XCTAssertEqual(board.lines[1].detail, "R3 0.30 late")
        XCTAssertEqual(board.status, "Game over")
    }

    func testOwnerExampleAndDraw() {
        // "I missed by 1.00 then 0.17 = 1.17; the friend had 1.13, so they win." (R3 both perfect.)
        var s = newMatch()
        let t = s.targets.map { $0 * 10 }
        s = play(s, t[0] + 1000); s = play(s, t[0] - 1000)
        s = play(s, t[1] - 170); s = play(s, t[1] + 130)
        s = play(s, t[2]); s = play(s, t[2])
        XCTAssertEqual(R.total(s, seat: 0), 117)
        XCTAssertEqual(R.total(s, seat: 1), 113)
        XCTAssertEqual(s.result, .win(1))
        // Equal totals: draw.
        var d = newMatch(7)
        for _ in 0..<6 { d = play(d, d.targets[R.roundFor(step: d.step)] * 10 + 250) }
        XCTAssertEqual(d.result, .draw)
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
            XCTAssertEqual(n, 6)
        }
    }

    @MainActor func testIconRenders() {
        let img = GameArt.image(size: CGSize(width: 60, height: 60)) { ctx, r in TimeTapGame.drawIcon(in: ctx, rect: r) }
        XCTAssertEqual(img.size, CGSize(width: 60, height: 60))
        XCTAssertNotNil(img.pngData())
    }

    func testDescriptor() {
        let d = TimeTapGame.descriptor
        XCTAssertEqual(d.id, "time-tap")
        XCTAssertEqual(d.category, .new)
        XCTAssertTrue(d.revealsScoresInBubble)
    }
}
