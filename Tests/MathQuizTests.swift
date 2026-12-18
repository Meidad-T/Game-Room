import XCTest
@testable import GameRoomLab

/// Math Quiz: question generation per level (deterministic, fair slots, own operands, integer answers, precedence,
/// options), the creator's level on the first move, scoring (wrong +2 s, the 20 s cap, totals), validation of hostile
/// taps, turn order, winner, bot.
final class MathQuizTests: XCTestCase {
    typealias R = MathQuizRules

    private func newMatch(_ seed: UInt64 = 0x3A7) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    /// The questions of the move to play now (`level` = the creator's pick on the first move).
    private func qs(_ s: R.State, seat: Seat? = nil, level: Int = R.defaultLevel) -> [R.Question] {
        R.questions(seed: s.seed, seat: seat ?? R.seatFor(step: s.step), round: R.roundFor(step: s.step),
                    level: s.step == 0 ? level : s.level)
    }

    /// Every question answered right at `ms` ms (the first move also picks `level`).
    private func clean(_ s: R.State, ms: Int, level: Int = R.defaultLevel) -> R.Move {
        R.Move(r: s.step, t: qs(s, level: level).map { [$0.correct, ms] }, d: s.step == 0 ? level : nil)
    }

    private func q(_ seed: UInt64, seat: Seat = 0, round: Int, level: Int) -> [R.Question] {
        R.questions(seed: MatchSeed(seed), seat: seat, round: round, level: level)
    }

    /// Independent check of the value with the usual precedence (Foundation's expression parser).
    private func expressionValue(_ q: R.Question) -> Double {
        var f = "\(q.operands[0])"
        for (i, op) in q.ops.enumerated() { f += " \(["+", "-", "*", "/"][op.rawValue]) \(q.operands[i + 1]).0" }
        return (NSExpression(format: f).expressionValue(with: nil, context: nil) as? NSNumber)?.doubleValue ?? .nan
    }

    private func play(_ s: R.State, _ m: R.Move) -> R.State {
        let seat = R.seatFor(step: s.step)
        XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
        return R.apply(m, by: seat, to: s)
    }

    private func wrongOption(_ q: R.Question, _ k: Int = 1) -> Int { (q.correct + k) % R.optionCount }

    // MARK: Generation

    func testGenerationIsDeterministicAndSeeded() {
        for level in 0..<3 {
            for round in 0..<2 {
                for seat in 0..<2 {
                    XCTAssertEqual(q(11, seat: seat, round: round, level: level), q(11, seat: seat, round: round, level: level))
                }
            }
            XCTAssertNotEqual(q(1, round: 0, level: level), q(2, round: 0, level: level))
        }
        XCTAssertNotEqual(q(7, round: 0, level: 0).map(\.slot.kind), q(7, round: 0, level: 2).map(\.slot.kind))
    }

    func testSameSlotsForBothSeatsButOwnOperands() {
        for level in 0..<3 {
            for seed in UInt64(1)...300 {
                for round in 0..<2 {
                    let q0 = q(seed, seat: 0, round: round, level: level), q1 = q(seed, seat: 1, round: round, level: level)
                    XCTAssertEqual(q0.count, 5)
                    XCTAssertEqual(q0.map(\.slot), q1.map(\.slot), "seed \(seed) round \(round)")
                    XCTAssertEqual(Set(q0.map(\.slot.kind)), Set(R.levelKinds[level][round]), "every template once per round")
                    for i in 0..<5 { XCTAssertNotEqual(q0[i].operands, q1[i].operands, "L\(level) seed \(seed) r\(round) q\(i)") }
                }
            }
        }
        // Each template belongs to exactly one level and round.
        let all = R.levelKinds.flatMap { $0.flatMap { $0 } }
        XCTAssertEqual(all.count, Set(all).count)
        XCTAssertEqual(Set(all), Set(R.Kind.allCases))
    }

    func testQuestionsAreIntegerBoundedAndOptionsAreSound() {
        var kinds = Set<R.Kind>()
        for level in 0..<3 {
            for seed in UInt64(1)...400 {
                for round in 0..<2 {
                    for seat in 0..<2 {
                        for q in q(seed, seat: seat, round: round, level: level) {
                            kinds.insert(q.slot.kind)
                            let o = q.operands
                            XCTAssertEqual(o.count, q.ops.count + 1)
                            XCTAssertEqual(q.tokens.count, o.count * 2 - 1)
                            XCTAssertTrue(o.allSatisfy { $0 >= 1 && $0 <= 500 }, "\(q.text)")
                            XCTAssertEqual(R.answer(q.slot, o), q.answer)
                            XCTAssertEqual(Double(q.answer), expressionValue(q), "precedence \(q.text)")
                            XCTAssertGreaterThanOrEqual(q.answer, 1, q.text)
                            XCTAssertLessThanOrEqual(q.answer, 460, q.text)
                            // Exact divisions; no negative value mid-way either (left to right after × / ÷).
                            for (i, op) in q.ops.enumerated() where op == .div {
                                XCTAssertTrue(i == 0 || q.ops[i - 1] == .add || q.ops[i - 1] == .sub, q.text)
                                XCTAssertEqual(o[i] % o[i + 1], 0, "exact division \(q.text)")
                                XCTAssertGreaterThan(o[i + 1], 1)
                            }
                            if q.ops == [.add, .sub] { XCTAssertGreaterThan(o[0] + o[1], o[2], q.text) }
                            if q.ops == [.sub, .add] { XCTAssertGreaterThan(o[0], o[1], q.text) }
                            if q.ops == [.mul, .sub] { XCTAssertGreaterThan(o[0] * o[1], o[2], q.text) }
                            if q.ops == [.sub, .mul] { XCTAssertGreaterThan(o[0], o[1] * o[2], q.text) }
                            XCTAssertEqual(o.count == 3, level == 2, "three numbers = Hard only: \(q.text)")
                            // Options: 3 distinct, non-negative, the answer exactly once at `correct`.
                            XCTAssertEqual(q.options.count, 3)
                            XCTAssertEqual(Set(q.options).count, 3, "\(q.text) \(q.options)")
                            XCTAssertTrue(q.options.allSatisfy { $0 >= 1 })
                            XCTAssertEqual(q.options.filter { $0 == q.answer }.count, 1)
                            XCTAssertEqual(q.options[q.correct], q.answer)
                            // Plausible: distractors are close to the answer (never a giveaway).
                            for d in q.options where d != q.answer {
                                XCTAssertLessThanOrEqual(abs(d - q.answer), max(20, q.answer / 2), "\(q.text) \(q.options)")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(kinds, Set(R.Kind.allCases))
        // The correct answer's position varies.
        let positions = (UInt64(1)...50).flatMap { q($0, round: 0, level: 2).map(\.correct) }
        XCTAssertEqual(Set(positions), [0, 1, 2])
    }

    /// Easy really is easy: round numbers, single-digit products, small additions to 3-digit numbers, by-10 divisions.
    func testEasyLevelMatchesTheBrief() {
        for seed in UInt64(1)...300 {
            for round in 0..<2 {
                for q in q(seed, round: round, level: 0) {
                    let o = q.operands
                    switch q.slot.kind {
                    case .eFives:                                       // 55 + 45
                        XCTAssertTrue(o.allSatisfy { $0 % 5 == 0 } && q.answer % 10 == 0 && q.answer <= 150, q.text)
                    case .eTens:                                        // 110 − 10
                        XCTAssertTrue(o.allSatisfy { $0 % 10 == 0 } && q.answer >= 10, q.text)
                    case .eTable:                                       // 5 × 6
                        XCTAssertTrue(o.allSatisfy { (2...6).contains($0) }, q.text)
                    case .eDivTen:                                      // 110 ÷ 10
                        XCTAssertTrue([2, 5, 10].contains(o[1]) && q.answer <= 15, q.text)
                    case .eOnes:                                        // 3 + 104: no carry
                        let big = max(o[0], o[1]), small = min(o[0], o[1])
                        XCTAssertTrue((101...199).contains(big) && small <= 9 && big % 10 + small <= 9, q.text)
                    case .eAdd:                                         // 34 + 25: no carry
                        XCTAssertTrue(o[0] % 10 + o[1] % 10 <= 9 && q.answer < 100, q.text)
                    case .eSub:                                         // 68 − 23: no borrow
                        XCTAssertTrue(o[0] % 10 >= o[1] % 10 && q.answer >= 10, q.text)
                    case .eTable2:
                        XCTAssertLessThanOrEqual(q.answer, 45, q.text)
                    case .eDiv:
                        XCTAssertTrue((2...5).contains(o[1]) && q.answer <= 9, q.text)
                    case .eHundreds:                                    // 240 + 36
                        XCTAssertTrue(o[0] % 10 == 0 && o[0] >= 100 && o[1] < 60, q.text)
                    default:
                        XCTFail("not an Easy template: \(q.text)")
                    }
                    XCTAssertTrue(q.answer <= 450 && (q.slot.kind != .eTable || q.answer <= 36), q.text)
                }
            }
        }
        // Both rounds of the brief's style appear: "55 + 45"-like sums, "110 − 10", "5 × 6", "3 + 104".
        let texts = (UInt64(1)...400).flatMap { q($0, round: 0, level: 0).map(\.text) }
        XCTAssertTrue(texts.contains("55 + 45"))
        XCTAssertTrue(texts.contains("110 \u{2212} 10"))
        XCTAssertTrue(texts.contains("5 \u{00D7} 6"))
        XCTAssertTrue(texts.contains("110 \u{00F7} 10"))
        XCTAssertTrue(texts.contains { $0.hasPrefix("3 + 10") })
    }

    /// Medium = today's mix: tables, exact divisions (81 ÷ 9, 256 ÷ 16), 2- and 3-digit sums; no three-number question.
    func testMediumLevelMatchesTheBrief() {
        let r1 = (UInt64(1)...500).flatMap { q($0, round: 0, level: 1) }
        let r2 = (UInt64(1)...500).flatMap { q($0, round: 1, level: 1) }
        XCTAssertTrue(r1.contains { $0.text == "7 \u{00D7} 8" })
        XCTAssertTrue(r1.contains { $0.text == "81 \u{00F7} 9" })
        XCTAssertTrue(r2.contains { $0.text == "256 \u{00F7} 16" })
        for q in r1 + r2 { XCTAssertEqual(q.operands.count, 2, q.text) }
        for q in r1 where q.slot.kind == .table { XCTAssertLessThanOrEqual(q.answer, 81) }
        for q in r2 where q.slot.kind == .mul2 { XCTAssertTrue(q.operands.allSatisfy { (11...19).contains($0) }, q.text) }
        for q in r2 where q.slot.kind == .div2 { XCTAssertTrue(q.operands[1] >= 11 || q.answer >= 11, q.text) }
        // Round 2 is a little harder: bigger answers on average.
        let avg = { (qs: [R.Question]) in Double(qs.map(\.answer).reduce(0, +)) / Double(qs.count) }
        XCTAssertGreaterThan(avg(r2), avg(r1) * 2)
    }

    /// Hard = three numbers every question, with × / ÷ before + / − (17 × 4 − 31, 25 + 6 × 7, 12 × 7 × 3, 17 + 15 + 6).
    func testHardLevelHasThreeNumbersAndPrecedence() {
        let r1 = (UInt64(1)...500).flatMap { q($0, round: 0, level: 2) }
        let r2 = (UInt64(1)...500).flatMap { q($0, round: 1, level: 2) }
        for q in r1 + r2 {
            XCTAssertEqual(q.operands.count, 3, q.text)
            XCTAssertEqual(q.tokens.count, 5, q.text)
            XCTAssertLessThanOrEqual(q.answer, 1000, q.text)
        }
        let texts = Set((r1 + r2).map(\.text))
        XCTAssertTrue(texts.contains("12 \u{00D7} 7 \u{00D7} 3"))
        // "17 + 15 + 6" (two 2-digit + a 1-digit) and "17 × 4 − 31" (teen × 1-digit − 2-digit) shapes.
        XCTAssertTrue(r1.contains { $0.ops == [.add, .add] && $0.operands[0] >= 11 && $0.operands[1] >= 11 && $0.operands[2] <= 9 })
        XCTAssertTrue(r2.contains { $0.ops == [.mul, .sub] && (11...19).contains($0.operands[0]) && $0.operands[1] <= 9
                                    && $0.operands[2] >= 11 })
        // Precedence, exactly: "a + b × c" multiplies first; "c − a ÷ b" divides first.
        let plus = R.Slot(kind: .hPlusTab, op2: .add), minus = R.Slot(kind: .hPlusTab, op2: .sub)
        XCTAssertEqual(R.ops(plus), [.add, .mul])
        XCTAssertEqual(R.answer(plus, [25, 6, 7]), 67)
        XCTAssertEqual(R.answer(minus, [90, 6, 7]), 48)
        XCTAssertEqual(R.answer(R.Slot(kind: .hTeenPM, op2: .sub), [17, 4, 31]), 37)
        XCTAssertEqual(R.answer(R.Slot(kind: .hMul3b, op2: .add), [12, 7, 3]), 252)
        XCTAssertEqual(R.answer(R.Slot(kind: .hDivPM, op2: .add), [96, 8, 15]), 27)
        XCTAssertEqual(R.answer(R.Slot(kind: .hDivPM, op2: .sub), [50, 72, 8]), 41)
        XCTAssertEqual(R.answer(R.Slot(kind: .hMixPM, op2: .add), [84, 27, 15]), 72)
        XCTAssertEqual(R.answer(R.Slot(kind: .hMixPM, op2: .sub), [45, 28, 19]), 54)
        XCTAssertEqual(R.Question(slot: minus, operands: [90, 6, 7], answer: 48, options: [], correct: 0).text, "90 \u{2212} 6 \u{00D7} 7")
        XCTAssertEqual(R.leftToRight([25, 6, 7], [.add, .mul]), 217)
        XCTAssertEqual(R.evaluate([2, 3, 4, 5], [.add, .mul, .sub]), 9)
        // Both precedence shapes (× after + / −, and before) appear in a round.
        XCTAssertTrue(r1.contains { $0.ops == [.add, .mul] || $0.ops == [.sub, .mul] })
        XCTAssertTrue(r1.contains { $0.ops == [.mul, .add] || $0.ops == [.mul, .sub] })
        XCTAssertTrue(r2.contains { $0.ops == [.sub, .div] })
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
        ], d: 1)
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
        XCTAssertEqual(sb.status, "Round 1 of 2 \u{00B7} Medium")
    }

    // MARK: Validation

    func testValidateRejectsHostileTaps() {
        let s = newMatch()
        let q = qs(s)
        func bad(_ q0: [Int], _ why: String, file: StaticString = #filePath, line: UInt = #line) {
            var t = q.map { [$0.correct, 1500] }
            t[0] = q0
            XCTAssertNotEqual(R.validate(R.Move(r: 0, t: t, d: 1), by: 0, in: s), .ok, why, file: file, line: line)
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
        XCTAssertNotEqual(R.validate(R.Move(r: 1, t: ok.t, d: 1), by: 0, in: s), .ok, "wrong step")
        XCTAssertNotEqual(R.validate(R.Move(r: Int.min, t: ok.t, d: 1), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: Array(ok.t.prefix(4)), d: 1), by: 0, in: s), .ok, "4 questions")
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: ok.t + [[]], d: 1), by: 0, in: s), .ok, "6 questions")
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: [], d: 1), by: 0, in: s), .ok)
        // Fine: no taps at all (time's up everywhere), the floor exactly, the cap exactly, all wrong then right.
        XCTAssertEqual(R.validate(R.Move(r: 0, t: Array(repeating: [], count: 5), d: 1), by: 0, in: s), .ok)
        var edge = ok.t
        edge[0] = [c, 250]
        edge[1] = [q[1].correct, 20_000]
        edge[2] = [wrongOption(q[2]), 400, wrongOption(q[2], 2), 401, q[2].correct, 402]
        XCTAssertEqual(R.validate(R.Move(r: 0, t: edge, d: 1), by: 0, in: s), .ok)
        // A tampered state never traps.
        var broken = s
        broken.ms = []
        XCTAssertNotEqual(R.validate(ok, by: 0, in: broken), .ok)
        // Rejected moves don't change the state.
        XCTAssertEqual(R.apply(R.Move(r: 0, t: [], d: 1), by: 0, to: s), s)
    }

    // MARK: Level (the creator's first move)

    func testLevelIsChosenOnTheFirstMoveOnly() {
        let s = newMatch()
        XCTAssertEqual(s.level, R.defaultLevel)
        let none = R.Move(r: 0, t: Array(repeating: [], count: 5))
        XCTAssertNotEqual(R.validate(none, by: 0, in: s), .ok, "the first move must carry the level")
        for bad in [-1, 3, 4, 99, Int.min, Int.max] {
            var m = none
            m.d = bad
            XCTAssertNotEqual(R.validate(m, by: 0, in: s), .ok, "d = \(bad)")
            XCTAssertEqual(R.apply(m, by: 0, to: s), s)
        }
        for level in 0..<3 {
            var m = none
            m.d = level
            XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
            XCTAssertEqual(R.apply(m, by: 0, to: s).level, level)
        }
        // After the first move: d must be absent (even the same level).
        var after = play(s, clean(s, ms: 1500, level: 2))
        XCTAssertEqual(after.level, 2)
        for d in [0, 1, 2, -1, Int.max] {
            var m = clean(after, ms: 1500)
            m.d = d
            XCTAssertNotEqual(R.validate(m, by: 1, in: after), .ok, "d on a later move")
        }
        after = play(after, clean(after, ms: 1500))
        var m = clean(after, ms: 1500)
        XCTAssertEqual(R.validate(m, by: 0, in: after), .ok)
        m.d = 2
        XCTAssertNotEqual(R.validate(m, by: 0, in: after), .ok)
        // A tampered state with a level out of range never traps and is rejected.
        var broken = after
        broken.level = Int.min
        XCTAssertNotEqual(R.validate(clean(after, ms: 1500), by: 0, in: broken), .ok)
        // The first move's taps are checked against the questions of ITS level.
        let hard = qs(s, level: 2), easy = qs(s, level: 0)
        if let i = (0..<5).first(where: { hard[$0].correct != easy[$0].correct }) {
            var t = hard.map { [$0.correct, 1500] }
            t[i] = [easy[i].correct, 1500, hard[i].correct, 1600]
            let st = R.apply(R.Move(r: 0, t: t, d: 2), by: 0, to: s)
            XCTAssertEqual(st.wrong[0][0][i], 1, "scored against the Hard questions")
        }
    }

    func testBothSeatsUseTheCreatorsLevel() {
        for level in 0..<3 {
            var s = newMatch(UInt64(40 + level))
            s = play(s, clean(s, ms: 1500, level: level))
            XCTAssertEqual(s.level, level)
            // The friend's (seat 1) questions and the second round's are at the creator's level.
            for round in 0..<2 {
                for seat in 0..<2 {
                    let kinds = Set(R.questions(seed: s.seed, seat: seat, round: round, level: s.level).map(\.slot.kind))
                    XCTAssertEqual(kinds, Set(R.levelKinds[level][round]))
                }
            }
            let friend = qs(s)
            XCTAssertEqual(Set(friend.map(\.slot.kind)), Set(R.levelKinds[level][0]))
            for _ in 0..<3 { s = play(s, clean(s, ms: 1500)) }
            XCTAssertNotNil(s.result)
            XCTAssertEqual(s.level, level)
            XCTAssertTrue((R.scoreboard(of: s).status ?? "").hasPrefix("Game over"))
            XCTAssertTrue((R.scoreboard(of: s).status ?? "").hasSuffix(R.levelName(level)))
        }
        // Different levels -> different fingerprints (the replay check sees the level).
        let a = R.apply(clean(newMatch(), ms: 1500, level: 0), by: 0, to: newMatch())
        let b = R.apply(clean(newMatch(), ms: 1500, level: 2), by: 0, to: newMatch())
        XCTAssertNotEqual(R.fingerprint(of: a), R.fingerprint(of: b))
        XCTAssertEqual(R.scoreboard(of: newMatch()).status, "Round 1 of 2")
        XCTAssertEqual(R.scoreboard(of: b).status, "Round 1 of 2 \u{00B7} Hard")
    }

    // MARK: Match flow

    func testOrderAndWinner() {
        var s = newMatch()
        XCTAssertEqual(R.phase(of: s), .turn(0))
        s = play(s, clean(s, ms: 2000))           // R1 s0: 10.00
        XCTAssertEqual(R.phase(of: s), .turn(1))
        s = play(s, clean(s, ms: 1500))           // R1 s1: 7.50
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 2 of 2 \u{00B7} Medium")
        s = play(s, clean(s, ms: 1000))           // R2 s0: 5.00 -> 15.00
        XCTAssertEqual(R.phase(of: s), .turn(1))
        s = play(s, clean(s, ms: 2000))           // R2 s1: 10.00 -> 17.50
        XCTAssertEqual(R.phase(of: s), .finished(.win(0)))
        XCTAssertEqual(R.total(s, seat: 0), 15_000)
        XCTAssertEqual(R.total(s, seat: 1), 17_500)
        XCTAssertEqual(R.scoreboard(of: s).lines[1].detail, "R2 10.00")
        XCTAssertEqual(R.scoreboard(of: s).status, "Game over \u{00B7} Medium")
        XCTAssertNotEqual(R.validate(clean(s, ms: 1000), by: 0, in: s), .ok, "game over")
    }

    func testEqualTotalsDraw() {
        var s = newMatch(99)
        for _ in 0..<4 { s = play(s, clean(s, ms: 1234)) }
        XCTAssertEqual(R.phase(of: s), .finished(.draw))
    }

    func testBotIsValidAndHumanLike() {
        var levels = Set<Int>()
        for seed in UInt64(1)...90 {
            var s = newMatch(seed)
            var rng = SeededRandom(seed: s.seed, stream: 3)
            while case .turn(let seat) = R.phase(of: s) {
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(m.d != nil, s.step == 0, "the bot picks a level on the first move only")
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                for t in m.t { XCTAssertTrue(t.count >= 2 && t[1] >= 700 && t[t.count - 1] <= 6500, "\(t)") }
                s = R.apply(m, by: seat, to: s)
                // Every question answered right (the bot never times out).
                XCTAssertTrue(s.solved[seat][R.roundFor(step: s.step - 1)].allSatisfy { $0 })
            }
            XCTAssertNotNil(s.result)
            levels.insert(s.level)
        }
        XCTAssertEqual(levels, [0, 1, 2], "random first moves cover every level")
        // A chosen level is honored.
        for level in 0..<3 {
            var rng = SeededRandom(seed: MatchSeed(5), stream: 1)
            let s = newMatch(5)
            let m = R.botMove(for: 0, in: s, rng: &rng, level: level)
            XCTAssertEqual(m.d, level)
            XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
        }
    }

    func testInterruptedRoundKeepsAnsweredQuestionsAndCapsTheRest() {
        let s = newMatch()
        let q = qs(s)
        // Two answered, the third had a wrong tap when the app closed; garbage for the fourth.
        let stored = [[q[0].correct, 1200], [q[1].correct, 900], [wrongOption(q[2]), 800], [9, 9]]
        let m = MathQuizStage.interruptedMove(s, stored)
        XCTAssertEqual(m.d, R.defaultLevel, "no stored level -> Medium")
        XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
        let after = R.apply(m, by: 0, to: s)
        XCTAssertEqual(after.solved[0][0], [true, true, false, false, false])
        XCTAssertEqual(R.roundTotal(after, seat: 0, round: 0), 1200 + 900 + 22_000 + 20_000 + 20_000)
        // Nothing stored that makes sense -> all capped, still a valid move.
        let none = MathQuizStage.interruptedMove(s, [[Int.min, Int.max, 5]])
        XCTAssertEqual(R.validate(none, by: 0, in: s), .ok)
        // The first round keeps the level it was played at (stored with the taps); hostile stored levels clamp.
        let hq = qs(s, level: 2)
        let hard = MathQuizStage.interruptedMove(s, [[hq[0].correct, 1000]], level: 2)
        XCTAssertEqual(hard.d, 2)
        XCTAssertEqual(R.apply(hard, by: 0, to: s).solved[0][0][0], true)
        XCTAssertEqual(MathQuizStage.interruptedMove(s, [], level: Int.max).d, 2)
        // Later rounds never carry a level.
        let later = play(s, clean(s, ms: 1500, level: 0))
        let lm = MathQuizStage.interruptedMove(later, [], level: 2)
        XCTAssertNil(lm.d)
        XCTAssertEqual(R.validate(lm, by: 1, in: later), .ok)
    }

    func testMoveRoundTripsThroughJSON() throws {
        let s = newMatch()
        let m = clean(s, ms: 1800, level: 2)
        let back = try JSONDecoder().decode(R.Move.self, from: JSONEncoder().encode(m))
        XCTAssertEqual(back, m)
        XCTAssertEqual(back.d, 2)
        // Later moves don't carry "d" at all.
        let later = clean(R.apply(m, by: 0, to: s), ms: 1800)
        let json = String(decoding: try JSONEncoder().encode(later), as: UTF8.self)
        XCTAssertFalse(json.contains("\"d\""), json)
    }
}
