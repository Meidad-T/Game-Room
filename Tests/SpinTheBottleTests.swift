import XCTest
@testable import GameRoomLab

/// Spin the Bottle: model, fair choices, card draws, save, spin physics, layout, flick tracker, starter deck.
final class SpinTheBottleTests: XCTestCase {
    typealias M = SpinTheBottleModel
    typealias S = SpinTheBottleSpin

    private func model(_ n: Int, cards: Bool = true) -> M {
        var m = M()
        for i in 0..<n {
            m.addPlayer(name: "P\(i)", truth: cards ? "truth \(i)?" : "", dare: cards ? "dare \(i)" : "")
        }
        m.setupCursor = m.players.count
        m.started = true
        return m
    }

    // MARK: Players

    func testAddPlayerCleansNamesAndRejectsDuplicatesAndOverflow() {
        var m = M()
        guard case .success(let a) = m.addPlayer(name: "  Dana \n  Lee  ") else { return XCTFail() }
        XCTAssertEqual(a.name, "Dana Lee")
        XCTAssertEqual(m.addPlayer(name: "dana lee"), .failure(.duplicateName))
        XCTAssertEqual(m.addPlayer(name: "   "), .failure(.emptyName))
        guard case .success(let long) = m.addPlayer(name: String(repeating: "x", count: 40)) else { return XCTFail() }
        XCTAssertEqual(long.name.count, M.maxNameLength)
        for i in 0..<20 { m.addPlayer(name: "Q\(i)") }
        XCTAssertEqual(m.players.count, M.maxPlayers)
        XCTAssertEqual(m.addPlayer(name: "Late"), .failure(.tableFull))
        // Empty truth / dare are allowed (no card).
        XCTAssertTrue(m.cards.isEmpty)
        // Colours are unique while seated, and come back after a removal.
        XCTAssertEqual(Set(m.players.map(\.color)).count, m.players.count)
        let freed = m.players[3].color
        XCTAssertTrue(m.remove(m.players[3].id))
        XCTAssertEqual(m.freeColor(), freed)
    }

    func testCleanKeepsJoinedEmojiAndDropsInvisibleControls() {
        for text in ["Dana \u{1F469}\u{200D}\u{1F9B0}", "Do your best \u{1F468}\u{200D}\u{1F373} impression",
                     "\u{1F3F3}\u{FE0F}\u{200D}\u{1F308} \u{2764}\u{FE0F}\u{200D}\u{1F525}",
                     "\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"] {
            XCTAssertEqual(M.clean(text, max: M.maxCardLength), text)
        }
        XCTAssertEqual(M.clean("Sam\u{202E}\u{0007}", max: M.maxNameLength), "Sam", "bidi override + bell")
        XCTAssertEqual(M.clean("a\r\nb\nc", max: M.maxNameLength), "a b c")
    }

    func testPendingRevealSurvivesASaveUntilDoneOrRemoved() throws {
        var m = model(3)
        XCTAssertNil(m.pendingReveal)
        m.land(on: 2, angle: 1)
        let chosen = m.players[2].id
        XCTAssertEqual(m.pendingReveal, chosen)
        let d = try XCTUnwrap(UserDefaults(suiteName: "stb-tests-reveal"))
        defer { d.removePersistentDomain(forName: "stb-tests-reveal") }
        SpinTheBottleSave.save(m, defaults: d)
        XCTAssertEqual(SpinTheBottleSave.load(defaults: d)?.pendingReveal, chosen)
        m.land(on: 5, angle: 0)   // out of range: nothing changes
        XCTAssertEqual(m.pendingReveal, chosen)
        m.remove(chosen)
        XCTAssertNil(m.pendingReveal, "a removed player has no card waiting")
        m.land(on: 0, angle: 0)
        m.playAgainSamePlayers()
        XCTAssertNil(m.pendingReveal)
        // Saves from before this field still load.
        let legacy = try JSONEncoder().encode(model(2))
        var obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: legacy) as? [String: Any])
        obj.removeValue(forKey: "pendingReveal")
        XCTAssertNoThrow(try JSONDecoder().decode(M.self, from: try JSONSerialization.data(withJSONObject: obj)))
    }

    func testCardsAreCleanedCappedAndReplacedPerAuthor() {
        var m = M()
        guard case .success(let p) = m.addPlayer(name: "Sam", truth: String(repeating: "a", count: 300), dare: " Dance ") else {
            return XCTFail()
        }
        XCTAssertEqual(m.counts(for: p.id).truths, 1)
        XCTAssertEqual(m.cards.first { $0.kind == .truth }?.text.count, M.maxCardLength)
        XCTAssertEqual(m.cards.first { $0.kind == .dare }?.text, "Dance")
        m.setCards(of: p.id, truth: "", dare: "Sing")
        XCTAssertEqual(m.counts(for: p.id).truths, 0)
        XCTAssertEqual(m.counts(for: p.id).dares, 1)
    }

    func testRemovingTheSpinnerPassesTheSpinOn() {
        var m = model(4)
        m.spinner = m.players[3].id
        m.remove(m.players[3].id)
        XCTAssertEqual(m.spinnerIndex, 0)
        m.spinner = m.players[1].id
        m.remove(m.players[1].id)
        XCTAssertEqual(m.players[m.spinnerIndex].name, "P2")
    }

    // MARK: Fair choices

    func testTargetIsNeverTheSpinnerAndTwoPlayersAlwaysPickTheOther() {
        var rng = SeededRandom(raw: 7)
        var two = model(2)
        for _ in 0..<50 {
            let s = two.spinnerIndex
            let t = two.chooseTarget(using: &rng)
            XCTAssertNotEqual(t, s)
            two.land(on: t, angle: two.landingAngle(for: t, using: &rng))
        }
        var six = model(6)
        for _ in 0..<120 {
            let s = six.spinnerIndex
            let t = six.chooseTarget(using: &rng)
            XCTAssertNotEqual(t, s)
            six.land(on: t, angle: 0)
        }
        let chosen = six.players.map(\.timesChosen)
        XCTAssertEqual(chosen.reduce(0, +), 120)
        XCTAssertLessThanOrEqual(chosen.max()! - chosen.min()!, 3, "\(chosen)")
    }

    func testLandingAnglePointsAtTheTargetSeat() {
        var rng = SeededRandom(raw: 11)
        for n in 2...12 {
            let m = model(n, cards: false)
            for i in 0..<n {
                XCTAssertEqual(S.seat(at: m.landingAngle(for: i, using: &rng), of: n), i)
            }
        }
    }

    func testSeatAnglesAreEvenWithSeatZeroAtTheBottom() {
        XCTAssertEqual(S.seatAngle(0, of: 5), Double.pi / 2, accuracy: 1e-9)
        for n in 2...12 {
            for i in 0..<n {
                let d = S.normalized(S.seatAngle((i + 1) % n, of: n) - S.seatAngle(i, of: n))
                XCTAssertEqual(d, 2 * Double.pi / Double(n), accuracy: 1e-9)
                XCTAssertEqual(S.seat(at: S.seatAngle(i, of: n), of: n), i)
            }
        }
    }

    // MARK: Draws

    func testNeverYourOwnCardWhileFriendsCardsRemain() {
        var rng = SeededRandom(raw: 3)
        var m = model(4)
        let me = m.players[0].id
        for _ in 0..<3 {
            let d = m.draw(.truth, for: me, using: &rng)
            XCTAssertNotEqual(d.card.author, me)
            XCTAssertFalse(d.card.isStarter)
        }
        XCTAssertTrue(m.needsOutOfCards(.truth, for: me))
        m.keepGoing = true
        // Friends' cards are used up: starter cards fill in before my own.
        XCTAssertTrue(m.draw(.truth, for: me, using: &rng).card.isStarter)
    }

    func testNoRepeatsUntilThePoolIsUsedThenItReshuffles() {
        var rng = SeededRandom(raw: 5)
        var m = model(2, cards: false)
        let me = m.players[0].id
        let total = SpinTheBottleDeck.cards(.dare).count
        var seen = Set<String>()
        for _ in 0..<total {
            let d = m.draw(.dare, for: me, using: &rng)
            XCTAssertFalse(d.reshuffled)
            XCTAssertTrue(seen.insert(d.card.id).inserted, "repeat \(d.card.id)")
        }
        let last = m.lastCard
        let next = m.draw(.dare, for: me, using: &rng)
        XCTAssertTrue(next.reshuffled)
        XCTAssertNotEqual(next.card.id, last, "never the same card twice in a row")
    }

    func testStartersOnlyAfterPlayerCardsUnlessMixedIn() {
        var rng = SeededRandom(raw: 9)
        var m = model(5)
        let me = m.players[0].id
        for _ in 0..<4 { XCTAssertFalse(m.draw(.dare, for: me, using: &rng).card.isStarter) }
        var mixed = model(5)
        mixed.mixStarters = true
        var starters = 0
        for _ in 0..<40 {
            if mixed.draw(.truth, for: me, using: &rng).card.isStarter { starters += 1 }
            mixed.used.subtract(mixed.cards.map(\.id))   // keep friends' cards in play
        }
        XCTAssertGreaterThan(starters, 0)
    }

    func testRemovedPlayersCardsStayInThePool() {
        var m = model(3)
        let gone = m.players[2].id
        m.remove(gone)
        XCTAssertEqual(m.cards.filter { $0.author == gone }.count, 2)
        var rng = SeededRandom(raw: 1)
        let me = m.players[0].id
        let ids = (0..<2).map { _ in m.draw(.truth, for: me, using: &rng).card.author }
        XCTAssertTrue(ids.contains(gone))
    }

    func testPlayAgainKeepsSeatsAndClearsCards() {
        var m = model(4)
        m.land(on: 2, angle: 1)
        let colors = m.players.map(\.color)
        m.playAgainSamePlayers()
        XCTAssertEqual(m.players.map(\.color), colors)
        XCTAssertTrue(m.cards.isEmpty)
        XCTAssertEqual(m.players.map(\.timesChosen), [0, 0, 0, 0])
        XCTAssertEqual(m.setupCursor, 0)
        XCTAssertFalse(m.started)
        // Walks through the same players, renaming allowed.
        XCTAssertEqual(try m.commitEntry(name: "Dana", truth: "t", dare: "d").get().id, m.players[0].id)
        XCTAssertEqual(m.setupCursor, 1)
    }

    // MARK: Save

    func testSaveRoundTripsAndExpires() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "stb-tests"))
        defer { d.removePersistentDomain(forName: "stb-tests") }
        let m = model(3)
        let now = Date()
        SpinTheBottleSave.save(m, defaults: d, now: now)
        XCTAssertEqual(SpinTheBottleSave.load(defaults: d, now: now.addingTimeInterval(60)), m)
        XCTAssertNil(SpinTheBottleSave.load(defaults: d, now: now.addingTimeInterval(13 * 3600)))
        XCTAssertNil(d.data(forKey: SpinTheBottleSave.key), "an expired save is dropped")
        var old = m
        old.schema = 0
        SpinTheBottleSave.save(old, defaults: d, now: now)
        XCTAssertNil(SpinTheBottleSave.load(defaults: d, now: now))
    }

    // MARK: Spin physics

    func testSpinPlanLandsExactlyOnTargetWithFallingSpeed() {
        var rng = SeededRandom(raw: 42)
        for _ in 0..<300 {
            let start = rng.double(-10, 10)
            let speed = (rng.chance(0.5) ? 1 : -1) * rng.double(S.speeds.lowerBound, S.speeds.upperBound)
            let target = rng.double(0, 2 * Double.pi)
            let p = S.plan(from: start, speed: speed, target: target)
            XCTAssertEqual(S.normalized(p.end), S.normalized(target), accuracy: 1e-9)
            XCTAssertTrue(S.durations.contains(p.duration), "\(p.duration)")
            XCTAssertEqual(p.speed(at: 0), speed, accuracy: 1e-6, "no jump at release")
            XCTAssertEqual(p.direction, speed < 0 ? -1 : 1)
            XCTAssertGreaterThan(abs(p.total), 2 * Double.pi, "at least one full turn")
            var last = abs(p.speed(at: 0))
            for k in 1...60 {
                let v = abs(p.speed(at: p.duration * Double(k) / 60))
                XCTAssertLessThanOrEqual(v, last + 1e-9)
                last = v
            }
            XCTAssertEqual(p.speed(at: p.duration), 0, accuracy: 1e-9)
            XCTAssertEqual(p.angle(at: p.duration), p.end, accuracy: 1e-9)
        }
        let reduced = S.plan(from: 0, speed: 15, target: 1, reduceMotion: true)
        XCTAssertEqual(S.normalized(reduced.end), 1, accuracy: 1e-9)
        XCTAssertEqual(reduced.duration, S.reducedDuration)
    }

    // MARK: Layout

    func testTwelvePlayersFitAnSEInTheMessagesExpandedView() {
        // 375 x 597 (SE minus the Messages header) minus the 44 pt top bar and the status / hint bands.
        let area = CGSize(width: 375, height: 597 - SpinTheBottleTopBar.height - SpinTheBottlePlayView.statusBand - SpinTheBottlePlayView.hintBand)
        for n in 2...12 {
            let l = S.layout(area: area, players: n)
            XCTAssertLessThanOrEqual(l.diameter, area.width)
            XCTAssertLessThanOrEqual(l.diameter, area.height)
            let gap = 2 * l.ringRadius * CGFloat(sin(Double.pi / Double(n)))
            XCTAssertGreaterThan(gap, l.chip + 4, "chips overlap at \(n)")
            XCTAssertGreaterThanOrEqual(l.ringRadius - l.chip / 2 - l.tipRadius, 12, "bottle tip too close at \(n)")
        }
        let table = SpinTheBottleTableView(frame: CGRect(origin: .zero, size: area))
        table.configure(seats: (0..<12).map { .init(name: "Player \($0)", color: $0, avatar: nil) }, spinner: 0, angle: 0)
        table.layoutIfNeeded()
        let chip = table.layoutInfo.chip
        let centers = (0..<12).compactMap(table.seatCenter)
        XCTAssertEqual(centers.count, 12)
        for (i, c) in centers.enumerated() {
            XCTAssertTrue(table.bounds.insetBy(dx: -1, dy: -1).contains(CGRect(x: c.x - chip / 2, y: c.y - chip / 2, width: chip, height: chip)), "seat \(i)")
            for d in centers[(i + 1)...] { XCTAssertGreaterThan(hypot(c.x - d.x, c.y - d.y), chip) }
        }
    }

    // MARK: Flick tracker

    func testTrackerMeasuresCircularFlicksAndIgnoresRadialSwipes() {
        let pivot = CGPoint(x: 200, y: 200)
        var t = SpinTheBottleSpinTracker(pivot: pivot)
        // A steady circular stroke (4 rad/s, r = 120): measured within 5%, then released as a flick (clamped up to the
        // slowest spin).
        let omega = 4.0, r = 120.0
        func at(_ time: Double) -> CGPoint { CGPoint(x: 200 + r * cos(omega * time), y: 200 + r * sin(omega * time)) }
        t.begin(at(0), at: 0)
        for k in 1...24 { t.move(at(Double(k) / 120), at: Double(k) / 120) }
        XCTAssertEqual(t.releaseVelocity().angular, omega, accuracy: omega * 0.05)
        XCTAssertEqual(t.end(at(25.0 / 120), at: 25.0 / 120), .flick(S.speeds.lowerBound))
        // Counter-clockwise and fast (a short, hard flick): negative, clamped to the fastest spin.
        func ccw(_ time: Double) -> CGPoint { CGPoint(x: 200 + r * cos(-40 * time), y: 200 + r * sin(-40 * time)) }
        t.begin(ccw(0), at: 0)
        for k in 1...2 { t.move(ccw(Double(k) / 120), at: Double(k) / 120) }
        XCTAssertEqual(t.end(ccw(3.0 / 120), at: 3.0 / 120), .flick(-S.speeds.upperBound))

        // Straight out from the pivot: no turn, no flick.
        t.begin(CGPoint(x: 230, y: 200), at: 0)
        for k in 1...10 { t.move(CGPoint(x: 230 + 12 * Double(k), y: 200), at: Double(k) / 120) }
        XCTAssertEqual(t.end(CGPoint(x: 362, y: 200), at: 11.0 / 120), .none)

        // A tap.
        t.begin(CGPoint(x: 260, y: 200), at: 0)
        XCTAssertEqual(t.end(CGPoint(x: 262, y: 201), at: 0.1), .tap)

        // Messages stole a slow-ish stroke: it still spins, at least at the floor speed.
        t.begin(CGPoint(x: 320, y: 200), at: 0)
        for k in 1...6 { t.move(CGPoint(x: 320 - Double(k), y: 200 + 3 * Double(k)), at: Double(k) / 60) }
        let stolen = t.cancel()
        XCTAssertNotNil(stolen)
        XCTAssertGreaterThanOrEqual(abs(stolen ?? 0), t.cancelSpeedFloor)
        XCTAssertFalse(t.isTracking)
    }

    // MARK: Deck

    func testStarterDeckIsThirtyAndThirtyUniqueAndShort() {
        XCTAssertEqual(SpinTheBottleDeck.cards(.truth).count, 30)
        XCTAssertEqual(SpinTheBottleDeck.cards(.dare).count, 30)
        XCTAssertEqual(Set(SpinTheBottleDeck.all.map(\.id)).count, 60)
        XCTAssertEqual(Set(SpinTheBottleDeck.all.map { $0.text.lowercased() }).count, 60)
        for c in SpinTheBottleDeck.all {
            XCTAssertLessThanOrEqual(c.text.count, M.maxCardLength, c.id)
            XCTAssertTrue(c.isStarter)
            XCTAssertEqual(M.clean(c.text, max: M.maxCardLength), c.text, c.id)
        }
    }
}
