import XCTest
@testable import GameRoomLab

final class DartsTests: XCTestCase {
    typealias R = DartsRules
    typealias P = DartsPhysics

    private let seed = MatchSeed(0xDA27_0001)

    private func newState(_ seed: MatchSeed? = nil) -> R.State {
        R.newMatch(MatchSetup(seed: seed ?? self.seed, seats: 2))
    }

    /// The raw input that lands (within rounding) on `target` for the next dart of `state`:
    /// the finger compensates the sway and the scatter exactly (only possible in tests — the scatter is unseen).
    private func move(toHit target: Vec2, in state: R.State, h: Int = 90) -> R.Move {
        let sw = P.sway(seed: state.seed, dart: state.thrown).offset(ticks: h)
        let sc = P.scatter(seed: state.seed, dart: state.thrown)
        let a = target - sw - sc
        return R.Move(x: Fixed.q(a.x, 1), y: Fixed.q(a.y, 1), h: h)
    }

    private func throwAt(_ n: Int, _ m: Int, _ state: R.State) -> R.State {
        let mv = move(toHit: P.target(n: n, m: m), in: state)
        XCTAssertEqual(R.validate(mv, by: state.next, in: state), .ok)
        let hit = R.simulate(mv, in: state).hit
        XCTAssertEqual(hit, DartsHit(n: n, m: m), "helper should hit \(n)x\(m)")
        return R.apply(mv, by: state.next, to: state)
    }

    private func miss(_ state: R.State) -> R.State {
        let mv = move(toHit: Vec2(0, 1250), in: state)
        XCTAssertTrue(R.simulate(mv, in: state).hit.isMiss)
        return R.apply(mv, by: state.next, to: state)
    }

    // MARK: Board geometry

    func testRingsAlongTheTwentyLine() {
        XCTAssertEqual(P.score(x: 0, y: 0), DartsHit(n: 25, m: 2))
        XCTAssertEqual(P.score(x: 0, y: 37), DartsHit(n: 25, m: 2))
        XCTAssertEqual(P.score(x: 0, y: 38), DartsHit(n: 25, m: 1))
        XCTAssertEqual(P.score(x: 0, y: -94), DartsHit(n: 25, m: 1))
        XCTAssertEqual(P.score(x: 0, y: 95), DartsHit(n: 20, m: 1))
        XCTAssertEqual(P.score(x: 0, y: 581), DartsHit(n: 20, m: 1))
        XCTAssertEqual(P.score(x: 0, y: 582), DartsHit(n: 20, m: 3))
        XCTAssertEqual(P.score(x: 0, y: 629), DartsHit(n: 20, m: 3))
        XCTAssertEqual(P.score(x: 0, y: 630), DartsHit(n: 20, m: 1))
        XCTAssertEqual(P.score(x: 0, y: 952), DartsHit(n: 20, m: 1))
        XCTAssertEqual(P.score(x: 0, y: 953), DartsHit(n: 20, m: 2))
        XCTAssertEqual(P.score(x: 0, y: 1000), DartsHit(n: 20, m: 2))
        XCTAssertEqual(P.score(x: 0, y: 1001), .miss)
        XCTAssertEqual(P.score(x: 1600, y: 1600), .miss)
        XCTAssertEqual(P.score(x: 25, y: 25).score, 50)       // r = 35.4
        XCTAssertEqual(P.score(x: 27, y: 27).score, 25)       // r = 38.2
    }

    func testCardinalSegments() {
        XCTAssertEqual(P.score(x: 600, y: 0), DartsHit(n: 6, m: 3))
        XCTAssertEqual(P.score(x: 0, y: -975), DartsHit(n: 3, m: 2))
        XCTAssertEqual(P.score(x: -300, y: 0), DartsHit(n: 11, m: 1))
        XCTAssertEqual(P.score(x: 0, y: 300), DartsHit(n: 20, m: 1))
    }

    func testEverySegmentCenterAndBoundaries() {
        for (i, n) in P.segments.enumerated() {
            let a = Double(i) * .pi / 10
            let x = Int((Foundation.sin(a) * 400).rounded()), y = Int((Foundation.cos(a) * 400).rounded())
            XCTAssertEqual(P.score(x: x, y: y), DartsHit(n: n, m: 1), "segment index \(i)")
            // Just inside both edges (8.5 degrees either side of the center line).
            for d in [-0.148, 0.148] {
                let ex = Int((Foundation.sin(a + d) * 800).rounded()), ey = Int((Foundation.cos(a + d) * 800).rounded())
                XCTAssertEqual(P.segment(x: ex, y: ey), n, "edge of segment \(n)")
            }
            XCTAssertEqual(P.score(x: Int(P.target(n: n, m: 3).x.rounded()), y: Int(P.target(n: n, m: 3).y.rounded())),
                           DartsHit(n: n, m: 3))
            XCTAssertEqual(P.score(x: Int(P.target(n: n, m: 2).x.rounded()), y: Int(P.target(n: n, m: 2).y.rounded())),
                           DartsHit(n: n, m: 2))
            XCTAssertEqual(P.score(x: Int(P.target(n: n, m: 1).x.rounded()), y: Int(P.target(n: n, m: 1).y.rounded())),
                           DartsHit(n: n, m: 1))
        }
        // Wire between 20 (top) and 1: 20 just left of 9 degrees, 1 just right.
        XCTAssertEqual(P.segment(x: 155, y: 1000), 20)   // 8.8 deg
        XCTAssertEqual(P.segment(x: 160, y: 1000), 1)    // 9.1 deg
        XCTAssertEqual(P.segment(x: -155, y: 1000), 20)
        XCTAssertEqual(P.segment(x: -160, y: 1000), 5)
    }

    func testLabels() {
        XCTAssertEqual(DartsHit(n: 20, m: 3).label, "T20")
        XCTAssertEqual(DartsHit(n: 3, m: 2).label, "D3")
        XCTAssertEqual(DartsHit(n: 5, m: 1).label, "5")
        XCTAssertEqual(DartsHit(n: 25, m: 2).label, "BULL")
        XCTAssertEqual(DartsHit(n: 25, m: 1).label, "25")
        XCTAssertEqual(DartsHit.miss.label, "0")
        XCTAssertEqual(DartsHit(n: 20, m: 3).popup, "T20 • 60")
        XCTAssertEqual(DartsHit(n: 25, m: 2).popup, "BULL!")
        XCTAssertEqual(DartsHit.miss.popup, "MISS")
        XCTAssertEqual(DartsHit(n: 25, m: 2).score, 50)
        XCTAssertEqual(DartsHit(n: 25, m: 1).score, 25)
    }

    // MARK: Rules

    func testNewMatch() {
        let s = newState()
        XCTAssertEqual(s.remaining, [301, 301])
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 1 • Dart 1 of 3")
        XCTAssertNil(R.scoreboard(of: s).lines[0].detail)
    }

    func testTurnFlowAndScoreboard() {
        var s = newState()
        s = throwAt(20, 3, s)
        XCTAssertEqual(s.remaining[0], 241)
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 1 • Dart 2 of 3")
        s = throwAt(5, 1, s)
        s = throwAt(3, 2, s)
        XCTAssertEqual(s.remaining[0], 301 - 60 - 5 - 6)
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertEqual(R.scoreboard(of: s).lines[0].detail, "T20 5 D3")
        XCTAssertEqual(R.scoreboard(of: s).lines[0].score, "230")
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 1 • Dart 1 of 3")
        XCTAssertTrue(R.boardDarts(s).darts.isEmpty)
        s = throwAt(25, 2, s)
        XCTAssertEqual(R.boardDarts(s).darts.count, 1)
        XCTAssertEqual(R.turnTotal(s), 50)
        s = throwAt(25, 1, s)
        s = miss(s)
        XCTAssertEqual(s.remaining, [230, 226])
        XCTAssertEqual(R.scoreboard(of: s).lines[1].detail, "BULL 25 0")
        XCTAssertEqual(R.phase(of: s), .turn(0))
        XCTAssertEqual(s.round, 2)
        XCTAssertEqual(s.thrown, 6)
        // Seat 0's new turn clears its old darts from the detail.
        s = throwAt(1, 1, s)
        XCTAssertEqual(R.scoreboard(of: s).lines[0].detail, "1")
        XCTAssertEqual(R.scoreboard(of: s).status, "Round 2 • Dart 2 of 3")
    }

    func testBustOnFirstDartRevertsAndEndsTurn() {
        var s = newState()
        s.remaining = [10, 301]
        s.turnStart = 10
        let mv = move(toHit: P.target(n: 20, m: 3), in: s)
        XCTAssertTrue(R.isBust(R.simulate(mv, in: s), by: 0, in: s))
        s = R.apply(mv, by: 0, to: s)
        XCTAssertEqual(s.remaining[0], 10)
        XCTAssertTrue(s.busted[0])
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertEqual(R.scoreboard(of: s).lines[0].detail, "T20 BUST")
    }

    func testBustMidTurnRevertsToTurnStart() {
        var s = newState()
        s.remaining = [70, 301]
        s.turnStart = 70
        s = throwAt(20, 3, s)                    // 70 -> 10
        XCTAssertEqual(s.remaining[0], 10)
        s = throwAt(20, 1, s)                    // 10 - 20 < 0 -> bust
        XCTAssertEqual(s.remaining[0], 70)
        XCTAssertEqual(R.phase(of: s), .turn(1))
        XCTAssertEqual(s.dartInTurn, 0)
        XCTAssertEqual(R.scoreboard(of: s).lines[0].detail, "T20 20 BUST")
        // Next turn the bust flag clears.
        s = miss(miss(miss(s)))
        s = throwAt(20, 3, s)
        XCTAssertFalse(s.busted[0])
        XCTAssertEqual(s.remaining[0], 10)
    }

    func testExactZeroWinsImmediately() {
        var s = newState()
        s.remaining = [100, 40]
        s.next = 1
        s.turnStart = 40
        s = throwAt(20, 2, s)
        XCTAssertEqual(R.phase(of: s), .finished(.win(1)))
        XCTAssertEqual(s.remaining[1], 0)
        XCTAssertEqual(R.scoreboard(of: s).status, "Checkout • Round 1")
        XCTAssertEqual(R.boardDarts(s).seat, 1)
        XCTAssertEqual(R.boardDarts(s).darts.count, 1)
        // No more moves.
        XCTAssertEqual(R.validate(R.Move(x: 0, y: 0, h: 60), by: 1, in: s), .illegal("game over"))
        XCTAssertEqual(R.validate(R.Move(x: 0, y: 0, h: 60), by: 0, in: s), .illegal("game over"))
    }

    func testCheckoutOnThirdDartNoDoubleOutNeeded() {
        var s = newState()
        s.remaining = [26, 301]
        s.turnStart = 26
        s = throwAt(20, 1, s)
        s = throwAt(5, 1, s)
        s = throwAt(1, 1, s)        // single 1 finishes: no double-out
        XCTAssertEqual(R.phase(of: s), .finished(.win(0)))
        XCTAssertEqual(R.dartsLeft(s), 0)
    }

    func testRoundCapLowerScoreWins() {
        var s = newState()
        s.round = R.maxRounds
        s.next = 1
        s.remaining = [100, 120]
        s.turnStart = 120
        s = miss(miss(miss(s)))
        XCTAssertEqual(R.phase(of: s), .finished(.win(0)))
        XCTAssertEqual(R.scoreboard(of: s).status, "15 rounds played")
        // The board keeps showing the final turn (seat 1's three misses), not an empty board.
        XCTAssertEqual(R.boardDarts(s).seat, 1)
        XCTAssertEqual(R.boardDarts(s).darts.count, 3)
        XCTAssertEqual(R.dartsLeft(s), 0)
        XCTAssertEqual(R.validate(R.Move(x: 0, y: 0, h: 60), by: 1, in: s), .illegal("game over"))

        var t = newState()
        t.round = R.maxRounds
        t.next = 1
        t.remaining = [100, 160]
        t.turnStart = 160
        t = throwAt(20, 3, t)                   // 160 -> 100: equal
        t = miss(miss(t))
        XCTAssertEqual(R.phase(of: t), .finished(.draw))

        // Seat 0 finishing round 15 does not end the match; seat 1 still throws.
        var u = newState()
        u.round = R.maxRounds
        u = miss(miss(miss(u)))
        XCTAssertEqual(R.phase(of: u), .turn(1))
    }

    func testAllMissesEndInADrawAtTheRoundCap() {
        var s = newState()
        var darts = 0
        while case .turn = R.phase(of: s) {
            s = miss(s)
            darts += 1
            if darts > 200 { XCTFail("no round cap"); break }
        }
        XCTAssertEqual(darts, R.maxRounds * R.dartsPerTurn * 2)
        XCTAssertEqual(R.phase(of: s), .finished(.draw))
        XCTAssertEqual(s.remaining, [301, 301])
        XCTAssertEqual(s.round, R.maxRounds)
        XCTAssertEqual(R.scoreboard(of: s).status, "15 rounds played")
    }

    // MARK: Validation

    func testValidateRejections() {
        let s = newState()
        let ok = R.Move(x: 0, y: 600, h: 90)
        XCTAssertEqual(R.validate(ok, by: 0, in: s), .ok)
        XCTAssertEqual(R.validate(R.Move(x: 1600, y: -1600, h: 6), by: 0, in: s), .ok)
        XCTAssertEqual(R.validate(R.Move(x: -1600, y: 1600, h: 1200), by: 0, in: s), .ok)
        XCTAssertFalse(R.validate(ok, by: 1, in: s).isOK, "wrong seat")
        XCTAssertFalse(R.validate(R.Move(x: 1601, y: 0, h: 90), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(x: -1601, y: 0, h: 90), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(x: 0, y: 1601, h: 90), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(x: 0, y: -1601, h: 90), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(x: 0, y: Int.min, h: 90), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(x: 0, y: 0, h: 5), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(x: 0, y: 0, h: 0), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(x: 0, y: 0, h: -60), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(x: 0, y: 0, h: 1201), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(x: Int.max, y: Int.min, h: Int.max), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(x: 0, y: 0, h: Int.min), by: 0, in: s).isOK)
        // Wrong turn phase: after seat 0's three darts it's seat 1's turn.
        let after = miss(miss(miss(s)))
        XCTAssertFalse(R.validate(ok, by: 0, in: after).isOK)
        XCTAssertEqual(R.validate(ok, by: 1, in: after), .ok)
        // A forged state with a 4th dart in the turn is rejected.
        var forged = s
        forged.dartInTurn = 3
        XCTAssertFalse(R.validate(ok, by: 0, in: forged).isOK)
    }

    func testMoveWireKeys() throws {
        let json = String(data: try JSONEncoder().encode(R.Move(x: -12, y: 605, h: 90)), encoding: .utf8) ?? ""
        let back = try JSONDecoder().decode(R.Move.self, from: Data(json.utf8))
        XCTAssertEqual(back, R.Move(x: -12, y: 605, h: 90))
        XCTAssertTrue(json.contains("\"h\":90"))
    }

    // MARK: Determinism

    func testSimulationIsDeterministic() {
        let s = newState()
        let mv = R.Move(x: 13, y: 598, h: 117)
        XCTAssertEqual(R.simulate(mv, in: s), R.simulate(mv, in: s))
        XCTAssertEqual(R.apply(mv, by: 0, to: s), R.apply(mv, by: 0, to: s))
        XCTAssertEqual(P.sway(seed: seed, dart: 4), P.sway(seed: seed, dart: 4))
        XCTAssertNotEqual(P.sway(seed: seed, dart: 4), P.sway(seed: seed, dart: 5))
        XCTAssertNotEqual(P.sway(seed: seed, dart: 0), P.sway(seed: MatchSeed(0xDA27_0002), dart: 0))
        // The stage's per-tick reticle uses the same curve apply() uses.
        let sw = P.sway(seed: s.seed, dart: s.thrown)
        let t = R.simulate(mv, in: s)
        XCTAssertEqual(t.sway, sw.offset(ticks: mv.h))
        XCTAssertEqual(t.reticle, Vec2(13, 598) + sw.offset(ticks: mv.h))
    }

    /// Frozen outcome. If this fails, old matches would replay differently: bump rulesVersion.
    func testGoldenThrow() {
        let s = newState(MatchSeed(0x5EED))
        let t = R.simulate(R.Move(x: 0, y: 605, h: 90), in: s)
        print("DARTS-GOLDEN:", t.x, t.y, t.hit, t.sway, t.scatter)
        XCTAssertEqual(t.x, DartsTests.goldenX)
        XCTAssertEqual(t.y, DartsTests.goldenY)
        XCTAssertEqual(t.hit, DartsTests.goldenHit)
        let s2 = R.apply(R.Move(x: -210, y: 330, h: 400), by: 0, to: R.apply(R.Move(x: 0, y: 605, h: 90), by: 0, to: s))
        print("DARTS-GOLDEN2:", s2.darts[0].map { "\($0.x),\($0.y),\($0.n)x\($0.m)" }, s2.remaining)
        XCTAssertEqual(s2.darts[0].map { [$0.x, $0.y, $0.n, $0.m] }, DartsTests.golden2)
    }

    static let goldenX = -23
    static let goldenY = 621
    static let goldenHit = DartsHit(n: 20, m: 3)
    static let golden2: [[Int]] = [[-23, 621, 20, 3], [-161, 369, 5, 1]]

    // MARK: Physics sanity

    func testSwayShape() {
        for k in 0..<50 {
            let sw = P.sway(seed: MatchSeed(UInt64(k) &* 7919 &+ 3), dart: k)
            let m0 = sw.settle.length
            XCTAssertTrue(m0 >= P.settleMin && m0 <= P.settleMax)
            XCTAssertLessThan(sw.settle.y, 0, "settle-in comes from below")
            for h in stride(from: P.settleTicks, through: 150, by: 3) {
                let o = sw.offset(ticks: h)
                XCTAssertLessThanOrEqual(abs(o.x), P.swayBase + 1e-9)
                XCTAssertLessThanOrEqual(abs(o.y), P.swayBase + 1e-9)
            }
            // Continuous: no jumps bigger than a few units per tick in the steady window.
            for h in 0..<150 {
                XCTAssertLessThan((sw.offset(ticks: h + 1) - sw.offset(ticks: h)).length, 12)
            }
        }
        XCTAssertEqual(DartsSway.amplitude(ticks: 0), P.swayBase)
        XCTAssertEqual(DartsSway.amplitude(ticks: 150), P.swayBase)
        XCTAssertGreaterThan(DartsSway.amplitude(ticks: 240), P.swayBase * 2)
        XCTAssertGreaterThan(DartsSway.amplitude(ticks: 300), DartsSway.amplitude(ticks: 240))
        XCTAssertEqual(DartsSway.amplitude(ticks: 1200), P.swayMax)
    }

    func testPerfectReleaseHitsTreble20AndWallMisses() {
        for k in 0..<200 {
            var s = newState(MatchSeed(UInt64(k) &* 104_729 &+ 11))
            s.thrown = k % 40
            // Finger compensates the visible sway exactly; only the hidden scatter remains (<= 20 units).
            let h = 60 + k % 90
            let sw = P.sway(seed: s.seed, dart: s.thrown).offset(ticks: h)
            let aim = P.target(n: 20, m: 3) - sw
            let t = R.simulate(R.Move(x: Fixed.q(aim.x, 1), y: Fixed.q(aim.y, 1), h: h), in: s)
            XCTAssertEqual(t.hit, DartsHit(n: 20, m: 3), "seed \(k)")
            XCTAssertLessThanOrEqual(abs(t.scatter.x), P.scatter)
            // Aiming at the wall always misses.
            let wall = R.simulate(R.Move(x: 0, y: 1500, h: h), in: s)
            XCTAssertTrue(wall.hit.isMiss)
        }
    }

    func testFlightPath() {
        let f = P.flight()
        XCTAssertEqual(f.count, P.flightTicks + 1)
        XCTAssertEqual(f.first?.progress, 0)
        XCTAssertEqual(f.last?.progress, 1)
        XCTAssertEqual(f.last?.scale, 1)
        XCTAssertEqual(f.last?.lift ?? 1, 0, accuracy: 1e-9)
        for i in 1..<f.count { XCTAssertGreaterThanOrEqual(f[i].progress, f[i - 1].progress) }
    }

    // MARK: Bot

    func testBotPlaysBelievably() {
        var wins = [0, 0], draws = 0, turns = 0, points = 0, capped = 0, darts = 0
        var trebles = 0
        for k in 0..<120 {
            var s = newState(MatchSeed(0xB0B &+ UInt64(k) &* 0x9E37))
            var rng = SeededRandom(raw: UInt64(k), stream: 77)
            var guardCount = 0
            while case .turn(let seat) = R.phase(of: s) {
                let mv = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(mv, by: seat, in: s), .ok)
                let t = R.simulate(mv, in: s)
                if s.remaining[seat] > 100 { points += t.hit.score; darts += 1; if t.hit.m == 3 && t.hit.n == 20 { trebles += 1 } }
                s = R.apply(mv, by: seat, to: s)
                if s.dartInTurn == 0 { turns += 1 }
                guardCount += 1
                if guardCount > 200 { XCTFail("match too long"); break }
            }
            switch R.phase(of: s) {
            case .finished(.win(let w)): wins[w] += 1
            case .finished(.draw): draws += 1
            default: break
            }
            if !R.isCheckout(s) { capped += 1 }
        }
        let perDart = Double(points) / Double(max(1, darts))
        print("DARTS-BOT: wins \(wins) draws \(draws) capped \(capped) avg/dart \(perDart) T20 \(Double(trebles) / Double(darts))")
        XCTAssertGreaterThan(wins[0], 15)
        XCTAssertGreaterThan(wins[1], 15)
        XCTAssertLessThan(capped, 40, "most matches should end with a checkout")
        XCTAssertTrue((10.0...30.0).contains(perDart), "bot scoring \(perDart) per dart")
    }

    func testBotMovesValidInOddStates() {
        for rem in [1, 2, 3, 19, 20, 21, 25, 40, 41, 50, 59, 60, 61, 170, 301] {
            var s = newState()
            s.remaining = [rem, rem]
            s.turnStart = rem
            var rng = SeededRandom(raw: UInt64(rem))
            for _ in 0..<20 {
                let mv = R.botMove(for: 0, in: s, rng: &rng)
                XCTAssertEqual(R.validate(mv, by: 0, in: s), .ok)
            }
        }
    }
}
