import XCTest
@testable import GameRoomLab

/// Beat Pads: patterns (deterministic, shared rhythm, own pads per seat, difficulty ramp), scoring (perfect taps, timing
/// falloff, wrong pad, extra-tap penalty, missed notes, the optimal alignment), hostile validation, turn order, winner,
/// bot, the interrupted-round move and the game contract.
final class BeatPadsTests: XCTestCase {
    typealias R = BeatPadsRules

    private func newMatch(_ seed: UInt64 = 0xBEA7) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    private func pat(_ s: R.State, seat: Seat? = nil, round: Int? = nil) -> R.Pattern {
        R.pattern(seed: s.seed, seat: seat ?? R.seatFor(step: s.step), round: round ?? R.roundFor(step: s.step))
    }

    /// Every note tapped on the right pad, `off(i)` ms from its beat.
    private func taps(_ p: R.Pattern, _ off: (Int) -> Int = { _ in 0 }) -> [Int] {
        (0..<p.count).flatMap { [p.pads[$0], p.times[$0] + off($0)] }
    }

    private func play(_ s: R.State, _ t: [Int]) -> R.State {
        let seat = R.seatFor(step: s.step)
        let m = R.Move(r: s.step, t: t)
        XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
        return R.apply(m, by: seat, to: s)
    }

    // MARK: Patterns

    func testPatternsAreDeterministicAndRamp() {
        for seed in UInt64(1)...200 {
            let s = newMatch(seed)
            for round in 0..<R.rounds {
                for seat in 0..<2 {
                    let a = pat(s, seat: seat, round: round), b = pat(newMatch(seed), seat: seat, round: round)
                    XCTAssertEqual(a, b)
                    XCTAssertEqual(a.count, R.noteCounts[round])
                    XCTAssertEqual(a.pads.count, a.count)
                    XCTAssertEqual(a.bpm, R.bpm[round])
                    XCTAssertEqual(a.active.count, R.padsInPlay[round])
                    XCTAssertEqual(a.ticks.first, 0)
                    XCTAssertEqual(a.ticks, a.ticks.sorted())
                    XCTAssertEqual(Set(a.ticks).count, a.count, "one note per tick")
                    XCTAssertTrue(a.pads.allSatisfy { a.active.contains($0) })
                    XCTAssertGreaterThanOrEqual(Set(a.pads).count, round == 0 ? 3 : 5, "\(a.pads)")
                    let repeats = (1..<a.count).filter { a.pads[$0] == a.pads[$0 - 1] }.count
                    if round < 2 { XCTAssertEqual(repeats, 0, "no repeats before round 3: \(a.pads)") }
                    else { XCTAssertGreaterThanOrEqual(repeats, 2, "round 3 has repeated pads: \(a.pads)") }
                    if round == 0 { XCTAssertTrue(a.ticks.allSatisfy { $0 % 2 == 0 }, "quarter notes only") }
                    XCTAssertEqual(a.times, a.ticks.map { $0 * 30_000 / R.bpm[round] })
                }
            }
        }
        // Round 3 has syncopation (a note on an offbeat followed by a rest on the beat) in every template.
        for t in R.templates[2] {
            XCTAssertTrue(t.contains { $0 % 2 == 1 && !t.contains($0 + 1) }, "\(t)")
        }
        XCTAssertNotEqual((0..<3).map { pat(newMatch(1), seat: 0, round: $0) }, (0..<3).map { pat(newMatch(2), seat: 0, round: $0) })
    }

    func testSharedRhythmButOwnPadsPerSeat() {
        var differentTemplates = Set<Int>()
        for seed in UInt64(1)...300 {
            let s = newMatch(seed)
            for round in 0..<R.rounds {
                let a = pat(s, seat: 0, round: round), b = pat(s, seat: 1, round: round)
                XCTAssertEqual(a.ticks, b.ticks, "same beat positions")
                XCTAssertEqual(a.times, b.times)
                XCTAssertNotEqual(a.pads, b.pads, "seed \(seed) round \(round): the friend's replay never shows my pads")
                differentTemplates.insert(R.templateIndex(seed: s.seed, round: round) + round * 10)
            }
        }
        XCTAssertEqual(differentTemplates.count, R.templates.map(\.count).reduce(0, +), "every template gets used")
    }

    // MARK: Scoring

    func testPerfectTapsScore100() {
        let s = newMatch()
        let p = pat(s)
        let a = R.align(taps(p), pattern: p)
        XCTAssertEqual(a.points, Array(repeating: 100, count: p.count))
        XCTAssertEqual(a.offsets, Array(repeating: 0, count: p.count))
        XCTAssertEqual(a.extras, 0)
        XCTAssertEqual(a.score, 100)
        // ±35 ms is still perfect.
        XCTAssertEqual(R.align(taps(p) { $0 % 2 == 0 ? 35 : -35 }, pattern: p).score, 100)
        let after = play(s, taps(p))
        XCTAssertEqual(after.scores[0][0], 100)
        XCTAssertEqual(R.scoreboard(of: after).lines[0].score, "100")
        XCTAssertEqual(R.scoreboard(of: after).lines[0].detail, "R1 100")
    }

    func testTimingFalloff() {
        XCTAssertEqual(R.notePoints(0), 100)
        XCTAssertEqual(R.notePoints(35), 100)
        XCTAssertEqual(R.notePoints(-35), 100)
        XCTAssertEqual(R.notePoints(36), 99)
        XCTAssertEqual(R.notePoints(127), 50)                    // 100 * 93 / 185 = 50.3
        XCTAssertEqual(R.notePoints(-127), 50)
        XCTAssertEqual(R.notePoints(219), 1)
        XCTAssertEqual(R.notePoints(220), 0)
        XCTAssertEqual(R.notePoints(250), 0)
        XCTAssertEqual(R.notePoints(Int.max), 0)
        XCTAssertEqual(R.notePoints(Int.min), 0)
        for d in 35..<220 { XCTAssertGreaterThanOrEqual(R.notePoints(d), R.notePoints(d + 1)) }
        XCTAssertEqual(R.judgement(offset: 20), .perfect)
        XCTAssertEqual(R.judgement(offset: -80), .great)
        XCTAssertEqual(R.judgement(offset: -150), .early)
        XCTAssertEqual(R.judgement(offset: 150), .late)
        XCTAssertEqual(R.judgement(offset: R.missed), .miss)
        // A whole round 100 ms late: every note 100 * 120 / 185 = 64.9 -> 65.
        let p = pat(newMatch())
        let a = R.align(taps(p) { _ in 100 }, pattern: p)
        XCTAssertEqual(a.points, Array(repeating: 65, count: p.count))
        XCTAssertEqual(a.offsets, Array(repeating: 100, count: p.count))
        XCTAssertEqual(a.score, 65)
        // 230 ms off still matches (no extra-tap penalty) but scores 0; 260 ms is outside the window (a miss + extra).
        let late230 = R.align(taps(p) { $0 == 0 ? 230 : 0 }, pattern: p)
        XCTAssertEqual(late230.points[0], 0)
        XCTAssertEqual(late230.offsets[0], 230)
        XCTAssertEqual(late230.extras, 0)
        let late260 = R.align(taps(p) { $0 == 0 ? 260 : 0 }, pattern: p)
        XCTAssertEqual(late260.offsets[0], R.missed)
        XCTAssertEqual(late260.extras, 1)
    }

    func testWrongPadMissedNotesAndExtraTaps() {
        let s = newMatch()
        let p = pat(s)
        let n = p.count                                           // 5 in round 1
        // Wrong pad on note 0: that note is a miss, the tap is unmatched (-5).
        var t = taps(p)
        t[0] = p.active.first { $0 != p.pads[0] }!
        var a = R.align(t, pattern: p)
        XCTAssertEqual(a.points[0], 0)
        XCTAssertEqual(a.offsets[0], R.missed)
        XCTAssertEqual(a.extras, 1)
        XCTAssertEqual(a.score, (2 * 100 * (n - 1) + n) / (2 * n) - 5)   // mean 80 - 5 = 75
        // Two notes not tapped at all: 60, no penalty.
        t = taps(p)
        t.removeSubrange(0..<4)
        a = R.align(t, pattern: p)
        XCTAssertEqual(a.points.prefix(2), [0, 0])
        XCTAssertEqual(a.extras, 0)
        XCTAssertEqual(a.score, 60)
        // Two extra taps between the notes: 100 - 10.
        t = taps(p)
        t.insert(contentsOf: [p.pads[1], p.times[1] + 150], at: 4)
        t.insert(contentsOf: [p.pads[0], p.times[0] + 120], at: 2)
        XCTAssertNil(R.check(t, pattern: p))
        a = R.align(t, pattern: p)
        XCTAssertEqual(a.points, Array(repeating: 100, count: n))
        XCTAssertEqual(a.extras, 2)
        XCTAssertEqual(a.score, 90)
        // No taps = 0; spamming never goes below 0.
        XCTAssertEqual(R.align([], pattern: p).score, 0)
        var spam: [Int] = []
        for k in 0..<p.maxTaps { spam += [p.active[k % p.active.count], -200 + k * 60] }
        XCTAssertEqual(R.check(spam, pattern: p), nil)
        XCTAssertGreaterThanOrEqual(R.align(spam, pattern: p).score, 0)
    }

    func testAlignmentPicksTheBestMatchForRepeatedPads() {
        // Round 3 has quick same-pad pairs: missing the first and hitting the second must score the second, not
        // give the first note a 0-point late match.
        let s = newMatch()
        let p = pat(s, seat: 0, round: 2)
        guard let i = (1..<p.count).first(where: { p.pads[$0] == p.pads[$0 - 1] && p.ticks[$0] - p.ticks[$0 - 1] == 1 }) else {
            return XCTFail("no quick repeat in \(p.pads)")
        }
        var t: [Int] = []
        for k in 0..<p.count where k != i - 1 { t += [p.pads[k], p.times[k]] }
        let a = R.align(t, pattern: p)
        XCTAssertEqual(a.points[i], 100)
        XCTAssertEqual(a.points[i - 1], 0)
        XCTAssertEqual(a.offsets[i - 1], R.missed)
        XCTAssertEqual(a.extras, 0)
        XCTAssertEqual(a.tapOfNote.filter { $0 >= 0 }, Array(0..<(p.count - 1)), "order preserving, each tap once")
    }

    func testWindowEdgesDoubleTapsAndAmbiguousTaps() {
        let s = newMatch()
        let p = pat(s)
        // Exactly at the window edges: still a match (0 points, no extra-tap penalty); one ms further: a miss + extra.
        for edge in [-R.windowMs, R.windowMs] {
            let a = R.align(taps(p) { $0 == 1 ? edge : 0 }, pattern: p)
            XCTAssertEqual(a.offsets[1], edge)
            XCTAssertEqual(a.points[1], 0)
            XCTAssertEqual(a.extras, 0)
            XCTAssertEqual(R.judgement(offset: edge), edge < 0 ? .early : .late)
            let out = R.align(taps(p) { $0 == 1 ? edge + (edge < 0 ? -1 : 1) : 0 }, pattern: p)
            XCTAssertEqual(out.offsets[1], R.missed)
            XCTAssertEqual(out.extras, 1)
        }
        // The first note may be hit up to 250 ms before the downbeat (during the count-in); earlier is impossible
        // (the stage never records it) and illegal.
        XCTAssertEqual(R.validate(R.Move(r: 0, t: taps(p) { $0 == 0 ? -R.windowMs : 0 }), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: taps(p) { $0 == 0 ? -R.windowMs - 1 : 0 }), by: 0, in: s), .ok)
        // Two taps for one note: the better one counts, the other is an extra (-5).
        var t = taps(p)
        t.insert(contentsOf: [p.pads[2], p.times[2] - 20], at: 4)
        t[7] = p.times[2] + 60
        XCTAssertNil(R.check(t, pattern: p))
        var a = R.align(t, pattern: p)
        XCTAssertEqual(a.points, Array(repeating: 100, count: p.count))
        XCTAssertEqual(a.offsets[2], -20)
        XCTAssertEqual(a.extras, 1)
        XCTAssertEqual(a.score, 95)
        // Round 3's quick same-pad pair: one tap exactly between the two notes matches ONE of them (always the same
        // one: the tie-break is fixed), the other is a miss; never both.
        let p3 = pat(s, seat: 0, round: 2)
        guard let i = (1..<p3.count).first(where: { p3.pads[$0] == p3.pads[$0 - 1] }) else { return XCTFail("no repeat") }
        t = []
        for k in 0..<p3.count where k != i - 1 && k != i { t += [p3.pads[k], p3.times[k]] }
        let mid = (p3.times[i - 1] + p3.times[i]) / 2
        let at = 2 * (i - 1)
        t.insert(contentsOf: [p3.pads[i], mid], at: at)
        XCTAssertNil(R.check(t, pattern: p3))
        a = R.align(t, pattern: p3)
        XCTAssertEqual(a, R.align(t, pattern: p3))
        XCTAssertEqual([a.tapOfNote[i - 1], a.tapOfNote[i]].filter { $0 >= 0 }.count, 1)
        XCTAssertEqual(a.extras, 0)
        // Live judgement re-assigns: a late tap on the first note of the pair first reads as the SECOND note (early);
        // once the second note's own tap arrives, the alignment moves it back (first late, second perfect).
        t = []
        for k in 0..<i { t += [p3.pads[k], p3.times[k] + (k == i - 1 ? 130 : 0)] }
        let live = R.align(t, pattern: p3)
        XCTAssertEqual(live.tapOfNote[i], i - 1)
        XCTAssertEqual(live.tapOfNote[i - 1], -1)
        t += [p3.pads[i], p3.times[i]]
        let after = R.align(t, pattern: p3)
        XCTAssertEqual(after.tapOfNote[i - 1], i - 1)
        XCTAssertEqual(after.offsets[i - 1], 130)
        XCTAssertEqual(after.points[i], 100)
    }

    func testMetronomeGridMatchesNoteTimes() {
        // The stage's play metronome sits on `beatMs(playBeat + b)` from the LISTEN downbeat, the player's note 1 on
        // `beatMs(playBeat)`: a player tapping exactly on the heard beat must be within 1 ms of every on-beat note
        // (integer rounding only), i.e. a perfect player scores 100.
        for round in 0..<R.rounds {
            let bpm = R.bpm[round]
            for template in R.templates[round] {
                let playBeat = (template.last! + 1) / 2 + 6
                for tick in template where tick % 2 == 0 {
                    let heard = R.beatMs(playBeat + tick / 2, bpm: bpm) - R.beatMs(playBeat, bpm: bpm)
                    XCTAssertLessThanOrEqual(abs(heard - R.tickMs(tick, bpm: bpm)), 1, "round \(round + 1) tick \(tick)")
                }
            }
        }
    }

    // MARK: Validation

    func testValidateRejectsHostileTaps() {
        let s = newMatch()
        let p = pat(s)
        let good = taps(p)
        XCTAssertEqual(R.validate(R.Move(r: 0, t: good), by: 0, in: s), .ok)
        func bad(_ t: [Int], _ why: String, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertNotEqual(R.validate(R.Move(r: 0, t: t), by: 0, in: s), .ok, why, file: file, line: line)
        }
        let inactive = (0..<R.padCount).first { !p.active.contains($0) }!
        bad(good + [p.pads[0]], "odd tap list")
        bad([inactive, 0], "pad not in play this round")
        bad([6, 0], "pad out of range")
        bad([-1, 0], "negative pad")
        bad([Int.min, 0], "Int.min pad")
        bad([Int.max, 0], "Int.max pad")
        bad([p.pads[0], -251], "before the window")
        bad([p.pads[0], p.lastMs + R.tailMs + 1], "after the tail")
        bad([p.pads[0], Int.max], "Int.max time")
        bad([p.pads[0], Int.min], "Int.min time")
        bad([p.pads[1], 500, p.pads[0], 400], "out of order")
        bad([p.pads[0], 400, p.pads[0], 439], "same pad faster than a finger")
        var many: [Int] = []
        for k in 0...p.maxTaps { many += [p.active[k % p.active.count], k * 50] }
        bad(many, "too many taps")
        // Fine: the window edges, two pads at the same ms (two fingers), the same pad exactly 40 ms apart, no taps.
        let a0 = p.active[0], a1 = p.active[1]
        XCTAssertEqual(R.check([a0, -250, a1, -250, a0, -210, a1, p.lastMs + R.tailMs], pattern: p), nil)
        XCTAssertEqual(R.validate(R.Move(r: 0, t: []), by: 0, in: s), .ok)
        // Turn / step.
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: good), by: 1, in: s), .ok, "not your turn")
        XCTAssertNotEqual(R.validate(R.Move(r: 1, t: good), by: 0, in: s), .ok, "wrong step")
        XCTAssertNotEqual(R.validate(R.Move(r: Int.min, t: good), by: 0, in: s), .ok)
        XCTAssertNotEqual(R.validate(R.Move(r: Int.max, t: good), by: 0, in: s), .ok)
        // A tampered state never traps.
        var broken = s
        broken.points = []
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: good), by: 0, in: broken), .ok)
        broken = s
        broken.step = Int.min
        XCTAssertNotEqual(R.validate(R.Move(r: 0, t: good), by: 0, in: broken), .ok)
        // Rejected moves don't change the state.
        XCTAssertEqual(R.apply(R.Move(r: 0, t: [6, 0]), by: 0, to: s), s)
    }

    // MARK: Match flow

    func testOrderAndWinner() {
        var s = newMatch()
        let order: [Seat] = [0, 1, 0, 1, 0, 1]
        let late = [0, 100, 0, 0, 100, 0]                         // seat 1: 65 + 100 + 100; seat 0: 100 + 100 + 65
        for (k, seat) in order.enumerated() {
            XCTAssertEqual(R.phase(of: s), .turn(seat))
            XCTAssertEqual(R.scoreboard(of: s).status, "Round \(k / 2 + 1) of 3 · \(R.bpm[k / 2]) BPM")
            s = play(s, taps(pat(s)) { _ in late[k] })
        }
        XCTAssertEqual(R.phase(of: s), .finished(.draw))
        XCTAssertEqual(R.total(s, seat: 0), 265)
        XCTAssertEqual(R.total(s, seat: 1), 265)

        s = newMatch(7)
        for k in 0..<6 { s = play(s, taps(pat(s)) { _ in k == 5 ? 60 : 0 }) }
        XCTAssertEqual(R.phase(of: s), .finished(.win(0)), "highest total wins")
        XCTAssertEqual(R.scoreboard(of: s).status, "Game over")
        XCTAssertEqual(R.scoreboard(of: s).lines[0].score, "300")
        XCTAssertNotEqual(R.validate(R.Move(r: 6, t: []), by: 0, in: s), .ok, "game over")
        XCTAssertEqual(R.scoreboard(of: newMatch()).lines[1].detail, "highest wins")
    }

    func testBotIsValidAndPlausible() {
        var scores: [Int] = []
        for seed in UInt64(1)...80 {
            var s = newMatch(seed)
            var rng = SeededRandom(seed: s.seed, stream: 3)
            while case .turn(let seat) = R.phase(of: s) {
                let round = R.roundFor(step: s.step)
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                s = R.apply(m, by: seat, to: s)
                scores.append(s.scores[seat][round])
            }
            XCTAssertNotNil(s.result)
        }
        let mean = scores.reduce(0, +) / scores.count
        XCTAssertTrue((72...95).contains(mean), "bot mean \(mean)")
        XCTAssertGreaterThan(scores.filter { $0 >= 70 }.count, scores.count * 3 / 4)
        XCTAssertLessThan(scores.filter { $0 == 100 }.count, scores.count / 4, "bots slip now and then")
    }

    func testInterruptedRoundKeepsValidTaps() {
        let s = newMatch()
        let p = pat(s)
        let t = taps(p)
        let stored = Array(t.prefix(4)) + [9, 9] + [p.pads[2], p.times[2]]
        let m = BeatPadsStage.interruptedMove(s, stored)
        XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
        XCTAssertEqual(m.t, Array(t.prefix(4)) + [p.pads[2], p.times[2]])
        let after = R.apply(m, by: 0, to: s)
        XCTAssertEqual(after.points[0][0], [100, 100, 100, 0, 0])
        XCTAssertEqual(after.scores[0][0], 60)
        let none = BeatPadsStage.interruptedMove(s, [Int.min, Int.max, 5])
        XCTAssertEqual(none, R.Move(r: 0, t: []))
        XCTAssertEqual(R.validate(none, by: 0, in: s), .ok)
    }

    func testIconDrawsThreeLitPads() {
        let w: CGFloat = 60
        let f = UIGraphicsImageRendererFormat()
        f.scale = 2
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: w), format: f).image { ctx in
            BeatPadsGame.drawIcon(in: ctx.cgContext, rect: CGRect(x: 0, y: 0, width: w, height: w))
        }
        guard let cg = img.cgImage, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
            return XCTFail("no image")
        }
        func pixel(_ x: CGFloat, _ y: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
            let px = Int(x * 2), py = Int(y * 2), bpp = cg.bitsPerPixel / 8
            let o = py * cg.bytesPerRow + px * bpp
            // BGRA or RGBA: compare as a set of channels via the bitmap info.
            let little = cg.bitmapInfo.contains(.byteOrder32Little)
            let r = CGFloat(bytes[o + (little ? 2 : 0)]) / 255, g = CGFloat(bytes[o + 1]) / 255, b = CGFloat(bytes[o + (little ? 0 : 2)]) / 255
            return (r, g, b)
        }
        // Each pad's disc (left of its white glyph, above the shade) shows the pad's own color.
        let c = CGPoint(x: w / 2, y: w * 0.53), rr = w * 0.27, pd = w * 0.3
        for (kind, deg) in [(1, -90.0), (0, 150.0), (4, 30.0)] {
            let a = CGFloat(deg) * .pi / 180
            let p = CGPoint(x: c.x + cos(a) * rr - pd * 0.38, y: c.y + sin(a) * rr - pd * 0.08)
            var er: CGFloat = 0, eg: CGFloat = 0, eb: CGFloat = 0, ea: CGFloat = 0
            BeatPadsArt.duskPads[kind].getRed(&er, green: &eg, blue: &eb, alpha: &ea)
            let (r, g, b) = pixel(p.x, p.y)
            XCTAssertLessThan(abs(r - er) + abs(g - eg) + abs(b - eb), 0.12, "pad \(kind) at \(p): \((r, g, b))")
        }
    }

    func testMoveRoundTripsThroughJSONAndContract() throws {
        let s = newMatch()
        let m = R.Move(r: 0, t: taps(pat(s)) { $0 * 7 - 20 })
        XCTAssertEqual(try JSONDecoder().decode(R.Move.self, from: JSONEncoder().encode(m)), m)
        let report = SelfTest.run(R.self, descriptor: BeatPadsGame.descriptor, config: SelfTestConfig())
        XCTAssertTrue(report.passed, "\(report)")
        XCTAssertEqual(report.matchesPlayed, SelfTestConfig().matches)
        XCTAssertNotNil(GameCatalog.game(id: "beat-pads"))
        XCTAssertEqual(BeatPadsGame.descriptor.category, .music)
        XCTAssertTrue(BeatPadsGame.descriptor.revealsScoresInBubble)
    }
}
