import XCTest
@testable import GameRoomLab

/// Cup Pong: rules, re-rack, input validation, determinism, physics sanity, bot.
final class CupPongTests: XCTestCase {
    typealias R = CupPongRules
    typealias P = CupPongPhysics

    private func newMatch(_ seed: UInt64 = 0xC0DE) -> R.State { R.newMatch(MatchSetup(seed: MatchSeed(seed), seats: 2)) }

    /// A flick that lands dead center on `slot` (noise-free inverse mapping).
    private func aim(_ slot: Int) -> R.Move { let s = P.spot(slot); return R.flick(toward: s.x, s.z) }
    /// A feeble drag that never reaches the rack.
    private let weak = R.Move(sx: 0, sy: 30, ms: 1500)

    /// The opponent's first standing cup, made.
    private func make(_ state: inout R.State) {
        guard case .turn(let seat) = R.phase(of: state) else { return XCTFail("match is over") }
        let rack = state.racks[1 - seat]
        let m = aim(rack[0])
        XCTAssertEqual(R.validate(m, by: seat, in: state), .ok)
        let before = rack.count
        state = R.apply(m, by: seat, to: state)
        XCTAssertEqual(state.racks[1 - seat].count, before - 1, "aimed throw at slot \(rack[0]) should score")
    }

    private func miss(_ state: inout R.State) {
        guard case .turn(let seat) = R.phase(of: state) else { return XCTFail("match is over") }
        XCTAssertEqual(R.validate(weak, by: seat, in: state), .ok)
        state = R.apply(weak, by: seat, to: state)
    }

    // MARK: Rules

    func testNewMatchAndScoreboard() {
        let s = newMatch()
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(s.racks, [R.fullRack, R.fullRack])
        let b = R.scoreboard(of: s)
        XCTAssertEqual(b.lines.map(\.score), ["6 cups", "6 cups"])
        XCTAssertEqual(b.status, "Ball 1 of 3")
        XCTAssertNil(b.lines[0].detail)
    }

    func testTurnIsThreeBallsAndCupsComeOff() {
        var s = newMatch()
        make(&s)
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(R.scoreboard(of: s).status, "Ball 2 of 3")
        XCTAssertEqual(R.scoreboard(of: s).lines[1].score, "5 cups")
        XCTAssertEqual(R.scoreboard(of: s).lines[0].detail, "1 made")
        miss(&s)
        XCTAssertEqual(s.turn.count, 2)
        XCTAssertEqual(s.turn[1], R.miss)
        miss(&s)
        XCTAssertEqual(R.phase(of: s), .turn(1), "3 balls per turn")
        XCTAssertEqual(s.turn, [])
        XCTAssertEqual(s.turns, [1, 0])
        XCTAssertEqual(s.racks[0].count, 6)
        XCTAssertEqual(s.racks[1].count, 5)
        // Seat 1 throws at seat 0's cups.
        make(&s)
        XCTAssertEqual(s.racks[0].count, 5)
        XCTAssertEqual(s.throwsMade, 4)
    }

    func testRerackPositions() {
        XCTAssertEqual(R.rerack([0, 1, 2, 3, 4, 5]), [0, 1, 2, 3, 4, 5])
        XCTAssertEqual(R.rerack([0, 2, 3, 5]), [0, 2, 3, 5], "4 cups stay where they are")
        XCTAssertEqual(R.rerack([1, 3, 4]), [10, 11, 12])
        XCTAssertEqual(R.rerack([10, 12]), [20, 21])
        XCTAssertEqual(R.rerack([21]), [30])
        XCTAssertEqual(R.rerack([]), [])
        // Triangle: 2 back, 1 front, centered on the rack middle; pair side by side; single centered.
        let t = [10, 11, 12].map(P.spot)
        XCTAssertEqual(t[0].z, t[1].z)
        XCTAssertLessThan(t[2].z, t[0].z)
        XCTAssertEqual(t[0].x, -t[1].x)
        XCTAssertEqual(t[2].x, 0)
        XCTAssertEqual((t[0].z + t[2].z) / 2, P.rackMidZ, accuracy: 1e-9)
        let pair = [20, 21].map(P.spot)
        XCTAssertEqual(pair[0].x, -pair[1].x)
        XCTAssertEqual(pair[0].z, pair[1].z)
        XCTAssertEqual(P.spot(30).x, 0)
        // Adjacent cups never overlap.
        for rack in [R.fullRack, [10, 11, 12], [20, 21]] {
            let sp = rack.map(P.spot)
            for i in 0..<sp.count { for j in (i + 1)..<sp.count {
                let d = ((sp[i].x - sp[j].x) * (sp[i].x - sp[j].x) + (sp[i].z - sp[j].z) * (sp[i].z - sp[j].z)).squareRoot()
                XCTAssertGreaterThanOrEqual(d, 2 * P.cupTopRadius)
            } }
        }
    }

    func testRerackHappensDuringPlayAndWin() {
        var s = newMatch()
        // Seat 0 makes 3 (turn 1): 3 left -> triangle.
        for _ in 0..<3 { make(&s) }
        XCTAssertEqual(s.racks[1], [10, 11, 12])
        XCTAssertEqual(R.phase(of: s), .turn(1))
        for _ in 0..<3 { miss(&s) }
        make(&s)
        XCTAssertEqual(s.racks[1], [20, 21], "2 left -> side by side")
        make(&s)
        XCTAssertEqual(s.racks[1], [30], "1 left -> single centered cup")
        XCTAssertEqual(R.scoreboard(of: s).lines[1].score, "1 cup")
        make(&s)
        XCTAssertEqual(s.racks[1], [])
        XCTAssertEqual(R.phase(of: s), .finished(.win(0)), "clearing the rack wins at once (mid-turn)")
        XCTAssertEqual(R.scoreboard(of: s).status, "Final")
        XCTAssertFalse(R.validate(weak, by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(weak, by: 1, in: s).isOK)
    }

    func testTurnCapEndsTheMatch() {
        // All misses: a draw after maxTurns each.
        var s = newMatch()
        var n = 0
        while case .turn = R.phase(of: s) { miss(&s); n += 1; XCTAssertLessThanOrEqual(n, 2 * R.maxTurns * 3) }
        XCTAssertEqual(n, 2 * R.maxTurns * R.ballsPerTurn)
        XCTAssertEqual(R.phase(of: s), .finished(.draw))
        // One cup made by seat 1 decides a capped match.
        var t = newMatch()
        n = 0
        while case .turn(let seat) = R.phase(of: t) {
            if seat == 1 && n == 4 { make(&t) } else { miss(&t) }
            n += 1
        }
        XCTAssertEqual(R.phase(of: t), .finished(.win(1)))
        XCTAssertEqual(t.turns, [R.maxTurns, R.maxTurns])
    }

    func testLastTurnStatus() {
        var s = newMatch()
        while s.turns[1] < R.maxTurns - 1 { miss(&s) }
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(R.scoreboard(of: s).status, "Last turn • Ball 1 of 3", "seat 0's last turn")
        miss(&s)
        XCTAssertEqual(R.scoreboard(of: s).status, "Last turn • Ball 2 of 3")
        miss(&s); miss(&s)
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertEqual(R.scoreboard(of: s).status, "Last turn • Ball 1 of 3", "seat 1's last turn")
        miss(&s); miss(&s); miss(&s)
        XCTAssertEqual(R.scoreboard(of: s).status, "Final")
    }

    // MARK: Validation

    func testValidateRanges() {
        let s = newMatch()
        let ok = aim(5)
        XCTAssertEqual(R.validate(ok, by: 0, in: s), .ok)
        XCTAssertFalse(R.validate(ok, by: 1, in: s).isOK, "not your turn")
        func bad(_ m: R.Move, _ why: String) { XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, why) }
        bad(R.Move(sx: 0, sy: 240, ms: 39), "too short")
        bad(R.Move(sx: 0, sy: 240, ms: 1501), "too long")
        bad(R.Move(sx: 0, sy: 0, ms: 80), "no upward flick")
        bad(R.Move(sx: 0, sy: -240, ms: 80), "downward")
        bad(R.Move(sx: 0, sy: 1101, ms: 1500), "longer than the screen")
        bad(R.Move(sx: 1501, sy: 300, ms: 1000), "too wide")
        bad(R.Move(sx: -1501, sy: 300, ms: 1000), "too wide")
        bad(R.Move(sx: 0, sy: 1000, ms: 40), "faster than a finger")
        for v in [Int.min, Int.max, Int.min + 1, Int.max / 2, -Int(Int32.max)] {
            bad(R.Move(sx: v, sy: 240, ms: 80), "hostile sx \(v)")
            bad(R.Move(sx: 0, sy: v, ms: 80), "hostile sy \(v)")
            bad(R.Move(sx: 0, sy: 240, ms: v), "hostile ms \(v)")
            bad(R.Move(sx: v, sy: v, ms: v), "hostile all \(v)")
        }
        XCTAssertEqual(R.validate(R.Move(sx: 0, sy: 800, ms: 40), by: 0, in: s), .ok, "20 sh/s is still a finger")
        XCTAssertEqual(R.validate(R.Move(sx: -1500, sy: 1100, ms: 1500), by: 0, in: s), .ok, "bounds inclusive")
        XCTAssertEqual(R.validate(R.Move(sx: 1500, sy: 30, ms: 1500), by: 0, in: s), .ok, "bounds inclusive")
    }

    func testForgedSeatIsRejectedByReplay() throws {
        let d = CupPongGame.descriptor
        var record = MatchRecord<R>(gameID: d.id, rulesVersion: d.rulesVersion, matchID: "m", seed: MatchSeed(9),
                                    players: ["a", "b"], options: [:], moves: [])
        record.moves = (0..<3).map { _ in .init(seat: 0, move: weak) }
        XCTAssertNoThrow(try MatchEngine.replay(record))
        record.moves.append(.init(seat: 0, move: weak))   // a 4th ball by seat 0 = seat 1's turn
        XCTAssertThrowsError(try MatchEngine.replay(record))
    }

    // MARK: Determinism

    func testSimulationIsDeterministicAndEarlyStopKeepsTheOutcome() {
        var rng = SeededRandom(raw: 77)
        let racks = [R.fullRack, [0, 2, 3, 5], [10, 11, 12], [20, 21], [30]]
        for k in 0..<120 {
            let cups = R.spots(racks[k % racks.count])
            let m = R.Move(sx: rng.int(in: -80...80), sy: rng.int(in: 120...420), ms: 80)
            let a = P.simulate(m, cups: cups, full: true)
            let b = P.simulate(m, cups: cups, full: true)
            XCTAssertEqual(a, b)
            let early = P.simulate(m, cups: cups, full: false)
            XCTAssertEqual(early.made, a.made, "early stop changed the outcome")
            XCTAssertEqual(early.slot, a.slot)
            XCTAssertEqual(early.decisionStep, a.decisionStep)
            XCTAssertEqual(a.frames.first, P.release)
        }
    }

    func testMirroredThrowsAreMirrored() {
        for sx in [6, 20, 45, 70] {
            let a = P.simulate(R.Move(sx: sx, sy: 260, ms: 80), cups: R.spots(R.fullRack), full: true)
            let b = P.simulate(R.Move(sx: -sx, sy: 260, ms: 80), cups: R.spots(R.fullRack), full: true)
            XCTAssertEqual(a.made, b.made)
            XCTAssertEqual(a.frames.count, b.frames.count)
            if let sa = a.slot, let sb = b.slot { XCTAssertEqual(P.spot(sa).x, -P.spot(sb).x) }
            for (fa, fb) in zip(a.frames, b.frames) {
                XCTAssertEqual(fa.x, -fb.x)
                XCTAssertEqual(fa.y, fb.y)
                XCTAssertEqual(fa.z, fb.z)
            }
        }
    }

    /// FROZEN. If this fails, old moves replay differently: bump `rulesVersion` in CupPongGame.descriptor and update.
    func testGoldenThrow() {
        let move = R.Move(sx: 17, sy: 251, ms: 80)
        let v = P.launchVelocity(sx: move.sx, sy: move.sy, ms: move.ms, cups: R.spots(R.fullRack))
        let shot = P.simulate(move, cups: R.spots(R.fullRack), full: false)
        let full = P.simulate(move, cups: R.spots(R.fullRack), full: true)
        let last = full.frames.last!
        print("CUP-GOLDEN v \([v.x.bitPattern, v.y.bitPattern, v.z.bitPattern]) made \(shot.made) slot \(String(describing: shot.slot)) " +
              "dec \(shot.decisionStep) steps \(full.steps) events \(full.events.map(\.kind)) " +
              "last \([last.x.bitPattern, last.y.bitPattern, last.z.bitPattern])")
        XCTAssertEqual([v.x.bitPattern, v.y.bitPattern, v.z.bitPattern], Golden.velocity)
        XCTAssertEqual(shot.made, Golden.made)
        XCTAssertEqual(shot.slot, Golden.slot)
        XCTAssertEqual(shot.decisionStep, Golden.decisionStep)
        XCTAssertEqual(full.steps, Golden.steps)
        XCTAssertEqual(full.events.map(\.kind), Golden.events)
        XCTAssertEqual([last.x.bitPattern, last.y.bitPattern, last.z.bitPattern], Golden.last)
        // A whole scripted turn lands on a fixed fingerprint.
        var s = newMatch(0x60D)
        for m in [move, R.Move(sx: -40, sy: 300, ms: 80), R.Move(sx: 5, sy: 190, ms: 80)] { s = R.apply(m, by: 0, to: s) }
        XCTAssertEqual(R.fingerprint(of: s), Golden.fingerprint)
    }

    private enum Golden {
        static let velocity: [UInt64] = [4589253656776080735, 4613259496744531457, 4615513893434730146]
        static let made = true
        static let slot: Int? = 4
        static let decisionStep = 300
        static let steps = 588
        static let events: [CupPongEventKind] = [.made]
        static let last: [UInt64] = [4584772457265447398, 4588087156379966505, 4612378869619433701]
        static let fingerprint = "turn(1)|6 cups/2 made;4 cups/;Ball 1 of 3|[[0, 1, 2, 3, 4, 5], [0, 1, 2, 3]]|1.0.[1, 0].3|[]"
    }

    // MARK: Physics sanity

    func testPhysicsSanity() {
        let rack = R.spots(R.fullRack)
        // Every cup can be made with a clean aimed flick, in every formation.
        for slots in [R.fullRack, [10, 11, 12], [20, 21], [30]] {
            for slot in slots {
                let shot = P.simulate(aim(slot), cups: R.spots(slots), full: true)
                XCTAssertTrue(shot.made, "aimed at \(slot)")
                XCTAssertEqual(shot.slot, slot)
                XCTAssertEqual(shot.events.last?.kind, .made)
            }
        }
        // A straight soft flick (~2.4 screen heights/s) makes the front cup.
        let front = P.simulate(R.Move(sx: 0, sy: 190, ms: 80), cups: rack, full: false)
        XCTAssertTrue(front.made)
        XCTAssertEqual(front.slot, 5)
        // A harder straight flick goes to the back center cup.
        let back = P.simulate(R.Move(sx: 0, sy: 330, ms: 80), cups: rack, full: false)
        XCTAssertEqual(back.slot, 1)
        // Way too soft: short, never touches a cup mouth. Way too hard: over the table.
        let short = P.simulate(R.Move(sx: 0, sy: 80, ms: 80), cups: rack, full: true)
        XCTAssertFalse(short.made)
        XCTAssertEqual(short.events.first?.kind, .table)
        let long = P.simulate(R.Move(sx: 0, sy: 700, ms: 80), cups: rack, full: true)
        XCTAssertFalse(long.made)
        XCTAssertFalse(long.events.contains { $0.kind == .rim || $0.kind == .wall })
        XCTAssertFalse(P.simulate(R.Move(sx: 160, sy: 240, ms: 80), cups: rack, full: false).made, "way off to the side")
        XCTAssertFalse(P.simulate(weak, cups: rack, full: false).made)
        // Outcomes are decided within the time cap; made balls settle in the cup.
        let made = P.simulate(aim(1), cups: rack, full: true)
        XCTAssertLessThan(made.decisionTime, P.maxTime)
        let settle = made.frames.last!
        XCTAssertLessThan(settle.y, P.cupHeight)
        XCTAssertEqual(settle.z, P.spot(1).z, accuracy: P.cupTopRadius)
    }

    func testRimHitsHappenAndCanGoEitherWay() {
        // Sweep depths across the front cup: some rim hits, some rim-ins.
        var rimIn = 0, rimOut = 0
        let rack = R.spots(R.fullRack)
        for sy in stride(from: 150, through: 360, by: 2) {
            for sx in [-14, 0, 14] {
                let shot = P.simulate(R.Move(sx: sx, sy: sy, ms: 80), cups: rack, full: true)
                guard shot.events.contains(where: { $0.kind == .rim }) else { continue }
                if shot.made { rimIn += 1 } else { rimOut += 1 }
            }
        }
        XCTAssertGreaterThan(rimIn, 0)
        XCTAssertGreaterThan(rimOut, 0)
    }

    /// Feel: a steady flick at the right speed makes a cup often; a decent player ~30-45%.
    /// Simulated fingers aim at a random standing cup with relative speed noise and direction noise.
    func testFlicksAreForgivingButSkillful() {
        func rate(_ rack: [Int], _ speedNoise: Double, _ degrees: Double, n: Int = 800) -> Double {
            var rng = SeededRandom(raw: 2024, stream: 5)
            var made = 0
            for _ in 0..<n {
                let ideal = aim(rng.pick(rack))
                let p = P.power(sx: ideal.sx, sy: ideal.sy, ms: 80) * max(0.2, 1 + speedNoise * R.gaussian(&rng))
                let ratio = Double(ideal.sx) / Double(ideal.sy) + degrees * DetMath.pi / 180 * R.gaussian(&rng)
                let m = R.flick(power: p, ratio: ratio, ms: 80)
                XCTAssertEqual(R.validate(m, by: 0, in: newMatch()), .ok)
                if P.simulate(m, cups: R.spots(rack), full: false).made { made += 1 }
            }
            return Double(made) / Double(n)
        }
        let steadyFull = rate(R.fullRack, 0.12, 3), steadyOne = rate([30], 0.12, 3)
        let decent = (rate(R.fullRack, 0.2, 5) + rate([0, 2, 3, 5], 0.2, 5) + rate([10, 11, 12], 0.2, 5) + rate([20, 21], 0.2, 5)
                      + rate([30], 0.2, 5)) / 5
        let sloppy = rate(R.fullRack, 0.45, 10)
        print("CUP-FEEL steady full \(steadyFull) single \(steadyOne) decent \(decent) sloppy \(sloppy)")
        XCTAssertGreaterThan(steadyFull, 0.55)
        XCTAssertGreaterThan(steadyOne, 0.45)
        XCTAssertTrue((0.28...0.48).contains(decent), "decent \(decent)")
        XCTAssertLessThan(sloppy, decent)
    }

    func testInputMapping() {
        XCTAssertEqual(P.power(sx: 0, sy: 240, ms: 80), 1, accuracy: 1e-12)
        XCTAssertEqual(P.targetZ(power: 1), P.rackMidZ, accuracy: 1e-12)
        XCTAssertEqual(P.lateral(sx: 0, sy: 300), 0)
        XCTAssertEqual(P.power(sx: 0, sy: 30, ms: 1500), P.powerMin)
        XCTAssertEqual(P.power(sx: 0, sy: 1000, ms: 40), P.powerMax)
        // Harder = deeper, monotonic.
        var prev = -1.0
        for i in 0...100 {
            let z = P.targetZ(power: P.powerMin + (P.powerMax - P.powerMin) * Double(i) / 100)
            XCTAssertGreaterThanOrEqual(z, prev)
            prev = z
        }
        for z in [2.2, 2.3, 2.38] { XCTAssertEqual(P.targetZ(power: P.power(forTargetZ: z)), z, accuracy: 1e-9) }
        for slot in [0, 5, 11, 30] {
            let m = aim(slot), sp = P.spot(slot)
            let l = P.landing(sx: m.sx, sy: m.sy, ms: m.ms)
            XCTAssertEqual(l.x, sp.x, accuracy: 0.004)
            XCTAssertEqual(l.z, sp.z, accuracy: 0.004)
        }
        // Aim assist pulls toward a nearby cup, ignores far points.
        let a = P.assisted(0.03, P.spot(30).z, cups: R.spots([30]))
        XCTAssertLessThan(abs(a.x), 0.03)
        XCTAssertEqual(P.assisted(0.2, 2.3, cups: R.spots([30])).x, 0.2)
    }

    // MARK: Bot

    func testBotIsValidAndPlausible() {
        let racks = [R.fullRack, [0, 2, 3, 5], [10, 11, 12], [20, 21], [30]]
        var made = 0, n = 0
        for k in 0..<400 {
            var s = newMatch(UInt64(k * 31 + 5))
            s.racks[1] = racks[k % racks.count]
            var rng = SeededRandom(raw: UInt64(k), stream: 3)
            let m = R.botMove(for: 0, in: s, rng: &rng)
            XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
            if P.simulate(m, cups: R.spots(s.racks[1]), full: false).made { made += 1 }
            n += 1
        }
        let rate = Double(made) / Double(n)
        print("CUP-BOT make rate \(rate)")
        XCTAssertTrue((0.28...0.45).contains(rate), "bot make rate \(rate)")
    }

    func testBotMatchesEndWithBothSeatsWinning() {
        var wins = [0, 0], longest = 0
        for k in 0..<40 {
            var s = newMatch(UInt64(0xB0B + k))
            var rng = SeededRandom(seed: s.seed, stream: 1)
            var n = 0
            while case .turn(let seat) = R.phase(of: s) {
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                s = R.apply(m, by: seat, to: s)
                n += 1
                XCTAssertLessThanOrEqual(n, 2 * R.maxTurns * R.ballsPerTurn)
            }
            longest = max(longest, n)
            if case .win(let w) = R.phase(of: s).result! { wins[w] += 1 }
        }
        print("CUP-BOT matches wins \(wins) longest \(longest)")
        XCTAssertGreaterThan(wins[0], 0)
        XCTAssertGreaterThan(wins[1], 0)
    }

    func testStateJSONRoundTrip() throws {
        var s = newMatch()
        make(&s); miss(&s)
        let back = try JSONDecoder().decode(R.State.self, from: JSONEncoder().encode(s))
        XCTAssertEqual(back, s)
    }
}
