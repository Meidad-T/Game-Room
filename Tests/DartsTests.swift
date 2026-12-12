import XCTest
@testable import GameRoomLab

final class DartsTests: XCTestCase {
    typealias R = DartsRules
    typealias P = DartsPhysics

    private let seed = MatchSeed(0xDA27_0001)

    private func newState(_ seed: MatchSeed? = nil) -> R.State {
        R.newMatch(MatchSetup(seed: seed ?? self.seed, seats: 2))
    }

    /// A legal straight flick (used where only the turn/game checks matter).
    private let anyFlick = R.Move(sx: 0, sy: 240, ms: 80)

    /// True when the swipe fields are in range (state-independent part of validate).
    private func inRange(_ m: R.Move) -> Bool { R.validate(m, by: 0, in: newState()) == .ok }

    /// The best quantized flick whose landing for the next dart of `state` is closest to `target`.
    /// `cheat` compensates the hidden scatter exactly (only possible in tests); otherwise it's the noise-free flick.
    private func move(toHit target: Vec2, in state: R.State, cheat: Bool = true) -> R.Move {
        let sc = cheat ? P.scatter(seed: state.seed, dart: state.thrown) : .zero
        let f = P.flick(toward: target - sc)
        let w = P.swipe(ratio: f.ratio, speed: f.speed)
        var best = R.Move(sx: w.sx, sy: w.sy, ms: w.ms), bestD = Double.infinity
        for dx in -3...3 {
            for dy in -3...3 {
                let m = R.Move(sx: w.sx + dx, sy: w.sy + dy, ms: w.ms)
                guard inRange(m) else { continue }
                let p = cheat ? R.simulate(m, in: state).landing : P.aim(sx: m.sx, sy: m.sy, ms: m.ms).aim
                let d = (p - target).length
                if d < bestD { bestD = d; best = m }
            }
        }
        return best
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
        XCTAssertEqual(R.validate(anyFlick, by: 1, in: s), .illegal("game over"))
        XCTAssertEqual(R.validate(anyFlick, by: 0, in: s), .illegal("game over"))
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
        XCTAssertEqual(R.validate(anyFlick, by: 1, in: s), .illegal("game over"))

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

    // MARK: Flick -> landing mapping

    func testStraightMediumFlickHitsTheBull() {
        // 240/1000 of the screen over 80 ms = 3 screen heights per second = idealSpeed: dead center.
        let a = P.aim(sx: 0, sy: 240, ms: 80)
        XCTAssertEqual(a.speed, P.idealSpeed, accuracy: 1e-12)
        XCTAssertEqual(a.aim.x, 0, accuracy: 1e-9)
        XCTAssertEqual(a.aim.y, 0, accuracy: 1e-9)
        // Only the small scatter remains: always in the bull.
        for k in 0..<200 {
            var s = newState(MatchSeed(UInt64(k) &* 7919 &+ 3))
            s.thrown = k % 45
            let t = R.simulate(R.Move(sx: 0, sy: 240, ms: 80), in: s)
            XCTAssertTrue(t.hit.isBull, "seed \(k): \(t.x),\(t.y)")
            XCTAssertLessThanOrEqual(abs(t.scatter.x), P.scatter)
            XCTAssertLessThanOrEqual(abs(t.scatter.y), P.scatter)
        }
        // Speed is |v| / ms: the same flick measured over twice the time with twice the vector lands the same.
        XCTAssertEqual(P.aim(sx: 30, sy: 480, ms: 160).aim, P.aim(sx: 15, sy: 240, ms: 80).aim)
    }

    func testHarderFlicksGoHigherSofterFlicksDropLow() {
        var last = -Double.infinity
        for sy in stride(from: 30, through: 1500, by: 5) {
            let y = P.aim(sx: 0, sy: sy, ms: 80).aim.y
            XCTAssertGreaterThan(y, last, "monotonic at sy \(sy)")
            last = y
        }
        // 1 screen height / s (a third of the ideal): u = -0.5 -> one radius low (the bottom double).
        XCTAssertEqual(P.aim(sx: 0, sy: 80, ms: 80).aim.y, -1000, accuracy: 1e-9)
        XCTAssertEqual(P.score(x: 0, y: -976), DartsHit(n: 3, m: 2))
        // A harder flick (~5.6 sh/s) reaches the treble 20, ~8.7 sh/s the double 20, harder goes over the top.
        let t20 = P.flick(toward: P.target(n: 20, m: 3))
        XCTAssertEqual(t20.ratio, 0, accuracy: 1e-12)
        XCTAssertEqual(t20.speed, 5.6, accuracy: 0.1)
        XCTAssertEqual(P.flick(toward: P.target(n: 20, m: 2)).speed, 8.7, accuracy: 0.15)
        let hard = P.aim(sx: 0, sy: 1500, ms: 80)
        XCTAssertTrue(P.score(x: 0, y: Int(hard.aim.y)).isMiss)
        XCTAssertLessThanOrEqual(hard.aim.y, Double(P.maxDrop) * 1000)
        // The softest legal flick sticks in the wall below the board.
        XCTAssertLessThan(P.aim(sx: 0, sy: 30, ms: 80).aim.y, -Double(P.boardEdge))
    }

    func testFlickAngleAimsSideways() {
        var last = -Double.infinity
        for sx in stride(from: -190, through: 190, by: 5) {
            let x = P.aim(sx: sx, sy: 240, ms: 80).aim.x
            XCTAssertGreaterThan(x, last)
            XCTAssertEqual(x > 0, sx > 0)
            last = x
        }
        XCTAssertEqual(P.aim(sx: 60, sy: 240, ms: 80).aim.x, 500, accuracy: 1e-9)       // slope 0.25 * gain 2
        // At the treble-20 speed: straight = 20, ~2 degrees still 20, ~5 degrees = the neighbour segment.
        func seg(_ degrees: Double) -> Int {
            let w = P.swipe(ratio: Foundation.tan(degrees * .pi / 180), speed: 5.6)
            let a = P.aim(sx: w.sx, sy: w.sy, ms: w.ms).aim
            return P.segment(x: Int(a.x.rounded()), y: Int(a.y.rounded()))
        }
        XCTAssertEqual(seg(0), 20)
        XCTAssertEqual(seg(2), 20)
        XCTAssertEqual(seg(-2), 20)
        XCTAssertEqual(seg(5), 1)
        XCTAssertEqual(seg(-5), 5)
        // Wild sideways flicks are clamped (they stay on screen) and miss.
        let wild = P.aim(sx: 1500, sy: 300, ms: 80)
        XCTAssertEqual(wild.ratio, P.maxRatio)
        XCTAssertEqual(wild.aim.x, P.maxRatio * P.gainX * 1000, accuracy: 1e-9)
        XCTAssertTrue(P.score(x: Int(wild.aim.x), y: Int(wild.aim.y)).isMiss)
    }

    func testInverseMappingRoundTrips() {
        for n in P.segments + [25] {
            for m in (n == 25 ? [1, 2] : [1, 2, 3]) {
                let target = P.target(n: n, m: m)
                let f = P.flick(toward: target)
                let w = P.swipe(ratio: f.ratio, speed: f.speed)
                let mv = R.Move(sx: w.sx, sy: w.sy, ms: w.ms)
                XCTAssertTrue(inRange(mv), "\(n)x\(m) -> \(mv)")
                let a = P.aim(sx: w.sx, sy: w.sy, ms: w.ms).aim
                XCTAssertLessThan((a - target).length, 16, "\(n)x\(m)")
                XCTAssertEqual(P.score(x: Int(a.x.rounded()), y: Int(a.y.rounded())), DartsHit(n: n, m: m))
            }
        }
        // swipe() always returns a legal move, even for silly inputs.
        for (r, sp) in [(0.0, 0.0), (5.0, 50.0), (-5.0, 1e9), (.nan, .nan), (0.3, -.infinity), (0.0, 20.0)] {
            let w = P.swipe(ratio: r, speed: sp)
            XCTAssertTrue(inRange(R.Move(sx: w.sx, sy: w.sy, ms: w.ms)), "\(r) \(sp)")
        }
        // clampSwipe scales a too-fast vector down to the finger limit.
        let c = P.clampSwipe(sx: 3000, sy: 3000, ms: 80)
        XCTAssertTrue(inRange(R.Move(sx: c.sx, sy: c.sy, ms: c.ms)))
        XCTAssertEqual(c.sx, c.sy)
    }

    func testStageTurnsAFlickIntoTheMove() {
        // A straight flick released at 3 scene heights per second -> (0, 240, 80): the bull.
        let stage = DartsStage(size: CGSize(width: 390, height: 800))
        let f = FlickTracker.Flick(direction: CGVector(dx: 0, dy: 1), speed: 2400, start: .zero, end: CGPoint(x: 0, y: 150),
                                   length: 150, duration: 0.1, trigger: .lift)
        XCTAssertEqual(stage.move(for: f), R.Move(sx: 0, sy: 240, ms: 80))
        // Same flick on a smaller screen (same screen heights / s) = same move: fair across phone sizes.
        let small = DartsStage(size: CGSize(width: 320, height: 500))
        let g = FlickTracker.Flick(direction: CGVector(dx: 0.6, dy: 0.8), speed: 1500, start: .zero, end: CGPoint(x: 60, y: 80),
                                   length: 100, duration: 0.1, trigger: .cancelled)
        XCTAssertEqual(small.move(for: g), R.Move(sx: 144, sy: 192, ms: 80))
        // Absurdly fast: clamped to a legal move.
        let fast = FlickTracker.Flick(direction: CGVector(dx: 0, dy: 1), speed: 1e7, start: .zero, end: CGPoint(x: 0, y: 150),
                                      length: 150, duration: 0.01, trigger: .autoRelease)
        XCTAssertTrue(inRange(stage.move(for: fast)))
    }

    // MARK: Validation

    func testValidateRejections() {
        let s = newState()
        let ok = anyFlick
        XCTAssertEqual(R.validate(ok, by: 0, in: s), .ok)
        XCTAssertEqual(R.validate(R.Move(sx: -1500, sy: 30, ms: 1500), by: 0, in: s), .ok)
        XCTAssertEqual(R.validate(R.Move(sx: 1500, sy: 1500, ms: 1500), by: 0, in: s), .ok)
        XCTAssertEqual(R.validate(R.Move(sx: 0, sy: 30, ms: 20), by: 0, in: s), .ok)
        XCTAssertEqual(R.validate(R.Move(sx: 0, sy: 1500, ms: 75), by: 0, in: s), .ok)        // exactly 20 sh/s
        XCTAssertFalse(R.validate(R.Move(sx: 1, sy: 1500, ms: 75), by: 0, in: s).isOK, "faster than a finger")
        XCTAssertFalse(R.validate(R.Move(sx: 0, sy: 1500, ms: 74), by: 0, in: s).isOK, "faster than a finger")
        XCTAssertFalse(R.validate(R.Move(sx: 1000, sy: 1000, ms: 70), by: 0, in: s).isOK, "faster than a finger")
        XCTAssertFalse(R.validate(ok, by: 1, in: s).isOK, "wrong seat")
        XCTAssertFalse(R.validate(R.Move(sx: 1501, sy: 240, ms: 80), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(sx: -1501, sy: 240, ms: 80), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(sx: 0, sy: 29, ms: 80), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(sx: 0, sy: 0, ms: 80), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(sx: 0, sy: -240, ms: 80), by: 0, in: s).isOK, "downward flick")
        XCTAssertFalse(R.validate(R.Move(sx: 0, sy: 1501, ms: 1500), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(sx: 0, sy: 240, ms: 19), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(sx: 0, sy: 240, ms: 0), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(sx: 0, sy: 240, ms: -80), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(sx: 0, sy: 240, ms: 1501), by: 0, in: s).isOK)
        // Hostile extremes in every field (must not trap: abs(Int.min) / Int overflow would crash the receiver).
        let extremes = [Int.min, Int.min + 1, -Int(Int32.max), Int(Int32.max), 999_999_999, Int.max - 1, Int.max]
        for e in extremes {
            XCTAssertFalse(R.validate(R.Move(sx: e, sy: 240, ms: 80), by: 0, in: s).isOK, "sx \(e)")
            XCTAssertFalse(R.validate(R.Move(sx: 0, sy: e, ms: 80), by: 0, in: s).isOK, "sy \(e)")
            XCTAssertFalse(R.validate(R.Move(sx: 0, sy: 240, ms: e), by: 0, in: s).isOK, "ms \(e)")
            XCTAssertFalse(R.validate(R.Move(sx: e, sy: e, ms: e), by: 0, in: s).isOK, "all \(e)")
        }
        for e in [-1, 0] {
            XCTAssertFalse(R.validate(R.Move(sx: 0, sy: e, ms: 80), by: 0, in: s).isOK, "sy \(e)")
            XCTAssertFalse(R.validate(R.Move(sx: 0, sy: 240, ms: e), by: 0, in: s).isOK, "ms \(e)")
        }
        XCTAssertFalse(R.validate(R.Move(sx: Int.max, sy: Int.min, ms: Int.max), by: 0, in: s).isOK)
        XCTAssertFalse(R.validate(R.Move(sx: Int.min, sy: Int.max, ms: Int.min), by: 0, in: s).isOK)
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
        let json = String(data: try JSONEncoder().encode(R.Move(sx: -12, sy: 448, ms: 80)), encoding: .utf8) ?? ""
        let back = try JSONDecoder().decode(R.Move.self, from: Data(json.utf8))
        XCTAssertEqual(back, R.Move(sx: -12, sy: 448, ms: 80))
        XCTAssertTrue(json.contains("\"sx\":-12"))
        XCTAssertTrue(json.contains("\"ms\":80"))
    }

    // MARK: Determinism

    func testSimulationIsDeterministic() {
        let s = newState()
        let mv = R.Move(sx: 13, sy: 431, ms: 80)
        XCTAssertEqual(R.simulate(mv, in: s), R.simulate(mv, in: s))
        XCTAssertEqual(R.apply(mv, by: 0, to: s), R.apply(mv, by: 0, to: s))
        XCTAssertEqual(P.scatter(seed: seed, dart: 4), P.scatter(seed: seed, dart: 4))
        XCTAssertNotEqual(P.scatter(seed: seed, dart: 4), P.scatter(seed: seed, dart: 5))
        XCTAssertNotEqual(P.scatter(seed: seed, dart: 0), P.scatter(seed: MatchSeed(0xDA27_0002), dart: 0))
        // Landing = round(aim + scatter of this dart index); apply stores exactly that point.
        let t = R.simulate(mv, in: s)
        let p = P.aim(sx: 13, sy: 431, ms: 80).aim + P.scatter(seed: s.seed, dart: s.thrown)
        XCTAssertEqual(t.x, Int(p.x.rounded()))
        XCTAssertEqual(t.y, Int(p.y.rounded()))
        let after = R.apply(mv, by: 0, to: s)
        XCTAssertEqual(after.darts[0].last.map { [$0.x, $0.y, $0.n, $0.m] }, [t.x, t.y, t.hit.n, t.hit.m])
        // The next dart uses the next scatter stream.
        XCTAssertEqual(R.simulate(mv, in: after).scatter, P.scatter(seed: s.seed, dart: 1))
    }

    /// Frozen outcome. If this fails, old matches would replay differently: bump rulesVersion.
    func testGoldenThrow() {
        let s = newState(MatchSeed(0x5EED))
        let t = R.simulate(R.Move(sx: 0, sy: 448, ms: 80), in: s)
        print("DARTS-GOLDEN:", t.x, t.y, t.hit, t.aim, t.scatter)
        XCTAssertEqual(t.x, DartsTests.goldenX)
        XCTAssertEqual(t.y, DartsTests.goldenY)
        XCTAssertEqual(t.hit, DartsTests.goldenHit)
        let s2 = R.apply(R.Move(sx: -40, sy: 251, ms: 80), by: 0, to: R.apply(R.Move(sx: 0, sy: 448, ms: 80), by: 0, to: s))
        print("DARTS-GOLDEN2:", s2.darts[0].map { "\($0.x),\($0.y),\($0.n)x\($0.m)" }, s2.remaining)
        XCTAssertEqual(s2.darts[0].map { [$0.x, $0.y, $0.n, $0.m] }, DartsTests.golden2)
    }

    static let goldenX = 2
    static let goldenY = 608
    static let goldenHit = DartsHit(n: 20, m: 3)
    static let golden2: [[Int]] = [[2, 608, 20, 3], [-321, 66, 14, 1]]

    // MARK: Physics sanity

    func testNoiseFreeTrebleFlickHitsT20AndWildFlicksMiss() {
        for k in 0..<200 {
            var s = newState(MatchSeed(UInt64(k) &* 104_729 &+ 11))
            s.thrown = k % 40
            // The best noise-free flick at the T20 center; only the hidden scatter (<= 20 units) remains.
            let mv = move(toHit: P.target(n: 20, m: 3), in: s, cheat: false)
            let t = R.simulate(mv, in: s)
            XCTAssertEqual(t.hit, DartsHit(n: 20, m: 3), "seed \(k): \(mv) -> \(t.x),\(t.y)")
            // Over the top, into the floor, far sideways: the wall.
            for wild in [R.Move(sx: 0, sy: 1500, ms: 80), R.Move(sx: 0, sy: 30, ms: 80), R.Move(sx: 1500, sy: 300, ms: 80),
                         R.Move(sx: -400, sy: 240, ms: 80)] {
                XCTAssertTrue(R.simulate(wild, in: s).hit.isMiss, "\(wild)")
            }
        }
    }

    func testEveryLegalMoveLandsNearTheBoard() {
        let s = newState()
        let lim = Int(P.maxDrop * 1000) + Int(P.scatter) + 1
        for sx in [-1500, -700, 0, 700, 1500] {
            for sy in [30, 31, 240, 800, 1500] {
                for ms in [20, 75, 80, 300, 1500] {
                    let mv = R.Move(sx: sx, sy: sy, ms: ms)
                    guard R.validate(mv, by: 0, in: s) == .ok else { continue }
                    let t = R.simulate(mv, in: s)
                    XCTAssertTrue(t.x >= -lim && t.x <= lim && t.y >= -lim && t.y <= lim, "\(mv) -> \(t.x),\(t.y)")
                }
            }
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
