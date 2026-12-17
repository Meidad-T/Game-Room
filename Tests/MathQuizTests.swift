import XCTest
@testable import GameRoomLab

/// Math Quiz: question generation (deterministic, fair slots, own operands, integer answers, options), scoring
/// (wrong +2 s, the 20 s cap, totals), validation of hostile taps, turn order, winner, bot.
final class MathQuizTests: XCTestCase {
    typealias R = MathQuizRules

    private func newMatch(_ seed: UInt64 = 0x3A7) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    private func qs(_ s: R.State, seat: Seat? = nil) -> [R.Question] {
        R.questions(seed: s.seed, seat: seat ?? R.seatFor(step: s.step), round: R.roundFor(step: s.step))
    }

    /// Every question answered right at `ms` ms.
    private func clean(_ s: R.State, ms: Int) -> R.Move {
        R.Move(r: s.step, t: qs(s).map { [$0.correct, ms] })
    }

    private func play(_ s: R.State, _ m: R.Move) -> R.State {
        let seat = R.seatFor(step: s.step)
        XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
        return R.apply(m, by: seat, to: s)
    }

    private func wrongOption(_ q: R.Question, _ k: Int = 1) -> Int { (q.correct + k) % R.optionCount }

    // MARK: Generation

    func testGenerationIsDeterministicAndSeeded() {
        let a = newMatch(11), b = newMatch(11)
        for round in 0..<2 {
            for seat in 0..<2 {
                XCTAssertEqual(R.questions(seed: a.seed, seat: seat, round: round), R.questions(seed: b.seed, seat: seat, round: round))
            }
        }
        XCTAssertNotEqual(R.questions(seed: MatchSeed(1), seat: 0, round: 0), R.questions(seed: MatchSeed(2), seat: 0, round: 0))
    }

    func testSameSlotsForBothSeatsButOwnOperands() {
        for seed in UInt64(1)...400 {
            for round in 0..<2 {
                let q0 = R.questions(seed: MatchSeed(seed), seat: 0, round: round)
                let q1 = R.questions(seed: MatchSeed(seed), seat: 1, round: round)
                XCTAssertEqual(q0.count, 5)
                XCTAssertEqual(q0.map(\.slot), q1.map(\.slot), "seed \(seed) round \(round)")
                XCTAssertEqual(Set(q0.map(\.slot.kind)), Set(R.roundKinds[round]), "every template once per round")
                for i in 0..<5 { XCTAssertNotEqual(q0[i].operands, q1[i].operands, "seed \(seed) r\(round) q\(i)") }
            }
        }
    }

    func testQuestionsAreIntegerBoundedAndOptionsAreSound() {
        var kinds = Set<R.Kind>()
        for seed in UInt64(1)...600 {
            for round in 0..<2 {
                for seat in 0..<2 {
                    for q in R.questions(seed: MatchSeed(seed), seat: seat, round: round) {
                        kinds.insert(q.slot.kind)
                        let o = q.operands
                        XCTAssertTrue(o.allSatisfy { $0 >= 1 && $0 <= 500 }, "\(q.text)")
                        XCTAssertEqual(R.answer(q.slot, o), q.answer)
                        XCTAssertGreaterThanOrEqual(q.answer, 1, q.text)
                        XCTAssertLessThanOrEqual(q.answer, 420, q.text)
                        switch q.slot.kind {
                        case .div1, .div2:
                            XCTAssertEqual(o[0] % o[1], 0, "exact division \(q.text)")
                            XCTAssertGreaterThan(o[1], 1)
                        case .table:
                            XCTAssertLessThanOrEqual(q.answer, 81)
                        case .mul2:
                            XCTAssertTrue((11...19).contains(o[0]) && (11...19).contains(o[1]), q.text)
                        case .multi:
                            XCTAssertEqual(o.count, 3)
                            XCTAssertEqual(q.tokens.count, 5)
                        default:
                            XCTAssertEqual(o.count, 2)
                        }
                        // Options: 3 distinct, non-negative, the answer exactly once at `correct`.
                        XCTAssertEqual(q.options.count, 3)
                        XCTAssertEqual(Set(q.options).count, 3, "\(q.text) \(q.options)")
                        XCTAssertTrue(q.options.allSatisfy { $0 >= 0 })
                        XCTAssertEqual(q.options.filter { $0 == q.answer }.count, 1)
                        XCTAssertEqual(q.options[q.correct], q.answer)
                        // Plausible: distractors are close to the answer (never a giveaway).
                        for d in q.options where d != q.answer {
                            XCTAssertLessThanOrEqual(abs(d - q.answer), max(25, q.answer), "\(q.text) \(q.options)")
                        }
                    }
                }
            }
        }
        XCTAssertEqual(kinds, Set(R.Kind.allCases))
        // The correct answer's position varies.
        let positions = (UInt64(1)...50).flatMap { R.questions(seed: MatchSeed($0), seat: 0, round: 0).map(\.correct) }
        XCTAssertEqual(Set(positions), [0, 1, 2])
    }

    func testRoundTwoIsHarder() {
        let q = R.questions(seed: MatchSeed(5), seat: 0, round: 1)
        XCTAssertTrue(q.contains { $0.slot.kind == .mul2 })
        XCTAssertTrue(q.contains { $0.text.contains("\u{00D7}") && $0.operands.count == 3 })
        XCTAssertEqual(R.questions(seed: MatchSeed(5), seat: 0, round: 0).map(\.slot.kind).sorted { $0.rawValue < $1.rawValue },
                       [.add2, .sub2, .table, .div1, .teen])
    }

    // MARK: Scoring

    func testScoringWrongTapsAndCap() {
        var s = newMatch()
        let q = qs(s)
        let m = R.Move(r: 0, t: [
            [q[0].correct, 1834],                                              // 1.83
            [wrongOption(q[1]), 900, q[1].correct, 2105],                      // 2.11 + 2
            [wrongOption(q[2], 1), 700, wrongOption(q[2], 2), 1500, q[2].correct, 3000],   // 3.00 + 4
            [],                                                                // time's up: 20
            [wrongOption(q[4]), 5000],                                         // time's up + 2
        ])
        s = play(s, m)
        XCTAssertEqual(s.ms[0][0], [1830, 2110, 3000, 20_000, 20_000])
        XCTAssertEqual(s.wrong[0][0], [0, 1, 2, 0, 1])
        XCTAssertEqual(s.solved[0][0], [true, true, true, false, false])
        XCTAssertEqual(R.points(s, seat: 0, round: 0, question: 1), 4110)
        XCTAssertEqual(R.roundTotal(s, seat: 0, round: 0), 1830 + 4110 + 7000 + 20_000 + 22_000)
        XCTAssertEqual(R.total(s, seat: 0), 54_940)
        XCTAssertEqual(R.format(54_940), "54.94")
        XCTAssertEqual(R.format(5), "0.01")
        XCTAssertEqual(R.format(9820), "9.82")
        let sb = R.scoreboard(of: s)
        XCTAssertEqual(sb.lines[0].score, "54.94")
        XCTAssertEqual(sb.lines[0].detail, "R1 54.94")
        XCTAssertEqual(sb.lines[1].score, "0.00")
        XCTAssertEqual(sb.status, "Round 1 of 2")
    }

    // MARK: Validation

    func testValidateRejectsHostileTaps() {
        let s = newMatch()
        let q = qs(s)
        func bad(_ q0: [Int], _ why: String, file: StaticString = #filePath, line: UInt = #line) {
            var t = q.map { [$0.correct, 1500] }
            t[0] = q0
            XCTAssertNotEqual(R.validate(R.Move(r: 0, t: t), by: 0, in: s), .ok, why, file: file, line: line)
        }
        let c = q[0].correct, w = wrongOption(q[0]), w2 = wrongOption(q[0], 2)
        bad([c, 249], "faster than a human")
        bad([c, 20_001], "over the cap")
        bad([c, -1], "negative time")
        bad([c, Int.max], "Int.max")
        bad([c, Int.min], "Int.min")
        bad([3, 1000], "option out of range")
        bad([-1, 1000], "negative option")
        bad([Int.min, Int.min], "hostile option")
        bad([c], "odd tap list")
        bad([w, 2000, c, 1500], "unsorted")
        bad([w, 1500, c, 1500], "same time twice")
        bad([w, 900, w, 1500, c, 2000], "same wrong option twice")
        bad([c, 900, w, 1500], "tap after the right answer")
        bad([c, 900, c, 1500], "right answer twice")
        bad([w, 900, w2, 1200, c, 1500, w, 1600], "too many taps")
        // Shape / turn.
        let ok = clean(s, ms: 1500)
        XCTAssertEqual(R.validate(ok, by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(ok, by: 1, in: s), .ok, "not your turn")
        XCTAssertNotEqual(R.validate(R.Move(r: 1, t: ok.t), by: 0, in: s), .ok, "wrong step")
        XCTAssertNotEqual(R.validate(R.Move(r: Int.min, t: ok.t), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: Array(ok.t.prefix(4))), by: 0, in: s), .ok, "4 questions")
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: ok.t + [[]]), by: 0, in: s), .ok, "6 questions")
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: []), by: 0, in: s), .ok)
        // Fine: no taps at all (time's up everywhere), the floor exactly, the cap exactly, all wrong then right.
        XCTAssertEqual(R.validate(R.Move(r: 0, t: Array(repeating: [], count: 5)), by: 0, in: s), .ok)
        var edge = ok.t
        edge[0] = [c, 250]
        edge[1] = [q[1].correct, 20_000]
        edge[2] = [wrongOption(q[2]), 400, wrongOption(q[2], 2), 401, q[2].correct, 402]
        XCTAssertEqual(R.validate(R.Move(r: 0, t: edge), by: 0, in: s), .ok)
        // A tampered state never traps.
        var broken = s
        broken.ms = []
        XCTAssertNotEqual(R.validate(ok, by: 0, in: broken), .ok)
        // Rejected moves don't change the state.
        XCTAssertEqual(R.apply(R.Move(r: 0, t: []), by: 0, to: s), s)
    }

    // MARK: Match flow

    func testOrderAndWinner() {
        var s = newMatch()
        XCTAssertEqual(R.phase(of: s), .turn(0))
        s = play(s, clean(s, ms: 2000))           // R1 s0: 10.00
        XCTAssertEqual(R.phase(of: s), .turn(1))
        s = play(s, clean(s, ms: 1500))           // R1 s1: 7.50
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 2 of 2")
        s = play(s, clean(s, ms: 1000))           // R2 s0: 5.00 -> 15.00
        XCTAssertEqual(R.phase(of: s), .turn(1))
        s = play(s, clean(s, ms: 2000))           // R2 s1: 10.00 -> 17.50
        XCTAssertEqual(R.phase(of: s), .finished(.win(0)))
        XCTAssertEqual(R.total(s, seat: 0), 15_000)
        XCTAssertEqual(R.total(s, seat: 1), 17_500)
        XCTAssertEqual(R.scoreboard(of: s).lines[1].detail, "R2 10.00")
        XCTAssertEqual(R.scoreboard(of: s).status, "Game over")
        XCTAssertNotEqual(R.validate(clean(s, ms: 1000), by: 0, in: s), .ok, "game over")
    }

    func testEqualTotalsDraw() {
        var s = newMatch(99)
        for _ in 0..<4 { s = play(s, clean(s, ms: 1234)) }
        XCTAssertEqual(R.phase(of: s), .finished(.draw))
    }

    func testBotIsValidAndHumanLike() {
        for seed in UInt64(1)...60 {
            var s = newMatch(seed)
            var rng = SeededRandom(seed: s.seed, stream: 3)
            while case .turn(let seat) = R.phase(of: s) {
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                for t in m.t { XCTAssertTrue(t.count >= 2 && t[1] >= 700 && t[t.count - 1] <= 5500, "\(t)") }
                s = R.apply(m, by: seat, to: s)
            }
            XCTAssertNotNil(s.result)
        }
    }

    func testInterruptedRoundKeepsAnsweredQuestionsAndCapsTheRest() {
        let s = newMatch()
        let q = qs(s)
        // Two answered, the third had a wrong tap when the app closed; garbage for the fourth.
        let stored = [[q[0].correct, 1200], [q[1].correct, 900], [wrongOption(q[2]), 800], [9, 9]]
        let m = MathQuizStage.interruptedMove(s, stored)
        XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
        let after = R.apply(m, by: 0, to: s)
        XCTAssertEqual(after.solved[0][0], [true, true, false, false, false])
        XCTAssertEqual(R.roundTotal(after, seat: 0, round: 0), 1200 + 900 + 22_000 + 20_000 + 20_000)
        // Nothing stored that makes sense -> all capped, still a valid move.
        let none = MathQuizStage.interruptedMove(s, [[Int.min, Int.max, 5]])
        XCTAssertEqual(R.validate(none, by: 0, in: s), .ok)
    }

    func testMoveRoundTripsThroughJSON() throws {
        let s = newMatch()
        let m = clean(s, ms: 1800)
        let back = try JSONDecoder().decode(R.Move.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back, m)
    }
}
