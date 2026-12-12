import XCTest
@testable import GameRoomLab

/// 8 Ball: rules edge cases, validation, determinism (incl. a frozen golden break), physics sanity, bot.
final class EightBallTests: XCTestCase {
    typealias R = EightBallRules
    typealias T = EightBallTable

    override func setUp() {
        super.setUp()
        EightBallApplyCache.shared.clear()
    }

    // MARK: Helpers

    /// A mid-game state with only the given balls on the table.
    private func custom(_ balls: [Int: Vec2], group: [Int] = [0, 0], turn: Seat = 0, bih: Int = 0) -> R.State {
        var s = R.newMatch(MatchSetup(seed: MatchSeed(42), seats: 2))
        s.on = Array(repeating: false, count: T.ballCount)
        for (b, p) in balls { s.on[b] = true; s.pos[b] = p }
        s.isBreak = false
        s.bih = bih
        s.group = group
        s.turn = turn
        s.shots = 10
        return s
    }

    private func shot(_ dir: Vec2, _ p: Int, spin: Int? = nil, call: Int? = nil) -> R.Move {
        let d = dir.normalized
        return R.Move(dx: Fixed.q(d.x, 10_000), dy: Fixed.q(d.y, 10_000), p: p, k: call, s: spin)
    }

    /// Cue at (0.7, 0.7), object ball at (0.4, 0.4): dead straight into pocket 0 (bottom-left).
    private let cueSpot = Vec2(0.7, 0.7)
    private let objSpot = Vec2(0.4, 0.4)
    private var straightIn: R.Move { shot(Vec2(-1, -1), 300, spin: -60) }

    // MARK: Rack

    func testRackIsSeededAndStandard() {
        let a = R.newMatch(MatchSetup(seed: MatchSeed(7), seats: 2))
        XCTAssertEqual(a, R.newMatch(MatchSetup(seed: MatchSeed(7), seats: 2)))
        XCTAssertNotEqual(a.pos, R.newMatch(MatchSetup(seed: MatchSeed(8), seats: 2)).pos)
        XCTAssertTrue(a.on.allSatisfy { $0 })
        XCTAssertTrue(a.isBreak)
        XCTAssertEqual(a.bih, 2)
        XCTAssertEqual(a.turn, 0, "seat 0 breaks")
        XCTAssertLessThanOrEqual(a.pos[0].y, T.headString)
        // 8 in the middle of the third row (two rows behind the apex).
        let row = 2 * T.ballRadius * 0.8660254037844386
        XCTAssertEqual(a.pos[8].x, T.footSpot.x, accuracy: 0.001)
        XCTAssertEqual(a.pos[8].y, T.footSpot.y + 2 * row, accuracy: 0.002)
        // Back corners: one solid, one stripe.
        let backY = T.footSpot.y + 4 * row
        let back = (1...15).filter { abs(a.pos[$0].y - backY) < 0.002 }.sorted { a.pos[$0].x < a.pos[$1].x }
        XCTAssertEqual(back.count, 5)
        XCTAssertNotEqual(R.isSolid(back.first!), R.isSolid(back.last!))
        XCTAssertNotEqual(back.first!, 8); XCTAssertNotEqual(back.last!, 8)
        // No overlaps.
        for i in 0..<16 { for j in (i + 1)..<16 { XCTAssertGreaterThan((a.pos[i] - a.pos[j]).length, 2 * T.ballRadius) } }
        XCTAssertEqual(R.scoreboard(of: a).status, "Break")
    }

    // MARK: Validation

    func testValidateRejectsBadInput() {
        let s = custom([0: cueSpot, 1: objSpot, 9: Vec2(1, 2)])
        XCTAssertEqual(R.validate(straightIn, by: 0, in: s), .ok)
        XCTAssertFalse(R.validate(straightIn, by: 1, in: s).isOK, "not your turn")
        var m = straightIn
        m.p = 0; XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "zero power")
        m.p = 1001; XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "too much power")
        m = straightIn; m.dx = 5000; m.dy = 5000
        XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "aim not a unit vector")
        m.dx = Int.max / 2; XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "overflowing aim")
        m = straightIn; m.dx = 0; m.dy = 0; XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "zero aim")
        m = straightIn; m.s = 101; XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "spin out of range")
        m = straightIn; m.k = 2; XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "pocket call when not on the 8")
        // Ball in hand fields without ball in hand ("always move cue ball" hack).
        m = straightIn; m.bx = 6000; m.by = 6000
        XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "placement without ball in hand")
        var finished = s
        finished.result = .win(0)
        XCTAssertFalse(R.validate(straightIn, by: 0, in: finished).isOK, "game over")
    }

    func testBallInHandPlacement() {
        let s = custom([0: cueSpot, 1: objSpot, 9: Vec2(1, 2)], bih: 1)
        var m = straightIn
        m.bx = 7000; m.by = 7000
        XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
        m.bx = 4100; m.by = 4100
        XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "on top of a ball")
        m.bx = 100; m.by = 7000
        XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "off the table")
        m.bx = 300; m.by = 300
        XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "inside a pocket")
        m.bx = 7000; m.by = nil
        XCTAssertFalse(R.validate(m, by: 0, in: s).isOK, "half a placement")
        // Placement is used by apply: from (0.9, 0.9) the same straight line still pots the 1.
        m.bx = 9000; m.by = 9000
        XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
        let after = R.apply(m, by: 0, to: s)
        XCTAssertFalse(after.on[1])
        XCTAssertEqual(after.bih, 0)
        // Break: kitchen only.
        let br = R.newMatch(MatchSetup(seed: MatchSeed(3), seats: 2))
        var b = R.Move(dx: 0, dy: 10_000, p: 900)
        b.bx = 4000; b.by = 6000
        XCTAssertEqual(R.validate(b, by: 0, in: br), .ok)
        b.by = 9000
        XCTAssertFalse(R.validate(b, by: 0, in: br).isOK, "past the head string on the break")
        XCTAssertTrue(R.canPlaceCue(at: Vec2(0.4, 0.6), in: br))
        XCTAssertFalse(R.canPlaceCue(at: Vec2(0.4, 0.9), in: br))
    }

    // MARK: Physics sanity

    func testStraightShotPotsAndAngledShotMisses() {
        let s = custom([0: cueSpot, 1: objSpot, 9: Vec2(1, 2)])
        let good = R.resolve(straightIn, by: 0, in: s)
        XCTAssertEqual(good.outcome.pocketed.map(\.ball), [1])
        XCTAssertEqual(good.outcome.pocketed.first?.pocket, 0)
        XCTAssertEqual(good.outcome.firstContact, 1)
        XCTAssertTrue(good.state.on[0], "draw keeps the cue ball out of the pocket")
        XCTAssertGreaterThan(good.outcome.duration, 0.3)

        var bad = straightIn
        let d = EightBallBot.rotate(Vec2(-1, -1).normalized, 0.08)
        bad.dx = Fixed.q(d.x, 10_000); bad.dy = Fixed.q(d.y, 10_000)
        let miss = R.resolve(bad, by: 0, in: s)
        XCTAssertTrue(miss.outcome.pocketed.isEmpty)
        XCTAssertEqual(miss.outcome.firstContact, 1)
        XCTAssertTrue(miss.outcome.railAfterContact)
    }

    func testAimPreviewMatchesGhostBallGeometry() {
        let s = custom([0: cueSpot, 1: objSpot, 9: Vec2(1, 2)])
        let straight = R.aimPreview(s, aim: Vec2(-1, -1))
        XCTAssertEqual(straight.ball, 1)
        XCTAssertNil(straight.cueDir, "full hit: no tangent line")
        XCTAssertEqual(straight.objectDir!.x, -0.7071, accuracy: 1e-3)
        XCTAssertEqual((straight.ghost - objSpot).length, 2 * T.ballRadius, accuracy: 1e-9)
        let cut = R.aimPreview(s, aim: EightBallBot.rotate(Vec2(-1, -1).normalized, 0.05))
        XCTAssertEqual(cut.ball, 1)
        XCTAssertNotNil(cut.cueDir)
        XCTAssertEqual(cut.cueDir!.dot(cut.objectDir!), 0, accuracy: 1e-9, "90 degree rule")
        let away = R.aimPreview(s, aim: Vec2(1, 0))
        XCTAssertNil(away.ball)
        XCTAssertEqual(away.ghost.x, T.width - T.ballRadius, accuracy: 1e-9)
    }

    func testNaturalRollFollowsAndBallsStayOnTable() {
        let s = custom([0: cueSpot, 1: objSpot, 9: Vec2(1, 2)])
        let follow = R.resolve(shot(Vec2(-1, -1), 300), by: 0, in: s).outcome
        let draw = R.resolve(straightIn, by: 0, in: s).outcome
        // Natural roll carries the cue ball forward past the contact point; draw doesn't.
        XCTAssertLessThan(follow.positions[0].x, draw.positions[0].x - 0.05)
        // A full-power break: everything that isn't pocketed rests inside the cushions.
        let hard = R.resolve(shot(Vec2(0, 1), 1000), by: 0, in: R.newMatch(MatchSetup(seed: MatchSeed(11), seats: 2))).outcome
        for i in 0..<16 where hard.onTable[i] {
            let p = hard.positions[i]
            XCTAssertTrue(p.x >= 0 && p.x <= T.width && p.y >= 0 && p.y <= T.length, "ball \(i) at \(p)")
        }
        XCTAssertGreaterThan(hard.duration, 2.5, "a break-strength shot should roll for a few seconds")
        XCTAssertLessThan(hard.duration, 16)
    }

    // MARK: Determinism

    func testSameShotTwiceIsBitIdentical() {
        let s = R.newMatch(MatchSetup(seed: MatchSeed(0xABC), seats: 2))
        var rng = SeededRandom(raw: 9)
        let m = R.botMove(for: 0, in: s, rng: &rng)
        let a = R.resolve(m, by: 0, in: s, recordFrames: false)
        let b = R.resolve(m, by: 0, in: s, recordFrames: true)
        XCTAssertEqual(a.state, b.state, "recording frames must not change the physics")
        XCTAssertEqual(a.outcome.positions, b.outcome.positions)
        XCTAssertEqual(a.outcome.events, b.outcome.events)
        XCTAssertEqual(b.outcome.frames.last, b.outcome.positions, "last frame == final positions")
        XCTAssertEqual(R.apply(m, by: 0, to: s), a.state)
        // The cache never changes results.
        EightBallApplyCache.shared.isEnabled = false
        defer { EightBallApplyCache.shared.isEnabled = true }
        XCTAssertEqual(R.apply(m, by: 0, to: s), a.state)
    }

    /// FROZEN: if this changes, every 8 Ball match ever sent replays differently -> bump rulesVersion.
    func testGoldenBreak() {
        let s = R.newMatch(MatchSetup(seed: MatchSeed(0x5EED), seats: 2))
        let r = R.resolve(R.Move(dx: 0, dy: 10_000, p: 1000, s: -40), by: 0, in: s)
        XCTAssertEqual(r.outcome.steps, 1797)
        XCTAssertEqual(r.outcome.pocketed.map(\.ball), [10])
        XCTAssertEqual(r.outcome.pocketed.map(\.pocket), [0])
        XCTAssertEqual(r.outcome.firstContact, 6)
        XCTAssertEqual(r.outcome.events.count, 45)
        XCTAssertEqual(R.fingerprint(of: r.state),
                       "turn(0)|Open/;Open/;Open table|0,[0, 0],0,false,1|0:93313,128746;1:69565,168970;2:27941,250663;" +
                       "3:36308,206436;4:102433,207900;5:109468,232360;6:38989,138950;7:73783,39746;8:69004,185426;" +
                       "9:59411,202906;11:78298,215356;12:88897,223587;13:7771,106352;14:61525,167496;15:107563,196666;")
    }

    // MARK: Rules

    func testFirstLegalPotAssignsGroupAndContinues() {
        let s = custom([0: cueSpot, 11: objSpot, 3: Vec2(1, 2)])
        let after = R.apply(straightIn, by: 0, to: s)
        XCTAssertEqual(after.group, [2, 1], "potting a stripe on an open table claims stripes")
        XCTAssertEqual(R.phase(of: after), .turn(0), "shooter continues")
        XCTAssertEqual(R.scoreboard(of: after).lines[0].score, "Stripes")
        XCTAssertEqual(R.scoreboard(of: after).lines[1].score, "Solids")
        XCTAssertEqual(R.scoreboard(of: after).lines[1].detail, "1 left")
    }

    func testPottingOpponentBallPassesTurn() {
        let s = custom([0: cueSpot, 11: objSpot, 3: Vec2(1, 2)], group: [1, 2])
        let after = R.apply(straightIn, by: 0, to: s)
        XCTAssertEqual(after.last?.foul, "Wrong ball first")
        XCTAssertEqual(R.phase(of: after), .turn(1))
        XCTAssertEqual(after.bih, 1, "foul gives the opponent ball in hand")
    }

    func testScratchGivesBallInHand() {
        // Natural roll follows the object ball straight into the same pocket.
        let s = custom([0: cueSpot, 1: objSpot, 9: Vec2(1, 2)], group: [1, 2])
        let after = R.apply(shot(Vec2(-1, -1), 450, spin: 100), by: 0, to: s)
        XCTAssertEqual(after.last?.foul, "Scratch")
        XCTAssertFalse(after.on[1], "balls potted on a foul stay down")
        XCTAssertTrue(after.on[0], "cue ball comes back for ball in hand")
        XCTAssertEqual(after.bih, 1)
        XCTAssertEqual(R.phase(of: after), .turn(1))
        XCTAssertEqual(R.scoreboard(of: after).status, "Ball in hand")
        XCTAssertNil(R.placementProblem(after.pos[0], kitchen: false, in: after))
    }

    func testNoBallHitAndNoRailFouls() {
        let s = custom([0: cueSpot, 1: objSpot, 9: Vec2(1, 2)], group: [1, 2])
        XCTAssertEqual(R.apply(shot(Vec2(1, -1), 300), by: 0, to: s).last?.foul, "No ball hit")
        // A feather touch: contact but nothing reaches a cushion.
        let near = custom([0: Vec2(0.6, 1.2), 1: Vec2(0.6, 1.3), 9: Vec2(1, 2)], group: [1, 2])
        let soft = R.apply(shot(Vec2(0, 1), 60), by: 0, to: near)
        XCTAssertEqual(soft.last?.foul, "No rail after contact")
        XCTAssertEqual(soft.bih, 1)
    }

    func testEightBallEndings() {
        let onEight = custom([0: cueSpot, 8: objSpot, 9: Vec2(1, 2)], group: [1, 2])
        XCTAssertTrue(R.isOnEight(0, onEight))
        XCTAssertEqual(R.scoreboard(of: onEight).status, "Call your pocket")
        XCTAssertFalse(R.validate(straightIn, by: 0, in: onEight).isOK, "must call a pocket for the 8")
        var called = straightIn
        called.k = 0
        XCTAssertEqual(R.validate(called, by: 0, in: onEight), .ok)
        called.k = 6
        XCTAssertFalse(R.validate(called, by: 0, in: onEight).isOK)
        called.k = 0
        XCTAssertEqual(R.phase(of: R.apply(called, by: 0, to: onEight)), .finished(.win(0)))
        called.k = 5
        let wrong = R.apply(called, by: 0, to: onEight)
        XCTAssertEqual(R.phase(of: wrong), .finished(.win(1)), "8 in an uncalled pocket loses")
        XCTAssertEqual(wrong.last?.note, "8 in the wrong pocket")
        // Scratching while sinking the 8 loses.
        var scratch = shot(Vec2(-1, -1), 450, spin: 100)
        scratch.k = 0
        XCTAssertEqual(R.phase(of: R.apply(scratch, by: 0, to: onEight)), .finished(.win(1)))
        // Sinking the 8 before the group is cleared loses.
        let early = custom([0: cueSpot, 8: objSpot, 1: Vec2(1, 2)], group: [1, 2])
        let lost = R.apply(straightIn, by: 0, to: early)
        XCTAssertEqual(R.phase(of: lost), .finished(.win(1)))
        XCTAssertEqual(lost.last?.note, "8 ball sunk early")
    }

    func testEightOnTheBreakIsRespotted() {
        var s = custom([0: Vec2(0.635, 0.5), 8: Vec2(0.15, 0.15), 3: Vec2(1, 2)])
        s.isBreak = true
        s.bih = 2
        let after = R.apply(shot(Vec2(0.15, 0.15) - Vec2(0.635, 0.5), 400, spin: -60), by: 0, to: s)
        XCTAssertTrue(after.on[8])
        XCTAssertEqual(after.pos[8], T.footSpot)
        XCTAssertEqual(R.phase(of: after), .turn(0), "breaker continues")
        XCTAssertEqual(after.group, [0, 0], "table stays open after the break")
        XCTAssertFalse(after.isBreak)
    }

    func testEightOnTheBreakWithScratchIsRespottedAndFouls() {
        // Full follow: the cue ball chases the 8 into the same corner on the break.
        var s = custom([0: Vec2(0.6, 0.6), 8: Vec2(0.3, 0.3), 3: Vec2(1, 2)])
        s.isBreak = true
        s.bih = 2
        let r = R.resolve(shot(Vec2(-1, -1), 300, spin: 100), by: 0, in: s)
        XCTAssertEqual(Set(r.outcome.pocketed.map(\.ball)), [0, 8])
        XCTAssertNil(r.state.result, "the 8 on the break never ends the game")
        XCTAssertTrue(r.state.on[8])
        XCTAssertEqual(r.state.pos[8], T.footSpot)
        XCTAssertEqual(r.state.last?.foul, "Scratch")
        XCTAssertEqual(R.phase(of: r.state), .turn(1), "a foul on the break still passes the turn")
        XCTAssertEqual(r.state.bih, 1)
        XCTAssertTrue(r.state.on[0])
    }

    func testFirstContactFouls() {
        let miss = EightBallBot.rotate(Vec2(-1, -1).normalized, 0.08)
        // Open table: the 8 is never a legal first contact.
        let open = custom([0: cueSpot, 8: objSpot, 1: Vec2(1, 2)])
        let a = R.apply(shot(miss, 300), by: 0, to: open)
        XCTAssertNil(a.result)
        XCTAssertEqual(a.last?.foul, "Hit the 8 first")
        XCTAssertEqual(R.phase(of: a), .turn(1))
        XCTAssertEqual(a.bih, 1)
        // On the 8 (stripes cleared): touching a solid first is a foul, even with a call.
        let onEight = custom([0: cueSpot, 3: objSpot, 8: Vec2(1, 2)], group: [2, 1])
        XCTAssertTrue(R.isOnEight(0, onEight))
        var m = shot(miss, 300)
        m.k = 4
        let b = R.apply(m, by: 0, to: onEight)
        XCTAssertNil(b.result)
        XCTAssertEqual(b.last?.foul, "Wrong ball first")
        XCTAssertEqual(b.bih, 1)
        // Opponent's group ball first while groups are set.
        let set = custom([0: cueSpot, 3: objSpot, 9: Vec2(1, 2)], group: [2, 1])
        XCTAssertEqual(R.apply(shot(miss, 300), by: 0, to: set).last?.foul, "Wrong ball first")
        // Legal contact, nothing potted, a rail hit afterwards: no foul, turn passes, no ball in hand.
        let fine = custom([0: cueSpot, 9: objSpot, 3: Vec2(1, 2)], group: [2, 1])
        let c = R.apply(shot(miss, 300), by: 0, to: fine)
        XCTAssertNil(c.last?.foul)
        XCTAssertEqual(R.phase(of: c), .turn(1))
        XCTAssertEqual(c.bih, 0)
    }

    func testSpinIsPartOfTheMove() {
        let s = custom([0: cueSpot, 1: objSpot, 9: Vec2(1, 2)], group: [1, 2])
        var m = shot(Vec2(-1, -1), 450, spin: 100)
        XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
        let follow = R.apply(m, by: 0, to: s)
        m.s = -100
        XCTAssertEqual(R.validate(m, by: 0, in: s), .ok)
        let draw = R.apply(m, by: 0, to: s)
        XCTAssertEqual(follow.last?.foul, "Scratch", "full follow chases the object ball in")
        XCTAssertNil(draw.last?.foul, "full draw backs away from the pocket")
        XCTAssertFalse(draw.on[1])
        m.s = -101
        XCTAssertFalse(R.validate(m, by: 0, in: s).isOK)
    }

    func testShotCapEndsInDraw() {
        var s = custom([0: cueSpot, 1: objSpot, 9: Vec2(1, 2)], group: [1, 2])
        s.shots = R.maxShots - 1
        let after = R.apply(shot(Vec2(1, 0), 200), by: 0, to: s)
        XCTAssertEqual(R.phase(of: after), .finished(.draw))
    }

    // MARK: Wire size + bot

    func testMoveJSONOmitsUnusedFields() throws {
        let json = String(data: try JSONEncoder().encode(R.Move(dx: 1, dy: 2, p: 3)), encoding: .utf8)!
        XCTAssertFalse(json.contains("bx"))
        XCTAssertFalse(json.contains("\"k\""))
    }

    func testBotsFinishAndBothSeatsWin() {
        var wins = [0, 0]
        for k in 0..<16 {
            let seed = MatchSeed(0xBEEF &+ UInt64(k) &* 7919)
            var s = R.newMatch(MatchSetup(seed: seed, seats: 2))
            var rng = SeededRandom(seed: seed, stream: 5)
            while case .turn(let seat) = R.phase(of: s) {
                let m = R.botMove(for: seat, in: s, rng: &rng)
                XCTAssertEqual(R.validate(m, by: seat, in: s), .ok)
                s = R.apply(m, by: seat, to: s)
                XCTAssertLessThanOrEqual(s.shots, R.maxShots)
            }
            if case .finished(.win(let w)) = R.phase(of: s) { wins[w] += 1 }
        }
        XCTAssertGreaterThan(wins[0], 0)
        XCTAssertGreaterThan(wins[1], 0)
    }
}
