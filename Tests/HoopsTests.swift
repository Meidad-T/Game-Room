import XCTest
@testable import GameRoomLab

/// Hoops: rules, input validation, determinism, physics sanity, bot.
final class HoopsTests: XCTestCase {
    typealias R = HoopsRules
    typealias P = HoopsPhysics

    private func newMatch(_ seed: UInt64 = 0x5EED) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    /// A straight medium flick: always a swish on the static hoop.
    private let straight = R.Move(sx: 0, sy: 360, ms: 150, t: 0)
    /// A feeble drag: airball.
    private let weak = R.Move(sx: 0, sy: 30, ms: 1500, t: 0)

    /// A move that scores in `state` (searches release ticks / aim with the real simulator).
    private func scoringMove(_ state: R.State) -> R.Move {
        let motion = R.hoopMotion(in: state)
        if !motion.isMoving { return straight }
        for t in stride(from: 0, to: motion.periodTicks, by: 3) {
            for dl in [0.0, -0.04, 0.04, -0.08, 0.08] {
                let lead = motion.x(at: Double(t) / 60 + 1.06)
                let m = R.swipe(power: 1, lateral: lead + dl, ms: 150, t: t)
                if P.simulate(m, motion: motion, full: false).made { return m }
            }
        }
        XCTFail("no scoring move found")
        return straight
    }

    private func play(_ state: inout R.State, makes: Bool) {
        guard case .turn(let seat) = R.phase(of: state) else { return XCTFail("match is over") }
        let m = makes ? scoringMove(state) : weak
        XCTAssertEqual(R.validate(m, by: seat, in: state), .ok)
        state = R.apply(m, by: seat, to: state)
    }

    private func playTurn(_ state: inout R.State, makes: Int) {
        guard case .turn(let seat) = R.phase(of: state) else { return XCTFail("match is over") }
        let n = R.balls(inRound: state.round)
        for i in 0..<n {
            play(&state, makes: i < makes)
            if i < n - 1 { XCTAssertEqual(R.phase(of: state), .turn(seat), "turn ended early") }
        }
    }

    // MARK: Rules

    func testNewMatchAndScoreboard() {
        let s = newMatch()
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(s.round, 1)
        XCTAssertEqual(s.scores, [0, 0])
        let b = R.scoreboard(of: s)
        XCTAssertEqual(b.status, "Round 1 of 2 • Ball 1/5")
        XCTAssertEqual(b.lines.map(\.score), ["0", "0"])
        XCTAssertEqual(b.lines[0].detail, "R1")
        XCTAssertEqual(b.lines[1].detail, "Up next")
    }

    func testTurnOrderAndRegulationWin() {
        var s = newMatch()
        playTurn(&s, makes: 5)                       // seat 0, R1
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertEqual(s.scores, [5, 0])
        XCTAssertEqual(R.scoreboard(of: s).lines[0].detail, "R1 • 5/5")
        playTurn(&s, makes: 0)                       // seat 1, R1 (5-0 does not end the match)
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(s.round, 2)
        XCTAssertTrue(R.hoopMotion(in: s).isMoving)
        play(&s, makes: true)
        play(&s, makes: false)
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 2 of 2 • Ball 3/5")
        XCTAssertEqual(R.scoreboard(of: s).lines[0].detail, "R2 • 1/2")
        XCTAssertEqual(s.turn.count, 2)
        for _ in 0..<3 { play(&s, makes: false) }
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertEqual(s.turn, [])
        playTurn(&s, makes: 2)
        XCTAssertEqual(s.scores, [6, 2])
        XCTAssertEqual(s.rounds, [[5, 1], [0, 2]])
        XCTAssertEqual(R.phase(of: s), .finished(.win(0)))
        XCTAssertEqual(R.scoreboard(of: s).status, "Final")
        XCTAssertEqual(s.shots, 20)
    }

    func testComebackWinForSeat1() {
        var s = newMatch()
        playTurn(&s, makes: 3)
        playTurn(&s, makes: 1)
        playTurn(&s, makes: 0)
        playTurn(&s, makes: 3)
        XCTAssertEqual(s.scores, [3, 4])
        XCTAssertEqual(R.phase(of: s), .finished(.win(1)))
    }

    func testTieGoesToSuddenDeathOvertime() {
        var s = newMatch(0x0712)
        playTurn(&s, makes: 2)
        playTurn(&s, makes: 1)
        playTurn(&s, makes: 1)
        playTurn(&s, makes: 2)
        XCTAssertEqual(s.scores, [3, 3])
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(s.round, 3)
        XCTAssertEqual(R.balls(inRound: s.round), 3)
        XCTAssertEqual(R.scoreboard(of: s).status, "Overtime 1 • Ball 1/3")
        playTurn(&s, makes: 1)
        XCTAssertEqual(R.phase(of: s), .turn(1), "overtime: both seats shoot")
        playTurn(&s, makes: 1)
        XCTAssertEqual(s.round, 4, "still tied -> OT2")
        playTurn(&s, makes: 2)
        playTurn(&s, makes: 1)
        XCTAssertEqual(R.phase(of: s), .finished(.win(0)))
        XCTAssertEqual(R.scoreboard(of: s).status, "Final • OT2")
        XCTAssertEqual(R.scoreboard(of: s).lines[1].detail, "OT2 • 1/3")
    }

    func testOvertimeCapEndsInDraw() {
        var s = newMatch()
        var moves = 0
        while case .turn = R.phase(of: s) {
            play(&s, makes: false)
            moves += 1
            XCTAssertLessThanOrEqual(moves, 38)
        }
        XCTAssertEqual(moves, 5 * 4 + 3 * 6)
        XCTAssertEqual(R.phase(of: s), .finished(.draw))
        XCTAssertEqual(s.round, R.lastRound)
    }

    func testSwishAndMakeAreRecordedSeparately() {
        var s = newMatch()
        s = R.apply(straight, by: 0, to: s)
        XCTAssertEqual(s.last, R.swish)
        // A rim-in (found by the tuning sweep): made, not a swish.
        let rimIn = R.Move(sx: 12, sy: 300, ms: 150, t: 0)
        let shot = P.simulate(rimIn, motion: .still, full: true)
        XCTAssertTrue(shot.made)
        XCTAssertFalse(shot.swish)
        XCTAssertTrue(shot.events.contains { $0.kind == .rim })
        s = R.apply(rimIn, by: 0, to: s)
        XCTAssertEqual(s.last, R.make)
        s = R.apply(weak, by: 0, to: s)
        XCTAssertEqual(s.last, R.miss)
        XCTAssertEqual(s.turn, [R.swish, R.make, R.miss])
        XCTAssertEqual(s.scores[0], 2)
    }

    // MARK: Validation

    func testValidateRejectsOutOfRangeAndOutOfTurn() {
        let s = newMatch()
        XCTAssertEqual(R.validate(straight, by: 0, in: s), .ok)
        XCTAssertFalse(R.validate(straight, by: 1, in: s).isOK, "not your turn")
        func bad(_ m: R.Move, _ why: String) { XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, why) }
        bad(R.Move(sx: 0, sy: 360, ms: 39, t: 0), "too short duration")
        bad(R.Move(sx: 0, sy: 360, ms: 1501, t: 0), "too long duration")
        bad(R.Move(sx: 0, sy: 0, ms: 150, t: 0), "no upward swipe")
        bad(R.Move(sx: 0, sy: -300, ms: 150, t: 0), "downward swipe")
        bad(R.Move(sx: 0, sy: 1101, ms: 1000, t: 0), "longer than the screen")
        bad(R.Move(sx: 1501, sy: 300, ms: 1000, t: 0), "too wide")
        bad(R.Move(sx: -1501, sy: 300, ms: 1000, t: 0), "too wide")
        bad(R.Move(sx: 0, sy: 360, ms: 150, t: -1), "negative tick")
        bad(R.Move(sx: 0, sy: 360, ms: 150, t: 1201), "tick past 20 s")
        bad(R.Move(sx: 0, sy: 1000, ms: 40, t: 0), "faster than a finger")
        bad(R.Move(sx: Int.max / 2, sy: 300, ms: 150, t: 0), "overflow-sized field")
        XCTAssertEqual(R.validate(R.Move(sx: 0, sy: 800, ms: 40, t: 0), by: 0, in: s), .ok, "20 sh/s is still a finger")
        XCTAssertEqual(R.validate(R.Move(sx: -1500, sy: 1100, ms: 1500, t: 1200), by: 0, in: s), .ok, "bounds inclusive")
    }

    func testValidateRejectsMovesAfterTheMatch() {
        var s = newMatch()
        while case .turn = R.phase(of: s) { play(&s, makes: false) }
        XCTAssertFalse(R.validate(straight, by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(straight, by: 1, in: s).isOK)
    }

    func testForgedSeatIsRejectedByReplay() throws {
        let d = HoopsGame.descriptor
        var record = MatchRecord<R>(gameID: d.id, rulesVersion: d.rulesVersion, matchID: "m", seed: MatchSeed(9),
                                    players: ["a", "b"], options: [:], moves: [])
        record.moves = (0..<5).map { _ in .init(seat: 0, move: straight) }
        let states = try MatchEngine.replay(record)
        XCTAssertEqual(states.last?.scores, [5, 0])
        record.moves.append(.init(seat: 0, move: straight))   // seat 0 shooting a 6th ball = seat 1's turn
        XCTAssertThrowsError(try MatchEngine.replay(record))
    }

    // MARK: Determinism

    func testSimulationIsDeterministic() {
        var rng = SeededRandom(raw: 77)
        for k in 0..<60 {
            let motion = R.hoopMotion(seed: MatchSeed(UInt64(k)), round: 2 + k % 4, ball: k % 3)
            let m = R.Move(sx: rng.int(in: -300...300), sy: rng.int(in: 150...700), ms: rng.int(in: 80...400), t: rng.int(in: 0...1200))
            let a = P.simulate(m, motion: motion, full: true)
            let b = P.simulate(m, motion: motion, full: true)
            XCTAssertEqual(a, b)
            let early = P.simulate(m, motion: motion, full: false)
            XCTAssertEqual(early.made, a.made, "early stop changed the outcome")
            XCTAssertEqual(early.swish, a.swish, "early stop changed the outcome")
            XCTAssertEqual(early.makeStep, a.makeStep)
        }
    }

    func testMirroredShotsAreMirrored() {
        for sx in [12, 40, 95, 160] {
            let a = P.simulate(R.Move(sx: sx, sy: 380, ms: 160, t: 0), motion: .still, full: true)
            let b = P.simulate(R.Move(sx: -sx, sy: 380, ms: 160, t: 0), motion: .still, full: true)
            XCTAssertEqual(a.made, b.made)
            XCTAssertEqual(a.frames.count, b.frames.count)
            for (fa, fb) in zip(a.frames, b.frames) {
                XCTAssertEqual(fa.ball.x, -fb.ball.x)
                XCTAssertEqual(fa.ball.y, fb.ball.y)
            }
        }
    }

    /// FROZEN. If this fails, old moves replay differently: bump `rulesVersion` in HoopsGame.descriptor and update.
    func testGoldenShot() {
        let motion = R.hoopMotion(seed: MatchSeed(0xABCDEF), round: 2, ball: 2)
        XCTAssertEqual(motion.amplitude.bitPattern, 4603247837660328836)
        XCTAssertEqual(motion.periodTicks, 166)
        XCTAssertEqual(motion.phase.bitPattern, 4607954075129836882)
        let move = R.Move(sx: 37, sy: 412, ms: 170, t: 55)
        let v = P.launchVelocity(sx: move.sx, sy: move.sy, ms: move.ms)
        XCTAssertEqual([v.x.bitPattern, v.y.bitPattern, v.z.bitPattern],
                       [4590281642500578696, 4618833662033848818, 4616113380719966792])
        let shot = P.simulate(move, motion: motion, full: true)
        XCTAssertFalse(shot.made)
        XCTAssertEqual(shot.steps, 511)
        XCTAssertEqual(shot.events.map(\.kind), [.floor])
        XCTAssertEqual(shot.events.map(\.step), [367])
        let last = shot.frames.last!
        XCTAssertEqual([last.ball.x.bitPattern, last.ball.y.bitPattern, last.ball.z.bitPattern, last.hoopX.bitPattern],
                       [4593461836766368411, 4611862759723475719, 4618679634710115401, 4603119888054793450])
        // And the straight flick is a swish that drops through at step 267.
        let s = P.simulate(straight, motion: .still, full: true)
        XCTAssertTrue(s.made && s.swish)
        XCTAssertEqual(s.makeStep, 265)
    }

    // MARK: Physics sanity

    func testPhysicsSanity() {
        func shot(_ p: Double, _ l: Double) -> HoopsShot {
            P.simulate(velocity: P.launchVelocity(power: p, lateral: l), startTime: 0, motion: .still, full: true)
        }
        XCTAssertTrue(shot(1, 0).swish, "ideal flick")
        for p in [0.96, 0.98, 1.02, 1.04] { XCTAssertTrue(shot(p, 0).made, "medium flick \(p) should score") }
        for l in [-0.06, 0.06] { XCTAssertTrue(shot(1, l).made, "slightly off-line flick \(l) should score") }
        let airball = shot(0.25, 0)
        XCTAssertFalse(airball.made)
        XCTAssertFalse(airball.events.contains { $0.kind == .rim || $0.kind == .board }, "weak flick is an airball")
        XCTAssertFalse(shot(P.powerMax, 0).made, "way too hard")
        for p in [0.6, 0.8, 1.5, 2.0, 2.5] { XCTAssertTrue(shot(p, 0).made, "any confident flick \(p) should score") }
        XCTAssertFalse(shot(1, 0.45).made, "way off to the side")
        XCTAssertFalse(shot(1, -0.45).made, "way off to the side")
        // A made ball drops through the net and lands near the hoop, below it.
        let made = shot(1, 0)
        let landing = made.events.first { $0.kind == .floor }!
        XCTAssertEqual(landing.position.z, P.rimZ, accuracy: 0.5)
        XCTAssertLessThan(made.duration, P.maxTime + 1e-9)
        // Frames start at the release point and are 120 Hz.
        XCTAssertEqual(made.frames.first?.ball, P.release)
        XCTAssertEqual(made.frames.count, made.steps / P.stepsPerFrame + 1)
    }

    /// Feel: straight flicks at roughly the right speed score often on the static hoop; sloppier flicks less.
    /// Simulated fingers: flick speed noise (relative) and direction noise (degrees), 100...250 ms flicks.
    func testStraightFlicksAreForgivingButSkillful() {
        var rng = SeededRandom(raw: 2024, stream: 5)
        func rate(_ speedNoise: Double, _ degrees: Double) -> Double {
            var made = 0
            let n = 1500
            for _ in 0..<n {
                let v = P.idealFlick * max(0.2, 1 + speedNoise * R.gaussian(&rng))
                let ms = rng.int(in: 100...250)
                let len = v * Double(ms)
                let a = degrees * R.gaussian(&rng) * DetMath.pi / 180
                let m = R.Move(sx: Int((len * DetMath.sin(a)).rounded()),
                               sy: max(30, min(1100, Int((len * DetMath.cos(a)).rounded()))), ms: ms, t: 0)
                XCTAssertEqual(R.validate(m, by: 0, in: newMatch()), .ok)
                if P.simulate(m, motion: .still, full: false).made { made += 1 }
            }
            return Double(made) / Double(n)
        }
        let steady = rate(0.3, 4), casual = rate(0.4, 6), sloppy = rate(0.5, 9)
        print("HOOPS-FEEL static make rate steady \(steady) casual \(casual) sloppy \(sloppy)")
        XCTAssertTrue((0.75...0.99).contains(steady), "steady \(steady)")
        XCTAssertTrue((0.55...0.92).contains(casual), "casual \(casual)")
        XCTAssertLessThan(sloppy, 0.75)
        XCTAssertLessThan(sloppy, casual)
    }

    func testMovingHoopNeedsTiming() {
        let motion = R.hoopMotion(seed: MatchSeed(42), round: 2, ball: 0)
        XCTAssertTrue(motion.isMoving)
        // The same straight flick scores at some release ticks and misses at others.
        var made = 0, missed = 0
        for t in stride(from: 0, to: motion.periodTicks, by: 2) {
            if P.simulate(R.Move(sx: 0, sy: 360, ms: 150, t: t), motion: motion, full: false).made { made += 1 } else { missed += 1 }
        }
        XCTAssertGreaterThan(made, 0)
        XCTAssertGreaterThan(missed, made)
    }

    func testHoopConditionsComeFromTheSeedAndAreFair() {
        XCTAssertEqual(R.hoopMotion(seed: MatchSeed(1), round: 1, ball: 3), .still)
        for k in 0..<50 {
            let seed = MatchSeed(UInt64(k) &* 0x9E37_79B9)
            for round in 2...R.lastRound {
                for ball in 0..<R.balls(inRound: round) {
                    let m = R.hoopMotion(seed: seed, round: round, ball: ball)
                    XCTAssertEqual(m, R.hoopMotion(seed: seed, round: round, ball: ball))
                    XCTAssertTrue((0.5...0.76).contains(m.amplitude))
                    XCTAssertTrue((140...195).contains(m.periodTicks))
                }
            }
        }
        // Both seats face the same hoop for the same ball.
        var s = newMatch(0xFA1E)
        playTurn(&s, makes: 0); playTurn(&s, makes: 0)
        let seat0 = R.hoopMotion(in: s)
        playTurn(&s, makes: 0)
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertEqual(R.hoopMotion(in: s), seat0)
        XCTAssertNotEqual(R.hoopMotion(seed: MatchSeed(1), round: 2, ball: 0), R.hoopMotion(seed: MatchSeed(2), round: 2, ball: 0))
    }

    func testInputMapping() {
        XCTAssertEqual(P.power(sx: 0, sy: 450, ms: 150), 1, accuracy: 1e-12)
        XCTAssertEqual(P.lateral(sx: 0, sy: 400), 0)
        XCTAssertEqual(P.power(sx: 0, sy: 30, ms: 1500), P.powerMin)
        XCTAssertEqual(P.power(sx: 0, sy: 1000, ms: 40), P.powerMax)
        for l in [-0.7, -0.2, -0.01, 0.05, 0.3, 0.9] {
            XCTAssertEqual(P.lateral(sx: Int((P.swipeRatio(forLateral: l) * 100_000).rounded()), sy: 100_000), l, accuracy: 1e-4)
        }
        // Power curve is monotonic and flat around the ideal.
        var prev = 0.0
        for i in 0...100 {
            let f = P.speedFactor(power: P.powerMin + (P.powerMax - P.powerMin) * Double(i) / 100)
            XCTAssertGreaterThanOrEqual(f, prev)
            prev = f
        }
        XCTAssertEqual(P.speedFactor(power: 1.1), 1.0014, accuracy: 0.0002)
        let m = R.swipe(power: 1, lateral: 0.2, ms: 180, t: 7)
        XCTAssertEqual(P.power(sx: m.sx, sy: m.sy, ms: m.ms), 1, accuracy: 0.01)
        XCTAssertEqual(P.lateral(sx: m.sx, sy: m.sy), 0.2, accuracy: 0.01)
        XCTAssertEqual(m.t, 7)
    }

    // MARK: Bot

    func testBotIsValidAndBelievable() {
        func rate(round: Int, n: Int) -> Double {
            var made = 0
            for k in 0..<n {
                var s = newMatch(UInt64(k * 31 + 5))
                s.round = round
                s.ball = k % R.balls(inRound: round)
                var rng = SeededRandom(raw: UInt64(k), stream: 3)
                let m = R.botMove(for: 0, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
                if P.simulate(m, motion: R.hoopMotion(in: s), full: false).made { made += 1 }
            }
            return Double(made) / Double(n)
        }
        let still = rate(round: 1, n: 160), moving = rate(round: 2, n: 160)
        print("HOOPS-BOT accuracy still \(still) moving \(moving)")
        XCTAssertTrue((0.45...0.8).contains(still), "static accuracy \(still)")
        XCTAssertTrue((0.25...0.65).contains(moving), "moving accuracy \(moving)")
        XCTAssertLessThan(moving, still)
    }

    func testBotMatchesEndWithBothSeatsWinning() {
        var wins = [0, 0], draws = 0
        for k in 0..<30 {
            var s = newMatch(UInt64(0xB0B + k))
            var rng = SeededRandom(seed: s.seed, stream: 1)
            var n = 0
            while case .turn(let seat) = R.phase(of: s) {
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                s = R.apply(m, by: seat, to: s)
                n += 1
                XCTAssertLessThanOrEqual(n, 38)
            }
            switch R.phase(of: s).result! {
            case .win(let w): wins[w] += 1
            case .draw: draws += 1
            }
        }
        XCTAssertGreaterThan(wins[0], 0)
        XCTAssertGreaterThan(wins[1], 0)
    }

    func testStateJSONRoundTrip() throws {
        var s = newMatch()
        playTurn(&s, makes: 2)
        let back = try JSONDecoder().decode(R.State.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
        XCTAssertEqual(R.fingerprint(of: back), R.fingerprint(of: s))
    }
}
